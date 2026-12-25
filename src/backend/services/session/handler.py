"""``POST /v1/sessions`` and ``POST /v1/sessions/{sessionId}/finish``: the game session.

Start (requirements 5.3, 5.4, 6, 8.1, 8.2, 8.11): the plan is read first and a storage error
there is ``PLAN_UNAVAILABLE``, never a higher allowance; the song comes from the cache (a
missing, expired or negative entry is ``SONG_NOT_RESOLVED`` and nothing is counted); one
transaction counts the play and opens the session. This is the only path that returns the
timeline with the lyrics (A9).

Finish (8.3 to 8.10, 8.12): the session is looked up under ``USER#<sub>`` only, so another
player's id is ``SESSION_NOT_FOUND``. The event log is stored, then scored by
``typeoke_core.sessions`` from the stored timeline and settings; nothing the client sends but
the events decides the result. A rejected play is stored as rejected and answered as
``PLAY_REJECTED``; an accepted one is stored with its summary and answered with the full
result. ``clientResult`` only feeds the ``ParityMismatch`` metric.

Logs carry the ``sub`` and error codes only; never typed text, lyric text or the client result.
"""

from datetime import UTC, datetime
from typing import Any
from uuid import uuid4

from aws_lambda_powertools import Metrics
from aws_lambda_powertools.metrics import MetricUnit

from typeoke_core import api, call_budget, db, plans, sessions, settings
from typeoke_core.models import (
    PlaySettings,
    Timeline,
    parse_play_settings,
    play_settings_to_json,
    timeline_to_json,
)

logger = api.logger
metrics = Metrics(namespace="Typeoke", service="typeoke")

# Internal deadline of one request (FN-TIMEOUT-01, FN-DEADLINE-02): the function times out at
# 25 s and the gateway at 28 s. No table call starts with less than its worst case left.
DEADLINE_SECONDS = 23.0
START_ROUTE = "POST /v1/sessions"
FINISH_ROUTE = "POST /v1/sessions/{sessionId}/finish"
# Starting a session needs no paid plan: the daily allowance is the only limit. The guard is
# kept so that a requirement can be switched on by configuration of this constant alone.
REQUIRED_PLAN: str | None = None
# The only retryable codes the contract allows: 503 on start, 500 on finish.
PLAN_UNAVAILABLE = "PLAN_UNAVAILABLE"
FINISH_UNAVAILABLE = "INTERNAL_ERROR"
PLAUSIBILITY_REASONS = frozenset(
    {sessions.REASON_IMPLAUSIBLE_DURATION, sessions.REASON_IMPLAUSIBLE_TYPING}
)


def _emit(name: str) -> None:
    metrics.add_metric(name=name, unit=MetricUnit.Count, value=1)
    metrics.flush_metrics()


# ------------------------------------------------------------------------------- start


def _plan_name(request: api.Request, deadline: float) -> plans.PlanName:
    """The plan in force; a storage error denies the request (5.3)."""
    api.within_budget(deadline, "plan", PLAN_UNAVAILABLE)
    try:
        item = db.get_plan(request.sub)
    except db.StorageError:
        logger.error("session_plan_unavailable")
        raise api.ApiError("PLAN_UNAVAILABLE") from None
    return plans.effective_plan(item, request.now).name


def _guard(plan: str, config: settings.SessionSettings) -> None:
    decision = plans.guard_decision(REQUIRED_PLAN, plan, config.guard_mode)
    if decision == "deny":
        raise api.ApiError(plans.CODE_PLAN_REQUIRED)
    if decision == "allow-logged":
        logger.warning("guard_denied", mode=config.guard_mode, plan=plan)
        _emit("GuardDenied")


def _open(
    request: api.Request,
    session_id: str,
    cached: db.CachedSong,
    play_settings: PlaySettings,
    allowance: int,
    deadline: float,
) -> db.StartOutcome:
    """Count the play and open the session; a refused call writes nothing (``PLAN_UNAVAILABLE``)."""
    play_deadline = sessions.session_deadline(
        request.now, cached.summary.duration_seconds, settings.limits()
    )
    try:
        return db.start_session(
            request.sub,
            session_id,
            cached,
            play_settings,
            request.now,
            play_deadline,
            allowance,
            budget_deadline=deadline,
        )
    except call_budget.BudgetExhausted as refusal:
        raise api.budget_refusal(refusal.step, PLAN_UNAVAILABLE) from None


def start(request: api.Request, config: settings.SessionSettings, deadline: float) -> api.Reply:
    """The logic of ``POST /v1/sessions``."""
    if request.body is None:
        raise api.ApiError("VALIDATION_ERROR")
    # The schema accepts a whole float such as 90.0 as an integer; the strict parse does not.
    play_settings = parse_play_settings(request.body["settings"])
    if not isinstance(play_settings, PlaySettings):
        raise api.ApiError("VALIDATION_ERROR")
    plan = _plan_name(request, deadline)
    _guard(plan, config)
    limits = settings.limits()
    allowance = plans.allowance(plan, limits, config.max_plan_daily_sessions)
    api.within_budget(deadline, "song", PLAN_UNAVAILABLE)
    cached = db.get_song(str(request.body["videoId"]), request.now)
    if not isinstance(cached, db.CachedSong):
        raise api.ApiError("SONG_NOT_RESOLVED")
    session_id = str(uuid4())
    outcome = _open(request, session_id, cached, play_settings, allowance, deadline)
    if outcome is db.StartOutcome.DAILY_LIMIT:
        raise api.ApiError("DAILY_LIMIT")
    _emit("PlayStarted")
    return api.Reply(
        {
            "sessionId": session_id,
            "timeline": timeline_to_json(cached.timeline),
            "settings": play_settings_to_json(play_settings),
        }
    )


