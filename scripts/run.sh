#!/usr/bin/env bash
#
# Локальный запуск Iceberg REST Metastore с персистентным томом.
# Метаданные (SQLite-файл) и warehouse сохраняются в каталоге ./data репозитория.
#
# Использование:
#   ./scripts/run.sh [образ:тег]       (по умолчанию iceberg-rest:1.12.0)
#
# Переменные окружения:
#   REST_PORT  — порт для проброса (по умолчанию 8181)

set -euo pipefail

IMAGE="${1:-iceberg-rest:1.12.0}"
REST_PORT="${REST_PORT:-8181}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "${SCRIPT_DIR}")"
DATA_DIR="${REPO_ROOT}/data"

mkdir -p "${DATA_DIR}"

echo ">>> Data volume: ${DATA_DIR}"

exec docker run --rm -it --name iceberg-rest \
  -p "${REST_PORT}:${REST_PORT}" \
  -e CATALOG_REST_PORT="${REST_PORT}" \
  -e REST_PORT="${REST_PORT}" \
  -v "${DATA_DIR}:/var/lib/iceberg" \
  "${IMAGE}"