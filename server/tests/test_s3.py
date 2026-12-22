import hashlib
from datetime import UTC, datetime

import httpx
import pytest

from runsteady_server.s3 import EMPTY_SHA256, S3Client, S3Config, S3Error, sign

AT = datetime(2026, 12, 14, 9, 30, tzinfo=UTC)
HOST = "runsteady-dev-due.s3.fr-par.scw.cloud"


def test_signature_matches_botocore():
    # Value from botocore's S3SigV4Auth for the same request (checked once by hand, 2026-12-14).
    headers = sign("GET", HOST, "/", {"list-type": "2", "prefix": "due/", "max-keys": "1000"}, {},
                   EMPTY_SHA256, access_key="SCWACCESS", secret_key="secret/key+xyz",
                   region="fr-par", at=AT)
    assert headers["x-amz-date"] == "20261214T093000Z"
    assert headers["authorization"] == (
        "AWS4-HMAC-SHA256 Credential=SCWACCESS/20261214/fr-par/s3/aws4_request, "
        "SignedHeaders=host;x-amz-content-sha256;x-amz-date, "
        "Signature=6b4f13e10c26516a0151bdd0b85b47274cbbcfe5c7a2c70015f3fdb387d15097")


LISTING = b"""<?xml version="1.0" encoding="UTF-8"?>
<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
  <Name>runsteady-dev-due</Name><Prefix>due/</Prefix><KeyCount>2</KeyCount>
  <Contents><Key>due/20261213T120000Z_purge</Key><Size>0</Size></Contents>
  <Contents><Key>due/20261213T135830Z_abc</Key><Size>0</Size></Contents>
</ListBucketResult>"""


@pytest.fixture
def s3():
    requests: list[httpx.Request] = []

    def answer(request):
        requests.append(request)
        if request.url.path == "/missing-perm":
            return httpx.Response(403, text="AccessDenied")
        if request.method == "GET":
            return httpx.Response(200, content=LISTING)
        return httpx.Response(204 if request.method == "DELETE" else 200)

    client = S3Client(S3Config("runsteady-dev-due", "SCWACCESS", "secret"),
                      transport=httpx.MockTransport(answer))
    return client, requests


def test_put_delete_list(s3):
    client, requests = s3
    client.put("due/20261213T135830Z_abc")
    client.delete("due/20261213T135830Z_abc")
    assert client.list_keys("due/") == ["due/20261213T120000Z_purge", "due/20261213T135830Z_abc"]
    put, delete, listing = requests
    assert str(put.url) == f"https://{HOST}/due/20261213T135830Z_abc"
    assert put.headers["x-amz-content-sha256"] == hashlib.sha256(b"").hexdigest()
    assert put.headers["authorization"].startswith("AWS4-HMAC-SHA256 Credential=SCWACCESS/")
    assert delete.method == "DELETE"
    assert str(listing.url) == f"https://{HOST}/?list-type=2&max-keys=1000&prefix=due%2F"


def test_errors_raise(s3):
    client, _ = s3
    with pytest.raises(S3Error, match="403"):
        client.put("missing-perm")


def test_objects_follows_pages_and_get_reads():
    page = """<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
      <Contents><Key>reports/{0}</Key><ETag>"e{0}"</ETag></Contents>{1}</ListBucketResult>"""

    def answer(request):
        if request.url.path != "/":
            return httpx.Response(200, content=b"blob")
        if "continuation-token" not in request.url.params:
            more = "<NextContinuationToken>t+/=</NextContinuationToken>"
            return httpx.Response(200, text=page.format("a", more))
        assert request.url.params["continuation-token"] == "t+/="
        return httpx.Response(200, text=page.format("b", ""))

    client = S3Client(S3Config("runsteady-reports", "SCWACCESS", "secret"),
                      transport=httpx.MockTransport(answer))
    assert list(client.objects("reports/")) == [("reports/a", "ea"), ("reports/b", "eb")]
    assert client.get("reports/a") == b"blob"


def test_expiration_rule(s3):
    client, requests = s3
    client.put_expiration("reports/", 180)
    [request] = requests
    assert (request.method, str(request.url)) == ("PUT", f"https://{HOST}/?lifecycle=")
    assert b"<Prefix>reports/</Prefix>" in request.content
    assert b"<Days>180</Days>" in request.content
    # S3 refuses a lifecycle PUT without a checksum, and it's part of the signature.
    assert "content-md5" in request.headers["authorization"]
