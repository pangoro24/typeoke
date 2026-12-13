"""Handler support: error codes, responses, claims re-check, body limits and the wrapper.

Every handler is a thin entrypoint that calls ``handle``: it loads the function settings,
re-checks the authorizer claims, applies the body limits and the request schema, runs the
logic and builds the response. Anything unexpected becomes ``INTERNAL_ERROR`` and is logged
by exception type only. The error codes, statuses and messages are the contract of
``docs/openapi.yaml``. No cloud SDK or HTTP client is imported here.

Logging rule: only the ``sub``, the request id, the route key, the status, an error code and
an exception type are ever logged. Request bodies, headers, the exception text and the
schema-validation text (which echoes the offending data) never are, and Powertools'
``log_event`` is never enabled.
"""

import base64
import binascii
import json
from collections.abc import Callable, Mapping
from dataclasses import dataclass
from datetime import UTC, datetime
from functools import lru_cache
from pathlib import Path
from typing import Any, cast

from aws_lambda_powertools import Logger
from aws_lambda_powertools.utilities.validation import SchemaValidationError, validate

from typeoke_core import call_budget, settings
from typeoke_core.models import decode_json

logger = Logger()

SCHEMAS_DIR = Path(__file__).resolve().parent / "schemas"
SCHEMA_NAMES = frozenset({"resolve", "session_start", "finish", "voucher"})
FINISH_SCHEMA = "finish"
JSON_CONTENT_TYPE = "application/json"
PLAY_REJECTED_REASONS = (
    "MALFORMED_EVENT_LOG",
    "NON_MONOTONIC_TIME",
    "INCONSISTENT_WORD_INDEX",
    "IMPLAUSIBLE_TYPING_SPEED",
    "IMPLAUSIBLE_PLAY_DURATION",
)
VOUCHER_CONFIRMATION_FIELDS = frozenset(
    {"currentPlan", "currentExpiresAt", "currentDaysLeft", "newPlan", "voucherDays"}
)


@dataclass(frozen=True, slots=True)
class ErrorSpec:
    """HTTP status and generic English message of one error code."""

    status: int
    message: str


ERRORS: dict[str, ErrorSpec] = {
    "VALIDATION_ERROR": ErrorSpec(400, "The request is not valid."),
    "INVALID_URL": ErrorSpec(400, "That is not a supported YouTube link."),
    "VOUCHER_INVALID": ErrorSpec(400, "That voucher code is not valid."),
    "UNAUTHENTICATED": ErrorSpec(401, "Sign in again."),
    "PLAN_REQUIRED": ErrorSpec(403, "Your plan does not include this."),
    "VIDEO_NOT_FOUND": ErrorSpec(404, "That video was not found."),
    "SESSION_NOT_FOUND": ErrorSpec(404, "That session was not found."),
    "SONG_NOT_RESOLVED": ErrorSpec(404, "That song has not been looked up yet."),
    "SESSION_FINISHED": ErrorSpec(409, "That session is already finished."),
    "VOUCHER_CONFIRMATION_REQUIRED": ErrorSpec(409, "Confirm that you want to switch plan."),
    "SESSION_EXPIRED": ErrorSpec(410, "That session has expired."),
    "NOT_EMBEDDABLE": ErrorSpec(422, "That video cannot be played here."),
    "TOO_LONG": ErrorSpec(422, "That video is too long."),
    "NO_SYNCED_LYRICS": ErrorSpec(422, "No synced lyrics were found for that video."),
    "UNSUPPORTED_LANGUAGE": ErrorSpec(422, "That song is not in a supported language."),
    "NOT_A_SONG": ErrorSpec(422, "That video does not look like a song."),
    "SONG_NOT_IDENTIFIED": ErrorSpec(422, "The song could not be identified."),
    "PLAY_REJECTED": ErrorSpec(422, "That play could not be accepted."),
    "DAILY_LIMIT": ErrorSpec(429, "You reached today's play limit."),
    "RESOLVE_LIMIT": ErrorSpec(429, "You reached today's limit of new songs."),
    "VOUCHER_ATTEMPTS": ErrorSpec(429, "Too many voucher attempts today."),
    "RATE_LIMITED": ErrorSpec(429, "Too many requests. Try again shortly."),
    "DELETION_INCOMPLETE": ErrorSpec(500, "The deletion did not finish. Try again."),
    "INTERNAL_ERROR": ErrorSpec(500, "Something went wrong. Try again later."),
    "UPSTREAM_UNAVAILABLE": ErrorSpec(503, "A service we depend on is unavailable."),
    "PLAN_UNAVAILABLE": ErrorSpec(503, "Your plan could not be checked. Try again later."),
}


