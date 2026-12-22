"""Plans, the plan guard, the account summary and voucher rules (ADR 0010).

Pure functions: the clock (``now``) is always an argument and nothing here reads storage, the
environment or the network. Items are the decoded DynamoDB maps with plain Python values:

* plan item: ``{"plan": "pro" | "max", "expiresAt": <epoch seconds, int>}``;
* voucher item: ``{"plan": "pro" | "max", "days": <int>, "redeemBy": <epoch seconds, int>}``,
  plus ``usedBy`` and ``usedAt`` once redeemed (``usedAt`` stays after account deletion, so
  either one marks the voucher as used).

An item that is missing, malformed or expired never raises: the plan is ``free`` (5.1) and the
voucher is invalid (7.5). Handlers map the decisions to the error codes named here.
"""

import hashlib
import hmac
import secrets
from collections.abc import Mapping
from dataclasses import dataclass
from datetime import UTC, date, datetime, timedelta
from decimal import Decimal
from typing import Final, Literal, Protocol

FREE: Final = "free"
PRO: Final = "pro"
MAX: Final = "max"
PLAN_RANK: Final = {FREE: 0, PRO: 1, MAX: 2}

GUARD_ENFORCE: Final = "enforce"
GUARD_LOG_ONLY: Final = "log-only"

CODE_PLAN_REQUIRED: Final = "PLAN_REQUIRED"
CODE_VOUCHER_INVALID: Final = "VOUCHER_INVALID"
CODE_VOUCHER_CONFIRMATION_REQUIRED: Final = "VOUCHER_CONFIRMATION_REQUIRED"

MAX_VOUCHER_DAYS: Final = 366
CODE_BITS: Final = 80
CODE_CHARS: Final = 16
CODE_GROUP: Final = 4
CROCKFORD: Final = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
_STRIPPED_CHARS: Final = str.maketrans("", "", " -")

# Epoch seconds above this (year 2200) are malformed, so date arithmetic can never overflow.
MAX_EPOCH_SECONDS: Final = 7_258_118_400

type PlanName = Literal["free", "pro", "max"]
type PaidPlan = Literal["pro", "max"]
type GuardDecision = Literal["allow", "deny", "allow-logged"]


class PlanLimits(Protocol):
    """The allowances of ``limits.json`` that this module reads."""

    @property
    def free_plays_per_day(self) -> int: ...

    @property
    def pro_plays_per_day(self) -> int: ...

    @property
    def resolutions_per_day(self) -> int: ...


@dataclass(frozen=True, slots=True)
class EffectivePlan:
    """The plan in force: ``free`` has no expiry, a paid plan has the instant it ends."""

    name: PlanName
    expires_at: datetime | None


@dataclass(frozen=True, slots=True)
class AccountSummary:
    """Account summary of requirement 5.6 (the ``Account`` schema of ``docs/openapi.yaml``)."""

    plan: PlanName
    expires_at: datetime | None
    plays_used: int
    plays_allowance: int
    plays_left: int
    resolutions_left: int
    resolutions_limit: int
    next_reset_at: datetime

    def to_body(self) -> dict[str, object]:
        """JSON body of ``GET /v1/me`` with RFC 3339 UTC instants."""
        return {
            "plan": self.plan,
            "expiresAt": None if self.expires_at is None else _iso(self.expires_at),
            "plays": {
                "used": self.plays_used,
                "allowance": self.plays_allowance,
                "left": self.plays_left,
            },
            "resolutions": {"left": self.resolutions_left, "limit": self.resolutions_limit},
            "nextResetAt": _iso(self.next_reset_at),
        }


@dataclass(frozen=True, slots=True)
class RedeemInvalid:
    """Unknown, used, expired-deadline or malformed voucher: ``VOUCHER_INVALID``, one message."""

    code: str = CODE_VOUCHER_INVALID


