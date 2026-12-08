"""Contract test of ``docs/openapi.yaml`` against the code of the backend.

The file is parsed as YAML and validated against the published OpenAPI 3.1 JSON Schema,
stored as test data: ``testdata/openapi/openapi-3.1-schema-2022-10-07.json``, downloaded
unchanged from https://spec.openapis.org/oas/3.1/schema/2022-10-07 on 2026-12-06 (the
"without schema validation" variant; the schema objects inside the file are validated here
against the JSON Schema 2020-12 meta-schema).

The parser is PyYAML, pinned as a direct dev dependency.

The request bodies in the file are JSON Schema 2020-12 (OpenAPI 3.1) while ``schemas/*.json``
declare draft-07. They are compared after dropping the documentation keys, which is safe
because the schemas use only keywords with the same meaning in both drafts (``type``,
``properties``, ``required``, ``additionalProperties``, ``pattern``, length and size bounds).
Recheck that if a keyword such as ``dependencies`` or an array ``items`` is ever added.
"""

import re
from collections.abc import Iterator
from pathlib import Path
from typing import Any

import pytest
import yaml  # type: ignore[import-untyped]
from jsonschema import Draft202012Validator  # type: ignore[import-untyped]

from typeoke_core import api, settings
from typeoke_core.models import decode_json

ROOT = Path(__file__).resolve().parents[3]
OPENAPI_PATH = ROOT / "docs" / "openapi.yaml"
OAS_SCHEMA_PATH = ROOT / "testdata" / "openapi" / "openapi-3.1-schema-2022-10-07.json"
VECTOR_DIR = ROOT / "testdata" / "scoring" / "vectors"
TEMPLATE_PATH = ROOT / "template.yaml"

ROUTES = {
    "POST /v1/songs/resolve",
    "POST /v1/sessions",
    "POST /v1/sessions/{sessionId}/finish",
    "GET /v1/me",
    "GET /v1/me/plays",
    "POST /v1/me/vouchers",
    "DELETE /v1/me",
}
REQUEST_SCHEMAS = {
    "POST /v1/songs/resolve": "resolve",
    "POST /v1/sessions": "session_start",
    "POST /v1/sessions/{sessionId}/finish": "finish",
    "POST /v1/me/vouchers": "voucher",
}
FUNCTION_COUNT = 5
UNUSED_CODES = {"PLAN_REQUIRED"}
COMMON = {
    "401": {"UNAUTHENTICATED"},
    "429": {"RATE_LIMITED"},
    "500": {"INTERNAL_ERROR"},
}
ROUTE_CODES: dict[str, dict[str, set[str]]] = {
    "POST /v1/songs/resolve": {
        "400": {"VALIDATION_ERROR", "INVALID_URL"},
        "404": {"VIDEO_NOT_FOUND"},
        "422": {
            "NOT_EMBEDDABLE",
            "TOO_LONG",
            "NO_SYNCED_LYRICS",
            "UNSUPPORTED_LANGUAGE",
            "NOT_A_SONG",
            "SONG_NOT_IDENTIFIED",
        },
        "429": {"RESOLVE_LIMIT", "RATE_LIMITED"},
        "503": {"UPSTREAM_UNAVAILABLE"},
    },
    "POST /v1/sessions": {
        "400": {"VALIDATION_ERROR"},
        "404": {"SONG_NOT_RESOLVED"},
        "429": {"DAILY_LIMIT", "RATE_LIMITED"},
        "503": {"PLAN_UNAVAILABLE"},
    },
    "POST /v1/sessions/{sessionId}/finish": {
        "400": {"VALIDATION_ERROR"},
        "404": {"SESSION_NOT_FOUND"},
        "409": {"SESSION_FINISHED"},
        "410": {"SESSION_EXPIRED"},
        "422": {"PLAY_REJECTED"},
    },
    "GET /v1/me": {"503": {"PLAN_UNAVAILABLE"}},
    "GET /v1/me/plays": {"400": {"VALIDATION_ERROR"}},
    "POST /v1/me/vouchers": {
        "400": {"VALIDATION_ERROR", "VOUCHER_INVALID"},
        "409": {"VOUCHER_CONFIRMATION_REQUIRED"},
        "429": {"VOUCHER_ATTEMPTS", "RATE_LIMITED"},
        "503": {"PLAN_UNAVAILABLE"},
    },
    "DELETE /v1/me": {"500": {"DELETION_INCOMPLETE", "INTERNAL_ERROR"}},
}
SESSION_ID = {"type": "string", "pattern": settings.SUB_PATTERN.pattern, "maxLength": 64}
NEXT_TOKEN = {"type": "string", "minLength": 1, "maxLength": 1024}
DOCUMENTATION_KEYS = {"$schema", "$comment", "title", "description"}
METHODS = {"get", "post", "put", "patch", "delete"}


