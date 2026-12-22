"""Tests of ``template.yaml`` and ``samconfig.toml`` (task 1.6, no AWS access).

The template is loaded with the cfn-lint YAML decoder, so intrinsic functions stay as
``{"Fn::Sub": ...}`` style mappings. Every rule is a *checker*: a function that takes the
template and returns a list of problems. Two kinds of test use the checkers:

* the real template must produce no problems;
* a synthetic template (the real one plus the resources a later task adds, good or bad)
  must produce no problem or the expected problem. This proves that a checker applies as soon
  as its resources appear, and that it fails on a bad permission or route.

Resources that later tasks add (functions, integrations, routes, permissions) are absent
today: their checkers pass with nothing to check, and ``test_absent_types_are_declared_pending``
fails if a type is absent without being listed in ``PENDING_TYPES`` with the task that adds it.
"""

import copy
import fnmatch
import json
import os
import re
import shutil
import subprocess
import tomllib
import warnings
from collections.abc import Callable
from pathlib import Path
from typing import Any

import pytest
from cfnlint.decode import cfn_yaml  # type: ignore[import-untyped]

ROOT = Path(__file__).resolve().parents[4]
# TEMPLATE_UNDER_TEST points the tests to a scratch copy (mutation runs); default: the real file.
TEMPLATE_PATH = Path(os.environ.get("TEMPLATE_UNDER_TEST", ROOT / "template.yaml"))
if "TEMPLATE_UNDER_TEST" in os.environ:
    if os.environ.get("CI"):
        raise RuntimeError("TEMPLATE_UNDER_TEST must not be set in CI")
    warnings.warn(
        f"template under test: {TEMPLATE_PATH} (not the repository template)", stacklevel=1
    )
SAMCONFIG_PATH = ROOT / "samconfig.toml"

Template = dict[str, Any]
Checker = Callable[[Template], list[str]]
Edit = Callable[[dict[str, Any]], None]

# Types that no task has added yet; the task that adds each one is named.
# Task 3.6 added the first function, integration, route and permission: nothing is pending now.
PENDING_TYPES: dict[str, str] = {}
FUNCTION_ROLE_IDS = ("ResolveRole", "SessionRole", "AccountRole", "VoucherRole", "DeleteRole")
SUB_REF = re.compile(r"\$\{([A-Za-z0-9]+)(?:\.[A-Za-z0-9.]+)?\}")
SECRET_NAME = re.compile(r"(SECRET|TOKEN|PASSWORD|API_KEY|HASH_KEY|PRIVATE)", re.IGNORECASE)
PERMISSION_ARN = re.compile(
    r"^arn:\$\{AWS::Partition\}:execute-api:(us-east-2|\$\{AWS::Region\}):\$\{AWS::AccountId\}"
    r":\$\{[A-Za-z0-9]+\}/\$default/(?P<method>GET|POST|DELETE)(?P<path>/v1/[^ ]*)$"
)
PERMISSION_SUB = (
    "arn:${AWS::Partition}:execute-api:us-east-2:${AWS::AccountId}:${HttpApi}/$default/"
)


ROUTE_KEY = re.compile(r"^(GET|POST|DELETE) /v1/[A-Za-z0-9/{}]+$")
DATA_PLANE_ACTION = re.compile(r"^kms:(Encrypt|Decrypt|ReEncrypt|GenerateDataKey|CreateGrant)")
VIA_SERVICES = {"dynamodb.${AWS::Region}.amazonaws.com", "ssm.${AWS::Region}.amazonaws.com"}
# No wildcard resource is allowed outside log streams (the Bedrock one went with task 3.6).
TEMPORARY_WILDCARDS: tuple[str, ...] = ()
LOG_STREAMS = re.compile(r":log-group:/aws/lambda/fnc-[A-Za-z0-9${}.-]+:\*$")
# Managed policies and trust principals only for the prod backup role (task 6.2).
MANAGED_POLICY_ROLES = {
    "BackupRole": (
        "service-role/AWSBackupServiceRolePolicyForBackup",
        "service-role/AWSBackupServiceRolePolicyForRestores",
    )
}
TRUST_PRINCIPALS = {"BackupRole": "backup.amazonaws.com"}


def load_template() -> Template:
    """Load the template; the plain-dict copy can be mutated freely."""
    loaded = cfn_yaml.load(str(TEMPLATE_PATH))
    plain: Template = json.loads(json.dumps(loaded))
    return plain


def resources(tpl: Template, type_name: str) -> dict[str, dict[str, Any]]:
    return {k: v for k, v in tpl["Resources"].items() if v["Type"] == type_name}


def props(resource: dict[str, Any]) -> dict[str, Any]:
    result: dict[str, Any] = resource.get("Properties", {})
    return result


def refs(node: Any) -> set[str]:
    """Logical ids used by Ref, GetAtt and ${Id} / ${Id.Attr} inside Sub strings."""
    found: set[str] = set()
    if isinstance(node, dict):
        for key, value in node.items():
            if key == "Ref" and isinstance(value, str):
                found.add(value)
            elif key == "Fn::GetAtt":
                found.add(value[0] if isinstance(value, list) else value.split(".")[0])
            elif key == "Fn::Sub":
                text = value if isinstance(value, str) else value[0]
                found.update(SUB_REF.findall(text))
                if isinstance(value, list):
                    found.update(refs(value[1]))
            else:
                found.update(refs(value))
    elif isinstance(node, list):
        for item in node:
            found.update(refs(item))
    return found


def sub_text(node: Any) -> str:
    """The string of a ``Fn::Sub`` (or a plain string); empty when it is something else.

    The list form ``Fn::Sub: [text, {vars}]`` is never read: its variable map can change what
    ``${Name}`` means, so it returns "" (no check passes on it); ``is_sub_list`` flags it where
    an empty result would hide a problem.
    """
    if isinstance(node, str):
        return node
    if isinstance(node, dict) and isinstance(node.get("Fn::Sub"), str):
        text: str = node["Fn::Sub"]
        return text
    return ""


def is_sub_list(node: Any) -> bool:
    return isinstance(node, dict) and isinstance(node.get("Fn::Sub"), list)


def as_list(value: Any) -> list[Any]:
    return value if isinstance(value, list) else [value]


def route_key(route: dict[str, Any]) -> str:
    """The route key; a non-string key is returned as JSON and rejected by ``check_routes``."""
    key = props(route)["RouteKey"]
    return key if isinstance(key, str) else json.dumps(key)


def policy_documents(tpl: Template) -> list[tuple[str, str, dict[str, Any]]]:
    """Every IAM policy document of the template: (resource id, kind, document)."""
    found: list[tuple[str, str, dict[str, Any]]] = []
    for rid, res in tpl["Resources"].items():
        p = props(res)
        if res["Type"] == "AWS::IAM::Role":
            found.append((rid, "trust", p["AssumeRolePolicyDocument"]))
            found.extend((rid, "inline", pol["PolicyDocument"]) for pol in p.get("Policies", []))
        elif res["Type"] in ("AWS::IAM::Policy", "AWS::IAM::ManagedPolicy"):
            found.append((rid, "inline", p["PolicyDocument"]))
    return found


def document_statements(document: dict[str, Any]) -> list[dict[str, Any]]:
    """Statements of a policy document, with the ``Fn::If`` prod-only entries flattened."""
    found: list[dict[str, Any]] = []
    for item in as_list(document["Statement"]):
        if "Fn::If" in item:
            found.extend(s for s in item["Fn::If"][1:] if "Effect" in s)
        else:
            found.append(item)
    return found


def statements(role: dict[str, Any]) -> list[dict[str, Any]]:
    """Inline policy statements of a role."""
    found: list[dict[str, Any]] = []
    for policy in props(role).get("Policies", []):
        found.extend(document_statements(policy["PolicyDocument"]))
    return found


# ---------------------------------------------------------------- checkers


def check_functions(tpl: Template) -> list[str]:
    problems: list[str] = []
    roles = resources(tpl, "AWS::IAM::Role")
    log_groups = {
        sub_text(props(v)["LogGroupName"]): props(v)
        for v in resources(tpl, "AWS::Logs::LogGroup").values()
    }
    seen_roles: set[str] = set()
    for fid, fn in resources(tpl, "AWS::Serverless::Function").items():
        p = props(fn)
        if p.get("Runtime") != "python3.14":
            problems.append(f"{fid}: runtime must be python3.14")
        if p.get("Architectures") != ["arm64"]:
            problems.append(f"{fid}: architectures must be [arm64]")
        role_ids = refs(p.get("Role"))
        own_role = fid.removesuffix("Function") + "Role"
        if role_ids != {own_role} or own_role not in roles:
            problems.append(f"{fid}: Role must be the GetAtt of {own_role} (one role per function)")
        elif role_ids & seen_roles:
            problems.append(f"{fid}: role shared with another function")
        seen_roles |= role_ids
        name = sub_text(p.get("FunctionName"))
        group = log_groups.get(f"/aws/lambda/{name}")
        if not name or group is None:
            problems.append(f"{fid}: no log group /aws/lambda/<FunctionName>")
        elif not group.get("RetentionInDays"):
            problems.append(f"{fid}: log group has no finite retention")
        if "Events" in p:
            problems.append(f"{fid}: functions have no events (routes are explicit resources)")
        variables = p.get("Environment", {}).get("Variables", {})
        for var, value in variables.items():
            if SECRET_NAME.search(var) and not var.endswith("_PARAM_NAME"):
                problems.append(f"{fid}: environment variable {var} looks like a secret value")
            if is_sub_list(value):
                problems.append(f"{fid}: environment variable {var} uses the list form of Fn::Sub")
            if re.search(r"[A-Za-z0-9+/]{32,}", sub_text(value)):
                problems.append(f"{fid}: environment variable {var} holds a long literal")
    return problems


def check_integrations(tpl: Template) -> list[str]:
    problems: list[str] = []
    functions = resources(tpl, "AWS::Serverless::Function")
    for iid, integ in resources(tpl, "AWS::ApiGatewayV2::Integration").items():
        p = props(integ)
        if p.get("IntegrationType") != "AWS_PROXY":
            problems.append(f"{iid}: IntegrationType must be AWS_PROXY")
        if str(p.get("PayloadFormatVersion")) != "2.0":
            problems.append(f"{iid}: PayloadFormatVersion must be 2.0")
        timeout = p.get("TimeoutInMillis")
        targets = refs(p.get("IntegrationUri")) & set(functions)
        if not isinstance(timeout, int) or timeout > 30000:
            problems.append(f"{iid}: TimeoutInMillis must be an integer of at most 30000")
        elif len(targets) != 1:
            problems.append(f"{iid}: IntegrationUri must point to exactly one function")
        else:
            fn_timeout = int(props(functions[next(iter(targets))])["Timeout"]) * 1000
            if not fn_timeout + 2000 <= timeout <= fn_timeout + 3000:
                problems.append(f"{iid}: TimeoutInMillis must be function timeout + 2000..3000")
    return problems


def check_routes(tpl: Template) -> list[str]:
    problems: list[str] = []
    authorizers = set(resources(tpl, "AWS::ApiGatewayV2::Authorizer"))
    for rid, route in resources(tpl, "AWS::ApiGatewayV2::Route").items():
        p = props(route)
        key = p["RouteKey"]
        if not isinstance(key, str):
            problems.append(f"{rid}: RouteKey must be a plain string")
            continue
        if key.split(" ")[0] in ("ANY", "OPTIONS"):
            problems.append(f"{rid}: route {key} must not be ANY or OPTIONS")
        elif not ROUTE_KEY.match(key):
            problems.append(f"{rid}: route {key} is not GET|POST|DELETE /v1/<path> with {{names}}")
        if p.get("AuthorizationType") != "JWT":
            problems.append(f"{rid}: AuthorizationType must be JWT")
        if not refs(p.get("AuthorizerId")) & authorizers:
            problems.append(f"{rid}: AuthorizerId must reference the authorizer of the template")
    for aid, auth in resources(tpl, "AWS::ApiGatewayV2::Authorizer").items():
        if not isinstance(props(auth).get("IdentitySource"), list):
            problems.append(f"{aid}: IdentitySource must be a list")
    return problems


def route_signature(route: dict[str, Any]) -> str:
    """Method and path as they appear in the permission ARN: ``POST/v1/sessions/*/finish``."""
    method, path = route_key(route).split(" ", 1)
    return method + re.sub(r"\{[A-Za-z]+\}", "*", path)


def check_permissions(tpl: Template) -> list[str]:
    """Exactly one permission per route, for the function of the route's integration."""
    problems: list[str] = []
    integrations = resources(tpl, "AWS::ApiGatewayV2::Integration")
    functions = set(resources(tpl, "AWS::Serverless::Function"))
    permissions = resources(tpl, "AWS::Lambda::Permission")
    by_signature: dict[str, list[tuple[str, dict[str, Any]]]] = {}
    for pid, perm in permissions.items():
        p = props(perm)
        if p.get("Principal") != "apigateway.amazonaws.com":
            problems.append(f"{pid}: principal must be apigateway.amazonaws.com")
        if p.get("Action") != "lambda:InvokeFunction":
            problems.append(f"{pid}: action must be lambda:InvokeFunction")
        arn = sub_text(p.get("SourceArn"))
        match = PERMISSION_ARN.match(arn)
        if "/*/*/*" in arn or match is None:
            problems.append(f"{pid}: SourceArn {arn!r} is not one route of the $default stage")
            continue
        by_signature.setdefault(match["method"] + match["path"], []).append((pid, p))
    routes = resources(tpl, "AWS::ApiGatewayV2::Route")
    for rid, route in routes.items():
        signature = route_signature(route)
        found = by_signature.get(signature, [])
        if len(found) != 1:
            problems.append(
                f"{rid}: needs exactly one permission for {signature}, found {len(found)}"
            )
            continue
        targets = refs(props(route).get("Target")) & set(integrations)
        if len(targets) != 1:
            problems.append(f"{rid}: Target must be one integration of the template")
            continue
        uri = props(integrations[next(iter(targets))]).get("IntegrationUri")
        expected = refs(uri) & functions
        if refs(found[0][1].get("FunctionName")) != expected or len(expected) != 1:
            problems.append(f"{found[0][0]}: FunctionName must be the function of {rid}")
    expected_signatures = {route_signature(r) for r in routes.values()}
    for signature in by_signature:
        if signature not in expected_signatures:
            problems.append(f"permission for {signature} matches no route")
    return problems


def check_stage_and_cors(tpl: Template) -> list[str]:
    problems: list[str] = []
    route_keys = {route_key(r) for r in resources(tpl, "AWS::ApiGatewayV2::Route").values()}
    stages = resources(tpl, "AWS::ApiGatewayV2::Stage")
    if not stages:
        problems.append("no stage")
    for sid, stage in stages.items():
        p = props(stage)
        if p.get("AutoDeploy") is not True:
            problems.append(f"{sid}: AutoDeploy must be true")
        if p.get("StageName") != "$default":
            problems.append(f"{sid}: stage must be $default")
        for key in p.get("RouteSettings", {}):
            if key not in route_keys:
                problems.append(f"{sid}: RouteSettings key {key!r} equals no route key")
        if "ThrottlingRateLimit" not in p.get("DefaultRouteSettings", {}):
            problems.append(f"{sid}: no default throttling")
        log_format = str(p.get("AccessLogSettings", {}).get("Format", ""))
        for banned in ("requestHeaders", "$context.identity", "$context.path", "requestBody"):
            if banned in log_format:
                problems.append(f"{sid}: access log format must not contain {banned}")
    apis = resources(tpl, "AWS::ApiGatewayV2::Api")
    if not apis:
        problems.append("no HTTP API")
    for api in apis.values():
        cors = props(api).get("CorsConfiguration", {})
        if "*" in json.dumps(cors.get("AllowOrigins")):
            problems.append("CORS origins contain a wildcard")
        if cors.get("AllowCredentials") is not False:
            problems.append("CORS must not allow credentials")
    pattern = tpl["Parameters"]["LocalDevOrigin"]["AllowedPattern"]
    for bad in ("*", "https://*", "http://*", "http://example.com"):
        if re.search(pattern, bad):
            problems.append(f"LocalDevOrigin pattern accepts {bad!r}")
    return problems


def resource_problems(owner: str, st: dict[str, Any]) -> list[str]:
    """Wildcard rules for the Resource of one statement."""
    problems: list[str] = []
    actions = as_list(st["Action"])
    for item in as_list(st.get("Resource", [])):
        text = sub_text(item)
        if is_sub_list(item):
            problems.append(f"{owner}: Resource uses the list form of Fn::Sub")
        if text == "*":
            if not all(a.startswith("xray:") for a in actions):
                problems.append(f"{owner}: Resource * on {actions}")
        elif (
            "*" in text
            and not any(f in text for f in TEMPORARY_WILDCARDS)
            and not LOG_STREAMS.search(text)
        ):
            problems.append(f"{owner}: wildcard resource {text!r} outside the allow-list")
    return problems


