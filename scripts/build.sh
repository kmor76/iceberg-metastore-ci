#!/usr/bin/env bash
#
# Сборка образа Iceberg REST Metastore из исходников (локально).
#
# Использование:
#   ./scripts/build.sh [версия]
#
# Пример:
#   ./scripts/build.sh 1.12.0
#
# Переменные окружения:
#   ICEBERG_GIT_REF  — git-тег/ветка apache/iceberg (по умолчанию apache-iceberg-<версия>)
#   ICEBERG_SRC_URL  — URL исходников, если нужен fork/зеркало

set -euo pipefail

ICEBERG_VERSION="${1:-1.12.0}"
ICEBERG_GIT_REF="${ICEBERG_GIT_REF:-apache-iceberg-${ICEBERG_VERSION}}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "${SCRIPT_DIR}")"

echo ">>> Build Iceberg REST metastore"
echo "    version: ${ICEBERG_VERSION}"
echo "    git ref: ${ICEBERG_GIT_REF}"

docker build \
  --build-arg ICEBERG_VERSION="${ICEBERG_VERSION}" \
  --build-arg ICEBERG_GIT_REF="${ICEBERG_GIT_REF}" \
  -t "iceberg-rest:${ICEBERG_VERSION}" \
  -t iceberg-rest:latest \
  "${REPO_ROOT}"

echo ">>> Done. Images: iceberg-rest:${ICEBERG_VERSION}, iceberg-rest:latest"