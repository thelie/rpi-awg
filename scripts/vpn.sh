#!/bin/bash
set -eu
case ${1:-status} in
    direct|auto|status|history) exec sudo /usr/local/sbin/rpi-awg-failover "${1:-status}" ;;
    *) echo "Usage: $0 [direct|auto|status|history]" >&2; exit 2 ;;
esac
