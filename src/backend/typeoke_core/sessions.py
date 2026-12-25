"""Session rules: expiry, plausibility, server scoring, result summaries and history entries.

Pure functions (requirements 8.3 to 8.12 and 9.1, assumptions A12 and A13): no storage, no
HTTP, no clock; the current time is always an argument. The stored items are read as plain
mappings with these attributes (epoch seconds are integers or integral ``Decimal`` values as
DynamoDB returns them):

* session item: ``deadline``, ``expiresAt`` (TTL, cleanup only) and ``finished`` (bool);
* play item: ``status`` (``started``, ``accepted``, ``rejected`` or ``abandoned``) and
  ``deadline``.

The scoring rules themselves live in ``scoring.py`` and are not changed here; the plausibility
checks of 8.8 are outside the rule book (A20).
"""

import base64
import binascii
import json
import re
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from decimal import Decimal
from enum import StrEnum

from typeoke_core import scoring
from typeoke_core.config import DEFAULT_CONFIG, ScoringConfig
from typeoke_core.models import (
    Event,
    LineEvent,
    PlayResult,
    PlaySettings,
    Rejection,
    Seek,
    Timeline,
    parse_event_log,
    parse_play_settings,
    result_to_json,
)
from typeoke_core.settings import Limits

REASON_IMPLAUSIBLE_DURATION = "IMPLAUSIBLE_PLAY_DURATION"
REASON_IMPLAUSIBLE_TYPING = "IMPLAUSIBLE_TYPING_SPEED"

STATUS_STARTED = "started"
STATUS_EXPIRED = "expired"
# Plays and sessions stored before the speed could be chosen were played at 1x.
LEGACY_SPEED_PCT = 100

_PLAY_SORT_KEY = re.compile(r"^PLAY#\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z#[A-Za-z0-9-]{1,64}$")
_TOKEN_CHARACTERS = re.compile(r"^[A-Za-z0-9_-]{1,160}$")
_MILLISECOND = timedelta(milliseconds=1)


class FinishState(StrEnum):
    """What a finish request finds: open, or the error code to answer."""

    OPEN = "OPEN"
    NOT_FOUND = "SESSION_NOT_FOUND"
    EXPIRED = "SESSION_EXPIRED"
    FINISHED = "SESSION_FINISHED"


@dataclass(frozen=True, slots=True)
class PlayRejection:
    """A rejected play: a ``PLAY_REJECTED`` reason and the offending event index, if any."""

    reason: str
    event_index: int | None


@dataclass(frozen=True, slots=True)
class ScoredPlay:
    """A play that passed the scoring and the plausibility checks."""

    result: PlayResult
    events: tuple[Event, ...]


@dataclass(frozen=True, slots=True)
class ResultSummary:
    """The permanent summary of an accepted play (8.10); never lyric or typed text (9.4)."""

    score: int
    rank: str
    accuracy_bp: int
    hit_rate_bp: int
    max_combo: int
    settings: PlaySettings
    seeked: bool
    title: str
    artist: str
    date: datetime


# ------------------------------------------------------------------------------ time


def _require_aware(moment: datetime) -> None:
    if moment.tzinfo is None:
        raise ValueError("time values must be timezone-aware")


def _stored(item: Mapping[str, object], key: str) -> object:
    """A stored attribute; a missing one is as corrupt as a wrong one (a ``ValueError``)."""
    try:
        return item[key]
    except KeyError:
        raise ValueError(f"stored attribute {key} is missing") from None


def _stored_epoch(item: Mapping[str, object], key: str) -> int:
    """An epoch-seconds attribute: ``int`` or integral ``Decimal``; anything else is corrupt."""
    value = _stored(item, key)
    if type(value) is int:
        return value
    if type(value) is Decimal and value.is_finite() and value == value.to_integral_value():
        return int(value)
    raise ValueError("stored time attribute is not an integer")


def epoch(moment: datetime) -> int:
    """Epoch seconds to store in ``deadline`` and ``expiresAt`` (whole seconds, truncated)."""
    _require_aware(moment)
    return int(moment.timestamp())


def play_sort_key(started_at: datetime, session_id: str) -> str:
    """The ``PLAY#YYYY-MM-DDTHH:MM:SSZ#<id>`` sort key of a play item (UTC, whole seconds).

    Exactly the form ``encode_token`` accepts; a session id outside ``[A-Za-z0-9-]{1,64}`` is
    refused.
    """
    _require_aware(started_at)
    stamp = started_at.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
    sort_key = f"PLAY#{stamp}#{session_id}"
    if _PLAY_SORT_KEY.fullmatch(sort_key) is None:
        raise ValueError("not a valid session id for a play sort key")
    return sort_key


