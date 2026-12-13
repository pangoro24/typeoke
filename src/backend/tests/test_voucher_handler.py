"""The voucher handler end to end with moto and a stubbed secret read.

One test or group per acceptance criterion 7.4 to 7.9, plus 5.3, 3.2, 12.2 and 12.3.
"""

import io
import json
from collections.abc import Callable, Iterator
from datetime import datetime, timedelta
from typing import Any

import pytest

from services.voucher import handler
from tests import budget_clock
from tests.test_api import CLIENT_ID, SUB, make_event
from tests.test_db_plans import put_voucher
from typeoke_core import call_budget, db, plans, settings, ssm

FUNCTION_TIMEOUT_SECONDS = 15  # template.yaml, voucher function

KEY = "fake-voucher-key-0123456789"
CODE = "ABCD-EFGH-JKMN-PQRS"
HASH = plans.voucher_hmac(CODE, KEY.encode())
PARAM = "/p/voucher-key"
OTHER_SUB = "99999999-8888-7777-6666-abcdefabcdef"


class Spy:
    """Counts the secret reads and the voucher reads of one test."""

    def __init__(self) -> None:
        self.secret_reads = 0
        self.voucher_reads = 0
        self.plan_reads = 0
        self.transactions = 0


@pytest.fixture(name="spy")
def spy_fixture(
    table_name: str, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch
) -> Iterator[Spy]:
    env = {
        "USER_POOL_ID": "pool-1",
        "APP_CLIENT_ID": CLIENT_ID,
        "VOUCHER_KEY_PARAM_NAME": PARAM,
        "GUARD_MODE": "enforce",
    }
    for name, value in env.items():
        monkeypatch.setenv(name, value)
    spy = Spy()

    def secret(name: str) -> str:
        assert name == PARAM
        spy.secret_reads += 1
        return KEY

    real_get_voucher = db.get_voucher

    def counted_get_voucher(voucher_hash: str) -> dict[str, object] | None:
        spy.voucher_reads += 1
        return real_get_voucher(voucher_hash)

    real_get_plan = db.get_plan
    real_redeem = db.redeem_voucher

    def counted_get_plan(sub: str) -> dict[str, object] | None:
        spy.plan_reads += 1
        return real_get_plan(sub)

    def counted_redeem(*args: Any, **kwargs: Any) -> db.RedeemOutcome:
        spy.transactions += 1
        return real_redeem(*args, **kwargs)

    monkeypatch.setattr(db, "get_plan", counted_get_plan)
    monkeypatch.setattr(db, "redeem_voucher", counted_redeem)
    monkeypatch.setattr(ssm, "get_required_secret", secret)
    monkeypatch.setattr(db, "get_voucher", counted_get_voucher)
    yield spy


def call(
    body: object | None = None,
    sub: str = SUB,
    **extra: Any,
) -> tuple[int, dict[str, Any]]:
    payload = {"code": CODE} if body is None else body
    result = handler.lambda_handler(make_event(payload, sub=sub, **extra), object())
    return result["statusCode"], json.loads(result["body"])


def issue(
    moto_client: Any, now: datetime, plan: str = "pro", days: int = 30, **extra: dict[str, str]
) -> None:
    put_voucher(moto_client, now + timedelta(days=10), HASH, plan=plan, days=days, **extra)


def set_plan(moto_client: Any, plan: str, expires_at: datetime, sub: str = SUB) -> None:
    moto_client.put_item(
        TableName=settings.table_name(),
        Item={
            **db.plan_key(sub).as_item(),
            "plan": {"S": plan},
            "expiresAt": {"N": str(int(expires_at.timestamp()))},
        },
    )


def stored_plan() -> dict[str, object] | None:
    item = db.get_plan(SUB)
    return None if item is None else {"plan": item["plan"], "expiresAt": item["expiresAt"]}


