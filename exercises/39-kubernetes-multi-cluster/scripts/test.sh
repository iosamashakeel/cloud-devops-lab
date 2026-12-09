#!/usr/bin/env bash
# Verify both clusters serve traffic and report different names.
# Run from the exercise root, after ./scripts/setup.sh.
set -euo pipefail

fail=0

check() {
  local port="$1" expected="$2"
  echo "== Checking http://localhost:$port (expect cluster $expected) =="
  body="$(curl -fsS "http://localhost:$port/")"
  echo "$body"
  cluster="$(echo "$body" | python3 -c 'import json,sys; print(json.load(sys.stdin)["cluster"])')"
  if [ "$cluster" = "$expected" ]; then
    echo "OK: cluster is $expected"
  else
    echo "FAIL: expected $expected, got $cluster"
    fail=1
  fi
  curl -fsS "http://localhost:$port/healthz" >/dev/null
  echo "OK: /healthz responds"
  echo
}

check 8080 eu-central
check 8081 us-east

if [ "$fail" -eq 0 ]; then
  echo "All checks passed: two clusters, two different answers."
else
  echo "Some checks failed."
  exit 1
fi
