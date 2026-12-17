"""Private Unbound cache sampler and bounded, demand-driven DNS warmup."""
from collections import Counter, deque
from dataclasses import dataclass, field
import io
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import socket
import struct
import subprocess
import time
import sys

DAY = 86400
WINDOW = 7 * DAY
INTERVAL = 60
MAX_KEYS = 4096
MAX_WARM = 500
MAX_DAILY = 250
LABEL = re.compile(r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?')
LOCAL = set('lan local home internal corp arpa onion localhost invalid test example localdomain intranet alt'.split())
METRICS = {'total.num.queries','total.num.cachehits','total.num.cachemiss','total.num.prefetch',
           'total.num.expired','total.recursion.time.avg','num.answer.rcode.SERVFAIL',
           'mem.cache.message','mem.cache.rrset','msg.cache.count','rrset.cache.count','time.up'}

def allowed(host):
    parts = host.split('.')
    return (len(host) <= 253 and len(parts)>1 and parts[-1] not in LOCAL and
            not parts[-1].isdigit() and all(LABEL.fullmatch(s) for s in parts))

def entries(lines):
    # Join only successful public messages to their answer RRsets. No raw output.
    public, denied = set(), set()
    for line in lines:
        if line.strip() == 'START_MSG_CACHE':
            break
        f = line.lower().split()
        if len(f)<5 or f[2]!='in' or f[3] not in ('a','aaaa'):
            continue
        try:
            ip = ipaddress.ip_address(f[4])
        except ValueError:
            continue
        key = (f[0],f[3])
        (public if ip.is_global and not ip.is_multicast else denied).add(key)
    for line in lines:
        if not line.startswith('msg '):
            continue
        f = line.lower().split()
        if len(f)<12 or f[2]!='in' or f[3] not in ('a','aaaa'):
            continue
        try:
            flags,ttl,security,answers = map(int,(f[4],f[6],f[7],f[8]))
        except ValueError:
            continue
        name = f[1].rstrip('.')
        if flags & 15 or security not in (3,5) or not 0<answers<=64 or ttl<=0 or not allowed(name):
            continue
        refs = [next(lines,'').lower().split() for _ in range(answers)]
        keys = {(r[0],r[2]) for r in refs if len(r)==4 and r[2] in ('a','aaaa')}
        if keys and keys <= public and not keys & denied and any(k[1]==f[3] for k in keys):
            yield (name,f[3]),ttl

@dataclass
class Entry:
    until: int = 0
    history: deque = field(default_factory=lambda:deque(maxlen=96))
    last_warm: int = 0
    suppress: int = 0
    ttl: int = 0

def update(table, data, now):
    for key in list(table):
        item=table[key]
        while item.history and item.history[0] <= now-WINDOW:
            item.history.popleft()
        if not item.history:
            del table[key]
    victims=None
    for key,ttl in data:
        if key not in table and len(table)>=MAX_KEYS:
            if victims is None:
                victims=iter(sorted((k for k,e in table.items() if e.until<=now and now>e.suppress),
                                    key=lambda k:(len(table[k].history),table[k].history[-1])))
            victim=next((k for k in victims if table[k].until<=now),None)
            if victim is None:
                continue
            del table[victim]
        e=table.setdefault(key,Entry())
        end=now+ttl
        if abs(end-e.until)<=5:
            continue
        e.until=end
        e.ttl=ttl
        if now>e.suppress and (not e.history or now-e.history[-1]>=300):
            e.history.append(now)

def rank(table,now):
    options=[]
    for key,e in table.items():
        if len(e.history)<2 or e.until>now or e.last_warm>=e.history[-1] or e.ttl<30:
            continue
        # A repeated recent refresh or the same activity window on a past day.
        recent=sum(t>now-3600 for t in e.history)
        lead=min(600,max(30,e.ttl//2))
        upcoming=sum(now-t>=DAY-lead and (t-now)%DAY<=lead for t in e.history)
        if recent>=2 or upcoming:
            options.append((upcoming*4+recent+len(e.history),key))
    return sorted(options, reverse=True)[:MAX_WARM]

def warm(key,router=('192.168.8.1',53)):
    # Pass through the current router policy, including filtering and routing.
    name,kind=key
    if not allowed(name) or kind not in ('a','aaaa'):
        return False
    ident=secrets.randbits(16)
    q=struct.pack('!HHHHHH',ident,256,1,0,0,0)
    q+=b''.join(bytes([len(s)])+s.encode('ascii') for s in name.split('.'))
    q+=struct.pack('!BHH',0,1 if kind=='a' else 28,1)
    with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as sock:
        sock.settimeout(2)
        sock.connect(router)
        sock.send(q)
        data=sock.recv(4096)
    return (len(data)>=len(q) and data[:2]==q[:2] and data[2]&0x82==0x80 and
            not data[3]&15 and data[6:8]!=b'\0\0' and data[12:len(q)].lower()==q[12:])

def control(path,command):
    return subprocess.run(['/opt/rpi-awg-direct-dns/unbound-control','-c','/dev/null',
        '-s','/run/rpi-awg-'+path+'-dns/control.sock',command],
        check=True,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=8).stdout

def sample(path,table,now,stable):
    stats={}
    for line in control(path,'stats_noreset').decode('ascii','replace').splitlines():
        k,_,v=line.partition('=')
        if k in METRICS:
            stats[k]=float(v)
    if 'total.num.queries' not in stats:
        raise ValueError()
    if not stable:
        return stats
    with io.TextIOWrapper(io.BytesIO(control(path,'dump_cache')),encoding='ascii',errors='replace') as source:
        update(table,entries(source),now)
    stats['tracked']=len(table)
    stats['eligible']=len(rank(table,now))
    return stats

def save(path,data):
    temp=path.with_suffix('.tmp')
    temp.write_text(json.dumps(data,separators=(',',':'))+'\n')
    os.replace(temp,path)

def running(path):
    if path == 'direct':
        return True
    try:
        return 'outgoing-interface: 10.203.77.2' in Path('/run/rpi-awg-vpn-dns/unbound.conf').read_text()
    except OSError:
        return False

def main(path):
    if path not in ('direct','vpn'):
        raise ValueError()
    os.umask(0o077)
    state=Path('/var/lib/rpi-awg-cache-'+path)
    table={}
    history=state/'history.json'
    records=json.loads(history.read_text()) if history.exists() else []
    counts=Counter()
    # Persist only a per-hour count to keep the request budget across restarts.
    budget=state/'budget.json'
    buckets=json.loads(budget.read_text()) if budget.exists() else {}
    while True:
        now=int(time.time())
        row={'at':now}
        buckets={h:n for h,n in buckets.items() if int(h)*3600>now-DAY-3600}
        stable=running(path)
        row['mode_ready']=stable
        candidates=[]
        try:
            row[path]=sample(path,table,now,stable)
            if stable:
                candidates=rank(table,now)
            else:
                table.clear()
        except (OSError,ValueError,subprocess.SubprocessError):
            counts['sample_errors']+=1
        for _,key in candidates[:max(0,min(2,MAX_DAILY-sum(buckets.values())))]:
            if not running(path):
                break
            item=table[key]
            item.last_warm=now
            item.suppress=now+180
            hour=str(now//3600)
            buckets[hour]=buckets.get(hour,0)+1
            save(budget,buckets)
            try:
                success=warm(key)
            except OSError:
                success=False
            counts['answers' if success else 'no_answer']+=1
            time.sleep(.25)
        row['warm_budget_used']=sum(buckets.values())
        row['counters']=dict(counts)
        save(state/'status.json',row)
        if not records or now-records[-1]['at']>=900:
            records=[r for r in records if r['at']>now-WINDOW]
            records.append(row)
            save(history,records)
        time.sleep(max(1,now+INTERVAL-time.time()))

if __name__=='__main__':
    main(sys.argv[1])
