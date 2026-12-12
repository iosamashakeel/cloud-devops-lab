"""Demo API for the Cilium exercise.

Three routes on purpose:
  GET  /healthz     - liveness probe
  GET  /api/hello   - the route the L7 policy allows
  POST /api/admin   - the route the L7 policy blocks
"""

from flask import Flask, jsonify, request

app = Flask(__name__)


@app.get("/healthz")
def healthz():
    return jsonify(status="ok")


@app.get("/api/hello")
def hello():
    return jsonify(message="hello from the backend")


@app.post("/api/admin")
def admin():
    # In a real app this would change state; here it just proves the
    # request reached the backend.
    return jsonify(message="admin action accepted", got=request.get_json(silent=True))


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
