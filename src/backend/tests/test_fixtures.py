"""Committed fixture songs: schema, rule of docs/scoring.md section 6 and requirements 11.x.

Every file of ``src/frontend/assets/fixtures/`` is validated against ``#/$defs/fullSong`` of
``testdata/fixture.schema.json`` and re-rendered by ``scripts/generate_fixture.py`` (which calls
``build_timeline``); any difference in a line end, a word time or the formatting fails (11.9).
"""

import copy
import importlib.util
import json
import re
import sys
from pathlib import Path
from types import ModuleType
from typing import Any

import jsonschema  # type: ignore[import-untyped]
import pytest

ROOT = Path(__file__).resolve().parents[3]
FIXTURE_DIR = ROOT / "src" / "frontend" / "assets" / "fixtures"
SCHEMA_PATH = ROOT / "testdata" / "fixture.schema.json"
FILES = sorted(FIXTURE_DIR.glob("*.json"))
FAST_WORDS_PER_SECOND = 4.0
GAP_MS = 6000


def _load_generator() -> ModuleType:
    spec = importlib.util.spec_from_file_location(
        "generate_fixture", ROOT / "scripts" / "generate_fixture.py"
    )
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


generator = _load_generator()


def _read(path: Path) -> tuple[str, dict[str, Any]]:
    text = path.read_text(encoding="utf-8", newline="")
    return text, json.loads(text)


def _full_song_validator() -> Any:
    schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
    return jsonschema.Draft202012Validator({**schema, "$ref": "#/$defs/fullSong"})


def test_fixture_files_exist_for_both_languages() -> None:
    languages = {_read(path)[1]["language"] for path in FILES}
    assert languages == {"en", "es"}
    assert len(FILES) >= 2


@pytest.mark.parametrize("path", FILES, ids=lambda p: p.name)
def test_fixture_is_a_finished_song(path: Path) -> None:
    _, data = _read(path)
    errors = [e.message for e in _full_song_validator().iter_errors(data)]
    assert errors == []
    assert data["duration_s"] <= 300
    assert not generator.is_placeholder_video_id(data["video_id"])
    assert re.fullmatch(r"[A-Za-z0-9_-]{11}", data["video_id"])


def _matches_rule(data: dict[str, Any]) -> bool:
    """True when the content equals what the rule of section 6 generates from it."""
    return bool(generator.render(data) == json.dumps(data, indent=2, ensure_ascii=False) + "\n")


@pytest.mark.parametrize("path", FILES, ids=lambda p: p.name)
def test_fixture_matches_the_generated_rule(path: Path) -> None:
    text, data = _read(path)
    assert not text.startswith("\ufeff")
    assert "\r" not in text
    assert generator.render(data) == text


@pytest.mark.parametrize("path", FILES, ids=lambda p: p.name)
def test_a_changed_word_time_is_detected(path: Path) -> None:
    _, data = _read(path)
    changed = copy.deepcopy(data)
    word = next(w for line in changed["lines"] for w in line["words"] if w["expected_ms"])
    word["expected_ms"] += 1
    assert not _matches_rule(changed)
    changed = copy.deepcopy(data)
    changed["lines"][0]["end_ms"] += 1
    assert not _matches_rule(changed)


@pytest.mark.parametrize("path", FILES, ids=lambda p: p.name)
def test_fixture_times_are_inside_the_duration_and_increase(path: Path) -> None:
    _, data = _read(path)
    limit = data["duration_s"] * 1000
    starts = [line["start_ms"] for line in data["lines"]]
    assert starts == sorted(set(starts))
    times = [w["expected_ms"] for line in data["lines"] for w in line["words"]]
    assert all(t is not None for t in times)
    assert times == sorted(times)
    assert max([line["end_ms"] for line in data["lines"]] + times) <= limit


def _songs() -> list[dict[str, Any]]:
    return [_read(path)[1] for path in FILES]


def _lines() -> list[dict[str, Any]]:
    return [line for song in _songs() for line in song["lines"]]


def test_special_cases_are_covered() -> None:
    fast = [
        line
        for line in _lines()
        if len(line["words"]) / ((line["end_ms"] - line["start_ms"]) / 1000)
        >= FAST_WORDS_PER_SECOND
    ]
    assert fast
    gaps = [
        later["start_ms"] - earlier["end_ms"]
        for song in _songs()
        for earlier, later in zip(song["lines"], song["lines"][1:], strict=False)
    ]
    assert max(gaps) > GAP_MS
    assert any(
        len(texts) != len(set(texts))
        for texts in ([line["text"] for line in song["lines"]] for song in _songs())
    )
    assert any(len(line["words"]) == 1 for line in _lines())


def test_spanish_fixture_has_accents_enye_upper_case_and_punctuation() -> None:
    text = "\n".join(
        line["text"] for song in _songs() if song["language"] == "es" for line in song["lines"]
    )
    assert re.search(r"[áéíóú]", text)
    assert "ñ" in text.lower()
    assert re.search(r"\b[A-ZÁÉÍÓÚÑ]{3,}\b", text)
    assert "¿" in text and "?" in text and "¡" in text and "!" in text
