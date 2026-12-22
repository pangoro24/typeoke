"""The DynamoDB table: key builders for every item of the layout and the tombstone read.

This is the one integration module for the table; its client is created once at import.
It holds no business rules. Every user key is built from the ``sub`` of the verified claims
(a value that does not look like one builds no key). A storage failure raises
``StorageError`` with a fixed message (never the upstream text) so the caller refuses the
request instead of letting it through.
"""

import gzip
import json
import re
import time
from collections.abc import Iterator, Mapping, Sequence
from dataclasses import dataclass
from datetime import UTC, date, datetime
from decimal import Decimal
from enum import Enum
from typing import Any

import boto3
from boto3.dynamodb.types import TypeDeserializer
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

from typeoke_core import call_budget, sessions, settings
from typeoke_core.lyrics import ResolvedSong, SongSummary, is_refused_lookup
from typeoke_core.models import (
    PlaySettings,
    Timeline,
    parse_play_settings,
    play_settings_to_json,
    timeline_from_json,
    timeline_to_json,
)
from typeoke_core.plans import RedeemGrant

REGION = "us-east-2"
# Formats of docs/openapi.yaml: sessionId is settings.SUB_PATTERN, videoId is 11 characters.
# The voucher segment is the HMAC-SHA256 of the code as lower-case hex (ADR 0010).
VOUCHER_HMAC_PATTERN = re.compile(r"^[0-9a-f]{64}$")
VIDEO_ID_PATTERN = re.compile(r"^[A-Za-z0-9_-]{11}$")
SEGMENT_PATTERN = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
DELETED_SORT_KEY = "DELETED"
TOMBSTONE_TTL_SECONDS = 3600
BATCH_DELETE_LIMIT = 25
BATCH_ATTEMPTS = 6
VOUCHER_LINK_PREFIX = "VOUCHER#"
DAY_ITEM_TTL_SECONDS = 2 * 24 * 3600
CONDITION_FAILED = "ConditionalCheckFailedException"
CONDITION_FAILED_REASON = "ConditionalCheckFailed"

CLIENT = boto3.client(
    "dynamodb",
    region_name=REGION,
    config=Config(
        connect_timeout=call_budget.CONNECT_TIMEOUT_SECONDS,
        read_timeout=call_budget.READ_TIMEOUT_SECONDS,
        retries={"total_max_attempts": call_budget.TOTAL_ATTEMPTS, "mode": "standard"},
    ),
)


class StorageError(Exception):
    """The table could not be read or written; the message never carries upstream text."""


@dataclass(frozen=True, slots=True)
class Key:
    """A table key: partition (``PK``) and sort (``SK``) values."""

    pk: str
    sk: str

    def as_item(self) -> dict[str, dict[str, str]]:
        """The key in the DynamoDB wire format."""
        return {"PK": {"S": self.pk}, "SK": {"S": self.sk}}


def _sub(sub: str) -> str:
    if settings.SUB_PATTERN.fullmatch(sub) is None:
        raise ValueError("not a verified sub")
    return f"USER#{sub}"


def _segment(value: str, pattern: re.Pattern[str] = SEGMENT_PATTERN) -> str:
    if pattern.fullmatch(value) is None:
        raise ValueError("not a valid key segment")
    return value


def _session_id(value: str) -> str:
    return _segment(value, settings.SUB_PATTERN)


def plan_key(sub: str) -> Key:
    return Key(_sub(sub), "PLAN")


def day_key(sub: str, day: date) -> Key:
    if isinstance(day, datetime):
        raise ValueError("a day is a date without a time")
    return Key(_sub(sub), f"DAY#{day.isoformat()}")


def total_key(sub: str) -> Key:
    return Key(_sub(sub), "TOTAL")


def current_key(sub: str) -> Key:
    return Key(_sub(sub), "CURRENT")


def session_key(sub: str, session_id: str) -> Key:
    return Key(_sub(sub), f"SESSION#{_session_id(session_id)}")


def play_key(sub: str, started_at: datetime, session_id: str) -> Key:
    """``PLAY#<startedAt>#<sessionId>``; the time is UTC to the second, so keys sort by time."""
    if started_at.tzinfo is None:
        raise ValueError("started_at needs a timezone")
    stamp = started_at.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
    return Key(_sub(sub), f"PLAY#{stamp}#{_session_id(session_id)}")


def log_key(sub: str, session_id: str) -> Key:
    """The event log of one session (``LOG#<sessionId>``)."""
    return Key(_sub(sub), f"LOG#{_session_id(session_id)}")


def user_voucher_key(sub: str, voucher_hmac: str) -> Key:
    """The link from a player to a voucher the player redeemed."""
    return Key(_sub(sub), f"VOUCHER#{_segment(voucher_hmac, VOUCHER_HMAC_PATTERN)}")


def deleted_key(sub: str) -> Key:
    return Key(_sub(sub), DELETED_SORT_KEY)


def song_key(video_id: str) -> Key:
    return Key(f"SONG#{_segment(video_id, VIDEO_ID_PATTERN)}", "SONG")


def voucher_key(voucher_hmac: str) -> Key:
    """An issued voucher (``VOUCHER#<hmac>`` / ``META``)."""
    return Key(f"VOUCHER#{_segment(voucher_hmac, VOUCHER_HMAC_PATTERN)}", "META")


