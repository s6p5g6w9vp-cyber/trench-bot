"""Offline-Tests: simulierte Launches, Trades und Kursverläufe, kein Netzwerk nötig.  python -m unittest"""
import asyncio
import base64
import os
import random
import struct
import sys
import time
import unittest

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import bot  # noqa: E402
import learn  # noqa: E402
import strategy  # noqa: E402
from config import Config  # noqa: E402
from pump import Curve, launch_from_msg, trade_from_portal  # noqa: E402
from strategy import Flow, Rule  # noqa: E402
from stream import TRADE_DISC, MultiStream, b58, decode_trade, trades_from_logs  # noqa: E402
from store import MemoryStore  # noqa: E402
from trader import PaperTrader  # noqa: E402
from wallets import Wallets  # noqa: E402

START = Curve(30.0, 1_073_000_000.0)   # typischer pump.fun-Start (~28 SOL MC)
DEV = "DEV"


def curve_bytes(v_sol, v_tok, complete=False):
    return b"\x00" * 8 + struct.pack("<5Q", int(v_tok * 1e6), int(v_sol * 1e9), 0, 0, int(1e15)) + bytes([complete])


def pumped(curve, sol):
    k = curve.v_sol * curve.v_tok
    return Curve(curve.v_sol + sol, k / (curve.v_sol + sol))


def msg(**kw):
    m = {"txType": "create", "mint": "MINT1", "bondingCurveKey": "CURVE1", "traderPublicKey": DEV,
         "name": "Moon Dog", "symbol": "MDOG", "uri": "", "solAmount": 1.0, "initialBuy": 30_000_000,
         "vSolInBondingCurve": START.v_sol, "vTokensInBondingCurve": START.v_tok}
    m.update(kw)
    return m


def trade(mint, user, buy, sol, curve, t=None, tokens=None):
    return {"mint": mint, "user": user, "buy": buy, "sol": sol, "tokens": tokens or sol * 30_000_000,
            "mc": curve.mc, "v_sol": curve.v_sol, "v_tok": curve.v_tok, "t": t or time.time()}


def json_roundtrip(x):
    import json
    return json.loads(json.dumps(x))


def rule(**kw):
    d = dict(age=0, min_rise=0, max_rise=500, max_mc=200, dev=False, trend=False, min_buyers=0, min_bp=0.0,
             clean=False, sl=20, tp=60, trail=0, trail_start=15, hold=300)
    d.update(kw)
    return Rule(**d)


class FakeRpc:
    def __init__(self):
        self.curve = {}
        self.dev = 30_000_000
        self.calls = 0

    async def curves(self, keys):
        return {k: self.curve.get(k) for k in keys}

    async def token_balance(self, owner, mint):
        return self.dev


class FakeStream:
    ok = True
    events = 0

    def __init__(self):
        self.by_mint, self.sub_t = {}, {}

    def covered_since(self, mint):
        return self.sub_t.get(mint)


# ====================================================================== Bausteine
class TestCurveAndStream(unittest.TestCase):
    def test_decode_and_math(self):
        c = Curve.from_account(curve_bytes(30, 1_073_000_000))
        self.assertAlmostEqual(c.mc, 27.96, places=1)
        self.assertTrue(Curve.from_account(curve_bytes(85, 279_000_000, True)).complete)
        tok = c.tokens_for(1.0)
        self.assertAlmostEqual(pumped(c, 1.0).sol_for(tok), 1.0, places=6)

    def test_launch_msg(self):
        self.assertEqual(launch_from_msg(msg())["symbol"], "MDOG")
        self.assertIsNone(launch_from_msg(msg(txType="buy")))

    def test_trade_event(self):
        mint, user = bytes(range(32)), bytes(range(1, 33))
        raw = (TRADE_DISC + mint + struct.pack("<QQ", 500_000_000, 17_000_000_000_000) + b"\x01" + user
               + struct.pack("<qQQ", 1_700_000_000, 40_000_000_000, 800_000_000_000_000) + b"\x00" * 40)
        ev = decode_trade(raw)
        self.assertEqual(ev["mint"], b58(mint))
        self.assertTrue(ev["buy"])
        self.assertAlmostEqual(ev["sol"], 0.5)
        self.assertAlmostEqual(ev["mc"], 50.0)
        logs = ["Program log: Instruction: Buy", "Program data: " + base64.b64encode(raw).decode(),
                "Program data: " + base64.b64encode(b"\x01" * 140).decode()]
        self.assertEqual(len(list(trades_from_logs(logs))), 1)
        self.assertEqual(b58(b"\x00\x00\x01"), "112")

    def test_launch_from_chain_logs(self):
        from solders.pubkey import Pubkey
        from stream import CREATE_DISC, PUMP_PROGRAM, launch_from_logs
        mint_pk = Pubkey.new_unique()
        mint = bytes(mint_pk)
        curve = bytes(Pubkey.find_program_address([b"bonding-curve", mint], Pubkey.from_string(PUMP_PROGRAM))[0])
        dev = bytes(range(1, 33))

        def s_(t):
            b = t.encode()
            return struct.pack("<I", len(b)) + b
        create = (CREATE_DISC + s_("Moon Dog") + s_("MDOG") + s_("https://x/meta.json") + mint + curve + dev + dev
                  + struct.pack("<qQQQQ", 1_700_000_000, 1_073_000_000_000_000, 30_000_000_000,
                                793_100_000_000_000, 1_000_000_000_000_000) + b"\x00" * 33)
        buy = (TRADE_DISC + mint + struct.pack("<QQ", 1_000_000_000, 34_000_000_000_000) + b"\x01" + dev
               + struct.pack("<qQQ", 1_700_000_000, 31_000_000_000, 1_039_000_000_000_000) + b"\x00" * 40)
        logs = ["Program log: Instruction: Create", "Program data: " + base64.b64encode(create).decode(),
                "Program log: Instruction: Buy", "Program data: " + base64.b64encode(buy).decode()]
        la = launch_from_logs(logs)
        self.assertEqual(la["mint"], str(mint_pk))
        self.assertEqual(la["curve"], b58(curve))
        self.assertEqual((la["symbol"], la["name"], la["dev"]), ("MDOG", "Moon Dog", b58(dev)))
        self.assertAlmostEqual(la["dev_sol"], 1.0)
        self.assertAlmostEqual(la["start"].v_sol, 31.0)
        self.assertEqual(la["ts"], 1_700_000_000)
        # ohne Dev-Kauf: Startkurs aus dem CreateEvent
        la2 = launch_from_logs(logs[:2])
        self.assertAlmostEqual(la2["start"].v_sol, 30.0)
        self.assertEqual(la2["dev_sol"], 0.0)
        # falsch dekodiert (Curve passt nicht zur Mint) → lieber nichts melden
        bad = create.replace(curve, bytes(32))
        self.assertIsNone(launch_from_logs(["Program data: " + base64.b64encode(bad).decode()]))
        self.assertIsNone(launch_from_logs(["Program log: hi"]))

    def test_portal_trade(self):
        ev = trade_from_portal({"signature": "S1", "mint": "M", "traderPublicKey": "U", "txType": "sell",
                                "tokenAmount": 1000, "solAmount": 0.2, "vTokensInBondingCurve": 900_000_000,
                                "vSolInBondingCurve": 36, "marketCapSol": 40.0})
        self.assertEqual((ev["buy"], ev["sol"], ev["mc"], ev["sig"]), (False, 0.2, 40.0, "S1"))
        self.assertIsNone(trade_from_portal({"txType": "create", "mint": "M"}))
        self.assertIsNone(trade_from_portal({"txType": "buy", "mint": "M"}))

    def test_portal_without_paid_key_is_not_a_source(self):
        from pump import PortalFeed
        pf = PortalFeed(None)
        pf.ok, pf.by_mint, pf.sub_t = True, {"M": True}, {"M": 100.0}
        self.assertEqual(pf.covered_since("M"), 100.0)
        pf.handle_notice("'subscribeTokenTrade' and 'subscribeAccountTrade' methods are only available when "
                         "connecting with an API key funded with at least 0.02 SOL.")
        self.assertIsNone(pf.covered_since("M"))
        self.assertEqual(pf.by_mint, {})

    def test_multi_stream(self):
        a, b = FakeStream(), FakeStream()
        b.ok = False
        a.sub_t["M"], b.sub_t["M"] = 105.0, 101.0
        ms = MultiStream(a, b)
        self.assertTrue(ms.ok)
        self.assertEqual(ms.covered_since("M"), 101.0)
        self.assertIsNone(ms.covered_since("X"))

    def test_flow_features(self):
        f, t0 = Flow(), 1000.0
        f.add(trade("M", DEV, True, 1.0, START, t=t0 + 0.5), t0, DEV)          # Dev zählt nicht als Käufer
        for i in range(5):
            f.add(trade("M", f"S{i}", True, 0.5, START, t=t0 + 1), t0, DEV)    # 5 Sniper in den ersten 2 s
        for i in range(10):
            f.add(trade("M", f"U{i}", True, 0.2, START, t=t0 + 10), t0, DEV)
        f.add(trade("M", "U1", False, 0.5, START, t=t0 + 12), t0, DEV)
        s = f.snapshot(DEV)
        self.assertEqual(s["buyers"], 15)
        self.assertEqual(s["early"], 5)
        self.assertAlmostEqual(s["bp"], 5.5 / 6.0, places=2)
        self.assertFalse(s["dev_sold"])
        f.add(trade("M", DEV, False, 0.3, START, t=t0 + 20), t0, DEV)
        self.assertTrue(f.snapshot(DEV)["dev_sold"])


