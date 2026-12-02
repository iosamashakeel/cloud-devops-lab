from flask import Flask, jsonify, request
import os
import socket

app = Flask(__name__)

VERSION = os.environ.get("APP_VERSION", "unknown")


@app.route("/", defaults={"path": ""})
@app.route("/<path:path>")
def index(path):
    return jsonify(
        {
            "app": "gitops-demo",
            "version": VERSION,
            "pod": socket.gethostname(),
            "path": "/" + path,
        }
    )


@app.route("/healthz")
def healthz():
    return jsonify({"status": "ok", "version": VERSION})


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
