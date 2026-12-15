#!/bin/bash
# Run only under unshare -n on the Pi, from the staged project root.
set -euo pipefail
[[ $(ip -o link | wc -l) == 1 ]]
source scripts/failover.sh
source scripts/routing.sh
ip link add eth0 type dummy
ip link set eth0 up
ip addr add 192.168.8.145/24 dev eth0
ip rule add priority 10000 fwmark 100 table 100
ip route add default via 192.168.8.1 dev eth0 table 100
iptables-nft -t mangle -N RPI_AWG_PRE
iptables-nft -t mangle -N RPI_AWG_MARK
iptables-nft -t mangle -A PREROUTING -j RPI_AWG_PRE
iptables-nft -t mangle -A OUTPUT -j RPI_AWG_MARK
ensure_direct
log() { echo "$*"; }
CONF_RUNTIME=unused
backoff_interval=300
awg-quick() {
    case $1 in
        down) ip link del awg0 ;;
        up) ip link add awg0 type dummy; ip link set awg0 up ;;
    esac
    pre -C
    out -C
    ip route get 9.9.9.9 mark 100 | grep -q 'via 192.168.8.1 dev eth0 table 100'
}
awg-quick up
routing_tunnel
before=$(iptables-nft -t mangle -S)
# Execute the actual watchdog restart with dummy interfaces and no peer.
source <(sed -n '/^            awg-quick down /,/^            fail_count=0/p' scripts/entrypoint.sh)
[[ ${fail_count:-missing} == 0 ]]
[[ $(iptables-nft -t mangle -S) == "$before" ]]
ip route get 9.9.9.9 | grep 'dev awg0'
setpriv() { [[ "$*" == *"--interface awg0"* ]]; }
healthy
echo 'PASS watchdog preserves direct mode'