@pytest.fixture(scope="module")
def doc() -> dict[str, Any]:
    loaded = yaml.safe_load(OPENAPI_PATH.read_text(encoding="utf-8"))
    assert isinstance(loaded, dict)
    return loaded


def operations(doc: dict[str, Any]) -> dict[str, dict[str, Any]]:
    return {
        f"{method.upper()} {path}": operation
        for path, item in doc["paths"].items()
        for method, operation in item.items()
        if method in METHODS
    }


def resolve(doc: dict[str, Any], node: Any) -> Any:
    """Follow local ``$ref`` links until a real object is reached."""
    while isinstance(node, dict) and "$ref" in node:
        ref = node["$ref"]
        assert ref.startswith("#/"), ref
        node = doc
        for part in ref[2:].split("/"):
            node = node[part]
    return node


def refs(node: Any) -> Iterator[str]:
    if isinstance(node, dict):
        for key, value in node.items():
            if key == "$ref":
                yield value
            else:
                yield from refs(value)
    elif isinstance(node, list):
        for item in node:
            yield from refs(item)


def error_schemas(doc: dict[str, Any]) -> dict[str, dict[str, Any]]:
    """Error code -> its schema, for every component schema that fixes a ``code``."""
    found: dict[str, dict[str, Any]] = {}
    for schema in doc["components"]["schemas"].values():
        code = schema.get("properties", {}).get("code", {}).get("const")
        if code is not None:
            found[code] = schema
    return found


def response_error_codes(doc: dict[str, Any], response: Any) -> set[str]:
    """Error codes a response can carry, read from ``oneOf`` or a single schema."""
    schema = resolve(doc, resolve(doc, response)["content"]["application/json"]["schema"])
    options = [resolve(doc, option) for option in schema.get("oneOf", [schema])]
    return {
        option["properties"]["code"]["const"]
        for option in options
        if "code" in option.get("properties", {})
    }


def strip_documentation(node: Any) -> Any:
    if isinstance(node, dict):
        return {k: strip_documentation(v) for k, v in node.items() if k not in DOCUMENTATION_KEYS}
    if isinstance(node, list):
        return [strip_documentation(item) for item in node]
    return node


def test_file_is_valid_openapi_31(doc: dict[str, Any]) -> None:
    oas_schema = decode_json(OAS_SCHEMA_PATH.read_text(encoding="utf-8"))
    validator = Draft202012Validator(oas_schema)
    problems = [error.message for error in validator.iter_errors(doc)]
    assert problems == []
    assert doc["openapi"].startswith("3.1.")


def test_embedded_schemas_are_valid_json_schemas(doc: dict[str, Any]) -> None:
    schemas = list(doc["components"]["schemas"].values())
    for operation in operations(doc).values():
        body = operation.get("requestBody")
        if body is not None:
            schemas.append(body["content"]["application/json"]["schema"])
    assert len(schemas) > 26
    for schema in schemas:
        Draft202012Validator.check_schema(schema)


def test_every_local_reference_resolves(doc: dict[str, Any]) -> None:
    all_refs = set(refs(doc))
    assert all_refs
    for ref in all_refs:
        assert resolve(doc, {"$ref": ref}) is not None


def test_no_security_scheme_is_declared(doc: dict[str, Any]) -> None:
    assert "securitySchemes" not in doc["components"]
    assert "security" not in doc
    assert all("security" not in operation for operation in operations(doc).values())


def test_routes_are_the_seven_of_the_architecture(doc: dict[str, Any]) -> None:
    assert set(operations(doc)) == ROUTES
    for key, operation in operations(doc).items():
        assert "gateway JWT authorizer" in operation["description"], key


def test_error_codes_statuses_and_messages_equal_the_code_table(doc: dict[str, Any]) -> None:
    found = error_schemas(doc)
    assert set(found) == set(api.ERRORS)
    for code, schema in found.items():
        spec = api.ERRORS[code]
        assert schema["x-status"] == spec.status, code
        assert schema["properties"]["message"]["const"] == spec.message, code
        assert schema["additionalProperties"] is False, code
        assert {"code", "message"} <= set(schema["required"]), code


