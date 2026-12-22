"""Logs never carry bearer tokens, voucher codes or exception text (SDR 3.7)."""

import io
import json
import re
from collections.abc import Callable
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any

import boto3
import pytest

from services.account import handler as account_handler
from services.delete import handler as delete_handler
from services.resolve import handler as resolve_handler
from services.session import handler as session_handler
from services.voucher import handler as voucher_handler
from tests.conftest import GOOD, World
from tests.test_account_handler import ACCEPTED, put_play
from tests.test_api import CLIENT_ID, make_event
from tests.test_api import SUB as PLAYER
from tests.test_db_plans import put_voucher
from tests.test_db_songs import VIDEO_ID, make_song
from tests.test_session_handler import EVENTS, EXPECTED, SESSION_ID, START_BODY, T0, begin
from typeoke_core import api, cognito_admin, db, plans, settings, ssm

BACKEND_DIR = Path(__file__).resolve().parent.parent
FAKE_TOKEN = "eyJfake.bearer.token-0000"
FAKE_VOUCHER = "ZZZZ-9999-QQQQ-8888"
SUB = "11111111-2222-3333-4444-5555aaaa5555"
SETTINGS = settings.CommonSettings("table-1", "pool-1", "client-1")
SECRET_TEXT = f"boom {FAKE_TOKEN} {FAKE_VOUCHER} arn:aws:iam::ACCOUNT-FAKE:role/x"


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
    result = api.handle(
        event({"code": FAKE_VOUCHER}),
        logic,
        lambda: SETTINGS,
        schema="voucher",
        tombstone_check=None,
    )
    logged = log_output.getvalue()
    assert logged
    assert SUB in logged
    for secret in (FAKE_TOKEN, FAKE_VOUCHER, "ACCOUNT-FAKE", "boom"):
        assert secret not in logged
        assert secret not in result["body"]


def test_schema_failure_does_not_echo_the_offending_data(log_output: io.StringIO) -> None:
    result = api.handle(
        event({"code": FAKE_VOUCHER, "sub": "other"}),
        reply_ok,
        lambda: SETTINGS,
        schema="voucher",
        tombstone_check=None,
    )
    assert result["statusCode"] == 400
    assert FAKE_VOUCHER not in log_output.getvalue()
    assert FAKE_VOUCHER not in result["body"]


