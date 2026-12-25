# Upstream Credentials & Pluggable Credential Broker

Agent Gateway lets AI agents call protected REST APIs and MCP servers **without ever receiving, storing, or managing upstream API keys, OAuth tokens, or Basic credentials**.

> **Core design principle:** The gateway owns the credential lifecycle; the agent owns only its delegated authority.

---

## 1. How It Works

Every request follows the same enforcement order:

1. **Authenticate & Rate Limit**: The gateway verifies the agent's delegation-scoped JWT / DPoP / SPIFFE identity, checks Redis `jti` revocation, and applies multi-layer GCRA rate limits.
2. **Authorize (`authz /v1/check`)**: AuthZ evaluates the delegation's scope, expiry, revocation, and policy rules (`ALLOW`, `REQUIRE-APPROVAL`, `DENY`).
3. **Human Approval (when required)**: Held actions return `HTTP 202` **before** any upstream credential is acquired. Retrying after a human approves re-checks AuthZ and consumes the single-use approval.
4. **Resolve & Acquire Credential**: Strictly *after* authorization and approval succeed, the gateway resolves the credential for the canonical governed path:
   - First checking any static pluggable provider routes configured via `CREDENTIALS_*_PATH` (`mock`, or `external` in gateway builds that include the adapter).
   - Otherwise checking the **Console-managed credential store** (`console-store`) for the governed path (e.g., `/mcp`, `/mcp-emotion`, `/api-refunds`), preferring an exact `agent_id` override over the wildcard `*` entry.
5. **Strip & Inject**: Agent-supplied authentication headers (`Authorization`, `Proxy-Authorization`, `X-API-Key`, `DPoP`) and spoofed identity headers are **unconditionally stripped** before upstream forwarding (`gateway >= 1.0.40`) — even on routes with no configured upstream credential — so delegated Agent Gateway JWTs are never forwarded upstream. When a credential is configured for the route, any custom target header is also stripped and the gateway injects the upstream credential using the trusted `InjectionConfig`.
6. **Forward, Scrub & Audit**: The request is forwarded upstream, echoed authentication headers (`Authorization`, `Proxy-Authorization`, `X-API-Key`, `DPoP`, plus any custom injected header) are unconditionally stripped from the upstream response, secret bytes are zeroed in memory, and the audit event records only `credential_provider`, `credential_ref`, and `credential_outcome` — **never** secret material.

---

## 2. Managing Upstream Credentials in the Web Console

Operators (signed-in users allowlisted in `WEB_ADMIN_EMAILS`) can store, rotate, and delete credentials for **both REST APIs and MCP servers** directly from the Web Console with **no pod restarts required**.

### Option A — From the Protected APIs & MCP Servers Table

1. Open the **Protected APIs & MCP Servers** section in the Console (`http://localhost:8083` or your tenant Console URL).
2. On any row (including default `/mcp`, `/mcp-*`, and `/api-*`), click the pill in the **Credential** column (`+ Add key` or `🔑 API Key` / `🔑 Bearer`) or choose **Actions ▾ → 🔑 Credentials**.
3. In the **Upstream Credentials** panel:
   - **Auth Type**: Choose `API Key Header` (defaults to `X-API-Key`), `Bearer Token` (defaults to `Authorization: Bearer `), `HTTP Basic Auth` (defaults to `Authorization: Basic `), or `Custom Header`.
   - **Header Name & Value Prefix**: Pre-filled from Auth Type and editable (reserved gateway/hop-by-hop headers like `Host`, `X-Auth-User`, `X-Admin-Token` are rejected).
   - **Agent Scope**: Leave as `*` to apply to all authorized agents calling this upstream, or enter a specific `agent_id` (e.g., `billing-bot`) to give that agent its own upstream credential.
   - **Audit Reference (optional)**: Human-readable label recorded in audit logs (auto-generated as `console:<resource>:<agent_id>` if omitted).
   - **Expires At (optional)**: Optional timestamp after which the gateway fails closed (`HTTP 502`) until the credential is rotated.
   - **Secret Value**: Write-only password field. Secrets are **never** shown again after saving.