def metric_names(capsys: pytest.CaptureFixture[str]) -> list[str]:
    names: list[str] = []
    for line in capsys.readouterr().out.splitlines():
        if line.startswith("{") and "_aws" in line:
            for directive in json.loads(line)["_aws"]["CloudWatchMetrics"]:
                names.extend(metric["Name"] for metric in directive["Metrics"])
    return names


def fail_n_times(count: int, now: datetime) -> None:
    for _ in range(count):
        db.record_voucher_failure(SUB, now)


def test_7_4_a_valid_voucher_sets_the_plan_and_answers_it(
    spy: Spy, moto_client: Any, fixed_now: datetime
) -> None:
    issue(moto_client, fixed_now, plan="max", days=30)
    status, body = call()
    assert status == 200
    expires = fixed_now + timedelta(days=30)
    assert body == {"plan": "max", "expiresAt": expires.strftime("%Y-%m-%dT%H:%M:%SZ")}
    assert stored_plan() == {"plan": "max", "expiresAt": int(expires.timestamp())}
    assert db.get_voucher(HASH)["usedBy"] == SUB  # type: ignore[index]


def test_7_4_the_same_voucher_cannot_be_redeemed_twice(
    spy: Spy, moto_client: Any, fixed_now: datetime
) -> None:
    issue(moto_client, fixed_now)
    assert call()[0] == 200
    status, body = call(sub=OTHER_SUB)
    assert (status, body["code"]) == (400, "VOUCHER_INVALID")
    assert db.get_plan(OTHER_SUB) is None


def test_7_4_a_loose_code_with_other_case_spaces_and_hyphens_matches(
    spy: Spy, moto_client: Any, fixed_now: datetime
) -> None:
    issue(moto_client, fixed_now)
    status, _ = call({"code": " abcd efgh-jkmn pqrs "})
    assert status == 200


def test_7_5_unknown_used_and_expired_codes_answer_the_same(
    spy: Spy, moto_client: Any, fixed_now: datetime
) -> None:
    unknown = call({"code": "0000-0000-0000-0000"})
    issue(moto_client, fixed_now, usedBy={"S": OTHER_SUB})
    used = call()
    put_voucher(moto_client, fixed_now, HASH)
    expired = call()
    assert unknown == used == expired
    assert unknown[0] == 400
    assert unknown[1]["code"] == "VOUCHER_INVALID"


def test_7_5_a_code_that_cannot_be_hashed_is_invalid_and_counts(
    spy: Spy, fixed_now: datetime
) -> None:
    status, body = call({"code": "AB\ud800CD"})
    assert (status, body["code"]) == (400, "VOUCHER_INVALID")
    assert db.voucher_failures_today(SUB, fixed_now) == 1
    assert spy.voucher_reads == 0


def test_7_6_each_invalid_code_counts_one_failure_and_one_metric(
    spy: Spy, fixed_now: datetime, capsys: pytest.CaptureFixture[str]
) -> None:
    call()
    call()
    assert db.voucher_failures_today(SUB, fixed_now) == 2
    assert metric_names(capsys) == ["VoucherFailed", "VoucherFailed"]


def test_7_6_the_sixth_attempt_is_refused_without_a_secret_or_voucher_read(
    spy: Spy, moto_client: Any, fixed_now: datetime
) -> None:
    issue(moto_client, fixed_now)
    fail_n_times(settings.limits().voucher_failed_attempts_per_day, fixed_now)
    status, body = call()
    assert (status, body["code"]) == (429, "VOUCHER_ATTEMPTS")
    assert (spy.secret_reads, spy.voucher_reads) == (0, 0)
    assert stored_plan() is None


def test_7_6_four_failures_still_allow_a_valid_code(
    spy: Spy, moto_client: Any, fixed_now: datetime
) -> None:
    issue(moto_client, fixed_now)
    fail_n_times(settings.limits().voucher_failed_attempts_per_day - 1, fixed_now)
    assert call()[0] == 200


def test_7_6_the_limit_is_per_player(spy: Spy, moto_client: Any, fixed_now: datetime) -> None:
    issue(moto_client, fixed_now)
    fail_n_times(settings.limits().voucher_failed_attempts_per_day, fixed_now)
    assert call(sub=OTHER_SUB)[0] == 200


