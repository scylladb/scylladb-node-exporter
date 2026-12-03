#!/bin/bash
#
# Build the upstream Prometheus node_exporter from source using the Go
# toolchain available on PATH (pinned via the .go-version file in CI).
#
# The node_exporter version is taken from the VERSION file (the part before
# the packaging-revision suffix). The matching upstream git tag is cloned and
# built with promu, exactly as upstream does, so the resulting binary reports
# the correct version and revision via `node_exporter --version` while being
# compiled with our (newer) Go toolchain.
#
# Usage: ./build.sh [--output-dir DIR] [--test]
#
# --test also runs upstream's unit, end-to-end and metrics/rules checks.
# Perf collector tests skip unless kernel.perf_event_paranoid is 0.
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERSION=$(sed 's/-.*//' "$SCRIPT_DIR/VERSION")
REPO="https://github.com/prometheus/node_exporter"
OUTPUT_DIR="${SCRIPT_DIR}/build"
RUN_TESTS=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --output-dir)
            OUTPUT_DIR="$2"
            shift 2
            ;;
        --test)
            RUN_TESTS=1
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

if ! command -v go >/dev/null 2>&1; then
    echo "ERROR: go toolchain not found on PATH" >&2
    exit 1
fi

mkdir -p "$OUTPUT_DIR"
# Resolve to an absolute path: we cd into the source tree below, so a relative
# --output-dir (e.g. "build" from the Makefile) must not be interpreted there.
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"

SRC_DIR="$(mktemp -d)"
trap 'rm -rf "$SRC_DIR"' EXIT

echo "Cloning node_exporter v${VERSION} ..."
git clone --depth 1 --branch "v${VERSION}" "$REPO" "$SRC_DIR/node_exporter"
cd "$SRC_DIR/node_exporter"

# Bump the golang.org/x/* supplementary modules to their latest patched
# releases before building. A latest-Go rebuild fixes Go stdlib CVEs; bumping
# these modules also clears the remaining dependency CVEs reported by scanners.
# Set PATCH_DEPS=0 to build the pristine upstream sources instead.
if [ "${PATCH_DEPS:-1}" != "0" ]; then
    XMODS=$(go list -m -f '{{.Path}}' all | grep '^golang.org/x/' || true)
    if [ -n "$XMODS" ]; then
        echo "Bumping dependencies to latest patched releases:"
        echo "$XMODS" | sed 's/^/  /'
        # shellcheck disable=SC2086
        go get -u $XMODS
        go mod tidy
    fi
fi

# Pinned NIST-certified FIPS 140-3 module (v1.0.0), on by default.
# GOFIPS140=off opts out; see https://go.dev/doc/security/fips140.
export GOFIPS140="${GOFIPS140:-v1.0.0}"

# Warn when the toolchain ships a newer certified module than the pinned one.
CERTIFIED="$(cat "$(go env GOROOT)/lib/fips140/certified.txt" 2>/dev/null || true)"
case "$CERTIFIED" in
    ""|"$GOFIPS140"*) ;;
    *) echo "NOTE: this toolchain's certified FIPS module is ${CERTIFIED}, not ${GOFIPS140}" >&2 ;;
esac

echo "Building node_exporter v${VERSION} with $(go version) (GOFIPS140=${GOFIPS140})"
make common-build

# Test before copying, so a failed run leaves no binary make treats as built.
if [ "$RUN_TESTS" = "1" ]; then
    echo "Running upstream tests with $(go version)"
    make test test-e2e checkmetrics checkrules
    # Binary-running tests skip unless $GOPATH/bin/node_exporter exists; unset
    # GOPATH so they use ./bin, keeping the module cache where it was.
    mkdir -p bin && cp node_exporter bin/
    GOMODCACHE="$(go env GOMODCACHE)" env -u GOPATH go test -count=1 .
fi

cp "$SRC_DIR/node_exporter/node_exporter" "$OUTPUT_DIR/node_exporter"
cp "$SRC_DIR/node_exporter/LICENSE" "$OUTPUT_DIR/LICENSE"
cp "$SRC_DIR/node_exporter/NOTICE" "$OUTPUT_DIR/NOTICE"

echo "Built: $OUTPUT_DIR/node_exporter"
"$OUTPUT_DIR/node_exporter" --version
