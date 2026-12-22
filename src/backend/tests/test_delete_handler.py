"""Account deletion end to end with moto (DynamoDB and Cognito IdP): ``DELETE /v1/me``.

One test or group per acceptance criterion 10.2, 10.3, 10.4, 10.5, 12.2 and 13.1, plus the
storage and identity helpers the route uses (batches, retries, error mapping).
"""

import io
import json
import time
from collections.abc import Callable, Iterator
from datetime import datetime, timedelta
from typing import Any

import boto3
import pytest
from botocore.exceptions import ConnectTimeoutError

from services.account import handler as account_handler
from services.delete import handler
from tests.test_api import CLIENT_ID, SUB, make_event
from tests.test_session_handler import OTHER, T0, assert_error
from typeoke_core import api, call_budget, cognito_admin, db, settings

USER = f"USER#{SUB}"
HMAC_USED = "a" * 64
HMAC_MISSING = "b" * 64
BAD_LINK = "VOUCHER#not-a-hmac"
SONG_ITEM: dict[str, Any] = {
    "PK": {"S": "SONG#abcdefghijk"},
    "SK": {"S": "SONG"},
    "expiresAt": {"N": "9999999999"},
}


@pytest.fixture(autouse=True, name="env")
def env_fixture(
    table_name: str, moto_client: Any, monkeypatch: pytest.MonkeyPatch, fixed_now: datetime
) -> str:
    for name, value in {
        "USER_POOL_ID": "pool-1",
        "APP_CLIENT_ID": CLIENT_ID,
        "MAX_PLAN_DAILY_SESSIONS": "100",
    }.items():
        monkeypatch.setenv(name, value)
    return table_name


@pytest.fixture(autouse=True, name="pool")
def pool_fixture(monkeypatch: pytest.MonkeyPatch) -> Iterator[str]:
    """A user pool holding the signed-in player, addressed by ``USER_POOL_ID``."""
    client = boto3.client("cognito-idp", region_name="us-east-2")
    pool_id: str = client.create_user_pool(PoolName="test-pool")["UserPool"]["Id"]
    client.admin_create_user(UserPoolId=pool_id, Username=SUB)
    monkeypatch.setenv("USER_POOL_ID", pool_id)
    yield pool_id
    client.delete_user_pool(UserPoolId=pool_id)


def usernames(pool_id: str) -> list[str]:
    client = boto3.client("cognito-idp", region_name="us-east-2")
    return [user["Username"] for user in client.list_users(UserPoolId=pool_id)["Users"]]


def run(sub: str = SUB, route: str = handler.DELETE_ROUTE) -> tuple[int, dict[str, Any]]:
    result = handler.lambda_handler(make_event(sub=sub, routeKey=route), object())
    return result["statusCode"], json.loads(result["body"])


def put(moto_client: Any, pk: str, sk: str, **attributes: dict[str, Any]) -> None:
    moto_client.put_item(
        TableName=settings.table_name(),
        Item={"PK": {"S": pk}, "SK": {"S": sk}, **attributes},
    )


def sort_keys(moto_client: Any, pk: str) -> set[str]:
    response = moto_client.query(
        TableName=settings.table_name(),
        KeyConditionExpression="PK = :pk",
        ExpressionAttributeValues={":pk": {"S": pk}},
        ConsistentRead=True,
    )
    return {item["SK"]["S"] for item in response["Items"]}


def item(moto_client: Any, pk: str, sk: str) -> dict[str, Any] | None:
    response = moto_client.get_item(
        TableName=settings.table_name(), Key={"PK": {"S": pk}, "SK": {"S": sk}}, ConsistentRead=True
    )
    found: dict[str, Any] | None = response.get("Item")
    return found


def seed(moto_client: Any, pk: str = USER) -> None:
    """One item of every kind of the layout, and two voucher links (one voucher is gone)."""
    for sk in (
        "PLAN",
        "DAY#2026-12-06",
        "TOTAL",
        "CURRENT",
        "SESSION#0b8c6a5e-1d2f-4a3b-9c4d-5e6f7a8b9c0d",
        "PLAY#2026-12-06T12:00:00Z#0b8c6a5e-1d2f-4a3b-9c4d-5e6f7a8b9c0d",
        "LOG#0b8c6a5e-1d2f-4a3b-9c4d-5e6f7a8b9c0d",
        f"VOUCHER#{HMAC_USED}",
        f"VOUCHER#{HMAC_MISSING}",
        BAD_LINK,
    ):
        put(moto_client, pk, sk)


