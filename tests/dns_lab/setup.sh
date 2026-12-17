#!/bin/bash
# Run from the private Pi lab directory with verified release archives extracted.
set -euo pipefail
umask 077
D=/opt/awg-dns-lab-1216
mkdir -p stage
install -m755 rdns-*/rdns stage/rdns
install -m755 sdns-*/sdns stage/sdns
install -m755 unbound-1.26.3/unbound stage/unbound
cat >stage/unbound.conf <<'CONF'
server:
    chroot: ""
    username: ""
    directory: "/run/awg-lab-unbound"
    pidfile: ""
    use-syslog: no
    interface: 127.0.0.1
    port: 5351
    do-ip6: no
    trust-anchor-file: "/usr/share/dns/root.key"
    root-hints: "/usr/share/dns/root.hints"
    qname-minimisation: yes
    serve-expired: no
    msg-cache-size: 8m
    rrset-cache-size: 16m
CONF
sed -E 's|^udp = .*|udp = ["127.0.0.1:5352"]|;s|^tcp = .*|tcp = ["127.0.0.1:5352"]|;s/^user = .*/user = "awg-lab-rdns"/;s/^group = .*/group = "awg-lab-rdns"/;s|/var/run/rdns/|/run/awg-lab-rdns/|g;s/^max_entries = .*/max_entries = 32768/;s/^max_bytes = .*/max_bytes = 67108864/;s/^serve_stale = true/serve_stale = false/;s/^min_ttl = .*/min_ttl = 0/;s/^# dnssec = false/dnssec = true/;s/^level = .*/level = "warn"/' rdns-*/rdns.toml.example >stage/rdns.toml
sed -E 's/^bind = .*/bind = "127.0.0.1:5356"/;s/^api = .*/api = ""/;s/^cachesize = .*/cachesize = 32768/;s/^loglevel = .*/loglevel = "warn"/;s|^directory = .*|directory = "/run/awg-lab-sdns"|;s|"0.0.0.0/0",.*|"127.0.0.0/8",|;s|"::0/0".*|"::1/128"|' sdns.example >stage/sdns.conf
grep -qx 'dnssec = true' stage/rdns.toml
grep -qx 'dnssec = "on"' stage/sdns.conf
stage/rdns --check-config -c stage/rdns.toml
sudo -n install -d -m755 "$D"
sudo -n install -m755 stage/{sdns,rdns,unbound} "$D/"
sudo -n install -m644 stage/{unbound.conf,rdns.toml,sdns.conf} "$D/"
