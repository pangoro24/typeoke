# Typeoke

Typeoke is a typing game played along with a song. The player types the lyrics
while the official YouTube player plays the video. The scoring rules are written
once, implemented in Python (authoritative) and in Dart (live in the browser),
and proven equal by shared golden test vectors.

This repository holds the baseline: layout, automatic checks, decision records,
the scoring rule book and a game screen playable in a desktop browser against two
local fixture songs. There is no cloud resource and no backend API yet.

## Prerequisites

- Flutter stable channel (3.50.1 with Dart 3.14.0 at the time of writing), web target enabled.
- `uv` for the Python environment and lockfile (0.13.5 is the version the CI uses).
- Chrome, to run the game and the Chrome scoring tests.
- Python: the newest version supported by AWS Lambda; it is pinned in
  `src/backend/.python-version`.
- WSL (Ubuntu) on Windows for the Python checks, so they run on the same operating
  system as the CI.

## Checks

Run every check from the repository root before pushing. The commands are the
ones the CI runs.

### Python

The project lives in `src/backend` (Python 3.14, the newest AWS Lambda runtime
at the time of writing; no runtime dependencies; dev tools pinned in `uv.lock`).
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

### Voucher issuing

`scripts/issue_voucher.py` issues one voucher with your own AWS credentials (from the
environment; the Region is fixed to `us-east-1`). It reads the SecureString
`/typeoke/<env>/voucher/hash-key`, stores only the keyed hash of the code in the table
`tb-useast1-typeoke-data-<env>` and prints the code once; no file is written:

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

The `iac` job of the CI checks `template.yaml` without AWS credentials (the SDK reads
empty files, so a tool that tries to reach AWS fails). SAM CLI 1.172.1 and checkov 3.4.6
are pinned in the job. Local equivalents (WSL, from the repository root):

```
export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_DEFAULT_REGION=us-east-1 SAM_CLI_TELEMETRY=0
uv --directory src/backend run cfn-lint ../../template.yaml
uvx --from "aws-sam-cli==1.172.1" sam validate --lint --template-file template.yaml --region us-east-1
uvx "checkov==3.4.6" --framework cloudformation --file template.yaml --compact --quiet --skip-download
uv --directory src/backend run pytest tests/infra --no-cov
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

## Running the game against the fixture songs

The two fixture songs are in `src/frontend/assets/fixtures/` and are read from the
application bundle; no server of the project is needed. The page needs internet access to
load the official YouTube player. Use a desktop browser (Chrome was measured) with a
window of at least 1280 x 720.

The app asks for a sign-in. No backend is deployed yet, so run it as a development build
(`--dart-define=TYPEOKE_DEV=true`): it uses a simulated server, where the account
`simulated.player@example.com` accepts any non-empty password. A build without that define
and without the server values shows a configuration error.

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

- No deployed backend: sign-in and the account screens run only against the simulated server
  of development builds. Game settings are not stored; a page reload returns to English and
  the default options.
- Fixtures only: two local practice songs with synthetic lyrics; there is no song search or
  URL input.
- Desktop browsers with a physical keyboard. Measured in Chrome on Windows; Firefox was not
  measured. No mobile app.
- The stack viability check did not pass all criteria on Chrome (frame rate, resume
  reaction, seek detection); the owner accepted this and the frame rate, key-to-paint and hidden-tab
  measurements stay "not reliable" or provisional because the manual run will not be done
  (decision of 2026-12-04). See `docs/adr/0001-frontend-stack-flutter-web.md` and
  `docs/stack-performance-review-001.md`.
- No cloud resource is deployed.

## Documentation

- [Functional description](docs/functional.md)
- [Technical description](docs/technical.md)
- [Architecture](docs/architecture.md)
- [Scoring rule book](docs/scoring.md)
- [Decision records](docs/adr/README.md)

## Branching model

Gitflow. Work happens on short-lived branches merged into `develop` by pull
request. `develop` will deploy the `dev` environment from spec 003. `main` is
reserved for `prod` and deploys nothing yet.

## Legal notice

Song lyrics are copyrighted. A legal review is recommended before any public
launch. The repository contains no real lyrics. The game never downloads, stores
or re-streams YouTube audio or video; it only embeds the official player.

## License

Apache License 2.0, see `LICENSE`.