def is_deleted(sub: str) -> bool:
    """True when the ``DELETED`` tombstone of the account exists, whatever its ``expiresAt``.

    TTL deletes lazily, so a stale tombstone still counts (fail closed). The read is
    strongly consistent so a tombstone just written is seen. Any storage failure raises
    ``StorageError``; it never answers ``False`` on doubt.
    """
    key = deleted_key(sub)
    try:
        response = CLIENT.get_item(
            TableName=settings.table_name(),
            Key=key.as_item(),
            ConsistentRead=True,
            ProjectionExpression="PK",
        )
    except (ClientError, BotoCoreError) as error:
        raise StorageError("table read failed") from error
    return "Item" in response


@dataclass(frozen=True, slots=True)
class CachedSong:
    """A resolved song of the lyrics cache: the summary (A9) and the timeline."""

    summary: SongSummary
    timeline: Timeline


@dataclass(frozen=True, slots=True)
class NegativeResult:
    """A cached negative outcome of one video (4.17): the error code to answer again."""

    code: str


def _epoch(now: datetime) -> int:
    return int(now.timestamp())


def _is_condition_failure(error: ClientError) -> bool:
    return error.response.get("Error", {}).get("Code") == CONDITION_FAILED


def get_song(video_id: str, now: datetime) -> CachedSong | NegativeResult | None:
    """The cache entry of a video, or ``None`` when there is none or it has expired.

    TTL deletes lazily, so an item whose ``expiresAt`` is not after ``now`` is absent even
    though it is still stored (4.12). A stored item that does not have the expected shape
    raises ``StorageError`` instead of being served.
    """
    try:
        response = CLIENT.get_item(
            TableName=settings.table_name(), Key=song_key(video_id).as_item(), ConsistentRead=True
        )
    except (ClientError, BotoCoreError) as error:
        raise StorageError("table read failed") from error
    item = response.get("Item")
    if item is None:
        return None
    try:
        if int(item["expiresAt"]["N"]) <= _epoch(now):
            return None
        if "outcome" in item:
            return NegativeResult(item["outcome"]["S"])
        return CachedSong(_summary_from_json(item["summary"]["S"]), _timeline_from_blob(item))
    except (KeyError, TypeError, ValueError, OSError, EOFError) as error:
        raise StorageError("stored song is not valid") from error


def _summary_from_json(text: str) -> SongSummary:
    data = json.loads(text)
    return SongSummary(
        video_id=data["videoId"],
        title=data["title"],
        artist=data["artist"],
        track_name=data["trackName"],
        language=data["language"],
        duration_seconds=data["durationSeconds"],
        line_count=data["lineCount"],
        scorable_word_count=data["scorableWordCount"],
    )


def _timeline_from_blob(item: dict[str, Any]) -> Timeline:
    return timeline_from_json(json.loads(gzip.decompress(item["timeline"]["B"])))


def put_song(video_id: str, song: ResolvedSong, now: datetime) -> bool:
    """Store a resolved song for ``lyrics_cache_seconds``; the first writer wins (A10).

    The write is refused when a live entry exists (an expired one is replaced). Returns
    ``True`` when this call stored the item.
    """
    timeline = json.dumps(timeline_to_json(song.timeline), separators=(",", ":"))
    item: dict[str, Any] = {
        "summary": {"S": json.dumps(song.summary.to_json(), separators=(",", ":"))},
        "timeline": {"B": gzip.compress(timeline.encode("utf-8"), mtime=0)},
    }
    return _put_entry(video_id, item, now, settings.limits().lyrics_cache_seconds)


def put_negative(video_id: str, code: str, now: datetime) -> bool:
    """Store a negative outcome; the first writer wins.

    A metadata refusal lives ``refused_lookup_cache_seconds`` (the video can be fixed by its
    owner), any other outcome ``negative_cache_seconds``.
    """
    limits = settings.limits()
    refused = is_refused_lookup(code)
    ttl = limits.refused_lookup_cache_seconds if refused else limits.negative_cache_seconds
    item: dict[str, Any] = {"outcome": {"S": code}}
    return _put_entry(video_id, item, now, ttl)


def _put_entry(video_id: str, item: dict[str, Any], now: datetime, ttl_seconds: int) -> bool:
    stored = {
        **song_key(video_id).as_item(),
        **item,
        "expiresAt": {"N": str(_epoch(now) + ttl_seconds)},
    }
    try:
        CLIENT.put_item(
            TableName=settings.table_name(),
            Item=stored,
            ConditionExpression="attribute_not_exists(PK) OR expiresAt <= :now",
            ExpressionAttributeValues={":now": {"N": str(_epoch(now))}},
        )
    except ClientError as error:
        if _is_condition_failure(error):
            return False
        raise StorageError("table write failed") from error
    except BotoCoreError as error:
        raise StorageError("table write failed") from error
    return True


def _today(sub: str, now: datetime) -> Key:
    return day_key(sub, now.astimezone(UTC).date())


def _counter_today(sub: str, now: datetime, field: str) -> int:
    try:
        response = CLIENT.get_item(
            TableName=settings.table_name(),
            Key=_today(sub, now).as_item(),
            ConsistentRead=True,
            ProjectionExpression=field,
        )
        return int(response.get("Item", {}).get(field, {"N": "0"})["N"])
    except (ClientError, BotoCoreError, KeyError, ValueError) as error:
        raise StorageError("table read failed") from error


def _increment_update(sub: str, now: datetime, field: str, limit: int | None) -> dict[str, Any]:
    """The update (without table name) that adds one to a counter of the ``DAY#`` item.

    With a ``limit`` the update is conditioned on the counter being below it.
    The item expires 2 days after ``now``.
    """
    values: dict[str, Any] = {
        ":zero": {"N": "0"},
        ":one": {"N": "1"},
        ":expires": {"N": str(_epoch(now) + DAY_ITEM_TTL_SECONDS)},
    }
    update: dict[str, Any] = {
        "Key": _today(sub, now).as_item(),
        "UpdateExpression": f"SET {field} = if_not_exists({field}, :zero) + :one, "
        "expiresAt = :expires",
        "ExpressionAttributeValues": values,
    }
    if limit is not None:
        values[":limit"] = {"N": str(limit)}
        update["ConditionExpression"] = f"attribute_not_exists({field}) OR {field} < :limit"
    return update


