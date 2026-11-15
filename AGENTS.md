# AGENTS.md — rpi-awg

## Start here

Read this file, [CLAUDE.md](CLAUDE.md), and [Tasks.md](Tasks.md). Use [README.md](README.md) for build and operation commands. Dated evidence and rollback procedures belong in `docs/`; current status belongs in `CLAUDE.md` and `Tasks.md`. Keep these instructions compact.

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
- Router AdGuard uses DoH 8.8.4.4/1.0.0.1 via Pi and sends the existing bypass domains to Pi:5354. Preserve filtering and unrelated DNS fields. Automatic bypass population requires router DNS; client DoH may bypass it.
- IPv6 was already disabled on Pi and router WAN6/RA; do not enable it or make unrelated global sysctl changes.
- A running gateway blocks unapproved direct traffic on tunnel failure, as tested in isolation. Stopping the whole container removes its kill switch; do not promise fail-closed after stop or automatic fallback when Pi is unavailable.

## Change and verification workflow

1. Read fresh owning configuration and runtime; save protected preimages and a scoped rollback before changing live networking. Preserve pending user changes.
2. Test network/firewall changes in an isolated copy, then review the diff. Run shell syntax checks and the existing meaningful regression checks. Do not rerun already-passed intrusive tests for documentation-only changes.
3. Never run `tests/firewall_isolation.sh` on the host or with `--network=host`. Its isolated Docker invocation is in README. `tests/dhcp_inform_check.py` is a Linux/root diagnostic on the configured Pi; it requests options without allocating/renewing/releasing a lease.
4. Use LuCI rollback-enabled apply for router UCI changes and verify actual routes, DHCP answers, DNS/filtering/bypass, LAN access, and tunnel health before confirming. Read back saved values; successful CLI exit alone is not proof.
5. Do not prune/remove existing containers, images, keys, or backups without explicit consent. Keep only one active client per real VPN peer.
6. Record evidence and limitations honestly. Full Pi/router reboot and live household failure recovery remain unverified unless a later report proves otherwise. Use the dated reports for rollback details; do not infer live health from history.
7. Update project documentation after material work. Commit only the reviewed scope; use a normal push, never force-push without explicit authorization. Verify the remote commit afterward.

## References

- [Pi/Hostkey deployment and isolated tests](docs/hostkey-2026-11-16.md)
- [Router settings, checks, and scoped rollback](docs/router-gateway-2026-11-16.md)
- [Original home network backup inventory](../smm-bot/deploy/home-network-backup-2026-11-16.md) (sibling repository, local link)
