"""Tests of ``template.yaml`` and ``samconfig.toml`` (task 1.6, no AWS access).

The template is loaded with the cfn-lint YAML decoder, so intrinsic functions stay as
``{"Fn::Sub": ...}`` style mappings. Every rule is a *checker*: a function that takes the
template and returns a list of problems. Two kinds of test use the checkers:

* the real template must produce no problems;
* a synthetic template (the real one plus the resources a later task adds, good or bad)
  must produce no problem or the expected problem. This proves that a checker applies as soon
  as its resources appear, and that it fails on a bad permission or route.

Resources that later tasks add (functions, integrations, routes, permissions, the
authorizer) are absent today: their checkers pass with nothing to check, and
``test_absent_types_are_declared_pending`` fails if a type is absent without being listed
in ``PENDING_TYPES`` with the task that adds it.
"""

import copy
import json
import os
import re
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
PENDING_TYPES = {
    "AWS::Serverless::Function": "3.6, 4.3, 5.6",
    "AWS::ApiGatewayV2::Integration": "3.6, 4.3, 5.6",
    "AWS::ApiGatewayV2::Route": "3.6, 4.3, 5.6",
    "AWS::Lambda::Permission": "3.6, 4.3, 5.6",
    "AWS::ApiGatewayV2::Authorizer": "2.1",
}
FUNCTION_ROLE_IDS = ("ResolveRole", "SessionRole", "AccountRole", "VoucherRole", "DeleteRole")
SUB_REF = re.compile(r"\$\{([A-Za-z0-9]+)(?:\.[A-Za-z0-9.]+)?\}")
SECRET_NAME = re.compile(r"(SECRET|TOKEN|PASSWORD|API_KEY|HASH_KEY|PRIVATE)", re.IGNORECASE)
PERMISSION_ARN = re.compile(
    r"^arn:\$\{AWS::Partition\}:execute-api:(us-east-1|\$\{AWS::Region\}):\$\{AWS::AccountId\}"
    r":\$\{[A-Za-z0-9]+\}/\$default/(?P<method>GET|POST|DELETE)(?P<path>/v1/[^ ]*)$"
)
PERMISSION_SUB = (
    "arn:${AWS::Partition}:execute-api:us-east-1:${AWS::AccountId}:${HttpApi}/$default/"
)


ROUTE_KEY = re.compile(r"^(GET|POST|DELETE) /v1/[A-Za-z0-9/{}]+$")
DATA_PLANE_ACTION = re.compile(r"^kms:(Encrypt|Decrypt|ReEncrypt|GenerateDataKey|CreateGrant)")
VIA_SERVICES = {"dynamodb.${AWS::Region}.amazonaws.com", "ssm.${AWS::Region}.amazonaws.com"}
# The two temporary wildcards are tracked by the xfail tests below (tasks 2.1 and 3.6).
TEMPORARY_WILDCARDS = ("application-inference-profile/*", "userpool/*")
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
    """The string of a ``Fn::Sub`` (or a plain string); empty when it is something else."""
    if isinstance(node, str):
        return node
    if isinstance(node, dict) and "Fn::Sub" in node:
        value = node["Fn::Sub"]
        return value if isinstance(value, str) else str(value[0])
    return ""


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
        allow = cors.get("AllowOrigins")
        if allow != {"Ref": "CorsAllowedOrigins"} and "*" in json.dumps(allow):
            problems.append("CORS origins contain a wildcard")
        if cors.get("AllowCredentials") is not False:
            problems.append("CORS must not allow credentials")
    pattern = tpl["Parameters"]["CorsAllowedOrigins"]["AllowedPattern"]
    for bad in ("*", "https://*", "http://*", "http://example.com"):
        if re.search(pattern, bad):
            problems.append(f"CorsAllowedOrigins pattern accepts {bad!r}")
    return problems


def resource_problems(owner: str, st: dict[str, Any]) -> list[str]:
    """Wildcard rules for the Resource of one statement."""
    problems: list[str] = []
    actions = as_list(st["Action"])
    for item in as_list(st.get("Resource", [])):
        text = sub_text(item)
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
    for rid in ("DataKey", "DataTable"):
        res = tpl["Resources"][rid]
        for field in ("DeletionPolicy", "UpdateReplacePolicy"):
            if res.get(field) != {"Ref": "StatefulRetainPolicy"}:
                problems.append(f"{rid}: {field} must be Ref StatefulRetainPolicy")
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
}


# ---------------------------------------------------------------- the real template


@pytest.fixture(name="tpl")
def tpl_fixture() -> Template:
    return load_template()


