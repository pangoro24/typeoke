"""Table keys and the deleted-account tombstone, through the handler wrapper."""

import io
import json
from collections.abc import Callable
from datetime import UTC, date, datetime
from typing import Any

import boto3
import pytest
from botocore.exceptions import ClientError, ConnectTimeoutError

from tests.test_api import SETTINGS, SUB, make_event
from typeoke_core import api, db, settings

OTHER_SUB = "99999999-8888-7777-6666-abcdefabcdef"
HMAC = "ab12" * 16
PAST = 1  # epoch seconds long ago: an expired item that TTL has not removed yet


def put_tombstone(table: str, sub: str, expires_at: int | None = None) -> None:
    item: dict[str, Any] = {"PK": {"S": f"USER#{sub}"}, "SK": {"S": "DELETED"}}
    if expires_at is not None:
        item["expiresAt"] = {"N": str(expires_at)}
    boto3.client("dynamodb", region_name="us-east-1").put_item(TableName=table, Item=item)


class Logic:
    """Handler logic that records whether it ran."""

    def __init__(self) -> None:
        self.calls = 0

    def __call__(self, request: api.Request, _settings: settings.CommonSettings) -> api.Reply:
        self.calls += 1
        return api.Reply({"sub": request.sub})


def call(
    logic: Logic,
    event: dict[str, Any] | None = None,
    *,
    check: Callable[[str], bool] | None = db.is_deleted,
    schema: str | None = None,
) -> tuple[int, dict[str, Any]]:
    result = api.handle(
        event or make_event(),
        logic,
        lambda: SETTINGS,
        tombstone_check=check,
        schema=schema,
    )
    return result["statusCode"], json.loads(result["body"])


@pytest.mark.usefixtures("fixed_now")
def test_without_a_tombstone_the_logic_runs(table_name: str) -> None:
    logic = Logic()
    assert call(logic) == (200, {"sub": SUB})
    assert logic.calls == 1


def test_a_tombstone_answers_unauthenticated_and_skips_the_logic(table_name: str) -> None:
    put_tombstone(table_name, SUB)
    logic = Logic()
    status, body = call(logic)
    assert status == 401
    assert body == {"code": "UNAUTHENTICATED", "message": api.ERRORS["UNAUTHENTICATED"].message}
    assert logic.calls == 0


def test_a_tombstone_past_its_expiry_still_blocks(table_name: str) -> None:
    put_tombstone(table_name, SUB, expires_at=PAST)
    logic = Logic()
    assert call(logic)[0] == 401
    assert logic.calls == 0


def test_the_delete_route_runs_without_the_check_and_resumes(table_name: str) -> None:
    put_tombstone(table_name, SUB)
    logic = Logic()
    assert call(logic, check=None) == (200, {"sub": SUB})
    assert logic.calls == 1


def test_another_accounts_tombstone_does_not_block(table_name: str) -> None:
    put_tombstone(table_name, OTHER_SUB)
    logic = Logic()
    assert call(logic)[0] == 200


def test_the_key_comes_from_the_claims_not_from_the_request(table_name: str) -> None:
    put_tombstone(table_name, OTHER_SUB)
    event = make_event(
        headers={"x-sub": OTHER_SUB},
        queryStringParameters={"sub": OTHER_SUB},
        pathParameters={"sub": OTHER_SUB},
    )
    assert call(Logic(), event)[0] == 200
    put_tombstone(table_name, SUB)
    assert call(Logic(), event)[0] == 401


