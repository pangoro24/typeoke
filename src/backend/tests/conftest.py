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
import urllib.request
from collections.abc import Iterator
from datetime import UTC, datetime
from functools import cache
from pathlib import Path
from typing import Any

import pytest
from botocore.stub import Stubber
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
        "AWS_DEFAULT_REGION": "us-east-2",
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
        client = boto3.client("dynamodb", region_name="us-east-2")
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


# The stubbed outside of the resolve handler (YouTube, LRCLIB, Bedrock, SSM), shared by the
# resolve, TTL and redaction tests.
VIDEO_ID = "dQw4w9WgXcQ"
CLIENT_ID = "client-1"  # the app client of tests.test_api
LRC = "[00:10.00]hello bright moon\n[00:20.00]sky up high\n[00:24.50]la la la"  # as test_db_songs
URL = f"https://www.youtube.com/watch?v={VIDEO_ID}"
YOUTUBE_KEY = "fake-youtube-key-0123"
LRCLIB_KEY = "fake-lrclib-key-4567"
USER_AGENT = "typeoke-test/1"
MODEL_ID = "arn:aws:bedrock:us-east-2:fake-account:application-inference-profile/fake"
TITLE = "Fake Title"
GOOD = {"artist": "Fake Artist", "track": "Fake Track", "language": "en", "isSong": True}
USAGE = {"inputTokens": 120, "outputTokens": 30, "totalTokens": 150}
LINE_TEXTS = ("hello bright moon", "sky up high", "la la la")


def youtube_item(**changes: Any) -> dict[str, Any]:
    item: dict[str, Any] = {
        "snippet": {"title": TITLE, "channelTitle": "Fake Channel"},
        "contentDetails": {"duration": "PT3M30S"},
        "status": {"embeddable": True, "privacyStatus": "public"},
    }
    for key, value in changes.items():
        section, name = key.split("__")
        item[section][name] = value
    return item


class Reply:
    """A fake HTTP answer with a status and a body."""

    def __init__(self, status: int, body: object) -> None:
        self.status = status
        self._body = json.dumps(body).encode()

    def __enter__(self) -> Reply:
        return self

    def __exit__(self, *args: object) -> None:
        return None

    def read(self, limit: int) -> bytes:
        return self._body[:limit]


def lrclib_record(lyrics: str | None = LRC, instrumental: bool = False) -> Reply:
    return Reply(200, {"instrumental": instrumental, "syncedLyrics": lyrics})


class Clock:
    def __init__(self) -> None:
        self.now = 1000.0

    def monotonic(self) -> float:
        return self.now


class Opener:
    """Plays one outcome per call and records the requests and timeouts."""

    def __init__(self, outcome: Reply | Exception, clock: Clock, cost: float = 0.0) -> None:
        self.outcome = outcome
        self.clock = clock
        self.cost = cost
        self.calls: list[tuple[urllib.request.Request, float]] = []

    def open(self, request: urllib.request.Request, timeout: float) -> Reply:
        self.calls.append((request, timeout))
        self.clock.now += self.cost
        if isinstance(self.outcome, Exception):
            raise self.outcome
        return self.outcome


class World:
    """The stubbed outside of the handler for one test."""

    def __init__(self, stub: Stubber, sent: list[dict[str, Any]], clock: Clock) -> None:
        self.stub = stub
        self.sent = sent
        self.clock = clock
        self.youtube = Opener(Reply(200, {"items": [youtube_item()]}), clock)
        self.lrclib = Opener(lrclib_record(), clock)
        self.secret_reads: list[str] = []

    def model_says(self, payload: dict[str, Any]) -> None:
        block = {"toolUse": {"toolUseId": "t1", "name": "report_song", "input": payload}}
        self.stub.add_response(
            "converse",
            {
                "output": {"message": {"role": "assistant", "content": [block]}},
                "stopReason": "tool_use",
                "usage": USAGE,
                "metrics": {"latencyMs": 1},
            },
        )

    def set_youtube(self, outcome: Reply | Exception) -> None:
        self.youtube.outcome = outcome

    def external_calls(self) -> int:
        return len(self.youtube.calls) + len(self.lrclib.calls) + len(self.sent)


@pytest.fixture(name="world")
def world_fixture(
    table_name: str, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch
) -> Iterator[World]:
    # Imported here: they create boto3 clients, which needs the dummy credentials set above.
    from services.resolve import handler as resolve_handler
    from typeoke_core import bedrock, lrclib, ssm, youtube

    env = {
        "USER_POOL_ID": "pool-1",
        "APP_CLIENT_ID": CLIENT_ID,
        "BEDROCK_MODEL_ID": MODEL_ID,
        "BEDROCK_OUTPUT_MODE": "tool",
        "YOUTUBE_KEY_PARAM_NAME": "/p/youtube",
        "LRCLIB_KEY_PARAM_NAME": "/p/lrclib",
        "LRCLIB_USER_AGENT": USER_AGENT,
    }
    for name, value in env.items():
        monkeypatch.setenv(name, value)
    clock = Clock()
    monkeypatch.setattr(resolve_handler, "MONOTONIC", clock.monotonic)
    monkeypatch.setattr(lrclib, "MONOTONIC", clock.monotonic)
    sent: list[dict[str, Any]] = []

    def record(params: dict[str, Any], **_: object) -> None:
        sent.append(params)

    event = "provide-client-params.bedrock-runtime.Converse"
    bedrock.CLIENT.meta.events.register(event, record)
    with Stubber(bedrock.CLIENT) as stub:
        world = World(stub, sent, clock)
        monkeypatch.setattr(youtube, "OPENER", world.youtube)
        monkeypatch.setattr(lrclib, "OPENER", world.lrclib)

        def required(name: str) -> str:
            world.secret_reads.append(name)
            return YOUTUBE_KEY

        monkeypatch.setattr(ssm, "get_required_secret", required)
        monkeypatch.setattr(ssm, "get_optional_secret", lambda name: LRCLIB_KEY)
        yield world
        stub.assert_no_pending_responses()
    bedrock.CLIENT.meta.events.unregister(event, record)
