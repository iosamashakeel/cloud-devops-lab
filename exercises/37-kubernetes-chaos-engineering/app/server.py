"""Demo app for the chaos-engineering lab.

Endpoints:
  GET /                        app info (version, pod, hostname)
  GET /healthz                 liveness/readiness probe
  GET /state                   in-memory counter: increments on every
                               call, so a pod kill is visible when the
                               counter resets on the replacement pod
  GET /slow?delay_ms=N         sleep N ms, then answer (lets you stack
                               the app's own delay on top of a
                               NetworkChaos delay)
  GET /work?cpu_seconds=N&mb=M  burn CPU for N seconds while holding
                                 M megabytes, then report what it did
  GET /metrics                 plain-text usage snapshot (not Prometheus
                                 format, just a readable summary)
"""
import os
import socket
import threading
import time

from flask import Flask, jsonify, request

app = Flask(__name__)

VERSION = os.environ.get("APP_VERSION", "37-chaos")

_counter = 0
_counter_lock = threading.Lock()


def _burn_cpu(seconds: float) -> None:
    """Busy-loop for roughly `seconds` seconds (single core)."""
    end = time.monotonic() + seconds
    x = 0
    while time.monotonic() < end:
        x += 1
    return x


@app.route("/", defaults={"path": ""})
@app.route("/<path:path>")
def index(path):
    return jsonify(
        {
            "app": "chaos-demo",
            "version": VERSION,
            "pod": socket.gethostname(),
            "path": "/" + path,
        }
    )


@app.route("/healthz")
def healthz():
    return jsonify({"status": "ok", "version": VERSION})


@app.route("/state")
def state():
    global _counter
    with _counter_lock:
        _counter += 1
        count = _counter
    return jsonify(
        {
            "app": "chaos-demo",
            "pod": socket.gethostname(),
            "visits": count,
            "note": "counter lives in this pod's memory; a pod kill resets it",
        }
    )


@app.route("/slow")
def slow():
    try:
        delay_ms = int(request.args.get("delay_ms", "200"))
    except ValueError:
        return jsonify({"error": "delay_ms must be an integer"}), 400
    delay_ms = max(0, min(delay_ms, 5000))
    started = time.monotonic()
    time.sleep(delay_ms / 1000.0)
    return jsonify(
        {
            "app": "chaos-demo",
            "pod": socket.gethostname(),
            "delay_ms_requested": delay_ms,
            "elapsed_ms": round((time.monotonic() - started) * 1000, 1),
        }
    )


@app.route("/work")
def work():
    try:
        cpu_seconds = float(request.args.get("cpu_seconds", "1"))
        mb = int(request.args.get("mb", "0"))
    except ValueError:
        return jsonify({"error": "cpu_seconds must be a number, mb an integer"}), 400
    cpu_seconds = max(0.0, min(cpu_seconds, 30.0))
    mb = max(0, min(mb, 512))

    # Hold `mb` megabytes so memory usage is visible in kubectl top.
    blob = bytearray(mb * 1024 * 1024) if mb else bytearray()
    for i in range(0, len(blob), 4096):
        blob[i] = 1

    started = time.monotonic()
    _burn_cpu(cpu_seconds)
    elapsed = time.monotonic() - started
    del blob

    return jsonify(
        {
            "app": "chaos-demo",
            "pod": socket.gethostname(),
            "cpu_seconds_requested": cpu_seconds,
            "cpu_seconds_elapsed": round(elapsed, 2),
            "mb_held": mb,
        }
    )


@app.route("/metrics")
def metrics():
    with open("/proc/self/status") as f:
        status = dict(
            line.split(":\t", 1)
            for line in f.read().splitlines()
            if ":\t" in line
        )
    return (
        f"# chaos-demo usage snapshot (pod {socket.gethostname()})\n"
        f"vm_rss_bytes {int(status.get('VmRSS', '0 kB').split()[0]) * 1024}\n"
        f"vm_size_bytes {int(status.get('VmSize', '0 kB').split()[0]) * 1024}\n"
    )


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080, threaded=True)