def session_deadline(started_at: datetime, duration_seconds: int, limits: Limits) -> datetime:
    """Start + song duration + the grace period of 15 minutes (A12)."""
    _require_aware(started_at)
    return started_at + timedelta(seconds=duration_seconds + limits.session_grace_seconds)


def session_ttl(deadline: datetime, limits: Limits) -> int:
    """``expiresAt`` of the session item in epoch seconds: deadline + 1 day (G1)."""
    _require_aware(deadline)
    return epoch(deadline + timedelta(seconds=limits.session_cleanup_seconds))


def finish_state(session_item: Mapping[str, object] | None, now: datetime) -> FinishState:
    """Decide what a finish finds (8.4 to 8.6). Order: absent, expired, finished, open.

    An item past its ``expiresAt`` is absent whether or not the lazy TTL removed it yet.
    """
    _require_aware(now)
    if session_item is None or _stored_epoch(session_item, "expiresAt") <= epoch(now):
        return FinishState.NOT_FOUND
    if epoch(now) > _stored_epoch(session_item, "deadline"):
        return FinishState.EXPIRED
    if session_item.get("finished") is True:
        return FinishState.FINISHED
    return FinishState.OPEN


def history_status(play_item: Mapping[str, object], now: datetime) -> str:
    """Status shown in the history: a ``started`` play past its deadline is ``expired`` (A12)."""
    _require_aware(now)
    status = _stored(play_item, "status")
    if not isinstance(status, str):
        raise ValueError("stored play status is not a string")
    if status == STATUS_STARTED and epoch(now) > _stored_epoch(play_item, "deadline"):
        return STATUS_EXPIRED
    return status


def stored_play_settings(stored: object) -> PlaySettings:
    """The play settings of a stored session or play; one without a speed was played at 1x.

    Raises ``ValueError`` for anything else that is not a valid settings object.
    """
    if not isinstance(stored, Mapping):
        raise ValueError("stored settings are not a map")
    values = {"speed_pct": LEGACY_SPEED_PCT, **stored}
    speed = values["speed_pct"]
    # DynamoDB returns the numbers of a map as ``Decimal``.
    if type(speed) is Decimal and speed.is_finite() and speed == speed.to_integral_value():
        values["speed_pct"] = int(speed)
    parsed = parse_play_settings(values)
    if isinstance(parsed, Rejection):
        raise ValueError("stored settings are not valid")
    return parsed


# ------------------------------------------------------------------------ plausibility


def _positions(events: Sequence[Event]) -> tuple[list[int], int]:
    """Playhead progress after each event with seek jumps excluded, and the total.

    The playhead starts at 0 when the session starts. Forward movement between consecutive
    events counts; a seek counts only up to its ``from`` position, and the jump to its ``t``
    counts for nothing, so a seek can neither add progress nor hide a fast commit sequence.
    """
    positions: list[int] = []
    progress = 0
    playhead = 0
    for event in events:
        reached = event.from_ms if isinstance(event, Seek) else event.t
        progress += max(0, reached - playhead)
        playhead = event.t
        positions.append(progress)
    return positions, progress


def _too_fast(
    events: Sequence[Event], positions: Sequence[int], limits: Limits, speed_pct: int
) -> bool:
    """Whether a window of real time holds more characters than a person can type.

    ``positions`` are song time, which advances ``speed_pct`` / 100 as fast as real time. The
    first line sent in a window is not counted: its text was typed before the window.
    """
    # The window in song time, times 100 to stay in integers.
    window = limits.plausibility_window_ms * speed_pct
    typed = [
        (position, len(event.text))
        for event, position in zip(events, positions, strict=True)
        if isinstance(event, LineEvent)
    ]
    maximum = limits.plausibility_max_chars_per_second * limits.plausibility_window_ms
    first = 0
    chars = 0
    for position, length in typed:
        chars += length
        while (position - typed[first][0]) * 100 >= window:
            chars -= typed[first][1]
            first += 1
        if (chars - typed[first][1]) * 1000 > maximum:
            return True
    return False


def plausibility(
    events: Sequence[Event],
    started_at: datetime,
    finished_at: datetime,
    limits: Limits,
    speed_pct: int,
) -> str | None:
    """The rejection reason of the checks of 8.8 and A13, or ``None`` when the play is plausible.

    * the wall clock from start to finish is at least ``plausibility_min_wall_clock_percent``
      of the forward playhead progress minus ``plausibility_wall_clock_slack_ms``;
    * at most ``plausibility_max_chars_per_second`` typed characters in any window of
      ``plausibility_window_ms`` (half open) of real time (forward playhead progress divided by
      the playback speed), not counting the first line sent in the window.

    Pause and resume sequences are not checked (``docs/scoring.md`` D11).
    """
    _require_aware(started_at)
    _require_aware(finished_at)
    positions, progress = _positions(events)
    wall_ms = (finished_at - started_at) // _MILLISECOND
    required_x100 = progress * limits.plausibility_min_wall_clock_percent
    if wall_ms * 100 < required_x100 - limits.plausibility_wall_clock_slack_ms * 100:
        return REASON_IMPLAUSIBLE_DURATION
    if _too_fast(events, positions, limits, speed_pct):
        return REASON_IMPLAUSIBLE_TYPING
    return None


