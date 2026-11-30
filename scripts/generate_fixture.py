"""Generate or check the line ends and word times of fixture songs.

A fixture is a JSON file validated by ``testdata/fixture.schema.json``. The author writes
``title``, ``language``, ``duration_s``, ``video_id`` and, per line, ``start_ms`` and ``text``.
``--write`` calls ``typeoke_core.timeline.build_timeline`` (the rule of docs/scoring.md section 6)
and writes ``end_ms`` and ``words`` back; ``--check`` renders the same file and fails on any
difference, in content or in formatting. Run it with the Python project of the backend::

    uv run --project src/backend python scripts/generate_fixture.py --write FILE...

The schema check uses ``jsonschema``, a dev dependency of that project that ``uv run`` installs
by default. Exit codes: 0 clean, 1 a ``--check`` difference, 2 invalid input or refused file.

Project rules for fixtures (owner decisions, 2026-11-30):

* Times are integers: a number written with a fraction or an exponent (``1000.0``) is refused.
* Every line end and word time must fit in ``duration_s`` (A22).
* A placeholder video id is empty, null or one character repeated 11 times. It is refused
  unless ``--allow-missing-video`` is given; then ``video_id`` is omitted from the output and
  the file is only a draft (a finished fixture, ``#/$defs/fullSong``, requires the id).
* ``--check`` compares bytes: CRLF line ends or a missing final newline are differences.
"""

from __future__ import annotations

import argparse
import functools
import itertools
import json
import re
import sys
from pathlib import Path
from typing import Any

# The backend is not an installed package: the path is resolved from this file, not the cwd.
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src" / "backend"))

try:
    import jsonschema  # type: ignore[import-untyped]

    from typeoke_core.timeline import SourceLine, build_timeline
except ImportError as error:  # pragma: no cover - depends on the interpreter used
    print(
        f"error: {error}. Run this script with the backend environment: "
        "uv run --project src/backend python scripts/generate_fixture.py ...",
        file=sys.stderr,
    )
    raise SystemExit(2) from error

SCHEMA_PATH = Path(__file__).resolve().parents[1] / "testdata" / "fixture.schema.json"
_PLACEHOLDER = re.compile(r"^(.)\1{10}$")


class FixtureError(ValueError):
    """A fixture is unreadable, invalid or refused."""


def is_placeholder_video_id(value: object) -> bool:
    """True for a missing id, an empty string or 11 times the same character."""
    return (
        value is None or value == "" or (isinstance(value, str) and bool(_PLACEHOLDER.match(value)))
    )


def _reject_float(literal: str) -> float:
    raise FixtureError(f"cannot read: numbers must be integers, found {literal}")


@functools.cache
def _validator() -> Any:
    schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
    return jsonschema.Draft202012Validator(schema)


def validate(data: Any, allow_missing_video: bool) -> None:
    """Validate the authoring form of a fixture; raise FixtureError with the reason."""
    if not isinstance(data, dict):
        raise FixtureError("the file must contain a JSON object")
    to_validate = data
    if is_placeholder_video_id(data.get("video_id")):
        if not allow_missing_video:
            raise FixtureError("video_id is missing or a placeholder (use --allow-missing-video)")
        to_validate = {**data, "video_id": "AAAAAAAAAAA"}
    errors = sorted(
        _validator().iter_errors(to_validate),
        key=lambda error: list(error.absolute_path),
    )
    if errors:
        first = errors[0]
        where = "/".join(str(part) for part in first.absolute_path) or "<root>"
        raise FixtureError(f"schema: {where}: {first.message}")


def render(data: dict[str, Any]) -> str:
    """Return the finished fixture text for an authored fixture (stable formatting)."""
    starts = [line["start_ms"] for line in data["lines"]]
    if any(later <= earlier for earlier, later in itertools.pairwise(starts)):
        raise FixtureError("line start times must be strictly increasing")
    try:
        timeline = build_timeline(
            [SourceLine(line["start_ms"], line["text"]) for line in data["lines"]]
        )
    except ValueError as error:
        raise FixtureError(f"timeline: {error}") from error
    limit = data["duration_s"] * 1000
    lines: list[dict[str, Any]] = []
    for built in timeline.lines:
        times = [w.expected_ms for w in built.words if w.expected_ms is not None]
        if max([built.end_ms, *times]) > limit:
            raise FixtureError(f"line at {built.start_ms} ms ends or has a word after the duration")
        lines.append(
            {
                "start_ms": built.start_ms,
                "end_ms": built.end_ms,
                "text": built.text,
                "words": [{"text": w.text, "expected_ms": w.expected_ms} for w in built.words],
            }
        )
    output: dict[str, Any] = {
        "title": data["title"],
        "language": data["language"],
        "duration_s": data["duration_s"],
    }
    if not is_placeholder_video_id(data.get("video_id")):
        output["video_id"] = data["video_id"]
    output["lines"] = lines
    return json.dumps(output, indent=2, ensure_ascii=False) + "\n"


def process(path: Path, write: bool, allow_missing_video: bool) -> bool:
    """Write or check one file; return True when it is clean. Raise FixtureError if invalid."""
    try:
        with path.open(encoding="utf-8", newline="") as handle:
            text = handle.read()
        data = json.loads(text, parse_float=_reject_float)
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
        raise FixtureError(f"cannot read: {error}") from error
    validate(data, allow_missing_video)
    rendered = render(data)
    if write:
        with path.open("w", encoding="utf-8", newline="\n") as handle:
            handle.write(rendered)
        return True
    return rendered == text


def build_parser() -> argparse.ArgumentParser:
    """Build the command line parser."""
    parser = argparse.ArgumentParser(description="Generate or check fixture songs.")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--write", action="store_true", help="write line ends and word times")
    mode.add_argument("--check", action="store_true", help="fail on any difference")
    parser.add_argument(
        "--allow-missing-video",
        action="store_true",
        help="accept a missing or placeholder video_id (11.10)",
    )
    parser.add_argument("files", nargs="+", type=Path)
    return parser


def main(argv: list[str] | None = None) -> int:
    """Run the script; return the process exit code."""
    args = build_parser().parse_args(argv)
    code = 0
    for path in args.files:
        try:
            clean = process(path, args.write, args.allow_missing_video)
        except FixtureError as error:
            print(f"error: {path}: {error}", file=sys.stderr)
            code = 2
            continue
        if not clean:
            print(f"differs from the generated fixture: {path}", file=sys.stderr)
            code = max(code, 1)
    return code


if __name__ == "__main__":
    sys.exit(main())
