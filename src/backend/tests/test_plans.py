"""Tests of the plan, guard, summary and voucher rules (requirements 5, 6 and 7)."""

import re
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta, timezone
from decimal import Decimal

import pytest

from typeoke_core import plans
from typeoke_core.api import ERRORS, ApiError

NOW = datetime(2026, 12, 8, 10, 0, 0, tzinfo=UTC)
NOW_EPOCH = int(NOW.timestamp())
DAY = 86400


@dataclass(frozen=True)
class _Limits:
    free_plays_per_day: int = 3
    pro_plays_per_day: int = 10
    resolutions_per_day: int = 10


def _plan(name: object = "pro", expires: object = NOW_EPOCH + DAY) -> dict[str, object]:
    return {"plan": name, "expiresAt": expires}


def _voucher(
    plan: object = "pro", days: object = 30, redeem_by: object = NOW_EPOCH + 100
) -> dict[str, object]:
    return {"plan": plan, "days": days, "redeemBy": redeem_by}


# effective_plan (5.1, 5.2)


@pytest.mark.parametrize(
    "item",
    [
        None,
        {},
        "pro",
        {"plan": "pro"},
        {"plan": "gold", "expiresAt": NOW_EPOCH + DAY},
        {"plan": "free", "expiresAt": NOW_EPOCH + DAY},
        {"plan": 3, "expiresAt": NOW_EPOCH + DAY},
        {"plan": "pro", "expiresAt": "2027-01-01"},
        {"plan": "pro", "expiresAt": True},
        {"plan": "pro", "expiresAt": 1.5e9},
        {"plan": "pro", "expiresAt": 10**30},
        {"plan": "pro", "expiresAt": NOW_EPOCH - 1},
        {"plan": "max", "expiresAt": NOW_EPOCH},
    ],
)
def test_malformed_missing_or_expired_plan_is_free(item: object) -> None:
    assert plans.effective_plan(item, NOW) == plans.EffectivePlan("free", None)  # type: ignore[arg-type]


def test_valid_paid_plan_is_applied_until_its_expiry() -> None:
    result = plans.effective_plan(_plan("max", NOW_EPOCH + 1), NOW)
    assert result.name == "max"
    assert result.expires_at == NOW + timedelta(seconds=1)


def test_naive_now_is_a_programming_error() -> None:
    with pytest.raises(ValueError, match="timezone-aware"):
        plans.effective_plan(None, datetime(2026, 12, 8))


# allowance (6.2, 6.3, 6.7)


def test_allowance_by_plan_and_max_ceiling_from_configuration() -> None:
    limits = _Limits()
    assert plans.allowance("free", limits, 100) == 3
    assert plans.allowance("pro", limits, 100) == 10
    assert plans.allowance("max", limits, 100) == 100
    assert plans.allowance("max", limits, 250) == 250
    assert plans.allowance("pro", _Limits(pro_plays_per_day=12), 100) == 12


def test_allowance_of_an_unknown_plan_is_an_error() -> None:
    with pytest.raises(ValueError, match="unknown plan"):
        plans.allowance("gold", _Limits(), 100)


# guard_decision (5.4, 5.5, A4)


def test_guard_allows_when_no_plan_is_required_or_the_plan_is_enough() -> None:
    assert plans.guard_decision(None, "free", "enforce") == "allow"
    assert plans.guard_decision("pro", "pro", "enforce") == "allow"
    assert plans.guard_decision("pro", "max", "enforce") == "allow"
    assert plans.guard_decision("free", "free", "log-only") == "allow"


def test_guard_denies_in_enforce_mode() -> None:
    assert plans.guard_decision("pro", "free", "enforce") == "deny"
    assert plans.guard_decision("max", "pro", "enforce") == "deny"
    assert plans.CODE_PLAN_REQUIRED == "PLAN_REQUIRED"


def test_log_only_deny_is_allowed_and_flagged() -> None:
    assert plans.guard_decision("pro", "free", "log-only") == "allow-logged"


def test_guard_rejects_unknown_mode_and_plans() -> None:
    with pytest.raises(ValueError, match="mode"):
        plans.guard_decision("pro", "free", "off")
    with pytest.raises(ValueError, match="plan"):
        plans.guard_decision("gold", "free", "enforce")


# account_summary (5.6, F3)


def test_free_summary() -> None:
    summary = plans.account_summary(None, 1, 4, _Limits(), 100, NOW)
    assert summary.to_body() == {
        "plan": "free",
        "expiresAt": None,
        "plays": {"used": 1, "allowance": 3, "left": 2},
        "resolutions": {"left": 6, "limit": 10},
        "nextResetAt": "2026-12-09T00:00:00Z",
    }


def test_max_summary_shows_the_ceiling_as_allowance() -> None:
    item = _plan("max", NOW_EPOCH + DAY)
    summary = plans.account_summary(item, 7, 0, _Limits(), 100, NOW)
    assert summary.plays_allowance == 100
    assert summary.plays_left == 93
    assert summary.to_body()["expiresAt"] == "2026-12-09T10:00:00Z"


