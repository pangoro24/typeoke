# Typeoke: architecture

Structure of the product. Behavior is in [functional.md](functional.md), tooling and operation in [technical.md](technical.md).

**Status: planned, not deployed.** Spec 002 built the backend, the infrastructure template and the signed-in app, and checks them offline in CI. No AWS resource exists yet: the first deployment of the `dev` environment, with the web hosting, is spec 003. The resource inventory below describes `template.yaml` as built; the items that only a real deployment can prove are listed in "Open for spec 003".

## Overview

```
 Browser (desktop)                                   AWS, us-east-1 (planned)
 +----------------------------------------+          +--------------------------------------------+
 |  Flutter web application (Dart)        |  HTTPS   |  HTTP API  (JWT authorizer, per-route      |
 |    auth/    sign-in, token handling    |--------->|            throttling, access log)         |
 |    api/     client of the 7 routes     |          |    |                                       |
 |    play/ game/ history/ account/ ui/   |  HTTPS   |  5 Lambda functions (python3.14, arm64)    |
 |    scoring/ live scoring (Dart)        |--------->|    resolve  session  account  voucher  delete
 |    player/  YouTube player only        |  Cognito |    |        |                              |
 +----------------------------------------+  public  |  DynamoDB single table (CMK, PITR)        |
        | iframe + IFrame Player API        endpoint |  Cognito user pool (admin-created users)  |
        v                                            |  SSM SecureStrings, Bedrock Nova Micro     |
   Official YouTube player                           |  CloudWatch alarms, SNS, Budget (+ prod:   |
   (audio and video stay inside it)                  |  AWS Backup)                               |
                                                     +--------------------------------------------+
                                                       outbound: YouTube Data API, LRCLIB
```

- **Browser.** The game logic and a live scoring engine run in the browser. The video is shown only through the official YouTube embedded player; the application reads the playhead time and player state from the documented API and never touches audio or video data ([ADR 0002](adr/0002-no-youtube-audio-or-video-handling.md), [ADR 0004](adr/0004-youtube-player-policy-compliance.md)). The access token lives in memory, the refresh token in the tab's `sessionStorage` only, and the password in a local variable.
- **Backend.** Seven routes under `/v1` (contract in [openapi.yaml](openapi.yaml)) served by five functions. The server is authoritative: it checks a finished play for plausibility and scores it with the Python library; the live Dart score is a preview ([ADR 0006](adr/0006-two-scoring-implementations-golden-vectors.md), [ADR 0011](adr/0011-session-plausibility-checks.md), [scoring.md](scoring.md)). It resolves a YouTube link with the YouTube Data API, the LRCLIB lyrics service and Amazon Nova Micro ([ADR 0003](adr/0003-lrclib-only-lyrics-source.md), [ADR 0009](adr/0009-region-and-bedrock-nova-micro.md)), keeps plans, quotas and vouchers ([ADR 0010](adr/0010-plans-quotas-and-vouchers.md)) and deletes accounts on request.
- **Layers.** Thin handlers, logic modules with no cloud SDK, network or file input and output, and one flat integration module per external system, not a hexagonal design ([ADR 0008](adr/0008-layered-backend-not-hexagonal.md)). The modules are listed in [technical.md](technical.md).
- **Trust.** Every route requires a Cognito access token checked by the gateway and again in the handler; the user id is the verified `sub`, never a request field. Users are created by the owner only.
- **Not in the browser:** secrets, voucher codes and the lyric text of songs the player has not started (the lyric text of a resolved song is sent only when a play starts).

## Content security policy

Set as a `<meta>` tag in `src/frontend/web/index.html` and applied to the release build (`--csp --no-web-resources-cdn`):

| Directive | Value |
|---|---|
| `default-src` | `'none'` |
| `script-src` | `'self' 'wasm-unsafe-eval' https://www.youtube.com` |
| `frame-src` | `https://www.youtube.com https://www.youtube-nocookie.com` |
| `connect-src` | `'self' https://www.youtube.com` |
| `img-src` | `'self' data: blob: https://i.ytimg.com` |
| `style-src` | `'self' 'unsafe-inline'` |
| `font-src` | `'self' data:` |
| `worker-src` | `'self' blob:` |
| `manifest-src` | `'self'` |
| `object-src` | `'none'` |
| `base-uri` | `'self'` |
| `form-action` | `'none'` |

There is no `unsafe-eval` and no inline script. `wasm-unsafe-eval` is allowed because the engine may need it; whether it can be removed was not tested. `style-src 'unsafe-inline'` is present because the engine sets inline styles. All fonts are bundled, so no font origin is allowed. See [ADR 0001](adr/0001-frontend-stack-flutter-web.md), section "Content Security Policy".

