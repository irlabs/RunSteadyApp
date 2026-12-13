# Zip-root entry point. Scaleway handlers: "api.handle" (function `api`, HTTP), "api.handle_cron" (function `push-cron`)
from runsteady_server.api import handle, handle_cron  # noqa: F401
