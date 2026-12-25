"""Tests of the replay engine and rejections (sections 11 to 15 of docs/scoring.md).

The judging rules and limits are covered by the golden vectors; here are the step API, the
paths a vector cannot express, the caller errors, the property of the options and the speed.
"""

import random
import time
import unicodedata

import pytest

from typeoke_core.models import (
    Line,
    LineEvent,
    PlayResult,
    PlaySettings,
    Rank,
    Rejection,
    RejectionReason,
    Timeline,
    Timing,
    play_settings_to_json,
)
from typeoke_core.scoring import advance_to, finish, rank_for, score_play, start_replay, step

SETTINGS = PlaySettings(accent_insensitive=True, case_insensitive=True, speed_pct=100)
BOTH_ON = play_settings_to_json(SETTINGS)
Json = dict[str, object]


def _timeline(*lines: tuple[int, str]) -> Timeline:
    return Timeline(tuple(Line(start, start + 5000, text, ()) for start, text in lines))


RUNNING = _timeline((10000, "Hello, bright moon"), (20000, "Sky up"), (24025, "La la la"))


def _line(t: int, index: int, text: str) -> Json:
    return {"type": "line", "t": t, "line": index, "text": text}


def _play(events: list[Json], timeline: Timeline, settings: object) -> PlayResult:
    result = score_play(timeline, settings, events)
    assert isinstance(result, PlayResult)
    return result


@pytest.mark.parametrize("events", [None, {}, "x", 3])
def test_log_that_is_not_an_array_has_no_index(events: object) -> None:
    assert score_play(RUNNING, BOTH_ON, events) == Rejection(
        RejectionReason.MALFORMED_EVENT_LOG, None
    )


def test_engine_expires_a_line_only_after_its_closing_time() -> None:
    state = start_replay(RUNNING, SETTINGS)
    advance_to(state, 23000)
    assert state.results == []
    assert step(state, LineEvent(23000, 0, "hello bright moon")) is None
    advance_to(state, 27026)
    assert [r.timing for r in state.results] == [Timing.LATE, Timing.MISS]
    result = finish(state)
    assert (result.score, result.hit_lines, result.scorable_lines) == (120, 1, 3)


def test_engine_rejects_an_event_after_the_last_line() -> None:
    events = [_line(10000, 0, "hello"), _line(10000, 0, "hello")]
    assert score_play(_timeline((10000, "Hello")), BOTH_ON, events) == Rejection(
        RejectionReason.INCONSISTENT_WORD_INDEX, 1
    )


def test_line_over_ten_thousand_code_points_is_a_caller_error() -> None:
    start_replay(_timeline((0, "a" * 10000)), SETTINGS)
    # 5001 letters with one mark each: 5001 under the song form, 10002 with accents kept.
    for text in ("a" * 10001, "a\u0301" * 5001):
        with pytest.raises(ValueError, match="10000"):
            start_replay(_timeline((0, text)), SETTINGS)


@pytest.mark.parametrize(
    ("score", "rank"),
    [
        (234, Rank.S),
        (233, Rank.A),
        (195, Rank.A),
        (194, Rank.B),
        (143, Rank.B),
        (142, Rank.C),
        (91, Rank.C),
        (90, Rank.D),
        (0, Rank.D),
    ],
)
def test_rank_thresholds_include_equality(score: int, rank: Rank) -> None:
    assert rank_for(score, 260, 8) is rank


def test_rank_is_d_without_playable_lines() -> None:
    assert rank_for(0, 0, 0) is Rank.D


_POOL = [
    "Canción",
    "sí",
    "Ñandú",
    "Hello,",
    "bright",
    "moon",
    "áéíb",
    "Straße",
    "Don" + chr(0x2019) + "t",
    chr(0x2014),
]
_RANKS = [Rank.S, Rank.A, Rank.B, Rank.C, Rank.D]


def _mutate(rng: random.Random, word: str) -> str:
    stripped = "".join(
        c for c in unicodedata.normalize("NFD", word) if unicodedata.category(c) != "Mn"
    )
    options = [word, word.lower(), stripped, stripped.lower(), word[:-1] or word, word + "x"]
    options.append(word[:1] + "x" + word[2:])
    return rng.choice(options)


def _random_play(rng: random.Random) -> tuple[Timeline, list[Json]]:
    lines = []
    events: list[Json] = []
    start = rng.randint(2000, 3000)
    for index in range(rng.randint(1, 6)):
        words = rng.choices(_POOL, k=rng.randint(1, 5))
        lines.append((start, " ".join(words)))
        t = start + rng.randint(-1500, 400)
        events.append(_line(t, index, " ".join(_mutate(rng, word) for word in words)))
        start += rng.randint(2000, 7000)
    return _timeline(*lines), events


def test_options_never_raise_any_result_above_both_on() -> None:
    rng = random.Random(20261119)
    compared = 0
    for _ in range(300):
        timeline, events = _random_play(rng)
        base = score_play(timeline, BOTH_ON, events)
        if isinstance(base, Rejection):
            continue
        compared += 1
        for accent, case in ((False, True), (True, False), (False, False)):
            settings = BOTH_ON | {"accent_insensitive": accent, "case_insensitive": case}
            other = _play(events, timeline, settings)
            assert other.max_base_score == base.max_base_score
            assert other.score <= base.score
            assert other.max_combo <= base.max_combo
            assert other.hit_lines <= base.hit_lines
            assert other.accuracy_bp <= base.accuracy_bp
            assert _RANKS.index(other.rank) >= _RANKS.index(base.rank)
            for off, on in zip(other.lines, base.lines, strict=True):
                assert off.points <= on.points and off.bonus <= on.bonus
                assert off.accuracy.num * on.accuracy.den <= on.accuracy.num * off.accuracy.den
    assert compared > 100


def test_100_lines_of_300_typed_characters_are_scored_in_under_two_seconds() -> None:
    text = "canci\u00f3n bright moon " * 15  # 300 code points per line, accents off: two pairs
    timeline = _timeline(*((10000 * (i + 1), text) for i in range(100)))
    typed = ("cancion brigth moon " * 15)[:300]
    events = [_line(10000 * (i + 1), i, typed) for i in range(100)]
    settings = BOTH_ON | {"accent_insensitive": False, "case_insensitive": False}
    started = time.perf_counter()
    result = _play(events, timeline, settings)
    elapsed = time.perf_counter() - started
    print(f"\n100 lines of 300 characters: {elapsed:.3f} s")
    assert result.hit_lines == 100
    assert elapsed < 2.0
