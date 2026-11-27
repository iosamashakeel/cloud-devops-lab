"""Inventory API: /stock, /reserve and /confirm for an item.

One in every three /stock calls sleeps 0.8s, simulating a slow
downstream dependency. In the Jaeger UI those traces show one span
standing out from the rest — that is the bottleneck the exercise
asks you to find.
"""

import random
import time

from flask import Flask, jsonify

app = Flask(__name__)

_counter = {"stock": 0}


def _timed(slow_every=3, slow_seconds=0.8):
    """Sleep on every Nth call so some traces show a slow span."""
    _counter["stock"] += 1
    start = time.monotonic()
    if _counter["stock"] % slow_every == 0:
        time.sleep(slow_seconds)
    return round((time.monotonic() - start) * 1000, 1)


@app.route("/stock/<item>")
def stock(item):
    took_ms = _timed()
    return jsonify(item=item, in_stock=True, quantity=42, took_ms=took_ms)


@app.route("/reserve/<item>")
def reserve(item):
    start = time.monotonic()
    time.sleep(0.05)
    return jsonify(item=item, reserved=True, took_ms=round((time.monotonic() - start) * 1000, 1))


@app.route("/confirm/<item>")
def confirm(item):
    start = time.monotonic()
    time.sleep(0.03)
    return jsonify(item=item, confirmed=True, took_ms=round((time.monotonic() - start) * 1000, 1))


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
