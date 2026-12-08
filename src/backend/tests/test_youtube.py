"""Tests of the YouTube integration with a stubbed opener (criteria 4.2, 4.13, 12.3, SCR M2)."""

import json
import ssl
import urllib.error
import urllib.parse
import urllib.request
from email.message import Message
from typing import Any

import pytest

from typeoke_core import http_client, youtube
from typeoke_core.lyrics import ResolveError, VideoMetadata

FAKE_KEY = "fake-key-for-tests-0123"
VIDEO_ID = "dQw4w9WgXcQ"
ITEM = {
    "snippet": {"title": "Some Song", "channelTitle": "Some Channel"},
    "contentDetails": {"duration": "PT3M30S"},
    "status": {"embeddable": True, "privacyStatus": "public"},
}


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


class FakeOpener:
    """Records the calls and plays one outcome: a response, or an exception to raise."""

    def __init__(self, outcome: FakeResponse | Exception) -> None:
        self.outcome = outcome
        self.calls: list[tuple[urllib.request.Request, float]] = []

    def open(self, request: urllib.request.Request, timeout: float) -> FakeResponse:
        self.calls.append((request, timeout))
        if isinstance(self.outcome, Exception):
            raise self.outcome
        return self.outcome


def _install(monkeypatch: pytest.MonkeyPatch, outcome: FakeResponse | Exception) -> FakeOpener:
    opener = FakeOpener(outcome)
    monkeypatch.setattr(youtube, "OPENER", opener)
    return opener


def _ok(items: object) -> FakeResponse:
    return FakeResponse(200, json.dumps({"items": items}).encode())


def _http_error(code: int) -> urllib.error.HTTPError:
    return urllib.error.HTTPError("https://example.invalid/", code, "x", Message(), None)


def _fetch(deadline: float = 10.0) -> VideoMetadata | None:
    return youtube.fetch_video(VIDEO_ID, FAKE_KEY, deadline)


def test_request_carries_the_key_in_a_header_and_not_in_the_url(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    opener = _install(monkeypatch, _ok([ITEM]))
    _fetch()
    request, timeout = opener.calls[0]
    parts = urllib.parse.urlsplit(request.full_url)
    assert (parts.scheme, parts.netloc, parts.path) == (
        "https",
        "www.googleapis.com",
        "/youtube/v3/videos",
    )
    assert urllib.parse.parse_qs(parts.query) == {
        "part": ["snippet,contentDetails,status"],
        "id": [VIDEO_ID],
    }
    assert "key=" not in request.full_url
    assert FAKE_KEY not in request.full_url
    assert request.get_header("X-goog-api-key") == FAKE_KEY
    assert request.get_method() == "GET"
    assert timeout == 3.0


def test_timeout_never_passes_the_deadline(monkeypatch: pytest.MonkeyPatch) -> None:
    opener = _install(monkeypatch, _ok([ITEM]))
    _fetch(deadline=1.5)
    assert opener.calls[0][1] == 1.5


def test_found_video_gives_metadata(monkeypatch: pytest.MonkeyPatch) -> None:
    _install(monkeypatch, _ok([ITEM]))
    assert _fetch() == VideoMetadata("Some Song", "Some Channel", "PT3M30S", True, "public")


def test_no_item_means_not_found(monkeypatch: pytest.MonkeyPatch) -> None:
    _install(monkeypatch, _ok([]))
    assert _fetch() is None


def _unavailable(call: Any = _fetch) -> ResolveError:
    with pytest.raises(ResolveError) as raised:
        call()
    assert raised.value.code == "UPSTREAM_UNAVAILABLE"
    return raised.value


@pytest.mark.parametrize("code", [301, 302, 400, 403, 404, 429, 500, 503])
def test_error_statuses_are_unavailable(monkeypatch: pytest.MonkeyPatch, code: int) -> None:
    _install(monkeypatch, _http_error(code))
    _unavailable()


@pytest.mark.parametrize(
    "outcome",
    [
        TimeoutError("secret detail " + FAKE_KEY),
        urllib.error.URLError("secret detail " + FAKE_KEY),
        ConnectionResetError("secret detail"),
        ssl.SSLError("secret detail"),
        FakeResponse(204, b""),
        FakeResponse(200, b"not json"),
        FakeResponse(200, b"[]"),
        FakeResponse(200, b'{"items": "x"}'),
        FakeResponse(200, b'{"items": [{}]}'),
        FakeResponse(200, b'{"items": [5]}'),
        FakeResponse(200, b'{"items": [' + b" " * http_client.MAX_BODY_BYTES + b"]}"),
        _ok([{**ITEM, "status": {"embeddable": "yes", "privacyStatus": "public"}}]),
        _ok([{**ITEM, "snippet": {"title": 5, "channelTitle": "c"}}]),
    ],
    ids=lambda outcome: type(outcome).__name__,
)
def test_transport_and_body_failures_are_unavailable(
    monkeypatch: pytest.MonkeyPatch, outcome: FakeResponse | Exception
) -> None:
    _install(monkeypatch, outcome)
    _unavailable()


@pytest.mark.parametrize(
    ("outcome", "reason"),
    [
        (_http_error(429), "throttled"),
        (_http_error(403), "http_4xx"),
        (_http_error(503), "http_5xx"),
        (TimeoutError(), "timeout"),
        (urllib.error.URLError(TimeoutError()), "timeout"),
        (OSError("x"), "transport"),
        (FakeResponse(200, b"[" * 100_000), "bad_response"),
        (FakeResponse(200, b"not json"), "bad_response"),
    ],
    ids=lambda value: type(value).__name__ + str(getattr(value, "code", "")),
)
def test_the_reason_is_from_the_fixed_vocabulary(
    monkeypatch: pytest.MonkeyPatch, outcome: FakeResponse | Exception, reason: str
) -> None:
    _install(monkeypatch, outcome)
    error = _unavailable()
    assert (error.upstream, error.reason) == ("youtube", reason)


def test_error_carries_no_upstream_text_and_no_key(monkeypatch: pytest.MonkeyPatch) -> None:
    _install(monkeypatch, TimeoutError("secret detail " + FAKE_KEY))
    error = _unavailable()
    assert FAKE_KEY not in str(error) + repr(error)
    assert error.__cause__ is None
    assert error.__suppress_context__


def test_nothing_is_logged(
    monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    caplog.set_level(0)
    _install(monkeypatch, _http_error(500))
    _unavailable()
    _install(monkeypatch, _ok([ITEM]))
    _fetch()
    assert caplog.records == []


@pytest.mark.parametrize(
    ("video_id", "deadline"), [("short", 10.0), (VIDEO_ID, 0.0), (VIDEO_ID, -1.0)]
)
def test_no_call_for_a_bad_id_or_an_exhausted_deadline(
    monkeypatch: pytest.MonkeyPatch, video_id: str, deadline: float
) -> None:
    opener = _install(monkeypatch, _ok([ITEM]))
    _unavailable(lambda: youtube.fetch_video(video_id, FAKE_KEY, deadline))
    assert opener.calls == []


def test_the_test_session_blocks_real_sockets() -> None:
    with pytest.raises(RuntimeError, match="not allowed in tests"):
        youtube.OPENER.open("https://www.googleapis.com/", timeout=1)
