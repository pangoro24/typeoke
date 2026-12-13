# Typeoke: architecture

Structure of the baseline. Behavior is in [functional.md](functional.md), tooling in [technical.md](technical.md).

## Scope of this document

The baseline deploys nothing. There is no cloud resource, no backend API, no database and no hosting: the game is a static web application that runs in a desktop browser and is built and tested in CI only. For that reason this document has no resource inventory and no cost table (cost: 0 USD). They arrive with the first deployment spec ("spec 003" in the project plan, which creates the dev environment), together with the component and layer diagrams.

## Browser-only architecture

```
 Browser (desktop)
 +-------------------------------------------------------------+
 |  Flutter web application (Dart)                             |
 |    ui/        screens: song list, game, results             |
 |    game/      session, typing buffer, clocks, breakdown     |
 |    scoring/   live scoring engine (integers, code points)   |
 |    fixtures/  loads and validates the bundled songs         |
 |    player/    the only code that talks to the YouTube API   |
 |  Bundled assets: two fixture songs, Roboto fonts            |
 +-------------------------------------------------------------+
        | iframe + IFrame Player API (script from youtube.com)
        v
   Official YouTube player (audio and video stay inside it)
```

- All game logic and scoring run in the browser; the fixtures are read from the application bundle and nothing is sent to any server of the project. Nothing is stored in the browser.
- The video is shown only through the official YouTube embedded player; the application reads the playhead time and player state from the documented API and never touches audio or video data ([ADR 0002](adr/0002-no-youtube-audio-or-video-handling.md), [ADR 0004](adr/0004-youtube-player-policy-compliance.md)).
- The scoring rules exist twice, a Python library that will be authoritative on the server and the Dart engine used live, kept equal by shared golden vectors ([ADR 0006](adr/0006-two-scoring-implementations-golden-vectors.md), [scoring.md](scoring.md)). In the baseline the Python library is built and tested but not deployed.
- The Python side is a simple layered design (logic modules with no cloud SDK, network or file input and output), not a hexagonal one ([ADR 0008](adr/0008-layered-backend-not-hexagonal.md)); handlers and integration modules arrive in the backend spec ("spec 002": API, sign-in, song resolution, persistence).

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

## Branching and environments

The repository uses gitflow: short-lived branches are merged into `develop` by pull request. `develop` will deploy the `dev` environment from the first deployment spec; `main` is reserved for `prod` and deploys nothing yet. The CI runs on pull requests and pushes to both branches ([ADR 0007](adr/0007-gitflow-and-apache-license.md)).

## Resource inventory

Planned in spec 002 (design version 3.1, 2026-12-06; not deployed: the first deployment of `dev` is spec 003). One SAM stack per environment in `us-east-1`, defined in `template.yaml` (transforms `AWS::Serverless-2016-10-31` and `AWS::LanguageExtensions`) with per-environment values in `samconfig.toml`. Names follow `<acronym>-<region>-<context>[-<descriptor>]-<env>` with context `typeoke`; `<env>` is `dev` or `prod`. Tags: the five mandatory tags (`team-owner`, `project-name`, `app-name`, `repo-name`, `env-type`) are set once per environment in the `tags` of `samconfig.toml` (stack tags propagate), plus explicit `UserPoolTags` on the user pool, `ResourceTags` on the budget and `Tags` on the inference profile, which do not reliably take stack tags. Diagrams: [architect_components.png](architect_components.png), [architect_layers.png](architect_layers.png).

| Resource | IaC type | Planned name (`<env>` = dev, prod) | Purpose | Environments |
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
| Budget | `AWS::Budgets::Budget` | `bdg-useast1-typeoke-monthly-<env>` | Monthly cost, e-mail at 80 % and 100 % (dev 10 USD); `BudgetScope` service (8 services, includes Amazon Bedrock; prod adds AWS Backup and AWS X-Ray, names checked in the spec 003 preflight; in the shared dev account it also counts other workloads) until the `project-name` tag is active, then tag | dev, prod |
| SSM SecureString (x3) | out of band (owner, spec 003) | `/typeoke/<env>/youtube/api-key`, `/typeoke/<env>/voucher/hash-key`, `/typeoke/<env>/lrclib/api-key` | Secrets read at run time, encrypted with the project CMK | dev, prod |
| Backup vault | `AWS::Backup::BackupVault` (`IsProd`) | `bkv-useast1-typeoke-data-prod` | Table recovery points (default `aws/backup` key) | prod only |
| Backup plan + selection | `AWS::Backup::BackupPlan`, `AWS::Backup::BackupSelection` (`IsProd`) | `bkp-useast1-typeoke-data-prod` | Daily backup of the table, 35 days | prod only |
| IAM role | `AWS::IAM::Role` (`IsProd`) | `iamr-useast1-typeoke-backup-prod` | AWS Backup service role (managed backup and restore policies; CMK through the key policy) | prod only |

All alarms: `TreatMissingData` `notBreaching`, alarm and OK actions to the topic. Custom metrics: namespace `Typeoke`, one dimension `service=typeoke` (`POWERTOOLS_SERVICE_NAME`), no dynamic dimensions, exactly eight names: `PlayStarted`, `GuardDenied`, `PlayRejected`, `ParityMismatch`, `ResolutionCounted`, `UpstreamUnavailable`, `VoucherFailed`, `SecretReadError`; reasons go to log lines.

### API layout

