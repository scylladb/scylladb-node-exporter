#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

set -a
if [ -f /etc/sysconfig/scylla-node-exporter ]; then
    . /etc/sysconfig/scylla-node-exporter
elif [ -f /etc/default/scylla-node-exporter ]; then
    . /etc/default/scylla-node-exporter
fi
set +a

# Split SCYLLA_NODE_EXPORTER_ARGS into argv matching systemd's $VAR expansion:
# respect single/double quotes and backslash escapes without shell evaluation
# or pathname expansion (globbing).
split_args() {
    local input="$1" i ch word="" in_word=0 quote="" escaped=0
    ARGS=()
    for (( i = 0; i < ${#input}; i++ )); do
        ch="${input:i:1}"
        if (( escaped )); then
            word+="$ch"; escaped=0
        elif [[ "$ch" == \\ ]]; then
            escaped=1; in_word=1
        elif [[ -n "$quote" ]]; then
            if [[ "$ch" == "$quote" ]]; then quote=""; else word+="$ch"; fi
        elif [[ "$ch" == [\'\"] ]]; then
            quote="$ch"; in_word=1
        elif [[ "$ch" == [$' \t\n\r'] ]]; then
            if (( in_word )); then ARGS+=("$word"); word=""; in_word=0; fi
        else
            word+="$ch"; in_word=1
        fi
    done
    if (( in_word )); then ARGS+=("$word"); fi
}

split_args "${SCYLLA_NODE_EXPORTER_ARGS:-}"
exec /opt/scylladb/node_exporter/node_exporter "${ARGS[@]}"