### CSP plan for spec 003

The table above is the policy of the build in the repository. It does not yet allow the backend: `connect-src` has only `'self'` and the YouTube origin, so a release build cannot call the API or the sign-in service until spec 003 changes it. The plan:

- `connect-src` gets exactly two more origins: the API origin and `https://cognito-idp.us-east-1.amazonaws.com`. The API origin is a stack output, so the deployment writes it (and the client id and Region) into the build as `--dart-define` values; nothing is committed.
- A `<meta>` policy cannot carry `frame-ancestors`, which browsers ignore there. The host (CloudFront response headers policy, spec 003) sets a response header with `frame-ancestors 'none'`.
- Policies add up: when both a meta tag and a header are present, the browser enforces both, so a header cannot allow an origin that the meta tag blocks. Spec 003 therefore writes the two origins into the policy of the built page (or serves the whole policy from the header and drops the meta tag) and tests the deployed result in a browser.

## Branching and environments

The repository uses gitflow: short-lived branches are merged into `develop` by pull request. `develop` will deploy the `dev` environment from the first deployment spec (spec 003); `main` is reserved for `prod` and deploys nothing yet. The CI runs on pull requests and pushes to both branches ([ADR 0007](adr/0007-gitflow-and-apache-license.md)).

## Resource inventory

As built in spec 002 from `template.yaml` (design version 3.1, 2026-12-06), which is the source of truth; not deployed: the first deployment of `dev` is spec 003. One SAM stack per environment in `us-east-1`, defined in `template.yaml` (transforms `AWS::Serverless-2016-10-31` and `AWS::LanguageExtensions`) with per-environment values in `samconfig.toml`. Names follow `<acronym>-<region>-<context>[-<descriptor>]-<env>` with context `typeoke`; `<env>` is `dev` or `prod`. Tags: the five mandatory tags (`team-owner`, `project-name`, `app-name`, `repo-name`, `env-type`) are set once per environment in the `tags` of `samconfig.toml` (stack tags propagate), plus explicit `UserPoolTags` on the user pool, `ResourceTags` on the budget and `Tags` on the inference profile, which do not reliably take stack tags. Diagrams: [architect_components.png](architect_components.png), [architect_layers.png](architect_layers.png).

