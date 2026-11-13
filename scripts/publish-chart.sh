#!/usr/bin/env bash
#
# Сборка (helm package) и публикация Helm chart Iceberg Metastore
# в OCI-реестр Helm GitFlic.
#
# Выполняет Helm-команды ВНУТРИ Docker-контейнера (alpine/helm), поэтому
# устанавливать helm на хост не требуется. Если helm установлен на хосте и
# HELM_DOCKER != 1 — используется локальный helm.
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
#   HELM_IMAGE        — образ helm для docker (по умолчанию alpine/helm:3.15.4)
#   HELM_DOCKER       — "1" — принудительно через docker, даже если helm установлен
#   CHART_DIR         — каталог чарта (по умолчанию charts/iceberg-metastore)
#   CHART_DIST        — каталог для упакованного .tgz (по умолчанию dist)

set -euo pipefail

GITFLIC_REGISTRY="${GITFLIC_REGISTRY:-registry.gitflic.ru}"
GITFLIC_LEVEL="${GITFLIC_LEVEL:-project}"
CHART_DIR="${CHART_DIR:-charts/iceberg-metastore}"
CHART_DIST="${CHART_DIST:-dist}"
HELM_IMAGE="${HELM_IMAGE:-alpine/helm:3.15.4}"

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

# --- выбираем способ запуска helm -------------------------------------------
USE_DOCKER_HELM=0
if [ "${HELM_DOCKER:-}" = "1" ]; then
  USE_DOCKER_HELM=1
elif ! command -v helm >/dev/null 2>&1; then
  USE_DOCKER_HELM=1
fi

if [ "${USE_DOCKER_HELM}" = "1" ]; then
  command -v docker >/dev/null 2>&1 || {
    echo "ERROR: helm не установлен и docker не найден. Установите helm (<=3.17.3) или docker." >&2
    exit 1
  }
  echo ">>> helm через docker: ${HELM_IMAGE}"
  RUN_HELM=(docker run --rm -v "${REPO_ROOT}:/apps" -w /apps "${HELM_IMAGE}")
  RUN_HELM_SH=(docker run --rm -i --entrypoint sh -v "${REPO_ROOT}:/apps" -w /apps "${HELM_IMAGE}" -c)
else
  echo ">>> helm локальный: $(command -v helm)"
  RUN_HELM=(helm)
  RUN_HELM_SH=()
fi

[ -f "${CHART_DIR}/Chart.yaml" ] || {
  echo "ERROR: не найден ${CHART_DIR}/Chart.yaml (задайте CHART_DIR)." >&2
  exit 1
}

# --- owner/project из git remote (если не заданы явно) -----------------------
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

# --- OCI-префикс по уровню ---------------------------------------------------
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

# --- 2. Проверка/аутентификация + публикация ------------------------------------
# Логин и push выполняются в ОДНОМ docker-запуске, чтобы зарегистрированные
# OCI-креды были доступны push-у (контейнер эфемерный).
LOGIN_CMD='helm registry login "$GITFLIC_REGISTRY" --username "$GITFLIC_USER" --password-stdin'
PUSH_CMD='helm push "$TGZ_REL" "$OCI_PREFIX"'

if [ "${NO_LOGIN}" = "1" ]; then
  echo ">>> Login skipped (--no-login)"
  ACTION_CMD="${PUSH_CMD}"
elif [ -n "${GITFLIC_USER:-}" ] && [ -n "${GITFLIC_TOKEN:-}" ]; then
  echo ">>> helm registry login ${GITFLIC_REGISTRY} (user=${GITFLIC_USER})"
  ACTION_CMD="${LOGIN_CMD} && ${PUSH_CMD}"
else
  echo "ERROR: задайте GITFLIC_USER и GITFLIC_TOKEN (транспортный токен), либо --no-login." >&2
  exit 1
fi

echo ">>> helm push ${TGZ_REL} -> ${TARGET}"
if [ "${USE_DOCKER_HELM}" = "1" ]; then
  printf '%s' "${GITFLIC_TOKEN:-}" | docker run --rm -i --entrypoint sh \
    -e GITFLIC_REGISTRY="${GITFLIC_REGISTRY}" \
    -e GITFLIC_USER="${GITFLIC_USER:-}" \
    -e OCI_PREFIX="${OCI_PREFIX}" \
    -e TGZ_REL="${TGZ_REL}" \
    -v "${REPO_ROOT}:/apps" -w /apps "${HELM_IMAGE}" -c "${ACTION_CMD}"
else
  if [ "${NO_LOGIN}" != "1" ]; then
    printf '%s' "${GITFLIC_TOKEN}" | helm registry login "${GITFLIC_REGISTRY}" \
      --username "${GITFLIC_USER}" --password-stdin
  fi
  helm push "${TGZ_REL}" "${OCI_PREFIX}"
fi

echo ">>> Done."
echo "    Установка:"
echo "    helm install iceberg ${TARGET} --version ${CHART_VERSION}"