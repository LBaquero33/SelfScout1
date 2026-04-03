#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${APP_DIR}"

docker compose -f docker-compose.hosted.yml down

echo "Hosted stack stopped."
