# Packaging of the Lambda functions for `sam build` (BuildMethod: makefile in template.yaml).
# SAM runs `make build-<LogicalId>` in this directory with ARTIFACTS_DIR set. Only the two
# code packages and the pinned runtime dependencies reach the artifact: never tests/, the
# virtual environment, caches or the project files. One target per function; each one runs
# `package`, which copies the sources and installs the locked dependencies (hashes verified).
# `package-sources` (sources only, no install) exists for the packaging test and is never
# used by a build target through a switch.

ARTIFACTS_DIR ?=

.PHONY: package package-sources build-ResolveFunction build-VoucherFunction \
  build-SessionFunction build-AccountFunction build-DeleteFunction

build-ResolveFunction: package

build-VoucherFunction: package

build-SessionFunction: package

build-AccountFunction: package

build-DeleteFunction: package

package: package-sources
	uv export --frozen --no-dev --no-emit-project --format requirements-txt \
	  | uv pip install --quiet --require-hashes --requirement - --target "$(ARTIFACTS_DIR)" \
	    --python-version 3.14 --python-platform aarch64-manylinux_2_28 --no-build

package-sources:
	test -n "$(ARTIFACTS_DIR)"
	mkdir -p "$(ARTIFACTS_DIR)"
	cp -r typeoke_core services "$(ARTIFACTS_DIR)/"
	find "$(ARTIFACTS_DIR)" -name __pycache__ -type d -prune -exec rm -rf {} +
