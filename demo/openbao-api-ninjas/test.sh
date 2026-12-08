#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
source ./local-demo-auth.sh

project="${NINJAS_TEST_PROJECT:-openbao-ninjas-test}"
export OPENBAO_CACHE_TTL=3s
compose() {
  docker compose --project-directory . -p "$project" \
    -f openbao-api-ninjas/test-compose.yml -f openbao-api-ninjas/compose.yml "$@"
}
assert_code() {
  if [ "$1" != "$2" ]; then
    echo "FAIL: $3: expected HTTP $1, got $2" >&2
    exit 1
  fi
  echo "OK: $3 (HTTP $2)"
}
put_fixture_key() {
  printf '{"value":"%s"}' "$1" |
    compose exec -T bao-ninjas bao kv put -mount=secret gateway/api-ninjas - >/dev/null
}

compose up -d --build --wait gateway-api-catalog-demo tokensvc
put_fixture_key credential-demo-key

id_token="$(local_demo_id_token "http://localhost:${NINJAS_DEX_PORT:-15556}/dex/token")"
if [ -z "$id_token" ]; then
  echo "Local Dex did not return an ID token" >&2
  exit 1
fi
delegation="$(curl -fsS -X POST "http://127.0.0.1:${NINJAS_AUTHZ_PORT:-18081}/v1/delegations/" \
  -H 'Content-Type: application/json' \
  -d "{\"agent_id\":\"api-ninjas-demo-agent\",\"resources\":[\"/api-catalog-demo/v1/quotes\"],\"actions\":[\"read\"],\"expires_in_seconds\":300,\"id_token\":\"$id_token\"}")"
delegation_id="$(printf '%s' "$delegation" | python3 -c 'import json,sys; print(json.load(sys.stdin)["delegation"]["id"])')"
provider_stopped=0
cleanup() {
  local status="$?" code
  trap - EXIT
  if [ "$provider_stopped" = 1 ]; then
    compose start bao-ninjas-provider >&2 || { echo "FAIL: restore provider manually" >&2; status=1; }
  fi
  code="$(curl -sS -o /dev/null -w '%{http_code}' -X DELETE -H "Authorization: Bearer $id_token" \
    "http://127.0.0.1:${NINJAS_AUTHZ_PORT:-18081}/v1/delegations/$delegation_id")" || code="connection error"
  if [ "$code" != 200 ] && [ "$code" != 204 ]; then
    echo "FAIL: could not revoke test delegation $delegation_id (HTTP $code)" >&2
    status=1
  fi
  exit "$status"
}
trap cleanup EXIT
agent_secret="$(printf '%s' "$delegation" | python3 -c 'import json,sys; print(json.load(sys.stdin)["agent_secret"])')"
token="$(curl -fsS -X POST "http://127.0.0.1:${NINJAS_TOKENSVC_PORT:-18082}/token" \
  -H 'Content-Type: application/json' \
  -d "{\"delegation_id\":\"$delegation_id\",\"agent_secret\":\"$agent_secret\"}" |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')"
gateway="http://127.0.0.1:${NINJAS_GATEWAY_PORT:-18080}"
url="$gateway/api-catalog-demo/v1/quotes"

assert_code 401 "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${NINJAS_UPSTREAM_PORT:-18095}/v1/quotes")" "direct upstream without key"
result="$(curl -s -w '\n%{http_code}' -H "Authorization: Bearer $token" -H 'X-Api-Key: spoofed' "$url")"
assert_code 200 "$(printf '%s' "$result" | tail -n 1)" "OpenBao credential injected into catalog gateway"
if printf '%s' "$result" | grep -q 'credential-demo-key'; then
  echo "FAIL: response contains the fixture key" >&2
  exit 1
fi
assert_code 403 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$gateway/api-catalog-demo/v1/other")" "out-of-scope request"
audit="$(curl -fsS -G -H 'X-Admin-Token: local-demo-only-admin-token' \
  --data-urlencode "delegation_id=$delegation_id" --data-urlencode limit=50 "$gateway/v1/audit/")"
if ! printf '%s' "$audit" | python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(not any(e.get("credential_provider")=="openbao" and e.get("credential_ref")=="api-ninjas-key" and e.get("credential_outcome")=="acquired" for e in d["events"]))'; then
  echo "FAIL: audit does not show the OpenBao credential" >&2
  exit 1
fi
if printf '%s' "$audit" | grep -q 'credential-demo-key'; then
  echo "FAIL: audit contains the fixture key" >&2
  exit 1
fi
echo "OK: audit identifies OpenBao without the fixture key"

ADMIN_TOKEN=local-demo-only-admin-token \
  NINJAS_AUTHZ_PORT="${NINJAS_AUTHZ_PORT:-18081}" \
  NINJAS_TOKENSVC_PORT="${NINJAS_TOKENSVC_PORT:-18082}" \
  NINJAS_DEX_PORT="${NINJAS_DEX_PORT:-15556}" \
  bash openbao-api-ninjas/check.sh

assert_code 200 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$url")" "cache warmed"
put_fixture_key rotated-demo-key
assert_code 200 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$url")" "cached key used before TTL expiry"
sleep 3.2
assert_code 401 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$url")" "rotated key fetched after TTL expiry"
put_fixture_key credential-demo-key
assert_code 401 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$url")" "rotated key remains cached before expiry"
sleep 3.2
assert_code 200 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$url")" "restored key fetched after TTL expiry"
export OPENBAO_CACHE_TTL=0
provider_stopped=1
compose up -d --no-deps --force-recreate bao-ninjas-provider >/dev/null
provider_stopped=0
for _ in {1..20}; do
  if [ "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$url")" = 200 ]; then
    break
  fi
  sleep 1
done
put_fixture_key rotated-demo-key
assert_code 401 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$url")" "zero TTL fetches rotated key immediately"
put_fixture_key credential-demo-key
assert_code 200 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$url")" "zero TTL fetches restored key immediately"
provider_stopped=1
compose stop bao-ninjas-provider >/dev/null
assert_code 503 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$url")" "provider outage fails closed"
compose start bao-ninjas-provider >/dev/null
provider_stopped=0
for _ in {1..20}; do
  if [ "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$url")" = 200 ]; then
    echo "OK: provider recovery (HTTP 200)"
    exit 0
  fi
  sleep 1
done
echo "FAIL: provider did not recover" >&2
exit 1
