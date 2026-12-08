"""Shared HTTPS client settings of the integration modules (standard library only).

``build_opener`` gives an opener with certificate verification on, TLS 1.2 or newer and no
redirects (a redirect answer is raised as an error, never followed). Callers read at most
``MAX_BODY_BYTES`` of an answer. The module holds no state and logs nothing.
"""

import ssl
import urllib.error
import urllib.request
from email.message import Message
from typing import IO

MAX_BODY_BYTES = 1_048_576


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """Refuses every redirect: the 3xx answer surfaces as an ``HTTPError``."""

    def redirect_request(
        self,
        req: urllib.request.Request,
        fp: IO[bytes],
        code: int,
        msg: str,
        headers: Message,
        newurl: str,
    ) -> urllib.request.Request | None:
        return None


def build_opener() -> urllib.request.OpenerDirector:
    """An opener that verifies certificates, requires TLS 1.2 and follows no redirect."""
    context = ssl.create_default_context()
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    return urllib.request.build_opener(urllib.request.HTTPSHandler(context=context), NoRedirect)


def status_reason(status: int) -> str:
    """The fixed-vocabulary reason of an unusable HTTP status (never any upstream text)."""
    if status == 429:
        return "throttled"
    if 400 <= status < 500:
        return "http_4xx"
    if status >= 500:
        return "http_5xx"
    return "bad_response"


def failure_reason(error: BaseException) -> str:
    """The fixed-vocabulary reason of a failed call; an ``HTTPError`` is closed here.

    One of ``timeout``, ``throttled``, ``http_4xx``, ``http_5xx``, ``bad_response`` or
    ``transport``. The exception text is never part of the result.
    """
    if isinstance(error, urllib.error.HTTPError):
        error.close()
        return status_reason(error.code)
    cause = error.reason if isinstance(error, urllib.error.URLError) else error
    return "timeout" if isinstance(cause, TimeoutError) else "transport"
