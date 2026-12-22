# Typeoke

Typeoke is a typing game played along with a song. The player types the lyrics
while the official YouTube player plays the video. The scoring rules are written
once, implemented in Python (authoritative) and in Dart (live in the browser),
and proven equal by shared golden test vectors.

This repository holds the game and its backend: a Flutter web app with sign-in,
song lookup from a YouTube link, plans and vouchers, server-scored plays, history
and account deletion; a Python backend (five AWS Lambda functions behind an HTTP
API, DynamoDB, Cognito, Amazon Bedrock) and its AWS SAM template; the automatic
checks, decision records and the scoring rule book. **The backend is built and
tested but not deployed**: no AWS resource exists yet (the first deployment is
spec 003), so the app runs today only against a simulated server in development
builds (see "Running the app against the simulated server").

## Prerequisites

- Flutter stable channel (3.50.1 with Dart 3.14.0 at the time of writing), web target enabled.
- `uv` for the Python environment and lockfile (0.13.5 is the version the CI uses).
- Chrome, to run the game and the Chrome scoring tests.
- Python: the newest version supported by AWS Lambda; it is pinned in
  `src/backend/.python-version`.
- WSL (Ubuntu) on Windows for the Python checks, so they run on the same operating
  system as the CI.

## Checks

Run every check from the repository root before pushing. `scripts/ci_local.sh <job>` runs
the same commands as the CI job of that name (the workflows call it), with the tool versions
pinned in it:

```
bash scripts/ci_local.sh python     # also: iac, flutter, parity, security, infra-scan
```

Run it in WSL, one job at a time; `flutter` also runs from Git Bash on Windows (uppercase
drive path, see the Flutter section; set `PYTHON=py` if there is no `python3`). `parity` needs
the files that `python` and `flutter` write in `build/`. `security` and `flutter` download the
pinned scanners on Linux x64 when they are not installed. The sections below explain the
commands; to run one alone, copy it from there.

### Python

The project lives in `src/backend` (Python 3.14, the newest AWS Lambda runtime
at the time of writing; runtime dependencies (boto3, Powertools) and dev tools are pinned in `uv.lock`).
Run these in WSL from the repository root; `--directory src/backend` makes `uv`
use that project and its `src/backend/.venv`.

```
uv --directory src/backend sync --locked
uv --directory src/backend run ruff check . ../../scripts
uv --directory src/backend run ruff format --check . ../../scripts
uv --directory src/backend run mypy --strict
uv --directory src/backend run pytest --cov --cov-fail-under=85
```

Second coverage gate, 100 % of `typeoke_core/scoring.py` and
`typeoke_core/timeline.py` (run after the pytest command, which writes the
coverage data). It is also a step of the CI python job:

```
uv --directory src/backend run coverage report --include="typeoke_core/scoring.py,typeoke_core/timeline.py" --fail-under=100
```

Two more steps of the CI `python` job (the first fails when the generated Dart Unicode
tables differ from the generator; run it with the project's `uv` Python, never the system
`python3`):

```
uv --directory src/backend run python ../../scripts/generate_dart_unicode_tables.py --check
python3 scripts/check_text_files.py
```

Notes:

- The virtual environment is created by WSL (`src/backend/.venv`, Linux layout).
  Do not run `uv sync` for this project from Windows: it would replace that
  environment with a Windows one.
- The helper scripts in `scripts/` are checked by `ruff` (explicit `../../scripts`
  argument), `mypy` (the `files` setting in `pyproject.toml`) and coverage.

### Backend

The backend lives in `src/backend`: `services/<function>/handler.py` (resolve,
session, account, voucher, delete), shared code in `typeoke_core/` and its tests in
`tests/`. The infrastructure is `template.yaml` with the per-environment values in
`samconfig.toml`. The tests use simulated AWS services (moto) and stubbed network
calls, so they need no credentials and no internet. All Python checks above cover
the backend. Run one test file or a keyword while working:

```
uv --directory src/backend run pytest tests/test_plans.py --no-cov
uv --directory src/backend run pytest -k voucher --no-cov
```

The contract of the seven routes is `docs/openapi.yaml` (tied to the code by
`tests/test_openapi_contract.py`); the module map and environment variables are in
[docs/technical.md](docs/technical.md).

### Voucher issuing

`scripts/issue_voucher.py` issues one voucher with your own AWS credentials (from the
environment; the Region is fixed to `us-east-2`). It reads the SecureString
`/typeoke/<env>/voucher/hash-key`, stores only the keyed hash of the code in the table
`tb-useast2-typeoke-data-<env>` and prints the code once; no file is written:

