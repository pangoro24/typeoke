"""Tests of the shared HTTPS client settings."""

import io
import ssl
import urllib.error
import urllib.request
from email.message import Message

from typeoke_core import http_client


def test_opener_verifies_certificates_and_requires_tls_12() -> None:
    handlers = vars(http_client.build_opener())["handlers"]
    https = [h for h in handlers if isinstance(h, urllib.request.HTTPSHandler)]
    context = https[0]._context  # type: ignore[attr-defined]
    assert context.verify_mode == ssl.CERT_REQUIRED
    assert context.check_hostname
    assert context.minimum_version >= ssl.TLSVersion.TLSv1_2


def test_opener_has_no_redirect_following() -> None:
    handlers = vars(http_client.build_opener())["handlers"]
    assert any(isinstance(h, http_client.NoRedirect) for h in handlers)
    request = urllib.request.Request("https://x/")
    result = http_client.NoRedirect().redirect_request(
        request, io.BytesIO(), 302, "x", Message(), "https://y/"
    )
    assert result is None


def test_body_cap_is_one_mebibyte() -> None:
    assert http_client.MAX_BODY_BYTES == 1_048_576


def test_status_reasons_come_from_a_fixed_vocabulary() -> None:
    assert http_client.status_reason(429) == "throttled"
    assert http_client.status_reason(403) == "http_4xx"
    assert http_client.status_reason(503) == "http_5xx"
    assert http_client.status_reason(204) == "bad_response"
    assert http_client.status_reason(302) == "bad_response"


def test_failure_reasons_never_carry_the_exception_text() -> None:
    assert http_client.failure_reason(TimeoutError("secret")) == "timeout"
    assert http_client.failure_reason(urllib.error.URLError(TimeoutError("secret"))) == "timeout"
    assert http_client.failure_reason(urllib.error.URLError("secret")) == "transport"
    assert http_client.failure_reason(OSError("secret")) == "transport"
    error = urllib.error.HTTPError("https://x.invalid/", 500, "secret", Message(), None)
    assert http_client.failure_reason(error) == "http_5xx"
