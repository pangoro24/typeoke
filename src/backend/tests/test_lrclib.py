"""Tests of the LRCLIB integration with a stubbed opener and clock (criteria 4.7, 4.13)."""

import contextlib
import json
import ssl
import urllib.error
import urllib.parse
import urllib.request
from email.message import Message
from typing import Any

import pytest

from typeoke_core import http_client, lrclib
from typeoke_core.lyrics import LrclibRecord, ResolveError

FAKE_KEY = "fake-lrclib-key-0123"
USER_AGENT = "Typeoke/0.1 (https://example.invalid/typeoke)"
BODY = {"instrumental": False, "syncedLyrics": "[00:01.00]hello"}


class FakeResponse:
    def __init__(self, status: int, body: bytes) -> None:
        self.status = status
        self._body = body

    def __enter__(self) -> FakeResponse:
        return self

    def __exit__(self, *args: object) -> None:
        return None

    def read(self, limit: int) -> bytes:
        return self._body[:limit]


def _ok(body: object = BODY) -> FakeResponse:
    return FakeResponse(200, json.dumps(body).encode())


def _http_error(code: int, retry_after: str | None = None) -> urllib.error.HTTPError:
    headers = Message()
    if retry_after is not None:
        headers["Retry-After"] = retry_after
    return urllib.error.HTTPError("https://example.invalid/", code, "x", headers, None)


class FakeOpener:
    """Plays the outcomes in order (the last one repeats) and records every call."""

    def __init__(self, *outcomes: FakeResponse | Exception) -> None:
        self.outcomes = list(outcomes)
        self.calls: list[tuple[urllib.request.Request, float]] = []

    def open(self, request: urllib.request.Request, timeout: float) -> FakeResponse:
        self.calls.append((request, timeout))
        outcome = self.outcomes.pop(0) if len(self.outcomes) > 1 else self.outcomes[0]
        if isinstance(outcome, Exception):
            raise outcome
        return outcome


class Clock:
    """A clock that only moves when ``sleep`` is called, or when a call costs ``cost`` seconds."""

    def __init__(self) -> None:
        self.now = 0.0
        self.slept: list[float] = []

    def monotonic(self) -> float:
        return self.now

    def sleep(self, seconds: float) -> None:
        self.slept.append(seconds)
        self.now += seconds


@pytest.fixture(name="clock")
def clock_fixture(monkeypatch: pytest.MonkeyPatch) -> Clock:
    clock = Clock()
    monkeypatch.setattr(lrclib, "MONOTONIC", clock.monotonic)
    monkeypatch.setattr(lrclib, "SLEEP", clock.sleep)
    return clock


def _install(monkeypatch: pytest.MonkeyPatch, *outcomes: FakeResponse | Exception) -> FakeOpener:
    opener = FakeOpener(*outcomes)
    monkeypatch.setattr(lrclib, "OPENER", opener)
    return opener


def _fetch(deadline: float = 10.0, key: str | None = FAKE_KEY) -> LrclibRecord | None:
    return lrclib.fetch_record("Some Artist", "Some Track", 210, USER_AGENT, key, deadline)


def _unavailable(call: Any = _fetch) -> ResolveError:
    with pytest.raises(ResolveError) as raised:
        call()
    assert raised.value.code == "UPSTREAM_UNAVAILABLE"
    return raised.value


def test_request_has_the_user_agent_the_key_and_the_query(
    monkeypatch: pytest.MonkeyPatch, clock: Clock
) -> None:
    opener = _install(monkeypatch, _ok())
    assert _fetch() == LrclibRecord(False, "[00:01.00]hello")
    request, timeout = opener.calls[0]
    parts = urllib.parse.urlsplit(request.full_url)
    assert (parts.scheme, parts.netloc, parts.path) == ("https", "lrclib.net", "/api/get")
    assert urllib.parse.parse_qs(parts.query) == {
        "artist_name": ["Some Artist"],
        "track_name": ["Some Track"],
        "duration": ["210"],
    }
    assert request.get_header("User-agent") == USER_AGENT
    assert request.get_header("Lrclib-api-key") == FAKE_KEY
    assert FAKE_KEY not in request.full_url
    assert timeout == 5.0


