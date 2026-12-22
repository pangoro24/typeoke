# ADR 0013: Region us-east-2 and the United States inference profile

## Status

Accepted (2026-12-21). Owner decision of 2026-12-21 (spec 003). Supersedes decision 1 of [ADR 0009](0009-region-and-bedrock-nova-micro.md); its other decisions stay.

## Date

2026-12-21 (spec 003-deploy-dev, task 1.4; requirement 1.4).

## Context

ADR 0009 placed everything in `us-east-1`. The standard Region of the owner is `us-east-2`, and nothing is deployed yet, so moving now avoids recreating the data and the users later. Amazon Nova Micro is not offered inside `us-east-2` alone (AWS documentation, read 2026-12-21): from that Region it is called through the United States inference profile.

## Decision

1. Every regional resource and every regional call is in `us-east-2`; resource names carry the code `useast2`.
2. The project inference profile copies the United States system profile `us.amazon.nova-micro-v1:0` of the account. The template builds that ARN; it is not a parameter.
3. The resolve role may invoke the project profile, and the Nova Micro foundation model of `us-east-1`, `us-east-2` and `us-west-2` only when the call goes through the project profile (condition `bedrock:InferenceProfileArn`). The system profile is not in the role, so untagged direct calls stay refused. No wildcard model.

## Cross-Region processing

A request made in `us-east-2` may be processed in `us-east-1`, `us-east-2` or `us-west-2`. The request holds only the video title and the channel name, which are public data; no player data is sent. Data at rest (table, users, logs, secrets) stays in `us-east-2`. The reason is that the model is not available in `us-east-2` alone and the constitution limits Bedrock to Amazon Nova models.

## Consequences

- The routing needs any organization policy that restricts Regions to allow the three of them.
- A change of the profile source after the first deployment forces a new profile with the same fixed name, which CloudFormation cannot replace.

## Unproven until the first call

- AWS documents the `bedrock:InferenceProfileArn` condition with system profiles only; its value for a project (application) profile is not verified. If the first call is denied, the exact system profile ARN is added only as a second value of the condition, never as a wildcard. Adding it as a resource is the last resort, needs the owner's approval and amends requirement 1.3.
- The `ModelId` dimension of the token metrics of a project profile is not verified; the two token alarms use the profile id.
- That the profile can be created from the system profile, that the `dev` account allows the three Regions, and that the model answers through the profile.