| Resource | IaC type | Name in the template (`<env>` = dev, prod) | Purpose | Environments |
|---|---|---|---|---|
| CloudFormation stack | SAM deploy | `stk-useast1-typeoke-<env>` | The whole backend of this spec | dev, prod |
| HTTP API | `AWS::ApiGatewayV2::Api` | `apig-useast1-typeoke-<env>` | Protocol HTTP, CORS allow-list (`CorsConfiguration`) | dev, prod |
| HTTP API stage | `AWS::ApiGatewayV2::Stage` | `$default` (auto deploy) | Access log (fixed JSON format, no headers, body or source IP), per-route throttling (default 1/2, play and account routes 1/3, about 7 requests per second in total; no stage aggregate), no data trace | dev, prod |
| JWT authorizer | `AWS::ApiGatewayV2::Authorizer` | `apiga-useast1-typeoke-jwt-<env>` | Validates the Cognito access token (issuer = pool, audience = client ID) | dev, prod |
| API integrations (x5) | `AWS::ApiGatewayV2::Integration` | (no name) | One per function, `AWS_PROXY`, payload 2.0, `TimeoutInMillis` per function (see "Function configuration") | dev, prod |
| API routes (x7) | `AWS::ApiGatewayV2::Route` | (route key) | Explicit `/v1` methods, `AuthorizationType` `JWT` with the authorizer; no `ANY`, no `OPTIONS` | dev, prod |
| Lambda permission (x7) | `AWS::Lambda::Permission` | (none) | `apigateway.amazonaws.com`, `SourceArn` of the one route: `!Sub arn:aws:execute-api:us-east-1:${AWS::AccountId}:${Api}/$default/<METHOD>/<path>` (for example `.../$default/POST/v1/sessions/*/finish`, `*` only in place of `{sessionId}`); never `/*/*/*` | dev, prod |
| Lambda function (x5) | `AWS::Serverless::Function` (no events) | `fnc-useast1-typeoke-<function>-<env>` (resolve, session, account, voucher, delete) | See "Function configuration" | dev, prod |
| IAM role (x5) | `AWS::IAM::Role` | `iamr-useast1-typeoke-<function>-<env>` | One least-privilege role per function, boundary by name; see "IAM permissions per function" | dev, prod |
| Log group (x5) | `AWS::Logs::LogGroup` | `/aws/lambda/fnc-useast1-typeoke-<function>-<env>` | Function logs, 30 days dev, 90 days prod | dev, prod |
| Log group | `AWS::Logs::LogGroup` | `/aws/vendedlogs/apigateway/apig-useast1-typeoke-<env>/access` | API access logs | dev, prod |
| DynamoDB table | `AWS::DynamoDB::Table` | `tb-useast1-typeoke-data-<env>` | Single table; on demand, `OnDemandThroughput` write 1000 / read 200 (parameters `TableMaxWriteRequestUnits`, `TableMaxReadRequestUnits`; dev; same starting value in prod, reviewed before the prod deploy), PITR 35 days, TTL `expiresAt`, deletion protection and Contributor Insights in prod; Delete/Replace policy from `StatefulRetainPolicy` | dev, prod |
| KMS key + alias | `AWS::KMS::Key`, `AWS::KMS::Alias` | `kms-useast1-typeoke-data-<env>`, `alias/kms-useast1-typeoke-data-<env>` | Table, SecureStrings and alert topic; rotation on; deletion window 7 dev / 30 prod; Retain in prod; see "Key policy and dependency order" | dev, prod |
| Cognito user pool | `AWS::Cognito::UserPool` | `cgnp-useast1-typeoke-<env>` | Admin-created players, Lite tier; deletion protection and Retain in prod | dev, prod |
| Cognito app client | `AWS::Cognito::UserPoolClient` | `cgnc-useast1-typeoke-web-<env>` | Public client, password and refresh flows; access 5 min, refresh 8 h | dev, prod |
| Bedrock application inference profile | `AWS::Bedrock::ApplicationInferenceProfile` | `bdrp-useast1-typeoke-resolve-<env>` (acronym `bdrp` approved by the owner, 2026-12-06) | Stack resource; copies `amazon.nova-micro-v1:0` (the model itself is the regional Bedrock service); tagged, so Bedrock spend is attributable | dev, prod |
| SNS topic + policy + subscription | `AWS::SNS::Topic`, `AWS::SNS::TopicPolicy`, `AWS::SNS::Subscription` | `sns-useast1-typeoke-alerts-<env>` | Alarm e-mail; encrypted with the CMK; TLS-only policy, CloudWatch publish by source account and alarm ARN pattern (`alrm-useast1-typeoke-*-<env>`) | dev, prod |
| CloudWatch alarm | `AWS::CloudWatch::Alarm` | `alrm-useast1-typeoke-bedrock-input-<env>` | Bedrock input tokens per day (dev 100,000) | dev, prod |
| CloudWatch alarm | `AWS::CloudWatch::Alarm` | `alrm-useast1-typeoke-bedrock-output-<env>` | Bedrock output tokens per day (dev 20,000) | dev, prod |
| CloudWatch alarm | `AWS::CloudWatch::Alarm` | `alrm-useast1-typeoke-api-5xx-<env>` | API 5xx | dev, prod |
| CloudWatch alarm | `AWS::CloudWatch::Alarm` | `alrm-useast1-typeoke-lambda-errors-<env>` | Errors and throttles of the five functions (metric math, 10 metrics) | dev, prod |
| CloudWatch alarm | `AWS::CloudWatch::Alarm` | `alrm-useast1-typeoke-ddb-throttle-<env>` | Table read and write throttle events (2 metrics) | dev, prod |
| Budget | `AWS::Budgets::Budget` | `bdg-useast1-typeoke-monthly-<env>` | Monthly cost, e-mail at 80 % and 100 % (dev 10 USD); `BudgetScope` service (8 services, includes Amazon Bedrock; prod adds AWS Backup and AWS X-Ray, service names checked in the spec 003 preflight; in the shared dev account it also counts other workloads) until the `project-name` tag is active, then tag | dev, prod |
| SSM SecureString (x3) | out of band (owner, spec 003) | `/typeoke/<env>/youtube/api-key`, `/typeoke/<env>/voucher/hash-key`, `/typeoke/<env>/lrclib/api-key` | Secrets read at run time, encrypted with the project CMK | dev, prod |
| Backup vault | `AWS::Backup::BackupVault` (`IsProd`) | `bkv-useast1-typeoke-data-prod` | Table recovery points (default `aws/backup` key) | prod only |
| Backup plan + selection | `AWS::Backup::BackupPlan`, `AWS::Backup::BackupSelection` (`IsProd`) | `bkp-useast1-typeoke-data-prod` | Daily backup of the table, 35 days | prod only |
| IAM role | `AWS::IAM::Role` (`IsProd`) | `iamr-useast1-typeoke-backup-prod` | AWS Backup service role (managed backup and restore policies; CMK through the key policy) | prod only |