def check_roles(tpl: Template) -> list[str]:
    problems: list[str] = []
    stateful = {
        rid
        for rid, r in tpl["Resources"].items()
        if r["Type"] in ("AWS::KMS::Key", "AWS::DynamoDB::Table", "AWS::SNS::Topic")
        or r["Type"].startswith("AWS::SSM::")
    }
    for rid, role in resources(tpl, "AWS::IAM::Role").items():
        p = props(role)
        if refs(p) & stateful:
            problems.append(f"{rid}: role refers to {sorted(refs(p) & stateful)} (cycle risk)")
        if p.get("MaxSessionDuration", 3600) > 3600 or "PermissionsBoundary" not in p:
            problems.append(f"{rid}: needs MaxSessionDuration <= 3600 and a boundary")
        for arn in as_list(p.get("ManagedPolicyArns", [])):
            if rid not in MANAGED_POLICY_ROLES or not any(
                m in sub_text(arn) for m in MANAGED_POLICY_ROLES[rid]
            ):
                problems.append(f"{rid}: managed policy {sub_text(arn)!r} is not in the design")
    for rid, kind, document in policy_documents(tpl):
        for st in document_statements(document):
            actions = as_list(st["Action"])
            if kind == "trust":
                principal = st.get("Principal")
                allowed = TRUST_PRINCIPALS.get(rid, "lambda.amazonaws.com")
                if not isinstance(principal, dict) or as_list(principal.get("Service")) != [
                    allowed
                ]:
                    problems.append(f"{rid}: trust principal must be only {allowed}")
                continue
            if any("*" in a for a in actions):
                problems.append(f"{rid}: action wildcard in {actions}")
            problems.extend(resource_problems(rid, st))
            if any(a.startswith("dynamodb:") for a in actions):
                keys = st.get("Condition", {}).get("ForAllValues:StringLike", {})
                values = as_list(keys.get("dynamodb:LeadingKeys", []))
                if not values:
                    problems.append(f"{rid}: dynamodb statement without LeadingKeys")
                for value in values:
                    if not str(value).startswith(("USER#", "SONG#", "VOUCHER#")):
                        problems.append(f"{rid}: LeadingKeys value {value!r} is not a key prefix")
    return problems


def check_delete_role(tpl: Template) -> list[str]:
    role = tpl["Resources"].get("DeleteRole")
    if role is None:
        return ["no DeleteRole"]
    vouchers = 0
    problems: list[str] = []
    for st in statements(role):
        actions = as_list(st["Action"])
        if not any(a.startswith("dynamodb:") for a in actions):
            continue
        condition = st.get("Condition", {})
        keys = as_list(condition.get("ForAllValues:StringLike", {}).get("dynamodb:LeadingKeys", []))
        if keys and all(k.startswith("USER#") for k in keys):
            continue
        # Every other dynamodb statement (including a bare "*" key list) must be the voucher one.
        vouchers += 1
        if not keys or not all(k.startswith("VOUCHER#") for k in keys):
            problems.append(f"dynamodb statement with keys {keys}: only USER#* or VOUCHER#*")
        if actions != ["dynamodb:UpdateItem"]:
            problems.append("VOUCHER#* statement must allow only dynamodb:UpdateItem")
        attrs = condition.get("ForAllValues:StringEquals", {}).get("dynamodb:Attributes")
        if not attrs or "usedBy" not in attrs or not set(attrs) <= {"usedBy", "PK", "SK"}:
            problems.append("VOUCHER#* statement must limit attributes to usedBy and the keys")
    if vouchers != 1:
        problems.append(f"DeleteRole needs exactly one VOUCHER#* statement, found {vouchers}")
    return problems


def check_key(tpl: Template) -> list[str]:
    problems: list[str] = []
    keys = resources(tpl, "AWS::KMS::Key")
    if not keys:
        return ["no KMS key"]
    for kid, key in keys.items():
        p = props(key)
        if p.get("EnableKeyRotation") is not True:
            problems.append(f"{kid}: rotation must be on")
        missing = set(FUNCTION_ROLE_IDS) - set(key.get("DependsOn", []))
        if missing:
            problems.append(f"{kid}: DependsOn lacks {sorted(missing)}")
        for st in p["KeyPolicy"]["Statement"]:
            sid = st.get("Sid")
            principal = st["Principal"]
            actions = as_list(st["Action"])
            if principal == "*" or '"*"' in json.dumps(principal):
                problems.append(f"{kid}/{sid}: wildcard principal")
            if any(a in ("*", "kms:*") for a in actions):
                problems.append(f"{kid}/{sid}: action wildcard")
            condition = st.get("Condition", {}).get("StringEquals", {})
            if "Service" in principal:
                account = condition.get("aws:SourceAccount") == {"Ref": "AWS::AccountId"}
                if not account and "aws:SourceArn" not in json.dumps(st.get("Condition", {})):
                    problems.append(f"{kid}/{sid}: service principal without source condition")
            elif any(DATA_PLANE_ACTION.match(a) for a in actions):
                # Classified by content, not by Sid: data-plane actions need both conditions.
                via = sub_text(condition.get("kms:ViaService"))
                if via not in VIA_SERVICES:
                    problems.append(
                        f"{kid}/{sid}: kms:ViaService must be dynamodb or ssm of the Region"
                    )
                if condition.get("kms:CallerAccount") != {"Ref": "AWS::AccountId"}:
                    problems.append(f"{kid}/{sid}: kms:CallerAccount must be the account")
    return problems


def check_table(tpl: Template) -> list[str]:
    problems: list[str] = []
    for tid, table in resources(tpl, "AWS::DynamoDB::Table").items():
        p = props(table)
        ttl = p.get("TimeToLiveSpecification", {})
        if ttl.get("AttributeName") != "expiresAt" or ttl.get("Enabled") is not True:
            problems.append(f"{tid}: TTL must be expiresAt")
        pitr = p.get("PointInTimeRecoverySpecification", {})
        if pitr.get("PointInTimeRecoveryEnabled") is not True:
            problems.append(f"{tid}: PITR must be on")
        sse = p.get("SSESpecification", {})
        if sse.get("SSEEnabled") is not True or sse.get("SSEType") != "KMS":
            problems.append(f"{tid}: SSE with the CMK required")
        if p.get("BillingMode") != "PAY_PER_REQUEST" or p.get("GlobalSecondaryIndexes"):
            problems.append(f"{tid}: on demand and no GSI")
    return problems


def check_retain_policy(tpl: Template) -> list[str]:
    problems: list[str] = []
    for rid in ("DataKey", "DataTable", "UserPool"):
        res = tpl["Resources"][rid]
        for field in ("DeletionPolicy", "UpdateReplacePolicy"):
            if res.get(field) != {"Ref": "StatefulRetainPolicy"}:
                problems.append(f"{rid}: {field} must be Ref StatefulRetainPolicy")
    return problems


COGNITO_TAGS = {
    "team-owner": "nube-segura",
    "project-name": "typeoke",
    "app-name": "typeoke",
    "repo-name": "typeoke",
}
PASSWORD_POLICY = {
    "MinimumLength": 12,
    "RequireUppercase": True,
    "RequireLowercase": True,
    "RequireNumbers": True,
    "RequireSymbols": True,
    "TemporaryPasswordValidityDays": 7,
}
# Allow-lists: the only property keys each resource may have (a new key is a decision).
POOL_KEYS = {
    "UserPoolName",
    "UserPoolTier",
    "DeletionProtection",
    "UsernameAttributes",
    "AutoVerifiedAttributes",
    "Schema",
    "MfaConfiguration",
    "AdminCreateUserConfig",
    "Policies",
    "AccountRecoverySetting",
    "EmailConfiguration",
    "UserPoolTags",
}
CLIENT_KEYS = {
    "ClientName",
    "UserPoolId",
    "GenerateSecret",
    "ExplicitAuthFlows",
    "PreventUserExistenceErrors",
    "EnableTokenRevocation",
    "AuthSessionValidity",
    "AccessTokenValidity",
    "IdTokenValidity",
    "RefreshTokenValidity",
    "TokenValidityUnits",
}
POOL_SCHEMA = [{"Name": "email", "AttributeDataType": "String", "Required": True, "Mutable": True}]
COGNITO_TYPES_ALLOWED = {
    "AWS::Cognito::UserPool",
    "AWS::Cognito::UserPoolClient",
}


def check_cognito(tpl: Template) -> list[str]:
    """User pool, app client and JWT authorizer (task 2.1; SDR 3.2, COGDEF-01)."""
    problems: list[str] = []
    cognito_types = {r["Type"] for r in tpl["Resources"].values() if "::Cognito::" in r["Type"]}
    if cognito_types - COGNITO_TYPES_ALLOWED:
        problems.append(
            f"Cognito types outside the design: {sorted(cognito_types - COGNITO_TYPES_ALLOWED)}"
        )
    pools = resources(tpl, "AWS::Cognito::UserPool")
    clients = resources(tpl, "AWS::Cognito::UserPoolClient")
    if set(pools) != {"UserPool"} or set(clients) != {"UserPoolClient"}:
        return [*problems, "exactly one user pool (UserPool) and one app client (UserPoolClient)"]
    pool = pools["UserPool"]
    p = props(pool)
    if is_sub_list(p.get("UserPoolName")) or sub_text(p.get("UserPoolName")) != (
        "cgnp-useast2-typeoke-${Env}"
    ):
        problems.append("pool name must be cgnp-useast2-typeoke-${Env}")
    if p.get("UserPoolTier") != "LITE":
        problems.append("pool tier must be LITE")
    if p.get("DeletionProtection") != {"Fn::If": ["IsProd", "ACTIVE", "INACTIVE"]}:
        problems.append("DeletionProtection must be ACTIVE under IsProd and INACTIVE otherwise")
    for field in ("DeletionPolicy", "UpdateReplacePolicy"):
        if pool.get(field) != {"Ref": "StatefulRetainPolicy"}:
            problems.append(f"pool {field} must be Ref StatefulRetainPolicy")
    if p.get("AdminCreateUserConfig", {}).get("AllowAdminCreateUserOnly") is not True:
        problems.append("sign-up must be off (AllowAdminCreateUserOnly true)")
    if p.get("UsernameAttributes") != ["email"] or p.get("AutoVerifiedAttributes") != ["email"]:
        problems.append("e-mail must be the user name and the only auto-verified attribute")
    if p.get("Schema") != POOL_SCHEMA:
        problems.append(f"Schema must be exactly {POOL_SCHEMA}")
    if p.get("MfaConfiguration") != "OFF":
        problems.append("MFA must be OFF (A7)")
    policy = p.get("Policies", {}).get("PasswordPolicy", {})
    if policy != PASSWORD_POLICY:
        problems.append(f"password policy must be {PASSWORD_POLICY}")
    recovery = p.get("AccountRecoverySetting", {}).get("RecoveryMechanisms")
    if recovery != [{"Name": "verified_email", "Priority": 1}]:
        problems.append("account recovery must be verified_email only")
    if p.get("EmailConfiguration") != {"EmailSendingAccount": "COGNITO_DEFAULT"}:
        problems.append("e-mail sender must be the Cognito default")
    problems.extend(f"pool must not set {k}" for k in sorted(set(p) - POOL_KEYS))
    if p.get("AdminCreateUserConfig") != {"AllowAdminCreateUserOnly": True}:
        problems.append("AdminCreateUserConfig must be only AllowAdminCreateUserOnly true")
    if set(p.get("Policies", {})) != {"PasswordPolicy"}:
        problems.append("Policies must hold only PasswordPolicy")
    pool_tags = p.get("UserPoolTags", {})
    if {k: v for k, v in pool_tags.items() if k != "env-type"} != COGNITO_TAGS:
        problems.append("UserPoolTags must carry the four fixed mandatory tags")
    if pool_tags.get("env-type") != {"Ref": "Env"}:
        problems.append("UserPoolTags env-type must be Ref Env")
    for rid, res in {**clients, **resources(tpl, "AWS::ApiGatewayV2::Authorizer")}.items():
        if res.get("DeletionPolicy") or res.get("UpdateReplacePolicy"):
            problems.append(f"{rid}: carries a retain policy (only the pool is stateful)")
    c = props(clients["UserPoolClient"])
    if sub_text(c.get("ClientName")) != "cgnc-useast2-typeoke-web-${Env}":
        problems.append("client name must be cgnc-useast2-typeoke-web-${Env}")
    if c.get("UserPoolId") != {"Ref": "UserPool"}:
        problems.append("client must belong to UserPool")
    if c.get("GenerateSecret") is not False:
        problems.append("the app client is public: GenerateSecret false")
    flows = c.get("ExplicitAuthFlows")
    if not isinstance(flows, list) or sorted(flows) != [
        "ALLOW_REFRESH_TOKEN_AUTH",
        "ALLOW_USER_PASSWORD_AUTH",
    ]:
        problems.append("ExplicitAuthFlows must be exactly the password and refresh flows")
    if c.get("PreventUserExistenceErrors") != "ENABLED":
        problems.append("PreventUserExistenceErrors must be ENABLED")
    if c.get("EnableTokenRevocation") is not True:
        problems.append("token revocation must be on")
    if c.get("AuthSessionValidity") != 5:
        problems.append("AuthSessionValidity must be 5 minutes")
    expected_validity = {
        "AccessTokenValidity": 5,
        "IdTokenValidity": 5,
        "RefreshTokenValidity": 8,
    }
    for field, value in expected_validity.items():
        if c.get(field) != value:
            problems.append(f"{field} must be {value}")
    units = {"AccessToken": "minutes", "IdToken": "minutes", "RefreshToken": "hours"}
    if c.get("TokenValidityUnits") != units:
        problems.append(f"TokenValidityUnits must be {units}")
    problems.extend(f"client must not set {k}" for k in sorted(set(c) - CLIENT_KEYS))
    problems.extend(check_authorizer(tpl))
    return problems


def check_authorizer(tpl: Template) -> list[str]:
    problems: list[str] = []
    authorizers = resources(tpl, "AWS::ApiGatewayV2::Authorizer")
    if set(authorizers) != {"JwtAuthorizer"}:
        return ["exactly one authorizer (JwtAuthorizer)"]
    a = props(authorizers["JwtAuthorizer"])
    if a.get("ApiId") != {"Ref": "HttpApi"}:
        problems.append("authorizer must belong to HttpApi")
    if a.get("AuthorizerType") != "JWT":
        problems.append("authorizer type must be JWT")
    if sub_text(a.get("Name")) != "apiga-useast2-typeoke-jwt-${Env}":
        problems.append("authorizer name must be apiga-useast2-typeoke-jwt-${Env}")
    if a.get("IdentitySource") != ["$request.header.Authorization"]:
        problems.append("IdentitySource must be [$request.header.Authorization]")
    jwt = a.get("JwtConfiguration", {})
    issuer = sub_text(jwt.get("Issuer"))
    if issuer not in (
        "https://cognito-idp.${AWS::Region}.amazonaws.com/${UserPool}",
        "https://cognito-idp.us-east-2.amazonaws.com/${UserPool}",
    ) or not isinstance(jwt.get("Issuer"), dict):
        problems.append("issuer must be the Cognito issuer of the pool built with Fn::Sub")
    if jwt.get("Audience") != [{"Ref": "UserPoolClient"}]:
        problems.append("audience must be exactly the app client")
    for key in a:
        if key not in {"ApiId", "AuthorizerType", "Name", "IdentitySource", "JwtConfiguration"}:
            problems.append(f"authorizer must not set {key}")
    return problems


def check_cognito_delete_resource(tpl: Template) -> list[str]:
    """The delete role names the pool ARN by GetAtt, for the two Cognito actions only."""
    problems: list[str] = []
    found = 0
    for rid, role in resources(tpl, "AWS::IAM::Role").items():
        for st in statements(role):
            actions = as_list(st["Action"])
            if not any(a.startswith("cognito-idp:") for a in actions):
                continue
            found += 1
            if rid != "DeleteRole" or sorted(actions) != [
                "cognito-idp:AdminDeleteUser",
                "cognito-idp:AdminUserGlobalSignOut",
            ]:
                problems.append(f"{rid}: unexpected Cognito actions {actions}")
            if st.get("Resource") != {"Fn::GetAtt": ["UserPool", "Arn"]}:
                problems.append(f"{rid}: Cognito Resource must be GetAtt UserPool.Arn")
    if found != 1:
        problems.append(f"exactly one Cognito statement expected, found {found}")
    return problems


