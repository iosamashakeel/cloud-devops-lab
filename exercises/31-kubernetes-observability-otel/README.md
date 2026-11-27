# Exercise 31 — Distributed Tracing with OpenTelemetry

Metrics tell you *that* something is slow. Logs tell you *what* happened
in one service. Neither tells you *where* a request spent its time as it
crossed three services — and that is exactly the question you ask at 2am
when checkout is slow and every dashboard is green.

Distributed tracing answers it. Each request gets a trace ID that follows
it across services, and each service records spans: how long it spent, what
it called, and what went wrong. OpenTelemetry is the vendor-neutral way to
produce those traces, and Jaeger is the simplest place to look at them.

This exercise instruments two small Flask services (a web frontend and an
inventory API), ships their spans through the OpenTelemetry Collector to
Jaeger, and then reads a real trace in the Jaeger UI — including one
deliberately slow call, so the trace shows you the bottleneck.

## What you will learn

- How a trace, a span, and a trace ID relate, and how context propagates
  between services over HTTP headers
- How OpenTelemetry auto-instrumentation adds tracing to a Flask app
  without changing its code
- What the OpenTelemetry Collector does: receive, batch, and export spans
- How to run Jaeger (all-in-one) in a cluster and read a trace in its UI
- How to spot the slow span in a trace and prove where the time went

## Prerequisites

- A local cluster: `kind` (used here) or minikube
- `kubectl` configured against the cluster
- Docker, to build the two demo images
- `curl` and `jq` for the checks in `scripts/test.sh`
- Exercise 06 (Prometheus) helps: metrics and traces answer different
  questions, and a healthy setup has both

## Why tracing matters

A request to `/checkout` in this exercise touches two services and makes
three downstream calls. When the whole thing takes 900 ms, the web
service's logs say "checkout took 900 ms" and the API's logs say "inventory
lookup took 800 ms" — but nothing connects the two lines, and nothing
shows the 800 ms was one slow database-style call rather than ten fast
ones.

A trace connects them. One trace ID, one timeline: the web span, the
child API span, and inside it the slow span, each with its duration.
You stop guessing which service to blame and start reading a picture.

OpenTelemetry keeps that picture portable. Your app emits spans in the
OTel format, the Collector forwards them, and Jaeger (or Tempo, or a
commercial backend) displays them. Swap the backend later and the app
does not change — that is the whole point of a standard.

## Architecture

```
  curl localhost:8080/checkout
        │
        ▼
  ┌──────────┐  HTTP + trace headers   ┌──────────┐
  │   web    │ ─────────────────────▶  │   api    │
  │  (Flask) │   Service: api:5000     │  (Flask) │
  └────┬─────┘                         └────┬─────┘
       │ spans (OTLP/gRPC :4317)            │ spans
       ▼                                   ▼
  ┌────────────────────┐  OTLP/gRPC   ┌──────────┐
  │  otel-collector    │ ───────────▶ │  Jaeger  │
  │  (batch, export)   │  :14250      │ all-in-one│
  └────────────────────┘              └────┬─────┘
                                           │ UI :16686
                                           ▼
                                     your browser
```

The web service has two routes: `/` (a health page) and `/checkout`
(which calls the API three times: check stock, reserve, confirm). The
API has `/stock/<item>` and deliberately sleeps 0.8 s on one in every
three requests, so some traces show a slow span and some do not — just
like production.

## Steps

### 1. Create the cluster

```bash
kind create cluster --config manifests/kind-config.yaml
```

The kind config maps the Jaeger UI (16686) and the web NodePort (30080)
to the host, so you can reach both from your laptop.

### 2. Build the demo images

```bash
docker build -t lab-web:31 ./app/web
docker build -t lab-api:31 ./app/api
kind load docker-image lab-web:31 lab-api:31 --name lab-tracing
```

`kind load` copies the images into the cluster's nodes. Without it the
pods would try to pull `lab-web:31` from a registry and fail.

### 3. Deploy everything

```bash
./scripts/setup.sh
```

This applies the namespace, the Collector, Jaeger, and both services,
then waits for the Deployments to become available.

### 4. Generate some traffic

```bash
for i in $(seq 1 10); do curl -s http://localhost:8080/checkout >/dev/null; done
```

Ten checkouts, each one a full trace through both services.

### 5. Look at the traces

Open http://localhost:16686, pick service `web`, and click **Find
Traces**. Open one trace and look at the timeline: the `GET /checkout`
span, its child `GET /stock/...` spans, and the slow one (about 800 ms)
standing out from the rest.

### 6. Run the automated checks

```bash
./scripts/test.sh
```

It verifies the pods are running, generates traffic, and asks Jaeger's
API for traces of the `web` service, failing if none come back.

## How the instrumentation works

Neither service contains tracing code. Both Dockerfiles install the
OpenTelemetry distribution and run the app through `opentelemetry-instrument`:

```dockerfile
CMD ["opentelemetry-instrument", "--traces_exporter", "otlp", \
     "--metrics_exporter", "none", "--logs_exporter", "none", \
     "flask", "run", "--host", "0.0.0.0", "--port", "5000"]
```

The Flask and `requests` instrumentations are picked up automatically:
every incoming request becomes a span, and every outgoing `requests`
call becomes a child span carrying the trace context in the
`traceparent` header. The `api` service reads that header and continues
the same trace — that is context propagation, and it is the whole trick.

Two environment variables point the SDK at the Collector:

```yaml
- name: OTEL_EXPORTER_OTLP_ENDPOINT
  value: http://otel-collector.observability.svc.cluster.local:4317
- name: OTEL_SERVICE_NAME
  value: web   # or api
```

The Collector's config (`01-otel-collector.yaml`) is deliberately
small: an OTLP receiver, a batch processor (spans are sent in groups,
not one HTTP call each), and two exporters — OTLP to Jaeger and a
logging exporter so you can see spans arrive with `kubectl logs`.

## Tasks

1. **Find the slow span.** Open a trace in Jaeger and identify which
   span takes ~800 ms. What makes it slow? (Read `app/api/server.py`.)
2. **Add a span attribute.** The web service returns the item name in
   its response. Add it as a span attribute without touching the
   tracing setup — hint: `flask` auto-instrumentation already records
   the route; custom attributes need a few lines with
   `trace.get_current_span()`.
3. **Break the chain.** Change the web service to call the API without
   the `requests` instrumentation (set
   `OTEL_PYTHON_FLASK_EXCLUDED_URLS` is not it — think about which
   library carries the context) and watch the traces split into two.
   Then put it back.
4. **Sample less.** The Collector's batch processor has a `batch`
   section. Add a `probabilistic` sampler at 50% in the Collector
   config and confirm roughly half the traces still arrive.
5. **Keep the trace, drop the backend.** Point the Collector at the
   logging exporter only (comment out the Jaeger exporter) and verify
   spans still appear in the Collector logs. This is the shape you
   want when a backend is down: telemetry should degrade, not crash
   the app.

## Cleanup

```bash
kind delete cluster --name lab-tracing
```

## Going further

- Exercise 06 (Prometheus) + this exercise = the two pillars of
  observability. Add the OTel metrics exporter and scrape the
  Collector's own metrics with Prometheus.
- In production the Collector runs as a DaemonSet (one per node) or a
  Gateway; the Deployment here is the simplest shape for learning.
- Jaeger's all-in-one image is for labs only. For anything real, run
  Jaeger with Elasticsearch or use Grafana Tempo.
- Read the OpenTelemetry concepts docs on traces, spans, and context
  propagation — the vocabulary (trace, span, parent, baggage) is the
  same in every language and backend.
