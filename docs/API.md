# Agent Gateway HTTP API Reference

Complete reference for every HTTP API exposed by the four Agent Gateway services, with copy-paste `curl` examples.

> **macOS note:** `demo/docker-compose.yml` binds ports to IPv4 loopback (`127.0.0.1`). The examples below use `http://127.0.0.1:<port>` so they work identically on Linux and macOS (if you use `localhost` on macOS, pass `curl -4`).

## Base URLs & Authentication Summary

| Service | Local Compose URL | Primary Auth Mechanism |
|---|---|---|
| **Gateway (PEP)** | `http://127.0.0.1:8080` (REST), `:8085` (CRM MCP), `:8086` (Emotion MCP) | Agent calls: `Authorization: Bearer <jwt>` or `DPoP <jwt>` · Operator/Admin APIs: `X-Admin-Token: $GATEWAY_ADMIN_TOKEN` |
| **AuthZ** | `http://127.0.0.1:8081` | Delegation create/revoke: OIDC `id_token` / `Authorization: Bearer <id_token>` · Reads: `X-Authz-Read-Token: $AUTHZ_READ_TOKEN` |
| **Token Service** | `http://127.0.0.1:8082` | `delegation_id` + one-time `agent_secret` (optional `DPoP` proof header & RAR `authorization_details`) |
| **Web Console** | `http://127.0.0.1:8083` | Browser OIDC session cookie `Cookie: web_session=<id>` (operator endpoints also require email in `WEB_ADMIN_EMAILS`) |

Load local demo environment variables before running the examples:

```bash
cd demo
set -a && source .env && set +a
export AUTHZ_READ_TOKEN="${AUTHZ_READ_TOKEN:-agent-gateway-demo-authz-read}"
```

---

## Table of Contents

