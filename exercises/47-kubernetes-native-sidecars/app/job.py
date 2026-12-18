#!/usr/bin/env python3
"""Batch job main container: writes a few log lines, then exits.

Paired with the shipper as a native sidecar this Job completes.
With an old-style sidecar (a second regular container) it never
would: the shipper keeps running forever, so the pod never
reaches Succeeded and the Job hangs. That hang was the classic
sidecar problem native sidecars were built to fix.
"""

import os
import time
from pathlib import Path

LOG_FILE = Path(os.environ.get("LOG_FILE", "/var/log/app/access.log"))


def log_line(message: str) -> None:
    LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
    stamp = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    with LOG_FILE.open("a", encoding="utf-8") as fh:
        fh.write(f"{stamp} {message}\n")
        fh.flush()


if __name__ == "__main__":
    for i in range(1, 6):
        log_line(f"batch step {i}/5 done")
        print(f"step {i}/5 done", flush=True)
        time.sleep(2)
    log_line("batch finished")
    print("batch finished, exiting", flush=True)
