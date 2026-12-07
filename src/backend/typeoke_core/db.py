"""The DynamoDB table: key builders for every item of the layout and the tombstone read.

This is the one integration module for the table; its client is created once at import.
It holds no business rules. Every user key is built from the ``sub`` of the verified claims
(a value that does not look like one builds no key). A storage failure raises
``StorageError`` with a fixed message (never the upstream text) so the caller refuses the
request instead of letting it through.
"""

import re
from dataclasses import dataclass
from datetime import UTC, date, datetime

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

from typeoke_core import settings

REGION = "us-east-1"
# Formats of docs/openapi.yaml: sessionId is settings.SUB_PATTERN, videoId is 11 characters.
# The voucher HMAC encoding is not documented yet, so it only gets a safe character set.
VIDEO_ID_PATTERN = re.compile(r"^[A-Za-z0-9_-]{11}$")
SEGMENT_PATTERN = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
DELETED_SORT_KEY = "DELETED"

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