def test_7_7_the_same_plan_adds_the_days_to_the_current_expiry(
    spy: Spy, moto_client: Any, fixed_now: datetime
) -> None:
    current = fixed_now + timedelta(days=5)
    set_plan(moto_client, "pro", current)
    issue(moto_client, fixed_now, plan="pro", days=30)
    status, body = call()
    assert status == 200
    assert body["expiresAt"] == (current + timedelta(days=30)).strftime("%Y-%m-%dT%H:%M:%SZ")


def test_7_7_an_expired_plan_starts_now(spy: Spy, moto_client: Any, fixed_now: datetime) -> None:
    set_plan(moto_client, "pro", fixed_now - timedelta(days=1))
    issue(moto_client, fixed_now, plan="max", days=10)
    status, body = call()
    assert status == 200
    assert body["plan"] == "max"
    assert body["expiresAt"] == (fixed_now + timedelta(days=10)).strftime("%Y-%m-%dT%H:%M:%SZ")


def test_7_8_a_different_plan_needs_confirmation_and_is_not_a_failure(
    spy: Spy, moto_client: Any, fixed_now: datetime, capsys: pytest.CaptureFixture[str]
) -> None:
    current = fixed_now + timedelta(days=5, hours=3)
    set_plan(moto_client, "pro", current)
    issue(moto_client, fixed_now, plan="max", days=30)
    status, body = call()
    assert status == 409
    assert body["code"] == "VOUCHER_CONFIRMATION_REQUIRED"
    assert body["currentPlan"] == "pro"
    assert body["currentExpiresAt"] == current.strftime("%Y-%m-%dT%H:%M:%SZ")
    assert body["currentDaysLeft"] == 5
    assert (body["newPlan"], body["voucherDays"]) == ("max", 30)
    assert db.voucher_failures_today(SUB, fixed_now) == 0
    assert "usedBy" not in db.get_voucher(HASH)  # type: ignore[operator]
    assert metric_names(capsys) == []
    assert stored_plan() == {"plan": "pro", "expiresAt": int(current.timestamp())}


def test_7_8_with_the_confirmation_the_new_plan_starts_now(
    spy: Spy, moto_client: Any, fixed_now: datetime
) -> None:
    set_plan(moto_client, "pro", fixed_now + timedelta(days=5))
    issue(moto_client, fixed_now, plan="max", days=30)
    status, body = call({"code": CODE, "confirmSwitch": True})
    assert status == 200
    expires = fixed_now + timedelta(days=30)
    assert body == {"plan": "max", "expiresAt": expires.strftime("%Y-%m-%dT%H:%M:%SZ")}


def test_7_8_a_confirmation_for_an_invalid_code_is_still_invalid(
    spy: Spy, fixed_now: datetime
) -> None:
    status, body = call({"code": CODE, "confirmSwitch": True})
    assert (status, body["code"]) == (400, "VOUCHER_INVALID")


def test_7_9_a_voucher_past_its_deadline_is_invalid(
    spy: Spy, moto_client: Any, fixed_now: datetime
) -> None:
    put_voucher(moto_client, fixed_now - timedelta(seconds=1), HASH)
    status, body = call()
    assert (status, body["code"]) == (400, "VOUCHER_INVALID")
    assert db.voucher_failures_today(SUB, fixed_now) == 1


def test_5_3_a_failing_voucher_read_answers_plan_unavailable(
    spy: Spy, monkeypatch: pytest.MonkeyPatch
) -> None:
    def broken(_: str) -> dict[str, object] | None:
        raise db.StorageError("table read failed")

    monkeypatch.setattr(db, "get_voucher", broken)
    status, body = call()
    assert (status, body["code"]) == (503, "PLAN_UNAVAILABLE")


