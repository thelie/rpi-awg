"""Receive authenticated, short-lived, sanitized DNS samples. No query log."""
import asyncio
from collections import Counter
import ipaddress
import json
import math
import os
from pathlib import Path
import re
import secrets
import socket
import struct
import time
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

PORTS = {'unbound':15351, 'rdns':15352, 'sdns':15356}
LOCAL = {'lan','home','arpa','localhost','local','internal','corp','invalid','onion','test','example','localdomain','intranet'}
PATTERN = re.compile(r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?')
def allowed(host):
    parts = host.split('.')
    return (len(host) <= 253 and len(parts)>1 and parts[-1] not in LOCAL
            and not parts[-1].isdigit() and all(PATTERN.fullmatch(p) for p in parts))

def skip(data, n):
    while data[n]:
        if data[n]&192 == 192:
            return n+2
        if data[n]>63:
            raise ValueError()
        n += 1+data[n]
    return n+1

def parse(data, nonce, kind):
    ident,flags,qd,an,_,_=struct.unpack_from('!HHHHHH', data)
    if ident!=nonce or not flags&32768 or flags&512 or flags&15 or qd!=1:
        raise ValueError()
    pos = skip(data,12)+4
    ips=set()
    for _ in range(an):
        pos=skip(data,pos)
        typ,cl,ttl,n=struct.unpack_from('!HHIH',data,pos)
        pos+=10
        if pos+n>len(data): raise ValueError()
        if typ==kind and cl==1 and n==(4 if kind==1 else 16):
            ips.add(str(ipaddress.ip_address(data[pos:pos+n])))
        pos+=n
    if not ips: raise ValueError()
    return ips

async def query(port,host,kind):
    nonce=secrets.randbits(16)
    labels=b''.join(bytes([len(x)])+x.encode('ascii') for x in host.split('.'))
    wire=struct.pack('!HHHHHH',nonce,256,1,0,0,0)+labels+struct.pack('!BHH',0,kind,1)
    loop=asyncio.get_running_loop()
    with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as sock:
        sock.setblocking(False)
        sock.connect(('127.0.0.1',port))
        started=loop.time()
        try:
            sock.send(wire)
            data=await asyncio.wait_for(loop.sock_recv(sock,65535),5)
            elapsed=round((loop.time()-started)*1e6)
            return elapsed,parse(data,nonce,kind)
        except (OSError,ValueError,struct.error,IndexError,TimeoutError):
            return None,None

def percentiles(hist):
    total=sum(hist.values())
    if not total: return []
    bins=sorted(hist.items())
    ans=[]
    for p in (50,95,99):
        remaining=math.ceil(total*p/100)
        for bound,n in bins:
            remaining-=n
            if remaining<=0:
                ans.append(bound/1000)
                break
    return ans

class Receiver(asyncio.DatagramProtocol):
    def __init__(self,key):
        self.cipher=AESGCM(key)
        self.seen={}
        self.c=Counter()
        self.hist={k:Counter() for k in PORTS}
        self.tasks=set()
        self.resources={}
        self.started=int(time.time())
        self.interval=0
        self.limit=0

    def datagram_received(self,msg,addr):
        if addr[0]!='192.168.8.1' or not 30<=len(msg)<=320: return
        nonce=msg[:12]
        if nonce in self.seen: return
        try:
            payload=self.cipher.decrypt(nonce,msg[12:],None)
            stamp,kind=struct.unpack_from('!QB',payload)
            host=payload[9:].decode('ascii')
        except Exception:
            return
        now=int(time.time())
        if abs(now-stamp)>30: return
        self.seen[nonce]=now
        if now!=self.interval:
            self.interval=now
            self.limit=0
            self.seen={k:t for k,t in self.seen.items() if now-t<=65}
        if kind==0:
            self.c['heartbeat']+=1
            return
        if kind not in (1,28) or not allowed(host): return
        if self.limit>=20 or len(self.tasks)>=32:
            self.c['limited']+=1
            return
        self.limit+=1
        t=asyncio.create_task(self.compare(host,kind))
        self.tasks.add(t)
        t.add_done_callback(self.tasks.discard)

    async def compare(self,host,kind):
        results=await asyncio.gather(*(query(p,host,kind) for p in PORTS.values()))
        self.c['A' if kind==1 else 'AAAA']+=1
        sets=[]
        for k,(us,ips) in zip(PORTS,results):
            if us is None:
                self.c[k+'_fail']+=1
                continue
            step=10**max(0,len(str(us))-2)
            self.hist[k][math.ceil(us/step)*step]+=1
            sets.append(ips)
        if len(sets)==3:
            self.c['all_ok']+=1
            self.c['different_sets']+=int(not sets[0]==sets[1]==sets[2])
            self.c['no_common_ip']+=int(not set.intersection(*sets))

    def dump(self,done=False):
        for name in PORTS:
            base=Path('/sys/fs/cgroup/system.slice/awg-shadow-'+name+'.service')
            try:
                cpu=int((base/'cpu.stat').read_text().split()[1])
                rss=sum(int(Path('/proc',pid,'statm').read_text().split()[1])
                        for pid in (base/'cgroup.procs').read_text().split())*os.sysconf('SC_PAGE_SIZE')
                rec=self.resources.setdefault(name,dict(initial_us=cpu,peak_rss_bytes=0))
                rec.update(cpu_s=(cpu-rec['initial_us'])/1e6,peak_rss_bytes=max(rss,rec['peak_rss_bytes']))
            except (OSError,ValueError,IndexError):
                continue
        report=dict(resources=self.resources,start=self.started,at=int(time.time()),finished=done,counts=dict(self.c),
                    p50_p95_p99_ms={k:percentiles(h) for k,h in self.hist.items()})
        Path('stats.tmp').write_text(json.dumps(report)+'\n')
        os.replace('stats.tmp','stats.json')

async def main():
    os.umask(0o077)
    loop=asyncio.get_running_loop()
    obj=Receiver(Path('key').read_bytes())
    transport,_=await loop.create_datagram_endpoint(lambda:obj,local_addr=('192.168.8.145',18537))
    Path('key').unlink()
    end=loop.time()+int(os.environ.get("DURATION","86400"))
    while loop.time()<end:
        obj.dump()
        await asyncio.sleep(min(15,end-loop.time()))
    transport.close()
    await asyncio.gather(*obj.tasks)
    obj.dump(True)

if __name__=='__main__': asyncio.run(main())
