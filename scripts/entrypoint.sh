#!/bin/bash
set -e

CONF_SRC="/etc/amneziawg/awg0.conf"
CONF_RUNTIME="/tmp/awg0.conf"
WATCHDOG_INTERVAL=30
HANDSHAKE_MAX_AGE=180
MAX_FAILURES=3
PING_TARGET="${PING_TARGET:-10.203.77.1}"

echo "=== AmneziaWG Gateway ==="

# --- Verify IP forwarding is enabled (must be set on host) ---
if [ "$(cat /proc/sys/net/ipv4/ip_forward)" != "1" ]; then
    echo "ERROR: IP forwarding is not enabled on the host." >&2
    echo "Run on the RPi: sudo sysctl -w net.ipv4.ip_forward=1" >&2
    echo "To persist: echo 'net.ipv4.ip_forward=1' | sudo tee /etc/sysctl.d/99-awg.conf" >&2
    exit 1
fi

# Refuse to touch an interface owned by another process.
if ip link show awg0 >/dev/null 2>&1; then echo "awg0 already exists; stop its owner first" >&2; exit 1; fi

# Preserve existing host firewall, routes and services.
source /scripts/firewall.sh
source /scripts/routing.sh
sleep_pid=""; dnsmasq_pid=""
cleanup() {
    local status=$?
    trap - EXIT SIGTERM SIGINT
    set +e
    [[ -z "$sleep_pid" ]] || kill "$sleep_pid" 2>/dev/null
    [[ -z "$dnsmasq_pid" ]] || kill "$dnsmasq_pid" 2>/dev/null
    awg-quick down "$CONF_RUNTIME" 2>/dev/null || true
    routing_restore
    firewall_cleanup
    exit "$status"
}
trap cleanup EXIT
trap 'exit 0' SIGTERM SIGINT
[[ "$LAN_SUBNET" =~ ^[0-9.]+/[0-9]+$ && "$GATEWAY_IP" =~ ^[0-9.]+$ && "$VPN_ENDPOINT_IP" =~ ^[0-9.]+$ && "$VPN_ENDPOINT_PORT" =~ ^[0-9]+$ ]] || exit 1
[[ "$(awk '/^Endpoint *=/{print $3}' "$CONF_SRC")" == "$VPN_ENDPOINT_IP:$VPN_ENDPOINT_PORT" ]] || { echo 'Endpoint does not match environment' >&2; exit 1; }

# --- Prepare runtime config ---
if [ ! -f "$CONF_SRC" ]; then
    echo "ERROR: Config not found at $CONF_SRC" >&2
    echo "Mount your AmneziaWG config to /etc/amneziawg/awg0.conf" >&2
    exit 1
fi

umask 077
sed -e '/^DNS\s*=/d' -e 's/, *::\/0//' -e 's/::\/0, *//' -e 's/::\/0//' "$CONF_SRC" > "$CONF_RUNTIME"
# Table = off prevents awg-quick from managing routes/rules/sysctls (we handle routing ourselves)
sed -i '/^\[Interface\]/a Table = off' "$CONF_RUNTIME"
chmod 600 "$CONF_RUNTIME"

echo "Config prepared (DNS stripped, IPv6 removed, Table=off)"

# Pin only the endpoint and configured bypass DNS upstreams.
routing_prepare

# --- IPSET for bypass (create once; survive watchdog restarts) ---
if ! ipset list -n 2>/dev/null | command grep -qx bypass_domains; then
    ipset create bypass_domains hash:ip timeout 604800
    echo "ipset 'bypass_domains' created (7d entry TTL)"
else
    existing=$(ipset list bypass_domains | awk '/^Number of entries/ {print $NF}')
    echo "ipset 'bypass_domains' already exists ($existing entries preserved)"
fi

# --- Bring up tunnel ---
echo "Starting AmneziaWG tunnel..."
awg-quick up "$CONF_RUNTIME"

