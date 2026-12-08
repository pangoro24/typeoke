"""Tests for scripts/issue_voucher.py with moto (criteria 7.1, 7.2, 7.3, 7.9, 12.3)."""

import ast
import re
from collections.abc import Iterator
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import boto3
import pytest
import yaml  # type: ignore[import-untyped]
from botocore.exceptions import (
    BotoCoreError,
    ClientError,
    NoCredentialsError,
    PartialCredentialsError,
)
from moto import mock_aws

from tests.conftest import FIXED_NOW, template_table_properties
from tests.scripts.loader import SCRIPTS_DIR, load_script
from typeoke_core import plans

issuer = load_script("issue_voucher")

TABLE = "tb-useast1-typeoke-data-dev"
PARAMETER = "/typeoke/dev/voucher/hash-key"
FAKE_KEY = "fake-test-hash-key-0123456789abcdef"
CODE_LINE = re.compile(r"^Voucher code: ([0-9A-Z]{4}(?:-[0-9A-Z]{4}){3})$", re.MULTILINE)
BASE_ARGS = ["--env", "dev", "--plan", "pro", "--days", "30"]


@pytest.fixture(name="aws", scope="module")
def aws_fixture() -> Iterator[Any]:
    """One moto session with the table of the template under the dev name."""
    properties = template_table_properties()
    with mock_aws():
        client = boto3.client("dynamodb", region_name="us-east-1")
        client.create_table(
            TableName=TABLE,
            AttributeDefinitions=properties["AttributeDefinitions"],
            KeySchema=properties["KeySchema"],
            BillingMode="PAY_PER_REQUEST",
        )
        yield client


@pytest.fixture(name="table")
def table_fixture(aws: Any) -> Iterator[Any]:
    """The empty table and the hash key parameter for one test."""
    ssm = boto3.client("ssm", region_name="us-east-1")
    ssm.put_parameter(Name=PARAMETER, Value=FAKE_KEY, Type="SecureString", Overwrite=True)
    yield aws
    ssm.delete_parameter(Name=PARAMETER)
    for page in aws.get_paginator("scan").paginate(TableName=TABLE):
        for item in page["Items"]:
            aws.delete_item(TableName=TABLE, Key={"PK": item["PK"], "SK": item["SK"]})


def issue(
    capsys: pytest.CaptureFixture[str], *extra: str, args: list[str] | None = None
) -> tuple[int, str, str]:
    code = issuer.main([*(BASE_ARGS if args is None else args), *extra], now=FIXED_NOW)
    captured = capsys.readouterr()
    return code, captured.out, captured.err


def stored_items(table: Any) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = table.scan(TableName=TABLE)["Items"]
    return items


def test_stores_the_hmac_and_never_the_code(table: Any, capsys: pytest.CaptureFixture[str]) -> None:
    status, out, err = issue(capsys)
    assert status == 0
    assert err == ""
    match = CODE_LINE.search(out)
    assert match is not None
    code = match.group(1)
    (item,) = stored_items(table)
    digest = plans.voucher_hmac(code, FAKE_KEY.encode("utf-8"))
    assert item["PK"] == {"S": f"VOUCHER#{digest}"}
    assert item["SK"] == {"S": "META"}
    assert code not in str(item)
    assert code.replace("-", "") not in str(item)
    assert FAKE_KEY not in str(item) + out + err
    assert "usedBy" not in item
    assert "usedAt" not in item


def test_item_terms_and_default_deadline(table: Any, capsys: pytest.CaptureFixture[str]) -> None:
    _, out, _ = issue(capsys, args=["--env", "dev", "--plan", "max", "--days", "366"])
    (item,) = stored_items(table)
    issued = int(FIXED_NOW.timestamp())
    redeem_by = issued + 30 * 86400
    assert item["plan"] == {"S": "max"}
    assert item["days"] == {"N": "366"}
    assert item["issuedAt"] == {"N": str(issued)}
    assert item["redeemBy"] == {"N": str(redeem_by)}
    assert item["expiresAt"] == {"N": str(redeem_by + 30 * 86400)}
    deadline = (FIXED_NOW + timedelta(days=30)).strftime("%Y-%m-%dT%H:%M:%SZ")
    assert "Plan: max, 366 days" in out
    assert f"Redeem by: {deadline}" in out


def test_redeem_within_days_sets_the_deadline(
    table: Any, capsys: pytest.CaptureFixture[str]
) -> None:
    issue(capsys, "--redeem-within-days", "7")
    (item,) = stored_items(table)
    redeem_by = int(FIXED_NOW.timestamp()) + 7 * 86400
    assert item["redeemBy"] == {"N": str(redeem_by)}
    assert item["expiresAt"] == {"N": str(redeem_by + 30 * 86400)}


