FROM python:3.12-slim

WORKDIR /app
COPY server.py .

USER 10001
EXPOSE 8080
# Exec form, so python is PID 1 and receives SIGTERM directly.
# A shell-form CMD would put /bin/sh in front and the signal
# might never reach the app.
CMD ["python3", "server.py"]
