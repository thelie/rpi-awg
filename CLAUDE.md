# Current state — rpi-awg

Read [AGENTS.md](AGENTS.md) first. Current verified baseline: **16 November 2026**.

The existing `/home/thelie/rpi-awg` Docker gateway on Pi 5 runs official AmneziaWG 3.1 against the private Hostkey server, endpoint `212.69.85.74:585/UDP`, peer `10.203.77.2`. Image: `rpi-awg:hostkey-3.1-20261116`, ID `f362e1b6d65f4019793f083698b922d31925d79387a58329d1f5b93caa8ef904`. Last observed healthy, restart policy `unless-stopped`; full container restart was verified. No parallel native installation was made.

GL-AXT1800 now routes household LAN through Pi. Both Pi addresses are reserved with DHCP gateway .1 exceptions; ordinary clients receive gateway .145 and DNS .1. Existing leases using .1 are covered by router table 51821. AdGuard filtering, DoH through VPN, and the original domain bypass policy are configured and verified. Real LAN forwarding counters, DHCPACK for all three client classes, DNS/filtering, and LAN services passed. [Router result and rollback](docs/router-gateway-2026-11-16.md).

Scoped `RPI_AWG_*` chains and owned route state preserve 16 previously observed foreign chains/policies and original Ethernet/Wi-Fi defaults. Isolated firewall, tunnel-failure, and full restart checks passed. Stopping the whole container removes its kill switch; fail-closed after stop is not guaranteed. [Pi/Hostkey result and checks](docs/hostkey-2026-11-16.md).

Backups on Pi:

- `/home/thelie/rpi-awg/.backups/pre-hostkey-20261115T215435Z/`: pre-update files, private profile, runtime baseline, `rollback-network.sh`.
- `/home/thelie/rpi-awg/.backups/router-gateway-20261116/`: router preimage, final snapshot, scoped rollback operations, DHCP proof.

Raw evidence and keys stay in ignored protected locations. Six stopped test containers were removed only after explicit user approval; images and backups remain.

Full Pi/router reboot, live household failure recovery, and automatic fallback when Pi is unavailable have not been verified/configured. Mac's personal VPN was left unchanged; its bound-en0 curl was not used to prove each client's final public IP. Lead-intercept delivery ownership was not switched by this network work.

Next work is in [Tasks.md](Tasks.md). A commit/push does not redeploy the gateway.
