"""Lern-Modus: findet an aufgezeichneten Coins heraus, welche Regel wirklich Gewinn bringt.

Jeder neue Coin wird ~5 Min. aufgezeichnet: Market Cap alle 3 s und zu jedem Einstiegszeitpunkt
seine Handelsdaten (Käufer, Kaufdruck, Bundles, Großhalter, Dev). Daraus wird für jede
Ausstiegsregel EINMAL simuliert, was ein Trade gebracht hätte – mit Gebühren und Verzögerung.

Strenge, ehrliche Prüfung gegen Zufallstreffer:
  * ausgewählt wird NUR an den älteren 2/3 der Coins – und nur Regeln, die in BEIDEN Hälften
    davon im Plus sind,
  * geprüft an den neuesten 1/3, die die Regel nie gesehen hat: mind. MIN_TEST Trades und
    der Gewinn muss größer sein als seine Schwankung (Standardfehler).
"""
import itertools
import math
import time

import numpy as np

from strategy import CLEAN_EARLY, CLEAN_TOP, NO_FLOW, Exit, Rule

AGES = (10, 20, 30, 60)
ENTRY_GRID = list(itertools.product(
    (0, 20, 50),            # min_rise
    (100, 300),             # max_rise
    (60, 120),              # max_mc
    (False, True),          # dev
    (False, True),          # trend
    (0, 8, 15, 30),         # min_buyers
    (0.0, 0.6, 0.7),        # min_bp
    (False, True),          # clean
))
EXIT_GRID = list(itertools.product(
    (15, 25, 40),           # sl
    (30, 60, 120),          # tp
    (0, 10, 20),            # trail
    (60, 180),              # hold
))
TRAIL_START = 15
EXITS = [Rule(0, 0, 0, 0, False, False, 0, 0.0, False, sl, tp, tr, TRAIL_START, h) for sl, tp, tr, h in EXIT_GRID]
N_RULES = len(AGES) * len(ENTRY_GRID) * len(EXIT_GRID)
MIN_TRAIN, MIN_TEST = 40, 25
COLS = ("mc", "mid", "done", "dev_ok", "flow", "buyers", "bp", "early", "top")


def _at(s, t):
    for i, x in enumerate(s):
        if x[0] >= t:
            return i
    return None


def simulate(s, k, rule, cost):
    """Trade, entschieden bei Aufzeichnung k. Kauf und Verkauf je eine Aufzeichnung später
    (Verzögerung wie in echt). → Ergebnis als Anteil (0.1 = +10 %) oder None."""
    if k + 1 >= len(s):
        return None
    t_in, mc_in = s[k + 1][0], s[k + 1][1]
    if mc_in <= 0:
        return None
    ex = Exit(rule)

    def pnl(mc):
        return mc / mc_in * (1 - cost) ** 2 - 1

    for j in range(k + 2, len(s)):
        t, mc, done = s[j]
        if done:
            return pnl(mc)
        if ex.check(pnl(mc) * 100, t - t_in):
            return pnl(s[min(j + 1, len(s) - 1)][1])
    return pnl(s[-1][1])


def prepare(rec, cost):
    """Merkmale + Ergebnis jeder Ausstiegsregel pro Einstiegszeitpunkt (einmal je Aufzeichnung)."""
    if rec.get("pc") == round(cost, 6) and "p" in rec:
        return
    s, out = rec["s"], {}
    for a in AGES:
        k = _at(s, a)
        if k is None or k + 2 >= len(s):
            continue
        res = [simulate(s, k, e, cost) for e in EXITS]
        if any(r is None for r in res):
            continue
        mid = _at(s, a / 2)
        f = (rec.get("f") or {}).get(str(a)) or NO_FLOW
        dev_ok = not (f.get("dev_sold") or any(v for x, v in (rec.get("dev") or {}).items() if float(x) <= s[k][0]))
        out[str(a)] = [s[k][1], s[mid][1] if mid is not None else 0.0, 1.0 if s[k][2] else 0.0, 1.0 if dev_ok else 0.0,
                       float(f["flow"]), float(f["buyers"]), float(f["bp"]), float(f["early"]), float(f["top"])] \
            + [round(r, 4) for r in res]
    rec["p"], rec["pc"] = out, round(cost, 6)


def entry_mask(r, start, X):
    """Vektor-Version von strategy.entry (muss identisch entscheiden – siehe Tests)."""
    mc, mid, done, dev_ok, flow, buyers, bp, early, top = (X[:, i] for i in range(9))
    rise = (mc / start - 1) * 100
    ok = (done == 0) & (mc <= r.max_mc) & (rise <= r.max_rise)
    if r.age > 0:
        ok &= rise >= r.min_rise
    if r.trend:
        ok &= ~((mid > 0) & (mc <= mid))
    if r.dev:
        ok &= dev_ok == 1
    if r.min_buyers or r.min_bp or r.clean:
        ok &= flow == 1
    ok &= (buyers >= r.min_buyers) & (bp >= r.min_bp)
    if r.clean:
        ok &= (early <= CLEAN_EARLY) & (top <= CLEAN_TOP)
    return ok


