"""Tests of the session rules (requirements 8.3 to 8.12 and 9.1, assumptions A12, A13, A20)."""

import base64
import json
from datetime import UTC, datetime, timedelta, timezone
from decimal import Decimal
from pathlib import Path
from typing import Any

import pytest

from typeoke_core import sessions
from typeoke_core.config import config_from_dict
from typeoke_core.models import (
    Event,
    LineEvent,
    Pause,
    PlaySettings,
    Rank,
    Rejection,
    RejectionReason,
    Seek,
    Timeline,
    decode_json,
    result_to_json,
    timeline_from_json,
)
from typeoke_core.sessions import FinishState, PlayRejection, ScoredPlay
from typeoke_core.settings import Limits, load_limits

LIMITS: Limits = load_limits()
START = datetime(2026, 12, 8, 10, 0, 0, tzinfo=UTC)
NOW_EPOCH = int(START.timestamp())
VECTOR_DIR = Path(__file__).resolve().parents[3] / "testdata" / "scoring" / "vectors"
WORKED: dict[str, Any] = json.loads(
    (VECTOR_DIR / "worked-play-section-14-6.json").read_text(encoding="utf-8")
)
TIMELINE: Timeline = timeline_from_json(WORKED["timeline"])
SETTINGS: dict[str, bool] = WORKED["settings"]
EVENTS: list[dict[str, object]] = WORKED["events"]
SORT_KEY = "PLAY#2026-12-08T10:00:00Z#0b8c6a5e-1d2f-4a3b-9c4d-5e6f7a8b9c0d"


def _after(seconds: float) -> datetime:
    return START + timedelta(seconds=seconds)


# ------------------------------------------------------------------ deadline and TTL (A12, G1)


def test_deadline_is_start_plus_duration_plus_fifteen_minutes() -> None:
    assert sessions.session_deadline(START, 200, LIMITS) == START + timedelta(seconds=200 + 900)


def test_ttl_is_the_deadline_plus_one_day_in_epoch_seconds() -> None:
    deadline = sessions.session_deadline(START, 200, LIMITS)
    assert sessions.session_ttl(deadline, LIMITS) == int(deadline.timestamp()) + 86400


def test_naive_times_are_refused() -> None:
    naive = datetime(2026, 12, 8, 10, 0, 0)
    with pytest.raises(ValueError, match="timezone"):
        sessions.session_deadline(naive, 200, LIMITS)
    with pytest.raises(ValueError, match="timezone"):
        sessions.session_ttl(naive, LIMITS)
    with pytest.raises(ValueError, match="timezone"):
        sessions.finish_state(None, naive)
    with pytest.raises(ValueError, match="timezone"):
        sessions.history_status({"status": "started", "deadline": 1}, naive)
    with pytest.raises(ValueError, match="timezone"):
        sessions.plausibility([], naive, START, LIMITS, 100)
    with pytest.raises(ValueError, match="timezone"):
        sessions.plausibility([], START, naive, LIMITS, 100)
    with pytest.raises(ValueError, match="timezone"):
        sessions.summarize(_result(), "T", "A", naive)


def test_epoch_truncates_to_whole_seconds_and_refuses_naive_times() -> None:
    assert sessions.epoch(START + timedelta(milliseconds=999)) == NOW_EPOCH
    assert sessions.epoch(START.astimezone(timezone(timedelta(hours=-5)))) == NOW_EPOCH
    with pytest.raises(ValueError, match="timezone"):
        sessions.epoch(datetime(2026, 12, 8, 10, 0, 0))


def test_play_sort_key_is_the_form_the_token_accepts() -> None:
    session_id = "0b8c6a5e-1d2f-4a3b-9c4d-5e6f7a8b9c0d"
    key = sessions.play_sort_key(START, session_id)
    assert key == SORT_KEY
    assert sessions.decode_token(sessions.encode_token(key)) == key


def test_play_sort_key_uses_utc_whole_seconds() -> None:
    local = (START + timedelta(microseconds=123456)).astimezone(timezone(timedelta(hours=2)))
    assert sessions.play_sort_key(local, "abc") == "PLAY#2026-12-08T10:00:00Z#abc"


