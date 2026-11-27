FROM python:3.12-slim

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY server.py .

ENV FLASK_APP=server.py
EXPOSE 5000

CMD ["opentelemetry-instrument", "--traces_exporter", "otlp", \
     "--metrics_exporter", "none", "--logs_exporter", "none", \
     "flask", "run", "--host", "0.0.0.0", "--port", "5000"]
