"""Tests for scripts/check_release_output.py with small fake web build trees."""

import base64
import json
import struct
from pathlib import Path

import pytest

from tests.scripts.loader import load_script

checker = load_script("check_release_output")

MARKER = "typeoke-simulated-server-7f3a9c"
ACCOUNT = "simulated.player@example.com"
HINT_EN = "Simulated server: pick an account."
HINT_ES = "Servidor simulado: elige una cuenta ¡ya!…"
HINT_ES_IN_JS = "Servidor simulado: elige una cuenta \\xa1ya!\\u2026"
# Built at run time so the repository text check does not flag this file.
ACCOUNT_ID = "1234" * 3
ADDRESS = "someone" + "@" + "mail.test.org"

ARB_EN = {
    "simulatedHint": HINT_EN,
    "simulatedServer": "Simulated server",
    "developmentBuild": "Development build",
    "practiceSongs": "Practice songs",
    "scenarioOne": "Start refused: daily limit",
    "simulatedTitlePrefix": "[Simulated] ",
    "exportRecording": "Export recording",
    "exportDone": "Recording exported.",
    "unrelated": "Play",
}
ARB_ES = {
    "simulatedHint": HINT_ES,
    "simulatedServer": "Servidor simulado",
    "developmentBuild": "Versión de desarrollo",
    "practiceSongs": "Canciones de práctica",
    "scenarioOne": "Inicio rechazado: límite diario",
    "simulatedTitlePrefix": "[Simulado] ",
    "exportRecording": "Exportar grabación",
    "exportDone": "Grabación exportada.",
    "unrelated": "Jugar",
}


def encode(value: object) -> bytes:
    """A minimal StandardMessageCodec writer, independent from the script's."""
    out = bytearray()

    def size(n: int) -> None:
        if n < 254:
            out.append(n)
        else:
            out.append(254)
            out.extend(struct.pack("<H", n))

    def write(v: object) -> None:
        if isinstance(v, float):
            out.append(6)
            out.extend(b"\0" * (-len(out) % 8))
            out.extend(struct.pack("<d", v))
        elif isinstance(v, str):
            out.append(7)
            size(len(v.encode()))
            out.extend(v.encode())
        elif isinstance(v, list):
            out.append(12)
            size(len(v))
            for item in v:
                write(item)
        elif isinstance(v, dict):
            out.append(13)
            size(len(v))
            for key, item in v.items():
                write(key)
                write(item)

    write(value)
    return bytes(out)


FONT = "assets/fonts/" + "a" * 300 + ".ttf"
FIXTURE_ASSET = "assets/fixtures/en-song.json"
CLEAN_MANIFEST: dict[str, object] = {FONT: [{"asset": FONT, "dpr": 2.0}]}
FULL_MANIFEST = {FIXTURE_ASSET: [{"asset": FIXTURE_ASSET}], **CLEAN_MANIFEST}


def write_manifest(build: Path, manifest: dict[str, object]) -> None:
    data = encode(manifest)
    (build / "assets" / "AssetManifest.bin").write_bytes(data)
    (build / "assets" / "AssetManifest.bin.json").write_text(
        json.dumps(base64.b64encode(data).decode()), encoding="utf-8"
    )


def put(build: Path, relative: str, content: str | bytes) -> None:
    path = build / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content.encode() if isinstance(content, str) else content)


