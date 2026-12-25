# Main image release notes

**Release date:** 2026-12-08

**Image versions:** Authz `1.0.17`, TokenSvc `1.0.11`, Gateway `1.0.40`, Web `1.0.64`

This release adds the Pluggable Credential Broker and Console Credential Vault
(for both REST APIs and MCP servers) on top of the multi-layer GCRA rate
limiting and DoS protection across the gateway and egress proxy. All four
images are multi-platform and include BuildKit SBOM and provenance
attestations. Each image digest is signed with keyless Cosign through the
main-branch GitHub Actions workflow.

## Main image change

- **Upstream auth-header isolation (`gateway 1.0.40`)**: unconditionally strips
  inbound agent authentication headers (`Authorization`, `DPoP`,
  `Proxy-Authorization`, `X-API-Key`) before upstream forwarding (preserving
  configured upstream credential injection afterward) and sanitizes echoed auth
  headers on reverse-proxy responses.
- **External credential providers (`gateway 1.0.39`)**: separately deployed
  providers can supply credentials over a restricted Unix socket without a
  gateway rebuild. See [Upstream Credentials](docs/Upstream-Credentials.md)
  and the local [OpenBao demo](docs/Demos.md#credential-provider-demo--mock-and-openbao).
- **Credential mirror fix (`web 1.0.64`)**: MCP credential deletion now
  matches the mirrored credential by resource and agent, and mirror failures
  are reported so operators can retry.
- **Pluggable Credential Broker & Console Credential Vault (`gateway 1.0.38`, `web 1.0.63`)**:
  - Gateway PEP resolves and injects upstream credentials (API key, Bearer, Basic, custom header) strictly *after* authorization and human approval succeed, strips inbound agent auth headers and echoed upstream response auth headers, zeroes secret bytes after forwarding, and audits only non-secret metadata (`credential_provider`, `credential_ref`, `credential_outcome`).
  - Write-only Console management UI (`Protected APIs & MCP Servers → 🔑 Credentials` and Onboarding Wizard Step 1) and admin/console APIs (`/v1/credentials/`, `/api/credentials`) backed by Postgres `upstream_credentials` (`0003_credentials.sql`) with optional AES-256-GCM at-rest encryption (`CREDENTIALS_ENCRYPTION_KEY`).
  - Pluggable file-based `CredentialProvider` registry (`CREDENTIALS_CONFIG_PATH`, `CREDENTIALS_PROVIDERS_PATH`, `CREDENTIALS_ROUTES_PATH`) with local `mock` provider and `/v1/credentials/health`.
  - See [Upstream Credentials](docs/Upstream-Credentials.md), [UI Walkthrough §7](docs/UI-Walkthrough.md#7--upstream-credentials-write-only-vault), and [API Reference](docs/API.md).

- **Multi-layer GCRA rate limiting and DoS protection (`gateway 1.0.37` and egress proxy)**:
  - Pre-auth concurrency shedding (`GATEWAY_MAX_CONCURRENT_REQUESTS`, default `512` → `503`), optional global limit (`GATEWAY_RATE_LIMIT_GLOBAL_PER_MIN`), and per-IP rate limiting (`GATEWAY_RATE_LIMIT_IP_PER_MIN`/`BURST`, default `300/min`, burst `60` → `429` with standard `RateLimit-*` and `Retry-After` headers; `/healthz` exempt).
  - Stricter auth/public edge limits (`GATEWAY_RATE_LIMIT_AUTH_PER_MIN`/`BURST`, default `60/min`, burst `15`) on `/oauth/*`, `POST /v1/signups` (with 4 KiB payload cap), failed `X-Admin-Token` attempts, and failed bearer/SPIFFE auth.
  - Post-auth per-delegation/agent rate limiting (`GATEWAY_RATE_LIMIT_PRINCIPAL_PER_MIN`/`BURST`, default `120/min`, burst `30`) isolating noisy agents before PDP or upstream calls.
  - Spoof-proof client IP extraction (`GATEWAY_TRUSTED_PROXIES`), bounded request body size (`GATEWAY_MAX_BODY_BYTES`, default `4 MiB` → `413`), HTTP `ReadHeaderTimeout` / `MaxHeaderBytes` hardening, debounced 429 audit records, and Redis-backed distributed GCRA with automatic local in-memory fallback.
  - See [Benchmarking](docs/Benchmarking.md#rate-limiting-during-benchmarks-gateway--1037) for disabling limits during throughput benchmarks and [Deployment Guide](docs/Deployment-Guide.md) for all environment variables.
- **Bounded rate-limit memory (`authz 1.0.17`, `tokensvc 1.0.11`, `web 1.0.62`)**:
  - Capped in-process `MemoryLimiter` key tables (`65536` entries) with expired/earliest-reset eviction so spoofed floods cannot exhaust memory.

## Demo, policy, and deployment changes

- The demo Compose API Wizard examples route through dedicated policy
  enforcement gateways to their intended upstream services.
- The OPA demo policy validates spend amounts and counts as non-negative
  integers, gives explicit reasons for invalid values, and compares numeric
  values consistently when API inputs are strings or numbers.
- Demo instructions now distinguish the local Dex fixture from hardened
  Google and Microsoft sign-in, document tunnel callback setup, and explain
  how to combine OPA and egress overlays.
- Demo scripts and guides were corrected and expanded for Go proxy,
  OpenShell/OpenClaw, OAuth, FreeRide, environment variables, and teardown.
- K3s examples no longer embed reusable JWT/admin credentials. Secret
  creation, tenant onboarding, smoke checks, and their documentation use
  generated credentials and the current secret workflow.
- Compose host ports are loopback-bound except for the documented Docker
  bridge listener needed by container-based testing.
- Added image verification instructions that distinguish publisher
  signatures, SBOM/provenance attestations, and secure-packager runtime keys.
- Corrected approval-expiry guidance to state that the current main gateway
  image does not honor `APPROVAL_TTL`; the pilot requires a supporting build.

## Security hardening and scan status

- The checked-in K3s manifest no longer contains reusable JWT, admin, or
  database credentials. `k3s/create-secrets.sh` generates independent secrets
  and validates existing credentials before deployment.
- The demo creates high-entropy JWT and admin secrets in ignored `demo/.env`.
  The local Dex fixture account (`alice@example.com` / `password`) is
  intentionally insecure and loopback-demo-only; it is not suitable for
  production or security testing.
- The tracked Dex template contains no upstream provider credentials.
  `demo/configure-idp.py` supports Google and Microsoft Entra ID, validates
  issuer/callback consistency, and writes the generated secret-bearing config
  with owner-only permissions. The hardened Compose overlay also requires an
  explicit allowlist of verified administrator emails.
- The demo OPA policy fails closed for negative, fractional, or otherwise
  invalid spend/count values and compares numeric approval conditions
  consistently.

STRIX assessments on 17 November 2026 reported six Medium findings in the
local demo stack and four in the pre-production stack (three Medium, one Low).
At a high level, the reports covered unsafe HTML handling, request-routing and
authorization edge cases, malformed policy inputs, OAuth client
authentication, and insecure callback transport. Separate full-stack main
Compose assessments reported one Critical, two Medium, and one Low finding; a
later run reported two Critical findings. At a high level, these involved
operator-authentication trust, token trust boundaries, path/approval scope
enforcement, and approval integrity. These findings are recorded here as
assessment results; this runtime release does not claim that every
product-level finding is resolved.

The latest completed STRIX run on 17 November (21:43 UTC) reported no
confirmed findings for the unauthenticated JSON API it tested. That deep
black-box assessment was limited to that API surface; it did not cover the
full Compose stack, the web console, Dex, Google/Microsoft sign-in, or
authenticated API behavior. Its zero-finding result does not supersede the
broader findings above or constitute a full-stack security certification.
The demo OPA policy changes address malformed amount/count handling; rerun a
full-stack assessment against the exact release images and hardened IdP
configuration before treating the remaining findings as closed.

## Published images and verification

The table below records the multi-platform OCI index digests for the versioned
main images. Compose pins these immutable digests. Gateway `latest` points to
the signed `1.0.40` digest.

| Service | Version | OCI index digest |
|---|---|---|
| Authz | `1.0.17` | `sha256:293459badab4fa262c9a6fe9cc32056915fa556477b15dbf1463388995709250` |
| TokenSvc | `1.0.11` | `sha256:2d66dc557f7359b0dd92fe013ea912eda8a308bbcc8f87cfaf747c5cfaaea876` |
| Gateway | `1.0.40` | `sha256:7b053ed355952773c516424f3ddbce53b50e64db446d5ea061df77342713fff2` |
| Web | `1.0.64` | `sha256:c5fc9505a06ef2126b7c98b5c4165c97e513b5dd9d73a453751c5bd7cad71935` |

BuildKit attaches SPDX SBOM and SLSA provenance attestations to each image
index. Cosign authenticates the complete OCI index digest,
including its attestation descriptors. The main workflow uses this identity:

```text
https://github.com/stevef1uk/agent-gateway/.github/workflows/sign-main-images.yml@refs/heads/main
```

with OIDC issuer:

```text
https://token.actions.githubusercontent.com
```

To verify the current digests, run `./verify-images.sh` from the repository
root. See
[Container Image Security](docs/Container-Image-Security.md) for the full
digest and SBOM verification steps.

The image refresh does not include managed-tier (`_m`), AWS (`_l`), Azure
(`_azure`), or GCP (`_g`) image streams.
