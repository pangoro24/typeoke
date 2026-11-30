"""Tests for scripts/check_vector_parity.py with small reports."""

import json
from pathlib import Path

import pytest

from tests.scripts.loader import load_script

checker = load_script("check_vector_parity")


def write_report(path: Path, runner: str, names: list[str], failed: tuple[str, ...] = ()) -> Path:
    vectors = [{"name": name, "passed": name not in failed} for name in names]
    path.write_text(json.dumps({"runner": runner, "vectors": vectors}), encoding="utf-8")
    return path


def run(
    tmp_path: Path,
    python: list[str],
    dart: list[str],
    files: list[str],
    python_failed: tuple[str, ...] = (),
    dart_failed: tuple[str, ...] = (),
) -> int:
    vectors = tmp_path / "vectors"
    vectors.mkdir()
    for name in files:
        (vectors / f"{name}.json").write_text("{}", encoding="utf-8")
    py_report = write_report(tmp_path / "py.json", "python", python, python_failed)
    dart_report = write_report(tmp_path / "dart.json", "dart", dart, dart_failed)
    result: int = checker.main([str(py_report), str(dart_report), str(vectors)])
    return result


def test_equal_reports_pass(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert run(tmp_path, ["a", "b"], ["b", "a"], ["a", "b"]) == 0
    assert "2 vectors" in capsys.readouterr().out


def test_vector_missing_on_one_side_fails(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    assert run(tmp_path, ["a", "b"], ["a", "c"], ["a", "b"]) == 1
    err = capsys.readouterr().err
    assert "only the python run executed: b" in err
    assert "only the dart run executed: c" in err


def test_file_without_a_run_fails(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert run(tmp_path, ["a", "b"], ["a", "b"], ["a", "b", "c"]) == 1
    err = capsys.readouterr().err
    assert "python did not run the vectors: c" in err
    assert "dart did not run the vectors: c" in err


def test_names_that_are_not_files_fail_even_when_the_reports_agree(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    assert run(tmp_path, ["x", "y"], ["x", "y"], ["a", "b"]) == 1
    err = capsys.readouterr().err
    assert "python did not run the vectors: a, b" in err
    assert "python reported names without a file: x, y" in err
    assert "dart reported names without a file: x, y" in err


def test_empty_reports_with_no_files_fail(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    assert run(tmp_path, [], [], []) == 1
    assert "has no vector files" in capsys.readouterr().err


def test_empty_reports_with_files_fail(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert run(tmp_path, [], [], ["a"]) == 1
    assert "did not run the vectors: a" in capsys.readouterr().err


def test_missing_vectors_directory_fails(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    python = write_report(tmp_path / "py.json", "python", [])
    dart = write_report(tmp_path / "dart.json", "dart", [])
    assert checker.main([str(python), str(dart), str(tmp_path / "missing")]) == 1
    assert "is not a directory" in capsys.readouterr().err


def test_vectors_path_that_is_a_file_fails(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    python = write_report(tmp_path / "py.json", "python", ["a"])
    dart = write_report(tmp_path / "dart.json", "dart", ["a"])
    assert checker.main([str(python), str(dart), str(python)]) == 1
    assert "is not a directory" in capsys.readouterr().err


def test_failure_on_one_side_fails(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert run(tmp_path, ["a", "b"], ["a", "b"], ["a", "b"], dart_failed=("b",)) == 1
    err = capsys.readouterr().err
    assert "dart failed vectors: b" in err
    assert "python failed" not in err


def test_python_failure_is_reported(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert run(tmp_path, ["a"], ["a"], ["a"], python_failed=("a",)) == 1
    assert "python failed vectors: a" in capsys.readouterr().err


def test_duplicate_names_fail(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert run(tmp_path, ["a", "a"], ["a", "b"], ["a", "b"]) == 1
    assert "duplicate vector name 'a'" in capsys.readouterr().err


def test_wrong_runner_fails(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    python = write_report(tmp_path / "py.json", "dart", ["a"])
    dart = write_report(tmp_path / "dart.json", "dart", ["a"])
    assert checker.main([str(python), str(dart), str(tmp_path)]) == 1
    assert "expected 'python'" in capsys.readouterr().err


def test_missing_report_fails(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    dart = write_report(tmp_path / "dart.json", "dart", ["a"])
    assert checker.main([str(tmp_path / "none.json"), str(dart), str(tmp_path)]) == 1
    assert "cannot read" in capsys.readouterr().err


@pytest.mark.parametrize(
    "content",
    [
        "not json",
        "[]",
        '{"runner": "python"}',
        '{"runner": "python", "vectors": [{"name": "a"}]}',
        '{"runner": "python", "vectors": [{"name": 1, "passed": true}]}',
        '{"runner": "python", "vectors": ["a"]}',
    ],
)
def test_malformed_report_fails(
    tmp_path: Path, capsys: pytest.CaptureFixture[str], content: str
) -> None:
    python = tmp_path / "py.json"
    python.write_text(content, encoding="utf-8")
    dart = write_report(tmp_path / "dart.json", "dart", ["a"])
    assert checker.main([str(python), str(dart), str(tmp_path)]) == 1
    assert "error:" in capsys.readouterr().err
