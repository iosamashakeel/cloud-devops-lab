#!/usr/bin/env python3
"""Log-shipper sidecar: tails the shared log file and "ships"
each new line by printing it with a prefix (in production this
would POST to a log backend instead).

Two details matter for the native-sidecar lifecycle:

1. It touches READY_FILE once it is tailing, so its
   startupProbe can hold the main container back until the
   shipper is actually watching the file. No early log lines
   are missed.
2. On SIGTERM it drains whatever is still in the file before
   exiting. Kubernetes terminates native sidecars *after* the
   main container, so the last lines the app wrote still get
   shipped instead of dying with the pod.
"""

import os
import signal
import sys
import time
from pathlib import Path

LOG_FILE = Path(os.environ.get("LOG_FILE", "/var/log/app/access.log"))
READY_FILE = Path(os.environ.get("READY_FILE", "/tmp/shipper-ready"))

stopping = False


def handle_sigterm(signum, frame) -> None:
    global stopping
    stopping = True


signal.signal(signal.SIGTERM, handle_sigterm)


def ship(line: str) -> None:
    print(f"shipped: {line}", flush=True)


def main() -> int:
    # The app may not have created the file yet; wait for it.
    while not LOG_FILE.exists() and not stopping:
        time.sleep(0.2)

    offset = 0
    READY_FILE.touch()
    print(f"shipper watching {LOG_FILE}", flush=True)

    while True:
        try:
            with LOG_FILE.open(encoding="utf-8") as fh:
                fh.seek(offset)
                lines = fh.readlines()
                offset = fh.tell()
        except FileNotFoundError:
            lines = []

        for line in lines:
            if line.strip():
                ship(line.rstrip("\n"))

        if stopping:
            # One last drain above already ran after SIGTERM,
            # because the loop only checks the flag here.
            print("shipper drained and exiting", flush=True)
            return 0
        time.sleep(0.5)


if __name__ == "__main__":
    sys.exit(main())
