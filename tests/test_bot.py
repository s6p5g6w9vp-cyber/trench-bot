"""Offline-Tests: simulierte Launches und Kursverläufe, kein Netzwerk nötig.  python -m unittest"""
import asyncio
import base64
import os
import struct
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import bot  # noqa: E402
import learn  # noqa: E402
import random  # noqa: E402
import strategy  # noqa: E402
from config import Config  # noqa: E402
from strategy import Rule  # noqa: E402
from pump import Curve, launch_from_msg  # noqa: E402
from trader import PaperTrader  # noqa: E402

START = Curve(30.0, 1_073_000_000.0)   # typischer pump.fun-Start (~28 SOL MC)


def curve_bytes(v_sol, v_tok, complete=False):
    return b"\x00" * 8 + struct.pack("<5Q", int(v_tok * 1e6), int(v_sol * 1e9), 0, 0, int(1e15)) + bytes([complete])


def pumped(curve, sol):
    """Curve, nachdem Käufer `sol` SOL hineingesteckt haben."""
    k = curve.v_sol * curve.v_tok
    return Curve(curve.v_sol + sol, k / (curve.v_sol + sol))


def msg(**kw):
    m = {"txType": "create", "mint": "MINT1", "bondingCurveKey": "CURVE1", "traderPublicKey": "DEV",
         "name": "Moon Dog", "symbol": "MDOG", "uri": "", "solAmount": 1.0, "initialBuy": 30_000_000,
         "vSolInBondingCurve": START.v_sol, "vTokensInBondingCurve": START.v_tok}
    m.update(kw)
    return m


class FakeRpc:
    def __init__(self):
        self.curve = {}
        self.dev = 30_000_000
        self.calls = 0

    async def curves(self, keys):
        return {k: self.curve.get(k) for k in keys}

    async def token_balance(self, owner, mint):
        return self.dev


class TestCurve(unittest.TestCase):
    def test_decode_and_math(self):
        c = Curve.from_account(curve_bytes(30, 1_073_000_000))
        self.assertAlmostEqual(c.mc, 27.96, places=1)
        self.assertFalse(c.complete)
        self.assertTrue(Curve.from_account(curve_bytes(85, 279_000_000, True)).complete)
        tok = c.tokens_for(1.0)
        self.assertAlmostEqual(pumped(c, 1.0).sol_for(tok), 1.0, places=6)

    def test_launch_msg(self):
        self.assertEqual(launch_from_msg(msg())["symbol"], "MDOG")
        self.assertIsNone(launch_from_msg(msg(txType="buy")))
        self.assertIsNone(launch_from_msg({"txType": "create"}))


class TestStrategy(unittest.TestCase):
    def setUp(self):
        self.cfg = Config()
        self.rule = strategy.manual_rule(self.cfg)

    def test_prefilter(self):
        self.assertIsNone(strategy.prefilter(self.cfg, launch_from_msg(msg())))
        self.assertIn("Blacklist", strategy.prefilter(self.cfg, launch_from_msg(msg(name="Rug Pull"))))
        self.assertIn("zu groß", strategy.prefilter(self.cfg, launch_from_msg(msg(solAmount=10))))

    def test_entry(self):
        r, s0 = self.rule, START.mc
        self.assertIsNone(strategy.entry(r, s0, pumped(START, 5).mc))
        self.assertIn("gestiegen", strategy.entry(r, s0, pumped(START, 0.5).mc))
        self.assertIn("Market Cap", strategy.entry(r, s0, pumped(START, 40).mc))
        self.assertIn("Dev", strategy.entry(r, s0, pumped(START, 5).mc, dev_holds=False))
        spike = Rule(10, 10, 60, 100, False, False, 20, 60, 0, 0, 300)
        self.assertIn("Spitze", strategy.entry(spike, s0, pumped(START, 20).mc))
        trend = Rule(10, 0, 500, 100, False, True, 20, 60, 0, 0, 300)
        self.assertIn("steigt nicht", strategy.entry(trend, s0, 40, mid_mc=45))
        self.assertIsNone(strategy.entry(trend, s0, 40, mid_mc=35))

    def test_exit(self):
        e = strategy.Exit(self.rule)
        self.assertIsNone(e.check(10, 5))
        self.assertIn("Stop-Loss", e.check(-25, 6))
        e = strategy.Exit(self.rule)
        self.assertIsNone(e.check(40, 5))
        self.assertIn("Trailing", e.check(15, 6))      # 40 % → 15 % = −18 % vom Hoch
        self.assertIn("Take-Profit", strategy.Exit(self.rule).check(70, 1))
        self.assertIn("Zeitlimit", strategy.Exit(self.rule).check(5, 999))


