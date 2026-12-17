"""Measure immediate repeats separately from the mixed-TTL domain list."""
from measure import run
from concurrent.futures import ThreadPoolExecutor
import subprocess
from measure import PORTS
import time

names = ["example.com", "www.iana.org", "www.kernel.org"]
def warm(port):
    for name in names:
        ttl = subprocess.check_output(["dig", "@127.0.0.1", "-p", str(port),
             name, "+dnssec", "+noall", "+answer", "+tries=1", "+time=6"], text=True)
        values = [int(s.split()[1]) for s in ttl.splitlines() if s and not s.startswith(";")]
        if not values or min(values)<20:
            raise RuntimeError((name,port,values))
        print(port, name, min(values))
with ThreadPoolExecutor(3) as pool:
    list(pool.map(warm,PORTS.values()))
start = time.monotonic()
run("hot",names*100)
print("elapsed", time.monotonic()-start)
