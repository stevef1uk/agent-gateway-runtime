# Agent Gateway Admin Console — UI Walk-Through Guide

Welcome to the **Agent Gateway Admin Console** (`http://localhost:8083` in local development, or `https://<tenant>.agw.sjfisher.com` in production). 

The Admin Console is a unified control plane for security teams, platform administrators, and AI developers to govern, audit, and safely deploy AI agents connecting to enterprise tools, Model Context Protocol (MCP) servers, and REST APIs.

---

## Table of Contents
1. [Overview & Layout](#1-overview--layout)
2. [Global Header & Traffic-Light Health](#2-global-header--traffic-light-health)
3. [Delegations & Agent Identity Management](#3-delegations--agent-identity-management)
4. [Human-in-the-Loop Approvals](#4-human-in-the-loop-approvals)
5. [System Data Backup & Disaster Recovery](#5-system-data-backup--disaster-recovery)
6. [Protected APIs & MCP Servers Catalog](#6-protected-apis--mcp-servers-catalog)
7. [🔑 Upstream Credentials (Write-Only Vault)](#7--upstream-credentials-write-only-vault)
8. [✨ AI Configuration Assistant (FreeRide)](#8--ai-configuration-assistant-freeride)
9. [5-Step Onboarding Wizard](#9-5-step-onboarding-wizard)
   - [Try the wizard: protect a sample REST API](#try-the-wizard-protect-a-sample-rest-api)
   - [Try API Ninjas with an OpenBao credential](#try-api-ninjas-with-an-openbao-credential)
   - [Optional: add and verify an upstream credential](#optional-add-and-verify-an-upstream-credential)
   - [Try the existing MCP server](#try-the-existing-mcp-server)
10. [🔑 Live Endpoint Tester & Token Playground](#10--live-endpoint-tester--token-playground)
11. [Tenant Audit Trail & Decision Explorer](#11-tenant-audit-trail--decision-explorer)
12. [Approval Notification Channels (Telegram)](#12-approval-notification-channels-telegram)

---

## 1. Overview & Layout

The console is organized into three primary visual zones:

```
+---------------------------------------------------------------------------------------------------+
|  [Logo] Agent Gateway Console     [Traffic Lights: Gateway | Authz | TokenSvc]    [Identity / Sign-Out] |
+---------------------------------------------------------------------------------------------------+
| LEFT COLUMN:                                      | RIGHT COLUMN:                                  |
|  * Active Delegations & Revocation                |  * System Data Backup & Restore                |
|  * Create Delegation Form                         |  * Pending Approvals Queue (Tap-to-Approve)   |
+---------------------------------------------------+-----------------------------------------------+
| FULL-WIDTH LOWER REGION:                                                                          |
|  * Protected APIs & MCP Servers Inventory Table (with 🔑 Credential Vault)                         |
|  * ✨ AI Configuration Assistant (Freeride LLM Router)                                             |
|  * 5-Step Protection Wizard                                                                       |
|  * 🔑 Interactive Live Endpoint Tester & Token Playground                                          |
|  * Tenant Audit Trail & Decision Explorer (Filter, Inspect, cURL Generator)                       |
+---------------------------------------------------------------------------------------------------+
```

---

## 2. Global Header & Traffic-Light Health

At the top of every screen:

- **Cluster Health Bar (`gwTrafficBar`)**:
  - **Gateway**: Live reachability of the Policy Enforcement Point (PEP).
  - **Authz**: Open Policy Agent (OPA) / policy decision engine health.
  - **TokenSvc**: Cryptographic token issuing service health.
  - *Color indicators*: **Green** (Online & healthy), **Amber** (Degraded or sign-in required for status probe), **Red** (Offline).
- **Verified Identity**:
  - Displays the authenticated email or subject (`Signed in as user@example.com · verified ✓`).
  - In local development mode (`admin_locked: false`), a quick developer user selector (`alice` / `bob`) is provided for testing actor simulation.
- **R&D Demo Pages Toggle**:
  - Toggles the exploratory walkthrough demo (`/demo.html`) and live OPA Policy Playground (`/policy.html`).
- **Refresh (`data-act="loadall"`)**:
  - Refreshes all metrics, active delegations, approvals, inventory, and audit records with one click.

---

## 3. Delegations & Agent Identity Management

Delegations represent cryptographically bound authority granted by a human principal to an autonomous AI agent.

### Active Delegations Table
Located in the upper-left panel:
- **Filters**: Quickly filter delegations by status: `active` (default), `revoked`, `expired`, or `all`.
- **Details Displayed**:
  - **Delegation ID**: Unique reference (e.g., `del-4bf250dae...`).
  - **Principal**: Delegating user identity.
  - **Agent ID**: Authorized agent identifier (e.g., `claude-desktop`, `agent-analyst`).
  - **Resources**: Path prefixes governed (e.g., `/mcp`, `/mcp-emotion`, `/api-geocoding/*`).
  - **Actions**: Explicit permitted actions (`tools/call`, `read`, `create`).
  - **Spend Limit**: Financial ceiling enforced per transaction (e.g., `max 100 EUR`).
  - **Max Depth**: Limits downstream agent-to-agent delegation hops.
  - **Expires**: Automatic expiration timestamp.
- **Revocation**:
  - Clicking **Revoke** immediately invalidates the delegation in Postgres and broadcasts a cache eviction to Redis, terminating agent access instantly.

### Create Delegation Form
Enables manual delegation issuance for testing or pre-provisioning agent runners:
1. Specify the **Target Agent ID**.
2. Define comma-separated **Resources** (supports wildcards, e.g. `/api-*`, `/mcp-*`).
3. Set comma-separated **Actions**.
4. (Optional) Set **Spend limit / order** and **Max depth**.
5. Click **Create** to issue the delegation and display the initial access token.

---

## 4. Human-in-the-Loop Approvals

When an agent attempts a sensitive or held action (e.g., `delete_customer`, a refund over threshold, or `emotion_detection_detailed`), the Gateway pauses execution, returns **HTTP 202 Accepted**, and enters an approval request into the queue.

- **Pending Approvals Panel** (Upper-Right):
  - Displays a live badge with the count of actions awaiting human authorization.
  - **Action Details**: Displays the requesting agent, delegating human, target resource, exact tool/action name, and parameter arguments.
- **Cryptographic Action Binding**:
  - Approval binds strictly to the SHA-256 hash of `(resource + action + argument details)`. If the agent modifies parameters upon retry, the decision is invalidated and a fresh approval is requested.
- **Decision Controls**:
  - Click **Approve** to authorize the agent to proceed on its next poll/retry.
  - Click **Deny** to permanently reject the request.
- **Deep Links**:
  - Approvals support deep-linking (`/#approvals?approval=<id>&action=approve|deny`), enabling one-tap approvals from Slack, Microsoft Teams, or Telegram.

---

## 5. System Data Backup & Disaster Recovery

Located at the top right of the console:

### Exporting Tenant State
- **Download Full Backup (`.json`)**: Exports an atomic snapshot of:
  - OPA Policy rules (`authorizer.rego`).
  - Database tables: active/revoked delegations, pending/decided approvals, and upstreams.
  - Optional: check **Include Audit Events** to bundle compliance records into the export.
- **Component Downloads**: Quick one-click buttons to export **DB Only** or **Policy Only** (`authorizer.rego`).

### Restoring from Backup
- Drop or browse for a `.json` backup bundle or `.rego` policy file.
- **Interactive Backup Preview**:
  - Displays bundle metadata, policy line counts, delegation counts, and approval counts before executing.
  - Checkbox controls allow selective restore (e.g., restore policy only, or restore DB only).
- **Automatic Gateway Traffic Pause**:
  - During database restore, the console automatically signals the Gateway PEP to pause external agent traffic (`/v1/maintenance/pause`), performs the atomic database transaction, and automatically resumes traffic once verified.

---

## 6. Protected APIs & MCP Servers Catalog

Located in the lower section, this panel provides an inventory of all protected upstreams connected to the Gateway.

### Inventory Features
- **Visual Catalog**: Lists all registered MCP servers and REST APIs.
- **Filters**: Filter by upstream type (`MCP Server` vs `REST API`) or search by name.
- **Details per Entry**:
  - **Name & Resource Path**: e.g., `emotion` mapped to `/mcp-emotion`, `geocoding` mapped to `/api-geocoding`.
  - **Mode**: URL proxy (`http://...`) or In-Namespace Kubernetes Container.
  - **Credential Column**: Displays a clickable pill (`+ Add key` when none is configured, or `🔑 API Key` / `🔑 Bearer` / `🔑 Basic` / `🔑 Custom` when stored) to open the write-only **Upstream Credentials** panel for that API or MCP server.
  - **Policy Guardrails Popover**: Hover or click to see allowed actions, held actions, and financial ceilings enforced for that upstream.
- **Actions Menu**:
  - **Test**: Opens the Endpoint Tester pre-configured for this upstream.
  - **🔑 Credentials**: Opens the Upstream Credentials panel to store, rotate, or remove API keys, Bearer tokens, or Basic auth secrets for this upstream.
  - **Delete**: Unregisters the upstream, tears down its associated routing, and cleans up any stored upstream credentials for that path.

---

## 7. 🔑 Upstream Credentials (Write-Only Vault)

The **Upstream Credentials** panel allows operators to attach real upstream credentials (API keys, Bearer tokens, HTTP Basic credentials, or custom headers) to any protected **REST API** or **MCP server** so AI agents **never** receive or store those secrets.

> **Core principle:** Agents authenticate to the gateway using only their short-lived delegation token. The gateway injects the upstream credential strictly *after* authorization and any required human approval succeed.

### Managing Credentials for an Upstream
1. In the **Protected APIs & MCP Servers** table, click the **Credential** pill (`+ Add key` or `🔑 …`) on any row — including `/mcp`, `/mcp-emotion`, `/api-refunds`, or any custom upstream — or open **Actions ▾ → 🔑 Credentials**.
2. Review existing credentials listed for that governed path (agent scope, auth type, target header, audit reference, expiry, and last updated metadata — raw secrets are **never** shown).
3. To add or rotate a credential, fill in:
   - **Auth Type**: `API Key Header` (defaults to `X-API-Key`), `Bearer Token` (`Authorization: Bearer `), `HTTP Basic Auth` (`Authorization: Basic `), or `Custom Header`.
   - **Header Name & Value Prefix**: Editable defaults; reserved gateway/hop-by-hop headers (`Host`, `X-Auth-*`, `X-Admin-Token`, etc.) are rejected.
   - **Agent Scope**: `*` applies to all authorized agents for this upstream, or enter a specific `agent_id` to give that agent its own credential override.
   - **Audit Reference (optional)**: Human-readable label recorded in `audit_events` (`credential_ref`).
   - **Expires At (optional)**: Optional expiry timestamp; once expired, the gateway fails closed (`HTTP 502`) until rotated.
   - **Secret Value**: Write-only password input. Leave blank when editing only metadata/expiry on an existing entry, or paste a new value to rotate.
4. Click **💾 Save Credential**. Changes take effect immediately across all gateway PEPs sharing Postgres with no container/pod restarts.
5. Click **Remove** on any stored row to stop credential injection immediately.

You can also configure an optional upstream credential directly inside **Step 1 of the 5-Step Onboarding Wizard** when adding a new API or MCP server. See [Upstream-Credentials.md](Upstream-Credentials.md) and [API.md](API.md#5-upstream-credentials-api) for CLI/API details and optional AES-256-GCM at-rest encryption (`CREDENTIALS_ENCRYPTION_KEY`).

---

## 8. ✨ AI Configuration Assistant (FreeRide)

The AI Configuration Assistant is powered by **FreeRide Proxy**, an OpenAI-compatible router running alongside the gateway that connects to models (Google Gemini, Groq, OpenRouter, Cerebras, etc.) without complex cloud setup.

### How to Use the AI Assistant
1. Click **✨ AI Config Assistant (Freeride)** in the catalog header.
   - *Status Pill*: Shows `[online]` (green) when FreeRide is healthy, or `[offline]` if unreachable.
2. **Choose a Preset or Describe Your Requirement**:
   - Built-in presets available with one click:
     - **Emotion Analysis MCP**: Dedicated MCP gateway on `/mcp-emotion` with basic tools allowed and detailed analysis held for human review.
     - **Customer CRM MCP Server**: CRM tool with `get_customer` allowed and `delete_customer` held.
     - **Geocoding REST API**: Open-Meteo search proxy on `/api-geocoding/v1/*`.
     - **Refunds & Billing API**: Financial endpoint with transactions over 100 EUR held.
   - **Custom Natural Language Prompting**: Type any requirement in plain English (e.g., *"Protect our Internal Stripe Payments API, allowing charges under 500 EUR but holding any customer refund for manager consent"*).
3. Click **✨ Ask Freeride AI to Generate**.
4. **Inspect Recommendations**:
   - The assistant outputs recommended route prefixes, allowed actions, approval actions, policy rules, and human-readable explanations.
5. **Apply**:
   - Click **Use in Protection Wizard** to populate the 5-step onboarding wizard.
   - Click **⚡ Fast-Track Provision** to immediately register the upstream and apply policy rules.

---

## 9. 5-Step Onboarding Wizard

Click **+ Protect API or MCP Server (Wizard)** to configure an upstream manually or review an AI-generated configuration:

| Step | Title | Purpose |
| :--- | :--- | :--- |
| **1** | **Target & Connection** | Choose the service kind, slug, hosting mode, URL and optional upstream credential. |
| **2** | **Tools / Endpoints** | Discover or add MCP tools, or choose REST resource patterns and permitted actions. |
| **3** | **Agent Delegation** | Set the agent ID, lifetime and delegated resource scope. |
| **4** | **Approvals & Caps** | Choose actions requiring approval and optional per-call limits. |
| **5** | **Review, Provision & Test** | Review the settings, provision the service and create the delegation, or create a delegation for an existing service. |

### Try the wizard: protect a sample REST API

This example uses the local Compose demo and JSONPlaceholder's public test API.
It creates an actual delegation and a Console catalog entry. Use a disposable
demo, not a production deployment, and ensure the `catalog-demo` entry and
the chosen agent ID are not already in use; provisioning can update an existing
entry. The sample needs internet access and **no upstream credential**.

1. Start the [local demo](../README.md#try-it-yourself), open
   `http://localhost:8083`, and sign in as the configured operator. The default
   loopback-only demo uses `alice@example.com` / `password`; never use this
   shared account outside the demo.
2. In **Protected APIs & MCP Servers**, click **+ Protect API or MCP Server
   (Wizard)**. In **Target & Connection**, choose **REST / HTTP API**, set
   **Service Slug / Name** to `catalog-demo`, select **Remote Upstream URL**
   and enter `https://jsonplaceholder.typicode.com` as the **Upstream Base
   URL** (without `/posts`). Below the URL, find **Upstream Credential
   (Optional · Write-Only)** and leave its **Upstream Auth Type** at the
   default **None**.
3. In **Tools / Endpoints**, set **Permitted Resource Path Patterns** to
   `/api-catalog-demo/posts/*`. Select **read** only; clear **create**,
   **update** and **delete**.
4. In **Agent Delegation**, set **Agent ID** to a unique test name such as
   `wizard-test-catalog` and choose a short lifetime. Set **Delegated Resource
   Scope** explicitly to `/api-catalog-demo/posts/*` as well: the default can
   include the broader `/api-catalog-demo/*` scope. Clear **Revoke previous
   active delegations** to avoid revoking another delegation.
5. In **Approvals & Caps**, leave approval actions unchecked and the cap at
   zero for this read-only test. In **Review, Provision & Test**, confirm the
   resource scope and `read` action, then click **Provision Protected Service
   & Create Delegation**. The success panel shows a one-time agent secret and
   supplies the access token to the Endpoint Tester. Treat both as secrets.
6. Open **Test Endpoint Live** or the Endpoint Tester. Select `catalog-demo`,
   set method **GET** and path `/api-catalog-demo/posts/1`, and clear any
   query parameters. Click **Send Request**. Expect HTTP 200 and a JSON post
   with `id: 1`.
7. With the **same token**, change only the path to
   `/api-catalog-demo/users/1` and send again. It is outside `/posts/*` and
   should return HTTP 403. Then restore `/api-catalog-demo/posts/1`, click
   **Clear Token**, and send again: expect HTTP 401. Inspect the matching
   allow and deny entries in **Audit Trail & Decision Log**.

Do not use **Mint Fresh Bearer Token Now** for the scope test: it creates a
new, potentially broader delegation and can revoke existing delegations for the
resource. Generated cURL commands can contain live tokens and agent secrets;
do not share them. After testing, revoke the test delegation. Delete the
catalog entry only if you created it for this test: deletion can also remove
stored credentials for that resource.

> **Compose routing:** `catalog-demo` is one of the preconfigured API
> gateways, and the slug and URL must match its configured upstream. If
> `CATALOG_DEMO_UPSTREAM_URL` was changed, enter that configured URL instead.
> Local Compose does not provision arbitrary API gateways; see the
> [README](../README.md#try-it-yourself) for the other preconfigured examples.
> If you see “local Compose mode cannot provision arbitrary API PEPs”, check
> that both the slug and URL match the configured example. If the credential
> section is missing, or you have just pulled an update, check the image
> overrides and recreate the containers as described in the README. A
> `git pull` alone does not update a running Console.

To point `catalog-demo` at another API in local Compose, stop any agents using
it and remove any test credentials that must not be sent to the new upstream.
For example, to use API Ninjas, add or update this line in `demo/.env`
(do not put an API key in the URL):

```text
CATALOG_DEMO_UPSTREAM_URL=https://api.api-ninjas.com
```

From `demo/`, start the local demo with the same value for both the Console
and the dedicated gateway:

```bash
DEX_ISSUER_URL=http://dex:5556/dex \
OIDC_CONNECTOR_ID= \
CATALOG_DEMO_UPSTREAM_URL=https://api.api-ninjas.com \
WEB_ADMIN_EMAILS=alice@example.com \
docker compose up -d
```

These sign-in settings are for the insecure local demo, not hardened or
external-identity-provider deployments.
Sign in again if needed. In the Wizard use the slug `catalog-demo` and the
matching upstream base URL `https://api.api-ninjas.com`; setting the URL in the
Wizard alone does not change the Compose gateway. To restore JSONPlaceholder,
remove the override from `demo/.env`, then run:

```bash
DEX_ISSUER_URL=http://dex:5556/dex \
OIDC_CONNECTOR_ID= \
CATALOG_DEMO_UPSTREAM_URL= \
WEB_ADMIN_EMAILS=alice@example.com \
docker compose up -d
```

### Try API Ninjas with an OpenBao credential

The Console cannot save a credential into OpenBao. Its credential fields
write to Postgres. Instead, the local OpenBao demo imports your key from a
Git-ignored `.env` file and configures the `catalog-demo` gateway to retrieve
it after authorization. This uses an insecure, ephemeral OpenBao dev server:
use only a revocable test key on a trusted machine. To create and test a
delegation without the Console, use the [scripted walkthrough](../demo/openbao-api-ninjas/README.md#try-a-real-api-ninjas-key-locally).

1. Follow step 1 of [Try a real API Ninjas key locally](../demo/openbao-api-ninjas/README.md#try-a-real-api-ninjas-key-locally)
   to create `demo/openbao-api-ninjas/.env` and set `API_NINJAS_KEY`. From
   `demo/`, set `CATALOG_DEMO_UPSTREAM_URL=https://api.api-ninjas.com` in
   `demo/.env`, then run:

   ```bash
   ./ensure-secrets.sh
   DEX_ISSUER_URL=http://dex:5556/dex OIDC_CONNECTOR_ID= WEB_ADMIN_EMAILS=alice@example.com \
     docker compose --project-directory . -f docker-compose.yml -f openbao-api-ninjas/compose.yml \
     up -d --build --wait web
   bash openbao-api-ninjas/load-key.sh
   ```

   Repeat the loader after an OpenBao restart or a key rotation. Stop the
   isolated test project first if it is using port 18080.
2. Sign in to the Console and open **+ Protect API or MCP Server (Wizard)**.
   In **Target & Connection**, choose **REST / HTTP API**, set slug
   `catalog-demo`, select **Remote Upstream URL**, and enter
   `https://api.api-ninjas.com`. Leave **Upstream Auth Type** at **None**:
   entering the key here would store it in Postgres, not OpenBao. The
   credential pill in the Console reflects its own store, not this static
   OpenBao route.
3. In **Tools / Endpoints**, select **read** only and enter the governed path
   for an endpoint enabled on your account, for example
   `/api-catalog-demo/v1/quotes`. Clear the other actions. In **Agent
   Delegation**, use the exact agent ID `api-ninjas-demo-agent` and set
   **Delegated Resource Scope** to that same path. This demo provider rejects
   other agents, routes and actions. Choose a short lifetime and clear
   **Revoke previous active delegations** unless that is intended.
4. In **Approvals & Caps**, leave approval actions unchecked and the cap at
   zero. In **Review, Provision & Test**, confirm the path and action, then
   select **Provision Protected Service & Create Delegation**. Protect the
   one-time agent secret and token.
5. Open **Test Endpoint Live**, select `catalog-demo`, and send **GET**
   `/api-catalog-demo/v1/quotes` with the resulting token and any parameters
   required by the endpoint. A successful response depends on your API
   Ninjas account and key. In **Audit Trail & Decision Log**, look for
   `credential_provider=openbao`, `credential_ref=api-ninjas-key` and
   `credential_outcome=acquired`. The gateway retrieves the key from OpenBao
   and injects `X-Api-Key`; it does not send the key to the agent.
6. With the same token, try another path outside the delegated scope and
   expect **403**. Clear the token and retry the authorized path for **401**.
   An acquired audit event proves acquisition, not that API Ninjas accepted
   the key; check the upstream response too. Do not share generated cURL
   commands, tokens or traces. Revoke the delegation and test key afterwards.

The included [automated local test](../demo/openbao-api-ninjas/README.md#test-without-an-api-ninjas-account)
uses a fake API and dummy key to verify injection, rotation, outage and
recovery without sending a key to API Ninjas. For production integration
requirements, see [Using OpenBao for an API Ninjas key](Upstream-Credentials.md#using-openbao-for-an-api-ninjas-key).

### Optional: add and verify an upstream credential

The public JSONPlaceholder example does not need a credential. **Do not send
real or test secrets to that public service.** For an API or MCP server you
control, configure a separate test upstream and use a dummy or revocable test
credential. In local Compose, the upstream URL must match the configured
gateway for that slug; changing the Console entry alone does not reconfigure
the gateway. Before storing a real credential, configure at-rest encryption
as described in [Upstream Credentials](Upstream-Credentials.md).

1. In wizard **Target & Connection**, select the required **Upstream Auth
   Type**, enter the header/prefix if applicable, set **Agent Scope** to `*`
   or the exact agent ID, and enter the **Secret Value**. Complete provisioning
   to save it. Alternatively, use **+ Add key** or **Actions → Credentials**
   on the existing service, enter the same details and click **Save Credential**.
   The secret is write-only; use a non-secret audit reference if desired.
2. Send an allowed test request using the delegation token. In **Audit Trail &
   Decision Log**, inspect the event for the test agent and resource. When the
   Console store supplies a credential, look for `credential_provider` =
   `console-store` and `credential_outcome` = `acquired`, plus
   `credential_ref`. A static provider route takes precedence over the Console
   store. An acquired credential indicates the gateway acquired it, not that
   the upstream accepted it.
3. To verify receipt, use an upstream **you control** that validates the
   dummy credential and reports only success or failure, without logging or
   echoing it. Compare an allowed request with the correct credential to one
   with the test credential removed or deliberately invalid. Remove or rotate
   the test credential afterwards.

Browser Developer Tools can show the browser-to-gateway request and response,
but **not** the separate server-to-server request or its injected header.
Do not copy or share Network traces, cURL commands, tokens or credential
values. See [Upstream Credentials](Upstream-Credentials.md) for details.

### Try the existing MCP server

The disposable local demo includes a CRM MCP server behind the existing
`/mcp` gateway. This example creates only a delegation; it does not deploy or
modify the server.

1. Sign in as above and open **+ Protect API or MCP Server (Wizard)**. Choose
   **MCP Server**, set **Service Slug / Name** to `default` (the preview
   should show `/mcp`), and set the upstream URL to `http://mcpsrv:8091`.
   Leave the optional upstream credential as **None**.
2. In **Tools / Endpoints**, select only `list_customers`; clear any other
   selected tools. If it is not listed, enter `list_customers` and click
   **+ Add Tool**. The wizard also includes `initialize` and `list` for MCP
   discovery.
3. In **Agent Delegation**, choose a unique agent ID such as
   `wizard-test-mcp`, a short lifetime and resource scope `/mcp`. Clear
   **Revoke previous active delegations**. Leave approval choices and the
   cap unset for this read-only test.
4. Review the scope and actions, then select **Create / Refresh Delegation
   Only (skip k8s deploy)**, not **Provision Protected Service**. Open the
   Endpoint Tester with the resulting token and select `/mcp`.
5. Choose **MCP tools/list** and send the POST request: expect HTTP 200 and a
   tool list. Then choose **MCP list_customers** and send: expect HTTP 200
   with the demo customer records. Check the `list` and `list_customers`
   entries in the audit trail, then revoke the test delegation.

For further MCP examples, see [Protecting an MCP server](Protecting-Your-MCP.md)
and [Demo 9](Demos.md#demo-9--mcp-under-the-gateway-demo_mcp-demosh-openclaw-edition).
As with REST, an upstream credential can be added from the service's
**Credentials** action when required. An arbitrary new MCP slug needs a
corresponding gateway deployment; registering a catalog entry alone does not
create one in local Compose.

---

## 10. 🔑 Live Endpoint Tester & Token Playground

Test tools and policies directly from the browser without leaving the console:

1. Click **🔑 Get Token & Test Endpoints** to toggle the testing panel.
2. **Target Service**:
   - The dropdown automatically discovers all registered services (`/mcp`, `/mcp-emotion`, `/api-geocoding`, etc.).
3. **Preset Scenarios**:
   - Select predefined test cases:
     - *Allowed Tool Call*: verifies permitted tools succeed immediately (HTTP 200).
     - *Approval-Held Call*: triggers a human approval hold (HTTP 202).
     - *Over-Limit Call*: tests policy threshold rejection.
4. **Token Generation**:
   - Click **🔑 Mint Token for Scenario** to automatically generate a valid delegation and audience-scoped bearer JWT.
5. **Execute**:
   - Click **Send Governed Request** to dispatch the call through the Gateway PEP.
6. **Response Viewer**:
   - Displays verdict badge (**ALLOW**, **HELD 202**, or **DENY**), latency in milliseconds, exact request URI, and syntax-highlighted JSON output.
   - If an action is held, an interactive alert directs you straight to the Pending Approvals panel above.

---

## 11. Tenant Audit Trail & Decision Explorer

Every single call across all protected MCP servers and APIs is audited with cryptographic provenance.

### Filtering Audit Events
- **Outcome Filter**: Filter by `all outcomes`, `allow`, `approval_required (held)`, `deny`, or `error`.
- **Resource Filter**: Filter by specific protected endpoint (e.g. `/mcp`, `/mcp-emotion`).
- **Action / Tool Input**: Filter by tool name (e.g., `delete_customer`, `emotion_detection_basic`).
- **Agent & User ID**: Filter by specific agent identifier or human principal.
- **Search**: Free-text search matching reason, policy ID, or client application.
- **Row Limit**: Select between 50, 100, 250, or 500 rows.

### Structured Log Inspection
- Each row displays: **Timestamp**, **Outcome Pill**, **Resource**, **Action / Tool**, **Agent & Client**, **User**, **Policy Verdict / Reason**, and **Latency**.
- Click **Inspect** on any row to expand the full structured JSON audit record.
- Click **Copy JSON** to copy the event for SIEM or incident response.

### Equivalent cURL Generator
- Click **Show Equivalent cURL** to see exact commands for querying audit events:
  - **Via Console Session API**: for automated scripts reusing your browser session.
  - **Via Direct Gateway Operator API**: for SIEM integrations (Splunk, Datadog) using `X-Admin-Token`.

---

## 12. Approval Notification Channels (Telegram)

Configure real-time push alerts when actions require human approval:

1. Locate the **Approval notifications — Telegram** panel in the console.
2. Enter your **Bot Token** (obtained from `@BotFather`).
3. Enter your **Chat ID** (personal chat or security operations room).
4. Click **Test & Save Configuration**:
   - The Gateway validates the token against Telegram's API and dispatches a test message.
   - In Kubernetes, credentials are saved securely in your tenant namespace Secret.
5. When an agent attempts an action flagged for approval, your Telegram bot instantly sends an alert with action details and deep-links to Approve or Deny.
