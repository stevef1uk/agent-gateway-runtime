#!/usr/bin/env bash
set -uo pipefail

SIGNER_ID='https://github.com/stevef1uk/agent-gateway/.github/workflows/sign-main-images.yml@refs/heads/main'
OIDC_ISSUER='https://token.actions.githubusercontent.com'
images=(
  docker.io/stevef1uk/agent-gateway-authz@sha256:293459badab4fa262c9a6fe9cc32056915fa556477b15dbf1463388995709250
  docker.io/stevef1uk/agent-gateway-tokensvc@sha256:2d66dc557f7359b0dd92fe013ea912eda8a308bbcc8f87cfaf747c5cfaaea876
  docker.io/stevef1uk/agent-gateway-gateway@sha256:6591f0a74bf94f1d722008bac209b92d97c44d34cc66a489f883535b9b2faab0
  docker.io/stevef1uk/agent-gateway-web@sha256:c5fc9505a06ef2126b7c98b5c4165c97e513b5dd9d73a453751c5bd7cad71935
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
