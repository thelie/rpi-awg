"""Public A records only. Use with a fresh isolated Unbound bound to awg0."""
import base64
import concurrent.futures
import json
import math
from pathlib import Path
import socket
import struct
import subprocess
import tempfile
import time

NAMES = """www.iana.org www.debian.org www.kernel.org www.gnu.org api.telegram.org
web.telegram.org github.com www.google.com www.wikipedia.org www.mozilla.org
www.apple.com www.microsoft.com www.youtube.com www.netflix.com www.cloudflare.com
www.docker.com www.rust-lang.org www.raspberrypi.com www.python.org www.icann.org""".split()
GROUP = len(NAMES)
def question(host):
    labels = b''.join(bytes([len(s)]) + s.encode('ascii') for s in host.split('.'))
    return struct.pack('!HHHHHH',0,256,1,0,0,0)+labels+b'\0\0\1\0\1'
def skip(data, i):
    while data[i]:
        if data[i]&192 == 192:
            return i+2
        if data[i]>63:
            raise ValueError()
        i+=1+data[i]
    return i+1
def ok(data,q):
    try:
        ident,flags,qd,an,_,_=struct.unpack_from('!HHHHHH',data)
        if ident or flags & 0x820f != 0x8000 or qd!=1 or data[12:len(q)].lower()!=q[12:]:
            return False
        i=len(q)
        for _ in range(an):
            i=skip(data,i)
            typ,cl,ttl,n=struct.unpack_from('!HHIH',data,i)
            i+=10+n
            if typ==cl==1 and n==4 and i<=len(data):
                return True
    except (ValueError,IndexError,struct.error):
        pass
    return False

def doh(ip):
    with tempfile.TemporaryDirectory() as td:
        cmd=['curl','-q','--noproxy','*','--interface','if!awg0','-4','--max-time','6',
             '--http2','-s','-H','Accept: application/dns-message','-w',
             '%{http_code} %{local_ip} %{num_connects} %{time_total} %{http_version}\\n']
        for i,n in enumerate(NAMES*2):
            wire=base64.urlsafe_b64encode(question(n)).decode().rstrip('=')
            cmd.extend(['-o',str(i),'https://'+ip+'/dns-query?dns='+wire])
        lines=subprocess.run(cmd,cwd=td,capture_output=True,text=True).stdout.splitlines()
        assert len(lines)==2*GROUP
        rows=[]
        for i,line in enumerate(lines):
            fields=line.split()
            f=Path(td,str(i))
            valid=(len(fields)==5 and fields[0]=='200' and fields[1]=='10.203.77.2'
                   and f.exists() and ok(f.read_bytes(),question(NAMES[i%GROUP])))
            rows.append([round(float(fields[3])*1000,2) if valid else None,
                         int(fields[2]) if valid else None,fields[-1]])
        return rows

def local():
    rows=[]
    for n in NAMES*2:
        q=question(n)
        with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as s:
            s.settimeout(6)
            s.connect(('127.0.0.1',16533))
            start=time.monotonic()
            try:
                s.send(q)
                data=s.recv(65535)
                ms=(time.monotonic()-start)*1000
                rows.append([round(ms,2) if ok(data,q) else None,0,'udp'])
            except OSError:
                rows.append([None,0,'udp'])
    return rows

with concurrent.futures.ThreadPoolExecutor(3) as pool:
    jobs={'Google':pool.submit(doh,'8.8.8.8'),'Cloudflare':pool.submit(doh,'1.1.1.1'),
          'Unbound':pool.submit(local)}
    data={name:job.result() for name,job in jobs.items()}
for name,rows in data.items():
    for index in (0,1):
        block=rows[index*GROUP:(index+1)*GROUP]
        t=sorted(r[0] for r in block if r[0] is not None)
        print(name,index+1,len(t),'p50/p95',[t[math.ceil(p*len(t))-1] for p in (.5,.95)] if t else [],
              'first',block[0][0],'connects',sum(r[1] or 0 for r in block),'protocols',set(r[2] for r in block))
print(json.dumps(data))