```bash
uv --directory src/backend run python ../../scripts/issue_voucher.py --env dev --plan pro --days 30 [--redeem-within-days 30]
```

Run it as the owner role of that environment (same account). The role needs
`ssm:GetParameter` on that one parameter and `dynamodb:PutItem` on the data table limited to
`VOUCHER#*` keys; `kms:Decrypt` comes from the key policy. Any other identity exits with 4.

Options: `--env` (`dev` or `prod`), `--plan` (`pro` or `max`), `--days` (1-366, the plan days
granted) and `--redeem-within-days` (1-365, default 30, the redemption deadline). Exit codes:
2 invalid arguments, 3 hash key parameter missing, 4 access denied or no usable credentials,
5 write failure, 6 parameter read failure.

### Fixture songs

`scripts/generate_fixture.py` generates the line ends and word times of a fixture song with
`typeoke_core.timeline.build_timeline` (never write them by hand). The author writes `title`,
`language`, `duration_s`, `video_id` and the lines (`start_ms`, `text`); the format is
`testdata/fixture.schema.json` (times in integer milliseconds, duration at most 300 s; the
definition `#/$defs/fullSong` describes a finished file). From the repository root:

```
uv run --project src/backend python scripts/generate_fixture.py --write FILE...
uv run --project src/backend python scripts/generate_fixture.py --check FILE...
```

`--check` fails on any difference, formatting included (CRLF or a missing final newline
too; exit 1; invalid input, a number with a fraction such as `1000.0`, or a missing
`jsonschema` exits 2). The script needs `jsonschema`, a dev dependency that `uv run`
installs by default.

Fixture rules (project rules, also in the `description` of the schema):

- Every line end and word time must fit in `duration_s` (A22); the script refuses a song
  where one is later.
- A placeholder `video_id` is empty, null or one character repeated 11 times. It is refused
  unless `--allow-missing-video` is given; then `video_id` is omitted from the output and the
  file is only a draft, because a finished fixture (`fullSong`) requires the id.

### Dart coverage

Run from the repository root after `flutter test --coverage` in `src/frontend` (standard
library only; exit code 1 and a list of the files below the limits on failure). The CI
adds `--require-files`:

```
python3 scripts/check_dart_coverage.py src/frontend/coverage/lcov.info --require-files
```

Defaults: `lib/ui/`, `lib/player/`, `lib/viability/`, `lib/main.dart` and generated
localization files are excluded; the aggregate line coverage of the rest must be
at least 85 % and every file under `lib/scoring/` 100 %. Options: `--exclude GLOB`
(repeatable, replaces the defaults), `--min-percent`, `--strict-prefix`,
`--strict-percent`, `--require-files`. When no file remains after the exclusions
(for example while only prototype code exists) the script reports it and exits 0;
`--require-files` turns that into a failure.

### Text files and content

Checks that every text file is valid UTF-8 with LF line endings and holds no
email address, 12-digit AWS account id, AWS access key id or private key header.
Files marked `binary` or `-text` in `.gitattributes` are skipped. Findings are
printed as `path:line: reason`; the matched value is never printed. It uses only
the standard library, so it needs no virtual environment.

CI form, on the files tracked by git:

```
python3 scripts/check_text_files.py
```

Before committing (also covers new files that are not ignored and not yet added):

```
python3 scripts/check_text_files.py --include-untracked
```

Explicit files can be given as arguments instead. Run it from the repository root.

### Flutter

