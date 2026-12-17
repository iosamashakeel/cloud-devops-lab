FROM python:3.12-slim

WORKDIR /app

# Only dependency is the Redis client; pin it so rebuilds are
# reproducible.
RUN pip install --no-cache-dir redis==5.2.1

COPY worker.py .

# Run unprivileged; the worker needs no filesystem writes.
USER 65534:65534

CMD ["python", "-u", "worker.py"]
