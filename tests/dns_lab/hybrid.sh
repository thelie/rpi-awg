#!/bin/bash
# Run as a non-root user on Pi from a private temporary directory.
set -euo pipefail
D=/opt/rpi-awg-vpn-dns
[[ $EUID != 0 && ! -e test.conf ]]
sed -e '/^remote-control:/,$d' -e '/interface: 192.168.8.145/d' \
    -e "s|/run/rpi-awg-vpn-dns|$PWD|" -e 's/16532/16619/g;s/@SOURCE@/10.203.77.2/' \
    unbound.conf.in > base
echo '    verbosity: 3' >> base
for mode in cloudflare google both outage; do
    cp base test.conf
    case $mode in
        cloudflare) sed '/8.8.4.4@/d;s/forward-first: yes/forward-first: no/' forward.conf ;;
        google) sed '/1.0.0.1@/d;s/forward-first: yes/forward-first: no/' forward.conf ;;
        both) cat forward.conf ;;
        outage) sed 's/#.*/#invalid.example/' forward.conf ;;
    esac >> test.conf
    LAB_DEV=awg0 LAB_SRC=10.203.77.2 LD_PRELOAD=/opt/rpi-awg-direct-dns/pin.so \
        "$D/unbound" -d -c "$PWD/test.conf" > "$mode.log" 2>&1 &
    pid=$!
    trap 'kill "$pid" 2>/dev/null || true' EXIT
    sleep .4
    kill -0 "$pid"
    for i in 1 2; do
        dig +time=20 +tries=1 @127.0.0.1 -p 16619 cloudflare.com A +dnssec > result
        grep -E 'flags:|Query time:' result
        grep -q ' ad;' result
        grep -q 'IN[[:space:]]*A[[:space:]]' result
    done
    kill "$pid"
    wait "$pid"
    trap - EXIT
    grep -E 'verified device|reply from|answers from cache' "$mode.log" | tail -12
    grep -q 'verified device awg0' "$mode.log"
    grep -q "1 answers from cache" "$mode.log"
    if [[ $mode == outage ]]; then
        grep -q "certificate verify failed" "$mode.log"
        grep -q "reply from .*#53" "$mode.log"
    else
        grep -q "reply from .*#853" "$mode.log"
    fi
    echo "$mode passed"
done
# Use a private lab build of the production bind guard with a different listener.
sed 's/16532/16619/g' pin.c > lab-pin.c
cc -Wall -Werror -O2 -shared -fPIC lab-pin.c dot-outage.c -ldl -o lab-pin.so
cat base forward.conf > test.conf
touch refuse-dot
LAB_DEV=awg0 LAB_SRC=10.203.77.2 LD_PRELOAD="$PWD/lab-pin.so" \
    "$D/unbound" -d -c "$PWD/test.conf" > recovery.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
sleep .5
dig +tries=1 +time=10 @127.0.0.1 -p 16619 cloudflare.com A +dnssec > result
grep ' ad;' result
grep -q 'reply from .*#53$' recovery.log
! grep -q 'reply from .*#853$' recovery.log || exit 1
mv refuse-dot restored
dig +tries=1 +time=10 @127.0.0.1 -p 16619 www.kernel.org A > result
grep 'status: NOERROR' result
grep 'reply from .*#853$' recovery.log | tail -2
kill "$pid"
wait "$pid"
trap - EXIT
echo 'recovery passed'
