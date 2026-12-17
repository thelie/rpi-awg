import asyncio, json, os, struct, tempfile, time
from pathlib import Path
import receive as r

async def check():
    key=os.urandom(32)
    obj=r.Receiver(key)
    def msg(host):
        nonce=os.urandom(12)
        return nonce+obj.cipher.encrypt(nonce,struct.pack("!QB",int(time.time()),1)+host.encode(),None)
    peer=('192.168.8.1',11)
    for name in ['host.local','foo.lan','local','host.home.arpa','host.internal','10.1.1.1']:
        obj.datagram_received(msg(name),peer)
    packet=msg('example.com')
    obj.datagram_received(packet[:-1]+bytes([packet[-1]^1]),peer)
    obj.datagram_received(packet,('127.0.0.1',11))
    assert not obj.tasks
    obj.datagram_received(packet,peer)
    obj.datagram_received(packet,peer)
    assert len(obj.tasks)==1
    await asyncio.gather(*obj.tasks)
    assert obj.c['all_ok']==1, obj.c
    with tempfile.TemporaryDirectory() as d:
        os.chdir(d)
        obj.dump()
        data=Path("stats.json").read_text()
        assert 'example.com' not in data
        print(data)
asyncio.run(check())
