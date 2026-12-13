"""The user pool calls of account deletion: global sign-out and user deletion.

The only integration module for the identity provider. The pool user is addressed by the
``sub`` of the verified claims. A user that is not found is already deleted, so both calls
treat it as done (idempotent retries, 10.4). Any other failure raises ``IdentityError`` with
a fixed message, never the upstream text.
"""

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

from typeoke_core import call_budget

REGION = "us-east-1"
USER_NOT_FOUND = "UserNotFoundException"

CLIENT = boto3.client(
    "cognito-idp",
    region_name=REGION,
    config=Config(
        connect_timeout=call_budget.CONNECT_TIMEOUT_SECONDS,
        read_timeout=call_budget.READ_TIMEOUT_SECONDS,
        retries={"total_max_attempts": call_budget.TOTAL_ATTEMPTS, "mode": "standard"},
    ),
)


class IdentityError(Exception):
    """The user pool call failed; the message never carries upstream text."""


def _is_user_not_found(error: ClientError) -> bool:
    return error.response.get("Error", {}).get("Code") == USER_NOT_FOUND


def global_sign_out(user_pool_id: str, sub: str) -> None:
    """Revoke every refresh token of the user (``AdminUserGlobalSignOut``)."""
    try:
        CLIENT.admin_user_global_sign_out(UserPoolId=user_pool_id, Username=sub)
    except ClientError as error:
        if not _is_user_not_found(error):
            raise IdentityError("sign-out failed") from error
    except BotoCoreError as error:
        raise IdentityError("sign-out failed") from error


def delete_user(user_pool_id: str, sub: str) -> None:
    """Delete the user from the pool (``AdminDeleteUser``)."""
    try:
        CLIENT.admin_delete_user(UserPoolId=user_pool_id, Username=sub)
    except ClientError as error:
        if not _is_user_not_found(error):
            raise IdentityError("user deletion failed") from error
    except BotoCoreError as error:
        raise IdentityError("user deletion failed") from error
