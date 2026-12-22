"""Demo app that reads a projected service account token.

The token file is re-read on every request on purpose: the
kubelet rotates projected tokens in place (atomic symlink
swap), so an app that reads the file once at startup will
eventually hold an expired token. Only the claims are shown,
never the token itself.
"""

import base64
import json
import os
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

TOKEN_PATH = os.environ.get("TOKEN_PATH", "/var/run/secrets/tokens/api-token")
PORT = int(os.environ.get("PORT", "8080"))


def decode_claims(token: str) -> dict:
    """Decode (not verify) the payload of a JWT."""
    payload = token.split(".")[1]
    payload += "=" * (-len(payload) % 4)  # restore base64 padding
    return json.loads(base64.urlsafe_b64decode(payload))


def token_report() -> dict:
    with open(TOKEN_PATH, encoding="utf-8") as fh:
        claims = decode_claims(fh.read().strip())
    now = int(time.time())
    return {
        "issuer": claims.get("iss"),
        "subject": claims.get("sub"),
        "audience": claims.get("aud"),
        "issued_at": claims.get("iat"),
        "expires_at": claims.get("exp"),
        "seconds_remaining": claims.get("exp", now) - now,
        "pod": claims.get("kubernetes.io", {}).get("pod", {}).get("name"),
        "namespace": claims.get("kubernetes.io", {}).get("namespace"),
    }


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):  # noqa: N802 - http.server API
        if self.path == "/healthz":
            body, status = {"status": "ok"}, 200
        elif self.path == "/token":
            try:
                body, status = token_report(), 200
            except (OSError, ValueError, IndexError, KeyError) as exc:
                body, status = {"error": str(exc)}, 500
        else:
            body, status = {"error": "not found"}, 404
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, fmt, *args):  # keep logs quiet
        pass


if __name__ == "__main__":
    HTTPServer(("", PORT), Handler).serve_forever()
