#!/bin/bash
# Keep the measurement independent of SSH. No boot persistence or automatic retries.
set -euo pipefail
test ! -e day.start
for n in unbound rdns sdns; do systemctl is-active --quiet "awg-lab-$n"; done
sudo -n systemd-run --unit=awg-lab-day --uid=thelie -p WorkingDirectory="$PWD" -p Nice=10 -p NoNewPrivileges=yes -p PrivateTmp=yes -p RuntimeMaxSec=25h -p Restart=no /usr/bin/python3 -Bu "$PWD/measure.py" day
