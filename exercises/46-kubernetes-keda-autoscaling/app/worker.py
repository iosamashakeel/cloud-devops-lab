"""Queue worker for the KEDA lab.

Blocks on a Redis list (BLPOP), "processes" each job by
sleeping PROCESS_SECONDS, and logs start/finish with the pod
name so the spread of work across replicas is visible in
`kubectl logs`. KEDA scales this Deployment on the length of
the same list, down to zero when it is empty.
"""

import os
import socket
import time

import redis


def main() -> None:
    host = os.environ.get("REDIS_HOST", "redis")
    port = int(os.environ.get("REDIS_PORT", "6379"))
    queue = os.environ.get("QUEUE_NAME", "jobs")
    process_seconds = float(os.environ.get("PROCESS_SECONDS", "5"))
    pod = socket.gethostname()

    client = redis.Redis(host=host, port=port, decode_responses=True)
    # Fail fast at startup if Redis is unreachable, rather than
    # crash-looping inside BLPOP with a less clear error.
    client.ping()
    print(f"[{pod}] ready, waiting on list '{queue}'", flush=True)

    while True:
        # BLPOP with a timeout so the loop stays responsive to
        # SIGTERM between jobs; a blocked pop would delay pod
        # termination until the grace period expires.
        item = client.blpop(queue, timeout=5)
        if item is None:
            continue
        _, job = item
        print(f"[{pod}] picked up {job}", flush=True)
        time.sleep(process_seconds)
        print(f"[{pod}] finished {job}", flush=True)


if __name__ == "__main__":
    main()
