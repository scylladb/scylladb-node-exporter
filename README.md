# scylladb-node-exporter

Standalone packaging of [Prometheus node_exporter](https://github.com/prometheus/node_exporter) for ScyllaDB.

This repository builds the upstream node_exporter from source with the pinned Go toolchain, strips it, and produces RPM/DEB packages that are published to the shared ScyllaDB package repository.

Building from source with the latest Go clears Go stdlib/toolchain CVEs, and
`build.sh` additionally bumps the `golang.org/x/*` dependency modules to their
latest patched releases to clear dependency CVEs (set `PATCH_DEPS=0` to build
pristine upstream sources). CI scans the resulting binary with
[Trivy](https://github.com/aquasecurity/trivy) and fails on fixable
HIGH/CRITICAL vulnerabilities.

## Versioning

The version follows the upstream node_exporter version with a ScyllaDB packaging revision suffix:
- Format: `<upstream_version>-<revision>` (e.g. `1.11.1-1`)
- The upstream version is in the `VERSION` file
- The Go toolchain used to build is pinned in `.go-version`
- A release is tagged `v<VERSION>` (e.g. `v1.11.1-1`), on a commit whose
  `VERSION` holds that version: the release workflow fails on any other tag,
  as the packages take their version from `VERSION`, not from the tag

The packaging revision is bumped (e.g. `1.11.1-1` → `1.11.1-2`) when the
upstream node_exporter source is unchanged but the binary is rebuilt with a
newer Go toolchain — so a Go-only rebuild is distinguishable. The
`check-upstream` workflow proposes both kinds of update automatically:
a new node_exporter release resets the revision to `-1`, while a newer Go
release bumps the revision.

## Building

Requires a Go toolchain (matching `.go-version`) and `git` on PATH.

```bash
# Clone the upstream tag and build node_exporter from source
make build

# Build and run upstream's unit, end-to-end and metrics/rules checks
make test

# Build and strip (default target; also produces debuginfo)
make all

# Clean
make clean
```

`build.sh` downloads the pinned `promu` release (0.21.0), with retries, into
its temporary build directory, checks it against the release's
`sha256sums.txt`, and uses it instead of upstream's, so any promu in
`$GOPATH/bin` is left alone. Set `PROMU_VERSION` to use a different release.
`--test` fetches upstream's pinned `promtool` the same way.

## Starting the packaged service

After a fresh RPM or Debian install, the administrator or provisioning script
must start the exporter once the `scylla` user, group and configuration are ready.
On Debian this replaces the previous automatic start at install time.

```sh
sudo systemctl start scylla-node-exporter
```

Debian enables the service at boot. RPM follows the distribution preset.
To enable it at boot explicitly, run `sudo systemctl enable scylla-node-exporter`.

Upgrades request a restart only for a running exporter. Debian also respects
`policy-rc.d`. If the service failed, fix the cause and start it manually
after upgrading.

## FIPS 140-3

`build.sh` sets `GOFIPS140=v1.0.0` for the build, which selects the frozen,
NIST-certified (CMVP Certificate #5247) [Go Cryptographic Module][go-fips]
v1.0.0 and enables FIPS mode by default. The exporter therefore starts in FIPS
mode with no runtime configuration, including on hosts whose kernel FIPS
indicator (`/proc/sys/crypto/fips_enabled`) is off.

Selecting the module at build time is what matters for compliance:
`GODEBUG=fips140=on` can also enable FIPS mode at runtime, but only a
`GOFIPS140` build links one of the frozen module versions rather than the
in-tree, unvalidated `crypto/internal/fips140` sources. `GODEBUG=fips140=off`
(for example in `/etc/sysconfig/scylla-node-exporter`) still opts out at
runtime. To build a binary that neither defaults to FIPS mode nor carries a
validated module, run `make clean && GOFIPS140=off make build`; `make clean` is
needed because `make build` only re-runs when `build.sh`, `VERSION` or
`.go-version` change.

The module version is frozen at its certification point, so v1.0.0 is the
crypto code of the Go 1.24 era: fixes made in later Go crypto releases do not
reach these code paths, and scanners that read the Go toolchain version from
the build info will not flag them. When `.go-version` moves to a Go release
that ships a newer certified module (`cat $GOROOT/lib/fips140/certified.txt`),
bump `GOFIPS140` to match; Go 1.27.5 ships v1.26.0 (CMVP Certificate #5581).
`build.sh` prints a note when the pinned module is older than the toolchain's
certified one.

Because FIPS mode is built in, cryptographic code paths are limited to
FIPS-approved algorithms where the Go module enforces it. The main visible
effect is on TLS when the exporter is run with `--web.config.file`: SSLv3,
TLS 1.0 and TLS 1.1 as well as non-approved cipher suites are unavailable.

`make check-fips` asserts that the built binary's Go build info reports both
`GOFIPS140=v1.0.0` and `DefaultGODEBUG=fips140=on`; CI and the release workflow
run it so the FIPS build cannot regress silently.

[go-fips]: https://go.dev/doc/security/fips140

## Container images

Every tagged release publishes a multi-arch (amd64/arm64) OCI image to
`scylladb/scylladb-node-exporter` on Docker Hub, tagged with the release
version (e.g. `1.12.1-3`) and `latest`. Its `version` label holds the
upstream version (`1.12.1`) and its `release` label the packaging revision
(`3`), as in the RPM/DEB packages. The image is assembled from the same
stripped, Trivy-scanned binaries produced for the RPM/DEB/relocatable
packages (see `Dockerfile`), on top of
`registry.access.redhat.com/ubi9/ubi-minimal`.

Each published image is submitted to Red Hat for container certification via
`preflight check container --submit=true`; maintainers are notified with a
GitHub issue if certification fails.

## Repository Structure

```
├── VERSION              # Package version (upstream-revision)
├── .go-version          # Pinned Go toolchain used to build
├── build.sh             # Clone upstream tag and build from source
├── Makefile             # Build: build-from-source, strip, debuginfo, FIPS check
├── dist/
│   ├── redhat/          # RPM spec
│   ├── debian/          # Debian packaging
│   ├── systemd/         # systemd unit files
│   ├── sysconfig/       # sysconfig defaults
│   └── supervisor/      # Docker supervisor scripts
├── install.sh           # Relocatable install script
└── scripts/
    └── create-relocatable-package.py
```