All alarms: `TreatMissingData` `notBreaching`, alarm and OK actions to the topic. Custom metrics: namespace `Typeoke`, one dimension `service=typeoke` (`POWERTOOLS_SERVICE_NAME`), no dynamic dimensions, exactly eight names: `PlayStarted`, `GuardDenied`, `PlayRejected`, `ParityMismatch`, `ResolutionCounted`, `UpstreamUnavailable`, `VoucherFailed`, `SecretReadError`; reasons go to log lines.

### API layout

The authorizer is an explicit `AWS::ApiGatewayV2::Authorizer` so that it carries the convention name (owner decision, 2026-12-06). SAM `HttpApi` events can only reference authorizers declared in the `HttpApi` `Auth` map, so the API, stage, integrations, routes and permissions are explicit `AWS::ApiGatewayV2` and `AWS::Lambda::Permission` resources, the functions have no `HttpApi` events and there is no OpenAPI `Body` (which also avoids SAM silently dropping CORS settings). The authorizer: `AuthorizerType` `JWT`, `IdentitySource` `$request.header.Authorization`, `JwtConfiguration` issuer `https://cognito-idp.${AWS::Region}.amazonaws.com/<pool id>` built with `!Sub` (the stack deploys in `us-east-1` only, so it equals the `us-east-1` issuer) and audience the app client ID.

Template notes: `IdentitySource` is a list (`[$request.header.Authorization]`); every `RouteSettings` key equals a route key exactly; the stage has `AutoDeploy` `true`; API and stage tags rely on stack tag propagation (check in the first changeset); the `api-5xx` alarm uses the `ApiId` dimension. The checks that need a deployed stack (log delivery permissions, the `$default` segment of the permission `SourceArn`, CORS headers on a gateway-generated 401) are in "Open for spec 003". The app refreshes the access token before it expires, so it works whichever way the 401 check ends.

| Route | Function |
|---|---|
| `POST /v1/songs/resolve` | resolve |
| `POST /v1/sessions`, `POST /v1/sessions/{sessionId}/finish` | session |
| `GET /v1/me`, `GET /v1/me/plays` | account |
| `POST /v1/me/vouchers` | voucher |
| `DELETE /v1/me` | delete |

### Function configuration

All functions: python3.14, arm64, Powertools 3.x, `POWERTOOLS_SERVICE_NAME=typeoke`, `LOG_LEVEL` (parameter), `TABLE_NAME` (`!Ref`). Values come from `!Ref`, `!GetAtt` or template parameters, never secrets; the code has no literal defaults and fails closed when a variable is empty. Rule: the integration timeout is the function timeout plus 2 to 3 s and never above 30 s (HTTP API limit), so the function always answers before the gateway gives up (owner decision FN-TIMEOUT-01, 2026-12-12: session 25 s / 28 s, account and voucher 15 s / 18 s). Session, account and voucher start a storage call only when the time left before their request deadline (23 s for session and 14 s for account and voucher, each 1 to 2 s under the function timeout; owner decision FN-DEADLINE-02) covers that worst case; otherwise they answer the controlled storage error instead of being killed. The DynamoDB and Cognito clients use connect 2 s, read 3 s and 2 total attempts, so one call takes at most 11 s (`CALL_WORST_CASE_SECONDS`, AWS-RETRY-01). The delete function starts a call only when its remaining 15 s budget covers that worst case; otherwise it answers `DELETION_INCOMPLETE` for a retry (DELETE-DEADLINE-01).

| Function | Memory | Function timeout | Integration timeout | Extra environment variables |
|---|---|---|---|---|
| resolve | 256 MB | 25 s (request deadline 14 s) | 28 s | `BEDROCK_MODEL_ID` (inference profile ARN), `BEDROCK_OUTPUT_MODE` (`tool`, `any` or `text`), `YOUTUBE_KEY_PARAM_NAME`, `LRCLIB_KEY_PARAM_NAME`, `LRCLIB_USER_AGENT`, `USER_POOL_ID`, `APP_CLIENT_ID` |
| session | 1024 MB | 25 s (request deadline 23 s) | 28 s | `GUARD_MODE`, `MAX_PLAN_DAILY_SESSIONS` (default 100), `USER_POOL_ID`, `APP_CLIENT_ID` |
| account | 256 MB | 15 s (request deadline 14 s) | 18 s | `MAX_PLAN_DAILY_SESSIONS` (default 100), `USER_POOL_ID`, `APP_CLIENT_ID` |
| voucher | 256 MB | 15 s (request deadline 14 s) | 18 s | `VOUCHER_KEY_PARAM_NAME`, `GUARD_MODE`, `USER_POOL_ID`, `APP_CLIENT_ID` |
| delete | 256 MB | 18 s (internal deadline 15 s, then `DELETION_INCOMPLETE` for a retry) | 20 s | `USER_POOL_ID`, `APP_CLIENT_ID` |

