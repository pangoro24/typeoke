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

## Known limits

- Firefox was not run for the viability check or the final measurements; the stack gate result was NOT PASS on Chrome (frame rate, resume reaction, seek detection) and was accepted by the owner (ADR 0001, deviation VIAB-01). Frame rate, key-to-paint and hidden-tab measurements stay as recorded from automated runs 1 to 6: the owner decided on 2026-12-04 that the manual run will not be done (MEASURE-MANUAL-03), so 1.3 and 1.5 are "not reliable" and 1.9 is a provisional PASS. The local branch `measure/5-12` (also on origin) holds the unmerged measurement build; deleting it needs the owner's authorization. Known limit as of 2026-12-04.
- The release build folder includes every engine variant that Flutter copies; a browser loads one. Trimming it is a deployment decision for the first deployment spec, "spec 003" in the project plan, which creates the dev environment (see the performance review for sizes). Known limit as of 2026-12-04.
- Branch protection and the default-branch setting are not configured; they are decided with the first deployment (the first deployment spec, [ADR 0007](adr/0007-gitflow-and-apache-license.md)). Not configured as of 2026-12-04: the default branch stays `main`, `develop` is not the default branch, and a required pull request review is not set; all three are deferred to spec 003 (owner decision 2026-12-04).
- The two fixtures point to the public video Big Buck Bunny (`aqz-KE-bpKQ`). Its uploader can remove it or make it non-embeddable at any time, and then both fixtures stop playing. The owner accepted this permanently on 2026-12-04 (FIXVIDEO-02); the `duration_s` of 300 s in the fixtures is a cap, not the real duration. Known limit as of 2026-12-04.
