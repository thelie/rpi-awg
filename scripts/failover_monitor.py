#!/usr/bin/env python3
"""Pi failover probes, timing policy and local availability records."""
import asyncio
import datetime
import json
import os
from pathlib import Path
import socket
import ssl
import sys
import time

TARGETS = (("185.15.59.224", "www.wikipedia.org", "/"),
           ("8.8.4.4", "dns.google", "/"),
           ("1.0.0.1", "1.0.0.1", "/cdn-cgi/trace"))
DIRECT_TARGETS = (("8.8.8.8", "dns.google", "/"),
                  ("1.1.1.1", "one.one.one.one", "/"))
MAX_GAP = 15
DAY = 86400


async def request(interface, target, context):
    address, host, path = target
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    writer = None
    try:
        sock.setblocking(False)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, interface.encode() + b"\0")
        if interface == "eth0":
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_MARK, 100)
        await asyncio.get_running_loop().sock_connect(sock, (address, 443))
        reader, writer = await asyncio.open_connection(sock=sock, ssl=context, server_hostname=host)
        writer.write(f"HEAD {path} HTTP/1.1\r\nHost: {host}\r\nUser-Agent: rpi-awg-health/2.0\r\nConnection: close\r\n\r\n".encode())
        await writer.drain()
        line = (await reader.readline()).split()
        return len(line) >= 2 and line[0].startswith(b"HTTP/") and 200 <= int(line[1]) < 400
    except (OSError, ValueError, asyncio.IncompleteReadError):
        return False
    finally:
        if writer:
            writer.transport.abort()
        else:
            sock.close()


async def probe(interface, context, timeout=2):
    start = time.monotonic()
    targets = DIRECT_TARGETS if interface == "eth0" else TARGETS
    tasks = [asyncio.create_task(request(interface, target, context)) for target in targets]
    try:
        for response in asyncio.as_completed(tasks, timeout=timeout):
            if await response:
                return round((time.monotonic() - start) * 1000)
    except asyncio.TimeoutError:
        pass
    finally:
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
    return None


async def measure(route, check_isp):
    ctx = ssl.create_default_context()
    results = {}
    async def check(name, interface):
        results[name] = await probe(interface, ctx)
    jobs = []
    if route:
        jobs.append(check("vpn", "awg0"))
    if check_isp:
        jobs.append(check("isp", "eth0"))
    await asyncio.gather(*jobs)
    return results


def decide(old, now, direct, manual, samples):
    """Use monotonic time. A gap breaks consecutive health evidence."""
    recent = 0 <= now - old.get("mono", -100) <= MAX_GAP
    previous = old["count"] if recent else 0
    up = samples.get("vpn") is not None
    isp = samples.get("isp") is not None
    count = min(3, max(0, previous) + 1) if up else max(-3, min(0, previous) - 1)
    events = [t for t in old.get("failures", []) if 0 <= now - t <= 600]
    hold = old.get("hold", 30) if direct else 30
    stable = None
    if manual:
        direct, count, hold = True, 0, 30
    elif up and direct:
        stable = old.get("stable") if recent and previous > 0 else None
        if stable is None:
            stable = now
        if now - stable >= hold:
            direct, stable, hold = False, None, 30
    elif not direct and count == -3 and isp:
        events.append(now)
        direct = True
        hold = 300 if len(events) >= 3 else 30
    return dict(mono=now, count=count, failures=events, hold=hold, stable=stable,
                direct=direct, manual=manual, vpn=up, isp=isp if "isp" in samples else None,
                vpn_ms=samples.get("vpn"), isp_ms=samples.get("isp"))


def load(path, default):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return default


def save(path, data):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, separators=(",", ":")) + "\n")
    tmp.replace(path)


def record(rows, state):
    now = state["wall"]
    mode = "MANUAL" if state["manual"] else ("DIRECT" if state["direct"] else "VPN")
    active = state["isp"] if state["direct"] else state["vpn"]
    values = [mode, state["vpn"], active]
    rows = [r for r in rows if now - 32 * DAY < r[1] <= now]
    if rows and now - rows[-1][1] <= MAX_GAP:
        rows[-1][1] = now
        if rows[-1][2:] == values:
            return rows, False
    rows.append([now, now, *values])
    return rows, True


