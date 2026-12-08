"""Shared fixtures: a moto data table built from the template, and a fixed clock.

moto is imported before any module that creates a boto3 client (``typeoke_core.db`` does so
at import), so the clients it patches are the ones the code uses. The table schema is read
from ``template.yaml`` (key schema, attribute definitions, TTL attribute) and never copied.
"""

import io
import json
import logging
import os
import socket
from collections.abc import Iterator
from datetime import UTC, datetime
from functools import cache
from pathlib import Path
from typing import Any

import pytest
from cfnlint.decode import cfn_yaml  # type: ignore[import-untyped]
from moto import mock_aws

from typeoke_core import api

# The session never reads a real profile or credentials: boto3 clients created at import
# (``typeoke_core.db``) resolve these dummy values, and moto answers every call.
os.environ.update(
    {
        "AWS_CONFIG_FILE": os.devnull,
        "AWS_SHARED_CREDENTIALS_FILE": os.devnull,
        "AWS_ACCESS_KEY_ID": "testing",
        "AWS_SECRET_ACCESS_KEY": "testing",
        "AWS_DEFAULT_REGION": "us-east-1",
        "AWS_EC2_METADATA_DISABLED": "true",
    }
)
TEMPLATE_PATH = Path(__file__).resolve().parents[3] / "template.yaml"
TABLE_RESOURCE = "DataTable"
TEST_TABLE_NAME = "tb-test-typeoke-data"
FIXED_NOW = datetime(2026, 12, 6, 12, 0, tzinfo=UTC)


@pytest.fixture(autouse=True)
def _block_real_sockets(monkeypatch: pytest.MonkeyPatch) -> None:
    """Fail any test that tries to resolve a name or open a real socket (no network in tests)."""

    def blocked(*args: object, **kwargs: object) -> None:
        raise RuntimeError("real network access is not allowed in tests")

    for name in ("getaddrinfo", "gethostbyname", "create_connection"):
        monkeypatch.setattr(socket, name, blocked)
    for name in ("connect", "connect_ex"):
        monkeypatch.setattr(socket.socket, name, blocked)


@cache
def template_table_properties() -> dict[str, Any]:
    """The ``DataTable`` properties of the template as plain data."""
    loaded = cfn_yaml.load(str(TEMPLATE_PATH))
    properties: dict[str, Any] = json.loads(json.dumps(loaded))["Resources"][TABLE_RESOURCE][
        "Properties"
    ]
    return properties


@pytest.fixture(scope="module", name="moto_client")
def moto_client_fixture() -> Iterator[Any]:
    """One moto session per test module with the table of the template (the slow part)."""
    import boto3  # the fixture builds the table; the code under test never imports it

    properties = template_table_properties()
    with mock_aws():
        client = boto3.client("dynamodb", region_name="us-east-1")
        client.create_table(
            TableName=TEST_TABLE_NAME,
            AttributeDefinitions=properties["AttributeDefinitions"],
            KeySchema=properties["KeySchema"],
            BillingMode="PAY_PER_REQUEST",
        )
        ttl = properties["TimeToLiveSpecification"]
        client.update_time_to_live(
            TableName=TEST_TABLE_NAME,
            TimeToLiveSpecification={
                "Enabled": ttl["Enabled"],
                "AttributeName": ttl["AttributeName"],
            },
        )
        yield client


@pytest.fixture(name="table_name")
def table_name_fixture(moto_client: Any, monkeypatch: pytest.MonkeyPatch) -> Iterator[str]:
    """The empty table for one test: ``TABLE_NAME`` set, every item removed afterwards."""
    monkeypatch.setenv("TABLE_NAME", TEST_TABLE_NAME)
    yield TEST_TABLE_NAME
    for page in moto_client.get_paginator("scan").paginate(TableName=TEST_TABLE_NAME):
        for item in page["Items"]:
            moto_client.delete_item(
                TableName=TEST_TABLE_NAME, Key={"PK": item["PK"], "SK": item["SK"]}
            )


@pytest.fixture(name="log_output")
def log_output_fixture() -> Iterator[io.StringIO]:
    """Everything the handler wrapper logs during one test."""
    stream = io.StringIO()
    handler = logging.StreamHandler(stream)
    handler.setFormatter(api.logger.registered_formatter)
    api.logger.addHandler(handler)
    try:
        yield stream
    finally:
        logging.getLogger(api.logger.name).removeHandler(handler)


@pytest.fixture(name="fixed_now")
def fixed_now_fixture(monkeypatch: pytest.MonkeyPatch) -> datetime:
    """Replace the handlers' clock with a fixed instant and return it."""
    monkeypatch.setattr(api, "utc_now", lambda: FIXED_NOW)
    return FIXED_NOW
