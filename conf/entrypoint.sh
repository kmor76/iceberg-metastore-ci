#!/usr/bin/env sh
#
# Entrypoint для Apache Iceberg REST Catalog Server.
# Базируется на upstream-скрипте apache/iceberg (docker/iceberg-rest-fixture/entrypoint.sh).
#
# Все параметры каталога задаются переменными окружения CATALOG_*:
# сервер сам транслирует их в свойства (CATALOG_ срезается, _ -> '.', __ -> '-', нижний регистр).

set -eu

CLASSPATH="lib/*:iceberg-rest-server.jar"

# Каталог с файлами конфигурации логирования (например, simplelogger.properties).
if [ -n "${LOG_CONFIG_DIR:-}" ]; then
  CLASSPATH="${LOG_CONFIG_DIR}:${CLASSPATH}"
fi

set -- java

# Уровень логирования (INFO по умолчанию).
if [ -n "${LOG_LEVEL:-}" ]; then
  set -- "$@" "-Dorg.slf4j.simpleLogger.defaultLogLevel=${LOG_LEVEL}"
fi

exec "$@" -cp "$CLASSPATH" org.apache.iceberg.rest.RESTCatalogServer