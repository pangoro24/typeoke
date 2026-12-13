"""``POST /v1/me/vouchers``: redeem a voucher code for a paid plan (requirement 7).

The handler validates the body through ``api.handle`` and runs the steps of 7.4 to 7.9: the
daily failure limit first (nothing else is read once it is reached), then the keyed hash of the
code, the voucher and plan reads, the decision of ``typeoke_core.plans`` and the atomic
redemption of ``db``. The code and the hash key live in memory for one call and are never
logged. A different active paid plan answers ``VOUCHER_CONFIRMATION_REQUIRED`` and is not a
failed attempt (A22). Any storage failure answers ``PLAN_UNAVAILABLE`` (5.3), including a failed
write of the failure counter, so the limit cannot be skipped by making that write fail.
"""

from typing import Any

from aws_lambda_powertools import Metrics
from aws_lambda_powertools.metrics import MetricUnit

from typeoke_core import api, call_budget, db, plans, settings, ssm

logger = api.logger
metrics = Metrics(namespace="Typeoke", service="typeoke")

MAX_REDEEM_ATTEMPTS = 2
# Internal deadline of one request (FN-TIMEOUT-01): the function times out at 15 s and the
# gateway at 18 s. No table or parameter call starts with less than its worst case left; the
# answer is then PLAN_UNAVAILABLE (503, retryable), never a gateway timeout.
DEADLINE_SECONDS = 14.0
UNAVAILABLE = "PLAN_UNAVAILABLE"


def _emit_failure() -> None:
    metrics.add_metric(name="VoucherFailed", unit=MetricUnit.Count, value=1)
    metrics.flush_metrics()


def _audit(request: api.Request, outcome: str) -> None:
    logger.info("voucher_redeemed", outcome=outcome, at=request.now.isoformat())


def _invalid(request: api.Request, deadline: float) -> api.ApiError:
    """Count the failed attempt (7.6) and build the one answer of every invalid code (7.5)."""
    api.within_budget(deadline, "record_failure", UNAVAILABLE)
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
    deadline: float,
) -> api.Reply:
    for attempt in range(MAX_REDEEM_ATTEMPTS):
        api.within_budget(deadline, "plan", UNAVAILABLE)
        seen = db.get_plan(request.sub)
        decision = plans.redeem_decision(voucher, seen, confirm, request.now)
        if isinstance(decision, plans.RedeemInvalid):
            raise _invalid(request, deadline)
        if isinstance(decision, plans.RedeemConfirmationRequired):
            _audit(request, "confirmation_required")
            raise api.ApiError(decision.code, **decision.fields())
        api.within_budget(deadline, "redeem", UNAVAILABLE)
        outcome = db.redeem_voucher(request.sub, voucher_hash, decision, request.now, seen)
        if outcome is db.RedeemOutcome.REDEEMED:
            return _redeemed(request, seen, decision)
        if outcome is db.RedeemOutcome.VOUCHER_INVALID:
            raise _invalid(request, deadline)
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


def redeem(request: api.Request, config: settings.VoucherSettings, deadline: float) -> api.Reply:
    """The logic of the route; storage failures are ``PLAN_UNAVAILABLE`` (5.3)."""
    if request.body is None:
        raise api.ApiError("VALIDATION_ERROR")
    try:
        code = str(request.body["code"])
        return _guarded(request, config, code, request.body.get("confirmSwitch"), deadline)
    except db.StorageError:
        logger.error("voucher_storage_failed")
        raise api.ApiError("PLAN_UNAVAILABLE") from None


def _guarded(
    request: api.Request,
    config: settings.VoucherSettings,
    code: str,
    confirm: object,
    deadline: float,
) -> api.Reply:
    # Read-then-act on purpose (accepted): parallel requests may pass the read at 4 failures and
    # add one or two extra guesses above the limit; the route throttle bounds that.
    limit = settings.limits().voucher_failed_attempts_per_day
    api.within_budget(deadline, "failures_today", UNAVAILABLE)
    if db.voucher_failures_today(request.sub, request.now) >= limit:
        _audit(request, "attempts_exceeded")
        raise api.ApiError("VOUCHER_ATTEMPTS")
    api.within_budget(deadline, "secret", UNAVAILABLE)
    key = ssm.get_required_secret(config.voucher_key_param_name).encode("utf-8")
    voucher_hash = _code_hash(code, key)
    if voucher_hash is None:
        raise _invalid(request, deadline)
    api.within_budget(deadline, "voucher", UNAVAILABLE)
    voucher = db.get_voucher(voucher_hash)
    return _redeem(request, voucher_hash, voucher, confirm is True, deadline)


def lambda_handler(event: dict[str, Any], context: object) -> dict[str, Any]:
    """The Lambda entrypoint."""
    deadline = call_budget.now() + DEADLINE_SECONDS

    def logic(request: api.Request, config: settings.VoucherSettings) -> api.Reply:
        return redeem(request, config, deadline)

    return api.handle(
        event,
        logic,
        settings.voucher_settings,
        tombstone_check=db.is_deleted,
        schema="voucher",
    )
