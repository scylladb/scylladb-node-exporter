#!/bin/bash
#
# install.sh - Install scylla-node-exporter for relocatable/unified builds.
# Usage: ./install.sh [--root ROOT] [--prefix PREFIX] [--sysconfdir SYSCONFDIR]
#                     [--packaging]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root=""
prefix="/opt/scylladb"
sysconfdir="/etc/sysconfig"
packaging=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --root)
            root="$2"
            shift 2
            ;;
        --prefix)
            prefix="$2"
            shift 2
            ;;
        --sysconfdir)
            sysconfdir="$2"
            shift 2
            ;;
        --packaging)
            packaging=true
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

if [ -f "${SCRIPT_DIR}/node_exporter" ] && [ -f "${SCRIPT_DIR}/conf/scylla-node-exporter" ]; then
    # Extracted relocatable tarball layout (created by scripts/create-relocatable-package.py)
    binary_src="${SCRIPT_DIR}/node_exporter"
    license_dir="${SCRIPT_DIR}"
    sysconfig_src="${SCRIPT_DIR}/conf/scylla-node-exporter"
    service_src="${SCRIPT_DIR}/systemd/scylla-node-exporter.service"
    dropin_src="${SCRIPT_DIR}/systemd/scylla-node-exporter.service.d/dependencies.conf"
    supervisor_src="${SCRIPT_DIR}/supervisor/scylla-node-exporter.sh"
else
    # Source checkout build-tree layout
    binary_src="${SCRIPT_DIR}/build/node_exporter.stripped"
    license_dir="${SCRIPT_DIR}/build"
    sysconfig_src="${SCRIPT_DIR}/dist/sysconfig/scylla-node-exporter"
    service_src="${SCRIPT_DIR}/dist/systemd/scylla-node-exporter.service"
    dropin_src="${SCRIPT_DIR}/dist/systemd/scylla-node-exporter.service.d/dependencies.conf"
    supervisor_src="${SCRIPT_DIR}/dist/supervisor/scylla-node-exporter.sh"
fi

install -d -m 0755 "${root}${prefix}/node_exporter"
install -d -m 0755 "${root}${prefix}/node_exporter/licenses"
install -d -m 0755 "${root}${sysconfdir}"
install -d -m 0755 "${root}${prefix}/supervisor"
install -d -m 0755 "${root}/etc/systemd/system/scylla-node-exporter.service.d"

install -m 0755 "${binary_src}" \
    "${root}${prefix}/node_exporter/node_exporter"

for f in LICENSE NOTICE; do
    if [ -f "${license_dir}/$f" ]; then
        install -m 0644 "${license_dir}/$f" \
            "${root}${prefix}/node_exporter/licenses/$f"
    fi
done

install -m 0644 "${sysconfig_src}" \
    "${root}${sysconfdir}/scylla-node-exporter"

if ! $packaging; then
    install -d -m 0755 "${root}/usr/lib/systemd/system"
    install -m 0644 "${service_src}" \
        "${root}/usr/lib/systemd/system/scylla-node-exporter.service"
fi

install -m 0644 "${dropin_src}" \
    "${root}/etc/systemd/system/scylla-node-exporter.service.d/dependencies.conf"

install -m 0755 "${supervisor_src}" \
    "${root}${prefix}/supervisor/scylla-node-exporter.sh"

echo "scylla-node-exporter installed to ${root}${prefix}/node_exporter"