# ----------------------------------------------------------------------------- scoring


def score_play(
    timeline: Timeline,
    settings: object,
    events: object,
    config: ScoringConfig = DEFAULT_CONFIG,
) -> ScoredPlay | PlayRejection:
    """Score a play with ``scoring.py`` from the stored timeline and settings (8.3).

    Only the stored ``timeline`` and ``settings`` and the submitted ``events`` are inputs; a
    client score, setting or duration has no way in. A scoring rejection becomes a
    ``PlayRejection`` whose reason is the scoring reason unchanged (8.7). The settings are
    stored by the server after validation, so ``MALFORMED_PLAY_SETTINGS`` signals a defect
    and is not a reason of the API contract.
    """
    outcome = scoring.score_play(timeline, settings, events, config)
    if isinstance(outcome, Rejection):
        return PlayRejection(outcome.reason.value, outcome.event_index)
    # The scoring accepted the log, so this second parse of the same value cannot reject it.
    parsed = parse_event_log(events, len(timeline.lines), config)
    if isinstance(parsed, Rejection):
        raise RuntimeError("the event log was accepted by the scoring but rejected on re-parse")
    return ScoredPlay(outcome, parsed)


def evaluate_play(
    timeline: Timeline,
    settings: object,
    events: object,
    started_at: datetime,
    finished_at: datetime,
    limits: Limits,
    config: ScoringConfig = DEFAULT_CONFIG,
) -> ScoredPlay | PlayRejection:
    """Scoring, then the plausibility checks of a log that passed it (8.7, 8.8)."""
    scored = score_play(timeline, settings, events, config)
    if isinstance(scored, PlayRejection):
        return scored
    speed_pct = scored.result.settings.speed_pct
    reason = plausibility(scored.events, started_at, finished_at, limits, speed_pct)
    if reason is not None:
        return PlayRejection(reason, None)
    return scored


# ------------------------------------------------------------- results and parity


def summarize(result: PlayResult, title: str, artist: str, date: datetime) -> ResultSummary:
    """Result summary of 8.10 from the server result and the song data of the session."""
    _require_aware(date)
    return ResultSummary(
        score=result.score,
        rank=result.rank.value,
        accuracy_bp=result.accuracy_bp,
        hit_rate_bp=result.hit_rate_bp,
        max_combo=result.max_combo,
        settings=result.settings,
        seeked=result.seeked,
        title=title,
        artist=artist,
        date=date.astimezone(UTC),
    )


def full_result(result: PlayResult) -> dict[str, object]:
    """The full result answered to the player: ``docs/scoring.md`` section 14.5."""
    return result_to_json(result)


def parity_mismatch(server: PlayResult, client: object) -> bool:
    """True when the app result differs from the server result (8.12).

    The comparison is on the canonical JSON, so ``true`` never equals ``1`` and ``1.0`` never
    equals ``1``. The client value is never trusted or stored.
    """
    try:
        return _canonical(client) != _canonical(result_to_json(server))
    except TypeError, ValueError, RecursionError:
        return True


def _canonical(value: object) -> str:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)


# ---------------------------------------------------------------- continuation token


def encode_token(sort_key: str) -> str:
    """Continuation token: unpadded base64url of the last ``PLAY#`` sort key (TM F5)."""
    if _PLAY_SORT_KEY.fullmatch(sort_key) is None:
        raise ValueError("not a play sort key")
    return base64.urlsafe_b64encode(sort_key.encode("ascii")).decode("ascii").rstrip("=")


def decode_token(token: str) -> str | None:
    """The sort key inside a token, or ``None`` when the token is not one this API issued.

    The characters are checked before decoding, the decoded text must be a ``PLAY#`` sort key
    and the token must be its canonical encoding. The partition key is never in the token.
    """
    if _TOKEN_CHARACTERS.fullmatch(token) is None:
        return None
    try:
        sort_key = base64.urlsafe_b64decode(token + "=" * (-len(token) % 4)).decode("ascii")
    except binascii.Error, UnicodeDecodeError:
        return None
    if _PLAY_SORT_KEY.fullmatch(sort_key) is None or encode_token(sort_key) != token:
        return None
    return sort_key
