"""The song cache and the resolution counter of the table (criteria 4.10-4.12, 4.14, 4.17)."""

from datetime import UTC, datetime, timedelta
from typing import Any

import boto3
import pytest
from botocore.exceptions import BotoCoreError, ClientError, ConnectTimeoutError

from tests.test_api import SUB
from typeoke_core import db
from typeoke_core.lyrics import (
    LrclibRecord,
    ModelSong,
    ResolvedSong,
    VideoFacts,
    build_song,
)

VIDEO_ID = "dQw4w9WgXcQ"
NOW = datetime(2026, 12, 6, 12, 0, tzinfo=UTC)
LRC = "[00:10.00]hello bright moon\n[00:20.00]sky up high\n[00:24.50]la la la"
DAY = "DAY#2026-12-06"


def make_song() -> ResolvedSong:
    video = VideoFacts("Fake Title", "Fake Channel", 210)
    model = ModelSong("Fake Artist", "Fake Track", "en")
    return build_song(VIDEO_ID, video, model, LrclibRecord(False, LRC))


def raw_item(table: str, pk: str, sk: str) -> dict[str, Any]:
    client = boto3.client("dynamodb", region_name="us-east-1")
    item: dict[str, Any] = client.get_item(
        TableName=table, Key={"PK": {"S": pk}, "SK": {"S": sk}}
    ).get("Item", {})
    return item


def test_a_stored_song_is_read_back_with_its_timeline(table_name: str) -> None:
    song = make_song()
    assert db.put_song(VIDEO_ID, song, NOW) is True
    cached = db.get_song(VIDEO_ID, NOW + timedelta(days=29))
    assert cached == db.CachedSong(song.summary, song.timeline)


def test_a_song_lives_thirty_days(table_name: str) -> None:
    db.put_song(VIDEO_ID, make_song(), NOW)
    item = raw_item(table_name, f"SONG#{VIDEO_ID}", "SONG")
    assert int(item["expiresAt"]["N"]) == int((NOW + timedelta(days=30)).timestamp())


def test_a_negative_result_lives_one_day_and_keeps_its_code(table_name: str) -> None:
    assert db.put_negative(VIDEO_ID, "NO_SYNCED_LYRICS", NOW) is True
    item = raw_item(table_name, f"SONG#{VIDEO_ID}", "SONG")
    assert int(item["expiresAt"]["N"]) == int((NOW + timedelta(days=1)).timestamp())
    assert db.get_song(VIDEO_ID, NOW) == db.NegativeResult("NO_SYNCED_LYRICS")


def test_no_entry_is_none(table_name: str) -> None:
    assert db.get_song(VIDEO_ID, NOW) is None


def test_an_expired_but_present_song_is_absent(table_name: str) -> None:
    db.put_song(VIDEO_ID, make_song(), NOW)
    assert raw_item(table_name, f"SONG#{VIDEO_ID}", "SONG")
    assert db.get_song(VIDEO_ID, NOW + timedelta(days=30)) is None
    assert db.get_song(VIDEO_ID, NOW + timedelta(days=31)) is None


def test_an_expired_but_present_negative_entry_is_absent(table_name: str) -> None:
    db.put_negative(VIDEO_ID, "NOT_A_SONG", NOW)
    assert raw_item(table_name, f"SONG#{VIDEO_ID}", "SONG")
    assert db.get_song(VIDEO_ID, NOW + timedelta(days=1)) is None


def test_the_first_writer_wins(table_name: str) -> None:
    assert db.put_negative(VIDEO_ID, "NOT_A_SONG", NOW) is True
    assert db.put_negative(VIDEO_ID, "NO_SYNCED_LYRICS", NOW) is False
    assert db.put_song(VIDEO_ID, make_song(), NOW) is False
    assert db.get_song(VIDEO_ID, NOW) == db.NegativeResult("NOT_A_SONG")