def test_summary_left_never_goes_negative() -> None:
    summary = plans.account_summary(None, 5, 12, _Limits(), 100, NOW)
    assert summary.plays_left == 0
    assert summary.resolutions_left == 0


def test_reset_is_the_next_utc_midnight_across_a_day_boundary() -> None:
    before = datetime(2026, 12, 8, 23, 59, 59, tzinfo=UTC)
    midnight = datetime(2026, 12, 9, 0, 0, 0, tzinfo=UTC)
    assert plans.next_reset_at(before) == midnight
    assert plans.next_reset_at(midnight) == datetime(2026, 12, 10, tzinfo=UTC)
    assert plans.next_reset_at(datetime(2026, 12, 31, 12, tzinfo=UTC)) == datetime(
        2027, 1, 1, tzinfo=UTC
    )


def test_reset_uses_utc_whatever_the_zone_of_now() -> None:
    local = datetime(2026, 12, 8, 22, 0, tzinfo=UTC).astimezone(timezone(timedelta(hours=5)))
    assert plans.next_reset_at(local) == datetime(2026, 12, 9, tzinfo=UTC)


# voucher codes (A26)


def test_generated_codes_have_four_groups_of_four_crockford_characters() -> None:
    pattern = re.compile(r"^[0-9A-HJKMNP-TV-Z]{4}(-[0-9A-HJKMNP-TV-Z]{4}){3}$")
    codes = {plans.generate_voucher_code() for _ in range(200)}
    assert len(codes) == 200
    assert all(pattern.fullmatch(code) for code in codes)


def test_generated_codes_carry_80_bits_from_secrets(monkeypatch: pytest.MonkeyPatch) -> None:
    asked: list[int] = []

    def fake_randbits(bits: int) -> int:
        asked.append(bits)
        return (1 << 80) - 1

    monkeypatch.setattr("typeoke_core.plans.secrets.randbits", fake_randbits)
    assert plans.generate_voucher_code() == "ZZZZ-ZZZZ-ZZZZ-ZZZZ"
    assert asked == [80]
    monkeypatch.setattr("typeoke_core.plans.secrets.randbits", lambda _bits: 0)
    assert plans.generate_voucher_code() == "0000-0000-0000-0000"
    monkeypatch.setattr("typeoke_core.plans.secrets.randbits", lambda _bits: 1)
    assert plans.generate_voucher_code() == "0000-0000-0000-0001"


def test_normalization_ignores_case_spaces_and_hyphens() -> None:
    code = "ab12-cd34-ef56-gh78"
    assert plans.normalize_voucher_code(code) == "AB12CD34EF56GH78"
    assert plans.normalize_voucher_code(" ab12 cd34 ef56 gh78 ") == "AB12CD34EF56GH78"
    assert plans.normalize_voucher_code("AB12CD34EF56GH78") == "AB12CD34EF56GH78"


def test_hmac_is_the_same_with_and_without_hyphens_and_depends_on_the_key() -> None:
    code = plans.generate_voucher_code()
    key = b"k" * 32
    digest = plans.voucher_hmac(code, key)
    assert re.fullmatch(r"[0-9a-f]{64}", digest)
    assert plans.voucher_hmac(code.replace("-", "").lower(), key) == digest
    assert plans.voucher_hmac(code, b"j" * 32) != digest
    assert digest != code


# redeem_decision (7.4, 7.5, 7.7, 7.8, 7.9, A22)


@pytest.mark.parametrize(
    "voucher",
    [
        None,
        {},
        {**_voucher(), "usedBy": "someone"},
        {**_voucher(), "usedAt": NOW_EPOCH - 5},
        _voucher(plan="free"),
        _voucher(plan="gold"),
        _voucher(plan=1),
        _voucher(days=0),
        _voucher(days=367),
        _voucher(days=True),
        _voucher(days="30"),
        _voucher(redeem_by=None),
        _voucher(redeem_by="soon"),
        _voucher(redeem_by=NOW_EPOCH - 1),
        _voucher(redeem_by=NOW_EPOCH),
    ],
)
def test_unknown_used_malformed_or_late_voucher_is_invalid(voucher: object) -> None:
    decision = plans.redeem_decision(voucher, None, False, NOW)  # type: ignore[arg-type]
    assert decision == plans.RedeemInvalid()
    assert decision.code == "VOUCHER_INVALID"


def test_deadline_one_second_past_is_invalid_and_one_second_before_is_valid() -> None:
    late = _voucher(redeem_by=NOW_EPOCH - 1)
    early = _voucher(redeem_by=NOW_EPOCH + 1)
    assert isinstance(plans.redeem_decision(late, None, True, NOW), plans.RedeemInvalid)
    assert isinstance(plans.redeem_decision(early, None, False, NOW), plans.RedeemGrant)


def test_free_or_expired_plan_starts_the_new_plan_now() -> None:
    voucher = _voucher("max", 10)
    expected = plans.RedeemGrant("max", NOW + timedelta(days=10))
    assert plans.redeem_decision(voucher, None, False, NOW) == expected
    expired = _plan("pro", NOW_EPOCH)
    assert plans.redeem_decision(voucher, expired, False, NOW) == expected


