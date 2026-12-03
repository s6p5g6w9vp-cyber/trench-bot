"""Lern-Modus: findet an aufgezeichneten Coins heraus, welche Regel wirklich Gewinn bringt.

Jeder neue Coin wird ~5 Min. aufgezeichnet (Market Cap alle paar Sekunden, Dev hält/verkauft).
Danach werden tausende Regeln simuliert – mit Gebühren und Verzögerung beim Kauf/Verkauf.
Ehrliche Prüfung (Walk-Forward): Die Regel wird NUR auf den älteren 2/3 der Coins ausgewählt
und dann an den neuesten 1/3 geprüft, die sie nie gesehen hat. Nur wenn sie auch dort im Plus
ist, darf der Bot damit kaufen.
"""
import itertools
import time

from strategy import Exit, Rule, entry

AGES = (5, 10, 20, 30, 60)
ENTRY_GRID = list(itertools.product(
    (0, 10, 25, 50),        # min_rise
    (60, 150, 400),         # max_rise
    (40, 60, 80),           # max_mc
    (False, True),          # dev
    (False, True),          # trend
))
EXIT_GRID = list(itertools.product(
    (15, 25, 40),           # sl
    (40, 80, 150),          # tp
    (0, 15, 25),            # trail
    (90, 300),              # hold
))
TRAIL_START = 20
N_RULES = len(AGES) * len(ENTRY_GRID) * len(EXIT_GRID)


def _at(s, t):
    """Index der ersten Aufzeichnung ab Zeitpunkt t (oder None)."""
    for i, x in enumerate(s):
        if x[0] >= t:
            return i
    return None


def dev_sold(rec, age):
    return any(sold for a, sold in rec.get("dev", {}).items() if float(a) <= age)


def simulate(s, k, rule, cost_pct):
    """Trade, entschieden bei Aufzeichnung k. Kauf und Verkauf jeweils eine Aufzeichnung später
    (Verzögerung wie in echt). → Ergebnis als Anteil (0.1 = +10 %) oder None."""
    if k + 1 >= len(s):
        return None
    t_in, mc_in = s[k + 1][0], s[k + 1][1]
    if mc_in <= 0:
        return None
    ex = Exit(rule)

    def pnl(mc):
        return mc / mc_in * (1 - cost_pct) ** 2 - 1

    for j in range(k + 2, len(s)):
        t, mc, done = s[j]
        if done:                                   # migriert – Verkauf zum letzten Kurs
            return pnl(mc)
        if ex.check(pnl(mc) * 100, t - t_in):
            return pnl(s[min(j + 1, len(s) - 1)][1])
    return pnl(s[-1][1])


def _stats(p):
    if not p:
        return {"n": 0, "avg": 0.0, "win": 0, "sum": 0.0}
    return {"n": len(p), "avg": round(sum(p) / len(p) * 100, 1),
            "win": round(sum(1 for x in p if x > 0) / len(p) * 100), "sum": round(sum(p) * 100, 1)}


def optimize(recs, cost_pct, min_recs=150, min_train=20, min_test=8):
    """recs: abgeschlossene Aufzeichnungen. → Bericht (dict) mit bester Regel und ob sie sich bewährt hat."""
    t_start = time.time()
    recs = sorted((r for r in recs if len(r.get("s", ())) >= 5), key=lambda r: r["t0"])
    rep = {"t": time.time(), "recs": len(recs), "need": min_recs, "tested": N_RULES, "rule": None,
           "text": None, "train": None, "test": None, "proven": False, "top": []}
    if len(recs) < min_recs:
        return rep
    cut = int(len(recs) * 2 / 3)
    exits = [Rule(0, 0, 0, 0, False, False, sl, tp, tr, TRAIL_START, h) for sl, tp, tr, h in EXIT_GRID]

    # Pro Coin und Einstiegszeit: Merkmale + Ergebnis jeder Ausstiegsregel (einmal berechnet)
    cache = {a: [] for a in AGES}                 # a -> [(train?, mc, rise_ok-Daten, [ergebnis je exit])]
    for idx, rec in enumerate(recs):
        s = rec["s"]
        for a in AGES:
            k = _at(s, a)
            if k is None or k + 2 >= len(s):
                continue
            mid = _at(s, a / 2)
            res = [simulate(s, k, e, cost_pct) for e in exits]
            cache[a].append((idx < cut, rec["start"], s[k][1], s[k][2], not dev_sold(rec, s[k][0]),
                             s[mid][1] if mid is not None else None, res))

    scored = []
    for a in AGES:
        rows = cache[a]
        for mn, mx, mmc, dev, trend in ENTRY_GRID:
            r0 = Rule(a, mn, mx, mmc, dev, trend, 0, 0, 0, 0, 0)
            ok = [row for row in rows if entry(r0, row[1], row[2], row[3], row[4], row[5]) is None]
            tr = [row for row in ok if row[0]]
            if len(tr) < min_train:
                continue
            for ei, e in enumerate(exits):
                p = [row[6][ei] for row in tr if row[6][ei] is not None]
                if len(p) < min_train:
                    continue
                m = sum(p) / len(p)
                # Glückstreffer bei kleinen Stichproben abwerten
                scored.append((m - 0.25 / len(p) ** 0.5, a, (mn, mx, mmc, dev, trend), ei, p, ok))
    if not scored:
        return rep
    scored.sort(key=lambda x: -x[0])

    def rule_of(x):
        e = exits[x[3]]
        return Rule(x[1], *x[2], e.sl, e.tp, e.trail, e.trail_start, e.hold)

    def test_of(x):
        return [row[6][x[3]] for row in x[5] if not row[0] and row[6][x[3]] is not None]

    for x in scored[:5]:
        rep["top"].append({"rule": rule_of(x).text(), "train": _stats(x[4]), "test": _stats(test_of(x))})
    best = scored[0]                               # ausgewählt NUR nach Training
    r, train, test = rule_of(best), _stats(best[4]), _stats(test_of(best))
    rep.update(rule=r.to_dict(), text=r.text(), train=train, test=test,
               proven=train["avg"] > 0 and test["n"] >= min_test and test["avg"] > 0,
               secs=round(time.time() - t_start, 1))
    return rep
