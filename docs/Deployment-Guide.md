# Agent Gateway — End-User Deployment Guide

*For teams who consume the pre-built Docker images and run Agent Gateway on
their own infrastructure — from a single laptop node to a highly available
enterprise deployment.*

For request-correlated logs, distributed traces and metrics, see
[§6.7 Observability](#67-observability) and the detailed
[Observability guide](Observability.md).

For digest-pinned image references and how to verify publisher signatures,
see [Verifying Agent Gateway container images](Container-Image-Security.md).

---

## 1. What Agent Gateway is

Agent Gateway puts **human-controlled authorisation in front of the tools and
APIs your AI agents can call**. Agents are no longer trusted implicitly: every
tool call is checked against a *delegation* — a short-lived, scoped grant a
human created after signing in with enterprise SSO — and anything above a
pre-agreed risk threshold stops and waits for a named human to approve it.
Every decision, allow or deny, lands in an immutable audit trail.

```
              OIDC (Okta / Entra / Keycloak / Dex)
 Human ──────────────► ┌─────────────────────────────┐
                       │  authz   (decision point)   │  delegations, policy,
                       │           :8081             │  user identity (OIDC)
                       ╰──────────┬──────────────────╯
                                  │ mint scoped token
                       ┌──────────▼──────────────────┐
 AI Agent ──token──►   │  gateway (enforcement point)│  every call: resolve
                       │           :8080             │  principal → policy →
                       ╰──────────┬──────────────────╯  approve? → audit
                                  │ forward only if allowed
                       ┌──────────▼──────────────────┐
                       │  your tools / internal APIs │
                       ╰─────────────────────────────┘

 Supporting services:
   tokensvc :8082   mints short-lived, delegation-scoped JWTs
   web      :8083   admin UI: delegations, approvals, audit
   postgres :5432   durable store (delegations, approvals, audit) — optional
   redis    :6379   instant token revocation + decision cache   — optional
```

The gateway, tokensvc and authz run as stateless containers (the web console keeps its sign-in sessions in memory, so run a single web replica), so scaling is a matter of
running more replicas in front of your load balancer.

---

## 2. What you receive

| Artifact | Purpose |
|---|---|
| `stevef1uk/agent-gateway-authz` | Authorisation/decision service (:8081) |
| `stevef1uk/agent-gateway-gateway` | Policy enforcement point (:8080) |
| `stevef1uk/agent-gateway-tokensvc` | Token minting service (:8082) |
| `stevef1uk/agent-gateway-web` | Admin web UI (:8083) |
| `customer_private.pem` | Your private decryption key — **kept secret, mounted at runtime** |
| Licence token file (e.g. `license.token`) | Time-limited right-to-run, signed by the vendor |

Throughout this document replace the image prefix with the registry path on
your licence, e.g. `docker.io/stevef1uk/agent-gateway-authz:1.0.17`.

The images are published on Docker Hub under `stevef1uk` and can be pulled
as:

```bash
docker pull stevef1uk/agent-gateway-authz:1.0.17
docker pull stevef1uk/agent-gateway-gateway:1.0.39
docker pull stevef1uk/agent-gateway-tokensvc:1.0.11
docker pull stevef1uk/agent-gateway-web:1.0.64
```

Each tag is a **multi-arch** manifest (`linux/amd64` + `linux/arm64`), so the
same tag runs natively on x86-64 servers and Apple-silicon Macs.

For production, use the signed version and immutable digest for your licensed
release instead of `latest`, so rollback and licence enrolment are
deterministic. The main release digests are recorded in the
[image verification guide](Container-Image-Security.md).

```bash
docker images --digests --filter=reference='stevef1uk/agent-gateway-*'
```

### How the image protection works (10 seconds)

Each image contains an **encrypted** copy of its program. At start-up the
container:

1. loads your licence token, checks it against the vendor's public key baked
   into the image, and verifies it has not expired;
2. decrypts the program using your private key;
3. runs the service.

This means **no customer private key at runtime = nothing runs** — even if the
image itself is copied, it is inert without both of your keys.
The corresponding *public* key is baked into the images at build time, so
key pairs must match: private key ≠ mismatched key pair will fail exactly at
"Customer private key not found"-style steps below.

---

## 3. Requirements

- Docker Engine 24+ (or any container runtime that supports bind mounts and
  secrets). Kubernetes in §6 is optional.
- Outbound registry access to pull the images.
- Postgres 14+ **and** Redis 7+ if you use `PERSISTENCE=postgres`
  (strongly recommended in production; the built tables are auto-created).
- An OIDC provider for SSO (Okta, Microsoft Entra ID, Keycloak, Dex — §7.2).
- Mounted keys: `customer_private.pem` and the licence token supplied by the
  vendor.

### Choose an authentication mode

The default Compose setup uses the local Dex fixture account
`alice@example.com` / `password`. This shared password-grant account is
intentionally insecure and is for loopback-only demos; do not expose it to a
network, deploy it, or use it for security testing.

For Google or Microsoft Entra ID, configure a real provider and use the
hardened Compose overlay. It requires an explicit allowlist of verified
administrator emails and generates a private Dex config. The local fixture
and hardened provider modes are alternatives; do not combine their settings.

### Local Google or Microsoft Entra ID test

The steps below configure an external provider with an HTTPS callback. They
do not build Agent Gateway images. First choose which image set to run; option
A selects the local `security-test` images, while option B uses the published,
signed release.

> **Scope note:** STRIX's zero-finding run used the local `security-test`
> images listed in option A below, not the published digests in option B. It
> covered the unauthenticated gateway API; it did not test Google sign-in, the
> web console, or authenticated API behavior. A signature verifies publisher
> identity for an image digest; it does not mean STRIX tested that image. See
> [image verification](Container-Image-Security.md) for what signatures
> establish.

#### 1. Choose and select the images

**A. Re-run with the exact local images from the STRIX test.** On the test
machine, confirm the image IDs:

```bash
docker image inspect \
  agent-gateway/authz:security-test \
  agent-gateway/tokensvc:security-test \
  agent-gateway/gateway:security-test \
  agent-gateway/web:security-test \
  --format '{{.RepoTags}} {{.Id}}'
```

The STRIX run used these exact local image IDs:

| Image | Local image ID |
|---|---|
| Authz | `sha256:be753c811eb058119a7e75b4d5872a69e42bbf081c0daeff18b1a7561dd1e48c` |
| Token service | `sha256:33dc90b93cae75227ef5a4d3a86faca5d8ac229cb60773ab3b8ae9a1003bc668` |
| Gateway | `sha256:c685902bc10f2c4737b1a5d645bccffea50da566ff1e48f3c44d999cc5d38010` |
| Web | `sha256:af6f2e813ac497330677300ac6b5ddae5be03a6ced7fbef99d84fc9b48276537` |

If the IDs match, leave/set these values in `demo/.env` to make the image
selection explicit:

```dotenv
AUTHZ_IMAGE=agent-gateway/authz:security-test
TOKENSVC_IMAGE=agent-gateway/tokensvc:security-test
GATEWAY_IMAGE=agent-gateway/gateway:security-test
WEB_IMAGE=agent-gateway/web:security-test
```

Do not run `docker compose pull` for this option: these tags are local test
images, not Docker Hub releases. They exist only in the local container
engine where they were built and are not transferable by copying `demo/.env`
to another machine. Select this option only if the `docker image inspect`
command above succeeds on the machine running Compose. Otherwise choose
option B and set the signed image overrides below.

**B. Run the previously signed main release instead.** The current Compose
default gateway `1.0.39` is awaiting a signature. To verify the previously
signed gateway `1.0.38`, use the Cosign command in the
[image verification guide](Container-Image-Security.md). `./verify-images.sh`
checks the current Compose defaults and fails until `1.0.39` is signed.

Then put these current immutable references in `demo/.env`:

```dotenv
AUTHZ_IMAGE=docker.io/stevef1uk/agent-gateway-authz:1.0.17@sha256:293459badab4fa262c9a6fe9cc32056915fa556477b15dbf1463388995709250
TOKENSVC_IMAGE=docker.io/stevef1uk/agent-gateway-tokensvc:1.0.11@sha256:2d66dc557f7359b0dd92fe013ea912eda8a308bbcc8f87cfaf747c5cfaaea876
GATEWAY_IMAGE=docker.io/stevef1uk/agent-gateway-gateway:1.0.38@sha256:6591f0a74bf94f1d722008bac209b92d97c44d34cc66a489f883535b9b2faab0
WEB_IMAGE=docker.io/stevef1uk/agent-gateway-web:1.0.64@sha256:c5fc9505a06ef2126b7c98b5c4165c97e513b5dd9d73a453751c5bd7cad71935
```

These public image digests are built for the runtime demo's matching demo
decryption key and licence. Keep `demo/keys/` as supplied for that demo; do
not substitute local-activation or hosted-tenant keys. The `1.0.38` gateway
image is signed but was not the image set STRIX tested.

#### 2. Start an HTTPS endpoint for local Dex

Google and Microsoft need to redirect the browser to an HTTPS callback
reachable from the Internet. Dex also requires its issuer URL and upstream
callback URL to match. The local Docker-only name `http://dex:5556/dex` is
not a browser-reachable callback, and `http://localhost:5556/dex/callback`
does not match that issuer; do not register either URL with the provider.

The normal local demo does not need an external provider or tunnel. For a
local Google or Microsoft sign-in test, start Cloudflare's temporary tunnel
as a container in the demo's Compose network (from `demo/`, in its own
terminal):

