"""Logs never carry bearer tokens, voucher codes or exception text (SDR 3.7)."""

import io
import json
import logging
import re
from collections.abc import Callable, Iterator
from pathlib import Path

import pytest

from typeoke_core import api, settings

BACKEND_DIR = Path(__file__).resolve().parent.parent
FAKE_TOKEN = "eyJfake.bearer.token-0000"
FAKE_VOUCHER = "ZZZZ-9999-QQQQ-8888"
SUB = "11111111-2222-3333-4444-5555aaaa5555"
SETTINGS = settings.CommonSettings("table-1", "pool-1", "client-1")
SECRET_TEXT = f"boom {FAKE_TOKEN} {FAKE_VOUCHER} arn:aws:iam::ACCOUNT-FAKE:role/x"


@pytest.fixture
def log_output() -> Iterator[io.StringIO]:
    stream = io.StringIO()
    handler = logging.StreamHandler(stream)
    handler.setFormatter(api.logger.registered_formatter)
    api.logger.addHandler(handler)
    try:
        yield stream
    finally:
        logging.getLogger(api.logger.name).removeHandler(handler)


def event(body: dict[str, object] | None = None) -> dict[str, object]:
    result: dict[str, object] = {
        "requestContext": {
            "requestId": "req-1",
            "authorizer": {
                "jwt": {"claims": {"sub": SUB, "token_use": "access", "client_id": "client-1"}}
            },
        },
        "headers": {"authorization": f"Bearer {FAKE_TOKEN}"},
    }
    if body is not None:
        result["body"] = json.dumps(body)
    return result


def reply_ok(_request: api.Request, _settings: settings.CommonSettings) -> api.Reply:
    return api.Reply({"ok": True})


def reply_error(_request: api.Request, _settings: settings.CommonSettings) -> api.Reply:
    raise api.ApiError("VOUCHER_INVALID")


def reply_crash(_request: api.Request, _settings: settings.CommonSettings) -> api.Reply:
    raise RuntimeError(SECRET_TEXT)


@pytest.mark.parametrize("logic", [reply_ok, reply_error, reply_crash])
def test_success_and_error_paths_leave_no_secret_in_the_logs(
    logic: Callable[[api.Request, settings.CommonSettings], api.Reply],
    log_output: io.StringIO,
) -> None:
    result = api.handle(event({"code": FAKE_VOUCHER}), logic, lambda: SETTINGS, schema="voucher")
    logged = log_output.getvalue()
    assert logged
    assert SUB in logged
    for secret in (FAKE_TOKEN, FAKE_VOUCHER, "ACCOUNT-FAKE", "boom"):
        assert secret not in logged
        assert secret not in result["body"]


def test_schema_failure_does_not_echo_the_offending_data(log_output: io.StringIO) -> None:
    result = api.handle(
        event({"code": FAKE_VOUCHER, "sub": "other"}), reply_ok, lambda: SETTINGS, schema="voucher"
    )
    assert result["statusCode"] == 400
    assert FAKE_VOUCHER not in log_output.getvalue()
    assert FAKE_VOUCHER not in result["body"]


def test_configuration_failure_does_not_log_values(
    log_output: io.StringIO, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("TABLE_NAME", FAKE_TOKEN)
    monkeypatch.delenv("USER_POOL_ID", raising=False)
    result = api.handle(event(), reply_ok, settings.common_settings)
    assert result["statusCode"] == 500
    assert FAKE_TOKEN not in log_output.getvalue()


def test_sub_is_removed_between_requests(log_output: io.StringIO) -> None:
    api.handle(event(), reply_ok, lambda: SETTINGS)
    api.handle({}, reply_ok, lambda: SETTINGS)
    second = log_output.getvalue().strip().splitlines()[-1]
    assert SUB not in second


def test_log_event_is_never_enabled() -> None:
    pattern = re.compile(r"inject_lambda_context|log_event\s*=|POWERTOOLS_LOGGER_LOG_EVENT")
    offenders = [
        path.relative_to(BACKEND_DIR).as_posix()
        for folder in ("typeoke_core", "services")
        for path in (BACKEND_DIR / folder).rglob("*.py")
        if pattern.search(path.read_text(encoding="utf-8"))
    ]
    assert offenders == []
