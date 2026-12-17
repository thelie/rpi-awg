#!/bin/bash
# Run only under unshare -n. Two isolated interfaces, one mock DNS authority.
set -euo pipefail
[[ $(ip -o link | wc -l) == 1 && $(readlink /proc/self/ns/net) != "$(readlink /proc/1/ns/net)" ]]
D=$PWD/scripts/vpn-dns
source "$D/select.sh"
T=$(mktemp -d)
cd "$T"
cleanup() {
    for p in ${resolver:-} ${server:-} ${peer:-}; do kill "$p" 2>/dev/null || true; wait "$p" || true; done
}
trap cleanup EXIT
ip link set lo up
unshare -n sleep 60 &
peer=$!
sleep .2
[[ $(readlink /proc/$peer/ns/net) != "$(readlink /proc/self/ns/net)" ]]
remote() { nsenter -t "$peer" -n -- "$@"; }
for spec in 'eth0 isp 192.168.8.145 192.168.8.1' 'awg0 vpn 10.203.77.2 10.203.77.1'; do
    read -r dev other addr gw <<<"$spec"
    ip link add "$dev" type veth peer name "$other"
    ip link set "$other" netns "$peer"
    ip addr add "$addr/24" dev "$dev"
    ip link set "$dev" up
    remote ip addr add "$gw/24" dev "$other"
    remote ip link set "$other" up
    metric=100
    if [[ $dev == awg0 ]]; then metric=5; fi
    ip route add default via "$gw" dev "$dev" metric "$metric"
done
remote ip link set lo up
remote ip addr add 203.0.113.53/32 dev lo
nsenter -t "$peer" -n -- python3 -u - <<'PY' >requests &
import socket,struct
s=socket.socket(2,2)
s.bind(('203.0.113.53',53))
while True:
    q,a=s.recvfrom(4096)
    i=q.index(b'\0',12)+5
    print(a[0])
    ip={'192.168.8.145':'192.0.2.11','10.203.77.2':'192.0.2.22'}[a[0]]
    rr=b'\xc0\x0c'+struct.pack('!HHIH',1,1,60,4)+socket.inet_aton(ip)
    s.sendto(q[:2]+struct.pack('!HHHHH',0x8180,1,1,0,0)+q[12:i]+rr,a)
PY
server=$!
cp "$D/pin.so" .
ln -s /opt/rpi-awg-vpn-dns/unbound unbound
sed -e "s|/run/rpi-awg-vpn-dns|$T|g" -e '/trust-anchor-file/d' -e '/root-hints/d' "$D/unbound.conf.in" >unbound.conf.in
cat >>unbound.conf.in <<'CONF'
forward-zone:
    name: "."
    forward-addr: 203.0.113.53
CONF
echo '# mock VPN fragment' > forward.conf
sed "s|^D=.*|D=$T|" "$D/start.sh" >start.sh
restart_dns() {
    if [[ -n ${resolver:-} ]]; then kill "$resolver"; wait "$resolver" || true; fi
    source mode
    DNS_MODE="$DNS_MODE" bash start.sh >"$DNS_MODE.log" 2>&1 &
    resolver=$!
    sleep .5
    kill -0 "$resolver" || { cat "$DNS_MODE.log"; return 1; }
    if [[ $DNS_MODE == vpn ]]; then
        grep -Fxq '# mock VPN fragment' unbound.conf
    elif grep -Fxq '# mock VPN fragment' unbound.conf; then
        return 1
    fi
}
check() {
    select_dns . mode
    dig @127.0.0.1 -p 16532 probe.example.net A +short +tries=1 +time=2 | grep -Fx "$1"
    tail -1 requests | grep -Fx "$2"
    remote dig @192.168.8.145 -p 16532 probe.example.net +tcp +time=2 +tries=1 +short | grep -Fx "$1"
}
check 192.0.2.22 10.203.77.2
ip link set awg0 down
touch direct
check 192.0.2.11 192.168.8.145
original=$resolver
touch direct
select_dns . mode
[[ $resolver == "$original" ]]
ip link set awg0 up
ip route replace default via 10.203.77.1 dev awg0 metric 5
rm direct
check 192.0.2.22 10.203.77.2
echo 'Verified VPN -> direct -> VPN, clean caches and idempotent mode handling'
