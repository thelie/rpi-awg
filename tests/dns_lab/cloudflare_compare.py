"""Fresh loopback-only Unbound instances. Never use the production control socket."""
import concurrent.futures as cf
import contextlib
import json
import math
import os
from pathlib import Path
import random
import secrets
import socket
import statistics
import struct
import subprocess
import time

BASE=Path('/opt/rpi-awg-vpn-dns')
PIN=Path('/opt/rpi-awg-direct-dns/pin.so')
PUBLIC="""www.iana.org www.debian.org www.kernel.org www.gnu.org api.telegram.org
web.telegram.org github.com www.google.com www.wikipedia.org www.mozilla.org
www.apple.com www.microsoft.com www.youtube.com www.netflix.com www.cloudflare.com
www.docker.com www.rust-lang.org www.raspberrypi.com www.python.org www.icann.org""".split()
RU='www.rbc.ru www.ozon.ru www.gosuslugi.ru росреестр.рф кц.рф президент.рф'.split()
PATHS={'eth0':'192.168.8.145','awg0':'10.203.77.2'}
MODES={'eth-rec':('eth0',16601),'eth-cf':('eth0',16602),
       'vpn-rec':('awg0',16603),'vpn-cf':('awg0',16604),'vpn-tls':('awg0',16605)}

def skip(b,i):
    while b[i]:
        if b[i]&192==192: return i+2
        if b[i]>63: raise ValueError()
        i+=b[i]+1
    return i+1

def probe(name,ip,port,dev=None,typ=1):
    nonce=secrets.randbits(16)
    labels=b'' if name=='.' else b''.join(bytes([len(t)])+t for t in name.encode('idna').split(b'.') if t)
    q=struct.pack('!HHHHHH',nonce,0 if dev and ip!='1.1.1.1' else 256,1,0,0,0)
    q+=labels+struct.pack('!BHH',0,typ,1)
    with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as sock:
        sock.settimeout(3 if dev else 6)
        if dev: sock.setsockopt(socket.SOL_SOCKET,socket.SO_BINDTODEVICE,dev.encode())
        sock.connect((ip,port))
        if dev: assert sock.getsockname()[0]==PATHS[dev]
        start=time.perf_counter_ns()
        try:
            sock.send(q)
            b=sock.recv(65535)
            ms=round((time.perf_counter_ns()-start)/1e6,3)
            ident,flags,qd,an,_,_=struct.unpack_from('!6H',b)
            if ident!=nonce or qd!=1 or flags&0x820f!=0x8000: return 'rcode-'+str(flags&15)
            i=skip(b,12)+4
            for _ in range(an):
                i=skip(b,i)
                rt,cl,ttl,n=struct.unpack_from('!HHIH',b,i)
                i+=10+n
                if i<=len(b) and rt==typ and cl==1 and (typ!=1 or n==4):return ms
            return 'no-answer'
        except (OSError,ValueError,IndexError,struct.error) as error:
            return type(error).__name__

def stats(values):
    t=sorted(v for v in values if isinstance(v,float))
    return (len(t),len(values),*[round(v,3) for v in (statistics.mean(t),statistics.median(t),
            t[math.ceil(.95*len(t))-1])]) if t else (0,len(values))

def start(stack,k,dev,port,r):
    cfg=(BASE/'unbound.conf.in').read_text().split('remote-control:')[0]
    cfg=cfg.replace('    interface: 192.168.8.145\n','').replace('@SOURCE@',PATHS[dev])
    cfg=cfg.replace('/run/rpi-awg-vpn-dns',str(Path.cwd())).replace('16532',str(port))
    if not k.endswith('rec'):
        cfg+='    tls-cert-bundle: /etc/ssl/certs/ca-certificates.crt\nforward-zone:\n    name: "."\n    forward-first: no\n'
        cfg+=('    forward-tls-upstream: yes\n    forward-addr: 1.1.1.1@853#cloudflare-dns.com\n'
              if k.endswith('tls') else '    forward-addr: 1.1.1.1@53\n')
    path=Path(k+'.conf').resolve()
    path.write_text(cfg)
    log=stack.enter_context(open(k+str(r)+'.log','w'))
    env=dict(os.environ,LAB_DEV=dev,LAB_SRC=PATHS[dev],LD_PRELOAD=str(PIN))
    proc=subprocess.Popen([BASE/'unbound','-d','-c',path],stdout=log,stderr=log,env=env)
    stack.callback(proc.wait,5)
    stack.callback(proc.terminate)
    return proc

def pair(k,n):
    port=MODES[k][1]
    first=probe(n,'127.0.0.1',port)
    repeat=probe(n,'127.0.0.1',port) if isinstance(first,float) else None
    return first,repeat

def main():
    os.umask(0o077)
    roots=[x.split()[3] for x in Path('/usr/share/dns/root.hints').read_text().splitlines()
           if len(x.split())>3 and x.split()[2]=='A' and 'ROOT-SERVERS.NET.' in x.upper()]
    assert len(roots)==13
    rows=[]
    with cf.ThreadPoolExecutor(12) as pool, open('results.jsonl','x') as out:
        for dev in PATHS:
            for label,addresses in [('root',roots),('cf',['1.1.1.1']*13)]:
                times=list(pool.map(lambda ip:probe('.',ip,53,dev,2),addresses))
                print(dev,label,'NS',stats(times),flush=True)
                print(json.dumps([dev,label,times]),file=out)
        for r in range(3):
            with contextlib.ExitStack() as stack:
                procs=[start(stack,k,dev,p,r) for k,(dev,p) in MODES.items()]
                time.sleep(.6)
                assert all(p.poll() is None for p in procs)
                names=PUBLIC+RU
                random.Random(r).shuffle(names)
                for i in range(0,len(names),2):
                    jobs={n:{k:pool.submit(pair,k,n) for k in MODES} for n in names[i:i+2]}
                    for n,tasks in jobs.items():
                        row=dict(name=n,run=r,**{k:j.result() for k,j in tasks.items()})
                        rows.append(row)
                        print(json.dumps(row),file=out,flush=True)
                assert all(p.poll() is None for p in procs)
                for k,(dev,_) in MODES.items():
                    assert 'verified device '+dev in Path(k+str(r)+'.log').read_text()
                print('pass',r+1,flush=True)
    for group,names in [('public',PUBLIC),('ru',RU)]:
        for k in MODES:
            subset=[row for row in rows if row['name'] in names]
            print(group,k,stats([row[k][0] for row in subset]),
                  stats([row[k][1] for row in subset if row[k][1] is not None]),
                  [row['name'] for row in subset if not isinstance(row[k][0],float)][:10])
if __name__=='__main__':main()
