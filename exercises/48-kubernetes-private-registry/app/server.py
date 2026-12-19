#!/usr/bin/env python3
"""Tiny stdlib HTTP server for the private-registry exercise.

The version comes from the APP_VERSION environment variable,
baked in at image build time, so a rollout to a newly pushed
tag is visible in the response body.
"""

import os
from http.server import BaseHTTPRequestHandler, HTTPServer

VERSION = os.environ.get("APP_VERSION", "dev")


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/healthz":
            body = b"ok\n"
        elif self.path == "/":
            body = f"registry-demo version {VERSION}\n".encode()
        else:
            self.send_response(404)
            self.end_headers()
            self.wfile.write(b"not found\n")
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        print("%s - %s" % (self.address_string(), fmt % args), flush=True)


if __name__ == "__main__":
    print(f"registry-demo {VERSION} listening on :8080", flush=True)
    HTTPServer(("", 8080), Handler).serve_forever()
