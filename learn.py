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
import base64
import itertools
import math
import time

import numpy as np

from strategy import CLEAN_EARLY, CLEAN_TOP, LATE_AGE, LATE_MIN_MC, NO_FLOW, Exit, Rule

EARLY_AGES = (2, 5, 10, 20, 30, 60)  # 2 und 5 s = Sofort-Snipe (so schnell, wie der Bot wirklich ist)
LATE_AGES = (120, 300, 600)          # später Einstieg: Geschwindigkeit egal – hier ist ein Gratis-Bot nicht im Nachteil
AGES = EARLY_AGES + LATE_AGES
LATENCY = 2.0                        # Kauf/Verkauf landen so viele Sekunden nach der Entscheidung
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
# Späte Einstiege: Coins sind dann schon größer → andere Grenzen
ENTRY_GRID_LATE = list(itertools.product(
    (0, 100, 200),          # min_rise (seit Start)
    (500, 1500),            # max_rise
    (150, 400),             # max_mc
    (False, True),          # dev
    (False, True),          # trend
    (0, 30, 60),            # min_buyers
    (0.0, 0.55, 0.65),      # min_bp
    (False, True),          # clean
    (0, 1, 3),              # min_smart
))


def grid_for(a):
    return ENTRY_GRID_LATE if a >= 120 else ENTRY_GRID


EXIT_GRID = list(itertools.product(
    (15, 25, 40),           # sl
    (30, 60, 120),          # tp
    (0, 10, 20),            # trail
    (60, 180, 600),         # hold (600 s nur bei späten Einstiegen – frühe Coins werden nur 5 Min. aufgezeichnet)
))
TRAIL_START = 15
EXITS = [Rule(0, 0, 0, 0, False, False, 0, 0.0, False, sl, tp, tr, TRAIL_START, h) for sl, tp, tr, h in EXIT_GRID]
MAX_HOLD = {a: (180 if a < 120 else 600) for a in AGES}
N_RULES = sum(len(grid_for(a)) * sum(1 for e in EXITS if e.hold <= MAX_HOLD[a]) for a in AGES)
MIN_TRAIN, MIN_TEST = 40, 30
HUNT_SHARE = 0.03                    # Papier-Jagd-Regel muss bei mind. 3 % der Coins kaufen
Z_TEST = 2.0
COLS = ("mc", "mid", "done", "dev_ok", "flow", "buyers", "bp", "early", "top", "smart")
NF = len(COLS)
PREP_VERSION = 4

_SL = np.array([e.sl for e in EXITS], dtype=float)[:, None]
_TP = np.array([e.tp for e in EXITS], dtype=float)[:, None]
_TR = np.array([e.trail for e in EXITS], dtype=float)[:, None]
_TS = np.array([e.trail_start for e in EXITS], dtype=float)[:, None]
_HOLD = np.array([e.hold for e in EXITS], dtype=float)[:, None]


def pack_path(pts):
    """Trade-Kurse kompakt: Zeit in 1/100 s (uint16) + Market Cap relativ zum ersten Kurs (float16, ±0,05 %),
    base64 – so passen 6000 Aufzeichnungen in RAM und in den Gratis-Key-Value."""
    if not pts:
        return ""
    base = pts[0][1] or 1.0
    t = np.clip(np.round(np.array([p[0] for p in pts]) * 20), 0, 65535).astype("<u2")
    m = (np.array([p[1] for p in pts]) / base).astype("<f2")
    return "g%r|" % round(base, 4) + base64.b64encode(t.tobytes() + m.tobytes()).decode()


def unpack_path(tp):
    if not tp:
        return []
    if isinstance(tp, str):
        head, data = tp[1:].split("|", 1)
        base, raw = float(head), base64.b64decode(data)
        n = len(raw) // 4
        t = np.frombuffer(raw[:2 * n], "<u2") / (20.0 if tp[0] == "g" else 100.0)
        m = np.frombuffer(raw[2 * n:], "<f2").astype(float) * base
        return list(zip(t.tolist(), m.tolist()))
    return tp


def path_of(rec):
    """Kursverlauf: RPC-Abfragen (alle 3 s) + jeder einzelne Trade aus dem Handelsstrom, nach Zeit sortiert."""
    s = rec["s"]
    tp = unpack_path(rec.get("tp"))
    if not tp:
        return [(x[0], x[1], bool(x[2])) for x in s]
    pts = [(x[0], x[1], bool(x[2])) for x in s] + [(x[0], x[1], False) for x in tp]
    pts.sort(key=lambda x: x[0])
    return pts


