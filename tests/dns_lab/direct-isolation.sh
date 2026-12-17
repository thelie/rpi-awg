#!/bin/sh
# Run only with --network none, NET_ADMIN and an empty /tmp.
set -eu
test "$(ip -o link | wc -l)" -eq 1
ip link set lo up
ipset create bypass_domains hash:ip timeout 120
dnsmasq --test -C /candidate.conf
for pair in 16531:192.0.2.11; do
    dnsmasq -k -C /dev/null --no-resolv --no-hosts --port="${pair%:*}" --address="/#/${pair#*:}" --pid-file="/tmp/$pair.pid" &
done
sed -e 's/^port=5354/port=53/' /candidate.conf >/tmp/dns.conf
dnsmasq -k -C /tmp/dns.conf &
sleep 1
probe() {
    nslookup -type=A "$1" 127.0.0.1 | grep -F "$2"
}
probe sample.xn--p1ai 192.0.2.11
if ipset test bypass_domains 192.0.2.11 2>/dev/null; then exit 1; fi
probe www.rbc.ru 192.0.2.11
ipset test bypass_domains 192.0.2.11
probe example.org 192.0.2.11
ipset del bypass_domains 192.0.2.11
probe example.net 192.0.2.11
if ipset test bypass_domains 192.0.2.11 2>/dev/null; then exit 1; fi
probe vk.com 192.0.2.11
ipset test bypass_domains 192.0.2.11
echo "Zone upstreams and original bypass scope verified"
