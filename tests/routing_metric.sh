#!/bin/bash
# Exercise routing_prepare without network privileges or real routing changes.
set -eu
source "${1:-scripts/routing.sh}"
STATE_DIR=$(mktemp -d)
trap 'rm -rf -- "$STATE_DIR"' EXIT
VPN_ENDPOINT_IP=192.0.2.1
GATEWAY_IP=192.0.2.2
ip() {
    case "$*" in
        'route show default') printf '%s\n' "$sample" ;;
        'rule show'|'route show table 100'|'route show exact '* ) ;;
        *) echo "Unexpected route mutation" >&2; return 2 ;;
    esac
}
for sample in 'default dev tun0 metric 5 ' 'default dev tun0 metric 5' 'default dev tun0 metric 5 linkdown'; do
    if routing_prepare 2>"$STATE_DIR/result" || ! grep -q 'Default metric5 is occupied' "$STATE_DIR/result"; then
        echo "Failed to reject an existing metric 5 route" >&2
        exit 1
    fi
done
sample='default dev eth0 metric 50 '
if routing_prepare 2>"$STATE_DIR/result" || ! grep -q 'Unexpected route mutation' "$STATE_DIR/result"; then
    echo "Metric 50 should not be treated as metric 5" >&2
    exit 1
fi
echo 'Existing metric 5 routes are preserved, metric 50 is accepted'
