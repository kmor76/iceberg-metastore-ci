"""Integration tests for the Iceberg REST metastore (JDBC/SQLite backend) via PyIceberg.

The tests exercise the full catalog round-trip against a running REST metastore:
namespace lifecycle, table lifecycle, schema/partition spec, and real data
append + read back through the REST protocol.
"""

import os

import pyarrow as pa
import pytest
from pyiceberg.catalog.rest import RestCatalog
from pyiceberg.partitioning import PartitionField, PartitionSpec
from pyiceberg.schema import Schema
from pyiceberg.transforms import IdentityTransform
from pyiceberg.types import LongType, NestedField, StringType

URI = os.environ.get("REST_CATALOG_URI", "http://iceberg-rest:8181")
WAREHOUSE = os.environ.get("REST_CATALOG_WAREHOUSE", "file:///var/lib/iceberg/warehouse")
CATALOG_NAME = os.environ.get("REST_CATALOG_NAME", "rest_backend")

NAMESPACE = "pyiceberg_test"
TABLE_IDENT = (NAMESPACE, "events")

SCHEMA = Schema(
    NestedField(field_id=1, name="event_id", field_type=LongType(), required=True),
    NestedField(field_id=2, name="event_type", field_type=StringType(), required=True),
    NestedField(field_id=3, name="payload", field_type=StringType(), required=False),
)

PARTITION_SPEC = PartitionSpec(
    PartitionField(
        source_id=2,
        field_id=1000,
        transform=IdentityTransform(),
        name="event_type",
    )
)

# event_id/event_type объявлены required в схеме таблицы, поэтому в PyArrow
# эти колонки должны быть non-nullable (nullable == optional).
_ARROW_SCHEMA = pa.schema(
    [
        pa.field("event_id", pa.int64(), nullable=False),
        pa.field("event_type", pa.string(), nullable=False),
        pa.field("payload", pa.string(), nullable=True),
    ]
)

DATA = pa.Table.from_arrays(
    [
        pa.array([1, 2, 3], type=pa.int64()),
        pa.array(["click", "click", "view"], type=pa.string()),
        pa.array(["a", "b", None], type=pa.string()),
    ],
    schema=_ARROW_SCHEMA,
)


@pytest.fixture(scope="module")
def catalog() -> RestCatalog:
    """PyIceberg REST client pointing at the metastore under test."""
    return RestCatalog(CATALOG_NAME, uri=URI, warehouse=WAREHOUSE)


def test_namespace_lifecycle(catalog: RestCatalog) -> None:
    if catalog.namespace_exists(NAMESPACE):
        catalog.drop_namespace(NAMESPACE)

    assert not catalog.namespace_exists(NAMESPACE)

    catalog.create_namespace(NAMESPACE)
    assert catalog.namespace_exists(NAMESPACE)

    namespaces = {tuple(ns) for ns in catalog.list_namespaces()}
    assert (NAMESPACE,) in namespaces, f"namespace {NAMESPACE!r} not listed: {namespaces}"

    catalog.drop_namespace(NAMESPACE)
    assert not catalog.namespace_exists(NAMESPACE)


def test_table_lifecycle_and_data_roundtrip(catalog: RestCatalog) -> None:
    # clean state
    if catalog.table_exists(TABLE_IDENT):
        catalog.drop_table(TABLE_IDENT)
    if not catalog.namespace_exists(NAMESPACE):
        catalog.create_namespace(NAMESPACE)

    table = catalog.create_table(TABLE_IDENT, schema=SCHEMA, partition_spec=PARTITION_SPEC)
    try:
        assert catalog.table_exists(TABLE_IDENT)
        assert TABLE_IDENT in catalog.list_tables(NAMESPACE), f"table not listed: {catalog.list_tables(NAMESPACE)}"

        # write data through the REST protocol
        table.append(DATA)

        rows = table.scan().to_arrow().to_pylist()
        assert len(rows) == 3, f"expected 3 rows, got {len(rows)}: {rows}"
        assert sorted(r["event_type"] for r in rows) == ["click", "click", "view"]

        # reload the table from the catalog to ensure metadata is persisted
        reloaded = catalog.load_table(TABLE_IDENT)
        assert reloaded.schema() == SCHEMA
        rows_after_reload = reloaded.scan().to_arrow().to_pylist()
        assert len(rows_after_reload) == 3, "data was not readable after reloading the table"
    finally:
        if catalog.table_exists(TABLE_IDENT):
            catalog.drop_table(TABLE_IDENT)
        if catalog.namespace_exists(NAMESPACE):
            catalog.drop_namespace(NAMESPACE)
