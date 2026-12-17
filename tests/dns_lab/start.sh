#!/bin/bash
set -euo pipefail
D=/opt/awg-dns-lab-1216
for name in "${@:-}"; do
    case "$name" in
      unbound) args=(-d -c "$D/unbound.conf");;
      rdns) args=(-c "$D/rdns.toml");;
      sdns) args=(-c "$D/sdns.conf");;
      *) exit 2;;
    esac
    unit=awg-lab-$name
    sudo -n systemd-run --collect --unit="$unit" -p DynamicUser=yes -p User="$unit" -p RuntimeDirectory="$unit" -p WorkingDirectory="/run/$unit" -p ProtectHome=yes -p NoNewPrivileges=yes -p ProtectSystem=strict -p PrivateTmp=yes -p PrivateDevices=yes -p 'CapabilityBoundingSet=' -p MemoryMax=256M -p CPUQuota=100% -p Nice=10 -p TasksMax=64 -p RuntimeMaxSec=26h -p Restart=no -p Environment=GOMAXPROCS=1 -p Environment=TOKIO_WORKER_THREADS=1 "$D/$name" "${args[@]}"
done
