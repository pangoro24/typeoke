# Typeoke: technical description

How the baseline is built, checked and kept consistent. Product behavior is in [functional.md](functional.md), structure and security posture in [architecture.md](architecture.md), scoring rules in [scoring.md](scoring.md). Commands are run from the repository root unless stated.

## Stack and versions

| Part | Version | Where it is pinned |
|---|---|---|
| Flutter / Dart (web target) | 3.50.1 / 3.14.0 | `src/frontend/pubspec.yaml`, `pubspec.lock`, CI |
| Frontend packages | `intl` 0.20.3, `material_ui` 1.12.0, `web` 1.1.2; dev: `flutter_lints` 6.0.0 | `src/frontend/pubspec.yaml` |
| Python | 3.14 (`>=3.14,<3.15`), no runtime dependencies | `src/backend/.python-version`, `pyproject.toml` |
| Python dev tools | ruff 0.17.6, mypy 2.4.1 (strict), pytest 9.2.0, pytest-cov 7.1.0, jsonschema 4.26.0 | `src/backend/pyproject.toml`, `uv.lock` |
| uv | 0.13.5 in CI | `.github/workflows/ci.yml` |
| Unicode data | 16.0.0 (Python 3.14 `unicodedata`) | [scoring.md](scoring.md) section 1.7 |
| Font | Roboto Regular and Medium, bundled (Apache-2.0) | `src/frontend/assets/fonts/` |

The stack decision, including the viability result and its accepted failures, is [ADR 0001](adr/0001-frontend-stack-flutter-web.md); a later performance review is in [stack-performance-review-001.md](stack-performance-review-001.md). The viability check was measured on Flutter 3.47.5; the project moved to 3.50.1 afterwards.

## Repository layout

```
.github/workflows/ci.yml     CI (jobs python, flutter, parity, security)
.github/dependabot.yml       weekly updates for uv, pub and GitHub Actions, target branch develop
docs/                        this documentation, scoring.md, adr/
scripts/                     helper scripts (checks, generators)
src/backend/typeoke_core/    Python scoring library: config, models, scoring, timeline
src/backend/tests/           pytest suite (also tests the scripts)
src/frontend/lib/            Dart app: scoring/, game/, ui/, player/, fixtures/, l10n/, viability/
src/frontend/test/           Dart tests, goldens in test/goldens/images
src/frontend/assets/         fixtures/ (two songs) and fonts/
src/frontend/web/            index.html (with the content security policy), favicon
testdata/                    fixture.schema.json, scoring/ (config, vector schema, golden vectors)
```

`src/frontend/lib/viability/` is the kept prototype of the viability check; the application does not import it, and it is excluded from the coverage figure. Application code outside it: `ui/` (screens), `game/` (session, typing buffer, clocks, results breakdown, settings), `player/` (the only code that talks to the YouTube IFrame Player API, through `package:web`), `fixtures/` (loading and validation of song files), `l10n/` (English and Spanish ARB files and generated localizations).

## Scoring modules and parity

- **Python (authoritative):** `src/backend/typeoke_core/scoring.py` (text normalization, accuracy, tiers, points, combo, replay of an event log, `score_play`), `timeline.py` (word times of a song, the rule of scoring.md section 6), `models.py` (events, results, JSON parsing and rejection reasons) and `config.py` (the constants of scoring.md section 2). The package imports nothing from the standard library that does input or output, and no cloud SDK or network client; `tests/test_import_rules.py` enforces it with the `ast` module.
- **Dart (live):** `src/frontend/lib/scoring/` (`engine.dart` incremental engine and `replay`, `rules.dart`, `text.dart`, `models.dart`, `config.dart`, and generated `unicode_tables.dart`). Integers only, no `double`; text is handled by code points. The Dart side does not apply the word-time rule: it receives timelines that already carry word times.
- **Unicode tables:** `unicode_tables.dart` is generated from the Python Unicode database by `scripts/generate_dart_unicode_tables.py` (`--check` fails when the file differs). Run it only with the project's `uv` Python 3.14, never the system `python3`, which has another Unicode version.
- **Golden vectors:** `testdata/scoring/vectors/*.json` (75 files, each with timeline, settings, event log and the expected result or rejection), `config.json` (canonical constants) and `vector.schema.json`. Both suites run every vector: Python in `tests/test_vectors.py`, Dart in `test/scoring/vectors_test.dart` (event by event and through `replay`). Each writes a report, `build/vector-report-python.json` and `build/vector-report-dart.json`.
- **Parity check:** `scripts/check_vector_parity.py <python report> <dart report> <vectors dir>` fails when a report is missing or malformed, the names differ from the files of the vectors directory, the two sets of names differ, or any vector failed.
- **Played recordings:** the Dart game tests export plays (`build/play-export-*.json`); the `parity` job validates them and scores them in Python (`tests/test_vectors.py`, tests selected by `-k "exported or exports"`, with `REQUIRE_PLAY_EXPORTS=1`). A development build of the app can also export a recording from the results view; a release build has no export.
- **Rule changes:** one pull request updates scoring.md, the vectors and both implementations ([ADR 0006](adr/0006-two-scoring-implementations-golden-vectors.md)). Coverage bars: 100 % of `scoring.py` and `timeline.py`, 100 % of every file under `lib/scoring/`.
- **Known difference:** on Flutter web a whole double such as `1.0` decodes as an integer, which Python and the Dart VM reject; the owner accepted it and the tests that depend on it are skipped on web (scoring.md section 1.5).