def check_temporary_wildcard(fragment: str) -> Checker:
    def check(tpl: Template) -> list[str]:
        return [
            f"{rid}: temporary wildcard {fragment}"
            for rid, role in resources(tpl, "AWS::IAM::Role").items()
            for st in statements(role)
            if any(fragment in sub_text(r) for r in as_list(st.get("Resource", [])))
        ]

    return check


CHECKERS: dict[str, Checker] = {
    "functions": check_functions,
    "integrations": check_integrations,
    "routes": check_routes,
    "permissions": check_permissions,
    "stage_and_cors": check_stage_and_cors,
    "roles": check_roles,
    "delete_role": check_delete_role,
    "key": check_key,
    "table": check_table,
    "retain_policy": check_retain_policy,
    "cognito": check_cognito,
    "cognito_delete_resource": check_cognito_delete_resource,
}


# ---------------------------------------------------------------- the real template


@pytest.fixture(name="tpl")
def tpl_fixture() -> Template:
    return load_template()


@pytest.mark.parametrize("name", sorted(CHECKERS))
def test_template_rule(tpl: Template, name: str) -> None:
    assert CHECKERS[name](tpl) == []


def test_no_scan_exception_in_the_template() -> None:
    assert "checkov" not in TEMPLATE_PATH.read_text(encoding="utf-8").lower()


def test_owner_is_matched_by_permission_set_and_the_deploy_role_can_use_the_table_key(
    tpl: Template,
) -> None:
    by_sid = {s["Sid"]: s for s in props(tpl["Resources"]["DataKey"])["KeyPolicy"]["Statement"]}
    assert "role/${DeployRoleName}" in json.dumps(by_sid["DataPlaneDynamoDb"]["Principal"])
    for sid in ("DataPlaneDynamoDbOwner", "DataPlaneDynamoDbOwnerGrants", "DataPlaneSsmOwner"):
        arn = sub_text(by_sid[sid]["Condition"]["ArnLike"]["aws:PrincipalArn"])
        assert arn.endswith(
            "sso.amazonaws.com/*AWSReservedSSO_${OwnerPermissionSetName}_????????????????"
        ), sid


def test_deploy_role_may_only_encrypt_the_youtube_key_through_ssm(tpl: Template) -> None:
    by_sid = {s["Sid"]: s for s in props(tpl["Resources"]["DataKey"])["KeyPolicy"]["Statement"]}
    statement = by_sid["DataPlaneSsmDeploy"]
    assert statement["Action"] == "kms:Encrypt"
    context = statement["Condition"]["StringEquals"]["kms:EncryptionContext:PARAMETER_ARN"]
    assert sub_text(context).endswith(":parameter/typeoke/${Env}/youtube/api-key")


def test_names_supplied_by_the_deployment_have_no_default(tpl: Template) -> None:
    for name in ("BoundaryPolicyName", "DeployRoleName", "OwnerPermissionSetName"):
        assert "Default" not in tpl["Parameters"][name], name


def test_absent_types_are_declared_pending(tpl: Template) -> None:
    """A checked type without resources must be listed with the task that adds it."""
    present = {r["Type"] for r in tpl["Resources"].values()}
    checked = {
        "AWS::Serverless::Function",
        "AWS::ApiGatewayV2::Integration",
        "AWS::ApiGatewayV2::Route",
        "AWS::Lambda::Permission",
        "AWS::ApiGatewayV2::Authorizer",
    }
    undeclared = {t for t in checked if t not in present and t not in PENDING_TYPES}
    assert not undeclared, f"types without resources and not pending: {sorted(undeclared)}"


def test_no_bedrock_profile_wildcard(tpl: Template) -> None:
    """The resolve role names its inference profile by GetAtt (review 002-1.4 M1)."""
    assert check_temporary_wildcard("application-inference-profile")(tpl) == []
    assert check_roles(tpl) == []


def test_no_cognito_pool_wildcard(tpl: Template) -> None:
    """The delete role names the pool by GetAtt: no ``userpool/*`` wildcard remains."""
    assert check_temporary_wildcard("userpool/*")(tpl) == []


# ---------------------------------------------------------------- synthetic templates


def with_good_api(tpl: Template) -> Template:
    """The real template plus one correct function, integration, route and permission."""
    out = copy.deepcopy(tpl)
    res = out["Resources"]
    # The real session routes are replaced by the synthetic finish route below.
    for real in ("SessionStartRoute", "SessionStartPermission", "SessionFinishRoute"):
        res.pop(real)
    res.pop("SessionFinishPermission")
    res["SessionFunction"] = {
        "Type": "AWS::Serverless::Function",
        "Properties": {
            "FunctionName": {"Fn::Sub": "fnc-useast2-typeoke-session-${Env}"},
            "Runtime": "python3.14",
            "Architectures": ["arm64"],
            "Timeout": 25,
            "Role": {"Fn::GetAtt": ["SessionRole", "Arn"]},
            "Environment": {
                "Variables": {
                    "VOUCHER_KEY_PARAM_NAME": "/typeoke/dev/voucher/hash-key",
                    "TABLE_NAME": {"Ref": "DataTable"},
                }
            },
        },
    }
    res["SessionFnLogGroup"] = {
        "Type": "AWS::Logs::LogGroup",
        "Properties": {
            "LogGroupName": {"Fn::Sub": "/aws/lambda/fnc-useast2-typeoke-session-${Env}"},
            "RetentionInDays": {"Ref": "LogRetentionDays"},
        },
    }
    res["SessionIntegration"] = {
        "Type": "AWS::ApiGatewayV2::Integration",
        "Properties": {
            "IntegrationType": "AWS_PROXY",
            "PayloadFormatVersion": "2.0",
            "TimeoutInMillis": 28000,
            "IntegrationUri": {"Fn::GetAtt": ["SessionFunction", "Arn"]},
        },
    }
    res["FinishRoute"] = {
        "Type": "AWS::ApiGatewayV2::Route",
        "Properties": {
            "RouteKey": "POST /v1/sessions/{sessionId}/finish",
            "AuthorizationType": "JWT",
            "AuthorizerId": {"Ref": "JwtAuthorizer"},
            "Target": {"Fn::Sub": "integrations/${SessionIntegration}"},
        },
    }
    res["FinishPermission"] = {
        "Type": "AWS::Lambda::Permission",
        "Properties": {
            "Action": "lambda:InvokeFunction",
            "FunctionName": {"Ref": "SessionFunction"},
            "Principal": "apigateway.amazonaws.com",
            "SourceArn": {"Fn::Sub": PERMISSION_SUB + "POST/v1/sessions/*/finish"},
        },
    }
    res["HttpApiStage"]["Properties"]["RouteSettings"] = {
        "POST /v1/sessions/{sessionId}/finish": {"ThrottlingRateLimit": 1}
    }
    return out


def test_good_api_resources_pass_every_checker(tpl: Template) -> None:
    good = with_good_api(tpl)
    for name in ("functions", "integrations", "routes", "permissions", "stage_and_cors"):
        assert CHECKERS[name](good) == [], name


def set_props(resource_id: str, **values: Any) -> Edit:
    def edit(res: dict[str, Any]) -> None:
        res[resource_id]["Properties"].update(values)

    return edit


BAD_RESOURCES = [
    (
        "permissions",
        set_props("FinishPermission", SourceArn={"Fn::Sub": PERMISSION_SUB[:-9] + "*/*/*"}),
    ),
    ("permissions", lambda r: r.pop("FinishPermission") and None),
    ("permissions", set_props("FinishPermission", FunctionName={"Ref": "OtherFunction"})),
    ("permissions", set_props("FinishPermission", Action="lambda:*")),
    ("routes", set_props("FinishRoute", RouteKey="ANY /v1/sessions")),
    ("routes", set_props("FinishRoute", RouteKey={"Fn::Sub": "ANY /v1/${Env}"})),
    ("routes", set_props("FinishRoute", RouteKey="GET /v1/{proxy+}")),
    ("routes", set_props("FinishRoute", RouteKey="GET $default")),
    ("routes", set_props("FinishRoute", RouteKey="OPTIONS /v1/me")),
    ("routes", set_props("FinishRoute", AuthorizationType="NONE")),
    ("routes", set_props("FinishRoute", AuthorizerId={"Ref": "OtherAuthorizer"})),
    ("routes", lambda r: r["FinishRoute"]["Properties"].pop("AuthorizerId") and None),
    ("integrations", set_props("SessionIntegration", TimeoutInMillis=25000)),
    ("integrations", set_props("SessionIntegration", TimeoutInMillis=31000)),
    ("functions", set_props("SessionFunction", Role={"Fn::GetAtt": ["ResolveRole", "Arn"]})),
    (
        "functions",
        set_props(
            "SessionFunction",
            Environment={"Variables": {"X": {"Fn::Sub": "https://${Env}.x/" + "A" * 40}}},
        ),
    ),
    ("functions", set_props("SessionFunction", Runtime="python3.13")),
    ("functions", set_props("SessionFunction", Architectures=["x86_64"])),
    ("stage_and_cors", set_props("HttpApiStage", AutoDeploy=False)),
    ("stage_and_cors", set_props("HttpApiStage", RouteSettings={"ANY /x": {}})),
]


@pytest.mark.parametrize(("checker", "edit"), BAD_RESOURCES)
def test_bad_resource_is_rejected(tpl: Template, checker: str, edit: Edit) -> None:
    bad = with_good_api(tpl)
    edit(bad["Resources"])
    assert CHECKERS[checker](bad) != []


def policy_statement(t: Template, role: str, index: int) -> dict[str, Any]:
    found: dict[str, Any] = t["Resources"][role]["Properties"]["Policies"][0]["PolicyDocument"][
        "Statement"
    ][index]
    return found


def key_statement(t: Template, index: int) -> dict[str, Any]:
    found: dict[str, Any] = t["Resources"]["DataKey"]["Properties"]["KeyPolicy"]["Statement"][index]
    return found


def bad_logs_wildcard(t: Template) -> None:
    policy_statement(t, "ResolveRole", 0)["Action"] = "logs:*"


def bad_table_arn(t: Template) -> None:
    policy_statement(t, "SessionRole", 1)["Resource"] = {"Fn::GetAtt": ["DataTable", "Arn"]}


def bad_resource_list(t: Template) -> None:
    policy_statement(t, "SessionRole", 1)["Resource"] = ["*"]


def bad_trailing_wildcard(t: Template) -> None:
    policy_statement(t, "SessionRole", 1)["Resource"] = {
        "Fn::Sub": "arn:${AWS::Partition}:dynamodb:${AWS::Region}:${AWS::AccountId}:table/*"
    }


def bad_managed_policy_arn(t: Template) -> None:
    t["Resources"]["ResolveRole"]["Properties"]["ManagedPolicyArns"] = [
        "arn:aws:iam::aws:policy/AdministratorAccess"
    ]


def bad_managed_policy_resource(t: Template) -> None:
    t["Resources"]["ExtraPolicy"] = {
        "Type": "AWS::IAM::ManagedPolicy",
        "Properties": {
            "PolicyDocument": {
                "Statement": [{"Effect": "Allow", "Action": "*", "Resource": "arn:aws:s3:::x"}]
            }
        },
    }


def bad_inline_policy_resource(t: Template) -> None:
    t["Resources"]["ExtraPolicy"] = {
        "Type": "AWS::IAM::Policy",
        "Properties": {
            "PolicyDocument": {
                "Statement": [{"Effect": "Allow", "Action": "s3:GetObject", "Resource": "*"}]
            }
        },
    }


def bad_trust_principal(t: Template) -> None:
    t["Resources"]["ResolveRole"]["Properties"]["AssumeRolePolicyDocument"]["Statement"][0][
        "Principal"
    ] = {"AWS": "*"}


def bad_leading_keys(t: Template) -> None:
    policy_statement(t, "SessionRole", 1)["Condition"]["ForAllValues:StringLike"][
        "dynamodb:LeadingKeys"
    ] = ["*"]


BAD_ROLES = [
    bad_logs_wildcard,
    bad_table_arn,
    bad_resource_list,
    bad_trailing_wildcard,
    bad_managed_policy_arn,
    bad_managed_policy_resource,
    bad_inline_policy_resource,
    bad_trust_principal,
    bad_leading_keys,
]


@pytest.mark.parametrize("edit", BAD_ROLES, ids=lambda f: f.__name__)
def test_bad_role_is_rejected(tpl: Template, edit: Callable[[Template], None]) -> None:
    bad = copy.deepcopy(tpl)
    edit(bad)
    assert check_roles(bad) != []


def bad_delete_extra_statement(t: Template) -> None:
    statements_list = t["Resources"]["DeleteRole"]["Properties"]["Policies"][0]["PolicyDocument"][
        "Statement"
    ]
    statements_list.append(
        {
            "Effect": "Allow",
            "Action": "dynamodb:DeleteItem",
            "Resource": "arn:aws:dynamodb:us-east-2:x:table/t",
            "Condition": {"ForAllValues:StringLike": {"dynamodb:LeadingKeys": ["*"]}},
        }
    )


def bad_delete_actions(t: Template) -> None:
    policy_statement(t, "DeleteRole", 2)["Action"] = ["dynamodb:UpdateItem", "dynamodb:DeleteItem"]


def bad_delete_attributes(t: Template) -> None:
    policy_statement(t, "DeleteRole", 2)["Condition"]["ForAllValues:StringEquals"][
        "dynamodb:Attributes"
    ] = ["usedBy", "plan"]


@pytest.mark.parametrize(
    "edit",
    [bad_delete_extra_statement, bad_delete_actions, bad_delete_attributes],
    ids=lambda f: f.__name__,
)
def test_bad_delete_role_is_rejected(tpl: Template, edit: Callable[[Template], None]) -> None:
    bad = copy.deepcopy(tpl)
    edit(bad)
    assert check_delete_role(bad) != []


def bad_key_principal(t: Template) -> None:
    key_statement(t, 1)["Principal"] = {"AWS": "*"}


def bad_key_condition_removed(t: Template) -> None:
    del key_statement(t, 1)["Condition"]


def bad_key_sid_renamed(t: Template) -> None:
    statement = key_statement(t, 1)
    statement["Sid"] = "Administration"
    del statement["Condition"]


def bad_key_via_wildcard(t: Template) -> None:
    key_statement(t, 1)["Condition"]["StringEquals"]["kms:ViaService"] = "*"


def bad_key_caller_account(t: Template) -> None:
    key_statement(t, 1)["Condition"]["StringEquals"]["kms:CallerAccount"] = "*"


def bad_key_depends_on(t: Template) -> None:
    t["Resources"]["DataKey"]["DependsOn"].remove("DeleteRole")


@pytest.mark.parametrize(
    "edit",
    [
        bad_key_principal,
        bad_key_condition_removed,
        bad_key_sid_renamed,
        bad_key_via_wildcard,
        bad_key_caller_account,
        bad_key_depends_on,
    ],
    ids=lambda f: f.__name__,
)
def test_bad_key_is_rejected(tpl: Template, edit: Callable[[Template], None]) -> None:
    bad = copy.deepcopy(tpl)
    edit(bad)
    assert check_key(bad) != []


def test_table_and_retain_mutations_are_rejected(tpl: Template) -> None:
    bad = copy.deepcopy(tpl)
    bad["Resources"]["DataTable"]["Properties"]["TimeToLiveSpecification"]["AttributeName"] = "x"
    assert check_table(bad) != []
    bad = copy.deepcopy(tpl)
    bad["Resources"]["DataKey"]["DeletionPolicy"] = "Delete"
    assert check_retain_policy(bad) != []


# ---------------------------------------------------------------- Cognito (task 2.1)


def cognito_edit(resource_id: str, **values: Any) -> Callable[[Template], None]:
    def edit(t: Template) -> None:
        t["Resources"][resource_id]["Properties"].update(values)

    return edit


def cognito_pop(resource_id: str, key: str) -> Callable[[Template], None]:
    def edit(t: Template) -> None:
        t["Resources"][resource_id]["Properties"].pop(key, None)

    return edit


def pool_nested(section: str, **values: Any) -> Callable[[Template], None]:
    def edit(t: Template) -> None:
        t["Resources"]["UserPool"]["Properties"][section].update(values)

    return edit


