"""Web frontend: serves / and /checkout, which calls the api service.

Tracing is added entirely by OpenTelemetry auto-instrumentation
(opentelemetry-instrument wraps flask and requests). No tracing code
lives here on purpose: the exercise is about what you get for free.
"""

import os

import requests
from flask import Flask, jsonify

app = Flask(__name__)

API_URL = os.environ.get("API_URL", "http://api:5000")


@app.route("/")
def index():
    return jsonify(
        service="web",
        routes=["/", "/checkout"],
        note="Call /checkout to generate a trace through web -> api.",
    )


@app.route("/checkout")
def checkout():
    """Three calls to the api service: stock, reserve, confirm."""
    item = "widget"
    stock = requests.get(f"{API_URL}/stock/{item}", timeout=5).json()
    reserved = requests.get(f"{API_URL}/reserve/{item}", timeout=5).json()
    confirmed = requests.get(f"{API_URL}/confirm/{item}", timeout=5).json()
    return jsonify(
        item=item,
        stock=stock,
        reserved=reserved,
        confirmed=confirmed,
        total_ms=round(stock["took_ms"] + reserved["took_ms"] + confirmed["took_ms"], 1),
    )


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