The authorizer is an explicit `AWS::ApiGatewayV2::Authorizer` so that it carries the convention name (owner decision, 2026-12-06). SAM `HttpApi` events can only reference authorizers declared in the `HttpApi` `Auth` map, so the API, stage, integrations, routes and permissions are explicit `AWS::ApiGatewayV2` and `AWS::Lambda::Permission` resources, the functions have no `HttpApi` events and there is no OpenAPI `Body` (which also avoids SAM silently dropping CORS settings). The authorizer: `AuthorizerType` `JWT`, `IdentitySource` `$request.header.Authorization`, `JwtConfiguration` issuer `https://cognito-idp.${AWS::Region}.amazonaws.com/<pool id>` built with `!Sub` (the stack deploys in `us-east-1` only, so it equals the `us-east-1` issuer) and audience the app client ID.

Template notes: `IdentitySource` is a list (`[$request.header.Authorization]`); every `RouteSettings` key equals a route key exactly; the stage has `AutoDeploy` `true`; API and stage tags rely on stack tag propagation (check in the first changeset); the `api-5xx` alarm uses the `ApiId` dimension. To verify (not verified in the design): the deploy role and its boundary allow the log-delivery actions CloudFormation needs for HTTP API access logs (`logs:CreateLogDelivery`, `logs:PutResourcePolicy`, `logs:DescribeResourcePolicies` and related; spec 003 preflight); the `$default` stage segment of the permission `SourceArn` (if invocation is refused, `*` for the stage segment only, method and path stay specific; milestone 1); a gateway-generated 401 carries the CORS headers, since the app's refresh logic must see a 401 and not a network error (milestone 1; if not, the app refreshes before the access token's `exp`).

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
| resolve | 256 MB | 25 s (request deadline 14 s) | 28 s | `BEDROCK_MODEL_ID` (inference profile ARN), `YOUTUBE_KEY_PARAM_NAME`, `LRCLIB_KEY_PARAM_NAME`, `LRCLIB_USER_AGENT`, `USER_POOL_ID`, `APP_CLIENT_ID` |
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
| delete | `PutItem` (tombstone), `Query`, `DeleteItem`, `BatchWriteItem` (`USER#*`); a second statement with only `UpdateItem` on `VOUCHER#*` and `dynamodb:Attributes` = `usedBy`, `PK`, `SK` (key attributes the condition reads, never written; to be confirmed on the first dev run of the voucher detach, `ReturnValues` stays `NONE`) (the code adds `attribute_exists(PK)`, so the update never creates an item); `cognito-idp:AdminUserGlobalSignOut`, `cognito-idp:AdminDeleteUser` on the pool ARN |

### Key policy and dependency order

- Roles never `Ref` or `GetAtt` the key, the table, the topic or the parameters: the table ARN, parameter ARNs and topic ARN are built with `!Sub` from the fixed names. The roles have no KMS statements: the key policy grants the data plane directly by role ARN (the account root keeps only the administration actions, so IAM statements would be redundant). Removed in 3.1 (review L3).
- The key policy names its principals with `!Sub` from fixed names: the five function roles, the owner role (`OwnerRoleName`) and the baseline deploy role (`DeployRoleName`). Data-plane statements, each with `kms:ViaService` and `kms:CallerAccount`:
  - via `dynamodb.us-east-1.amazonaws.com`: the five function roles, the owner role and (prod) the backup role: `kms:Encrypt`, `kms:Decrypt`, `kms:ReEncrypt*`, `kms:GenerateDataKey*`, `kms:DescribeKey`, and `kms:CreateGrant` with `kms:GrantIsForAWSResource` `true`;
  - via `ssm.us-east-1.amazonaws.com`: resolve and voucher `kms:Decrypt`; the owner role `kms:Encrypt`, `kms:Decrypt`, `kms:DescribeKey` (standard-tier SecureStrings use Encrypt and Decrypt directly).
  - Both lists are NOT VERIFIED (documented behaviour, checked on the first dev deployment; add a missing action there, never a wildcard).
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
- Dev teardown: with `StatefulRetainPolicy` `Delete` and a 7-day key window, deleting the dev stack schedules the key for deletion while the three SecureStrings (created out of band) remain and become unreadable. After re-creating the stack, put the three values again with `--overwrite` and the new key alias (a new dev hash key invalidates unredeemed dev vouchers), or delete them together with the stack. This step goes into the runbook in `docs/technical.md` (milestone 6).

### Cost drivers (input for the cost estimate)

- Always on, per environment: 1 KMS CMK; 5 alarms over 15 metrics (Bedrock 2, API 1, Lambda errors and throttles 10, DynamoDB throttles 2); 8 custom metrics with one dimension; 1 SNS topic; 1 budget; 3 SSM standard parameters (free tier).
- Per use: 5 Lambda functions arm64 (resolve 256 MB up to 13 s per new song; session 1024 MB up to 2 s per finish; others 256 MB under 1 s); HTTP API requests; DynamoDB on demand (items up to 400 KB per finished play log, 90-day TTL) and PITR on the table size; CloudWatch Logs ingestion (30 days dev, 90 days prod); KMS requests (DynamoDB, SSM, SNS).
- Bedrock Nova Micro: at most 10 new-song resolutions per player per day, about 1,000 input and 150 output tokens each; alarms at 100,000 input and 20,000 output tokens per day (dev).
- Volume assumption: a handful of invited players (about 5), a few plays per player per day; plan `max` bounded by the daily ceiling of 100 sessions.
- Prod only: AWS Backup daily, 35-day retention of the table; X-Ray sampled traces; Contributor Insights on the table.
- Not present: NAT, VPC endpoints, provisioned capacity, WAF (DEVEXC-01), hosting (spec 003).

Not in this spec: S3 web bucket, CloudFront distribution and response headers policy (spec 003); custom domain, certificate and DNS (FUT-02); VPC (none needed).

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

ADRs 0003 and 0005 record choices for the backend and infrastructure that are implemented in later specs; nothing of them is built in the baseline.
