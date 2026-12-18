#!/bin/bash
# Only inside unshare -mn with private mount propagation and no external links.
set -euo pipefail
[[ $(ip -o link | wc -l) == 1 ]]
for ns in mnt net; do [[ $(readlink /proc/self/ns/$ns) != "$(readlink /proc/1/ns/$ns)" ]]; done
[[ $(findmnt -no PROPAGATION /) == private ]]
base=$PWD
mount -t tmpfs -o mode=755 tmpfs /run
mkdir /run/rpi-awg-map
ip link set lo up
ip link add eth0 type dummy
ip addr add 192.168.8.145/24 dev eth0
ip link set eth0 up
ipset create bypass_domains hash:ip timeout 604800
export PYTHONPATH=$base/scripts/dns-bypass
T=$(mktemp -d)
cd "$T"
cleanup(){ for p in ${pid:-} ${worker:-} ${peer:-}; do kill "$p" 2>/dev/null || true; wait "$p" || true; done; }
trap cleanup EXIT
python3 -B - "$base/scripts/dnsmasq.conf" <<'PY' >worker.log 2>&1 &
from pathlib import Path
import map,sys
map.serve(map.SOCK,Path(sys.argv[1]).read_text(),lambda conn:True)
PY
worker=$!
python3 -B - <<'PY' >peer.log 2>&1 &
import socket,struct,os
s=socket.socket(2,2)
s.bind(('127.0.0.1',5599))
def enc(n):return b''.join(bytes([len(t)])+t for t in n.split(b'.'))+b'\0'
while True:
 q,a=s.recvfrom(4096)
 i=q.index(b'\0',12)+5
 name=q[12:i-5]
 owner=b'\xc0\x0c'
 records=[]
 if b'alias' in name:
  target=enc(b'target.example.net')
  records.append(owner+struct.pack('!HHIH',5,1,6,len(target))+target)
  owner=target
 ip='8.8.8.8'
 ttl=30
 if b'alias' in name or b'target' in name: ip='9.9.9.9'
 if b'private' in name: ip='10.1.1.1'
 if b'short' in name: ttl=2
 if b'rotate' in name:
  ttl=2
  ip='1.0.0.1' if os.path.exists('changed') else '1.1.1.1'
 if b'stale' in name:
  if os.path.exists('offline'): continue
  ttl=2
  ip='8.8.4.4'
 records.append(owner+struct.pack('!HHIH',1,1,ttl,4)+socket.inet_aton(ip))
 s.sendto(q[:2]+struct.pack('!HHHHH',0x8180,1,len(records),0,0)+q[12:i]+b''.join(records),a)
PY
peer=$!
sed -e "s|/run/rpi-awg-direct-dns|$T|g" -e 's/192\.168\.8\.145$/127.0.0.1/' -e '/trust-anchor-file:/d' -e '/root-hints:/d' -e '/^remote-control:/i\    do-not-query-localhost: no' "$base/scripts/direct-dns/unbound.conf" >test.conf
cat >>test.conf <<'CONF'
forward-zone:
    name: "."
    forward-addr: 127.0.0.1@5599
CONF
LD_PRELOAD="$base/pin.so" LAB_DEV=eth0 LAB_SRC=192.168.8.145 "$base/unbound" -d -c "$T/test.conf" >log 2>&1 &
pid=$!
sleep .6
kill -0 "$worker" "$pid" || { cat worker.log log; exit 1; }
q(){ dig +tries=1 +time=4 @127.0.0.1 -p 16531 "$1" A +short "${3:-+notcp}" | tee -a answers | grep -Fx "$2"; }
has(){ ipset test bypass_domains "$1" 2>/dev/null; }
lease(){ ipset save bypass_domains | awk -v ip="$1" '$3==ip{print $5}'; }
q notru.example.net 8.8.8.8
q sample.notxn--p1ai 8.8.8.8
q sample.xn--p1ai.example.net 8.8.8.8
q notreallyvk.com 8.8.8.8
if has 8.8.8.8; then exit 1; fi
q sample.xn--p1ai 8.8.8.8
has 8.8.8.8
[[ $(lease 8.8.8.8) -le 31 ]]
ipset del bypass_domains 8.8.8.8
q sub.sample.xn--p1ai 8.8.8.8 +tcp
has 8.8.8.8
ipset del bypass_domains 8.8.8.8
q private.sample.ru 10.1.1.1
if has 10.1.1.1; then exit 1; fi
q sub.sample.ru 8.8.8.8
has 8.8.8.8
[[ $(lease 8.8.8.8) -le 31 ]]
ipset del bypass_domains 8.8.8.8
sleep 1
q sub.sample.ru 8.8.8.8 +tcp
has 8.8.8.8
[[ $(lease 8.8.8.8) -le 30 ]]
q short.vk.com 8.8.8.8
[[ $(lease 8.8.8.8) -gt 3 ]]
q alias.sample.ru 9.9.9.9
has 9.9.9.9
[[ $(lease 9.9.9.9) -le 7 ]]
q rotate.sample.ru 1.1.1.1
has 1.1.1.1
q stale.sample.ru 8.8.4.4
touch changed offline
sleep 4
if has 1.1.1.1; then exit 1; fi
q rotate.sample.ru 1.0.0.1
has 1.0.0.1
q stale.sample.ru 8.8.4.4
has 8.8.4.4
sleep 2
if has 9.9.9.9; then exit 1; fi
kill "$worker"; wait "$worker" || true; worker=
dig +tries=1 +time=4 @127.0.0.1 -p 16531 sub.sample.ru A +noall +comments | grep SERVFAIL
echo 'PASS: suffixes, CNAME, cache restore, overlapping leases, expiry, rotation, stale, helper outage'