```bash
docker run --rm --network demo_default cloudflare/cloudflared:latest \
  tunnel --no-autoupdate --url http://dex:5556
```

Wait for the output line that says:

```text
Your quick Tunnel has been created! Visit it at:
https://random-words.trycloudflare.com
```

Copy the `https://...trycloudflare.com` URL shown on the next line. Do not
copy the documentation link or the `http://dex:5556` origin. Use that URL
plus `/dex` for `DEX_ISSUER_URL`, and register the URL plus `/dex/callback`
as the provider's authorized redirect URI. Keep the tunnel running for the
whole sign-in test. The temporary URL changes when the tunnel is restarted;
if it changes, update the provider application and `.env`, regenerate the Dex
config, and recreate Dex, authz, and web.

To have the helper detect the running container and print the exact redirect
URI to enter in the provider's application settings, run this from `demo/`:

```bash
python3 configure-idp.py --print-tunnel-url
```

It saves the matching `DEX_ISSUER_URL` and `DEX_UPSTREAM_REDIRECT_URI` to
`.env` and prints the callback to register with Google or Microsoft Entra ID.
The normal `python3 configure-idp.py` command also detects an active tunnel
and updates these settings when generating the Dex config.

**Security and trust:** this is an optional local-test shortcut, not a
production ingress. It makes Dex reachable from the public Internet through
Cloudflare's tunnel service; anyone who obtains the temporary URL can send
requests to the exposed Dex endpoints. Cloudflare handles the public HTTPS
connection, so use this only if you are comfortable routing this test
authentication traffic through Cloudflare, and stop the tunnel container
(Ctrl+C) as soon as the test is over. Do not use it for sensitive or
production traffic.

If you control a domain and have a publicly reachable host, you can instead
use a stable hostname under your own DNS and a TLS reverse proxy to Dex.
DNS by itself does not make a local machine reachable: the host still needs a
public route (for example, suitable firewall/router rules or a hosted server)
and the proxy must terminate HTTPS and forward the Dex paths correctly. Avoid
exposing Dex or the rest of the Compose services directly to the Internet.

