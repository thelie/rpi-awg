import asyncio
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import failover_monitor as m


class Policy(unittest.TestCase):
    def tick(self, t, vpn, isp=True, manual=False):
        old = getattr(self, "state", {})
        self.state = m.decide(old, t, old.get("direct", False), manual,
                              {"vpn": 51 if vpn else None, "isp": 42 if isp else None})
        return self.state["direct"]

    def test_outage_and_stability(self):
        for t in (0, 5, 10, 15):
            self.assertFalse(self.tick(t, False, False))
        self.assertTrue(self.tick(20, False))
        self.assertTrue(self.tick(25, True))
        self.assertTrue(self.tick(35, True))
        self.assertTrue(self.tick(40, False))
        for t in (45, 55, 65, 74):
            self.assertTrue(self.tick(t, True))
        self.assertFalse(self.tick(75, True))

    def test_flapping(self):
        for start in (0, 60, 120):
            for dt in (0, 5):
                self.assertFalse(self.tick(start + dt, False))
            self.assertTrue(self.tick(start + 10, False))
            for dt in (15, 25, 35):
                self.assertTrue(self.tick(start + dt, True))
            self.assertEqual(self.tick(start + 45, True), start == 120)
        for t in range(175, 435, 10):
            self.assertTrue(self.tick(t, True))
        self.assertFalse(self.tick(435, True))
        for t in (810, 815, 820):
            self.tick(t, False)
        self.assertEqual(self.state["hold"], 30)

    def test_manual_and_gap(self):
        for t in range(0, 60, 3):
            self.assertTrue(self.tick(t, True, manual=True))
        self.assertTrue(self.tick(60, True))
        self.assertTrue(self.tick(92, True))
        self.assertEqual(self.state["stable"], 92)

    def test_observed_only(self):
        rows = []
        for t in (0, 5, 10, 15, 20, 200, 210):
            s = dict(manual=False, direct=t >= 10, vpn=t < 5, isp=True, wall=t)
            rows, _ = m.record(rows, s)
        self.assertEqual(m.stats(rows, 210, 1), (30, 5, 25))
        self.assertEqual(m.stats(rows, m.DAY+12, 1), (18, 0, 18))
        self.assertEqual(m.stats(rows, m.DAY+12, 7), (30, 5, 25))
        self.assertEqual(m.stats(rows, m.DAY+12, 30), (30, 5, 25))


class Parallel(unittest.IsolatedAsyncioTestCase):
    async def test_cancel_and_deadline(self):
        active = set()
        async def fake(interface, target, ctx):
            active.add(target)
            try:
                if target == m.TARGETS[1] and ctx:
                    await asyncio.sleep(.01)
                    self.assertEqual(len(active), 3)
                    return True
                await asyncio.sleep(10)
            finally:
                active.remove(target)
        with patch.object(m, "request", fake):
            self.assertIsNotNone(await m.probe("awg0", True, .3))
            self.assertFalse(active)
            self.assertIsNone(await m.probe("awg0", False, .05))
            self.assertFalse(active)


if __name__ == "__main__":
    unittest.main()
