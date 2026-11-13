# iceberg-metastore

Helm chart для **Apache Iceberg REST Catalog metastore** (`RESTCatalogServer`).
Backend каталога — **PostgreSQL** (`JdbcCatalog`), warehouse — **внешнее
S3-совместимое объектное хранилище** (S3 / MinIO / SeaweedFS и т. п.).
MinIO в chart не развёртывается — S3 задаётся параметрами `catalog.s3.*`.

`appVersion` соответствует версии Iceberg, из которой собран образ.

## Быстрый старт

```bash
# Pull-секрет для приватного реестра GitFlic
kubectl create secret docker-registry regcred \
  --docker-server=registry.gitflic.ru --docker-username=<логин> --docker-password=<токен>

helm install iceberg charts/iceberg-metastore \
  --set imagePullSecrets[0].name=regcred \
  --set catalog.s3.endpoint=https://s3.example.com \
  --set catalog.s3.accessKeyId=<access> \
  --set catalog.s3.secretAccessKey=<secret> \
  --set catalog.warehouse=s3://<bucket>/warehouse

helm test iceberg
```

Проверка:

```bash
kubectl port-forward svc/iceberg-iceberg-metastore 8181:8181
curl http://localhost:8181/v1/config
```

> Кластер должен иметь сетевой доступ к вашему S3-хранилищу.

## Образ

По умолчанию образ берётся из приватного реестра GitFlic:

```
registry.gitflic.ru/project/kmor76/iceberg-metastore-ci/iceberg-rest:1.12.0
```

Реестр приватный — задайте `imagePullSecrets` (секрет `dockerconfigjson`):

```bash
kubectl create secret docker-registry regcred \
  --docker-server=registry.gitflic.ru \
  --docker-username=<логин> \
  --docker-password=<транспортный токен>
```

## Параметры

| Параметр | Описание | По умолчанию |
|---|---|---|
| `image.repository` / `image.tag` | Образ метастора | GitFlic registry / `1.12.0` |
| `replicaCount` | Реплик метастора | `1` |
| `service.port` | Порт REST-сервиса | `8181` |
| `catalog.jdbc.database/user/password` | Доступ к PostgreSQL | `iceberg` |
| `catalog.s3.endpoint` | Эндпоинт внешнего S3 (**обязателен**) | `""` |
| `catalog.s3.accessKeyId/secretAccessKey` | Ключи S3 | `minioadmin` |
| `catalog.s3.pathStyleAccess` / `region` | Path-style и регион | `true` / `us-east-1` |
| `catalog.warehouse` | URL бакета warehouse (**обязателен**) | `""` |
| `catalog.credentialsSecret` | Готовый Secret (ключи `jdbc-password`, `s3-access-key-id`, `s3-secret-access-key`) | `""` |
| `catalog.extraProperties` | Доп. свойства каталога → `CATALOG_*` | `{}` |
| `postgres.enabled` | Встроенный PostgreSQL | `true` |
| `postgres.external.host` | Внешний PostgreSQL (если `enabled=false`) | `""` |
| `postgres.storage.size` / `storageClass` | Размер/класс PVC | `10Gi` / `""` |
| `imagePullSecrets` | Секрет pull из приватного реестра | `[]` |

### Пример: внешние PostgreSQL и S3

```yaml
postgres:
  enabled: false
  external:
    host: db.example.com
    port: 5432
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
  env `AWS_REGION` (chart задаёт оба). Без этого AWS SDK может не найти регион.
- **Warehouse**: бакет должен существовать. Данные таблиц пишутся и сервером,
  и клиентами в объектное хранилище; S3-конфигурация клиентов (Spark/PyIceberg/
  Trino) задаётся на их стороне либо приходит через `/v1/config`.