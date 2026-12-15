#!/bin/bash
set -euo pipefail
root=${1:-.}
source "$root/scripts/failover.sh"
bad=0
ip() { printf '%s\n' "$sample"; }
for sample in 'default dev awg0 scope link metric 5 ' 'default dev awg0 metric 5' 'default dev awg0 proto static metric 5 mtu 1280'; do
    if ! tunnel_route; then echo "Probe skipped: $sample"; bad=1; fi
done
for sample in 'default dev awg0 metric 50 ' 'default dev awg01 metric 5' 'default dev awg0 metric 5 linkdown' 'default via 192.168.8.1 dev eth0 metric 5'; do
    if tunnel_route; then echo "Invalid route accepted: $sample"; bad=1; fi
done
entry=$root/scripts/entrypoint.sh
# Exercise the exact restart block with simulated commands. Never execute network tools.
block=$(sed -n '/^            restart_count=\$((restart_count + 1))/,/^            fail_count=0/p' "$entry")
[[ "$block" == *'routing_tunnel'* ]] || exit 1
if [[ "$block" == *postup* || "$block" == *firewall_apply* ]]; then
    echo 'Watchdog reloads firewall'; bad=1
fi
delays=$(sed -n '/^            restart_count=\$((restart_count + 1))/,/^            log "Restart attempt/{ /log "Restart attempt/d;p; }' "$entry")
restart_count=0 WATCHDOG_INTERVAL=30 backoff_interval=30 expected=30
for ((i=1;i<=100;i++)); do
    eval "$delays"
    if (( backoff_interval != expected )); then echo "Attempt $i: $backoff_interval instead of $expected"; bad=1; break; fi
    expected=$((expected >= 150 ? 300 : expected * 2))
done
exit "$bad"
