"""TTL is cleanup only (task 5.7): an expired item that is still stored behaves as absent.

One test per item type of the table layout, each with an expired but still present item and
read through the handler that reads it. DynamoDB removes expired items late (up to days), so
a read must never rely on the removal: ``SONG#`` and ``SESSION#`` compare ``expiresAt`` with
now, the ``DELETED`` tombstone is honoured whatever its ``expiresAt``, and the plan, voucher,
day and play items use their own attributes.
"""

import json
from datetime import datetime, timedelta
from typing import Any

import pytest

from services.account import handler as account_handler
from services.session import handler as session_handler
from services.voucher import handler as voucher_handler
from tests.conftest import GOOD, World
from tests.test_account_handler import ACCEPTED, ACCEPTED_KEYS, SUMMARY_KEYS, number, put, put_play
from tests.test_api import CLIENT_ID, SUB, make_event
from tests.test_db_plans import put_voucher
from tests.test_db_songs import VIDEO_ID, make_song, raw_item
from tests.test_db_tombstone import PAST, put_tombstone
from tests.test_resolve_handler import counter
from tests.test_resolve_handler import resolve as resolve_call
from tests.test_session_handler import DEADLINE, SESSION_ID, START_BODY, assert_error, begin
from tests.test_session_handler import finish_call as finish_session_call
from tests.test_voucher_handler import CODE, HASH, KEY, PARAM
from typeoke_core import api, db, settings, ssm

LONG_AGO = timedelta(days=31)


@pytest.fixture(autouse=True, name="env")
def env_fixture(table_name: str, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch) -> datetime:
    for name, value in {
        "USER_POOL_ID": "pool-1",
        "APP_CLIENT_ID": CLIENT_ID,
        "GUARD_MODE": "enforce",
        "MAX_PLAN_DAILY_SESSIONS": "100",
        "VOUCHER_KEY_PARAM_NAME": PARAM,
    }.items():
        monkeypatch.setenv(name, value)
    monkeypatch.setattr(ssm, "get_required_secret", lambda name: KEY)
    return fixed_now


def start_call() -> tuple[int, dict[str, Any]]:
    result = session_handler.lambda_handler(
        make_event(START_BODY, routeKey=session_handler.START_ROUTE), object()
    )
    return result["statusCode"], json.loads(result["body"])


def account_call(route: str, **query: str) -> tuple[int, dict[str, Any]]:
    event = make_event(routeKey=route, queryStringParameters=query or None)
    result = account_handler.lambda_handler(event, object())
    return result["statusCode"], json.loads(result["body"])


# ------------------------------------------------------------------------------- SONG#


def test_an_expired_positive_song_is_resolved_again_and_never_served_to_a_session(
    world: World, env: datetime
) -> None:
    db.put_song(VIDEO_ID, make_song(), env - LONG_AGO)
    assert raw_item(settings.table_name(), f"SONG#{VIDEO_ID}", "SONG")

    status, body = start_call()
    assert (status, body["code"]) == (404, "SONG_NOT_RESOLVED")
    assert db.plays_today(SUB, env) == 0

    world.model_says(GOOD)
    status, body = resolve_call()
    assert status == 200
    assert body["videoId"] == VIDEO_ID
    assert len(world.youtube.calls) == 1
    assert len(world.sent) == 1
    assert counter() == 1
    assert isinstance(db.get_song(VIDEO_ID, env), db.CachedSong)


def test_an_expired_negative_song_entry_lets_the_external_calls_happen_again(
    world: World, env: datetime
) -> None:
    db.put_negative(VIDEO_ID, "NOT_A_SONG", env - timedelta(days=2))
    assert raw_item(settings.table_name(), f"SONG#{VIDEO_ID}", "SONG")

    world.model_says(GOOD)
    status, body = resolve_call()
    assert status == 200
    assert body["videoId"] == VIDEO_ID
    assert len(world.youtube.calls) == 1
    assert len(world.lrclib.calls) == 1
    assert len(world.sent) == 1


# --------------------------------------------------------------------------- SESSION#


def test_an_expired_session_is_410_while_present_and_404_once_removed(
    monkeypatch: pytest.MonkeyPatch, moto_client: Any
) -> None:
    begin()
    after = DEADLINE + timedelta(seconds=1)
    monkeypatch.setattr(api, "utc_now", lambda: after)
    assert db.get_session(SUB, SESSION_ID) is not None
    assert_error(finish_session_call(), 410, "SESSION_EXPIRED")

    # past the cleanup time the item is absent even while it is still stored
    monkeypatch.setattr(api, "utc_now", lambda: DEADLINE + timedelta(days=1, seconds=1))
    assert db.get_session(SUB, SESSION_ID) is not None
    assert_error(finish_session_call(), 404, "SESSION_NOT_FOUND")

    moto_client.delete_item(
        TableName=settings.table_name(), Key=db.session_key(SUB, SESSION_ID).as_item()
    )
    assert_error(finish_session_call(), 404, "SESSION_NOT_FOUND")


# ------------------------------------------------------------------------------ DAY#


