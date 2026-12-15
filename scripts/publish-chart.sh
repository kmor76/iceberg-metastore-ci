#!/usr/bin/env bash
#
# Сборка (helm package) и публикация Helm chart Iceberg Metastore
# в OCI-реестр GitHub (GHCR).
#
# Выполняет Helm-команды ВНУТРИ Docker-контейнера (alpine/helm), поэтому
# устанавливать helm на хост не требуется. Если helm установлен на хосте и
# HELM_DOCKER != 1 — используется локальный helm.
#
# Использование:
#   ./scripts/publish-chart.sh [--no-login]
#
# По умолчанию публикует в:
#   oci://ghcr.io/{owner}/charts/iceberg-metastore
#
# Переменные окружения:
#   REGISTRY       — адрес реестра (по умолчанию ghcr.io)
#   CHART_OWNER    — владелец пакета (по умолчанию из git remote)
#   CHART_CHANNEL  — "каталог" чартов в GHCR (по умолчанию charts)
#   GHCR_USER      — логин для helm registry login (с GHCR_TOKEN)
#   GHCR_TOKEN     — personal access token (classic) со scope write:packages
#   HELM_IMAGE     — образ helm для docker (по умолчанию alpine/helm:3.15.4)
#   HELM_DOCKER    — "1" — принудительно через docker, даже если helm установлен
#   CHART_DIR      — каталог чарта (по умолчанию charts/iceberg-metastore)
#   CHART_DIST     — каталог для упакованного .tgz (по умолчанию dist)
#
# Для локальной публикации подойдёт токен gh CLI, но ему нужен scope
# write:packages:  gh auth refresh --scopes write:packages

set -euo pipefail

REGISTRY="${REGISTRY:-ghcr.io}"
CHART_CHANNEL="${CHART_CHANNEL:-charts}"
CHART_DIR="${CHART_DIR:-charts/iceberg-metastore}"
CHART_DIST="${CHART_DIST:-dist}"
HELM_IMAGE="${HELM_IMAGE:-alpine/helm:3.15.4}"

NO_LOGIN=0

for arg in "$@"; do
  case "${arg}" in
    --no-login) NO_LOGIN=1 ;;
    --help|-h)
      sed -n '1,32p' "$0"
      exit 0
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "${SCRIPT_DIR}")"
cd "${REPO_ROOT}"

# --- выбираем способ запуска helm -------------------------------------------
USE_DOCKER_HELM=0
if [ "${HELM_DOCKER:-}" = "1" ]; then
  USE_DOCKER_HELM=1
elif ! command -v helm >/dev/null 2>&1; then
  USE_DOCKER_HELM=1
fi

if [ "${USE_DOCKER_HELM}" = "1" ]; then
  command -v docker >/dev/null 2>&1 || {
    echo "ERROR: helm не установлен и docker не найден. Установите helm (>=3.8) или docker." >&2
    exit 1
  }
  echo ">>> helm через docker: ${HELM_IMAGE}"
  RUN_HELM=(docker run --rm -v "${REPO_ROOT}:/apps" -w /apps "${HELM_IMAGE}")
else
  echo ">>> helm локальный: $(command -v helm)"
  RUN_HELM=(helm)
fi

[ -f "${CHART_DIR}/Chart.yaml" ] || {
  echo "ERROR: не найден ${CHART_DIR}/Chart.yaml (задайте CHART_DIR)." >&2
  exit 1
}

# --- owner из git remote (если не задан явно) --------------------------------
if [ -z "${CHART_OWNER:-}" ]; then
  REMOTE_URL="$(git config --get remote.origin.url 2>/dev/null \
    || git config --get remote.github.url 2>/dev/null || true)"
  REMOTE_PATH="${REMOTE_URL%.git}"
  case "${REMOTE_PATH}" in
    *://*) REMOTE_PATH="${REMOTE_PATH#*://}"; REMOTE_PATH="${REMOTE_PATH#*/}" ;;
    *:*@*|*@*:*) REMOTE_PATH="${REMOTE_PATH##*:}" ;;
  esac
  CHART_OWNER="${REMOTE_PATH%%/*}"
fi

