#!/bin/bash
set -e
source /scripts/firewall.sh
firewall_apply
echo "Scoped firewall and kill switch applied; host rules preserved."