class TestStrategy(unittest.TestCase):
    def setUp(self):
        self.cfg = Config(SNIPE_ALL=False)

    def test_prefilter(self):
        self.assertIsNone(strategy.prefilter(self.cfg, launch_from_msg(msg())))
        self.assertIn("Blacklist", strategy.prefilter(self.cfg, launch_from_msg(msg(name="Rug Pull"))))
        self.assertIn("zu groß", strategy.prefilter(self.cfg, launch_from_msg(msg(solAmount=10))))

    def test_entry(self):
        r, s0 = strategy.manual_rule(self.cfg), START.mc
        self.assertIsNone(strategy.entry(r, s0, pumped(START, 5).mc))
        self.assertIn("gestiegen", strategy.entry(r, s0, pumped(START, 0.5).mc))
        self.assertIn("Market Cap", strategy.entry(r, s0, pumped(START, 40).mc))
        self.assertIn("Dev", strategy.entry(r, s0, pumped(START, 5).mc, dev_ok=False))
        self.assertIn("Spitze", strategy.entry(rule(age=10, max_rise=60), s0, pumped(START, 20).mc))
        self.assertIn("keine Handelsdaten", strategy.entry(rule(min_buyers=5), s0, 40))
        f = dict(strategy.NO_FLOW, flow=1, buyers=10, bp=0.8, early=6, top=3)
        self.assertIsNone(strategy.entry(rule(min_buyers=5, min_bp=0.7), s0, 40, f=f))
        self.assertIn("Bundle", strategy.entry(rule(clean=True), s0, 40, f=f))

    def test_exit(self):
        r = strategy.manual_rule(self.cfg)
        e = strategy.Exit(r)
        self.assertIsNone(e.check(10, 5))
        self.assertIn("Stop-Loss", e.check(-25, 6))
        e = strategy.Exit(r)
        self.assertIsNone(e.check(40, 5))
        self.assertIn("Trailing", e.check(15, 6))
        self.assertIn("Zeitlimit", strategy.Exit(r).check(5, 999))

    def test_live_and_simulation_decide_identically(self):
        rng = random.Random(5)
        rows, starts = [], []
        for _ in range(400):
            flow = rng.random() < 0.7
            rows.append([rng.uniform(15, 150), rng.choice([0.0, rng.uniform(15, 150)]), float(rng.random() < .05),
                         float(rng.random() < .8), float(flow), float(rng.randint(0, 40) if flow else 0),
                         rng.random() if flow else 0.0, float(rng.randint(0, 8) if flow else 0),
                         rng.uniform(0, 20) if flow else 0.0, float(rng.randint(0, 4) if flow else 0)])
            starts.append(rng.uniform(25, 35))
        X, start = np.array(rows), np.array(starts)
        for a in learn.AGES:                                   # schnelle Vorab-Masken = gleiche Entscheidung
            pre = learn._Masks(a, start, X)
            for g in learn.grid_for(a)[::11]:
                self.assertTrue((pre.mask(g) == learn.entry_mask(learn._grid_rule(a, g), start, X)).all())
        for _ in range(300):
            a_ = rng.choice(learn.AGES); r = learn._grid_rule(a_, rng.choice(learn.grid_for(a_)), learn.EXITS[0])
            mask = learn.entry_mask(r, start, X)
            for i, row in enumerate(rows):
                mc, mid, done, dev_ok, flow, buyers, bp, early, top, smart = row
                f = {"flow": int(flow), "buyers": buyers, "bp": bp, "early": early, "top": top, "smart": smart}
                live = strategy.entry(r, start[i], mc, bool(done), bool(dev_ok), mid or None, f) is None
                self.assertEqual(live, bool(mask[i]), (r, row))


