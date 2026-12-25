"""Environment configuration and the limits file fail closed."""

import json
from dataclasses import fields
from pathlib import Path

import pytest

from typeoke_core import settings
from typeoke_core.api import load_schema
from typeoke_core.config import DEFAULT_CONFIG

COMMON = {"TABLE_NAME": "table-1", "USER_POOL_ID": "pool-1", "APP_CLIENT_ID": "client-1"}
RESOLVE = {
    "BEDROCK_MODEL_ID": "profile-1",
    "BEDROCK_OUTPUT_MODE": "tool",
    "YOUTUBE_KEY_PARAM_NAME": "/p/youtube",
    "LRCLIB_KEY_PARAM_NAME": "/p/lrclib",
    "LRCLIB_USER_AGENT": "agent/1",
}
SESSION_CEILING = {"MAX_PLAN_DAILY_SESSIONS": "100"}
SESSION = {"GUARD_MODE": "enforce", "MAX_PLAN_DAILY_SESSIONS": "100"}
VOUCHER = {"VOUCHER_KEY_PARAM_NAME": "/p/voucher", "GUARD_MODE": "log-only"}
LOADERS = {
    "common": (settings.common_settings, COMMON),
    "account": (settings.account_settings, COMMON | SESSION_CEILING),
    "resolve": (settings.resolve_settings, COMMON | RESOLVE),
    "session": (settings.session_settings, COMMON | SESSION),
    "voucher": (settings.voucher_settings, COMMON | VOUCHER),
}


def _set_env(monkeypatch: pytest.MonkeyPatch, values: dict[str, str]) -> None:
    for name, value in values.items():
        monkeypatch.setenv(name, value)


def _limits_raw() -> dict[str, int]:
    raw = json.loads(settings.LIMITS_PATH.read_text(encoding="utf-8"))
    assert isinstance(raw, dict)
    return raw


def test_versioned_limits_file_matches_the_requirements() -> None:
    limits = settings.load_limits()
    assert (limits.free_plays_per_day, limits.pro_plays_per_day) == (3, 10)
    assert limits.resolutions_per_day == 10
    assert limits.voucher_failed_attempts_per_day == 5
    assert limits.negative_cache_seconds == 24 * 3600
    assert (limits.refused_lookups_per_day, limits.refused_lookup_cache_seconds) == (30, 3600)
    assert limits.lyrics_cache_seconds == 30 * 24 * 3600
    assert limits.session_grace_seconds == 15 * 60
    assert limits.session_cleanup_seconds == 24 * 3600
    assert limits.event_log_retention_seconds == 90 * 24 * 3600
    assert limits.plausibility_min_wall_clock_percent == 90
    assert limits.plausibility_wall_clock_slack_ms == 5000
    assert (limits.plausibility_max_chars_per_second, limits.plausibility_window_ms) == (20, 10000)
    assert (limits.max_events, limits.max_commit_text_length) == (5000, 300)
    assert (limits.max_body_bytes, limits.max_finish_body_bytes) == (4096, 512 * 1024)
    assert settings.limits() is settings.limits()


def test_schemas_use_the_same_numbers_as_the_limits_file() -> None:
    limits = settings.limits()
    assert load_schema("finish")["properties"]["events"]["maxItems"] == limits.max_events


def test_commit_text_limit_has_one_value_in_the_limits_file_and_the_scoring_config() -> None:
    assert settings.limits().max_commit_text_length == DEFAULT_CONFIG.max_typed_chars


@pytest.mark.parametrize(
    "mutation",
    [
        lambda raw: raw.pop("free_plays_per_day"),
        lambda raw: raw.update(extra=1),
        lambda raw: raw.update(free_plays_per_day=0),
        lambda raw: raw.update(free_plays_per_day=True),
        lambda raw: raw.update(free_plays_per_day="3"),
        lambda raw: raw.update(free_plays_per_day=1.5),
        lambda raw: raw.update(plausibility_min_wall_clock_percent=101),
        lambda raw: raw.update(max_body_bytes=raw["max_finish_body_bytes"] + 1),
    ],
)
def test_invalid_limits_fail_to_load(mutation: object, tmp_path: Path) -> None:
    raw = _limits_raw()
    mutation(raw)  # type: ignore[operator]
    path = tmp_path / "limits.json"
    path.write_text(json.dumps(raw), encoding="utf-8")
    with pytest.raises(settings.ConfigurationError):
        settings.load_limits(path)