def _first_at(path, t):
    """Index des ersten Punkts mit Zeit ≥ t (oder None)."""
    for i, x in enumerate(path):
        if x[0] >= t:
            return i
    return None


def _last_before(path, t):
    """Index des letzten Punkts mit Zeit ≤ t (oder None) – was der Bot zu diesem Zeitpunkt wissen KANN."""
    k = None
    for i, x in enumerate(path):
        if x[0] > t:
            break
        k = i
    return k


def simulate(path, t_dec, rule, cost, lat=LATENCY):
    """Trade, entschieden zum Zeitpunkt t_dec. Kauf zum ersten Kurs ≥ t_dec + lat, Ausstieg wird bei JEDEM Punkt
    geprüft, Verkauf zum ersten Kurs ≥ Auslösung + lat (Verzögerung wie in echt). → Anteil (0.1 = +10 %) oder None.
    (Referenz-Version – simulate_all rechnet dasselbe für alle Ausstiege auf einmal.)"""
    i = _first_at(path, t_dec + lat)
    if i is None or i + 1 >= len(path):
        return None
    t_in, mc_in = path[i][0], path[i][1]
    if mc_in <= 0:
        return None
    ex = Exit(rule)

    def pnl(mc):
        return mc / mc_in * (1 - cost) ** 2 - 1

    for j in range(i + 1, len(path)):
        t, mc, done = path[j]
        if done:
            return pnl(mc)
        if ex.check(pnl(mc) * 100, t - t_in):
            k = _first_at(path, t + lat)
            return pnl(path[k if k is not None else len(path) - 1][1])
    return pnl(path[-1][1])


def simulate_all(T, M, D, t_dec, cost, lat=LATENCY):
    """Ergebnis jeder Regel aus EXITS (Array von Anteilen) oder None – identisch zu simulate()."""
    n = len(T)
    i = int(np.searchsorted(T, t_dec + lat, "left"))
    if i + 1 >= n or M[i] <= 0:
        return None
    t_in, mc_in = T[i], M[i]
    f = (1 - cost) ** 2
    Tj, Mj, Dj = T[i + 1:], M[i + 1:], D[i + 1:]
    pnl = Mj / mc_in * f - 1
    pct = pnl * 100
    peak = np.maximum.accumulate(np.maximum(pct, 0.0))
    drop = (1 - (1 + pct / 100) / (1 + peak / 100)) * 100
    hit = (pct >= _TP) | (pct <= -_SL) | ((Tj - t_in) >= _HOLD) | ((_TR > 0) & (peak >= _TS) & (drop >= _TR))
    L = len(Tj)
    done_idx = int(np.argmax(Dj > 0)) if Dj.any() else L
    first = np.where(hit.any(1), hit.argmax(1), L)
    sell = np.minimum(np.searchsorted(T, Tj[np.minimum(first, L - 1)] + lat, "left"), n - 1)
    out = np.where(first < L, M[sell] / mc_in * f - 1, M[-1] / mc_in * f - 1)
    if done_idx < L:
        out = np.where(first >= done_idx, pnl[done_idx], out)
    return out


def prepare(rec, cost, lat=LATENCY):
    """Merkmale + Ergebnis jeder Ausstiegsregel pro Einstiegszeitpunkt (einmal je Aufzeichnung)."""
    key = (round(cost, 6), round(lat, 3))
    if rec.get("pc") == list(key) and rec.get("pv") == PREP_VERSION and "p" in rec:
        return
    path = path_of(rec)
    out = {}
    if path:
        T = np.array([x[0] for x in path], dtype=float)
        M = np.array([x[1] for x in path], dtype=float)
        D = np.array([1.0 if x[2] else 0.0 for x in path])
        for a in AGES:
            k = int(np.searchsorted(T, a, "right")) - 1        # letzter bekannter Kurs bei der Entscheidung
            if k < 0 or T[-1] < a:
                continue
            res = simulate_all(T, M, D, float(a), cost, lat)
            if res is None:
                continue
            mid = int(np.searchsorted(T, a / 2, "right")) - 1
            f = (rec.get("f") or {}).get(str(a)) or NO_FLOW
            dev_ok = not (f.get("dev_sold") or any(v for x, v in (rec.get("dev") or {}).items() if float(x) <= a))
            out[str(a)] = [float(M[k]), float(M[mid]) if mid >= 0 else 0.0, 1.0 if D[:k + 1].any() else 0.0,
                           1.0 if dev_ok else 0.0, float(f["flow"]), float(f["buyers"]), float(f["bp"]),
                           float(f["early"]), float(f["top"]), float(f.get("smart", 0))] \
                + [round(float(r), 4) for r in res]
    rec["p"], rec["pc"], rec["pv"] = out, list(key), PREP_VERSION