# ====================================================================== Lernen
def fake_rec(i, kind, rng, buyers=None):
    """kind: 'good' (läuft weiter), 'dump' (gleicher Kurs bis 10 s, dann Absturz), 'random'."""
    start, s, mc = 28.0, [], 28.0
    for k in range(100):
        t = 1 + k * 3
        if kind == "good":
            mc = start * (1.3 if t < 12 else 1.3 + (t - 12) / 50)
        elif kind == "dump":
            mc = start * (1.3 if t < 12 else max(0.3, 1.3 - (t - 12) / 8))
        else:
            mc = max(5.0, mc * (1 + rng.gauss(0, 0.06)))
        s.append((t, round(mc, 3), False))
    b = buyers if buyers is not None else rng.randint(0, 40)
    f = {str(a): {"flow": 1, "buyers": b, "bp": 0.7, "early": 1, "top": 3.0, "sells": 2, "dev_sold": False}
         for a in learn.AGES}
    return {"t0": 1000 + i, "start": start, "s": s, "dev": {}, "f": f, "sym": kind}


class TestLearn(unittest.TestCase):
    def test_simulate_costs_and_delay(self):
        s = [(t, 30.0, False) for t in range(0, 30, 3)]
        self.assertAlmostEqual(learn.simulate(s, 1, rule(hold=12), 0.02), 0.98 ** 2 - 1)
        # Verzögerung: Kauf erst 2 s nach der Entscheidung → der Sprung bei 4 s ist schon eingepreist
        s = [(0, 30.0, False), (2, 30.0, False), (4, 60.0, False), (6, 60.0, False), (8, 30.0, False)]
        self.assertAlmostEqual(learn.simulate(s, 0, rule(tp=50, sl=40, hold=100), 0.0, lat=0), 1.0)   # ohne Verzögerung: +100 %
        self.assertAlmostEqual(learn.simulate(s, 0, rule(tp=50, sl=40, hold=100), 0.0, lat=3), -0.5)  # mit: Kauf 60, Verkauf 30

    def test_trade_path_packing(self):
        pts = [(0.5, 30.123), (1.25, 31.5), (2.0, 29.0)]
        back = learn.unpack_path(learn.pack_path(pts))
        self.assertEqual([x[0] for x in back], [0.5, 1.25, 2.0])
        self.assertTrue(np.allclose([x[1] for x in back], [30.123, 31.5, 29.0], rtol=1e-3))
        path = learn.path_of({"s": [(1.0, 30.0, False), (3.0, 29.0, True)], "tp": learn.pack_path(pts)})
        self.assertEqual([x[0] for x in path], [0.5, 1.0, 1.25, 2.0, 3.0])

    def test_finds_pattern_only_visible_in_trades(self):
        # Kursverlauf bis zum Einstieg ist identisch – nur die Zahl der Käufer verrät den Gewinner
        rng = random.Random(1)
        recs = []
        for i in range(450):
            good = rng.random() < 0.4
            recs.append(fake_rec(i, "good" if good else "dump", rng,
                                 buyers=rng.randint(20, 40) if good else rng.randint(0, 12)))
        rep = learn.optimize(recs, 0.02, min_recs=300)
        self.assertTrue(rep["proven"], rep)
        self.assertGreaterEqual(Rule(**rep["rule"]).min_buyers, 15)
        self.assertGreater(rep["test"]["avg"], 0)

    def test_random_is_not_proven(self):
        for seed in (7, 8, 9):
            rng = random.Random(seed)
            rep = learn.optimize([fake_rec(i, "random", rng) for i in range(450)], 0.02, min_recs=300)
            self.assertFalse(rep["proven"], (seed, rep.get("text"), rep.get("test")))

    def test_banned_rule_is_skipped(self):
        rng = random.Random(1)
        recs = [fake_rec(i, "good" if i % 5 < 2 else "dump", rng, buyers=30 if i % 5 < 2 else 3) for i in range(450)]
        first = learn.optimize(recs, 0.02, min_recs=300)
        r1 = Rule(**first["rule"])
        second = learn.optimize(recs, 0.02, min_recs=300, banned=[r1.entry_key()])
        self.assertNotEqual(first["rule"], second["rule"])
        if second["rule"]:                                     # ganzer Einstieg gesperrt, nicht nur der Ausstieg
            self.assertNotEqual(Rule(**second["rule"]).entry_key(), r1.entry_key())

    def test_vector_simulation_matches_reference(self):
        rng = random.Random(3)
        for _ in range(150):
            s, mc, t = [], 30.0, 0.0
            for _i in range(rng.randint(5, 100)):
                t += 3 + rng.random()
                mc = max(1.0, mc * (1 + rng.gauss(0, 0.12)))
                s.append((round(t, 1), round(mc, 3), rng.random() < 0.01))
            T = np.array([x[0] for x in s]); M = np.array([x[1] for x in s])
            D = np.array([1.0 if x[2] else 0.0 for x in s])
            for lat in (0.0, 2.0):
                for k in range(len(s) - 2):
                    t_dec = s[k][0] - 0.5
                    ref = [learn.simulate(s, t_dec, e, 0.02, lat) for e in learn.EXITS]
                    got = learn.simulate_all(T, M, D, t_dec, 0.02, lat)
                    if ref[0] is None:
                        self.assertIsNone(got)
                    else:
                        self.assertTrue(np.allclose(got, ref, atol=1e-9))

    def test_not_enough_data(self):
        rep = learn.optimize([], 0.02, min_recs=300)
        self.assertFalse(rep["proven"])
        self.assertIsNone(rep["rule"])


