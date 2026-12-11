"""Demo app for the supply-chain security lab.

Endpoints:
  GET /         app info (version, pod, hostname)
  GET /healthz  liveness/readiness probe
  GET /version  image version and build info
"""
import os
import socket

from flask import Flask, jsonify

app = Flask(__name__)

VERSION = os.environ.get("APP_VERSION", "41-supply-chain")
IMAGE = os.environ.get("APP_IMAGE", "localhost:5001/demo-app:v1")


@app.route("/")
def index():
    return jsonify(
        {
            "app": "supply-chain-demo",
            "version": VERSION,
            "image": IMAGE,
            "pod": socket.gethostname(),
        }
    )


@app.route("/healthz")
def healthz():
    return jsonify({"status": "ok", "version": VERSION})


@app.route("/version")
def version():
    return jsonify(
        {
            "app": "supply-chain-demo",
            "version": VERSION,
            "image": IMAGE,
            "pod": socket.gethostname(),
            "signed": True,
        }
    )


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
