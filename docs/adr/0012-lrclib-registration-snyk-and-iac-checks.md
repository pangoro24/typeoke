# ADR 0012: LRCLIB registration, no Snyk, and the offline checks of the template

## Status

Accepted (2026-12-06). Owner decisions D5 and D6 (2026-12-04), CW-07 (owner, 2026-10-16, applied to the log groups on 2026-12-06) and H2 (2026-12-06). Several facts are not verified until the first deployment (spec 003); each is marked.

## Date

2026-12-06 (spec 002-create-backend, task 1.7; requirement 18.1). Covers the reviews of tasks 1.4, 1.5 and 1.6.

## Context

Spec 002 had to decide three things beyond the design: whether to register the backend with LRCLIB, whether to add Snyk, and how to check the template before any deployment exists. Milestone 1 writes the template and its tests but deploys nothing and uses no AWS credentials, so every check that needs the service is deferred and must be named.

## Decision

### LRCLIB and Snyk

1. The backend is registered with LRCLIB as a server application (owner decision D5). The key is stored in an SSM SecureString `/typeoke/<env>/lrclib/api-key`, encrypted with the project CMK, and read at run time. If the parameter is missing the function runs as an identified, unregistered client (`ParameterNotFound` means no key); any other read error counts in the metric `SecretReadError`. The `User-Agent` stays identifying either way. LRCLIB documents higher rate limits for registered applications (about 180 requests per minute per IP for client-side and about 6,000 per minute application-wide; documented as approximate and subject to change; ADR 0003, read 2026-11-19). Whether the registration is granted and the real limits are not verified.
2. Snyk is not added; checkov is added instead (owner decision D6). The existing security job and the template checks below are the controls of this spec.

### Checks of the template (CI job `iac`)

3. The job runs the template tests, cfn-lint 1.61.0, `sam validate --lint` with SAM CLI 1.172.1 (empty AWS config files, no credentials), and checkov 3.4.6 on the CloudFormation template. SAM CLI and checkov versions were confirmed on PyPI as older than 14 days on 2026-12-06 (upload dates 2026-11-11 and 2026-11-19). Telemetry is off (`SAM_CLI_TELEMETRY=0`) and checkov runs with `--skip-download`; no job uses AWS credentials; every `uses:` is pinned to a 40-character SHA. The tools are pinned, their transitive dependencies are not (no lock, no hashes), and both tools make a few unrelated network calls (SAM CLI telemetry, checkov metadata download), which is why telemetry is off and `--skip-download` is set (reported by the review of task 1.6, not tested); this is accepted.
4. checkov result on 2026-12-06: 31 passed, 0 failed, 6 skipped. The skips are set in resource metadata, not on the command line.
5. Findings of the milestone 1 reviews that stay open or unverified:
   - `DeletionPolicy` and `UpdateReplacePolicy` set with `!Ref StatefulRetainPolicy` under the `AWS::LanguageExtensions` transform are accepted by cfn-lint 1.61.0 and by `sam validate --lint` (SAM CLI 1.172.1). That proves lint level only. **Real changeset: NOT VERIFIED**; it is checked in the first changeset of spec 003. If CloudFormation refuses it, the fallback is a literal `Retain` in both places.
   - checkov `CKV_AWS_158` (KMS encryption of log groups) is skipped on the log groups under owner decision CW-07 (2026-10-16, applied on 2026-12-06; retention is set; log groups are not encrypted with the project key).
   - The access log group is named `/aws/vendedlogs/apigateway/apig-useast1-typeoke-<env>/access` (renamed after review 1.5, L3). Chosen to avoid adding statements to the account-wide CloudWatch Logs resource policies, which have a size limit (documented as 5,120 characters, up to 10 policies, per the reviewer; the limit as it applies to the shared dev account is **NOT VERIFIED**). The name is a decision of the template; whether the `vendedlogs` prefix avoids the statements is checked in the spec 003 preflight.
   - Gateway-generated 401 and CORS (owner decision H2): documented for integration responses only (`http-api-cors.html`, read 2026-12-06); gateway-generated responses (authorizer 401, throttle 429, 404) are not documented; verified empirically in spec 003 preflight item 8. The app does not depend on it because it refreshes the token before expiry (task 7.2).
   - Default route throttling (`DefaultRouteSettings`): whether the bucket is shared by all routes or kept per route is not stated in the AWS throttling page (`http-api-throttling`, read 2026-12-06). **NOT VERIFIED**; measured with a burst test on the first dev deployment. Per-route settings added with each route remain the real limit.
   - The template tests evaluate CloudFormation Rules only for `Fn::Equals` over `Ref` and literals and fail loudly on any other form. Whether a `Number` parameter compares equal to a string in a Rule, and how `samconfig.toml` overrides interact with the Rules, are **NOT VERIFIED**; both are checked by the first changeset. Also NOT VERIFIED: samconfig command-line overrides replace the file list (for example a list-typed parameter such as the CORS origins).
   - The prod `CorsAllowedOrigins` value is not in `samconfig.toml`, so the test that it is https only guards the file but not the deployed value; a preflight step in spec 003 rejects any prod origin not starting with `https://` before `sam deploy` (review 1.6, M3).
   - One wildcard remains temporarily in an IAM statement (`application-inference-profile/*`). A strict expected-fail test tracks it, so narrowing it without removing the marker fails CI. It is narrowed in task 3.6; no deployment while it remains. The `userpool/*` wildcard was narrowed to the pool ARN in task 2.1.

## Consequences

- No check in this milestone proves behavior of the deployed service; the NOT VERIFIED items above are a list for the spec 003 preflight, not a claim.
- Without Snyk, dependency vulnerabilities rely on the existing security job; this can be revisited later.
- The tool pins must be updated by hand when a new version is chosen; a version younger than 14 days is not adopted.
- A change of the wildcard narrowing, the CORS rule or the checkov skips needs the matching test and this record updated.

## Sources

- Project records (not versioned): the IaC reviews of tasks 1.4, 1.5 and 1.6 (2026-12-06), the security design review (section 7 and its NOT VERIFIED list), and the owner decisions D5, D6 (2026-12-04), CW-07 (2026-10-16) and H2 (2026-12-06).
- AWS documentation pages `http-api-cors.html` and `http-api-throttling`, read 2026-12-06 by the reviewer; LRCLIB documentation as summarized in ADR 0003.