### IAM permissions per function

Every role: `logs:CreateLogStream` and `logs:PutLogEvents` on its own log group; in prod `xray:PutTraceSegments` and `xray:PutTelemetryRecords`. DynamoDB statements are on the table ARN with `dynamodb:LeadingKeys` (`ForAllValues:StringLike`) limited to the key prefixes shown. IAM has no `TransactWriteItems` action: a transaction needs the item actions it contains.

| Role | Permissions |
|---|---|
| resolve | `GetItem`, `PutItem`, `UpdateItem` (`SONG#*`, `USER#*`); `bedrock:InvokeModel` on the inference profile ARN and the foundation-model ARN it copies; `ssm:GetParameter` on the YouTube and LRCLIB parameters (KMS through the key policy, see below) |
| session | `GetItem` (`USER#*`, `SONG#*`); `PutItem`, `UpdateItem` (`USER#*` only: the shared song cache is never written, review 5.6 M2); no `Query` and no `ConditionCheckItem` (review 5.3 M1) |
| account | `GetItem`, `Query` (`USER#*`) |
| voucher | `GetItem`, `PutItem`, `UpdateItem`, `ConditionCheckItem` (`USER#*`, `VOUCHER#*`); `ssm:GetParameter` on the hash key (KMS through the key policy, see below) |
| delete | `PutItem` (tombstone), `Query`, `DeleteItem`, `BatchWriteItem` (`USER#*`); a second statement with only `UpdateItem` on `VOUCHER#*` and `dynamodb:Attributes` = `usedBy`, `PK`, `SK` (key attributes the condition reads, never written; `ReturnValues` stays `NONE`; the first dev run of the voucher detach confirms them) (the code adds `attribute_exists(PK)`, so the update never creates an item); `cognito-idp:AdminUserGlobalSignOut`, `cognito-idp:AdminDeleteUser` on the pool ARN |

### Key policy and dependency order

- Roles never `Ref` or `GetAtt` the key, the table, the topic or the parameters: the table ARN, parameter ARNs and topic ARN are built with `!Sub` from the fixed names. The roles have no KMS statements: the key policy grants the data plane directly by role ARN (the account root keeps only the administration actions, so IAM statements would be redundant). Removed in 3.1 (review L3).
- The key policy names its principals with `!Sub` from fixed names: the five function roles, the owner role (`OwnerRoleName`) and the baseline deploy role (`DeployRoleName`). Data-plane statements, each with `kms:ViaService` and `kms:CallerAccount`:
  - via `dynamodb.us-east-1.amazonaws.com`: the five function roles, the owner role and (prod) the backup role: `kms:Encrypt`, `kms:Decrypt`, `kms:ReEncrypt*`, `kms:GenerateDataKey*`, `kms:DescribeKey`, and `kms:CreateGrant` with `kms:GrantIsForAWSResource` `true`;
  - via `ssm.us-east-1.amazonaws.com`: resolve and voucher `kms:Decrypt`; the owner role `kms:Encrypt`, `kms:Decrypt`, `kms:DescribeKey` (standard-tier SecureStrings use Encrypt and Decrypt directly).
  - Both lists follow documented behaviour and are proven on the first dev deployment (see "Open for spec 003"); a missing action is added there, never a wildcard.
- KMS rejects a key policy whose principal does not exist yet, so the key has `DependsOn` on the five function roles; the deploy and owner roles must exist before the first deployment (checked read-only in the spec 003 preflight). IAM eventual consistency can still make a first create fail with "invalid principal" even with `DependsOn`: the runbook says retry the deployment once. If it happens again, switch the data-plane statements to `Principal` the account root with `ArnLike` `aws:PrincipalArn` on the same role ARNs (no existence check, no `DependsOn`), which then needs IAM statements on each role with `Resource` `arn:aws:kms:us-east-1:${AWS::AccountId}:key/*` and `ForAnyValue:StringEquals` `kms:ResourceAliases` = `alias/kms-useast1-typeoke-data-<env>` (multi-valued key) plus `kms:ViaService`.
- The prod-only backup role enters the key policy through `Fn::If` `IsProd` with `!GetAtt` (one direction only: the backup role never references the key), so the dependency exists in prod only and there is no cycle.
- Order of creation: roles -> key and alias -> table, topic -> functions, integrations, routes. Table use of the key needs no IAM statement (key policy data-plane statement with `kms:ViaService` `dynamodb.us-east-1.amazonaws.com`).