def _count_today(sub: str, now: datetime, field: str, limit: int | None) -> bool:
    """Add one to a counter of the ``DAY#`` item (atomic) while it is below ``limit``.

    No ``limit`` means always count. Returns ``False`` when the limit was already reached
    (a limit of zero or less never counts and writes nothing).
    The item expires 2 days after ``now``.
    """
    if limit is not None and limit <= 0:
        return False
    try:
        CLIENT.update_item(
            TableName=settings.table_name(), **_increment_update(sub, now, field, limit)
        )
    except ClientError as error:
        if _is_condition_failure(error):
            return False
        raise StorageError("table write failed") from error
    except BotoCoreError as error:
        raise StorageError("table write failed") from error
    return True


@dataclass(frozen=True, slots=True)
class DayLookups:
    """The lookup counters of the ``DAY#`` item: new songs and refused videos."""

    resolutions: int
    refused: int


def lookups_today(sub: str, now: datetime) -> DayLookups:
    """Both lookup counters of the player on the UTC day of ``now``, in one read."""
    try:
        response = CLIENT.get_item(
            TableName=settings.table_name(),
            Key=_today(sub, now).as_item(),
            ConsistentRead=True,
            ProjectionExpression="resolutions, refusedLookups",
        )
        item = response.get("Item", {})
        return DayLookups(
            int(item.get("resolutions", {"N": "0"})["N"]),
            int(item.get("refusedLookups", {"N": "0"})["N"]),
        )
    except (ClientError, BotoCoreError, KeyError, ValueError) as error:
        raise StorageError("table read failed") from error


def record_refused_lookup(sub: str, now: datetime) -> None:
    """Count one refused lookup on the day item (atomic); the limit is checked before YouTube."""
    _count_today(sub, now, "refusedLookups", None)


def resolutions_today(sub: str, now: datetime) -> int:
    """New-song resolutions already counted for the player on the UTC day of ``now``."""
    return _counter_today(sub, now, "resolutions")


def count_resolution(sub: str, now: datetime, limit: int) -> bool:
    """Add one resolution to the day counter while it is below ``limit`` (atomic).

    Returns ``False`` when the limit was already reached. The item expires 2 days after
    ``now``; the counter and the TTL live on the ``DAY#`` item of the player.
    """
    return _count_today(sub, now, "resolutions", limit)


def plays_today(sub: str, now: datetime) -> int:
    """Plays already counted for the player on the UTC day of ``now`` (any plan)."""
    return _counter_today(sub, now, "plays")


def count_play(sub: str, now: datetime, allowance: int) -> bool:
    """Add one play to the day counter while it is below ``allowance`` (atomic).

    The counter belongs to the day, not to a plan: a plan change keeps the plays (6.6).
    """
    return _count_today(sub, now, "plays", allowance)


def voucher_failures_today(sub: str, now: datetime) -> int:
    """Failed voucher redemptions of the player on the UTC day of ``now`` (7.6)."""
    return _counter_today(sub, now, "voucherFailures")


def record_voucher_failure(sub: str, now: datetime) -> None:
    """Count one failed redemption on the day item; the counter has no ceiling here."""
    _count_today(sub, now, "voucherFailures", None)


def uncount_resolution(sub: str, now: datetime) -> None:
    """Take back one counted resolution (an attempt that ended in ``UPSTREAM_UNAVAILABLE``).

    Never takes the counter below zero.
    """
    try:
        CLIENT.update_item(
            TableName=settings.table_name(),
            Key=_today(sub, now).as_item(),
            UpdateExpression="SET resolutions = resolutions - :one",
            ConditionExpression="resolutions > :zero",
            ExpressionAttributeValues={":zero": {"N": "0"}, ":one": {"N": "1"}},
        )
    except ClientError as error:
        if not _is_condition_failure(error):
            raise StorageError("table write failed") from error
    except BotoCoreError as error:
        raise StorageError("table write failed") from error


def _plain(item: dict[str, Any]) -> dict[str, object]:
    """Decode a wire item to plain values; every number is an ``int``.

    All numbers of these items are whole (epoch seconds, days, counters), so a fractional or
    non-finite number is a malformed item and raises ``ValueError``.
    """
    deserializer = TypeDeserializer()
    plain: dict[str, object] = {}
    for name, value in item.items():
        decoded = deserializer.deserialize(value)
        if isinstance(decoded, Decimal):
            if not decoded.is_finite() or decoded != decoded.to_integral_value():
                raise ValueError("not a whole number")
            decoded = int(decoded)
        plain[name] = decoded
    return plain


def _read_plain(key: Key) -> dict[str, object] | None:
    try:
        response = CLIENT.get_item(
            TableName=settings.table_name(), Key=key.as_item(), ConsistentRead=True
        )
        item = response.get("Item")
        return None if item is None else _plain(item)
    except (ClientError, BotoCoreError, TypeError, ValueError, ArithmeticError) as error:
        raise StorageError("table read failed") from error


def get_plan(sub: str) -> dict[str, object] | None:
    """The ``PLAN`` item of the player as plain values, or ``None`` when there is none.

    The read is strongly consistent (the guard reads on every request, A15). Any storage
    failure raises ``StorageError``; it never answers a default plan (5.3).
    """
    return _read_plain(plan_key(sub))