def fake_rec(i, kind, rng):
    """Aufzeichnung eines Coins. kind: 'good' (moderater Anstieg, läuft weiter), 'spike' (Spitze, Absturz),
    'dead' (nichts), 'random' (Zufallsweg)."""
    start = 28.0
    s, mc = [], start
    for k in range(100):
        t = 1 + k * 3
        if kind == "good":
            mc = start * (1.25 if t < 12 else 1.25 + (t - 12) / 60)
        elif kind == "spike":
            mc = start * (2.2 if t < 12 else max(0.4, 2.2 - (t - 12) / 10))
        elif kind == "dead":
            mc = start * max(0.8, 1 - t / 400)
        else:
            mc = max(5.0, mc * (1 + rng.gauss(0, 0.06)))
        s.append((t, round(mc, 3), False))
    return {"t0": 1000 + i, "start": start, "s": s, "dev": {}, "sym": kind}


class TestLearn(unittest.TestCase):
    def test_simulate_costs_and_delay(self):
        s = [(t, 30.0, False) for t in range(0, 30, 3)]
        r = Rule(3, 0, 999, 999, False, False, 20, 50, 0, 0, 12)
        self.assertAlmostEqual(learn.simulate(s, 1, r, 0.02), 0.98 ** 2 - 1)   # flach = nur Gebühren

    def test_finds_real_pattern(self):
        rng = random.Random(1)
        kinds = ["good"] * 60 + ["spike"] * 70 + ["dead"] * 70
        rng.shuffle(kinds)
        rep = learn.optimize([fake_rec(i, k, rng) for i, k in enumerate(kinds)], 0.02, min_recs=150)
        self.assertTrue(rep["proven"], rep)
        r = Rule(**rep["rule"])
        self.assertLess(r.max_rise, 120)          # Spitzen (+120 %) müssen ausgeschlossen sein
        self.assertGreater(rep["test"]["avg"], 0)

    def test_random_is_not_proven(self):
        rng = random.Random(7)
        proven = sum(learn.optimize([fake_rec(i, "random", rng) for i in range(300)], 0.02, min_recs=150)["proven"]
                     for _ in range(3))
        self.assertLessEqual(proven, 1)

    def test_not_enough_data(self):
        rep = learn.optimize([], 0.02, min_recs=150)
        self.assertFalse(rep["proven"])
        self.assertIsNone(rep["rule"])


