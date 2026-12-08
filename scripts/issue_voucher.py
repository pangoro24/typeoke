"""Issue one voucher: store its keyed hash in the data table and print the code once.

Run it with the backend environment and your own AWS credentials (from the environment)::

    uv --directory src/backend run python ../../scripts/issue_voucher.py \
        --env dev --plan pro --days 30 [--redeem-within-days 30]

The HMAC key is read from the SSM SecureString ``/typeoke/<env>/voucher/hash-key`` with
decryption and lives in memory only. The item ``VOUCHER#<hmac>`` / ``META`` holds the plan, the
days, ``issuedAt``, ``redeemBy`` and ``expiresAt`` (``redeemBy`` plus 30 days, TTL cleanup);
never the code. The code is printed once to the terminal; no file is written and nothing else
is logged. Exit codes: 0 issued, 2 invalid arguments, 3 hash key parameter missing,
4 access denied, 5 write failure, 6 parameter read failure. Messages never carry the key or
the code.
"""

from __future__ import annotations

import argparse
import sys
from collections.abc import Sequence
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any, Final, Literal

# The backend is not an installed package: the path is resolved from this file, not the cwd.
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src" / "backend"))

try:
    import boto3
    from botocore.config import Config
    from botocore.exceptions import (
        BotoCoreError,
        ClientError,
        NoCredentialsError,
        PartialCredentialsError,
        TokenRetrievalError,
    )

    from typeoke_core import db, plans
except ImportError as error:  # pragma: no cover - depends on the interpreter used
    print(
        f"error: {error}. Run this script with the backend environment: "
        "uv --directory src/backend run python ../../scripts/issue_voucher.py ...",
        file=sys.stderr,
    )
    raise SystemExit(2) from error

REGION: Final = "us-east-1"
ENVIRONMENTS: Final = ("dev", "prod")
EXIT_OK: Final = 0
EXIT_MISSING_PARAMETER: Final = 3
EXIT_ACCESS_DENIED: Final = 4
EXIT_WRITE_FAILED: Final = 5
EXIT_READ_FAILED: Final = 6
MAX_REDEEM_WITHIN_DAYS: Final = 365
DEFAULT_REDEEM_WITHIN_DAYS: Final = 30
CLEANUP_GRACE_DAYS: Final = 30
ACCESS_DENIED_CODES: Final = frozenset(
    {
        "AccessDenied",
        "AccessDeniedException",
        "UnauthorizedOperation",
        "UnrecognizedClientException",
        "ExpiredTokenException",
        "InvalidClientTokenId",
        "InvalidSignatureException",
        "SignatureDoesNotMatch",
    }
)
CREDENTIAL_ERRORS: Final = (NoCredentialsError, PartialCredentialsError, TokenRetrievalError)
CLIENT_CONFIG: Final = Config(
    connect_timeout=5, read_timeout=10, retries={"max_attempts": 3, "mode": "standard"}
)


class IssueError(Exception):
    """A failure with its exit code; the message is fixed and never carries a key or a code."""

    def __init__(self, exit_code: int, message: str) -> None:
        super().__init__(message)
        self.exit_code = exit_code


def table_name(env: str) -> str:
    """Table name of the template: ``tb-useast1-typeoke-data-<env>`` (``DataTable``)."""
    return f"tb-useast1-typeoke-data-{env}"


def parameter_name(env: str) -> str:
    """The SSM SecureString holding the voucher HMAC key."""
    return f"/typeoke/{env}/voucher/hash-key"


def _bounded_int(low: int, high: int) -> Any:
    def parse(text: str) -> int:
        try:
            value = int(text)
        except ValueError:
            raise argparse.ArgumentTypeError("must be a whole number") from None
        if not low <= value <= high:
            raise argparse.ArgumentTypeError(f"must be between {low} and {high}")
        return value

    return parse


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Issue a voucher and print its code once (the code is never stored)."
    )
    parser.add_argument("--env", required=True, choices=ENVIRONMENTS)
    parser.add_argument("--plan", required=True, choices=(plans.PRO, plans.MAX))
    parser.add_argument(
        "--days",
        required=True,
        type=_bounded_int(1, plans.MAX_VOUCHER_DAYS),
        help=f"plan days the voucher grants (1-{plans.MAX_VOUCHER_DAYS})",
    )
    parser.add_argument(
        "--redeem-within-days",
        type=_bounded_int(1, MAX_REDEEM_WITHIN_DAYS),
        default=DEFAULT_REDEEM_WITHIN_DAYS,
        help=f"redemption deadline in days from now (1-{MAX_REDEEM_WITHIN_DAYS}, default 30)",
    )
    return parser


