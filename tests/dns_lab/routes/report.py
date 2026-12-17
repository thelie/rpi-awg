"""Summarize paired public A queries without exposing answer addresses."""
import collections
import json
import math
import sys
from compare import names, ports

rows = [json.loads(line) for line in sys.stdin]
pairs = {(r['name'],r['round']) for r in rows}
assert len(rows) == len(pairs)
assert pairs == {(n,i) for n in names for i in (1,2,3)}

def status(d):
    if d['code'] != 'NOERROR':
        return d['code']
    return 'A' if d['ips'] else 'NODATA'

for suffix in ('.ru','.рф',''):
    group = [r for r in rows if r['name'].endswith(suffix)]
    print(suffix or 'all',len(group))
    for k in ports:
        times = sorted(r[k]['ms'] for r in group if status(r[k])=='A')
        print(k,dict(collections.Counter(status(r[k]) for r in group)),
              'p50 p95', [times[math.ceil(p*len(times))-1] for p in (.5,.95)] if times else [])
    both = [r for r in group if all(status(r[k])=='A' for k in ports)]
    print('both A, direct faster, different sets',len(both),
          sum(r['direct']['ms']<r['vpn']['ms'] for r in both),
          sum(r['direct']['ips']!=r['vpn']['ips'] for r in both))
for n in names:
    print(n,*[','.join(str(r[k]['ms']) if status(r[k])=='A' else status(r[k])
                       for r in rows if r['name']==n) for k in ports])
