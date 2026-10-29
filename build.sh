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

# Fetch promu ourselves, with retries (upstream's bare `curl -s -L | tar`
# fails the build on any download hiccup), and pin a newer version.
export PROMU_VERSION="${PROMU_VERSION:-0.21.0}"
PROMU_PLATFORM="$(go env GOHOSTOS)-$(go env GOHOSTARCH)"
if [ "$(go env GOHOSTARCH)" = "arm" ]; then
    PROMU_PLATFORM="${PROMU_PLATFORM}v$(GOARM='' go env GOARM)"
fi
# Build-private promu, passed to make as PROMU=, so $GOPATH/bin is untouched.
PROMU_URL="https://github.com/prometheus/promu/releases/download/v${PROMU_VERSION}/promu-${PROMU_VERSION}.${PROMU_PLATFORM}.tar.gz"
PROMU_BIN="$SRC_DIR/promu/promu-${PROMU_VERSION}.${PROMU_PLATFORM}/promu"
# Download and unpack a release tarball (URL $1) into dir $2.
fetch_release() {
    local tarball url
    tarball="$(basename "$1")"
    mkdir -p "$2"
    for url in "$1" "$(dirname "$1")/sha256sums.txt"; do
        curl -fsSL --retry 5 --retry-delay 2 \
            --connect-timeout 15 --max-time 300 \
            -o "$2/$(basename "$url")" "$url"
    done
    # Catches corrupt or truncated downloads; the sums come from the same release.
    (cd "$2" && awk -v f="$tarball" '$2 == f' sha256sums.txt | sha256sum -c -)
    tar -xzf "$2/$tarball" -C "$2"
}
echo "Fetching promu v${PROMU_VERSION} from ${PROMU_URL} ..."
fetch_release "$PROMU_URL" "$SRC_DIR/promu"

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
# shortcut: drops upstream's --config $(PROMU_CONF), fine on Linux where it is promu's
# default .promu.yml; extra words in PROMU would re-trigger make's curl rule.
make common-build PROMU="$PROMU_BIN"

# Test before copying, so a failed run leaves no binary make treats as built.
if [ "$RUN_TESTS" = "1" ]; then
    echo "Running upstream tests with $(go version)"
    # Same pinned-fetch for promtool; test-e2e rebuilds the binary, so pass PROMU too.
    PROMTOOL_VERSION="$(sed -n 's/^PROMTOOL_VERSION *?= *//p' Makefile)"
    PROMTOOL_URL="https://github.com/prometheus/prometheus/releases/download/v${PROMTOOL_VERSION}/prometheus-${PROMTOOL_VERSION}.${PROMU_PLATFORM}.tar.gz"
    echo "Fetching promtool v${PROMTOOL_VERSION} from ${PROMTOOL_URL} ..."
    fetch_release "$PROMTOOL_URL" "$SRC_DIR/promtool"
    make test test-e2e checkmetrics checkrules PROMU="$PROMU_BIN" \
        PROMTOOL="$SRC_DIR/promtool/prometheus-${PROMTOOL_VERSION}.${PROMU_PLATFORM}/promtool"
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
