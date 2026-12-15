#!/bin/bash
# Run only under unshare -n on the Pi. No host routing, VPN peers or external DNS.
set -euo pipefail
[[ $(ip -o link | wc -l) == 1 ]]
source scripts/failover.sh
monitor_path="$PWD/scripts/failover_monitor.py"
umask 077
run=$(mktemp -d)
manual=$run/manual
cleanup() {
    if [[ -n ${server:-} ]]; then kill "$server" 2>/dev/null || true; wait "$server" || true; fi
    if [[ -n ${peer:-} ]]; then kill "$peer" 2>/dev/null || true; wait "$peer" || true; fi
    rm -rf -- "$run"
}
trap cleanup EXIT
# The isolated peer serves only a temporary self-signed test certificate.
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=www.wikipedia.org \
    -addext subjectAltName=DNS:www.wikipedia.org,DNS:dns.google -keyout "$run/key" -out "$run/cert" 2>"$run/keygen.log"
export SSL_CERT_FILE=$run/cert
unshare -n sleep 120 &
peer=$!
for i in {1..50}; do
    [[ $(readlink /proc/$peer/ns/net) != "$(readlink /proc/self/ns/net)" ]] && break
    sleep .05
done
[[ $(readlink /proc/$peer/ns/net) != "$(readlink /proc/self/ns/net)" ]]
remote() { nsenter -t "$peer" -n -- "$@"; }
ip link add awg0 type veth peer name test0
ip link set test0 netns "$peer"
ip addr add 192.0.2.1/30 dev awg0
ip link set awg0 up
remote ip addr add 192.0.2.2/30 dev test0
remote ip addr add 185.15.59.224/32 dev test0
remote ip link set test0 up
ip route add default dev awg0 metric 5
ip neigh replace 185.15.59.224 lladdr "$(remote ip -o link show test0 | awk '{for(i=1;i<=NF;i++) if($i=="link/ether") print $(i+1)}')" nud permanent dev awg0
iptables-nft -t mangle -N RPI_AWG_PRE
iptables-nft -t mangle -N RPI_AWG_MARK
iptables-nft -t mangle -A OUTPUT -j RPI_AWG_MARK
ip link add eth0 type veth peer name isp0
ip link set isp0 netns "$peer"
ip addr add 192.168.8.145/24 dev eth0
ip link set eth0 up
remote ip addr add 192.168.8.1/24 dev isp0
remote ip addr add 8.8.8.8/32 dev isp0
remote ip link set isp0 up
ip rule add priority 10000 fwmark 100 table 100
ip route add default via 192.168.8.1 dev eth0 table 100
# With both paths down, never enable a new direct route.
for n in 1 2 3; do tick; done
[[ ! -f $run/direct && $(cat "$run/count") == -3 ]]
grep -q '"isp":false' "$run/sample.json"
nsenter -t "$peer" -n -- python3 - "$run" >"$run/log" 2>&1 <<'PY' &
import ssl,sys,http.server
ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(sys.argv[1]+'/cert',sys.argv[1]+'/key')
srv=http.server.ThreadingHTTPServer(('0.0.0.0',443),http.server.SimpleHTTPRequestHandler)
srv.socket=ctx.wrap_socket(srv.socket,server_side=True)
srv.serve_forever()
PY
server=$!
for i in {1..50}; do
    if remote ss -lnt | grep -q ':443 '; then break; fi
    sleep .05
done
remote ip addr del 185.15.59.224/32 dev test0
tick
pre -C
out -C
grep -q '"isp":true' "$run/sample.json"
remote ip addr add 185.15.59.224/32 dev test0
for n in 1 2 3; do
    tick
    [[ $(cat "$run/count") == "$n" ]]
    pre -C; out -C; sleep 3
done
for n in {1..10}; do
    tick
    [[ -e $run/direct ]] || break
    sleep 3
done
monitor history
[[ ! -e $run/direct ]]
if pre -C 2>/dev/null || out -C 2>/dev/null; then exit 1; fi
[[ $(grep -c 'HEAD / HTTP' "$run/log") -ge 10 ]]
echo 'PASS: dual outage, independent ISP, 30s HTTPS recovery over isolated awg0'
