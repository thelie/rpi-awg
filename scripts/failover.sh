#!/bin/bash
# Host-side timer for the existing Pi gateway. Run only from a root-owned copy.
set -euo pipefail
state=/home/thelie/rpi-awg/state
run=/run/rpi-awg-failover
manual=/var/lib/rpi-awg-failover/direct
endpoint=151.245.216.130
rule=(-i eth0 -s 192.168.8.0/24 ! -d 192.168.8.0/24 -m conntrack --ctdir ORIGINAL -m mark --mark 0 -m comment --comment rpi-awg-failover -j MARK --set-mark 100)
pre() { iptables-nft -w 3 -t mangle "$1" RPI_AWG_PRE "${rule[@]}"; }
# Keep watchdog pings and tunnel probes on awg0.
out() {
    iptables-nft -w 3 -t mangle "$1" RPI_AWG_MARK -o awg0 ! -d 10.203.77.0/24 \
        -m owner ! --gid-owner 65534 -m mark --mark 0 -m comment --comment rpi-awg-failover -j MARK --set-mark 100
}
disable() {
    if out -C 2>/dev/null; then out -D; fi
    if pre -C 2>/dev/null; then pre -D; echo 'LAN direct fallback disabled'; fi
    rm -f "$run/direct"
}
repair() {
    local addr
    for addr in "$endpoint" 8.8.8.8 1.1.1.1; do
        [[ -f "$state/$addr.route" ]] || return 1
        if [[ -z $(ip route show exact "$addr/32") ]]; then
            ip route add "$addr/32" via 192.168.8.1 dev eth0
        fi
    done
    if [[ -z $(ip route show table 100 2>/dev/null) ]]; then
        ip route add default via 192.168.8.1 dev eth0 table 100
    fi
    ip route get 9.9.9.9 mark 100 | grep -q 'via 192.168.8.1 dev eth0 table 100'
}
tunnel_route() {
    ip -4 route show default | awk '
        $1 == "default" {
            tunnel = metric = down = 0
            for (i = 2; i <= NF; i++) {
                if ($i == "dev" && $(i+1) == "awg0") tunnel = 1
                if ($i == "metric" && $(i+1) == "5") metric = 1
                if ($i == "linkdown") down = 1
            }
            if (tunnel && metric && !down) found = 1
        }
        END { exit !found }
    ' || return 1
}
monitor() {
    setpriv --regid 65534 --clear-groups /usr/bin/python3 -I "${monitor_path:-/usr/local/lib/rpi-awg/failover_monitor.py}" \
        "$1" "$run" "${manual%/*}" "${@:2}"
}
tick() {
    local direct=0 forced=0 route=0 action
    if [[ -f $manual ]]; then forced=1; touch "$run/direct"; fi
    if [[ -f $run/direct ]]; then direct=1; ensure_direct; fi
    if tunnel_route; then route=1; fi
    action=$(monitor sample "$route" "$direct" "$forced")
    case "$action" in
        direct) touch "$run/direct"; ensure_direct; pre -C; out -C ;;
        vpn) disable ;;
        *) return 1 ;;
    esac
    monitor commit
}
ensure_direct() {
    if ! pre -C 2>/dev/null; then
        pre -A
        echo 'LAN direct fallback enabled'
    fi
    if ! out -C 2>/dev/null; then out -A; fi
}
report() {
    if [[ -f $manual ]]; then echo "Mode: direct (manual)"; else echo "Mode: auto"; fi
    echo "Server: Hostkey ($endpoint)"
    if ! iptables-nft -w 3 -t mangle -C PREROUTING -j RPI_AWG_PRE 2>/dev/null ||
       ! iptables-nft -w 3 -t mangle -C OUTPUT -j RPI_AWG_MARK 2>/dev/null; then
        echo "WARNING: gateway hooks missing"
    fi
    if pre -C 2>/dev/null; then echo "LAN: direct"; else echo "LAN: normal VPN policy"; fi
    if out -C 2>/dev/null; then echo "Pi: direct"; else echo "Pi: normal VPN policy"; fi
    monitor status
    local stamp latency
    stamp=$(timeout 2 docker exec awg-client awg show awg0 latest-handshakes 2>/dev/null | awk 'NR==1 {print $2}') || stamp=0
    if [[ $stamp =~ ^[1-9][0-9]*$ ]]; then echo "Handshake age: $(( $(date +%s) - stamp )) s"; else echo "Handshake: unavailable"; fi
    latency=$(LC_ALL=C ping -I awg0 -c1 -W1 10.203.77.1 2>/dev/null | awk -F'time=' '/time=/{print $2}') || latency=
    echo "VPN ping: ${latency:-unavailable}"
    if dig +tries=1 +time=1 +short @192.168.8.1 www.wikipedia.org A | grep -Eq '^[0-9.]+$'; then
        echo "Router DNS: OK"
    else
        echo "Router DNS: unavailable"
    fi
}
main() {
    umask 077
    mkdir -p "$run"
    exec 9>"$run/lock"
    flock -w 15 9
    case ${1:-check} in
        status) flock -u 9; report; return ;;
        history) monitor history; return ;;
        direct) mkdir -p "${manual%/*}"; touch "$manual" ;;
        auto) rm -f "$manual" ;;
        disable) disable; rm -f "$run/count" "$run/sample.json" "$manual"; return ;;
        check) ;;
        *) return 2 ;;
    esac
    [[ -f "$state/owned" ]]
    ip -4 addr show dev eth0 | grep -q 'inet 192.168.8.145/24 '
    ip rule show | grep -Eq '^10000:.*fwmark 0x64 lookup 100'
    iptables-nft -w 3 -t nat -C RPI_AWG_NAT -o eth0 -m mark --mark 100 -j MASQUERADE
    repair
    tick
    if [[ $# -gt 0 ]]; then flock -u 9; report; fi
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
