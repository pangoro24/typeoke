"""Import rules of the backend, enforced with the ``ast`` module (ADR 0008).

Modules are classified by file, so a new module is covered without editing this test:

* integration modules (``db.py``, ``ssm.py``, ``youtube.py``, ``lrclib.py``, ``http_client.py``,
  ``bedrock.py``, ``cognito_admin.py``) are the only importers of a cloud SDK or an HTTP client;
* handler support modules (``api.py``, ``settings.py``) import no SDK and no HTTP client;
* handlers (``services/<function>/handler.py``) import no SDK and no HTTP client directly
  (the Powertools toolkit is allowed there);
* every other module of ``typeoke_core`` is a logic or data module (``lyrics.py``,
  ``plans.py``, ``sessions.py``, ``scoring.py``, ``timeline.py``, ``config.py``,
  ``models.py``) and is pure computation: no SDK, no logging toolkit, no HTTP client and
  no network or file input/output. An unknown module name falls in this strict group.

The deny list below is explicit; a module that needs something on it must be reported,
not silently allowed.
"""

import ast
from pathlib import Path

import pytest

PACKAGE_NAME = "typeoke_core"
SERVICES_NAME = "services"
BACKEND_DIR = Path(__file__).resolve().parent.parent
PACKAGE_DIR = BACKEND_DIR / PACKAGE_NAME
SERVICES_DIR = BACKEND_DIR / SERVICES_NAME

CORE_MODULES = frozenset({"__init__.py", "config.py", "models.py", "scoring.py", "timeline.py"})
INTEGRATION_MODULES = frozenset(
    {
        "db.py",
        "ssm.py",
        "youtube.py",
        "lrclib.py",
        "http_client.py",
        "bedrock.py",
        "cognito_admin.py",
    }
)
SUPPORT_MODULES = frozenset({"api.py", "settings.py"})
DATA_FILES = frozenset({"limits.json"})
DATA_FOLDERS = frozenset({"schemas"})
FORBIDDEN_ENTRIES = frozenset({"domain", "application", "adapters"})

# Cloud SDKs.
CLOUD_SDKS = ("boto3", "botocore")
# Logging and tracing toolkits.
TOOLKITS = ("aws_lambda_powertools",)
# HTTP and network clients.
DENIED_NETWORK = (
    "urllib.request",
    "urllib3",
    "http.client",
    "requests",
    "httpx",
    "aiohttp",
    "socket",
    "ssl",
)
# File, process and database input/output.
DENIED_IO = ("os", "pathlib", "io", "shutil", "tempfile", "subprocess", "sqlite3")

PURE_DENIED = CLOUD_SDKS + TOOLKITS + DENIED_NETWORK + DENIED_IO
CONNECTED_DENIED = CLOUD_SDKS + DENIED_NETWORK
# Builtins that perform input/output when called.
DENIED_CALLS = ("open",)
# Calls that import a module from a string.
DYNAMIC_IMPORTERS = ("__import__", "import_module")


def _denied_for(package_dir: Path, file: Path) -> tuple[str, ...]:
    """Return the deny list that applies to the module, by its kind."""
    if package_dir.name == SERVICES_NAME:
        return CONNECTED_DENIED
    if file.name in INTEGRATION_MODULES:
        return ()
    if file.name in SUPPORT_MODULES:
        return CONNECTED_DENIED
    return PURE_DENIED


def _is_denied(name: str, denied_modules: tuple[str, ...]) -> bool:
    return any(name == denied or name.startswith(denied + ".") for denied in denied_modules)


def _resolve_from(node: ast.ImportFrom, module_path: tuple[str, ...]) -> str:
    """Return the absolute dotted name of the module named by a ``from`` import."""
    if node.level == 0:
        return node.module or ""
    base = module_path[: len(module_path) - node.level]
    parts = list(base) + ([node.module] if node.module else [])
    return ".".join(parts)


def _imported_names(node: ast.Import | ast.ImportFrom, module_path: tuple[str, ...]) -> list[str]:
    if isinstance(node, ast.Import):
        return [alias.name for alias in node.names]
    source = _resolve_from(node, module_path)
    names = [source]
    names.extend(f"{source}.{alias.name}" for alias in node.names if alias.name != "*")
    return names


def _call_name(node: ast.Call) -> str:
    func = node.func
    if isinstance(func, ast.Name):
        return func.id
    if isinstance(func, ast.Attribute):
        return func.attr
    return ""


def _literal_import_target(node: ast.Call) -> str | None:
    if node.args and isinstance(node.args[0], ast.Constant):
        value = node.args[0].value
        if isinstance(value, str):
            return value
    return None


def _module_path(package_dir: Path, file: Path) -> tuple[str, ...]:
    """Package path of the module, as seen by relative imports."""
    return (package_dir.name, *file.relative_to(package_dir).with_suffix("").parts)


