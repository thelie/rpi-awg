#!/bin/bash
# Restrict only the three disposable units. No changes to host firewall or VPN.
set -euo pipefail
units=(awg-lab-unbound.service awg-lab-rdns.service awg-lab-sdns.service)
restore() {
    for unit in "${units[@]}"; do
        sudo -n systemctl set-property --runtime "$unit" IPAddressDeny= IPAddressAllow=
    done
}
test_query() {
    for port in 5351 5352 5356; do
        (dig +tries=1 +time=6 @127.0.0.1 -p "$port" "$1" +noall +comments +stats | grep -E 'status:|Query time|timed out|no servers' | sed "s/^/$port $1 /") &
    done
    wait
}
test_query cloudflare.com
trap restore EXIT
for unit in "${units[@]}"; do
    sudo -n systemctl set-property --runtime "$unit" IPAddressAllow=localhost IPAddressDeny=any
done
test_query cloudflare.com
test_query www.perl.org
restore
trap - EXIT
for unit in "${units[@]}"; do systemctl show "$unit" -p IPAddressDeny -p IPAddressAllow; done
test_query www.ruby-lang.org
