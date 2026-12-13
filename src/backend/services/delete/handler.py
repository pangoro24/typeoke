"""``DELETE /v1/me``: delete the account and its data (requirements 10.2 to 10.5, 12.2).

The steps run in this order and each one is idempotent, so a retry resumes where a failed
call stopped: global sign-out, the ``DELETED`` tombstone, every other ``USER#<sub>`` item
(vouchers links aside), the voucher links (``usedBy`` is removed from the voucher, which stays
used, then the link goes), one final sweep of the same items (for a request that was already
past its tombstone check), and last the user pool user. The shared ``SONG#`` cache is never
touched (10.5). The user is deleted last, so while any step is unfinished the player can still
sign in and call this route again; an internal deadline turns unfinished work into
``DELETION_INCOMPLETE`` (10.4).

Logs carry the ``sub`` and the outcome only.
"""

from dataclasses import dataclass
from typing import Any

from typeoke_core import api, call_budget, cognito_admin, db, settings

logger = api.logger

DELETE_ROUTE = "DELETE /v1/me"
DEADLINE_SECONDS = 15.0


@dataclass(slots=True)
class _Progress:
    """The step in progress, a fixed name that goes to the log when a step fails."""

    step: str = "sign_out"


def _within(deadline: float) -> None:
    """Raise ``BudgetExhausted`` unless one more call is sure to end before ``deadline``.

    A call is never started with less time left than its worst case (``call_budget``), so the
    handler always answers before the deadline, whatever the dependencies do.
    """
    call_budget.require_call_budget(deadline)


def _delete_items(sub: str, deadline: float) -> list[str]:
    """Delete every item but the tombstone and the voucher links; return the link HMACs."""
    links: list[str] = []
    for page in db.iter_user_items(sub, deadline):
        if page.removable:
            db.delete_user_items(sub, page.removable, deadline)
        links.extend(page.voucher_links)
    return links


def _release_vouchers(sub: str, links: list[str], deadline: float) -> None:
    """Detach the player from each voucher (it stays used), then delete the link."""
    for voucher_hmac in links:
        _within(deadline)
        db.detach_voucher(voucher_hmac)
        _within(deadline)
        db.delete_voucher_link(sub, voucher_hmac)


def _delete(
    request: api.Request, config: settings.CommonSettings, deadline: float, progress: _Progress
) -> None:
    sub = request.sub
    progress.step = "sign_out"
    _within(deadline)
    cognito_admin.global_sign_out(config.user_pool_id, sub)
    progress.step = "tombstone"
    _within(deadline)
    db.put_tombstone(sub, request.now)
    progress.step = "delete_items"
    links = _delete_items(sub, deadline)
    progress.step = "detach_vouchers"
    _release_vouchers(sub, links, deadline)
    # A request that passed its tombstone check just before the tombstone was written can
    # still write USER# items; one more sweep right before the user goes leaves no orphans.
    progress.step = "final_sweep"
    _release_vouchers(sub, _delete_items(sub, deadline), deadline)
    progress.step = "delete_user"
    _within(deadline)
    cognito_admin.delete_user(config.user_pool_id, sub)


def delete_account(request: api.Request, config: settings.CommonSettings) -> api.Reply:
    """The logic of ``DELETE /v1/me``."""
    deadline = call_budget.now() + DEADLINE_SECONDS
    progress = _Progress()
    try:
        _delete(request, config, deadline, progress)
    except (
        call_budget.BudgetExhausted,
        db.StorageError,
        cognito_admin.IdentityError,
    ) as error:
        logger.error(
            "account_deleted",
            outcome="incomplete",
            step=progress.step,
            exception_type=type(error).__name__,
        )
        raise api.ApiError("DELETION_INCOMPLETE") from None
    logger.info("account_deleted", outcome="complete")
    return api.Reply({})


def lambda_handler(event: dict[str, Any], context: object) -> dict[str, Any]:
    """The Lambda entrypoint of ``DELETE /v1/me``."""
    if event.get("routeKey") != DELETE_ROUTE:
        logger.error("delete_unknown_route")
        return api.error_response("INTERNAL_ERROR")
    # Requirement 10.4: no tombstone check on this route. The tombstone this route writes
    # must not lock the player out of the retry that completes an interrupted deletion.
    return api.handle(
        event, delete_account, settings.common_settings, tombstone_check=None, schema=None
    )