def test_a_storage_error_is_an_internal_error_and_skips_the_logic(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("TABLE_NAME", "tb-test-missing")
    logic = Logic()
    status, body = call(logic)
    assert status == 500
    assert body == {"code": "INTERNAL_ERROR", "message": api.ERRORS["INTERNAL_ERROR"].message}
    assert logic.calls == 0


def test_is_deleted_never_answers_false_on_a_storage_error(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    class Failing:
        def get_item(self, **_: object) -> None:
            raise ConnectTimeoutError(endpoint_url="https://secret-endpoint.invalid")

    monkeypatch.setattr(db, "CLIENT", Failing())
    with pytest.raises(db.StorageError) as caught:
        db.is_deleted(SUB)
    assert "secret-endpoint" not in str(caught.value)


def test_an_empty_table_name_fails_closed(table_name: str, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("TABLE_NAME", " ")
    logic = Logic()
    assert call(logic)[0] == 500
    assert logic.calls == 0


def test_the_tombstone_option_is_required() -> None:
    with pytest.raises(TypeError):
        api.handle(make_event(), Logic(), lambda: SETTINGS)  # type: ignore[call-arg]


def test_the_check_runs_before_the_body_is_read(table_name: str) -> None:
    put_tombstone(table_name, SUB)
    logic = Logic()
    too_big = make_event({"code": "x" * 5000})
    assert call(logic, too_big, schema="voucher")[1]["code"] == "UNAUTHENTICATED"
    assert logic.calls == 0


@pytest.mark.parametrize(
    "event",
    [
        make_event(client_id="another-client"),
        make_event(token_use="id"),
        make_event(sub=None),
        make_event(sub="a#b"),
    ],
)
def test_the_check_is_skipped_when_the_claims_fail(event: dict[str, Any]) -> None:
    seen: list[str] = []

    def recording(sub: str) -> bool:
        seen.append(sub)
        return False

    logic = Logic()
    assert call(logic, event, check=recording)[1]["code"] == "UNAUTHENTICATED"
    assert seen == []
    assert logic.calls == 0


def test_a_verified_sub_is_the_only_value_given_to_the_check() -> None:
    seen: list[str] = []

    def recording(sub: str) -> bool:
        seen.append(sub)
        return False

    call(Logic(), check=recording)
    assert seen == [SUB]


def test_a_storage_error_leaves_no_upstream_text_in_the_logs(
    table_name: str, monkeypatch: pytest.MonkeyPatch, log_output: io.StringIO
) -> None:
    upstream = "arn:aws:dynamodb:us-east-1:ACCOUNT-FAKE:table/secret AccessDenied"

    class Denied:
        def get_item(self, **_: object) -> None:
            raise ClientError(
                {"Error": {"Code": "AccessDeniedException", "Message": upstream}}, "GetItem"
            )

    monkeypatch.setattr(db, "CLIENT", Denied())
    status, body = call(Logic())
    logged = log_output.getvalue()
    assert status == 500
    assert "StorageError" in logged
    for text in ("ACCOUNT-FAKE", "AccessDenied", "arn:aws"):
        assert text not in logged
        assert text not in json.dumps(body)


def test_isolation_first_test_writes_a_tombstone(table_name: str) -> None:
    put_tombstone(table_name, SUB)
    assert db.is_deleted(SUB)


def test_isolation_next_test_finds_the_table_empty(table_name: str) -> None:
    assert not db.is_deleted(SUB)
    items = boto3.client("dynamodb", region_name="us-east-1").scan(TableName=table_name)
    assert items["Count"] == 0


USER_KEYS = [
    (lambda: db.plan_key(SUB), "PLAN"),
    (lambda: db.day_key(SUB, date(2026, 12, 6)), "DAY#2026-12-06"),
    (lambda: db.total_key(SUB), "TOTAL"),
    (lambda: db.current_key(SUB), "CURRENT"),
    (lambda: db.session_key(SUB, "sess-1"), "SESSION#sess-1"),
    (
        lambda: db.play_key(SUB, datetime(2026, 12, 6, 12, 0, tzinfo=UTC), "sess-1"),
        "PLAY#2026-12-06T12:00:00Z#sess-1",
    ),
    (lambda: db.log_key(SUB, "sess-1"), "LOG#sess-1"),
    (lambda: db.user_voucher_key(SUB, HMAC), f"VOUCHER#{HMAC}"),
    (lambda: db.deleted_key(SUB), "DELETED"),
]


@pytest.mark.parametrize(("build", "sort_key"), USER_KEYS)
def test_every_user_key_starts_from_the_sub(build: Any, sort_key: str) -> None:
    key = build()
    assert key == db.Key(f"USER#{SUB}", sort_key)
    assert key.as_item() == {"PK": {"S": f"USER#{SUB}"}, "SK": {"S": sort_key}}


def test_song_and_voucher_keys() -> None:
    assert db.song_key("dQw4w9WgXcQ") == db.Key("SONG#dQw4w9WgXcQ", "SONG")
    assert db.voucher_key(HMAC) == db.Key(f"VOUCHER#{HMAC}", "META")


@pytest.mark.parametrize("sub", ["", "a#b", "USER#x", "a" * 65, "../x", "a b"])
def test_a_sub_outside_the_claims_format_builds_no_key(sub: str) -> None:
    with pytest.raises(ValueError):
        db.plan_key(sub)


@pytest.mark.parametrize("segment", ["", "a#b", "x" * 200, "a b"])
def test_an_id_that_could_alter_the_key_shape_is_refused(segment: str) -> None:
    with pytest.raises(ValueError):
        db.session_key(SUB, segment)
    with pytest.raises(ValueError):
        db.song_key(segment)
    with pytest.raises(ValueError):
        db.voucher_key(segment)


def test_a_day_key_refuses_a_datetime() -> None:
    with pytest.raises(ValueError):
        db.day_key(SUB, datetime(2026, 12, 6, 12, 0, tzinfo=UTC))


@pytest.mark.parametrize("video_id", ["short", "x" * 12, "abc def ghi", "abc#defghij", ""])
def test_a_video_id_must_have_the_eleven_character_format(video_id: str) -> None:
    with pytest.raises(ValueError):
        db.song_key(video_id)


@pytest.mark.parametrize("session_id", ["a_b", "x" * 65])
def test_a_session_id_must_have_the_documented_format(session_id: str) -> None:
    for build in (db.session_key, db.log_key):
        with pytest.raises(ValueError):
            build(SUB, session_id)
    with pytest.raises(ValueError):
        db.play_key(SUB, datetime(2026, 12, 6, tzinfo=UTC), session_id)


def test_the_play_key_needs_a_timezone() -> None:
    with pytest.raises(ValueError):
        db.play_key(SUB, datetime(2026, 12, 6, 12, 0), "sess-1")
