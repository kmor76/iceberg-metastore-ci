# iceberg-metastore-ci

[![CI](https://github.com/kmor76/iceberg-metastore-ci/actions/workflows/ci.yml/badge.svg)](https://github.com/kmor76/iceberg-metastore-ci/actions/workflows/ci.yml)

Сборка **Apache Iceberg REST Catalog (метастор)** из исходников `apache/iceberg`
**внутри Docker-контейнера** с последующей публикацией готового образа в
GitHub Container Registry (GHCR) через GitHub Actions.

REST-сервер Iceberg (класс `org.apache.iceberg.rest.RESTCatalogServer`) — это
«обёртка» над бэкенд-каталогом. В данной конфигурации бэкендом метаданных
выступает `JdbcCatalog` на **SQLite-файле**, поэтому данные метасторa
сохраняются между перезапусками (том `/var/lib/iceberg`).

## Состав репозитория

| Путь | Назначение |
|---|---|
| `Dockerfile` | Многостадийная сборка: `builder` (Gradle-компиляция Iceberg) → `runtime` (JRE + jar сервера) |
| `conf/entrypoint.sh` | Запуск `RESTCatalogServer` (конфигурация через env) |
| `scripts/build.sh` | Локальная сборка образа |
| `scripts/push.sh` | Публикация собранного образа в GitHub Container Registry |
| `scripts/publish-chart.sh` | Упаковка и публикация Helm chart в OCI-реестр GHCR |
| `scripts/run.sh` | Локальный запуск с персистентным томом `./data` |
| `scripts/test-pyiceberg.sh` | Интеграционный тест PyIceberg против метастора (в Docker) |
| `docker-compose.yml` | Локальный запуск с named volume |
| `docker-compose.test.yml` | Запуск PyIceberg-теста против метастора (compose) |
| `tests/pyiceberg/` | Код интеграционного теста PyIceberg (pytest) |
| `charts/iceberg-metastore/` | Helm chart: метастор в Kubernetes (PostgreSQL + MinIO/S3) |
| `.github/workflows/ci.yml` | GitHub Actions: helm-lint + сборка + smoke-тест + PyIceberg-тест + публикация в GHCR |
| `plans/` | План реализации |

## Требования

- Docker (для локальной сборки/запуска);
- интернет для скачивания исходников (`github.com/apache/iceberg` или зеркало)
  и зависимостей Gradle (Maven Central);
- на машине сборки желательно ≥ 4 ГБ ОЗУ и ≥ 10 ГБ диска.

## Немного о сборке

Из версии `1.12.0` REST-сервер собирается из модуля `open-api` монорепо
`apache/iceberg` таском:

```bash
./gradlew :iceberg-open-api:shadowJar
```

Артефакт — shaded-jar `iceberg-open-api-test-fixtures-runtime-*.jar`,
который кладётся в образ как `iceberg-rest-server.jar`.

Параметры `--build-arg` в `Dockerfile`:

| Аргумент | По умолчанию | Описание |
|---|---|---|
| `ICEBERG_VERSION` | `1.12.0` | Версия (используется для тегов) |
| `ICEBERG_GIT_REF` | `apache-iceberg-1.12.0` | Git-тег/ветка исходников |
| `ICEBERG_SRC_URL` | `https://github.com/apache/iceberg.git` | URL исходников (fork/зеркало) |
| `REST_PORT` | `8181` | Порт REST API |

## Быстрый старт

```bash
# 1. Собрать образ из исходников
./scripts/build.sh 1.12.0

# 2. Запустить (данные сохраняются в ./data)
./scripts/run.sh

# или через docker compose
docker compose up --build
```

Чтобы **не использовать кэш Docker** (пересобрать все слои заново),
добавьте флаг `--no-cache` или задайте переменную `NO_CACHE=1`:

```bash
./scripts/build.sh --no-cache 1.12.0
NO_CACHE=1 ./scripts/build.sh 1.12.0
```

Проверка работоспособности:

```bash
curl -s http://localhost:8181/v1/config
# ожидаем JSON c credentials/catalog из конфигурации и HTTP 200
```

Каталогом можно пользоваться из клиентов Iceberg (Spark, Trino, Flink, PyIceberg):

```bash
pyiceberg --uri http://localhost:8181 list
```

Внутри образа для этого есть healthcheck: `curl /v1/config`.

## Интеграционный тест PyIceberg

Проверяет метастор «по-настоящему» — через клиент каталога PyIceberg:

- работа с namespace (создание/список/удаление);
- создание таблицы со схемой и партиционированием;
- запись данных (append через REST) и чтение их обратно;
- перезагрузку таблицы из каталога (проверка персистентности метаданных).

Запуск (собирает тестовый образ и поднимает метастор + тест в Docker):

```bash
# предварительно нужно собрать образ метастора
./scripts/build.sh 1.12.0

# запуск теста (поднимает и останавливает весь стек автоматически)
./scripts/test-pyiceberg.sh

# то же, но без кэша Docker при сборке образов
./scripts/test-pyiceberg.sh --no-cache
```

или напрямую через compose:

```bash
docker compose -f docker-compose.test.yml up --build --abort-on-container-exit --exit-code-from pyiceberg-test
```

Тест использует общий named volume, смонтированный в оба контейнера
(`/var/lib/iceberg`): клиент и сервер работают с одним и тем же локальным
warehouse (`file:///var/lib/iceberg/warehouse`). После прогона стек и том удаляются.

## Публикация в GitHub Container Registry (GHCR)

Загружает собранный образ в GHCR. Owner/repo берутся из `git remote`:

```
ghcr.io/{owner}/{repo}/iceberg-rest:1.12.0
```

```bash
# собрать образ, затем опубликовать
./scripts/build.sh 1.12.0
./scripts/push.sh 1.12.0
```

Скрипт выполняет `docker login ghcr.io` токеном `gh` CLI. Чтобы этим токеном
можно было публиковать пакеты, один раз выдайте ему scope `write:packages`:

```bash
gh auth refresh --scopes write:packages
```

Либо передайте personal access token явно:

```bash
GHCR_USER="kmor76" GHCR_TOKEN="<PAT со scope write:packages>" ./scripts/push.sh 1.12.0
```

Полезные флаги и переменные:

| Флаг / переменная | Описание |
|---|---|
| `--no-login` | Пропустить `docker login` (если уже залогинены) |
| `--latest` | Дополнительно опубликовать тег `:latest` |
| `REGISTRY` | Адрес реестра (по умолчанию `ghcr.io`) |
| `IMAGE_OWNER` / `IMAGE_REPO` | Переопределить owner/repo (по умолчанию из `git remote`) |
| `GHCR_USER` / `GHCR_TOKEN` | Учётные данные вместо токена `gh` CLI |

Пример публикации с тегом `latest`:

```bash
./scripts/push.sh --latest 1.12.0
```

## Конфигурация

Сервер не принимает аргументов — вся конфигурация задаётся **переменными окружения
`CATALOG_*`**. Правило трансформации в свойство каталога:

- префикс `CATALOG_` срезается;
- `__` → `-`;
- `_` → `.`;
- имя приводится к нижнему регистру.

Например:

| env | свойство каталога |
|---|---|
| `CATALOG_CATALOG__IMPL` | `catalog-impl` |
| `CATALOG_URI` | `uri` |
| `CATALOG_WAREHOUSE` | `warehouse` |
| `CATALOG_JDBC_USER` | `jdbc.user` |
| `CATALOG_REST_PORT` | `rest.port` |

Бэкенд по умолчанию (зашит в образ) — JDBC SQLite:

| env | значение |
|---|---|
| `CATALOG_CATALOG__IMPL` | `org.apache.iceberg.jdbc.JdbcCatalog` |
| `CATALOG_URI` | `jdbc:sqlite:/var/lib/iceberg/catalog.db?journal_mode=WAL` |
| `CATALOG_JDBC_USER` / `CATALOG_JDBC_PASSWORD` | `user` / `password` |
| `CATALOG_WAREHOUSE` | `file:///var/lib/iceberg/warehouse` |
| `CATALOG_REST_PORT` | `8181` |

Прочее:

| env | значение по умолчанию | Описание |
|---|---|---|
| `REST_PORT` | `8181` | Порт для healthcheck (должен совпадать с `CATALOG_REST_PORT`) |
| `LOG_LEVEL` | `INFO` | Уровень логирования (slf4j-simple) |
| `LOG_CONFIG_DIR` | — | Каталог с файлами конфигурации логирования |

## Персистентность

Для хранения метаданных используется том `/var/lib/iceberg`:

- `scripts/run.sh` монтирует `./data` из вашего каталога;
- `docker-compose.yml` использует named volume `iceberg-data`;
- при прямом `docker run` монтируйте любой том:

```bash
docker run -d --name iceberg-rest \
  -p 8181:8181 \
  -v "$PWD/data:/var/lib/iceberg" \
  iceberg-rest:1.12.0
```

## CI/CD (GitHub Actions)

Пайплайн `.github/workflows/ci.yml`:

0. job `helm`: `helm lint` / `helm template` / `helm package` Helm-chart;
1. job `image`: `docker build` из исходников (buildx + кэш GitHub Actions);
2. smoke-тест: запуск собранного образа и проверка `GET /v1/config`;
3. интеграционный тест PyIceberg (compose, `docker-compose.test.yml`);
4. `docker push` в GHCR (только для push в `master` и тегов `v*`, не для PR):
   `ghcr.io/{owner}/{repo}/iceberg-rest:{1.12.0,latest}`;
5. job `chart-publish` (только для тегов `v*`): публикация чарта в
   `oci://ghcr.io/{owner}/charts`.

Логин в GHCR выполняется встроенным `GITHUB_TOKEN` (`permissions: packages: write`),
дополнительные секреты не нужны. Ручной запуск — `workflow_dispatch` с опцией
`no_cache` (пересборка без кэша Docker).

## Переход на внешний PostgreSQL

Вместо SQLite можно использовать JDBC-каталог на PostgreSQL, переопределив env:

```bash
docker run ... -e CATALOG_URI="jdbc:postgresql://<host>:<port>/iceberg" \
  -e CATALOG_JDBC_USER=iceberg -e CATALOG_JDBC_PASSWORD=<secret> ...
```

JDBC-драйвер PostgreSQL **не** входит в shaded-jar: в образе он добавляется
в `Dockerfile` (`/usr/lib/iceberg-rest/lib/postgresql.jar`) и подхватывается
CLASSPATH'ом `entrypoint.sh` (`lib/*`). Образ `iceberg-rest:1.12.0` уже
пересобран и перепубликован с драйвером.

## Развёртывание в Kubernetes (Helm)

В `charts/iceberg-metastore/` — Helm-chart метастора: backend **PostgreSQL**
(`JdbcCatalog`) и **внешнее S3-хранилище** (S3FileIO). MinIO в chart не
развёртывается — подключается к существующему S3-совместимому хранилищу.

```bash
kubectl create secret docker-registry regcred \
  --docker-server=ghcr.io --docker-username=<логин> --docker-password=<PAT>

helm install iceberg charts/iceberg-metastore \
  --set imagePullSecrets[0].name=regcred \
  --set catalog.s3.endpoint=https://s3.example.com \
  --set catalog.s3.accessKeyId=<access> --set catalog.s3.secretAccessKey=<secret> \
  --set catalog.warehouse=s3://<bucket>/warehouse

helm test iceberg
```

Ключевые параметры: `catalog.jdbc.*`, `catalog.s3.*` (endpoint/ключи),
`catalog.warehouse`, `postgres.enabled`/`postgres.external.host`.
Подробности — в `charts/iceberg-metastore/README.md`.

### Публикация чарта в OCI-реестр GHCR

GitHub хранит Helm-чарты как OCI-артефакты в GHCR. Упаковка и публикация —
скриптом `scripts/publish-chart.sh`:

```bash
# упаковка + публикация в oci://ghcr.io/{owner}/charts/iceberg-metastore
gh auth refresh --scopes write:packages
./scripts/publish-chart.sh
```

Установка прямо из реестра:

```bash
helm registry login ghcr.io --username kmor76 --password <PAT>
helm install iceberg \
  oci://ghcr.io/kmor76/charts/iceberg-metastore \
  --version 0.1.0 --set catalog.s3.endpoint=... --set catalog.warehouse=...
```

## Исходники и лицензия

- Исходный код: [apache/iceberg](https://github.com/apache/iceberg) (Apache License 2.0).
- Сборка базируется на официальной структуре образа `apache/iceberg-rest-fixture`.
