"""Public fixtures. No production DNS, snapshots or network required."""
import sys
import unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/'scripts/dns-cache'))
import cache as c

class CacheTest(unittest.TestCase):
    def test_allowed(self):
        for h in ('x.lan','192.168.1.1','host','x.home.arpa','-abc.org','token.local'):
            self.assertFalse(c.allowed(h))
    def test_records(self):
        def read(ip,flags=33152,ttl=60,security=3):
            return list(c.entries(iter(['START_RRSET_CACHE',
                'example.org. 60 IN A '+ip,'START_MSG_CACHE',
                f'msg example.org. IN A {flags} 1 {ttl} {security} 1 0 0 5',
                'example.org. IN A 0','END_MSG_CACHE'])))
        self.assertEqual(read('8.8.8.8'),[(('example.org','a'),60)])
        self.assertTrue(read('8.8.8.8',security=5))
        for status in (0,1,2,4):
            self.assertFalse(read('8.8.8.8',security=status))
        for ip in ['0.0.0.0','192.168.8.1','100.81.0.3','127.0.0.1']:
            self.assertFalse(read(ip))
        self.assertFalse(read('8.8.8.8',33155))
        self.assertFalse(read('8.8.8.8',ttl=0))
    def test_popularity(self):
        t={}
        key=('example.org','a')
        now=10*c.DAY
        c.update(t,[(key,300)],now)
        c.update(t,[(key,241)],now+60)
        self.assertEqual(len(t[key].history),1)
        self.assertFalse(c.rank(t,now+310))
        c.update(t,[(key,300)],now+360)
        self.assertFalse(c.rank(t,now+480))
        self.assertTrue(c.rank(t,now+665))
        self.assertTrue(c.rank(t,now+c.DAY-120))
        self.assertFalse(c.rank(t,now+2*3600))
        t[key].suppress=now+850
        t[key].last_warm=now+665
        c.update(t,[(key,245)],now+720)
        self.assertEqual(len(t[key].history),2)
        self.assertFalse(c.rank(t,now+1000))
        c.update(t,[],now+c.WINDOW+500)
        self.assertFalse(t)
    def test_bounded_rotation(self):
        t={}
        c.update(t,[((str(n)+'.example.org','a'),60) for n in range(c.MAX_KEYS)],c.DAY)
        new=('next.example.org','a')
        c.update(t,[(new,300)],c.DAY+300)
        self.assertIn(new,list(t)[-1:])
        self.assertEqual(len(t),c.MAX_KEYS)
    def test_no_warm_on_fresh_entry(self):
        t={}
        k=('example.org','a')
        for n in range(3):
            c.update(t,[(k,7200)],c.DAY+300*n)
        self.assertFalse(c.rank(t,c.DAY+1000))

if __name__=='__main__':unittest.main()
