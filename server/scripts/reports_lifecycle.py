"""Sets the reports bucket's retention: objects expire after 180 days. `deploy/deploy` runs it with the
deploy key; the scw CLI has no command for lifecycle rules. Replaces the bucket's whole lifecycle
configuration, so running it again changes nothing.

    S3_ACCESS_KEY=… S3_SECRET_KEY=… uv run scripts/reports_lifecycle.py runsteady-reports
"""

import os
import sys

from runsteady_server.reports.bucket import PREFIX, RETENTION_DAYS
from runsteady_server.s3 import S3Client, S3Config

client = S3Client(S3Config(sys.argv[1], os.environ["S3_ACCESS_KEY"], os.environ["S3_SECRET_KEY"]))
client.put_expiration(PREFIX, RETENTION_DAYS)
print(f"{sys.argv[1]}: {PREFIX} expires after {RETENTION_DAYS} days")
