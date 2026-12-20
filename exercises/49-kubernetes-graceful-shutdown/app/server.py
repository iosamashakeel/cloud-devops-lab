#!/usr/bin/env python3
"""Tiny stdlib HTTP server that shuts down gracefully.

On SIGTERM (what Kubernetes sends first) it flips /readyz to
503 so the pod leaves the Service endpoints, keeps /healthz
green so the kubelet does not restart it mid-drain, waits
DRAIN_SECONDS for in-flight work, then exits 0. If it ignored
SIGTERM, Kubernetes would SIGKILL it once
terminationGracePeriodSeconds ran out.
"""

import os
import signal
import socket
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

DRAIN_SECONDS = float(os.environ.get("DRAIN_SECONDS", "5"))
ready = True


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        parsed = urlparse(self.path)
        if parsed.path == "/healthz":
            # Liveness: alive until the process actually exits.
            self._reply(200, "ok\n")
        elif parsed.path == "/readyz":
            # Readiness: stop taking traffic as soon as we are
            # told to terminate, well before we exit.
            if ready:
                self._reply(200, "ready\n")
            else:
                self._reply(503, "draining\n")
        elif parsed.path == "/slow":
            seconds = float(parse_qs(parsed.query).get("s", ["2"])[0])
            time.sleep(seconds)
            self._reply(200, f"slow reply from {socket.gethostname()}\n")
        elif parsed.path == "/":
            self._reply(200, f"graceful-demo from {socket.gethostname()}\n")
        else:
            self._reply(404, "not found\n")

    def _reply(self, code, text):
        body = text.encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        print("%s - %s" % (self.address_string(), fmt % args), flush=True)


def main():
    server = HTTPServer(("", 8080), Handler)

    def on_sigterm(signum, frame):
        global ready
        ready = False
        print(f"SIGTERM received, draining for {DRAIN_SECONDS}s", flush=True)

        def drain_then_stop():
            time.sleep(DRAIN_SECONDS)
            print("drain done, exiting", flush=True)
            server.shutdown()

        # shutdown() must run from a different thread than
        # serve_forever(), hence the helper thread.
        threading.Thread(target=drain_then_stop, daemon=True).start()

    signal.signal(signal.SIGTERM, on_sigterm)
    print("graceful-demo listening on :8080", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
