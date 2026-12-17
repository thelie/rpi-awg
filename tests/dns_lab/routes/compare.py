"""Paired recursive DNS checks on fixed public names, no client queries."""
import concurrent.futures as cf
import json, random, re, subprocess, sys, time
from pathlib import Path

names = """www.yandex.ru ya.ru www.sberbank.ru www.ozon.ru www.rbc.ru
www.tass.ru www.mail.ru www.gosuslugi.ru rbc.ru ozon.ru gosuslugi.ru
nalog.gov.ru cbr.ru mos.ru ria.ru wildberries.ru
президент.рф правительство.рф госуслуги.рф яндекс.рф почта.рф
москва.рф росреестр.рф сайт.рф минобрнауки.рф кц.рф""".split()
ports = {'direct':16531, 'vpn':16532}

def query(name, path):
    s = subprocess.run(['dig','-r','@127.0.0.1','-p',str(ports[path]),
        name.encode('idna').decode()+'.','A','+dnssec','+tries=1','+time=6',
        '+noall','+comments','+answer','+stats'],capture_output=True,text=True)
    code = re.search(r'status: (\w+)',s.stdout)
    ms = re.search(r'Query time: (\d+)',s.stdout)
    ips = sorted(set(re.findall(r'\sIN\s+A\s+([0-9.]+)',s.stdout)))
    return dict(code=code[1] if code else 'timeout' if 'timed out' in s.stdout else 'error',
                ms=int(ms[1]) if ms else None, ips=ips)

if __name__=='__main__':
    rnd=int(sys.argv[1])
    random.Random(rnd).shuffle(names)
    with cf.ThreadPoolExecutor(4) as executor:
        for i in range(0,len(names),2):
            pending={n:{k:executor.submit(query,n,k) for k in ports} for n in names[i:i+2]}
            for n,pair in pending.items():
                row=dict(name=n,round=rnd,**{k:f.result() for k,f in pair.items()})
                print(json.dumps(row,ensure_ascii=False),flush=True)
