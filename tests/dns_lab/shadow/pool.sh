#!/bin/bash
# Keep shadow DNS caches and resource counters separate from DNS-001.
set -euo pipefail
umask 077
D=/opt/awg-dns-lab-1216
for n in unbound rdns sdns; do
    unit=awg-shadow-$n
    case $n in
      unbound) file=unbound.conf; args=(-d);;
      rdns) file=rdns.toml; args=();;
      sdns) file=sdns.conf; args=();;
    esac
    sed -E 's/awg-lab-/awg-shadow-/g;s/127\.0\.0\.1:535([26])/127.0.0.1:1535\1/g;s/port: 5351/port: 15351/' "$D/$file" > "shadow-$file"
    sudo -n install -m644 "shadow-$file" "$D/shadow-$file"
    sudo -n systemd-run --collect --unit="$unit" -p DynamicUser=yes -p User="$unit" -p RuntimeDirectory="$unit" -p WorkingDirectory="/run/$unit" -p ProtectHome=yes -p NoNewPrivileges=yes -p ProtectSystem=strict -p PrivateTmp=yes -p PrivateDevices=yes -p 'CapabilityBoundingSet=' -p CPUQuota=75% -p Nice=12 -p TasksMax=64 -p RuntimeMaxSec=25h -p Restart=no -p Environment=GOMAXPROCS=1 -p Environment=TOKIO_WORKER_THREADS=1 -p LimitCORE=0 -p StandardOutput=null -p StandardError=null "$D/$n" "${args[@]}" -c "$D/shadow-$file"
done
