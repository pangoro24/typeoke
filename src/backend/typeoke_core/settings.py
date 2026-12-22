"""Environment configuration and the versioned limits file (fail closed).

Every value comes from an environment variable fed by the template (no literal defaults);
an empty, blank or invalid value raises ``ConfigurationError``, which the handler wrapper
answers as ``INTERNAL_ERROR``. Settings are read lazily, one loader per function, so a
function needs only the variables it uses. The exception messages name the variable, never
its value. ``limits.json`` holds the allowances, caps and thresholds that are not secrets
and not per-environment; it is validated when loaded.
"""

import json
import os
import re
from dataclasses import dataclass, fields
from functools import lru_cache
from pathlib import Path

LIMITS_PATH = Path(__file__).resolve().parent / "limits.json"
GUARD_MODES = ("enforce", "log-only")
MAX_PERCENT = 100
SUB_PATTERN = re.compile(r"^[A-Za-z0-9-]{1,64}$")  # Cognito sub and API session ids


class ConfigurationError(Exception):
    """The configuration is missing or invalid (the message never carries a value)."""


@dataclass(frozen=True, slots=True)
class Limits:
    """Contents of ``limits.json``; every field is a positive integer."""

    free_plays_per_day: int
    pro_plays_per_day: int
    resolutions_per_day: int
    refused_lookups_per_day: int
    voucher_failed_attempts_per_day: int
    negative_cache_seconds: int
    refused_lookup_cache_seconds: int
    lyrics_cache_seconds: int
    session_grace_seconds: int
    session_cleanup_seconds: int
    event_log_retention_seconds: int
    plausibility_min_wall_clock_percent: int
    plausibility_wall_clock_slack_ms: int
    plausibility_max_chars_per_second: int
    plausibility_window_ms: int
    max_events: int
    max_commit_text_length: int
    max_body_bytes: int
    max_finish_body_bytes: int


def parse_limits(raw: object) -> Limits:
    """Validate the decoded content of ``limits.json``: exact keys, positive integers."""
    names = [field.name for field in fields(Limits)]
    if not isinstance(raw, dict) or set(raw) != set(names):
        raise ConfigurationError("limits file: unexpected or missing keys")
    values: dict[str, int] = {}
    for name in names:
        value = raw[name]
        if type(value) is not int or value <= 0:
            raise ConfigurationError(f"limits file: {name} must be a positive integer")
        values[name] = value
    limits = Limits(**values)
    if limits.plausibility_min_wall_clock_percent > MAX_PERCENT:
        raise ConfigurationError("limits file: plausibility_min_wall_clock_percent above 100")
    if limits.max_body_bytes > limits.max_finish_body_bytes:
        raise ConfigurationError("limits file: max_body_bytes above max_finish_body_bytes")
    return limits


def load_limits(path: Path = LIMITS_PATH) -> Limits:
    """Read and validate a limits file."""
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise ConfigurationError("limits file: cannot be read as JSON") from error
    return parse_limits(raw)


@lru_cache(maxsize=1)
def limits() -> Limits:
    """The validated limits of the deployed package, loaded once per process."""
    return load_limits()


def _text(name: str) -> str:
    value = os.environ.get(name, "").strip()
    if not value:
        raise ConfigurationError(f"environment variable {name} is empty or missing")
    return value


def _guard_mode() -> str:
    value = _text("GUARD_MODE")
    if value not in GUARD_MODES:
        raise ConfigurationError("environment variable GUARD_MODE is invalid")
    return value


def _positive_int(name: str) -> int:
    value = _text(name)
    if not value.isascii() or not value.isdigit() or int(value) <= 0:
        raise ConfigurationError(f"environment variable {name} is not a positive integer")
    return int(value)


def table_name() -> str:
    """The data table name (``TABLE_NAME``); empty or missing fails closed."""
    return _text("TABLE_NAME")


@dataclass(frozen=True, slots=True)
class CommonSettings:
    """Variables every function needs."""

    table_name: str
    user_pool_id: str
    app_client_id: str


def _common() -> dict[str, str]:
    return {
        "table_name": _text("TABLE_NAME"),
        "user_pool_id": _text("USER_POOL_ID"),
        "app_client_id": _text("APP_CLIENT_ID"),
    }


def common_settings() -> CommonSettings:
    """Settings of the delete function (the common set only)."""
    return CommonSettings(**_common())


@dataclass(frozen=True, slots=True)
class AccountSettings(CommonSettings):
    """Settings of the account function (the ceiling is the allowance shown for plan max)."""

    max_plan_daily_sessions: int


def account_settings() -> AccountSettings:
    return AccountSettings(
        **_common(), max_plan_daily_sessions=_positive_int("MAX_PLAN_DAILY_SESSIONS")
    )


@dataclass(frozen=True, slots=True)
class ResolveSettings(CommonSettings):
    """Settings of the resolve function."""

    bedrock_model_id: str
    bedrock_output_mode: str
    youtube_key_param_name: str
    lrclib_key_param_name: str
    lrclib_user_agent: str


def resolve_settings() -> ResolveSettings:
    return ResolveSettings(
        **_common(),
        bedrock_model_id=_text("BEDROCK_MODEL_ID"),
        bedrock_output_mode=_text("BEDROCK_OUTPUT_MODE"),
        youtube_key_param_name=_text("YOUTUBE_KEY_PARAM_NAME"),
        lrclib_key_param_name=_text("LRCLIB_KEY_PARAM_NAME"),
        lrclib_user_agent=_text("LRCLIB_USER_AGENT"),
    )


@dataclass(frozen=True, slots=True)
class SessionSettings(CommonSettings):
    """Settings of the session function."""

    guard_mode: str
    max_plan_daily_sessions: int


def session_settings() -> SessionSettings:
    return SessionSettings(
        **_common(),
        guard_mode=_guard_mode(),
        max_plan_daily_sessions=_positive_int("MAX_PLAN_DAILY_SESSIONS"),
    )


@dataclass(frozen=True, slots=True)
class VoucherSettings(CommonSettings):
    """Settings of the voucher function."""

    voucher_key_param_name: str
    guard_mode: str


def voucher_settings() -> VoucherSettings:
    return VoucherSettings(
        **_common(),
        voucher_key_param_name=_text("VOUCHER_KEY_PARAM_NAME"),
        guard_mode=_guard_mode(),
    )
