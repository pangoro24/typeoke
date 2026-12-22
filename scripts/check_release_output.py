"""Check (and with ``--strip`` clean) the output of ``flutter build web --release``.

A release must not ship the practice songs, the simulated server, development-only
texts, source maps or references to
them, account identifiers or e-mail addresses (requirements 12.3,
15.6 and 16.7, TM F10).

``flutter build web`` copies every asset of ``pubspec.yaml`` and the loader's
source map: Flutter 3.50.1 has no option to leave either out (``--flavor`` is not
accepted by ``build web``). ``--strip`` therefore removes the fixture assets, their
entries in the two asset manifests, every ``*.map`` file and the comment lines of the
scripts that point to one, then checks the result.
It refuses to touch a development build, which needs the fixtures.

Findings are printed as ``path: reason``; the matched value is never printed.
Exit codes: 0 passed, 1 findings, 2 the output cannot be checked.
"""

from __future__ import annotations

import argparse
import base64
import json
import re
import shutil
import struct
import sys
from pathlib import Path

FRONTEND_DIR = Path(__file__).resolve().parents[1] / "src" / "frontend"
FIXTURES_DIR = FRONTEND_DIR / "assets" / "fixtures"
L10N_DIR = FRONTEND_DIR / "lib" / "l10n"

FIXTURE_PREFIX = "assets/fixtures/"
MAIN_JS = "main.dart.js"
MANIFEST = "assets/AssetManifest.bin"
MANIFEST_JSON = "assets/AssetManifest.bin.json"
# License texts of the dependencies, which name their authors' addresses.
NOTICES = "assets/NOTICES"
# Engine, font, shader and manifest binaries hold runs of digits and "@" by chance,
# so numbers and addresses are not searched in them.
BINARY_SUFFIXES = (".wasm", ".ttf", ".otf", ".frag", ".bin")

SIMULATED_MARKERS = (
    "typeoke-simulated-server-7f3a9c",
    "simulated.player@example.com",
    "sim-access-",
)
# Texts of the localization files that only a development build shows. The
# scenario names are added to these by their key prefix.
DEVELOPMENT_KEYS = (
    "simulatedHint",
    "simulatedServer",
    "simulatedTitlePrefix",
    "developmentBuild",
    "practiceSongs",
    "exportRecording",
    "exportDone",
)
SCENARIO_PREFIX = "scenario"

EMAIL = re.compile(rb"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")
TWELVE_DIGITS = re.compile(rb"(?<![0-9A-Za-z_.])[0-9]{12}(?![0-9A-Za-z_])")
# A comment that names a map file, or a map written inside the file.
SOURCE_MAP_REFERENCE = re.compile(rb"//[#@] ?sourceMappingURL=|sourceMappingURL=data:")
# A whole comment line that names a map file (an inline map is left and reported).
SOURCE_MAP_LINE = re.compile(
    rb"^//[#@] ?sourceMappingURL=(?!data:)\S*[ \t]*(?:\r?\n|\Z)", re.MULTILINE
)

# A finding is (path relative to the build, reason).
Finding = tuple[str, str]
# A needle is (bytes to look for, reason).
Needle = tuple[bytes, str]


class CheckError(RuntimeError):
    """The build output or the inputs of the check cannot be read."""


def js_escaped(text: str) -> str:
    """Return ``text`` as dart2js writes it inside a string literal."""
    out: list[str] = []
    for char in text:
        code = ord(char)
        if char in '\\"':
            out.append("\\" + char)
        elif char == "\n":
            out.append("\\n")
        elif code < 128:
            out.append(char)
        elif code < 256:
            out.append(f"\\x{code:02x}")
        else:
            out.append(f"\\u{code:04x}")
    return "".join(out)


