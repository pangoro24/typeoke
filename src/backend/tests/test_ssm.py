"""Tests of the SSM reads with moto (criteria 12.3, 4.13; SDR 3.6 D5, SCR L5)."""

import json
import logging
from collections.abc import Iterator
from typing import Any

import boto3
import pytest
from aws_lambda_powertools.utilities.parameters.constants import DEFAULT_PROVIDERS
from aws_lambda_powertools.utilities.parameters.exceptions import GetParameterError
from botocore.exceptions import ClientError
from moto import mock_aws

from typeoke_core import call_budget, ssm

SECRET = "fake-secret-value-0123"
NAME = "/typeoke/test/youtube/api-key"


def _clear_cache() -> None:
    for provider in DEFAULT_PROVIDERS.values():
        provider.clear_cache()


@pytest.fixture(scope="module", name="moto_ssm")
def moto_ssm_fixture() -> Iterator[Any]:
    """One moto session for the module (starting it is the slow part)."""
    DEFAULT_PROVIDERS.clear()
    with mock_aws():
        yield boto3.client("ssm", region_name="us-east-1")
    DEFAULT_PROVIDERS.clear()


@pytest.fixture(name="store")
def store_fixture(moto_ssm: Any) -> Iterator[Any]:
    """An empty parameter store; the Powertools provider and its cache start empty."""
    _clear_cache()
    yield moto_ssm
    _clear_cache()
    for page in moto_ssm.get_paginator("describe_parameters").paginate():
        for parameter in page["Parameters"]:
            moto_ssm.delete_parameter(Name=parameter["Name"])


def _put(client: Any, name: str = NAME, value: str = SECRET) -> None:
    client.put_parameter(Name=name, Value=value, Type="SecureString", Overwrite=True)


def _metrics(capsys: pytest.CaptureFixture[str]) -> list[dict[str, Any]]:
    lines = [line for line in capsys.readouterr().out.splitlines() if line.startswith("{")]
    return [json.loads(line) for line in lines]


def test_required_secret_is_read_decrypted(store: Any) -> None:
    _put(store)
    assert ssm.get_required_secret(NAME) == SECRET


def test_optional_secret_is_read_when_present(store: Any) -> None:
    _put(store)
    assert ssm.get_optional_secret(NAME) == SECRET


def test_value_is_cached_for_five_minutes(store: Any) -> None:
    _put(store)
    assert ssm.get_required_secret(NAME) == SECRET
    _put(store, value="changed")
    assert ssm.get_required_secret(NAME) == SECRET
    assert ssm.CACHE_SECONDS == 300


def test_missing_optional_secret_means_no_key(
    store: Any, capsys: pytest.CaptureFixture[str]
) -> None:
    assert ssm.get_optional_secret("/typeoke/test/lrclib/api-key") is None
    assert _metrics(capsys) == []


def test_missing_required_secret_is_an_error_with_a_metric(
    store: Any, capsys: pytest.CaptureFixture[str]
) -> None:
    with pytest.raises(ssm.SecretReadError) as raised:
        ssm.get_required_secret(NAME)
    assert NAME not in str(raised.value)
    emitted = _metrics(capsys)
    assert len(emitted) == 1
    assert emitted[0]["SecretReadError"] == [1.0]
    directive = emitted[0]["_aws"]["CloudWatchMetrics"][0]
    assert directive["Namespace"] == "Typeoke"
    assert directive["Dimensions"] == [["service"]]
    assert emitted[0]["service"] == "typeoke"


def _denied(name: str, *args: object, **kwargs: object) -> str:
    try:
        raise ClientError(
            {"Error": {"Code": "AccessDeniedException", "Message": SECRET}}, "GetParameter"
        )
    except ClientError:
        raise GetParameterError("denied")  # noqa: B904  chained to the ClientError, as Powertools does


def test_access_denied_on_the_optional_key_is_an_error_with_a_metric(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setattr(ssm, "get_parameter", _denied)
    with pytest.raises(ssm.SecretReadError) as raised:
        ssm.get_optional_secret("/typeoke/test/lrclib/api-key")
    assert SECRET not in str(raised.value) + repr(raised.value)
    assert raised.value.__cause__ is None
    assert [m["SecretReadError"] for m in _metrics(capsys)] == [[1.0]]


def test_access_denied_on_a_required_key_is_an_error_with_a_metric(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setattr(ssm, "get_parameter", _denied)
    with pytest.raises(ssm.SecretReadError):
        ssm.get_required_secret(NAME)
    assert [m["SecretReadError"] for m in _metrics(capsys)] == [[1.0]]


def test_empty_value_is_an_error(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setattr(ssm, "get_parameter", lambda *args, **kwargs: "")
    with pytest.raises(ssm.SecretReadError):
        ssm.get_required_secret(NAME)
    assert [m["SecretReadError"] for m in _metrics(capsys)] == [[1.0]]


def test_nothing_is_logged(store: Any, caplog: pytest.LogCaptureFixture) -> None:
    caplog.set_level(logging.INFO)
    _put(store)
    ssm.get_required_secret(NAME)
    with pytest.raises(ssm.SecretReadError):
        ssm.get_required_secret("/typeoke/test/missing")
    assert SECRET not in caplog.text


def test_the_client_has_explicit_timeouts_and_one_try(store: Any) -> None:
    _put(store)
    ssm.get_required_secret(NAME)
    config = DEFAULT_PROVIDERS["ssm"].client.meta.config
    assert (config.connect_timeout, config.read_timeout) == (2, 3)
    assert config.retries["total_max_attempts"] == 1


def test_aws_retry_01_the_parameter_client_fits_the_shared_worst_case_of_a_call() -> None:
    config: Any = ssm.CLIENT_CONFIG
    attempts = config.retries["total_max_attempts"]
    worst = attempts * (config.connect_timeout + config.read_timeout)
    assert worst <= call_budget.CALL_WORST_CASE_SECONDS
