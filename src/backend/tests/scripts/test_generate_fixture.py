"""Tests for scripts/generate_fixture.py with small synthetic songs."""

import json
from pathlib import Path
from typing import Any

import jsonschema  # type: ignore[import-untyped]
import pytest

from tests.scripts.loader import SCRIPTS_DIR, load_script

generator = load_script("generate_fixture")

FAKE_VIDEO = "fakeVideo01"


def song(**changes: Any) -> dict[str, Any]:
    base: dict[str, Any] = {
        "title": "Synthetic Practice",
        "language": "en",
        "duration_s": 60,
        "video_id": FAKE_VIDEO,
        "lines": [
            {"start_ms": 1000, "text": "Green lamps hum softly"},
            {"start_ms": 5000, "text": "Go!"},
            {"start_ms": 20000, "text": ""},
            {"start_ms": 22000, "text": "Niño canta, aquí"},
        ],
    }
    base.update(changes)
    return base


def write_song(path: Path, data: dict[str, Any]) -> Path:
    path.write_text(json.dumps(data), encoding="utf-8")
    return path


def run(*args: str | Path) -> int:
    result: int = generator.main([str(arg) for arg in args])
    return result


def test_write_then_check_is_clean(tmp_path: Path) -> None:
    path = write_song(tmp_path / "s.json", song())
    assert run("--write", path) == 0
    assert run("--check", path) == 0
    raw = path.read_bytes()
    assert raw.endswith(b"}\n") and b"\r" not in raw
    assert "Niño".encode() in raw
    full = json.loads(raw)
    assert full["lines"][0]["end_ms"] == 5000
    assert full["lines"][2]["words"] == []
    assert full["lines"][3]["end_ms"] == 27000
    schema = json.loads(
        (SCRIPTS_DIR.parent / "testdata" / "fixture.schema.json").read_text("utf-8")
    )
    full_schema = {"$ref": "#/$defs/fullSong", "$defs": schema["$defs"]}
    jsonschema.Draft202012Validator(full_schema).validate(full)
    with pytest.raises(jsonschema.ValidationError):
        jsonschema.Draft202012Validator(full_schema).validate(song())


def test_write_is_idempotent(tmp_path: Path) -> None:
    path = write_song(tmp_path / "s.json", song())
    run("--write", path)
    first = path.read_bytes()
    run("--write", path)
    assert path.read_bytes() == first


def test_check_fails_on_authoring_form(tmp_path: Path) -> None:
    assert run("--check", write_song(tmp_path / "s.json", song())) == 1


def test_changed_start_makes_check_fail(tmp_path: Path) -> None:
    path = write_song(tmp_path / "s.json", song())
    run("--write", path)
    data = json.loads(path.read_text("utf-8"))
    data["lines"][1]["start_ms"] = 6000
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    assert run("--check", path) == 1


def test_hand_edited_word_time_makes_check_fail(tmp_path: Path) -> None:
    path = write_song(tmp_path / "s.json", song())
    run("--write", path)
    data = json.loads(path.read_text("utf-8"))
    data["lines"][0]["words"][0]["expected_ms"] += 1
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    assert run("--check", path) == 1