### Table item layout

Partition key `PK`, sort key `SK`, TTL attribute `expiresAt`, no GSI. `SONG#<videoId>` holds either the resolved song and timeline (30 days) or a negative result (24 hours) storing its outcome code: `NO_SYNCED_LYRICS`, `UNSUPPORTED_LANGUAGE` or `NOT_A_SONG` (4.17); a malformed model output (`SONG_NOT_IDENTIFIED`) and `UPSTREAM_UNAVAILABLE` are never cached. Under `USER#<sub>`: `PLAN`, `DAY#<date>` counters (2 days), `TOTAL`, `CURRENT`, `SESSION#<id>` (session expiry + 1 day), `PLAY#<startedAt>#<sessionId>` (permanent by requirement), `LOG#...` (gzip event log up to 400 KB, 90 days), `VOUCHER#...` and the deletion tombstone `DELETED` (1 hour). `VOUCHER#<hmac>` / `META` holds an issued voucher, with `expiresAt` = redemption deadline + 30 days whether redeemed or not (after that an old code is unknown and gets the same `VOUCHER_INVALID`); the player's plan lives in `PLAN`, not in the voucher item.

- **TTL is cleanup only.** DynamoDB deletes expired items lazily (not at the exact time), so the code never trusts presence: every read of `SONG#` (positive and negative) and `SESSION#` compares `expiresAt` with now and treats an expired item as absent (4.12 resolve again, 7.2 `SONG_NOT_RESOLVED`; lyrics older than 30 days are never served). `DAY#` needs no check (the key is per date). The `DELETED` tombstone is honoured whatever its `expiresAt` (a stale tombstone fails closed). Plan and voucher validity use their own expiry attributes, not TTL. One unit test per item type with an expired but present item.
- **Plays and sessions.** The session-start transaction writes the `DAY#` counter, `CURRENT`, `SESSION#<id>` (timeline snapshot, settings, deadline = start + duration + 15 min, and the `PLAY#` sort key) and `PLAY#<startedAt>#<sessionId>` with status `started` and the same deadline; if `CURRENT` points to an unfinished, unexpired play, that `PLAY#` is set to `abandoned` and its `SESSION#` is marked finished in the same transaction (7.11). Finish updates the `PLAY#` to `accepted` or `rejected` (conditioned on status `started`). History reads only `PLAY#` items (newest first); a `started` play past its deadline is shown as `expired` (derived at read, A12), while a `started` play still inside its deadline is not listed (PLAY-OPEN-01), so a page may hold fewer than 20 entries and `next` still leads to the rest. Abandoned and expired plays stay in history, and counted, after `SESSION#` is removed. A finish after the `SESSION#` cleanup (more than a day after expiry) answers `SESSION_NOT_FOUND` (7.4).

### Deployment inputs (spec 003)

- GitHub environments `dev` (branch `develop`) and `prod` (branch `main`) with environment secrets `AWS_DEPLOY_ROLE_ARN` and `ALERT_EMAIL`; the OIDC trust is pinned to `repo:<owner>/typeoke:environment:<env>`; `id-token: write` only on the deploy job; no `secrets: inherit`; no long-lived or third-party keys in GitHub.
- Template parameters take names (boundary policy, deploy role, owner role) and build ARNs with `!Sub` and `AWS::AccountId`; `samconfig.toml` uses `resolve_s3 = true`. `AlertEmail` is `NoEcho`, passed through `env:` (never `${{ secrets.X }}` inside `run:`), regex-validated and used only by the SNS subscription and the budget; never `sam deploy --guided` with real values; `samconfig.local.toml` is ignored by git. A CI text check rejects 12-digit numbers and e-mail literals in `template.yaml` and `samconfig.toml`.
- Prod blocker 10 is enforced by the template: parameter `ProdCostLimitsReviewed` (default `no`; `samconfig.toml` prod keeps `no`) and a `ProdSettings` Rule that refuses a prod deployment until the owner reviews `BudgetAmount`, the two Bedrock token thresholds, the throttling values and the table ceilings, edits them and sets `yes`. Any reviewed value passes. CONC-01 (reserved concurrency) has its own assertions.
- Web bundle (public by design: API URL, client ID, region) gets its values as `--dart-define` from stack outputs at deploy time, with no committed configuration; never keys, credentials, simulated-server fakes or source maps. The release-output check adds gitleaks on `build/web`, the account-ID and e-mail regex and the fake sign-in markers.
- Dev teardown: with `StatefulRetainPolicy` `Delete` and a 7-day key window, deleting the dev stack schedules the key for deletion while the three SecureStrings (created out of band) remain and become unreadable. After re-creating the stack, put the three values again with `--overwrite` and the new key alias (a new dev hash key invalidates unredeemed dev vouchers), or delete them together with the stack. The runbook in [technical.md](technical.md) has this step.