def test_no_key_header_without_a_key(monkeypatch: pytest.MonkeyPatch, clock: Clock) -> None:
    opener = _install(monkeypatch, _ok())
    _fetch(key=None)
    assert not opener.calls[0][0].has_header("Lrclib-api-key")
    assert opener.calls[0][0].get_header("User-agent") == USER_AGENT


def test_untrusted_names_are_url_encoded(monkeypatch: pytest.MonkeyPatch, clock: Clock) -> None:
    opener = _install(monkeypatch, _ok())
    lrclib.fetch_record("A&b=c#d", "T ?x", 5, USER_AGENT, None, 10)
    query = urllib.parse.urlsplit(opener.calls[0][0].full_url).query
    assert urllib.parse.parse_qs(query)["artist_name"] == ["A&b=c#d"]


def test_timeout_never_passes_the_deadline(monkeypatch: pytest.MonkeyPatch, clock: Clock) -> None:
    opener = _install(monkeypatch, _ok())
    _fetch(deadline=2.5)
    assert opener.calls[0][1] == 2.5


def test_404_is_no_record(monkeypatch: pytest.MonkeyPatch, clock: Clock) -> None:
    _install(monkeypatch, _http_error(404))
    assert _fetch() is None


@pytest.mark.parametrize(
    ("body", "record"),
    [
        ({"instrumental": True, "syncedLyrics": None}, LrclibRecord(True, None)),
        ({"instrumental": False, "syncedLyrics": None}, LrclibRecord(False, None)),
        ({"instrumental": False}, LrclibRecord(False, None)),
        ({**BODY, "plainLyrics": "x", "id": 1}, LrclibRecord(False, "[00:01.00]hello")),
    ],
)
def test_record_shapes(
    monkeypatch: pytest.MonkeyPatch, clock: Clock, body: dict[str, Any], record: LrclibRecord
) -> None:
    _install(monkeypatch, _ok(body))
    assert _fetch() == record


def test_429_with_retry_after_1_is_retried_once(
    monkeypatch: pytest.MonkeyPatch, clock: Clock
) -> None:
    opener = _install(monkeypatch, _http_error(429, "1"), _ok())
    assert _fetch() == LrclibRecord(False, "[00:01.00]hello")
    assert clock.slept == [1]
    assert len(opener.calls) == 2
    assert opener.calls[1][1] == 5.0


def test_retry_timeout_is_cut_to_what_is_left(
    monkeypatch: pytest.MonkeyPatch, clock: Clock
) -> None:
    opener = _install(monkeypatch, _http_error(429, "2"), _ok())
    _fetch(deadline=4.0)
    assert opener.calls[1][1] == 2.0


def test_429_with_retry_after_5_is_unavailable(
    monkeypatch: pytest.MonkeyPatch, clock: Clock
) -> None:
    opener = _install(monkeypatch, _http_error(429, "5"))
    _unavailable()
    assert clock.slept == []
    assert len(opener.calls) == 1


@pytest.mark.parametrize(
    "retry_after", [None, "", "abc", "-1", "1.5", "Wed, 21 Oct 2026 07:28:00 GMT", "٢"]
)
def test_429_with_an_unusable_retry_after_is_unavailable(
    monkeypatch: pytest.MonkeyPatch, clock: Clock, retry_after: str | None
) -> None:
    _install(monkeypatch, _http_error(429, retry_after))
    _unavailable()
    assert clock.slept == []


def test_retry_after_that_does_not_fit_in_the_deadline_is_unavailable(
    monkeypatch: pytest.MonkeyPatch, clock: Clock
) -> None:
    opener = _install(monkeypatch, _http_error(429, "2"), _ok())
    _unavailable(lambda: _fetch(deadline=2.0))
    assert clock.slept == []
    assert len(opener.calls) == 1


