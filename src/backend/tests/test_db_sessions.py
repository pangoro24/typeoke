"""Session, play and history storage (criteria 6.1-6.8, 8.1, 8.5-8.11, 9.1, 9.3)."""

import gzip
import json
import random
from datetime import UTC, datetime, timedelta
from typing import Any

import pytest
from botocore.exceptions import BotoCoreError, ClientError

from tests import budget_clock
from tests.test_api import SUB
from tests.test_db_plans import OTHER, reasons
from tests.test_db_songs import DENIED, TIMEOUT, Failing, make_song, raw_item
from typeoke_core import call_budget, db, sessions, settings
from typeoke_core.models import PlaySettings, timeline_to_json

NOW = datetime(2026, 12, 6, 12, 0, tzinfo=UTC)
SETTINGS = PlaySettings(accent_insensitive=True, case_insensitive=False, speed_pct=75)
DURATION = 210
STARTED = db.StartOutcome.STARTED
DAILY_LIMIT = db.StartOutcome.DAILY_LIMIT
USER = f"USER#{SUB}"


def deadline_of(started_at: datetime) -> datetime:
    return sessions.session_deadline(started_at, DURATION, settings.limits())


def begin(
    session_id: str,
    started_at: datetime = NOW,
    allowance: int = 3,
    sub: str = SUB,
    budget_deadline: float | None = None,
) -> db.StartOutcome:
    return db.start_session(
        sub,
        session_id,
        db.CachedSong(make_song().summary, make_song().timeline),
        SETTINGS,
        started_at,
        deadline_of(started_at),
        allowance,
        budget_deadline=call_budget.now() + 60.0 if budget_deadline is None else budget_deadline,
    )


def summary(score: int = 700, at: datetime = NOW) -> sessions.ResultSummary:
    return sessions.ResultSummary(
        score=score,
        rank="A",
        accuracy_bp=9100,
        hit_rate_bp=8800,
        max_combo=12,
        settings=SETTINGS,
        seeked=True,
        title="Fake Title",
        artist="Fake Artist",
        date=at,
    )


def play_item(session_id: str, started_at: datetime = NOW, sub: str = SUB) -> dict[str, Any]:
    sort_key = sessions.play_sort_key(started_at, session_id)
    return raw_item(settings.table_name(), f"USER#{sub}", sort_key)


def status_of(session_id: str, started_at: datetime = NOW) -> str:
    return str(play_item(session_id, started_at)["status"]["S"])


def plays_counted(table: str, sub: str = SUB) -> int:
    item = raw_item(table, f"USER#{sub}", "DAY#2026-12-06")
    return int(item["plays"]["N"]) if item else 0


def finish(
    session_id: str,
    result: sessions.ResultSummary | sessions.PlayRejection,
    started_at: datetime = NOW,
) -> db.FinishOutcome:
    return db.finish_session(
        SUB, session_id, sessions.play_sort_key(started_at, session_id), result
    )


def test_a_start_writes_the_counter_pointer_session_and_play(table_name: str) -> None:
    assert begin("s-1") is STARTED
    day = raw_item(table_name, USER, "DAY#2026-12-06")
    assert day["plays"] == {"N": "1"}
    deadline = int(deadline_of(NOW).timestamp())
    sort_key = sessions.play_sort_key(NOW, "s-1")
    current = raw_item(table_name, USER, "CURRENT")
    assert current["sessionId"] == {"S": "s-1"} and current["playSortKey"] == {"S": sort_key}
    play = raw_item(table_name, USER, sort_key)
    assert play["status"] == {"S": "started"}
    assert play["deadline"] == {"N": str(deadline)}
    assert (play["title"]["S"], play["artist"]["S"]) == ("Fake Title", "Fake Artist")
    assert "expiresAt" not in play
    stored = db.get_session(SUB, "s-1")
    assert stored is not None
    assert stored["deadline"] == deadline
    assert stored["expiresAt"] == deadline + settings.limits().session_cleanup_seconds
    assert stored["finished"] is False and stored["playSortKey"] == sort_key
    assert stored["settings"] == SETTINGS and stored["startedAt"] == int(NOW.timestamp())
    assert timeline_to_json(stored["timeline"]) == timeline_to_json(make_song().timeline)  # type: ignore[arg-type]
    assert sessions.finish_state(stored, NOW) is sessions.FinishState.OPEN


