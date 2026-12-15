#!/bin/bash
# Run only under unshare -n on the Pi. No host routing, VPN peers or external DNS.
set -euo pipefail
[[ $(ip -o link | wc -l) == 1 ]]
source scripts/failover.sh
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
    -addext subjectAltName=DNS:www.wikipedia.org -keyout "$run/key" -out "$run/cert" 2>"$run/keygen.log"
export CURL_CA_BUNDLE=$run/cert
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
touch "$run/direct"
echo -3 > "$run/count"
ensure_direct
nsenter -t "$peer" -n -- python3 - "$run" >"$run/log" 2>&1 <<'PY' &
import ssl,sys,http.server
ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(sys.argv[1]+'/cert',sys.argv[1]+'/key')
srv=http.server.HTTPServer(('185.15.59.224',443),http.server.SimpleHTTPRequestHandler)
srv.socket=ctx.wrap_socket(srv.socket,server_side=True)
srv.serve_forever()
PY
server=$!
for i in {1..50}; do
    if remote ss -lnt | grep -q ':443 '; then break; fi
    sleep .05
done
for n in 1 2 3; do
    tick
    [[ $(cat "$run/count") == "$n" ]]
    if (( n < 3 )); then pre -C; out -C; fi
done
[[ ! -e $run/direct ]]
if pre -C 2>/dev/null || out -C 2>/dev/null; then exit 1; fi
[[ $(grep -c 'HEAD / HTTP' "$run/log") == 3 ]]
echo 'PASS: three real HTTPS requests over isolated awg0, both fallback rules removed'
