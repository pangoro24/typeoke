"""Plan, day counters and voucher storage (criteria 5.3, 6.5, 6.6, 7.4, 7.6, 7.9, A15)."""

from datetime import UTC, datetime, timedelta
from typing import Any

import pytest
from botocore.exceptions import ClientError, ConnectTimeoutError

from tests.test_api import SUB
from tests.test_db_songs import DENIED, TIMEOUT, Failing, raw_item
from typeoke_core import db, plans, settings

NOW = datetime(2026, 12, 6, 12, 0, tzinfo=UTC)
OTHER = "99999999-8888-7777-6666-abcdefabcdef"
HMAC = plans.voucher_hmac("ABCD-EFGH-JKMN-PQRS", b"k" * 32)
DAY = "DAY#2026-12-06"
OK = db.RedeemOutcome.REDEEMED
INVALID = db.RedeemOutcome.VOUCHER_INVALID
CHANGED = db.RedeemOutcome.PLAN_CHANGED


def put_voucher(
    table: Any,
    redeem_by: datetime,
    voucher_hmac: str = HMAC,
    plan: str = "pro",
    days: int = 30,
    **extra: dict[str, str],
) -> None:
    """Write a voucher the way the issuing script does (numbers are stored as ``N``)."""
    table.put_item(
        TableName=settings.table_name(),
        Item={
            "PK": {"S": f"VOUCHER#{voucher_hmac}"},
            "SK": {"S": "META"},
            "plan": {"S": plan},
            "days": {"N": str(days)},
            "redeemBy": {"N": str(int(redeem_by.timestamp()))},
            "issuedAt": {"N": str(int(NOW.timestamp()))},
            "expiresAt": {"N": str(int((redeem_by + timedelta(days=30)).timestamp()))},
            **extra,
        },
    )


def grant(days: int = 30) -> plans.RedeemGrant:
    return plans.RedeemGrant("pro", NOW + timedelta(days=days))


def test_a_voucher_hmac_is_64_lowercase_hex() -> None:
    assert len(HMAC) == 64
    assert db.VOUCHER_HMAC_PATTERN.fullmatch(HMAC)
    assert db.voucher_key(HMAC).pk == f"VOUCHER#{HMAC}"


@pytest.mark.parametrize("segment", ["", "ab12", "A" * 64, "g" * 64, "a" * 63, "a" * 65, "a#" * 32])
def test_a_voucher_segment_that_is_not_an_hmac_builds_no_key(segment: str) -> None:
    with pytest.raises(ValueError):
        db.voucher_key(segment)
    with pytest.raises(ValueError):
        db.user_voucher_key(SUB, segment)


def test_no_plan_item_is_none(table_name: str) -> None:
    assert db.get_plan(SUB) is None


def test_a_stored_paid_plan_is_seen_as_paid_by_the_plan_rules(
    table_name: str, moto_client: Any
) -> None:
    expires = int((NOW + timedelta(days=5)).timestamp())
    moto_client.put_item(
        TableName=table_name,
        Item={
            "PK": {"S": f"USER#{SUB}"},
            "SK": {"S": "PLAN"},
            "plan": {"S": "max"},
            "expiresAt": {"N": str(expires)},
        },
    )
    item = db.get_plan(SUB)
    assert item == {"plan": "max", "expiresAt": expires, "PK": f"USER#{SUB}", "SK": "PLAN"}
    assert type(item["expiresAt"]) is int
    assert plans.effective_plan(item, NOW) == plans.EffectivePlan("max", NOW + timedelta(days=5))


def test_a_stored_voucher_redeems(table_name: str, moto_client: Any) -> None:
    put_voucher(moto_client, NOW + timedelta(days=3))
    voucher = db.get_voucher(HMAC)
    assert voucher is not None and voucher["days"] == 30
    decision = plans.redeem_decision(voucher, db.get_plan(SUB), False, NOW)
    assert decision == plans.RedeemGrant("pro", NOW + timedelta(days=30))


def test_an_unknown_voucher_is_none(table_name: str) -> None:
    assert db.get_voucher(HMAC) is None


def test_a_redemption_writes_the_plan_the_link_and_marks_the_voucher_used(
    table_name: str, moto_client: Any
) -> None:
    put_voucher(moto_client, NOW + timedelta(days=3))
    assert db.redeem_voucher(SUB, HMAC, grant(), NOW, None) is OK
    assert plans.effective_plan(db.get_plan(SUB), NOW) == plans.EffectivePlan(
        "pro", NOW + timedelta(days=30)
    )
    voucher = db.get_voucher(HMAC)
    assert voucher is not None and voucher["usedBy"] == SUB
    assert voucher["usedAt"] == int(NOW.timestamp())
    assert raw_item(table_name, f"USER#{SUB}", f"VOUCHER#{HMAC}")
    assert isinstance(plans.redeem_decision(voucher, None, False, NOW), plans.RedeemInvalid)