@pytest.mark.parametrize("name", sorted(CHECKERS))
def test_template_rule(tpl: Template, name: str) -> None:
    assert CHECKERS[name](tpl) == []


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


@pytest.mark.xfail(strict=True, reason="narrowed with GetAtt of the profile in task 3.6")
def test_no_bedrock_profile_wildcard(tpl: Template) -> None:
    """No deployment while a wildcard remains: the xfail is removed by task 3.6."""
    assert check_temporary_wildcard("application-inference-profile/*")(tpl) == []


@pytest.mark.xfail(strict=True, reason="narrowed with GetAtt of the pool in task 2.1")
def test_no_cognito_pool_wildcard(tpl: Template) -> None:
    """No deployment while a wildcard remains: the xfail is removed by task 2.1."""
    assert check_temporary_wildcard("userpool/*")(tpl) == []


# ---------------------------------------------------------------- synthetic templates


def with_good_api(tpl: Template) -> Template:
    """The real template plus one correct function, integration, route and permission."""
    out = copy.deepcopy(tpl)
    res = out["Resources"]
    res["AuthorizerJwt"] = {
        "Type": "AWS::ApiGatewayV2::Authorizer",
        "Properties": {"IdentitySource": ["$request.header.Authorization"]},
    }
    res["SessionFunction"] = {
        "Type": "AWS::Serverless::Function",
        "Properties": {
            "FunctionName": {"Fn::Sub": "fnc-useast1-typeoke-session-${Env}"},
            "Runtime": "python3.14",
            "Architectures": ["arm64"],
            "Timeout": 10,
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
            "LogGroupName": {"Fn::Sub": "/aws/lambda/fnc-useast1-typeoke-session-${Env}"},
            "RetentionInDays": {"Ref": "LogRetentionDays"},
        },
    }
    res["SessionIntegration"] = {
        "Type": "AWS::ApiGatewayV2::Integration",
        "Properties": {
            "IntegrationType": "AWS_PROXY",
            "PayloadFormatVersion": "2.0",
            "TimeoutInMillis": 12000,
            "IntegrationUri": {"Fn::GetAtt": ["SessionFunction", "Arn"]},
        },
    }
    res["FinishRoute"] = {
        "Type": "AWS::ApiGatewayV2::Route",
        "Properties": {
            "RouteKey": "POST /v1/sessions/{sessionId}/finish",
            "AuthorizationType": "JWT",
            "AuthorizerId": {"Ref": "AuthorizerJwt"},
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
    ("integrations", set_props("SessionIntegration", TimeoutInMillis=10000)),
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
            "Resource": "arn:aws:dynamodb:us-east-1:x:table/t",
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


def tags(env: str) -> dict[str, str]:
    raw = load_samconfig()[env]["deploy"]["parameters"]["tags"]
    return dict(re.findall(r'([a-z-]+)="([^"]*)"', raw))


# Parameters without a default that the deployment supplies and samconfig does not hold.
EXTERNAL = {
    "dev": {"BoundaryPolicyName", "DeployRoleName", "OwnerRoleName"},
    "prod": {"BoundaryPolicyName", "DeployRoleName", "OwnerRoleName", "CorsAllowedOrigins"},
}


def evaluate_rules(tpl: Template, values: dict[str, str]) -> list[str]:
    """Evaluate the Rules section (Fn::Equals over Ref and literals only)."""

    def value(node: Any) -> str:
        if isinstance(node, dict) and "Ref" in node:
            return values[node["Ref"]]
        return str(node)

    def equals(node: dict[str, Any]) -> bool:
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
    assert section["stack_name"] == f"stk-useast1-typeoke-{env}"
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
    assert evaluate_rules(tpl, full) == []


def test_rules_reject_inconsistent_values(tpl: Template) -> None:
    bad = overrides("prod") | {"StatefulRetainPolicy": "Delete"}
    assert evaluate_rules(tpl, bad) != []
    bad = overrides("dev") | {"LogRetentionDays": "90"}
    assert evaluate_rules(tpl, bad) != []


def test_prod_cors_origins_are_https_only() -> None:
    """Guards ``samconfig.toml`` only. The prod value is supplied at deployment time (not in
    this file), so the https-only check of the deployed value is a spec 003 preflight step."""
    prod = overrides("prod").get("CorsAllowedOrigins")
    if prod is not None:  # normally supplied at deployment time (spec 003 checklist)
        assert all(o.startswith("https://") for o in prod.split(","))
    assert "localhost" not in " ".join(overrides("prod").values())
