"""Tiny demo server for the cluster-upgrades lab.

Serves /healthz and /, and reports which pod and node answered, so
you can watch replicas move between nodes while a drain runs.
"""

import json
import os
import socket
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def _send(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        info = {
            "pod": socket.gethostname(),
            "node": os.environ.get("NODE_NAME", "unknown"),
            "namespace": os.environ.get("POD_NAMESPACE", "unknown"),
            "version": os.environ.get("APP_VERSION", "1.0.0"),
        }
        if self.path == "/healthz":
            self._send(200, {"status": "ok", **info})
        elif self.path == "/":
            self._send(200, {"message": "hello from the cluster-upgrades demo", **info})
        else:
            self._send(404, {"error": "not found"})


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "8080"))
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
