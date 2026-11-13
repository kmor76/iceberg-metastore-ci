#!/usr/bin/env bash
#
# Сборка образа Iceberg REST Metastore из исходников (локально).
#
# Использование:
#   ./scripts/build.sh [--no-cache] [версия]
#
# Пример:
#   ./scripts/build.sh 1.12.0
#   ./scripts/build.sh --no-cache 1.12.0
#
# Флаг --no-cache (или переменная окружения NO_CACHE=1) отключает
# использование кэша слоёв Docker — все слои собираются заново.
#
# Переменные окружения:
#   ICEBERG_GIT_REF  — git-тег/ветка apache/iceberg (по умолчанию apache-iceberg-<версия>)
#   ICEBERG_SRC_URL  — URL исходников, если нужен fork/зеркало
#   NO_CACHE         — "1" — отключить кэш Docker (аналог флага --no-cache)

set -euo pipefail

NO_CACHE_ARGS=()
ICEBERG_VERSION="1.12.0"

for arg in "$@"; do
  case "${arg}" in
    --no-cache) NO_CACHE_ARGS+=("--no-cache") ;;
    *)          ICEBERG_VERSION="${arg}" ;;
  esac
done

if [ "${NO_CACHE:-}" = "1" ]; then
  NO_CACHE_ARGS+=("--no-cache")
fi

ICEBERG_GIT_REF="${ICEBERG_GIT_REF:-apache-iceberg-${ICEBERG_VERSION}}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "${SCRIPT_DIR}")"

echo ">>> Build Iceberg REST metastore"
echo "    version: ${ICEBERG_VERSION}"
echo "    git ref: ${ICEBERG_GIT_REF}"
if [ "${#NO_CACHE_ARGS[@]}" -gt 0 ]; then
  echo "    docker cache: disabled"
fi

docker build \
  ${NO_CACHE_ARGS[@]+"${NO_CACHE_ARGS[@]}"} \
  --build-arg ICEBERG_VERSION="${ICEBERG_VERSION}" \
  --build-arg ICEBERG_GIT_REF="${ICEBERG_GIT_REF}" \
  -t "iceberg-rest:${ICEBERG_VERSION}" \
  -t iceberg-rest:latest \
  "${REPO_ROOT}"

echo ">>> Done. Images: iceberg-rest:${ICEBERG_VERSION}, iceberg-rest:latest"
