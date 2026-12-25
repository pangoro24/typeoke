"""Handler support: error table, responses, claims, body limits, schemas and the wrapper."""

import base64
import json
from collections.abc import Callable, Mapping
from datetime import UTC, datetime
from typing import Any

import pytest

from typeoke_core import api, settings

CLIENT_ID = "client-1"
SUB = "11111111-2222-3333-4444-5555aaaa5555"
ENV = {"TABLE_NAME": "table-1", "USER_POOL_ID": "pool-1", "APP_CLIENT_ID": CLIENT_ID}
FIXED_NOW = datetime(2026, 12, 6, 12, 0, tzinfo=UTC)
SETTINGS = settings.CommonSettings("table-1", "pool-1", CLIENT_ID)
VOUCHER_EXTRA = {
    "currentPlan": "pro",
    "currentExpiresAt": "2027-01-01T00:00:00Z",
    "currentDaysLeft": 3,
    "newPlan": "max",
    "voucherDays": 30,
}


def make_event(
    body: object = None,
    *,
    sub: str | None = SUB,
    token_use: str = "access",
    client_id: str = CLIENT_ID,
    headers: Mapping[str, str] | None = None,
    base64_body: bool = False,
    **extra: Any,
) -> dict[str, Any]:
    claims: dict[str, str] = {"token_use": token_use, "client_id": client_id}
    if sub is not None:
        claims["sub"] = sub
    event: dict[str, Any] = {
        "requestContext": {"requestId": "req-1", "authorizer": {"jwt": {"claims": claims}}},
        "headers": dict(headers or {}),
        **extra,
    }
    if body is not None:
        text = body if isinstance(body, str) else json.dumps(body)
        if base64_body:
            event["body"] = base64.b64encode(text.encode()).decode()
            event["isBase64Encoded"] = True
        else:
            event["body"] = text
    return event


def echo(request: api.Request, _settings: settings.CommonSettings) -> api.Reply:
    return api.Reply({"sub": request.sub, "body": request.body, "query": dict(request.query)})


def run(event: dict[str, Any], schema: str | None = None) -> tuple[int, dict[str, Any]]:
    result = api.handle(event, echo, lambda: SETTINGS, schema=schema, tombstone_check=None)
    assert result["headers"] == {"content-type": "application/json"}
    return result["statusCode"], json.loads(result["body"])


def finish_body(events: list[object] | None = None) -> dict[str, Any]:
    result = {
        "settings": {"accent_insensitive": True, "case_insensitive": True},
        "score": 0,
        "accuracy_bp": 0,
        "hit_rate_bp": 0,
        "max_combo": 0,
        "rank": "D",
        "seeked": False,
        "scorable_words": 0,
        "hit_words": 0,
        "max_base_score": 0,
        "lines": [],
    }
    return {"events": events or [], "clientResult": result}


@pytest.mark.parametrize("code", sorted(api.ERRORS))
def test_every_error_code_renders_code_message_and_status(code: str) -> None:
    extra: dict[str, object] = {}
    if code == "PLAY_REJECTED":
        extra = {"reason": "NON_MONOTONIC_TIME"}
    elif code == "VOUCHER_CONFIRMATION_REQUIRED":
        extra = VOUCHER_EXTRA
    response = api.error_response(code, **extra)
    body = json.loads(response["body"])
    assert response["statusCode"] == api.ERRORS[code].status
    assert response["headers"]["content-type"] == "application/json"
    assert body == {"code": code, "message": api.ERRORS[code].message, **extra}


def test_error_table_has_the_statuses_of_the_contract() -> None:
    statuses = {code: spec.status for code, spec in api.ERRORS.items()}
    assert len(statuses) == 26
    assert statuses["VALIDATION_ERROR"] == 400
    assert statuses["UNAUTHENTICATED"] == 401
    assert statuses["SESSION_EXPIRED"] == 410
    assert statuses["PLAY_REJECTED"] == 422
    assert statuses["DAILY_LIMIT"] == 429
    assert statuses["DELETION_INCOMPLETE"] == 500
    assert statuses["PLAN_UNAVAILABLE"] == 503


