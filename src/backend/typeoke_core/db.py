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
from dataclasses import dataclass
from datetime import UTC, date, datetime
from typing import Any

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

from typeoke_core import settings
from typeoke_core.lyrics import ResolvedSong, SongSummary
from typeoke_core.models import Timeline, timeline_from_json, timeline_to_json

REGION = "us-east-1"
# Formats of docs/openapi.yaml: sessionId is settings.SUB_PATTERN, videoId is 11 characters.
# The voucher HMAC encoding is not documented yet, so it only gets a safe character set.
VIDEO_ID_PATTERN = re.compile(r"^[A-Za-z0-9_-]{11}$")
SEGMENT_PATTERN = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
DELETED_SORT_KEY = "DELETED"
DAY_ITEM_TTL_SECONDS = 2 * 24 * 3600
CONDITION_FAILED = "ConditionalCheckFailedException"

CLIENT = boto3.client(
    "dynamodb",
    region_name=REGION,
    config=Config(
        connect_timeout=2,
        read_timeout=3,
        retries={"max_attempts": 2, "mode": "standard"},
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
    return Key(_sub(sub), f"VOUCHER#{_segment(voucher_hmac)}")


def deleted_key(sub: str) -> Key:
    return Key(_sub(sub), DELETED_SORT_KEY)


def song_key(video_id: str) -> Key:
    return Key(f"SONG#{_segment(video_id, VIDEO_ID_PATTERN)}", "SONG")


def voucher_key(voucher_hmac: str) -> Key:
    """An issued voucher (``VOUCHER#<hmac>`` / ``META``)."""
    return Key(f"VOUCHER#{_segment(voucher_hmac)}", "META")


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
    """Store a negative outcome for ``negative_cache_seconds``; the first writer wins."""
    item: dict[str, Any] = {"outcome": {"S": code}}
    return _put_entry(video_id, item, now, settings.limits().negative_cache_seconds)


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


def resolutions_today(sub: str, now: datetime) -> int:
    """New-song resolutions already counted for the player on the UTC day of ``now``."""
    try:
        response = CLIENT.get_item(
            TableName=settings.table_name(),
            Key=_today(sub, now).as_item(),
            ConsistentRead=True,
            ProjectionExpression="resolutions",
        )
        return int(response.get("Item", {}).get("resolutions", {"N": "0"})["N"])
    except (ClientError, BotoCoreError, KeyError, ValueError) as error:
        raise StorageError("table read failed") from error


def count_resolution(sub: str, now: datetime, limit: int) -> bool:
    """Add one resolution to the day counter while it is below ``limit`` (atomic).

    Returns ``False`` when the limit was already reached. The item expires 2 days after
    ``now``; the counter and the TTL live on the ``DAY#`` item of the player.
    """
    try:
        CLIENT.update_item(
            TableName=settings.table_name(),
            Key=_today(sub, now).as_item(),
            UpdateExpression="SET resolutions = if_not_exists(resolutions, :zero) + :one, "
            "expiresAt = :expires",
            ConditionExpression="attribute_not_exists(resolutions) OR resolutions < :limit",
            ExpressionAttributeValues={
                ":zero": {"N": "0"},
                ":one": {"N": "1"},
                ":limit": {"N": str(limit)},
                ":expires": {"N": str(_epoch(now) + DAY_ITEM_TTL_SECONDS)},
            },
        )
    except ClientError as error:
        if _is_condition_failure(error):
            return False
        raise StorageError("table write failed") from error
    except BotoCoreError as error:
        raise StorageError("table write failed") from error
    return True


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
