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
#   ./scripts/test-pyiceberg.sh
#
# Требует предварительно собранный образ метастора:
#   ./scripts/build.sh 1.12.0

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "${SCRIPT_DIR}")"

COMPOSE_FILE="docker-compose.test.yml"

cd "${REPO_ROOT}"

if docker image inspect iceberg-rest:1.12.0 >/dev/null 2>&1; then
  echo ">>> Using existing image iceberg-rest:1.12.0"
else
  echo ">>> iceberg-rest:1.12.0 not found, building it from source..."
  "${SCRIPT_DIR}/build.sh" 1.12.0
fi

cleanup() {
  echo ">>> Tearing down test stack"
  docker compose -f "${COMPOSE_FILE}" down -v --remove-orphans >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo ">>> Running PyIceberg integration test"
docker compose -f "${COMPOSE_FILE}" up --build --abort-on-container-exit --exit-code-from pyiceberg-test