BAD_COGNITO: list[Callable[[Template], None]] = [
    pool_nested("AdminCreateUserConfig", AllowAdminCreateUserOnly=False),
    cognito_pop("UserPool", "AdminCreateUserConfig"),
    cognito_edit("UserPool", UsernameAttributes=["email", "phone_number"]),
    cognito_edit("UserPool", AliasAttributes=["preferred_username"]),
    cognito_edit("UserPool", MfaConfiguration="OPTIONAL"),
    cognito_edit("UserPool", UserPoolTier="ESSENTIALS"),
    cognito_edit("UserPool", UserPoolTier="PLUS"),
    cognito_edit("UserPool", DeletionProtection="ACTIVE"),
    cognito_edit("UserPool", DeletionProtection={"Fn::If": ["IsProd", "INACTIVE", "ACTIVE"]}),
    cognito_edit("UserPool", UserPoolName="cgnp-useast2-typeoke-prod"),
    cognito_edit("UserPool", LambdaConfig={"PreSignUp": "arn"}),
    cognito_edit(
        "UserPool",
        UserPoolName={"Fn::Sub": ["cgnp-useast2-typeoke-${Env}", {"Env": "prod"}]},
    ),
    cognito_edit(
        "UserPoolClient",
        ClientName={"Fn::Sub": ["cgnc-useast2-typeoke-web-${Env}", {"Env": "prod"}]},
    ),
    cognito_edit(
        "JwtAuthorizer",
        Name={"Fn::Sub": ["apiga-useast2-typeoke-jwt-${Env}", {"Env": "prod"}]},
    ),
    cognito_edit(
        "JwtAuthorizer",
        JwtConfiguration={
            "Issuer": {
                "Fn::Sub": [
                    "https://cognito-idp.${AWS::Region}.amazonaws.com/${UserPool}",
                    {"UserPool": "us-east-2_attacker"},
                ]
            },
            "Audience": [{"Ref": "UserPoolClient"}],
        },
    ),
    cognito_edit(
        "UserPool",
        Schema=[
            {"Name": "email", "AttributeDataType": "String", "Required": True, "Mutable": False}
        ],
    ),
    cognito_edit(
        "UserPool",
        Schema=[
            {"Name": "email", "AttributeDataType": "Number", "Required": True, "Mutable": True}
        ],
    ),
    cognito_edit("UserPool", UsernameConfiguration={"CaseSensitive": True}),
    pool_nested("Policies", SignInPolicy={"AllowedFirstAuthFactors": ["PASSWORD", "EMAIL_OTP"]}),
    cognito_edit(
        "UserPool", UserAttributeUpdateSettings={"AttributesRequireVerificationBeforeUpdate": []}
    ),
    pool_nested("AdminCreateUserConfig", UnusedAccountValidityDays=7),
    cognito_edit("UserPoolClient", WriteAttributes=["email"]),
    cognito_edit("UserPoolClient", ReadAttributes=["email"]),
    cognito_edit("UserPoolClient", EnablePropagateAdditionalUserContextData=True),
    cognito_edit("UserPoolClient", RefreshTokenRotation={"Feature": "DISABLED"}),
    cognito_edit("UserPool", UserPoolAddOns={"AdvancedSecurityMode": "ENFORCED"}),
    cognito_edit("UserPool", Schema=[{"Name": "email", "Required": False}]),
    cognito_edit("UserPool", Schema=[{"Name": "email", "Required": True}, {"Name": "custom"}]),
    cognito_edit(
        "UserPool",
        AccountRecoverySetting={"RecoveryMechanisms": [{"Name": "admin_only", "Priority": 1}]},
    ),
    cognito_edit(
        "UserPool",
        AccountRecoverySetting={
            "RecoveryMechanisms": [
                {"Name": "verified_email", "Priority": 1},
                {"Name": "verified_phone_number", "Priority": 2},
            ]
        },
    ),
    cognito_edit("UserPool", EmailConfiguration={"EmailSendingAccount": "DEVELOPER"}),
    cognito_edit("UserPool", UserPoolTags={"team-owner": "nube-segura"}),
    cognito_edit("UserPool", UserPoolTags={**COGNITO_TAGS, "env-type": "prod"}),
    pool_nested("Policies", PasswordPolicy={**PASSWORD_POLICY, "MinimumLength": 8}),
    pool_nested("Policies", PasswordPolicy={**PASSWORD_POLICY, "RequireSymbols": False}),
    pool_nested("Policies", PasswordPolicy={**PASSWORD_POLICY, "RequireUppercase": False}),
    pool_nested("Policies", PasswordPolicy={**PASSWORD_POLICY, "RequireLowercase": False}),
    pool_nested("Policies", PasswordPolicy={**PASSWORD_POLICY, "RequireNumbers": False}),
    pool_nested(
        "Policies", PasswordPolicy={**PASSWORD_POLICY, "TemporaryPasswordValidityDays": 30}
    ),
    cognito_edit("UserPoolClient", GenerateSecret=True),
    cognito_edit(
        "UserPoolClient",
        ExplicitAuthFlows=[
            "ALLOW_USER_PASSWORD_AUTH",
            "ALLOW_REFRESH_TOKEN_AUTH",
            "ALLOW_USER_SRP_AUTH",
        ],
    ),
    cognito_edit("UserPoolClient", ExplicitAuthFlows=["ALLOW_USER_PASSWORD_AUTH"]),
    cognito_pop("UserPoolClient", "ExplicitAuthFlows"),
    cognito_edit("UserPoolClient", PreventUserExistenceErrors="LEGACY"),
    cognito_pop("UserPoolClient", "PreventUserExistenceErrors"),
    cognito_edit("UserPoolClient", EnableTokenRevocation=False),
    cognito_pop("UserPoolClient", "EnableTokenRevocation"),
    cognito_edit("UserPoolClient", AuthSessionValidity=15),
    cognito_edit("UserPoolClient", AccessTokenValidity=60),
    cognito_edit("UserPoolClient", IdTokenValidity=60),
    cognito_edit("UserPoolClient", RefreshTokenValidity=30),
    cognito_edit(
        "UserPoolClient",
        TokenValidityUnits={"AccessToken": "hours", "IdToken": "minutes", "RefreshToken": "hours"},
    ),
    cognito_edit(
        "UserPoolClient",
        TokenValidityUnits={"AccessToken": "minutes", "IdToken": "minutes", "RefreshToken": "days"},
    ),
    cognito_pop("UserPoolClient", "TokenValidityUnits"),
    cognito_edit("UserPoolClient", RefreshTokenRotation={"Feature": "ENABLED"}),
    cognito_edit("UserPoolClient", AllowedOAuthFlowsUserPoolClient=True),
    cognito_edit("UserPoolClient", AllowedOAuthFlows=["code"]),
    cognito_edit("UserPoolClient", CallbackURLs=["https://example.test/"]),
    cognito_edit("UserPoolClient", SupportedIdentityProviders=["Google"]),
    cognito_edit("UserPoolClient", ClientName="cgnc-useast2-typeoke-web-prod"),
    cognito_edit("UserPoolClient", UserPoolId="us-east-2_other"),
    cognito_edit("JwtAuthorizer", AuthorizerType="REQUEST"),
    cognito_edit("JwtAuthorizer", IdentitySource=["$request.header.Other"]),
    cognito_edit("JwtAuthorizer", IdentitySource="$request.header.Authorization"),
    cognito_edit("JwtAuthorizer", Name="apiga-useast2-typeoke-jwt-prod"),
    cognito_edit(
        "JwtAuthorizer",
        JwtConfiguration={
            "Issuer": "https://cognito-idp.us-east-2.amazonaws.com/pool",
            "Audience": [{"Ref": "UserPoolClient"}],
        },
    ),
    cognito_edit(
        "JwtAuthorizer",
        JwtConfiguration={
            "Issuer": {"Fn::Sub": "https://cognito-idp.${AWS::Region}.amazonaws.com/${UserPool}"},
            "Audience": ["fixed-client-id"],
        },
    ),
    cognito_edit(
        "JwtAuthorizer",
        JwtConfiguration={
            "Issuer": {"Fn::Sub": "https://cognito-idp.${AWS::Region}.amazonaws.com/${UserPool}"},
            "Audience": [{"Ref": "UserPoolClient"}, "second"],
        },
    ),
    cognito_edit("JwtAuthorizer", AuthorizerResultTtlInSeconds=300),
    lambda t: t["Resources"].update(
        {"IdentityPool": {"Type": "AWS::Cognito::IdentityPool", "Properties": {}}}
    ),
    lambda t: t["Resources"].update(
        {"Domain": {"Type": "AWS::Cognito::UserPoolDomain", "Properties": {}}}
    ),
    lambda t: t["Resources"].update(
        {"Idp": {"Type": "AWS::Cognito::UserPoolIdentityProvider", "Properties": {}}}
    ),
    lambda t: t["Resources"]["UserPoolClient"].update({"DeletionPolicy": "Retain"}),
    lambda t: t["Resources"]["UserPool"].update({"DeletionPolicy": "Delete"}),
    lambda t: t["Resources"]["UserPool"].update({"UpdateReplacePolicy": "Delete"}),
    lambda t: t["Resources"].pop("JwtAuthorizer"),
]


@pytest.mark.parametrize("index", range(len(BAD_COGNITO)))
def test_bad_cognito_is_rejected(tpl: Template, index: int) -> None:
    bad = copy.deepcopy(tpl)
    BAD_COGNITO[index](bad)
    assert check_cognito(bad) != [] or check_retain_policy(bad) != []


def test_cognito_is_correct_in_the_real_template(tpl: Template) -> None:
    """Spot checks of values the generic checker compares as a whole, readable on failure."""
    pool = props(tpl["Resources"]["UserPool"])
    client = props(tpl["Resources"]["UserPoolClient"])
    assert pool["AdminCreateUserConfig"] == {"AllowAdminCreateUserOnly": True}
    assert client["ExplicitAuthFlows"] == ["ALLOW_USER_PASSWORD_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"]
    assert (client["AccessTokenValidity"], client["TokenValidityUnits"]["AccessToken"]) == (
        5,
        "minutes",
    )
    assert (client["RefreshTokenValidity"], client["TokenValidityUnits"]["RefreshToken"]) == (
        8,
        "hours",
    )
    auth = props(tpl["Resources"]["JwtAuthorizer"])
    assert auth["JwtConfiguration"]["Audience"] == [{"Ref": "UserPoolClient"}]
    assert {"UserPool", "UserPoolClient"} <= set(refs(auth))


def test_pool_tags_equal_the_stack_tags_of_samconfig(tpl: Template) -> None:
    """The pool carries its own copy of the five tags; it must agree with ``samconfig.toml``."""
    for env in ("dev", "prod"):
        expected = tags(env)
        pool_tags = props(tpl["Resources"]["UserPool"])["UserPoolTags"]
        assert {k: v for k, v in pool_tags.items() if k != "env-type"} == {
            k: v for k, v in expected.items() if k != "env-type"
        }
        assert pool_tags["env-type"] == {"Ref": "Env"}
        assert expected["env-type"] == env


def test_outputs_publish_pool_client_and_region(tpl: Template) -> None:
    out = tpl["Outputs"]
    assert out["UserPoolId"]["Value"] == {"Ref": "UserPool"}
    assert out["UserPoolClientId"]["Value"] == {"Ref": "UserPoolClient"}
    assert out["Region"]["Value"] == {"Ref": "AWS::Region"}
    assert not any(SECRET_NAME.search(k) for k in out)


def test_cognito_actions_are_scoped_to_the_pool(tpl: Template) -> None:
    assert check_cognito_delete_resource(tpl) == []
    wildcard = copy.deepcopy(tpl)
    statement = policy_statement(wildcard, "DeleteRole", 3)
    assert statement["Sid"] == "Cognito"
    statement["Resource"] = {
        "Fn::Sub": "arn:${AWS::Partition}:cognito-idp:${AWS::Region}:${AWS::AccountId}:userpool/*"
    }
    assert check_cognito_delete_resource(wildcard) != []
    assert check_roles(wildcard) != []
    extra = copy.deepcopy(tpl)
    policy_statement(extra, "DeleteRole", 3)["Action"].append("cognito-idp:AdminCreateUser")
    assert check_cognito_delete_resource(extra) != []


def test_pool_does_not_depend_on_roles_key_or_table(tpl: Template) -> None:
    """The delete role refers to the pool, so the pool must not lead back to the roles (cycle)."""
    leads_back = refs(tpl["Resources"]["UserPool"]) | refs(tpl["Resources"]["UserPoolClient"])
    assert not leads_back & (set(FUNCTION_ROLE_IDS) | {"DataKey", "DataTable"})


def test_secret_like_environment_variable_is_rejected(tpl: Template) -> None:
    bad = with_good_api(tpl)
    variables = bad["Resources"]["SessionFunction"]["Properties"]["Environment"]["Variables"]
    variables["YOUTUBE_API_KEY"] = "x"
    assert any("secret" in p for p in check_functions(bad))


# ---------------------------------------------------------------- samconfig


def load_samconfig() -> dict[str, Any]:
    with SAMCONFIG_PATH.open("rb") as handle:
        config: dict[str, Any] = tomllib.load(handle)
    return config


def overrides(env: str) -> dict[str, str]:
    raw = load_samconfig()[env]["deploy"]["parameters"]["parameter_overrides"]
    return dict(item.split("=", 1) for item in raw)


def effective(env: str) -> dict[str, str]:
    """Parameter values in force: template defaults under the overrides of ``samconfig.toml``."""
    params = load_template()["Parameters"]
    return {n: str(d["Default"]) for n, d in params.items() if "Default" in d} | overrides(env)


def tags(env: str) -> dict[str, str]:
    raw = load_samconfig()[env]["deploy"]["parameters"]["tags"]
    return dict(re.findall(r'([a-z-]+)="([^"]*)"', raw))


# Parameters without a default that the deployment supplies and samconfig does not hold.
EXTERNAL = {
    "dev": {"OwnerPermissionSetName", "BoundaryPolicyName", "DeployRoleName", "AlertEmail"},
    "prod": {
        "OwnerPermissionSetName",
        "BoundaryPolicyName",
        "DeployRoleName",
        "AlertEmail",
    },
}


def evaluate_rules(tpl: Template, values: dict[str, str]) -> list[str]:
    """Evaluate the Rules section (Fn::Equals, optionally under Fn::Not, over Ref and literals)."""

    def value(node: Any) -> str:
        if isinstance(node, dict) and "Ref" in node:
            return values[node["Ref"]]
        return str(node)

    def equals(node: dict[str, Any]) -> bool:
        if "Fn::Not" in node:
            return not equals(node["Fn::Not"][0])
        left, right = node["Fn::Equals"]
        return value(left) == value(right)

    failed: list[str] = []
    for name, rule in tpl["Rules"].items():
        if "RuleCondition" in rule and not equals(rule["RuleCondition"]):
            continue
        failed.extend(
            f"{name}: {a['AssertDescription']}"
            for a in rule["Assertions"]
            if not equals(a["Assert"])
        )
    return failed


@pytest.mark.parametrize("env", ["dev", "prod"])
def test_samconfig_agrees_with_template(tpl: Template, env: str) -> None:
    params = tpl["Parameters"]
    values = overrides(env)
    section = load_samconfig()[env]["deploy"]["parameters"]
    assert values["Env"] == env
    assert tags(env)["env-type"] == env
    assert section["stack_name"] == f"stk-useast2-typeoke-{env}"
    assert set(tags(env)) == {"team-owner", "project-name", "app-name", "repo-name", "env-type"}
    unknown = set(values) - set(params)
    assert not unknown, f"overrides for unknown parameters {sorted(unknown)}"
    for name, definition in params.items():
        if name not in values and "Default" not in definition:
            assert name in EXTERNAL[env], f"{env}: parameter {name} has no value and no default"
        if name in values and "AllowedValues" in definition:
            assert values[name] in [str(v) for v in definition["AllowedValues"]]
        if name in values and "AllowedPattern" in definition:
            assert re.search(definition["AllowedPattern"], values[name])
    full = {n: str(d["Default"]) for n, d in params.items() if "Default" in d} | values
    full |= {name: "" for name in EXTERNAL[env] if name not in full}
    # CONC-01: prod stays blocked by the Rules until samconfig sets a reserved concurrency.
    blocked = env == "prod" and "ResolveReservedConcurrency" not in values
    expected = [f"ProdSettings: {m}" for m in CONC_01_MESSAGES] if blocked else []
    # Blocker 10: prod stays refused until the owner writes ProdCostLimitsReviewed=yes.
    if env == "prod" and full["ProdCostLimitsReviewed"] != "yes":
        expected.append(f"ProdSettings: {COST_REVIEW_MESSAGE}")
    assert evaluate_rules(tpl, full) == expected


CONC_01_MESSAGE = "Prod needs a reserved concurrency for the resolve function (CONC-01 blocker)."
CONC_01_VOUCHER_MESSAGE = (
    "Prod needs a reserved concurrency for the voucher function (CONC-01 blocker)."
)
CONC_01_MESSAGES = [
    CONC_01_MESSAGE,
    CONC_01_VOUCHER_MESSAGE,
    *(
        f"Prod needs a reserved concurrency for the {name} function (CONC-01 blocker)."
        for name in ("session", "account", "delete")
    ),
]
COST_REVIEW_MESSAGE = (
    "Prod cost limits (BudgetAmount, Bedrock token thresholds, throttling, table ceilings) "
    "must be reviewed first (blocker 10)."
)
GUARD_MESSAGE = "Prod enforces the plan guard (GuardMode must be enforce)."