def get_voucher(voucher_hmac: str) -> dict[str, object] | None:
    """The issued voucher ``META`` item as plain values, or ``None`` for an unknown code.

    The item holds ``plan``, ``days``, ``redeemBy``, ``issuedAt``, ``expiresAt`` and, once
    redeemed, ``usedBy`` and ``usedAt``. Validity is decided by ``plans.redeem_decision``.
    """
    return _read_plain(voucher_key(voucher_hmac))


class RedeemOutcome(Enum):
    """Result of ``redeem_voucher``; only ``REDEEMED`` wrote anything."""

    REDEEMED = "redeemed"
    VOUCHER_INVALID = "voucher-invalid"
    PLAN_CHANGED = "plan-changed"


def _plan_condition(seen_plan: Mapping[str, object] | None) -> dict[str, Any]:
    """The condition that the ``PLAN`` item is still the one the decision was made from."""
    if seen_plan is None:
        return {"ConditionExpression": "attribute_not_exists(PK)"}
    plan, expires = seen_plan.get("plan"), seen_plan.get("expiresAt")
    if isinstance(plan, str) and type(expires) is int:
        return {
            "ConditionExpression": "#plan = :seen_plan AND expiresAt = :seen_expires",
            "ExpressionAttributeNames": {"#plan": "plan"},
            "ExpressionAttributeValues": {
                ":seen_plan": {"S": plan},
                ":seen_expires": {"N": str(expires)},
            },
        }
    # A malformed stored plan counts as free; it is replaced as long as it still exists.
    return {"ConditionExpression": "attribute_exists(PK)"}


def redeem_voucher(
    sub: str,
    voucher_hmac: str,
    grant: RedeemGrant,
    now: datetime,
    seen_plan: Mapping[str, object] | None,
) -> RedeemOutcome:
    """Redeem a voucher in one transaction (7.4).

    ``seen_plan`` is the ``get_plan`` result the ``grant`` was decided from (``None`` when
    there was no plan item). The voucher is marked used (``usedBy``, ``usedAt``) only while it
    exists, is unused (neither ``usedBy`` nor ``usedAt``; ``usedAt`` outlives account deletion)
    and its deadline is strictly after ``now``; the ``PLAN`` item is written
    from ``grant`` only while it is still ``seen_plan``; and the ``USER#<sub>`` /
    ``VOUCHER#<hmac>`` link used by account deletion is written. The link has no ``expiresAt``
    on purpose: it must outlive TTL until deletion removes it. When a condition fails nothing is
    written: ``VOUCHER_INVALID`` (it wins when both fail) or ``PLAN_CHANGED`` (the caller
    re-reads the plan and decides again). Any other failure raises ``StorageError``.
    """
    stamp = {"N": str(_epoch(now))}
    items: Any = [
        {
            "Update": {
                "TableName": settings.table_name(),
                "Key": voucher_key(voucher_hmac).as_item(),
                "UpdateExpression": "SET #used_by = :sub, #used_at = :now",
                "ConditionExpression": "attribute_exists(PK) AND attribute_not_exists(#used_by) "
                "AND attribute_not_exists(#used_at) AND #redeem_by > :now",
                "ExpressionAttributeNames": {
                    "#used_by": "usedBy",
                    "#used_at": "usedAt",
                    "#redeem_by": "redeemBy",
                },
                "ExpressionAttributeValues": {":sub": {"S": sub}, ":now": stamp},
            }
        },
        {
            "Put": {
                "TableName": settings.table_name(),
                "Item": {
                    **plan_key(sub).as_item(),
                    "plan": {"S": grant.plan},
                    "expiresAt": {"N": str(_epoch(grant.expires_at))},
                },
                **_plan_condition(seen_plan),
            }
        },
        {
            "Put": {
                "TableName": settings.table_name(),
                "Item": {**user_voucher_key(sub, voucher_hmac).as_item(), "usedAt": stamp},
            }
        },
    ]
    try:
        CLIENT.transact_write_items(TransactItems=items)
    except ClientError as error:
        outcome = _cancelled_outcome(error)
        if outcome is None:
            raise StorageError("table write failed") from error
        return outcome
    except BotoCoreError as error:
        raise StorageError("table write failed") from error
    return RedeemOutcome.REDEEMED


def _cancellation_codes(error: ClientError) -> list[str | None] | None:
    """The per-item reason codes of a cancelled transaction, in item order; ``None`` otherwise."""
    if error.response.get("Error", {}).get("Code") != "TransactionCanceledException":
        return None
    return [reason.get("Code") for reason in error.response.get("CancellationReasons", [])]


def _cancelled_outcome(error: ClientError) -> RedeemOutcome | None:
    """Map a cancelled transaction to its failed condition; ``None`` for a conflict or other."""
    codes = _cancellation_codes(error)
    if codes is None:
        return None
    if codes[:1] == [CONDITION_FAILED_REASON]:
        return RedeemOutcome.VOUCHER_INVALID
    if codes[1:2] == [CONDITION_FAILED_REASON]:
        return RedeemOutcome.PLAN_CHANGED
    return None


# ------------------------------------------------------------ sessions, plays and history

