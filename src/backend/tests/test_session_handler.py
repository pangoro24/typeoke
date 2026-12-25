"""The session handler end to end with moto: start and finish.

One test or group per acceptance criterion 5.3, 5.4, 6.1, 6.2, 6.8, 8.1 to 8.12, 12.1 and 12.2,
plus the carried review items (a retried finish after the deadline, corrupt stored settings,
``ValueError`` only around the log write, the largest allowed log).
"""

import gzip
import io
import json
import time
from collections.abc import Iterator
from dataclasses import replace
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest

from services.session import handler
from tests import budget_clock
from tests.test_api import CLIENT_ID, SUB, make_event
from tests.test_db_sessions import plays_counted, status_of
from tests.test_db_songs import VIDEO_ID, make_song, raw_item
from typeoke_core import api, call_budget, db, plans, sessions, settings
from typeoke_core.models import Line, PlaySettings, Timeline, timeline_from_json

T0 = datetime(2026, 12, 6, 12, 0, tzinfo=UTC)
FUNCTION_TIMEOUT_SECONDS = 25  # template.yaml, session function
DEADLINE = T0 + timedelta(seconds=210 + 900)
OTHER = "99999999-8888-7777-6666-abcdefabcdef"
USER = f"USER#{SUB}"
SESSION_ID = "0b8c6a5e-1d2f-4a3b-9c4d-5e6f7a8b9c0d"
VECTOR_PATH = (
    Path(__file__).resolve().parents[3]
    / "testdata"
    / "scoring"
    / "vectors"
    / "worked-play-section-14-6.json"
)
VECTOR = json.loads(VECTOR_PATH.read_text(encoding="utf-8"))
TIMELINE = timeline_from_json(VECTOR["timeline"])
EVENTS: list[dict[str, Any]] = VECTOR["events"]
EXPECTED: dict[str, Any] = VECTOR["expected"]["result"]
PLAY_SETTINGS = PlaySettings(accent_insensitive=True, case_insensitive=True, speed_pct=100)
SETTINGS_BODY: dict[str, object] = {
    "accent_insensitive": True,
    "case_insensitive": True,
    "speed_pct": 100,
}
START_BODY = {"videoId": VIDEO_ID, "settings": SETTINGS_BODY}


@pytest.fixture(autouse=True, name="env")
def env_fixture(table_name: str, monkeypatch: pytest.MonkeyPatch) -> str:
    for name, value in {
        "USER_POOL_ID": "pool-1",
        "APP_CLIENT_ID": CLIENT_ID,
        "GUARD_MODE": "enforce",
        "MAX_PLAN_DAILY_SESSIONS": "100",
    }.items():
        monkeypatch.setenv(name, value)
    return table_name


@pytest.fixture(name="clock")
def clock_fixture(monkeypatch: pytest.MonkeyPatch) -> Iterator[Any]:
    """``clock(moment)`` sets the time of the handlers; the default is ``T0``."""

    def set_time(moment: datetime) -> None:
        monkeypatch.setattr(api, "utc_now", lambda: moment)

    set_time(T0)
    yield set_time


def run(event: dict[str, Any]) -> tuple[int, dict[str, Any]]:
    result = handler.lambda_handler(event, object())
    return result["statusCode"], json.loads(result["body"])


def start_call(body: object = None, sub: str = SUB) -> tuple[int, dict[str, Any]]:
    payload = START_BODY if body is None else body
    return run(make_event(payload, sub=sub, routeKey=handler.START_ROUTE))


def finish_call(
    session_id: str = SESSION_ID,
    events: object = None,
    client: object = None,
    sub: str = SUB,
    body: object = None,
) -> tuple[int, dict[str, Any]]:
    payload = body or {
        "events": EVENTS if events is None else events,
        "clientResult": EXPECTED if client is None else client,
    }
    event = make_event(
        payload, sub=sub, routeKey=handler.FINISH_ROUTE, pathParameters={"sessionId": session_id}
    )
    return run(event)


def begin(
    session_id: str = SESSION_ID,
    started_at: datetime = T0,
    timeline: Timeline = TIMELINE,
    sub: str = SUB,
    allowance: int = 3,
) -> None:
    song = make_song()
    cached = db.CachedSong(song.summary, timeline)
    deadline = sessions.session_deadline(started_at, 210, settings.limits())
    outcome = db.start_session(
        sub,
        session_id,
        cached,
        PLAY_SETTINGS,
        started_at,
        deadline,
        allowance,
        budget_deadline=call_budget.now() + 60,
    )
    assert outcome is db.StartOutcome.STARTED


