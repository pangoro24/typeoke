"""Write the deployed API and Cognito origins into the security policy of the built page.

Usage, after ``flutter build web --release`` and ``check_release_output.py --strip``::

    python scripts/set_page_origins.py src/frontend/build/web \
        --api-origin https://<api id>.execute-api.us-east-2.amazonaws.com \
        --cognito-origin https://cognito-idp.us-east-2.amazonaws.com

The API origin is the ``ApiEndpoint`` stack output; the Cognito origin is built from the
``Region`` output. Both are added to ``connect-src`` of the ``<meta>`` policy of
``index.html``. Nothing is written when an origin or the page's policy is not the expected
one (a page already written is not expected either).
Exit codes: 0 written, 1 refused, 2 wrong command line.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

API_ORIGIN = re.compile(r"https://[a-z0-9]{10}\.execute-api\.us-east-2\.amazonaws\.com")
COGNITO_ORIGIN = "https://cognito-idp.us-east-2.amazonaws.com"
# The connect-src of src/frontend/web/index.html.
SOURCE_DIRECTIVE = "connect-src 'self' https://www.youtube.com"
POLICY_TAG = re.compile(r'<meta http-equiv="Content-Security-Policy" content="([^"<>]*)">')


class PageError(RuntimeError):
    """The page or an origin is not the expected one; no message carries a given value."""


def with_origins(page: str, api_origin: str, cognito_origin: str) -> str:
    """Return ``page`` with the two origins added to the ``connect-src`` of its policy."""
    if API_ORIGIN.fullmatch(api_origin) is None:
        raise PageError("the API origin is not an execute-api origin of us-east-2")
    if cognito_origin != COGNITO_ORIGIN:
        raise PageError("the Cognito origin is not the one of us-east-2")
    tags = list(POLICY_TAG.finditer(page))
    if len(tags) != 1 or page.lower().count("content-security-policy") != 1:
        raise PageError("the page must have exactly one security policy tag")
    directives = tags[0].group(1).split("; ")
    connect = [d for d in directives if d.strip().lower().startswith("connect-src")]
    if connect != [SOURCE_DIRECTIVE]:
        raise PageError("the connect-src of the page is not the one of the source page")
    written = f"{SOURCE_DIRECTIVE} {api_origin} {cognito_origin}"
    policy = "; ".join(written if d == SOURCE_DIRECTIVE else d for d in directives)
    start, end = tags[0].span(1)
    return page[:start] + policy + page[end:]


def build_parser() -> argparse.ArgumentParser:
    """Build the command line parser."""
    parser = argparse.ArgumentParser(
        description="Add the deployed origins to the security policy of the built web page."
    )
    parser.add_argument("build", type=Path, help="path to build/web")
    parser.add_argument("--api-origin", required=True, help="ApiEndpoint stack output")
    parser.add_argument("--cognito-origin", required=True, help=COGNITO_ORIGIN)
    return parser


def main(argv: list[str] | None = None) -> int:
    """Rewrite ``index.html`` of the build; return the process exit code."""
    args = build_parser().parse_args(argv)
    index: Path = args.build / "index.html"
    try:
        page = index.read_bytes().decode("utf-8")
        index.write_bytes(with_origins(page, args.api_origin, args.cognito_origin).encode("utf-8"))
    except (PageError, OSError, UnicodeDecodeError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    print(f"Page origins written: {index}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