PAGE_SIZE = 20
START_ATTEMPTS = 3
MAX_LOG_BYTES = 390_000
PLAY_PREFIX = "PLAY#"
STATUS_ACCEPTED = "accepted"
STATUS_REJECTED = "rejected"
STATUS_ABANDONED = "abandoned"
# Fixed names of the two refusal points of ``start_session`` (they go to the log).
START_READ_STEP = "start_session_read"
START_WRITE_STEP = "start_session_write"
# A cancelled start whose day condition held but another item changed under it: read again.
RETRYABLE_REASONS = (CONDITION_FAILED_REASON, "TransactionConflict")
_SESSION_SHAPE: dict[str, type] = {
    "deadline": int,
    "expiresAt": int,
    "finished": bool,
    "playSortKey": str,
    "videoId": str,
    "title": str,
    "artist": str,
    "startedAt": int,
}


class StartOutcome(Enum):
    """Result of ``start_session``; only ``STARTED`` wrote anything."""

    STARTED = "started"
    DAILY_LIMIT = "daily-limit"


class FinishOutcome(Enum):
    """Result of ``finish_session``; ``NOT_OPEN`` means nothing was written."""

    RECORDED = "recorded"
    NOT_OPEN = "not-open"


@dataclass(frozen=True, slots=True)
class PlayPage:
    """One page of the history: plain ``PLAY#`` items and the sort key to continue after."""

    items: tuple[dict[str, object], ...]
    next_after: str | None


def _number(value: int) -> dict[str, str]:
    return {"N": str(value)}


def _text(value: str) -> dict[str, str]:
    return {"S": value}


def _settings_attribute(play_settings: PlaySettings) -> dict[str, Any]:
    return {
        "M": {name: {"BOOL": flag} for name, flag in play_settings_to_json(play_settings).items()}
    }


def _update_set(
    values: Mapping[str, Any], condition: str | None = None, extra: Mapping[str, Any] | None = None
) -> dict[str, Any]:
    """``SET`` every attribute of ``values`` (names go through placeholders: ``status``,
    ``date`` and ``total`` are reserved words); ``condition`` may use ``extra`` values."""
    update: dict[str, Any] = {
        "UpdateExpression": "SET " + ", ".join(f"#{name} = :{name}" for name in values),
        "ExpressionAttributeNames": {f"#{name}": name for name in values},
        "ExpressionAttributeValues": {f":{name}": value for name, value in values.items()},
    }
    if condition is not None:
        update["ConditionExpression"] = condition
        update["ExpressionAttributeValues"].update(extra or {})
    return update


def _transact(items: Any) -> list[str | None] | None:
    """Run a transaction: ``None`` when it committed, else the per-item reason codes.

    Any failure that is not a cancellation raises ``StorageError``.
    """
    try:
        CLIENT.transact_write_items(TransactItems=items)
    except ClientError as error:
        codes = _cancellation_codes(error)
        if codes is None:
            raise StorageError("table write failed") from error
        return codes
    except BotoCoreError as error:
        raise StorageError("table write failed") from error
    return None


def _open_play(
    sub: str, seen: Mapping[str, object] | None, now: datetime, budget_deadline: float
) -> tuple[str, str] | None:
    """``(session id, play sort key)`` of the unfinished, unexpired play ``CURRENT`` points to."""
    if seen is None:
        return None
    session_id, sort_key = seen.get("sessionId"), seen.get("playSortKey")
    if not isinstance(session_id, str) or not isinstance(sort_key, str):
        return None
    try:
        sessions.encode_token(sort_key)
        session_key(sub, session_id)
        call_budget.require_call_budget(budget_deadline, START_READ_STEP)
        play = _read_plain(Key(_sub(sub), sort_key))
        if play is None or sessions.history_status(play, now) != sessions.STATUS_STARTED:
            return None
    except ValueError:
        return None
    return session_id, sort_key


def _current_condition(seen: Mapping[str, object] | None) -> dict[str, Any]:
    """The condition that ``CURRENT`` is still the one the start was decided from."""
    if seen is None:
        return {"ConditionExpression": "attribute_not_exists(PK)"}
    session_id = seen.get("sessionId")
    if isinstance(session_id, str):
        return {
            "ConditionExpression": "sessionId = :seen",
            "ExpressionAttributeValues": {":seen": _text(session_id)},
        }
    # A malformed pointer is replaced as long as it still exists.
    return {"ConditionExpression": "attribute_exists(PK)"}


def _abandon_items(sub: str, previous: tuple[str, str]) -> list[dict[str, Any]]:
    """Close the earlier play as abandoned and its session as finished (8.11)."""
    session_id, sort_key = previous
    return [
        {
            "Update": {
                "TableName": settings.table_name(),
                "Key": Key(_sub(sub), sort_key).as_item(),
                **_update_set(
                    {"status": _text(STATUS_ABANDONED)},
                    "#status = :started",
                    {":started": _text(sessions.STATUS_STARTED)},
                ),
            }
        },
        {
            "Update": {
                "TableName": settings.table_name(),
                "Key": session_key(sub, session_id).as_item(),
                **_update_set({"finished": {"BOOL": True}}, "attribute_exists(PK)"),
            }
        },
    ]