def test_same_plan_extension_adds_days_to_the_current_expiry() -> None:
    current = _plan("pro", NOW_EPOCH + 5 * DAY)
    decision = plans.redeem_decision(_voucher("pro", 30), current, False, NOW)
    assert decision == plans.RedeemGrant("pro", NOW + timedelta(days=35))
    assert plans.redeem_decision(_voucher("pro", 30), current, True, NOW) == decision


def test_switch_without_confirmation_asks_for_it_with_the_five_fields() -> None:
    current = _plan("pro", NOW_EPOCH + 5 * DAY + 3600)
    decision = plans.redeem_decision(_voucher("max", 30), current, False, NOW)
    assert isinstance(decision, plans.RedeemConfirmationRequired)
    assert decision.code == "VOUCHER_CONFIRMATION_REQUIRED"
    assert decision.fields() == {
        "currentPlan": "pro",
        "currentExpiresAt": "2026-12-13T11:00:00Z",
        "currentDaysLeft": 5,
        "newPlan": "max",
        "voucherDays": 30,
    }
    ApiError(decision.code, **decision.fields())


def test_days_left_is_floored() -> None:
    current = _plan("max", NOW_EPOCH + DAY - 1)
    decision = plans.redeem_decision(_voucher("pro", 7), current, False, NOW)
    assert isinstance(decision, plans.RedeemConfirmationRequired)
    assert decision.current_days_left == 0


def test_switch_with_confirmation_starts_now_and_loses_the_old_days() -> None:
    current = _plan("pro", NOW_EPOCH + 20 * DAY)
    decision = plans.redeem_decision(_voucher("max", 30), current, True, NOW)
    assert decision == plans.RedeemGrant("max", NOW + timedelta(days=30))


def test_confirmation_is_not_needed_for_an_invalid_voucher() -> None:
    current = _plan("pro", NOW_EPOCH + 20 * DAY)
    decision = plans.redeem_decision(None, current, False, NOW)
    assert isinstance(decision, plans.RedeemInvalid)


# Decimal values (DynamoDB numbers), range bounds and the remaining edges

FAR_EPOCH = int(datetime(9999, 12, 30, tzinfo=UTC).timestamp())


def test_integral_decimals_are_accepted_like_ints() -> None:
    item = _plan("pro", Decimal(NOW_EPOCH + DAY))
    assert plans.effective_plan(item, NOW).name == "pro"
    voucher = _voucher("max", Decimal(30), Decimal(NOW_EPOCH + 100))
    decision = plans.redeem_decision(voucher, None, False, NOW)
    assert decision == plans.RedeemGrant("max", NOW + timedelta(days=30))


@pytest.mark.parametrize(
    "value",
    [Decimal("1.5"), Decimal("NaN"), Decimal("Infinity"), Decimal("-Infinity"), 1.5, True, "5"],
)
def test_non_integral_or_non_numeric_values_are_malformed(value: object) -> None:
    assert plans.effective_plan(_plan("pro", value), NOW).name == "free"
    big = NOW_EPOCH + DAY
    assert isinstance(
        plans.redeem_decision(_voucher(days=value, redeem_by=big), None, False, NOW),
        plans.RedeemInvalid,
    )
    assert isinstance(
        plans.redeem_decision(_voucher(redeem_by=value), None, False, NOW), plans.RedeemInvalid
    )


@pytest.mark.parametrize("value", [FAR_EPOCH, plans.MAX_EPOCH_SECONDS + 1, -1])
def test_out_of_range_epochs_are_malformed(value: int) -> None:
    assert plans.effective_plan(_plan("pro", value), NOW).name == "free"
    assert isinstance(
        plans.redeem_decision(_voucher(redeem_by=value), None, False, NOW), plans.RedeemInvalid
    )


def test_extension_near_the_bound_never_overflows() -> None:
    current = _plan("pro", plans.MAX_EPOCH_SECONDS)
    decision = plans.redeem_decision(_voucher("pro", 366), current, False, NOW)
    assert isinstance(decision, plans.RedeemGrant)


@pytest.mark.parametrize("days", [1, 366])
def test_edge_voucher_days_are_valid(days: int) -> None:
    decision = plans.redeem_decision(_voucher(days=days), None, False, NOW)
    assert decision == plans.RedeemGrant("pro", NOW + timedelta(days=days))


def test_max_to_max_extension_adds_days() -> None:
    current = _plan("max", NOW_EPOCH + 2 * DAY)
    decision = plans.redeem_decision(_voucher("max", 10), current, False, NOW)
    assert decision == plans.RedeemGrant("max", NOW + timedelta(days=12))


def test_guard_rejects_unknown_mode_even_without_a_required_plan() -> None:
    with pytest.raises(ValueError, match="mode"):
        plans.guard_decision(None, "free", "off")


def test_error_codes_exist_in_the_api_contract() -> None:
    for code in (
        plans.CODE_PLAN_REQUIRED,
        plans.CODE_VOUCHER_INVALID,
        plans.CODE_VOUCHER_CONFIRMATION_REQUIRED,
    ):
        assert code in ERRORS