def test_play_sort_key_refuses_naive_times_and_bad_ids() -> None:
    with pytest.raises(ValueError, match="timezone"):
        sessions.play_sort_key(datetime(2026, 12, 8, 10, 0, 0), "abc")
    for bad in ("", "a/b", "a b", "a" * 65, "abc\n"):
        with pytest.raises(ValueError, match="session id"):
            sessions.play_sort_key(START, bad)


# ------------------------------------------------------------------ finish state (8.4 - 8.6)


def _session(deadline: object = NOW_EPOCH + 100, **changes: object) -> dict[str, object]:
    item: dict[str, object] = {
        "deadline": deadline,
        "expiresAt": NOW_EPOCH + 100 + 86400,
        "finished": False,
    }
    item.update(changes)
    return item


def test_missing_session_is_not_found() -> None:
    assert sessions.finish_state(None, START) == FinishState.NOT_FOUND
    assert FinishState.NOT_FOUND.value == "SESSION_NOT_FOUND"


def test_open_session_before_and_at_the_deadline() -> None:
    assert sessions.finish_state(_session(), START) == FinishState.OPEN
    assert sessions.finish_state(_session(), _after(100)) == FinishState.OPEN


def test_present_session_past_the_deadline_is_expired_410() -> None:
    state = sessions.finish_state(_session(), _after(101))
    assert state == FinishState.EXPIRED
    assert state.value == "SESSION_EXPIRED"


def test_session_past_its_cleanup_time_is_absent_even_when_still_stored() -> None:
    item = _session(expiresAt=NOW_EPOCH + 500)
    assert sessions.finish_state(item, _after(499)) == FinishState.EXPIRED
    assert sessions.finish_state(item, _after(500)) == FinishState.NOT_FOUND


def test_finished_session_is_refused_409() -> None:
    state = sessions.finish_state(_session(finished=True), START)
    assert state == FinishState.FINISHED
    assert state.value == "SESSION_FINISHED"


def test_finished_session_past_the_deadline_reports_expiry_first() -> None:
    assert sessions.finish_state(_session(finished=True), _after(200)) == FinishState.EXPIRED


def test_database_decimals_are_read() -> None:
    item = _session(deadline=Decimal(NOW_EPOCH + 100), expiresAt=Decimal(NOW_EPOCH + 90000))
    assert sessions.finish_state(item, START) == FinishState.OPEN


@pytest.mark.parametrize("bad", ["soon", 1.5, True, None, Decimal("1.5"), Decimal("NaN")])
def test_corrupt_stored_time_is_an_error_never_open(bad: object) -> None:
    with pytest.raises(ValueError, match="integer"):
        sessions.finish_state(_session(deadline=bad), START)


@pytest.mark.parametrize("missing", ["deadline", "expiresAt"])
def test_missing_stored_time_is_a_value_error_like_a_corrupt_one(missing: str) -> None:
    item = _session()
    del item[missing]
    with pytest.raises(ValueError, match=missing):
        sessions.finish_state(item, START)


# ------------------------------------------------------------------------- history (9.1)


def test_started_play_past_its_deadline_is_expired() -> None:
    play = {"status": "started", "deadline": NOW_EPOCH + 100}
    assert sessions.history_status(play, _after(100)) == "started"
    assert sessions.history_status(play, _after(101)) == "expired"


@pytest.mark.parametrize("status", ["accepted", "rejected", "abandoned"])
def test_settled_plays_keep_their_stored_status(status: str) -> None:
    assert sessions.history_status({"status": status, "deadline": 1}, _after(10**6)) == status


def test_corrupt_play_items_are_errors() -> None:
    with pytest.raises(ValueError, match="string"):
        sessions.history_status({"status": 3, "deadline": 1}, START)
    with pytest.raises(ValueError, match="integer"):
        sessions.history_status({"status": "started", "deadline": "x"}, START)


def test_missing_play_attributes_are_value_errors() -> None:
    with pytest.raises(ValueError, match="status"):
        sessions.history_status({"deadline": 1}, START)
    with pytest.raises(ValueError, match="deadline"):
        sessions.history_status({"status": "started"}, START)