if [ -z "${CHART_OWNER:-}" ] || [ "${CHART_OWNER}" = "${REMOTE_PATH}" ]; then
  echo "ERROR: не удалось определить owner из git remote." >&2
  echo "       Задайте CHART_OWNER явно." >&2
  exit 1
fi

OCI_PREFIX="oci://${REGISTRY}/${CHART_OWNER}/${CHART_CHANNEL}"

CHART_NAME="$(grep -E '^name:' "${CHART_DIR}/Chart.yaml" | awk '{print $2}')"
CHART_VERSION="$(grep -E '^version:' "${CHART_DIR}/Chart.yaml" | awk '{print $2}')"

TGZ_REL="${CHART_DIST}/${CHART_NAME}-${CHART_VERSION}.tgz"
TGZ="${REPO_ROOT}/${TGZ_REL}"

TARGET="${OCI_PREFIX}/${CHART_NAME}"
echo ">>> helm package ${CHART_DIR}"
echo "    target: ${TARGET}:${CHART_VERSION}"

# --- 1. Упаковка --------------------------------------------------------------
rm -rf "${REPO_ROOT}/${CHART_DIST}"
mkdir -p "${REPO_ROOT}/${CHART_DIST}"
"${RUN_HELM[@]}" package "${CHART_DIR}" --destination "${CHART_DIST}"
[ -f "${TGZ}" ] || { echo "ERROR: пакет не найден: ${TGZ}" >&2; exit 1; }
echo "    packaged: ${TGZ}"

# --- 2. Проверка/аутентификация + публикация -----------------------------------
# Логин и push выполняются в ОДНОМ docker-запуске, чтобы зарегистрированные
# OCI-креды были доступны push-у (контейнер эфемерный).
if [ "${NO_LOGIN}" = "1" ]; then
  echo ">>> Login skipped (--no-login)"
elif [ -n "${GHCR_USER:-}" ] && [ -n "${GHCR_TOKEN:-}" ]; then
  echo ">>> helm registry login ${REGISTRY} (user=${GHCR_USER})"
elif command -v gh >/dev/null 2>&1 && gh auth token >/dev/null 2>&1; then
  GHCR_USER="$(gh api user --jq .login)"
  GHCR_TOKEN="$(gh auth token)"
  echo ">>> helm registry login ${REGISTRY} (gh CLI, user=${GHCR_USER})"
else
  echo "ERROR: задайте GHCR_USER и GHCR_TOKEN (scope write:packages), либо --no-login." >&2
  exit 1
fi

if [ -n "${GHCR_TOKEN:-}" ]; then
  LOGIN_PUSH='echo "$GHCR_TOKEN" | helm registry login "$REGISTRY" --username "$GHCR_USER" --password-stdin && helm push "$TGZ_REL" "$OCI_PREFIX"'
else
  LOGIN_PUSH='helm push "$TGZ_REL" "$OCI_PREFIX"'
fi
if [ "${NO_LOGIN}" = "1" ]; then
  LOGIN_PUSH='helm push "$TGZ_REL" "$OCI_PREFIX"'
fi

echo ">>> helm push ${TGZ_REL} -> ${TARGET}"
if [ "${USE_DOCKER_HELM}" = "1" ]; then
  docker run --rm -i --entrypoint sh \
    -e REGISTRY="${REGISTRY}" \
    -e GHCR_USER="${GHCR_USER:-}" \
    -e GHCR_TOKEN="${GHCR_TOKEN:-}" \
    -e OCI_PREFIX="${OCI_PREFIX}" \
    -e TGZ_REL="${TGZ_REL}" \
    -v "${REPO_ROOT}:/apps" -w /apps "${HELM_IMAGE}" -c "${LOGIN_PUSH}"
else
  if [ "${NO_LOGIN}" != "1" ] && [ -n "${GHCR_TOKEN:-}" ]; then
    printf '%s' "${GHCR_TOKEN}" | helm registry login "${REGISTRY}" \
      --username "${GHCR_USER}" --password-stdin
  fi
  helm push "${TGZ_REL}" "${OCI_PREFIX}"
fi

echo ">>> Done."
echo "    Установка:"
echo "    helm install iceberg ${TARGET} --version ${CHART_VERSION}"
