# План: Helm chart для Iceberg REST metastore (PostgreSQL + MinIO/S3)

## Цель

Развернуть Apache Iceberg REST Metastore в Kubernetes через Helm chart.
Backend каталога — **PostgreSQL** (JdbcCatalog), warehouse — **S3-совместимое
хранилище (MinIO)**. Chart поддерживает как встроенные PostgreSQL/MinIO, так
и подключение к внешним инстансам.

## Принятые решения

| Вопрос | Решение |
|---|---|
| JDBC-драйвер PostgreSQL в образе | Добавить в Dockerfile/entrypoint, пересобрать и перепубликовать образ (драйвера в jar нет) |
| PostgreSQL | Встроенный в chart (StatefulSet postgres:16), опция внешнего host |
| Warehouse | MinIO / S3 (объектное хранилище) — `S3FileIO` уже есть в jar |
| Масштабирование | Одна реплика метастора |
| CI | `helm lint` + `helm package` (без публикации в Helm-реестр) |
| Ветка | `feature/helm-chart`, chart version 0.1.0, appVersion 1.12.0 |

## Технические факты (проверено по образу iceberg-rest:1.12.0)

- В shadow-jar `iceberg-rest-server.jar` **нет** драйвера `org.postgresql`
  (совпадения — только классы AWS Glue, не pgjdbc).
- В jar **есть** `org.apache.iceberg.aws.s3.S3FileIO`, iceberg-aws и AWS SDK S3 —
  для MinIO/S3 доработка образа не нужна.
- Entrypoint запускается через `-cp iceberg-rest-server.jar` (не `-jar`),
  поэтому внешний jar в classpath добавляется тривиально.

## Шаги

### Шаг 0 — Образ: добавить драйвер PostgreSQL и пересобрать
- `Dockerfile` (runtime-stage): скачать `org.postgresql:postgresql:42.7.x`
  в `/usr/lib/iceberg-rest/lib/`.
- `conf/entrypoint.sh`: `CLASSPATH="lib/*:iceberg-rest-server.jar"`.
- Пересобрать `iceberg-rest:1.12.0` и `:latest`, перепубликовать в реестр
  GitFlic (`scripts/push.sh --no-login --latest 1.12.0`).

### Этап 1 — Локальная валидация бэкенда (до chart)
docker-compose: `postgres:16` + `minio` + метастор с env:
- `CATALOG_CATALOG__IMPL=org.apache.iceberg.jdbc.JdbcCatalog`
- `CATALOG_URI=jdbc:postgresql://postgres:5432/iceberg`
- `CATALOG_JDBC_USER`/`CATALOG_JDBC_PASSWORD`
- `CATALOG_IO__IMPL=org.apache.iceberg.aws.s3.S3FileIO`
- `CATALOG_S3_ENDPOINT=http://minio:9000`
- `CATALOG_S3_ACCESS__KEY__ID` / `CATALOG_S3_SECRET__ACCESS__KEY`
- `CATALOG_S3_PATH__STYLE__ACCESS=true`, `CATALOG_S3_REGION=us-east-1`
- `CATALOG_WAREHOUSE=s3://metastore/warehouse`

Проверить: `/v1/config`, namespace, таблицу, данные в MinIO; автосоздание
схемы JdbcCatalog (`iceberg_*` таблицы) в PostgreSQL.

Проверяемые нюансы:
- валидность свойства `io-impl` для серверного FileIO;
- передача S3-кредов клиентам через `/v1/config` (storage-контракт REST).

### Результаты валидации (выполнено)
Стек postgres:16 + SeaweedFS (S3-совместимый, т.к. MinIO/quay/dh-mirror образы
недоступны в этом окружении) + обновлённый `iceberg-rest:1.12.0`:
- Сервер стартует с `JdbcCatalog` + `S3FileIO`, драйвер PostgreSQL загружается.
- POST `/v1/namespaces` → 200, локация `s3://.../warehouse/ns1`.
- POST таблица → 200; метаданные записаны в S3
  (`.../events/metadata/00000-....metadata.json`), в Postgres авто-созданы
  `iceberg_tables` и `iceberg_namespace_properties`.
- **Важно:** регион для S3FileIO должен задаваться и свойством `s3.region`,
  и env `AWS_REGION` (только `s3.region` AWS SDK не подхватил). В chart
  задаём оба.

### Этап 2 — Структура chart `charts/iceberg-metastore/`
```
Chart.yaml / values.yaml / .helmignore / README.md
templates/
  _helpers.tpl
  deployment.yaml      # env CATALOG_* (envFrom secret) + probes httpGet /v1/config
  service.yaml         # порт 8181
  serviceaccount.yaml
  configmap.yaml       # каталоговые свойства -> CATALOG_*
  secret.yaml          # pg/minio credentials
  ingress.yaml         # опц.
  postgres-statefulset.yaml   # postgres:16 + service + PVC (postgres.enabled)
  minio-statefulset.yaml      # minio + service (9000) + PVC + bucket-init (mc)
  tests/test-connection.yaml  # helm test: curl /v1/config
  NOTES.txt
```

### Этап 3 — Ключевые значения `values.yaml`
- `image.repository`: registry.gitflic.ru/project/kmor76/iceberg-metastore-ci/iceberg-rest
- `image.tag`: 1.12.0
- `replicaCount: 1`, `service.port: 8181`
- `catalog.*` — uri, jdbc creds, warehouse (s3://metastore/warehouse), s3.*
- `postgres.enabled: true` (или external host)
- `minio.enabled: true` (или external S3 endpoint)
- resources, nodeSelector/tolerations

### Этап 4 — Валидация chart
- `helm lint` + `helm template --debug` + `helm install --dry-run`
  (helm локально нет — через контейнер `alpine/helm`).
- Реального кластера нет — статическая валидация + docker-compose-проверка
  из Этапа 1.

### Этап 5 — CI без публикации
Job в `.gitflic-ci.yaml`: `helm lint` + `helm package` + `helm template`,
chart собирается артефактом job. Публикация в Helm-реестр не выполняется.

### Этап 6 — Документация и коммиты
- README-раздел про chart.
- Коммиты по шагам на `feature/helm-chart`.