def test_a_session_stored_without_a_speed_is_read_as_1x(table_name: str, moto_client: Any) -> None:
    begin("s-1")
    moto_client.update_item(
        TableName=table_name,
        Key=db.session_key(SUB, "s-1").as_item(),
        UpdateExpression="REMOVE settings.speed_pct",
    )
    stored = db.get_session(SUB, "s-1")
    assert stored is not None and stored["settings"] == PlaySettings(True, False, 100)


def test_an_unknown_session_is_none(table_name: str) -> None:
    assert db.get_session(SUB, "nothing") is None
    assert db.get_session(OTHER, "nothing") is None


def test_a_session_of_another_player_is_not_found_by_this_one(table_name: str) -> None:
    assert begin("s-1", sub=OTHER) is STARTED
    assert db.get_session(SUB, "s-1") is None
    assert db.get_session(OTHER, "s-1") is not None


class StartingFirst:
    """A client that completes another start right before the first transaction (a rival)."""

    def __init__(self, real: Any, session_id: str, started_at: datetime) -> None:
        self.real, self.session_id, self.started_at, self.done = real, session_id, started_at, False

    def __getattr__(self, name: str) -> Any:
        return getattr(self.real, name)

    def transact_write_items(self, **request: Any) -> Any:
        if not self.done:
            self.done = True
            assert begin(self.session_id, self.started_at, allowance=2) is STARTED
        return self.real.transact_write_items(**request)