4. Click **Save Credential**. The credential takes effect immediately across all gateway PEPs sharing the tenant Postgres database.
5. To **rotate** a credential, click **Rotate / Edit** on an existing row, paste the new secret, and save. To update only headers, reference, or expiry without changing the stored secret, leave **Secret Value** blank and save.
6. To **remove** a credential, click **Remove**. Injection stops immediately. Deleting a managed upstream from the Console also cleans up its stored credentials automatically.

### Option B — During Onboarding Wizard (Step 1)

When adding a new REST API or MCP server via **+ Protect API or MCP Server (Wizard)**, expand **Upstream Credential (Optional · Write-Only)** in Step 1, select an **Upstream Auth Type**, enter the header/scope/secret, and complete the wizard. The credential is stored automatically right after the upstream is provisioned.

---

## 3. Pluggable Credential Providers (File-Based / External Brokers)

For environments that fetch credentials from external secret managers or local demonstration configs, the gateway also supports pluggable `CredentialProvider` plugins configured via JSON files:

| Environment Variable | Default | Description |
|---|---|---|
| `CREDENTIALS_CONFIG_PATH` | *(empty)* | Combined JSON file containing `credential_providers` and `credential_routing` |
| `CREDENTIALS_PROVIDERS_PATH` | *(empty)* | JSON file containing `credential_providers` |
| `CREDENTIALS_ROUTES_PATH` | *(empty)* | JSON file containing `credential_routing` |
| `CREDENTIALS_ENVIRONMENT` | `local` | Environment label passed in `CredentialRequest.Environment` |
| `CREDENTIALS_ALLOW_PRIVATE_UPSTREAMS` | `false` | Allows loopback/private/RFC1918 route upstreams (for local Docker/dev demos only) |
| `CREDENTIALS_ENCRYPTION_KEY` | *(empty)* | Optional 32-byte key (64-char hex or base64) enabling **AES-256-GCM** encryption at rest (`enc:v1:`) for Console-stored secrets in Postgres |

If a static route in `CREDENTIALS_*_PATH` matches a request path, it takes precedence over the Console credential store. If neither matches, the request is forwarded without injecting an upstream credential (existing unauthenticated upstreams continue to work unchanged).

### External providers over a Unix socket

The `external` adapter is available in the signed default Compose gateway
image `1.0.39`. With a gateway build that includes the adapter, an
independently deployed provider can be selected without rebuilding the gateway.

```json
{
  "credential_providers": [
    {
      "id": "my-provider",
      "type": "external",
      "config": {"socket": "/run/credential-provider/provider.sock"}
    }
  ],
  "credential_routing": [
    {
      "resource": "/api/search",
      "upstream": "https://search.example.com",
      "credential_provider": "my-provider",
      "credential_reference": "search-key",
      "injection": {"type": "api_key", "header": "X-API-Key"}
    }
  ]
}
```

Save the combined file on the gateway host, mount it read-only into the
gateway container, and set `CREDENTIALS_CONFIG_PATH` to its **container**
path. Deploy a provider implementing the protocol below and mount its socket
directory at the same path specified in `config.socket`. The provider maps the
route's `credential_reference` to its store; it is not automatically an
OpenBao path. `credential_provider` in the route must match the provider's
`id`. The `resource` is the canonical governed path, and the trusted route
chooses the upstream and injection. Private or loopback upstreams are
rejected by default; `CREDENTIALS_ALLOW_PRIVATE_UPSTREAMS=true` is for the
local demo only.

Configuration is loaded on gateway startup: recreate or restart the gateway
after changing the JSON or adding a provider. The provider's
`GET /v1/health` over the socket
must return `204`. `POST /v1/credential` receives a JSON object with verified
`provider_id`, `credential_reference`, `agent_id`, `user_id`, `delegation_id`,
`resource`, `action` and optional `audience`, `scopes`, `environment`,
`request_id`. A successful response is `200` with
`{"type":"api_key","value":"BASE64"}`, where `value` is base64-encoded
credential bytes and optional `expires_at` is an RFC 3339 timestamp. Supported
types are `api_key`, `bearer`, `basic` and `custom`. `404` means not found;
other errors fail closed. Responses are capped at 64 KiB, redirects are not
followed, and requests time out after three seconds. The route, not the
provider, controls the injection header and prefix.

