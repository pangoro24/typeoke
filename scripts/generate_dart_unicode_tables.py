"""Generate ``src/frontend/lib/scoring/unicode_tables.dart`` from the Python Unicode database.

The Dart scoring engine normalizes text without a dependency (owner decision D3), so it needs
the Unicode properties the rule book uses (section 3.2 of ``docs/scoring.md``): canonical
decomposition (NFD), canonical combining classes, the general categories that decide which
characters are removed, and the simple lowercase mapping. The properties are those of Unicode
16.0.0, which the Python interpreter of the backend (3.14) ships; any other version is refused.

Regenerate with (from the repository root, in the backend environment)::

    uv --directory src/backend run python ../../scripts/generate_dart_unicode_tables.py

``--check`` compares the file on disk with a fresh generation and exits 1 when they differ.

Table formats (all hexadecimal, tokens separated by one space):

* ranges: ``start-end`` inclusive, or ``start`` for a single code point;
* combining classes: ``start-end:class`` with the class in decimal;
* decompositions: ``code=part,part,...`` the full canonical decomposition, Hangul excluded
  (it is algorithmic);
* lowercase: ``code=lower`` for code points that are stable under NFD and change.
"""

from __future__ import annotations

import argparse
import sys
import unicodedata
from collections.abc import Callable, Iterable
from pathlib import Path

UNICODE_VERSION = "16.0.0"
DEFAULT_OUTPUT = (
    Path(__file__).resolve().parents[1] / "src/frontend/lib/scoring/unicode_tables.dart"
)
MAX_CODE_POINT = 0x10FFFF
_HANGUL_FIRST = 0xAC00
_HANGUL_LAST = 0xD7A3
_CHUNK_WIDTH = 66


class UnicodeVersionError(RuntimeError):
    """The interpreter does not ship the pinned Unicode version."""


def _is_ignorable(category: str) -> bool:
    """Step 4 of section 3.2: P*, S*, Z*, Cc and Cf are removed."""
    return category[0] in "PSZ" or category in ("Cc", "Cf")


def _ranges(codes: Iterable[int]) -> list[tuple[int, int]]:
    """Merge ascending code points into inclusive ranges."""
    merged: list[tuple[int, int]] = []
    for code in codes:
        if merged and merged[-1][1] + 1 == code:
            merged[-1] = (merged[-1][0], code)
        else:
            merged.append((code, code))
    return merged


def _category_ranges(keep: Callable[[str], bool]) -> list[tuple[int, int]]:
    return _ranges(
        code for code in range(MAX_CODE_POINT + 1) if keep(unicodedata.category(chr(code)))
    )


def _class_ranges() -> list[tuple[int, int, int]]:
    merged: list[tuple[int, int, int]] = []
    for code in range(MAX_CODE_POINT + 1):
        combining = unicodedata.combining(chr(code))
        if combining == 0:
            continue
        if merged and merged[-1][1] + 1 == code and merged[-1][2] == combining:
            merged[-1] = (merged[-1][0], code, combining)
        else:
            merged.append((code, code, combining))
    return merged


def _decompositions() -> list[tuple[int, list[int]]]:
    found: list[tuple[int, list[int]]] = []
    for code in range(MAX_CODE_POINT + 1):
        if _HANGUL_FIRST <= code <= _HANGUL_LAST:
            continue
        char = chr(code)
        decomposed = unicodedata.normalize("NFD", char)
        if decomposed != char:
            found.append((code, [ord(part) for part in decomposed]))
    return found


def _lowercase() -> list[tuple[int, int]]:
    found: list[tuple[int, int]] = []
    for code in range(MAX_CODE_POINT + 1):
        char = chr(code)
        if unicodedata.normalize("NFD", char) != char:
            continue
        lowered = char.lower()
        if lowered != char:
            if len(lowered) != 1:
                raise RuntimeError(f"U+{code:04X} lowercases to {len(lowered)} code points")
            found.append((code, ord(lowered)))
    return found


def _range_token(first: int, last: int) -> str:
    return f"{first:x}" if first == last else f"{first:x}-{last:x}"


def build_tables() -> dict[str, list[str]]:
    """Return the tokens of every table, keyed by its Dart constant name."""
    if unicodedata.unidata_version != UNICODE_VERSION:
        raise UnicodeVersionError(
            f"Unicode {unicodedata.unidata_version} found, {UNICODE_VERSION} required"
        )
    return {
        "ignorableRanges": [_range_token(a, b) for a, b in _category_ranges(_is_ignorable)],
        "markRanges": [_range_token(a, b) for a, b in _category_ranges(lambda c: c == "Mn")],
        "combiningClassRanges": [f"{_range_token(a, b)}:{cls}" for a, b, cls in _class_ranges()],
        "decompositions": [
            f"{code:x}={','.join(f'{part:x}' for part in parts)}"
            for code, parts in _decompositions()
        ],
        "lowercase": [f"{code:x}={lower:x}" for code, lower in _lowercase()],
    }


def _chunks(tokens: list[str]) -> list[str]:
    """Pack tokens into lines no wider than the chunk width; every line ends with a space."""
    lines: list[str] = []
    current = ""
    for token in tokens:
        if current and len(current) + len(token) + 1 > _CHUNK_WIDTH:
            lines.append(current)
            current = ""
        current += f"{token} "
    if current:
        lines.append(current)
    return lines


_HEADER = f"""\
// GENERATED FILE - DO NOT EDIT.
//
// Unicode {UNICODE_VERSION} properties used by the scoring text normalization
// (section 3.2 of docs/scoring.md). Regenerate from the repository root with:
//
//   uv --directory src/backend run python ../../scripts/generate_dart_unicode_tables.py
//
// Formats: ranges are "start-end" or "start" in hexadecimal; combining classes are
// "start-end:class" with the class in decimal; decompositions are "code=part,part,..."
// (full canonical decomposition, Hangul excluded); lowercase is "code=lower". Tokens are
// separated by one space.
library;

/// Unicode version of every table of this file.
const String unicodeVersion = '{UNICODE_VERSION}';
"""


def render(tables: dict[str, list[str]]) -> str:
    """Dart source text of the tables."""
    parts = [_HEADER]
    for name, tokens in tables.items():
        body = "\n".join(f"    '{line}'" for line in _chunks(tokens))
        parts.append(f"\nconst String {name} =\n{body};\n")
    return "".join(parts)


def main(argv: list[str] | None = None) -> int:
    """Write the Dart file, or with ``--check`` verify that it is up to date."""
    parser = argparse.ArgumentParser(description="Generate the Dart Unicode tables.")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--check", action="store_true", help="fail when the file is outdated")
    args = parser.parse_args(argv)
    try:
        text = render(build_tables())
    except UnicodeVersionError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2
    data = text.encode("utf-8")
    if args.check:
        if not args.output.is_file() or args.output.read_bytes() != data:
            print(f"{args.output} is outdated; regenerate it", file=sys.stderr)
            return 1
        return 0
    args.output.write_bytes(data)
    return 0


if __name__ == "__main__":
    sys.exit(main())
