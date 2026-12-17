#!/bin/bash
# Called by systemd on boot and whenever the gateway fallback flag changes.
set -euo pipefail
select_dns() {
    local state=$1 target=$2 mode=vpn
    if [[ -f $state/direct ]]; then mode=direct; fi
    if [[ -f $target ]] && grep -qx "DNS_MODE=$mode" "$target"; then return 0; fi
    umask 077
    printf 'DNS_MODE=%s\n' "$mode" > "$target.new"
    mv -f "$target.new" "$target"
    if ! restart_dns; then
        rm -f "$target"
        return 1
    fi
}
restart_dns() { systemctl restart rpi-awg-vpn-dns.service; }
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    select_dns /run/rpi-awg-failover /run/rpi-awg-dns-mode
fi