def set_plan(moto_client: Any, plan: str, days: int = 10) -> None:
    moto_client.put_item(
        TableName=settings.table_name(),
        Item={
            **db.plan_key(SUB).as_item(),
            "plan": {"S": plan},
            "expiresAt": {"N": str(int((T0 + timedelta(days=days)).timestamp()))},
        },
    )


def play_of(session_id: str = SESSION_ID, started_at: datetime = T0) -> dict[str, Any]:
    return raw_item(settings.table_name(), USER, sessions.play_sort_key(started_at, session_id))


def total_item() -> dict[str, Any]:
    return raw_item(settings.table_name(), USER, "TOTAL")


def log_item(session_id: str = SESSION_ID) -> dict[str, Any]:
    return raw_item(settings.table_name(), USER, f"LOG#{session_id}")


def metric_names(capsys: pytest.CaptureFixture[str]) -> list[str]:
    names: list[str] = []
    for line in capsys.readouterr().out.splitlines():
        if line.startswith("{") and "_aws" in line:
            for directive in json.loads(line)["_aws"]["CloudWatchMetrics"]:
                names.extend(metric["Name"] for metric in directive["Metrics"])
    return names


def log_records(stream: io.StringIO) -> list[dict[str, Any]]:
    return [json.loads(line) for line in stream.getvalue().splitlines() if line.startswith("{")]


def assert_error(
    outcome: tuple[int, dict[str, Any]], status: int, code: str, **extra: object
) -> None:
    assert outcome[0] == status
    spec = api.ERRORS[code]
    assert outcome[1] == {"code": code, "message": spec.message, **extra}


# ------------------------------------------------------------------------------- start


def test_8_1_a_start_counts_one_play_and_returns_the_session_and_the_timeline(
    clock: Any, capsys: pytest.CaptureFixture[str]
) -> None:
    db.put_song(VIDEO_ID, make_song(), T0)
    status, body = start_call()
    assert status == 200
    assert set(body) == {"sessionId", "timeline", "settings"}
    assert body["settings"] == START_BODY["settings"]
    assert body["timeline"]["lines"][0]["text"] == "hello bright moon"
    assert plays_counted(settings.table_name()) == 1
    stored = db.get_session(SUB, body["sessionId"])
    assert stored is not None and stored["finished"] is False
    assert stored["deadline"] == int(DEADLINE.timestamp())
    assert status_of(body["sessionId"]) == "started"
    assert metric_names(capsys) == ["PlayStarted"]


def test_8_2_a_song_that_is_not_in_the_cache_counts_no_play(clock: Any) -> None:
    assert_error(start_call(), 404, "SONG_NOT_RESOLVED")
    assert plays_counted(settings.table_name()) == 0


def test_8_2_an_expired_but_still_stored_song_is_absent(clock: Any) -> None:
    db.put_song(VIDEO_ID, make_song(), T0 - timedelta(days=31))
    assert raw_item(settings.table_name(), f"SONG#{VIDEO_ID}", "SONG")
    assert_error(start_call(), 404, "SONG_NOT_RESOLVED")
    assert plays_counted(settings.table_name()) == 0


def test_8_2_a_negative_cache_entry_is_not_a_song(clock: Any) -> None:
    db.put_negative(VIDEO_ID, "NOT_A_SONG", T0)
    assert_error(start_call(), 404, "SONG_NOT_RESOLVED")
    assert plays_counted(settings.table_name()) == 0


def test_6_2_a_free_player_gets_three_plays_a_day(clock: Any) -> None:
    db.put_song(VIDEO_ID, make_song(), T0)
    for _ in range(3):
        assert start_call()[0] == 200
    assert_error(start_call(), 429, "DAILY_LIMIT")
    assert plays_counted(settings.table_name()) == 3


def test_6_2_and_6_6_the_plan_in_force_decides_the_allowance(clock: Any, moto_client: Any) -> None:
    db.put_song(VIDEO_ID, make_song(), T0)
    set_plan(moto_client, "pro")
    for _ in range(10):
        assert start_call()[0] == 200
    assert_error(start_call(), 429, "DAILY_LIMIT")
    set_plan(moto_client, "pro", days=-1)  # expired: back to free, plays already counted stay
    assert_error(start_call(), 429, "DAILY_LIMIT")
    assert plays_counted(settings.table_name()) == 10


