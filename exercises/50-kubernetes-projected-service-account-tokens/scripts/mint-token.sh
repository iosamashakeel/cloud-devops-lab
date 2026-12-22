#!/usr/bin/env bash
# Mint a token for the same service account from the outside,
# the way a CI job or a debugging session would. Compare its
# claims with the pod's projected token: same subject, but the
# audience and lifetime are whatever you ask for here.
set -euo pipefail

AUDIENCE="${1:-payments-api}"
DURATION="${2:-10m}"

token=$(kubectl create token api-client -n token-lab \
  --audience "$AUDIENCE" --duration "$DURATION")

# Decode the payload only; never print the token itself.
python3 - "$token" <<'PY'
import base64, json, sys
payload = sys.argv[1].split(".")[1]
payload += "=" * (-len(payload) % 4)
print(json.dumps(json.loads(base64.urlsafe_b64decode(payload)), indent=2))
PY
