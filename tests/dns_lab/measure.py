"""Loopback-only DNS comparison. Uses public test names, never client traffic."""
import concurrent.futures as cf
import json
import math
import os
from pathlib import Path
import secrets
import socket
import struct
import subprocess
import sys
import datetime
import time

PORTS = {"unbound":5351, "rdns":5352, "sdns":5356}
NAMES = """example.com www.kernel.org www.debian.org ietf.org www.iana.org
www.wikipedia.org www.w3.org www.gnu.org github.com www.rust-lang.org
docs.python.org go.dev www.raspberrypi.com www.mozilla.org www.apple.com
www.microsoft.com www.openstreetmap.org archive.org www.apache.org www.postgresql.org
www.docker.com kubernetes.io www.nlnetlabs.nl www.icann.org www.isc.org
www.nasa.gov www.nist.gov www.bbc.com www.cloudflare.com www.google.com
www.youtube.com www.netflix.com www.amazon.com www.reddit.com www.stackoverflow.com
www.digitalocean.com www.fastly.com www.linode.com letsencrypt.org www.eff.org
www.openssl.org www.freebsd.org www.openbsd.org www.archlinux.org www.fedoraproject.org
www.videolan.org www.qt.io www.gnome.org www.libreoffice.org www.sqlite.org
www.yandex.ru vk.com ya.ru www.sberbank.ru www.ozon.ru www.rbc.ru
www.tass.ru www.mail.ru www.gosuslugi.ru www.habr.com""".split()


def query(name, port, timeout=6):
    nonce = secrets.token_bytes(2)
    q = nonce + struct.pack('!HHHHH',256,1,0,0,1)
    q += b''.join(bytes([len(s)]) + s.encode() for s in name.split('.'))
    q += b'\0\0\1\0\1' + struct.pack('!BHHIH',0,41,1232,32768,0)
    result = {"name": name, "ok": False}
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(timeout)
        sock.connect(("127.0.0.1", port))
        start = time.perf_counter()
        try:
            sock.send(q)
            data = sock.recv(65535)
            flags, _, count = struct.unpack('!HHH',data[2:8])
            code = flags & 15
            result.update(rcode=code, ad=bool(flags & 32), tc=bool(flags & 512),
                          ok=bool(data[:2]==nonce and flags & 32768 and count and not code and not flags & 512))
        except (OSError,struct.error) as error:
            result["error"] = type(error).__name__
        result["ms"] = round((time.perf_counter()-start)*1000,3)
    return result


def resources(name):
    try:
        pid = int(subprocess.check_output(["systemctl","show","-p","MainPID","--value","awg-lab-"+name+".service"], text=True).strip())
        status = Path(f"/proc/{pid}/status").read_text().splitlines()
        rss = int(next(l for l in status if l.startswith("VmRSS:")).split()[1])
        fields = Path(f"/proc/{pid}/stat").read_text().split()
        return dict(pid=pid, rss_kib=rss, cpu_s=(int(fields[13])+int(fields[14]))/os.sysconf("SC_CLK_TCK"))
    except (StopIteration, OSError, ValueError, subprocess.SubprocessError):
        return {"pid":0}


def summary(rows):
    times = sorted(r["ms"] for r in rows if r["ok"])
    pct = [times[math.ceil(p*len(times))-1] if times else None for p in (.5,.95,.99)]
    return dict(n=len(rows),errors=len(rows)-len(times),p50_p95_p99_ms=pct)


def run(phase,names):
    before = {k:resources(k) for k in PORTS}
    data = {k:[] for k in PORTS}
    with cf.ThreadPoolExecutor(3) as pool:
        for host in names:
            futures = {k:pool.submit(query,host,v) for k,v in PORTS.items()}
            for k,f in futures.items():
                data[k].append(f.result())
    after = {k:resources(k) for k in PORTS}
    row = dict(epoch=time.time(),phase=phase,before=before,after=after,data=data)
    with open("measurements.jsonl","a") as out:
        print(json.dumps(row),file=out)
    for k,values in data.items():
        print(phase,k,summary(values),after[k], "cpu_delta",round(after[k].get("cpu_s",0)-before[k].get("cpu_s",0),3),flush=True)


def report():
    rows = [json.loads(l) for l in Path("measurements.jsonl").read_text().splitlines() if l.strip()]
    day = [r for r in rows if r["phase"]=="day"]
    if day:
        stamps = [r["epoch"] for r in day]
        print("Observed from",datetime.datetime.fromtimestamp(stamps[0]).astimezone().isoformat(),
              "to",datetime.datetime.fromtimestamp(stamps[-1]).astimezone().isoformat(),
              "max gap s",round(max([b-a for a,b in zip(stamps,stamps[1:])] or [0])))
        print("Full schedule:", len(day)==289 and stamps[-1]-stamps[0]>=86370 and
              all(0<b-a<=330 for a,b in zip(stamps,stamps[1:])))
    for phase in dict.fromkeys(r['phase'] for r in rows):
        group = [r for r in rows if r['phase']==phase]
        print(phase,len(group),"cycles",round(group[-1]["epoch"]-group[0]["epoch"]),"seconds")
        for k in PORTS:
            samples = [v for r in group for v in r["data"][k]]
            proc = [r['after'][k] for r in group]
            print(k,summary(samples),"rss_max_KiB",max(x.get('rss_kib',0) for x in proc),
                  "distinct_pids",len(set(x["pid"] for x in proc)),"cpu_s",round(proc[-1].get('cpu_s',0)-group[0]['before'][k].get('cpu_s',0),2))
            if phase=="first":
                print("failed",[(s['name'],s.get('rcode',s.get('error'))) for s in samples if not s['ok']])


if __name__=="__main__":
    os.umask(0o077)
    mode=sys.argv[1]
    if mode=="bench":
        run("first",NAMES)
        run("repeat",NAMES*5)
    elif mode=="day":
        with open("day.start","x") as marker:
            print(time.time(),file=marker)
        start=time.monotonic()
        for i in range(289):
            time.sleep(max(0,start+300*i-time.monotonic()))
            run("day",["example.com","www.iana.org",NAMES[(i+2)%len(NAMES)]])
        with open("summary.tmp","w") as out:
            import contextlib
            with contextlib.redirect_stdout(out):
                report()
        os.replace("summary.tmp","summary.txt")
    elif mode=="report":
        report()
