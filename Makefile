SCRIPT_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
VERSION := $(shell sed 's/-.*//' VERSION)
BUILD_DIR := build

BINARY := $(BUILD_DIR)/node_exporter
STRIPPED := $(BUILD_DIR)/node_exporter.stripped
DEBUGINFO := $(BUILD_DIR)/node_exporter.debug

.PHONY: all build strip check-fips test clean

all: strip

build: $(BINARY)

# Rebuild when a build input changes; switching GOFIPS140 needs `make clean`.
# BUILD_FLAGS=--test tests the same tree the binary is built from (CI, release).
# Phony then, so an up-to-date binary can't skip the tests and look like a pass.
ifneq ($(filter --test,$(BUILD_FLAGS)),)
.PHONY: $(BINARY)
endif
$(BINARY): build.sh VERSION .go-version
	./build.sh --output-dir $(BUILD_DIR) $(BUILD_FLAGS)

# Fail unless the binary is built with the FIPS module on by default (build.sh).
check-fips: $(BINARY)
	@info="$$(go version -m $(BINARY))" || { echo "ERROR: go version -m $(BINARY) failed" >&2; exit 1; }; \
	if ! echo "$$info" | grep -q 'GOFIPS140=v1\.0\.0'; then \
		echo "ERROR: $(BINARY) was not built with the Go FIPS 140-3 module (GOFIPS140=v1.0.0)" >&2; \
		exit 1; \
	fi; \
	if ! echo "$$info" | sed -n 's/.*DefaultGODEBUG=//p' | tr ',' '\n' | grep -qx 'fips140=on'; then \
		echo "ERROR: $(BINARY) does not start in FIPS 140-3 mode (DefaultGODEBUG lacks fips140=on)" >&2; \
		exit 1; \
	fi; \
	echo "FIPS 140-3 OK: $(BINARY) links the Go Cryptographic Module and starts in FIPS mode"

strip: $(STRIPPED)

$(STRIPPED): $(BINARY)
	objcopy --only-keep-debug $(BINARY) $(DEBUGINFO)
	cp $(BINARY) $(STRIPPED)
	strip $(STRIPPED)
	objcopy --add-gnu-debuglink=$(DEBUGINFO) $(STRIPPED)

test:
	./build.sh --output-dir $(BUILD_DIR)/test --test

clean:
	rm -rf $(BUILD_DIR)
