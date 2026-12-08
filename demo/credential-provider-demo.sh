#!/usr/bin/env bash
set -euo pipefail

demo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$demo_dir"
source ./local-demo-auth.sh
source ./lib/admin-token.sh
source ./lib/engine.sh
load_admin_token

provider="${1:?Usage: bash credential-provider-demo.sh mock|openbao}"
case "$provider" in
  mock) provider_id=demo-mock ;;
  openbao) provider_id=demo-openbao ;;
  *) echo "Expected mock or openbao" >&2; exit 1 ;;
esac
gateway="http://127.0.0.1:${GATEWAY_HOST_PORT:-8080}"
assert_code() {
  if [ "$1" != "$2" ]; then
    echo "FAIL: $3: expected HTTP $1, got $2" >&2
    exit 1
  fi
  echo "OK: $3 (HTTP $2)"
}
curl -fsS -H "X-Admin-Token: $ADMIN_TOKEN" "$gateway/v1/credentials/health" >/dev/null
id_token="$(local_demo_id_token)"
if [ -z "$id_token" ]; then
  echo "Local Dex did not return an ID token" >&2
  exit 1
fi
delegation="$(curl -fsS -X POST http://127.0.0.1:8081/v1/delegations/ \
  -H 'Content-Type: application/json' \
  -d "{\"agent_id\":\"credential-demo-agent\",\"resources\":[\"/credential-demo\"],\"actions\":[\"read\"],\"expires_in_seconds\":300,\"id_token\":\"$id_token\"}")"
delegation_id="$(printf '%s' "$delegation" | python3 -c 'import json,sys; print(json.load(sys.stdin)["delegation"]["id"])')"
agent_secret="$(printf '%s' "$delegation" | python3 -c 'import json,sys; print(json.load(sys.stdin)["agent_secret"])')"
token="$(curl -fsS -X POST http://127.0.0.1:8082/token -H 'Content-Type: application/json' \
  -d "{\"delegation_id\":\"$delegation_id\",\"agent_secret\":\"$agent_secret\"}" |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')"
assert_code 401 "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8095/credential-demo)" "direct upstream without key"
result="$(curl -s -w '\n%{http_code}' -H "Authorization: Bearer $token" -H 'X-API-Key: spoofed' "$gateway/credential-demo")"
assert_code 200 "$(printf '%s' "$result" | tail -n 1)" "$provider gateway injection"
if printf '%s' "$result" | grep -q 'credential-demo-key'; then
  echo "FAIL: response contains upstream secret" >&2
  exit 1
fi
assert_code 403 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$gateway/credential-demo/not-authorized")" "out-of-scope call"
audit="$(curl -fsS -G -H "X-Admin-Token: $ADMIN_TOKEN" --data-urlencode "delegation_id=$delegation_id" --data-urlencode limit=50 "$gateway/v1/audit/")"
if ! printf '%s' "$audit" | python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(sys.stdin); sys.exit(not any(e.get("credential_provider")==p and e.get("credential_outcome")=="acquired" for e in d["events"]))' "$provider_id"; then
  echo "FAIL: audit does not identify $provider_id; check active credential configuration" >&2
  exit 1
fi
if printf '%s' "$audit" | grep -q 'credential-demo-key'; then
  echo "FAIL: audit contains upstream secret" >&2
  exit 1
fi
echo "OK: audit records $provider_id without the upstream secret"

if [ "$provider" = openbao ]; then
  : "${CREDENTIAL_DEMO_IMAGE:?Set CREDENTIAL_DEMO_IMAGE to the gateway test image}"
  export CREDENTIAL_DEMO_CONFIG=./credential-provider/openbao.json
  demo_compose() { compose -f docker-compose.yml -f docker-compose.credentials.yml "$@"; }
  key_changed=0
  provider_stopped=0
  restore() {
    if [ "$provider_stopped" = 1 ]; then
      demo_compose start credential-provider >&2 || echo "FAIL: restore provider manually" >&2
    fi
    if [ "$key_changed" = 1 ]; then
      demo_compose exec -T openbao env BAO_ADDR=http://127.0.0.1:8200 BAO_TOKEN=credential-demo-root \
        bao kv put -mount=secret gateway/search value=credential-demo-key >/dev/null || echo "FAIL: restore demo key manually" >&2
    fi
  }
  trap restore EXIT
  key_changed=1
  demo_compose exec -T openbao env BAO_ADDR=http://127.0.0.1:8200 BAO_TOKEN=credential-demo-root \
    bao kv put -mount=secret gateway/search value=rotated-demo-key >/dev/null
  assert_code 401 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$gateway/credential-demo")" "rotated key fetched immediately"
  demo_compose exec -T openbao env BAO_ADDR=http://127.0.0.1:8200 BAO_TOKEN=credential-demo-root \
    bao kv put -mount=secret gateway/search value=credential-demo-key >/dev/null
  key_changed=0
  assert_code 200 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$gateway/credential-demo")" "restored key fetched immediately"
  provider_stopped=1
  demo_compose stop credential-provider >/dev/null
  assert_code 503 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$gateway/credential-demo")" "unavailable provider fails closed"
  demo_compose start credential-provider >/dev/null
  provider_stopped=0
  for _ in {1..20}; do
    if curl -fsS -H "X-Admin-Token: $ADMIN_TOKEN" "$gateway/v1/credentials/health" >/dev/null 2>&1; then
      break
    fi
    sleep 1
  done
  assert_code 200 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$gateway/credential-demo")" "provider recovery"
fi