def test_a_day_item_of_yesterday_does_not_limit_today(
    world: World, moto_client: Any, env: datetime
) -> None:
    limits = settings.limits()
    yesterday = (env - timedelta(days=1)).date()
    put(
        moto_client,
        db.day_key(SUB, yesterday),
        plays=number(limits.free_plays_per_day),
        resolutions=number(limits.resolutions_per_day),
    )
    assert raw_item(settings.table_name(), f"USER#{SUB}", f"DAY#{yesterday.isoformat()}")

    status, summary = account_call(account_handler.SUMMARY_ROUTE)
    assert status == 200 and set(summary) == SUMMARY_KEYS
    assert summary["plays"]["used"] == 0
    assert summary["plays"]["left"] == limits.free_plays_per_day
    assert summary["resolutions"]["left"] == limits.resolutions_per_day

    world.model_says(GOOD)
    assert resolve_call()[0] == 200
    assert counter() == 1
    assert start_call()[0] == 200
    assert db.plays_today(SUB, env) == 1


# ---------------------------------------------------------------------------- DELETED


@pytest.mark.parametrize(
    "call",
    [
        lambda: account_call(account_handler.SUMMARY_ROUTE),
        lambda: start_call(),
    ],
    ids=["account", "session"],
)
def test_a_tombstone_with_a_past_expiry_still_answers_401(call: Any, table_name: str) -> None:
    put_tombstone(table_name, SUB, expires_at=PAST)
    status, body = call()
    assert status == 401
    assert body == {"code": "UNAUTHENTICATED", "message": api.ERRORS["UNAUTHENTICATED"].message}


# ----------------------------------------------------------------------------- PLAN


def test_a_plan_past_its_expiry_is_treated_as_free(moto_client: Any, env: datetime) -> None:
    put(
        moto_client,
        db.plan_key(SUB),
        plan={"S": "max"},
        expiresAt=number(int((env - timedelta(days=1)).timestamp())),
    )
    assert db.get_plan(SUB) is not None
    status, body = account_call(account_handler.SUMMARY_ROUTE)
    assert status == 200
    assert body["plan"] == "free"
    assert body["expiresAt"] is None
    assert body["plays"]["allowance"] == settings.limits().free_plays_per_day


# --------------------------------------------------------------------------- VOUCHER#


def test_a_voucher_past_its_redemption_deadline_is_invalid(moto_client: Any, env: datetime) -> None:
    put_voucher(
        moto_client,
        env - timedelta(days=1),
        HASH,
    )
    assert raw_item(settings.table_name(), f"VOUCHER#{HASH}", "META")
    result = voucher_handler.lambda_handler(make_event({"code": CODE}), object())
    assert result["statusCode"] == 400
    assert json.loads(result["body"]) == {
        "code": "VOUCHER_INVALID",
        "message": api.ERRORS["VOUCHER_INVALID"].message,
    }
    assert db.get_plan(SUB) is None
    assert "usedBy" not in raw_item(settings.table_name(), f"VOUCHER#{HASH}", "META")


# ------------------------------------------------------------------------------ PLAY#


def test_a_play_item_has_no_ttl_and_an_old_play_is_still_listed(
    moto_client: Any, env: datetime
) -> None:
    started = env - timedelta(days=400)
    put_play(moto_client, started, "accepted", extra=ACCEPTED)
    sort_key = db.play_key(SUB, started, f"s-{int(started.timestamp())}").sk
    stored = raw_item(settings.table_name(), f"USER#{SUB}", sort_key)
    assert stored["status"] == {"S": "accepted"}
    assert "expiresAt" not in stored
    status, body = account_call(account_handler.PLAYS_ROUTE)
    assert status == 200
    assert len(body["entries"]) == 1
    entry = body["entries"][0]
    assert set(entry) == ACCEPTED_KEYS
    assert entry["startedAt"] == started.strftime("%Y-%m-%dT%H:%M:%SZ")
    assert entry["score"] == 1234


# -------------------------------------------------------------------------------- LOG#


def test_a_stored_event_log_is_never_returned_by_the_api(moto_client: Any, env: datetime) -> None:
    started = env - timedelta(days=1)
    session_id = f"s-{int(started.timestamp())}"
    put_play(moto_client, started, "accepted", extra=ACCEPTED)
    events = [{"type": "commit", "t": 1, "word": 0, "text": "leaked"}]
    db.put_log(SUB, session_id, events, started - timedelta(days=100))
    log = raw_item(settings.table_name(), f"USER#{SUB}", f"LOG#{session_id}")
    assert int(log["expiresAt"]["N"]) < int(env.timestamp())  # expired and present

    status, plays = account_call(account_handler.PLAYS_ROUTE)
    assert status == 200
    assert [set(entry) for entry in plays["entries"]] == [ACCEPTED_KEYS]
    status, summary = account_call(account_handler.SUMMARY_ROUTE)
    assert status == 200
    for body in (plays, summary):
        text = json.dumps(body)
        assert "leaked" not in text
        assert "LOG#" not in text
        assert "log" not in body