class Tree:
    def __init__(self, root: Path) -> None:
        self.build = root / "web"
        self.fixtures = root / "fixtures"
        self.l10n = root / "l10n"
        put(self.fixtures, "en-song.json", json.dumps({"video_id": "vid_1234567"}))
        put(self.l10n, "app_en.arb", json.dumps(ARB_EN))
        put(self.l10n, "app_es.arb", json.dumps(ARB_ES, ensure_ascii=False))
        put(self.build, "index.html", "<html></html>")
        put(self.build, "main.dart.js", 'a={gX(){return"Play"}}')
        put(self.build, "assets/NOTICES", "Copyright " + ADDRESS)
        put(self.build, "canvaskit/canvaskit.wasm", b"\0asm" + ACCOUNT_ID.encode() + b"\0")
        write_manifest(self.build, CLEAN_MANIFEST)

    def add_release_leftovers(self) -> None:
        """What `flutter build web --release` really leaves behind."""
        put(self.build, f"assets/{FIXTURE_ASSET}", json.dumps({"video_id": "vid_1234567"}))
        put(self.build, "flutter.js.map", "{}")
        put(self.build, "flutter.js", "a();\n//# sourceMappingURL=flutter.js.map\n")
        write_manifest(self.build, FULL_MANIFEST)

    def run(self, *extra: str) -> int:
        args = [str(self.build), "--fixtures", str(self.fixtures), "--l10n", str(self.l10n)]
        result: int = checker.main([*args, *extra])
        return result


@pytest.fixture
def tree(tmp_path: Path) -> Tree:
    return Tree(tmp_path)


def test_clean_release_tree_passes(tree: Tree, capsys: pytest.CaptureFixture[str]) -> None:
    assert tree.run() == 0
    assert "passed" in capsys.readouterr().out


@pytest.mark.parametrize(
    ("relative", "content", "reason"),
    [
        (f"assets/{FIXTURE_ASSET}", "{}", "fixture file"),
        ("main.dart.js.map", "{}", "source map"),
        ("flutter.js", "a();\n//# sourceMappingURL=flutter.js.map\n", "source map"),
        ("main.dart.js", "//# sourceMappingURL=data:application/json;base64,e30=", "source map"),
        ("main.dart.js", 'x="en-song"', "fixture"),
        ("main.dart.js", 'x="vid_1234567"', "fixture"),
        ("main.dart.js", 'x="assets/fixtures/"', "fixture"),
        ("main.dart.js", f'x="{MARKER}"', "simulated server"),
        ("main.dart.js", f'x="{ACCOUNT}"', "simulated server"),
        ("main.dart.js", 'x="sim-access-"', "simulated server"),
        ("main.dart.js", f'x="{HINT_EN}"', "development-only text simulatedHint"),
        ("main.dart.js", f'x="{HINT_ES_IN_JS}"', "development-only text simulatedHint"),
        ("main.dart.js", 'x="Start refused: daily limit"', "scenarioOne"),
        ("main.dart.js", 'x="Versi\\xf3n de desarrollo"', "developmentBuild"),
        ("main.dart.js", f"x={ACCOUNT_ID}", "12-digit number"),
        ("main.dart.js", f'x="{ADDRESS}"', "email address"),
        ("version.json", f'{{"a":"{ADDRESS}"}}', "email address"),
        ("assets/NOTICES", MARKER, "simulated server"),
    ],
)
def test_forbidden_content_fails(
    tree: Tree, capsys: pytest.CaptureFixture[str], relative: str, content: str, reason: str
) -> None:
    put(tree.build, relative, content)
    assert tree.run() == 1
    err = capsys.readouterr().err
    assert relative in err
    assert reason in err
    assert ADDRESS not in err
    assert ACCOUNT_ID not in err


def test_manifest_listing_a_fixture_fails_in_both_forms(
    tree: Tree, capsys: pytest.CaptureFixture[str]
) -> None:
    write_manifest(tree.build, FULL_MANIFEST)
    assert tree.run() == 1
    err = capsys.readouterr().err
    assert "assets/AssetManifest.bin:" in err
    assert "assets/AssetManifest.bin.json:" in err


