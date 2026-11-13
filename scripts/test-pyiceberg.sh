#!/usr/bin/env bash
#
# Запуск PyIceberg-интеграционного теста против Iceberg REST метастора локально.
#
# Последовательность:
#   1. поднять метастор (iceberg-rest:1.12.0) с томом данных;
#   2. собрать образ PyIceberg-теста и запустить pytest;
#   3. остановить и удалить весь стек и том.
#
# Использование:
#   ./scripts/test-pyiceberg.sh [--no-cache]
#
# Флаг --no-cache (или переменная окружения NO_CACHE=1) отключает
# использование кэша Docker при сборке образов (и метастора, если его
# приходится собирать, и тестового образа PyIceberg).
#
# Требует предварительно собранный образ метастора:
#   ./scripts/build.sh 1.12.0

set -euo pipefail

NO_CACHE_ARGS=()

for arg in "$@"; do
  if [ "${arg}" = "--no-cache" ]; then
    NO_CACHE_ARGS+=("--no-cache")
  fi
done

if [ "${NO_CACHE:-}" = "1" ]; then
  NO_CACHE_ARGS+=("--no-cache")
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "${SCRIPT_DIR}")"

COMPOSE_FILE="docker-compose.test.yml"

cd "${REPO_ROOT}"

if docker image inspect iceberg-rest:1.12.0 >/dev/null 2>&1; then
  echo ">>> Using existing image iceberg-rest:1.12.0"
else
  echo ">>> iceberg-rest:1.12.0 not found, building it from source..."
  "${SCRIPT_DIR}/build.sh" ${NO_CACHE_ARGS[@]+"${NO_CACHE_ARGS[@]}"} 1.12.0
fi

cleanup() {
  echo ">>> Tearing down test stack"
  docker compose -f "${COMPOSE_FILE}" down -v --remove-orphans >/dev/null 2>&1 || true
}
trap cleanup EXIT

if [ "${#NO_CACHE_ARGS[@]}" -gt 0 ]; then
  echo ">>> Running PyIceberg integration test (docker cache disabled)"
  # docker compose up не принимает --no-cache; пересобираем образ без кэша отдельно.
  docker compose -f "${COMPOSE_FILE}" build --no-cache
else
  echo ">>> Running PyIceberg integration test"
fi
docker compose -f "${COMPOSE_FILE}" up --build --abort-on-container-exit --exit-code-from pyiceberg-test