def test_5_3_a_failing_plan_read_answers_plan_unavailable(
    spy: Spy, moto_client: Any, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch
) -> None:
    issue(moto_client, fixed_now)

    def broken(_: str) -> dict[str, object] | None:
        raise db.StorageError("table read failed")

    monkeypatch.setattr(db, "get_plan", broken)
    status, body = call()
    assert (status, body["code"]) == (503, "PLAN_UNAVAILABLE")


def test_5_3_a_failing_failure_counter_write_answers_plan_unavailable(
    spy: Spy, monkeypatch: pytest.MonkeyPatch
) -> None:
    def broken(sub: str, now: datetime) -> None:
        raise db.StorageError("table write failed")

    monkeypatch.setattr(db, "record_voucher_failure", broken)
    status, body = call()
    assert (status, body["code"]) == (503, "PLAN_UNAVAILABLE")


def test_5_3_a_failing_failure_counter_read_answers_plan_unavailable(
    spy: Spy, monkeypatch: pytest.MonkeyPatch
) -> None:
    def broken(sub: str, now: datetime) -> int:
        raise db.StorageError("table read failed")

    monkeypatch.setattr(db, "voucher_failures_today", broken)
    status, body = call()
    assert (status, body["code"]) == (503, "PLAN_UNAVAILABLE")
    assert spy.secret_reads == 0


def interfere(
    monkeypatch: pytest.MonkeyPatch, moto_client: Any, change: Callable[[int], None]
) -> list[int]:
    """Change the plan item just before each ``redeem_voucher`` call (a concurrent writer)."""
    real = db.redeem_voucher
    calls: list[int] = []

    def racing(*args: Any, **kwargs: Any) -> db.RedeemOutcome:
        calls.append(len(calls) + 1)
        change(len(calls))
        return real(*args, **kwargs)

    monkeypatch.setattr(db, "redeem_voucher", racing)
    return calls


def test_7_4_a_plan_changed_in_between_is_read_again_and_redeemed_once_more(
    spy: Spy, moto_client: Any, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch
) -> None:
    set_plan(moto_client, "pro", fixed_now + timedelta(days=5))
    issue(moto_client, fixed_now, plan="pro", days=30)
    newer = fixed_now + timedelta(days=9)
    calls = interfere(monkeypatch, moto_client, lambda n: set_plan(moto_client, "pro", newer))
    status, body = call()
    assert status == 200
    assert calls == [1, 2]
    assert body["expiresAt"] == (newer + timedelta(days=30)).strftime("%Y-%m-%dT%H:%M:%SZ")


def test_7_8_a_plan_changed_in_between_to_another_plan_needs_confirmation(
    spy: Spy, moto_client: Any, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch
) -> None:
    issue(moto_client, fixed_now, plan="pro", days=30)
    interfere(
        monkeypatch,
        moto_client,
        lambda n: set_plan(moto_client, "max", fixed_now + timedelta(days=4)),
    )
    status, body = call()
    assert (status, body["code"]) == (409, "VOUCHER_CONFIRMATION_REQUIRED")
    assert body["currentPlan"] == "max"
    assert db.voucher_failures_today(SUB, fixed_now) == 0


def test_7_4_two_plan_changes_in_a_row_answer_plan_unavailable(
    spy: Spy, moto_client: Any, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch
) -> None:
    issue(moto_client, fixed_now, plan="pro", days=30)
    calls = interfere(
        monkeypatch,
        moto_client,
        lambda n: set_plan(moto_client, "pro", fixed_now + timedelta(days=n)),
    )
    status, body = call()
    assert (status, body["code"]) == (503, "PLAN_UNAVAILABLE")
    assert calls == [1, 2]
    assert "usedBy" not in db.get_voucher(HASH)  # type: ignore[operator]
    assert db.voucher_failures_today(SUB, fixed_now) == 0


def test_7_4_a_voucher_used_in_between_is_invalid_and_counts(
    spy: Spy, moto_client: Any, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch
) -> None:
    issue(moto_client, fixed_now)

    def use(_: int) -> None:
        moto_client.update_item(
            TableName=settings.table_name(),
            Key=db.voucher_key(HASH).as_item(),
            UpdateExpression="SET usedBy = :u",
            ExpressionAttributeValues={":u": {"S": OTHER_SUB}},
        )

    interfere(monkeypatch, moto_client, use)
    status, body = call()
    assert (status, body["code"]) == (400, "VOUCHER_INVALID")
    assert db.voucher_failures_today(SUB, fixed_now) == 1
    assert stored_plan() is None


