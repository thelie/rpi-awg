#!/bin/bash
set -euo pipefail
for p in 5351 5352 5356; do
    for name in cloudflare.com dnssec-failed.org; do
        for transport in +tcp +notcp; do
            echo "$p $name $transport"
            dig @127.0.0.1 -p "$p" "$name" "$transport" +dnssec +tries=1 +time=6 +noall +comments | grep -E 'status:|flags: qr|WARNING|EDE:'
        done
    done
done
