"""``GET /v1/me`` and ``GET /v1/me/plays``: the account summary and the play history.

Summary (requirement 5.6): the plan in force, today's plays and new-song resolutions, and the
next reset. A storage error while reading any of it is ``PLAN_UNAVAILABLE``, never a default
plan (5.3). For plan ``max`` the allowance shown is the configured daily ceiling (F3).

History (9.1 to 9.4): pages of 20 newest first of the signed-in player only. The continuation
token is validated before storage is called; a token that is not one this API issued is
``VALIDATION_ERROR``. Each entry is built from an explicit list of fields (the summary of 8.10
plus the derived status), so nothing else stored on a play item (keys, deadline, any text of a
session) can reach the answer. A play that is still open (``started`` and not past its deadline)
has no status in the contract and no result yet, so it is left out of the page.

Logs carry the ``sub`` and error codes only.
"""

from collections.abc import Mapping
from datetime import UTC, datetime
from typing import Any

from typeoke_core import api, call_budget, db, plans, sessions, settings

logger = api.logger

# Internal deadline of one request (FN-TIMEOUT-01): the function times out at 15 s and the
# gateway at 18 s. No table call starts with less than its worst case left.
DEADLINE_SECONDS = 14.0
SUMMARY_ROUTE = "GET /v1/me"
PLAYS_ROUTE = "GET /v1/me/plays"
SETTING_NAMES = ("accent_insensitive", "case_insensitive")
STATUS_ACCEPTED = "accepted"
STATUS_REJECTED = "rejected"
STATUSES = frozenset({STATUS_ACCEPTED, STATUS_REJECTED, "abandoned", sessions.STATUS_EXPIRED})
REASONS = frozenset(
    {
        "MALFORMED_EVENT_LOG",
        "NON_MONOTONIC_TIME",
        "INCONSISTENT_WORD_INDEX",
        "IMPLAUSIBLE_TYPING_SPEED",
        "IMPLAUSIBLE_PLAY_DURATION",
    }
)
RANKS = frozenset({"S", "A", "B", "C", "D"})
BASIS_POINTS_MAX = 10_000
TEXT_MAX_LENGTH = 200  # maxLength of title and artist in PlayHistoryEntry


# ------------------------------------------------------------------------------ summary


def summary(request: api.Request, config: settings.AccountSettings, deadline: float) -> api.Reply:
    """The logic of ``GET /v1/me``; a refused call is ``PLAN_UNAVAILABLE`` like a read error."""
    try:
        api.within_budget(deadline, "plan", "PLAN_UNAVAILABLE")
        plan_item = db.get_plan(request.sub)
        api.within_budget(deadline, "plays_today", "PLAN_UNAVAILABLE")
        plays_used = db.plays_today(request.sub, request.now)
        api.within_budget(deadline, "resolutions_today", "PLAN_UNAVAILABLE")
        resolutions_used = db.resolutions_today(request.sub, request.now)
    except db.StorageError:
        logger.error("account_plan_unavailable")
        raise api.ApiError("PLAN_UNAVAILABLE") from None
    account = plans.account_summary(
        plan_item,
        plays_used,
        resolutions_used,
        settings.limits(),
        config.max_plan_daily_sessions,
        request.now,
    )
    return api.Reply(account.to_body())


# ------------------------------------------------------------------------------ history