def find_import_violations(package_dir: Path) -> list[str]:
    """Return one message per offending import or call in the package."""
    violations: list[str] = []
    for file in sorted(package_dir.rglob("*.py")):
        denied = _denied_for(package_dir, file)
        module_path = _module_path(package_dir, file)
        label = file.relative_to(package_dir.parent).as_posix()
        tree = ast.parse(file.read_text(encoding="utf-8"), filename=str(file))
        for node in ast.walk(tree):
            if isinstance(node, ast.Import | ast.ImportFrom):
                for name in _imported_names(node, module_path):
                    if _is_denied(name, denied):
                        violations.append(f"{label}:{node.lineno}: forbidden import '{name}'")
            elif isinstance(node, ast.Call):
                called = _call_name(node)
                if (
                    denied == PURE_DENIED
                    and called in DENIED_CALLS
                    and isinstance(node.func, ast.Name)
                ):
                    violations.append(f"{label}:{node.lineno}: forbidden call '{called}()'")
                elif called in DYNAMIC_IMPORTERS:
                    target = _literal_import_target(node)
                    if target is not None and _is_denied(target, denied):
                        violations.append(
                            f"{label}:{node.lineno}: forbidden dynamic import '{target}'"
                        )
    return violations


def find_layout_violations(package_dir: Path) -> list[str]:
    """Return one message per unexpected entry in the flat shared package."""
    violations: list[str] = []
    for entry in sorted(package_dir.iterdir()):
        if entry.name == "__pycache__":
            continue
        if entry.name in FORBIDDEN_ENTRIES:
            violations.append(f"forbidden folder '{entry.name}'")
        elif entry.is_dir():
            if entry.name not in DATA_FOLDERS or any(
                child.suffix != ".json" for child in entry.iterdir() if child.is_file()
            ):
                violations.append(f"unexpected entry '{entry.name}'")
        elif entry.suffix != ".py" and entry.name not in DATA_FILES:
            violations.append(f"unexpected entry '{entry.name}'")
    present = {entry.name for entry in package_dir.iterdir()}
    violations.extend(f"missing module '{name}'" for name in sorted(CORE_MODULES - present))
    return violations


def find_services_layout_violations(services_dir: Path) -> list[str]:
    """Return one message per entry of ``services`` that is not ``<function>/handler.py``."""
    violations: list[str] = []
    for entry in sorted(services_dir.iterdir()):
        if entry.name in {"__pycache__", "__init__.py"}:
            continue
        if not entry.is_dir():
            violations.append(f"unexpected entry '{entry.name}'")
        elif not (entry / "handler.py").is_file():
            violations.append(f"missing handler '{entry.name}/handler.py'")
    return violations


def _write_package(root: Path, module_source: str) -> Path:
    package = root / PACKAGE_NAME
    package.mkdir()
    for name in CORE_MODULES:
        (package / name).write_text("", encoding="utf-8")
    (package / "scoring.py").write_text(module_source, encoding="utf-8")
    return package


def _write_module(root: Path, relative: str, source: str) -> Path:
    """Write a module under ``typeoke_core`` (or ``services`` when the path says so)."""
    path = root / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(source, encoding="utf-8")
    return path.parents[len(Path(relative).parts) - 2]


def test_package_has_no_forbidden_imports() -> None:
    assert find_import_violations(PACKAGE_DIR) == []


def test_services_have_no_forbidden_imports() -> None:
    assert find_import_violations(SERVICES_DIR) == []


def test_package_layout_is_flat() -> None:
    assert find_layout_violations(PACKAGE_DIR) == []


def test_services_layout_is_one_handler_per_function() -> None:
    assert find_services_layout_violations(SERVICES_DIR) == []


@pytest.mark.parametrize(
    ("source", "expected"),
    [
        ("import boto3\n", "scoring.py:1: forbidden import 'boto3'"),
        ("import os.path\n", "scoring.py:1: forbidden import 'os.path'"),
        ("from botocore.config import Config\n", "forbidden import 'botocore.config'"),
        ("from urllib import request\n", "forbidden import 'urllib.request'"),
        ("x = 1\nwith open('f') as handle:\n    pass\n", "scoring.py:2: forbidden call 'open()'"),
        ("import importlib\nimportlib.import_module('requests')\n", "dynamic import 'requests'"),
        ("__import__('aws_lambda_powertools')\n", "dynamic import 'aws_lambda_powertools'"),
    ],
)
def test_detects_forbidden_usage(tmp_path: Path, source: str, expected: str) -> None:
    package = _write_package(tmp_path, source)
    messages = find_import_violations(package)
    assert any(expected in message for message in messages), messages


