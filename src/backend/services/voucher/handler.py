"""``POST /v1/me/vouchers``: redeem a voucher code for a paid plan (requirement 7).

The handler validates the body through ``api.handle`` and runs the steps of 7.4 to 7.9: the
daily failure limit first (nothing else is read once it is reached), then the keyed hash of the
code, the voucher and plan reads, the decision of ``typeoke_core.plans`` and the atomic
redemption of ``db``. The code and the hash key live in memory for one call and are never
logged. A different active paid plan answers ``VOUCHER_CONFIRMATION_REQUIRED`` and is not a
failed attempt (A22). Any storage failure answers ``PLAN_UNAVAILABLE`` (5.3), including a failed
write of the failure counter, so the limit cannot be skipped by making that write fail.
"""

from collections.abc import Callable
from typing import Any, Protocol

from aws_lambda_powertools import Metrics
from aws_lambda_powertools.metrics import MetricUnit

from typeoke_core import api, db, plans, settings, ssm

logger = api.logger
metrics = Metrics(namespace="Typeoke", service="typeoke")

MAX_REDEEM_ATTEMPTS = 2
# The function times out at 6 s and the table and parameter clients wait up to 5 s per call, so
# a call is not started with less than this left: the answer is PLAN_UNAVAILABLE, not a 502.
MIN_REMAINING_MS = 1500


class LambdaContext(Protocol):
    """The part of the Lambda context this handler reads."""

    def get_remaining_time_in_millis(self) -> int: ...


def _ensure_time(remaining: Callable[[], int]) -> None:
    """Refuse to start an external call when too little of the time budget is left (M1)."""
    if remaining() < MIN_REMAINING_MS:
        logger.warning("voucher_time_budget_low")
        raise api.ApiError("PLAN_UNAVAILABLE")


def _emit_failure() -> None:
    metrics.add_metric(name="VoucherFailed", unit=MetricUnit.Count, value=1)
    metrics.flush_metrics()


def _audit(request: api.Request, outcome: str) -> None:
    logger.info("voucher_redeemed", outcome=outcome, at=request.now.isoformat())


def _invalid(request: api.Request) -> api.ApiError:
    """Count the failed attempt (7.6) and build the one answer of every invalid code (7.5)."""
    db.record_voucher_failure(request.sub, request.now)
    _emit_failure()
    _audit(request, "invalid")
    return api.ApiError(plans.CODE_VOUCHER_INVALID)


def _code_hash(code: str, key: bytes) -> str | None:
    """The keyed hash of the code, or ``None`` when the code cannot be hashed (invalid code)."""
    try:
        return plans.voucher_hmac(code, key)
    except ValueError:
        return None


def _redeem(
    request: api.Request,
    voucher_hash: str,
    voucher: dict[str, object] | None,
    confirm: bool,
    remaining: Callable[[], int],
) -> api.Reply:
    for attempt in range(MAX_REDEEM_ATTEMPTS):
        _ensure_time(remaining)
        seen = db.get_plan(request.sub)
        decision = plans.redeem_decision(voucher, seen, confirm, request.now)
        if isinstance(decision, plans.RedeemInvalid):
            raise _invalid(request)
        if isinstance(decision, plans.RedeemConfirmationRequired):
            _audit(request, "confirmation_required")
            raise api.ApiError(decision.code, **decision.fields())
        _ensure_time(remaining)
        outcome = db.redeem_voucher(request.sub, voucher_hash, decision, request.now, seen)
        if outcome is db.RedeemOutcome.REDEEMED:
            return _redeemed(request, seen, decision)
        if outcome is db.RedeemOutcome.VOUCHER_INVALID:
            raise _invalid(request)
        if attempt + 1 < MAX_REDEEM_ATTEMPTS:
            logger.info("redeem_retry", attempt=attempt + 1)
    raise api.ApiError("PLAN_UNAVAILABLE")


def _redeemed(
    request: api.Request, seen: dict[str, object] | None, grant: plans.RedeemGrant
) -> api.Reply:
    previous = plans.effective_plan(seen, request.now)
    _audit(request, "redeemed")
    if previous.name != grant.plan:
        logger.info(
            "plan_changed",
            outcome="changed",
            previous_plan=previous.name,
            new_plan=grant.plan,
            at=request.now.isoformat(),
        )
    expires_at = grant.expires_at.strftime("%Y-%m-%dT%H:%M:%SZ")
    return api.Reply({"plan": grant.plan, "expiresAt": expires_at})


def redeem(
    request: api.Request, config: settings.VoucherSettings, remaining: Callable[[], int]
) -> api.Reply:
    """The logic of the route; storage failures are ``PLAN_UNAVAILABLE`` (5.3)."""
    if request.body is None:
        raise api.ApiError("VALIDATION_ERROR")
    try:
        code = str(request.body["code"])
        return _guarded(request, config, code, request.body.get("confirmSwitch"), remaining)
    except db.StorageError:
        logger.error("voucher_storage_failed")
        raise api.ApiError("PLAN_UNAVAILABLE") from None


def _guarded(
    request: api.Request,
    config: settings.VoucherSettings,
    code: str,
    confirm: object,
    remaining: Callable[[], int],
) -> api.Reply:
    # Read-then-act on purpose (accepted): parallel requests may pass the read at 4 failures and
    # add one or two extra guesses above the limit; the route throttle bounds that.
    limit = settings.limits().voucher_failed_attempts_per_day
    if db.voucher_failures_today(request.sub, request.now) >= limit:
        _audit(request, "attempts_exceeded")
        raise api.ApiError("VOUCHER_ATTEMPTS")
    _ensure_time(remaining)
    key = ssm.get_required_secret(config.voucher_key_param_name).encode("utf-8")
    voucher_hash = _code_hash(code, key)
    if voucher_hash is None:
        raise _invalid(request)
    _ensure_time(remaining)
    voucher = db.get_voucher(voucher_hash)
    return _redeem(request, voucher_hash, voucher, confirm is True, remaining)


def lambda_handler(event: dict[str, Any], context: LambdaContext) -> dict[str, Any]:
    """The Lambda entrypoint."""

    def logic(request: api.Request, config: settings.VoucherSettings) -> api.Reply:
        return redeem(request, config, context.get_remaining_time_in_millis)

    return api.handle(
        event,
        logic,
        settings.voucher_settings,
        tombstone_check=db.is_deleted,
        schema="voucher",
    )
