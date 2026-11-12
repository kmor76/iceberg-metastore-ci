# План: сборка Apache Iceberg REST Metastore из исходников в Docker + публикация образов

Репозиторий: `iceberg-metastore-ci` (GitFlic).

## Цель

Собирать Apache Iceberg REST Catalog (метастор) из исходников `apache/iceberg` **внутри Docker-контейнера** (многостадийный `Dockerfile`) и публиковать готовый образ в Docker Registry GitFlic через GitFlic CI.

## Выбранные параметры

- **Версия Iceberg:** стабильный тег `apache-iceberg-1.12.0` (зафиксирован, воспроизводимо).
- **Сценарий:** многостадийный `Dockerfile` в этом репозитории **+** пайплайн в GitFlic CI.
- **Бэкенд метаданных:** `JdbcCatalog` на SQLite-файле (встроенная БД, данные сохраняются в volume). При необходимости позже — переключение на PostgreSQL.
- **Артефакт:** сборка образа локально (`docker build`) + публикация в Docker Registry GitFlic.

## Технические факты (подтверждены по исходникам apache/iceberg @ 1.12.0)

- REST-сервер Iceberg живёт в модуле **`open-api`** монорепо `apache/iceberg`. Модуля `iceberg-rest` в релизе 1.12.0 уже нет.
- Runnable-класс: `org.apache.iceberg.rest.RESTCatalogServer` (находится в `open-api/src/testFixtures/.../rest/RESTCatalogServer.java`).
- RSServer не принимает аргументов командной строки: **вся конфигурация** задаётся переменными окружения `CATALOG_*`. Правило трансформации (в `RCKUtils.environmentCatalogConfig()`):
  - срезается префикс `CATALOG_`;
  - `__` -> `-` (дефис);
  - `_` -> `.` (точка);
  - имя приводится к нижнему регистру.
  - Пример: `CATALOG_CATALOG__IMPL` -> `catalog-impl`; `CATALOG_URI` -> `uri`; `CATALOG_REST_PORT` -> `rest.port`.
- Порт сервера: свойство `rest.port`, по умолчанию `8181`. Задаётся через `CATALOG_REST_PORT`.
- Если `catalog-impl`/`uri`/`warehouse` не заданы — сервер использует `JdbcCatalog` на `jdbc:sqlite::memory:` и временную папку warehouse (**данные теряются при рестарте**). Для персистентного метастора нужно явно задать `CATALOG_URI` (SQLite-файл) и `CATALOG_WAREHOUSE`.
- Сборка runtime-сервера в 1.12.0: `./gradlew :iceberg-open-api:shadowJar`. Артефакт: `open-api/build/libs/iceberg-open-api-test-fixtures-runtime-*.jar`.
- Сборка требует JDK 17/21, Gradle-related зависимости и сеть (GitHub + Maven Central).

## Состав файлов репозитория

```
iceberg-metastore-ci/
├── plans/
│   └── iceberg-metastore-ci-build-plan.md   # этот план
├── Dockerfile              # многостадийный: builder + runtime
├── .dockerignore
├── conf/
│   └── entrypoint.sh       # запуск RESTCatalogServer
├── scripts/
│   ├── build.sh            # сборка образа локально
│   └── run.sh              # локальный запуск с volume
├── docker-compose.yml      # локальный запуск с persist-volume
├── .gitflic-ci.yaml        # GitFlic CI: build + push в registry
└── README.md               # инструкции
```

## Этап 1. Многостадийный Dockerfile

### Builder-стадия
- Базовый образ: `eclipse-temurin:17-jdk`; системный пакет `git`, `ca-certificates`, `curl`.
- Клонировать исходники `apache/iceberg` и переключиться на тег `apache-iceberg-1.12.0` (параметризуется `--build-arg`). Если GitHub недоступен — указать зеркало/fork через `ICEBERG_SRC_URL`.
- Сборка: `./gradlew :iceberg-open-api:shadowJar -x test -x integrationTest`.
- Артефакт: `open-api/build/libs/iceberg-open-api-test-fixtures-runtime-*.jar` -> копируется как `iceberg-rest-server.jar`.

