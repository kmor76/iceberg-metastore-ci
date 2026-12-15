#!/usr/bin/env bash
#
# Публикация собранного образа Iceberg REST Metastore в GitHub Container
# Registry (GHCR).
#
# Использование:
#   ./scripts/push.sh [--no-login] [--latest] [версия]
#
# Пример:
#   ./scripts/push.sh 1.12.0
#   ./scripts/push.sh --latest 1.12.0
#
# Шаги:
#   1. docker login ghcr.io (токен из gh CLI либо GHCR_USER/GHCR_TOKEN);
#      пропускается с флагом --no-login;
#   2. docker tag локального образа iceberg-rest:<версия> в GHCR;
#   3. docker push (и тега :latest с флагом --latest).
#
# Куда публикуем (по умолчанию — из git remote):
#   ghcr.io/{owner}/{repo}/iceberg-rest:tag
#
# Переменные окружения:
#   VERSION        — версия/тег (по умолчанию из аргумента или 1.12.0)
#   IMAGE_NAME     — имя образа (по умолчанию iceberg-rest)
#   REGISTRY       — реестр (по умолчанию ghcr.io)
#   IMAGE_OWNER    — владелец пакета (по умолчанию из git remote)
#   IMAGE_REPO     — репозиторий (по умолчанию из git remote)
#   GHCR_USER      — логин для docker login (вместе с GHCR_TOKEN)
#   GHCR_TOKEN     — personal access token (classic) со scope write:packages
#   PUSH_LATEST    — "1" — дополнительно опубликовать тег :latest
#
# Для локальной публикации подойдёт токен gh CLI, но ему нужен scope
# write:packages:  gh auth refresh --scopes write:packages
#
# Требуется предварительно собранный образ:
#   ./scripts/build.sh 1.12.0

set -euo pipefail

VERSION="${VERSION:-1.12.0}"
IMAGE_NAME="${IMAGE_NAME:-iceberg-rest}"
REGISTRY="${REGISTRY:-ghcr.io}"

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

# --- Определяем owner/repo из git remote, если не заданы явно ----------------
if [ -z "${IMAGE_OWNER:-}" ] || [ -z "${IMAGE_REPO:-}" ]; then
  REMOTE_URL="$(git config --get remote.origin.url 2>/dev/null \
    || git config --get remote.github.url 2>/dev/null || true)"
  REMOTE_PATH="${REMOTE_URL%.git}"
  case "${REMOTE_PATH}" in
    *://*) REMOTE_PATH="${REMOTE_PATH#*://}"; REMOTE_PATH="${REMOTE_PATH#*/}" ;;
    *:*@*|*@*:*) REMOTE_PATH="${REMOTE_PATH##*:}" ;;
  esac
  IMAGE_OWNER="${IMAGE_OWNER:-${REMOTE_PATH%%/*}}"
  IMAGE_REPO="${IMAGE_REPO:-${REMOTE_PATH#*/}}"
fi

if [ -z "${IMAGE_OWNER:-}" ] || [ -z "${IMAGE_REPO:-}" ]; then
  echo "ERROR: не удалось определить owner/repo из git remote." >&2
  echo "       Задайте IMAGE_OWNER и IMAGE_REPO явно." >&2
  exit 1
fi

REMOTE_BASE="${REGISTRY}/${IMAGE_OWNER}/${IMAGE_REPO}/${IMAGE_NAME}"

LOCAL_IMAGE="iceberg-rest:${VERSION}"
REMOTE_VERSION="${REMOTE_BASE}:${VERSION}"
REMOTE_LATEST="${REMOTE_BASE}:latest"

if ! docker image inspect "${LOCAL_IMAGE}" >/dev/null 2>&1; then
  echo "ERROR: образ ${LOCAL_IMAGE} не найден." >&2
  echo "       Соберите его сначала: ./scripts/build.sh ${VERSION}" >&2
  exit 1
fi

echo ">>> Publish to GitHub Container Registry (GHCR)"
echo "    local:  ${LOCAL_IMAGE}"
echo "    remote: ${REMOTE_VERSION}"
if [ "${PUSH_LATEST}" = "1" ]; then
  echo "    remote: ${REMOTE_LATEST}"
fi

# --- Авторизация -------------------------------------------------------------
if [ "${NO_LOGIN}" = "1" ]; then
  echo ">>> Login skipped (--no-login)"
elif [ -n "${GHCR_USER:-}" ] && [ -n "${GHCR_TOKEN:-}" ]; then
  echo ">>> docker login ${REGISTRY} (user=${GHCR_USER})"
  echo "${GHCR_TOKEN}" | docker login "${REGISTRY}" -u "${GHCR_USER}" --password-stdin
elif command -v gh >/dev/null 2>&1 && gh auth token >/dev/null 2>&1; then
  GHCR_USER="$(gh api user --jq .login)"
  echo ">>> docker login ${REGISTRY} (gh CLI, user=${GHCR_USER})"
  gh auth token | docker login "${REGISTRY}" -u "${GHCR_USER}" --password-stdin || {
    echo "ERROR: не удалось войти в ${REGISTRY}." >&2
    echo "       Токену gh CLI нужен scope write:packages:" >&2
    echo "       gh auth refresh --scopes write:packages" >&2
    exit 1
  }
else
  echo ">>> docker login ${REGISTRY}"
  echo "    Введите логин GitHub и personal access token (scope write:packages)"
  docker login "${REGISTRY}"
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