def test_strip_removes_fixtures_maps_and_manifest_entries(tree: Tree) -> None:
    tree.add_release_leftovers()
    assert tree.run() == 1

    assert tree.run("--strip") == 0

    assert not (tree.build / "assets" / "assets" / "fixtures").exists()
    assert not (tree.build / "flutter.js.map").exists()
    assert (tree.build / "flutter.js").read_bytes() == b"a();\n"
    data = (tree.build / "assets" / "AssetManifest.bin").read_bytes()
    assert data == encode(CLEAN_MANIFEST)
    wrapped = json.loads((tree.build / "assets" / "AssetManifest.bin.json").read_text("utf-8"))
    assert base64.b64decode(wrapped) == data
    assert tree.run("--strip") == 0


def test_strip_keeps_a_development_build_untouched(
    tree: Tree, capsys: pytest.CaptureFixture[str]
) -> None:
    tree.add_release_leftovers()
    put(tree.build, "main.dart.js", f'x="{MARKER}"')

    assert tree.run("--strip") == 1

    assert "nothing was removed" in capsys.readouterr().err
    assert (tree.build / "assets" / FIXTURE_ASSET).exists()
    assert (tree.build / "flutter.js.map").exists()


@pytest.mark.parametrize(
    "missing",
    ["main.dart.js", "assets/AssetManifest.bin", "assets/AssetManifest.bin.json"],
)
def test_incomplete_build_cannot_be_checked(
    tree: Tree, capsys: pytest.CaptureFixture[str], missing: str
) -> None:
    (tree.build / missing).unlink()
    assert tree.run() == 2
    assert missing in capsys.readouterr().err


@pytest.mark.parametrize("data", [b"\x0d\x05", b"\x63", b"\x0d\x00\x00"])
def test_unreadable_manifest_cannot_be_checked(
    tree: Tree, capsys: pytest.CaptureFixture[str], data: bytes
) -> None:
    (tree.build / "assets" / "AssetManifest.bin").write_bytes(data)
    assert tree.run("--strip") == 2
    assert "AssetManifest" in capsys.readouterr().err


def test_without_fixtures_to_compare_the_check_cannot_run(tree: Tree) -> None:
    (tree.fixtures / "en-song.json").unlink()
    assert tree.run() == 2


def test_renamed_development_text_cannot_be_skipped(
    tree: Tree, capsys: pytest.CaptureFixture[str]
) -> None:
    put(tree.l10n, "app_es.arb", "{}")
    assert tree.run() == 2
    assert "simulatedHint" in capsys.readouterr().err


def test_repository_defaults_exist() -> None:
    needles = checker.load_needles(checker.FIXTURES_DIR, checker.L10N_DIR)
    assert b"en-practice" in [value for value, _ in needles]


@pytest.mark.parametrize("suffix", [".wasm", ".ttf", ".otf", ".frag", ".bin"])
def test_digits_and_addresses_are_not_searched_in_binary_types(tree: Tree, suffix: str) -> None:
    put(tree.build, f"engine/file{suffix}", f"{ACCOUNT_ID} {ADDRESS}")
    assert tree.run() == 0


def test_a_nul_byte_does_not_hide_a_text_file(
    tree: Tree, capsys: pytest.CaptureFixture[str]
) -> None:
    put(tree.build, "main.dart.js", f"\0 x={ACCOUNT_ID} '{ADDRESS}'")
    assert tree.run() == 1
    err = capsys.readouterr().err
    assert "main.dart.js: 12-digit number" in err
    assert "main.dart.js: email address" in err


def test_the_decoded_manifest_is_still_searched(
    tree: Tree, capsys: pytest.CaptureFixture[str]
) -> None:
    write_manifest(tree.build, {ADDRESS: []})
    assert tree.run() == 1
    assert "assets/AssetManifest.bin.json: email address" in capsys.readouterr().err


def test_every_simulated_server_marker_exists_in_the_sources() -> None:
    sources = sorted((checker.FRONTEND_DIR / "lib" / "dev").glob("*.dart"))
    text = "".join(path.read_text(encoding="utf-8") for path in sources)
    missing = [marker for marker in checker.SIMULATED_MARKERS if marker not in text]
    assert not missing