The [`cloudflare/cloudflared` Docker image](https://hub.docker.com/r/cloudflare/cloudflared)
is third-party code, separate from the Agent Gateway images and their
signatures. The command uses the mutable `:latest` tag, which may resolve to
different image contents over time. Check Cloudflare's
[tunnel documentation](https://developers.cloudflare.com/cloudflare-one/connections/connect-apps/)
and the Docker Hub publisher before running it; for repeatable use, pin the
image to a reviewed version or digest instead of `:latest`. The container is
attached to `demo_default` so it can reach Dex; like other containers on that
Compose network, it can also make network connections to peer services. This
command does not mount the Docker socket or host files, but you should still
treat the tunnel image as trusted code with network access to the demo.
For a persistent deployment, prefer a properly secured, stable HTTPS endpoint
under your control rather than a quick tunnel.

If Docker reports that `demo_default` does not exist, start the demo Compose
stack first from `demo/`; the `dex` service must be running on that network.

#### 3. Register an application with your provider

Choose one provider:

- **Google:** In Google Cloud Console, configure the OAuth consent screen. If
  it is in Testing mode, add your Google account as a test user. Create an
  OAuth client with application type **Web application**.
- **Microsoft Entra ID:** Create an app registration and add a **Web**
  redirect URI. The generated Dex connector uses the `common` tenant; choose
  supported account types that include the users who will sign in (for both
  organizational and personal Microsoft accounts, select the corresponding
  multi-tenant-and-personal-accounts option). Create a client secret and copy
  its value for the local `.env`.

For either provider, register this exact redirect URI, replacing the example
host with the URL printed by the tunnel helper:

```text
https://random-words.trycloudflare.com/dex/callback
```

The provider redirects to Dex through the HTTPS tunnel. Dex then redirects
the browser to the Agent Gateway console at
`http://localhost:8083/oidc/callback`, a separate callback.

#### 4. Configure local secrets and the provider

From the runtime repository:

```bash
cd demo
./ensure-secrets.sh
chmod 600 .env
```

Edit `.env` and keep the generated JWT/admin values. Set the image
variables according to option A or B above. Then set the provider-specific
connector and credentials, plus the shared issuer/callback values:

```dotenv
DEX_ISSUER_URL=https://random-words.trycloudflare.com/dex
DEX_UPSTREAM_REDIRECT_URI=https://random-words.trycloudflare.com/dex/callback
WEB_PUBLIC_URL=http://localhost:8083
WEB_ADMIN_EMAILS=<exact verified provider account email>
```

For Google, set `OIDC_CONNECTOR_ID=google` and use the OAuth client ID and
client secret from Google Cloud Console. For Microsoft Entra ID, set
`OIDC_CONNECTOR_ID=microsoft` and use the Application (client) ID and a new
client secret from the app registration.

The issuer must be the tunnel URL plus `/dex`; the upstream callback must be
that exact issuer plus `/callback`. `configure-idp.py` checks this before
writing the config. Authz, web, and Dex all use that same issuer URL, while
the browser-facing console remains on localhost.

The allowlist must contain the exact verified email returned by the selected
provider. Do not commit `.env` or share the client secret. The helper writes
`dex/config.hardened.yaml` with mode `0600`; that file contains the client
secret and must stay private. It also records your POSIX host UID/GID in
`demo/.env`, and the Dex Compose service uses those IDs to read the private
file. This works on Linux and macOS without making the OAuth secret
world-readable. Run the helper and Compose from the same host account.

#### 5. Generate the hardened Dex config and start

Run from the `demo/` directory:

```bash
python3 configure-idp.py
docker compose -f docker-compose.yml -f docker-compose.hardened.yml config --images
```

Check that the four Agent Gateway image references shown match option A or B
(the demo also uses supporting images).
For option B, pull the four digest-pinned images, then start the stack:

```bash
docker compose -f docker-compose.yml -f docker-compose.hardened.yml pull \
  authz tokensvc gateway web
docker compose -f docker-compose.yml -f docker-compose.hardened.yml up -d
```

For option A, do not pull the `security-test` images; start the stack directly:

```bash
docker compose -f docker-compose.yml -f docker-compose.hardened.yml up -d
```

The overlay replaces the default Dex fixture configuration and requires an
explicit `WEB_ADMIN_EMAILS` allowlist. Check health and open the console:

```bash
for p in 8081 8082 8080 8083; do
  curl -fsS "http://localhost:$p/healthz"
  echo
done
```

Visit [http://localhost:8083](http://localhost:8083) and choose the configured
provider's sign-in option. Use the browser console for this test. The scripted
`./demo.sh` obtains a token from the local Alice fixture and does not automate
external-provider sign-in.
If sign-in fails, inspect the Dex and web logs locally; redact credentials and
tokens before sharing logs:

```bash
docker compose -f docker-compose.yml -f docker-compose.hardened.yml logs --tail=100 dex web
```

Stop the tunnel container after the sign-in test (Ctrl+C in its terminal).
The tunnel is only for this local test and should not be left running as a
deployment ingress.

This is a loopback-only functional test setup, not a production deployment.
For a public deployment, use HTTPS origins and a tenant-scoped IdP
configuration; do not reuse the localhost callback or the demo credentials.

---

## 4. Quickstart — single node, five minutes

### 4.1 Layout

```
/opt/agent-gateway/
├── keys/
│   ├── customer_private.pem    # 600, nobody else should read this
│   └── license.token           # the vendor licence
└── docker-compose.yml
```

### 4.2 Minimal `docker-compose.yml` (memory persistence, SSO off)

This is the fastest way to get a working stack; production settings follow
later.

```yaml
services:
  authz:
    image: stevef1uk/agent-gateway-authz:1.0.12
    restart: unless-stopped
    ports: ["8081:8081"]
    environment:
      - PERSISTENCE=memory
      - JWT_SECRET=<32+ random bytes>        # same on every service!
      - TOKEN_TTL=5m
    volumes:
      - ./keys:/keys:ro
      - ./keys/license.token:/licences/authz.token:ro

  tokensvc:
    image: stevef1uk/agent-gateway-tokensvc:1.0.5
    restart: unless-stopped
    ports: ["8082:8082"]
    environment:
      - JWT_SECRET=<same as authz>
      - AUTHZ_URL=http://authz:8081
    volumes:
      - ./keys:/keys:ro
      - ./keys/license.token:/licences/tokensvc.token:ro

  gateway:
    image: stevef1uk/agent-gateway-gateway:1.0.24
    restart: unless-stopped
    ports: ["8080:8080"]
    environment:
      - AUTHZ_URL=http://authz:8081
      - JWT_SECRET=<same as authz>
      - GATEWAY_ADMIN_TOKEN=<independent 32+ random bytes>
      # - DECISION_CACHE_TTL=5s    # optional: throughput ↔ revocation latency trade-off, see §5
    volumes:
      - ./keys:/keys:ro
      - ./keys/license.token:/licences/gateway.token:ro

  web:
    image: stevef1uk/agent-gateway-web:1.0.44
    restart: unless-stopped
    ports: ["8083:8083"]
    environment:
      - AUTHZ_URL=http://authz:8081
      - GATEWAY_URL=http://gateway:8080
      - GATEWAY_ADMIN_TOKEN=<same as gateway>
    volumes:
      - ./keys:/keys:ro
      - ./keys/license.token:/licences/web.token:ro
```

> **Note** — `JWT_SECRET` must be identical on `authz`, `tokensvc` and
> `gateway`: each service signs/validates the same short-lived agent tokens.
> Generate once: `openssl rand -hex 32`. `GATEWAY_ADMIN_TOKEN` must be an
> independent high-entropy secret shared only by gateway and web.

Start and verify:

```bash
docker compose up -d
for p in 8081 8082 8080 8083; do curl -s http://localhost:$p/healthz; echo; done
```

You should see `{"status":"ok"}` four times. Login to the admin UI on
`http://localhost:8083`.

### 4.4 Demos you can run immediately

* **Scripted demo** — `demo/demo.sh` (this repository; uses the local Dex
  fixture account, not an external Google/Microsoft login): walks the whole
  authorization story live — SSO sign-in, delegation, token minting,
  auto-allow, approval hold, human approval, instant revocation — with
  explanations at each step.
* **Claude.ai connector** — the remote-MCP flow (compose + quick tunnel, or
  the k3s ingress track) lives in
  [Claude-Integration.md](Claude-Integration.md); note the three
  delegation-shape requirements there (`initialize`/`list` discovery
  actions, hours-long TTL, subject binding) before relying on the console
  form.
* **Graphical demo** — served by the `web` container from
  `http://localhost:8083/demo.html` (`agent-gateway-web` **1.0.3+**): the same
  nine steps as an interactive, animated walkthrough with a live audit feed,
  spend-cap meter and health pills for every service. Sign-in is one click
  (development SSO connector); all calls are real.
* **OPA policy playground** — `http://localhost:8083/policy.html`
  (`agent-gateway-web` **1.0.11+**): view and edit the live Rego policy the
  authorization service enforces, apply it and watch the hot reload change real
  decisions, then break it on purpose to see the reload refused and the previous
  policy keep serving. **Restore initial policy** puts the committed policy back,
  and **Reload from file** re-reads it after a host-side `git restore`; the page
  also refreshes itself when the file changes on disk. Needs the policy override:
  `docker compose -f demo/docker-compose.yml -f demo/docker-compose.opa.yml up -d`.
  See [Policy-and-OPA.md](Policy-and-OPA.md).

### 4.5 First end-to-end touch (curl)

With SSO disabled (dev mode) the client-asserted user identity is used, so you
can script the whole authorization loop without a browser:

```bash
# 1. A human creates a delegation: agent may create orders (auto-approve ≤ €200)
DELEGATION=$(curl -s -X POST http://localhost:8081/v1/delegations/ \
  -H "Content-Type: application/json" \
  -d '{
    "user_id": "alice", "agent_id": "procurement-bot",
    "resources": ["/orders"], "actions": ["read","create"],
    "expires_in_seconds": 1800,
    "limits": {"spend_per_order": {"type":"currency","max":200,"unit":"EUR"}}
  }')
DELEGATION_ID=$(echo "$DELEGATION" | jq -r .delegation.id)
AGENT_SECRET=$(echo "$DELEGATION" | jq -r .agent_secret)   # one-time mint credential

# 2. The agent exchanges its delegation (id + secret) for a short-lived token
TOKEN=$(curl -s -X POST http://localhost:8082/token \
  -H "Content-Type: application/json" \
  -d "{\"delegation_id\":\"$DELEGATION_ID\",\"ttl_seconds\":300,\"agent_secret\":\"$AGENT_SECRET\"}" | jq -r .access_token)
# Possessing the delegation id alone is not identity: minting requires the
# per-delegation agent secret returned at creation time (see docs/Agent-Identity.md).

# 3. Cheap order: allowed automatically
curl -s -o /dev/null -w "%{http_code}\n" -X POST http://localhost:8080/orders \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"amount": 150, "supplier": "acme"}'
# → 200

# 4. Expensive order: held for approval (202 + approval_id)
APPROVAL=$(curl -s -X POST http://localhost:8080/orders \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"amount": 250, "supplier": "acme"}' | jq -r .approval_id)

# 5. A human approves (bound to this exact action hash); the gateway's
#    operator endpoints require the admin token (GATEWAY_ADMIN_TOKEN)
curl -s -X POST http://localhost:8080/v1/approvals/ -H "Content-Type: application/json" \
  -H "X-Admin-Token: $GATEWAY_ADMIN_TOKEN" \
  -d "{\"approval_id\":\"$APPROVAL\",\"approver_id\":\"alice\",\"approved\":true}"

# 6. Retry now succeeds (200); revoke kills the agent even with a valid token
curl -s -X DELETE http://localhost:8081/v1/delegations/$DELEGATION_ID
```

Point `UPSTREAM_URL` at your own backend so the gateway actually forwards
allowed traffic (it returns a synthetic response when unset).

---

## 5. Configuration reference

All configuration is via environment variables (12-factor style).

### Shared (all services)

| Variable | Default | Purpose |
|---|---|---|
| `JWT_SECRET` | required; no secure default | HMAC key for short-lived agent tokens. Must contain at least 32 random bytes, match across authz/tokensvc/gateway, and never use a published development placeholder. Updated source builds refuse to start if it is missing or weak; existing published images must be rebuilt from the fixed source to enforce that check. |
| `GATEWAY_ADMIN_TOKEN` | unset disables operator endpoints; required by the local demo Compose stack | Independent high-entropy credential for operator endpoints. Use at least 32 random bytes and never reuse `JWT_SECRET`. |
| `JWT_ISSUER` | `agent-gateway` | `iss` claim on issued agent tokens |
| `AUDIENCE` | `agent-gateway` | `aud` claim on issued agent tokens |
| `TOKEN_TTL` | `5m` | Default lifetime of agent tokens (Go duration) |
| `PERSISTENCE` | `memory` | `memory` or `postgres` |
| `DATABASE_URL` | *(empty)* | Postgres DSN, required when `PERSISTENCE=postgres`. Schema is created automatically on startup. |
| `REDIS_URL` | *(empty)* | Enables instant token revocation and the decision cache. Leave set even with `PERSISTENCE=memory`. |
| `DECISION_CACHE_TTL` | off | Optional cache of policy decisions for hot agent traffic. **Security trade-off:** a cached ALLOW keeps serving for up to the TTL even after a delegation is revoked — revocation latency ≤ TTL. Leave off unless your threat model accepts it (revocation within the TTL window is not the design promise). |
| `OIDC_ISSUER_URL` | *(empty)* | **Opt-in SSO.** When set, authz verifies the human's ID token at delegation creation and binds the delegation to the token subject. Unset = dev-only client-asserted identities. |
| `OIDC_CLIENT_ID` | `agent-gateway` | `aud` the ID token must carry |
| `ENABLE_SPIFFE` | `false` | Switch gateway to SPIFFE workload identity (mTLS + SVIDs) — see §7.3 |
| `SPIFFE_WORKLOAD_API` | `unix:///run/spire/sockets/agent.sock` | Workload API socket for SPIRE agent (sidecar) |

### Per service

| Service | Extra variables |
|---|---|
| `authz` | `AUTHZ_ADDR` (`:8081`) |
| `tokensvc` | `TOKENSVC_ADDR` (`:8082`), `AUTHZ_URL` (must point at authz, use the service name inside the compose/k8s network — **not** `localhost`), `TOKENSVC_ALLOW_NO_SECRET_MINT` (default off; legacy mint without an agent secret, dev only) |
| `gateway` | `GATEWAY_ADDR` (`:8080`), `AUTHZ_URL`, `UPSTREAM_URL` (your protected backend; unset = synthetic response for demos), `GATEWAY_ADMIN_TOKEN` (guards `GET/POST /v1/approvals` + `POST /v1/tokens/revoke` via `X-Admin-Token`; unset = those endpoints disabled), `APPROVAL_WEBHOOK_URL` / `APPROVAL_WEBHOOK_SECRET` (push an `approval.required` event whenever an action is held — HMAC-signed; see [Notifications.md](Notifications.md)) |
| `web` | `WEB_ADDR` (`:8083`), `AUTHZ_URL`, `GATEWAY_URL`, `WEB_DIR` (static assets, do not change), `GATEWAY_ADMIN_TOKEN` (forwarded to the gateway's operator endpoints), `WEB_SESSION_TTL` (default `8h`), `DEMO_UI` (default off — serves `demo.html`, `policy.html` and their APIs), `POLICY_FILE` + `POLICY_DEFAULT_FILE` (OPA playground, needs the OPA override), `PUBLIC_GATEWAY_URL` (where agents reach the gateway from the browser's network — set on NodePort/Ingress deployments; see `k3s/`) |

### Approval expiry (`APPROVAL_TTL`)

The published main gateway image `1.0.36` does not consume `APPROVAL_TTL` and
uses the default **15-minute** expiry. The approval-edge pilot only works with
a gateway build that implements this setting; its script detects when the
configured TTL is ignored and stops. In a supporting build, `APPROVAL_TTL` is
a Go duration (`15m`, `30s`, `1h`); invalid or non-positive values use the
15-minute default. The TTL applies to newly created approvals and their
single-use consumption window; existing requests retain their original
expiry. Late decisions return **410 Gone**. Recording an approval does not
execute the action: the agent retries the identical request.

Compose forwards `${APPROVAL_TTL:-15m}` to the primary gateway. Recreate it
after changing the value; `docker compose restart` keeps the old environment:

```bash
# Only use this with a gateway build that implements APPROVAL_TTL.
APPROVAL_TTL=10s docker compose -f demo/docker-compose.yml up -d --wait gateway
make approval-edge-demo
# Restore the normal human decision window afterward:
APPROVAL_TTL=15m docker compose -f demo/docker-compose.yml up -d --wait gateway
```

On k3s, configure each relevant gateway Deployment with
`kubectl -n <namespace> set env deployment/<gateway> APPROVAL_TTL=15m`.
The image default stays `15m`; use `10s` only for an isolated pilot.
See [Demo 12](Demos.md#demo-12--approval-edge-cases-demoapproval-edge-cases-demosh).

### Container runtime keys (all four images)

| Variable | Default | Purpose |
|---|---|---|
| `PRIVATE_KEY_PATH` | `/keys/customer_private.pem` | Your decryption key, mount read-only |
| `LICENCE_TOKEN_PATH` | `/licences/<service>.token` | Vendor licence file, mount read-only |
| `UNPACK_WORK_DIR` | `/tmp/unpack` | Scratch dir used during decryption (needs to be writable) |

| File mount | Into |
|---|---|
| `./keys:/keys:ro` | all services (private key) |
| `./keys/license.token:/licences/authz.token:ro` (per service) | all services (licence, named per service) |

Optional egress listener (images ≥ gateway 1.0.22): setting
`GATEWAY_PROXY_ADDR=:8088` on the gateway service starts a **forward proxy
listener** through which an agent's entire outbound traffic is enforced
(destination host = resource, method/CONNECT = action, same authz → approval
→ audit pipeline). Unset = not listening, identical to earlier versions.
Bring-up with NVIDIA OpenShell sandboxes / OpenClaw (including a
per-outbound-request human-approval delegation) is documented in the main
repo's [`OpenShell-Integration.md`](
https://github.com/stevef/agent-gateway/blob/main/OpenShell-Integration.md).

### Security hardening (applied after an OWASP ZAP review)

The images ship non-root: service processes run as unprivileged user `app`
(UID 1000); run them with `no-new-privileges` (the demo compose does). The
console additionally enforces:

- **Gateway operator endpoints are token-gated.** `GET/POST /v1/approvals` and
  `POST /v1/tokens/revoke` require `X-Admin-Token` to match
  `GATEWAY_ADMIN_TOKEN`; without that variable the endpoints stay disabled
  (HTTP 503). Set the same variable on the `web` service — the console
  forwards it server-side for its approve/deny buttons.
- **The console requires sign-in.** After the OIDC sign-in the browser holds
  only an opaque `HttpOnly` session cookie (`web_session`); the verified ID
  token lives server-side, and delegation creation attaches it there — no
  readable credential cookie for XSS to lift. All actionable console APIs
  (`/api/delegations*`, `/api/approvals*`, `/api/tokens`, `/api/gateway/call`)
  return 401 without a session.
- **R&D demo surfaces are opt-in.** `demo.html`, `policy.html` and their APIs
  exist only when `DEMO_UI=1` (the demo compose sets it). Production omits
  the flag — the pages 404. Operators can also toggle at runtime from the
  console ("R&D demo pages" button, `POST /api/demo-mode`); a restart returns
  to the `DEMO_UI` default.
- **Security headers everywhere**: `X-Content-Type-Options: nosniff`,
  `Referrer-Policy: no-referrer`, `Permissions-Policy`,
  `Cross-Origin-Resource-Policy` on every service; the console adds
  `Content-Security-Policy` (script/style `self`, `object-src 'none'`,
  `base-uri 'self'`, `frame-ancestors 'none'`) and `X-Frame-Options: DENY`.
- **Approval notifications**: with `APPROVAL_WEBHOOK_URL` (HMAC-signed via
  `APPROVAL_WEBHOOK_SECRET`) set on the gateway, every held action pushes an
  `approval.required` event to your automation (Slack/Teams/n8n/PagerDuty via
  a translator); or send the card to a Telegram chat
  (`APPROVAL_TELEGRAM_BOT_TOKEN` + `APPROVAL_TELEGRAM_CHAT_ID`). The console also notifies in-page: a red pending-counter on
  the Approvals heading plus a toast when a new pending approval appears.
  Full setup, payload, signature verification and receiver recipes:
  [Notifications.md](Notifications.md).
- **Token minting is secret-bound.** `POST /token` mints only with the
  delegation's agent secret; minting for legacy delegations without a digest
  requires `TOKENSVC_ALLOW_NO_SECRET_MINT=1` (dev only — leave unset).

- **Public endpoints and gateway traffic are rate-limited (GCRA).**
  `tokensvc` (`POST /token`, `/token/exchange`) defaults to 60 req/min
  (`TOKENSVC_RATE_LIMIT_PER_MIN`), and `web` (`GET /oidc/login`) defaults to
  30 req/min (`WEB_RATE_LIMIT_PER_MIN`). On `gateway` (≥ `1.0.37`) and its
  egress proxy (`:8088`), multi-layer GCRA rate limiting and DoS protections
  are active by default (backed by Redis across replicas when `REDIS_URL` is
  set, with automatic local in-memory fallback if Redis is unreachable; `/healthz`
  is always exempt). Over-limit responses return `429 Too Many Requests` with
  standard `RateLimit-Limit`, `RateLimit-Remaining`, `RateLimit-Reset`, and
  `Retry-After` headers; saturated concurrency returns `503` with `Retry-After: 1`.
  Set any `*_PER_MIN`, `GATEWAY_MAX_CONCURRENT_REQUESTS`, or
  `GATEWAY_MAX_BODY_BYTES` variable to `0` to disable that layer (for example
  during high-throughput benchmarks):

  | Gateway variable | Default | Purpose |
  |---|---|---|
  | `GATEWAY_RATE_LIMIT_IP_PER_MIN` / `BURST` | `300` / `60` | Pre-auth per-client-IP rate limit across gateway and proxy routes |
  | `GATEWAY_RATE_LIMIT_PRINCIPAL_PER_MIN` / `BURST` | `120` / `30` | Post-auth per-delegation (or agent) rate limit before PDP/upstream calls |
  | `GATEWAY_RATE_LIMIT_AUTH_PER_MIN` / `BURST` | `60` / `15` | Strict per-IP cap on `/oauth/*`, `POST /v1/signups`, failed `X-Admin-Token`, and failed bearer/SPIFFE auth |
  | `GATEWAY_RATE_LIMIT_GLOBAL_PER_MIN` / `BURST` | `0` / `0` | Optional aggregate request limit across all clients (`0` = off) |
  | `GATEWAY_MAX_CONCURRENT_REQUESTS` | `512` | Max concurrent in-flight requests before `503` load shedding |
  | `GATEWAY_MAX_BODY_BYTES` | `4194304` | Max request body size (`4 MiB`; returns `413` if exceeded) |
  | `GATEWAY_TRUSTED_PROXIES` | *(empty)* | Comma-separated trusted proxy IPs/CIDRs; when empty, `X-Forwarded-For` is ignored to prevent IP spoofing |
- **Postgres and Redis are not published to the LAN** in the demo compose —
  only the services reach them over the compose network.
- **Supply-chain scans are clean.** `govulncheck` (Go toolchain 1.26.9 +
  current x/net, x/text) and Trivy (HIGH/CRITICAL, all four images: OS
  packages, service binaries, the unpack tool, the OPA engine) report zero
  findings.

Scan note: an OWASP ZAP baseline + full scan against the console and the
three core APIs reports **zero fails**; the remaining warnings are accepted
informational noise — cacheability of 302 redirects, session-management
detection on the OIDC flow, `script-src 'unsafe-inline'` in the CSP (pages
ship inline scripts; nonce-based CSP is follow-up work), the words
"user"/"token" appearing in benign JS comments, and the IdP-proxy responses
relayed from Dex. Under active scan, an anonymous client can reach only
`/api/config` (public metadata) — every actionable API answers 401, and
POST-only APIs 404. Re-run both against your own deployment after changing
any exposure:
`docker run --rm --network host zaproxy/zap-stable zap-baseline.py -t http://<host>:8083/ -r report.html`.
The playground's full journey (SSO sign-in → session-gated probe delegation →
probes → broken-edit rejection → hot reload → restore) is covered by a checked-in
end-to-end test: from the agent-gateway repo run `make e2e-playground` while
this stack is up.

---

## 6. Enterprise-grade production deployment

### 6.1 Persistence tier — the first thing to change

Memory-only persistence means state is lost on restart and cannot be shared
between replicas. Production always uses:

```yaml
environment:
  - PERSISTENCE=postgres
  - DATABASE_URL=postgres://agentgw:secret@postgres:5432/agent_gateway?sslmode=disable
  - REDIS_URL=redis://redis:6379/0
```

* The Postgres schema (`delegations`, `approvals`, `audit_events`) is created
  and version-migrated automatically on service start-up — **no separate
  migration job**. Multiple replicas starting concurrently are safe.
* Redis powers: instant jti (token-id) revocation that reaches enforcement in
  milliseconds even for tokens that are still cryptographically valid, and the
  optional decision cache.
* Keep Redis even when you do not need revocation latency — services log a
  warning per request when Redis is configured but unreachable, and revocation
  silently degrades to "deleted delegation" checks (which still work via the
  database in `authz`).

### 6.2 High availability thesis

All four services are **stateless** with `PERSISTENCE=postgres`:

| Component | HA pattern |
|---|---|
| `gateway`, `tokensvc`, `authz` | N identical replicas behind an internal load balancer. No sticky sessions required — no server-side session state exists. Scale the gateway to absorb your agent traffic; two replicas each of authz/tokensvc are usually sufficient. |
| `web` | 1–2 replicas behind your TLS terminator (external LB). Cookie-based OIDC state means any replica can validate the callback. |
| Postgres | Use a managed HA instance (AWS RDS/Aurora, Azure Flexible Server, Cloud SQL) or an operator like CloudNativePG / Zalando. Regular point-in-time recovery, backups of the `audit_events` table matter — it is your legal record. |
| Redis | Managed Redis (ElastiCache/Azure Cache) with `appendonly yes`, or a sentinel cluster. Losing Redis is survivable (revocation falls back to database lookups), but do not run a memory-only Redis in production for revocation consistency. |

#### Network placement and cloud edge integration

Treat Agent Gateway as the **policy enforcement point**, not as a replacement
for your cloud firewall, load balancer, or API-management layer. Place the
gateway on every route from an agent to a protected tool or API. Protect the
upstream too: agents must not have a second network path that bypasses the
gateway.

A common layout is:

```text
Agents ──HTTPS──► existing public/private edge ──► gateway :8080 ──► protected tools/APIs
Agents ──HTTPS──► approved token route ──────────► tokensvc :8082
Humans ──HTTPS──► existing edge ─────────────────► web console :8083

gateway / tokensvc / web ──private service network──► authz :8081
gateway / authz / tokensvc ──private network────────► Postgres / Redis
gateway ──approved private route────────────────────► protected tools/APIs
```

#### Proposed zoned BFF/API integration pattern

This is **one proposed way to integrate Agent Gateway into an existing
customer estate**: retain the existing public frontend/BFF entry and private
Business Services and Data Services APIs, adding an Agent Gateway
enforcement tier for agent-governed calls. It is an illustrative pattern,
not a mandate to replace existing API gateways, network zones, or security
controls. The customer decides whether and how to adapt it to their landing
zone, trust boundaries, requirements, and platform choices.

The default deployment examples do not create this enterprise topology.
Docker Compose is a single-host quickstart, and the k3s manifests target the
selected Kubernetes cluster. The provider-specific `aws` and `gcp` branches
also have deployment defaults scoped to a target AWS account or Google Cloud
project and region; they do not automatically integrate Agent Gateway into
an existing customer's zoned network. Implementing the proposal requires
adapting deployment automation/IaC for the target environment, network
connectivity, routing, and firewall controls.

The highlighted path in each provider diagram is for agent-governed calls.
Ordinary browser or mobile user requests can keep their existing end-user
authentication path unless they also need delegation-based authorization.
The PEP evaluates the operation that reaches its configured upstream. If
each downstream operation needs a separate policy decision, route that path
through a PEP too; BFF fan-out is not independently evaluated automatically.

The provider diagrams are **representative placement proposals, not
deployment blueprints**. “Zones” indicate logical trust boundaries; the
customer must implement them with actual routing, firewall policies,
identities, and service endpoints. For the provider-specific patterns and
deployment-script scope, see the [AWS branch architecture
guide](https://github.com/stevef1uk/agent-gateway-runtime/blob/aws/docs/Architecture.md)
and [Google Cloud branch architecture
guide](https://github.com/stevef1uk/agent-gateway-runtime/blob/gcp/docs/gcp/architecture.md).

The exact routes depend on how agents and operators create delegations and
obtain tokens. Publish only the required endpoints: agents need the gateway
for governed calls and tokensvc to mint tokens; human users need the console,
and any direct delegation-management API should be exposed only if your
workflow requires it. Keep service-to-service APIs, databases, and caches
private unless a specific deployment need requires otherwise.

| Listener | Network access guidance |
|---|---|
| `gateway :8080` | Route agent tool/API traffic through this listener. An external or internal HTTPS edge may terminate TLS and forward to it. Preserve the request path, method, body, and authorization and Agent Gateway headers. |
| `tokensvc :8082` | Agents need the token-mint endpoint. Make it reachable only from the intended agent/client networks, directly or through an HTTPS edge route. Apply edge rate limits as defense in depth; tokensvc also has its own mint rate limit. |
| `web :8083` | Make the console reachable by intended human administrators over HTTPS, with the configured OIDC sign-in flow. Restrict its network audience where practical. |
| `authz :8081` | Keep service-to-service traffic private. If humans or a provisioning service must call its delegation API directly, expose only the required access path and restrict who can reach it. |
| `gateway :8088` (optional) | This is a separate forward-proxy listener for governed outbound traffic, including HTTP `CONNECT`; it is not an ordinary tool/API HTTP route. Give it a deliberate path from the agent or sandbox network, configure proxy authentication and allowed source networks, and do not expose it as an unrestricted public proxy. |
| Postgres / Redis | Keep them on private data subnets or equivalent; allow connections only from the Agent Gateway services that need them. Do not publish database ports to agent or public networks. |

An existing load balancer, ingress, WAF, or API-management service can provide
TLS termination, routing, edge filtering, health checks, and rate limiting in
front of the gateway. Those controls complement—but do not replace—the
gateway's per-request delegation and policy checks. Configure the edge so it
does not strip or rewrite `Authorization`, `X-Agent-Tool`,
`X-Agent-Resource`, or `X-Agent-Action`, and ensure it forwards the request
body unchanged. Keep a direct-to-upstream route unavailable to agent
networks.

For ordinary HTTP tool/API calls, an existing API gateway may be suitable if
it supports the required private backend connectivity, paths, headers, body
sizes, timeouts, and response behavior. Do not assume that an API-management
HTTP route can front the optional `:8088` forward proxy: proxy traffic,
especially `CONNECT`, has different protocol and routing requirements.
Configure health checks against the service `/healthz` endpoints and permit
them only from the relevant load-balancer or platform health-check sources.

For example, AWS deployments might use an ALB or a supported API Gateway
integration for HTTPS application traffic; GCP deployments might use an
external Application Load Balancer or a supported API Gateway backend.
Internal load balancing and private network controls should keep
service-to-service and data-store traffic off the public path. These are
placement examples, not drop-in cloud configurations: exact products and
settings depend on where the containers run, how the edge connects to private
backends, and whether the `:8088` proxy is enabled. Validate those details
against the current AWS or GCP service documentation and your organization's
networking standards.

### 6.3 Kubernetes example

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: agent-gateway-runtime
type: Opaque
stringData:
  jwt_secret: "<openssl rand -hex 32>"
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: agent-gateway-gateway
spec:
  replicas: 3
  selector: { matchLabels: { app: agent-gateway-gateway } }
  template:
    metadata:
      labels: { app: agent-gateway-gateway }
    spec:
      containers:
        - name: gateway
          image: stevef1uk/agent-gateway-gateway:1.0.24
          ports: [{ containerPort: 8080 }]
          env:
            - name: PERSISTENCE
              value: postgres
            - name: DATABASE_URL
              valueFrom: { secretKeyRef: { name: agent-gateway-db, key: url }}
            - name: REDIS_URL
              value: redis://redis:6379/0
            - name: AUTHZ_URL
              value: http://agent-gateway-authz:8081
            - name: JWT_SECRET
              valueFrom: { secretKeyRef: { name: agent-gateway-runtime, key: jwt_secret }}
            - name: UPSTREAM_URL
              value: https://tools.internal.corp
          volumeMounts:
            - { name: customer-key, mountPath: /keys, readOnly: true }
            - { name: licence,      mountPath: /licences, readOnly: true }
          readinessProbe:
            httpGet: { path: /healthz, port: 8080 }
            initialDelaySeconds: 10
          livenessProbe:
            httpGet: { path: /healthz, port: 8080 }
            periodSeconds: 15
          resources:
            requests: { cpu: 250m, memory: 256Mi }
            limits: { cpu: "1", memory: 512Mi }
          # Decrypt-and-run needs writable scratch space:
          volumeMounts: [{ name: scratch, mountPath: /tmp }]
      volumes:
        - name: customer-key
          secret: { secretName: agent-gateway-customer-key }
        - name: licence
          secret: { secretName: agent-gateway-licence }
        - name: scratch
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata: { name: agent-gateway-gateway }
spec:
  selector: { app: agent-gateway-gateway }
  ports: [{ port: 8080, targetPort: 8080 }]
```

* Secrets must contain per-service licences using the exact expected names:
  `authz.token`, `tokensvc.token`, `gateway.token`, `web.token` (for secret
  keys) so each container finds its file at `/licences/<service>.token`.
* Do the same for authz/tokensvc/web deployments.
* The `gateway` container decrypts into `/tmp`, so if you harden with
  `readOnlyRootFilesystem: true` you must provide a writable `emptyDir` at
  `/tmp` (both the images install curl and tzdata; no other write paths exist).

### 6.4 Upgrades

1. Pull the new image tag and recreate one service at a time
   (`web` → `tokensvc` → `authz` → `gateway`). Rolling restarts are safe
   because state lives in Postgres/Redis; `schema_migrations` makes schema
   upgrades automatic and idempotent.
2. Keep `JWT_SECRET` stable across upgrades — order flow is halted (401s)
   only if you regenerate it; then existing agent tokens are invalidated.

### 6.5 Licence lifecycle

A licence token is a vendor-signed file carrying an expiry date. When your
licence is nearing expiry the vendor issues a replacement file.

```bash
# swap the licence and restart — groups all four services
cp new.license.token keys/license.token
docker compose restart authz tokensvc gateway web
```

An expired licence produces a clear start-up failure (see §8), so an outage
cannot happen silently. Plan for a licence-renewal runbook ticket 30 days
before expiry.

---
### 6.6 Reinstalling on a new k3s cluster

If you need to deploy Agent Gateway to a fresh k3s cluster, the core resources
are portable, but these items must be in place first:

**Ingress controller** — Traefik (or equivalent) with `ingressClassName: traefik`
configured. Install with:
```bash
kubectl apply -f https://traefik.io/traefik.yaml
```

**cert-manager** with a `ClusterIssuer` named `letsencrypt-prod` (for TLS). Quick
install:
```bash
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.16.0/cert-manager.yaml
# Then create the ClusterIssuer (HTTP-01 or DNS-01 challenge)
```

**Required secrets** in the `agentgw` namespace:
- `agentgw-secrets` (keys: `JWT_SECRET`, `GATEWAY_ADMIN_TOKEN`, `POSTGRES_PASSWORD`) —
  create with `./k3s/create-secrets.sh`; it generates independent random values
- `agentgw-telegram` (keys: `bot_token`, `chat_id`) — for approval Telegram cards
- `agentgw-keys` (keys: `license.token`, `customer_private.pem`) — licence + decryption key
- `agent-gateway-runtime` (key: `jwt_secret`) — shared 32-byte HMAC secret
- Any other secrets your deployment references (`POSTGRES_PASSWORD`, `JWT_SECRET`, `GATEWAY_ADMIN_TOKEN`)

**Supporting services** — Postgres 14+ and Redis 7+ (if `PERSISTENCE=postgres`).
The deployment creates the Postgres schema automatically on first start.

**Docker-pulled images** — multi-arch tags under `stevef1uk`:
- `stevef1uk/agent-gateway-gateway:1.0.28` (OAuth layer + per-tool MCP enforcement)
- `stevef1uk/agent-gateway-mcpsrv:1.0.1` (CRM MCP server with `find_customer` + `delete_customer`)
- `stevef1uk/agent-gateway-authz:1.0.12` (authorisation service)
- `stevef1uk/agent-gateway-tokensvc:1.0.5` (token minting)
- `stevef1uk/agent-gateway-web:1.0.44` (admin UI)

**DNS** — `agw.sjfisher.com` must resolve to the k3s cluster IP (A record) or a
CNAME to a reachable hostname. The ingress watches this host for OAuth callbacks
and Let's Encrypt challenges.

**k3s manifest deployment**:
```bash
./k3s/create-secrets.sh
kubectl apply -f k3s/agentgw.yaml
# Then verify:
kubectl -n agentgw get pods -l app=gateway-mcp
kubectl -n agentgw get ingress agentgw-ingress
# Test (resolve hostname to cluster IP first):
curl -k --resolve agw.sjfisher.com:443:<cluster-ip> https://agw.sjfisher.com:443/healthz
```

**Provision the connector's delegation (before first Claude connect)** — run
`k3s/create-claude-delegation.sh` (see [Claude-Integration.md](Claude-Integration.md)
for why the console form is insufficient): it mints a verified ID token,
creates a delegation with the discovery actions (`initialize`, `list`) plus
your tool names, an approval rule on destructive tools, a 12-hour TTL
(agent-configurable), and rebinds it to the subject your browser sign-in
actually uses. Auto-bind in the OAuth flow requires **exactly one** active
delegation — `--replace` revokes previous ones for the same agent first.

**Adding more MCP servers under the same Ring** — `k3s/add-mcp-server.sh <name>`
(verified end-to-end; see [Integration-Patterns.md](Integration-Patterns.md)
Pattern C) generates each server ClusterIP-only + a dedicated PEP instance +
its ingress path + path-scoped delegation, and saves the manifest
(`k3s/mcp-<name>.yaml`) so the new server is committed code.

**Post-deploy verification**:
- `GET /healthz` on each service returns `{"status":"ok"}`
- OAuth flow: add `https://agw.sjfisher.com/mcp` as custom connector in claude.ai,
  complete sign-in, verify `tools/list` and `tools/call add_customer`
- Approval flow: "delete that customer" → 202 hold → approve via Telegram card or
  console at `https://agw.sjfisher.com` → executes once
- Audit: `SELECT ts, agent_id, tool, action, outcome, reason FROM audit_events
    WHERE resource LIKE '/mcp%' ORDER BY ts DESC LIMIT 20;`

*Tip: the `k3s/agentgw.yaml` manifest in this repo already includes all the
Deployments, Services, Ingress and Dex config. The only cluster-specific items
are the ingress controller, cert-manager + issuer, DNS, and the secrets listed
above.*

### 6.7 Observability

Agent Gateway provides operational visibility across the gateway, authorization
service, token service and web console:

* **Structured logs and request correlation** — JSON logs on stderr include
  request IDs, methods, route templates, status codes and durations. Responses
  expose `X-Request-ID`; request-aware logs also include trace and span IDs when
  tracing is enabled. Collect logs with your existing log shipper.
* **Distributed tracing** — optional OpenTelemetry instrumentation propagates
  W3C trace context across inbound HTTP requests and instrumented outgoing calls,
  including authorization checks, gateway upstream forwarding and console calls.
  Jaeger can display the resulting multi-service request waterfall.
* **Trace-linked security audit** — audit records retain their independent,
  sampling-independent persistence and gain trace and span IDs when tracing is
  enabled. Use `approval_id` to correlate human decisions and later retries,
  which are separate requests and traces.
* **Metrics** — HTTP request counts, request-duration histograms and audit-write
  attempt counts are exported over OTLP/HTTP to an OpenTelemetry Collector or
  compatible backend. Health checks are excluded from request telemetry.

To enable export, first use the supported image versions listed in the
[Observability guide](Observability.md#image-versions), then set
`OTEL_ENABLED=true` and `OTEL_EXPORTER_OTLP_ENDPOINT` to your Collector's base
URL on each relevant service. Export is off by default outside the optional
Compose observability override; JSON logs remain available without a Collector.

See [Observability](Observability.md) for the Compose Collector override,
Kubernetes and managed-service configuration, authentication, sampling and data
handling. Follow [Observability with Jaeger](Observability_With_Jaegar.md) for a
ready-to-run local trace viewer and a real six-span tool-call walkthrough. The
Jaeger demo uses in-memory trace storage and leaves metrics in Collector log
summaries; configure persistent tracing and metrics backends for production.

## 7. Integrating with enterprise systems

### 7.1 Postgres — schema you can extend

```sql
delegations(id, user_id, agent_id, expires_at, revoked_at, created_at, data jsonb)
approvals (id, delegation_id, action_hash, status, approver_id, created_at,
           expires_at, decided_at, consumed, consumed_at, data jsonb)
audit_events(id, ts, request_id, user_id, agent_id, delegation_id,
             identity_from, tool, resource, action, tenant, args_hash,
             outcome, reason, policy_id, approval_id, approver_id,
             status_code, duration_ms)
```

Use these tables for BI/Compliance reporting; copy or stream `audit_events`
into your SIEM (Splunk, QRadar, Sentinel) with any Postgres CDC/ETL tool
(Debezium, Airbyte, pg_sync). Every allow/deny/approval becomes a row.

### 7.2 OIDC — bring your own IdP

Set on `authz` (and `web` for humans using the console):

```yaml
environment:
  - OIDC_ISSUER_URL=https://tenant.okta.com       # exact /issuer advertised
  - OIDC_CLIENT_ID=agent-gateway
```

Notes collected from real integrations:

* The **issuer string must be byte-identical** to what your IdP advertises in
  `/.well-known/openid-configuration` — redirect host names count. Point to
  discovery URL of the actual tenant, not a load balancer that might resolve
  differently (failures surface as `oidc discovery against "<url>"`).
* The ID token must carry `aud = OIDC_CLIENT_ID`.
* Admin web UI — register your deployment's callback:
  `https://<your-web-host>/oidc/callback`.
* For high-SSO domains (Okta, Entra ID, Keycloak) keep the default discovery
  interval; rotation of the IdP's signing keys is picked up verbatim.
* Dex (bundled in `deploy/dex`) is a reference on-prem OIDC provider if you
  want to keep identity on your network.

### 7.3 SPIFFE / SPIRE — zero-bearer-token agent identity

For platforms where agents already hold a workload identity, run the gateway
in mTLS mode instead of bearer tokens:

```yaml
environment:
  - ENABLE_SPIFFE=true
  - SPIFFE_WORKLOAD_API=unix:///run/spire/sockets/agent.sock
volumes:
  - type: bind
    source: /run/spire/agent-sockets
    target: /run/spire/sockets
```

The gateway then exposes a TLS listener and reads each agent's verified
SPIFFE ID from its X.509 SVID; the delegation connects an agent identity to
rights, and no token ever appears on the wire. Order of ops: run SPIRE agent
as a sidecar, then mount the workload API socket, then start the gateway.

### 7.4 Placement of the gateway

Existing agents already call back ends and MCP servers directly — the
migration patterns for inserting this gateway without rewriting them
(one-line config swap, DNS-level insertion, MCP fronting, egress control,
legacy-credential handling) are in
[Integration-Patterns.md](Integration-Patterns.md).

Decide where enforcement happens in your traffic path:

* **Inlined gateway (recommended)** — agents call the gateway; it forwards
  allowed requests to `UPSTREAM_URL`. One extra hop protects many tools.
* **Sidecar** — deploy one gateway next to one tool, each tool with its own
  licence, delegation rules, independent blast radius.
* **Library** — for Go-native teams: the `internal/gateway` package can be
  called as a library without a sidecar container; containerization is then
  only for licencing and binaries you want separated from your app.

---

## 8. Troubleshooting

| Symptom (exact startup/log text) | Cause | Fix |
|---|---|---|
| `No licence token found at /licences/<svc>.token` | Licence mount missing | Mount the token file per service with the right name |
| `ERROR: Licence has expired on <date>` | Licence past expiry | Obtain a new licence from your vendor; replace, restart |
| `license required: provide -license-token <path>` | Licence present but no `-license-token` was passed by the entrypoint (env overridden?) | Do not override `LICENCE_TOKEN_PATH` unless you know what you are doing |
| `Customer private key not found at /keys/customer_private.pem` | Key not mounted | Mount `customer_private.pem` read-only at `/keys` |
| `Encrypted payload <svc>.enc not found` | Wrong image build or a stripped image | Re-pull the vendor image |
| `open backends: redis ping: dial tcp … connection refused` | Redis URL unreachable from inside the network | Use the service/DNS name, not `localhost`; check Redis is running |
| `migrate: …` on `authz`/`gateway` | Postgres down or credentials bad | Check `DATABASE_URL`; ensure DB exists and has ACLs |
| `oidc discovery against "<url>"` | IdP unreachable, or issuer string mismatch | Fix `OIDC_ISSUER_URL`, verify with `curl <issuer>/.well-known/openid-configuration` |
| `user identity could not be verified: … no ID token presented` | Delegation created without an ID token while OIDC is enabled | Sign in via web UI, or pass the `id_token` in the delegation request body |
| Gateway `401 unauthorized: authorization scheme must be Bearer` | Missing/wrong auth header | Use `Authorization: Bearer <agent token>` |
| Gateway `403` after a delegation revoke | Working as intended — revocation is enforced instantly | Obtain a new delegation |
| tokensvc `delegation unavailable` / `dial … :8081 refused` | `AUTHZ_URL` wrong inside your network | Use the compose/K8s service DNS name |

Health endpoints — `GET /healthz` on every service — return
`{"status":"ok"}`; wire them into your orchestrator probes (§6.3) and your
monitoring. Service logs are plain JSON on stdout suitable for any log shipper
(Fluentd/Filebeat → ELK/CloudWatch).

---

## 9. Operations checklist (print this)

* [ ] `JWT_SECRET` set to a random 32-byte value on authz, tokensvc, gateway
* [ ] `PERSISTENCE=postgres` with a managed, HA database
* [ ] `REDIS_URL` set; append-only / managed instance
* [ ] `OIDC_ISSUER_URL` set to your enterprise IdP
* [ ] Licence token for each service mounted read-only; renewal date in your calendar
* [ ] `customer_private.pem` stored as a secret, never in images; never commited
* [ ] `UPSTREAM_URL` pointing at your real tool backend
* [ ] `audit_events` streamed to your SIEM
* [ ] TLS terminating at the web UI / gateway LB (the container listeners are
      plain HTTP by design to sit behind your own TLS termination — or use
      SPIFFE mTLS mode for end-to-end encryption)
* [ ] `docker compose pull` with pinned image digests scheduled for upgrade windows

---

*Questions or issues with your licence: contact your vendor support channel
with the output of `docker compose logs <svc>` and your licence expiry date.*