def test_second_429_is_unavailable_without_a_third_call(
    monkeypatch: pytest.MonkeyPatch, clock: Clock
) -> None:
    opener = _install(monkeypatch, _http_error(429, "1"))
    _unavailable()
    assert len(opener.calls) == 2
    assert clock.slept == [1]


def test_deadline_used_up_by_the_first_call_stops_the_retry(
    monkeypatch: pytest.MonkeyPatch, clock: Clock
) -> None:
    class Slow(FakeOpener):
        def open(self, request: urllib.request.Request, timeout: float) -> FakeResponse:
            clock.now += 3.0
            return super().open(request, timeout)

    opener = Slow(_http_error(429, "1"), _ok())
    monkeypatch.setattr(lrclib, "OPENER", opener)
    _unavailable(lambda: _fetch(deadline=4.0))
    assert len(opener.calls) == 1
    assert clock.slept == []


def test_exhausted_deadline_makes_no_call(monkeypatch: pytest.MonkeyPatch, clock: Clock) -> None:
    opener = _install(monkeypatch, _ok())
    _unavailable(lambda: _fetch(deadline=0))
    assert opener.calls == []


@pytest.mark.parametrize(
    "outcome",
    [
        _http_error(301),
        _http_error(401),
        _http_error(400),
        _http_error(500),
        _http_error(503),
        TimeoutError("secret detail " + FAKE_KEY),
        urllib.error.URLError("secret detail"),
        ssl.SSLError("secret detail"),
        FakeResponse(204, b""),
        FakeResponse(200, b"not json"),
        FakeResponse(200, b"[]"),
        FakeResponse(200, b"{}"),
        FakeResponse(200, b'{"instrumental": "no"}'),
        FakeResponse(200, b'{"instrumental": false, "syncedLyrics": 5}'),
        FakeResponse(200, b" " * (http_client.MAX_BODY_BYTES + 1)),
    ],
    ids=lambda outcome: type(outcome).__name__,
)
def test_failures_are_unavailable(
    monkeypatch: pytest.MonkeyPatch, clock: Clock, outcome: FakeResponse | Exception
) -> None:
    _install(monkeypatch, outcome)
    error = _unavailable()
    assert FAKE_KEY not in str(error) + repr(error)
    assert error.__cause__ is None


@pytest.mark.parametrize(
    ("outcome", "reason"),
    [
        (_http_error(500), "http_5xx"),
        (_http_error(401), "http_4xx"),
        (TimeoutError(), "timeout"),
        (OSError("x"), "transport"),
        (FakeResponse(200, b"[" * 100_000), "bad_response"),
    ],
    ids=lambda value: type(value).__name__ + str(getattr(value, "code", "")),
)
def test_the_reason_is_from_the_fixed_vocabulary(
    monkeypatch: pytest.MonkeyPatch, clock: Clock, outcome: FakeResponse | Exception, reason: str
) -> None:
    _install(monkeypatch, outcome)
    error = _unavailable()
    assert (error.upstream, error.reason) == ("lrclib", reason)


@pytest.mark.parametrize("code", [404, 429])
def test_an_http_error_answer_is_closed(
    monkeypatch: pytest.MonkeyPatch, clock: Clock, code: int
) -> None:
    error = _http_error(code, "9" if code == 429 else None)
    closed: list[bool] = []
    monkeypatch.setattr(error, "close", lambda: closed.append(True))
    _install(monkeypatch, error)
    with contextlib.suppress(ResolveError):
        _fetch()
    assert closed


def test_nothing_is_logged(
    monkeypatch: pytest.MonkeyPatch, clock: Clock, caplog: pytest.LogCaptureFixture
) -> None:
    caplog.set_level(0)
    _install(monkeypatch, _http_error(500))
    _unavailable()
    assert caplog.records == []
