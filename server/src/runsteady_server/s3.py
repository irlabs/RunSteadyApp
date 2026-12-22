"""A minimal S3 client for Scaleway Object Storage: put, get, delete, list, expiration. Signature V4
by hand, over the httpx already in the zip (boto3 would add megabytes for a few calls).

Signing: https://docs.aws.amazon.com/AmazonS3/latest/API/sig-v4-header-based-auth.html
"""

import base64
import hashlib
import hmac
import xml.etree.ElementTree as ET
from collections.abc import Iterator
from dataclasses import dataclass
from datetime import UTC, datetime
from urllib.parse import quote

import httpx

EMPTY_SHA256 = hashlib.sha256(b"").hexdigest()
_NS = "{http://s3.amazonaws.com/doc/2006-03-01/}"


class S3Error(Exception):
    pass


def _hmac(key: bytes, text: str) -> bytes:
    return hmac.new(key, text.encode(), hashlib.sha256).digest()


def _encode(text: str, safe: str = "") -> str:
    """RFC 3986 encoding, as SigV4 wants it ('~' unreserved, space as %20)."""
    return quote(text, safe="-_.~" + safe)


def sign(method: str, host: str, path: str, query: dict[str, str], headers: dict[str, str],
         payload_hash: str, *, access_key: str, secret_key: str, region: str,
         at: datetime) -> dict[str, str]:
    """The headers to send: `headers` plus host, x-amz-date, x-amz-content-sha256, Authorization."""
    amz_date = at.astimezone(UTC).strftime("%Y%m%dT%H%M%SZ")
    day = amz_date[:8]
    all_headers = {**{k.lower(): v.strip() for k, v in headers.items()}, "host": host,
                   "x-amz-date": amz_date, "x-amz-content-sha256": payload_hash}
    signed = ";".join(sorted(all_headers))
    canonical = "\n".join([
        method,
        _encode(path, safe="/"),
        "&".join(f"{_encode(k)}={_encode(v)}" for k, v in sorted(query.items())),
        "".join(f"{k}:{all_headers[k]}\n" for k in sorted(all_headers)),
        signed,
        payload_hash,
    ])
    scope = f"{day}/{region}/s3/aws4_request"
    to_sign = "\n".join(["AWS4-HMAC-SHA256", amz_date, scope,
                         hashlib.sha256(canonical.encode()).hexdigest()])
    key = _hmac(_hmac(_hmac(_hmac(f"AWS4{secret_key}".encode(), day), region), "s3"),
                "aws4_request")
    signature = hmac.new(key, to_sign.encode(), hashlib.sha256).hexdigest()
    del all_headers["host"]  # httpx sets it
    all_headers["authorization"] = (f"AWS4-HMAC-SHA256 Credential={access_key}/{scope}, "
                                    f"SignedHeaders={signed}, Signature={signature}")
    return all_headers


@dataclass(frozen=True)
class S3Config:
    bucket: str
    access_key: str
    secret_key: str
    region: str = "fr-par"

    @property
    def host(self) -> str:
        return f"{self.bucket}.s3.{self.region}.scw.cloud"  # virtual-hosted style


class S3Client:
    def __init__(self, config: S3Config, transport: httpx.BaseTransport | None = None) -> None:
        self.config = config
        self._http = httpx.Client(transport=transport, timeout=10)

    def _request(self, method: str, key: str = "", query: dict[str, str] | None = None,
                 body: bytes = b"", headers: dict[str, str] | None = None) -> httpx.Response:
        query = query or {}
        path = "/" + key
        headers = sign(method, self.config.host, path, query, headers or {},
                       hashlib.sha256(body).hexdigest(), access_key=self.config.access_key,
                       secret_key=self.config.secret_key, region=self.config.region,
                       at=datetime.now(UTC))
        url = f"https://{self.config.host}{_encode(path, safe='/')}"
        if query:  # encoded exactly as signed
            url += "?" + "&".join(f"{_encode(k)}={_encode(v)}" for k, v in sorted(query.items()))
        response = self._http.request(method, url, headers=headers, content=body)
        if response.status_code >= 300:
            raise S3Error(f"{method} {key or '/'}: {response.status_code} {response.text[:200]}")
        return response

    def put(self, key: str, body: bytes = b"") -> None:
        self._request("PUT", key, body=body)

    def get(self, key: str) -> bytes:
        return self._request("GET", key).content

    def delete(self, key: str) -> None:
        self._request("DELETE", key)  # 204 also when the key isn't there

    def list_keys(self, prefix: str, max_keys: int = 1000) -> list[str]:
        """The first page of keys under `prefix`, in key order (S3 lists them sorted)."""
        response = self._request("GET", query={"list-type": "2", "prefix": prefix,
                                               "max-keys": str(max_keys)})
        root = ET.fromstring(response.content)
        return [k.text or "" for k in root.iter(f"{_NS}Key")]

    def objects(self, prefix: str) -> Iterator[tuple[str, str]]:
        """Every (key, etag) under `prefix`, across pages, in key order."""
        query = {"list-type": "2", "prefix": prefix}
        while True:
            root = ET.fromstring(self._request("GET", query=query).content)
            for item in root.iter(f"{_NS}Contents"):
                yield (item.findtext(f"{_NS}Key") or "",
                       (item.findtext(f"{_NS}ETag") or "").strip('"'))
            token = root.findtext(f"{_NS}NextContinuationToken")
            if not token:
                return
            query["continuation-token"] = token

    def put_expiration(self, prefix: str, days: int) -> None:
        """One lifecycle rule: objects under `prefix` are deleted after `days`. Replaces all rules."""
        body = (f'<LifecycleConfiguration xmlns="{_NS[1:-1]}"><Rule><ID>expire</ID>'
                f"<Filter><Prefix>{prefix}</Prefix></Filter><Status>Enabled</Status>"
                f"<Expiration><Days>{days}</Days></Expiration></Rule>"
                "</LifecycleConfiguration>").encode()
        md5 = base64.b64encode(hashlib.md5(body, usedforsecurity=False).digest()).decode()
        self._request("PUT", query={"lifecycle": ""}, body=body, headers={"content-md5": md5})
