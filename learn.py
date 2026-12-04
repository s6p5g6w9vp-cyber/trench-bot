"""Lern-Modus: findet an aufgezeichneten Coins heraus, welche Regel wirklich Gewinn bringt.

Jeder neue Coin wird ~5 Min. aufgezeichnet: Market Cap alle 3 s und zu jedem Einstiegszeitpunkt
seine Handelsdaten (Käufer, Kaufdruck, Bundles, Großhalter, Dev, Smart Money). Daraus wird für jede
Ausstiegsregel EINMAL simuliert, was ein Trade gebracht hätte – mit Gebühren und Verzögerung.

Strenge, ehrliche Prüfung gegen Zufallstreffer:
  * ausgewählt wird NUR an den älteren 2/3 der Coins – und nur Regeln, die in BEIDEN Hälften
    davon im Plus sind,
  * geprüft an den neuesten 1/3, die die Regel nie gesehen hat: mind. MIN_TEST Trades und der
    Gewinn muss mind. Z_TEST Standardfehler über null liegen (≈ 98 % sicher),
  * danach muss sie im Bot noch eine Probezeit mit virtuellen Trades an echten, neuen Coins
    bestehen, bevor sie mit (Papier- oder echtem) Geld handeln darf.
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
    (0, 1, 3),              # min_smart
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
MIN_TRAIN, MIN_TEST = 40, 30
Z_TEST = 2.0
COLS = ("mc", "mid", "done", "dev_ok", "flow", "buyers", "bp", "early", "top", "smart")
NF = len(COLS)
PREP_VERSION = 2

_SL = np.array([e.sl for e in EXITS], dtype=float)[:, None]
_TP = np.array([e.tp for e in EXITS], dtype=float)[:, None]
_TR = np.array([e.trail for e in EXITS], dtype=float)[:, None]
_TS = np.array([e.trail_start for e in EXITS], dtype=float)[:, None]
_HOLD = np.array([e.hold for e in EXITS], dtype=float)[:, None]


def _at(s, t):
    for i, x in enumerate(s):
        if x[0] >= t:
            return i
    return None


def simulate(s, k, rule, cost):
    """Trade, entschieden bei Aufzeichnung k. Kauf und Verkauf je eine Aufzeichnung später
    (Verzögerung wie in echt). → Ergebnis als Anteil (0.1 = +10 %) oder None.
    (Referenz-Version – simulate_all rechnet dasselbe für alle Ausstiege auf einmal.)"""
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


def simulate_all(s, k, cost):
    """Ergebnis jeder Regel aus EXITS (Liste von Anteilen) oder None – identisch zu simulate()."""
    n = len(s)
    if k + 2 >= n:
        return None
    mc_in = s[k + 1][1]
    if mc_in <= 0:
        return None
    t_in = s[k + 1][0]
    arr = np.asarray([(x[0], x[1], 1.0 if x[2] else 0.0) for x in s[k + 2:]], dtype=float)
    T, M, D = arr[:, 0], arr[:, 1], arr[:, 2]
    f = (1 - cost) ** 2
    pnl = M / mc_in * f - 1
    pct = pnl * 100
    peak = np.maximum.accumulate(np.maximum(pct, 0.0))
    drop = (1 - (1 + pct / 100) / (1 + peak / 100)) * 100
    hit = (pct >= _TP) | (pct <= -_SL) | ((T - t_in) >= _HOLD) | ((_TR > 0) & (peak >= _TS) & (drop >= _TR))
    L = len(T)
    done_idx = int(np.argmax(D > 0)) if D.any() else L
    first = np.where(hit.any(1), hit.argmax(1), L)
    all_m = np.asarray([x[1] for x in s], dtype=float)
    out = np.empty(len(EXITS))
    for i, j in enumerate(first):
        if done_idx <= j and done_idx < L:
            out[i] = pnl[done_idx]
        elif j < L:
            out[i] = all_m[min(k + 2 + j + 1, n - 1)] / mc_in * f - 1
        else:
            out[i] = all_m[-1] / mc_in * f - 1
    return out


def prepare(rec, cost):
    """Merkmale + Ergebnis jeder Ausstiegsregel pro Einstiegszeitpunkt (einmal je Aufzeichnung)."""
    if rec.get("pc") == round(cost, 6) and rec.get("pv") == PREP_VERSION and "p" in rec:
        return
    s, out = rec["s"], {}
    for a in AGES:
        k = _at(s, a)
        if k is None or k + 2 >= len(s):
            continue
        res = simulate_all(s, k, cost)
        if res is None:
            continue
        mid = _at(s, a / 2)
        f = (rec.get("f") or {}).get(str(a)) or NO_FLOW
        dev_ok = not (f.get("dev_sold") or any(v for x, v in (rec.get("dev") or {}).items() if float(x) <= s[k][0]))
        out[str(a)] = [s[k][1], s[mid][1] if mid is not None else 0.0, 1.0 if s[k][2] else 0.0, 1.0 if dev_ok else 0.0,
                       float(f["flow"]), float(f["buyers"]), float(f["bp"]), float(f["early"]), float(f["top"]),
                       float(f.get("smart", 0))] + [round(float(r), 4) for r in res]
    rec["p"], rec["pc"], rec["pv"] = out, round(cost, 6), PREP_VERSION


def entry_mask(r, start, X):
    """Vektor-Version von strategy.entry (muss identisch entscheiden – siehe Tests)."""
    mc, mid, done, dev_ok, flow, buyers, bp, early, top, smart = (X[:, i] for i in range(NF))
    rise = (mc / start - 1) * 100
    ok = (done == 0) & (mc <= r.max_mc) & (rise <= r.max_rise)
    if r.age > 0:
        ok &= rise >= r.min_rise
    if r.trend:
        ok &= ~((mid > 0) & (mc <= mid))
    if r.dev:
        ok &= dev_ok == 1
    if r.min_buyers or r.min_bp or r.clean or r.min_smart:
        ok &= flow == 1
    ok &= (buyers >= r.min_buyers) & (bp >= r.min_bp) & (smart >= r.min_smart)
    if r.clean:
        ok &= (early <= CLEAN_EARLY) & (top <= CLEAN_TOP)
    return ok


class _Masks:
    """Alle Teilbedingungen einer Einstiegszeit einmal vorberechnet – entry_mask ist dann nur noch UND-Verknüpfen."""

    def __init__(self, a, start, X):
        mc, mid, done, dev_ok, flow, buyers, bp, early, top, smart = (np.ascontiguousarray(X[:, i]) for i in range(NF))
        rise = (mc / start - 1) * 100
        self.base = done == 0
        self.mc = {v: mc <= v for v in {g[2] for g in ENTRY_GRID}}
        self.max_rise = {v: rise <= v for v in {g[1] for g in ENTRY_GRID}}
        ones = np.ones(len(mc), dtype=bool)
        self.min_rise = {v: (rise >= v) if a > 0 else ones for v in {g[0] for g in ENTRY_GRID}}
        self.trend = ~((mid > 0) & (mc <= mid))
        self.dev = dev_ok == 1
        self.flow = flow == 1
        self.buyers = {v: buyers >= v for v in {g[5] for g in ENTRY_GRID}}
        self.bp = {v: bp >= v for v in {g[6] for g in ENTRY_GRID}}
        self.smart = {v: smart >= v for v in {g[8] for g in ENTRY_GRID}}
        self.clean = (early <= CLEAN_EARLY) & (top <= CLEAN_TOP)

    def mask(self, g):
        min_rise, max_rise, max_mc, dev, trend, min_buyers, min_bp, clean, min_smart = g
        ok = self.base & self.mc[max_mc] & self.max_rise[max_rise] & self.min_rise[min_rise]
        if trend:
            ok &= self.trend
        if dev:
            ok &= self.dev
        if min_buyers or min_bp or clean or min_smart:
            ok &= self.flow
        if min_buyers:
            ok &= self.buyers[min_buyers]
        if min_bp:
            ok &= self.bp[min_bp]
        if min_smart:
            ok &= self.smart[min_smart]
        if clean:
            ok &= self.clean
        return ok


def _stats(p):
    p = np.asarray(p, dtype=float)
    if not len(p):
        return {"n": 0, "avg": 0.0, "win": 0, "se": 0.0}
    se = float(p.std(ddof=1) / math.sqrt(len(p))) if len(p) > 1 else 0.0
    return {"n": int(len(p)), "avg": round(float(p.mean()) * 100, 1), "win": round(float((p > 0).mean()) * 100),
            "se": round(se * 100, 1)}


def _grid_rule(a, g, e=None):
    *head, smart = g
    if e is None:
        return Rule(a, *head, 0, 0, 0, 0, 0, smart)
    return Rule(a, *head, e.sl, e.tp, e.trail, e.trail_start, e.hold, smart)


def optimize(recs, cost, min_recs=300, banned=(), min_train=MIN_TRAIN, min_test=MIN_TEST, z=Z_TEST):
    """banned: gesperrte Einstiege (Rule.entry_key()) – auch alte volle Schlüssel werden erkannt."""
    t_start = time.time()
    recs = sorted((r for r in recs if len(r.get("s", ())) >= 5), key=lambda r: r["t0"])
    rep = {"t": time.time(), "recs": len(recs), "need": min_recs, "tested": N_RULES, "rule": None, "text": None,
           "train": None, "test": None, "proven": False, "top": [], "why": "", "candidates": 0}
    if len(recs) < min_recs:
        rep["why"] = f"sammle Daten ({len(recs)}/{min_recs})"
        return rep
    for r in recs:
        prepare(r, cost)
    n = len(recs)
    cut, half = int(n * 2 / 3), int(n / 3)
    banned = set(banned)
    cands = []
    data = {}
    for a in AGES:
        rows = [(i, r["start"], r["p"][str(a)]) for i, r in enumerate(recs) if str(a) in r.get("p", {})]
        if not rows:
            continue
        idx = np.array([x[0] for x in rows])
        start = np.array([x[1] for x in rows], dtype=float)
        M = np.array([x[2] for x in rows], dtype=float)
        X, R = M[:, :NF], M[:, NF:]
        data[a] = (idx, start, X, R)
        train, first = idx < cut, idx < half
        second = train & ~first
        R2 = R * R
        masks = _Masks(a, start, X)
        for g in ENTRY_GRID:
            m = masks.mask(g)
            tm = m & train
            nt = int(tm.sum())
            if nt < min_train:
                continue
            m1, m2 = m & first, m & second
            n1, n2 = int(m1.sum()), int(m2.sum())
            if n1 < 10 or n2 < 10:
                continue
            w = tm.astype(float)
            s1, s2 = m1.astype(float) @ R, m2.astype(float) @ R
            tot = s1 + s2
            mean = tot / nt
            var = np.maximum((w @ R2 - nt * mean * mean) / (nt - 1), 0.0)
            se = np.sqrt(var / nt)
            # Stabilität: in beiden Hälften des Trainings im Plus
            ok = (s1 > 0) & (s2 > 0) & (mean > 0)
            if not ok.any():
                continue
            sc = mean - se
            for ei in np.nonzero(ok)[0]:
                cands.append((float(sc[ei]), a, g, int(ei)))
    rep["candidates"] = len(cands)
    if not cands:
        rep["why"] = "keine Regel ist im Training stabil im Plus"
        rep["secs"] = round(time.time() - t_start, 1)
        return rep
    cands.sort(key=lambda x: -x[0])
    picked = []
    for _sc, a, g, ei in cands:
        rule = _grid_rule(a, g, EXITS[ei])
        if rule.entry_key() not in banned and rule.key() not in banned:
            picked.append((rule, a, ei))
        if len(picked) >= 5:
            break
    if not picked:
        rep["why"] = "alle guten Regeln sind wegen Verlusten gesperrt"
        rep["secs"] = round(time.time() - t_start, 1)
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
    proven = te["n"] >= min_test and te["avg"] > 0 and te["avg"] > z * te["se"]
    why = "" if proven else (f"Test: nur {te['n']} Trades (mind. {min_test})" if te["n"] < min_test
                             else f"Test an neuen Coins: Ø {te['avg']:+.1f} % ± {te['se']:.1f} – nicht sicher im Plus")
    rep.update(rule=best[0].to_dict(), text=best[0].text(), train=tr, test=te, proven=proven, why=why,
               secs=round(time.time() - t_start, 1))
    return rep
