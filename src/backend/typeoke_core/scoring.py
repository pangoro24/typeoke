"""Text handling, line accuracy, timing, points, combo and line bonus of ``docs/scoring.md``.

Sections 3, 4 and 7 to 14. The replay of section 13 is a step function over events.

Pure functions on integers and strings: no clock, no randomness, no locale, no I/O. Unicode
properties are those of Unicode 16.0.0 (section 1.7), which the test suite asserts.
"""

import math
import unicodedata
from collections.abc import Sequence
from dataclasses import dataclass, field

from typeoke_core.config import DEFAULT_CONFIG, ScoringConfig
from typeoke_core.models import (
    Accuracy,
    Event,
    LineEvent,
    LineResult,
    PlayResult,
    PlaySettings,
    Rank,
    Rejection,
    RejectionReason,
    Seek,
    Timeline,
    Timing,
    parse_event_log,
    parse_play_settings,
)

# Section 16: longest expected line (and timeline word), counted under the longest form
# (section 1.6): accent option off, case option on.
MAX_EXPECTED_LINE_CHARS = 10000
MAX_EXPECTED_WORD_CHARS = MAX_EXPECTED_LINE_CHARS
LONGEST_FORM = PlaySettings(accent_insensitive=False, case_insensitive=True, speed_pct=100)

# Section 3.1: not the whitespace of the standard library.
_WHITESPACE_CODES = (
    *range(0x09, 0x0E),
    0x20,
    0x85,
    0xA0,
    0x1680,
    *range(0x2000, 0x200B),
    0x2028,
    0x2029,
    0x202F,
    0x205F,
    0x3000,
)
_WHITESPACE_CHARS = frozenset(chr(code) for code in _WHITESPACE_CODES)

_SONG_SETTINGS = PlaySettings(accent_insensitive=True, case_insensitive=True, speed_pct=100)


def split_words(text: str) -> list[str]:
    """Cut a line text at every run of whitespace (section 3.1); no empty word is produced."""
    words: list[str] = []
    current: list[str] = []
    for char in text:
        if char in _WHITESPACE_CHARS:
            if current:
                words.append("".join(current))
                current = []
        else:
            current.append(char)
    if current:
        words.append("".join(current))
    return words


def _is_ignorable(category: str) -> bool:
    """Step 4 of section 3.2: P*, S*, Z*, Cc and Cf are removed."""
    return category[0] in "PSZ" or category in ("Cc", "Cf")


def normalize(text: str, settings: PlaySettings) -> str:
    """Comparison normalization of section 3.2, driven by the play settings.

    Order: NFD (always), marks Mn removed (accent option), simple lowercase one code point at
    a time (case option), then P*, S*, Z*, Cc and Cf removed (always).
    """
    kept: list[str] = []
    for char in unicodedata.normalize("NFD", text):
        if settings.accent_insensitive and unicodedata.category(char) == "Mn":
            continue
        if settings.case_insensitive:
            # A single code point never meets the final-sigma context rule. After NFD the only
            # code point whose lower() has two code points (U+0130) is no longer present.
            char = char.lower()
        if not _is_ignorable(unicodedata.category(char)):
            kept.append(char)
    return "".join(kept)


def song_normalize(text: str) -> str:
    """Song normalization: both options on, whatever the play settings are (section 3.2)."""
    return normalize(text, _SONG_SETTINGS)


def is_scorable(text: str) -> bool:
    """A word, or a whole line (then: playable, section 1.9), with something to type."""
    return song_normalize(text) != ""


