#!/bin/bash
# Run only in an isolated Docker network namespace, never with --network=host.
set -euo pipefail
: "${RPI_AWG_ISOLATED_TEST:?isolated test acknowledgement required}"
export LAN_SUBNET=172.17.0.0/16 VPN_ENDPOINT_IP=151.245.216.130 VPN_ENDPOINT_PORT=585
source /scripts/firewall.sh
ipset create bypass_domains hash:ip timeout 604800
iptables -N FOREIGN_SENTINEL
iptables -A FOREIGN_SENTINEL -s 192.0.2.1 -j RETURN
iptables -A INPUT -j FOREIGN_SENTINEL
iptables -t nat -N FOREIGN_NAT
iptables -t nat -A FOREIGN_NAT -s 192.0.2.0/24 -j RETURN
iptables -t nat -A POSTROUTING -j FOREIGN_NAT
iptables -t mangle -N FOREIGN_MARK
iptables -t mangle -A FOREIGN_MARK -j RETURN
iptables -t mangle -A OUTPUT -j FOREIGN_MARK
baseline=$(iptables-save | sed -E '/^#/d;s/\[[0-9]+:[0-9]+\]/[0:0]/g')
firewall_apply
firewall_apply
[[ $(iptables -S INPUT | command grep -c -- '-j RPI_AWG_IN') == 1 ]]
iptables -C INPUT -j FOREIGN_SENTINEL
iptables -C FOREIGN_SENTINEL -s 192.0.2.1 -j RETURN
iptables -t nat -C POSTROUTING -j FOREIGN_NAT
iptables -t mangle -C OUTPUT -j FOREIGN_MARK
[[ $(iptables -t mangle -S FORWARD | command grep -c -- '-j RPI_AWG_MSS') == 1 ]]
[[ $(iptables -t mangle -S RPI_AWG_MSS | command grep -c '^-A ') == 1 ]]
iptables -t mangle -C RPI_AWG_MSS -i eth0 -o awg0 -s "$LAN_SUBNET" \
    -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
iptables -C RPI_AWG_OUT -j DROP
iptables -C RPI_AWG_FWD -j DROP
iptables -t mangle -C RPI_AWG_PRE -i eth0 -s "$LAN_SUBNET" -d "$VPN_ENDPOINT_IP" \
    -p tcp --dport 22 -m conntrack --ctdir ORIGINAL -j MARK --set-mark 100
[[ $(iptables -t mangle -S RPI_AWG_PRE | command grep -c '^-A ') == 2 ]]
iptables -t mangle -C RPI_AWG_PRE -i eth0 -m set --match-set bypass_domains dst -j MARK --set-mark 100
iptables -C RPI_AWG_FWD -i eth0 -o eth0 -m mark --mark 100 -j RETURN
iptables -t nat -C RPI_AWG_NAT -o eth0 -m mark --mark 100 -j MASQUERADE
iptables -C RPI_AWG_OUT -o eth0 -p udp -d 151.245.216.130 --dport 585 -j RETURN
iptables -C RPI_AWG_OUT -o wlan0 -d 172.17.0.0/16 -j RETURN
iptables -C RPI_AWG_IN -i tailscale0 -j RETURN
iptables -C RPI_AWG_OUT -o tailscale0 -d 100.64.0.0/10 -m conntrack --ctstate ESTABLISHED --ctdir REPLY -j RETURN
if iptables -C RPI_AWG_OUT -o tailscale0 -j RETURN 2>/dev/null; then exit 1; fi
# An established outgoing LAN flow must not get a blanket direct exception.
! iptables -S RPI_AWG_FWD | command grep -- '--ctstate RELATED,ESTABLISHED -j RETURN' | command grep -- '-i eth0 -o eth0'
firewall_cleanup
firewall_cleanup
[[ $(iptables-save | sed -E '/^#/d;s/\[[0-9]+:[0-9]+\]/[0:0]/g') == "$baseline" ]]
echo 'firewall apply/repeat/cleanup preserve foreign filter,nat,mangle chains and policies'
