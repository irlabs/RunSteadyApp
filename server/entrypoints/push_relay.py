# Zip-root entry point. Scaleway handlers: "push_relay.handle" (HTTP), "push_relay.handle_cron" (CRON)
from runsteady_server.push_relay.handler import handle, handle_cron  # noqa: F401