### Cost

All figures are **estimates** from the final FinOps estimate of task 6.4 (2026-12-13), in USD per month for `us-east-1`. Prices are list prices recalled by the estimate and **not verified** against the AWS Pricing API (spec 003 preflight repeats it). No free tier is assumed. Volume assumption: a handful of invited players, about 5, a few plays each per day.

Drivers. Always on, per environment: 1 KMS key, 5 alarms over 15 metrics (Bedrock 2, API 1, Lambda errors and throttles 10, DynamoDB throttles 2), 8 custom metrics with one dimension, 1 SNS topic, 1 budget, 3 SSM standard parameters. Per use: Lambda (resolve 256 MB up to 13 s per new song, session 1024 MB up to 2 s per finish, others 256 MB under 1 s), HTTP API requests, DynamoDB on demand (play logs up to 400 KB, 90-day TTL) and PITR, CloudWatch Logs ingestion, KMS requests, and Bedrock Nova Micro (at most 10 new songs per player per day, about 1,000 input and 150 output tokens each). Prod only: AWS Backup (daily, 35 days), X-Ray sampling and Contributor Insights on the table. Not present: NAT, VPC endpoints, provisioned capacity, WAF (DEVEXC-01), hosting (spec 003).

| Case | dev | prod | Notes |
|---|---|---|---|
| Normal use, 1 player, 10 plays a day | about 5.0 | about 7.1 | Fixed costs dominate: KMS 1.00, alarms 1.50, custom metrics 2.40, PITR 0.05; prod adds Contributor Insights 2.00 (4 rules, count not verified) and Backup 0.05 |
| Normal use, 5 players, 5 plays a day each | about 5.1 | about 7.2 | Usage adds 0.03 to 0.17 |
| Abuse bound A: 5 players, all on plan `max`, always at the ceiling | about 0.34 a day, about 11 a month with storage growth | not estimated | The 10 USD budget is reached on day 27 of the month. Bedrock use is capped by 10 counted resolutions per player per day |
| Abuse bound B: one signed-in client looping at the route throttle (about 7 requests per second) | about 54 a month of usage, 1.97 a day with fixed costs | about 2.63 a day | The 10 USD budget is reached on day 6 in dev and day 4 in prod. Unsigned clients cost the API only: about 0.69 a day |

Larger scales (a small company or a large enterprise) were not estimated: the product is invite-only and the plan `max` ceiling and the throttling values bound the cost, so a wider audience needs a new estimate and a new decision. The budget (10 USD in dev) only notifies at 80 % and 100 %; it stops nothing. The cost levers are the daily resolve counter, the per-route throttling, the reserved concurrency (needed before prod) and the table ceilings; changing them is a reviewed deployment, and prod refuses to deploy until the owner has reviewed them (`ProdCostLimitsReviewed`).

Not in this spec: S3 web bucket, CloudFront distribution and response headers policy (spec 003); custom domain, certificate and DNS (FUT-02); VPC (none needed).

## Open for spec 003

Offline checks cannot prove these; they need the first `dev` deployment, an action by the owner outside the repository, or the prod design. They are not defects of the build. Spec 003 closes them in its preflight and smoke test, and the prod items before any prod deployment.