## Fixtures and the helper script

A fixture is a JSON song file in `src/frontend/assets/fixtures/` validated by `testdata/fixture.schema.json` (definition `#/$defs/fullSong` for a finished song). The author writes `title`, `language` (`en` or `es`), `duration_s` (1 to 300), `video_id` (11 characters) and, per line, `start_ms` and `text`. Line ends and word times are generated, never written by hand:

```
uv run --project src/backend python scripts/generate_fixture.py --write FILE...
uv run --project src/backend python scripts/generate_fixture.py --check FILE...
```

`--check` compares bytes (CRLF or a missing final newline are differences). Exit codes: 0 clean, 1 a `--check` difference, 2 invalid input. Rules: times are integers; every line end and word time fits in `duration_s`; a placeholder video id (empty, null or one character repeated 11 times) is refused unless `--allow-missing-video` is given, and then the file is only a draft. `tests/test_fixtures.py` re-renders the committed fixtures with the same code, so a hand-edited time fails the build. The two fixtures use a public embeddable YouTube video and the synthetic lyrics are written for the project. The app validates every fixture again when it starts (`lib/fixtures/fixture_loader.dart`); an invalid one is listed as unavailable.

## Continuous integration

`.github/workflows/ci.yml` runs on pull requests and pushes to `develop` and `main`, on Ubuntu 24.04, with read-only repository permissions and actions pinned by commit SHA.

| Job | Commands (working directory in parentheses when not the root) |
|---|---|
| `python` | `uv --directory src/backend sync --locked`; `uv --directory src/backend run ruff check . ../../scripts`; `uv --directory src/backend run ruff format --check . ../../scripts`; `uv --directory src/backend run mypy --strict`; `uv --directory src/backend run pytest --cov --cov-fail-under=85`; `uv --directory src/backend run coverage report --include="typeoke_core/scoring.py,typeoke_core/timeline.py" --fail-under=100`; `uv --directory src/backend run python ../../scripts/generate_dart_unicode_tables.py --check`; `python3 scripts/check_text_files.py`; uploads `vector-report-python` |
| `flutter` (`src/frontend`) | `flutter pub get --enforce-lockfile`; `flutter analyze`; `dart format --output=none --set-exit-if-changed lib test`; `flutter test --coverage`; `python3 scripts/check_dart_coverage.py src/frontend/coverage/lcov.info --require-files` (run from the root); `flutter test --platform chrome test/scoring`; `flutter build web --release --csp --no-web-resources-cdn`; uploads `vector-report-dart` and `play-exports` |
| `parity` (needs `python` and `flutter`) | downloads the artifacts; `uv --directory src/backend sync --locked`; `uv --directory src/backend run pytest tests/test_vectors.py -k "exported or exports" --no-cov` with `REQUIRE_PLAY_EXPORTS=1`; `python3 scripts/check_vector_parity.py build/vector-report-python.json build/vector-report-dart.json testdata/scoring/vectors` |
| `security` | gitleaks 8.30.1 on the full history (`gitleaks git --redact --no-banner --exit-code 1 .`); pip-audit 2.10.1 on the exported `uv.lock` requirements; osv-scanner 2.7.0 on `src/backend/uv.lock` and `src/frontend/pubspec.lock`. The release binaries are checked against SHA-256 values written in the workflow. Any finding fails the job |