# ------------------------------------------------------------------ plausibility (8.8, A13)


def _commits(count: int, chars: int, first_t: int, spacing: int) -> list[Event]:
    return [LineEvent(first_t + i * spacing, 0, "a" * chars) for i in range(count)]


def test_duration_at_90_percent_of_progress_minus_5_s_passes_and_89_percent_fails() -> None:
    events: list[Event] = [Pause(200_000)]
    # 90 % of 200 s minus 5 s = 175 s
    assert sessions.plausibility(events, START, _after(175), LIMITS, 100) is None
    assert sessions.plausibility(events, START, _after(174.999), LIMITS, 100) == (
        "IMPLAUSIBLE_PLAY_DURATION"
    )
    # 89 % of 200 s minus 5 s = 173 s
    assert (
        sessions.plausibility(events, START, _after(173), LIMITS, 100)
        == "IMPLAUSIBLE_PLAY_DURATION"
    )


def test_finish_before_the_start_is_implausible() -> None:
    assert sessions.plausibility([Pause(60_000)], START, _after(-1), LIMITS, 100) == (
        "IMPLAUSIBLE_PLAY_DURATION"
    )


def test_an_empty_log_is_plausible() -> None:
    assert sessions.plausibility([], START, START, LIMITS, 100) is None


def test_a_seek_jump_adds_no_progress() -> None:
    events: list[Event] = [Seek(t=300_000, from_ms=1_000), Pause(301_000)]
    # progress 2 s: the 299 s jump is excluded, so a finish after 0 s is plausible
    assert sessions.plausibility(events, START, START, LIMITS, 100) is None


def test_progress_before_a_seek_still_counts_and_a_backward_seek_adds_none() -> None:
    forward: list[Event] = [Seek(t=10_000, from_ms=200_000)]
    assert sessions.plausibility(forward, START, _after(174), LIMITS, 100) == (
        "IMPLAUSIBLE_PLAY_DURATION"
    )
    assert sessions.plausibility(forward, START, _after(175), LIMITS, 100) is None
    # back to 0 s, then 10 s forward: the progress is 200 s + 10 s
    backward = [*forward, Pause(20_000)]
    assert sessions.plausibility(backward, START, _after(183.999), LIMITS, 100) == (
        "IMPLAUSIBLE_PLAY_DURATION"
    )
    assert sessions.plausibility(backward, START, _after(184), LIMITS, 100) is None


def test_20_characters_per_second_in_a_10_second_window_passes_and_21_fails() -> None:
    # The first line of the window is not counted: 21 lines of 10 are 200 counted characters.
    twenty = _commits(21, 10, first_t=0, spacing=450)
    assert sessions.plausibility(twenty, START, _after(60), LIMITS, 100) is None
    twenty_one = _commits(22, 10, first_t=0, spacing=450)
    assert sessions.plausibility(twenty_one, START, _after(60), LIMITS, 100) == (
        "IMPLAUSIBLE_TYPING_SPEED"
    )


def test_the_window_is_half_open_and_slides() -> None:
    at_once = _commits(21, 10, first_t=1_000, spacing=0)
    assert (
        sessions.plausibility(
            [*at_once, *_commits(1, 10, 11_000, 0)], START, _after(60), LIMITS, 100
        )
        is None
    )
    assert sessions.plausibility(
        [*at_once, *_commits(1, 10, 10_999, 0)], START, _after(60), LIMITS, 100
    ) == ("IMPLAUSIBLE_TYPING_SPEED")


def test_a_slow_long_play_is_plausible() -> None:
    slow = _commits(100, 10, first_t=0, spacing=1_000)
    assert sessions.plausibility(slow, START, _after(120), LIMITS, 100) is None


