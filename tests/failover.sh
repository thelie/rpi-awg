#!/bin/bash
# Invoke inside an isolated disposable network namespace.
set -eu
[[ $(ip -o link | wc -l) == 1 ]]
source scripts/failover.sh
run=$(mktemp -d)
state=$run
manual=$run/manual
trap 'rm -rf "$run"' EXIT
ip link add eth0 type dummy
ip link set eth0 up
ip addr add 192.168.8.145/24 dev eth0
ip rule add priority 10000 fwmark 100 table 100
touch "$state"/{owned,1.1.1.1.route,8.8.8.8.route,151.245.216.130.route}
iptables-nft -t mangle -N RPI_AWG_PRE
iptables-nft -t mangle -N RPI_AWG_MARK
iptables-nft -t nat -N RPI_AWG_NAT
iptables-nft -t nat -A RPI_AWG_NAT -o eth0 -m mark --mark 100 -j MASQUERADE
# Isolate rule reconciliation from the separately tested probe scheduler.
monitor() {
    case $1 in
        sample) if [[ $4 == 1 || $result == 1 ]]; then echo direct; else echo vpn; fi ;;
    esac
}
report() { :; }
result=0
main; main
if pre -C 2>/dev/null; then exit 1; fi
result=1
main; main
pre -C
ip route del 151.245.216.130/32
ip route del default via 192.168.8.1 dev eth0 table 100
pre -D
main
pre -C
ip route get 151.245.216.130 | grep 'via 192.168.8.1'
result=0
main; main
main
if pre -C 2>/dev/null; then exit 1; fi
main direct
main; main; main
pre -C; out -C
main auto; main; main
if pre -C 2>/dev/null || out -C 2>/dev/null; then exit 1; fi
echo PASS
