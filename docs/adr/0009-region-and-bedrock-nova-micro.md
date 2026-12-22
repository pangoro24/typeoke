# ADR 0009: Region us-east-1 and Amazon Nova Micro for song resolution

## Status

Accepted (2026-12-06). Decision 1 (Region `us-east-1`) is superseded by [ADR 0013](0013-region-us-east-2-and-us-inference-profile.md) (2026-12-21); the profile source and the consequences about one Region change with it. Owner decisions E1 and E2 (2026-12-04); Region confirmed in the interview round of spec 002 (question Q3, 2026-12-04); Nova only by assumption A1 of spec 002 and constitution 1.1.0. Forced tool use on Nova Micro verified by task 3.4 (2026-12-07).

## Date

2026-12-06 (spec 002-create-backend, task 1.7; requirement 18.1).

## Context

The constitution limits Bedrock to Amazon Nova models (owner, 2026-11-16; the owner's accounts have no third-party models enabled). Spec 002 had to choose the Region and the exact model. The resolve function asks the model for four fields (artist, track, language, is-a-song flag) from a video title and channel name, and the code must trust none of it. Cost has to be visible per project, which on-demand Bedrock calls do not give by themselves.

The structured-output question was tested once. On 2026-12-04, with owner authorization, one Converse call was made to `amazon.nova-micro-v1:0` in `us-east-1` using `outputConfig.textFormat` with a JSON schema. The answer was a `ValidationException`: "This model doesn't support the outputConfig field." No tokens were billed (security design review, section 7, evidence E2). The result is dated by the security design review (section 7). The call was not repeated: it was a capability refusal, not a format error.

## Decision

1. Everything runs in `us-east-1` (API, Lambda, DynamoDB, Cognito, SSM, Bedrock).
2. The model is Amazon Nova Micro, called with Bedrock Converse through an application inference profile `bdrp-useast1-typeoke-resolve-<env>`, created in the template with the tags of the project (owner decision E1; the acronym `bdrp` was approved by the owner as decision F2, 2026-12-06). The function receives the profile ARN as `BEDROCK_MODEL_ID`.
3. Structured output uses forced tool use (a single tool with the four-field schema and `toolChoice` set to that tool). The output is always validated again in code against the same schema; a malformed answer is `SONG_NOT_IDENTIFIED` and is never cached.
4. Fallbacks, in order, if forced tool use is not accepted by the model: `toolChoice` `any`, then plain JSON text parsed and validated in code. The title and channel are passed inside delimiting `<data>` tags and `maxTokens` is 150 with temperature 0.
5. Result of forced tool use on Nova Micro: **supported** (task 3.4, 2026-12-07, see below). The template default of `BedrockOutputMode` stays `tool`; the `any` and `text` modes stay available as fallbacks without a code change.

## Forced tool use check (task 3.4)

- **Date:** 2026-12-07, with owner authorization given right before the call; exactly one call.
- **Tool:** AWS CLI 2.34.14, `aws bedrock-runtime converse`, Region `us-east-1`, model `amazon.nova-micro-v1:0` (the `dev` account; account id not recorded).
- **Request shape:** the request built by `typeoke_core.bedrock.build_request` in `tool` mode: fixed system prompt; a made-up title and channel inside `<data>` tags in the user turn; `toolConfig` with the single tool `report_song` (input schema of requirement 4.6, `additionalProperties: false`) and `toolChoice` `{"tool": {"name": "report_song"}}`; `inferenceConfig` `maxTokens` 150, `temperature` 0; **no `outputConfig`**.
- **Result:** `stopReason` `tool_use`; the only content block was a `toolUse` named `report_song` whose input had exactly `artist`, `track`, `language` (`en`) and `isSong` (`true`), matching the schema. No capability error, so no `toolChoice any` call was needed.
- **Usage:** 606 input tokens, 33 output tokens (639 total); latency 511 ms.

## Consequences

- One Region keeps latency, IAM and cost reasoning simple; no cross-Region data flow exists.
- Cost allocation works through the tags of the inference profile once the owner activates the tag in the payer account (owner decision D3).
- The code never relies on the model for correctness: validation in code is the contract, whichever of the three modes is active.
- Not verified: creating the profile from the Nova Micro foundation model in a real changeset (fallback: copy from the system profile `us.amazon.nova-micro-v1:0`, which routes across US Regions and so needs an owner decision plus changes to the resolve role and the permissions boundary; the template parameter accepts only the `us-east-1` foundation-model ARN until then); checked in spec 003. The profile source can change only before the first successful deployment: a change forces a new profile with the same fixed name, which CloudFormation cannot replace. Forced tool use on Nova Micro is verified (task 3.4). The check called the model id, not the profile ARN: the first `dev` smoke test resolves one song through the profile.
- Changing the model or the Region needs a new decision.

## Sources

- Project records (not versioned): security design review, section 7 (evidence of 2026-12-04: `get-foundation-model` showed Nova Micro active with on-demand and inference-profile access; `list-inference-profiles` showed `us.amazon.nova-micro-v1:0` active; `describe-type` showed `AWS::Bedrock::ApplicationInferenceProfile` with `CopyFrom` and `Tags`; AWS CLI 2.34.14).
- Owner decisions E1, E2 (2026-12-04) and F2 (2026-12-06); interview Q3 and assumption A1 of spec 002; constitution 1.1.0.