def load_needles(fixtures: Path, l10n: Path) -> list[Needle]:
    """Return everything that must not appear in any file of a release."""
    needles: list[Needle] = [(m.encode(), "simulated server marker") for m in SIMULATED_MARKERS]
    needles.append((FIXTURE_PREFIX.encode(), "fixture folder name"))
    songs = sorted(fixtures.glob("*.json"))
    if not songs:
        raise CheckError(f"no fixture songs in {fixtures}")
    for song in songs:
        needles.append((song.stem.encode(), "fixture file name"))
        video_id = _read_json(song).get("video_id")
        if isinstance(video_id, str) and video_id:
            needles.append((video_id.encode(), "fixture video id"))
    for arb in ("app_en.arb", "app_es.arb"):
        texts = _read_json(l10n / arb)
        missing = [key for key in DEVELOPMENT_KEYS if key not in texts]
        if missing:
            raise CheckError(f"{arb} has no {', '.join(missing)}")
        for key, text in texts.items():
            if key in DEVELOPMENT_KEYS or key.startswith(SCENARIO_PREFIX):
                reason = f"development-only text {key}"
                needles += [(form.encode(), reason) for form in {str(text), js_escaped(str(text))}]
    return needles


def _read_json(path: Path) -> dict[str, object]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise CheckError(f"cannot read {path}: {error}") from error
    if not isinstance(value, dict):
        raise CheckError(f"{path} is not a JSON object")
    return value


# --- Asset manifest (Flutter's StandardMessageCodec) ---

_NULL, _TRUE, _FALSE, _INT32, _INT64, _FLOAT64, _STRING, _LIST, _MAP = 0, 1, 2, 3, 4, 6, 7, 12, 13


class _Reader:
    def __init__(self, data: bytes) -> None:
        self.data = data
        self.at = 0

    def take(self, count: int) -> bytes:
        chunk = self.data[self.at : self.at + count]
        if len(chunk) != count:
            raise CheckError("truncated asset manifest")
        self.at += count
        return chunk

    def size(self) -> int:
        first = self.take(1)[0]
        if first < 254:
            return first
        return int.from_bytes(self.take(2 if first == 254 else 4), "little")

    def value(self) -> object:
        kind = self.take(1)[0]
        if kind in (_NULL, _TRUE, _FALSE):
            return {_NULL: None, _TRUE: True, _FALSE: False}[kind]
        if kind in (_INT32, _INT64):
            return int.from_bytes(self.take(4 if kind == _INT32 else 8), "little", signed=True)
        if kind == _FLOAT64:
            self.take(-self.at % 8)
            return struct.unpack("<d", self.take(8))[0]
        if kind == _STRING:
            return self.take(self.size()).decode("utf-8")
        if kind == _LIST:
            return [self.value() for _ in range(self.size())]
        if kind == _MAP:
            return {str(self.value()): self.value() for _ in range(self.size())}
        raise CheckError(f"unsupported type {kind} in the asset manifest")


def _write_size(out: bytearray, size: int) -> None:
    if size < 254:
        out.append(size)
    elif size <= 0xFFFF:
        out.append(254)
        out += size.to_bytes(2, "little")
    else:
        out.append(255)
        out += size.to_bytes(4, "little")


def _write_value(out: bytearray, value: object) -> None:
    if value is None or isinstance(value, bool):
        out.append(_NULL if value is None else _TRUE if value else _FALSE)
    elif isinstance(value, int):
        small = -(2**31) <= value < 2**31
        out.append(_INT32 if small else _INT64)
        out += value.to_bytes(4 if small else 8, "little", signed=True)
    elif isinstance(value, float):
        out.append(_FLOAT64)
        out += b"\0" * (-len(out) % 8)
        out += struct.pack("<d", value)
    elif isinstance(value, str):
        data = value.encode("utf-8")
        out.append(_STRING)
        _write_size(out, len(data))
        out += data
    elif isinstance(value, list):
        out.append(_LIST)
        _write_size(out, len(value))
        for item in value:
            _write_value(out, item)
    elif isinstance(value, dict):
        out.append(_MAP)
        _write_size(out, len(value))
        for key, item in value.items():
            _write_value(out, key)
            _write_value(out, item)


def _manifest_without_fixtures(data: bytes) -> bytes:
    reader = _Reader(data)
    try:
        manifest = reader.value()
    except (CheckError, UnicodeDecodeError) as error:
        raise CheckError(f"cannot read {MANIFEST}: {error}") from error
    if not isinstance(manifest, dict) or reader.at != len(data):
        raise CheckError(f"unexpected layout of {MANIFEST}")
    kept = {k: v for k, v in manifest.items() if not k.startswith(FIXTURE_PREFIX)}
    out = bytearray()
    _write_value(out, kept)
    return bytes(out)