`scripts/check_dart_coverage.py` excludes `lib/ui/`, `lib/player/`, `lib/viability/`, `lib/main.dart` and the generated localizations; the rest must reach 85 % aggregate line coverage and every file under `lib/scoring/` 100 %. `scripts/check_text_files.py` checks that tracked text files are UTF-8 with LF and contain no email address, 12-digit account id, access key id or private key header (it never prints the matched value).

## Local check procedure

Run the same commands as the CI before pushing, on the same operating system as the CI.

1. **Python, in WSL (Ubuntu)** from the repository root: the `python` job commands above, plus the fixture check (`generate_fixture.py --check src/frontend/assets/fixtures/*.json`). Do not run `uv sync` for `src/backend` from Windows: it replaces the Linux `.venv`.
2. **Flutter, on Windows (accepted deviation CIPARITY-01, the exception to the rule "run the CI commands locally on the CI's operating system"):** Flutter is installed only on Windows, so the `flutter` job commands run there from `src/frontend`, including `flutter test --platform chrome test/scoring`. The GitHub run on Linux is the reference: read its result after every push. Build from an uppercase drive path (for example `cmd /c "cd /d C:\<repository>\src\frontend && flutter build web --release --csp --no-web-resources-cdn"`); a lowercase `c:\` working directory leaves `build/web/assets` empty.
3. **Scripts and text files:** `python3 scripts/check_text_files.py --include-untracked` before committing; `python3 scripts/check_dart_coverage.py src/frontend/coverage/lcov.info` after the Flutter tests.
4. **Parity and security** run in CI; the local equivalents (gitleaks, pip-audit, osv-scanner and the vector parity script) are listed in the README.

CIPARITY-01 applies to the baseline spec only: Dart analysis, tests and the web build are not run locally on Linux.

## Runbook

Operating notes for the backend stack (`template.yaml`). `<env>` is `dev` or `prod`; names follow `<acronym>-useast1-typeoke-...-<env>`. Nothing here holds a real value: account ids, e-mail addresses and secrets are never written in this repository.

### Alarms and budget

All five alarms publish ALARM and OK to the alert topic (`TreatMissingData` `notBreaching`). Missing data is quiet, so a silent stack does not alarm. Every alarm description points here.

| Alarm or budget | Fires when | First check | Action |
|---|---|---|---|
| `alrm-useast1-typeoke-bedrock-input-<env>` | Bedrock input tokens of the resolve profile above `BedrockInputTokensPerDay` in one day | Resolve function logs and the `RESOLVE_LIMIT` answers: a burst of new videos, or a retry loop | The token parameters are alarm thresholds only; they limit nothing, and raising or lowering them only changes when the alarm fires. The real levers are the per-player daily resolve counter (`RESOLVE_LIMIT`), the resolve stage throttling (`ResolveRateLimit`, `ResolveBurstLimit`) and `ResolveReservedConcurrency`; tighten them by a reviewed deployment, and fix the caller in a loop. A real, wanted burst: raise the threshold by a reviewed deployment |
| `alrm-useast1-typeoke-bedrock-output-<env>` | Bedrock output tokens of the resolve profile above `BedrockOutputTokensPerDay` in one day | Same as above; also a model answering far longer than expected (malformed output retries) | Same as above (same levers). The metric dimension of the inference profile is confirmed in spec 003 verification; if the metric is empty there, the alarm never fires |
| `alrm-useast1-typeoke-api-5xx-<env>` | 5 or more 5xx responses from the HTTP API in 5 minutes | Lambda errors alarm and the function logs by request id; Bedrock or SSM access errors | Fix or roll back the last deployment (redeploy the previous commit). If an upstream (YouTube, lyrics service, Bedrock) is down, wait: resolve answers `UPSTREAM_UNAVAILABLE` and does not cache it |
| `alrm-useast1-typeoke-lambda-errors-<env>` | One or more errors or throttles in 5 minutes, summed over the five functions | Which function: the log group `/aws/lambda/fnc-useast1-typeoke-<name>-<env>`; `AccessDeniedException` on KMS or SSM points to the key policy (see below) | A permission error: fix the key policy or role in the template, never a wildcard. A throttle: check the reserved concurrency (CONC-01) and the stage throttling values |
| `alrm-useast1-typeoke-ddb-throttle-<env>` | One or more read or write throttle events on the data table in 5 minutes | Table metrics and the hot key (a single user or voucher) | The table is on demand with a ceiling: if the ceiling is the cause, raise it by a reviewed deployment; if one key is hot, look for a client loop |
| Budget `bdg-useast1-typeoke-monthly-<env>` | Actual cost above 80 % and above 100 % of `BudgetAmount` (e-mail straight from AWS Budgets, not through the topic) | Cost Explorer by service (the budget filter lists the project services) | 80 %: find the driver (Bedrock is first) and decide before the month ends. 100 %: tighten the resolve levers named in the Bedrock rows (daily resolve counter, `ResolveRateLimit` and `ResolveBurstLimit`, `ResolveReservedConcurrency`) by a reviewed deployment. The budget only notifies; it stops nothing, and `GuardMode` does not act on resolve spend |

Checks outside the alarms:

- **Alert e-mail subscription (review N1).** The SNS subscription stays `PendingConfirmation` until the owner clicks the confirmation link in the message. It must be `Confirmed` for dev and for prod at the spec 003 verification; an unconfirmed subscription receives no alarm.
- **Backup jobs (review F2, prod).** No alarm covers failed AWS Backup jobs. Once a month, open AWS Backup, Jobs, in prod and check that the daily jobs of the last 35 days are `Completed` and that the newest recovery point is under 36 hours old (the plan runs once a day at 05:00 UTC with the default 8-hour start window, so the worst gap between two points is about 32 hours; the 36 hours depends on that window). The 35-day job scan is the real control: up to a month can pass before a failure is seen (accepted trade-off, review F2). A failed or missing job is handled as an incident: find the reason in the job message, fix it and start an on-demand backup.
- **First prod restore test (review F1).** After the first prod deployment, restore the table from a recovery point to a new table, encrypted with the project key, and read an item. If it ends with `AccessDenied` on the key, add a separate key-policy statement for the backup role only, with `kms:DescribeKey` and `kms:CreateGrant` under `kms:GrantIsForAWSResource` `true` and `kms:CallerAccount`, and no `kms:ViaService` (AWS Backup calls the key directly, not through DynamoDB; the `kms:ViaService` condition is what refuses it). The backup role's `Encrypt`, `Decrypt` and `GenerateDataKey*` actions stay in the existing DynamoDB statements; do not widen those. Before the test, confirm that the boundary policy allows the backup role (review F3), or the restore fails for a different reason. Delete the restored table afterwards.

### Creating the three SecureStrings

The three parameters are created by the owner out of band, never by the template: `/typeoke/<env>/youtube/api-key`, `/typeoke/<env>/lrclib/api-key` and `/typeoke/<env>/voucher/hash-key`. They are standard-tier, encrypted with the project key, so create them after the stack exists (the key must exist) with the owner role. Put each value in a temporary file outside the repository and pass it with `file://`, so the value never reaches the shell history or the process list:

