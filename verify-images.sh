#!/usr/bin/env bash
set -uo pipefail

SIGNER_ID='https://github.com/stevef1uk/agent-gateway/.github/workflows/sign-main-images.yml@refs/heads/main'
OIDC_ISSUER='https://token.actions.githubusercontent.com'
images=(
  docker.io/stevef1uk/agent-gateway-authz@sha256:293459badab4fa262c9a6fe9cc32056915fa556477b15dbf1463388995709250
  docker.io/stevef1uk/agent-gateway-tokensvc@sha256:2d66dc557f7359b0dd92fe013ea912eda8a308bbcc8f87cfaf747c5cfaaea876
  docker.io/stevef1uk/agent-gateway-gateway@sha256:ec667c0a07d71b887b6a77b603bd0e83f6ba4b4bfc61a37b6c4d4444edd309f0
  docker.io/stevef1uk/agent-gateway-web@sha256:73a92a2a77095e3db272af66bab84b6c4bff8f5f2a627e227d32489ad0b892a2
)

if ! command -v cosign >/dev/null 2>&1; then
  printf 'Error: cosign is not installed or is not on PATH.\n' >&2
  exit 127
fi

failed=0
for image in "${images[@]}"; do
  printf '\nVerifying %s\n' "$image"
  if cosign verify \
    --certificate-identity "$SIGNER_ID" \
    --certificate-oidc-issuer "$OIDC_ISSUER" \
    "$image"; then
    printf 'PASS: %s\n' "$image"
  else
    status=$?
    printf 'FAIL (exit %d): %s\n' "$status" "$image" >&2
    failed=1
  fi
done

if (( failed )); then
  printf '\nOne or more image signatures could not be verified.\n' >&2
  exit 1
fi

printf '\nAll four image signatures verified successfully.\n'
