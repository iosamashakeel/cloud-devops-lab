FROM python:3.12-slim

ARG APP_VERSION=1.0.0
ENV APP_VERSION=${APP_VERSION}

WORKDIR /app
COPY server.py .

USER 10001
EXPOSE 8080
CMD ["python3", "server.py"]