def levenshtein(left: str, right: str) -> int:
    """Edit distance over code points: insertion, deletion and substitution cost 1.

    Bit-parallel form (Myers 1999, Hyyro 2003): one step of big integer operations per code
    point of the shorter text, which keeps whole lines fast in pure Python.
    """
    if len(left) < len(right):
        left, right = right, left
    if not right:
        return len(left)
    positions: dict[str, int] = {}
    for index, char in enumerate(left):
        positions[char] = positions.get(char, 0) | (1 << index)
    mask = (1 << len(left)) - 1
    last = 1 << (len(left) - 1)
    plus, minus, distance = mask, 0, len(left)
    for char in right:
        equal = positions.get(char, 0)
        diagonal = (((equal & plus) + plus) ^ plus) | equal
        up = minus | (mask & ~(diagonal | plus))
        down = plus & diagonal
        if up & last:
            distance += 1
        elif down & last:
            distance -= 1
        up = (up << 1) | 1
        vertical = equal | minus
        plus = ((down << 1) | (mask & ~(vertical | up))) & mask
        minus = up & vertical & mask
    return distance


def _candidate(expected: str, typed: str, settings: PlaySettings) -> Accuracy:
    """Candidate pair ``(L - d, L)`` under one normalization, not reduced (section 4)."""
    e = normalize(expected, settings)
    t = normalize(typed, settings)
    length = max(len(e), len(t))
    return Accuracy(length - levenshtein(e, t), length)


def line_accuracy(expected: str, typed: str, settings: PlaySettings) -> Accuracy:
    """Accuracy of a typed text: the lower of the play pair and the song pair (section 4).

    The ratios are compared by cross-multiplication. The play pair is selected only when it is
    strictly lower; in every other case the song pair is returned, so equal ratios with
    different denominators report the song pair. ``expected`` must have something to type.
    """
    play = _candidate(expected, typed, settings)
    song = _candidate(expected, typed, _SONG_SETTINGS)
    if play.num * song.den < song.num * play.den:
        return play
    return song


# ------------------------------------------------------------------------ rounding


def round_half_up(numerator: int, denominator: int) -> int:
    """``floor((2n + d) / (2d))`` for ``n >= 0`` and ``d > 0`` (section 1.2)."""
    return (2 * numerator + denominator) // (2 * denominator)


# -------------------------------------------------------------------------- timing


def timing_pct(timing: Timing, config: ScoringConfig = DEFAULT_CONFIG) -> int:
    """Timing multiplier as an integer percentage (MISS gives 0)."""
    return {
        Timing.ON_TIME: config.timing_on_time_pct,
        Timing.LATE: config.timing_late_pct,
        Timing.MISS: 0,
    }[timing]


def meets_accuracy_pct(accuracy: Accuracy, pct: int) -> bool:
    """Exact test ``num x 100 >= pct x den`` on the selected pair (section 4)."""
    return accuracy.num * 100 >= pct * accuracy.den


# --------------------------------------------------------------------------- combo


def combo_multiplier_pct(combo: int, config: ScoringConfig = DEFAULT_CONFIG) -> int:
    """Combo multiplier for the combo count before the line (section 9)."""
    steps = combo // config.combo_step_lines
    return min(config.combo_cap_pct, config.combo_base_pct + steps * config.combo_step_pct)


def next_combo(
    combo: int, timing: Timing, accuracy: Accuracy, config: ScoringConfig = DEFAULT_CONFIG
) -> int:
    """Combo after a line (section 9): MISS resets, an accurate line adds one, else unchanged."""
    if timing is Timing.MISS:
        return 0
    return combo + 1 if meets_accuracy_pct(accuracy, config.combo_accuracy_pct) else combo


# --------------------------------------------------------------------------- points


def line_points(
    expected_length: int,
    accuracy: Accuracy,
    timing: Timing,
    combo: int,
    config: ScoringConfig = DEFAULT_CONFIG,
) -> int:
    """Points of a line without its bonus, one rounding half up (section 8).

    ``expected_length`` is ``Lexp``, the length of the expected line under the song
    normalization; ``accuracy`` is the selected pair ``(L - d, L)``; ``combo`` is the combo
    before the line. A MISS gives 0.
    """
    numerator = (
        config.base_points_per_char
        * expected_length
        * accuracy.num
        * timing_pct(timing, config)
        * combo_multiplier_pct(combo, config)
    )
    return round_half_up(numerator, accuracy.den * 100 * 100)