def test_prod_needs_a_reserved_concurrency_and_dev_does_not(tpl: Template) -> None:
    prod = {n: str(d["Default"]) for n, d in tpl["Parameters"].items() if "Default" in d}
    prod |= overrides("prod") | {"OwnerPermissionSetName": ""}
    cost = [COST_REVIEW_MESSAGE]
    assert evaluate_rules(tpl, prod) == [f"ProdSettings: {m}" for m in CONC_01_MESSAGES + cost]
    for count, name in enumerate(("Resolve", "Voucher", "Session", "Account", "Delete"), start=1):
        prod[f"{name}ReservedConcurrency"] = "10"
        remaining = CONC_01_MESSAGES[count:] + cost
        assert evaluate_rules(tpl, prod) == [f"ProdSettings: {m}" for m in remaining]
    # Blocker 10 accepts any reviewed value once the owner confirms it.
    prod["BudgetAmount"] = "250"
    assert evaluate_rules(tpl, prod) == [f"ProdSettings: {COST_REVIEW_MESSAGE}"]
    prod["ProdCostLimitsReviewed"] = "yes"
    assert evaluate_rules(tpl, prod) == []
    prod["GuardMode"] = "log-only"
    assert evaluate_rules(tpl, prod) == [f"ProdSettings: {GUARD_MESSAGE}"]
    dev = {n: str(d["Default"]) for n, d in tpl["Parameters"].items() if "Default" in d}
    dev |= overrides("dev") | {"OwnerPermissionSetName": ""}
    assert dev["ResolveReservedConcurrency"] == "0"
    assert dev["VoucherReservedConcurrency"] == "0"
    for name in ("Session", "Account", "Delete"):
        assert dev[f"{name}ReservedConcurrency"] == "0"
    assert evaluate_rules(tpl, dev) == []
    dev["GuardMode"] = "log-only"  # log-only stays possible outside prod
    assert evaluate_rules(tpl, dev) == []


def test_rules_reject_inconsistent_values(tpl: Template) -> None:
    defaults = {n: str(d["Default"]) for n, d in tpl["Parameters"].items() if "Default" in d}
    bad = defaults | overrides("prod") | {"StatefulRetainPolicy": "Delete"}
    assert evaluate_rules(tpl, bad) != []
    bad = defaults | overrides("dev") | {"LogRetentionDays": "90"}
    assert evaluate_rules(tpl, bad) != []


def test_web_errors_and_countries(tpl: Template) -> None:
    config = props(tpl["Resources"]["WebDistribution"])["DistributionConfig"]
    assert [e["ErrorCode"] for e in config["CustomErrorResponses"]] == [404]
    assert config["Restrictions"]["GeoRestriction"]["Locations"] == {"Ref": "AllowedCountries"}


def test_prod_cors_origins_are_https_only() -> None:
    """The distribution origin is https; prod takes no local development origin."""
    assert not effective("prod")["LocalDevOrigin"]
    assert "localhost" not in " ".join(overrides("prod").values())


def test_sub_list_form_is_never_read(tpl: Template) -> None:
    assert sub_text({"Fn::Sub": ["${A}", {"A": "x"}]}) == ""
    assert sub_text({"Fn::Sub": "${A}"}) == "${A}"
    bad = copy.deepcopy(tpl)
    policy_statement(bad, "ResolveRole", 1)["Resource"] = {
        "Fn::Sub": ["arn:aws:dynamodb:*:*:table/*", {}]
    }
    assert check_roles(bad) != []


# ---------------------------------------------------------------- resolve function (task 3.6)

BACKEND = ROOT / "src" / "backend"
RESOLVE_ENV = {
    "POWERTOOLS_SERVICE_NAME",
    "LOG_LEVEL",
    "TABLE_NAME",
    "USER_POOL_ID",
    "APP_CLIENT_ID",
    "BEDROCK_MODEL_ID",
    "BEDROCK_OUTPUT_MODE",
    "YOUTUBE_KEY_PARAM_NAME",
    "LRCLIB_KEY_PARAM_NAME",
    "LRCLIB_USER_AGENT",
}
# Variables that only Powertools reads; every other one is read by ``resolve_settings``.
POWERTOOLS_ONLY = {"POWERTOOLS_SERVICE_NAME", "LOG_LEVEL"}
FIVE_TAGS = {
    "team-owner": "nube-segura",
    "project-name": "typeoke",
    "app-name": "typeoke",
    "repo-name": "typeoke",
}
DESTINATION_MODELS = [
    "arn:${AWS::Partition}:bedrock:" + region + "::foundation-model/amazon.nova-micro-v1:0"
    for region in ("us-east-1", "us-east-2", "us-west-2")
]


def resolve_function(tpl: Template) -> dict[str, Any]:
    return props(tpl["Resources"]["ResolveFunction"])


def test_resolve_function_settings(tpl: Template) -> None:
    fn = tpl["Resources"]["ResolveFunction"]
    p = props(fn)
    assert sub_text(p["FunctionName"]) == "fnc-useast2-typeoke-resolve-${Env}"
    assert p["Handler"] == "services.resolve.handler.lambda_handler"
    assert (p["Runtime"], p["Architectures"]) == ("python3.14", ["arm64"])
    assert (p["MemorySize"], p["Timeout"]) == (256, 25)
    assert p["Role"] == {"Fn::GetAtt": ["ResolveRole", "Arn"]}
    assert "Events" not in p
    assert p["LoggingConfig"] == {"LogFormat": "JSON", "LogGroup": {"Ref": "ResolveLogGroup"}}
    assert p["Tracing"] == {"Fn::If": ["IsProd", "Active", "PassThrough"]}
    assert fn["Metadata"]["BuildMethod"] == "makefile"
    assert p["CodeUri"] == "src/backend/"
    # The integration answers 3 s after the function: the function always ends first.
    integration = props(tpl["Resources"]["ResolveIntegration"])
    assert integration["TimeoutInMillis"] == 28000 == (p["Timeout"] + 3) * 1000
    assert integration["IntegrationUri"] == {"Fn::GetAtt": ["ResolveFunction", "Arn"]}


def test_resolve_environment_matches_the_settings_code(
    tpl: Template, monkeypatch: pytest.MonkeyPatch
) -> None:
    from typeoke_core import settings

    variables = resolve_function(tpl)["Environment"]["Variables"]
    assert set(variables) == RESOLVE_ENV
    assert variables["POWERTOOLS_SERVICE_NAME"] == "typeoke"
    assert variables["LOG_LEVEL"] == {"Ref": "LogLevel"}
    assert variables["TABLE_NAME"] == {"Ref": "DataTable"}
    assert variables["USER_POOL_ID"] == {"Ref": "UserPool"}
    assert variables["APP_CLIENT_ID"] == {"Ref": "UserPoolClient"}
    assert variables["BEDROCK_MODEL_ID"] == {
        "Fn::GetAtt": ["ResolveInferenceProfile", "InferenceProfileArn"]
    }
    assert variables["BEDROCK_OUTPUT_MODE"] == {"Ref": "BedrockOutputMode"}
    assert variables["LRCLIB_USER_AGENT"] == {"Ref": "LrclibUserAgent"}
    # Parameter names, never values; the Env segment is substituted by the template.
    assert sub_text(variables["YOUTUBE_KEY_PARAM_NAME"]) == "/typeoke/${Env}/youtube/api-key"
    assert sub_text(variables["LRCLIB_KEY_PARAM_NAME"]) == "/typeoke/${Env}/lrclib/api-key"
    for name in variables:
        monkeypatch.setenv(name, "x")
    assert settings.resolve_settings().table_name == "x"
    # Every variable the code reads is in the template: removing any one fails closed.
    for name in sorted(RESOLVE_ENV - POWERTOOLS_ONLY):
        monkeypatch.delenv(name)
        with pytest.raises(settings.ConfigurationError, match=name):
            settings.resolve_settings()
        monkeypatch.setenv(name, "x")


def test_resolve_environment_holds_no_secret(tpl: Template) -> None:
    assert check_functions(tpl) == []
    for name, value in resolve_function(tpl)["Environment"]["Variables"].items():
        assert isinstance(value, (dict, str)), name
        if isinstance(value, str):
            assert value == "typeoke", name
        assert not is_sub_list(value), name


def test_resolve_role_invokes_only_the_profile_and_the_model(tpl: Template) -> None:
    by_sid = {s["Sid"]: s for s in statements(tpl["Resources"]["ResolveRole"])}
    profile = {"Fn::GetAtt": ["ResolveInferenceProfile", "InferenceProfileArn"]}
    assert by_sid["InvokeModel"]["Action"] == "bedrock:InvokeModel"
    assert by_sid["InvokeModel"]["Resource"] == profile
    destinations = by_sid["InvokeModelDestinations"]
    assert destinations["Action"] == "bedrock:InvokeModel"
    assert [sub_text(r) for r in destinations["Resource"]] == DESTINATION_MODELS
    assert destinations["Condition"] == {"StringEquals": {"bedrock:InferenceProfileArn": profile}}


def test_inference_profile(tpl: Template) -> None:
    res = tpl["Resources"]["ResolveInferenceProfile"]
    assert res["Type"] == "AWS::Bedrock::ApplicationInferenceProfile"
    p = props(res)
    assert sub_text(p["InferenceProfileName"]) == "bdrp-useast2-typeoke-resolve-${Env}"
    assert sub_text(p["ModelSource"]["CopyFrom"]) == (
        "arn:${AWS::Partition}:bedrock:${AWS::Region}:${AWS::AccountId}"
        ":inference-profile/us.amazon.nova-micro-v1:0"
    )
    tags_found = {t["Key"]: t["Value"] for t in p["Tags"]}
    assert {k: v for k, v in tags_found.items() if k != "env-type"} == FIVE_TAGS
    assert tags_found["env-type"] == {"Ref": "Env"}
    assert len(p["Tags"]) == 5


def test_output_mode_default_is_forced_tool_use(tpl: Template) -> None:
    mode = tpl["Parameters"]["BedrockOutputMode"]
    assert mode["Default"] == "tool"
    assert mode["AllowedValues"] == ["tool", "any", "text"]


def test_reserved_concurrency_is_absent_unless_a_value_is_set(tpl: Template) -> None:
    concurrency = tpl["Parameters"]["ResolveReservedConcurrency"]
    assert concurrency["Default"] == 0
    assert tpl["Conditions"]["HasResolveReservedConcurrency"] == {
        "Fn::Not": [{"Fn::Equals": [{"Ref": "ResolveReservedConcurrency"}, 0]}]
    }
    assert resolve_function(tpl)["ReservedConcurrentExecutions"] == {
        "Fn::If": [
            "HasResolveReservedConcurrency",
            {"Ref": "ResolveReservedConcurrency"},
            {"Ref": "AWS::NoValue"},
        ]
    }
    assert "ResolveReservedConcurrency" not in overrides("dev")
    # Prod has no value yet: the Rules refuse it (test_prod_needs_a_reserved_concurrency...).
    assert "ResolveReservedConcurrency" not in overrides("prod")


def test_voucher_reserved_concurrency_follows_the_resolve_pattern(tpl: Template) -> None:
    assert tpl["Parameters"]["VoucherReservedConcurrency"]["Default"] == 0
    assert tpl["Conditions"]["HasVoucherReservedConcurrency"] == {
        "Fn::Not": [{"Fn::Equals": [{"Ref": "VoucherReservedConcurrency"}, 0]}]
    }
    assert voucher_function(tpl)["ReservedConcurrentExecutions"] == {
        "Fn::If": [
            "HasVoucherReservedConcurrency",
            {"Ref": "VoucherReservedConcurrency"},
            {"Ref": "AWS::NoValue"},
        ]
    }
    assert "VoucherReservedConcurrency" not in overrides("dev")
    assert "VoucherReservedConcurrency" not in overrides("prod")  # Rules refuse prod until set
    assert "CKV_AWS_115" not in str(tpl["Resources"]["VoucherFunction"]["Metadata"])


def test_resolve_route_integration_permission_and_throttling(tpl: Template) -> None:
    route = props(tpl["Resources"]["ResolveRoute"])
    assert route["RouteKey"] == "POST /v1/songs/resolve"
    assert route["AuthorizationType"] == "JWT"
    assert route["AuthorizerId"] == {"Ref": "JwtAuthorizer"}
    assert route["Target"] == {"Fn::Sub": "integrations/${ResolveIntegration}"}
    permission = props(tpl["Resources"]["ResolvePermission"])
    assert permission["FunctionName"] == {"Ref": "ResolveFunction"}
    assert sub_text(permission["SourceArn"]) == (
        "arn:${AWS::Partition}:execute-api:${AWS::Region}:${AWS::AccountId}"
        ":${HttpApi}/$default/POST/v1/songs/resolve"
    )
    stage = tpl["Resources"]["HttpApiStage"]
    assert props(stage)["RouteSettings"]["POST /v1/songs/resolve"] == {
        "ThrottlingRateLimit": {"Ref": "ResolveRateLimit"},
        "ThrottlingBurstLimit": {"Ref": "ResolveBurstLimit"},
    }
    assert "ResolveRoute" in stage["DependsOn"]
    assert tpl["Parameters"]["ResolveRateLimit"]["Default"] == 1
    assert tpl["Parameters"]["ResolveBurstLimit"]["Default"] == 2
    for env in ("dev", "prod"):  # set per environment in samconfig.toml (review 3.6 L3)
        assert (effective(env)["ResolveRateLimit"], effective(env)["ResolveBurstLimit"]) == (
            "1",
            "2",
        )


def test_resolve_wiring_is_rejected_when_wrong(tpl: Template) -> None:
    wrong = copy.deepcopy(tpl)
    props(wrong["Resources"]["ResolvePermission"])["SourceArn"] = {
        "Fn::Sub": PERMISSION_SUB[:-9] + "*/*/*"
    }
    assert check_permissions(wrong) != []
    wrong = copy.deepcopy(tpl)
    props(wrong["Resources"]["ResolveIntegration"])["TimeoutInMillis"] = 25000
    assert check_integrations(wrong) != []
    wrong = copy.deepcopy(tpl)
    props(wrong["Resources"]["ResolveRoute"])["AuthorizationType"] = "NONE"
    assert check_routes(wrong) != []
    wrong = copy.deepcopy(tpl)
    resolve_function(wrong)["Environment"]["Variables"]["YOUTUBE_API_KEY"] = "x"
    assert check_functions(wrong) != []
    wrong = copy.deepcopy(tpl)
    statement = next(
        s for s in statements(wrong["Resources"]["ResolveRole"]) if s["Sid"] == "InvokeModel"
    )
    statement["Resource"] = [
        {
            "Fn::Sub": "arn:${AWS::Partition}:bedrock:${AWS::Region}:${AWS::AccountId}"
            ":application-inference-profile/*"
        }
    ]
    assert check_roles(wrong) != []
    assert check_temporary_wildcard("application-inference-profile")(wrong) != []


# ---------------------------------------------------------------- voucher function (task 4.3)

VOUCHER_ENV = {
    "POWERTOOLS_SERVICE_NAME",
    "LOG_LEVEL",
    "TABLE_NAME",
    "USER_POOL_ID",
    "APP_CLIENT_ID",
    "VOUCHER_KEY_PARAM_NAME",
    "GUARD_MODE",
}


def voucher_function(tpl: Template) -> dict[str, Any]:
    return props(tpl["Resources"]["VoucherFunction"])


def test_voucher_function_settings(tpl: Template) -> None:
    fn = tpl["Resources"]["VoucherFunction"]
    p = props(fn)
    assert sub_text(p["FunctionName"]) == "fnc-useast2-typeoke-voucher-${Env}"
    assert p["Handler"] == "services.voucher.handler.lambda_handler"
    assert (p["Runtime"], p["Architectures"]) == ("python3.14", ["arm64"])
    assert (p["MemorySize"], p["Timeout"]) == (256, 15)
    assert p["Role"] == {"Fn::GetAtt": ["VoucherRole", "Arn"]}
    assert "Events" not in p
    assert p["LoggingConfig"] == {"LogFormat": "JSON", "LogGroup": {"Ref": "VoucherLogGroup"}}
    assert p["Tracing"] == {"Fn::If": ["IsProd", "Active", "PassThrough"]}
    assert fn["Metadata"]["BuildMethod"] == "makefile"
    assert p["CodeUri"] == "src/backend/"
    integration = props(tpl["Resources"]["VoucherIntegration"])
    assert integration["TimeoutInMillis"] == 18000 == (p["Timeout"] + 3) * 1000
    assert integration["IntegrationUri"] == {"Fn::GetAtt": ["VoucherFunction", "Arn"]}
    assert (integration["IntegrationType"], integration["PayloadFormatVersion"]) == (
        "AWS_PROXY",
        "2.0",
    )


