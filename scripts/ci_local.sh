#!/usr/bin/env bash
# The checks of the CI jobs: the workflows call this script, so local and CI runs are the same.
# Usage, from any folder: bash scripts/ci_local.sh <job>
#   python | iac | infra-scan | flutter | parity (after python and flutter) | security
# Deployment builds (used by ci.yml): sam-build | web-release (needs API_URL, CLIENT_ID, REGION)
# Linux (WSL on Windows), except flutter, which also runs from Git Bash. One job at a time per
# call; independent jobs may be started side by side if the machine has the memory.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Tool versions, pinned here for the CI and the local runs. SAM CLI was released more than
# 14 days before it was pinned (PyPI upload date, checked 2026-12-06). The scan tool is pinned
# by requirements.txt of the rules repository (.github/workflows/infra-scan.yml pins the commit).
SAM_CLI_VERSION="1.172.1"
PIP_AUDIT_VERSION="2.10.1"
# The SHA-256 values come from the checksum files of each release.
GITLEAKS_VERSION="8.30.1"
GITLEAKS_SHA256="551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb"
OSV_SCANNER_VERSION="2.7.0"
OSV_SCANNER_SHA256="160c6253e2922e9e0a6a9771c5c4c40a4b3c6090b34a3cdd5e80c96cc2e4218b"

PYTHON="${PYTHON:-python3}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

uvb() { uv --directory src/backend "$@"; }

# Downloads a Linux x64 release file and checks it: fetch <url> <sha256> <file>.
fetch() {
  curl --fail --silent --show-error --location --retry 3 --output "$3" "$1"
  echo "$2  $3" | sha256sum --check --strict --quiet
}

# Uses the scanner of the PATH when it has the pinned version, else downloads it for this run.
need_gitleaks() {
  if command -v gitleaks >/dev/null && [[ "$(gitleaks version)" == *"$GITLEAKS_VERSION"* ]]; then return; fi
  fetch "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz" \
    "$GITLEAKS_SHA256" "$WORK/gitleaks.tar.gz"
  tar -xzf "$WORK/gitleaks.tar.gz" -C "$WORK" gitleaks
  PATH="$WORK:$PATH"
}

need_osv_scanner() {
  if command -v osv-scanner >/dev/null && [[ "$(osv-scanner --version)" == *"$OSV_SCANNER_VERSION"* ]]; then return; fi
  fetch "https://github.com/google/osv-scanner/releases/download/v${OSV_SCANNER_VERSION}/osv-scanner_linux_amd64" \
    "$OSV_SCANNER_SHA256" "$WORK/osv-scanner"
  chmod +x "$WORK/osv-scanner"
  PATH="$WORK:$PATH"
}

job_python() {
  uvb sync --locked
  uvb run ruff check . ../../scripts
  uvb run ruff format --check . ../../scripts
  uvb run mypy --strict
  uvb run pytest --cov --cov-fail-under=85
  uvb run coverage report --include="typeoke_core/scoring.py,typeoke_core/timeline.py" --fail-under=100
  # Dart Unicode tables match the generator (Unicode 16, Python 3.14).
  uvb run python ../../scripts/generate_dart_unicode_tables.py --check
  "$PYTHON" scripts/check_text_files.py
}

job_iac() {
  # Offline checks: the SDK reads empty files, so a tool that tries to reach AWS fails.
  export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
  export AWS_DEFAULT_REGION=us-east-2 SAM_CLI_TELEMETRY=0
  uvb sync --locked
  uvb run cfn-lint ../../template.yaml
  uvx --from "aws-sam-cli==${SAM_CLI_VERSION}" sam validate --lint --template-file template.yaml --region us-east-2
  uvb run pytest tests/infra --no-cov
}

# Packages the functions into build/sam (not a hidden folder, so it can be an artifact).
job_sam_build() {
  export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
  export AWS_DEFAULT_REGION=us-east-2 SAM_CLI_TELEMETRY=0
  uvx --from "aws-sam-cli==${SAM_CLI_VERSION}" sam build --template-file template.yaml --build-dir build/sam
}

