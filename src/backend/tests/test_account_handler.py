"""The account handler end to end with moto: ``GET /v1/me`` and ``GET /v1/me/plays``.

One test or group per acceptance criterion 5.6, 9.1, 9.2, 9.3 and 9.4 (and 8.10 for the
fields of an entry).
"""

import io
import json
from datetime import datetime, timedelta
from typing import Any

import pytest

from services.account import handler
from tests import budget_clock
from tests.test_api import CLIENT_ID, SUB, make_event
from tests.test_db_sessions import begin
from tests.test_session_handler import PLAY_SETTINGS, T0, assert_error
from typeoke_core import api, call_budget, db, sessions, settings

FUNCTION_TIMEOUT_SECONDS = 15  # template.yaml, account function

OTHER = "99999999-8888-7777-6666-abcdefabcdef"
SUMMARY_KEYS = {"plan", "expiresAt", "plays", "resolutions", "nextResetAt"}
ENTRY_KEYS = {"startedAt", "videoId", "title", "artist", "status", "settings"}
ACCEPTED_KEYS = ENTRY_KEYS | {"score", "rank", "accuracyBp", "hitRateBp", "maxCombo", "seeked"}
VIDEO_ID = "abcdefghijk"


@pytest.fixture(autouse=True, name="env")
def env_fixture(table_name: str, moto_client: Any, monkeypatch: pytest.MonkeyPatch) -> str:
    for name, value in {
        "USER_POOL_ID": "pool-1",
        "APP_CLIENT_ID": CLIENT_ID,
        "MAX_PLAN_DAILY_SESSIONS": "100",
    }.items():
        monkeypatch.setenv(name, value)
    monkeypatch.setattr(api, "utc_now", lambda: T0)
    return table_name


def run(route: str, sub: str = SUB, **query: str) -> tuple[int, dict[str, Any]]:
    event = make_event(
        sub=sub,
        routeKey=route,
        queryStringParameters=query or None,
    )
    result = handler.lambda_handler(event, object())
    return result["statusCode"], json.loads(result["body"])


def put(moto_client: Any, key: db.Key, **attributes: dict[str, Any]) -> None:
    moto_client.put_item(TableName=settings.table_name(), Item={**key.as_item(), **attributes})


def number(value: int) -> dict[str, str]:
    return {"N": str(value)}


def text(value: str) -> dict[str, str]:
    return {"S": value}


def set_plan(moto_client: Any, plan: str, expires_at: datetime) -> None:
    put(
        moto_client,
        db.plan_key(SUB),
        plan=text(plan),
        expiresAt=number(int(expires_at.timestamp())),
    )


def put_play(
    moto_client: Any,
    started_at: datetime,
    status: str,
    deadline: datetime | None = None,
    sub: str = SUB,
    extra: dict[str, Any] | None = None,
) -> None:
    session_id = f"s-{int(started_at.timestamp())}"
    attributes: dict[str, dict[str, Any]] = {
        "status": text(status),
        "startedAt": number(int(started_at.timestamp())),
        "deadline": number(int((deadline or started_at + timedelta(hours=1)).timestamp())),
        "videoId": text(VIDEO_ID),
        "title": text("Fake Title"),
        "artist": text("Fake Artist"),
        "settings": {
            "M": {"accent_insensitive": {"BOOL": True}, "case_insensitive": {"BOOL": False}}
        },
        **(extra or {}),
    }
    put(moto_client, db.play_key(sub, started_at, session_id), **attributes)


SETTINGS_AT_075: dict[str, Any] = {
    "M": {
        "accent_insensitive": {"BOOL": True},
        "case_insensitive": {"BOOL": False},
        "speed_pct": {"N": "75"},
    }
}
ACCEPTED: dict[str, dict[str, Any]] = {
    "score": number(1234),
    "rank": text("A"),
    "accuracyBp": number(9100),
    "hitRateBp": number(8800),
    "maxCombo": number(17),
    "seeked": {"BOOL": False},
}