def _instant(value: object) -> str:
    if type(value) is not int:
        raise ValueError("stored instant is not a number")
    return datetime.fromtimestamp(value, UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def _text(item: Mapping[str, object], name: str) -> str:
    value = item.get(name)
    if not isinstance(value, str):
        raise ValueError("stored field is not text")
    return value


def _title_text(item: Mapping[str, object], name: str) -> str:
    value = _text(item, name)
    if len(value) > TEXT_MAX_LENGTH:
        raise ValueError("stored text is longer than the contract allows")
    return value


def _video_id(item: Mapping[str, object]) -> str:
    value = _text(item, "videoId")
    if db.VIDEO_ID_PATTERN.fullmatch(value) is None:
        raise ValueError("stored video id is not valid")
    return value


def _play_settings(item: Mapping[str, object]) -> dict[str, bool]:
    stored = item.get("settings")
    if not isinstance(stored, Mapping):
        raise ValueError("stored settings are not a map")
    flags = {name: stored.get(name) for name in SETTING_NAMES}
    if not all(isinstance(flag, bool) for flag in flags.values()):
        raise ValueError("stored setting is not a flag")
    return {name: bool(flag) for name, flag in flags.items()}


def _whole(item: Mapping[str, object], name: str, maximum: int | None = None) -> int:
    value = item.get(name)
    if type(value) is not int or value < 0 or (maximum is not None and value > maximum):
        raise ValueError("stored number is out of range")
    return value


def _accepted_fields(item: Mapping[str, object]) -> dict[str, object]:
    rank = item.get("rank")
    seeked = item.get("seeked")
    if not isinstance(rank, str) or rank not in RANKS or type(seeked) is not bool:
        raise ValueError("stored result is not valid")
    return {
        "score": _whole(item, "score"),
        "rank": rank,
        "accuracyBp": _whole(item, "accuracyBp", BASIS_POINTS_MAX),
        "hitRateBp": _whole(item, "hitRateBp", BASIS_POINTS_MAX),
        "maxCombo": _whole(item, "maxCombo"),
        "seeked": seeked,
    }


def entry(item: Mapping[str, object], now: datetime) -> dict[str, object] | None:
    """One history entry: exactly the fields of ``PlayHistoryEntry`` that apply to the status.

    ``None`` for a play still open. Raises ``ValueError`` when the stored item is not valid.
    """
    status = sessions.history_status(item, now)
    if status == sessions.STATUS_STARTED:
        return None
    if status not in STATUSES:
        raise ValueError("stored status is not a history status")
    result: dict[str, object] = {
        "startedAt": _instant(item.get("startedAt")),
        "videoId": _video_id(item),
        "title": _title_text(item, "title"),
        "artist": _title_text(item, "artist"),
        "status": status,
        "settings": _play_settings(item),
    }
    if status == STATUS_ACCEPTED:
        result.update(_accepted_fields(item))
    elif status == STATUS_REJECTED:
        reason = _text(item, "reason")
        if reason not in REASONS:
            raise ValueError("stored reason is not a rejection reason")
        result["reason"] = reason
    return result


def _checked(item: Mapping[str, object], now: datetime) -> dict[str, object] | None:
    try:
        return entry(item, now)
    except ValueError:
        logger.error("account_play_not_valid", sort_key=item.get("SK"))
        raise


def plays(request: api.Request, config: settings.AccountSettings, deadline: float) -> api.Reply:
    """The logic of ``GET /v1/me/plays``; a refused call is ``INTERNAL_ERROR`` (the only 5xx
    the contract declares for this route), retryable.
    """
    token = request.query.get("next")
    after = None
    if token is not None:
        after = sessions.decode_token(token)
        if after is None:
            raise api.ApiError("VALIDATION_ERROR")
    api.within_budget(deadline, "list_plays", "INTERNAL_ERROR")
    page = db.list_plays(request.sub, after)
    try:
        entries = [shown for item in page.items if (shown := _checked(item, request.now))]
    except ValueError as error:
        raise db.StorageError("stored play is not valid") from error
    api.within_budget(deadline, "get_total", "INTERNAL_ERROR")
    body: dict[str, object] = {"entries": entries, "lifetimeTotal": db.get_total(request.sub)}
    if page.next_after is not None:
        body["next"] = sessions.encode_token(page.next_after)
    return api.Reply(body)


# --------------------------------------------------------------------------- entrypoint


def lambda_handler(event: dict[str, Any], context: object) -> dict[str, Any]:
    """The Lambda entrypoint of both account routes (the route key decides)."""
    deadline = call_budget.now() + DEADLINE_SECONDS
    route = event.get("routeKey")
    if route == SUMMARY_ROUTE:
        run = summary
    elif route == PLAYS_ROUTE:
        run = plays
    else:
        logger.error("account_unknown_route")
        return api.error_response("INTERNAL_ERROR")

    def logic(request: api.Request, config: settings.AccountSettings) -> api.Reply:
        return run(request, config, deadline)

    return api.handle(
        event, logic, settings.account_settings, tombstone_check=db.is_deleted, schema=None
    )