Run these in `src/frontend` (Flutter 3.50.1 stable). On Windows, run them
from an uppercase drive path: building from a lowercase `c:\` working directory
leaves `build/web/assets` empty (for example
`cmd /c "cd /d C:\path\to\typeoke\src\frontend && flutter build web --release --csp --no-web-resources-cdn"`).
The coverage script then runs from the repository root, as in the Dart coverage
section above.

```
flutter pub get --enforce-lockfile
flutter analyze
dart format --output=none --set-exit-if-changed lib test
flutter test --coverage
flutter test --platform chrome test/scoring
flutter build web --release --csp --no-web-resources-cdn
```

A release build is publishable only after this command, run from the repository root
(the CI runs it, and a deployment must run it too). It removes the practice songs, their
asset manifest entries and the source maps that `flutter build web` always copies, then
fails on anything development-only, on 12-digit numbers and on e-mail addresses:

```
python3 scripts/check_release_output.py --strip src/frontend/build/web
```

It does not strip a development build; without `--strip` it only checks.

A deployment must then also scan what it is about to publish for secrets, as the CI does
with gitleaks 8.30.1:

```
gitleaks dir --redact --no-banner --exit-code 1 src/frontend/build/web
```

The flags of the build are the ones recorded in ADR 0001. The CI runs the same
commands in `.github/workflows/ci.yml` (jobs `python`, `flutter`, `parity` and `security`, Ubuntu 24.04). The `parity` job
downloads the vector reports and the plays exported by the game tests, and runs, from the
repository root (the Python and Flutter test runs write `build/vector-report-*.json` and
`build/play-export-*.json` first):

```
uv --directory src/backend sync --locked
REQUIRE_PLAY_EXPORTS=1 uv --directory src/backend run pytest tests/test_vectors.py -k "exported or exports" --no-cov
python3 scripts/check_vector_parity.py build/vector-report-python.json build/vector-report-dart.json testdata/scoring/vectors
```

### Infrastructure (IaC)

The `iac` job checks `template.yaml` without AWS credentials (the SDK reads empty files, so
a tool that tries to reach AWS fails): cfn-lint, `sam validate --lint` (SAM CLI pinned in
`scripts/ci_local.sh`) and the template tests in `src/backend/tests/infra` (names, policies,
throttling, parameters, rules). The `iac` job deploys nothing.

```
bash scripts/ci_local.sh iac
```

The `infra-scan` job scans the template with the custom Checkov rules of the team, which live
in a private repository; factory checks are not run and exceptions exist only there. The
workflow `.github/workflows/infra-scan.yml` pins the commit of the rules and needs the
repository secrets `CHECKOV_RULES_REPOSITORY` and `CHECKOV_RULES_READ_TOKEN`. With access to the rules, run it on a copy of
that repository at the same commit:

```
RULES_DIR=<copy of the rules repository> bash scripts/ci_local.sh infra-scan
```

### Security

The `security` job of the CI runs three scanners with pinned versions and no
account, token or secret. Dependabot (`.github/dependabot.yml`, weekly, target
branch `develop`, 14-day cooldown) opens the update pull requests.

- gitleaks 8.30.1 scans the full git history; any finding fails the job.
- pip-audit 2.10.1 audits `src/backend/uv.lock` (development tools included);
  any known vulnerability fails the job.
- osv-scanner 2.7.0 scans `src/backend/uv.lock` and `src/frontend/pubspec.lock`;
  any known vulnerability fails the job.

The release binaries of gitleaks and osv-scanner are downloaded in the job and
checked against the SHA-256 values written in `ci.yml`. Neither pip-audit nor
osv-scanner filters by severity, so the gate is "any vulnerability", which is
stricter than "high or critical".

Local equivalents (WSL, from the repository root; install gitleaks and
osv-scanner from the release pages of the versions above, they are not part of
the repository):

```
gitleaks git --redact --no-banner --exit-code 1 .
gitleaks dir --redact --no-banner --exit-code 1 .
uv --directory src/backend export --frozen --no-emit-project --format requirements-txt --output-file /tmp/requirements.txt
uvx pip-audit==2.10.1 --requirement /tmp/requirements.txt --no-deps --disable-pip
osv-scanner scan source -L src/backend/uv.lock -L src/frontend/pubspec.lock
```

The second `gitleaks` line scans the working tree including untracked files.

## Running the app against the simulated server

No backend is deployed yet, so run the app as a development build
(`--dart-define=TYPEOKE_DEV=true`). It replaces the server with a simulated one inside the
page: the account `simulated.player@example.com` accepts any non-empty password, and a
"Simulated server" chip in the top bar selects a scenario (free plan with plays left or none,
Pro or Max plan, first sign-in with a temporary password, password reset, a refused start,
a result that fails to save, a rejected play, an expiring sign-in, voucher errors, a
deletion that fails once). The simulated answers use the same codes as the real API. The
page needs internet access to load the official YouTube player, and a song link you paste
is checked only by the simulated server. A "Practice songs" section on the Play screen
lists the two fixture songs in `src/frontend/assets/fixtures/`; they use no server session
and nothing is counted or saved. Use a desktop browser (Chrome was measured) with a window
of at least 1280 x 720.

A release build (without `TYPEOKE_DEV`) has none of this. It needs three build values,
`--dart-define=TYPEOKE_API_URL=<https url>`, `--dart-define=TYPEOKE_CLIENT_ID=<client id>`
and `--dart-define=TYPEOKE_REGION=us-east-2`; without them it shows "This build is not
configured".

From `src/frontend` (Flutter serves the page on a local port):

```
flutter run -d chrome --dart-define=TYPEOKE_DEV=true
```

To serve a compiled development build from any local static server (the page must be served
over `http://localhost` or `http://127.0.0.1`, not opened from a file):

