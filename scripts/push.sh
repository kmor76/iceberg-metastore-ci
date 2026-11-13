#!/usr/bin/env bash
#
# Публикация собранного образа Iceberg REST Metastore в Docker Registry GitFlic.
#
# Использование:
#   ./scripts/push.sh [--no-login] [--latest] [версия]
#
# Пример:
#   ./scripts/push.sh 1.12.0
#   ./scripts/push.sh --latest 1.12.0
#
# Шаги:
#   1. docker login (интерактивно — логин + транспортный токен, либо
#      через GITFLIC_USER/GITFLIC_TOKEN); пропускается с флагом --no-login;
#   2. docker tag локального образа iceberg-rest:<версия> в реестр GitFlic;
#   3. docker push (и тега :latest с флагом --latest).
#
# Уровень реестра (куда публикуем):
#   project  → registry.gitflic.ru/project/{owner}/{project}/image:tag  (по умолчанию)
#   company  → registry.gitflic.ru/company/{company}/image:tag
#   instance → registry.gitflic.ru/image:tag
#
# Переменные окружения:
#   VERSION            — версия/тег (по умолчанию из аргумента или 1.12.0)
#   GITFLIC_REGISTRY   — адрес реестра (по умолчанию registry.gitflic.ru)
#   GITFLIC_LEVEL      — project | company | instance (по умолчанию project)
#   GITFLIC_OWNER      — ownerAlias проекта (по умолчанию из git remote)
#   GITFLIC_PROJECT    — projectAlias (по умолчанию из git remote)
#   GITFLIC_COMPANY    — companyAlias (обязателен при GITFLIC_LEVEL=company)
#   GITFLIC_USER       — логин для docker login (если задан с GITFLIC_TOKEN)
#   GITFLIC_TOKEN      — транспортный токен (вместо пароля)
#   PUSH_LATEST        — "1" — дополнительно опубликовать тег :latest
#
# Требуется предварительно собранный образ:
#   ./scripts/build.sh 1.12.0

set -euo pipefail

VERSION="${VERSION:-1.12.0}"
IMAGE_NAME="${IMAGE_NAME:-iceberg-rest}"
GITFLIC_REGISTRY="${GITFLIC_REGISTRY:-registry.gitflic.ru}"
GITFLIC_LEVEL="${GITFLIC_LEVEL:-project}"

NO_LOGIN=0
PUSH_LATEST="${PUSH_LATEST:-0}"

for arg in "$@"; do
  case "${arg}" in
    --no-login) NO_LOGIN=1 ;;
    --latest)   PUSH_LATEST=1 ;;
    *)          VERSION="${arg}" ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "${SCRIPT_DIR}")"

cd "${REPO_ROOT}"

# --- Определяем owner/project из git remote, если не заданы явно -------------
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

# --- Формируем реестровые имена ---------------------------------------------
case "${GITFLIC_LEVEL}" in
  project)
    if [ -z "${GITFLIC_PROJECT:-}" ]; then
      echo "ERROR: GITFLIC_PROJECT не задан" >&2
      exit 1
    fi
    REMOTE_BASE="${GITFLIC_REGISTRY}/project/${GITFLIC_OWNER}/${GITFLIC_PROJECT}/${IMAGE_NAME}"
    ;;
  company)
    if [ -z "${GITFLIC_COMPANY:-}" ]; then
      echo "ERROR: при GITFLIC_LEVEL=company задайте GITFLIC_COMPANY" >&2
      exit 1
    fi
    REMOTE_BASE="${GITFLIC_REGISTRY}/company/${GITFLIC_COMPANY}/${IMAGE_NAME}"
    ;;
  instance)
    REMOTE_BASE="${GITFLIC_REGISTRY}/${IMAGE_NAME}"
    ;;
  *)
    echo "ERROR: неизвестный GITFLIC_LEVEL=${GITFLIC_LEVEL} (project|company|instance)" >&2
    exit 1
    ;;
esac

LOCAL_IMAGE="iceberg-rest:${VERSION}"
REMOTE_VERSION="${REMOTE_BASE}:${VERSION}"
REMOTE_LATEST="${REMOTE_BASE}:latest"

if ! docker image inspect "${LOCAL_IMAGE}" >/dev/null 2>&1; then
  echo "ERROR: образ ${LOCAL_IMAGE} не найден." >&2
  echo "       Соберите его сначала: ./scripts/build.sh ${VERSION}" >&2
  exit 1
fi

echo ">>> Publish to GitFlic Docker Registry"
echo "    local:  ${LOCAL_IMAGE}"
echo "    remote: ${REMOTE_VERSION}"
if [ "${PUSH_LATEST}" = "1" ]; then
  echo "    remote: ${REMOTE_LATEST}"
fi

# --- Авторизация -------------------------------------------------------------
if [ "${NO_LOGIN}" != "1" ]; then
  if [ -n "${GITFLIC_USER:-}" ] && [ -n "${GITFLIC_TOKEN:-}" ]; then
    echo ">>> docker login ${GITFLIC_REGISTRY} (user=${GITFLIC_USER})"
    echo "${GITFLIC_TOKEN}" | docker login "${GITFLIC_REGISTRY}" -u "${GITFLIC_USER}" --password-stdin
  else
    echo ">>> docker login ${GITFLIC_REGISTRY}"
    echo "    Введите логин аккаунта и транспортный токен вместо пароля"
    docker login "${GITFLIC_REGISTRY}"
  fi
else
  echo ">>> Login skipped (--no-login)"
fi

# --- Tag + push --------------------------------------------------------------
echo ">>> Tagging ${LOCAL_IMAGE} -> ${REMOTE_VERSION}"
docker tag "${LOCAL_IMAGE}" "${REMOTE_VERSION}"

echo ">>> Pushing ${REMOTE_VERSION}"
docker push "${REMOTE_VERSION}"

if [ "${PUSH_LATEST}" = "1" ]; then
  echo ">>> Tagging ${LOCAL_IMAGE} -> ${REMOTE_LATEST}"
  docker tag "${LOCAL_IMAGE}" "${REMOTE_LATEST}"

  echo ">>> Pushing ${REMOTE_LATEST}"
  docker push "${REMOTE_LATEST}"
fi

echo ">>> Done."