def test_duration_301_fails(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert run("--write", write_song(tmp_path / "s.json", song(duration_s=301))) == 2
    assert "duration_s" in capsys.readouterr().err


def test_starts_not_increasing_fail(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    lines = [{"start_ms": 5000, "text": "one two"}, {"start_ms": 4000, "text": "three"}]
    assert run("--write", write_song(tmp_path / "s.json", song(lines=lines))) == 2
    assert "strictly increasing" in capsys.readouterr().err


def test_equal_starts_fail(tmp_path: Path) -> None:
    lines = [{"start_ms": 4000, "text": "one"}, {"start_ms": 4000, "text": "two"}]
    assert run("--write", write_song(tmp_path / "s.json", song(lines=lines))) == 2


def test_times_beyond_duration_fail(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    lines = [{"start_ms": 58000, "text": "late line"}]
    assert run("--write", write_song(tmp_path / "s.json", song(lines=lines))) == 2
    assert "after the duration" in capsys.readouterr().err


@pytest.mark.parametrize("video", [None, "", "XXXXXXXXXXX", "00000000000"])
def test_missing_or_placeholder_video_is_refused_unless_allowed(
    tmp_path: Path, video: str | None
) -> None:
    data = song()
    del data["video_id"]
    if video is not None:
        data["video_id"] = video
    path = write_song(tmp_path / "s.json", data)
    assert run("--write", path) == 2
    assert run("--write", "--allow-missing-video", path) == 0
    assert run("--check", "--allow-missing-video", path) == 0
    assert run("--check", path) == 2


def test_wrong_length_video_id_fails_even_when_allowed(tmp_path: Path) -> None:
    path = write_song(tmp_path / "s.json", song(video_id="short"))
    assert run("--write", "--allow-missing-video", path) == 2


@pytest.mark.parametrize(
    "data",
    [
        song(language="fr"),
        song(extra=1),
        song(lines=[]),
        song(lines=[{"start_ms": -1, "text": "a"}]),
        song(lines=[{"start_ms": 1.5, "text": "a"}]),
        song(lines=[{"start_ms": 1000}]),
        ["not", "an", "object"],
    ],
)
def test_invalid_structure_fails(tmp_path: Path, data: Any) -> None:
    assert run("--write", write_song(tmp_path / "s.json", data)) == 2


def test_unreadable_and_malformed_files_fail(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    broken = tmp_path / "broken.json"
    broken.write_text("{not json", encoding="utf-8")
    binary = tmp_path / "binary.json"
    binary.write_bytes(b"\xff\xfe\x00")
    assert run("--check", broken, binary, tmp_path / "missing.json") == 2
    assert capsys.readouterr().err.count("cannot read") == 3


def test_one_bad_file_does_not_stop_the_others(tmp_path: Path) -> None:
    bad = write_song(tmp_path / "bad.json", song(duration_s=301))
    good = write_song(tmp_path / "good.json", song())
    assert run("--write", bad, good) == 2
    assert run("--check", good) == 0


def test_mode_is_required() -> None:
    with pytest.raises(SystemExit):
        run("some.json")


def test_float_numbers_are_refused_with_exit_2(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    lines = [{"start_ms": 1000, "text": "one two"}]
    path = tmp_path / "s.json"
    path.write_text(
        json.dumps(song(lines=lines)).replace('"start_ms": 1000', '"start_ms": 1000.0'),
        encoding="utf-8",
    )
    assert run("--write", path) == 2
    assert run("--check", path) == 2
    assert "must be integers, found 1000.0" in capsys.readouterr().err
    path.write_text(json.dumps(song()).replace('"duration_s": 60', '"duration_s": 6e1'), "utf-8")
    assert run("--write", path) == 2
    assert "must be integers" in capsys.readouterr().err


def test_build_timeline_error_is_exit_2_not_a_traceback(
    tmp_path: Path, capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    def refuse(*_args: Any, **_kwargs: Any) -> None:
        raise ValueError("a precondition of section 16")

    monkeypatch.setattr(generator, "build_timeline", refuse)
    assert run("--check", write_song(tmp_path / "s.json", song())) == 2
    assert "timeline: a precondition of section 16" in capsys.readouterr().err


def test_check_detects_crlf_and_missing_final_newline(tmp_path: Path) -> None:
    path = write_song(tmp_path / "s.json", song())
    run("--write", path)
    clean = path.read_bytes()
    path.write_bytes(clean.replace(b"\n", b"\r\n"))
    assert run("--check", path) == 1
    path.write_bytes(clean.removesuffix(b"\n"))
    assert run("--check", path) == 1
    path.write_bytes(clean)
    assert run("--check", path) == 0


def test_video_id_null_is_refused_and_omitted_when_allowed(tmp_path: Path) -> None:
    path = write_song(tmp_path / "s.json", song(video_id=None))
    assert run("--write", path) == 2
    assert run("--write", "--allow-missing-video", path) == 0
    assert "video_id" not in json.loads(path.read_text("utf-8"))


def test_placeholder_video_id_is_dropped_from_the_draft(tmp_path: Path) -> None:
    path = write_song(tmp_path / "s.json", song(video_id="XXXXXXXXXXX"))
    assert run("--write", "--allow-missing-video", path) == 0
    assert "video_id" not in json.loads(path.read_text("utf-8"))
    schema = json.loads(
        (SCRIPTS_DIR.parent / "testdata" / "fixture.schema.json").read_text("utf-8")
    )
    full = {"$ref": "#/$defs/fullSong", "$defs": schema["$defs"]}
    with pytest.raises(jsonschema.ValidationError):
        jsonschema.Draft202012Validator(full).validate(json.loads(path.read_text("utf-8")))


def test_repeated_character_that_is_a_real_id_shape_is_still_a_placeholder() -> None:
    assert generator.is_placeholder_video_id("aaaaaaaaaaa")
    assert not generator.is_placeholder_video_id("aaaaaaaaaab")