@pytest.mark.parametrize("content", ["{", "[]", '"text"', ""])
def test_malformed_limits_file_fails_to_load(content: str, tmp_path: Path) -> None:
    path = tmp_path / "limits.json"
    path.write_text(content, encoding="utf-8")
    with pytest.raises(settings.ConfigurationError):
        settings.load_limits(path)


def test_missing_limits_file_fails_to_load(tmp_path: Path) -> None:
    with pytest.raises(settings.ConfigurationError):
        settings.load_limits(tmp_path / "absent.json")


@pytest.mark.parametrize("name", LOADERS)
def test_each_function_loads_its_settings(name: str, monkeypatch: pytest.MonkeyPatch) -> None:
    loader, env = LOADERS[name]
    _set_env(monkeypatch, env)
    loaded = loader()
    assert loaded.table_name == "table-1"
    assert loaded.app_client_id == "client-1"
    assert len(fields(loaded)) == len(env)


@pytest.mark.parametrize("empty", ["", "   "])
@pytest.mark.parametrize(
    ("name", "variable"),
    [(name, variable) for name, (_, env) in LOADERS.items() for variable in env],
)
def test_empty_or_missing_variable_fails_closed(
    name: str, variable: str, empty: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    loader, env = LOADERS[name]
    _set_env(monkeypatch, env)
    monkeypatch.setenv(variable, empty)
    with pytest.raises(settings.ConfigurationError, match=variable):
        loader()
    monkeypatch.delenv(variable)
    with pytest.raises(settings.ConfigurationError, match=variable):
        loader()


@pytest.mark.parametrize("value", ["", "Enforce", "off", "log_only"])
def test_invalid_guard_mode_fails_closed(value: str, monkeypatch: pytest.MonkeyPatch) -> None:
    _set_env(monkeypatch, COMMON | SESSION | {"GUARD_MODE": value})
    with pytest.raises(settings.ConfigurationError, match="GUARD_MODE"):
        settings.session_settings()


_NOT_ASCII_DIGITS = "１００"  # noqa: RUF001  (full-width digits on purpose)


@pytest.mark.parametrize("value", ["", "0", "-1", "1.5", "abc", _NOT_ASCII_DIGITS])
def test_invalid_session_ceiling_fails_closed(value: str, monkeypatch: pytest.MonkeyPatch) -> None:
    _set_env(monkeypatch, COMMON | SESSION | {"MAX_PLAN_DAILY_SESSIONS": value})
    with pytest.raises(settings.ConfigurationError, match="MAX_PLAN_DAILY_SESSIONS"):
        settings.session_settings()


def test_account_settings_carry_the_ceiling(monkeypatch: pytest.MonkeyPatch) -> None:
    _set_env(monkeypatch, COMMON | SESSION_CEILING)
    assert settings.account_settings().max_plan_daily_sessions == 100


def test_session_settings_carry_the_ceiling_and_the_mode(monkeypatch: pytest.MonkeyPatch) -> None:
    _set_env(monkeypatch, COMMON | SESSION)
    loaded = settings.session_settings()
    assert (loaded.guard_mode, loaded.max_plan_daily_sessions) == ("enforce", 100)


def test_error_message_names_the_variable_never_the_value(monkeypatch: pytest.MonkeyPatch) -> None:
    _set_env(monkeypatch, COMMON | SESSION | {"GUARD_MODE": "secret-looking-value"})
    with pytest.raises(settings.ConfigurationError) as caught:
        settings.session_settings()
    assert "secret-looking-value" not in str(caught.value)
