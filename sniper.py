"""Selbst-optimierender Sniper.

Jeder Coin wird ab Launch live analysiert (Trade-Stream). Bei 5/10/20/30 s gibt es eine
Momentaufnahme. Der Optimierer testet tausende Regel-Kombinationen (Einstiegszeitpunkt,
Mindest-Käufer, Kaufdruck, max. Market Cap, Dev-Kauf, Rug-Filter, Trailing-Stop) an allen
aufgezeichneten Coins – trainiert auf den älteren 2/3, geprüft auf dem neuesten 1/3.
Die beste Regel übernimmt der Sniper automatisch.
"""
import itertools
import time
from dataclasses import asdict, dataclass

import lab

AGES = (5, 10, 20, 30)


def exit_params(trail):
    return {"name": f"Gewinn sichern (−{trail:g} % vom Hoch)", "sl": trail, "tp1": 1e9, "tp1f": 0,
            "tp2": 1e9, "tp2f": 0, "trail": trail, "trail_always": True, "fail_s": 1e12,
            "fail_pnl": -1e9, "crash": 101, "max_s": 900}


@dataclass(frozen=True)
class Rule:
    age: int          # Einstieg x Sekunden nach Launch
    buyers: int       # mind. echte Käufer bis dahin
    bp: float         # mind. Kaufdruck (Anteil Kauf-Volumen)
    mc_max: float     # max. Market Cap (SOL) beim Einstieg
    mom: float        # mind. Kursanstieg seit Launch in % (-100 = egal)
    rug: bool         # Rug-Filter an
    trail: int        # Verkauf x % unter dem Hoch

    def text(self):
        parts = [f"{self.age} s nach Launch"]
        if self.buyers:
            parts.append(f"≥ {self.buyers} Käufer")
        if self.bp:
            parts.append(f"Kaufdruck ≥ {round(self.bp * 100)} %")
        parts.append(f"MC ≤ {self.mc_max:g} SOL")
        if self.mom > -100:
            parts.append(f"Kurs ≥ {self.mom:+g} % seit Launch")
        if self.rug:
            parts.append("Rug-Filter")
        parts.append(f"Verkauf −{self.trail} % vom Hoch")
        return " · ".join(parts)


DEFAULT = Rule(10, 5, 0.6, 45, 0, True, 20)
GRID = [Rule(*x) for x in itertools.product(AGES, (0, 3, 6, 10, 15), (0.0, 0.55, 0.65, 0.75),
                                             (35, 45, 60), (-100, 0, 20), (False, True), (10, 15, 20, 25, 30))]


def rug_flag(f):
    """Frühe Rug-Anzeichen (funktioniert schon in den ersten Sekunden)."""
    return f.get("dev_sold") or f.get("dev_pct", 0) > 10 or f.get("early", 0) > 3 or f.get("dev_n", 0) >= 3 \
        or f.get("top1", 0) > 12


def passes(r, f):
    return (f["mc"] >= 24 and f["buyers"] >= r.buyers and f["bp"] >= r.bp and f["mc"] <= r.mc_max
            and f.get("chg", 0) >= r.mom and not (r.rug and rug_flag(f)))


def rows(recs, cost):
    """(t0, alter, merkmale, {trail: ergebnis}) je Momentaufnahme."""
    out = []
    trails = sorted({r.trail for r in GRID})
    for rec in recs:
        fs, s = rec.get("f"), rec.get("s")
        if not fs or not s:
            continue
        for age, f in fs.items():
            a = int(float(age))
            if a not in AGES:
                continue
            at = float(f.get("age", a))           # tatsächlicher Entscheidungszeitpunkt
            k = next((i for i, x in enumerate(s) if x[0] > at), None)
            if k is None or k >= len(s) - 2:
                continue
            res = {tr: lab.simulate(None, s, k, cost, params=exit_params(tr)) for tr in trails}
            out.append((rec["t0"], a, f, res))
    out.sort(key=lambda x: x[0])
    return out


def _stats(p):
    if not p:
        return {"n": 0, "avg": 0.0, "win": 0}
    return {"n": len(p), "avg": round(sum(p) / len(p) * 100, 1), "win": round(sum(1 for x in p if x > 0) / len(p) * 100)}


def optimize(recs, cost, min_rows=200, min_n=15):
    rs = rows(recs, cost)
    rep = {"t": time.time(), "rows": len(rs), "need": min_rows, "tested": len(GRID), "rule": None,
           "train": None, "test": None, "base": None, "positive": False, "top": []}
    if len(rs) < min_rows:
        return rep
    cut = int(len(rs) * 2 / 3)
    train, test = rs[:cut], rs[cut:]
    base = [x[3][20] for x in test if x[1] == 10]
    rep["base"] = _stats(base)
    scored = []
    for r in GRID:
        p = [x[3][r.trail] for x in train if x[1] == r.age and passes(r, x[2])]
        if len(p) >= min_n:
            m = sum(p) / len(p)
            # Vorsicht vor Glückstreffern: kleine Stichproben werden abgewertet
            scored.append((m - 0.15 / (len(p) ** 0.5), r, p))
    if not scored:
        return rep
    scored.sort(key=lambda x: -x[0])
    for _sc, r, p in scored[:6]:                  # Top-Regeln aus dem Training, an neuen Daten geprüft
        tp = [x[3][r.trail] for x in test if x[1] == r.age and passes(r, x[2])]
        rep["top"].append({"rule": r.text(), "train": _stats(p), "test": _stats(tp)})
    r, p = scored[0][1], scored[0][2]               # gewählt wird NUR nach Training (ehrliche Prüfung)
    tp = [x[3][r.trail] for x in test if x[1] == r.age and passes(r, x[2])]
    best = (r, _stats(p), _stats(tp))
    rep.update(rule=asdict(best[0]), text=best[0].text(), train=best[1], test=best[2],
               positive=best[1]["avg"] > 0 and best[2]["n"] >= 5 and best[2]["avg"] > 0)
    return rep


def rule_from(d):
    try:
        return Rule(**d) if d else DEFAULT
    except TypeError:
        return DEFAULT