def stats(rows, now, days):
    observed = vpn = online = 0
    for start, end, _, tunnel, active in rows:
        length = max(0, min(now, end) - max(start, now - days * DAY))
        observed += length
        vpn += length * tunnel
        online += length * active
    return observed, vpn, online


def stamp(t):
    return datetime.datetime.fromtimestamp(t).strftime("%Y-%m-%d %H:%M:%S") if t else "-"


def duration(t):
    return str(datetime.timedelta(seconds=int(t)))


def report(rows, state, now, history, prior):
    if state:
        age = time.monotonic() - state["mono"]
        def label(value):
            if value is None:
                return "NOT CHECKED"
            if age > MAX_GAP:
                return "UNKNOWN"
            return "UP" if value else "DOWN"
        print(f"Last sample: {stamp(state['wall'])} ({age:.0f}s ago)")
        print("Internet (active HTTPS):", label(state["isp"] if state["direct"] else state["vpn"]))
        for key in ("vpn", "isp"):
            ms = state[key + "_ms"]
            print(key.upper(), label(state[key]), f"HTTPS {ms} ms" if ms is not None else "")
        if state["stable"] is not None and age <= MAX_GAP:
            print("Recovery: %.1f/%ds" % (state["mono"] - state["stable"], state["hold"]))
        if state["isp"] is False and not state["vpn"] and age <= MAX_GAP:
            print("Both paths unavailable; keeping current route")
        print("Consecutive checks (capped):", state["count"])
        if state["direct"] and not state["manual"]:
            print("Required stable VPN: %ds" % state["hold"])
    for mode, title in (("DIRECT", "Failover"), ("VPN", "Recovery")):
        changes = [r[0] for p, r in zip(rows, rows[1:])
                   if p[1] == r[0] and p[2] != mode and r[2] == mode]
        previous = prior.get(mode)
        if changes:
            print("Last " + title + ":", stamp(changes[-1]))
        elif previous:
            print("Last " + title + ":", stamp(previous), "(previous journal)")
        else:
            print("Last " + title + ": -")
    for days in (1, 7, 30):
        observed, vpn, online = stats(rows, now, days)
        if observed:
            print(f"{days}d observed {duration(observed)} | VPN {100*vpn/observed:.2f}% | "
                  f"active {100*online/observed:.2f}% | VPN down {duration(observed-vpn)}")
    if history:
        print("Local time           Duration        Route   VPN   Active")
        for start, end, mode, vpn, active in rows[-40:]:
            print(stamp(start), f"{duration(end-start):15} {mode:7}", "UP  " if vpn else "DOWN",
                  "UP" if active else "DOWN")


def main():
    os.umask(0o077)
    command, runtime, storage, *args = sys.argv[1:]
    run, store = Path(runtime), Path(storage)
    current = run / "sample.json"
    old = load(current, {})
    if command == "sample":
        route, direct, manual = [v == "1" for v in args]
        samples = asyncio.run(measure(route, direct or manual or old.get("count", 0) <= -2))
        state = decide(old, time.monotonic(), direct, manual, samples)
        state["wall"] = int(time.time())
        save(run / "pending.json", state)
        print("direct" if state["direct"] else "vpn")
        return
    archive = store / "history.json"
    cache = run / "history.json"
    rows = load(cache, None)
    if rows is None:
        try:
            rows = load(archive, [])
        except (OSError, ValueError) as error:
            print(f"History read failed: {error}", file=sys.stderr)
            rows = []
    if command == "commit":
        state = load(run / "pending.json", None)
        rows, changed = record(rows, state)
        state["saved"] = old.get("saved", 0)
        if changed or state["mono"] - state["saved"] >= 300:
            try:
                store.mkdir(mode=0o700, parents=True, exist_ok=True)
                save(archive, rows)
                state["saved"] = state["mono"]
            except OSError as error:
                print(f"History checkpoint failed: {error}", file=sys.stderr)
        save(cache, rows)
        save(current, state)
        save(run / "count", state["count"])
    else:
        report(rows, old, int(time.time()), command == "history", load(store / "prior.json", {}))


if __name__ == "__main__":
    main()
