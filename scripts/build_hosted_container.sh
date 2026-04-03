#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE_TAG="${1:-selfscout-baseball-web:latest}"

cd "${APP_DIR}"
docker build -f Dockerfile.web -t "${IMAGE_TAG}" .

echo "Built image: ${IMAGE_TAG}"