@pytest.mark.parametrize(
    ("code", "extra"),
    [
        ("NOT_A_CODE", {}),
        ("PLAY_REJECTED", {}),
        ("PLAY_REJECTED", {"reason": "SOMETHING_ELSE"}),
        ("DAILY_LIMIT", {"reason": "NON_MONOTONIC_TIME"}),
        ("VOUCHER_CONFIRMATION_REQUIRED", {"currentPlan": "pro"}),
    ],
)
def test_wrong_use_of_an_error_is_a_programming_error(code: str, extra: dict[str, object]) -> None:
    with pytest.raises(ValueError):
        api.ApiError(code, **extra)


def test_success_response_is_json() -> None:
    response = api.success_response({"a": 1}, 201)
    assert response["statusCode"] == 201
    assert json.loads(response["body"]) == {"a": 1}


def test_unexpected_exception_answers_internal_error_without_its_text() -> None:
    def failing(_request: api.Request, _settings: settings.CommonSettings) -> api.Reply:
        raise RuntimeError("arn:aws:dynamodb:us-east-2:ACCOUNT-FAKE:table/secret AccessDenied")

    result = api.handle(make_event(), failing, lambda: SETTINGS, tombstone_check=None)
    assert result["statusCode"] == 500
    assert json.loads(result["body"]) == {
        "code": "INTERNAL_ERROR",
        "message": api.ERRORS["INTERNAL_ERROR"].message,
    }
    assert "arn:aws" not in result["body"]


def test_api_error_raised_by_the_logic_keeps_its_code_and_fields() -> None:
    def rejecting(_request: api.Request, _settings: settings.CommonSettings) -> api.Reply:
        raise api.ApiError("PLAY_REJECTED", reason="IMPLAUSIBLE_TYPING_SPEED")

    result = api.handle(make_event(), rejecting, lambda: SETTINGS, tombstone_check=None)
    assert result["statusCode"] == 422
    assert json.loads(result["body"])["reason"] == "IMPLAUSIBLE_TYPING_SPEED"


@pytest.mark.parametrize(
    "event",
    [
        make_event(token_use="id"),
        make_event(token_use=""),
        make_event(client_id="another-client"),
        make_event(sub=None),
        make_event(sub=""),
        make_event(sub="USER#abc"),
        make_event(sub="x" * 65),
        {},
        {"requestContext": {}},
        {"requestContext": {"authorizer": {"jwt": {"claims": "text"}}}},
        {"requestContext": {"authorizer": {"jwt": {"claims": {"token_use": "access"}}}}},
    ],
)
def test_bad_claims_are_unauthenticated(event: dict[str, Any]) -> None:
    status, body = run(event)
    assert (status, body["code"]) == (401, "UNAUTHENTICATED")


def test_sub_comes_only_from_the_claims() -> None:
    event = make_event(
        {"sub": "other"},
        queryStringParameters={"sub": "other-query", "next": "t"},
        headers={"sub": "other-header"},
    )
    status, body = run(event)
    assert (status, body["sub"]) == (200, SUB)
    assert body["query"]["sub"] == "other-query"


def test_sub_in_a_schema_body_is_a_validation_error() -> None:
    status, body = run(make_event({"url": "https://youtu.be/x", "sub": "other"}), "resolve")
    assert (status, body["code"]) == (400, "VALIDATION_ERROR")


