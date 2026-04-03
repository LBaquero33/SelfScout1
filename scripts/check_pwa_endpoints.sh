#!/usr/bin/env bash
set -euo pipefail

BASE_URL="${1:-}"
if [[ -z "${BASE_URL}" ]]; then
  echo "Usage: bash scripts/check_pwa_endpoints.sh <https://your-host>" >&2
  exit 1
fi

BASE_URL="${BASE_URL%/}"

echo "Checking PWA endpoints on ${BASE_URL}"
curl -fsS "${BASE_URL}/manifest.webmanifest" | head -n 5
curl -fsS "${BASE_URL}/service-worker.js" | head -n 5
curl -fsS "${BASE_URL}/icons/icon-192.png" >/dev/null
curl -fsS "${BASE_URL}/icons/icon-512.png" >/dev/null
echo "PWA endpoint check passed."