def test_3_2_a_deleted_account_is_refused_before_anything_is_read(
    spy: Spy, moto_client: Any, fixed_now: datetime
) -> None:
    issue(moto_client, fixed_now)
    moto_client.put_item(TableName=settings.table_name(), Item=db.deleted_key(SUB).as_item())
    status, body = call()
    assert (status, body["code"]) == (401, "UNAUTHENTICATED")
    assert (spy.secret_reads, spy.voucher_reads) == (0, 0)


@pytest.mark.parametrize("body", [{}, {"code": ""}, {"code": "x" * 65}, {"code": CODE, "x": 1}])
def test_a_body_that_fails_the_schema_is_a_validation_error(spy: Spy, body: object) -> None:
    status, answer = call(body)
    assert (status, answer["code"]) == (400, "VALIDATION_ERROR")
    assert spy.secret_reads == 0


def test_12_3_a_failed_secret_read_is_an_internal_error(
    spy: Spy, monkeypatch: pytest.MonkeyPatch
) -> None:
    def broken(_: str) -> str:
        raise ssm.SecretReadError("a required parameter could not be read")

    monkeypatch.setattr(ssm, "get_required_secret", broken)
    status, body = call()
    assert (status, body["code"]) == (500, "INTERNAL_ERROR")


@pytest.mark.parametrize("scenario", ["redeemed", "invalid", "confirmation", "attempts", "storage"])
def test_12_2_and_12_3_neither_the_code_nor_the_key_nor_the_hash_reach_the_logs(
    spy: Spy,
    moto_client: Any,
    fixed_now: datetime,
    monkeypatch: pytest.MonkeyPatch,
    log_output: io.StringIO,
    scenario: str,
) -> None:
    issue(moto_client, fixed_now, plan="max")
    if scenario == "invalid":
        call({"code": "ZZZZ-9999-QQQQ-8888"})
    elif scenario == "confirmation":
        set_plan(moto_client, "pro", fixed_now + timedelta(days=3))
    elif scenario == "attempts":
        fail_n_times(settings.limits().voucher_failed_attempts_per_day, fixed_now)
    elif scenario == "storage":

        def broken(_: str) -> dict[str, object] | None:
            raise db.StorageError("boom " + CODE)

        monkeypatch.setattr(db, "get_voucher", broken)
    status, _ = call()
    logged = log_output.getvalue()
    assert logged
    assert SUB in logged
    assert status in (200, 400, 409, 429, 503)
    for secret in (CODE, "ABCDEFGHJKMNPQRS", KEY, HASH, "ZZZZ-9999-QQQQ-8888", "boom"):
        assert secret not in logged


def test_12_2_a_redemption_writes_the_voucher_and_plan_audit_lines(
    spy: Spy, moto_client: Any, fixed_now: datetime, log_output: io.StringIO
) -> None:
    set_plan(moto_client, "pro", fixed_now + timedelta(days=3))
    issue(moto_client, fixed_now, plan="max")
    assert call({"code": CODE, "confirmSwitch": True})[0] == 200
    lines = [json.loads(line) for line in log_output.getvalue().splitlines()]
    redeemed = next(line for line in lines if line["message"] == "voucher_redeemed")
    changed = next(line for line in lines if line["message"] == "plan_changed")
    assert redeemed["outcome"] == "redeemed"
    assert redeemed["sub"] == SUB
    assert redeemed["at"] == fixed_now.isoformat()
    assert (changed["previous_plan"], changed["new_plan"]) == ("pro", "max")
    assert changed["sub"] == SUB


