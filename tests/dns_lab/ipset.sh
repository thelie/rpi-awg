#!/bin/bash
# Only inside a new private network namespace, with no external links.
set -euo pipefail
[[ $(ip -o link | wc -l) == 1 && $(readlink /proc/self/ns/net) != "$(readlink /proc/1/ns/net)" ]]
ip link set lo up
D=$(mktemp -d)
cd "$D"
ipset create lab_dns hash:ip timeout 120
cat >test.conf <<'CONF'
server:
    chroot: ""
    username: ""
    directory: "."
    pidfile: ""
    use-syslog: no
    interface: 127.0.0.1
    port: 5351
    do-ip6: no
    do-not-query-localhost: no
    module-config: "ipset validator iterator"
    local-zone: "bypass.example.net." ipset
    domain-insecure: "example.net."
ipset:
    name-v4: "lab_dns"
forward-zone:
    name: "."
    forward-addr: 127.0.0.1@5599
CONF
python3 -u - <<'PY' >requests &
import socket,struct
s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM)
s.bind(('127.0.0.1',5599))
def wire(n):
    return b''.join(bytes([len(t)])+t for t in n.split(b'.'))+b'\0'
while True:
    q,a=s.recvfrom(4096)
    i=q.index(b'\0',12)+5
    name=q[12:i-5]
    print(name)
    records=[]
    owner=b'\xc0\x0c'
    if b'alias' in name:
        target=wire(b'cdn.example.net')
        records.append(owner+struct.pack('!HHIH',5,1,30,len(target))+target)
        owner=target
    v=22 if b'alias' in name or b'cdn' in name else 33 if b'plain' in name else 11
    ttl=30
    if b'rotate' in name:
        import os
        v=45 if os.path.exists("rotated") else 44
        ttl=2
    if b'shared' in name: v=11
    records.append(owner+struct.pack('!HHIH',1,1,ttl,4)+bytes([192,0,2,v]))
    s.sendto(q[:2]+struct.pack('!HHHHH',0x8180,1,len(records),0,0)+q[12:i]+b''.join(records),a)
PY
peer=$!
trap 'kill "$peer" ${server:-} 2>/dev/null || true; wait || true; rm -rf -- "$D"' EXIT
/opt/awg-dns-lab-1216/unbound -d -c test.conf >log 2>&1 &
server=$!
sleep 1
kill -0 "$server" || { tail log; exit 1; }
for host in plain.example.net sub.bypass.example.net alias.bypass.example.net; do
    echo "$host"
    dig +tries=1 +time=3 +short @127.0.0.1 -p 5351 "$host"
    ipset save lab_dns
done
ipset test lab_dns 192.0.2.11
if ipset test lab_dns 192.0.2.33; then exit 1; fi
ipset test lab_dns 192.0.2.22
dig +short @127.0.0.1 -p 5351 shared.example.net
ipset test lab_dns 192.0.2.11
ipset del lab_dns 192.0.2.11
dig +short @127.0.0.1 -p 5351 sub.bypass.example.net
echo 'After cache hit'
ipset save lab_dns
if ipset test lab_dns 192.0.2.11; then echo 'Cache repopulates'; else echo 'Cache did not repopulate'; fi
dig +short @127.0.0.1 -p 5351 rotate.bypass.example.net
touch rotated
sleep 3
dig +short @127.0.0.1 -p 5351 rotate.bypass.example.net
ipset save lab_dns | grep '^add '
wc -l requests
