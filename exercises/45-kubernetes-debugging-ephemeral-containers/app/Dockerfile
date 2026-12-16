# Distroless Python: the interpreter and its libraries, nothing
# else. No shell, no ls, no package manager - kubectl exec has
# nothing to run, which is exactly the point of this exercise.
# The image entrypoint is already `python3`, so CMD is just the
# script path.
FROM gcr.io/distroless/python3-debian12:nonroot

WORKDIR /app
COPY server.py /app/server.py

EXPOSE 8080
CMD ["/app/server.py"]