# ------------------------------------------------------------------------------ finish


class _OpenSession:
    """The stored fields of an open session that the scoring needs."""

    def __init__(self, item: dict[str, object]) -> None:
        timeline, play_settings = item.get("timeline"), item.get("settings")
        started_at, sort_key = item.get("startedAt"), item.get("playSortKey")
        title, artist = item.get("title"), item.get("artist")
        if not (
            isinstance(timeline, Timeline)
            and isinstance(play_settings, PlaySettings)
            and isinstance(started_at, int)
            and isinstance(sort_key, str)
            and isinstance(title, str)
            and isinstance(artist, str)
        ):
            raise db.StorageError("stored session is not valid")
        self.timeline = timeline
        self.settings = play_settings
        self.started_at = datetime.fromtimestamp(started_at, UTC)
        self.sort_key = sort_key
        self.title = title
        self.artist = artist


def _store_log(request: api.Request, session_id: str, events: object, deadline: float) -> None:
    """Store the submitted log; only a log that cannot be stored is the client's fault (8.9)."""
    api.within_budget(deadline, "store_log", FINISH_UNAVAILABLE)
    try:
        db.put_log(request.sub, session_id, events, request.now)
    except ValueError:
        raise api.ApiError("VALIDATION_ERROR") from None


def _reject(
    request: api.Request,
    session_id: str,
    play: _OpenSession,
    rejection: sessions.PlayRejection,
    deadline: float,
) -> api.Reply:
    """Store a rejected play and answer ``PLAY_REJECTED`` (8.7).

    ``MALFORMED_PLAY_SETTINGS`` is not a reason of the contract: the settings are stored by the
    server after validation, so it can only be a defect and is answered as ``INTERNAL_ERROR``.
    """
    if rejection.reason not in api.PLAY_REJECTED_REASONS:
        raise RuntimeError("the play was rejected for a reason outside the API contract")
    api.within_budget(deadline, "finish_session", FINISH_UNAVAILABLE)
    outcome = db.finish_session(request.sub, session_id, play.sort_key, rejection)
    if outcome is db.FinishOutcome.NOT_OPEN:
        raise api.ApiError("SESSION_FINISHED")
    _emit("PlayRejected")
    if rejection.reason in PLAUSIBILITY_REASONS:
        logger.info("play_rejected", outcome=rejection.reason, at=request.now.isoformat())
    raise api.ApiError("PLAY_REJECTED", reason=rejection.reason)


def finish(request: api.Request, config: settings.SessionSettings, deadline: float) -> api.Reply:
    """The logic of ``POST /v1/sessions/{sessionId}/finish``.

    A call that the budget does not cover is not started and the answer is ``INTERNAL_ERROR``
    (retryable). The session is then still open, exactly as after a storage error: the log
    write is idempotent and the result is written by one transaction, so a retry finishes it.
    """
    session_id = request.path_parameters.get("sessionId", "")
    if request.body is None or settings.SUB_PATTERN.fullmatch(session_id) is None:
        raise api.ApiError("VALIDATION_ERROR")
    events = request.body["events"]
    if isinstance(events, list) and len(events) > settings.limits().max_events:
        raise api.ApiError("VALIDATION_ERROR")
    api.within_budget(deadline, "get_session", FINISH_UNAVAILABLE)
    item = db.get_session(request.sub, session_id)
    state = sessions.finish_state(item, request.now)
    if state is not sessions.FinishState.OPEN or item is None:
        raise api.ApiError(state.value)
    play = _OpenSession(item)
    _store_log(request, session_id, events, deadline)
    outcome = sessions.evaluate_play(
        play.timeline,
        play_settings_to_json(play.settings),
        events,
        play.started_at,
        request.now,
        settings.limits(),
    )
    if isinstance(outcome, sessions.PlayRejection):
        return _reject(request, session_id, play, outcome, deadline)
    summary = sessions.summarize(outcome.result, play.title, play.artist, request.now)
    api.within_budget(deadline, "finish_session", FINISH_UNAVAILABLE)
    recorded = db.finish_session(request.sub, session_id, play.sort_key, summary)
    if recorded is db.FinishOutcome.NOT_OPEN:
        raise api.ApiError("SESSION_FINISHED")
    if sessions.parity_mismatch(outcome.result, request.body["clientResult"]):
        _emit("ParityMismatch")
    return api.Reply(sessions.full_result(outcome.result))


# --------------------------------------------------------------------------- entrypoint


def lambda_handler(event: dict[str, Any], context: object) -> dict[str, Any]:
    """The Lambda entrypoint of both session routes (the route key decides)."""
    deadline = call_budget.now() + DEADLINE_SECONDS
    route = event.get("routeKey")
    if route == START_ROUTE:
        run, schema = start, "session_start"
    elif route == FINISH_ROUTE:
        run, schema = finish, "finish"
    else:
        logger.error("session_unknown_route")
        return api.error_response("INTERNAL_ERROR")

    def logic(request: api.Request, config: settings.SessionSettings) -> api.Reply:
        return run(request, config, deadline)

    return api.handle(
        event,
        logic,
        settings.session_settings,
        tombstone_check=db.is_deleted,
        schema=schema,
    )
