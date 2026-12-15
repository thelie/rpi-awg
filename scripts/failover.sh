#!/bin/bash
# Host-side timer for the existing Pi gateway. Run only from a root-owned copy.
set -euo pipefail
state=/home/thelie/rpi-awg/state
run=/run/rpi-awg-failover
manual=/var/lib/rpi-awg-failover/direct
endpoint=212.69.85.74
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
healthy() {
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
    setpriv --regid 65534 --clear-groups curl -q -4sSI --noproxy '*' --interface awg0 --max-time 3 --resolve www.wikipedia.org:443:185.15.59.224 https://www.wikipedia.org/ -o /dev/null 2>/dev/null ||
    setpriv --regid 65534 --clear-groups curl -q -4sS --noproxy '*' --interface awg0 --max-time 3 https://8.8.4.4/ -o /dev/null 2>/dev/null ||
    setpriv --regid 65534 --clear-groups curl -q -4sS --noproxy '*' --interface awg0 --max-time 3 https://1.0.0.1/cdn-cgi/trace -o /dev/null 2>/dev/null
}
tick() {
    local last=0
    # Restore a latched fallback before potentially slow tunnel probes.
    if [[ -f $run/direct ]]; then ensure_direct; fi
    [[ ! -f $run/count ]] || read -r last < "$run/count"
    if [[ -f $manual ]]; then
        last=0
        touch "$run/direct"
    elif healthy; then
        (( last > 0 )) || last=0
        last=$((last+1))
        if (( last >= 3 )); then disable; last=3; fi
    else
        (( last < 0 )) || last=0
        last=$((last-1))
        if (( last <= -3 )); then touch "$run/direct"; last=-3; fi
    fi
    echo "$last" > "$run/count.new"
    mv "$run/count.new" "$run/count"
    if [[ -f $run/direct ]]; then ensure_direct; fi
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
    if pre -C 2>/dev/null; then echo "LAN: direct"; else echo "LAN: normal VPN policy"; fi
    if out -C 2>/dev/null; then echo "Pi: direct"; else echo "Pi: normal VPN policy"; fi
}
main() {
    umask 077
    mkdir -p "$run"
    exec 9>"$run/lock"
    flock -w 15 9
    case ${1:-check} in
        status) report; return ;;
        direct) mkdir -p "${manual%/*}"; touch "$manual" ;;
        auto) rm -f "$manual" ;;
        disable) disable; rm -f "$run/count" "$manual"; return ;;
        check) ;;
        *) return 2 ;;
    esac
    [[ -f "$state/owned" ]]
    ip -4 addr show dev eth0 | grep -q 'inet 192.168.8.145/24 '
    ip rule show | grep -Eq '^10000:.*fwmark 0x64 lookup 100'
    iptables-nft -w 3 -t nat -C RPI_AWG_NAT -o eth0 -m mark --mark 100 -j MASQUERADE
    repair
    tick
    if [[ $# -gt 0 ]]; then report; fi
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