def test_allows_pure_imports(tmp_path: Path) -> None:
    source = "import json\nimport math\nfrom . import config\nfrom .models import Line\n"
    package = _write_package(tmp_path, source)
    assert find_import_violations(package) == []


def test_resolves_relative_imports_to_absolute_names(tmp_path: Path) -> None:
    package = tmp_path / "socket"
    package.mkdir()
    (package / "inner.py").write_text("from . import x\nfrom .y import z\n", encoding="utf-8")
    messages = find_import_violations(package)
    assert [m.split(": ", 1)[1] for m in messages] == [
        "forbidden import 'socket'",
        "forbidden import 'socket.x'",
        "forbidden import 'socket.y'",
        "forbidden import 'socket.y.z'",
    ]


def test_detects_layout_violations(tmp_path: Path) -> None:
    package = _write_package(tmp_path, "")
    (package / "adapters").mkdir()
    (package / "extra").mkdir()
    (package / "notes.txt").write_text("", encoding="utf-8")
    (package / "lyrics.py").write_text("", encoding="utf-8")
    (package / "limits.json").write_text("{}", encoding="utf-8")
    (package / "schemas").mkdir()
    (package / "schemas" / "body.json").write_text("{}", encoding="utf-8")
    (package / "__pycache__").mkdir()
    (package / "timeline.py").unlink()
    assert find_layout_violations(package) == [
        "forbidden folder 'adapters'",
        "unexpected entry 'extra'",
        "unexpected entry 'notes.txt'",
        "missing module 'timeline.py'",
    ]


def test_detects_services_layout_violations(tmp_path: Path) -> None:
    services = tmp_path / SERVICES_NAME
    (services / "resolve").mkdir(parents=True)
    (services / "resolve" / "handler.py").write_text("", encoding="utf-8")
    (services / "session").mkdir()
    (services / "__init__.py").write_text("", encoding="utf-8")
    (services / "stray.py").write_text("", encoding="utf-8")
    assert find_services_layout_violations(services) == [
        "missing handler 'session/handler.py'",
        "unexpected entry 'stray.py'",
    ]


@pytest.mark.parametrize(
    ("relative", "source", "expected"),
    [
        ("typeoke_core/lyrics.py", "import boto3\n", "lyrics.py:1: forbidden import 'boto3'"),
        ("typeoke_core/plans.py", "import urllib.request\n", "forbidden import 'urllib.request'"),
        ("typeoke_core/sessions.py", "import http.client\n", "forbidden import 'http.client'"),
        ("typeoke_core/sessions.py", "import httpx\n", "forbidden import 'httpx'"),
        ("typeoke_core/api.py", "import botocore\n", "api.py:1: forbidden import 'botocore'"),
        ("typeoke_core/settings.py", "import requests\n", "forbidden import 'requests'"),
        ("typeoke_core/newthing.py", "import boto3\n", "newthing.py:1: forbidden import"),
        ("services/resolve/handler.py", "import boto3\n", "handler.py:1: forbidden import 'boto3'"),
        ("services/resolve/handler.py", "from botocore import config\n", "forbidden import"),
        ("services/resolve/handler.py", "import urllib.request\n", "forbidden import"),
        (
            "services/resolve/handler.py",
            "import importlib\nimportlib.import_module('boto3')\n",
            "forbidden dynamic import 'boto3'",
        ),
        ("services/resolve/handler.py", "__import__('botocore')\n", "dynamic import 'botocore'"),
        (
            "typeoke_core/api.py",
            "import importlib\nimportlib.import_module('boto3')\n",
            "forbidden dynamic import 'boto3'",
        ),
        ("typeoke_core/api.py", "__import__('boto3')\n", "forbidden dynamic import 'boto3'"),
    ],
)
def test_detects_forbidden_usage_by_module_kind(
    tmp_path: Path, relative: str, source: str, expected: str
) -> None:
    root = _write_module(tmp_path, relative, source)
    messages = find_import_violations(root)
    assert any(expected in message for message in messages), messages


@pytest.mark.parametrize(
    ("relative", "source"),
    [
        ("typeoke_core/db.py", "import boto3\nfrom botocore.config import Config\n"),
        ("typeoke_core/ssm.py", "import boto3\n"),
        ("typeoke_core/youtube.py", "import urllib.request\nimport http.client\n"),
        ("typeoke_core/bedrock.py", "import boto3\nimport aws_lambda_powertools\n"),
        ("typeoke_core/settings.py", "import os\nfrom pathlib import Path\n"),
        ("typeoke_core/api.py", "import json\nfrom aws_lambda_powertools import Logger\n"),
        ("services/resolve/handler.py", "from aws_lambda_powertools import Logger\nimport os\n"),
    ],
)
def test_allows_module_kind_imports(tmp_path: Path, relative: str, source: str) -> None:
    root = _write_module(tmp_path, relative, source)
    assert find_import_violations(root) == []