def test_voucher_environment_matches_the_settings_code(
    tpl: Template, monkeypatch: pytest.MonkeyPatch
) -> None:
    from typeoke_core import settings

    variables = voucher_function(tpl)["Environment"]["Variables"]
    assert set(variables) == VOUCHER_ENV
    assert variables["POWERTOOLS_SERVICE_NAME"] == "typeoke"
    assert variables["LOG_LEVEL"] == {"Ref": "LogLevel"}
    assert variables["TABLE_NAME"] == {"Ref": "DataTable"}
    assert variables["USER_POOL_ID"] == {"Ref": "UserPool"}
    assert variables["APP_CLIENT_ID"] == {"Ref": "UserPoolClient"}
    assert variables["GUARD_MODE"] == {"Ref": "GuardMode"}
    # A parameter name, never a value; the Env segment is substituted by the template.
    assert sub_text(variables["VOUCHER_KEY_PARAM_NAME"]) == "/typeoke/${Env}/voucher/hash-key"
    for name, value in variables.items():
        assert isinstance(value, (dict, str)), name
        assert not is_sub_list(value), name
        monkeypatch.setenv(name, "enforce" if name == "GUARD_MODE" else "x")
    assert settings.voucher_settings().table_name == "x"
    for name in sorted(VOUCHER_ENV - POWERTOOLS_ONLY):
        monkeypatch.delenv(name)
        with pytest.raises(settings.ConfigurationError, match=name):
            settings.voucher_settings()
        monkeypatch.setenv(name, "enforce" if name == "GUARD_MODE" else "x")
    assert check_functions(tpl) == []


def test_voucher_role_actions_and_resources_are_exact(tpl: Template) -> None:
    role = tpl["Resources"]["VoucherRole"]
    by_sid = {s["Sid"]: s for s in statements(role)}
    assert set(by_sid) == {"Logs", "Table", "TableUserWrite", "Secrets", "Tracing"}
    table = by_sid["Table"]
    assert as_list(by_sid["TableUserWrite"]["Action"]) == ["dynamodb:PutItem"]
    assert set(table["Action"]) == {
        "dynamodb:GetItem",
        "dynamodb:UpdateItem",
    }
    assert sub_text(table["Resource"]) == (
        "arn:${AWS::Partition}:dynamodb:${AWS::Region}:${AWS::AccountId}"
        ":table/tb-useast2-typeoke-data-${Env}"
    )
    assert table["Condition"] == {
        "ForAllValues:StringLike": {"dynamodb:LeadingKeys": ["USER#*", "VOUCHER#*"]}
    }
    secrets = by_sid["Secrets"]
    assert secrets["Action"] == "ssm:GetParameter"
    assert sub_text(secrets["Resource"]) == (
        "arn:${AWS::Partition}:ssm:${AWS::Region}:${AWS::AccountId}"
        ":parameter/typeoke/${Env}/voucher/hash-key"
    )
    assert set(as_list(by_sid["Logs"]["Action"])) == {"logs:CreateLogStream", "logs:PutLogEvents"}
    for statement in statements(role):
        actions = as_list(statement["Action"])
        assert not any(a.endswith("*") for a in actions), statement["Sid"]
        assert not any(
            a
            in (
                "dynamodb:Query",
                "dynamodb:Scan",
                "dynamodb:DeleteItem",
                "cloudwatch:PutMetricData",
            )
            for a in actions
        ), statement["Sid"]
    assert check_roles(tpl) == []


def test_voucher_route_integration_permission_and_throttling(tpl: Template) -> None:
    route = props(tpl["Resources"]["VoucherRoute"])
    assert route["RouteKey"] == "POST /v1/me/vouchers"
    assert route["AuthorizationType"] == "JWT"
    assert route["AuthorizerId"] == {"Ref": "JwtAuthorizer"}
    assert route["Target"] == {"Fn::Sub": "integrations/${VoucherIntegration}"}
    permission = props(tpl["Resources"]["VoucherPermission"])
    assert permission["FunctionName"] == {"Ref": "VoucherFunction"}
    assert sub_text(permission["SourceArn"]) == (
        "arn:${AWS::Partition}:execute-api:${AWS::Region}:${AWS::AccountId}"
        ":${HttpApi}/$default/POST/v1/me/vouchers"
    )
    stage = tpl["Resources"]["HttpApiStage"]
    assert props(stage)["RouteSettings"]["POST /v1/me/vouchers"] == {
        "ThrottlingRateLimit": {"Ref": "VoucherRateLimit"},
        "ThrottlingBurstLimit": {"Ref": "VoucherBurstLimit"},
    }
    assert "VoucherRoute" in stage["DependsOn"]
    # Rate 1 request per second, burst 2 (same order as the resolve parameters).
    assert tpl["Parameters"]["VoucherRateLimit"]["Default"] == 1
    assert tpl["Parameters"]["VoucherBurstLimit"]["Default"] == 2
    for checker in (check_integrations, check_routes, check_permissions, check_stage_and_cors):
        assert checker(tpl) == []


def test_voucher_wiring_is_rejected_when_wrong(tpl: Template) -> None:
    wrong = copy.deepcopy(tpl)
    props(wrong["Resources"]["VoucherPermission"])["SourceArn"] = {
        "Fn::Sub": PERMISSION_SUB[:-9] + "*/*/*"
    }
    assert check_permissions(wrong) != []
    wrong = copy.deepcopy(tpl)
    props(wrong["Resources"]["VoucherIntegration"])["TimeoutInMillis"] = 15000
    assert check_integrations(wrong) != []
    wrong = copy.deepcopy(tpl)
    props(wrong["Resources"]["VoucherRoute"])["AuthorizationType"] = "NONE"
    assert check_routes(wrong) != []
    wrong = copy.deepcopy(tpl)
    voucher_function(wrong)["Environment"]["Variables"]["VOUCHER_HASH_KEY"] = "x"
    assert check_functions(wrong) != []
    wrong = copy.deepcopy(tpl)
    props(wrong["Resources"]["HttpApiStage"])["RouteSettings"]["POST /v1/me/other"] = {}
    assert check_stage_and_cors(wrong) != []


def test_template_has_no_dependency_cycle(tpl: Template) -> None:
    """Resources point to each other through refs and DependsOn; no path leads back."""
    resource_ids = set(tpl["Resources"])
    edges = {
        rid: (refs(res) & resource_ids) | set(as_list(res.get("DependsOn", [])))
        for rid, res in tpl["Resources"].items()
    }
    done: set[str] = set()

    def visit(node: str, path: tuple[str, ...]) -> None:
        assert node not in path, f"cycle: {' -> '.join((*path, node))}"
        if node in done:
            return
        for target in sorted(edges[node]):
            visit(target, (*path, node))
        done.add(node)

    for rid in sorted(edges):
        visit(rid, ())
    assert "ResolveRole" in edges["ResolveFunction"]
    assert "ResolveInferenceProfile" in edges["ResolveRole"]
    assert not edges["ResolveInferenceProfile"]


# ---------------------------------------------------------------- packaging (task 3.6)

FORBIDDEN_PARTS = {"tests", ".venv", "__pycache__", ".git", ".mypy_cache", ".pytest_cache"}


def packaging_problems(artifact: Path) -> list[str]:
    """Problems of a built artifact: only the two code packages, no test or environment content."""
    problems: list[str] = []
    top = {p.name for p in artifact.iterdir()}
    if top != {"typeoke_core", "services"}:
        problems.append(
            f"artifact root must hold only typeoke_core and services, found {sorted(top)}"
        )
    for path in artifact.rglob("*"):
        parts = set(path.relative_to(artifact).parts)
        if parts & FORBIDDEN_PARTS:
            problems.append(f"forbidden content: {path.relative_to(artifact).as_posix()}")
        if path.suffix in (".pyc", ".toml", ".lock") or path.name.startswith("test_"):
            problems.append(f"forbidden file: {path.relative_to(artifact).as_posix()}")
    return problems


def run_make(*arguments: str) -> subprocess.CompletedProcess[str]:
    make = shutil.which("make")
    if make is None:
        pytest.fail("make is required to test the packaging step (the SAM build runs it)")
    return subprocess.run(
        [make, "-C", str(BACKEND), *arguments],
        capture_output=True,
        text=True,
        check=False,
        timeout=60,
    )


def build_artifact(target: Path) -> subprocess.CompletedProcess[str]:
    """The sources step of the build (the dependency install needs the network and is not run)."""
    return run_make("package-sources", f"ARTIFACTS_DIR={target}")


def test_build_targets_install_the_locked_dependencies_with_no_switch(tpl: Template) -> None:
    """Each ``build-<function>`` target ends in the hash-verified install; no variable skips it."""
    makefile = (BACKEND / "Makefile").read_text(encoding="utf-8")
    assert "SKIP_DEPS" not in makefile
    assert "--no-hashes" not in makefile
    assert "--require-hashes" in makefile
    for fid in resources(tpl, "AWS::Serverless::Function"):
        variants: list[list[str]] = [[], ["SKIP_DEPS=1"]]
        for variables in variants:
            result = run_make("-n", f"build-{fid}", "ARTIFACTS_DIR=/x", *variables)
            assert result.returncode == 0, (fid, result.stderr)
            lines = result.stdout.splitlines()
            assert any("cp -r typeoke_core services" in line for line in lines), fid
            assert any("uv pip install" in line and "--require-hashes" in line for line in lines)
            assert any("uv export --frozen --no-dev --no-emit-project" in line for line in lines)


def test_every_function_is_packaged_from_the_backend_without_tests_or_venv(
    tpl: Template, tmp_path: Path
) -> None:
    functions = resources(tpl, "AWS::Serverless::Function")
    assert "ResolveFunction" in functions
    for fid, fn in functions.items():
        assert fn["Metadata"]["BuildMethod"] == "makefile", fid
        assert props(fn)["CodeUri"] == "src/backend/", fid
        artifact = tmp_path / fid
        result = build_artifact(artifact)
        assert result.returncode == 0, result.stderr
        assert packaging_problems(artifact) == [], fid
        handler = props(fn)["Handler"]
        module, _, name = handler.rpartition(".")
        source = (artifact / (module.replace(".", "/") + ".py")).read_text(encoding="utf-8")
        assert f"def {name}(" in source, fid
        assert (artifact / "typeoke_core" / "limits.json").is_file()
        assert (artifact / "typeoke_core" / "schemas").is_dir()


def test_backend_tests_and_environment_exist_but_stay_out_of_the_artifact(tmp_path: Path) -> None:
    """The source folder holds tests/ (and usually .venv/): the artifact must still not."""
    assert (BACKEND / "tests").is_dir()
    artifact = tmp_path / "resolve"
    assert build_artifact(artifact).returncode == 0
    assert not (artifact / "tests").exists()
    assert not (artifact / ".venv").exists()
    assert not list(artifact.rglob("test_*.py"))
    assert not list(artifact.rglob("__pycache__"))


def test_packaging_check_rejects_tests_and_environment(tmp_path: Path) -> None:
    artifact = tmp_path / "bad"
    for folder in ("typeoke_core", "services", "tests", ".venv/lib", "typeoke_core/__pycache__"):
        (artifact / folder).mkdir(parents=True)
    (artifact / "services" / "test_x.py").write_text("", encoding="utf-8")
    problems = packaging_problems(artifact)
    assert any("root" in p for p in problems)
    assert any("tests" in p for p in problems)
    assert any(".venv" in p for p in problems)
    assert any("__pycache__" in p for p in problems)
    assert any("test_x.py" in p for p in problems)


# ------------------------------------------------ session, account, delete (task 5.6)

SESSION_ENV = {
    "POWERTOOLS_SERVICE_NAME",
    "LOG_LEVEL",
    "TABLE_NAME",
    "USER_POOL_ID",
    "APP_CLIENT_ID",
    "GUARD_MODE",
    "MAX_PLAN_DAILY_SESSIONS",
}
ACCOUNT_ENV = SESSION_ENV - {"GUARD_MODE"}
DELETE_ENV = ACCOUNT_ENV - {"MAX_PLAN_DAILY_SESSIONS"}
TABLE_ARN_SUB = (
    "arn:${AWS::Partition}:dynamodb:${AWS::Region}:${AWS::AccountId}"
    ":table/tb-useast2-typeoke-data-${Env}"
)
# function id -> (memory, timeout, handler module, environment, routes)
NEW_FUNCTIONS: dict[str, tuple[int, int, str, set[str], dict[str, str]]] = {
    "Session": (
        1024,
        25,
        "services.session.handler",
        SESSION_ENV,
        {
            "SessionStartRoute": "POST /v1/sessions",
            "SessionFinishRoute": "POST /v1/sessions/{sessionId}/finish",
        },
    ),
    "Account": (
        256,
        15,
        "services.account.handler",
        ACCOUNT_ENV,
        {"AccountMeRoute": "GET /v1/me", "AccountPlaysRoute": "GET /v1/me/plays"},
    ),
    "Delete": (
        256,
        18,
        "services.delete.handler",
        DELETE_ENV,
        {"DeleteAccountRoute": "DELETE /v1/me"},
    ),
}


@pytest.mark.parametrize("fid", sorted(NEW_FUNCTIONS))
def test_new_function_settings_environment_and_routes(tpl: Template, fid: str) -> None:
    memory, timeout, module, env, routes = NEW_FUNCTIONS[fid]
    p = props(tpl["Resources"][f"{fid}Function"])
    name = fid.lower()
    assert sub_text(p["FunctionName"]) == f"fnc-useast2-typeoke-{name}-${{Env}}"
    assert p["Handler"] == f"{module}.lambda_handler"
    assert (p["MemorySize"], p["Timeout"]) == (memory, timeout)
    assert p["Role"] == {"Fn::GetAtt": [f"{fid}Role", "Arn"]}
    assert "Events" not in p
    assert p["LoggingConfig"] == {"LogFormat": "JSON", "LogGroup": {"Ref": f"{fid}LogGroup"}}
    assert p["Tracing"] == {"Fn::If": ["IsProd", "Active", "PassThrough"]}
    variables = p["Environment"]["Variables"]
    assert set(variables) == env
    assert variables["TABLE_NAME"] == {"Ref": "DataTable"}
    assert variables["USER_POOL_ID"] == {"Ref": "UserPool"}
    assert variables["APP_CLIENT_ID"] == {"Ref": "UserPoolClient"}
    if "GUARD_MODE" in env:
        assert variables["GUARD_MODE"] == {"Ref": "GuardMode"}
    if "MAX_PLAN_DAILY_SESSIONS" in env:
        assert variables["MAX_PLAN_DAILY_SESSIONS"] == {"Ref": "MaxPlanDailySessions"}
    integration = props(tpl["Resources"][f"{fid}Integration"])
    assert integration["TimeoutInMillis"] in ((timeout + 2) * 1000, (timeout + 3) * 1000)
    assert integration["IntegrationUri"] == {"Fn::GetAtt": [f"{fid}Function", "Arn"]}
    for rid, key in routes.items():
        route = props(tpl["Resources"][rid])
        assert route["RouteKey"] == key
        assert route["AuthorizationType"] == "JWT"
        assert route["AuthorizerId"] == {"Ref": "JwtAuthorizer"}
        assert route["Target"] == {"Fn::Sub": f"integrations/${{{fid}Integration}}"}
        permission = props(tpl["Resources"][rid.replace("Route", "Permission")])
        assert permission["FunctionName"] == {"Ref": f"{fid}Function"}
        method, path = key.split(" ", 1)
        signature = method + re.sub(r"\{[A-Za-z]+\}", "*", path)
        assert sub_text(permission["SourceArn"]) == (
            "arn:${AWS::Partition}:execute-api:${AWS::Region}:${AWS::AccountId}"
            f":${{HttpApi}}/$default/{signature}"
        )
    assert check_functions(tpl) == []


def test_new_function_environments_match_the_settings_code(
    tpl: Template, monkeypatch: pytest.MonkeyPatch
) -> None:
    from typeoke_core import settings

    loaders = {
        "Session": settings.session_settings,
        "Account": settings.account_settings,
        "Delete": settings.common_settings,
    }
    for fid, loader in loaders.items():
        variables = props(tpl["Resources"][f"{fid}Function"])["Environment"]["Variables"]
        for name in variables:
            monkeypatch.setenv(name, "enforce" if name == "GUARD_MODE" else "5")
        loader()
        for name in sorted(set(variables) - POWERTOOLS_ONLY):
            monkeypatch.delenv(name)
            with pytest.raises(settings.ConfigurationError, match=name):
                loader()
            monkeypatch.setenv(name, "enforce" if name == "GUARD_MODE" else "5")