@dataclass(frozen=True, slots=True)
class RedeemConfirmationRequired:
    """A different paid plan is active: ``VOUCHER_CONFIRMATION_REQUIRED`` (409), not a failure.

    ``fields()`` holds the five extra fields of the error contract.
    """

    current_plan: PlanName
    current_expires_at: datetime
    current_days_left: int
    new_plan: PaidPlan
    voucher_days: int
    code: str = CODE_VOUCHER_CONFIRMATION_REQUIRED

    def fields(self) -> dict[str, object]:
        """The extra fields of ``ApiError('VOUCHER_CONFIRMATION_REQUIRED', ...)``."""
        return {
            "currentPlan": self.current_plan,
            "currentExpiresAt": _iso(self.current_expires_at),
            "currentDaysLeft": self.current_days_left,
            "newPlan": self.new_plan,
            "voucherDays": self.voucher_days,
        }


@dataclass(frozen=True, slots=True)
class RedeemGrant:
    """The voucher can be redeemed: the plan item to write."""

    plan: PaidPlan
    expires_at: datetime


type RedeemDecision = RedeemInvalid | RedeemConfirmationRequired | RedeemGrant


def _iso(moment: datetime) -> str:
    return moment.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def _require_aware(now: datetime) -> None:
    if now.tzinfo is None:
        raise ValueError("now must be timezone-aware")


def _integral(value: object) -> int | None:
    """An ``int`` or an integral ``Decimal`` (DynamoDB numbers); never a bool, float or string."""
    if type(value) is int:
        return value
    if type(value) is Decimal and value.is_finite() and value == value.to_integral_value():
        return int(value)
    return None


def _paid_plan(value: object) -> PaidPlan | None:
    if value == PRO:
        return PRO
    if value == MAX:
        return MAX
    return None


def _epoch_to_datetime(value: object) -> datetime | None:
    seconds = _integral(value)
    if seconds is None or not 0 <= seconds <= MAX_EPOCH_SECONDS:
        return None
    return datetime.fromtimestamp(seconds, UTC)


def effective_plan(item: Mapping[str, object] | None, now: datetime) -> EffectivePlan:
    """Plan in force at ``now`` (5.1, 5.2); a missing, malformed or expired item is ``free``.

    An item that expires exactly at ``now`` is expired.
    """
    _require_aware(now)
    free = EffectivePlan(FREE, None)
    if not isinstance(item, Mapping):
        return free
    name = _paid_plan(item.get("plan"))
    expires_at = _epoch_to_datetime(item.get("expiresAt"))
    if name is None or expires_at is None:
        return free
    if expires_at <= now:
        return free
    return EffectivePlan(name, expires_at)


def allowance(plan: str, limits: PlanLimits, max_ceiling: int) -> int:
    """Plays per UTC day: free and pro from ``limits``, ``max`` the configured ceiling."""
    if plan == FREE:
        return limits.free_plays_per_day
    if plan == PRO:
        return limits.pro_plays_per_day
    if plan == MAX:
        return max_ceiling
    raise ValueError("unknown plan")


def guard_decision(required_plan: str | None, plan: str, mode: str) -> GuardDecision:
    """Plan guard (5.4, 5.5): ``allow``, ``deny`` or, in ``log-only``, ``allow-logged``.

    ``deny`` is answered as ``PLAN_REQUIRED`` (403). ``allow-logged`` means the request would
    have been denied: the caller logs it and counts the ``GuardDenied`` metric. A route with
    no required plan always allows. An unknown mode is a programming error.
    """
    if mode not in (GUARD_ENFORCE, GUARD_LOG_ONLY):
        raise ValueError("unknown guard mode")
    if required_plan is None:
        return "allow"
    if required_plan not in PLAN_RANK or plan not in PLAN_RANK:
        raise ValueError("unknown plan")
    if PLAN_RANK[plan] >= PLAN_RANK[required_plan]:
        return "allow"
    return "allow-logged" if mode == GUARD_LOG_ONLY else "deny"