def strip(build: Path) -> None:
    """Remove the fixtures, their manifest entries, the source maps and their references."""
    # Read the manifest first: nothing is removed when it cannot be rewritten.
    manifest = _manifest_without_fixtures((build / MANIFEST).read_bytes())
    fixtures = build / "assets" / FIXTURE_PREFIX
    if fixtures.is_dir():
        shutil.rmtree(fixtures)
    for source_map in build.rglob("*.map"):
        source_map.unlink()
    for script in build.rglob("*.js"):
        data = script.read_bytes()
        cleaned = SOURCE_MAP_LINE.sub(b"", data)
        if cleaned != data:
            script.write_bytes(cleaned)
    (build / MANIFEST).write_bytes(manifest)
    wrapped = json.dumps(base64.b64encode(manifest).decode("ascii"))
    (build / MANIFEST_JSON).write_bytes(wrapped.encode("ascii"))


# --- Checks ---


def _content(path: Path, relative: str) -> bytes:
    data = path.read_bytes()
    if relative != MANIFEST_JSON:
        return data
    try:
        return base64.b64decode(json.loads(data), validate=True)
    except (TypeError, ValueError) as error:
        raise CheckError(f"cannot decode {relative}: {error}") from error


def check_file(relative: str, data: bytes, needles: list[Needle]) -> list[Finding]:
    """Return the findings of one file of the build."""
    reasons: list[str] = []
    if relative.startswith("assets/" + FIXTURE_PREFIX):
        reasons.append("fixture file")
    if relative.endswith(".map") or SOURCE_MAP_REFERENCE.search(data):
        reasons.append("source map")
    reasons += [reason for value, reason in needles if value in data]
    if not relative.endswith(BINARY_SUFFIXES):
        if TWELVE_DIGITS.search(data):
            reasons.append("12-digit number")
        if relative != NOTICES and EMAIL.search(data):
            reasons.append("email address")
    return [(relative, reason) for reason in dict.fromkeys(reasons)]


def check(build: Path, needles: list[Needle]) -> list[Finding]:
    """Return the findings of every file under ``build``."""
    findings: list[Finding] = []
    for path in sorted(p for p in build.rglob("*") if p.is_file()):
        relative = path.relative_to(build).as_posix()
        findings += check_file(relative, _content(path, relative), needles)
    return findings


def _require_build(build: Path) -> None:
    # A build started from a lowercase drive letter leaves assets/ empty (ADR 0001).
    for name in (MAIN_JS, MANIFEST, MANIFEST_JSON):
        if not (build / name).is_file():
            raise CheckError(f"{build} is not a complete web build: {name} is missing")


def _is_development_build(build: Path, needles: list[Needle]) -> bool:
    """Return True when the program holds anything only a development build has."""
    main_js = (build / MAIN_JS).read_bytes()
    return any(value in main_js for value, reason in needles if not reason.startswith("fixture"))


def build_parser() -> argparse.ArgumentParser:
    """Build the command line parser."""
    parser = argparse.ArgumentParser(description="Check a release web build.")
    parser.add_argument("build", type=Path, help="path to build/web")
    parser.add_argument(
        "--strip",
        action="store_true",
        help="first remove the fixtures, their manifest entries and the source maps",
    )
    parser.add_argument("--fixtures", type=Path, default=FIXTURES_DIR)
    parser.add_argument("--l10n", type=Path, default=L10N_DIR)
    return parser


def main(argv: list[str] | None = None) -> int:
    """Run the check; return the process exit code."""
    args = build_parser().parse_args(argv)
    build: Path = args.build
    try:
        needles = load_needles(args.fixtures, args.l10n)
        _require_build(build)
        if args.strip:
            if _is_development_build(build, needles):
                print("development build: nothing was removed", file=sys.stderr)
            else:
                strip(build)
        findings = check(build, needles)
    except (CheckError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 2
    if findings:
        print(f"Release output check failed: {len(findings)} findings", file=sys.stderr)
        for relative, reason in findings:
            print(f"  {relative}: {reason}", file=sys.stderr)
        return 1
    print(f"Release output check passed: {build}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