```bash
aws ssm put-parameter --name /typeoke/<env>/youtube/api-key --type SecureString \
  --key-id alias/kms-useast1-typeoke-data-<env> --value file://<path-to-temp-file> --region us-east-1
```

Repeat for the other two names. Add `--overwrite` to replace an existing value (also needed after a key change). Write the file without a trailing newline (for example `printf %s "$VALUE" > <path-to-temp-file>`), or the newline becomes part of the secret. Delete the temporary file afterwards. The hash key is random and at least 32 bytes; it is generated locally and never printed. Changing it makes every unredeemed voucher unknown.

### Dev teardown and re-creation

Deleting the dev stack (`StatefulRetainPolicy` `Delete`) removes the table and schedules the key for deletion after the 7-day window. The three SecureStrings were created out of band, so they stay and become unreadable once the key is gone. After the stack is created again (a new key behind the same alias name), either put the three values again with the command above and `--overwrite`, or delete the three parameters. A new dev hash key invalidates every unredeemed dev voucher; issue new ones. Within the 7 days the deletion can still be cancelled (`kms:CancelKeyDeletion` by the deploy role, then `kms:EnableKey`, because the key stays `Disabled` after the cancel). In practice the stack that owned the alias is gone, so cancel only for a key someone needs back. Prod keeps the table and the key (`Retain`, 30-day window): do not delete the prod stack without a separate decision.

### First create fails with "invalid principal"

The key policy names the five function roles, the owner role and the deploy role by ARN, and KMS rejects a principal it cannot see yet. The key has `DependsOn` on the five function roles, and the owner and deploy roles must exist before the first deployment. IAM propagation can still make the first create fail with an "invalid principal" error on the key.