def test_a_write_replaces_an_expired_entry(table_name: str) -> None:
    db.put_negative(VIDEO_ID, "NOT_A_SONG", NOW)
    later = NOW + timedelta(days=2)
    assert db.put_song(VIDEO_ID, make_song(), later) is True
    assert isinstance(db.get_song(VIDEO_ID, later), db.CachedSong)


def test_a_stored_item_with_a_broken_shape_is_a_storage_error(table_name: str) -> None:
    client = boto3.client("dynamodb", region_name="us-east-1")
    client.put_item(
        TableName=table_name,
        Item={
            "PK": {"S": f"SONG#{VIDEO_ID}"},
            "SK": {"S": "SONG"},
            "summary": {"S": "{}"},
            "expiresAt": {"N": str(int((NOW + timedelta(days=1)).timestamp()))},
        },
    )
    with pytest.raises(db.StorageError):
        db.get_song(VIDEO_ID, NOW)


def test_a_video_id_outside_the_format_builds_no_key(table_name: str) -> None:
    with pytest.raises(ValueError):
        db.get_song("short", NOW)


def test_the_counter_stops_at_the_limit(table_name: str) -> None:
    assert db.resolutions_today(SUB, NOW) == 0
    results = [db.count_resolution(SUB, NOW, 10) for _ in range(11)]
    assert results == [True] * 10 + [False]
    assert db.resolutions_today(SUB, NOW) == 10


def test_the_counter_is_per_player_and_per_utc_day(table_name: str) -> None:
    other = "99999999-8888-7777-6666-abcdefabcdef"
    db.count_resolution(SUB, NOW, 10)
    assert db.resolutions_today(other, NOW) == 0
    assert db.resolutions_today(SUB, NOW + timedelta(days=1)) == 0
    late = datetime(2026, 12, 6, 23, 59, tzinfo=UTC)
    assert db.resolutions_today(SUB, late) == 1


def test_the_day_item_expires_two_days_after_the_count(table_name: str) -> None:
    db.count_resolution(SUB, NOW, 10)
    item = raw_item(table_name, f"USER#{SUB}", DAY)
    assert int(item["expiresAt"]["N"]) == int((NOW + timedelta(days=2)).timestamp())


def test_uncounting_gives_the_resolution_back_and_never_goes_below_zero(table_name: str) -> None:
    db.count_resolution(SUB, NOW, 10)
    db.uncount_resolution(SUB, NOW)
    assert db.resolutions_today(SUB, NOW) == 0
    db.uncount_resolution(SUB, NOW)
    assert db.resolutions_today(SUB, NOW) == 0
    other_day = NOW + timedelta(days=1)
    db.uncount_resolution(SUB, other_day)
    assert db.resolutions_today(SUB, other_day) == 0


class Failing:
    """A client whose every call fails with the given error."""

    def __init__(self, error: Exception) -> None:
        self.error = error

    def __getattr__(self, name: str) -> Any:
        def fail(**_: object) -> None:
            raise self.error

        return fail


DENIED = ClientError({"Error": {"Code": "AccessDeniedException", "Message": "secret"}}, "Op")
TIMEOUT = ConnectTimeoutError(endpoint_url="https://secret-endpoint.invalid")


@pytest.mark.parametrize("error", [DENIED, TIMEOUT])
def test_storage_failures_raise_a_storage_error_without_upstream_text(
    table_name: str, monkeypatch: pytest.MonkeyPatch, error: ClientError | BotoCoreError
) -> None:
    monkeypatch.setattr(db, "CLIENT", Failing(error))
    calls: list[Any] = [
        lambda: db.get_song(VIDEO_ID, NOW),
        lambda: db.put_song(VIDEO_ID, make_song(), NOW),
        lambda: db.put_negative(VIDEO_ID, "NOT_A_SONG", NOW),
        lambda: db.resolutions_today(SUB, NOW),
        lambda: db.count_resolution(SUB, NOW, 10),
        lambda: db.uncount_resolution(SUB, NOW),
    ]
    for call in calls:
        with pytest.raises(db.StorageError) as caught:
            call()
        assert "secret" not in str(caught.value)