def test_every_stored_play_variant_reads_back_through_the_projection_into_an_entry(
    moto_client: Any,
) -> None:
    """Guard of ``db.HISTORY_ATTRIBUTES``: a field the entry needs and it lacks fails."""
    extras = {"eventIndex": number(3), "expiresAt": number(1), "date": number(2)}
    rejected = {"reason": text("MALFORMED_EVENT_LOG")}
    variants = {
        "accepted": {**ACCEPTED, **extras},
        "rejected": {**rejected, **extras},
        "abandoned": extras,
    }
    for offset, (status, attributes) in enumerate(variants.items()):
        put_play(moto_client, T0 - timedelta(minutes=offset), status, extra=attributes)
    put_play(moto_client, T0 - timedelta(minutes=5), "started", T0 - timedelta(minutes=1))
    page = db.list_plays(SUB)
    shown = [handler.entry(item, T0) for item in page.items]
    assert [entry["status"] if entry else None for entry in shown] == [
        "accepted",
        "rejected",
        "abandoned",
        "expired",
    ]
    accepted, rejected_entry, abandoned, expired = shown
    assert accepted is not None and set(accepted) == ACCEPTED_KEYS
    assert rejected_entry is not None and rejected_entry["reason"] == "MALFORMED_EVENT_LOG"
    assert abandoned is not None and set(abandoned) == ENTRY_KEYS
    assert expired is not None and set(expired) == ENTRY_KEYS


# ------------------------------------------------------------------------------ summary


def test_5_6_a_new_player_sees_the_free_plan_and_the_day_counters() -> None:
    status, body = run(handler.SUMMARY_ROUTE)
    limits = settings.limits()
    assert status == 200 and set(body) == SUMMARY_KEYS
    assert body["plan"] == "free" and body["expiresAt"] is None
    assert body["plays"] == {
        "used": 0,
        "allowance": limits.free_plays_per_day,
        "left": limits.free_plays_per_day,
    }
    assert body["resolutions"] == {
        "left": limits.resolutions_per_day,
        "limit": limits.resolutions_per_day,
    }
    assert body["nextResetAt"] == "2026-12-07T00:00:00Z"


def test_5_6_a_pro_player_sees_the_expiry_and_the_plays_and_resolutions_used(
    moto_client: Any,
) -> None:
    set_plan(moto_client, "pro", T0 + timedelta(days=5))
    assert db.count_play(SUB, T0, 50) and db.count_resolution(SUB, T0, 10)
    status, body = run(handler.SUMMARY_ROUTE)
    limits = settings.limits()
    assert status == 200
    assert body["plan"] == "pro" and body["expiresAt"] == "2026-12-11T12:00:00Z"
    assert body["plays"] == {
        "used": 1,
        "allowance": limits.pro_plays_per_day,
        "left": limits.pro_plays_per_day - 1,
    }
    assert body["resolutions"]["left"] == limits.resolutions_per_day - 1


def test_f3_a_max_player_sees_the_configured_ceiling_as_the_allowance(moto_client: Any) -> None:
    set_plan(moto_client, "max", T0 + timedelta(days=5))
    status, body = run(handler.SUMMARY_ROUTE)
    assert status == 200 and body["plan"] == "max"
    assert body["plays"] == {"used": 0, "allowance": 100, "left": 100}


def test_5_6_an_expired_paid_plan_is_shown_as_free(moto_client: Any) -> None:
    set_plan(moto_client, "pro", T0 - timedelta(seconds=1))
    status, body = run(handler.SUMMARY_ROUTE)
    assert status == 200 and body["plan"] == "free" and body["expiresAt"] is None