def seed_vouchers(moto_client: Any) -> None:
    put(
        moto_client,
        f"VOUCHER#{HMAC_USED}",
        "META",
        plan={"S": "pro"},
        usedBy={"S": SUB},
        usedAt={"N": "1000"},
    )


# ---------------------------------------------------------------- 10.2, 10.3, 10.5 full deletion


def test_10_2_full_deletion_leaves_only_the_tombstone_and_deletes_the_user(
    moto_client: Any, pool: str, log_output: io.StringIO
) -> None:
    seed(moto_client)
    seed(moto_client, f"USER#{OTHER}")
    seed_vouchers(moto_client)
    put(moto_client, SONG_ITEM["PK"]["S"], "SONG", expiresAt=SONG_ITEM["expiresAt"])
    song_before = item(moto_client, SONG_ITEM["PK"]["S"], "SONG")

    assert run() == (200, {})

    assert sort_keys(moto_client, USER) == {"DELETED"}
    assert usernames(pool) == []
    assert len(sort_keys(moto_client, f"USER#{OTHER}")) == 10
    assert item(moto_client, SONG_ITEM["PK"]["S"], "SONG") == song_before
    voucher = item(moto_client, f"VOUCHER#{HMAC_USED}", "META")
    assert voucher is not None
    assert "usedBy" not in voucher and voucher["usedAt"] == {"N": "1000"}
    assert voucher["plan"] == {"S": "pro"}
    logged = log_output.getvalue()
    assert "account_deleted" in logged and "complete" in logged
    assert SUB in logged


def test_10_2_the_voucher_update_on_a_missing_voucher_creates_nothing(moto_client: Any) -> None:
    put(moto_client, USER, f"VOUCHER#{HMAC_MISSING}")

    status, _ = run()

    assert status == 200
    assert sort_keys(moto_client, USER) == {"DELETED"}
    assert sort_keys(moto_client, f"VOUCHER#{HMAC_MISSING}") == set()


def test_10_3_the_tombstone_expires_after_one_hour(moto_client: Any) -> None:
    assert run()[0] == 200
    tombstone = item(moto_client, USER, "DELETED")
    assert tombstone is not None
    assert tombstone["expiresAt"] == {"N": str(int((T0 + timedelta(hours=1)).timestamp()))}


def test_10_3_the_old_token_is_refused_on_another_route(moto_client: Any) -> None:
    assert run()[0] == 200
    event = make_event(sub=SUB, routeKey=account_handler.SUMMARY_ROUTE)

    result = account_handler.lambda_handler(event, object())

    assert_error((result["statusCode"], json.loads(result["body"])), 401, "UNAUTHENTICATED")


def test_a_user_that_is_already_gone_is_not_an_error(moto_client: Any, pool: str) -> None:
    cognito_admin.delete_user(pool, SUB)
    assert run() == (200, {})


def test_deleting_a_player_with_no_items_succeeds(moto_client: Any) -> None:
    assert run() == (200, {})
    assert sort_keys(moto_client, USER) == {"DELETED"}


# ------------------------------------------------------------------------ 10.4 incomplete + retry


def test_10_4_a_failure_after_the_item_deletes_keeps_the_user_and_a_retry_finishes(
    moto_client: Any, pool: str, monkeypatch: pytest.MonkeyPatch, log_output: io.StringIO
) -> None:
    seed(moto_client)
    seed_vouchers(moto_client)
    real_delete = cognito_admin.delete_user

    def failing(user_pool_id: str, sub: str) -> None:
        raise cognito_admin.IdentityError("user deletion failed")

    monkeypatch.setattr(cognito_admin, "delete_user", failing)
    assert_error(run(), 500, "DELETION_INCOMPLETE")
    assert usernames(pool) == [SUB]
    assert sort_keys(moto_client, USER) == {"DELETED"}
    assert "incomplete" in log_output.getvalue()

    monkeypatch.setattr(cognito_admin, "delete_user", real_delete)
    assert run() == (200, {})
    assert usernames(pool) == []
    assert sort_keys(moto_client, USER) == {"DELETED"}


