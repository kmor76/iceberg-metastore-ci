# syntax=docker/dockerfile:1
#
# Apache Iceberg REST Catalog (metastore) — сборка из исходников внутри Docker.
#
# Многостадийная сборка:
#   stage 1 (builder)  — компилирует Iceberg REST-сервер из исходников apache/iceberg
#                        через Gradle и собирает runnable shadow-jar.
#   stage 2 (runtime)  — лёгкий JRE-образ, содержит собранный jar и запускает
#                        org.apache.iceberg.rest.RESTCatalogServer.
#
# Параметризация (docker build --build-arg ...):
#   ICEBERG_VERSION   — версия (для тегов артефакта), по умолчанию 1.12.0
#   ICEBERG_GIT_REF   — git-тег/ветка apache/iceberg, по умолчанию apache-iceberg-1.12.0
#   ICEBERG_SRC_URL   — URL исходников (GitHub или зеркало/fork), по умолчанию https://github.com/apache/iceberg.git
#   REST_PORT         — порт REST API, по умолчанию 8181

ARG ICEBERG_VERSION=1.12.0
ARG ICEBERG_GIT_REF=apache-iceberg-1.12.0
ARG ICEBERG_SRC_URL=https://github.com/apache/iceberg.git
ARG REST_PORT=8181
ARG PG_JDBC_VERSION=42.7.4

###############################################################################
# Stage 1: builder
###############################################################################
FROM eclipse-temurin:17-jdk AS builder

ARG ICEBERG_GIT_REF
ARG ICEBERG_SRC_URL

ENV GRADLE_USER_HOME=/opt/gradle-home
ENV GRADLE_OPTS="-Xmx2g -XX:MaxMetaspaceSize=768m"

RUN apt-get update \
    && apt-get install -y --no-install-recommends git ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
RUN git clone --depth 1 --branch "${ICEBERG_GIT_REF}" "${ICEBERG_SRC_URL}" iceberg

WORKDIR /src/iceberg

# Собираем только REST-сервер (shadow jar). Тесты пропускаем:
# они требуют запуска Docker-контейнеров внутри сборки.
# Maven Central иногда отвечает 429 (rate limit) на общих раннерах —
# включаем повторы с экспоненциальным backoff.
RUN ./gradlew :iceberg-open-api:shadowJar \
      --no-daemon \
      --console=plain \
      --max-workers=2 \
      -Dorg.gradle.internal.repository.max.tentatives=5 \
      -Dorg.gradle.internal.repository.initial.backoff=2000 \
      -x test -x integrationTest

# Копируем собранный shadow jar как единый runtime-артефакт сервера.
RUN mkdir -p /dist \
    && cp open-api/build/libs/iceberg-open-api-test-fixtures-runtime-*.jar /dist/iceberg-rest-server.jar

###############################################################################
# Stage 2: runtime
###############################################################################
FROM azul/zulu-openjdk:17-jre-headless AS runtime

ARG REST_PORT

# Не-root-пользователь + каталоги для персистентных данных метастора.
RUN set -xeu && \
    groupadd iceberg --gid 1000 && \
    useradd iceberg --uid 1000 --gid 1000 --create-home && \
    apt-get update && \
    apt-get install -y --no-install-recommends curl && \
    rm -rf /var/lib/apt/lists/* && \
    mkdir -p /usr/lib/iceberg-rest /var/lib/iceberg/warehouse && \
    chown -R iceberg:iceberg /usr/lib/iceberg-rest /var/lib/iceberg

WORKDIR /usr/lib/iceberg-rest

COPY --from=builder --chown=iceberg:iceberg /dist/iceberg-rest-server.jar /usr/lib/iceberg-rest/iceberg-rest-server.jar
COPY --chown=iceberg:iceberg conf/entrypoint.sh /usr/lib/iceberg-rest/entrypoint.sh

# JDBC-драйвер PostgreSQL для бэкенда JdbcCatalog (в shadow-jar его нет).
# Кладётся в lib/, откуда подхватывается CLASSPATH'ом entrypoint'а.
ARG PG_JDBC_VERSION
RUN set -xeu && \
    mkdir -p /usr/lib/iceberg-rest/lib && \
    curl -fsSL -o /usr/lib/iceberg-rest/lib/postgresql.jar \
      "https://repo1.maven.org/maven2/org/postgresql/postgresql/${PG_JDBC_VERSION}/postgresql-${PG_JDBC_VERSION}.jar" && \
    chown -R iceberg:iceberg /usr/lib/iceberg-rest/lib

# --- Конфигурация бэкенда метастора: JDBC (SQLite-файл) ---
# CATALOG_* => свойства каталога (CATALOG_ срезается, _ -> '.', __ -> '-', нижний регистр).
ENV CATALOG_CATALOG__IMPL=org.apache.iceberg.jdbc.JdbcCatalog
ENV CATALOG_URI=jdbc:sqlite:/var/lib/iceberg/catalog.db?journal_mode=WAL
ENV CATALOG_JDBC_USER=user
ENV CATALOG_JDBC_PASSWORD=password
ENV CATALOG_WAREHOUSE=file:///var/lib/iceberg/warehouse
# порт для сервера (свойство rest.port) и для healthcheck
ENV CATALOG_REST_PORT=${REST_PORT}
ENV REST_PORT=${REST_PORT}

EXPOSE ${REST_PORT}

HEALTHCHECK --interval=10s --timeout=3s --start-period=40s --retries=5 \
  CMD curl --fail -s http://localhost:${REST_PORT}/v1/config || exit 1

USER iceberg:iceberg
ENV LANG=en_US.UTF-8
CMD ["sh", "/usr/lib/iceberg-rest/entrypoint.sh"]