def test_a_seek_jump_is_excluded_from_the_typing_window() -> None:
    before = _commits(10, 10, first_t=1_000, spacing=100)
    after = _commits(12, 10, first_t=100_000, spacing=100)
    log: list[Event] = [*before, Seek(t=100_000, from_ms=1_900), *after]
    assert sessions.plausibility(log, START, _after(60), LIMITS, 100) == "IMPLAUSIBLE_TYPING_SPEED"
    apart = [*before, Pause(2_000), Pause(60_000), *after]
    assert sessions.plausibility(apart, START, _after(200), LIMITS, 100) is None


def test_the_duration_check_comes_before_the_typing_check() -> None:
    log = _commits(30, 10, first_t=100_000, spacing=0)
    assert sessions.plausibility(log, START, START, LIMITS, 100) == "IMPLAUSIBLE_PLAY_DURATION"


@pytest.mark.parametrize("speed_pct", [100, 90, 80, 75])
def test_an_honest_play_at_12_characters_per_second_passes_at_every_speed(speed_pct: int) -> None:
    # A line of 120 characters every 10 real seconds: less song time at a lower speed.
    honest = _commits(20, 120, first_t=0, spacing=10_000 * speed_pct // 100)
    assert sessions.plausibility(honest, START, _after(300), LIMITS, speed_pct) is None
    impossible = _commits(20, 100, first_t=0, spacing=2_000 * speed_pct // 100)
    assert sessions.plausibility(impossible, START, _after(300), LIMITS, speed_pct) == (
        "IMPLAUSIBLE_TYPING_SPEED"
    )


def test_the_window_is_measured_in_real_time() -> None:
    # Two lines 8 s of song apart: 8 s of real time at 1x, over 10 s at 0.75x.
    log = [*_commits(1, 300, 0, 0), *_commits(1, 300, 8_000, 0)]
    assert sessions.plausibility(log, START, _after(60), LIMITS, 100) is not None
    assert sessions.plausibility(log, START, _after(60), LIMITS, 75) is None


# ------------------------------------------------------------------ scoring (8.3, 8.7, A20)


def _result() -> Any:
    outcome = sessions.score_play(TIMELINE, SETTINGS, EVENTS)
    assert isinstance(outcome, ScoredPlay)
    return outcome.result


def test_a_second_parse_that_disagrees_with_the_scoring_is_a_defect(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(
        sessions,
        "parse_event_log",
        lambda *_args: Rejection(RejectionReason.MALFORMED_EVENT_LOG, 0),
    )
    with pytest.raises(RuntimeError, match="re-parse"):
        sessions.score_play(TIMELINE, SETTINGS, EVENTS)


def test_score_play_scores_the_worked_play() -> None:
    outcome = sessions.score_play(TIMELINE, SETTINGS, EVENTS)
    assert isinstance(outcome, ScoredPlay)
    assert outcome.result.score == 170
    assert outcome.result.rank == Rank.B
    assert len(outcome.events) == len(EVENTS)


@pytest.mark.parametrize(
    ("events", "reason", "index"),
    [
        ("not a list", "MALFORMED_EVENT_LOG", None),
        ([{"type": "line"}], "MALFORMED_EVENT_LOG", 0),
        # The former word format.
        ([{"type": "commit", "t": 5, "word": 0, "text": "x"}], "MALFORMED_EVENT_LOG", 0),
        ([{"type": "pause", "t": 5}, {"type": "pause", "t": 4}], "NON_MONOTONIC_TIME", 1),
        ([{"type": "line", "t": 9000, "line": 1, "text": "x"}], "INCONSISTENT_WORD_INDEX", 0),
    ],
)
def test_scoring_rejections_pass_through_as_reasons(
    events: object, reason: str, index: int | None
) -> None:
    assert sessions.score_play(TIMELINE, SETTINGS, events) == PlayRejection(reason, index)


def test_malformed_settings_are_reported_unchanged() -> None:
    outcome = sessions.score_play(TIMELINE, {"accent_insensitive": True}, EVENTS)
    assert outcome == PlayRejection("MALFORMED_PLAY_SETTINGS", None)


def test_every_pass_through_reason_but_the_settings_one_is_an_api_reason() -> None:
    from typeoke_core.api import PLAY_REJECTED_REASONS

    api_reasons = {reason.value for reason in RejectionReason} - {"MALFORMED_PLAY_SETTINGS"}
    assert api_reasons | {
        sessions.REASON_IMPLAUSIBLE_DURATION,
        sessions.REASON_IMPLAUSIBLE_TYPING,
    } == set(PLAY_REJECTED_REASONS)


def test_the_stored_settings_decide_the_result_and_the_client_has_no_input() -> None:
    both_off = {**SETTINGS, "accent_insensitive": False, "case_insensitive": False}
    default = sessions.score_play(TIMELINE, SETTINGS, EVENTS)
    strict = sessions.score_play(TIMELINE, both_off, EVENTS)
    assert isinstance(default, ScoredPlay)
    assert isinstance(strict, ScoredPlay)
    assert strict.result.settings == PlaySettings(False, False, 100)
    assert strict.result.score != default.result.score
    forged = {**result_to_json(default.result), "score": 10**9, "settings": both_off}
    assert sessions.parity_mismatch(default.result, forged) is True
    assert sessions.score_play(TIMELINE, SETTINGS, EVENTS) == default


def test_scoring_rejection_comes_before_the_plausibility_checks() -> None:
    outcome = sessions.evaluate_play(
        TIMELINE,
        SETTINGS,
        [{"type": "pause", "t": 5}, {"type": "pause", "t": 4}],
        START,
        START,
        LIMITS,
    )
    assert outcome == PlayRejection("NON_MONOTONIC_TIME", 1)


def test_evaluate_play_accepts_a_plausible_play() -> None:
    outcome = sessions.evaluate_play(TIMELINE, SETTINGS, EVENTS, START, _after(40), LIMITS)
    assert isinstance(outcome, ScoredPlay)
    assert outcome.result.score == 170


def test_evaluate_play_rejects_a_play_finished_too_soon_without_an_event_index() -> None:
    outcome = sessions.evaluate_play(TIMELINE, SETTINGS, EVENTS, START, _after(1), LIMITS)
    assert outcome == PlayRejection("IMPLAUSIBLE_PLAY_DURATION", None)


def test_evaluate_play_rejects_fast_typing() -> None:
    fast = [EVENTS[0], {"type": "line", "t": 18_500, "line": 1, "text": "sky up" + "!" * 250}]
    outcome = sessions.evaluate_play(TIMELINE, SETTINGS, fast, START, _after(60), LIMITS)
    assert outcome == PlayRejection("IMPLAUSIBLE_TYPING_SPEED", None)


def _vector_paths() -> list[Path]:
    return sorted(VECTOR_DIR.glob("*.json"))


def test_there_are_83_golden_vectors() -> None:
    assert len(_vector_paths()) == 83


@pytest.mark.parametrize("path", _vector_paths(), ids=lambda path: path.stem)
def test_golden_vector_through_session_scoring(path: Path) -> None:
    doc = decode_json(path.read_text(encoding="utf-8"))
    assert isinstance(doc, dict)
    outcome = sessions.score_play(
        timeline_from_json(doc["timeline"]),
        doc["settings"],
        doc["events"],
        config_from_dict(doc["config"]),
    )
    expected = doc["expected"]
    if "rejection" in expected:
        assert isinstance(outcome, PlayRejection)
        assert outcome.reason == expected["rejection"]["reason"]
        assert outcome.event_index == expected["rejection"]["event_index"]
    else:
        assert isinstance(outcome, ScoredPlay)
        assert _canonical(sessions.full_result(outcome.result)) == _canonical(expected["result"])


def _canonical(value: object) -> str:
    return json.dumps(value, sort_keys=True)


# ------------------------------------------------------------- summary and parity (8.10, 8.12)


def test_summary_has_the_fields_of_8_10_and_no_text() -> None:
    summary = sessions.summarize(
        _result(), "Title", "Artist", START.astimezone(timezone(timedelta(hours=2)))
    )
    assert summary == sessions.ResultSummary(
        score=170,
        rank="B",
        accuracy_bp=6222,
        hit_rate_bp=6667,
        max_combo=2,
        settings=PlaySettings(True, True, 100),
        seeked=False,
        title="Title",
        artist="Artist",
        date=START,
    )
    assert summary.date.utcoffset() == timedelta(0)


def test_full_result_is_section_14_5() -> None:
    assert sessions.full_result(_result()) == WORKED["expected"]["result"]


def test_parity_matches_the_same_result() -> None:
    server = _result()
    client = json.loads(json.dumps(result_to_json(server)))
    assert sessions.parity_mismatch(server, client) is False


@pytest.mark.parametrize(
    "client",
    [None, "x", [], {}, {"score": 175}, 175, float("nan")],
)
def test_parity_mismatch_on_any_other_value(client: object) -> None:
    assert sessions.parity_mismatch(_result(), client) is True


def test_parity_distinguishes_booleans_from_numbers_and_floats_from_integers() -> None:
    server = _result()
    base = json.loads(json.dumps(result_to_json(server)))
    assert sessions.parity_mismatch(server, {**base, "seeked": 0}) is True
    assert sessions.parity_mismatch(server, {**base, "score": 170.0}) is True


def test_parity_survives_hostile_nesting_and_foreign_types() -> None:
    server = _result()
    deep: list[Any] = []
    for _ in range(5_000):
        deep = [deep]
    assert sessions.parity_mismatch(server, deep) is True
    assert sessions.parity_mismatch(server, {"score": object()}) is True


# ------------------------------------------------------------ continuation token (TM F5)


def test_token_round_trips_the_last_sort_key() -> None:
    token = sessions.encode_token(SORT_KEY)
    assert "=" not in token
    assert sessions.decode_token(token) == SORT_KEY


def test_the_token_never_carries_the_partition_key() -> None:
    assert sessions.encode_token(SORT_KEY) == base64.urlsafe_b64encode(
        SORT_KEY.encode()
    ).decode().rstrip("=")
    assert (
        sessions.decode_token(base64.urlsafe_b64encode(f"USER#abc|{SORT_KEY}".encode()).decode())
        is None
    )


def _token(text: str) -> str:
    return base64.urlsafe_b64encode(text.encode()).decode().rstrip("=")


@pytest.mark.parametrize(
    "sort_key",
    [
        "USER#abc",
        "SESSION#0b8c6a5e-1d2f-4a3b-9c4d-5e6f7a8b9c0d",
        "LOG#0b8c6a5e-1d2f-4a3b-9c4d-5e6f7a8b9c0d",
        "DELETED",
        "XPLAY#2026-12-08T10:00:00Z#abc",
        "PLAY#2026-12-08T10:00:00Z#abc/def",
        "PLAY#2026-12-08T10:00:00Z#abc def",
        "PLAY#2026-12-08T10:00:00Z#",
        "PLAY#2026-12-08#abc",
        "PLAY#2026-12-08T10:00:00Z#abc\n",
        "PLAY#2026-12-08T10:00:00Z#" + "a" * 65,
    ],
)
def test_token_of_a_foreign_prefix_or_bad_shape_is_rejected(sort_key: str) -> None:
    assert sessions.decode_token(_token(sort_key)) is None


@pytest.mark.parametrize(
    "token",
    [
        "",
        "a b",
        "abc=",
        "ab+/",
        "ab\n",
        "*" * 10,
        "a" * 161,
        "é" * 4,
        "PLAY#2026-12-08T10:00:00Z#abc",
    ],
)
def test_token_with_bad_characters_is_rejected(token: str) -> None:
    assert sessions.decode_token(token) is None


def test_token_that_does_not_decode_to_ascii_text_or_is_not_canonical_is_rejected() -> None:
    assert sessions.decode_token(base64.urlsafe_b64encode(b"\xff\xfe\xfd").decode()) is None
    assert sessions.decode_token("A") is None
    canonical = sessions.encode_token(SORT_KEY)
    flipped = canonical[:-1] + ("B" if canonical[-1] != "B" else "C")
    assert sessions.decode_token(flipped) is None


def test_encoding_a_foreign_sort_key_is_a_defect() -> None:
    with pytest.raises(ValueError, match="play sort key"):
        sessions.encode_token("USER#abc")
