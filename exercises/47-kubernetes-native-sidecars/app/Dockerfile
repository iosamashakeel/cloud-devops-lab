# One image, three entrypoints: server.py (main container),
# shipper.py (native sidecar), job.py (batch main container).
# The manifests pick which one runs via `command:`.
FROM python:3.12-slim

WORKDIR /app
COPY server.py shipper.py job.py /app/

RUN useradd --uid 10001 --no-create-home appuser
USER 10001

EXPOSE 8080
CMD ["python3", "/app/server.py"]