def test_a_voucher_redeems_only_once(table_name: str, moto_client: Any) -> None:
    put_voucher(moto_client, NOW + timedelta(days=3))
    assert db.redeem_voucher(SUB, HMAC, grant(), NOW, None) is OK
    assert db.redeem_voucher(OTHER, HMAC, grant(), NOW, None) is INVALID
    assert db.get_plan(OTHER) is None
    assert not raw_item(table_name, f"USER#{OTHER}", f"VOUCHER#{HMAC}")
    voucher = db.get_voucher(HMAC)
    assert voucher is not None and voucher["usedBy"] == SUB


def test_a_voucher_stays_used_after_the_account_that_redeemed_it_is_detached(
    table_name: str, moto_client: Any
) -> None:
    put_voucher(moto_client, NOW + timedelta(days=3))
    assert db.redeem_voucher(SUB, HMAC, grant(), NOW, None) is OK
    assert db.detach_voucher(HMAC) is True
    voucher = db.get_voucher(HMAC)
    assert voucher is not None and "usedBy" not in voucher and "usedAt" in voucher
    assert isinstance(plans.redeem_decision(voucher, None, False, NOW), plans.RedeemInvalid)
    assert db.redeem_voucher(OTHER, HMAC, grant(), NOW, None) is INVALID
    assert db.get_plan(OTHER) is None


def test_a_voucher_item_with_used_at_but_no_used_by_is_invalid(
    table_name: str, moto_client: Any
) -> None:
    put_voucher(moto_client, NOW + timedelta(days=3), usedAt={"N": "1000"})
    assert db.redeem_voucher(SUB, HMAC, grant(), NOW, None) is INVALID
    assert db.get_plan(SUB) is None


class RedeemingFirst:
    """A client that completes a rival redemption right before the first transaction."""

    def __init__(self, real: Any, rival: str) -> None:
        self.real, self.rival, self.done = real, rival, False

    def __getattr__(self, name: str) -> Any:
        return getattr(self.real, name)

    def transact_write_items(self, **request: Any) -> Any:
        if not self.done:
            self.done = True
            assert db.redeem_voucher(self.rival, HMAC, grant(), NOW, None) is OK
        return self.real.transact_write_items(**request)


