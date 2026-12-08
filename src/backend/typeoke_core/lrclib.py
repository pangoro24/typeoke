"""LRCLIB integration: the synced lyrics record of one track (4.7).

One flat integration module on the standard library (``urllib.request``) with the settings
of ``http_client`` (certificate verification, TLS 1.2 or newer, no redirects, bounded body).
A 404 is "no record". A 429 is retried once, only when ``Retry-After`` is at most 2 seconds
and the wait fits in the request deadline; any other failure (401 included) raises
``ResolveError("UPSTREAM_UNAVAILABLE")``. The key travels in the ``Lrclib-Api-Key`` header.
Nothing is logged here: the URL, the headers, the key and the exception text never leave
this module.
"""

import http.client
import json
import time
import urllib.error
import urllib.parse
import urllib.request

from typeoke_core import http_client
from typeoke_core.lyrics import LrclibRecord, ResolveError

ENDPOINT = "https://lrclib.net/api/get"
CALL_TIMEOUT_SECONDS = 5.0
MAX_RETRY_AFTER_SECONDS = 2
API_KEY_HEADER = "Lrclib-Api-Key"


def _unavailable(reason: str) -> ResolveError:
    return ResolveError("UPSTREAM_UNAVAILABLE", "lrclib", reason)


OPENER = http_client.build_opener()
MONOTONIC = time.monotonic
SLEEP = time.sleep


def _attempt(request: urllib.request.Request, timeout: float) -> tuple[int, str | None, bytes]:
    """Status, ``Retry-After`` header and body of one call; transport errors are unavailable."""
    try:
        try:
            with OPENER.open(request, timeout=timeout) as response:
                body: bytes = response.read(http_client.MAX_BODY_BYTES + 1)
                return response.status, None, body
        except urllib.error.HTTPError as error:
            with error:
                return error.code, error.headers.get("Retry-After"), b""
    except OSError as error:
        raise _unavailable(http_client.failure_reason(error)) from None
    except http.client.HTTPException, ValueError:
        raise _unavailable("transport") from None


def _retry_wait(retry_after: str | None, remaining: float) -> int:
    """Seconds to wait before the one retry, or the unavailable error."""
    if retry_after is None or not retry_after.isascii() or not retry_after.isdigit():
        raise _unavailable("throttled")
    wait = int(retry_after)
    if wait > MAX_RETRY_AFTER_SECONDS or wait >= remaining:
        raise _unavailable("throttled")
    return wait


def fetch_record(
    artist: str,
    track: str,
    duration_seconds: int,
    user_agent: str,
    api_key: str | None,
    deadline_seconds: float,
) -> LrclibRecord | None:
    """Ask LRCLIB for a track by artist, track name and duration.

    ``deadline_seconds`` is the time left for this call, retry included; each try uses the
    smaller of it and 5 seconds, and nothing sleeps past it. Returns ``None`` for no record.
    """
    started = MONOTONIC()
    query = urllib.parse.urlencode(
        {"artist_name": artist, "track_name": track, "duration": duration_seconds}
    )
    headers = {"User-Agent": user_agent}
    if api_key:
        headers[API_KEY_HEADER] = api_key
    request = urllib.request.Request(f"{ENDPOINT}?{query}", headers=headers, method="GET")
    status, retry_after, body = _call(request, started, deadline_seconds)
    if status == 429:
        remaining = deadline_seconds - (MONOTONIC() - started)
        SLEEP(_retry_wait(retry_after, remaining))
        status, _, body = _call(request, started, deadline_seconds)
    return _record(status, body)


def _call(
    request: urllib.request.Request, started: float, deadline_seconds: float
) -> tuple[int, str | None, bytes]:
    remaining = deadline_seconds - (MONOTONIC() - started)
    if remaining <= 0:
        raise _unavailable("no_time")
    return _attempt(request, min(CALL_TIMEOUT_SECONDS, remaining))


def _record(status: int, body: bytes) -> LrclibRecord | None:
    if status == 404:
        return None
    if status != 200:
        raise _unavailable(http_client.status_reason(status))
    if len(body) > http_client.MAX_BODY_BYTES:
        raise _unavailable("bad_response")
    try:
        data = json.loads(body)
        instrumental, synced = data["instrumental"], data.get("syncedLyrics")
    except ValueError, KeyError, TypeError, AttributeError, RecursionError:
        raise _unavailable("bad_response") from None
    if not isinstance(instrumental, bool) or not (synced is None or isinstance(synced, str)):
        raise _unavailable("bad_response")
    return LrclibRecord(instrumental=instrumental, synced_lyrics=synced)