def test_printed_code_redeems_with_the_same_key(
    table: Any, capsys: pytest.CaptureFixture[str]
) -> None:
    _, out, _ = issue(capsys)
    match = CODE_LINE.search(out)
    assert match is not None
    key = FAKE_KEY.encode("utf-8")
    digest = plans.voucher_hmac(match.group(1).lower().replace("-", " "), key)
    raw = table.get_item(
        TableName=TABLE, Key={"PK": {"S": f"VOUCHER#{digest}"}, "SK": {"S": "META"}}
    )["Item"]
    voucher = {
        "plan": raw["plan"]["S"],
        "days": int(raw["days"]["N"]),
        "redeemBy": int(raw["redeemBy"]["N"]),
    }
    redeemed_at = FIXED_NOW + timedelta(days=1)
    decision = plans.redeem_decision(voucher, None, False, redeemed_at)
    assert decision == plans.RedeemGrant("pro", redeemed_at + timedelta(days=30))
    late = plans.redeem_decision(voucher, None, False, FIXED_NOW + timedelta(days=31))
    assert isinstance(late, plans.RedeemInvalid)


def test_no_file_is_created(
    table: Any,
    capsys: pytest.CaptureFixture[str],
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.chdir(tmp_path)
    status, _, _ = issue(capsys)
    assert status == 0
    assert list(tmp_path.iterdir()) == []


def test_two_runs_give_two_different_vouchers(
    table: Any, capsys: pytest.CaptureFixture[str]
) -> None:
    issue(capsys)
    issue(capsys)
    assert len(stored_items(table)) == 2


def test_source_has_no_profile_account_or_default_key() -> None:
    source = (SCRIPTS_DIR / "issue_voucher.py").read_text(encoding="utf-8")
    assert not re.search(r"(?<!\d)\d{12}(?!\d)", source)
    assert not re.search(r"profile", source, re.IGNORECASE)
    assert "AKIA" not in source
    assert "ASIA" not in source
    regions = set(re.findall(r"\b[a-z]{2}-[a-z]+-\d\b", source))
    assert regions == {"us-east-1"}
    assert "arn:aws" not in source


@pytest.mark.parametrize(
    "bad",
    [
        ["--days", "0"],
        ["--days", "367"],
        ["--days", "abc"],
        ["--redeem-within-days", "0"],
        ["--redeem-within-days", "366"],
        ["--plan", "free"],
        ["--env", "test"],
    ],
)
def test_argument_errors_exit_2(
    bad: list[str], capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr("boto3.client", _no_client)
    args = {"--env": "dev", "--plan": "pro", "--days": "30"}
    args[bad[0]] = bad[1]
    argv = [part for pair in args.items() for part in pair]
    with pytest.raises(SystemExit) as exit_info:
        issuer.main(argv, now=FIXED_NOW)
    assert exit_info.value.code == 2
    capsys.readouterr()


def test_required_arguments(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr("boto3.client", _no_client)
    with pytest.raises(SystemExit) as exit_info:
        issuer.main(["--env", "dev"], now=FIXED_NOW)
    assert exit_info.value.code == 2


def _no_client(*args: object, **kwargs: object) -> None:
    raise AssertionError("no AWS client may be created")


def test_missing_parameter_exit_code(aws: Any, capsys: pytest.CaptureFixture[str]) -> None:
    status, out, err = issue(capsys)
    assert status == 3
    assert out == ""
    assert "missing" in err
    assert stored_items(aws) == []


class _FailingClient:
    def __init__(self, code: str, error: Exception | None = None) -> None:
        self.code = code
        self.error = error

    def get_parameter(self, **kwargs: object) -> dict[str, Any]:
        raise self._error()

    def put_item(self, **kwargs: object) -> None:
        raise self._error()

    def _error(self) -> Exception:
        if self.error is not None:
            return self.error
        return ClientError({"Error": {"Code": self.code, "Message": "x"}}, "Operation")


def _only_ssm_works(monkeypatch: pytest.MonkeyPatch, dynamodb: _FailingClient) -> None:
    real: Any = boto3.client

    def factory(service: str, **kwargs: Any) -> Any:
        if service == "dynamodb":
            return dynamodb
        return real(service, **kwargs)

    monkeypatch.setattr("boto3.client", factory)


@pytest.mark.parametrize(
    ("code", "expected"),
    [
        ("AccessDeniedException", 4),
        ("ConditionalCheckFailedException", 5),
        ("ProvisionedThroughputExceededException", 5),
    ],
)
def test_write_failure_exit_codes(
    code: str,
    expected: int,
    table: Any,
    capsys: pytest.CaptureFixture[str],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _only_ssm_works(monkeypatch, _FailingClient(code))
    status, out, err = issue(capsys)
    assert status == expected
    assert out == ""
    assert FAKE_KEY not in err
    assert not CODE_LINE.search(err)


def test_botocore_write_failure_exit_code(
    table: Any, capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    _only_ssm_works(monkeypatch, _FailingClient("", BotoCoreError()))
    status, out, _ = issue(capsys)
    assert (status, out) == (5, "")


@pytest.mark.parametrize(
    ("code", "expected"), [("AccessDeniedException", 4), ("InternalServerError", 6)]
)
def test_parameter_read_failure_exit_codes(
    code: str, expected: int, capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    failing = _FailingClient(code)
    real: Any = boto3.client

    def factory(service: str, **kwargs: Any) -> Any:
        return failing if service == "ssm" else real(service, **kwargs)

    monkeypatch.setattr("boto3.client", factory)
    status, out, err = issue(capsys)
    assert (status, out) == (expected, "")
    assert FAKE_KEY not in err


def test_names_follow_the_template() -> None:
    assert issuer.table_name("prod") == "tb-useast1-typeoke-data-prod"
    assert issuer.parameter_name("prod") == "/typeoke/prod/voucher/hash-key"


def test_clock_default_is_utc_now(table: Any, capsys: pytest.CaptureFixture[str]) -> None:
    before = datetime.now(UTC).replace(microsecond=0)
    assert issuer.main(BASE_ARGS) == 0
    capsys.readouterr()
    (item,) = stored_items(table)
    assert int(item["issuedAt"]["N"]) >= int(before.timestamp())


def test_clients_use_bounded_timeouts_and_retries(monkeypatch: pytest.MonkeyPatch) -> None:
    seen: list[tuple[str, Any]] = []

    def factory(service: str, **kwargs: Any) -> Any:
        seen.append((service, kwargs["config"]))
        return _FailingClient("InternalServerError")

    monkeypatch.setattr("boto3.client", factory)
    issuer.main(BASE_ARGS, now=FIXED_NOW)
    config = issuer.CLIENT_CONFIG
    assert (config.connect_timeout, config.read_timeout) == (5, 10)
    assert config.retries["mode"] == "standard"
    assert config.retries["total_max_attempts"] == 4  # botocore: 3 retries after the first try
    assert seen == [("ssm", config)]
    with pytest.raises(issuer.IssueError):
        issuer.write_item("dev", {})
    assert seen[-1] == ("dynamodb", config)


@pytest.mark.parametrize(
    "error", [NoCredentialsError(), PartialCredentialsError(provider="p", cred_var="v")]
)
@pytest.mark.parametrize("stage", ["ssm", "dynamodb"])
def test_missing_credentials_exit_4(
    error: Exception,
    stage: str,
    table: Any,
    capsys: pytest.CaptureFixture[str],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    if stage == "dynamodb":
        _only_ssm_works(monkeypatch, _FailingClient("", error))
    else:
        real: Any = boto3.client

        def factory(service: str, **kwargs: Any) -> Any:
            return _FailingClient("", error) if service == "ssm" else real(service, **kwargs)

        monkeypatch.setattr("boto3.client", factory)
    status, out, err = issue(capsys)
    assert (status, out) == (4, "")
    assert err == "error: no usable AWS credentials\n"


@pytest.mark.parametrize(
    "code", ["InvalidClientTokenId", "InvalidSignatureException", "SignatureDoesNotMatch"]
)
def test_signature_and_token_codes_exit_4(
    code: str, table: Any, capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    _only_ssm_works(monkeypatch, _FailingClient(code))
    assert issue(capsys)[0] == 4


BACKEND = SCRIPTS_DIR.parent / "src" / "backend"
VOUCHER_KEY_CALL = re.compile(r"(?<![A-Za-z_])voucher_key\(")


def _is_put(node: ast.AST) -> bool:
    if isinstance(node, ast.Call):
        return isinstance(node.func, ast.Attribute) and node.func.attr == "put_item"
    return False


def test_only_the_script_writes_voucher_items() -> None:
    """Criterion 7.3: no code under src/backend creates a ``VOUCHER#<hmac>`` item."""
    offenders: list[str] = []
    for path in BACKEND.rglob("*.py"):
        parts = path.relative_to(BACKEND).parts
        if parts[0] in {"tests", ".venv"} or "__pycache__" in parts:
            continue
        source = path.read_text(encoding="utf-8")
        for node in ast.walk(ast.parse(source)):
            puts: list[ast.AST] = []
            if _is_put(node):
                puts.append(node)
            elif isinstance(node, ast.Dict):
                puts.extend(
                    value
                    for key, value in zip(node.keys, node.values, strict=True)
                    if isinstance(key, ast.Constant) and key.value == "Put"
                )
            for put in puts:
                segment = ast.get_source_segment(source, put) or ""
                if VOUCHER_KEY_CALL.search(segment) or '"VOUCHER#' in segment:
                    offenders.append(str(path.relative_to(BACKEND)))
    assert offenders == []


def test_only_the_redeem_route_mentions_vouchers() -> None:
    root = SCRIPTS_DIR.parent
    template = (root / "template.yaml").read_text(encoding="utf-8")
    routes = re.findall(r"^\s*RouteKey: (.*voucher.*)$", template, re.MULTILINE | re.IGNORECASE)
    assert routes == ["POST /v1/me/vouchers"]
    api = yaml.safe_load((root / "docs" / "openapi.yaml").read_text(encoding="utf-8"))
    voucher_paths = {path: sorted(ops) for path, ops in api["paths"].items() if "voucher" in path}
    assert set(voucher_paths) == {"/v1/me/vouchers"}
    assert voucher_paths["/v1/me/vouchers"] == ["post"]