Socket filesystem permissions are the trust boundary: restrict the socket and
parent directory to the gateway and the trusted provider, mount them only
where needed, and protect the container host. A process that can connect can
request credentials; one that can replace the socket can impersonate the
provider. The protocol is not authenticated independently of socket access;
do not expose it through a TCP proxy. Providers can see secrets and request
identity metadata and must not log them. The gateway does not cache external
credentials; an external provider may implement its own cache.
For a real store integration, use an independently secured provider with
least-privilege store access, authenticated encrypted store connections,
securely provisioned credentials, and appropriate secret rotation. The
included OpenBao provider is a hard-coded local demonstration, not a
general-purpose production connector.

See the [local mock and OpenBao demonstration](Demos.md#credential-provider-demo--mock-and-openbao).

### Building a provider for another credential store

The [OpenBao demo provider](../demo/credential-provider/main.go) is a starting
point for a **separate provider service**. The gateway's `external` adapter
talks HTTP over a Unix socket; the provider translates those requests to
your store's API. You build and deploy the provider, not a new gateway image.
The supplied code is a deliberately insecure, fixed local fixture, not a
production-ready SDK or a configurable connector.

1. **Copy the example and choose a mapping.** From the runtime repository
   root, copy the source into your own provider project:

   ```bash
   mkdir -p my-credential-provider
   cp -f demo/credential-provider/main.go demo/credential-provider/main_test.go \
     demo/credential-provider/go.mod demo/credential-provider/Dockerfile \
     my-credential-provider/
   ```

   In `main.go`, the `api-ninjas` mode currently binds one provider ID,
   reference, agent, resource and action to one OpenBao path. Replace those
   hard-coded demo values with a trusted, operator-controlled mapping for
   your store. A reference such as `search-key` is an opaque identifier, not
   a caller-supplied store path. Restrict mappings by the relevant identity,
   resource and action; don't turn arbitrary request fields into unrestricted
   store lookups. The demo's single cached value is safe only for its single
   fixed mapping: for multiple credentials, partition any cache by all
   identity and authorization attributes that affect the result.
2. **Replace the store-specific operations.** In `credential`, replace the
   OpenBao URL, token header and KV response parsing with your store's
   authenticated API or SDK. Replace the OpenBao-specific `/v1/health` check
   with one appropriate for your provider. Use the store's supported
   authentication, least-privilege read access, verified TLS, bounded
   timeouts, safe error messages, and a secure process for provisioning and
   rotating the provider's own identity. Do not copy the demo root token,
   plaintext HTTP, fixed test key, fake upstream, or `.env` secret handling
   into production. Update the copied tests and Dockerfile for your source
   files, dependencies and patched build/runtime images.
3. **Implement the gateway protocol.** Keep an HTTP server on the Unix socket.
   The gateway sends `POST /v1/credential` after authorization, for example:

   ```json
   {
     "provider_id": "my-provider",
     "credential_reference": "search-key",
     "agent_id": "search-agent",
     "user_id": "user-123",
     "delegation_id": "delegation-123",
     "resource": "/api/search",
     "action": "read"
   }
   ```

   `resource` is the matched credential route's resource prefix; the gateway
   may also send `audience`, `scopes`, `environment` and `request_id`. Check
   the applicable fields against your trusted mapping **before** returning a
   cached or freshly retrieved secret. The gateway constructs this context
   after authorization, but the socket protocol has no independent caller
   authentication: anyone with socket access can forge a request.

   Return HTTP `200` with a JSON object containing the credential `type` and
   base64-encoded `value` bytes. For example, this is the non-secret string
   `dummy-value`:

   ```json
   {"type":"api_key","value":"ZHVtbXktdmFsdWU="}
   ```

   In Go, JSON encoding a `[]byte` produces this base64 representation. The
   type must match the route's `injection.type`; supported values are
   `api_key`, `bearer`, `basic` and `custom`. If the store supplies a
   credential expiry, return `expires_at` as an RFC 3339 timestamp and never
   cache or serve it beyond that expiry. Return `404` when a mapping or
   credential is not found and a non-`200` error, such as `503`, when the
   store is unavailable. `GET /v1/health` must return `204` when healthy.
   The gateway limits the response to 64 KiB and waits at most three seconds;
   allow time for your store call and response within that deadline.
4. **Deploy and wire the provider.** Run it as a separate process or
   container on the gateway host or in the same pod, with a protected shared
   socket directory. Use restrictive ownership and permissions so only the
   intended gateway and provider can access or replace the socket. The
   [demo Compose overlay](../demo/openbao-api-ninjas/compose.yml) illustrates
   the shared volume and `CREDENTIALS_CONFIG_PATH`, but its OpenBao server,
   token and other settings are for local testing only.

   Configure the gateway that actually serves the protected API using the
   [external-provider JSON example above](#external-providers-over-a-unix-socket):
   set `id` and `credential_provider` to the same provider ID, set
   `config.socket` to the provider's absolute socket path **inside the gateway
   container**, and bind the governed `resource` to the trusted
   `credential_reference` and injection header. Mount the JSON read-only and
   set `CREDENTIALS_CONFIG_PATH` to its container path. Recreate the gateway
   after changing its configuration. The route chooses the upstream and
   injection; the provider must not choose them from untrusted input.
5. **Test and operate it.** Start with a dummy credential and an upstream you
   control. Adapt `main_test.go` to test allowed and rejected mappings, store
   errors, expiry, rotation, concurrent requests and cache behavior, including
   disabled caching. Run `go test -race ./...`, `go vet ./...`, and your
   organization's dependency and container security scans. Then test through
   the gateway: an allowed request should reach the upstream with the
   credential, denied or held requests must not fetch it, and missing or
   unavailable credentials on a matched route must fail closed. Verify audit
   metadata and ensure secrets do not appear in responses, logs or traces.

An optional provider cache should be bounded in memory and time, respect
credential expiry, and have a configurable TTL including `0` to disable it.
Document the maximum rotation/revocation delay and whether a still-valid
cached value may be served during a store outage; never serve expired data.
The gateway does not cache or invalidate provider caches. A path that does not
match a static credential route can fall back to the Console store or no
credential, so test route coverage rather than assuming it fails closed.
Console credential management does not provision or rotate secrets in your
external store.

### Using OpenBao for an API Ninjas key

The Console's credential fields write to Postgres, **not OpenBao**. To keep an
API Ninjas key in OpenBao, provision the secret there separately and configure
an external provider to retrieve it. For a runnable local-only example, see
the [OpenBao API Ninjas demo and architecture diagram](../demo/openbao-api-ninjas/README.md#how-the-gateway-connects-to-openbao). Its
provider has a fixed API Ninjas demo mode; it is not a general-purpose or
production connector. The following is a production integration recipe for
an independently implemented or adapted provider.

1. Deploy a secured, persistent OpenBao instance with a KV v2 mount, for
   example `secret`. Provision the API Ninjas key as the `value` field at
   `secret/gateway/api-ninjas` using your organization's secret provisioning
   process. Do not put the key in Git, a URL, a shell command, or logs. Grant
   the provider's OpenBao identity only the required read access to
   `secret/data/gateway/api-ninjas`; authenticate using a dedicated,
   short-lived identity and a verified TLS connection. Protect and rotate that
   identity and the API key. Do not use the demo's root token or dev server.
2. Deploy a trusted provider implementing the Unix-socket protocol above.
   Configure it to map `api-ninjas-key` to that KV v2 path, read its `value`
   field, and return it as an `api_key`. Enforce the permitted provider ID,
   reference, resource, agent identities and actions in the provider; never
   treat an arbitrary reference as an unrestricted OpenBao path. The provider
   must bound any cache lifetime, pick up rotation after expiry, and fail
   closed when no valid cached key is available and the store fails.
3. Configure the **gateway serving API Ninjas**, not merely the Console or
   another gateway. For the local Compose `catalog-demo` gateway, save a
   combined credential config such as:

   ```json
   {
     "credential_providers": [
       {
         "id": "openbao",
         "type": "external",
         "config": {"socket": "/run/credential-provider/provider.sock"}
       }
     ],
     "credential_routing": [
       {
         "resource": "/api-catalog-demo",
         "credential_provider": "openbao",
         "credential_reference": "api-ninjas-key",
         "injection": {"type": "api_key", "header": "X-Api-Key"}
       }
     ]
   }
   ```

   The route covers `/api-catalog-demo` and its subpaths. It intentionally
   omits `upstream`, so the dedicated gateway uses its configured
   `UPSTREAM_URL` and normal prefix rewrite. Set
   `CATALOG_DEMO_UPSTREAM_URL=https://api.api-ninjas.com` for both Console
   and gateway, as in the [API Ninjas walkthrough](UI-Walkthrough.md). Mount
   the config read-only into `gateway-api-catalog-demo`, set
   `CREDENTIALS_CONFIG_PATH` to its container path, and share the protected
   provider socket directory with that gateway. Recreate it after configuration
   changes. The credential demo overlay configures `gateway`, **not**
   `gateway-api-catalog-demo`; it does not perform this wiring.
4. In the Console, provision `catalog-demo` with the matching API Ninjas URL
   and create a delegation restricted to the required agent, paths and
   actions. Leave the optional upstream credential as **None**: entering it
   there stores it in Postgres. Static credential routes take precedence over
   existing Console credentials, so remove any obsolete Console credential
   separately if required.
5. Test an authorized request with a revocable key. Confirm the upstream
   response and an audit event with `credential_provider=openbao` and
   `credential_outcome=acquired`; acquisition alone does not prove that the
   upstream accepted the key. Test a denied request, key rotation and provider
   unavailability without exposing the key. A matched route whose provider
   is unavailable fails closed; a path that does not match a static route can
   fall back to the Console store or no injected credential, so verify your
   route coverage before sending traffic.

OpenBao owns the key lifecycle in this setup: Console credential management
does not create, rotate or delete that OpenBao secret. The gateway image need
not be rebuilt to deploy the provider, but a suitable provider must be built
or obtained and operated separately.

---

## 4. Operator & Admin API Reference

Console endpoints require a verified operator session (`WEB_ADMIN_EMAILS`). Gateway admin endpoints require `X-Admin-Token: $GATEWAY_ADMIN_TOKEN`. All responses carry `Cache-Control: no-store` and **never include `secret_value`**.

| Console Endpoint (`web`) | Gateway Admin Endpoint (`gateway`) | Purpose |
|---|---|---|
| `GET /api/credentials` | `GET /v1/credentials/` | List stored credential metadata (`has_secret: true`; optional `?resource=/mcp-emotion`) |
| `POST /api/credentials` | `POST /v1/credentials/` | Store or rotate an upstream credential (write-only) |
| `DELETE /api/credentials/{id}` | `DELETE /v1/credentials/{id}` | Remove a stored credential by ID |
| `DELETE /api/credentials?resource=...` | `DELETE /v1/credentials/?resource=...` | Remove all stored credentials for a resource |
| *(gateway admin only)* | `GET /v1/credentials/health` | Health status for static providers and `console-store` |

Example: store an API key for `/api-refunds` via the gateway admin API:

```bash
curl -s -X POST "http://127.0.0.1:8080/v1/credentials/" \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "resource": "/api-refunds",
    "agent_id": "*",
    "upstream_name": "refunds",
    "kind": "api",
    "injection": {"type": "api_key", "header": "X-API-Key"},
    "secret_value": "your-upstream-api-key"
  }'
```

---

## 5. Security Controls

- **Write-only secrets**: Raw secret material is never returned by `GET` or `POST` APIs, never logged, and never recorded in audit events.
- **At-rest encryption**: Set `CREDENTIALS_ENCRYPTION_KEY` (32-byte hex or base64) on both `gateway` and `web` to seal secrets in Postgres `upstream_credentials` with AES-256-GCM (`enc:v1:`). Missing or invalid keys fail closed.
- **Trusted path binding**: Credential lookup uses only the canonical request path and server-configured `UPSTREAM_PATH_PREFIX`, never client-supplied `X-Agent-Resource` headers — preventing cross-upstream credential confusion.
- **Header & response hygiene**: Inbound agent credentials are stripped before injection, reserved headers are blocked, upstream-echoed auth headers are stripped from responses, and secret bytes are zeroed after forwarding.
- **Fail-closed**: Denied/revoked/held requests never acquire credentials; expired credentials or unavailable stores abort forwarding (`502`/`503`) without calling the upstream.