def start_session(
    sub: str,
    session_id: str,
    song: CachedSong,
    play_settings: PlaySettings,
    started_at: datetime,
    play_deadline: datetime,
    allowance: int,
    *,
    budget_deadline: float,
) -> StartOutcome:
    """Count one play and open a session in one transaction (6.1, 6.2, 6.4, 6.8, 8.1, 8.11).

    The transaction writes the ``DAY#`` counter (conditioned on ``plays < allowance``),
    ``CURRENT``, ``SESSION#<id>`` (timeline snapshot, settings, ``deadline``, ``expiresAt`` =
    ``play_deadline`` + 1 day, the ``PLAY#`` sort key) and the ``PLAY#`` item with status
    ``started`` and the same ``play_deadline`` (G1). When ``CURRENT`` points to an unfinished,
    unexpired play it becomes ``abandoned`` and its session ``finished`` in the same transaction.
    A day counter at ``allowance`` (or an allowance of zero or less) answers ``DAILY_LIMIT`` and
    writes nothing. A start that lost a race on ``CURRENT`` or on the previous play reads again,
    up to ``START_ATTEMPTS`` times, then raises ``StorageError``; so do all other failures. No
    read or write starts unless the time left to ``budget_deadline`` (a ``call_budget.now``
    value) covers its worst case; otherwise ``call_budget.BudgetExhausted`` is raised (its step
    is ``START_READ_STEP`` or ``START_WRITE_STEP``) and nothing more is written (the
    transaction is all or nothing).
    """
    if allowance <= 0:
        return StartOutcome.DAILY_LIMIT
    sort_key = sessions.play_sort_key(started_at, session_id)
    expires = sessions.session_ttl(play_deadline, settings.limits())
    timeline = json.dumps(timeline_to_json(song.timeline), separators=(",", ":"))
    summary = song.summary
    shared: dict[str, Any] = {
        "deadline": _number(sessions.epoch(play_deadline)),
        "startedAt": _number(sessions.epoch(started_at)),
        "videoId": _text(summary.video_id),
        "title": _text(summary.title),
        "artist": _text(summary.artist),
        "settings": _settings_attribute(play_settings),
    }
    session_item = {
        **session_key(sub, session_id).as_item(),
        **shared,
        "timeline": {"B": gzip.compress(timeline.encode("utf-8"), mtime=0)},
        "playSortKey": _text(sort_key),
        "expiresAt": _number(expires),
        "finished": {"BOOL": False},
    }
    play_item = {
        **Key(_sub(sub), sort_key).as_item(),
        **shared,
        "status": _text(sessions.STATUS_STARTED),
    }
    current_item = {
        **current_key(sub).as_item(),
        "sessionId": _text(session_id),
        "playSortKey": _text(sort_key),
        "deadline": shared["deadline"],
        "expiresAt": _number(expires),
    }
    table = settings.table_name()
    for _ in range(START_ATTEMPTS):
        call_budget.require_call_budget(budget_deadline, START_READ_STEP)
        seen = _read_plain(current_key(sub))
        previous = _open_play(sub, seen, started_at, budget_deadline)
        items: list[dict[str, Any]] = [
            {
                "Update": {
                    "TableName": table,
                    **_increment_update(sub, started_at, "plays", allowance),
                }
            },
            {"Put": {"TableName": table, "Item": current_item, **_current_condition(seen)}},
            {
                "Put": {
                    "TableName": table,
                    "Item": session_item,
                    "ConditionExpression": "attribute_not_exists(PK)",
                }
            },
            {
                "Put": {
                    "TableName": table,
                    "Item": play_item,
                    "ConditionExpression": "attribute_not_exists(PK)",
                }
            },
        ]
        if previous is not None:
            items += _abandon_items(sub, previous)
        call_budget.require_call_budget(budget_deadline, START_WRITE_STEP)
        codes = _transact(items)
        if codes is None:
            return StartOutcome.STARTED
        if codes[:1] == [CONDITION_FAILED_REASON]:
            return StartOutcome.DAILY_LIMIT
        if not any(code in RETRYABLE_REASONS for code in codes):
            raise StorageError("table write failed")
    raise StorageError("table write failed")


def get_session(sub: str, session_id: str) -> dict[str, object] | None:
    """The ``SESSION#`` item as plain values, or ``None`` when there is none.

    The item is returned whatever its ``expiresAt``: the caller decides with
    ``sessions.finish_state`` (404, 410 or 409). ``timeline`` is a ``Timeline`` and ``settings``
    a ``PlaySettings``; ``deadline``, ``expiresAt``, ``startedAt`` are epoch seconds, ``finished``
    a bool, plus ``playSortKey``, ``videoId``, ``title`` and ``artist``. An item that does not
    have this shape raises ``StorageError``.
    """
    try:
        response = CLIENT.get_item(
            TableName=settings.table_name(),
            Key=session_key(sub, session_id).as_item(),
            ConsistentRead=True,
        )
    except (ClientError, BotoCoreError) as error:
        raise StorageError("table read failed") from error
    raw = response.get("Item")
    if raw is None:
        return None
    try:
        item = _plain({name: value for name, value in raw.items() if name != "timeline"})
        for name, expected in _SESSION_SHAPE.items():
            if type(item.get(name)) is not expected:
                raise ValueError("unexpected session attribute")
        parsed = parse_play_settings(item.get("settings"))
        if not isinstance(parsed, PlaySettings):
            raise ValueError("unexpected session settings")
        item["settings"] = parsed
        item["timeline"] = _timeline_from_blob(raw)
    except (KeyError, TypeError, ValueError, OSError, EOFError, ArithmeticError) as error:
        raise StorageError("stored session is not valid") from error
    return item


def put_log(sub: str, session_id: str, events: object, now: datetime) -> None:
    """Store the submitted event log (gzip JSON, ``event_log_retention_seconds``), idempotent.

    A plain ``PutItem`` on ``LOG#<sessionId>`` before the finish transaction (SDR 3.5), so a
    repeated finish overwrites the same item. ``events`` must be JSON data. A compressed log
    over ``MAX_LOG_BYTES`` (the item limit is 400 KB, key and names included) raises
    ``ValueError`` before any write: it is a client-size error, not a storage failure.
    """
    body = json.dumps(events, separators=(",", ":"), allow_nan=False).encode("utf-8")
    blob = gzip.compress(body, mtime=0)
    if len(blob) > MAX_LOG_BYTES:
        raise ValueError("event log is too large")
    item: dict[str, Any] = {
        **log_key(sub, session_id).as_item(),
        "log": {"B": blob},
        "expiresAt": _number(sessions.epoch(now) + settings.limits().event_log_retention_seconds),
    }
    try:
        CLIENT.put_item(TableName=settings.table_name(), Item=item)
    except (ClientError, BotoCoreError) as error:
        raise StorageError("table write failed") from error