| Id | Item |
|---|---|
| N-01 | The deploy role and its boundary allow the log-delivery actions that CloudFormation needs for HTTP API access logs |
| N-02 | The deploy role's administration statement in the key policy has the actions needed to create the table with the project key (`kms:DescribeKey`, `kms:CreateGrant`) |
| N-03 | The KMS data-plane action lists for DynamoDB and SSM work on the first deployment; the `account` and `session` roles may then be narrowed |
| N-04 | The deploy role and the owner role named by `DeployRoleName` and `OwnerRoleName` exist before the first deployment; the "invalid principal" retry of the runbook |
| N-05 | The application inference profile can be created from the Nova Micro foundation model; if refused, the fallback leaves `us-east-1` and needs an owner decision; one smoke call through the profile |
| N-06 | Forced tool use against the deployed `BedrockOutputMode` default (verified once on the model id, [ADR 0009](adr/0009-region-and-bedrock-nova-micro.md)) |
| N-07 | The Bedrock token metric dimension used by the two token alarms matches what the profile publishes |
| N-08 | A gateway-generated 401 carries the CORS headers and the authorizer body; the `$default` segment of the permission `SourceArn` is accepted |
| N-09 | `Ref` in `DeletionPolicy` under `AWS::LanguageExtensions` as shown in the changeset |
| N-10 | `sam build` with Python 3.14 and the Makefile install works and the artifact size is acceptable; the route throttle is app-wide, not per player |
| N-11 | Cognito lockout thresholds and message texts match the app's error mapping |
| N-12 | The three SecureStrings are created with the project key; the alert e-mail subscription is confirmed; the budget is switched to the `project-name` tag filter once the tag is active |
| N-13 | CSP changes of "CSP plan for spec 003" are deployed and tested; web values come from stack outputs |
| N-14 | FinOps estimate repeated with verified prices; Lambda concurrency quota request (CONC-01); first deployment with `GuardMode` `log-only`, then `enforce` |
| N-15 | Cognito preflight (LITE tier properties, e-mail sender quota, final `UsernameAttributes` and `Schema`, refresh token settings, execution-role check, deploy-role actions for Cognito and the authorizer); prod CORS origins are https only (checked by the deploy workflow, because the template pattern also admits localhost for dev); default-route throttle scope; CloudWatch Logs resource policy limit; a prod changeset with reserved concurrency 0 is refused |
| N-16 | The permissions boundary contents and the Cognito Region pinned in the app match the deployed pool |
| N-17 | The YouTube Data API daily quota is enough for the resolve route throttle (about 86,400 calls a day at 1 request per second); the API key is restricted to that API; a short cache of failed lookups and a per-player cap if the quota is lower (QG-004) |
| N-18 | The prod restore runbook re-applies deletions or tombstones; the tombstone stays until the user is removed from the pool |
| N-19 | The backup plan is deployed and one restore is tested |
| N-20 | The prod deploy blockers 1 to 10 of the design review: concurrency quota, review of the missing WAF and CloudFront, backup restore, retain policy and key window shown in the prod changeset, forced tool use, cost tag, alarm subscription, user pool WAF decision, X-Ray and Contributor Insights, prod throttling and table throughput |
| N-21 | A customer key for the log groups in prod (CW-07) |
| N-22 | Performance targets (cached song under 1 s at the 95th percentile, new song under 15 s, finish under 2 s), memory and cold-start tuning |
| N-23 | GitHub environments `dev` and `prod`, OIDC trust pinned per environment, deploy job with `id-token: write` only there, branch protection, `develop` as default branch |
| N-24 | Dev smoke test: three real songs in English and Spanish, one resolve through the profile, voucher redemption, account deletion end to end |
| N-25 | CHECKOV-02: replace the factory checkov step with the project's own rule set, remove the 12 Metadata blocks (22 skip ids), request exceptions in the rules repository (first pull request of spec 003) |

## Decision records

| ADR | Title |
|---|---|
| [0001](adr/0001-frontend-stack-flutter-web.md) | Frontend stack, Flutter web |
| [0002](adr/0002-no-youtube-audio-or-video-handling.md) | No handling of YouTube audio or video |
| [0003](adr/0003-lrclib-only-lyrics-source.md) | LRCLIB as the only lyrics source |
| [0004](adr/0004-youtube-player-policy-compliance.md) | YouTube player policy compliance |
| [0005](adr/0005-aws-sam-infrastructure.md) | AWS SAM as the infrastructure tool |
| [0006](adr/0006-two-scoring-implementations-golden-vectors.md) | Two scoring implementations kept equal by golden vectors |
| [0007](adr/0007-gitflow-and-apache-license.md) | Gitflow and the Apache-2.0 license |
| [0008](adr/0008-layered-backend-not-hexagonal.md) | Simple layered backend instead of a hexagonal architecture |
| [0009](adr/0009-region-and-bedrock-nova-micro.md) | Region us-east-1 and Amazon Nova Micro for song resolution |
| [0010](adr/0010-plans-quotas-and-vouchers.md) | Plans, daily quotas, the plan guard and vouchers |
| [0011](adr/0011-session-plausibility-checks.md) | Plausibility checks on a finished session |
| [0012](adr/0012-lrclib-registration-snyk-and-iac-checks.md) | LRCLIB registration, no Snyk, and the offline checks of the template |

Statuses are in the [index](adr/README.md). ADRs 0003 and 0005 to 0012 are implemented in the template and the backend and run only after the first deployment.