def test_seven_routes_seven_permissions_five_functions(tpl: Template) -> None:
    keys = sorted(route_key(r) for r in resources(tpl, "AWS::ApiGatewayV2::Route").values())
    assert keys == sorted(
        [
            "POST /v1/songs/resolve",
            "POST /v1/sessions",
            "POST /v1/sessions/{sessionId}/finish",
            "GET /v1/me",
            "GET /v1/me/plays",
            "POST /v1/me/vouchers",
            "DELETE /v1/me",
        ]
    )
    assert len(resources(tpl, "AWS::Lambda::Permission")) == 7
    assert len(resources(tpl, "AWS::ApiGatewayV2::Integration")) == 5
    for checker in (check_integrations, check_routes, check_permissions, check_stage_and_cors):
        assert checker(tpl) == []
    # "*" appears in a permission only in place of {sessionId}.
    stars = [
        sub_text(props(p)["SourceArn"])
        for p in resources(tpl, "AWS::Lambda::Permission").values()
        if "*" in sub_text(props(p)["SourceArn"])
    ]
    assert [s.rsplit("$default/", 1)[1] for s in stars] == ["POST/v1/sessions/*/finish"]


def test_timeout_rule_holds_for_all_five_functions(tpl: Template) -> None:
    """Integration = function timeout + 2 to 3 s, never above 30 s (FN-TIMEOUT-01)."""
    functions = resources(tpl, "AWS::Serverless::Function")
    assert len(functions) == 5
    expected = {"Resolve": (25, 28000), "Session": (25, 28000), "Account": (15, 18000)}
    expected |= {"Voucher": (15, 18000), "Delete": (18, 20000)}
    for fid, (timeout, integration_ms) in expected.items():
        assert props(functions[f"{fid}Function"])["Timeout"] == timeout, fid
        assert props(tpl["Resources"][f"{fid}Integration"])["TimeoutInMillis"] == integration_ms
    assert check_integrations(tpl) == []


def test_session_role_reads_song_items_but_writes_only_user_items(tpl: Template) -> None:
    role = tpl["Resources"]["SessionRole"]
    by_sid = {s["Sid"]: s for s in statements(role)}
    assert set(by_sid) == {"Logs", "TableRead", "TableWrite", "Tracing"}
    read, write = by_sid["TableRead"], by_sid["TableWrite"]
    assert as_list(read["Action"]) == ["dynamodb:GetItem"]
    assert set(write["Action"]) == {"dynamodb:PutItem", "dynamodb:UpdateItem"}
    for statement in (read, write):
        assert sub_text(statement["Resource"]) == TABLE_ARN_SUB
    assert read["Condition"] == {
        "ForAllValues:StringLike": {"dynamodb:LeadingKeys": ["USER#*", "SONG#*"]}
    }
    assert write["Condition"] == {"ForAllValues:StringLike": {"dynamodb:LeadingKeys": ["USER#*"]}}


def test_account_role_is_read_only(tpl: Template) -> None:
    role = tpl["Resources"]["AccountRole"]
    by_sid = {s["Sid"]: s for s in statements(role)}
    assert set(by_sid) == {"Logs", "Table", "Tracing"}
    assert set(by_sid["Table"]["Action"]) == {"dynamodb:GetItem", "dynamodb:Query"}
    assert by_sid["Table"]["Condition"] == {
        "ForAllValues:StringLike": {"dynamodb:LeadingKeys": ["USER#*"]}
    }
    for statement in statements(role):
        assert not any("cloudwatch" in a for a in as_list(statement["Action"]))


def test_delete_role_is_unchanged_by_the_wiring(tpl: Template) -> None:
    by_sid = {s["Sid"]: s for s in statements(tpl["Resources"]["DeleteRole"])}
    assert set(by_sid) == {"Logs", "TableUser", "TableVoucherUsedBy", "Cognito", "Tracing"}
    assert set(by_sid["TableUser"]["Action"]) == {
        "dynamodb:PutItem",
        "dynamodb:Query",
        "dynamodb:DeleteItem",
        "dynamodb:BatchWriteItem",
    }
    voucher = by_sid["TableVoucherUsedBy"]
    assert voucher["Action"] == "dynamodb:UpdateItem"
    assert voucher["Condition"]["ForAllValues:StringEquals"] == {
        "dynamodb:Attributes": ["usedBy", "PK", "SK"]
    }
    assert set(by_sid["Cognito"]["Action"]) == {
        "cognito-idp:AdminUserGlobalSignOut",
        "cognito-idp:AdminDeleteUser",
    }
    assert by_sid["Cognito"]["Resource"] == {"Fn::GetAtt": ["UserPool", "Arn"]}


def test_delete_route_is_throttled_one_per_second_burst_two(tpl: Template) -> None:
    stage = tpl["Resources"]["HttpApiStage"]
    assert props(stage)["RouteSettings"]["DELETE /v1/me"] == {
        "ThrottlingRateLimit": {"Ref": "DeleteRateLimit"},
        "ThrottlingBurstLimit": {"Ref": "DeleteBurstLimit"},
    }
    assert "DeleteAccountRoute" in stage["DependsOn"]
    assert tpl["Parameters"]["DeleteRateLimit"]["Default"] == 1
    assert tpl["Parameters"]["DeleteBurstLimit"]["Default"] == 2


PLAY_ROUTE_KEYS = (
    "POST /v1/sessions",
    "POST /v1/sessions/{sessionId}/finish",
    "GET /v1/me",
    "GET /v1/me/plays",
)


def effective_route_limits(tpl: Template, env: str) -> dict[str, tuple[int, int]]:
    """Rate and burst of every route of the API for one environment (THROTTLE-01).

    HTTP API throttling is per route: a route without its own RouteSettings entry gets the
    DefaultRouteSettings values; there is no aggregate limit for the stage.
    """
    values = {
        name: definition["Default"]
        for name, definition in tpl["Parameters"].items()
        if "Default" in definition
    }
    values.update({k: int(v) if v.isdigit() else v for k, v in overrides(env).items()})

    def resolve(node: Any) -> int:
        return int(values[node["Ref"]]) if isinstance(node, dict) else int(node)

    stage = props(tpl["Resources"]["HttpApiStage"])
    default = stage["DefaultRouteSettings"]
    settings = stage.get("RouteSettings", {})
    limits: dict[str, tuple[int, int]] = {}
    for route in resources(tpl, "AWS::ApiGatewayV2::Route").values():
        entry = settings.get(route_key(route), default)
        limits[route_key(route)] = (
            resolve(entry["ThrottlingRateLimit"]),
            resolve(entry["ThrottlingBurstLimit"]),
        )
    return limits


def test_every_route_has_an_explicit_or_default_limit(tpl: Template) -> None:
    stage = props(tpl["Resources"]["HttpApiStage"])
    assert {"ThrottlingRateLimit", "ThrottlingBurstLimit"} <= set(stage["DefaultRouteSettings"])
    routes = {route_key(r) for r in resources(tpl, "AWS::ApiGatewayV2::Route").values()}
    assert routes
    assert set(stage["RouteSettings"]) <= routes
    for env in ("dev", "prod"):
        limits = effective_route_limits(tpl, env)
        assert set(limits) == routes
        assert all(rate >= 1 and burst >= rate for rate, burst in limits.values()), env


def test_play_and_account_routes_have_their_own_override(tpl: Template) -> None:
    settings = props(tpl["Resources"]["HttpApiStage"])["RouteSettings"]
    for key in PLAY_ROUTE_KEYS:
        assert settings[key] == {
            "ThrottlingRateLimit": {"Ref": "PlayRouteRateLimit"},
            "ThrottlingBurstLimit": {"Ref": "PlayRouteBurstLimit"},
        }, key
    stage = tpl["Resources"]["HttpApiStage"]
    for route in ("SessionStartRoute", "SessionFinishRoute", "AccountMeRoute", "AccountPlaysRoute"):
        assert route in stage["DependsOn"]


def test_route_throttling_values_per_environment_and_aggregate(tpl: Template) -> None:
    for env in ("dev", "prod"):
        values = effective(env)
        assert (values["StageRateLimit"], values["StageBurstLimit"]) == ("1", "2"), env
        assert (values["PlayRouteRateLimit"], values["PlayRouteBurstLimit"]) == ("1", "3"), env
        limits = effective_route_limits(tpl, env)
        for key in PLAY_ROUTE_KEYS:
            assert limits[key] == (1, 3), (env, key)
        for key in ("POST /v1/songs/resolve", "POST /v1/me/vouchers", "DELETE /v1/me"):
            assert limits[key] == (1, 2), (env, key)
    # Aggregate of the steady rates of all routes (dev): seven routes, about 7 requests/s.
    assert sum(rate for rate, _ in effective_route_limits(tpl, "dev").values()) <= 7


def test_stage_text_does_not_claim_an_aggregate_limit(tpl: Template) -> None:
    for name in ("StageRateLimit", "StageBurstLimit"):
        description = tpl["Parameters"][name]["Description"]
        assert "per route" in description and "not to the stage as a whole" in description


def test_new_wiring_is_rejected_when_wrong(tpl: Template) -> None:
    wrong = copy.deepcopy(tpl)
    props(wrong["Resources"]["SessionFinishPermission"])["SourceArn"] = {
        "Fn::Sub": PERMISSION_SUB[:-9] + "*/*/*"
    }
    assert check_permissions(wrong) != []
    wrong = copy.deepcopy(tpl)
    props(wrong["Resources"]["DeleteIntegration"])["TimeoutInMillis"] = 18000
    assert check_integrations(wrong) != []
    wrong = copy.deepcopy(tpl)
    props(wrong["Resources"]["AccountPlaysRoute"])["AuthorizationType"] = "NONE"
    assert check_routes(wrong) != []


@pytest.mark.parametrize("fid", ["Session", "Account", "Delete"])
def test_new_functions_follow_the_reserved_concurrency_pattern(tpl: Template, fid: str) -> None:
    assert tpl["Parameters"][f"{fid}ReservedConcurrency"]["Default"] == 0
    assert tpl["Conditions"][f"Has{fid}ReservedConcurrency"] == {
        "Fn::Not": [{"Fn::Equals": [{"Ref": f"{fid}ReservedConcurrency"}, 0]}]
    }
    assert props(tpl["Resources"][f"{fid}Function"])["ReservedConcurrentExecutions"] == {
        "Fn::If": [
            f"Has{fid}ReservedConcurrency",
            {"Ref": f"{fid}ReservedConcurrency"},
            {"Ref": "AWS::NoValue"},
        ]
    }
    assert f"{fid}ReservedConcurrency" not in overrides("dev")
    assert "CKV_AWS_115" not in str(tpl["Resources"][f"{fid}Function"]["Metadata"])


# ---------------------------------------------------------------- alerts (task 6.1)

ALARM_NAMES = {
    "BedrockInputTokensAlarm": "bedrock-input",
    "BedrockOutputTokensAlarm": "bedrock-output",
    "ApiServerErrorAlarm": "api-5xx",
    "LambdaErrorsAlarm": "lambda-errors",
    "DynamoDbThrottleAlarm": "ddb-throttle",
}
EMAIL_LITERAL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}")
TOPIC = {"Ref": "AlertTopic"}
ALARM_CONDITION = {
    "StringEquals": {"aws:SourceAccount": {"Ref": "AWS::AccountId"}},
    "ArnLike": {
        "aws:SourceArn": {
            "Fn::Sub": "arn:${AWS::Partition}:cloudwatch:${AWS::Region}:${AWS::AccountId}"
            ":alarm:alrm-useast2-typeoke-*-${Env}"
        }
    },
}


def check_alerts(tpl: Template) -> list[str]:
    """Alarms, topic, topic policy, subscription and budget of task 6.1; returns problems."""
    problems: list[str] = []
    alarms = resources(tpl, "AWS::CloudWatch::Alarm")
    if set(alarms) != set(ALARM_NAMES):
        problems.append(f"alarms must be {sorted(ALARM_NAMES)}, found {sorted(alarms)}")
    for aid, alarm in alarms.items():
        p = props(alarm)
        if p.get("TreatMissingData") != "notBreaching":
            problems.append(f"{aid}: TreatMissingData must be notBreaching")
        for field in ("AlarmActions", "OKActions"):
            if p.get(field) != [TOPIC]:
                problems.append(f"{aid}: {field} must be only the alert topic")
        expected = f"alrm-useast2-typeoke-{ALARM_NAMES.get(aid, '?')}-${{Env}}"
        if p.get("AlarmName") != {"Fn::Sub": expected}:
            problems.append(f"{aid}: AlarmName must be {expected}")
    topic = tpl["Resources"].get("AlertTopic", {})
    topic_props = props(topic)
    if topic_props.get("KmsMasterKeyId") != {"Fn::GetAtt": ["DataKey", "Arn"]}:
        problems.append("AlertTopic: KmsMasterKeyId must be the project CMK")
    if topic_props.get("TopicName") != {"Fn::Sub": "sns-useast2-typeoke-alerts-${Env}"}:
        problems.append("AlertTopic: wrong name")
    policy = props(tpl["Resources"].get("AlertTopicPolicy", {}))
    if policy.get("Topics") != [TOPIC]:
        problems.append("AlertTopicPolicy: must attach to the alert topic only")
    deny = allow = 0
    for st in policy.get("PolicyDocument", {}).get("Statement", []):
        principal = st.get("Principal")
        if st["Effect"] == "Deny":
            insecure = st.get("Condition") == {"Bool": {"aws:SecureTransport": "false"}}
            deny += 1 if insecure and principal == {"AWS": "*"} else 0
        elif principal == {"Service": "cloudwatch.amazonaws.com"}:
            if st.get("Action") == "sns:Publish" and st.get("Condition") == ALARM_CONDITION:
                allow += 1
            if st.get("Resource") != TOPIC:
                problems.append("AlertTopicPolicy: Allow must name the topic")
        else:
            problems.append(f"AlertTopicPolicy: unexpected Allow {st.get('Sid')}")
    if (deny, allow) != (1, 1):
        problems.append(
            f"AlertTopicPolicy: need one TLS deny and one CloudWatch allow {deny, allow}"
        )
    if '"*"' in json.dumps(
        [s for s in policy.get("PolicyDocument", {}).get("Statement", []) if s["Effect"] == "Allow"]
    ):
        problems.append("AlertTopicPolicy: an Allow uses *")
    sub = props(tpl["Resources"].get("AlertSubscription", {}))
    expected_sub = {"TopicArn": TOPIC, "Protocol": "email", "Endpoint": {"Ref": "AlertEmail"}}
    if sub != expected_sub:
        problems.append("AlertSubscription: must be an e-mail subscription to AlertEmail")
    return problems


def test_alerts_are_correct_in_the_real_template(tpl: Template) -> None:
    assert check_alerts(tpl) == []


def test_five_alarms_with_both_actions_on_the_topic(tpl: Template) -> None:
    alarms = resources(tpl, "AWS::CloudWatch::Alarm")
    assert len(alarms) == 5
    for alarm in alarms.values():
        p = props(alarm)
        assert p["AlarmActions"] == [TOPIC]
        assert p["OKActions"] == [TOPIC]
        assert p["TreatMissingData"] == "notBreaching"


def test_every_alarm_description_points_to_the_runbook(tpl: Template) -> None:
    for alarm in resources(tpl, "AWS::CloudWatch::Alarm").values():
        assert "Runbook: docs/technical.md, Runbook" in props(alarm)["AlarmDescription"]


def test_every_alarm_and_the_budget_appear_in_the_runbook_table(tpl: Template) -> None:
    text = (ROOT / "docs" / "technical.md").read_text(encoding="utf-8")
    runbook = text.split("\n## Runbook\n", 1)[1].split("\n## ", 1)[0]
    names = [
        sub_text(props(alarm)["AlarmName"]).replace("${Env}", "<env>")
        for alarm in resources(tpl, "AWS::CloudWatch::Alarm").values()
    ]
    budget = next(iter(resources(tpl, "AWS::Budgets::Budget").values()))
    names.append(sub_text(props(budget)["Budget"]["BudgetName"]).replace("${Env}", "<env>"))
    assert len(names) == 6
    for name in names:
        assert f"`{name}`" in runbook, name