def _result_attributes(result: sessions.ResultSummary | sessions.PlayRejection) -> dict[str, Any]:
    if isinstance(result, sessions.PlayRejection):
        attributes: dict[str, Any] = {
            "status": _text(STATUS_REJECTED),
            "reason": _text(result.reason),
        }
        if result.event_index is not None:
            attributes["eventIndex"] = _number(result.event_index)
        return attributes
    return {
        "status": _text(STATUS_ACCEPTED),
        "score": _number(result.score),
        "rank": _text(result.rank),
        "accuracyBp": _number(result.accuracy_bp),
        "hitRateBp": _number(result.hit_rate_bp),
        "maxCombo": _number(result.max_combo),
        "settings": _settings_attribute(result.settings),
        "seeked": {"BOOL": result.seeked},
        "title": _text(result.title),
        "artist": _text(result.artist),
        "date": _number(sessions.epoch(result.date)),
    }


def finish_session(
    sub: str,
    session_id: str,
    play_sort_key: str,
    result: sessions.ResultSummary | sessions.PlayRejection,
) -> FinishOutcome:
    """Record the outcome of a play in one transaction (8.5, 8.7, 8.10, 9.3).

    The ``PLAY#`` item (``play_sort_key`` is the ``playSortKey`` of the session) becomes
    ``accepted`` with the summary or ``rejected`` with the reason, only while its status is
    ``started``; the session is marked finished while it exists and is open; and the score is
    added to ``TOTAL`` only for an accepted play. When a condition fails (the play was already
    finished or abandoned) nothing is written: ``NOT_OPEN``, and the stored result is unchanged.
    Any other failure raises ``StorageError``.
    """
    sessions.encode_token(play_sort_key)
    table = settings.table_name()
    items: list[dict[str, Any]] = [
        {
            "Update": {
                "TableName": table,
                "Key": Key(_sub(sub), play_sort_key).as_item(),
                **_update_set(
                    _result_attributes(result),
                    "#status = :started",
                    {":started": _text(sessions.STATUS_STARTED)},
                ),
            }
        },
        {
            "Update": {
                "TableName": table,
                "Key": session_key(sub, session_id).as_item(),
                **_update_set(
                    {"finished": {"BOOL": True}},
                    "attribute_exists(PK) AND #finished = :open",
                    {":open": {"BOOL": False}},
                ),
            }
        },
    ]
    if isinstance(result, sessions.ResultSummary):
        items.append(
            {
                "Update": {
                    "TableName": table,
                    "Key": total_key(sub).as_item(),
                    "UpdateExpression": "ADD #total :score",
                    "ExpressionAttributeNames": {"#total": "total"},
                    "ExpressionAttributeValues": {":score": _number(result.score)},
                }
            }
        )
    codes = _transact(items)
    if codes is None:
        return FinishOutcome.RECORDED
    if CONDITION_FAILED_REASON in codes:
        return FinishOutcome.NOT_OPEN
    raise StorageError("table write failed")


HISTORY_ATTRIBUTES = (
    "PK",
    "SK",
    "status",
    "deadline",
    "startedAt",
    "videoId",
    "title",
    "artist",
    "settings",
    "score",
    "rank",
    "accuracyBp",
    "hitRateBp",
    "maxCombo",
    "seeked",
    "reason",
)  # what the history entry is built from; guarded by
# test_every_stored_play_variant_reads_back_through_the_projection_into_an_entry


def list_plays(sub: str, after: str | None = None) -> PlayPage:
    """One page of ``PLAY#`` items, newest first, ``PAGE_SIZE`` per page (9.1).

    ``after`` is the sort key a continuation token holds (``sessions.decode_token``); the key
    is always built as ``USER#<sub>`` plus that sort key, so a token cannot reach another
    player. Anything that is not a play sort key raises ``ValueError``. The items are plain
    values with ``PK`` and ``SK``; ``next_after`` is the sort key of the last item of the page
    when more follow, else ``None``.
    """
    pk = _sub(sub)
    request: dict[str, Any] = {
        "TableName": settings.table_name(),
        "KeyConditionExpression": "PK = :pk AND begins_with(SK, :prefix)",
        "ExpressionAttributeValues": {":pk": _text(pk), ":prefix": _text(PLAY_PREFIX)},
        "ProjectionExpression": ", ".join(f"#{name}" for name in HISTORY_ATTRIBUTES),
        "ExpressionAttributeNames": {f"#{name}": name for name in HISTORY_ATTRIBUTES},
        "ScanIndexForward": False,
        "Limit": PAGE_SIZE + 1,
        "ConsistentRead": True,
    }
    if after is not None:
        sessions.encode_token(after)
        request["ExclusiveStartKey"] = Key(pk, after).as_item()
    try:
        response = CLIENT.query(**request)
        found = [_plain(item) for item in response["Items"]]
    except (ClientError, BotoCoreError, KeyError, TypeError, ValueError, ArithmeticError) as error:
        raise StorageError("table read failed") from error
    page = found[:PAGE_SIZE]
    more = len(found) > PAGE_SIZE
    return PlayPage(tuple(page), str(page[-1]["SK"]) if more else None)