@pytest.mark.parametrize("failing", ["get_plan", "plays_today", "resolutions_today"])
def test_5_3_a_storage_error_while_reading_the_summary_is_plan_unavailable(
    failing: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    def broken(*args: object) -> None:
        raise db.StorageError("table read failed")

    monkeypatch.setattr(db, failing, broken)
    assert_error(run(handler.SUMMARY_ROUTE), 503, "PLAN_UNAVAILABLE")


def test_a_deleted_account_and_an_unknown_route_are_refused(moto_client: Any) -> None:
    put(moto_client, db.deleted_key(SUB), expiresAt=number(int(T0.timestamp()) + 3600))
    assert_error(run(handler.SUMMARY_ROUTE), 401, "UNAUTHENTICATED")
    assert_error(run("GET /v1/other", sub=OTHER), 500, "INTERNAL_ERROR")


# ------------------------------------------------------------------------------ history


def test_9_2_an_empty_history_has_no_entries_total_zero_and_no_token() -> None:
    status, body = run(handler.PLAYS_ROUTE)
    assert status == 200 and body == {"entries": [], "lifetimeTotal": 0}


def test_9_1_forty_five_plays_come_in_pages_of_20_20_5_newest_first(moto_client: Any) -> None:
    first = T0 - timedelta(hours=2)
    for index in range(45):
        put_play(moto_client, first + timedelta(minutes=index), "abandoned")
    sizes, starts, token = [], [], None
    for _ in range(3):
        status, body = run(handler.PLAYS_ROUTE, **({"next": token} if token else {}))
        assert status == 200
        sizes.append(len(body["entries"]))
        starts += [entry["startedAt"] for entry in body["entries"]]
        token = body.get("next")
    assert sizes == [20, 20, 5] and token is None
    assert starts == sorted(starts, reverse=True) and len(set(starts)) == 45


def test_9_1_the_statuses_and_fields_of_each_kind_of_play(moto_client: Any) -> None:
    base = T0 - timedelta(hours=3)
    put_play(moto_client, base, "accepted", extra={**ACCEPTED, "settings": SETTINGS_AT_075})
    rejection = {"reason": text("NON_MONOTONIC_TIME")}
    put_play(moto_client, base + timedelta(minutes=1), "rejected", extra=rejection)
    put_play(moto_client, base + timedelta(minutes=2), "abandoned")
    put_play(
        moto_client, base + timedelta(minutes=3), "started", deadline=T0 - timedelta(seconds=1)
    )
    _, body = run(handler.PLAYS_ROUTE)
    expired, abandoned, rejected, accepted = body["entries"]
    assert expired["status"] == "expired" and set(expired) == ENTRY_KEYS
    assert abandoned["status"] == "abandoned" and set(abandoned) == ENTRY_KEYS
    assert rejected["status"] == "rejected" and rejected["reason"] == "NON_MONOTONIC_TIME"
    assert set(rejected) == ENTRY_KEYS | {"reason"}
    assert set(accepted) == ACCEPTED_KEYS and accepted["status"] == "accepted"
    assert accepted["score"] == 1234 and accepted["seeked"] is False
    assert accepted["startedAt"] == "2026-12-06T09:00:00Z" and accepted["videoId"] == VIDEO_ID
    # The items without a stored speed were played at 1x.
    old = {"accent_insensitive": True, "case_insensitive": False, "speed_pct": 100}
    assert rejected["settings"] == old == abandoned["settings"]
    assert accepted["settings"] == {**old, "speed_pct": 75}


def test_a_play_still_open_is_left_out_of_the_page(moto_client: Any) -> None:
    put_play(moto_client, T0 - timedelta(minutes=1), "started", deadline=T0 + timedelta(hours=1))
    assert run(handler.PLAYS_ROUTE) == (200, {"entries": [], "lifetimeTotal": 0})


def test_an_open_play_among_many_is_hidden_and_the_next_page_reaches_the_rest(
    moto_client: Any,
) -> None:
    first = T0 - timedelta(hours=2)
    for index in range(21):
        put_play(moto_client, first + timedelta(minutes=index), "abandoned")
    open_at = first + timedelta(minutes=30)
    put_play(moto_client, open_at, "started", deadline=T0 + timedelta(hours=1))
    _, page_one = run(handler.PLAYS_ROUTE)
    assert len(page_one["entries"]) == 19 and "next" in page_one
    _, page_two = run(handler.PLAYS_ROUTE, next=page_one["next"])
    assert len(page_two["entries"]) == 2 and "next" not in page_two
    starts = [shown["startedAt"] for shown in page_one["entries"] + page_two["entries"]]
    assert open_at.strftime("%Y-%m-%dT%H:%M:%SZ") not in starts and len(set(starts)) == 21


def test_a_page_of_only_open_plays_has_no_entries_but_still_a_next_token(
    moto_client: Any,
) -> None:
    first = T0 - timedelta(minutes=30)
    for index in range(21):
        put_play(
            moto_client,
            first + timedelta(seconds=index),
            "started",
            deadline=T0 + timedelta(hours=1),
        )
    _, body = run(handler.PLAYS_ROUTE)
    assert body["entries"] == [] and "next" in body


@pytest.mark.parametrize("failing", ["list_plays", "get_total"])
def test_a_storage_error_while_reading_the_history_is_an_internal_error(
    failing: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    def broken(*args: object) -> None:
        raise db.StorageError("table read failed")

    monkeypatch.setattr(db, failing, broken)
    assert_error(run(handler.PLAYS_ROUTE), 500, "INTERNAL_ERROR")


def test_9_3_the_total_counts_accepted_plays_seeked_ones_included(table_name: str) -> None:
    for minute, (session_id, seeked, score) in enumerate((("s-1", False, 700), ("s-2", True, 300))):
        started = T0 + timedelta(minutes=minute)
        summary = sessions.ResultSummary(
            score, "B", 9000, 8000, 5, PLAY_SETTINGS, seeked, "Fake Title", "Fake Artist", T0
        )
        assert begin(session_id, started, allowance=5) is db.StartOutcome.STARTED
        assert (
            db.finish_session(SUB, session_id, sessions.play_sort_key(started, session_id), summary)
            is db.FinishOutcome.RECORDED
        )
    _, body = run(handler.PLAYS_ROUTE)
    assert body["lifetimeTotal"] == 1000
    assert sorted(entry["seeked"] for entry in body["entries"]) == [False, True]


def test_9_1_only_the_signed_in_players_plays_are_listed(moto_client: Any) -> None:
    put_play(moto_client, T0 - timedelta(hours=1), "abandoned", sub=OTHER)
    assert run(handler.PLAYS_ROUTE)[1]["entries"] == []


def test_9_4_no_stored_key_text_or_lyric_reaches_the_answer(moto_client: Any) -> None:
    put_play(
        moto_client,
        T0 - timedelta(hours=1),
        "accepted",
        extra={
            **ACCEPTED,
            "text": text("typed words"),
            "lyrics": text("lyric words"),
            "timeline": {"B": b"x"},
            "events": text("log"),
            "sessionId": text("s-1"),
        },
    )
    raw = handler.lambda_handler(make_event(sub=SUB, routeKey=handler.PLAYS_ROUTE), object())[
        "body"
    ]
    entry = json.loads(raw)["entries"][0]
    assert set(entry) == ACCEPTED_KEYS
    for leaked in ("PK", "SK", "typed words", "lyric words", "timeline", "sessionId"):
        assert leaked not in raw


@pytest.mark.parametrize(
    "token", ["", "not a token", "UExBWSMxMjM", "A" * 2000, "PLAY#2026-12-06T10:00:00Z#s-1"]
)
def test_9_1_a_bad_continuation_token_is_validation_error_before_storage(
    token: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    def boom(*args: object) -> None:
        raise AssertionError("storage must not be called")

    monkeypatch.setattr(db, "list_plays", boom)
    assert_error(run(handler.PLAYS_ROUTE, next=token), 400, "VALIDATION_ERROR")


def test_a_stored_play_that_is_not_valid_is_an_internal_error(moto_client: Any) -> None:
    put(
        moto_client,
        db.play_key(SUB, T0, "s-1"),
        status=text("accepted"),
        startedAt=number(1),
        deadline=number(2),
    )
    assert_error(run(handler.PLAYS_ROUTE), 500, "INTERNAL_ERROR")


@pytest.mark.parametrize(
    ("status", "extra"),
    [
        ("done", {}),
        ("rejected", {"reason": text("SOMETHING_ELSE")}),
        ("accepted", {**ACCEPTED, "rank": text("Z")}),
        ("accepted", {**ACCEPTED, "accuracyBp": number(10001)}),
        ("accepted", {**ACCEPTED, "score": number(-1)}),
        ("accepted", {**ACCEPTED, "seeked": text("no")}),
        ("accepted", {**ACCEPTED, "rank": {"L": [text("A")]}}),
        ("accepted", {**ACCEPTED, "rank": {"M": {"A": text("A")}}}),
        ("abandoned", {"videoId": text("short")}),
        ("abandoned", {"videoId": text("abcdefghi!k")}),
        ("abandoned", {"title": text("t" * 201)}),
        ("abandoned", {"artist": text("a" * 201)}),
    ],
)
def test_a_stored_value_outside_the_contract_is_an_internal_error(
    status: str, extra: dict[str, Any], moto_client: Any
) -> None:
    put_play(moto_client, T0 - timedelta(hours=1), status, extra=extra)
    assert_error(run(handler.PLAYS_ROUTE), 500, "INTERNAL_ERROR")


def test_a_stored_value_that_is_not_text_is_logged_as_not_valid(
    moto_client: Any, log_output: io.StringIO
) -> None:
    put_play(
        moto_client, T0 - timedelta(hours=1), "accepted", extra={**ACCEPTED, "rank": {"L": []}}
    )
    assert_error(run(handler.PLAYS_ROUTE), 500, "INTERNAL_ERROR")
    assert "account_play_not_valid" in log_output.getvalue()


def test_text_at_the_contract_limit_is_accepted(moto_client: Any) -> None:
    put_play(
        moto_client,
        T0 - timedelta(hours=1),
        "abandoned",
        extra={"title": text("t" * 200), "artist": text("a" * 200)},
    )
    status, body = run(handler.PLAYS_ROUTE)
    assert status == 200 and len(body["entries"]) == 1


# ------------------------------------------------------------- budget (FN-TIMEOUT-01)


def test_fn_timeout_01_the_deadline_leaves_room_for_the_worst_case_of_a_call() -> None:
    assert handler.DEADLINE_SECONDS < FUNCTION_TIMEOUT_SECONDS
    assert handler.DEADLINE_SECONDS - call_budget.CALL_WORST_CASE_SECONDS >= 3


@pytest.mark.parametrize("refuse_at", [0, 1, 2], ids=["plan", "plays_today", "resolutions_today"])
def test_fn_timeout_01_a_summary_without_budget_is_plan_unavailable(
    monkeypatch: pytest.MonkeyPatch, log_output: io.StringIO, refuse_at: int
) -> None:
    clock = budget_clock.install(refuse_at, monkeypatch)
    status, body = run(handler.SUMMARY_ROUTE)
    assert (status, body["code"]) == (503, "PLAN_UNAVAILABLE")
    assert clock.checks == refuse_at + 1
    logged = [json.loads(line) for line in log_output.getvalue().splitlines()]
    steps = [r["step"] for r in logged if r["message"] == "call_budget_exhausted"]
    assert steps == [["plan", "plays_today", "resolutions_today"][refuse_at]]


@pytest.mark.parametrize("refuse_at", [0, 1], ids=["list_plays", "get_total"])
def test_fn_timeout_01_a_history_page_without_budget_is_internal_error(
    monkeypatch: pytest.MonkeyPatch, refuse_at: int
) -> None:
    budget_clock.install(refuse_at, monkeypatch)
    status, body = run(handler.PLAYS_ROUTE)
    assert (status, body["code"]) == (500, "INTERNAL_ERROR")


def test_fn_timeout_01_a_normal_clock_makes_three_checks_for_the_summary_and_two_for_the_history(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    clock = budget_clock.install(None, monkeypatch)
    assert run(handler.SUMMARY_ROUTE)[0] == 200
    assert clock.checks == 3
    clock = budget_clock.install(None, monkeypatch)
    assert run(handler.PLAYS_ROUTE)[0] == 200
    assert clock.checks == 2