# Verify interface is up
if ! ip link show awg0 up > /dev/null 2>&1; then
    echo "ERROR: awg0 interface failed to come up" >&2
    exit 1
fi

# --- Set up routing (since Table=off, awg-quick won't do this) ---
# Replace default route with VPN tunnel, keep VPN endpoint routed via LAN
routing_tunnel
echo "Default route set through awg0"

echo "Tunnel is UP"

# --- Apply iptables rules ---
source /scripts/postup.sh

# --- Start dnsmasq for domain-based bypass ---
echo "Starting dnsmasq for domain bypass..."
dnsmasq --keep-in-foreground -C /scripts/dnsmasq.conf &
dnsmasq_pid=$!
echo "dnsmasq listening on port 5354"

echo "Gateway ready. Starting watchdog..."

# --- Watchdog loop ---
set +e
fail_count=0
restart_count=0
backoff_interval=$WATCHDOG_INTERVAL

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] WATCHDOG: $1"
}

while true; do
    sleep "$backoff_interval" &
    sleep_pid=$!
    wait $sleep_pid
    sleep_pid=

    # Check interface exists and is UP
    if ! ip link show awg0 up > /dev/null 2>&1; then
        log "awg0 interface is DOWN"
        fail_count=$((fail_count + 1))
    else
        # Check last handshake age
        last_handshake=$(awg show awg0 latest-handshakes 2>/dev/null | awk '{print $2}')
        now=$(date +%s)

        if [ -n "$last_handshake" ] && [ "$last_handshake" -gt 0 ] 2>/dev/null; then
            age=$((now - last_handshake))
            if [ "$age" -gt "$HANDSHAKE_MAX_AGE" ]; then
                log "Handshake stale (${age}s old), testing connectivity..."
                if ! ping -c1 -W5 -I awg0 "$PING_TARGET" > /dev/null 2>&1; then
                    log "Ping failed, tunnel unhealthy"
                    fail_count=$((fail_count + 1))
                else
                    fail_count=0
                    restart_count=0
                    backoff_interval=$WATCHDOG_INTERVAL
                fi
            else
                fail_count=0
                restart_count=0
                backoff_interval=$WATCHDOG_INTERVAL
            fi
        else
            # No handshake yet, try ping
            if ! ping -c1 -W5 -I awg0 "$PING_TARGET" > /dev/null 2>&1; then
                log "No handshake and ping failed"
                fail_count=$((fail_count + 1))
            else
                fail_count=0
                restart_count=0
                backoff_interval=$WATCHDOG_INTERVAL
            fi
        fi
    fi

    # Restart tunnel if unhealthy
    if [ "$fail_count" -gt 0 ]; then
        log "Failure count: $fail_count/$MAX_FAILURES"
        if [ "$fail_count" -ge "$MAX_FAILURES" ]; then
            restart_count=$((restart_count + 1))
            # Exponential backoff: 30s, 60s, 120s, 240s, max 300s (5min)
            if (( restart_count == 1 )); then
                backoff_interval=$WATCHDOG_INTERVAL
            elif (( backoff_interval >= 150 )); then
                backoff_interval=300
            else
                backoff_interval=$((backoff_interval * 2))
            fi

            log "Restart attempt #$restart_count, restarting tunnel..."
            awg-quick down "$CONF_RUNTIME" 2>/dev/null || true
            sleep 2
            awg-quick up "$CONF_RUNTIME" 2>/dev/null || true

            if ip link show awg0 up > /dev/null 2>&1; then
                # Interface-name filters survive recreation. Reapplying them
                # would erase the host failover rules and flush live chains.
                if routing_tunnel; then
                    log "Tunnel restarted, next check in ${backoff_interval}s"
                else
                    log "Tunnel route restore failed"
                fi
            else
                log "Tunnel restart failed, retrying in ${backoff_interval}s"
            fi
            fail_count=0
        fi
    fi
done
