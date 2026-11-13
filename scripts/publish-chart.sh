#!/usr/bin/env bash
#
# Сборка (helm package) и публикация Helm chart Iceberg Metastore
# в OCI-реестр Helm GitFlic.
#
# Использование:
#   ./scripts/publish-chart.sh [--no-login]
#
# По умолчанию публикует на уровне проекта:
#   oci://registry.gitflic.ru/helm/project/{owner}/{project}/iceberg-metastore
#
# Переменные окружения:
#   GITFLIC_REGISTRY  — адрес реестра (по умолчанию registry.gitflic.ru)
#   GITFLIC_LEVEL     — project | company | instance (по умолчанию project)
#   GITFLIC_OWNER     — ownerAlias (по умолчанию из git remote)
#   GITFLIC_PROJECT   — projectAlias (по умолчанию из git remote)
#   GITFLIC_COMPANY   — companyAlias (обязателен при GITFLIC_LEVEL=company)
#   GITFLIC_USER      — логин для helm registry login (с GITFLIC_TOKEN)
#   GITFLIC_TOKEN     — транспортный токен (вместо пароля)
#   CHART_DIR         — каталог чарта (по умолчанию charts/iceberg-metastore)
#   CHART_DIST        — каталог для упакованного .tgz (по умолчанию <CHART_DIR>-dist)
#
# Требуется утилита Helm версии не выше 3.17.3.

set -euo pipefail

GITFLIC_REGISTRY="${GITFLIC_REGISTRY:-registry.gitflic.ru}"
GITFLIC_LEVEL="${GITFLIC_LEVEL:-project}"
CHART_DIR="${CHART_DIR:-charts/iceberg-metastore}"
CHART_DIST="${CHART_DIST:-${CHART_DIR%/}-dist}"

NO_LOGIN=0

for arg in "$@"; do
  case "${arg}" in
    --no-login) NO_LOGIN=1 ;;
    --help|-h)
      sed -n '1,30p' "$0"
      exit 0
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "${SCRIPT_DIR}")"
cd "${REPO_ROOT}"

if ! command -v helm >/dev/null 2>&1; then
  echo "ERROR: helm не найден. Установите Helm (не выше 3.17.3)." >&2
  exit 1
fi

[ -f "${CHART_DIR}/Chart.yaml" ] || {
  echo "ERROR: не найден ${CHART_DIR}/Chart.yaml (задайте CHART_DIR)." >&2
  exit 1
}

# --- owner/project из git remote (если не заданы явно) ----------------------
if [ -z "${GITFLIC_OWNER:-}" ] || [ -z "${GITFLIC_PROJECT:-}" ]; then
  REMOTE_URL="$(git config --get remote.origin.url || true)"
  REMOTE_PATH="${REMOTE_URL%.git}"
  case "${REMOTE_PATH}" in
    *://*) REMOTE_PATH="${REMOTE_PATH#*://}"; REMOTE_PATH="${REMOTE_PATH#*/}" ;;
    *:*@*|*@*:*) REMOTE_PATH="${REMOTE_PATH##*:}" ;;
  esac
  GITFLIC_OWNER="${GITFLIC_OWNER:-${REMOTE_PATH%%/*}}"
  GITFLIC_PROJECT="${GITFLIC_PROJECT:-${REMOTE_PATH#*/}}"
fi

if [ -z "${GITFLIC_OWNER:-}" ] || [ -z "${GITFLIC_PROJECT:-}" ]; then
  echo "ERROR: не удалось определить owner/project из git remote." >&2
  echo "       Задайте GITFLIC_OWNER и GITFLIC_PROJECT явно." >&2
  exit 1
fi

# --- OCI-префикс по уровню ----------------------------------------------------
case "${GITFLIC_LEVEL}" in
  project)
    OCI_PREFIX="oci://${GITFLIC_REGISTRY}/helm/project/${GITFLIC_OWNER}/${GITFLIC_PROJECT}"
    ;;
  company)
    if [ -z "${GITFLIC_COMPANY:-}" ]; then
      echo "ERROR: при GITFLIC_LEVEL=company задайте GITFLIC_COMPANY" >&2
      exit 1
    fi
    OCI_PREFIX="oci://${GITFLIC_REGISTRY}/helm/company/${GITFLIC_COMPANY}"
    ;;
  instance)
    OCI_PREFIX="oci://${GITFLIC_REGISTRY}/helm/"
    ;;
  *)
    echo "ERROR: неизвестный GITFLIC_LEVEL=${GITFLIC_LEVEL} (project|company|instance)" >&2
    exit 1
    ;;
esac

# --- 1. Упаковка --------------------------------------------------------------
CHART_NAME="$(grep -E '^name:' "${CHART_DIR}/Chart.yaml" | awk '{print $2}')"
CHART_VERSION="$(grep -E '^version:' "${CHART_DIR}/Chart.yaml" | awk '{print $2}')"

echo ">>> helm package ${CHART_DIR}"
rm -rf "${CHART_DIST}"
mkdir -p "${CHART_DIST}"
helm package "${CHART_DIR}" --destination "${CHART_DIST}" >/dev/null

TGZ="${CHART_DIST}/${CHART_NAME}-${CHART_VERSION}.tgz"
[ -f "${TGZ}" ] || { echo "ERROR: пакет не найден: ${TGZ}" >&2; exit 1; }

TARGET="${OCI_PREFIX}/${CHART_NAME}"
echo "    packaged: ${TGZ}"
echo "    target:   ${TARGET}:${CHART_VERSION}"

# --- 2. Аутентификация ---------------------------------------------------------
if [ "${NO_LOGIN}" != "1" ]; then
  if [ -n "${GITFLIC_USER:-}" ] && [ -n "${GITFLIC_TOKEN:-}" ]; then
    echo ">>> helm registry login ${GITFLIC_REGISTRY} (user=${GITFLIC_USER})"
    echo "${GITFLIC_TOKEN}" | helm registry login "${GITFLIC_REGISTRY}" \
      --username "${GITFLIC_USER}" --password-stdin
  else
    echo ">>> helm registry login ${GITFLIC_REGISTRY}"
    echo "    Введите логин аккаунта и транспортный токен вместо пароля"
    helm registry login "${GITFLIC_REGISTRY}"
  fi
else
  echo ">>> Login skipped (--no-login)"
fi

# --- 3. Публикация --------------------------------------------------------------
echo ">>> helm push ${TGZ} -> ${TARGET}"
helm push "${TGZ}" "${OCI_PREFIX}"

echo ">>> Done."
echo "    Установка:"
echo "    helm install iceberg ${TARGET} --version ${CHART_VERSION}"