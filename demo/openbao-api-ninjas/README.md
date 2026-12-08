# OpenBao and API Ninjas demo

This local demo adds an OpenBao-backed provider to the existing
`catalog-demo` gateway without rebuilding the gateway image. It uses the
separate provider in `../credential-provider`, configured for one reference,
agent (`api-ninjas-demo-agent`), resource (`/api-catalog-demo`), and `read`
action. The key is read from KV v2 `secret/gateway/api-ninjas` on each
cache miss after authorization; the Console does not store or manage it.

Choose the [scripted walkthrough](#try-a-real-api-ninjas-key-locally) or the
[Console walkthrough](../../docs/UI-Walkthrough.md#try-api-ninjas-with-an-openbao-credential)
to create the delegation. Both load the key into OpenBao from the local key
file; the Console cannot write to OpenBao.

**Local demo only:** OpenBao is ephemeral dev mode with a public root token,
plaintext internal HTTP and shared demo identities. The `.env` key file is
plaintext and the key is exposed to trusted local processes and containers.
Use only a revocable test key, on a trusted machine, and revoke it afterwards.
This is not a production connector or penetration-test environment. For real
deployments use a secured provider and OpenBao as described in
[Upstream Credentials](../../docs/Upstream-Credentials.md#using-openbao-for-an-api-ninjas-key).

## How the gateway connects to OpenBao

```mermaid
sequenceDiagram
    participant O as Operator
    participant L as Key loader
    participant A as Agent or demo script
    participant G as Catalog gateway and credential broker
    participant Z as AuthZ
    participant P as OpenBao provider
    participant B as OpenBao KV v2
    participant N as API Ninjas

    O->>L: Put API key in local .env and run load-key.sh
    L->>B: Store key at secret/gateway/api-ninjas
    A->>G: Request with delegated agent token
    G->>Z: Check delegation and authorization
    alt Authorized
        Z-->>G: Allow
        G->>P: Request api-ninjas-key over Unix socket
        alt Provider cache hit
            Note over P: Use unexpired cached key
        else Cache miss or expired
            P->>B: Read secret using OpenBao token
            B-->>P: API key
        end
        P-->>G: API key
        G->>N: Forward request with X-Api-Key
        N-->>G: API response
        G-->>A: API response
    else Denied
        Z-->>G: Deny
        G-->>A: Denial without credential lookup
    end
```

1. **Provision:** The operator places the key in the ignored local `.env`.
   `load-key.sh` sends it to the demo OpenBao server; the Console's credential
   form is not involved.
2. **Authorize:** The agent sends its delegated token to the dedicated
   `gateway-api-catalog-demo` service. The gateway checks authorization with
   AuthZ before requesting any upstream credential.
3. **Resolve:** For `/api-catalog-demo`, the gateway's
   [`credentials.json`](credentials.json) selects its built-in `external`
   adapter and the reference `api-ninjas-key`. The adapter sends the reference
   and verified request context to the separate `bao-ninjas-provider`
   container over HTTP on a shared Unix socket. The provider checks the
   allowed agent, resource, action and reference. On a cache miss it maps the
   reference to `secret/gateway/api-ninjas` and reads its `value` from OpenBao.
4. **Forward:** The provider returns the key to the gateway. The gateway
   injects it as `X-Api-Key` in the server-to-server request to API Ninjas;
   the agent uses its own delegated token, not the upstream key. Audit records
   the provider and reference rather than the key.

The gateway does **not** connect to OpenBao directly or need its token: the
provider owns that connection. A different provider can implement the same
socket protocol without rebuilding the gateway. The provider caches the key
in memory for 30 seconds by default; the gateway still authorizes each
request. If the provider is unavailable for a matched route, the gateway
fails closed instead of forwarding the request.

The socket directory's filesystem permissions are the gateway/provider trust
boundary. In this demo, the provider uses a public root token and plaintext
HTTP to OpenBao on the Compose network; these are **not production controls**.
See the [external-provider guidance](../../docs/Upstream-Credentials.md#external-providers-over-a-unix-socket)
for the protocol and production security requirements.

To adapt the demo code for a different secret manager, follow
[Building a provider for another credential store](../../docs/Upstream-Credentials.md#building-a-provider-for-another-credential-store).

### Configure the credential cache

Set `OPENBAO_CACHE_TTL` in `demo/.env` or export it before starting the
Compose overlay. It accepts a Go duration such as `30s` or `1m`; the default
is `30s`. Set it to `0` to disable caching and read OpenBao for every
authorized request. Invalid or negative values prevent the provider from
starting. Recreate the provider after changing the setting; for example, from
`demo/`:

```bash
OPENBAO_CACHE_TTL=0 bash openbao-api-ninjas/run.sh
```

Only the key is cached, in the provider process, after the provider's request
checks; authorization still runs at the gateway on every request. Rotation
or revocation can take up to the TTL to be observed. If OpenBao is unavailable,
an unexpired cached key can still be used; after expiry the provider fails
closed rather than serving stale data. If the provider itself is unavailable,
the gateway fails closed immediately. The provider health check reports
OpenBao's health even while an unexpired key can still be served.

## Test without an API Ninjas account

From `demo/`, with Docker Compose, Go image build access, `curl`, `python3`,
and the existing demo licence and key files:

```bash
bash openbao-api-ninjas/test.sh
```

This starts a separate Compose project named `openbao-ninjas-test` on
loopback ports 15556 and 18080-18082 and 18095. It uses a dummy key and a
local fake API, not API Ninjas. It verifies injection, authorization, audit,
cache expiry and disabled caching, rotation, provider outage and recovery.
The test uses a three-second TTL, then disables it, and resets its fixture key
each time; do not use this project for real credentials. Port overrides are
`NINJAS_DEX_PORT`, `NINJAS_GATEWAY_PORT`, `NINJAS_AUTHZ_PORT`,
`NINJAS_TOKENSVC_PORT` and `NINJAS_UPSTREAM_PORT`. Set
`NINJAS_TEST_PROJECT` to isolate the Compose project name.

To stop only this test project, using the same project name and port overrides:

```bash
docker compose --project-directory . -p openbao-ninjas-test \
  -f openbao-api-ninjas/test-compose.yml -f openbao-api-ninjas/compose.yml down -v
```

## Try a real API Ninjas key locally

This changes the existing `catalog-demo` gateway and its upstream. Stop agents
using that gateway and remove test credentials that must not be sent to API
Ninjas first. It does not change the default `gateway` service. Requires a
working local Console setup; see the [UI walkthrough](../../docs/UI-Walkthrough.md).

1. From `demo/`, create the key file if it does not already exist:

   ```bash
   if [ ! -e openbao-api-ninjas/.env ]; then
     install -m 600 openbao-api-ninjas/.env.example openbao-api-ninjas/.env
   fi
   ```

   Edit `openbao-api-ninjas/.env` and set the single line:

   ```text
   API_NINJAS_KEY=your-revocable-test-key
   ```

   Enter the value unquoted on one line. The file is Git-ignored; never share
   or commit it. The key is not passed through Compose environment variables.
2. From `demo/`, run the scripted walkthrough:

   ```bash
   ./ensure-secrets.sh
   bash openbao-api-ninjas/run.sh
   ```

   The script starts the catalog gateway with the API Ninjas upstream,
   imports the key, creates a five-minute `read` delegation for
   `/api-catalog-demo/v1/quotes`, calls the API, checks denial and audit, and
   revokes the delegation. It requires the quotes endpoint to be enabled for
   your API Ninjas account. No Console configuration is required. The
   catalog gateway is exposed only on loopback port 18080 (override with
   `NINJAS_GATEWAY_PORT`); stop the isolated test first if it uses that port.
   The script changes the running `catalog-demo` gateway, so do not run it
   while other agents depend on that gateway.

   The loader reads the ignored file and sends the key to OpenBao via stdin;
   it does not display the value. Run `bash openbao-api-ninjas/load-key.sh`
   to rotate the value or reload it after the dev server restarts. A cached
   previous value may remain in use until its TTL expires. Never
   paste the key into the Console: Console credentials go to Postgres.
3. Optionally, follow the [Console walkthrough](../../docs/UI-Walkthrough.md#try-api-ninjas-with-an-openbao-credential)
   instead of the scripted delegation, to create and inspect it interactively.
4. Revoke the API key after testing, securely remove the local key file, and
   restore your normal catalog upstream and Compose configuration. Stopping
   the whole Compose project affects all its services; do not use `down -v`
   unless you intend to delete its volumes.

The provider is deliberately fixed to the single demo agent, reference and
path. It is not a general-purpose connector and cannot be configured to
retrieve arbitrary OpenBao secrets.
