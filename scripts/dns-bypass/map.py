"""One fixed-set writer. Accept only final DNS replies from direct Unbound."""
import ipaddress
import os
from pathlib import Path
import socket
import struct
import subprocess

SET = 'bypass_domains'
POLICY = Path('/opt/rpi-awg-map/dnsmasq.conf')
SOCK = Path('/run/rpi-awg-map/reply.sock')
UNIT = '/system.slice/rpi-awg-direct-dns.service'

def zones(text):
    result=set()
    for line in text.splitlines():
        if line.startswith('ipset=/'):
            parts=line.split('/')
            if parts[-1]!=SET:
                raise ValueError('unexpected set')
            result.update(x.lstrip('.').lower() for x in parts[1:-1])
    if not result or '' in result:
        raise ValueError('invalid zones')
    return result

def name(buf,offset):
    labels=[]
    end=None
    for _ in range(128):
        n=buf[offset]
        if n==0:
            return tuple(labels),end or offset+1
        if n&192==192:
            pointer=((n&63)<<8)+buf[offset+1]
            if pointer>=offset:
                raise ValueError()
            end=end or offset+2
            offset=pointer
        elif n<=63:
            labels.append(buf[offset+1:offset+n+1].lower())
            offset+=n+1
        else:
            raise ValueError()
    raise ValueError()

def parse(buf,policy):
    _,flags,qd,an,_,_=struct.unpack_from('!6H',buf)
    if flags&0xfa0f!=0x8000 or qd!=1:
        return {}
    host,pos=name(buf,12)
    if not any(host[-len(z):]==z for z in policy):
        return {}
    if struct.unpack_from('!HH',buf,pos)!=(1,1):
        return {}
    pos+=4
    aliases={}
    addresses={}
    for _ in range(an):
        owner,pos=name(buf,pos)
        typ,cls,ttl,length=struct.unpack_from('!HHIH',buf,pos)
        pos+=10
        end=pos+length
        if end>len(buf): raise ValueError()
        if cls==1 and typ==5:
            target,stop=name(buf,pos)
            if stop!=end: raise ValueError()
            aliases[owner]=(target,ttl)
        if cls==1 and typ==1 and length==4:
            ip=ipaddress.IPv4Address(buf[pos:end])
            if ip.is_global and not ip.is_multicast and not ip.is_reserved:
                addresses.setdefault(owner,[]).append((str(ip),ttl))
        pos=end
    limit=86400
    seen=set()
    while host in aliases:
        if host in seen: raise ValueError()
        seen.add(host)
        host,ttl=aliases[host]
        limit=min(limit,ttl)
    # Allow one extra second for delivery and kernel timer rounding.
    return {ip:1+min(limit,ttl) for ip,ttl in addresses.get(host,[])}

def run(*args,body=None):
    return subprocess.run(['/usr/sbin/ipset',*args],input=body,text=True,
        stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=.1,check=True).stdout

def install(entries):
    if not entries: return
    # Retain a longer valid lease for the same IP, never the old 7-day default.
    for line in run('save',SET).splitlines():
        f=line.split()
        if len(f)>=5 and f[0]=='add' and f[2] in entries and f[3]=='timeout':
            old=int(f[4])
            if old==0 or entries[f[2]]<=old<=86401:
                del entries[f[2]]
    if entries:
        run('-exist','restore',body=''.join(
            f'add {SET} {ip} timeout {ttl}\n' for ip,ttl in entries.items()))

def authorized(conn):
    pid,uid,_=struct.unpack('3i',conn.getsockopt(socket.SOL_SOCKET,socket.SO_PEERCRED,12))
    return (pid>1 and uid!=0 and
            Path(f'/proc/{pid}/cgroup').read_text().strip()=='0::'+UNIT)

def serve(sockpath,policy,check):
    rules=[tuple(x.encode('ascii').split(b'.')) for x in zones(policy)]
    with socket.socket(socket.AF_UNIX,socket.SOCK_SEQPACKET) as listener:
        sockpath.unlink(missing_ok=True)
        listener.bind(str(sockpath))
        os.chmod(sockpath,0o666)
        listener.listen(16)
        while True:
            conn,_=listener.accept()
            with conn:
                try:
                    if not check(conn): continue
                    conn.settimeout(.2)
                    data=conn.recv(65536)
                    install(parse(data,rules))
                    conn.sendall(b'1')
                except (OSError,ValueError,IndexError,struct.error,subprocess.SubprocessError):
                    print('Failed to sync DNS lease',flush=True)

if __name__=='__main__':
    serve(SOCK,POLICY.read_text(),authorized)
