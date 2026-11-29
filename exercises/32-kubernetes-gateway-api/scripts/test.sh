#!/usr/bin/env bash
# Smoke-test the Gateway API lab. Expects the Envoy proxy Service to be
# port-forwarded to localhost:8080 (see the end of setup.sh).
set -euo pipefail

BASE="${BASE_URL:-http://localhost:8080}"

fail() { echo "FAIL: $*" >&2; exit 1; }

echo "==> Default route should mostly return v1 ..."
v1=0; v2=0
for _ in $(seq 1 20); do
  ver="$(curl -s "$BASE/" | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')"
  case "$ver" in
    v1) v1=$((v1 + 1)) ;;
    v2) v2=$((v2 + 1)) ;;
    *) fail "unexpected version '$ver' on /" ;;
  esac
done
echo "    / returned v1 x$v1, v2 x$v2 (canary split, expect roughly 18/2)"
[ "$v1" -gt 0 ] || fail "canary never returned v1"
[ "$v2" -gt 0 ] || fail "canary never returned v2"

echo "==> Header routing: X-Version: v2 must always return v2 ..."
for _ in $(seq 1 3); do
  ver="$(curl -s -H "X-Version: v2" "$BASE/" | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')"
  [ "$ver" = "v2" ] || fail "header route returned '$ver', expected v2"
done
echo "    ok"

echo "==> Path routing: /api/* must always return v2 ..."
ver="$(curl -s "$BASE/api/status" | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')"
[ "$ver" = "v2" ] || fail "/api route returned '$ver', expected v2"
echo "    ok"

echo
echo "All Gateway API checks passed."