def line_bonus(timing: Timing, accuracy: Accuracy, config: ScoringConfig = DEFAULT_CONFIG) -> int:
    """Bonus of a line ON_TIME with accuracy 1, never multiplied (section 10)."""
    perfect = timing is Timing.ON_TIME and accuracy.num == accuracy.den
    return config.line_bonus if perfect else 0


# ------------------------------------------------------------------------- replay


@dataclass(frozen=True, slots=True)
class _PlanLine:
    """A playable line of the timeline with its limits (section 7), all inclusive."""

    index: int
    text: str
    opens_ms: int
    on_time_until_ms: int
    closes_ms: int
    base_length: int


@dataclass(slots=True)
class ReplayState:
    """State of a replay between two events (section 13, step 2).

    Playable lines are resolved strictly in order, so the current line is
    ``plan[len(results)]``. Created by ``start_replay``; changed only by ``advance_to`` and
    ``step``; read by ``finish``.
    """

    settings: PlaySettings
    config: ScoringConfig
    plan: tuple[_PlanLine, ...]
    results: list[LineResult] = field(default_factory=list)
    combo: int = 0
    max_combo: int = 0
    seeked: bool = False
    previous_time: int | None = None


def start_replay(
    timeline: Timeline, settings: PlaySettings, config: ScoringConfig = DEFAULT_CONFIG
) -> ReplayState:
    """Initial state of a replay. Only the start and the text of each line are read.

    A line of more than 10000 code points (section 16) is a caller error and raises
    ``ValueError``.
    """
    playable: list[tuple[int, int, str, int]] = []
    for index, line in enumerate(timeline.lines):
        if len(normalize(line.text, LONGEST_FORM)) > MAX_EXPECTED_LINE_CHARS:
            raise ValueError(f"line {index} has more than {MAX_EXPECTED_LINE_CHARS} code points")
        base_length = len(song_normalize(line.text))
        if base_length > 0:
            playable.append((index, line.start_ms, line.text, base_length))
    plan: list[_PlanLine] = []
    for position, (index, start_ms, text, base_length) in enumerate(playable):
        if position + 1 < len(playable):
            on_time_until = playable[position + 1][1]
        else:
            on_time_until = start_ms + config.last_line_window_ms
        plan.append(
            _PlanLine(
                index=index,
                text=text,
                opens_ms=start_ms - config.lead_in_ms,
                on_time_until_ms=on_time_until,
                closes_ms=on_time_until + config.late_margin_ms,
                base_length=base_length,
            )
        )
    return ReplayState(settings, config, tuple(plan))


def _resolve(state: ReplayState, result: LineResult, combo: int) -> None:
    """Record the result of the current line and set the combo."""
    state.results.append(result)
    state.combo = combo
    state.max_combo = max(state.max_combo, combo)


def _resolve_miss(state: ReplayState) -> None:
    """The current line becomes a MISS with accuracy (0, 1) and 0 points (sections 11, 14.1)."""
    line = state.plan[len(state.results)]
    _resolve(state, LineResult(line.index, Timing.MISS, Accuracy(0, 1), 0, 0), 0)


def advance_to(state: ReplayState, time_ms: int) -> None:
    """Expire, in line order, every current line whose closing time has passed (section 11)."""
    plan = state.plan
    while len(state.results) < len(plan) and time_ms > plan[len(state.results)].closes_ms:
        _resolve_miss(state)


def _apply_line(state: ReplayState, event: LineEvent) -> RejectionReason | None:
    position = len(state.results)
    if position == len(state.plan):
        return RejectionReason.INCONSISTENT_WORD_INDEX
    line = state.plan[position]
    if event.line != line.index or event.t < line.opens_ms:
        return RejectionReason.INCONSISTENT_WORD_INDEX
    accuracy = line_accuracy(line.text, event.text, state.settings)
    if not meets_accuracy_pct(accuracy, state.config.min_accuracy_pct):
        timing = Timing.MISS
    elif event.t <= line.on_time_until_ms:
        timing = Timing.ON_TIME
    else:
        timing = Timing.LATE
    result = LineResult(
        line.index,
        timing,
        accuracy,
        line_points(line.base_length, accuracy, timing, state.combo, state.config),
        line_bonus(timing, accuracy, state.config),
    )
    _resolve(state, result, next_combo(state.combo, timing, accuracy, state.config))
    return None


