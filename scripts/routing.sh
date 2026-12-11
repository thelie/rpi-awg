#!/bin/bash
# Persist only routes created by this gateway; preserve all original defaults.
STATE_DIR=${STATE_DIR:-/run/rpi-awg}
routing_restore() {
    [[ -f "$STATE_DIR/owned" ]] || return 0
    ip route del default dev awg0 metric 5 2>/dev/null || true
    ip rule del priority 10000 fwmark 100 table 100 2>/dev/null || true
    ip route del default via "$GATEWAY_IP" dev eth0 table 100 2>/dev/null || true
    local file route addr
    for file in "$STATE_DIR"/*.route; do
        [[ -f "$file" ]] || continue
        addr=${file##*/}; addr=${addr%.route}
        ip route del "$addr/32" via "$GATEWAY_IP" dev eth0 2>/dev/null || true
        while IFS= read -r route; do
            [[ -n "$route" ]] || continue
            read -r -a fields <<< "$route"
            ip route replace "${fields[@]}" || return 1
        done < "$file"
        rm -f "$file"
    done
    rm -f "$STATE_DIR/owned"
}
routing_prepare() {
    mkdir -p "$STATE_DIR"; chmod 700 "$STATE_DIR"
    routing_restore
    [[ -z "$(ip route show table 100 2>/dev/null)" ]] || { echo 'Routing table100 is occupied' >&2; return 1; }
    ! ip rule show | command grep -q '^10000:' || { echo 'Rule10000 is occupied' >&2; return 1; }
    ! ip route show default | command grep -Eq '(^|[[:space:]])metric[[:space:]]+5([[:space:]]|$)' || { echo 'Default metric5 is occupied' >&2; return 1; }
    local addr
    local -a pins=("$VPN_ENDPOINT_IP")
    while IFS= read -r addr; do [[ "$addr" =~ ^[0-9.]+$ ]] && pins+=("$addr"); done < <(sed -n 's/^server=//p' /scripts/dnsmasq.conf)
    for addr in "${pins[@]}"; do ip route show exact "$addr/32" > "$STATE_DIR/$addr.route"; done
    touch "$STATE_DIR/owned"
    for addr in "${pins[@]}"; do ip route replace "$addr/32" via "$GATEWAY_IP" dev eth0; done
    ip route add default via "$GATEWAY_IP" dev eth0 table 100
    ip rule add priority 10000 fwmark 100 table 100
}
routing_tunnel() { ip route replace default dev awg0 metric 5; }