class ApiError(Exception):
    """An answer with an error code; ``extra`` holds the fields the code carries.

    ``PLAY_REJECTED`` carries ``reason``; ``VOUCHER_CONFIRMATION_REQUIRED`` carries the five
    fields of the contract; no other code carries extra fields. A wrong use is a programming
    error and raises ``ValueError`` when the error is built.
    """

    def __init__(self, code: str, **extra: object) -> None:
        super().__init__(code)
        if code not in ERRORS:
            raise ValueError("unknown error code")
        expected = _expected_extra(code)
        if set(extra) != expected:
            raise ValueError("unexpected extra fields for the error code")
        if code == "PLAY_REJECTED" and extra["reason"] not in PLAY_REJECTED_REASONS:
            raise ValueError("unknown rejection reason")
        self.code = code
        self.extra = dict(extra)


def budget_refusal(step: str, code: str) -> ApiError:
    """The controlled answer when the time left does not cover one more call (FN-TIMEOUT-01).

    ``code`` is a retryable code the route already declares; ``step`` is a fixed name of the
    call that was not started (never personal data).
    """
    logger.warning("call_budget_exhausted", step=step)
    return ApiError(code)


def within_budget(deadline: float, step: str, code: str) -> None:
    """Return when a call started now is sure to end by ``deadline``; else raise ``code``."""
    try:
        call_budget.require_call_budget(deadline)
    except call_budget.BudgetExhausted:
        raise budget_refusal(step, code) from None


def _expected_extra(code: str) -> frozenset[str]:
    if code == "PLAY_REJECTED":
        return frozenset({"reason"})
    if code == "VOUCHER_CONFIRMATION_REQUIRED":
        return VOUCHER_CONFIRMATION_FIELDS
    return frozenset()


def _response(status: int, body: Mapping[str, object]) -> dict[str, Any]:
    return {
        "statusCode": status,
        "headers": {"content-type": JSON_CONTENT_TYPE},
        "isBase64Encoded": False,
        "body": json.dumps(body, separators=(",", ":"), ensure_ascii=False),
    }


def error_response(code: str, **extra: object) -> dict[str, Any]:
    """Build ``{code, message, ...extra}`` with the status of the code."""
    error = ApiError(code, **extra)
    spec = ERRORS[code]
    return _response(spec.status, {"code": code, "message": spec.message, **error.extra})


def success_response(body: Mapping[str, object], status: int = 200) -> dict[str, Any]:
    """Build a JSON success response."""
    return _response(status, body)


def utc_now() -> datetime:
    """The one clock of the handlers (timezone-aware UTC); tests replace it."""
    return datetime.now(UTC)


@dataclass(frozen=True, slots=True)
class Request:
    """What the logic receives: the verified identity and the validated input."""

    sub: str
    now: datetime
    body: dict[str, Any] | None
    path_parameters: Mapping[str, str]
    query: Mapping[str, str]


@dataclass(frozen=True, slots=True)
class Reply:
    """A success answer of the logic."""

    body: Mapping[str, object]
    status: int = 200


def verified_sub(event: Mapping[str, Any], app_client_id: str) -> str:
    """Re-check the authorizer claims and return the ``sub`` (the only identity source).

    The gateway already verified the token; this checks that it is an access token of this
    app client. Anything missing or unexpected is ``UNAUTHENTICATED``.
    """
    claims = _claims(event)
    if claims.get("token_use") != "access" or claims.get("client_id") != app_client_id:
        raise ApiError("UNAUTHENTICATED")
    sub = claims.get("sub")
    if not isinstance(sub, str) or settings.SUB_PATTERN.fullmatch(sub) is None:
        raise ApiError("UNAUTHENTICATED")
    return sub


def _claims(event: Mapping[str, Any]) -> Mapping[str, Any]:
    node: Any = event
    for key in ("requestContext", "authorizer", "jwt", "claims"):
        node = node.get(key) if isinstance(node, Mapping) else None
    return node if isinstance(node, Mapping) else {}


def body_limit(schema: str | None) -> int:
    """Largest accepted body in bytes: 512 KB for finish, 4 KB for everything else."""
    limits = settings.limits()
    return limits.max_finish_body_bytes if schema == FINISH_SCHEMA else limits.max_body_bytes


def _header(headers: object, name: str) -> object:
    if not isinstance(headers, Mapping):
        return None
    for key, value in headers.items():
        if isinstance(key, str) and key.lower() == name:
            return value
    return None


