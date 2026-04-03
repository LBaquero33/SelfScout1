#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${APP_DIR}/.env.hosted"

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "Missing ${ENV_FILE}. Copy .env.hosted.example and set real salts first." >&2
  exit 1
fi

cd "${APP_DIR}"
docker compose --env-file "${ENV_FILE}" -f docker-compose.hosted.yml up -d --build

echo "Hosted stack started."
echo "App URL: http://localhost:3838"
