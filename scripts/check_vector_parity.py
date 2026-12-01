"""Check that the Python and Dart scoring suites ran the same golden vectors.

Each runner writes a report ``{"runner": "python"|"dart", "vectors": [{"name", "passed"}]}``.
The check fails when a report is missing or malformed, has duplicate names or an
unexpected runner, when the vectors directory is missing or has no ``*.json`` file, when the
names of a report are not exactly the stems of those files, when the two sets of names
differ, or when any vector failed.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any


class ReportError(ValueError):
    """A report is missing, unreadable or malformed."""


def load_report(path: Path, expected_runner: str) -> dict[str, bool]:
    """Return ``{vector name: passed}`` for one report; raise ReportError when invalid."""
    try:
        data: Any = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ReportError(f"cannot read {path}: {error}") from error
    if not isinstance(data, dict) or not isinstance(data.get("vectors"), list):
        raise ReportError(f"{path}: expected an object with a 'vectors' list")
    if data.get("runner") != expected_runner:
        raise ReportError(f"{path}: runner is {data.get('runner')!r}, expected {expected_runner!r}")
    results: dict[str, bool] = {}
    for entry in data["vectors"]:
        if (
            not isinstance(entry, dict)
            or not isinstance(entry.get("name"), str)
            or not isinstance(entry.get("passed"), bool)
        ):
            raise ReportError(f"{path}: invalid vector entry {entry!r}")
        if entry["name"] in results:
            raise ReportError(f"{path}: duplicate vector name {entry['name']!r}")
        results[entry["name"]] = entry["passed"]
    return results


def vector_names(vectors_dir: Path) -> set[str]:
    """Return the stems of the ``*.json`` files; raise ReportError for a bad directory."""
    if not vectors_dir.is_dir():
        raise ReportError(f"{vectors_dir} is not a directory")
    names = {path.stem for path in vectors_dir.glob("*.json")}
    if not names:
        raise ReportError(f"{vectors_dir} has no vector files")
    return names


def compare(python: dict[str, bool], dart: dict[str, bool], names: set[str]) -> list[str]:
    """Return the failure messages for two loaded reports and the vector file names."""
    failures: list[str] = []
    for runner, results in (("python", python), ("dart", dart)):
        missing = sorted(names - results.keys())
        unknown = sorted(results.keys() - names)
        if missing:
            failures.append(f"{runner} did not run the vectors: {', '.join(missing)}")
        if unknown:
            failures.append(f"{runner} reported names without a file: {', '.join(unknown)}")
        failed = sorted(name for name, passed in results.items() if not passed)
        if failed:
            failures.append(f"{runner} failed vectors: {', '.join(failed)}")
    only_python = sorted(python.keys() - dart.keys())
    only_dart = sorted(dart.keys() - python.keys())
    if only_python:
        failures.append(f"only the python run executed: {', '.join(only_python)}")
    if only_dart:
        failures.append(f"only the dart run executed: {', '.join(only_dart)}")
    return failures


def build_parser() -> argparse.ArgumentParser:
    """Build the command line parser."""
    parser = argparse.ArgumentParser(description="Check parity of the two vector reports.")
    parser.add_argument("python_report", type=Path)
    parser.add_argument("dart_report", type=Path)
    parser.add_argument("vectors_dir", type=Path)
    return parser


def main(argv: list[str] | None = None) -> int:
    """Run the check; return the process exit code."""
    args = build_parser().parse_args(argv)
    try:
        python = load_report(args.python_report, "python")
        dart = load_report(args.dart_report, "dart")
        names = vector_names(args.vectors_dir)
    except (ReportError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    failures = compare(python, dart, names)
    if failures:
        print("Vector parity check failed:", file=sys.stderr)
        for failure in failures:
            print(f"  {failure}", file=sys.stderr)
        return 1
    print(f"Vector parity check passed: {len(names)} vectors, same names, all passed in both")
    return 0


if __name__ == "__main__":
    sys.exit(main())