def step(state: ReplayState, event: Event) -> RejectionReason | None:
    """Apply one event (section 13, step 3); a reason means the play is rejected at this event.

    Time check first (``NON_MONOTONIC_TIME``), then the expiries at the time of the event (at
    ``max(from, t)`` for a seek), then the event itself. After a rejection the state must not
    be used again.
    """
    origin = event.from_ms if isinstance(event, Seek) else event.t
    if state.previous_time is not None and origin < state.previous_time:
        return RejectionReason.NON_MONOTONIC_TIME
    state.previous_time = event.t
    advance_to(state, max(origin, event.t))
    if isinstance(event, LineEvent):
        return _apply_line(state, event)
    if isinstance(event, Seek):
        state.seeked = True
    return None


def rank_for(
    score: int, max_base_score: int, scorable_lines: int, config: ScoringConfig = DEFAULT_CONFIG
) -> Rank:
    """Rank by integer comparison with the maximum base score (section 14.4, D20)."""
    if scorable_lines == 0:
        return Rank.D
    for rank, pct in (
        (Rank.S, config.rank_s_pct),
        (Rank.A, config.rank_a_pct),
        (Rank.B, config.rank_b_pct),
        (Rank.C, config.rank_c_pct),
    ):
        if score * 100 >= pct * max_base_score:
            return rank
    return Rank.D


def _accuracy_bp(results: Sequence[LineResult]) -> int:
    """Average accuracy in basis points from the exact sum of the ratios (section 14.3)."""
    if not results:
        return 0
    numerator, denominator = 0, 1
    for result in results:
        den = result.accuracy.den
        numerator = numerator * den + result.accuracy.num * denominator
        denominator *= den
        divisor = math.gcd(numerator, denominator)
        numerator //= divisor
        denominator //= divisor
    return round_half_up(10000 * numerator, denominator * len(results))


def finish(state: ReplayState) -> PlayResult:
    """End of the log: every unresolved playable line is a MISS, then the result (section 14)."""
    while len(state.results) < len(state.plan):
        _resolve_miss(state)
    results = state.results
    count = len(results)
    max_base_score = state.config.base_points_per_char * sum(p.base_length for p in state.plan)
    score = sum(result.points + result.bonus for result in results)
    hit_lines = sum(1 for result in results if result.timing is not Timing.MISS)
    return PlayResult(
        settings=state.settings,
        score=score,
        accuracy_bp=_accuracy_bp(results),
        hit_rate_bp=round_half_up(10000 * hit_lines, count) if count else 0,
        max_combo=state.max_combo,
        rank=rank_for(score, max_base_score, count, state.config),
        seeked=state.seeked,
        scorable_lines=count,
        hit_lines=hit_lines,
        max_base_score=max_base_score,
        lines=tuple(results),
    )


def score_play(
    timeline: Timeline,
    settings: object,
    events: object,
    config: ScoringConfig = DEFAULT_CONFIG,
) -> PlayResult | Rejection:
    """Judge a play from its timeline, play settings and event log (section 13).

    ``settings`` and ``events`` are raw decoded JSON values (a ``dict`` and a ``list``); they
    are validated here: settings first, then the whole log, then event by event. ``timeline``
    and ``config`` are trusted caller values. Returns the result or the first rejection.
    """
    parsed_settings = parse_play_settings(settings)
    if isinstance(parsed_settings, Rejection):
        return parsed_settings
    parsed_events = parse_event_log(events, len(timeline.lines), config)
    if isinstance(parsed_events, Rejection):
        return parsed_events
    state = start_replay(timeline, parsed_settings, config)
    for index, event in enumerate(parsed_events):
        reason = step(state, event)
        if reason is not None:
            return Rejection(reason, index)
    return finish(state)