def test_6_8_a_max_player_at_the_ceiling_gets_daily_limit_and_no_play_counted(
    clock: Any, moto_client: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("MAX_PLAN_DAILY_SESSIONS", "2")
    db.put_song(VIDEO_ID, make_song(), T0)
    set_plan(moto_client, "max")
    assert start_call()[0] == 200
    assert start_call()[0] == 200
    assert_error(start_call(), 429, "DAILY_LIMIT")
    assert plays_counted(settings.table_name()) == 2


def test_5_3_a_plan_read_failure_denies_the_start_and_counts_nothing(
    clock: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    db.put_song(VIDEO_ID, make_song(), T0)

    def failing(sub: str) -> dict[str, object] | None:
        raise db.StorageError("table read failed")

    monkeypatch.setattr(db, "get_plan", failing)
    assert_error(start_call(), 503, "PLAN_UNAVAILABLE")
    assert plays_counted(settings.table_name()) == 0


def test_5_4_the_session_routes_require_no_paid_plan() -> None:
    assert handler.REQUIRED_PLAN is None


def test_5_4_an_enforced_required_plan_is_plan_required(
    clock: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    db.put_song(VIDEO_ID, make_song(), T0)
    monkeypatch.setattr(handler, "REQUIRED_PLAN", plans.PRO)
    assert_error(start_call(), 403, "PLAN_REQUIRED")
    assert plays_counted(settings.table_name()) == 0


def test_5_4_log_only_allows_and_counts_the_guard_decision(
    clock: Any,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
    log_output: io.StringIO,
) -> None:
    db.put_song(VIDEO_ID, make_song(), T0)
    monkeypatch.setattr(handler, "REQUIRED_PLAN", plans.PRO)
    monkeypatch.setenv("GUARD_MODE", "log-only")
    assert start_call()[0] == 200
    assert metric_names(capsys) == ["GuardDenied", "PlayStarted"]
    assert any(record["message"] == "guard_denied" for record in log_records(log_output))


def test_8_11_a_new_start_closes_the_unfinished_play_as_abandoned(clock: Any) -> None:
    db.put_song(VIDEO_ID, make_song(), T0)
    first = start_call()[1]["sessionId"]
    clock(T0 + timedelta(seconds=30))
    assert start_call()[0] == 200
    assert status_of(first) == "abandoned"
    assert plays_counted(settings.table_name()) == 2
    assert_error(finish_call(first), 409, "SESSION_FINISHED")


@pytest.mark.parametrize(
    "body",
    [
        {"videoId": "short", "settings": START_BODY["settings"]},
        {"videoId": VIDEO_ID},
        {"videoId": VIDEO_ID, "settings": {"accent_insensitive": True}},
        *(
            {"videoId": VIDEO_ID, "settings": {**SETTINGS_BODY, "speed_pct": speed}}
            for speed in (True, 90.0, 85, "100")
        ),
        {"videoId": VIDEO_ID, "settings": {"accent_insensitive": True, "case_insensitive": True}},
        {**START_BODY, "score": 1},
    ],
)
def test_3_2_an_invalid_start_body_is_a_validation_error(clock: Any, body: object) -> None:
    assert_error(start_call(body), 400, "VALIDATION_ERROR")
    assert plays_counted(settings.table_name()) == 0


def test_a_deleted_account_cannot_start_or_finish(clock: Any, moto_client: Any) -> None:
    db.put_song(VIDEO_ID, make_song(), T0)
    moto_client.put_item(TableName=settings.table_name(), Item=db.deleted_key(SUB).as_item())
    assert_error(start_call(), 401, "UNAUTHENTICATED")
    assert_error(finish_call(), 401, "UNAUTHENTICATED")
    assert plays_counted(settings.table_name()) == 0


def test_an_unknown_route_is_an_internal_error() -> None:
    assert_error(run(make_event(START_BODY, routeKey="GET /v1/other")), 500, "INTERNAL_ERROR")


# ------------------------------------------------------------------------------ finish


def test_8_3_an_accepted_play_is_scored_stored_and_answered_in_full(
    clock: Any, capsys: pytest.CaptureFixture[str], log_output: io.StringIO
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    status, body = finish_call()
    assert status == 200 and body == EXPECTED
    play = play_of()
    assert play["status"] == {"S": "accepted"} and play["score"] == {"N": "170"}
    assert total_item()["total"] == {"N": "170"}
    assert db.get_session(SUB, SESSION_ID)["finished"] is True  # type: ignore[index]
    assert metric_names(capsys) == []  # the client result matched: no parity metric
    assert "brigth" not in log_output.getvalue()


def test_8_3_and_8_12_a_forged_client_result_changes_nothing_and_counts_a_mismatch(
    clock: Any, capsys: pytest.CaptureFixture[str], log_output: io.StringIO
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    forged = {**EXPECTED, "score": 999_999, "rank": "S"}
    status, body = finish_call(client=forged)
    assert status == 200 and body["score"] == 170 and body["rank"] == "B"
    assert play_of()["score"] == {"N": "170"}
    assert total_item()["total"] == {"N": "170"}
    assert metric_names(capsys) == ["ParityMismatch"]
    assert "999999" not in log_output.getvalue()


def test_8_12_the_client_result_is_compared_as_sent(
    clock: Any, capsys: pytest.CaptureFixture[str]
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    assert finish_call(client="not an object")[0] == 200
    assert metric_names(capsys) == ["ParityMismatch"]


def test_8_3_the_client_cannot_send_settings_score_or_duration() -> None:
    begin()
    extras: list[dict[str, object]] = [{"score": 1}, {"settings": {}}, {"duration": 1}]
    for extra in extras:
        body = {"events": EVENTS, "clientResult": EXPECTED, **extra}
        assert_error(finish_call(body=body), 400, "VALIDATION_ERROR")
    assert play_of()["status"] == {"S": "started"}


def test_8_10_the_summary_and_the_log_are_stored_without_text(clock: Any) -> None:
    begin()
    now = T0 + timedelta(seconds=40)
    clock(now)
    assert finish_call()[0] == 200
    play = play_of()
    assert {name: value for name, value in play.items() if name not in {"PK", "SK"}} == {
        "status": {"S": "accepted"},
        "score": {"N": "170"},
        "rank": {"S": "B"},
        "accuracyBp": {"N": "6222"},
        "hitRateBp": {"N": "6667"},
        "maxCombo": {"N": "2"},
        "settings": {
            "M": {
                "accent_insensitive": {"BOOL": True},
                "case_insensitive": {"BOOL": True},
                "speed_pct": {"N": "100"},
            }
        },
        "seeked": {"BOOL": False},
        "title": {"S": "Fake Title"},
        "artist": {"S": "Fake Artist"},
        "date": {"N": str(int(now.timestamp()))},
        "deadline": {"N": str(int(DEADLINE.timestamp()))},
        "startedAt": {"N": str(int(T0.timestamp()))},
        "videoId": {"S": VIDEO_ID},
    }
    stored = log_item()
    assert json.loads(gzip.decompress(stored["log"]["B"])) == EVENTS
    retention = settings.limits().event_log_retention_seconds
    assert stored["expiresAt"] == {"N": str(int(now.timestamp()) + retention)}


def test_8_4_another_players_session_and_an_unknown_one_are_not_found(clock: Any) -> None:
    begin(sub=OTHER)
    clock(T0 + timedelta(seconds=40))
    assert_error(finish_call(), 404, "SESSION_NOT_FOUND")
    assert_error(finish_call("no-such-session"), 404, "SESSION_NOT_FOUND")
    other = raw_item(settings.table_name(), f"USER#{OTHER}", sessions.play_sort_key(T0, SESSION_ID))
    assert other["status"] == {"S": "started"}
    assert log_item() == {}


@pytest.mark.parametrize("session_id", ["bad id", "a" * 65, "x/../y", "ü"])
def test_8_4_a_session_id_outside_the_pattern_is_a_validation_error(session_id: str) -> None:
    assert_error(finish_call(session_id), 400, "VALIDATION_ERROR")


def test_8_5_a_second_finish_is_refused_and_the_result_does_not_change(clock: Any) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    assert finish_call()[0] == 200
    before = play_of()
    clock(T0 + timedelta(seconds=50))
    assert_error(finish_call(events=[]), 409, "SESSION_FINISHED")
    assert play_of() == before
    assert total_item()["total"] == {"N": "170"}


def test_8_6_a_present_expired_session_is_410_and_the_play_stays_started(clock: Any) -> None:
    begin()
    clock(DEADLINE + timedelta(seconds=1))
    assert_error(finish_call(), 410, "SESSION_EXPIRED")
    assert play_of()["status"] == {"S": "started"}
    assert plays_counted(settings.table_name()) == 1
    assert total_item() == {}
    page = db.list_plays(SUB)
    assert sessions.history_status(page.items[0], DEADLINE + timedelta(seconds=1)) == "expired"


def test_8_6_a_session_removed_by_cleanup_is_404_and_the_play_stays(
    clock: Any, moto_client: Any
) -> None:
    begin()
    moto_client.delete_item(
        TableName=settings.table_name(), Key=db.session_key(SUB, SESSION_ID).as_item()
    )
    clock(DEADLINE + timedelta(seconds=1))
    assert_error(finish_call(), 404, "SESSION_NOT_FOUND")
    assert play_of()["status"] == {"S": "started"}


def test_8_6_a_session_past_its_cleanup_time_is_absent_even_when_still_stored(
    clock: Any,
) -> None:
    begin()
    clock(DEADLINE + timedelta(days=1, seconds=1))
    assert_error(finish_call(), 404, "SESSION_NOT_FOUND")


def test_8_6_finish_order_01_a_retry_of_an_accepted_play_after_the_deadline_is_410(
    clock: Any,
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    assert finish_call()[0] == 200
    stored = play_of()
    clock(DEADLINE + timedelta(seconds=1))
    assert_error(finish_call(), 410, "SESSION_EXPIRED")
    assert play_of() == stored
    assert total_item()["total"] == {"N": "170"}


@pytest.mark.parametrize(
    ("events", "reason"),
    [
        ([{"type": "pause", "t": 5}, {"type": "pause", "t": 4}], "NON_MONOTONIC_TIME"),
        ([{"type": "line", "t": 9000, "line": 1, "text": "x"}], "INCONSISTENT_WORD_INDEX"),
        ([{"type": "commit", "t": 5, "word": 0, "text": "x"}], "MALFORMED_EVENT_LOG"),
        ("not a list", "MALFORMED_EVENT_LOG"),
    ],
)
def test_8_7_a_scoring_rejection_is_stored_and_adds_nothing_to_the_total(
    clock: Any,
    capsys: pytest.CaptureFixture[str],
    log_output: io.StringIO,
    events: object,
    reason: str,
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    assert_error(finish_call(events=events), 422, "PLAY_REJECTED", reason=reason)
    play = play_of()
    assert play["status"] == {"S": "rejected"} and play["reason"] == {"S": reason}
    assert total_item() == {}
    assert metric_names(capsys) == ["PlayRejected"]
    assert not any(r["message"] == "play_rejected" for r in log_records(log_output))
    assert plays_counted(settings.table_name()) == 1


def test_8_7_and_12_2_a_play_finished_too_soon_is_rejected_with_an_audit_line(
    clock: Any, capsys: pytest.CaptureFixture[str], log_output: io.StringIO
) -> None:
    begin()
    clock(T0 + timedelta(seconds=1))
    reason = "IMPLAUSIBLE_PLAY_DURATION"
    assert_error(finish_call(), 422, "PLAY_REJECTED", reason=reason)
    assert play_of()["reason"] == {"S": reason}
    assert total_item() == {}
    assert metric_names(capsys) == ["PlayRejected"]
    audit = [r for r in log_records(log_output) if r["message"] == "play_rejected"]
    assert len(audit) == 1
    assert audit[0]["sub"] == SUB and audit[0]["outcome"] == reason and audit[0]["at"]
    assert "brigth" not in log_output.getvalue()


def test_8_8_typing_faster_than_the_configured_speed_is_rejected(
    clock: Any, log_output: io.StringIO
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    fast = [EVENTS[0], {"type": "line", "t": 18_500, "line": 1, "text": "sky up" + "!" * 250}]
    reason = "IMPLAUSIBLE_TYPING_SPEED"
    assert_error(finish_call(events=fast), 422, "PLAY_REJECTED", reason=reason)
    assert play_of()["reason"] == {"S": reason}
    assert any(r["message"] == "play_rejected" for r in log_records(log_output))
    assert "brigth" not in log_output.getvalue()


def test_8_9_a_log_of_5001_events_is_refused_before_scoring_and_before_the_log_write(
    clock: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))

    def boom(*args: object, **kwargs: object) -> None:
        raise AssertionError("must not run")

    monkeypatch.setattr(sessions, "evaluate_play", boom)
    monkeypatch.setattr(db, "put_log", boom)
    too_many = [{"type": "pause", "t": 0}] * 5001
    assert_error(finish_call(events=too_many), 400, "VALIDATION_ERROR")
    assert play_of()["status"] == {"S": "started"}


def test_8_9_the_event_count_limit_of_the_configuration_is_applied(
    clock: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    monkeypatch.setattr(settings, "limits", lambda: replace(settings.load_limits(), max_events=1))
    assert_error(finish_call(), 400, "VALIDATION_ERROR")
    assert log_item() == {}


def test_8_9_a_body_over_512_kb_is_refused() -> None:
    begin()
    body = {"events": [], "clientResult": "x" * (512 * 1024)}
    assert_error(finish_call(body=body), 400, "VALIDATION_ERROR")
    assert play_of()["status"] == {"S": "started"}


def test_8_9_a_log_that_cannot_be_stored_is_a_validation_error_and_the_play_stays_open(
    clock: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    monkeypatch.setattr(db, "MAX_LOG_BYTES", 10)
    assert_error(finish_call(), 400, "VALIDATION_ERROR")
    assert play_of()["status"] == {"S": "started"}


def test_a_storage_error_of_the_log_write_stays_a_server_error(
    clock: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))

    def failing(*args: object, **kwargs: object) -> None:
        raise db.StorageError("table write failed")

    monkeypatch.setattr(db, "put_log", failing)
    assert_error(finish_call(), 500, "INTERNAL_ERROR")
    assert play_of()["status"] == {"S": "started"}


def test_a_value_error_outside_the_log_write_is_not_a_client_error(
    clock: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))

    def defect(*args: object, **kwargs: object) -> None:
        raise ValueError("defect")

    monkeypatch.setattr(sessions, "evaluate_play", defect)
    assert_error(finish_call(), 500, "INTERNAL_ERROR")
    assert play_of()["status"] == {"S": "started"}


def test_a_corrupt_stored_settings_item_is_a_defect_never_a_422(
    clock: Any, moto_client: Any
) -> None:
    begin()
    moto_client.update_item(
        TableName=settings.table_name(),
        Key=db.session_key(SUB, SESSION_ID).as_item(),
        UpdateExpression="SET settings = :bad",
        ExpressionAttributeValues={":bad": {"M": {"accent_insensitive": {"BOOL": True}}}},
    )
    clock(T0 + timedelta(seconds=40))
    assert_error(finish_call(), 500, "INTERNAL_ERROR")
    assert play_of()["status"] == {"S": "started"}


def test_malformed_play_settings_from_the_scoring_is_a_defect_never_a_422(
    clock: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    monkeypatch.setattr(
        sessions,
        "evaluate_play",
        lambda *args: sessions.PlayRejection("MALFORMED_PLAY_SETTINGS", None),
    )
    assert_error(finish_call(), 500, "INTERNAL_ERROR")
    assert play_of()["status"] == {"S": "started"}
    assert total_item() == {}


@pytest.mark.parametrize("events", [EVENTS, [{"type": "pause", "t": 5}, {"type": "pause", "t": 4}]])
def test_a_finish_that_loses_the_race_is_session_finished(
    clock: Any, monkeypatch: pytest.MonkeyPatch, events: object
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    monkeypatch.setattr(db, "finish_session", lambda *args: db.FinishOutcome.NOT_OPEN)
    assert_error(finish_call(events=events), 409, "SESSION_FINISHED")


def test_a_finish_never_returns_lyric_text(clock: Any) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    text = json.dumps(finish_call()[1])
    assert "bright" not in text and "Hello" not in text and '"text"' not in text


def test_a_play_started_and_finished_through_the_handlers(clock: Any) -> None:
    db.put_song(VIDEO_ID, make_song(), T0)
    chosen = {**SETTINGS_BODY, "speed_pct": 75}
    session_id = start_call({"videoId": VIDEO_ID, "settings": chosen})[1]["sessionId"]
    clock(T0 + timedelta(seconds=60))
    lines = [{"type": "line", "t": 10_000, "line": 0, "text": "hello"}]
    status, body = finish_call(session_id, events=lines)
    assert status == 200 and body["settings"] == chosen
    assert play_of(session_id)["status"] == {"S": "accepted"}
    assert play_of(session_id)["settings"]["M"]["speed_pct"] == {"N": "75"}
    assert total_item()["total"] == {"N": str(body["score"])}


# ------------------------------------------------------ the largest allowed log (recorded)


def _long_timeline() -> Timeline:
    """300 seconds: 100 lines of 25 characters, 3 s apart."""
    return Timeline(tuple(Line(n * 3000, n * 3000 + 3000, "a" * 25, ()) for n in range(100)))


@pytest.mark.parametrize(
    ("label", "text", "status"),
    [("5000 plausible events", "a" * 25, 200), ("largest text, fast typing", "a" * 300, 422)],
)
def test_finishing_a_300_second_play_with_the_largest_log_is_measured(
    clock: Any,
    record_property: Any,
    capsys: pytest.CaptureFixture[str],
    label: str,
    text: str,
    status: int,
) -> None:
    """Records the wall time of one finish (not a gate; the function budget is 1024 MB, 10 s)."""
    begin(timeline=_long_timeline())
    clock(T0 + timedelta(seconds=300))
    events: list[dict[str, object]] = []
    for number in range(100):
        events.append({"type": "line", "t": number * 3000, "line": number, "text": text})
        events += [{"type": "pause", "t": number * 3000}] * 49
    size = len(json.dumps({"events": events, "clientResult": {}}))
    assert size < settings.limits().max_finish_body_bytes
    started = time.perf_counter()
    outcome = finish_call(events=events, client={})
    seconds = time.perf_counter() - started
    assert outcome[0] == status
    record_property("finish_seconds", f"{seconds:.3f}")
    record_property("body_bytes", size)
    with capsys.disabled():
        print(f"\nFINISH-MEASURE {label}: {seconds:.3f} s, body {size} bytes")
    assert log_item()


# ------------------------------------------------------------- budget (FN-TIMEOUT-01)


def test_fn_timeout_01_the_deadline_leaves_room_for_the_worst_case_of_a_call() -> None:
    assert handler.DEADLINE_SECONDS < FUNCTION_TIMEOUT_SECONDS
    assert handler.DEADLINE_SECONDS - call_budget.CALL_WORST_CASE_SECONDS >= 12


@pytest.mark.parametrize("refuse_at", [0, 1, 2, 3], ids=["plan", "song", "pointer", "transaction"])
def test_fn_timeout_01_a_start_without_budget_is_plan_unavailable_and_counts_nothing(
    clock: Any,
    monkeypatch: pytest.MonkeyPatch,
    log_output: io.StringIO,
    refuse_at: int,
) -> None:
    db.put_song(VIDEO_ID, make_song(), T0)
    budget_clock.install(refuse_at, monkeypatch)
    assert_error(start_call(), 503, "PLAN_UNAVAILABLE")
    assert plays_counted(settings.table_name()) == 0
    assert db.get_session(SUB, SESSION_ID) is None
    refusals = [r for r in log_records(log_output) if r["message"] == "call_budget_exhausted"]
    assert [r["step"] for r in refusals] == [
        ["plan", "song", db.START_READ_STEP, db.START_WRITE_STEP][refuse_at]
    ]


def test_fn_timeout_01_a_start_makes_four_checks_and_a_normal_clock_succeeds(
    clock: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    db.put_song(VIDEO_ID, make_song(), T0)
    fake = budget_clock.install(None, monkeypatch)
    assert start_call()[0] == 200
    assert fake.checks == 4


@pytest.mark.parametrize("refuse_at", [0, 1, 2], ids=["get_session", "store_log", "finish_session"])
def test_fn_timeout_01_a_finish_without_budget_is_internal_error_and_the_play_stays_open(
    clock: Any, monkeypatch: pytest.MonkeyPatch, refuse_at: int
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    budget_clock.install(refuse_at, monkeypatch)
    assert_error(finish_call(), 500, "INTERNAL_ERROR")
    assert play_of()["status"] == {"S": "started"}
    assert total_item() == {}
    monkeypatch.setattr(call_budget, "now", time.monotonic)
    assert finish_call()[0] == 200
    assert play_of()["status"] == {"S": "accepted"}


def test_fn_timeout_01_a_rejected_play_without_budget_stays_open_for_a_retry(
    clock: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    begin()
    clock(T0 + timedelta(seconds=40))
    budget_clock.install(2, monkeypatch)
    assert_error(finish_call(events="not a list"), 500, "INTERNAL_ERROR")
    assert play_of()["status"] == {"S": "started"}
    assert plays_counted(settings.table_name()) == 1
