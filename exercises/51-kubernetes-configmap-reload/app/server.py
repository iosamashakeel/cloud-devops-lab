"""Demo app that reads one ConfigMap two ways.

GREETING arrives as an environment variable, so it is frozen
at container start. config.json is a mounted ConfigMap file,
re-read on every request, so kubelet volume sync updates it
in place. /config shows both side by side.
"""

import hashlib
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer

CONFIG_PATH = os.environ.get("CONFIG_PATH", "/etc/app-config/config.json")
# Read once, at startup. Editing the ConfigMap later cannot
# change this process's environment.
GREETING_FROM_ENV = os.environ.get("GREETING", "<unset>")


def read_config_file():
    with open(CONFIG_PATH, "rb") as fh:
        raw = fh.read()
    data = json.loads(raw.decode("utf-8"))
    return data, hashlib.sha256(raw).hexdigest()[:12]


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/healthz":
            return self._json(200, {"status": "ok"})
        if self.path in ("/", "/config"):
            try:
                data, checksum = read_config_file()
            except (OSError, ValueError) as exc:
                return self._json(500, {"error": str(exc)})
            return self._json(200, {
                "greeting_from_env": GREETING_FROM_ENV,
                "greeting_from_file": data.get("greeting"),
                "config_version": data.get("version"),
                "feature_flag": data.get("feature_flag"),
                "config_checksum": checksum,
                "pod_name": os.environ.get("POD_NAME", "<unknown>"),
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
