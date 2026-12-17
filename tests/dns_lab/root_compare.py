"""Compare regular and hyperlocal Unbound on public, paired A lookups."""
import concurrent.futures
import json
import os
from pathlib import Path
import random
import statistics
import subprocess
import time
from compare import query, ports

ports.clear()
ports.update(regular=16535, local=16536)
names='www.iana.org www.debian.org www.kernel.org www.gnu.org api.telegram.org web.telegram.org github.com www.google.com www.wikipedia.org www.mozilla.org www.apple.com www.microsoft.com www.youtube.com www.netflix.com www.cloudflare.com www.docker.com www.rust-lang.org www.raspberrypi.com www.python.org www.icann.org'.split()
binpath='/opt/rpi-awg-direct-dns'
rows=[]
for i in range(3):
    children=[]
    try:
        for k,port in ports.items():
            cfg=Path('base.conf').read_text().replace('16531',str(port)).replace('192.168.8.145','10.203.77.2')
            if k=='local':
                cfg+='''auth-zone:
    name: "."
    for-downstream: no
    for-upstream: yes
    fallback-enabled: no
    zonemd-check: yes
    zonemd-reject-absence: yes
    zonefile: "root.zone"
'''
            Path(k+'.conf').write_text(cfg)
            with open(k+str(i)+'.log','w') as log:
                children.append(subprocess.Popen(['/opt/rpi-awg-vpn-dns/unbound','-d','-c',str(Path(k+'.conf').resolve())],
                    env=dict(os.environ,LAB_DEV='awg0',LAB_SRC='10.203.77.2',LD_PRELOAD=binpath+'/pin.so'),
                    stdout=log,stderr=log))
        time.sleep(1)
        assert all(p.poll() is None for p in children)
        random.Random(i).shuffle(names)
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            zones=set()
            for n in names:
                zone=n.split('.')[-1]
                jobs={k:pool.submit(query,n,k) for k in ports}
                row={k:j.result() for k,j in jobs.items()}
                rows.append(dict(row,name=n,first=zone not in zones))
                zones.add(zone)
        for k in ports:
            log=Path(k+str(i)+'.log').read_text()
            assert 'verified device awg0' in log
            assert 'error:' not in log
        print('pass',i+1,flush=True)
    finally:
        for p in children:
            p.terminate()
            p.wait(timeout=4)
Path('results.json').write_text(json.dumps(rows))
for label,group in [('all',rows),('first',[r for r in rows if r['first']]),('known',[r for r in rows if not r['first']])]:
    pairs=[r for r in group if all(r[k]['ips'] for k in ports)]
    print(label,len(pairs),len(group),'paired, local faster',sum(r['local']['ms']<r['regular']['ms'] for r in pairs))
    for k in ports:
        times=[r[k]['ms'] for r in pairs]
        print(k,'ok',sum(bool(r[k]['ips']) for r in group),'mean',round(statistics.mean(times),1),'median',statistics.median(times))
