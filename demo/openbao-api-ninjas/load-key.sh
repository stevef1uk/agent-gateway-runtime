#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ "$1" != "--check" ]; }; then
  echo "Usage: bash openbao-api-ninjas/load-key.sh [--check]" >&2
  exit 1
fi
payload="$(python3 -c '
import json, os, stat, sys
path = "openbao-api-ninjas/.env"
try:
    info = os.stat(path)
    if not stat.S_ISREG(info.st_mode) or info.st_mode & 0o077:
        sys.exit("Key file must be a regular file accessible only to its owner (chmod 600).")
    with open(path, encoding="utf-8") as file:
        lines = [line.rstrip("\r\n") for line in file]
except OSError as exc:
    sys.exit(f"Cannot read {path}: {exc.strerror}")
values = [line[len("API_NINJAS_KEY="):] for line in lines if line.startswith("API_NINJAS_KEY=")]
if len(values) != 1 or not values[0] or values[0] != values[0].strip() or values[0][0] in "\"\x27":
    sys.exit("Set exactly one non-empty, unquoted API_NINJAS_KEY in the key file.")
json.dump({"value": values[0]}, sys.stdout)
')"
if [ "${1:-}" = "--check" ]; then
  unset payload
  echo "API Ninjas key file is ready."
  exit 0
fi
printf '%s' "$payload" | docker compose --project-directory . -f docker-compose.yml -f openbao-api-ninjas/compose.yml \
  exec -T bao-ninjas bao kv put -mount=secret gateway/api-ninjas - >/dev/null
unset payload
echo "API Ninjas key loaded into the local OpenBao dev server."
