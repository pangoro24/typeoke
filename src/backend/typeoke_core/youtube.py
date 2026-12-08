"""YouTube Data API v3 integration: the metadata of one video (4.2).

One flat integration module on the standard library (``urllib.request``) with the settings
of ``http_client`` (certificate verification, TLS 1.2 or newer, no redirects, bounded body).
The API key travels in the ``x-goog-api-key`` header and never in the URL. Any transport
error, timeout, redirect, non-200 answer (429 and 5xx included) or unexpected body raises
``ResolveError("UPSTREAM_UNAVAILABLE")``. Nothing is logged here: the URL, the headers, the
key and the exception text never leave this module (SCR M2).
"""

import http.client
import json
import re
import urllib.parse
import urllib.request

from typeoke_core import http_client
from typeoke_core.lyrics import ResolveError, VideoMetadata

ENDPOINT = "https://www.googleapis.com/youtube/v3/videos"
CALL_TIMEOUT_SECONDS = 3.0
_VIDEO_ID = re.compile(r"[A-Za-z0-9_-]{11}")


def _unavailable(reason: str) -> ResolveError:
    return ResolveError("UPSTREAM_UNAVAILABLE", "youtube", reason)


OPENER = http_client.build_opener()


def _get(request: urllib.request.Request, timeout: float) -> bytes:
    """The body of a 200 answer; anything else raises the upstream-unavailable error."""
    try:
        with OPENER.open(request, timeout=timeout) as response:
            if response.status != 200:
                raise _unavailable(http_client.status_reason(response.status))
            body: bytes = response.read(http_client.MAX_BODY_BYTES + 1)
    except OSError as error:
        raise _unavailable(http_client.failure_reason(error)) from None
    except http.client.HTTPException, ValueError:
        raise _unavailable("transport") from None
    if len(body) > http_client.MAX_BODY_BYTES:
        raise _unavailable("bad_response")
    return body


def fetch_video(video_id: str, api_key: str, deadline_seconds: float) -> VideoMetadata | None:
    """Read title, channel, duration, embeddable and privacy status of a video.

    ``deadline_seconds`` is the time left for this call; the timeout is the smaller of it and
    3 seconds, and no call is made when nothing is left. Returns ``None`` when YouTube has no
    such video.
    """
    if deadline_seconds <= 0 or not _VIDEO_ID.fullmatch(video_id):
        raise _unavailable("no_time")
    query = urllib.parse.urlencode({"part": "snippet,contentDetails,status", "id": video_id})
    request = urllib.request.Request(
        f"{ENDPOINT}?{query}", headers={"x-goog-api-key": api_key}, method="GET"
    )
    body = _get(request, min(CALL_TIMEOUT_SECONDS, deadline_seconds))
    return _metadata(body)


def _metadata(body: bytes) -> VideoMetadata | None:
    try:
        items = json.loads(body)["items"]
        if not isinstance(items, list):
            raise TypeError
        if not items:
            return None
        item = items[0]
        metadata = VideoMetadata(
            title=item["snippet"]["title"],
            channel=item["snippet"]["channelTitle"],
            duration=item["contentDetails"]["duration"],
            embeddable=item["status"]["embeddable"],
            privacy_status=item["status"]["privacyStatus"],
        )
    except ValueError, KeyError, TypeError, IndexError, RecursionError:
        raise _unavailable("bad_response") from None
    texts = (metadata.title, metadata.channel, metadata.duration, metadata.privacy_status)
    if not all(isinstance(text, str) for text in texts) or not isinstance(
        metadata.embeddable, bool
    ):
        raise _unavailable("bad_response")
    return metadata
