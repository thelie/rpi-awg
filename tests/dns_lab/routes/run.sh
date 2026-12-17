#!/bin/bash
set -euo pipefail
umask 077
D=/opt/awg-dns-lab-1216
test "$(id -u)" != 0
test ! -e results.jsonl
cc -Wall -Werror -O2 -shared -fPIC pin.c -o pin.so -ldl
for spec in 'eth0 192.168.8.145 16531' 'awg0 10.203.77.2 16532'; do
    read -r dev src port <<<"$spec"
    ip route get 198.41.0.4 from "$src" oif "$dev"
    sed -e "s|/run/awg-lab-unbound|$PWD|" -e "s/port: 5351/port: $port/" "$D/unbound.conf" > "$dev.conf"
    printf '    outgoing-interface: %s\n' "$src" >> "$dev.conf"
done
pids=()
stop_pool() {
    for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; wait "$pid" || true; done
    pids=()
}
trap stop_pool EXIT
for r in 1 2 3; do
    date
    ip route show default | grep '^default dev awg0 '
    for dev in eth0 awg0; do
        src=$(awk '/outgoing-interface:/ {print $2}' "$dev.conf")
        LAB_SRC="$src" LAB_DEV="$dev" LD_PRELOAD="$PWD/pin.so" "$D/unbound" -d -c "$PWD/$dev.conf" > "$dev-$r.log" 2>&1 &
        pids+=("$!")
    done
    sleep 1
    for pid in "${pids[@]}"; do kill -0 "$pid"; done
    python3 -B compare.py "$r" >> results.jsonl
    for dev in eth0 awg0; do grep -F "verified device $dev" "$dev-$r.log"; done
    for pid in "${pids[@]}"; do kill -0 "$pid"; done
    stop_pool
    wc -l results.jsonl
done
date