# The web build that is published. API_URL, CLIENT_ID and REGION come from the stack outputs.
job_web_release() {
  : "${API_URL:?}" "${CLIENT_ID:?}" "${REGION:?}"
  cd src/frontend
  flutter pub get --enforce-lockfile
  flutter build web --release --csp --no-web-resources-cdn \
    --dart-define="TYPEOKE_API_URL=$API_URL" \
    --dart-define="TYPEOKE_CLIENT_ID=$CLIENT_ID" \
    --dart-define="TYPEOKE_REGION=$REGION"
  cd ../..
  "$PYTHON" scripts/check_release_output.py --strip src/frontend/build/web
  "$PYTHON" scripts/set_page_origins.py src/frontend/build/web \
    --api-origin "$API_URL" --cognito-origin "https://cognito-idp.${REGION}.amazonaws.com"
  need_gitleaks
  gitleaks dir --redact --no-banner --exit-code 1 src/frontend/build/web
}

# The team rules scan. RULES_DIR: a copy of the rules repository at the commit of the workflow.
job_infra_scan() {
  : "${RULES_DIR:?set RULES_DIR to a copy of the rules repository (see README.md)}"
  # Only the template is scanned: nothing else of the repository is infrastructure.
  mkdir "$WORK/iac"
  cp template.yaml "$WORK/iac/"
  cd "$RULES_DIR"
  export PYTHONDONTWRITEBYTECODE=1
  scan=(uv run --quiet --no-project --python 3.12 --with-requirements requirements.txt
    python -m scripts.custom_scan)
  # The environment follows the target branch of a pull request, else the pushed branch.
  "${scan[@]}" resolve-env --event "${EVENT_NAME:-push}" --ref-name "${REF_NAME:-develop}" \
    --base-ref "${BASE_REF:-}" --mapping "develop=dev,main=prod" >"$WORK/env" 2>"$WORK/notes" ||
    { cat "$WORK/notes" >&2; exit 1; }
  cat "$WORK/notes" >&2
  "${scan[@]}" scan \
    --env="$(tail -n 1 "$WORK/env" | tr -d '\r')" \
    --directory="$WORK/iac" \
    --repo="${REPOSITORY:-pangoro24/typeoke}" \
    --branch="$(sed -n 's/^branch: //p' "$WORK/notes" | head -n 1 | tr -d '\r\n')" \
    --event="${EVENT_NAME:-push}" \
    --rules-ref="${RULES_DISPLAY:-local}" \
    --notice="$(sed -n 's/^notice: //p' "$WORK/notes" | head -n 1 | tr -d '\r\n')" \
    --exceptions exceptions.yaml
}

job_flutter() {
  cd src/frontend
  flutter pub get --enforce-lockfile
  flutter analyze
  dart format --output=none --set-exit-if-changed lib test
  flutter test --coverage
  (cd ../.. && "$PYTHON" scripts/check_dart_coverage.py src/frontend/coverage/lcov.info --require-files)
  # The scoring tests run again in the browser (JavaScript numbers, the web target).
  # The vector runner and the config file test read files with dart:io and are VM only.
  flutter test --platform chrome test/scoring
  flutter build web --release --csp --no-web-resources-cdn
  cd ../..
  # flutter build web always copies the practice songs and the loader's source map;
  # --strip removes them, then checks what would be published.
  "$PYTHON" scripts/check_release_output.py --strip src/frontend/build/web
  need_gitleaks
  gitleaks dir --redact --no-banner --exit-code 1 src/frontend/build/web
}

# Needs the reports and the exported plays that the python and flutter jobs write in build/.
job_parity() {
  uvb sync --locked
  REQUIRE_PLAY_EXPORTS=1 uvb run pytest tests/test_vectors.py -k "exported or exports" --no-cov
  "$PYTHON" scripts/check_vector_parity.py \
    build/vector-report-python.json build/vector-report-dart.json testdata/scoring/vectors
}

job_security() {
  need_gitleaks
  need_osv_scanner
  # The full history, not only the tip.
  gitleaks git --redact --no-banner --exit-code 1 .
  uvb export --frozen --no-emit-project --format requirements-txt --output-file "$WORK/requirements.txt"
  uvx "pip-audit==${PIP_AUDIT_VERSION}" --requirement "$WORK/requirements.txt" --no-deps --disable-pip
  osv-scanner scan source -L src/backend/uv.lock -L src/frontend/pubspec.lock
}

case "${1:-}" in
  python | iac | flutter | parity | security) "job_$1" ;;
  infra-scan) job_infra_scan ;;
  sam-build) job_sam_build ;;
  web-release) job_web_release ;;
  *)
    echo "usage: bash scripts/ci_local.sh python|iac|infra-scan|flutter|parity|security|sam-build|web-release" >&2
    exit 2
    ;;
esac