def test_10_4_a_voucher_step_failure_keeps_the_links_so_a_retry_completes(
    moto_client: Any, pool: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    seed(moto_client)
    seed_vouchers(moto_client)
    real = db.detach_voucher

    def failing(voucher_hmac: str) -> bool:
        raise db.StorageError("table write failed")

    monkeypatch.setattr(db, "detach_voucher", failing)
    assert_error(run(), 500, "DELETION_INCOMPLETE")
    assert usernames(pool) == [SUB]
    assert sort_keys(moto_client, USER) == {
        "DELETED",
        f"VOUCHER#{HMAC_USED}",
        f"VOUCHER#{HMAC_MISSING}",
    }

    monkeypatch.setattr(db, "detach_voucher", real)
    assert run() == (200, {})
    assert sort_keys(moto_client, USER) == {"DELETED"}
    voucher = item(moto_client, f"VOUCHER#{HMAC_USED}", "META")
    assert voucher is not None and "usedBy" not in voucher


def test_10_4_a_passed_deadline_is_incomplete_before_any_step(
    moto_client: Any, pool: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    seed(moto_client)
    monkeypatch.setattr(handler, "DEADLINE_SECONDS", -1.0)

    assert_error(run(), 500, "DELETION_INCOMPLETE")

    assert usernames(pool) == [SUB]
    assert "PLAN" in sort_keys(moto_client, USER)


def test_10_4_a_deadline_between_pages_stops_the_deletion(
    moto_client: Any, pool: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    seed(moto_client)
    real = handler._within
    calls: list[int] = []

    def late(deadline: float) -> None:
        calls.append(1)
        if len(calls) > 3:
            raise call_budget.BudgetExhausted
        real(deadline)

    monkeypatch.setattr(handler, "_within", late)

    assert_error(run(), 500, "DELETION_INCOMPLETE")

    assert usernames(pool) == [SUB]
    assert "DELETED" in sort_keys(moto_client, USER)


class FakeClock:
    """The deadline clock; every dependency call that starts is recorded and takes time."""

    start = 1000.0

    def __init__(self, call_seconds: float) -> None:
        self.time = self.start
        self.call_seconds = call_seconds
        self.remaining_at_start: list[float] = []

    def now(self) -> float:
        return self.time

    def watch(self, target: Any, methods: tuple[str, ...], monkeypatch: pytest.MonkeyPatch) -> None:
        for name in methods:
            monkeypatch.setattr(target, name, self._timed(getattr(target, name)))

    def _timed(self, real: Callable[..., Any]) -> Callable[..., Any]:
        def call(**kwargs: Any) -> Any:
            self.remaining_at_start.append(self.start + handler.DEADLINE_SECONDS - self.time)
            result = real(**kwargs)
            self.time += self.call_seconds
            return result

        return call


COGNITO_CALLS = ("admin_user_global_sign_out", "admin_delete_user")
TABLE_CALLS = ("put_item", "query", "batch_write_item", "update_item", "delete_item")


def watched(clock: FakeClock, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(call_budget, "now", clock.now)
    clock.watch(cognito_admin.CLIENT, COGNITO_CALLS, monkeypatch)
    clock.watch(db.CLIENT, TABLE_CALLS, monkeypatch)


def test_10_4_no_call_starts_when_the_budget_is_below_the_worst_case(
    moto_client: Any, pool: str, monkeypatch: pytest.MonkeyPatch, log_output: io.StringIO
) -> None:
    seed(moto_client)
    clock = FakeClock(call_seconds=0.0)
    watched(clock, monkeypatch)
    monkeypatch.setattr(handler, "DEADLINE_SECONDS", call_budget.CALL_WORST_CASE_SECONDS - 0.1)

    assert_error(run(), 500, "DELETION_INCOMPLETE")

    assert clock.remaining_at_start == []
    assert usernames(pool) == [SUB]
    assert "PLAN" in sort_keys(moto_client, USER)
    assert "sign_out" in log_output.getvalue()


def test_10_4_slow_calls_stop_the_deletion_before_the_budget_runs_out(
    moto_client: Any, pool: str, monkeypatch: pytest.MonkeyPatch, log_output: io.StringIO
) -> None:
    seed(moto_client)
    clock = FakeClock(call_seconds=3.0)
    watched(clock, monkeypatch)

    assert_error(run(), 500, "DELETION_INCOMPLETE")

    assert clock.remaining_at_start, "the first calls start while the budget covers them"
    assert min(clock.remaining_at_start) >= call_budget.CALL_WORST_CASE_SECONDS
    assert clock.time - clock.start < handler.DEADLINE_SECONDS
    assert usernames(pool) == [SUB]
    assert '"step":"delete_items"' in log_output.getvalue()


def test_the_worst_case_of_a_call_follows_the_client_configuration() -> None:
    for client in (db.CLIENT, cognito_admin.CLIENT):
        config: Any = client.meta.config
        attempts = config.retries["total_max_attempts"]
        worst = (
            attempts * (config.connect_timeout + config.read_timeout)
            + (attempts - 1) * call_budget.RETRY_BACKOFF_SECONDS
        )
        assert worst == call_budget.CALL_WORST_CASE_SECONDS
    assert call_budget.CALL_WORST_CASE_SECONDS < handler.DEADLINE_SECONDS < 18


def test_10_4_a_request_that_wrote_after_the_first_sweep_leaves_no_orphan(
    moto_client: Any, pool: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    seed(moto_client)
    real = handler._release_vouchers
    calls: list[int] = []

    def racing(sub: str, links: list[str], deadline: float) -> None:
        real(sub, links, deadline)
        calls.append(1)
        if len(calls) == 1:
            put(moto_client, USER, "PLAY#2026-12-07T10:00:00Z#late")
            put(moto_client, USER, f"VOUCHER#{HMAC_USED}")

    monkeypatch.setattr(handler, "_release_vouchers", racing)

    assert run() == (200, {})

    assert sort_keys(moto_client, USER) == {"DELETED"}
    assert usernames(pool) == []


def test_10_4_a_failure_reports_the_step_that_failed(
    moto_client: Any, monkeypatch: pytest.MonkeyPatch, log_output: io.StringIO
) -> None:
    def failing(user_pool_id: str, sub: str) -> None:
        raise cognito_admin.IdentityError("user deletion failed")

    monkeypatch.setattr(cognito_admin, "delete_user", failing)
    assert_error(run(), 500, "DELETION_INCOMPLETE")
    lines = [json.loads(line) for line in log_output.getvalue().strip().splitlines()]
    logged = next(line for line in lines if line["message"] == "account_deleted")
    assert logged["step"] == "delete_user"
    assert logged["outcome"] == "incomplete"


def test_10_4_the_route_does_not_run_the_tombstone_check(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    captured: dict[str, Any] = {}

    def spy(*args: Any, **kwargs: Any) -> dict[str, Any]:
        captured.update(kwargs)
        return {"statusCode": 200}

    monkeypatch.setattr(api, "handle", spy)
    handler.lambda_handler(make_event(routeKey=handler.DELETE_ROUTE), object())
    assert "tombstone_check" in captured and captured["tombstone_check"] is None


def test_an_unknown_route_is_an_internal_error() -> None:
    assert_error(run(route="DELETE /v1/other"), 500, "INTERNAL_ERROR")


# ------------------------------------------------------------------------------ identity errors


@pytest.mark.parametrize("call", [cognito_admin.global_sign_out, cognito_admin.delete_user])
def test_an_identity_failure_is_a_fixed_message_error(
    call: Callable[[str, str], None], moto_client: Any
) -> None:
    with pytest.raises(cognito_admin.IdentityError) as caught:
        call("us-east-2_doesnotexist", SUB)
    assert "us-east-2_doesnotexist" not in str(caught.value)


@pytest.mark.parametrize(
    ("method", "call"),
    [
        ("admin_user_global_sign_out", cognito_admin.global_sign_out),
        ("admin_delete_user", cognito_admin.delete_user),
    ],
)
def test_a_network_failure_is_an_identity_error(
    method: str,
    call: Callable[[str, str], None],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    def boom(**kwargs: Any) -> None:
        raise ConnectTimeoutError(endpoint_url="https://example.invalid")

    monkeypatch.setattr(cognito_admin.CLIENT, method, boom)
    with pytest.raises(cognito_admin.IdentityError):
        call("pool-1", SUB)


def test_a_sign_out_failure_deletes_nothing(
    moto_client: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("USER_POOL_ID", "us-east-2_missing")
    seed(moto_client)
    assert_error(run(), 500, "DELETION_INCOMPLETE")
    assert "PLAN" in sort_keys(moto_client, USER)
    assert "DELETED" not in sort_keys(moto_client, USER)


# -------------------------------------------------------------------------------- storage helpers


def test_the_pages_of_the_query_are_all_visited(
    moto_client: Any, pool: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    for index in range(30):
        put(moto_client, USER, f"PLAY#2026-12-06T12:00:{index:02d}Z#s-{index}")
    put(moto_client, USER, f"VOUCHER#{HMAC_MISSING}")
    real_query = db.CLIENT.query
    monkeypatch.setattr(db.CLIENT, "query", lambda **kw: real_query(**{**kw, "Limit": 7}))

    assert run() == (200, {})

    assert sort_keys(moto_client, USER) == {"DELETED"}


def test_unprocessed_items_are_retried(moto_client: Any, monkeypatch: pytest.MonkeyPatch) -> None:
    for index in range(3):
        put(moto_client, USER, f"PLAY#{index}")
    real = db.CLIENT.batch_write_item
    calls: list[int] = []

    def flaky(**kwargs: Any) -> dict[str, Any]:
        calls.append(1)
        if len(calls) == 1:
            return {"UnprocessedItems": kwargs["RequestItems"]}
        return dict(real(**kwargs))

    monkeypatch.setattr(db.CLIENT, "batch_write_item", flaky)
    monkeypatch.setattr(time, "sleep", lambda seconds: None)

    db.delete_user_items(SUB, ["PLAY#0", "PLAY#1", "PLAY#2"], deadline=time.monotonic() + 60)

    assert len(calls) == 2
    assert sort_keys(moto_client, USER) == set()


def test_unprocessed_items_past_the_deadline_are_an_error(
    moto_client: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(
        db.CLIENT,
        "batch_write_item",
        lambda **kw: {"UnprocessedItems": kw["RequestItems"]},
    )
    with pytest.raises(call_budget.BudgetExhausted):
        db.delete_user_items(SUB, ["PLAY#0"], deadline=time.monotonic() - 1)


def test_unprocessed_items_that_never_clear_stop_after_the_attempt_limit(
    moto_client: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    calls: list[int] = []

    def never(**kwargs: Any) -> dict[str, Any]:
        calls.append(1)
        return {"UnprocessedItems": kwargs["RequestItems"]}

    monkeypatch.setattr(db.CLIENT, "batch_write_item", never)
    monkeypatch.setattr(time, "sleep", lambda seconds: None)
    with pytest.raises(db.StorageError):
        db.delete_user_items(SUB, ["PLAY#0"], deadline=time.monotonic() + 600)
    assert len(calls) == db.BATCH_ATTEMPTS


def test_the_tombstone_is_never_deleted_by_the_batch() -> None:
    with pytest.raises(ValueError, match="tombstone"):
        db.delete_user_items(SUB, ["DELETED"], deadline=0.0)


def test_more_than_one_batch_is_deleted(moto_client: Any) -> None:
    keys = [f"PLAY#{index:03d}" for index in range(60)]
    for key in keys:
        put(moto_client, USER, key)
    db.delete_user_items(SUB, keys, deadline=time.monotonic() + 60)
    assert sort_keys(moto_client, USER) == set()


def test_a_non_conforming_voucher_link_is_deleted_as_a_plain_item(moto_client: Any) -> None:
    put(moto_client, USER, BAD_LINK)
    page = next(db.iter_user_items(SUB, deadline=time.monotonic() + 60))
    assert page.removable == (BAD_LINK,) and page.voucher_links == ()


def _client_error(operation: str) -> Any:
    from botocore.exceptions import ClientError

    return ClientError({"Error": {"Code": "InternalServerError", "Message": "x"}}, operation)


@pytest.mark.parametrize(
    ("method", "call"),
    [
        ("put_item", lambda: db.put_tombstone(SUB, T0)),
        ("query", lambda: list(db.iter_user_items(SUB, 1e12))),
        ("batch_write_item", lambda: db.delete_user_items(SUB, ["PLAY#0"], 1e12)),
        ("update_item", lambda: db.detach_voucher(HMAC_USED)),
        ("delete_item", lambda: db.delete_voucher_link(SUB, HMAC_USED)),
    ],
)
@pytest.mark.parametrize("kind", ["client", "network"])
def test_a_table_failure_is_a_storage_error(
    method: str, call: Callable[[], object], kind: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    def boom(**kwargs: Any) -> None:
        if kind == "client":
            raise _client_error(method)
        raise ConnectTimeoutError(endpoint_url="https://example.invalid")

    monkeypatch.setattr(db.CLIENT, method, boom)
    with pytest.raises(db.StorageError):
        call()


def test_a_query_answer_without_sort_keys_is_a_storage_error(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(db.CLIENT, "query", lambda **kw: {"Items": [{"PK": {"S": USER}}]})
    with pytest.raises(db.StorageError):
        list(db.iter_user_items(SUB, 1e12))


def test_detaching_a_voucher_reports_whether_it_existed(moto_client: Any) -> None:
    seed_vouchers(moto_client)
    assert db.detach_voucher(HMAC_USED) is True
    assert db.detach_voucher(HMAC_MISSING) is False
    assert item(moto_client, f"VOUCHER#{HMAC_MISSING}", "META") is None
