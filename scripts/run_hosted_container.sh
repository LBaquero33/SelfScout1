#!/usr/bin/env bash
set -euo pipefail

IMAGE_TAG="${1:-selfscout-baseball-web:latest}"
HOST_PORT="${HOST_PORT:-3838}"

if [[ -z "${SELFSCOUT_DB_BACKEND:-}" ]]; then
  echo "SELFSCOUT_DB_BACKEND is required (recommend: postgres)." >&2
  exit 1
fi

if [[ "${SELFSCOUT_DB_BACKEND}" == "postgres" && -z "${SELFSCOUT_DB_URL:-${DATABASE_URL:-}}" ]]; then
  echo "Set SELFSCOUT_DB_URL or DATABASE_URL for postgres mode." >&2
  exit 1
fi

docker run --rm -it \
  -p "${HOST_PORT}:3838" \
  -e PORT=3838 \
  -e HOST=0.0.0.0 \
  -e SELFSCOUT_DB_BACKEND \
  -e SELFSCOUT_DB_URL \
  -e DATABASE_URL \
  -e SELFSCOUT_DB_HOST \
  -e SELFSCOUT_DB_PORT \
  -e SELFSCOUT_DB_NAME \
  -e SELFSCOUT_DB_USER \
  -e SELFSCOUT_DB_PASSWORD \
  -e SELFSCOUT_DB_SSLMODE \
  -e SELFSCOUT_DB_GSSENCMODE \
  -e SELFSCOUT_PASSWORD_SALT \
  -e SELFSCOUT_RECOVERY_SALT \
  -e SELFSCOUT_SESSION_TOKEN_SALT \
  -e SELFSCOUT_SESSION_TTL_DAYS \
  -e SELFSCOUT_MEDIA_ROOT \
  -e SELFSCOUT_MEDIA_BASE_URL \
  -e SELFSCOUT_MEDIA_RESOURCE_PREFIX \
  "${IMAGE_TAG}"