def test_request_carries_the_clock_and_the_path_parameters(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    seen: list[api.Request] = []

    def capture(request: api.Request, _settings: settings.CommonSettings) -> api.Reply:
        seen.append(request)
        return api.Reply({})

    monkeypatch.setattr(api, "utc_now", lambda: FIXED_NOW)
    api.handle(
        make_event(pathParameters={"sessionId": "abc", "n": 1}),
        capture,
        lambda: SETTINGS,
        tombstone_check=None,
    )
    assert seen[0].now == FIXED_NOW
    assert dict(seen[0].path_parameters) == {"sessionId": "abc"}
    assert seen[0].body is None


def test_clock_is_timezone_aware_utc() -> None:
    assert api.utc_now().utcoffset() == FIXED_NOW.utcoffset()


@pytest.mark.parametrize(
    ("schema", "limit"), [("resolve", 4096), ("session_start", 4096), ("finish", 512 * 1024)]
)
def test_body_over_the_limit_by_header_is_rejected(schema: str, limit: int) -> None:
    assert api.body_limit(schema) == limit
    event = make_event({"url": "x"}, headers={"content-length": str(limit + 1)})
    status, body = run(event, schema)
    assert (status, body["code"]) == (400, "VALIDATION_ERROR")


@pytest.mark.parametrize("header", ["abc", "-1", "1e3", chr(0xFF14)])
def test_unreadable_content_length_is_rejected(header: str) -> None:
    status, body = run(make_event({"url": "x"}, headers={"content-length": header}), "resolve")
    assert (status, body["code"]) == (400, "VALIDATION_ERROR")


@pytest.mark.parametrize("use_base64", [False, True])
@pytest.mark.parametrize(("schema", "limit"), [("resolve", 4096), ("finish", 512 * 1024)])
def test_body_over_the_limit_by_decoded_size_is_rejected(
    schema: str, limit: int, use_base64: bool
) -> None:
    event = make_event("a" * (limit + 1), base64_body=use_base64)
    status, body = run(event, schema)
    assert (status, body["code"]) == (400, "VALIDATION_ERROR")


def test_limit_is_inclusive_and_checked_on_the_decoded_body() -> None:
    event = {"body": "a" * 4096, "headers": {"content-length": "4096"}}
    assert api.read_body(event, 4096) == "a" * 4096
    encoded = {"body": base64.b64encode(b"a" * 4096).decode(), "isBase64Encoded": True}
    assert api.read_body(encoded, 4096) == "a" * 4096


def test_multibyte_body_is_measured_in_bytes() -> None:
    with pytest.raises(api.ApiError):
        api.read_body({"body": "é" * 2049}, 4096)


@pytest.mark.parametrize(
    "event",
    [
        {"body": 5},
        {"body": "!!!not base64!!!", "isBase64Encoded": True},
        {"body": base64.b64encode(b"\xff\xfe").decode(), "isBase64Encoded": True},
        {"body": "\ud800"},
    ],
)
def test_undecodable_bodies_are_rejected(event: dict[str, Any]) -> None:
    with pytest.raises(api.ApiError):
        api.read_body(event, 4096)


def test_absent_body_reads_as_none() -> None:
    assert api.read_body({}, 4096) is None
    assert api.read_body({"body": ""}, 4096) is None


@pytest.mark.parametrize(
    "body",
    [
        "{",
        "[]",
        '"text"',
        '{"url": "a", "url": "b"}',
        '{"url": NaN}',
        "[" * 50000,
        {"url": "x", "extra": 1},
        {},
        {"url": 5},
        {"url": ""},
        {"url": "x" * 2049},
    ],
)
def test_invalid_resolve_bodies_are_validation_errors(body: object) -> None:
    status, response = run(make_event(body), "resolve")
    assert (status, response["code"]) == (400, "VALIDATION_ERROR")


def test_missing_body_on_a_schema_route_is_a_validation_error() -> None:
    status, response = run(make_event(), "resolve")
    assert (status, response["code"]) == (400, "VALIDATION_ERROR")


def test_route_without_schema_ignores_the_body() -> None:
    status, response = run(make_event('{"sub": "other", "junk"'))
    assert (status, response["sub"]) == (200, SUB)
    assert response["body"] is None


def test_url_of_2048_characters_is_accepted() -> None:
    status, response = run(make_event({"url": "x" * 2048}), "resolve")
    assert (status, response["body"]) == (200, {"url": "x" * 2048})


@pytest.mark.parametrize(
    ("schema", "body"),
    [
        ("session_start", {"videoId": "abcdefghijk", "settings": {"accent_insensitive": True}}),
        ("session_start", {"videoId": "short", "settings": {}}),
        (
            "session_start",
            {
                "videoId": "abcdefghijk",
                "settings": {"accent_insensitive": True, "case_insensitive": 1},
            },
        ),
        (
            "session_start",
            {
                "videoId": "abcdefghijk",
                "settings": {"accent_insensitive": True, "case_insensitive": True, "x": 1},
            },
        ),
        ("voucher", {"code": ""}),
        ("voucher", {"code": "x" * 65}),
        ("voucher", {"code": "abc", "confirmSwitch": "yes"}),
        ("voucher", {"code": "abc", "extra": True}),
        ("finish", {"events": []}),
        ("finish", {**finish_body(), "extra": 1}),
        ("finish", finish_body([{"type": "pause", "t": 1}] * 5001)),
    ],
)
def test_invalid_bodies_of_the_other_routes_are_validation_errors(
    schema: str, body: dict[str, Any]
) -> None:
    status, response = run(make_event(body), schema)
    assert (status, response["code"]) == (400, "VALIDATION_ERROR")


@pytest.mark.parametrize(
    ("schema", "body"),
    [
        (
            "session_start",
            {
                "videoId": "abc_DEF-123",
                "settings": {
                    "accent_insensitive": False,
                    "case_insensitive": True,
                    "speed_pct": 75,
                },
            },
        ),
        ("voucher", {"code": "X" * 64}),
        ("voucher", {"code": "abc", "confirmSwitch": True}),
        ("finish", finish_body()),
        ("finish", finish_body([{"type": "commit", "t": 1, "word": 0, "text": "\U0001f600" * 64}])),
        ("finish", finish_body([{"type": "pause", "t": 1}] * 5000)),
        ("finish", {"events": "not an array", "clientResult": 5}),
        ("finish", {"events": {"type": "pause"}, "clientResult": None}),
        ("finish", finish_body([5, "x", None, [], {"type": "commit", "text": 7}])),
        ("finish", finish_body([{"type": "commit", "t": 1, "word": 0, "text": "x" * 500}])),
        ("finish", {"events": [], "clientResult": {"anything": [1, 2]}}),
    ],
)
def test_valid_bodies_reach_the_logic(schema: str, body: dict[str, Any]) -> None:
    status, response = run(make_event(body), schema)
    assert (status, response["body"]) == (200, body)


@pytest.mark.parametrize("body", ['{"events": [], "clientResult": NaN}', '{"events": [Infinity]}'])
def test_unreadable_finish_json_is_a_validation_error(body: str) -> None:
    status, response = run(make_event(body), "finish")
    assert (status, response["code"]) == (400, "VALIDATION_ERROR")


def test_duplicate_key_in_the_finish_body_is_a_validation_error() -> None:
    body = '{"events": [], "events": [], "clientResult": {}}'
    status, response = run(make_event(body), "finish")
    assert (status, response["code"]) == (400, "VALIDATION_ERROR")


def test_claims_are_checked_before_the_body() -> None:
    event = make_event("a" * 5000, token_use="id")
    status, response = run(event, "resolve")
    assert (status, response["code"]) == (401, "UNAUTHENTICATED")


def test_content_length_header_is_found_whatever_its_case() -> None:
    with pytest.raises(api.ApiError):
        api.read_body({"headers": {"Content-Length": "5000"}}, 4096)


def test_base64_flag_must_be_a_boolean_true() -> None:
    assert api.read_body({"body": "YWJj", "isBase64Encoded": "true"}, 4096) == "YWJj"


def test_oversized_base64_is_refused_without_decoding(monkeypatch: pytest.MonkeyPatch) -> None:
    def forbidden(*_args: object, **_kwargs: object) -> bytes:
        raise AssertionError("decoded before the size check")

    monkeypatch.setattr(base64, "b64decode", forbidden)
    with pytest.raises(api.ApiError):
        api.read_body({"body": "A" * 20000, "isBase64Encoded": True}, 4096)


@pytest.mark.parametrize("variable", ["TABLE_NAME", "USER_POOL_ID", "APP_CLIENT_ID"])
def test_empty_configuration_answers_internal_error(
    variable: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    for name, value in ENV.items():
        monkeypatch.setenv(name, value)
    monkeypatch.setenv(variable, "")
    result = api.handle(make_event(), echo, settings.common_settings, tombstone_check=None)
    assert result["statusCode"] == 500
    assert json.loads(result["body"])["code"] == "INTERNAL_ERROR"


def test_invalid_guard_mode_answers_internal_error(monkeypatch: pytest.MonkeyPatch) -> None:
    for name, value in {**ENV, "GUARD_MODE": "maybe", "MAX_PLAN_DAILY_SESSIONS": "100"}.items():
        monkeypatch.setenv(name, value)
    loader: Callable[[], settings.SessionSettings] = settings.session_settings
    result = api.handle(make_event(), lambda _r, _s: api.Reply({}), loader, tombstone_check=None)
    assert (result["statusCode"], json.loads(result["body"])["code"]) == (500, "INTERNAL_ERROR")


def test_unknown_schema_name_is_a_programming_error() -> None:
    with pytest.raises(ValueError):
        api.load_schema("nope")
