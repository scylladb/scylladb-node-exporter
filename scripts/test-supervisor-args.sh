#!/bin/bash
set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Run the wrapper with isolated config files and record argv instead of starting the exporter.
sed -e "s|/etc/|$tmp/etc/|g" -e "s|/opt/scylladb/node_exporter/node_exporter|$tmp/exporter|" \
    dist/supervisor/scylla-node-exporter.sh > "$tmp/wrapper"
cat > "$tmp/exporter" <<'STUB'
#!/bin/bash
for arg; do printf '%s\n' "$arg"; done
STUB
chmod +x "$tmp/exporter"
mkdir -p "$tmp/etc/sysconfig" "$tmp/etc/default"
config="$tmp/etc/sysconfig/scylla-node-exporter"

check_args() {
    (cd "$tmp" && bash wrapper) > "$tmp/actual"
    diff -u <(for arg; do printf '%s\n' "$arg"; done) "$tmp/actual"
}

# The shipped flags contain no spaces. systemd consumes the single backslash before the dot.
cp dist/sysconfig/scylla-node-exporter "$config"
source "$config"
read -r -a defaults <<< "${SCYLLA_NODE_EXPORTER_ARGS//\\./.}"
check_args "${defaults[@]}"
rm "$config"
cp dist/debian/debian/scylla-node-exporter.default "$tmp/etc/default/scylla-node-exporter"
check_args "${defaults[@]}"

# Older installations quote both regexes inside the assignment.
sed -E "s/(--collector\.[^ ]+-include=)([^ ]+)/\\1'\\2'/g" dist/sysconfig/scylla-node-exporter > "$config"
check_args "${defaults[@]}"

cat > "$config" <<'CONFIG'
SCYLLA_NODE_EXPORTER_ARGS="--path.rootfs='/a b' --name=\"c d\" * ''"
CONFIG
check_args '--path.rootfs=/a b' '--name=c d' '*' ''

cat > "$config" <<'CONFIG'
SCYLLA_NODE_EXPORTER_ARGS="a\ b 'c\d' \"e\f\" --include='^foo\\\\.service$'"
CONFIG
check_args 'a b' cd ef '--include=^foo\.service$'

echo 'SCYLLA_NODE_EXPORTER_ARGS=""' > "$config"
check_args
