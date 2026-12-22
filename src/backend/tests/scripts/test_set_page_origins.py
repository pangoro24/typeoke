"""Tests for scripts/set_page_origins.py (003 5.4, 5.5) on a copy of the real page."""

from pathlib import Path

import pytest

from tests.scripts.loader import SCRIPTS_DIR, load_script

origins = load_script("set_page_origins")

PAGE = (SCRIPTS_DIR.parent / "src/frontend/web/index.html").read_text(encoding="utf-8")
API = "https://abcde12345.execute-api.us-east-2.amazonaws.com"
COGNITO = "https://cognito-idp.us-east-2.amazonaws.com"


def run(build: Path, api: str = API, cognito: str = COGNITO, page: str = PAGE) -> tuple[int, str]:
    index = build / "index.html"
    index.write_bytes(page.encode())
    code = origins.main([str(build), "--api-origin", api, "--cognito-origin", cognito])
    return code, index.read_bytes().decode()


def test_the_two_origins_are_added_to_connect_src_only(tmp_path: Path) -> None:
    code, written = run(tmp_path)
    before = "connect-src 'self' https://www.youtube.com"
    assert code == 0
    assert written == PAGE.replace(before, f"{before} {API} {COGNITO}")


@pytest.mark.parametrize(
    ("api", "cognito"),
    [
        ("", COGNITO),
        (f"{API}/", COGNITO),
        (API.replace("https", "http"), COGNITO),
        (API.replace("us-east-2", "us-east-1"), COGNITO),
        ("https://*.execute-api.us-east-2.amazonaws.com", COGNITO),
        (f"{API} https://evil.example", COGNITO),
        (API, ""),
        (API, COGNITO.replace("us-east-2", "us-west-2")),
    ],
)
def test_a_wrong_origin_fails_and_leaves_the_page(tmp_path: Path, api: str, cognito: str) -> None:
    assert run(tmp_path, api, cognito) == (1, PAGE)


@pytest.mark.parametrize(
    "page",
    [
        "<html></html>",
        PAGE.replace("https://www.youtube.com; img-src", "https://evil.example; img-src"),
        PAGE.replace("</head>", '<meta http-equiv="content-security-policy" content="">\n</head>'),
        PAGE.replace("default-src 'none'", "connect-src *; default-src 'none'"),
    ],
)
def test_an_unexpected_page_policy_fails(tmp_path: Path, page: str) -> None:
    assert run(tmp_path, page=page) == (1, page)
