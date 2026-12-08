#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
if [ ! -f openbao-api-ninjas/.env ]; then
  echo "Create openbao-api-ninjas/.env from .env.example and add your revocable test key first." >&2
  exit 1
fi
bash openbao-api-ninjas/load-key.sh --check

export CATALOG_DEMO_UPSTREAM_URL=https://api.api-ninjas.com
export DEX_ISSUER_URL=http://dex:5556/dex
export OIDC_CONNECTOR_ID=
echo "Starting the local catalog gateway with the API Ninjas upstream and OpenBao overlay."
docker compose --project-directory . -f docker-compose.yml -f openbao-api-ninjas/compose.yml \
  up -d --build --wait gateway-api-catalog-demo tokensvc
bash openbao-api-ninjas/load-key.sh
bash openbao-api-ninjas/check.sh
