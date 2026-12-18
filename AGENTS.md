# AGENTS.md — rpi-awg

## Start here

Read this file and [Tasks.md](Tasks.md). Use [README.md](README.md) for build and operation commands. Keep current status here, pending work in Tasks.md, and dated evidence and rollback procedures in docs/.

Respond to Maksim in Russian. Use English for code, comments, technical names, and new filenames. Do not create subagents unless explicitly requested.

## Scope and ownership

- This is the existing Docker VPN gateway at `/home/thelie/rpi-awg` on Raspberry Pi 5. The canonical source checkout is `/Users/thelie/#projects/rpi-awg`; remote is `thelie/rpi-awg`, branch `main`.
- Reuse this deployment. Do not install a second native gateway or replace Docker without an explicit request.
- Hostkey is shared with other services; preserve its existing routing, firewall, processes, and ports. Router model is GL-iNet GL-AXT1800, firmware 4.8.3 as last verified on 2026-11-16.
- This project owns VPN networking only. It does not authorize switching lead-intercept delivery workers or sending customer messages. The one-binary Rust/Fjall requirement belongs to lead-intercept, not this VPN deployment.
- Existing authorization covers the completed Hostkey, Pi, and router setup. A commit/push is not an instruction to redeploy or reboot. Coordinate disruptive reboot/live failure checks because the household depends on Pi.

## Secrets and access

- Keep real VPN profiles, private keys, passwords, `.env`, state, backups, and raw runtime evidence outside Git. Use ignored `config/`, `data/`, `state/`, and `.backups/` with private permissions (directories 700, sensitive files 600).
- Never print keys, tokens, complete private profiles, or browser session credentials in logs or replies. The plaintext Passwords.md exception from Maria's projects does not apply here.
- Use existing SSH aliases (`rpi5`, `smm-proxy`) and pinned host keys. Verify a changed SSH fingerprint with Maksim; do not disable host-key checking or retry rejected credentials repeatedly.
- For router UI work, use the agent-browser skill, an owned session, and fresh tab inventory/snapshots. Respect authentication/ACL failures; do not change access controls to work around them.
- Before staging, review `git status`, the exact diff, and new files. Verify ignored evidence remains ignored. Never use `git add -f` for deployment data.

## Network invariants

- Pi Ethernet: 192.168.8.145; Wi-Fi: 192.168.8.148; router: 192.168.8.1. Preserve SSH, Plex, Homebridge, Samba, Docker, Tailscale, mDNS, original default routes, and unrelated firewall rules.
- The gateway may modify only its `RPI_AWG_*` chains and routes tracked in `state/`. Never globally flush iptables, change host chain policies, or blindly restart the old image that did so.
- Pi owns VPN default metric 5, bypass mark/table 100 and rule priority 10000. Router client routing uses table 51821 and rule priority 910; Pi source exceptions use 900/901. Inspect fresh runtime/configuration before changing them.
- Both Pi DHCP reservations must retain the `rpi_direct` tag: Pi receives gateway .1; ordinary clients receive gateway .145 and DNS .1. Never make Pi its own gateway on lease renewal.
- Pi bypass DNS is UDP5354; UDP5353 is mDNS/Homebridge. Keep the active domain policy in `scripts/dnsmasq.conf`. Do not route Pi's direct DNS pins 8.8.8.8 and 1.1.1.1 back through Pi on the router.
- Router AdGuard uses Pi:16532 for [hybrid DNS](docs/dns-hybrid-2026-12-17.md) (DoT over VPN with recursive fallback, recursion only in direct mode) and sends existing exceptions to Pi:5354 directly (loopback diagnostics on 16531). Preserve filtering and unrelated DNS fields. Automatic bypass population requires router DNS; client DoH may bypass it.
- IPv6 was already disabled on Pi and router WAN6/RA; do not enable it or make unrelated global sysctl changes.
- A running gateway blocks unapproved direct traffic on tunnel failure, as tested in isolation. Stopping the whole container removes its kill switch; do not promise fail-closed after stop or automatic fallback when Pi is unavailable.

## Change and verification workflow

1. Read fresh owning configuration and runtime; save protected preimages and a scoped rollback before changing live networking. Preserve pending user changes.
2. Test network/firewall changes in an isolated copy, then review the diff. Run shell syntax checks and the existing meaningful regression checks. Do not rerun already-passed intrusive tests for documentation-only changes.
3. Never run `tests/firewall_isolation.sh` on the host or with `--network=host`. Its isolated Docker invocation is in README. `tests/dhcp_inform_check.py` is a Linux/root diagnostic on the configured Pi; it requests options without allocating/renewing/releasing a lease.
4. Use LuCI rollback-enabled apply for router UCI changes and verify actual routes, DHCP answers, DNS/filtering/bypass, LAN access, and tunnel health before confirming. Read back saved values; successful CLI exit alone is not proof.
5. Do not prune/remove existing containers, images, keys, or backups without explicit consent. Keep only one active client per real VPN peer.
6. Record evidence and limitations honestly. Distinguish a verified Pi reboot from a router reboot or a live household failure test. Use the dated reports for rollback details; do not infer live health from history.
7. Update project documentation after material work. Commit only the reviewed scope; use a normal push, never force-push without explicit authorization. Verify the remote commit afterward.

## Current status

On 19 December [TCP MSS clamping](docs/mss-2026-12-19.md) was applied live to forwarded LAN TCP SYN packets from eth0 to awg0. Preserve RPI_AWG_MSS and its mangle FORWARD hook. The running 18b container has the updated firewall script. Compose selects rpi-awg:20261219-mss (5e3b255d4dc2) on recreation.