def next_reset_at(now: datetime) -> datetime:
    """The next 00:00 UTC strictly after ``now``."""
    _require_aware(now)
    today: date = now.astimezone(UTC).date()
    tomorrow = today + timedelta(days=1)
    return datetime(tomorrow.year, tomorrow.month, tomorrow.day, tzinfo=UTC)


def account_summary(
    item: Mapping[str, object] | None,
    plays_used: int,
    resolutions_used: int,
    limits: PlanLimits,
    max_ceiling: int,
    now: datetime,
) -> AccountSummary:
    """Account summary (5.6); for ``max`` the allowance is the daily ceiling (F3)."""
    plan = effective_plan(item, now)
    plays_allowance = allowance(plan.name, limits, max_ceiling)
    resolutions_limit = limits.resolutions_per_day
    return AccountSummary(
        plan=plan.name,
        expires_at=plan.expires_at,
        plays_used=plays_used,
        plays_allowance=plays_allowance,
        plays_left=max(0, plays_allowance - plays_used),
        resolutions_left=max(0, resolutions_limit - resolutions_used),
        resolutions_limit=resolutions_limit,
        next_reset_at=next_reset_at(now),
    )


def generate_voucher_code() -> str:
    """A new code: 80 random bits from ``secrets`` as ``XXXX-XXXX-XXXX-XXXX`` (Crockford)."""
    bits = secrets.randbits(CODE_BITS)
    chars = [CROCKFORD[(bits >> shift) & 31] for shift in range(CODE_BITS - 5, -5, -5)]
    text = "".join(chars)
    return "-".join(text[i : i + CODE_GROUP] for i in range(0, CODE_CHARS, CODE_GROUP))


def normalize_voucher_code(code: str) -> str:
    """Upper case with spaces and hyphens removed (A26)."""
    return code.translate(_STRIPPED_CHARS).upper()


def voucher_hmac(code: str, key: bytes) -> str:
    """HMAC-SHA256 of the normalized code, lower-case hex (64 characters)."""
    digest = hmac.new(key, normalize_voucher_code(code).encode("utf-8"), hashlib.sha256)
    return digest.hexdigest()


def redeem_decision(
    voucher: Mapping[str, object] | None,
    current_plan_item: Mapping[str, object] | None,
    confirm: bool,
    now: datetime,
) -> RedeemDecision:
    """Decide a redemption (7.4 to 7.9, A22); the storage layer makes it atomic.

    A voucher that is unknown, used, malformed or at or past its deadline is invalid. With no
    active paid plan, or the same plan, the days start now or extend the expiry; another active
    paid plan needs ``confirm``, and then the new plan starts now and the old days are lost.
    """
    _require_aware(now)
    parsed = _parse_voucher(voucher, now)
    if parsed is None:
        return RedeemInvalid()
    new_plan, days = parsed
    current = effective_plan(current_plan_item, now)
    if current.expires_at is None or (current.name != new_plan and confirm):
        return RedeemGrant(new_plan, now + timedelta(days=days))
    if current.name == new_plan:
        return RedeemGrant(new_plan, current.expires_at + timedelta(days=days))
    return RedeemConfirmationRequired(
        current_plan=current.name,
        current_expires_at=current.expires_at,
        current_days_left=(current.expires_at - now).days,
        new_plan=new_plan,
        voucher_days=days,
    )


def _parse_voucher(
    voucher: Mapping[str, object] | None, now: datetime
) -> tuple[PaidPlan, int] | None:
    if not isinstance(voucher, Mapping) or "usedBy" in voucher or "usedAt" in voucher:
        return None
    redeem_by = _epoch_to_datetime(voucher.get("redeemBy"))
    plan = _paid_plan(voucher.get("plan"))
    days = _integral(voucher.get("days"))
    if plan is None or days is None or not 1 <= days <= MAX_VOUCHER_DAYS:
        return None
    if redeem_by is None or redeem_by <= now:
        return None
    return plan, days