### Runtime-стадия
- Базовый образ: `azul/zulu-openjdk:17-jre-headless` (совпадает с upstream).
- Не-root-пользователь `iceberg` (uid/gid 1000); `curl` для healthcheck.
- Директории для SQLite-файла (`/var/lib/iceberg`) и warehouse (`/var/lib/iceberg/warehouse`), chown на пользователя.
- ENV по умолчанию (JDBC SQLite):
  - `CATALOG_CATALOG__IMPL=org.apache.iceberg.jdbc.JdbcCatalog`
  - `CATALOG_URI=jdbc:sqlite:/var/lib/iceberg/catalog.db?journal_mode=WAL`
  - `CATALOG_JDBC_USER=user`, `CATALOG_JDBC_PASSWORD=password`
  - `CATALOG_WAREHOUSE=file:///var/lib/iceberg/warehouse`
  - `CATALOG_REST_PORT=8181` и `REST_PORT=8181` (shell-переменная для healthcheck).
- `HEALTHCHECK curl --fail http://localhost:${REST_PORT}/v1/config`.
- `EXPOSE 8181`, `CMD ["sh", "/usr/lib/iceberg-rest/entrypoint.sh"]`.

## Этап 2. entrypoint.sh + локальный запуск

- `conf/entrypoint.sh`: сборка classpath (`iceberg-rest-server.jar`), опционально `LOG_CONFIG_DIR`, логирование через `-Dorg.slf4j.simpleLogger.defaultLogLevel=${LOG_LEVEL}`, `exec java -cp ... org.apache.iceberg.rest.RESTCatalogServer`.
- `scripts/run.sh`: `docker run --rm -p 8181:8181` с mount `./data` в `/var/lib/iceberg` (персистентность метаданных).
- `docker-compose.yml`: сервис с build из контекста, проброс порта `8181`, named volume для `/var/lib/iceberg`.

## Этап 3. GitFlic CI + публикация в Registry

- GitFlic CI использует GitLab-подобный синтаксис: `stages`, `image`, `services`, `variables`, `script`, `tags`, `rules`, `cache`.
- Для Docker-сборки нужен агент GitFlic с **Docker** и привилегированным режимом (`docker.privileged=true`), активная DinD-служба:
  - `image: docker:latest`
  - `services: [{ name: docker:dind, command: ["--tls=false"], alias: docker }]`
  - `variables: DOCKER_HOST: tcp://docker:2375`
- Registry GitFlic: `registry.gitflic.ru`; путь образа уровня проекта:
  - `registry.gitflic.ru/project/{ownerAlias}/{projectAlias}/iceberg-rest:<tag>`
- Предопределённые переменные (доступны в CI): `CI_REGISTRY`, `CI_REGISTRY_USER`, `CI_REGISTRY_PASSWORD`, `CI_REGISTRY_IMAGE`, `CI_COMMIT_TAG`, `CI_COMMIT_REF_NAME`, `CI_DEFAULT_BRANCH`.
- Логин: `docker login -u "$CI_REGISTRY_USER" -p "$CI_REGISTRY_PASSWORD" "$CI_REGISTRY"`.
- Теги: версия (`1.12.0`) и `latest`; при сборке по git-тегу — `CI_COMMIT_TAG`.
- Публикация только из `CI_DEFAULT_BRANCH`/тегов (rules).

## Этап 4. README

- Сборка локально: `scripts/build.sh`.
- Запуск: `scripts/run.sh` или `docker compose up`.
- Переменные окружения (`CATALOG_*`, `REST_PORT`, `LOG_LEVEL`).
- Проверка: `curl http://localhost:8181/v1/config`, `pyiceberg --uri http://localhost:8181`.
- Переключение бэкенда на внешний PostgreSQL.

## Открытые моменты / риски

1. Доступность сети в окружении сборки: GitHub (или зеркало) + Maven Central + Gradle wrapper.
2. Объём сборки `apache/iceberg` большой; ускорение — кэширование Gradle-кэша между билдами CI (`cache`).
3. Registry GitFlic: нужно прокинуть в CI учётные данные (транспортный токен) через protected CI-переменные.
4. Docker Hub проксируется GitFlic автоматически; для `docker:dind`/`eclipse-temurin`/`azul` проксирования достаточно; при self-hosted может понадобиться регистрация внешних реестров.