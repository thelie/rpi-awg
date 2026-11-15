"""Request DHCP options only: no lease allocation, renewal, or release."""
import json,socket,struct,secrets,time

def query(label,interface,addr,mac,expected):
    xid=secrets.randbits(32)
    ch=bytes.fromhex(mac.replace(':',''))
    hdr=struct.pack('!BBBBIHH4s4s4s4s16s64s128s',1,1,6,0,xid,0,0,socket.inet_aton(addr),b'\0'*4,b'\0'*4,b'\0'*4,ch.ljust(16,b'\0'),b'\0'*64,b'\0'*128)
    data=hdr+b'\x63\x82\x53\x63'+b'\x35\x01\x08'+b'\x37\x03\x01\x03\x06'+b'\xff'
    assert len(hdr)==236 and data[242]==8
    with socket.socket(socket.AF_PACKET,socket.SOCK_RAW,socket.htons(0x0800)) as recv, socket.socket(socket.AF_INET,socket.SOCK_RAW,socket.IPPROTO_UDP) as sender:
        recv.bind((interface,0));recv.settimeout(4)
        sender.setsockopt(socket.SOL_SOCKET,socket.SO_BINDTODEVICE,interface.encode()+b'\0')
        sender.bind((addr,0))
        sender.sendto(struct.pack('!HHHH',68,67,len(data)+8,0)+data,('192.168.8.1',67))
        end=time.monotonic()+4
        while time.monotonic()<end:
            frame,_=recv.recvfrom(65535)
            if len(frame)<42 or frame[23]!=17:continue
            off=14+(frame[14]&15)*4
            sport,dport=struct.unpack('!HH',frame[off:off+4])
            if (sport,dport)!=(67,68):continue
            peer=(socket.inet_ntoa(frame[26:30]),67)
            msg=frame[off+8:]
            if len(msg)<240 or struct.unpack('!I',msg[4:8])[0]!=xid:continue
            assert msg[0]==2 and msg[236:240]==b'\x63\x82\x53\x63'
            opts={};i=240
            while i<len(msg):
                k=msg[i];i+=1
                if k==255:break
                if k==0:continue
                n=msg[i];i+=1;opts[k]=msg[i:i+n];i+=n
            def ips(k):return [socket.inet_ntoa(opts[k][j:j+4]) for j in range(0,len(opts.get(k,b'')),4)]
            result={'label':label,'reply_from':peer[0],'type':list(opts.get(53,b'')),'gateway':ips(3),'dns':ips(6)}
            print(json.dumps(result),flush=True)
            assert result['type']==[5] and result['gateway']==[expected] and result['dns']==['192.168.8.1'],result
            return
        raise TimeoutError(label)

query('Pi Ethernet','eth0','192.168.8.145','d8:3a:dd:dc:5b:67','192.168.8.1')
query('Pi WiFi','wlan0','192.168.8.148','d8:3a:dd:dc:5b:69','192.168.8.1')
query('Unreserved test MAC, no lease requested','eth0','192.168.8.145','02:00:00:11:16:01','192.168.8.145')