def read_body(event: Mapping[str, Any], limit: int) -> str | None:
    """Return the decoded body text, enforcing ``limit`` before any parsing.

    The limit is checked on the ``content-length`` header and on the decoded body; either
    over the limit (or a header that is not a number) is ``VALIDATION_ERROR``.
    """
    headers = event.get("headers")
    declared = _header(headers, "content-length")
    if declared is not None and (
        not isinstance(declared, str)
        or not declared.isascii()
        or not declared.isdigit()
        or int(declared) > limit
    ):
        raise ApiError("VALIDATION_ERROR")
    raw = event.get("body")
    if raw is None or raw == "":
        return None
    if not isinstance(raw, str):
        raise ApiError("VALIDATION_ERROR")
    if event.get("isBase64Encoded") is True:
        if len(raw) > limit // 3 * 4 + 8:
            raise ApiError("VALIDATION_ERROR")
        try:
            data = base64.b64decode(raw, validate=True)
        except (binascii.Error, ValueError) as error:
            raise ApiError("VALIDATION_ERROR") from error
    else:
        data = raw.encode("utf-8", errors="surrogatepass")
    if len(data) > limit:
        raise ApiError("VALIDATION_ERROR")
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError as error:
        raise ApiError("VALIDATION_ERROR") from error


@lru_cache(maxsize=len(SCHEMA_NAMES))
def load_schema(name: str) -> dict[str, Any]:
    """Load one request schema of ``schemas/``."""
    if name not in SCHEMA_NAMES:
        raise ValueError("unknown schema")
    schema: dict[str, Any] = json.loads((SCHEMAS_DIR / f"{name}.json").read_text(encoding="utf-8"))
    return schema


def parse_body(text: str, schema: str) -> dict[str, Any]:
    """Decode the body strictly and validate it against the named schema.

    Invalid JSON, a non-object, an unknown field or any other schema failure is
    ``VALIDATION_ERROR``; the validation text (which echoes the data) is dropped. Every
    request schema has ``type: object``, so a validated body is a dict.
    """
    try:
        data = decode_json(text)
    except (ValueError, RecursionError) as error:
        raise ApiError("VALIDATION_ERROR") from error
    try:
        validate(event=data, schema=load_schema(schema))
    except SchemaValidationError as error:
        raise ApiError("VALIDATION_ERROR") from error
    return cast(dict[str, Any], data)


def _string_map(value: object) -> Mapping[str, str]:
    if not isinstance(value, Mapping):
        return {}
    return {k: v for k, v in value.items() if isinstance(k, str) and isinstance(v, str)}


def handle[S: settings.CommonSettings](
    event: Mapping[str, Any],
    logic: Callable[[Request, S], Reply],
    load_settings: Callable[[], S],
    *,
    tombstone_check: Callable[[str], bool] | None,
    schema: str | None = None,
) -> dict[str, Any]:
    """Run one request: settings, claims, tombstone, body limits and schema, logic, response.

    ``tombstone_check`` takes the verified ``sub`` and says whether the account was deleted;
    when it is true the answer is ``UNAUTHENTICATED`` and the logic never runs. The argument
    has no default, so a handler cannot forget it: every route passes ``db.is_deleted`` except
    ``DELETE /v1/me``, which passes ``None`` explicitly because it resumes a deletion (10.4).
    The check runs after the claims re-check and before the body is read. A check that
    raises is not an answer: the request is refused as ``INTERNAL_ERROR``.

    ``ApiError`` becomes its ``{code, message}`` answer; any other exception (including a
    configuration error) becomes ``INTERNAL_ERROR`` and only its type is logged.
    """
    request_id = _request_id(event)
    logger.append_keys(request_id=request_id)
    try:
        function_settings = load_settings()
        sub = verified_sub(event, function_settings.app_client_id)
        logger.append_keys(sub=sub)
        if tombstone_check is not None and tombstone_check(sub):
            raise ApiError("UNAUTHENTICATED")
        text = read_body(event, body_limit(schema))
        body = None
        if schema is not None:
            if text is None:
                raise ApiError("VALIDATION_ERROR")
            body = parse_body(text, schema)
        request = Request(
            sub=sub,
            now=utc_now(),
            body=body,
            path_parameters=_string_map(event.get("pathParameters")),
            query=_string_map(event.get("queryStringParameters")),
        )
        reply = logic(request, function_settings)
        logger.info("request_completed", status=reply.status)
        return success_response(reply.body, reply.status)
    except ApiError as error:
        logger.info("request_rejected", error_code=error.code)
        return error_response(error.code, **error.extra)
    except Exception as error:
        logger.error("request_failed", exception_type=type(error).__name__)
        return error_response("INTERNAL_ERROR")
    finally:
        logger.remove_keys(["request_id", "sub"])


def _request_id(event: Mapping[str, Any]) -> str:
    context = event.get("requestContext")
    value = context.get("requestId") if isinstance(context, Mapping) else None
    return value if isinstance(value, str) and len(value) <= 128 else ""
