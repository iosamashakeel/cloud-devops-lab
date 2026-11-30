from flask import Flask, jsonify
import os
import socket

app = Flask(__name__)

VERSION = os.environ.get("APP_VERSION", "v1")
HOSTNAME = socket.gethostname()


@app.route("/")
def index():
    return jsonify(
        version=VERSION,
        pod=HOSTNAME,
        message=f"Hello from {VERSION}",
    )


@app.route("/health")
def health():
    return jsonify(status="ok", version=VERSION)


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
