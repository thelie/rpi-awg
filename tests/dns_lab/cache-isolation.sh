#!/bin/bash
# Run only under unshare -n. Simulate short TTLs, upstream loss and recovery.
set -euo pipefail
[[ $(ip -o link | wc -l) == 1 && $(readlink /proc/self/ns/net) != "$(readlink /proc/1/ns/net)" ]]
ip link set lo up
base=$PWD
D=/opt/rpi-awg-direct-dns
T=$(mktemp -d)
cd "$T"
cleanup() {
 for p in ${resolver:-} ${peer:-}; do kill "$p" 2>/dev/null || true; wait "$p" || true; done
}
trap cleanup EXIT
sed -e "s|/run/rpi-awg-direct-dns|$T|g" -e '/interface: 192.168.8.145@5354/d' -e '/outgoing-interface:/d' -e '/trust-anchor-file:/d' -e '/root-hints:/d' -e '/^remote-control:/i\    do-not-query-localhost: no' "$base/scripts/direct-dns/unbound.conf" > test.conf
cat >>test.conf <<'CONF'
forward-zone:
    name: "."
    forward-addr: 127.0.0.1@5599
CONF
python3 -u - <<'PY' >requests &
import socket,struct,os
s=socket.socket(2,2)
s.bind(('127.0.0.1',5599))
while True:
 q,a=s.recvfrom(4096)
 if os.path.exists("offline"): continue
 i=q.index(b'\0',12)+5
 short=b'short' in q
 print('short' if short else 'long')
 ttl=2 if short else 20
 rr=b'\xc0\x0c'+struct.pack('!HHIH',1,1,ttl,4)+socket.inet_aton('9.9.9.9' if os.path.exists('changed') else '8.8.8.8')
 s.sendto(q[:2]+struct.pack('!HHHHH',0x8180,1,1,0,0)+q[12:i]+rr,a)
PY
peer=$!
/opt/rpi-awg-vpn-dns/unbound -d -c "$T/test.conf" >log 2>&1 &
resolver=$!
sleep .5
kill -0 "$resolver" || { head log; exit 1; }
q(){ dig @127.0.0.1 -p 16531 "$1.example.net" A +tries=1 +time=4 +noall +answer +stats; }
ctl(){ "$D/unbound-control" -c "$T/test.conf" "$@"; }
q long | grep '8.8.8.8'
q short | grep '8.8.8.8'
touch offline
sleep 3
q short | tee stale
grep -q '8.8.8.8' stale
ctl stats_noreset | grep -E '^total.num.expired=[1-9]'
touch changed
rm offline
sleep 3
q short | grep '9.9.9.9'
ttl=$(q long | awk '/IN[[:space:]]+A[[:space:]]/ {print $2}')
if ((ttl>1)); then sleep "$((ttl-1))"; fi
q long | grep '8.8.8.8'
sleep 1
q long | grep '9.9.9.9'
ctl stats_noreset | grep -E '^total.num.prefetch=[1-9]'
ctl reload_keep_cache
sleep 1
q long | grep '9.9.9.9'
echo 'Stale, recovery, prefetch and reload verified'