1. [Health Checks](#1-health-checks)
2. [AuthZ Service API (`:8081`)](#2-authz-service-api-8081)
3. [Token Service API (`:8082`)](#3-token-service-api-8082)
4. [Gateway PEP — Governed REST & MCP Calls (`:8080`, `:8085`, `:8086`)](#4-gateway-pep--governed-rest--mcp-calls-8080-8085-8086)
5. [Upstream Credentials API (`:8080` & `:8083`)](#5-upstream-credentials-api-8080--8083)
6. [Approvals, Audit, Revocation & Maintenance (`:8080`)](#6-approvals-audit-revocation--maintenance-8080)
7. [Web Console API (`:8083`)](#7-web-console-api-8083)

---

## 1. Health Checks

Every service exposes an unauthenticated `GET /healthz` endpoint (bypasses rate limits and concurrency shedding):

```bash
curl -s http://127.0.0.1:8080/healthz   # gateway
curl -s http://127.0.0.1:8081/healthz   # authz
curl -s http://127.0.0.1:8082/healthz   # tokensvc
curl -s http://127.0.0.1:8083/healthz   # web console
```

---

## 2. AuthZ Service API (`:8081`)

### Create Delegation — `POST /v1/delegations/`

Creates a human-to-agent delegation. When `OIDC_ISSUER_URL` is configured, pass the human's verified OIDC `id_token`; the delegation binds to the token's `sub`. Returns `delegation`, `token` (initial short-lived JWT), and `agent_secret` (shown **once**).

```bash
curl -s -X POST http://127.0.0.1:8081/v1/delegations/ \
  -H "Content-Type: application/json" \
  -d '{
    "id_token": "'"$ID_TOKEN"'",
    "agent_id": "purchasing-agent",
    "resources": ["/orders", "/orders/*"],
    "actions": ["read", "create"],
    "limits": {
      "spend_per_order": {"type": "currency", "max": 100, "unit": "EUR"}
    },
    "approval_rules": [
      {
        "when": {"resource_pattern": "/orders*", "action_pattern": "delete"},
        "require": true,
        "rationale": "Deleting orders requires human sign-off"
      }
    ],
    "expires_in_seconds": 3600,
    "max_depth": 1
  }' | jq .
```

### List Delegations — `GET /v1/delegations/`

Requires `X-Authz-Read-Token`. Supports query filters: `user`, `agent`, `agent_prefix`, `status` (`active`|`revoked`|`expired`|`all`), `q`, `limit`, `offset`.

```bash
curl -s "http://127.0.0.1:8081/v1/delegations/?status=active&limit=50" \
  -H "X-Authz-Read-Token: $AUTHZ_READ_TOKEN" | jq .
```

### Get Delegation — `GET /v1/delegations/{id}`

```bash
curl -s "http://127.0.0.1:8081/v1/delegations/$DELEGATION_ID" \
  -H "X-Authz-Read-Token: $AUTHZ_READ_TOKEN" | jq .
```

### Revoke Delegation — `DELETE /v1/delegations/{id}`

Immediately revokes the delegation in Postgres and invalidates cached decisions.

```bash
curl -s -X DELETE "http://127.0.0.1:8081/v1/delegations/$DELEGATION_ID" \
  -H "Authorization: Bearer $ID_TOKEN" | jq .
```

### Evaluate Authorization Decision — `POST /v1/check`

Called internally by the gateway PEP (can also be probed directly for policy testing).

```bash
curl -s -X POST http://127.0.0.1:8081/v1/check \
  -H "Content-Type: application/json" \
  -d '{
    "delegation_id": "'"$DELEGATION_ID"'",
    "agent_id": "purchasing-agent",
    "user_id": "alice",
    "resource": "/orders",
    "action": "create",
    "context": {"amount": 250}
  }' | jq .
```

### Validate Candidate OPA Policy — `POST /v1/policy/validate`

Compiles a Rego policy without modifying the active policy file.

```bash
curl -s -X POST http://127.0.0.1:8081/v1/policy/validate \
  -H "Content-Type: application/json" \
  -d '{"rego": "package agentgateway.authz\ndefault allow := false\n"}' | jq .
```

---

## 3. Token Service API (`:8082`)

### Mint Short-Lived Agent JWT — `POST /token`

Exchanges `delegation_id` + `agent_secret` for a short-lived access token (default 5 minutes).

```bash
TOKEN=$(curl -s -X POST http://127.0.0.1:8082/token \
  -H "Content-Type: application/json" \
  -d '{
    "delegation_id": "'"$DELEGATION_ID"'",
    "agent_secret": "'"$AGENT_SECRET"'",
    "ttl_seconds": 300
  }' | jq -r .access_token)
```

### Mint Downscoped Token with RFC 9396 RAR — `POST /token`

Optionally restrict a token to a strict subset of its delegation using `authorization_details` (and optionally bind it to an ephemeral EC key via a `DPoP` proof header — see [DPoP-and-RAR.md](DPoP-and-RAR.md)):

```bash
curl -s -X POST http://127.0.0.1:8082/token \
  -H "Content-Type: application/json" \
  -d '{
    "delegation_id": "'"$DELEGATION_ID"'",
    "agent_secret": "'"$AGENT_SECRET"'",
    "ttl_seconds": 300,
    "authorization_details": [
      {
        "type": "agent_gateway_action",
        "locations": ["/orders"],
        "actions": ["read"]
      }
    ]
  }' | jq .
```

### Exchange Token — `POST /token/exchange`

Exchanges an existing valid agent token for a narrower/re-minted token (supports `DPoP` header and `authorization_details`).

```bash
curl -s -X POST http://127.0.0.1:8082/token/exchange \
  -H "Content-Type: application/json" \
  -d '{
    "subject_token": "'"$TOKEN"'",
    "ttl_seconds": 180
  }' | jq .
```

---

## 4. Gateway PEP — Governed REST & MCP Calls (`:8080`, `:8085`, `:8086`)

### Governed REST API Call

- **Allowed (`200`)**: forwarded to `UPSTREAM_URL` (with any configured upstream credential injected).
- **Held (`202`)**: returns `approval_id` and `action_hash`; retry the exact request after human approval.
- **Denied (`403`)** / **Unauthorized (`401`)** / **Rate-Limited (`429`)**: rejected at the gateway; upstream is never called.

```bash
# Read (GET -> action=read)
curl -i http://127.0.0.1:8080/orders \
  -H "Authorization: Bearer $TOKEN"

# Create (POST -> action=create, body amount evaluated against spend_per_order)
curl -i -X POST http://127.0.0.1:8080/orders \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"order_id": "ORD-101", "amount": 250, "currency": "EUR"}'
```

### Governed MCP Server Calls (Streamable HTTP JSON-RPC)

The gateway parses JSON-RPC bodies so `tools/list` is filtered to permitted tools and `tools/call` authorizes against `params.name` and `params.arguments`:

```bash
# Discover tools (action=list)
curl -s -X POST http://127.0.0.1:8085/mcp \
  -H "Authorization: Bearer $MCP_TOKEN" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}' | jq .

# Invoke a tool (action=list_customers)
curl -s -X POST http://127.0.0.1:8085/mcp \
  -H "Authorization: Bearer $MCP_TOKEN" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_customers","arguments":{}}}' | jq .
```

### MCP One Ring OAuth Discovery (on OAuth-enabled MCP PEPs)

```bash
curl -s http://127.0.0.1:8085/.well-known/oauth-protected-resource | jq .
curl -s http://127.0.0.1:8085/.well-known/oauth-authorization-server | jq .
```

---

## 5. Upstream Credentials API (`:8080` & `:8083`)

Manage write-only upstream API keys, Bearer tokens, HTTP Basic credentials, and custom header secrets for REST APIs and MCP servers. **Raw `secret_value` is never returned by any endpoint.**

- **Gateway Admin API** (`:8080`): requires `X-Admin-Token: $GATEWAY_ADMIN_TOKEN`.
- **Console API** (`:8083`): identical JSON payloads at `/api/credentials` and `/api/credentials/{id}`, authenticated with an operator session cookie (`Cookie: web_session=<id>`).

### Store or Rotate an Upstream Credential — `POST /v1/credentials/`

- `injection.type`: `api_key` (default header `X-API-Key`), `bearer` (`Authorization: Bearer `), `basic` (`Authorization: Basic `), or `custom`.
- `agent_id`: `*` (all authorized agents on this resource) or a specific agent ID override.
- `secret_value`: required on create; omit or leave empty on update to modify metadata/expiry without changing the stored secret.
- `expires_at`: optional RFC 3339 timestamp.

```bash
# Store an API key for a REST API (/api-refunds)
curl -s -X POST http://127.0.0.1:8080/v1/credentials/ \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "resource": "/api-refunds",
    "agent_id": "*",
    "upstream_name": "refunds",
    "kind": "api",
    "credential_ref": "refunds-prod-key",
    "injection": {"type": "api_key", "header": "X-API-Key"},
    "secret_value": "your-upstream-api-key"
  }' | jq .

# Store a Bearer token for an MCP server (/mcp-emotion)
curl -s -X POST http://127.0.0.1:8080/v1/credentials/ \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "resource": "/mcp-emotion",
    "agent_id": "*",
    "upstream_name": "emotion",
    "kind": "mcp",
    "injection": {"type": "bearer"},
    "secret_value": "your-mcp-bearer-token"
  }' | jq .
```

### List Stored Credential Metadata — `GET /v1/credentials/`

Optional `?resource=/mcp-emotion` filter. Returns `has_secret: true` and metadata only (never secrets).

```bash
curl -s "http://127.0.0.1:8080/v1/credentials/" \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" | jq .

curl -s "http://127.0.0.1:8080/v1/credentials/?resource=%2Fmcp-emotion" \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" | jq .
```

### Delete a Credential by ID — `DELETE /v1/credentials/{id}`

```bash
curl -s -X DELETE "http://127.0.0.1:8080/v1/credentials/$CRED_ID" \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" | jq .
```

### Delete All Credentials for a Resource — `DELETE /v1/credentials/?resource=...`

```bash
curl -s -X DELETE "http://127.0.0.1:8080/v1/credentials/?resource=%2Fapi-refunds" \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" | jq .
```

### Credential Providers Health — `GET /v1/credentials/health`

Reports health of `console-store` and any configured file-based `CredentialProvider` plugins.

```bash
curl -s http://127.0.0.1:8080/v1/credentials/health \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" | jq .
```

---

## 6. Approvals, Audit, Revocation & Maintenance (`:8080`)

All operator endpoints on the gateway require `X-Admin-Token: $GATEWAY_ADMIN_TOKEN`.

### List Pending Approvals — `GET /v1/approvals/`

```bash
curl -s http://127.0.0.1:8080/v1/approvals/ \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" | jq .
```

### Approve or Deny a Held Action — `POST /v1/approvals/`

`approver_id` must match the delegating user's subject unless `APPROVAL_ENFORCE_APPROVER=false`.

```bash
curl -s -X POST http://127.0.0.1:8080/v1/approvals/ \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "approval_id": "'"$APPROVAL_ID"'",
    "approver_id": "alice",
    "approved": true
  }' | jq .
```

### Query Audit Trail — `GET /v1/audit/`

Supports query parameters: `outcome` (`allow`|`approval_required`|`deny`|`error`), `resource`, `tool`, `action`, `agent_id`, `user_id`, `delegation_id`, `q`, `limit`.

```bash
curl -s "http://127.0.0.1:8080/v1/audit/?outcome=allow&limit=25" \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" | jq .
```

### Revoke an Individual Token by `jti` — `POST /v1/tokens/revoke`

Requires Redis (`REDIS_URL`). Immediately blocks the specific JWT before expiry.

```bash
curl -s -X POST http://127.0.0.1:8080/v1/tokens/revoke \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jti": "'"$TOKEN_JTI"'", "ttl_seconds": 600}' | jq .
```

### Maintenance Traffic Pause / Resume — `/v1/maintenance/*`

Used during atomic database restores to temporarily hold external traffic (`503`).

```bash
curl -s http://127.0.0.1:8080/v1/maintenance/status -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" | jq .
curl -s -X POST http://127.0.0.1:8080/v1/maintenance/pause -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" \
  -H "Content-Type: application/json" -d '{"note":"maintenance window"}' | jq .
curl -s -X POST http://127.0.0.1:8080/v1/maintenance/resume -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" | jq .
```

---

## 7. Web Console API (`:8083`)

The Console (`web`) proxies browser requests to AuthZ, TokenSvc, and Gateway under one origin. Authenticated endpoints require `Cookie: web_session=<id>` (obtained via OIDC sign-in at `/oidc/login`); operator endpoints additionally require the signed-in email to be allowlisted in `WEB_ADMIN_EMAILS`.

| Method & Path | Access | Description |
|---|---|---|
| `GET /api/config` | Public | Console metadata (OIDC enabled, demo mode, public console flag) |
| `GET /api/whoami` | Session | Signed-in user claims and `operator` status |
| `POST /api/signout` | Session | Ends the browser session |
| `GET /api/delegations` | Session | List delegations (supports `status`, `agent`, `q`, `limit`, `offset`) |
| `POST /api/delegations` | Session | Create a delegation bound to the verified session identity |
| `POST /api/delegations/{id}/revoke` | Session | Revoke a delegation |
| `GET /api/approvals` | Session | List pending approvals |
| `POST /api/approvals/{id}/decision` | Session | Approve or deny a pending approval |
| `POST /api/tokens` | Session | Mint a short-lived token (Console Endpoint Tester) |
| `POST /api/gateway/call` | Session | Execute a governed test request from the Console |
| `GET /api/upstreams` | Operator | List protected REST APIs and MCP servers + PEP/upstream health |
| `POST /api/upstreams` | Operator | Provision or update a protected REST API or MCP server |
| `POST /api/upstreams/discover` | Operator | Probe an MCP server's `tools/list` catalogue |
| `DELETE /api/upstreams/{name}?kind=api\|mcp` | Operator | Remove a managed upstream and clean up its stored credentials |
| `GET /api/credentials` | Operator | List stored upstream credential metadata (no secrets; optional `?resource=...`) |
| `POST /api/credentials` | Operator | Store or rotate an upstream credential (write-only) |
| `DELETE /api/credentials/{id}` | Operator | Remove a stored upstream credential by ID |
| `DELETE /api/credentials?resource=...` | Operator | Remove all stored credentials for a resource |
| `GET /api/audit` | Operator | Query tenant audit events |
| `GET /api/notifications` · `POST /api/notifications` | Operator | Read/update Telegram approval notification config |
| `GET /api/backup/download` · `POST /api/backup/preview` · `POST /api/backup/restore` | Operator | Export, inspect, and atomically restore tenant backups |
| `GET /api/policy` · `PUT /api/policy` · `POST /api/policy/probe` | Demo UI (+ Session for writes) | Policy Playground endpoints (when `DEMO_UI=1`) |

Example operator call using a browser session cookie:

```bash
curl -s http://127.0.0.1:8083/api/upstreams \
  -H "Cookie: web_session=$WEB_SESSION" | jq .

curl -s http://127.0.0.1:8083/api/credentials \
  -H "Cookie: web_session=$WEB_SESSION" | jq .
```
