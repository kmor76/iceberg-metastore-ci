# iceberg-metastore

Helm chart для **Apache Iceberg REST Catalog metastore** (`RESTCatalogServer`).
Backend каталога — **PostgreSQL** (`JdbcCatalog`), warehouse — **S3-совместимое
хранилище** (по умолчанию встроенный **MinIO**).

Chart может:
- развернуть встроенные **PostgreSQL** и **MinIO** (StatefulSet + PVC), либо
- подключиться к существующим БД/S3 (внешний host / endpoint).

`appVersion` соответствует версии Iceberg, из которой собран образ.

## Быстрый старт

```bash
helm repo add iceberg-metastore gitflic...   # (опционально, если публикуем chart)
helm install iceberg charts/iceberg-metastore
helm test iceberg
```

Проверка:

```bash
kubectl port-forward svc/iceberg-iceberg-metastore 8181:8181
curl http://localhost:8181/v1/config
```

## Образ

По умолчанию образ берётся из приватного реестра GitFlic:

```
registry.gitflic.ru/project/kmor76/iceberg-metastore-ci/iceberg-rest:1.12.0
```

Реестр приватный — задайте `imagePullSecrets` (секрет типа `dockerconfigjson`):

```bash
kubectl create secret docker-registry regcred \
  --docker-server=registry.gitflic.ru \
  --docker-username=<логин> \
  --docker-password=<транспортный токен>
```

```yaml
imagePullSecrets:
  - name: regcred
```

## Рабочие параметры

| Параметр | Описание | По умолчанию |
|---|---|---|
| `image.repository` / `image.tag` | Образ мет��стора | GitFlic registry / `1.12.0` |
| `replicaCount` | Реплик метастора | `1` |
| `service.port` | Порт REST-сервиса | `8181` |
| `catalog.jdbc.database/user/password` | Доступ к PostgreSQL | `iceberg` |
| `catalog.warehouse` | Локация warehouse (пусто → `s3://<release>/warehouse`) | `""` |
| `catalog.s3.endpoint` | S3 endpoint (пусто + `minio.enabled=true` → встроенный MinIO) | `""` |
| `catalog.s3.accessKeyId/secretAccessKey` | Ключи S3 | `minioadmin` |
| `catalog.s3.pathStyleAccess` / `region` | Path-style и регион | `true` / `us-east-1` |
| `catalog.credentialsSecret` | Использовать готовый Secret (ключи `jdbc-password`, `s3-access-key-id`, `s3-secret-access-key`) | `""` |
| `catalog.extraProperties` | Доп. свойства каталога → `CATALOG_*` | `{}` |
| `postgres.enabled` | Вс��роенный PostgreSQL | `true` |
| `postgres.external.host` | Внешний PostgreSQL (если `enabled=false`) | `""` |
| `minio.enabled` | Встроенный MinIO | `true` |
| `minio.image` / `minio.mcImage` | Образы MinIO и mc | quay.io |
| `minio.external.endpoint` | Внешний S3 (если `enabled=false`) | `""` |
| `minio.storage.size` / `postgres.storage.size` | Размер PVC | `10Gi` |
| `imagePullSecrets` | Секрет pull из приватного реестра | `[]` |

### Подключение внешних PostgreSQL / S3

```yaml
postgres:
  enabled: false
  external:
    host: mydb.example.com
    port: 5432
minio:
  enabled: false
catalog:
  jdbc:
    database: iceberg
    user: app
    password: "***"
  s3:
    endpoint: https://s3.example.com
    accessKeyId: AKIA...
    secretAccessKey: "***"
    pathStyleAccess: true
    region: us-east-1
  warehouse: s3://prod-warehouse
```

## Примечания

- **Регион S3**: серверный `S3FileIO` берёт регион и из свойства `s3.region`, и из
  `AWS_REGION` (chart задаёт оба). Без этого AWS SDK может не найти регион.
- **Warehouse**: данные таблиц пишутся и сервером, и клиентами в объектное
  хранилище. Для доступа клиентов (Spark/PyIceberg/Trino) S3-конфигурация
  задаётся на стороне клиента либо приходит через `/v1/config`, если сервер
  настроен на выдачу storage-credentials.
- Файлы чарта: `charts/iceberg-metastore/`; обратные полные шаблоны в подкаталоге `templates/`.