class TestSniper(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        here = os.path.dirname(__file__)
        bot.STATE_FILE, bot.REC_FILE = os.path.join(here, "_state.json"), os.path.join(here, "_rec.json.gz")
        self.cfg = Config(AUTO_TUNE=False, WATCH_SECONDS=0, MIN_RISE_PCT=0, POLL_SECONDS=0.01, MAX_OPEN=2)
        self.rpc = FakeRpc()
        self.bot = bot.Sniper(self.cfg, None, self.rpc, PaperTrader(self.cfg, 1.0))

    def tearDown(self):
        for f in (bot.STATE_FILE, bot.REC_FILE):
            if os.path.exists(f):
                os.remove(f)

    async def settle(self):
        for _ in range(5):
            await asyncio.sleep(0)

    async def test_buy_then_take_profit(self):
        await self.bot.on_launch(launch_from_msg(msg()))
        await self.settle()
        self.assertIn("MINT1", self.bot.positions)
        self.assertAlmostEqual(self.bot.trader.balance, 1.0 - 0.01 - self.cfg.PRIORITY_FEE_SOL)
        self.rpc.curve["CURVE1"] = pumped(START, 30)  # Kurs verdoppelt sich
        await self.bot.tick()
        await self.settle()
        self.assertNotIn("MINT1", self.bot.positions)
        h = self.bot.history[0]
        self.assertGreater(h["pnl"], 0)
        self.assertIn("Take-Profit", h["why"])
        self.assertEqual(self.bot.stats["wins"], 1)

    async def test_stop_loss_and_daily_limit(self):
        self.cfg.DAILY_LOSS_LIMIT_SOL = 0.005
        await self.bot.on_launch(launch_from_msg(msg()))
        await self.settle()
        self.rpc.curve["CURVE1"] = Curve(START.v_sol * 0.6, START.v_tok / 0.6)  # Absturz
        await self.bot.tick()
        await self.settle()
        self.assertLess(self.bot.history[0]["pnl"], 0)
        self.assertEqual(self.bot.why_not_buy(), "Tagesverlust-Limit erreicht")
        await self.bot.on_launch(launch_from_msg(msg(mint="MINT2", bondingCurveKey="C2")))
        await self.settle()
        self.assertNotIn("MINT2", self.bot.positions)

    async def test_max_open(self):
        for i in range(4):
            await self.bot.on_launch(launch_from_msg(msg(mint=f"M{i}", bondingCurveKey=f"C{i}")))
        await self.settle()
        self.assertEqual(len(self.bot.positions), 2)

    async def test_watch_rejects_without_rise(self):
        self.cfg.WATCH_SECONDS, self.cfg.MIN_RISE_PCT = 0.01, 10
        self.rpc.curve["CURVE1"] = pumped(START, 0.3)
        await self.bot.on_launch(launch_from_msg(msg()))
        await asyncio.sleep(0.05)
        self.assertEqual(self.bot.positions, {})
        self.assertEqual(self.bot.stats["rejected"], 1)
        self.rpc.curve["C9"] = pumped(START, 6)
        await self.bot.on_launch(launch_from_msg(msg(mint="M9", bondingCurveKey="C9")))
        await asyncio.sleep(0.05)
        self.assertIn("M9", self.bot.positions)

    async def test_no_rebuy_same_coin(self):
        await self.bot.on_launch(launch_from_msg(msg()))
        await self.settle()
        self.rpc.curve["CURVE1"] = pumped(START, 30)
        await self.bot.tick()
        await self.settle()
        await self.bot.on_launch(launch_from_msg(msg()))   # gleicher Coin taucht nochmal auf
        await self.settle()
        self.assertNotIn("MINT1", self.bot.positions)

    async def test_auto_tune_blocks_until_proven(self):
        self.cfg.AUTO_TUNE = True
        self.assertIn("Lern-Modus", self.bot.why_not_buy())
        await self.bot.on_launch(launch_from_msg(msg()))
        await self.settle()
        self.assertEqual(self.bot.positions, {})
        self.assertIn("MINT1", self.bot.tracks)             # wird aber aufgezeichnet
        self.bot.report = {"proven": True, "rule": Rule(0, 0, 500, 100, False, False, 20, 60, 0, 0, 300).to_dict()}
        self.assertIsNone(self.bot.why_not_buy())
        await self.bot.on_launch(launch_from_msg(msg(mint="M2", bondingCurveKey="C2")))
        await self.settle()
        self.assertIn("M2", self.bot.positions)

    async def test_recorder(self):
        self.cfg.TRACK_SECONDS = 0.05
        la = launch_from_msg(msg())
        await self.bot.on_launch(la)
        self.rpc.curve["CURVE1"] = pumped(START, 3)
        for _ in range(5):
            await self.bot.record_tick()
        la["t0"] -= 100                                      # Aufzeichnungszeit vorbei
        await self.bot.record_tick()
        self.assertEqual(self.bot.tracks, {})
        rec = self.bot.recordings[-1]
        self.assertGreaterEqual(len(rec["s"]), 5)
        self.assertEqual(rec["dev"].get("5"), False)         # Dev hält noch
        self.bot.save()
        b2 = bot.Sniper(self.cfg, None, self.rpc, PaperTrader(self.cfg, 1.0))
        b2.restore()
        self.assertEqual(len(b2.recordings), 1)

    async def test_dashboard_state(self):
        from aiohttp.test_utils import TestClient, TestServer
        self.cfg.APP_PASSWORD = "geheim"
        async with TestClient(TestServer(bot.make_app(self.bot))) as cl:
            self.assertEqual((await cl.get("/api/state")).status, 401)
            self.assertEqual((await cl.get("/health")).status, 200)
            auth = {"Authorization": "Basic " + base64.b64encode(b"x:geheim").decode()}
            d = await (await cl.get("/api/state", headers=auth)).json()
            self.assertEqual(d["mode"], "paper")
            self.assertNotIn("PRIVATE_KEY", d["config"])
            self.assertEqual((await cl.get("/", headers=auth)).status, 200)


if __name__ == "__main__":
    unittest.main()
