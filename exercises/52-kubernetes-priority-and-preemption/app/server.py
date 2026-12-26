"""Demo app that reports its own scheduling priority.

POD_NAME and POD_PRIORITY arrive via the downward API
(metadata.name and spec.priority), so the response shows the
priority value the scheduler actually assigned, not just the
class name written in the manifest.
"""

import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer

POD_NAME = os.environ.get("POD_NAME", "<unknown>")
POD_PRIORITY = os.environ.get("POD_PRIORITY", "<unknown>")
ROLE = os.environ.get("ROLE", "<unknown>")


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/healthz":
            return self._json(200, {"status": "ok"})
        if self.path == "/":
            return self._json(200, {
                "pod_name": POD_NAME,
                "role": ROLE,
                "priority": POD_PRIORITY,
            })
        return self._json(404, {"error": "not found"})

    def _json(self, code, payload):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        pass


if __name__ == "__main__":
    HTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
