#!/bin/bash
# Own only prefixed chains; never flush Docker, Tailscale or host policies.
ipt() { iptables -w 5 "$@"; }
fw_chain() { ipt -t "$1" -N "$2" 2>/dev/null || true; ipt -t "$1" -F "$2"; }
fw_hook() { ipt -t "$1" -C "$2" -j "$3" 2>/dev/null || ipt -t "$1" -I "$2" 1 -j "$3"; }
firewall_cleanup() {
    local table parent chain
    while read -r table parent chain; do
        while ipt -t "$table" -C "$parent" -j "$chain" 2>/dev/null; do ipt -t "$table" -D "$parent" -j "$chain"; done
        ipt -t "$table" -F "$chain" 2>/dev/null || true
        ipt -t "$table" -X "$chain" 2>/dev/null || true
    done <<'HOOKS'
filter INPUT RPI_AWG_IN
filter OUTPUT RPI_AWG_OUT
filter FORWARD RPI_AWG_FWD
mangle PREROUTING RPI_AWG_PRE
mangle FORWARD RPI_AWG_MSS
mangle OUTPUT RPI_AWG_MARK
nat POSTROUTING RPI_AWG_NAT
HOOKS
}
firewall_mss() {
    # Advertise the routed tunnel MTU minus TCP/IP headers (1280 - 40).
    fw_chain mangle RPI_AWG_MSS
    ipt -t mangle -A RPI_AWG_MSS -i eth0 -o awg0 -s "$LAN_SUBNET" \
        -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
    fw_hook mangle FORWARD RPI_AWG_MSS
}
firewall_apply() {
    local chain iface proto
    for chain in RPI_AWG_IN RPI_AWG_OUT RPI_AWG_FWD; do fw_chain filter "$chain"; done
    fw_chain mangle RPI_AWG_PRE; fw_chain mangle RPI_AWG_MARK; fw_chain nat RPI_AWG_NAT
    firewall_mss
    ipt -A RPI_AWG_IN -i lo -j RETURN
    ipt -A RPI_AWG_IN -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    for iface in eth0 wlan0; do ipt -A RPI_AWG_IN -i "$iface" -s "$LAN_SUBNET" -j RETURN; done
    for iface in awg0 tailscale0 docker0; do ipt -A RPI_AWG_IN -i "$iface" -j RETURN; done
    ipt -A RPI_AWG_IN -j DROP
    ipt -A RPI_AWG_OUT -o lo -j RETURN
    ipt -A RPI_AWG_OUT -o eth0 -p udp -d "$VPN_ENDPOINT_IP" --dport "$VPN_ENDPOINT_PORT" -j RETURN
    ipt -A RPI_AWG_OUT -o awg0 -j RETURN
    ipt -A RPI_AWG_OUT -o tailscale0 -d 100.64.0.0/10 -m conntrack --ctstate ESTABLISHED --ctdir REPLY -j RETURN
    for iface in eth0 wlan0; do
        ipt -A RPI_AWG_OUT -o "$iface" -d "$LAN_SUBNET" -j RETURN
        ipt -A RPI_AWG_OUT -o "$iface" -p udp --sport 68 --dport 67 -j RETURN
        ipt -A RPI_AWG_OUT -o "$iface" -p udp -d 224.0.0.251 --dport 5353 -j RETURN
    done
    ipt -A RPI_AWG_OUT -o eth0 -m mark --mark 100 -j RETURN
    for proto in udp tcp; do ipt -A RPI_AWG_OUT -o eth0 -p "$proto" --dport 53 -j RETURN; done
    ipt -A RPI_AWG_OUT -j DROP
    for iface in docker0 tailscale0; do
        ipt -A RPI_AWG_FWD -i "$iface" -j RETURN
        ipt -A RPI_AWG_FWD -o "$iface" -j RETURN
    done
    ipt -A RPI_AWG_FWD -i eth0 -o eth0 -m mark --mark 100 -j RETURN
    ipt -A RPI_AWG_FWD -i eth0 -o awg0 -s "$LAN_SUBNET" -j RETURN
    ipt -A RPI_AWG_FWD -i awg0 -o eth0 -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    ipt -A RPI_AWG_FWD -i eth0 -o eth0 -m conntrack --ctstate ESTABLISHED,RELATED --ctdir REPLY -j RETURN
    ipt -A RPI_AWG_FWD -j DROP
    ipt -t mangle -A RPI_AWG_PRE -i eth0 -m set --match-set bypass_domains dst -j MARK --set-mark 100
    # Forward LAN SSH to the VPN endpoint using the existing direct route and NAT.
    ipt -t mangle -A RPI_AWG_PRE -i eth0 -s "$LAN_SUBNET" -d "$VPN_ENDPOINT_IP" \
        -p tcp --dport 22 -m conntrack --ctdir ORIGINAL -j MARK --set-mark 100
    ipt -t mangle -A RPI_AWG_MARK -m set --match-set bypass_domains dst -j MARK --set-mark 100
    ipt -t nat -A RPI_AWG_NAT -o awg0 -j MASQUERADE
    ipt -t nat -A RPI_AWG_NAT -o eth0 -m mark --mark 100 -j MASQUERADE
    fw_hook filter INPUT RPI_AWG_IN; fw_hook filter OUTPUT RPI_AWG_OUT; fw_hook filter FORWARD RPI_AWG_FWD
    fw_hook mangle PREROUTING RPI_AWG_PRE; fw_hook mangle OUTPUT RPI_AWG_MARK; fw_hook nat POSTROUTING RPI_AWG_NAT
}