# ====================================================================== Bot
class TestSniper(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.cfg = Config(AUTO_TUNE=False, SNIPE_ALL=False, WATCH_SECONDS=0, MIN_RISE_PCT=0, POLL_SECONDS=0.01, MAX_OPEN=2, LATENCY_S=0)
        self.rpc = FakeRpc()
        self.stream = FakeStream()
        self.store = MemoryStore()
        self.bot = bot.Sniper(self.cfg, None, self.rpc, PaperTrader(self.cfg, 1.0), self.stream, store=self.store)

    async def settle(self):
        for _ in range(5):
            await asyncio.sleep(0)

    async def test_buy_then_take_profit(self):
        await self.bot.on_launch(launch_from_msg(msg()))
        await self.settle()
        self.assertIn("MINT1", self.bot.positions)
        self.rpc.curve["CURVE1"] = pumped(START, 30)
        await self.bot.tick()
        await self.settle()
        self.assertNotIn("MINT1", self.bot.positions)
        self.assertIn("Take-Profit", self.bot.history[0]["why"])
        self.assertEqual(self.bot.coin_ix["MINT1"]["kind"], "buy")

    async def test_snipe_all_buys_every_coin_and_sells_fast(self):
        self.cfg.SNIPE_ALL, self.cfg.AUTO_TUNE, self.cfg.SNIPE_HOLD = True, True, 0
        for i in range(5):                                        # mehr als MAX_OPEN=2: Spielgeld ohne Limit
            await self.bot.on_launch(launch_from_msg(msg(mint=f"S{i}", bondingCurveKey=f"SC{i}", symbol=f"S{i}",
                                                         name=f"Snipe{i}")))
        await self.settle()
        self.assertEqual(len(self.bot.positions), 5)
        self.assertEqual(self.bot.view()["learn"]["mode"], "snipe")
        self.assertEqual(len(self.bot.tracks), 0)                 # nichts aufzeichnen → nichts bremst den Kauf
        for i in range(5):
            self.rpc.curve[f"SC{i}"] = START
        await self.bot.tick()                                     # Haltedauer 0 s → sofort verkaufen
        await self.settle()
        self.assertEqual(len(self.bot.positions), 0)
        self.assertEqual(self.bot.stats["trades"], 5)
        self.assertFalse(self.bot.banned)                          # Notbremse sperrt den Sofort-Sniper nicht

    async def test_launch_from_two_sources_only_once(self):
        la = launch_from_msg(msg())
        chain = dict(la, src="chain", ts=int(time.time()) - 1)
        await self.bot.new_launch(chain)                         # Blockchain war schneller
        await self.bot.new_launch(dict(la))                      # PumpPortal kommt später → ignoriert
        await self.settle()
        self.assertEqual(self.bot.stats["seen"], 1)
        self.assertEqual(self.bot.first, {"chain": 1, "portal": 0})
        self.assertIn("MINT1", self.bot.positions)

    async def test_snipe_sells_fast_like_a_sniper(self):
        self.cfg.SNIPE_ALL, self.cfg.SNIPE_HOLD = True, 999
        for m in ("A", "B", "C"):
            await self.bot.on_launch(launch_from_msg(msg(mint=m, bondingCurveKey="C" + m, symbol=m, name=m)))
        await self.settle()
        self.assertEqual(len(self.bot.positions), 3)
        # A: Dev verkauft → sofort raus, egal wie der Kurs steht
        await self.bot.on_trade(trade("A", DEV, False, 0.2, pumped(START, 0.3)))
        # B: steigt auf ca. +10 %, fällt dann > 4 % unters Hoch → Gewinn sichern
        await self.bot.on_trade(trade("B", "X", True, 1.0, pumped(START, 1.8)))
        self.assertIn("B", self.bot.positions)
        await self.bot.on_trade(trade("B", "Y", False, 0.3, pumped(START, 1.0)))
        # C: kleiner Verlust −10 % → Stop-Loss (−8 %), kein −40 %
        await self.bot.on_trade(trade("C", "Z", False, 0.4, Curve(START.v_sol * 0.93, START.v_tok / 0.93)))
        await self.settle()
        whys = {h["symbol"]: h["why"] for h in self.bot.history}
        self.assertIn("Dev verkauft", whys["A"])
        self.assertIn("Trailing", whys["B"])
        self.assertGreater([h for h in self.bot.history if h["symbol"] == "B"][0]["pnl"], 0)
        self.assertIn("Stop-Loss", whys["C"])
        self.assertFalse(self.bot.positions)

    async def test_today_resets_at_midnight_even_without_buying(self):
        self.bot.day, self.bot.day_pnl, self.bot.day_n = "2000-01-01", -0.5, {"trades": 9, "wins": 1}
        v = self.bot.view()
        self.assertEqual((v["day_pnl"], v["today"]), (0.0, {"trades": 0, "wins": 0}))

    async def test_snipe_all_live_keeps_limits(self):
        self.cfg.SNIPE_ALL = True
        self.bot.trader.live = True
        for i in range(4):
            self.bot.positions[f"X{i}"] = type("P", (), {"virtual": False})()
        self.assertEqual(self.bot.why_not_buy(), "max. offene Trades")

    async def test_instant_stop_loss_on_trade(self):
        await self.bot.on_launch(launch_from_msg(msg()))
        await self.settle()
        crash = Curve(START.v_sol * 0.6, START.v_tok / 0.6)
        await self.bot.on_trade(trade("MINT1", "X", False, 3.0, crash))   # kein Warten auf die Kursabfrage
        await self.settle()
        self.assertNotIn("MINT1", self.bot.positions)
        self.assertIn("Stop-Loss", self.bot.history[0]["why"])

    async def test_daily_limit_and_max_open(self):
        for i in range(4):
            await self.bot.on_launch(launch_from_msg(msg(mint=f"M{i}", bondingCurveKey=f"C{i}", symbol=f"S{i}",
                                                         name=f"N{i}")))
        await self.settle()
        self.assertEqual(len(self.bot.positions), 2)
        self.cfg.DAILY_LOSS_LIMIT_SOL = 0.001
        self.bot.day_pnl = -0.002
        self.assertEqual(self.bot.why_not_buy(), "Tagesverlust-Limit erreicht")

    async def test_no_rebuy_and_no_copycat(self):
        await self.bot.on_launch(launch_from_msg(msg()))
        await self.settle()
        self.rpc.curve["CURVE1"] = pumped(START, 30)
        await self.bot.tick()
        await self.settle()
        await self.bot.on_launch(launch_from_msg(msg()))                          # gleicher Coin
        await self.bot.on_launch(launch_from_msg(msg(mint="M2", bondingCurveKey="C2", name="MOON-DOG")))  # Nachahmer
        await self.settle()
        self.assertEqual(self.bot.positions, {})
        await self.bot.on_launch(launch_from_msg(msg(mint="M3", bondingCurveKey="C3", name="Other", symbol="OTH")))
        await self.settle()
        self.assertIn("M3", self.bot.positions)

    async def test_flow_rule_uses_stream(self):
        self.cfg.MIN_BUYERS = 5
        la = launch_from_msg(msg())
        await self.bot.on_launch(la)
        await self.settle()
        self.assertEqual(self.bot.positions, {})                                  # keine Handelsdaten → kein Kauf
        la2 = launch_from_msg(msg(mint="M2", bondingCurveKey="C2", symbol="B", name="B"))
        self.cfg.WATCH_SECONDS = 1
        await self.bot.on_launch(la2)
        self.stream.sub_t["M2"] = la2["t0"] + 0.5
        for i in range(6):
            await self.bot.on_trade(trade("M2", f"U{i}", True, 0.3, START))
        self.rpc.curve["C2"] = pumped(START, 3)
        await asyncio.sleep(1.1)
        self.assertIn("M2", self.bot.positions)

    async def test_auto_tune_blocks_until_proven_and_guard(self):
        self.cfg.AUTO_TUNE = True
        self.assertIn("Lern-Modus", self.bot.why_not_buy())
        await self.bot.on_launch(launch_from_msg(msg()))
        await self.settle()
        self.assertEqual(self.bot.positions, {})
        self.assertIn("MINT1", self.bot.tracks)
        r = rule()
        self.bot.report = {"proven": True, "rule": r.to_dict()}
        self.assertIsNone(self.bot.why_not_buy())
        self.bot.confirmed[r.key()] = time.time()                                 # Probezeit schon bestanden
        self.assertEqual(self.bot.rule_state()[1], "live")
        for i in range(self.cfg.GUARD_TRADES + 3):                                # Regel verliert im Papierhandel
            self.bot.guard(r.key(), r.entry_key(), -0.1)
        self.assertIsNone(self.bot.rule())
        self.assertIn("Lern-Modus", self.bot.why_not_buy())
        self.assertEqual(sum("Notbremse" in e["text"] for e in self.bot.events), 1)   # nur EINMAL gesperrt
        # gleicher Einstieg mit anderem Ausstieg bleibt gesperrt
        self.bot.report = {"proven": True, "rule": rule(tp=120).to_dict()}
        self.assertIsNone(self.bot.rule())

    async def test_probation_virtual_then_real(self):
        self.cfg.AUTO_TUNE, self.cfg.PROBE_TRADES = True, 3
        self.bot.report = {"proven": True, "rule": rule(tp=50).to_dict()}
        self.assertEqual(self.bot.rule_state()[1], "probe")
        for i in range(3):
            m, c = f"P{i}", f"PC{i}"
            await self.bot.on_launch(launch_from_msg(msg(mint=m, bondingCurveKey=c, symbol=f"P{i}", name=f"P{i}")))
            await self.settle()
            self.assertTrue(self.bot.positions[m].virtual)
            self.assertEqual(self.bot.trader.balance, 1.0)                       # Probe kostet nichts
            self.rpc.curve[c] = pumped(START, 30)
            await self.bot.tick()
            await self.settle()
        self.assertEqual(self.bot.rule_state()[1], "live")
        self.assertEqual(self.bot.stats["trades"], 0)
        self.assertEqual(self.bot.probe_stats["trades"], 3)
        await self.bot.on_launch(launch_from_msg(msg(mint="R1", bondingCurveKey="RC1", symbol="R", name="R")))
        await self.settle()
        self.assertFalse(self.bot.positions["R1"].virtual)
        self.assertLess(self.bot.trader.balance, 1.0)

    async def test_failed_probation_bans_entry(self):
        self.cfg.AUTO_TUNE, self.cfg.PROBE_TRADES = True, 2
        r = rule(sl=20)
        self.bot.report = {"proven": True, "rule": r.to_dict()}
        for i in range(2):
            m, c = f"P{i}", f"PC{i}"
            await self.bot.on_launch(launch_from_msg(msg(mint=m, bondingCurveKey=c, symbol=f"P{i}", name=f"P{i}")))
            await self.settle()
            await self.bot.on_trade(trade(m, "X", False, 3.0, Curve(START.v_sol * 0.6, START.v_tok / 0.6)))
            await self.settle()
        self.assertIsNone(self.bot.rule())
        self.assertIn(r.entry_key(), self.bot.banned)
        self.assertEqual(self.bot.stats["trades"], 0)

    async def test_recording_learns_smart_wallets_no_copy_buys(self):
        self.cfg.TRACK_SECONDS = 0.05
        self.cfg.AUTO_TUNE = True                                # keine bewiesene Regel → kein Kauf
        for i in range(3):
            la = launch_from_msg(msg(mint=f"H{i}", bondingCurveKey=f"HC{i}", symbol=f"H{i}", name=f"H{i}"))
            await self.bot.on_launch(la)
            self.stream.sub_t[la["mint"]] = la["t0"]
            await self.bot.on_trade(trade(la["mint"], "PRO", True, 0.5, START, t=la["t0"] + 1))
            tr = self.bot.tracks[la["mint"]]
            tr["s"] = [(t, 28.0 * (1 + t / 20), False) for t in range(0, 300, 3)]
            la["t0"] -= 1300
            self.stream.sub_t[la["mint"]] -= 1300
            self.rpc.curve[f"HC{i}"] = pumped(START, 40)
            await self.bot.record_tick()
        self.assertTrue(self.bot.wallets.is_smart("PRO"))
        self.assertFalse(self.bot.wallets.is_smart("NOBODY"))
        # eine Smart-Wallet kauft → Bot kauft NICHT mit (nur noch Sniper nach Regel)
        la = launch_from_msg(msg(mint="R1", bondingCurveKey="RC1", symbol="R", name="R"))
        await self.bot.on_launch(la)
        self.rpc.curve["RC1"] = START
        await self.bot.on_trade(trade("R1", "PRO", True, 0.5, START))
        await self.settle()
        self.assertNotIn("R1", self.bot.positions)
        self.assertNotIn("copy", self.bot.view())

    async def test_smart_money_wallets(self):
        w = Wallets()
        for i in range(4):                                       # Wallet "PRO" gewinnt bei 4 Coins
            f = Flow()
            f.add(trade("M", "PRO", True, 0.5, START, t=1), 0, DEV)
            f.add(trade("M", "PRO", False, 0.9, START, t=5, tokens=1), 0, DEV)
            f.add(trade("M", "NOOB", True, 0.5, START, t=6), 0, DEV)
            w.learn(f, final_mc=1.0)                             # NOOB-Tokens am Ende fast nichts wert
        self.assertTrue(w.is_smart("PRO"))
        self.assertFalse(w.is_smart("NOOB"))
        f = Flow()
        f.add(trade("N", "PRO", True, 0.3, START, t=1), 0, DEV)
        f.add(trade("N", "NOOB", True, 0.3, START, t=1), 0, DEV)
        self.assertEqual(f.snapshot(DEV, w.is_smart)["smart"], 1)
        self.assertIn("Smart-Money", strategy.entry(rule(min_smart=2), START.mc, START.mc,
                                                    f=f.snapshot(DEV, w.is_smart)))
        w2 = Wallets()
        w2.load(json_roundtrip(w.dump()))
        self.assertTrue(w2.is_smart("PRO"))

    async def test_survivors_tracked_longer_for_late_entries(self):
        self.cfg.TRACK_SECONDS, self.cfg.LATE_SECONDS, self.cfg.LATE_EVERY = 300, 1200, 0
        big, small = launch_from_msg(msg()), launch_from_msg(msg(mint="M2", bondingCurveKey="C2", symbol="S", name="S"))
        for la in (big, small):
            await self.bot.on_launch(la)
            la["t0"] -= 310
        self.rpc.curve["CURVE1"] = pumped(START, 60)            # überlebt mit hoher Market Cap
        self.rpc.curve["C2"] = START                            # klein geblieben
        for _ in range(5):
            await self.bot.record_tick()
        self.assertIn("MINT1", self.bot.tracks)                 # wird weiter beobachtet
        self.assertNotIn("M2", self.bot.tracks)                 # fertig nach 5 Min.
        self.assertTrue(self.bot.tracks["MINT1"].get("late"))
        big["t0"] -= 1000
        await self.bot.record_tick()
        self.assertNotIn("MINT1", self.bot.tracks)
        self.assertGreater(self.bot.recordings[-1]["s"][-1][0], 1000)   # Aufzeichnung reicht bis über 15 Min.
        # später Einstieg nur für Coins, die noch beobachtet werden
        r = rule(age=600, max_rise=5000, max_mc=500)
        self.assertIn("zu klein", strategy.entry(r, 28.0, 40.0))
        self.assertIsNone(strategy.entry(r, 28.0, 90.0))

    async def test_paper_hunt_trades_unproven_rule_on_paper_only(self):
        self.cfg.AUTO_TUNE = True
        self.bot.report = {"proven": False, "rule": rule().to_dict(), "why": "Test: nur 6 Trades (mind. 30)"}
        self.assertEqual(self.bot.rule_state()[1], "hunt")
        await self.bot.on_launch(launch_from_msg(msg()))
        await self.settle()
        self.assertFalse(self.bot.positions["MINT1"].virtual)   # echter Papier-Trade mit Spielgeld
        self.assertLess(self.bot.trader.balance, 1.0)
        self.cfg.PAPER_HUNT = False
        self.assertEqual(self.bot.rule_state(), (None, None))
        self.cfg.PAPER_HUNT = True
        self.bot.trader.live = True                             # mit echtem Geld: nie unbewiesen kaufen
        self.assertEqual(self.bot.rule_state(), (None, None))
        self.bot.trader.live = False

    async def test_decision_reads_price_from_stream_not_rpc(self):
        calls = []
        orig = self.rpc.curves

        async def counting(keys):
            calls.append(keys)
            return await orig(keys)
        self.rpc.curves = counting
        self.cfg.WATCH_SECONDS = 1
        la = launch_from_msg(msg())
        await self.bot.on_launch(la)
        self.stream.sub_t["MINT1"] = la["t0"] + 0.5
        await self.bot.on_trade(trade("MINT1", "U1", True, 1.0, pumped(START, 1)))
        self.rpc.curve["CURVE1"] = pumped(START, 50)          # RPC hätte einen anderen Kurs
        await asyncio.sleep(1.1)
        self.assertIn("MINT1", self.bot.positions)
        self.assertEqual(calls, [])                           # kein RPC-Umweg vor dem Kauf
        self.assertAlmostEqual(self.bot.positions["MINT1"].entry_mc, pumped(START, 1).mc, places=3)
        # ohne lückenlosen Handelsstrom: weiterhin per RPC
        la2 = launch_from_msg(msg(mint="M2", bondingCurveKey="C2", symbol="B", name="B"))
        self.rpc.curve["C2"] = pumped(START, 2)
        await self.bot.on_launch(la2)
        await asyncio.sleep(1.1)
        self.assertEqual(calls, [["C2"]])
        self.assertIn("M2", self.bot.positions)

    async def test_measured_speed_sets_simulation_delay(self):
        self.cfg.LATENCY_S = 2.0
        self.assertEqual(self.bot.lat(), 2.0)                 # noch nichts gemessen → eingestellter Wert
        block = int(time.time()) - 5
        for i in range(60):                                   # Trades kommen 0,4 s nach dem Block an
            ev = trade("X", f"U{i}", True, 0.1, START, t=block + 0.9)   # Blockzeit hat nur ganze Sekunden
            await self.bot.on_trade(dict(ev, ts=block, sig=f"s{i}"))
        for _ in range(6):
            self.bot.speed.add_rpc(0.3)
            self.bot.speed.add_pp(0.3)
        det, ex = self.bot.speed.parts()
        self.assertAlmostEqual(det, 0.4, places=3)
        self.assertAlmostEqual(ex, 0.3 + 0.15 + 0.3 + 0.8, places=3)
        self.assertEqual(self.bot.lat(), 2.0)                 # 1,95 s → vorsichtig auf 2,0 aufgerundet
        for _ in range(100):
            self.bot.speed.add_rpc(0.02)
            self.bot.speed.add_pp(0.02)
        self.assertEqual(self.bot.lat(), 1.5)                 # schnellerer Server → kürzere Verzögerung
        self.cfg.LATENCY_AUTO = False
        self.assertEqual(self.bot.lat(), 2.0)
        self.assertIn("speed", self.bot.view())

    async def test_same_trade_from_two_sources_counts_once(self):
        la = launch_from_msg(msg())
        await self.bot.on_launch(la)
        self.stream.sub_t["MINT1"] = la["t0"]
        t = trade("MINT1", "U1", True, 0.5, START)
        await self.bot.on_trade(dict(t, sig="A"))
        await self.bot.on_trade(dict(t, sig="A"))         # gleicher Trade über die zweite Quelle
        await self.bot.on_trade(dict(t, sig="B"))
        self.assertEqual(self.bot.tracks["MINT1"]["flow"].buys, 2)

    async def test_recorder_with_features(self):
        self.cfg.TRACK_SECONDS = 0.05
        la = launch_from_msg(msg())
        await self.bot.on_launch(la)
        self.stream.sub_t["MINT1"] = la["t0"] + 1
        for i in range(8):
            await self.bot.on_trade(trade("MINT1", f"U{i}", True, 0.2, START))
        self.rpc.curve["CURVE1"] = pumped(START, 3)
        for _ in range(5):
            await self.bot.record_tick()
        la["t0"] -= 1300
        self.stream.sub_t["MINT1"] -= 1300
        await self.bot.snapshots("MINT1")                       # alle Zeitpunkte vorbei → Daten sofort eingefroren
        await self.bot.record_tick()
        self.assertEqual(self.bot.tracks, {})
        rec = self.bot.recordings[-1]
        self.assertEqual(rec["f"]["10"]["buyers"], 8)
        self.assertEqual(rec["f"]["2"]["buyers"], 8)
        self.assertTrue(learn.unpack_path(rec["tp"]))           # trade-genauer Kursverlauf gespeichert
        self.assertEqual(rec["dev"], {})                         # Strom deckt ab → keine RPC-Dev-Abfrage nötig
        self.assertEqual(self.bot.wallets.coins, 1)               # Käufer-Ergebnisse fürs Smart Money verbucht
        self.bot.change_setting("BUY_SOL", "0.05")
        self.bot.tg_chat = "777"
        await self.bot.flush()
        cfg2 = Config(SNIPE_ALL=False)
        b2 = bot.Sniper(cfg2, None, self.rpc, PaperTrader(cfg2, 1.0), store=self.store)
        await b2.restore()
        self.assertEqual(len(b2.recordings), 1)
        self.assertNotIn("p", b2.recordings[0])                 # Rechen-Cache wird nicht gespeichert
        self.assertEqual(cfg2.BUY_SOL, 0.05)                    # Einstellung überlebt den Neustart
        self.assertEqual(b2.tg_chat, "777")                     # Telegram-Chat auch

    async def test_telegram_detects_chat_and_answers_status(self):
        sent = []

        class Resp:
            def __init__(self, d): self.d = d
            async def json(self, content_type=None): return self.d
            async def __aenter__(self): return self
            async def __aexit__(self, *a): pass

        updates = [{"ok": True, "result": [{"update_id": 1, "message": {"chat": {"id": 42}, "text": "/start"}}]},
                   {"ok": True, "result": [{"update_id": 2, "message": {"chat": {"id": 42}, "text": "/status"}},
                                           {"update_id": 3, "message": {"chat": {"id": 99}, "text": "/status"}}]}]
        test = self

        class Sess:
            def get(self, url, params=None, timeout=None):
                if not updates:
                    test.bot.stop.set()
                    return Resp({"ok": True, "result": []})
                return Resp(updates.pop(0))

            def post(self, url, json=None, timeout=None):
                if url.endswith("/sendMessage"):
                    sent.append(json)
                return Resp({"ok": True})

        self.cfg.TELEGRAM_TOKEN = "T"
        self.bot.s = Sess()
        await asyncio.wait_for(self.bot.telegram_loop(), 2)
        self.assertEqual(self.bot.tg_chat, "42")
        self.assertIn("Verbunden", sent[0]["text"])
        self.assertIn("Meme Sniper", sent[1]["text"])
        self.assertEqual([m["chat_id"] for m in sent], ["42", "42"])        # fremder Chat bekommt nichts

    async def test_app(self):
        from aiohttp.test_utils import TestClient, TestServer
        self.cfg.APP_PASSWORD = "geheim"
        async with TestClient(TestServer(bot.make_app(self.bot))) as cl:
            self.assertEqual((await cl.get("/api/state")).status, 401)
            self.assertEqual((await cl.get("/")).status, 200)                      # App-Seite lädt, zeigt Login
            self.assertEqual((await cl.post("/api/login", json={"password": "falsch"})).status, 403)
            r = await cl.post("/api/login", json={"password": "geheim"})
            self.assertEqual(r.status, 200)
            tok = (await r.json())["token"]
            self.assertIn("Max-Age", r.headers["Set-Cookie"])                      # bleibt angemeldet
            self.assertEqual((await cl.get("/api/state")).status, 200)             # per Cookie
            cl.session.cookie_jar.clear()
            self.assertEqual((await cl.get("/api/state")).status, 401)
            self.assertEqual((await cl.get("/api/state", headers={"X-Token": tok})).status, 200)
            self.assertEqual((await cl.get("/health")).status, 200)
            self.assertEqual((await cl.get("/icon-192.png")).status, 200)          # Icons ohne Passwort
            self.assertEqual((await cl.get("/manifest.webmanifest")).status, 200)
            auth = {"Authorization": "Basic " + base64.b64encode(b"x:geheim").decode()}
            d = await (await cl.get("/api/state", headers=auth)).json()
            self.assertEqual(d["mode"], "paper")
            self.assertNotIn("PRIVATE_KEY", str(d))
            self.assertEqual((await cl.get("/", headers=auth)).status, 200)
            r = await cl.post("/api/settings", json={"name": "BUY_SOL", "value": "0.02"}, headers=auth)
            self.assertEqual(r.status, 200)
            self.assertEqual(self.cfg.BUY_SOL, 0.02)
            r = await cl.post("/api/settings", json={"name": "PRIVATE_KEY", "value": "x"}, headers=auth)
            self.assertEqual(r.status, 400)
            s = await (await cl.get("/api/settings", headers=auth)).json()
            self.assertTrue(any(x["name"] == "AUTO_TUNE" for x in s))
            self.bot.trader.balance = 0.5
            self.assertEqual((await cl.post("/api/reset", headers=auth)).status, 200)
            self.assertEqual(self.bot.trader.balance, 1.0)


    async def test_move_to_new_server(self):
        import aiohttp
        from aiohttp.test_utils import TestServer
        self.cfg.APP_PASSWORD = "geheim"
        self.bot.recordings.append({"t0": 1.0, "start": 28.0, "s": [(1, 28.0, False)] * 5, "dev": {}, "f": {}, "sym": "A"})
        self.bot.tg_chat = "555"
        srv = TestServer(bot.make_app(self.bot))
        await srv.start_server()
        try:
            new_store = MemoryStore()
            cfg2 = Config(APP_PASSWORD="geheim", MIGRATE_FROM=str(srv.make_url("/")))
            async with aiohttp.ClientSession() as s:
                async with s.get(srv.make_url("/api/export")) as r:
                    self.assertEqual(r.status, 401)                   # ohne Passwort gibt es nichts
                await bot.migrate(s, cfg2, new_store)
            b2 = bot.Sniper(cfg2, None, self.rpc, PaperTrader(cfg2, 1.0), store=new_store)
            await b2.restore()
            self.assertEqual(len(b2.recordings), 1)
            self.assertEqual(b2.tg_chat, "555")
        finally:
            await srv.close()

class TestLiveTraderSpeed(unittest.IsolatedAsyncioTestCase):
    def _trader(self, answers, calls):
        from trader import LiveTrader

        class Resp:
            def __init__(self, status, body):
                self.status, self.body = status, body

            async def __aenter__(self):
                return self

            async def __aexit__(self, *a):
                return False

            async def read(self):
                return self.body

        class S:
            def post(self, url, **kw):
                calls.append(url)
                return Resp(*answers.pop(0))

        class R:
            url = "x"

            async def sol_balance(self, _o):
                return 1.0

            async def confirmed(self, _sig):
                return True

        t = LiveTrader.__new__(LiveTrader)
        t.cfg, t.s, t.rpc, t.pubkey, t.balance, t._bg, t.speed = Config(), S(), R(), "PUB", 1.0, set(), None
        t.api_key, t.senders = "KEY", [R()]
        return t

    async def test_lightning_one_call(self):
        calls = []
        t = self._trader([(200, b'{"signature": "LSIG", "errors": []}')], calls)
        sig, before = await t._trade("buy", "MINT", 0.05, True, "pump")
        self.assertEqual((sig, before), ("LSIG", 1.0))
        self.assertEqual(calls, ["https://pumpportal.fun/api/trade"])

    async def test_lightning_rejected_falls_back_but_never_double_buys(self):
        calls = []
        t = self._trader([(400, b'{"errors": ["bad"]}')], calls)
        used = []

        async def build(*_a):
            used.append("local")
            raise RuntimeError("lokal")
        t._build = build
        with self.assertRaises(RuntimeError):
            await t._trade("buy", "MINT", 0.05, True, "pump")
        self.assertEqual(used, ["local"])                         # abgelehnt → lokaler Weg versucht
        t2 = self._trader([(200, b"???")], [])
        t2._build = build
        with self.assertRaises(RuntimeError):                     # unklar → kein zweiter Kauf
            await t2._trade("buy", "MINT", 0.05, True, "pump")
        self.assertEqual(used, ["local"])

    async def test_sends_to_all_rpcs_first_answer_wins(self):
        from solders.hash import Hash
        from solders.keypair import Keypair
        from solders.message import MessageV0
        from solders.system_program import TransferParams, transfer
        from solders.transaction import VersionedTransaction
        from trader import LiveTrader

        kp = Keypair()
        ix = transfer(TransferParams(from_pubkey=kp.pubkey(), to_pubkey=Keypair().pubkey(), lamports=1))
        raw = bytes(VersionedTransaction(MessageV0.try_compile(kp.pubkey(), [ix], [], Hash.default()), [kp]))
        order = []

        class R:
            def __init__(self, name, delay, fail=False):
                self.name, self.delay, self.fail, self.url = name, delay, fail, name

            async def send(self, tx):
                await asyncio.sleep(self.delay)
                order.append(self.name)
                if self.fail:
                    raise RuntimeError("abgelehnt")
                return "SIG"

            async def sol_balance(self, _owner):
                order.append("balance")
                return 1.0

            async def confirmed(self, sig):
                return True

        main = R("helius", 0.05)
        t = LiveTrader.__new__(LiveTrader)
        t.cfg, t.kp, t.pubkey, t.balance, t.rpc, t._bg = Config(), kp, str(kp.pubkey()), 0.5, main, set()
        t.senders = [main, R("public", 0.0, fail=True), R("extra", 0.01)]
        from speed import Speed
        t.speed = Speed()

        async def build(*_a):
            await asyncio.sleep(0.02)
            order.append("build")
            return raw
        t._build = build
        sig, before = await t._trade("buy", "MINT", 0.05, True, "pump")
        self.assertEqual((sig, before), ("SIG", 1.0))
        self.assertLess(order.index("balance"), order.index("build"))   # Guthaben parallel, nicht vorher extra
        self.assertEqual(order[-1], "extra")                            # schnellster Erfolg zählt sofort
        self.assertEqual(len(t.speed.live), 1)
        self.assertLess(t.speed.live[0], 0.05)
        await asyncio.sleep(0.06)                                       # langsamer RPC läuft im Hintergrund aus
        self.assertEqual(t._bg, set())

    def test_send_urls(self):
        c = Config(HELIUS_API_KEY="k", SEND_URLS="https://a.example, https://a.example")
        self.assertEqual(len(c.send_urls), 3)
        self.assertIn("https://api.mainnet-beta.solana.com", c.send_urls)
        self.assertNotIn("SEND_URLS", c.public())


if __name__ == "__main__":
    unittest.main()