def test_a_redemption_that_loses_the_race_to_a_rival_is_voucher_invalid(
    table_name: str, moto_client: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    # The rival redemption lands between the loser's decision and its transaction. Not
    # thread-based: moto's transact_write_items is not thread-safe (it copies the table and
    # restores it with no lock), so real threads would test moto. The condition is what is proved.
    put_voucher(moto_client, NOW + timedelta(days=3))
    monkeypatch.setattr(db, "CLIENT", RedeemingFirst(db.CLIENT, OTHER))
    assert db.redeem_voucher(SUB, HMAC, grant(), NOW, None) is INVALID
    voucher = db.get_voucher(HMAC)
    assert voucher is not None and voucher["usedBy"] == OTHER
    assert db.get_plan(SUB) is None
    assert db.get_plan(OTHER) is not None
    assert not raw_item(table_name, f"USER#{SUB}", f"VOUCHER#{HMAC}")
    assert raw_item(table_name, f"USER#{OTHER}", f"VOUCHER#{HMAC}")


def test_a_redemption_after_the_deadline_is_invalid_though_the_item_is_present(
    table_name: str, moto_client: Any
) -> None:
    deadline = NOW - timedelta(seconds=1)
    put_voucher(moto_client, deadline)
    voucher = db.get_voucher(HMAC)
    assert isinstance(plans.redeem_decision(voucher, None, False, NOW), plans.RedeemInvalid)
    assert db.redeem_voucher(SUB, HMAC, grant(), NOW, None) is INVALID
    assert db.get_plan(SUB) is None
    assert "usedBy" not in (db.get_voucher(HMAC) or {})


def test_a_redemption_exactly_at_the_deadline_is_invalid(table_name: str, moto_client: Any) -> None:
    put_voucher(moto_client, NOW)
    assert db.redeem_voucher(SUB, HMAC, grant(), NOW, None) is INVALID
    assert db.get_plan(SUB) is None


def test_redeeming_an_unknown_voucher_creates_nothing(table_name: str) -> None:
    assert db.redeem_voucher(SUB, HMAC, grant(), NOW, None) is INVALID
    assert db.get_voucher(HMAC) is None
    assert db.get_plan(SUB) is None


def test_the_voucher_and_the_player_plan_item_stay_separate(
    table_name: str, moto_client: Any
) -> None:
    put_voucher(moto_client, NOW + timedelta(days=3))
    db.redeem_voucher(SUB, HMAC, grant(10), NOW, None)
    plan_item = raw_item(table_name, f"USER#{SUB}", "PLAN")
    assert int(plan_item["expiresAt"]["N"]) == int((NOW + timedelta(days=10)).timestamp())
    assert plan_item["plan"]["S"] == "pro"


def test_the_plan_is_read_from_storage_on_every_call(table_name: str, moto_client: Any) -> None:
    put_voucher(moto_client, NOW + timedelta(days=3))
    assert db.get_plan(SUB) is None
    db.redeem_voucher(SUB, HMAC, grant(), NOW, None)
    assert db.get_plan(SUB) is not None


def test_a_plan_changed_mid_day_keeps_the_plays_already_counted(
    table_name: str, moto_client: Any
) -> None:
    assert [db.count_play(SUB, NOW, 3) for _ in range(2)] == [True, True]
    put_voucher(moto_client, NOW + timedelta(days=3))
    db.redeem_voucher(SUB, HMAC, grant(), NOW, None)
    assert db.plays_today(SUB, NOW) == 2
    assert db.count_play(SUB, NOW, 10) is True
    assert db.plays_today(SUB, NOW) == 3


def test_the_play_counter_stops_at_the_allowance_and_is_per_player_and_day(
    table_name: str,
) -> None:
    results = [db.count_play(SUB, NOW, 3) for _ in range(4)]
    assert results == [True, True, True, False]
    assert db.plays_today(SUB, NOW) == 3
    assert db.plays_today(OTHER, NOW) == 0
    assert db.plays_today(SUB, NOW + timedelta(days=1)) == 0


def test_voucher_failures_count_per_player_and_day_without_touching_other_counters(
    table_name: str,
) -> None:
    assert db.voucher_failures_today(SUB, NOW) == 0
    db.count_resolution(SUB, NOW, 10)
    for _ in range(5):
        db.record_voucher_failure(SUB, NOW)
    assert db.voucher_failures_today(SUB, NOW) == 5
    assert db.resolutions_today(SUB, NOW) == 1
    assert db.voucher_failures_today(OTHER, NOW) == 0
    assert db.voucher_failures_today(SUB, NOW + timedelta(days=1)) == 0
    item = raw_item(table_name, f"USER#{SUB}", DAY)
    assert int(item["expiresAt"]["N"]) == int((NOW + timedelta(days=2)).timestamp())


HMAC2 = plans.voucher_hmac("WXYZ-2345-6789-ABCD", b"k" * 32)


def test_two_vouchers_redeemed_from_the_same_stale_plan_lose_no_days(
    table_name: str, moto_client: Any
) -> None:
    put_voucher(moto_client, NOW + timedelta(days=3))
    put_voucher(moto_client, NOW + timedelta(days=3), HMAC2)
    seen = db.get_plan(SUB)
    assert db.redeem_voucher(SUB, HMAC, grant(30), NOW, seen) is OK
    assert db.redeem_voucher(SUB, HMAC2, grant(30), NOW, seen) is CHANGED
    assert "usedBy" not in (db.get_voucher(HMAC2) or {})
    assert not raw_item(table_name, f"USER#{SUB}", f"VOUCHER#{HMAC2}")
    assert int(raw_item(table_name, f"USER#{SUB}", "PLAN")["expiresAt"]["N"]) == int(
        (NOW + timedelta(days=30)).timestamp()
    )
    again = db.get_plan(SUB)
    assert db.redeem_voucher(SUB, HMAC2, grant(60), NOW, again) is OK


def test_a_plan_that_appeared_after_the_read_is_a_changed_plan(
    table_name: str, moto_client: Any
) -> None:
    put_voucher(moto_client, NOW + timedelta(days=3))
    db.redeem_voucher(SUB, HMAC, grant(), NOW, None)
    put_voucher(moto_client, NOW + timedelta(days=3), HMAC2)
    assert db.redeem_voucher(SUB, HMAC2, grant(), NOW, None) is CHANGED


def test_the_seen_plan_is_replaced_when_it_has_not_changed(
    table_name: str, moto_client: Any
) -> None:
    put_voucher(moto_client, NOW + timedelta(days=3))
    put_voucher(moto_client, NOW + timedelta(days=3), HMAC2)
    db.redeem_voucher(SUB, HMAC, grant(), NOW, None)
    assert db.redeem_voucher(SUB, HMAC2, grant(60), NOW, db.get_plan(SUB)) is OK


def test_a_malformed_stored_plan_is_replaced(table_name: str, moto_client: Any) -> None:
    moto_client.put_item(
        TableName=table_name,
        Item={"PK": {"S": f"USER#{SUB}"}, "SK": {"S": "PLAN"}, "plan": {"S": "pro"}},
    )
    put_voucher(moto_client, NOW + timedelta(days=3))
    assert db.redeem_voucher(SUB, HMAC, grant(), NOW, db.get_plan(SUB)) is OK
    assert plans.effective_plan(db.get_plan(SUB), NOW).name == "pro"


def test_the_voucher_failure_wins_over_a_changed_plan(table_name: str, moto_client: Any) -> None:
    db.redeem_voucher(SUB, HMAC2, grant(), NOW, None)
    put_voucher(moto_client, NOW - timedelta(days=1))
    assert db.redeem_voucher(SUB, HMAC, grant(), NOW, None) is INVALID


def reasons(*codes: str) -> ClientError:
    return ClientError(
        {
            "Error": {"Code": "TransactionCanceledException", "Message": "secret"},
            "CancellationReasons": [{"Code": code} for code in codes],
        },
        "TransactWriteItems",
    )


@pytest.mark.parametrize(
    ("codes", "outcome"),
    [
        (("ConditionalCheckFailed", "None", "None"), INVALID),
        (("ConditionalCheckFailed", "ConditionalCheckFailed", "None"), INVALID),
        (("None", "ConditionalCheckFailed", "None"), CHANGED),
    ],
)
def test_cancellation_reasons_map_to_the_failed_condition(
    table_name: str,
    monkeypatch: pytest.MonkeyPatch,
    codes: tuple[str, ...],
    outcome: db.RedeemOutcome,
) -> None:
    monkeypatch.setattr(db, "CLIENT", Failing(reasons(*codes)))
    assert db.redeem_voucher(SUB, HMAC, grant(), NOW, None) is outcome


@pytest.mark.parametrize(
    "codes",
    [(), ("TransactionConflict", "None", "None"), ("None", "ThrottlingError", "None")],
)
def test_other_cancellations_are_storage_errors(
    table_name: str, monkeypatch: pytest.MonkeyPatch, codes: tuple[str, ...]
) -> None:
    monkeypatch.setattr(db, "CLIENT", Failing(reasons(*codes)))
    with pytest.raises(db.StorageError):
        db.redeem_voucher(SUB, HMAC, grant(), NOW, None)


@pytest.mark.parametrize("limit", [0, -1])
def test_a_limit_of_zero_or_less_counts_nothing(table_name: str, limit: int) -> None:
    assert db.count_play(SUB, NOW, limit) is False
    assert db.count_resolution(SUB, NOW, limit) is False
    assert db.plays_today(SUB, NOW) == 0
    assert not raw_item(table_name, f"USER#{SUB}", DAY)


def test_a_fractional_number_is_a_storage_error(table_name: str, moto_client: Any) -> None:
    moto_client.put_item(
        TableName=table_name,
        Item={"PK": {"S": f"USER#{SUB}"}, "SK": {"S": "PLAN"}, "expiresAt": {"N": "1.5"}},
    )
    with pytest.raises(db.StorageError):
        db.get_plan(SUB)


def cancelled(code: str) -> ClientError:
    return ClientError(
        {
            "Error": {"Code": "TransactionCanceledException", "Message": "secret"},
            "CancellationReasons": [{"Code": code}, {"Code": "None"}, {"Code": "None"}],
        },
        "TransactWriteItems",
    )


def test_a_transaction_conflict_is_a_storage_error_not_an_invalid_voucher(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(db, "CLIENT", Failing(cancelled("TransactionConflict")))
    with pytest.raises(db.StorageError) as caught:
        db.redeem_voucher(SUB, HMAC, grant(), NOW, None)
    assert "secret" not in str(caught.value)


@pytest.mark.parametrize("error", [DENIED, TIMEOUT, ConnectTimeoutError(endpoint_url="x")])
def test_storage_failures_raise_a_storage_error_and_never_a_default(
    table_name: str, monkeypatch: pytest.MonkeyPatch, error: Exception
) -> None:
    monkeypatch.setattr(db, "CLIENT", Failing(error))
    calls: list[Any] = [
        lambda: db.get_plan(SUB),
        lambda: db.get_voucher(HMAC),
        lambda: db.redeem_voucher(SUB, HMAC, grant(), NOW, None),
        lambda: db.plays_today(SUB, NOW),
        lambda: db.count_play(SUB, NOW, 3),
        lambda: db.voucher_failures_today(SUB, NOW),
        lambda: db.record_voucher_failure(SUB, NOW),
    ]
    for call in calls:
        with pytest.raises(db.StorageError) as caught:
            call()
        assert "secret" not in str(caught.value)


def test_a_plan_item_with_a_number_that_cannot_be_decoded_is_a_storage_error(
    table_name: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    class Odd:
        def get_item(self, **_: object) -> dict[str, Any]:
            return {"Item": {"expiresAt": {"N": "not-a-number"}}}

    monkeypatch.setattr(db, "CLIENT", Odd())
    with pytest.raises(db.StorageError):
        db.get_plan(SUB)