def _client(service: Literal["ssm", "dynamodb"]) -> Any:
    """A client with bounded timeouts and retries, from the caller's own credentials."""
    return boto3.client(service, region_name=REGION, config=CLIENT_CONFIG)


def _error_code(error: ClientError) -> str:
    return str(error.response.get("Error", {}).get("Code", ""))


def read_hash_key(env: str) -> bytes:
    """Read and decrypt the HMAC key; the value stays in memory."""
    try:
        response = _client("ssm").get_parameter(Name=parameter_name(env), WithDecryption=True)
        return str(response["Parameter"]["Value"]).encode("utf-8")
    except ClientError as error:
        code = _error_code(error)
        if code == "ParameterNotFound":
            raise IssueError(EXIT_MISSING_PARAMETER, "the hash key parameter is missing") from None
        if code in ACCESS_DENIED_CODES:
            raise IssueError(EXIT_ACCESS_DENIED, "access denied reading the hash key") from None
        raise IssueError(EXIT_READ_FAILED, "the hash key could not be read") from None
    except CREDENTIAL_ERRORS:
        raise IssueError(EXIT_ACCESS_DENIED, "no usable AWS credentials") from None
    except BotoCoreError, KeyError:
        raise IssueError(EXIT_READ_FAILED, "the hash key could not be read") from None


def build_item(
    voucher_hmac: str, plan: str, days: int, issued_at: datetime, redeem_by: datetime
) -> dict[str, dict[str, str]]:
    """The voucher item: the hash and the terms, never the code, never ``usedBy``/``usedAt``."""
    expires_at = redeem_by + timedelta(days=CLEANUP_GRACE_DAYS)
    return {
        **db.voucher_key(voucher_hmac).as_item(),
        "plan": {"S": plan},
        "days": {"N": str(days)},
        "issuedAt": {"N": str(int(issued_at.timestamp()))},
        "redeemBy": {"N": str(int(redeem_by.timestamp()))},
        "expiresAt": {"N": str(int(expires_at.timestamp()))},
    }


def write_item(env: str, item: dict[str, dict[str, str]]) -> None:
    """Write the item only if the key is new."""
    try:
        _client("dynamodb").put_item(
            TableName=table_name(env),
            Item=item,
            ConditionExpression="attribute_not_exists(PK)",
        )
    except ClientError as error:
        if _error_code(error) in ACCESS_DENIED_CODES:
            raise IssueError(EXIT_ACCESS_DENIED, "access denied writing the voucher") from None
        raise IssueError(EXIT_WRITE_FAILED, "the voucher could not be written") from None
    except CREDENTIAL_ERRORS:
        raise IssueError(EXIT_ACCESS_DENIED, "no usable AWS credentials") from None
    except BotoCoreError:
        raise IssueError(EXIT_WRITE_FAILED, "the voucher could not be written") from None


def main(argv: Sequence[str] | None = None, now: datetime | None = None) -> int:
    """Issue one voucher; ``now`` is for tests."""
    args = build_parser().parse_args(argv)
    issued_at = (now or datetime.now(UTC)).replace(microsecond=0)
    redeem_by = issued_at + timedelta(days=args.redeem_within_days)
    try:
        key = read_hash_key(args.env)
        code = plans.generate_voucher_code()
        item = build_item(plans.voucher_hmac(code, key), args.plan, args.days, issued_at, redeem_by)
        write_item(args.env, item)
    except IssueError as error:
        print(f"error: {error}", file=sys.stderr)
        return error.exit_code
    print(f"Voucher code: {code}")
    print(f"Plan: {args.plan}, {args.days} days")
    print(f"Redeem by: {redeem_by.strftime('%Y-%m-%dT%H:%M:%SZ')}")
    return EXIT_OK


if __name__ == "__main__":
    sys.exit(main())