def entry_mask(r, start, X):
    """Vektor-Version von strategy.entry (muss identisch entscheiden – siehe Tests)."""
    mc, mid, done, dev_ok, flow, buyers, bp, early, top, smart = (X[:, i] for i in range(NF))
    rise = (mc / start - 1) * 100
    ok = (done == 0) & (mc <= r.max_mc) & (rise <= r.max_rise)
    if r.age >= LATE_AGE:
        ok &= mc >= LATE_MIN_MC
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
        G = grid_for(a)
        self.base = (done == 0) & ((mc >= LATE_MIN_MC) if a >= LATE_AGE else True)
        self.mc = {v: mc <= v for v in {g[2] for g in G}}
        self.max_rise = {v: rise <= v for v in {g[1] for g in G}}
        ones = np.ones(len(mc), dtype=bool)
        self.min_rise = {v: (rise >= v) if a > 0 else ones for v in {g[0] for g in G}}
        self.trend = ~((mid > 0) & (mc <= mid))
        self.dev = dev_ok == 1
        self.flow = flow == 1
        self.buyers = {v: buyers >= v for v in {g[5] for g in G}}
        self.bp = {v: bp >= v for v in {g[6] for g in G}}
        self.smart = {v: smart >= v for v in {g[8] for g in G}}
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


def optimize(recs, cost, min_recs=300, banned=(), min_train=MIN_TRAIN, min_test=MIN_TEST, z=Z_TEST, lat=LATENCY):
    """banned: gesperrte Einstiege (Rule.entry_key()) – auch alte volle Schlüssel werden erkannt."""
    t_start = time.time()
    recs = sorted((r for r in recs if len(r.get("s", ())) >= 5), key=lambda r: r["t0"])
    rep = {"t": time.time(), "recs": len(recs), "need": min_recs, "tested": N_RULES, "rule": None, "text": None,
           "train": None, "test": None, "proven": False, "top": [], "why": "", "candidates": 0}
    if len(recs) < min_recs:
        rep["why"] = f"sammle Daten ({len(recs)}/{min_recs})"
        return rep
    for r in recs:
        prepare(r, cost, lat)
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
        hold_ok = _HOLD[:, 0] <= MAX_HOLD[a]
        for g in grid_for(a):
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
            ok = (s1 > 0) & (s2 > 0) & (mean > 0) & hold_ok
            if not ok.any():
                continue
            sc = mean - se
            for ei in np.nonzero(ok)[0]:
                cands.append((float(sc[ei]), a, g, int(ei), nt))
    rep["candidates"] = len(cands)
    if not cands:
        rep["why"] = "keine Regel ist im Training stabil im Plus"
        rep["secs"] = round(time.time() - t_start, 1)
        return rep
    cands.sort(key=lambda x: -x[0])
    picked = []
    for _sc, a, g, ei, _nt in cands:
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
    rep.update(rule=best[0].to_dict(), text=best[0].text(), train=tr, test=te, proven=proven, why=why)
    # Für die Papier-Jagd: beste Regel, die auch OFT kauft (mind. 3 % der Coins), damit man etwas sieht
    need = max(min_train, int(cut * HUNT_SHARE))
    for _sc, a, g, ei, nt in cands:
        if nt < need:
            continue
        rule = _grid_rule(a, g, EXITS[ei])
        if rule.entry_key() in banned or rule.key() in banned:
            continue
        htr, hte = evaluate((rule, a, ei))
        rep["hunt"] = {"rule": rule.to_dict(), "text": rule.text(), "train": htr, "test": hte}
        break
    rep["secs"] = round(time.time() - t_start, 1)
    return rep