def test_alarm_metrics_cover_the_five_functions_table_api_and_profile(tpl: Template) -> None:
    alarms = {k: props(v) for k, v in resources(tpl, "AWS::CloudWatch::Alarm").items()}
    lam = alarms["LambdaErrorsAlarm"]["Metrics"]
    queries = [m for m in lam if "MetricStat" in m]
    assert len(queries) == 10
    assert next(m for m in lam if "Expression" in m)["Expression"] == "SUM(METRICS())"
    assert [m["Id"] for m in lam if m.get("ReturnData") is True] == ["total"]
    seen = {
        (
            m["MetricStat"]["Metric"]["MetricName"],
            m["MetricStat"]["Metric"]["Dimensions"][0]["Value"]["Ref"],
        )
        for m in queries
    }
    expected = {
        (metric, f"{name}Function")
        for metric in ("Errors", "Throttles")
        for name in ("Resolve", "Session", "Account", "Voucher", "Delete")
    }
    assert seen == expected
    ddb = {
        m["MetricStat"]["Metric"]["MetricName"]
        for m in alarms["DynamoDbThrottleAlarm"]["Metrics"]
        if "MetricStat" in m
    }
    assert ddb == {"ReadThrottleEvents", "WriteThrottleEvents"}
    api = alarms["ApiServerErrorAlarm"]
    assert api["MetricName"] == "5xx"
    assert api["Dimensions"] == [{"Name": "ApiId", "Value": {"Ref": "HttpApi"}}]
    for alarm_id, parameter in (
        ("BedrockInputTokensAlarm", "BedrockInputTokensPerDay"),
        ("BedrockOutputTokensAlarm", "BedrockOutputTokensPerDay"),
    ):
        assert alarms[alarm_id]["Threshold"] == {"Ref": parameter}
        assert alarms[alarm_id]["Period"] == 86400
        assert alarms[alarm_id]["Namespace"] == "AWS/Bedrock"


def test_alert_topic_is_encrypted_with_the_cmk_and_tls_only(tpl: Template) -> None:
    topic = props(tpl["Resources"]["AlertTopic"])
    assert topic["KmsMasterKeyId"] == {"Fn::GetAtt": ["DataKey", "Arn"]}
    statements_ = props(tpl["Resources"]["AlertTopicPolicy"])["PolicyDocument"]["Statement"]
    denies = [s for s in statements_ if s["Effect"] == "Deny"]
    assert len(denies) == 1
    assert denies[0]["Condition"] == {"Bool": {"aws:SecureTransport": "false"}}
    allows = [s for s in statements_ if s["Effect"] == "Allow"]
    assert [s["Principal"] for s in allows] == [{"Service": "cloudwatch.amazonaws.com"}]
    assert allows[0]["Condition"] == ALARM_CONDITION
    assert '"*"' not in json.dumps(allows)
    # The key policy lets CloudWatch use the key for the topic, bounded by the account.
    key_statements = props(tpl["Resources"]["DataKey"])["KeyPolicy"]["Statement"]
    cloudwatch = [
        s for s in key_statements if s["Principal"] == {"Service": "cloudwatch.amazonaws.com"}
    ]
    assert len(cloudwatch) == 1
    assert sorted(cloudwatch[0]["Action"]) == ["kms:Decrypt", "kms:GenerateDataKey*"]
    assert check_key(tpl) == []
    # The roles never refer to the topic (no cycle through the key).
    assert not any("AlertTopic" in refs(tpl["Resources"][r]) for r in FUNCTION_ROLE_IDS)


def test_alert_email_is_a_noecho_parameter_without_default_and_no_literal_exists(
    tpl: Template,
) -> None:
    parameter = tpl["Parameters"]["AlertEmail"]
    assert parameter["NoEcho"] is True
    assert "Default" not in parameter
    pattern = re.compile(parameter["AllowedPattern"])
    assert pattern.search("name" + "@" + "mail.test")
    assert not pattern.search("not-an-email")
    assert not pattern.search("a@b")
    assert "AlertEmail" not in overrides("dev")
    assert "AlertEmail" not in overrides("prod")
    for path in (TEMPLATE_PATH, SAMCONFIG_PATH):
        assert EMAIL_LITERAL.findall(path.read_text(encoding="utf-8")) == [], path.name
    only_alerts = {rid for rid, res in tpl["Resources"].items() if "AlertEmail" in refs(res)}
    assert only_alerts == {"AlertSubscription", "MonthlyBudget"}


def test_budget_notifies_at_80_and_100_percent_of_actual_cost(tpl: Template) -> None:
    budget = props(tpl["Resources"]["MonthlyBudget"])
    data = budget["Budget"]
    assert data["BudgetName"] == {"Fn::Sub": "bdg-useast2-typeoke-monthly-${Env}"}
    assert data["BudgetType"] == "COST"
    assert data["TimeUnit"] == "MONTHLY"
    assert data["BudgetLimit"] == {"Amount": {"Ref": "BudgetAmount"}, "Unit": "USD"}
    notifications = budget["NotificationsWithSubscribers"]
    assert [n["Notification"]["Threshold"] for n in notifications] == [80, 100]
    for n in notifications:
        assert n["Notification"]["NotificationType"] == "ACTUAL"
        assert n["Notification"]["ThresholdType"] == "PERCENTAGE"
        assert n["Subscribers"] == [{"SubscriptionType": "EMAIL", "Address": {"Ref": "AlertEmail"}}]
    dimension = data["FilterExpression"]["Dimensions"]
    assert dimension["Key"] == "SERVICE"
    for env, count in (("dev", 10), ("prod", 12)):
        values = render(tpl, env)["Resources"]["MonthlyBudget"]["Properties"]["Budget"][
            "FilterExpression"
        ]["Dimensions"]["Values"]
        assert len(values) == count, env
        assert "Amazon Bedrock" in values
        assert ({"AWS Backup", "AWS X-Ray"} <= set(values)) is (env == "prod")
    resource_tags = {t["Key"]: t["Value"] for t in budget["ResourceTags"]}
    assert set(resource_tags) == set(tags("dev"))
    assert resource_tags["project-name"] == "typeoke"
    assert resource_tags["env-type"] == {"Ref": "Env"}


@pytest.mark.parametrize("env", ["dev", "prod"])
def test_cost_values_per_environment(tpl: Template, env: str) -> None:
    values = effective(env)
    assert values["BudgetAmount"] == "10"
    assert values["BedrockInputTokensPerDay"] == "100000"
    assert values["BedrockOutputTokensPerDay"] == "20000"
    for name in ("BudgetAmount", "BedrockInputTokensPerDay", "BedrockOutputTokensPerDay"):
        assert name not in overrides(env)  # equal in dev and prod: the template default
    assert values["TableMaxReadRequestUnits"] == "200"
    assert values["TableMaxWriteRequestUnits"] == "1000"


def test_bad_alerts_are_rejected(tpl: Template) -> None:
    def broken(edit: Callable[[Template], None]) -> Template:
        bad = copy.deepcopy(tpl)
        edit(bad)
        return bad

    def drop_ok_action(t: Template) -> None:
        del props(t["Resources"]["ApiServerErrorAlarm"])["OKActions"]

    def missing_data(t: Template) -> None:
        props(t["Resources"]["LambdaErrorsAlarm"])["TreatMissingData"] = "missing"

    def no_cmk(t: Template) -> None:
        del props(t["Resources"]["AlertTopic"])["KmsMasterKeyId"]

    def no_tls_deny(t: Template) -> None:
        props(t["Resources"]["AlertTopicPolicy"])["PolicyDocument"]["Statement"].pop(0)

    def star_allow(t: Template) -> None:
        st = props(t["Resources"]["AlertTopicPolicy"])["PolicyDocument"]["Statement"][1]
        st["Principal"] = {"AWS": "*"}

    def literal_endpoint(t: Template) -> None:
        props(t["Resources"]["AlertSubscription"])["Endpoint"] = "x"

    def fewer_alarms(t: Template) -> None:
        del t["Resources"]["DynamoDbThrottleAlarm"]

    for edit in (
        drop_ok_action,
        missing_data,
        no_cmk,
        no_tls_deny,
        star_allow,
        literal_endpoint,
        fewer_alarms,
    ):
        assert check_alerts(broken(edit)) != [], edit.__name__


# ---------------------------------------------------------------- prod-only controls (task 6.2)


def render(tpl: Template, env: str) -> Template:
    """The template as CloudFormation resolves it for ``env``: IsProd conditions evaluated.

    Resources whose ``Condition`` is false are dropped, ``Fn::If`` on IsProd picks its branch and
    ``AWS::NoValue`` entries vanish.
    """
    is_prod = env == "prod"

    def walk(node: Any) -> Any:
        if isinstance(node, dict):
            if set(node) == {"Fn::If"}:
                name, yes, no = node["Fn::If"]
                if name != "IsProd":  # the Has*ReservedConcurrency conditions stay as written
                    return {"Fn::If": [name, walk(yes), walk(no)]}
                return walk(yes if is_prod else no)
            return {k: walk(v) for k, v in node.items()}
        if isinstance(node, list):
            kept = [walk(item) for item in node]
            return [i for i in kept if i != {"Ref": "AWS::NoValue"}]
        return node

    out = copy.deepcopy(tpl)
    out["Resources"] = {}
    for rid, res in tpl["Resources"].items():
        condition = res.get("Condition")
        assert condition in (None, "IsProd"), f"{rid}: unexpected condition {condition}"
        if condition == "IsProd" and not is_prod:
            continue
        kept = {k: v for k, v in res.items() if k != "Condition"}
        out["Resources"][rid] = walk(kept)
    return out


PROD_ONLY_IDS = {"BackupRole", "BackupVault", "BackupPlan", "BackupSelection"}


def dangling(rendered: Template) -> set[str]:
    """Logical ids used by a rendered template that it does not define."""
    defined = set(rendered["Resources"])
    used: set[str] = set()
    for res in rendered["Resources"].values():
        used |= refs(res) | set(as_list(res.get("DependsOn", [])))
    pseudo_or_param = set(rendered["Parameters"]) | {n for n in used if n.startswith("AWS::")}
    return used - defined - pseudo_or_param


def key_principals(rendered: Template) -> set[str]:
    found: set[str] = set()
    for st in props(rendered["Resources"]["DataKey"])["KeyPolicy"]["Statement"]:
        principal = st["Principal"].get("AWS", [])
        found.update(json.dumps(p) for p in as_list(principal))
    return found


def test_dev_has_no_prod_only_resource_and_prod_has_all(tpl: Template) -> None:
    dev = render(tpl, "dev")
    prod = render(tpl, "prod")
    assert not PROD_ONLY_IDS & set(dev["Resources"])
    assert not [r for r in dev["Resources"].values() if r["Type"].startswith("AWS::Backup::")]
    assert set(prod["Resources"]) >= PROD_ONLY_IDS
    assert {r["Type"] for rid, r in prod["Resources"].items() if rid in PROD_ONLY_IDS} == {
        "AWS::IAM::Role",
        "AWS::Backup::BackupVault",
        "AWS::Backup::BackupPlan",
        "AWS::Backup::BackupSelection",
    }
    # Only these four are conditional; every other resource exists in both environments.
    assert set(prod["Resources"]) - set(dev["Resources"]) == PROD_ONLY_IDS
    assert dangling(dev) == set()
    assert dangling(prod) == set()


def test_backup_resources_follow_the_design(tpl: Template) -> None:
    prod = render(tpl, "prod")["Resources"]
    vault = props(prod["BackupVault"])
    assert vault["BackupVaultName"] == {"Fn::Sub": "bkv-useast2-typeoke-data-${Env}"}
    assert set(vault["BackupVaultTags"]) == set(tags("prod"))
    plan = props(prod["BackupPlan"])["BackupPlan"]
    assert plan["BackupPlanName"] == {"Fn::Sub": "bkp-useast2-typeoke-data-${Env}"}
    (rule,) = plan["BackupPlanRule"]
    assert rule["Lifecycle"] == {"DeleteAfterDays": 35}
    assert rule["TargetBackupVault"] == {"Ref": "BackupVault"}
    assert rule["ScheduleExpression"].startswith("cron(")
    assert set(props(prod["BackupPlan"])["BackupPlanTags"]) == set(tags("prod"))
    selection = props(prod["BackupSelection"])
    assert selection["BackupPlanId"] == {"Ref": "BackupPlan"}
    assert selection["BackupSelection"]["IamRoleArn"] == {"Fn::GetAtt": ["BackupRole", "Arn"]}
    assert selection["BackupSelection"]["Resources"] == [{"Fn::GetAtt": ["DataTable", "Arn"]}]
    role = props(prod["BackupRole"])
    assert role["RoleName"] == {"Fn::Sub": "iamr-useast2-typeoke-backup-${Env}"}
    for rid in ("BackupVault", "BackupPlan", "BackupSelection", "BackupRole"):
        assert tpl["Resources"][rid]["Condition"] == "IsProd"
    for rid in ("BackupVault",):
        for field in ("DeletionPolicy", "UpdateReplacePolicy"):
            assert tpl["Resources"][rid][field] == {"Ref": "StatefulRetainPolicy"}
    assert check_roles(render(tpl, "prod")) == []


def test_key_policy_has_the_backup_role_only_in_prod_and_one_way(tpl: Template) -> None:
    backup = json.dumps({"Fn::GetAtt": ["BackupRole", "Arn"]})
    assert backup not in key_principals(render(tpl, "dev"))
    prod_key = props(render(tpl, "prod")["Resources"]["DataKey"])["KeyPolicy"]["Statement"]
    with_backup = [
        st["Sid"]
        for st in prod_key
        if backup in {json.dumps(p) for p in as_list(st["Principal"].get("AWS", []))}
    ]
    assert with_backup == ["DataPlaneDynamoDb", "DataPlaneDynamoDbGrants"]
    # One direction only: the role refers to no stateful resource and the key depends on it
    # through GetAtt in the policy, never through DependsOn (which would apply in dev too).
    assert not refs(tpl["Resources"]["BackupRole"]) & {"DataKey", "DataTable", "AlertTopic"}
    assert "BackupRole" not in tpl["Resources"]["DataKey"].get("DependsOn", [])
    for env in ("dev", "prod"):
        assert check_key(render(tpl, env)) == []


def test_tracing_and_xray_actions_exist_only_in_prod(tpl: Template) -> None:
    dev = render(tpl, "dev")
    prod = render(tpl, "prod")
    assert "xray" not in json.dumps(dev["Resources"]).lower()
    for fid, fn in resources(dev, "AWS::Serverless::Function").items():
        assert props(fn)["Tracing"] == "PassThrough", fid
    functions = resources(prod, "AWS::Serverless::Function")
    assert len(functions) == 5
    for fid, fn in functions.items():
        assert props(fn)["Tracing"] == "Active", fid
    for rid in FUNCTION_ROLE_IDS:
        sts = statements(prod["Resources"][rid])
        (tracing,) = [st for st in sts if st.get("Sid") == "Tracing"]
        assert tracing["Action"] == ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
        assert not [st for st in statements(dev["Resources"][rid]) if st.get("Sid") == "Tracing"]


def test_table_protection_and_contributor_insights_only_in_prod(tpl: Template) -> None:
    for env, expected in (("dev", False), ("prod", True)):
        table = props(render(tpl, env)["Resources"]["DataTable"])
        assert table["DeletionProtectionEnabled"] is expected, env
        assert table["ContributorInsightsSpecification"] == {"Enabled": expected}, env
        assert table["OnDemandThroughput"] == {
            "MaxReadRequestUnits": {"Ref": "TableMaxReadRequestUnits"},
            "MaxWriteRequestUnits": {"Ref": "TableMaxWriteRequestUnits"},
        }


def test_prod_cost_review_blocker_is_documented_in_samconfig(tpl: Template) -> None:
    parameter = tpl["Parameters"]["ProdCostLimitsReviewed"]
    assert parameter["AllowedValues"] == ["no", "yes"]
    assert parameter["Default"] == "no"
    assert "ProdCostLimitsReviewed" not in overrides("dev")
    assert overrides("prod")["ProdCostLimitsReviewed"] == "no"
    text = SAMCONFIG_PATH.read_text(encoding="utf-8")
    assert "blocker 10" in text
    assert "ProdCostLimitsReviewed=no" in text


def test_alert_topic_allow_is_scoped_by_alarm_arn(tpl: Template) -> None:
    allow = next(
        s
        for s in props(tpl["Resources"]["AlertTopicPolicy"])["PolicyDocument"]["Statement"]
        if s["Effect"] == "Allow"
    )
    pattern = sub_text(allow["Condition"]["ArnLike"]["aws:SourceArn"])
    assert pattern == (
        "arn:${AWS::Partition}:cloudwatch:${AWS::Region}:${AWS::AccountId}"
        ":alarm:alrm-useast2-typeoke-*-${Env}"
    )
    # Every alarm name of the template matches the pattern (nothing is locked out).
    for alarm in resources(tpl, "AWS::CloudWatch::Alarm").values():
        name = sub_text(props(alarm)["AlarmName"]).replace("${Env}", "dev")
        assert fnmatch.fnmatchcase(name, "alrm-useast2-typeoke-*-dev"), name
    # No reference to an alarm: the policy cannot create a cycle.
    assert not refs(tpl["Resources"]["AlertTopicPolicy"]) & set(
        resources(tpl, "AWS::CloudWatch::Alarm")
    )