def get_total(sub: str) -> int:
    """The lifetime total of accepted scores; 0 when the player has none (9.2, 9.3)."""
    item = _read_plain(total_key(sub))
    if item is None:
        return 0
    total = item.get("total")
    if type(total) is not int:
        raise StorageError("stored total is not valid")
    return total


# --------------------------------------------------------------------------- deletion


@dataclass(frozen=True, slots=True)
class UserItems:
    """One page of the sort keys of a player's items, without the tombstone.

    ``voucher_links`` holds the HMAC of every ``VOUCHER#<hmac>`` link whose voucher can be
    addressed; ``removable`` holds every other sort key.
    """

    removable: tuple[str, ...]
    voucher_links: tuple[str, ...]


def put_tombstone(sub: str, now: datetime) -> None:
    """Write the ``DELETED`` tombstone with a one-hour ``expiresAt``; idempotent (10.4)."""
    item = {
        **deleted_key(sub).as_item(),
        "expiresAt": _number(_epoch(now) + TOMBSTONE_TTL_SECONDS),
    }
    try:
        CLIENT.put_item(TableName=settings.table_name(), Item=item)
    except (ClientError, BotoCoreError) as error:
        raise StorageError("table write failed") from error


def _split_user_items(sort_keys: Sequence[str]) -> UserItems:
    removable: list[str] = []
    links: list[str] = []
    for sort_key in sort_keys:
        if sort_key == DELETED_SORT_KEY:
            continue
        suffix = sort_key.removeprefix(VOUCHER_LINK_PREFIX)
        if sort_key.startswith(VOUCHER_LINK_PREFIX) and VOUCHER_HMAC_PATTERN.fullmatch(suffix):
            links.append(suffix)
        else:
            removable.append(sort_key)
    return UserItems(tuple(removable), tuple(links))


def iter_user_items(sub: str, deadline: float) -> Iterator[UserItems]:
    """The sort keys of every ``USER#<sub>`` item except the tombstone, one Query page at a time.

    Keys only (no attributes), strongly consistent. The caller may delete a page before asking
    for the next one. No Query starts unless the time left to ``deadline`` (a
    ``call_budget.now`` value) covers its worst case; otherwise ``BudgetExhausted`` is raised.
    """
    request: dict[str, Any] = {
        "TableName": settings.table_name(),
        "KeyConditionExpression": "PK = :pk",
        "ExpressionAttributeValues": {":pk": _text(_sub(sub))},
        "ProjectionExpression": "SK",
        "ConsistentRead": True,
    }
    while True:
        call_budget.require_call_budget(deadline)
        try:
            response = CLIENT.query(**request)
            sort_keys = [str(item["SK"]["S"]) for item in response["Items"]]
        except (ClientError, BotoCoreError, KeyError, TypeError) as error:
            raise StorageError("table read failed") from error
        yield _split_user_items(sort_keys)
        last = response.get("LastEvaluatedKey")
        if last is None:
            return
        request["ExclusiveStartKey"] = last


def delete_user_items(sub: str, sort_keys: Sequence[str], deadline: float) -> None:
    """Delete ``USER#<sub>`` items in batches of 25; idempotent, never the tombstone.

    Unprocessed items are retried with a short backoff, at most ``BATCH_ATTEMPTS`` times. No
    call starts unless the time left to ``deadline`` (a ``call_budget.now`` value) covers its
    worst case; what cannot be deleted in time raises ``BudgetExhausted`` (or ``StorageError``
    when a call fails) so the caller reports an incomplete deletion.
    """
    pk = _sub(sub)
    if DELETED_SORT_KEY in sort_keys:
        raise ValueError("the tombstone is never deleted here")
    table = settings.table_name()
    for start in range(0, len(sort_keys), BATCH_DELETE_LIMIT):
        pending: list[Any] = [
            {"DeleteRequest": {"Key": Key(pk, sort_key).as_item()}}
            for sort_key in sort_keys[start : start + BATCH_DELETE_LIMIT]
        ]
        for attempt in range(BATCH_ATTEMPTS):
            call_budget.require_call_budget(deadline)
            try:
                response = CLIENT.batch_write_item(RequestItems={table: pending})
            except (ClientError, BotoCoreError) as error:
                raise StorageError("table write failed") from error
            pending = response.get("UnprocessedItems", {}).get(table, [])
            if not pending:
                break
            time.sleep(min(0.05 * 2**attempt, 0.5))
        else:
            raise StorageError("table write did not finish")


def detach_voucher(voucher_hmac: str) -> bool:
    """Remove ``usedBy`` from an issued voucher; ``False`` when the voucher no longer exists.

    The condition ``attribute_exists(PK)`` makes the update never create an item. ``usedAt``
    stays, so the voucher stays used (10.2).
    """
    try:
        CLIENT.update_item(
            TableName=settings.table_name(),
            Key=voucher_key(voucher_hmac).as_item(),
            UpdateExpression="REMOVE usedBy",
            ConditionExpression="attribute_exists(PK)",
        )
    except ClientError as error:
        if _is_condition_failure(error):
            return False
        raise StorageError("table write failed") from error
    except BotoCoreError as error:
        raise StorageError("table write failed") from error
    return True


def delete_voucher_link(sub: str, voucher_hmac: str) -> None:
    """Delete the ``USER#<sub>`` / ``VOUCHER#<hmac>`` link; idempotent."""
    try:
        CLIENT.delete_item(
            TableName=settings.table_name(), Key=user_voucher_key(sub, voucher_hmac).as_item()
        )
    except (ClientError, BotoCoreError) as error:
        raise StorageError("table write failed") from error