def test_each_route_answers_codes_under_their_own_status(doc: dict[str, Any]) -> None:
    schemas = error_schemas(doc)
    used: set[str] = set()
    for key, operation in operations(doc).items():
        for status, response in operation["responses"].items():
            if status == "200":
                continue
            codes = response_error_codes(doc, response)
            assert codes, (key, status)
            for code in codes:
                assert schemas[code]["x-status"] == int(status), (key, status, code)
            used |= codes
    assert used == set(api.ERRORS) - UNUSED_CODES
    assert api.ERRORS["PLAN_REQUIRED"].status == 403


def test_every_route_documents_the_common_answers(doc: dict[str, Any]) -> None:
    for key, operation in operations(doc).items():
        responses = operation["responses"]
        assert {"200", "401", "429", "500"} <= set(responses), key
        assert "UNAUTHENTICATED" in response_error_codes(doc, responses["401"]), key
        assert "RATE_LIMITED" in response_error_codes(doc, responses["429"]), key
        assert "INTERNAL_ERROR" in response_error_codes(doc, responses["500"]), key
        has_input = key in REQUEST_SCHEMAS or "parameters" in operation
        assert ("400" in responses) == has_input, key


def test_gateway_answers_are_documented_as_non_contract(doc: dict[str, Any]) -> None:
    unauthorized = doc["components"]["schemas"]["GatewayUnauthorized"]
    assert unauthorized["properties"]["message"]["const"] == "Unauthorized"
    description = doc["info"]["description"]
    assert '{"message": "Unauthorized"}' in description
    assert "no `{code, message}`" in description


def test_request_bodies_equal_the_request_schemas(doc: dict[str, Any]) -> None:
    operation_by_key = operations(doc)
    for key, name in REQUEST_SCHEMAS.items():
        body = operation_by_key[key]["requestBody"]
        assert body["required"] is True
        in_file = body["content"]["application/json"]["schema"]
        assert strip_documentation(in_file) == strip_documentation(api.load_schema(name)), key
    assert {k for k, v in operation_by_key.items() if "requestBody" in v} == set(REQUEST_SCHEMAS)


def test_finish_body_documents_the_malformed_log_rule(doc: dict[str, Any]) -> None:
    description = operations(doc)["POST /v1/sessions/{sessionId}/finish"]["description"]
    assert "PLAY_REJECTED" in description
    assert "MALFORMED_EVENT_LOG" in description
    assert "VALIDATION_ERROR" in description


def test_play_rejected_carries_the_five_reasons(doc: dict[str, Any]) -> None:
    schema = error_schemas(doc)["PLAY_REJECTED"]
    assert schema["required"] == ["code", "message", "reason"]
    assert schema["properties"]["reason"]["enum"] == list(api.PLAY_REJECTED_REASONS)
    entry = doc["components"]["schemas"]["PlayHistoryEntry"]
    assert entry["properties"]["reason"]["enum"] == list(api.PLAY_REJECTED_REASONS)


def test_voucher_confirmation_carries_the_five_typed_fields(doc: dict[str, Any]) -> None:
    schema = error_schemas(doc)["VOUCHER_CONFIRMATION_REQUIRED"]
    properties = schema["properties"]
    extra = set(properties) - {"code", "message"}
    assert extra == api.VOUCHER_CONFIRMATION_FIELDS
    assert set(schema["required"]) == extra | {"code", "message"}
    for name in ("currentPlan", "newPlan"):
        plan = resolve(doc, properties[name])
        assert plan == {"type": "string", "enum": ["pro", "max"]}, name
    assert properties["currentExpiresAt"] == {"type": "string", "format": "date-time"}
    assert properties["currentDaysLeft"]["type"] == "integer"
    assert properties["currentDaysLeft"]["minimum"] == 0
    assert properties["voucherDays"]["type"] == "integer"
    assert properties["voucherDays"]["minimum"] == 1


def test_account_summary_has_the_documented_fields(doc: dict[str, Any]) -> None:
    account = doc["components"]["schemas"]["Account"]
    assert set(account["required"]) == {"plan", "expiresAt", "plays", "resolutions", "nextResetAt"}
    assert account["properties"]["expiresAt"]["type"] == ["string", "null"]
    assert set(account["properties"]["plays"]["required"]) == {"used", "allowance", "left"}
    assert set(account["properties"]["resolutions"]["required"]) == {"left", "limit"}
    assert doc["components"]["schemas"]["Plan"]["enum"] == ["free", "pro", "max"]


