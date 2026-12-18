#!/usr/bin/env python3
"""Tiny stdlib web app that writes an access log to a shared file.

The log file is the point of the exercise: the app writes it,
the native sidecar (shipper.py) tails it from the same emptyDir
volume. The app itself never talks to the shipper.
"""

import os
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

PORT = int(os.environ.get("PORT", "8080"))
LOG_FILE = Path(os.environ.get("LOG_FILE", "/var/log/app/access.log"))


def log_line(message: str) -> None:
    LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
    stamp = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    with LOG_FILE.open("a", encoding="utf-8") as fh:
        fh.write(f"{stamp} {message}\n")
        fh.flush()


class Handler(BaseHTTPRequestHandler):
    def do_GET(self) -> None:  # noqa: N802 (stdlib naming)
        if self.path == "/healthz":
            body = b"ok\n"
        elif self.path == "/":
            body = b"hello from the main container\n"
        else:
            self.send_response(404)
            self.end_headers()
            self.wfile.write(b"not found\n")
            log_line(f"GET {self.path} 404")
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        # Health probes would flood the log; only log real traffic.
        if self.path != "/healthz":
            log_line(f"GET {self.path} 200")

    def log_message(self, *args) -> None:  # keep stdout quiet
        pass


if __name__ == "__main__":
    log_line("app started")
    print(f"listening on :{PORT}, logging to {LOG_FILE}", flush=True)
    HTTPServer(("", PORT), Handler).serve_forever()