```
flutter build web --release --csp --no-web-resources-cdn --dart-define=TYPEOKE_DEV=true
python3 -m http.server 8099 --bind 127.0.0.1 --directory build/web
```

Both commands run from `src/frontend` (the output is `src/frontend/build/web`); use `py -3`
instead of `python3` on Windows. Then open `http://127.0.0.1:8099`. On Windows build from an uppercase drive path (see the
Flutter section above). A development build also offers "Export recording" on the results
view; a release build does not.

To regenerate the line ends and word times of a fixture after editing its text or line
start times, use the helper script (see "Fixture songs"):

```
uv run --project src/backend python scripts/generate_fixture.py --write src/frontend/assets/fixtures/en-practice.json
```

## Known limitations

- No deployed backend: sign-in, song lookup, plays, history, vouchers and the account screens
  run only against the simulated server of development builds. Facts that need a real
  deployment are listed in `docs/architecture.md`, "Open for spec 003". Game settings are not
  stored; a page reload returns to English and the default options.
- Invited players only, songs up to 5 minutes in English or Spanish with time-synced lyrics;
  the practice songs (development builds only) have synthetic lyrics.
- Desktop browsers with a physical keyboard. Measured in Chrome on Windows; Firefox was not
  measured. No mobile app.
- The stack viability check did not pass all criteria on Chrome (frame rate, resume
  reaction, seek detection); the owner accepted this and the frame rate, key-to-paint and hidden-tab
  measurements stay "not reliable" or provisional because the manual run will not be done
  (decision of 2026-12-04). See `docs/adr/0001-frontend-stack-flutter-web.md` and
  `docs/stack-performance-review-001.md`.
- No cloud resource is deployed; the template and its checks are offline.

## Documentation

- [Functional description](docs/functional.md)
- [Technical description](docs/technical.md)
- [Architecture](docs/architecture.md) (resource inventory, cost, open items for the first deployment)
- [API contract](docs/openapi.yaml)
- [Scoring rule book](docs/scoring.md)
- [Decision records](docs/adr/README.md)

## Branching model

Gitflow. Work happens on short-lived branches merged into `develop` by pull
request. `develop` deploys the `dev` environment (see "Deployment to dev"). `main` is
reserved for `prod` and deploys nothing yet.

## Deployment to dev

A push to `develop` deploys `dev` (`us-east-2`) from `.github/workflows/ci.yml`, only after
every check job is green, `infra-scan` included. Pull requests deploy nothing. Four jobs:

| Job | Does |
|---|---|
| `build-backend` | `ci_local.sh sam-build`, without AWS access |
| `deploy-backend` | account check, `sam deploy` with the values of `samconfig.toml` plus the secrets, smoke test of the API (401 and CORS) |
| `build-web` | `ci_local.sh web-release` with the API address, client id and Region of the stack, without AWS access |
| `deploy-web` | account check, upload, invalidation, smoke test (403 outside the country list, private bucket, content types) |

Settings in GitHub. Secrets of the environment `dev` (its branch rule allows only `develop`):
`ROLE_ARN`, `AWS_ACCOUNT_ID`, `ALERT_EMAIL`, `OWNER_PERMISSION_SET_NAME`,
`BOUNDARY_POLICY_NAME`, `DEPLOY_ROLE_NAME`, `ARTIFACTS_BUCKET_PARAMETER`, `YOUTUBE_API_KEY`
(the YouTube Data API key; while it is empty or `REPLACE_ME` the deployment goes on and new songs
cannot be resolved). Repository secrets: `CHECKOV_RULES_REPOSITORY`,
`CHECKOV_RULES_READ_TOKEN`. The log is public: keep secrets in `env:` of the workflow and upload
no packaged template, change set or stack output.

The artifacts bucket of the account is read from SSM at run time (prefix `typeoke/dev`). The country list is the
`AllowedCountries` parameter of the template (`PA`); `deploy-web` compares it with its own
`EXPECTED_COUNTRIES`, so change both together.

After the first deployment: create the two SecureStrings that are made by hand (the YouTube one
is written by `deploy-backend`) and confirm the alert email
subscription (see the runbook in [docs/technical.md](docs/technical.md)). The workflow
`destroy-dev` (started by hand) lists the stack by default and removes it when the mode is
`destroy` and the repository name is typed as confirmation.

Do not rerun an old `develop` run: it redeploys that older commit, template included. Roll back
with a revert pull request.

## Legal notice

Song lyrics are copyrighted. A legal review is recommended before any public
launch. The repository contains no real lyrics. The game never downloads, stores
or re-streams YouTube audio or video; it only embeds the official player.

## License

Apache License 2.0, see `LICENSE`.
