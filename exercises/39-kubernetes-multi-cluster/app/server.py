"""Demo app for the multi-cluster lab.

The app reports which cluster served the request, so you can tell
the two clusters apart from the outside.

Endpoints:
  GET /         app info (version, cluster, pod, hostname)
  GET /healthz  liveness/readiness probe

Environment:
  CLUSTER_NAME  name of the cluster serving this pod (set per cluster)
  APP_VERSION   version string, defaults to "39-multicluster"
"""
import os
import socket

from flask import Flask, jsonify

app = Flask(__name__)

VERSION = os.environ.get("APP_VERSION", "39-multicluster")
CLUSTER = os.environ.get("CLUSTER_NAME", "unknown")


@app.route("/", defaults={"path": ""})
@app.route("/<path:path>")
def index(path):
    return jsonify(
        {
            "app": "multi-demo",
            "version": VERSION,
            "cluster": CLUSTER,
            "pod": socket.gethostname(),
            "path": "/" + path,
        }
    )


@app.route("/healthz")
def healthz():
    return jsonify({"status": "ok", "version": VERSION, "cluster": CLUSTER})


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