On 18 December [LAN SSH to the VPN endpoint](docs/vpn-update-2026-12-18.md#ssh-из-домашней-сети) was enabled via RPI_AWG_PRE for TCP 22 only. The running container has the updated firewall script. Rollback target with SSH is rpi-awg:20261218a-lan-ssh (f9d5171c307a). Keep the LAN source, eth0, destination and original direction restrictions.

[18 December update](docs/vpn-update-2026-12-18.md) — Hostkey upgraded, Pi rolled back to the compatibility image. After the server IP change, auto mode restored VPN for Pi and LAN at 13:18:35 local time. Keep the client port automatic. Verify live status before any retry.

[Cache monitoring and warmup](docs/cache-2026-12-17.md) run under each resolver’s own DynamicUser. Keep the two config files in sync for cache settings. Do not retain raw names or client identifiers.

On 17 December [default recursive DNS](docs/vpn-dns-2026-12-17.md) moved to Pi. Keep rpi-awg-dns-select.path and its boot service synchronized with the failover flag. Preserve the two direct probe routes independently of DNS upstreams.

On 17 December [direct Unbound and TTL-aware ipset updates](docs/unbound-ipset-2026-12-17.md) replaced Pi dnsmasq. Keep the linked answer hook, rpi-awg-map and scripts/dnsmasq.conf domain policy together. Rebuild with the current entrypoint, Dockerfile and [Tailscale firewall fix](docs/tailscale-2026-12-16.md) before recreating awg-client.

[DNS-001 results](docs/dns-routes-2026-12-17.md) were verified on 17 December. Temporary resolvers have stopped.

On 16 December the Pi [host failover monitor](docs/failover-2026-12-16.md) gained parallel HTTPS checks, direct path verification, a 30/300 second recovery hold and local history. Keep the helper and timer in sync with the shell script. Last checked healthy in auto mode via Hostkey. The new policy passed isolated outage and recovery tests.

On 15 December 2026 Maksim authorized [automatic direct fallback](docs/failover-2026-12-15.md) for VPN failure. The host timer overrides normal blocking during fallback. During the outage, auto mode selected direct egress. The P0 release fixes route parsing, preserves fallback rules on watchdog retries and caps the interval at 300 seconds. P0 returned to VPN automatically on 16 December at 01:15:21 local time.

On 16 December 2026 the live amnezia-awg limit was raised to 512 MiB RAM and 640 MiB including swap without restarting after two OOM events at 256 MiB. Preserve these limits on replacement. [Verification and rollback](docs/security-2026-12-12.md#hostkey-16-december). [Candidate binaries](docs/security-2026-12-12.md#обслуживание-14-декабря-и-кандидаты-vpn) were tested on 18 December. Both upgrades are deployed.

On 12 December 2026 the Pi [rebooted successfully after security updates](docs/security-2026-12-12.md) into 6.18.65+rpt-rpi-2712. Docker 29.10.2 started the gateway and Homebridge automatically. VPN egress, LAN forwarding, DHCP, filtering, bypass and LAN access passed. Direct Hostkey SSH timed out. A separately authorized SSH jump through gaure succeeded during maintenance. Do not assume standing permission for that route. See the [gateway update and rollback](docs/security-2026-12-12.md#vpn-gateway) before rebuilding or replacing either container. The router UI required login.

The existing `/home/thelie/rpi-awg` Docker gateway on Pi 5 runs official AmneziaWG 3.1 against the private Hostkey server, endpoint `151.245.216.130:585/UDP`, peer `10.203.77.2`. Image: `rpi-awg:20261218b`, ID `488eaf34f24f72c99496153dfdeca36c9bfb27b8d4165ac109c9c9541f14ed68`. Restart policy `unless-stopped`; the historical restart test predates this image. No parallel native installation was made.

GL-AXT1800 now routes household LAN through Pi. Both Pi addresses are reserved with DHCP gateway .1 exceptions; ordinary clients receive gateway .145 and DNS .1. Existing leases using .1 are covered by router table 51821. AdGuard filtering, DoH through VPN, and the original domain bypass policy are configured and verified. Real LAN forwarding counters, DHCPACK for all three client classes, DNS/filtering, and LAN services passed. [Router result and rollback](docs/router-gateway-2026-11-16.md).

Scoped `RPI_AWG_*` chains and owned route state preserve 16 previously observed foreign chains/policies and original Ethernet/Wi-Fi defaults. Isolated firewall, tunnel-failure, and full restart checks passed. Stopping the whole container removes its kill switch; fail-closed after stop is not guaranteed. [Pi/Hostkey result and checks](docs/hostkey-2026-11-16.md).

Backups on Pi:

- `/home/thelie/rpi-awg/.backups/pre-hostkey-20261115T215435Z/`: pre-update files, private profile, runtime baseline, `rollback-network.sh`.
- `/home/thelie/rpi-awg/.backups/router-gateway-20261116/`: router preimage, final snapshot, scoped rollback operations, DHCP proof.

Raw evidence and keys stay in ignored protected locations. Six stopped test containers were removed only after explicit user approval; images and backups remain.

Router reboot and live household failure recovery remain untested. Automatic fallback when Pi is unavailable is not configured. Mac's personal VPN was left unchanged; its bound-en0 curl was not used to prove each client's final public IP. Lead-intercept delivery ownership was not switched by this network work.

## References

- [Pi/Hostkey deployment and isolated tests](docs/hostkey-2026-11-16.md)
- [Router settings, checks, and scoped rollback](docs/router-gateway-2026-11-16.md)
- [Original home network backup inventory](../smm-bot/deploy/home-network-backup-2026-11-16.md) (sibling repository, local link)