def _stats(p):
    p = np.asarray(p, dtype=float)
    if not len(p):
        return {"n": 0, "avg": 0.0, "win": 0, "se": 0.0}
    se = float(p.std(ddof=1) / math.sqrt(len(p))) if len(p) > 1 else 0.0
    return {"n": int(len(p)), "avg": round(float(p.mean()) * 100, 1), "win": round(float((p > 0).mean()) * 100),
            "se": round(se * 100, 1)}


def optimize(recs, cost, min_recs=300, banned=(), min_train=MIN_TRAIN, min_test=MIN_TEST):
    t_start = time.time()
    recs = sorted((r for r in recs if len(r.get("s", ())) >= 5), key=lambda r: r["t0"])
    rep = {"t": time.time(), "recs": len(recs), "need": min_recs, "tested": N_RULES, "rule": None, "text": None,
           "train": None, "test": None, "proven": False, "top": [], "why": ""}
    if len(recs) < min_recs:
        rep["why"] = f"sammle Daten ({len(recs)}/{min_recs})"
        return rep
    for r in recs:
        prepare(r, cost)
    n = len(recs)
    cut, half = int(n * 2 / 3), int(n / 3)
    banned = set(banned)
    cands = []                                     # (score, rule, maske, R, start, idx)
    data = {}
    for a in AGES:
        rows = [(i, r["start"], r["p"][str(a)]) for i, r in enumerate(recs) if str(a) in r.get("p", {})]
        if not rows:
            continue
        idx = np.array([x[0] for x in rows])
        start = np.array([x[1] for x in rows], dtype=float)
        M = np.array([x[2] for x in rows], dtype=float)
        X, R = M[:, :9], M[:, 9:]
        data[a] = (idx, start, X, R)
        train, first = idx < cut, idx < half
        for g in ENTRY_GRID:
            r0 = Rule(a, *g, 0, 0, 0, 0, 0)
            m = entry_mask(r0, start, X)
            tm = m & train
            nt = int(tm.sum())
            if nt < min_train:
                continue
            Rt = R[tm]
            mean = Rt.mean(0)
            se = Rt.std(0, ddof=1) / math.sqrt(nt)
            # Stabilität: in beiden Hälften des Trainings im Plus
            f1, f2 = R[m & first], R[m & train & ~first]
            if len(f1) < 10 or len(f2) < 10:
                continue
            ok = (f1.mean(0) > 0) & (f2.mean(0) > 0) & (mean > 0)
            sc = mean - se
            for ei in np.nonzero(ok)[0]:
                cands.append((float(sc[ei]), a, g, int(ei)))
    if not cands:
        rep["why"] = "keine Regel ist im Training stabil im Plus"
        rep["secs"] = round(time.time() - t_start, 1)
        return rep
    cands.sort(key=lambda x: -x[0])
    picked = []
    for _sc, a, g, ei in cands:
        e = EXITS[ei]
        rule = Rule(a, *g, e.sl, e.tp, e.trail, e.trail_start, e.hold)
        if rule.key() not in banned:
            picked.append((rule, a, ei))
        if len(picked) >= 5:
            break
    if not picked:
        rep["why"] = "alle guten Regeln sind wegen Verlusten im Papierhandel gesperrt"
        return rep

    def evaluate(c):
        rule, a, ei = c
        idx, start, X, R = data[a]
        m = entry_mask(rule, start, X)
        return _stats(R[m & (idx < cut), ei]), _stats(R[m & (idx >= cut), ei])

    for c in picked:
        tr, te = evaluate(c)
        rep["top"].append({"rule": c[0].text(), "train": tr, "test": te})
    best = picked[0]                               # ausgewählt NUR nach Training
    tr, te = evaluate(best)
    proven = te["n"] >= min_test and te["avg"] > 0 and te["avg"] > te["se"]
    why = "" if proven else (f"Test: nur {te['n']} Trades (mind. {min_test})" if te["n"] < min_test
                             else f"Test an neuen Coins: Ø {te['avg']:+.1f} % ± {te['se']:.1f} – nicht sicher im Plus")
    rep.update(rule=best[0].to_dict(), text=best[0].text(), train=tr, test=te, proven=proven, why=why,
               candidates=len(cands), secs=round(time.time() - t_start, 1))
    return rep
