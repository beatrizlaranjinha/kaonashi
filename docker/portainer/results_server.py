#!/usr/bin/env python3
"""Read-only result archive download service with HTTP Basic authentication.

Only /results/exports is exposed. Never serve /results/keys, /results/wallets,
/results/proving-keys or /results/verifying-keys.
Use behind TLS reverse proxy/VPN or on a trusted LAN: HTTP Basic is not encrypted.
"""

import base64
import hmac
import os
import time
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

PASSWORD = os.environ.get("RESULTS_PASSWORD", "")
if len(PASSWORD) < 12:
    raise SystemExit("RESULTS_PASSWORD must be at least 12 characters")
USER = os.environ.get("RESULTS_USER", "kaonashi")
PORT = int(os.environ.get("RESULTS_PORT", "8787"))
ROOT = "/results/exports"
# The volume is deliberately read-only in this service. Wait for the benchmark
# service to initialize /results/exports rather than attempting to create it.
while not os.path.isdir(ROOT):
    print("Waiting for benchmark result volume to initialize...", flush=True)
    time.sleep(2)


class Handler(SimpleHTTPRequestHandler):
    server_version = "KaonashiResults/1.0"

    def authorized(self):
        auth = self.headers.get("Authorization", "")
        if not auth.startswith("Basic "):
            return False
        try:
            decoded = base64.b64decode(auth[6:], validate=True).decode("utf-8")
        except (ValueError, UnicodeDecodeError):
            return False
        supplied_user, sep, supplied_password = decoded.partition(":")
        return bool(sep) and hmac.compare_digest(supplied_user, USER) and hmac.compare_digest(supplied_password, PASSWORD)

    def require_auth(self):
        self.send_response(401)
        self.send_header("WWW-Authenticate", 'Basic realm="Kaonashi results"')
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        if not self.authorized():
            return self.require_auth()
        return super().do_GET()

    def do_HEAD(self):
        if not self.authorized():
            return self.require_auth()
        return super().do_HEAD()

    def end_headers(self):
        self.send_header("X-Content-Type-Options", "nosniff")
        super().end_headers()


if __name__ == "__main__":
    server = ThreadingHTTPServer(("0.0.0.0", PORT), partial(Handler, directory=ROOT))
    print(f"Serving downloadable run archives on port {PORT} (password required)", flush=True)
    server.serve_forever()
