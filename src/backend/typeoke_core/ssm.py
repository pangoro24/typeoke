"""Secret and parameter reads from SSM Parameter Store (SecureString) with a 5-minute cache.

The reads go through Powertools parameters (decryption on). A missing optional parameter
(the LRCLIB key) means "no key". Any other failure, and a missing required parameter (the
YouTube and voucher keys), emits the ``SecretReadError`` metric and raises
``SecretReadError``. Values and parameter names are never logged; the error messages are fixed.
"""

from aws_lambda_powertools import Metrics
from aws_lambda_powertools.metrics import MetricUnit
from aws_lambda_powertools.utilities.parameters import SSMProvider, get_parameter
from aws_lambda_powertools.utilities.parameters.constants import DEFAULT_PROVIDERS
from aws_lambda_powertools.utilities.parameters.exceptions import GetParameterError
from botocore.config import Config
from botocore.exceptions import ClientError

from typeoke_core import call_budget

CACHE_SECONDS = 300
# One try, bounded: two reads must fit in the request deadline with time left for YouTube.
CLIENT_CONFIG = Config(
    connect_timeout=call_budget.CONNECT_TIMEOUT_SECONDS,
    read_timeout=call_budget.READ_TIMEOUT_SECONDS,
    retries={"total_max_attempts": 1},
)
METRIC_NAME = "SecretReadError"
NOT_FOUND_CODE = "ParameterNotFound"

metrics = Metrics(namespace="Typeoke", service="typeoke")


class SecretReadError(Exception):
    """A secret could not be read; the message is fixed and never carries a value."""


def _is_not_found(error: GetParameterError) -> bool:
    cause = error.__context__
    return isinstance(cause, ClientError) and cause.response["Error"]["Code"] == NOT_FOUND_CODE


def _fail() -> SecretReadError:
    metrics.add_metric(name=METRIC_NAME, unit=MetricUnit.Count, value=1)
    metrics.flush_metrics()
    return SecretReadError("a required parameter could not be read")


def get_optional_secret(name: str) -> str | None:
    """The decrypted value, or ``None`` when the parameter does not exist."""
    try:
        return _read(name)
    except GetParameterError as error:
        if _is_not_found(error):
            return None
        raise _fail() from None


def get_required_secret(name: str) -> str:
    """The decrypted value; a missing parameter is an error like any other failure."""
    try:
        return _read(name)
    except GetParameterError:
        raise _fail() from None


def _read(name: str) -> str:
    if "ssm" not in DEFAULT_PROVIDERS:
        DEFAULT_PROVIDERS["ssm"] = SSMProvider(boto_config=CLIENT_CONFIG)
    value = get_parameter(name, decrypt=True, max_age=CACHE_SECONDS)
    if not value:
        raise GetParameterError("empty value")
    return value