def test_two_simultaneous_starts_with_one_play_left_let_exactly_one_succeed(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    # The rival start lands between the loser's read and its transaction, so both decided
    # from the same state. Atomicity of the transaction is DynamoDB's guarantee (CONC-01); moto
    # does not isolate concurrent transactions (it snapshots and restores the whole table with
    # no lock), so real threads would test moto, not the code. The condition is what is proved.
    rival_at = NOW + timedelta(seconds=5)
    assert begin("s-0", allowance=2) is STARTED
    monkeypatch.setattr(db, "CLIENT", StartingFirst(db.CLIENT, "s-a", rival_at))
    assert begin("s-b", NOW + timedelta(seconds=6), allowance=2) is DAILY_LIMIT
    assert plays_counted(table_name) == 2
    assert status_of("s-a", rival_at) == "started" and status_of("s-0") == "abandoned"
    assert db.get_session(SUB, "s-b") is None
    assert play_item("s-b", NOW + timedelta(seconds=6)) == {}
    assert raw_item(table_name, USER, "CURRENT")["sessionId"] == {"S": "s-a"}


def test_a_player_at_the_ceiling_gets_the_daily_limit_and_no_play_is_counted(
    table_name: str,
) -> None:
    for number in range(3):
        assert begin(f"s-{number}", NOW + timedelta(seconds=number), allowance=3) is STARTED
    before = raw_item(table_name, USER, "CURRENT")
    assert begin("s-9", NOW + timedelta(seconds=9), allowance=3) is DAILY_LIMIT
    assert plays_counted(table_name) == 3
    assert raw_item(table_name, USER, "CURRENT") == before
    assert db.get_session(SUB, "s-9") is None
    assert play_item("s-9", NOW + timedelta(seconds=9)) == {}


def test_an_allowance_of_zero_counts_and_writes_nothing(table_name: str) -> None:
    assert begin("s-1", allowance=0) is DAILY_LIMIT
    assert raw_item(table_name, USER, "DAY#2026-12-06") == {}
    assert db.get_session(SUB, "s-1") is None


def test_the_counter_belongs_to_the_utc_day(table_name: str) -> None:
    assert begin("s-1", allowance=1) is STARTED
    assert begin("s-2", NOW + timedelta(days=1), allowance=1) is STARTED
    assert plays_counted(table_name) == 1
    assert raw_item(table_name, USER, "DAY#2026-12-07")["plays"] == {"N": "1"}


def test_a_new_start_abandons_the_unfinished_play_and_it_stays_counted(table_name: str) -> None:
    later = NOW + timedelta(minutes=2)
    assert begin("s-1") is STARTED
    assert begin("s-2", later) is STARTED
    assert status_of("s-1") == "abandoned"
    assert status_of("s-2", later) == "started"
    assert plays_counted(table_name) == 2
    assert raw_item(table_name, USER, "CURRENT")["sessionId"] == {"S": "s-2"}
    previous = db.get_session(SUB, "s-1")
    assert previous is not None
    assert sessions.finish_state(previous, later) is sessions.FinishState.FINISHED
    assert finish("s-1", summary()) is db.FinishOutcome.NOT_OPEN
    assert status_of("s-1") == "abandoned"
    assert db.get_total(SUB) == 0


def test_an_abandoned_play_still_counts_when_the_limit_is_reached(table_name: str) -> None:
    assert begin("s-1", allowance=2) is STARTED
    assert begin("s-2", NOW + timedelta(seconds=30), allowance=2) is STARTED
    assert begin("s-3", NOW + timedelta(seconds=60), allowance=2) is DAILY_LIMIT
    assert (
        status_of("s-1") == "abandoned"
        and status_of("s-2", NOW + timedelta(seconds=30)) == "started"
    )
    assert plays_counted(table_name) == 2


def test_an_expired_unfinished_play_is_not_marked_abandoned(table_name: str) -> None:
    assert begin("s-1") is STARTED
    later = deadline_of(NOW) + timedelta(seconds=1)
    assert begin("s-2", later) is STARTED
    assert status_of("s-1") == "started"
    stored = db.get_session(SUB, "s-1")
    assert stored is not None and stored["finished"] is False


def test_a_finished_play_is_left_as_it_is_by_the_next_start(table_name: str) -> None:
    later = NOW + timedelta(minutes=2)
    assert begin("s-1") is STARTED
    assert finish("s-1", summary()) is db.FinishOutcome.RECORDED
    assert begin("s-2", later) is STARTED
    assert status_of("s-1") == "accepted"
    assert plays_counted(table_name) == 2


def test_a_malformed_current_pointer_is_replaced(table_name: str, moto_client: Any) -> None:
    moto_client.put_item(
        TableName=table_name,
        Item={"PK": {"S": USER}, "SK": {"S": "CURRENT"}, "sessionId": {"N": "1"}},
    )
    assert begin("s-1") is STARTED
    assert raw_item(table_name, USER, "CURRENT")["sessionId"] == {"S": "s-1"}


class Interfering:
    """A client that replaces ``CURRENT`` right before each of the first transactions."""

    def __init__(self, real: Any, times: int) -> None:
        self.real, self.times = real, times

    def __getattr__(self, name: str) -> Any:
        return getattr(self.real, name)

    def transact_write_items(self, **request: Any) -> Any:
        if self.times > 0:
            self.times -= 1
            self.real.put_item(
                TableName=settings.table_name(),
                Item={
                    "PK": {"S": USER},
                    "SK": {"S": "CURRENT"},
                    "sessionId": {"S": f"x-{self.times}"},
                },
            )
        return self.real.transact_write_items(**request)


def test_a_start_that_loses_a_race_on_the_pointer_reads_again(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(db, "CLIENT", Interfering(db.CLIENT, 1))
    assert begin("s-1") is STARTED
    assert plays_counted(table_name) == 1


def test_a_start_that_keeps_losing_the_race_gives_up_without_counting(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(db, "CLIENT", Interfering(db.CLIENT, db.START_ATTEMPTS))
    with pytest.raises(db.StorageError):
        begin("s-1")
    assert plays_counted(table_name) == 0
    assert play_item("s-1") == {}


def test_a_start_with_no_budget_starts_no_call_and_writes_nothing(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(db, "CLIENT", Failing(DENIED))
    with pytest.raises(call_budget.BudgetExhausted):
        begin("s-1", budget_deadline=call_budget.now() + call_budget.CALL_WORST_CASE_SECONDS - 1)
    assert plays_counted(table_name) == 0


def test_a_start_stops_before_reading_the_previous_play_when_the_budget_is_gone(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    assert begin("s-1") is STARTED
    clock = budget_clock.install(1, monkeypatch)
    with pytest.raises(call_budget.BudgetExhausted) as refusal:
        begin("s-2", started_at=NOW + timedelta(minutes=1))
    assert refusal.value.step == db.START_READ_STEP
    assert clock.checks == 2
    assert plays_counted(table_name) == 1
    assert play_item("s-2") == {}


def test_a_start_stops_before_the_transaction_when_the_reads_used_the_budget(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    clock = [0.0]
    monkeypatch.setattr(call_budget, "now", lambda: clock[0])
    real = db._read_plain

    def slow_read(key: db.Key) -> dict[str, object] | None:
        clock[0] += call_budget.CALL_WORST_CASE_SECONDS
        return real(key)

    monkeypatch.setattr(db, "_read_plain", slow_read)
    with pytest.raises(call_budget.BudgetExhausted) as refusal:
        begin("s-1", budget_deadline=call_budget.CALL_WORST_CASE_SECONDS * 2 - 1)
    assert refusal.value.step == db.START_WRITE_STEP
    assert plays_counted(table_name) == 0
    assert play_item("s-1") == {}


def test_an_accepted_finish_stores_the_summary_and_adds_to_the_total(table_name: str) -> None:
    assert begin("s-1") is STARTED
    at = NOW + timedelta(minutes=4)
    assert finish("s-1", summary(700, at)) is db.FinishOutcome.RECORDED
    play = play_item("s-1")
    assert play["status"] == {"S": "accepted"}
    assert play["score"] == {"N": "700"} and play["rank"] == {"S": "A"}
    assert play["accuracyBp"] == {"N": "9100"} and play["hitRateBp"] == {"N": "8800"}
    assert play["maxCombo"] == {"N": "12"} and play["seeked"] == {"BOOL": True}
    assert play["date"] == {"N": str(int(at.timestamp()))}
    assert play["settings"]["M"]["accent_insensitive"] == {"BOOL": True}
    assert play["settings"]["M"]["speed_pct"] == {"N": "75"}
    assert (play["title"]["S"], play["artist"]["S"]) == ("Fake Title", "Fake Artist")
    assert "expiresAt" not in play
    stored = db.get_session(SUB, "s-1")
    assert stored is not None and stored["finished"] is True
    assert sessions.finish_state(stored, at) is sessions.FinishState.FINISHED
    assert db.get_total(SUB) == 700


def test_a_second_finish_leaves_the_stored_result_and_the_total_unchanged(
    table_name: str,
) -> None:
    assert begin("s-1") is STARTED
    assert finish("s-1", summary(700)) is db.FinishOutcome.RECORDED
    before = play_item("s-1")
    assert finish("s-1", summary(999)) is db.FinishOutcome.NOT_OPEN
    assert (
        finish("s-1", sessions.PlayRejection("MALFORMED_EVENT_LOG", 3)) is db.FinishOutcome.NOT_OPEN
    )
    assert play_item("s-1") == before
    assert db.get_total(SUB) == 700


def test_a_rejected_play_is_stored_with_its_reason_and_leaves_the_total_alone(
    table_name: str,
) -> None:
    assert begin("s-1") is STARTED
    assert begin("s-2", NOW + timedelta(minutes=1)) is STARTED
    assert finish("s-2", summary(500), NOW + timedelta(minutes=1)) is db.FinishOutcome.RECORDED
    assert finish("s-1", sessions.PlayRejection("IMPLAUSIBLE_PLAY_DURATION", None)) is (
        db.FinishOutcome.NOT_OPEN
    )
    assert begin("s-3", NOW + timedelta(minutes=2)) is STARTED
    reject = sessions.PlayRejection("NON_MONOTONIC_TIME", 4)
    assert finish("s-3", reject, NOW + timedelta(minutes=2)) is db.FinishOutcome.RECORDED
    third = play_item("s-3", NOW + timedelta(minutes=2))
    assert third["status"] == {"S": "rejected"}
    assert third["reason"] == {"S": "NON_MONOTONIC_TIME"} and third["eventIndex"] == {"N": "4"}
    assert "score" not in third
    stored = db.get_session(SUB, "s-3")
    assert stored is not None and stored["finished"] is True
    assert db.get_total(SUB) == 500


def test_a_rejection_without_an_event_index_stores_none(table_name: str) -> None:
    assert begin("s-1") is STARTED
    rejection = sessions.PlayRejection("IMPLAUSIBLE_TYPING_SPEED", None)
    assert finish("s-1", rejection) is db.FinishOutcome.RECORDED
    assert "eventIndex" not in play_item("s-1")
    assert db.get_total(SUB) == 0


def test_a_finish_of_a_play_that_does_not_exist_writes_nothing(table_name: str) -> None:
    assert finish("s-1", summary()) is db.FinishOutcome.NOT_OPEN
    assert raw_item(table_name, USER, "TOTAL") == {}
    assert db.get_total(SUB) == 0


def test_a_play_sort_key_that_is_not_one_is_refused(table_name: str) -> None:
    with pytest.raises(ValueError):
        db.finish_session(SUB, "s-1", "SESSION#s-1", summary())
    with pytest.raises(ValueError):
        db.list_plays(SUB, "SESSION#s-1")
    with pytest.raises(ValueError):
        db.list_plays("not a sub")


def test_the_event_log_is_stored_compressed_with_a_ninety_day_expiry(table_name: str) -> None:
    events = [{"type": "pause", "t": 100}, {"type": "resume", "t": 200}]
    db.put_log(SUB, "s-1", events, NOW)
    db.put_log(SUB, "s-1", events, NOW)
    item = raw_item(table_name, USER, "LOG#s-1")
    assert json.loads(gzip.decompress(item["log"]["B"])) == events
    assert int(item["expiresAt"]["N"]) == int(NOW.timestamp()) + 90 * 24 * 3600


def noisy_events() -> list[dict[str, str]]:
    generator = random.Random(7)
    return [{"type": generator.randbytes(40).hex()} for _ in range(50)]


def test_an_event_log_at_the_size_bound_is_stored(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    events = noisy_events()
    size = len(gzip.compress(json.dumps(events, separators=(",", ":")).encode("utf-8"), mtime=0))
    monkeypatch.setattr(db, "MAX_LOG_BYTES", size)
    db.put_log(SUB, "s-1", events, NOW)
    assert json.loads(gzip.decompress(raw_item(table_name, USER, "LOG#s-1")["log"]["B"])) == events


def test_an_event_log_over_the_size_bound_is_refused_and_writes_nothing(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    events = noisy_events()
    size = len(gzip.compress(json.dumps(events, separators=(",", ":")).encode("utf-8"), mtime=0))
    monkeypatch.setattr(db, "MAX_LOG_BYTES", size - 1)
    with pytest.raises(ValueError, match="too large"):
        db.put_log(SUB, "s-1", events, NOW)
    assert raw_item(table_name, USER, "LOG#s-1") == {}


class Cancelling:
    """A client whose transactions are cancelled with the given reason codes."""

    def __init__(self, real: Any, *codes: str) -> None:
        self.real, self.codes = real, codes

    def __getattr__(self, name: str) -> Any:
        return getattr(self.real, name)

    def transact_write_items(self, **_: object) -> None:
        raise reasons(*self.codes)


@pytest.mark.parametrize("codes", [("None", "ValidationError"), ("ValidationError",)])
def test_a_start_cancelled_for_another_reason_is_a_storage_error(
    table_name: str, monkeypatch: pytest.MonkeyPatch, codes: tuple[str, ...]
) -> None:
    monkeypatch.setattr(db, "CLIENT", Cancelling(db.CLIENT, *codes))
    with pytest.raises(db.StorageError, match="table write failed") as caught:
        begin("s-1")
    assert "secret" not in str(caught.value)


def test_a_finish_cancelled_for_another_reason_is_a_storage_error(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(db, "CLIENT", Cancelling(db.CLIENT, "ValidationError", "None"))
    with pytest.raises(db.StorageError, match="table write failed") as caught:
        finish("s-1", summary())
    assert "secret" not in str(caught.value)


class FinishingFirst:
    """A client that finishes a play right before the first transaction (a concurrent finish)."""

    def __init__(self, real: Any, session_id: str) -> None:
        self.real, self.session_id, self.done = real, session_id, False

    def __getattr__(self, name: str) -> Any:
        return getattr(self.real, name)

    def transact_write_items(self, **request: Any) -> Any:
        if not self.done:
            self.done = True
            assert finish(self.session_id, summary()) is db.FinishOutcome.RECORDED
        return self.real.transact_write_items(**request)


def test_an_abandon_that_loses_to_a_concurrent_finish_keeps_the_finished_result(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    later = NOW + timedelta(minutes=2)
    assert begin("s-1") is STARTED
    monkeypatch.setattr(db, "CLIENT", FinishingFirst(db.CLIENT, "s-1"))
    assert begin("s-2", later) is STARTED
    assert status_of("s-1") == "accepted"
    assert db.get_total(SUB) == 700
    assert plays_counted(table_name) == 2


def test_a_session_item_that_is_not_valid_raises_a_storage_error(
    table_name: str, moto_client: Any
) -> None:
    moto_client.put_item(
        TableName=table_name,
        Item={"PK": {"S": USER}, "SK": {"S": "SESSION#bad"}, "deadline": {"S": "soon"}},
    )
    with pytest.raises(db.StorageError):
        db.get_session(SUB, "bad")


def test_an_expired_session_item_that_is_still_present_is_absent_for_the_finish(
    table_name: str,
) -> None:
    assert begin("s-1") is STARTED
    stored = db.get_session(SUB, "s-1")
    assert stored is not None
    after_cleanup = datetime.fromtimestamp(int(stored["expiresAt"]), UTC)  # type: ignore[call-overload]
    assert sessions.finish_state(stored, after_cleanup) is sessions.FinishState.NOT_FOUND
    inside = deadline_of(NOW) + timedelta(seconds=1)
    assert sessions.finish_state(stored, inside) is sessions.FinishState.EXPIRED
    assert sessions.history_status(db.list_plays(SUB).items[0], inside) == "expired"
    assert sessions.history_status(db.list_plays(SUB).items[0], NOW) == "started"


def put_play(table: str, started_at: datetime, session_id: str, sub: str = SUB) -> str:
    sort_key = sessions.play_sort_key(started_at, session_id)
    db.CLIENT.put_item(
        TableName=table,
        Item={
            "PK": {"S": f"USER#{sub}"},
            "SK": {"S": sort_key},
            "status": {"S": "accepted"},
            "deadline": {"N": "1"},
        },
    )
    return sort_key


def test_no_plays_is_an_empty_page_and_a_total_of_zero(table_name: str) -> None:
    page = db.list_plays(SUB)
    assert page.items == () and page.next_after is None
    assert db.get_total(SUB) == 0


def test_the_history_pages_by_twenty_newest_first_through_the_token(table_name: str) -> None:
    keys = [put_play(table_name, NOW + timedelta(seconds=n), f"p-{n:02d}") for n in range(45)]
    put_play(table_name, NOW + timedelta(seconds=10), "p-other", OTHER)
    db.put_log(SUB, "p-01", [], NOW)
    assert begin("live", NOW + timedelta(hours=1)) is STARTED
    keys.append(sessions.play_sort_key(NOW + timedelta(hours=1), "live"))
    expected = sorted(keys, reverse=True)
    seen: list[str] = []
    sizes: list[int] = []
    token: str | None = None
    for _ in range(5):
        after = None if token is None else sessions.decode_token(token)
        page = db.list_plays(SUB, after)
        sizes.append(len(page.items))
        seen += [str(item["SK"]) for item in page.items]
        if page.next_after is None:
            break
        token = sessions.encode_token(page.next_after)
    assert sizes == [20, 20, 6]
    assert seen == expected
    assert all(str(item["PK"]) == USER for item in db.list_plays(SUB).items)


class QuerySpy:
    """Forwards to the real client and keeps the arguments of every query."""

    def __init__(self, client: Any) -> None:
        self.client = client
        self.requests: list[dict[str, Any]] = []

    def query(self, **request: Any) -> Any:
        self.requests.append(request)
        return self.client.query(**request)


def test_the_history_reads_only_the_attributes_the_response_needs(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    sort_key = put_play(table_name, NOW, "p-1")
    db.CLIENT.update_item(
        TableName=table_name,
        Key={"PK": {"S": USER}, "SK": {"S": sort_key}},
        # ``date`` is a reserved word and a real stored attribute (an accepted play) the
        # history never reads; the others stand for any attribute outside the projection.
        UpdateExpression="SET eventIndex = :n, expiresAt = :n, #d = :n, extra = :x",
        ExpressionAttributeNames={"#d": "date"},
        ExpressionAttributeValues={":n": {"N": "7"}, ":x": {"S": "heavy" * 100}},
    )
    spy = QuerySpy(db.CLIENT)
    monkeypatch.setattr(db, "CLIENT", spy)
    page = db.list_plays(SUB)
    (request,) = spy.requests
    assert request["ConsistentRead"] is True
    names = request["ExpressionAttributeNames"]
    assert set(request["ProjectionExpression"].replace(" ", "").split(",")) == set(names)
    assert tuple(names.values()) == db.HISTORY_ATTRIBUTES
    (item,) = page.items
    assert set(item) == {"PK", "SK", "status", "deadline"}
    assert item["SK"] == sort_key


def test_a_history_of_exactly_one_page_has_no_continuation(table_name: str) -> None:
    for number in range(20):
        put_play(table_name, NOW + timedelta(seconds=number), f"p-{number:02d}")
    page = db.list_plays(SUB)
    assert len(page.items) == 20 and page.next_after is None


def test_a_token_of_a_key_that_does_not_exist_continues_after_its_position(
    table_name: str,
) -> None:
    for number in range(3):
        put_play(table_name, NOW + timedelta(seconds=number * 10), f"p-{number}")
    between = sessions.play_sort_key(NOW + timedelta(seconds=15), "zz")
    page = db.list_plays(SUB, between)
    assert [str(item["SK"]) for item in page.items] == [
        sessions.play_sort_key(NOW + timedelta(seconds=10), "p-1"),
        sessions.play_sort_key(NOW, "p-0"),
    ]


def test_a_token_never_reaches_another_players_plays(table_name: str) -> None:
    key = put_play(table_name, NOW, "p-1", OTHER)
    assert db.list_plays(SUB, key).items == ()
    assert db.list_plays(SUB).items == ()


def test_the_total_is_the_sum_of_accepted_scores(table_name: str) -> None:
    for number, score in enumerate([300, 450]):
        at = NOW + timedelta(minutes=number)
        assert begin(f"s-{number}", at) is STARTED
        assert finish(f"s-{number}", summary(score, at), at) is db.FinishOutcome.RECORDED
    assert db.get_total(SUB) == 750
    assert db.get_total(OTHER) == 0


def test_a_stored_total_that_is_not_a_whole_number_raises(
    table_name: str, moto_client: Any
) -> None:
    moto_client.put_item(
        TableName=table_name, Item={"PK": {"S": USER}, "SK": {"S": "TOTAL"}, "total": {"S": "x"}}
    )
    with pytest.raises(db.StorageError):
        db.get_total(SUB)


@pytest.mark.parametrize("error", [DENIED, TIMEOUT])
def test_storage_failures_raise_a_storage_error_without_upstream_text(
    table_name: str, monkeypatch: pytest.MonkeyPatch, error: ClientError | BotoCoreError
) -> None:
    monkeypatch.setattr(db, "CLIENT", Failing(error))
    calls: list[Any] = [
        lambda: begin("s-1"),
        lambda: db.get_session(SUB, "s-1"),
        lambda: db.put_log(SUB, "s-1", [], NOW),
        lambda: finish("s-1", summary()),
        lambda: db.list_plays(SUB),
        lambda: db.get_total(SUB),
    ]
    for call in calls:
        with pytest.raises(db.StorageError) as caught:
            call()
        assert "secret" not in str(caught.value)
