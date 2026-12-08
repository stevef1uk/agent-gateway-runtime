# OpenBao and API Ninjas demo

This local demo adds an OpenBao-backed provider to the existing
`catalog-demo` gateway without rebuilding the gateway image. It uses the
separate provider in `../credential-provider`, configured for one reference,
agent (`api-ninjas-demo-agent`), resource (`/api-catalog-demo`), and `read`
action. The key is read from KV v2 `secret/gateway/api-ninjas` on each
authorized request; the Console does not store or manage it.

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

## Test without an API Ninjas account

From `demo/`, with Docker Compose, Go image build access, `curl`, `python3`,
and the existing demo licence and key files:

```bash
bash openbao-api-ninjas/test.sh
```

This starts a separate Compose project named `openbao-ninjas-test` on
loopback ports 15556 and 18080-18082 and 18095. It uses a dummy key and a
local fake API, not API Ninjas. It verifies injection, authorization, audit,
rotation, provider outage and recovery. The test resets its fixture key each
time; do not use this project for real credentials. Port overrides are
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
   to rotate the value or reload it after the dev server restarts. Never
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