@pytest.mark.parametrize(
    ("step", "reads"),
    [
        (0, (0, 0, 0, 0)),
        (1, (0, 0, 0, 0)),
        (2, (1, 0, 0, 0)),
        (3, (1, 1, 0, 0)),
        (4, (1, 1, 1, 0)),
    ],
    ids=["before-failures", "before-secret", "before-voucher", "before-plan", "before-transaction"],
)
def test_5_3_and_fn_timeout_01_no_call_starts_when_the_budget_is_below_the_worst_case(
    spy: Spy,
    moto_client: Any,
    fixed_now: datetime,
    monkeypatch: pytest.MonkeyPatch,
    step: int,
    reads: tuple[int, int, int, int],
) -> None:
    issue(moto_client, fixed_now)
    budget_clock.install(step, monkeypatch)
    status, body = call()
    assert (status, body["code"]) == (503, "PLAN_UNAVAILABLE")
    assert (spy.secret_reads, spy.voucher_reads, spy.plan_reads, spy.transactions) == reads
    assert stored_plan() is None
    assert "usedBy" not in db.get_voucher(HASH)  # type: ignore[operator]


def test_fn_timeout_01_the_budget_is_checked_before_the_failure_counter_write(
    spy: Spy, moto_client: Any, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch
) -> None:
    # An unknown code is counted after the failures, secret, voucher and plan reads.
    budget_clock.install(4, monkeypatch)
    status, body = call({"code": "WXYZ-WXYZ-WXYZ-WXYZ"})
    assert (status, body["code"]) == (503, "PLAN_UNAVAILABLE")
    assert db.voucher_failures_today(SUB, fixed_now) == 0


def test_5_3_too_little_time_left_before_the_retry_stops_after_one_transaction(
    spy: Spy, moto_client: Any, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch
) -> None:
    set_plan(moto_client, "pro", fixed_now + timedelta(days=5))
    issue(moto_client, fixed_now)
    interfere(
        monkeypatch,
        moto_client,
        lambda n: set_plan(moto_client, "pro", fixed_now + timedelta(days=9)),
    )
    budget_clock.install(5, monkeypatch)
    status, body = call()
    assert (status, body["code"]) == (503, "PLAN_UNAVAILABLE")
    assert (spy.plan_reads, spy.transactions) == (1, 1)


def test_5_3_a_normal_budget_makes_five_checks_and_none_after_the_transaction(
    spy: Spy, moto_client: Any, fixed_now: datetime, monkeypatch: pytest.MonkeyPatch
) -> None:
    issue(moto_client, fixed_now)
    clock = budget_clock.install(None, monkeypatch)
    assert call()[0] == 200
    assert clock.checks == 5


def test_fn_timeout_01_the_deadline_leaves_room_for_the_worst_case_of_a_call() -> None:
    assert handler.DEADLINE_SECONDS < FUNCTION_TIMEOUT_SECONDS
    assert handler.DEADLINE_SECONDS - call_budget.CALL_WORST_CASE_SECONDS >= 3


def test_12_2_a_retry_is_logged_only_when_one_follows(
    spy: Spy,
    moto_client: Any,
    fixed_now: datetime,
    monkeypatch: pytest.MonkeyPatch,
    log_output: io.StringIO,
) -> None:
    issue(moto_client, fixed_now)
    interfere(
        monkeypatch,
        moto_client,
        lambda n: set_plan(moto_client, "pro", fixed_now + timedelta(days=n)),
    )
    assert call()[0] == 503
    messages = [json.loads(line)["message"] for line in log_output.getvalue().splitlines()]
    assert messages.count("redeem_retry") == 1


def test_12_2_a_same_plan_extension_is_not_a_plan_change(
    spy: Spy, moto_client: Any, fixed_now: datetime, log_output: io.StringIO
) -> None:
    set_plan(moto_client, "pro", fixed_now + timedelta(days=3))
    issue(moto_client, fixed_now, plan="pro")
    assert call()[0] == 200
    messages = [json.loads(line)["message"] for line in log_output.getvalue().splitlines()]
    assert "voucher_redeemed" in messages
    assert "plan_changed" not in messages