def test_configuration_failure_does_not_log_values(
    log_output: io.StringIO, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("TABLE_NAME", FAKE_TOKEN)
    monkeypatch.delenv("USER_POOL_ID", raising=False)
    result = api.handle(event(), reply_ok, settings.common_settings, tombstone_check=None)
    assert result["statusCode"] == 500
    assert FAKE_TOKEN not in log_output.getvalue()


def test_sub_is_removed_between_requests(log_output: io.StringIO) -> None:
    api.handle(event(), reply_ok, lambda: SETTINGS, tombstone_check=None)
    api.handle({}, reply_ok, lambda: SETTINGS, tombstone_check=None)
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


# ----------------------------------------------- every handler (12.1): no token, code or text

TYPED_TEXT = "brigth"  # a typed word of the worked play; it is not a lyric word
LYRIC_LINE = "hello bright moon"  # a line of the cached song and of the LRCLIB answer
VOUCHER_KEY = "fake-voucher-key-0123456789"
SECRETS = (FAKE_TOKEN, FAKE_VOUCHER, TYPED_TEXT, LYRIC_LINE, "Hello, bright moon", "ACCOUNT-FAKE")


def with_token(event: dict[str, Any]) -> dict[str, Any]:
    event["headers"] = {"authorization": f"Bearer {FAKE_TOKEN}"}
    return event


def assert_clean(log_output: io.StringIO, *errors: dict[str, Any]) -> None:
    """No secret in the captured logs, nor in the body of any error answer."""
    logged = log_output.getvalue()
    assert logged  # the handler did log something, so the check below looks at real output
    for secret in SECRETS:
        assert secret not in logged
        for error in errors:
            assert secret not in error["body"]


@pytest.fixture(name="handlers_env")
def handlers_env_fixture(
    table_name: str, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch
) -> datetime:
    for name, value in {
        "USER_POOL_ID": "pool-1",
        "APP_CLIENT_ID": CLIENT_ID,
        "GUARD_MODE": "enforce",
        "MAX_PLAN_DAILY_SESSIONS": "100",
        "VOUCHER_KEY_PARAM_NAME": "/p/voucher-key",
    }.items():
        monkeypatch.setenv(name, value)
    monkeypatch.setattr(ssm, "get_required_secret", lambda name: VOUCHER_KEY)
    return fixed_now


def test_resolve_logs_no_token_voucher_text_or_lyric(
    world: World, handlers_env: datetime, log_output: io.StringIO
) -> None:
    stray = resolve_handler.lambda_handler(
        with_token(make_event({"url": f"https://youtu.be/{VIDEO_ID}", "code": FAKE_VOUCHER})),
        None,
    )
    assert stray["statusCode"] == 400
    world.model_says(GOOD)
    resolved = resolve_handler.lambda_handler(
        with_token(make_event({"url": f"https://youtu.be/{VIDEO_ID}"})), None
    )
    assert resolved["statusCode"] == 200
    assert len(world.lrclib.calls) == 1  # the lyric text went through the handler
    assert_clean(log_output, stray)


def test_session_start_and_finish_log_no_token_or_typed_text(
    handlers_env: datetime,
    monkeypatch: pytest.MonkeyPatch,
    log_output: io.StringIO,
) -> None:
    monkeypatch.setattr(api, "utc_now", lambda: T0)
    db.put_song(VIDEO_ID, make_song(), T0)
    started = session_handler.lambda_handler(
        with_token(make_event(START_BODY, routeKey=session_handler.START_ROUTE)), object()
    )
    assert started["statusCode"] == 200
    session_id = json.loads(started["body"])["sessionId"]
    monkeypatch.setattr(api, "utc_now", lambda: T0 + timedelta(seconds=40))
    finished = session_handler.lambda_handler(
        with_token(
            make_event(
                {"events": EVENTS, "clientResult": EXPECTED},
                routeKey=session_handler.FINISH_ROUTE,
                pathParameters={"sessionId": session_id},
            )
        ),
        object(),
    )
    assert finished["statusCode"] == 200
    # a rejected play (events that are not a log) and a malformed body carrying the same text
    begin(session_id=SESSION_ID, started_at=T0 + timedelta(seconds=41))
    bad_events = [{"type": "commit", "t": 5, "word": 0, "text": TYPED_TEXT}]
    rejected = session_handler.lambda_handler(
        with_token(
            make_event(
                {"events": bad_events, "clientResult": EXPECTED},
                routeKey=session_handler.FINISH_ROUTE,
                pathParameters={"sessionId": SESSION_ID},
            )
        ),
        object(),
    )
    invalid = session_handler.lambda_handler(
        with_token(
            make_event(
                {"events": EVENTS, "clientResult": EXPECTED, "extra": LYRIC_LINE},
                routeKey=session_handler.FINISH_ROUTE,
                pathParameters={"sessionId": SESSION_ID},
            )
        ),
        object(),
    )
    assert invalid["statusCode"] == 400
    assert_clean(log_output, invalid, rejected)
    assert rejected["statusCode"] == 422


def test_account_summary_and_history_log_no_token_or_text(
    handlers_env: datetime, moto_client: Any, log_output: io.StringIO
) -> None:
    put_play(moto_client, T0 - timedelta(days=1), "accepted", extra=ACCEPTED)
    summary = account_handler.lambda_handler(
        with_token(make_event(routeKey=account_handler.SUMMARY_ROUTE)), object()
    )
    history = account_handler.lambda_handler(
        with_token(make_event(routeKey=account_handler.PLAYS_ROUTE)), object()
    )
    bad_token = account_handler.lambda_handler(
        with_token(
            make_event(
                routeKey=account_handler.PLAYS_ROUTE,
                queryStringParameters={"next": FAKE_VOUCHER},
            )
        ),
        object(),
    )
    bad_text = account_handler.lambda_handler(
        with_token(
            make_event(
                routeKey=account_handler.PLAYS_ROUTE,
                queryStringParameters={"next": f"{TYPED_TEXT} {LYRIC_LINE}"},
            )
        ),
        object(),
    )
    assert (summary["statusCode"], history["statusCode"], bad_token["statusCode"]) == (
        200,
        200,
        400,
    )
    assert bad_text["statusCode"] == 400
    assert_clean(log_output, bad_token, bad_text)


def test_delete_logs_no_token_or_text(
    handlers_env: datetime,
    moto_client: Any,
    monkeypatch: pytest.MonkeyPatch,
    log_output: io.StringIO,
) -> None:
    client = boto3.client("cognito-idp", region_name="us-east-2")
    pool_id = client.create_user_pool(PoolName="redaction-pool")["UserPool"]["Id"]
    try:
        client.admin_create_user(UserPoolId=pool_id, Username=PLAYER)
        monkeypatch.setenv("USER_POOL_ID", pool_id)
        put_play(moto_client, T0 - timedelta(days=1), "accepted", extra=ACCEPTED)
        result = delete_handler.lambda_handler(
            with_token(
                make_event(
                    {"note": f"{TYPED_TEXT} {LYRIC_LINE} {FAKE_VOUCHER}"},
                    routeKey=delete_handler.DELETE_ROUTE,
                )
            ),
            object(),
        )
        assert result["statusCode"] == 200
        assert_clean(log_output)
    finally:
        client.delete_user_pool(UserPoolId=pool_id)


def test_voucher_logs_no_token_or_code(
    handlers_env: datetime, moto_client: Any, log_output: io.StringIO
) -> None:
    unknown = voucher_handler.lambda_handler(
        with_token(make_event({"code": FAKE_VOUCHER})), object()
    )
    assert json.loads(unknown["body"])["code"] == "VOUCHER_INVALID"
    wrong_shape = voucher_handler.lambda_handler(
        with_token(make_event({"code": f"{TYPED_TEXT} {LYRIC_LINE}"})), object()
    )
    assert wrong_shape["statusCode"] == 400
    put_voucher(
        moto_client,
        handlers_env + timedelta(days=10),
        plans.voucher_hmac(FAKE_VOUCHER, VOUCHER_KEY.encode()),
    )
    redeemed = voucher_handler.lambda_handler(
        with_token(make_event({"code": FAKE_VOUCHER})), object()
    )
    assert redeemed["statusCode"] == 200
    assert_clean(log_output, unknown, wrong_shape)


# ------------------------------------ a dependency fails with secrets in its message (M1)

LEAKY = f"{FAKE_TOKEN} {FAKE_VOUCHER} {TYPED_TEXT} {LYRIC_LINE} arn:aws:iam::ACCOUNT-FAKE:role/x"


def raiser(error: Exception) -> Callable[..., Any]:
    def fail(*args: object, **kwargs: object) -> Any:
        raise error

    return fail


@pytest.mark.parametrize("upstream", ["youtube", "lrclib", "bedrock"])
def test_resolve_upstream_failure_logs_and_answers_no_secret(
    upstream: str, world: World, handlers_env: datetime, log_output: io.StringIO
) -> None:
    if upstream == "youtube":
        world.youtube.outcome = OSError(LEAKY)
    else:
        if upstream == "bedrock":
            world.stub.add_client_error("converse", "ThrottlingException", LEAKY)
        else:
            world.model_says(GOOD)
            world.lrclib.outcome = OSError(LEAKY)
    result = resolve_handler.lambda_handler(
        with_token(make_event({"url": f"https://youtu.be/{VIDEO_ID}"})), None
    )
    assert json.loads(result["body"])["code"] == "UPSTREAM_UNAVAILABLE"
    assert_clean(log_output, result)


def test_session_storage_failure_logs_and_answers_no_secret(
    handlers_env: datetime, monkeypatch: pytest.MonkeyPatch, log_output: io.StringIO
) -> None:
    monkeypatch.setattr(db, "get_song", raiser(db.StorageError(LEAKY)))
    monkeypatch.setattr(db, "get_session", raiser(db.StorageError(LEAKY)))
    started = session_handler.lambda_handler(
        with_token(make_event(START_BODY, routeKey=session_handler.START_ROUTE)), object()
    )
    finished = session_handler.lambda_handler(
        with_token(
            make_event(
                {"events": EVENTS, "clientResult": EXPECTED},
                routeKey=session_handler.FINISH_ROUTE,
                pathParameters={"sessionId": SESSION_ID},
            )
        ),
        object(),
    )
    for result in (started, finished):
        assert result["statusCode"] >= 500
    assert_clean(log_output, started, finished)


def test_account_storage_failure_logs_and_answers_no_secret(
    handlers_env: datetime, monkeypatch: pytest.MonkeyPatch, log_output: io.StringIO
) -> None:
    monkeypatch.setattr(db, "get_plan", raiser(db.StorageError(LEAKY)))
    monkeypatch.setattr(db, "list_plays", raiser(db.StorageError(LEAKY)))
    summary = account_handler.lambda_handler(
        with_token(make_event(routeKey=account_handler.SUMMARY_ROUTE)), object()
    )
    history = account_handler.lambda_handler(
        with_token(make_event(routeKey=account_handler.PLAYS_ROUTE)), object()
    )
    assert json.loads(summary["body"])["code"] == "PLAN_UNAVAILABLE"
    assert history["statusCode"] >= 500
    assert_clean(log_output, summary, history)


def test_delete_identity_failure_logs_and_answers_no_secret(
    handlers_env: datetime, monkeypatch: pytest.MonkeyPatch, log_output: io.StringIO
) -> None:
    monkeypatch.setattr(
        cognito_admin, "global_sign_out", raiser(cognito_admin.IdentityError(LEAKY))
    )
    result = delete_handler.lambda_handler(
        with_token(make_event(routeKey=delete_handler.DELETE_ROUTE)), object()
    )
    assert json.loads(result["body"])["code"] == "DELETION_INCOMPLETE"
    assert_clean(log_output, result)


def test_voucher_secret_read_failure_logs_and_answers_no_secret(
    handlers_env: datetime, monkeypatch: pytest.MonkeyPatch, log_output: io.StringIO
) -> None:
    monkeypatch.setattr(ssm, "get_required_secret", raiser(ssm.SecretReadError(LEAKY)))
    result = voucher_handler.lambda_handler(
        with_token(make_event({"code": FAKE_VOUCHER})), object()
    )
    assert result["statusCode"] >= 500
    assert_clean(log_output, result)
