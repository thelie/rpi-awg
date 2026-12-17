#!/bin/bash
set -euo pipefail
D=/opt/rpi-awg-vpn-dns
case "$DNS_MODE" in
    vpn) export LAB_DEV=awg0 LAB_SRC=10.203.77.2 ;;
    direct) export LAB_DEV=eth0 LAB_SRC=192.168.8.145 ;;
    *) exit 2 ;;
esac
test -r "$D/pin.so"
sed "s/@SOURCE@/$LAB_SRC/" "$D/unbound.conf.in" > unbound.conf
if [[ $DNS_MODE == vpn ]]; then
    cat "$D/forward.conf" >> unbound.conf
fi
exec env LD_PRELOAD="$D/pin.so" "$D/unbound" -d -c "$PWD/unbound.conf"
