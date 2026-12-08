#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
source ./local-demo-auth.sh
source ./lib/admin-token.sh
load_admin_token

authz="http://127.0.0.1:${NINJAS_AUTHZ_PORT:-8081}"
tokensvc="http://127.0.0.1:${NINJAS_TOKENSVC_PORT:-8082}"
gateway="http://127.0.0.1:${NINJAS_GATEWAY_PORT:-18080}"
resource="/api-catalog-demo/v1/quotes"
id_token="$(local_demo_id_token "http://localhost:${NINJAS_DEX_PORT:-5556}/dex/token")"
if [ -z "$id_token" ]; then
  echo "FAIL: local Dex did not return an ID token" >&2
  exit 1
fi

delegation_id=""
cleanup() {
  local status="$?" code
  trap - EXIT
  if [ -n "$delegation_id" ]; then
    code="$(curl -sS -o /dev/null -w '%{http_code}' -X DELETE \
      -H "Authorization: Bearer $id_token" "$authz/v1/delegations/$delegation_id")" || code="connection error"
    if [ "$code" != 200 ] && [ "$code" != 204 ]; then
      echo "FAIL: could not revoke demo delegation $delegation_id (HTTP $code); revoke it manually or wait for expiry" >&2
      status=1
    else
      echo "OK: demo delegation revoked"
    fi
  fi
  exit "$status"
}
trap cleanup EXIT

delegation="$(curl -fsS -X POST "$authz/v1/delegations/" -H 'Content-Type: application/json' \
  -d "{\"agent_id\":\"api-ninjas-demo-agent\",\"resources\":[\"$resource\"],\"actions\":[\"read\"],\"expires_in_seconds\":300,\"id_token\":\"$id_token\"}")"
delegation_id="$(printf '%s' "$delegation" | python3 -c 'import json,sys; print(json.load(sys.stdin)["delegation"]["id"])')"
agent_secret="$(printf '%s' "$delegation" | python3 -c 'import json,sys; print(json.load(sys.stdin)["agent_secret"])')"
token="$(curl -fsS -X POST "$tokensvc/token" -H 'Content-Type: application/json' \
  -d "{\"delegation_id\":\"$delegation_id\",\"agent_secret\":\"$agent_secret\"}" |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')"

code="$(curl -sS -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$gateway$resource")"
if [ "$code" != 200 ]; then
  echo "FAIL: authorized API request returned HTTP $code (expected 200); check gateway audit and upstream account/key" >&2
  exit 1
fi
echo "OK: authorized API request (HTTP 200)"
code="$(curl -sS -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$gateway/api-catalog-demo/v1/other")"
if [ "$code" != 403 ]; then
  echo "FAIL: out-of-scope request returned HTTP $code (expected 403)" >&2
  exit 1
fi
echo "OK: out-of-scope request (HTTP 403)"
audit="$(curl -fsS -G -H "X-Admin-Token: $ADMIN_TOKEN" --data-urlencode "delegation_id=$delegation_id" \
  --data-urlencode limit=50 "$gateway/v1/audit/")"
if ! printf '%s' "$audit" | python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(not any(e.get("credential_provider")=="openbao" and e.get("credential_ref")=="api-ninjas-key" and e.get("credential_outcome")=="acquired" for e in d["events"]))'; then
  echo "FAIL: audit does not show an acquired OpenBao credential" >&2
  exit 1
fi
echo "OK: audit records acquisition from OpenBao"