def test_history_page_has_status_reason_total_and_token(doc: dict[str, Any]) -> None:
    page = doc["components"]["schemas"]["PlayHistoryPage"]
    assert set(page["properties"]) == {"entries", "lifetimeTotal", "next"}
    assert set(page["required"]) == {"entries", "lifetimeTotal"}
    entry = doc["components"]["schemas"]["PlayHistoryEntry"]
    assert entry["properties"]["status"]["enum"] == ["accepted", "rejected", "abandoned", "expired"]
    forbidden = {"text", "lyrics", "events", "typedText"}
    assert forbidden.isdisjoint(entry["properties"])
    query = operations(doc)["GET /v1/me/plays"]["parameters"]
    assert [(p["name"], p["in"]) for p in query] == [("next", "query")]


def result_vectors() -> list[Path]:
    return sorted(VECTOR_DIR.glob("*.json"))


def test_play_result_schema_accepts_every_golden_result(doc: dict[str, Any]) -> None:
    validator = Draft202012Validator(
        {"$ref": "#/components/schemas/PlayResult", "components": doc["components"]}
    )
    checked = 0
    for path in result_vectors():
        vector = decode_json(path.read_text(encoding="utf-8"))
        assert isinstance(vector, dict)
        expected = vector["expected"]
        if "result" not in expected:
            continue
        problems = [error.message for error in validator.iter_errors(expected["result"])]
        assert problems == [], path.name
        checked += 1
    assert checked > 10


def test_play_result_schema_rejects_a_missing_field(doc: dict[str, Any]) -> None:
    validator = Draft202012Validator(
        {"$ref": "#/components/schemas/PlayResult", "components": doc["components"]}
    )
    assert not validator.is_valid({"score": 1})


def template_route_keys() -> set[str]:
    text = TEMPLATE_PATH.read_text(encoding="utf-8") if TEMPLATE_PATH.exists() else ""
    return set(re.findall(r"RouteKey:\s*[\"']?([A-Z]+ /[^\"'\s]+)", text))


def test_route_list_equals_the_template(doc: dict[str, Any]) -> None:
    """Every route of the template is documented; with the five functions, all seven are."""
    keys = template_route_keys()
    assert keys, "template.yaml has no routes"
    assert keys <= set(operations(doc)), sorted(keys - set(operations(doc)))
    functions = TEMPLATE_PATH.read_text(encoding="utf-8").count("Type: AWS::Serverless::Function")
    if functions == FUNCTION_COUNT:
        assert keys == set(operations(doc))
    else:
        # Routes arrive with their functions (tasks 3.6, 4.3, 5.6): the resolve route is first.
        assert "POST /v1/songs/resolve" in keys


def test_error_codes_per_route_equal_the_table(doc: dict[str, Any]) -> None:
    assert set(ROUTE_CODES) <= ROUTES
    for key, operation in operations(doc).items():
        expected: dict[str, set[str]] = {}
        for status, codes in COMMON.items():
            expected[status] = set(codes)
        for status, codes in ROUTE_CODES.get(key, {}).items():
            expected[status] = expected.get(status, set()) | codes
        actual = {
            status: response_error_codes(doc, response)
            for status, response in operation["responses"].items()
            if status != "200"
        }
        assert actual == expected, key


def test_session_id_and_continuation_token_are_bounded(doc: dict[str, Any]) -> None:
    schemas = doc["components"]["schemas"]
    finish = operations(doc)["POST /v1/sessions/{sessionId}/finish"]
    assert [p for p in finish["parameters"] if p["name"] == "sessionId"] == [
        {"name": "sessionId", "in": "path", "required": True, "schema": SESSION_ID}
    ]
    assert schemas["SessionStarted"]["properties"]["sessionId"] == SESSION_ID
    query = operations(doc)["GET /v1/me/plays"]["parameters"][0]
    assert query["schema"] == NEXT_TOKEN
    assert query["required"] is False
    assert schemas["PlayHistoryPage"]["properties"]["next"] == {
        **NEXT_TOKEN,
        "description": schemas["PlayHistoryPage"]["properties"]["next"]["description"],
    }