1. Retry the same deployment once. A stack left in `ROLLBACK_COMPLETE` must be deleted first (owner action, confirm that it holds nothing): `aws cloudformation delete-stack --stack-name stk-useast1-typeoke-<env>`.
2. If it fails again, use the fallback (L4): in the four data-plane statements that name roles (`DataPlaneDynamoDb`, `DataPlaneDynamoDbGrants`, `DataPlaneSsmFunctions`, `DataPlaneSsmOwner`; `CloudWatchAlarms` uses a service principal and stays), set `Principal` to the account root and add the condition `ArnLike` `aws:PrincipalArn` with the same role ARNs; drop the `DependsOn` on the roles. The root principal needs no existence check, but then the permission must also come from IAM, so add to each role, and in prod to the backup role as well (its managed policies carry no KMS access to this key), keeping the 2a/2b split:
   - 2a, DynamoDB: the table actions already on the role, plus `kms:Encrypt`, `kms:Decrypt`, `kms:ReEncrypt*`, `kms:GenerateDataKey*`, `kms:DescribeKey` and `kms:CreateGrant` (with `kms:GrantIsForAWSResource` `true` on `kms:CreateGrant`), on `arn:aws:kms:us-east-1:<account-id>:key/*`, with `kms:ViaService` `dynamodb.us-east-1.amazonaws.com` and `ForAnyValue:StringEquals` `kms:ResourceAliases` = `alias/kms-useast1-typeoke-data-<env>`;
   - 2b, SSM (resolve and voucher functions only, and the owner role with the three actions of the key policy): `kms:Decrypt` on the same resource, with `kms:ViaService` `ssm.us-east-1.amazonaws.com` and the same `ForAnyValue:StringEquals` alias condition.
   `kms:ResourceAliases` is multi-valued, so the set operator is required. Update `tests/infra/test_template.py` with the change and run it before deploying. The administration statement keeps the deploy role and the account root.

### Switching `GuardMode` from `log-only` to `enforce` (A18)

`GuardMode` is a template parameter that the session start handler applies (the voucher function receives `GUARD_MODE` but does not apply it; resolve does not read it). It is the plan guard of session start only, not a resolve or Bedrock spend control. In prod it is always `enforce` (a template rule refuses a prod deployment otherwise). The `samconfig.toml` dev entry already sets `enforce`; `log-only` is an optional first-run setting that someone must choose on purpose (change the dev entry to `GuardMode=log-only` before the first dev deployment). In `log-only` a plan-guard denial is allowed and flagged (log event `guard_denied` and metric `GuardDenied`), so real traffic can be checked against the plan rules.

1. In dev, read the logs of a representative period and list every `guard_denied`: each one is either a wrong rule or an expected denial.
2. Fix the wrong rules first (plan table, allowances) and deploy.
3. Set `GuardMode=enforce` back in the `samconfig.toml` dev entry and deploy through the pipeline (never `sam deploy --guided` with real values).
4. Check that a free user is refused after the daily allowance and that a voucher user is not; watch the lambda errors and 5xx alarms for the next hour.
5. Roll back by deploying the previous value only if valid users are refused; record the reason.

## Known limits

- Firefox was not run for the viability check or the final measurements; the stack gate result was NOT PASS on Chrome (frame rate, resume reaction, seek detection) and was accepted by the owner (ADR 0001, deviation VIAB-01). Frame rate, key-to-paint and hidden-tab measurements stay as recorded from automated runs 1 to 6: the owner decided on 2026-12-04 that the manual run will not be done (MEASURE-MANUAL-03), so 1.3 and 1.5 are "not reliable" and 1.9 is a provisional PASS. The local branch `measure/5-12` (also on origin) holds the unmerged measurement build; deleting it needs the owner's authorization. Known limit as of 2026-12-04.
- The release build folder includes every engine variant that Flutter copies; a browser loads one. Trimming it is a deployment decision for the first deployment spec, "spec 003" in the project plan, which creates the dev environment (see the performance review for sizes). Known limit as of 2026-12-04.
- Branch protection and the default-branch setting are not configured; they are decided with the first deployment (the first deployment spec, [ADR 0007](adr/0007-gitflow-and-apache-license.md)). Not configured as of 2026-12-04: the default branch stays `main`, `develop` is not the default branch, and a required pull request review is not set; all three are deferred to spec 003 (owner decision 2026-12-04).
- The two fixtures point to the public video Big Buck Bunny (`aqz-KE-bpKQ`). Its uploader can remove it or make it non-embeddable at any time, and then both fixtures stop playing. The owner accepted this permanently on 2026-12-04 (FIXVIDEO-02); the `duration_s` of 300 s in the fixtures is a cap, not the real duration. Known limit as of 2026-12-04.