def test_response_shapes_are_pinned(doc: dict[str, Any]) -> None:
    schemas = doc["components"]["schemas"]
    assert schemas["PlayHistoryPage"]["properties"]["entries"]["maxItems"] == 20
    assert schemas["Deleted"] == {"type": "object", "additionalProperties": False}
    assert schemas["VoucherRedeemed"]["properties"]["plan"] == {
        "$ref": "#/components/schemas/PaidPlan"
    }
    assert schemas["SongSummary"]["properties"]["language"]["enum"] == ["en", "es"]
    assert schemas["SongSummary"]["additionalProperties"] is False
    timeline = schemas["Timeline"]["properties"]["lines"]
    assert timeline["maxItems"] == 1000
    line = timeline["items"]["properties"]
    assert line["text"]["maxLength"] == 2000
    assert line["words"]["maxItems"] == 500
    word = line["words"]["items"]["properties"]
    assert word["text"]["maxLength"] == 10000
    assert word["expected_ms"]["type"] == ["integer", "null"]
    for name in ("title", "artist", "trackName"):
        assert schemas["SongSummary"]["properties"][name]["maxLength"] == 200
    for name in ("title", "artist"):
        assert schemas["PlayHistoryEntry"]["properties"][name]["maxLength"] == 200
    gateway = doc["components"]["responses"]["Unauthenticated"]["content"]["application/json"]
    assert {o["$ref"] for o in gateway["schema"]["oneOf"]} == {
        "#/components/schemas/ErrorUnauthenticated",
        "#/components/schemas/GatewayUnauthorized",
    }


def component_validator(doc: dict[str, Any], name: str) -> Draft202012Validator:
    return Draft202012Validator(
        {"$ref": f"#/components/schemas/{name}", "components": doc["components"]}
    )


def first_golden_result() -> dict[str, Any]:
    for path in result_vectors():
        vector = decode_json(path.read_text(encoding="utf-8"))
        assert isinstance(vector, dict)
        if "result" in vector["expected"] and vector["expected"]["result"]["lines"]:
            result = vector["expected"]["result"]
            assert isinstance(result, dict)
            return result
    raise AssertionError("no golden result with lines")


def test_play_result_schema_is_strict(doc: dict[str, Any]) -> None:
    validator = component_validator(doc, "PlayResult")
    good = first_golden_result()
    assert validator.is_valid(good)
    missing = {k: v for k, v in good.items() if k != "max_combo"}
    assert not validator.is_valid(missing)
    assert not validator.is_valid({**good, "extra": 1})
    assert not validator.is_valid({**good, "rank": "E"})
    assert not validator.is_valid({**good, "settings": {"accent_insensitive": True}})
    bad_tier = {**good, "lines": [dict(good["lines"][0])]}
    bad_tier["lines"][0]["words"] = [
        {"word": 0, "tier": "AMAZING", "accuracy": {"num": 1, "den": 1}, "points": 1}
    ]
    assert not validator.is_valid(bad_tier)
    extra_word_field = {**good, "lines": [dict(good["lines"][0])]}
    extra_word_field["lines"][0]["words"] = [
        {"word": 0, "tier": "MISS", "accuracy": {"num": 0, "den": 1}, "points": 0, "text": "x"}
    ]
    assert not validator.is_valid(extra_word_field)


def test_history_entry_requires_the_fields_of_its_status(doc: dict[str, Any]) -> None:
    validator = component_validator(doc, "PlayHistoryEntry")
    base = {
        "startedAt": "2026-12-06T12:00:00Z",
        "videoId": "abcdefghijk",
        "title": "Song",
        "artist": "Artist",
        "settings": {"accent_insensitive": True, "case_insensitive": True},
    }
    accepted = {
        **base,
        "status": "accepted",
        "score": 10,
        "rank": "B",
        "accuracyBp": 5000,
        "hitRateBp": 5000,
        "maxCombo": 2,
        "seeked": False,
    }
    assert validator.is_valid(accepted)
    assert not validator.is_valid({**accepted, "rank": "Z"})
    assert not validator.is_valid({k: v for k, v in accepted.items() if k != "score"})
    assert validator.is_valid({**base, "status": "rejected", "reason": "NON_MONOTONIC_TIME"})
    assert not validator.is_valid({**base, "status": "rejected"})
    assert validator.is_valid({**base, "status": "abandoned"})
    assert not validator.is_valid({**base, "status": "unknown"})


def test_history_page_holds_at_most_twenty_entries(doc: dict[str, Any]) -> None:
    validator = component_validator(doc, "PlayHistoryPage")
    entry = {
        "startedAt": "2026-12-06T12:00:00Z",
        "videoId": "abcdefghijk",
        "title": "Song",
        "artist": "Artist",
        "status": "abandoned",
        "settings": {"accent_insensitive": True, "case_insensitive": True},
    }
    assert validator.is_valid({"entries": [entry] * 20, "lifetimeTotal": 0})
    assert not validator.is_valid({"entries": [entry] * 21, "lifetimeTotal": 0})
