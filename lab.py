"""Lern-Labor: zeichnet die ersten Minuten jedes Launches auf und sucht per Backtest
die Strategie-Variante, die auf alten UND neuen Daten Gewinn macht.

Eine Aufzeichnung = Liste von Messpunkten (sekunden_seit_launch, mc_sol, sol_in_curve).
Alles ohne Netzwerk -> testbar.
"""
import itertools
import time
from dataclasses import dataclass, asdict

COST = 0.05   # 5 % je Seite (Gebühren + Slippage), wie im Papier-Modus


@dataclass(frozen=True)
class Variant:
    amin: int          # frühestens so viele Sekunden nach Launch kaufen
    amax: int          # spätestens
    dd: float          # Kurs muss vorher so weit vom Hoch gefallen sein (Sniper-Dump vorbei)
    rb: float          # ... und sich vom Tief schon so weit erholt haben
    fl: float          # SOL-Zufluss in den letzten ~15 s
    mcmax: float       # Market Cap (SOL) höchstens
    ex: str            # Ausstiegs-Set (siehe EXITS)

    def label(self):
        parts = [f"{self.amin}-{self.amax}s nach Launch"]
        if self.dd:
            parts.append(f"nach −{self.dd * 100:.0f}% Dump")
        if self.rb:
            parts.append(f"+{self.rb * 100:.0f}% Erholung")
        parts.append(f"≥{self.fl:g} SOL Zufluss/15s")
        parts.append(f"MC ≤{self.mcmax:.0f} SOL")
        parts.append(EXITS[self.ex]["name"])
        return " · ".join(parts)


EXITS = {
    "schnell": {"name": "schneller Ausstieg", "sl": 25, "tp1": 70, "tp1f": 0.5, "tp2": 250, "tp2f": 0.5,
                "trail": 30, "fail_s": 45, "fail_pnl": 10, "crash": 20, "max_s": 480},
    "geduld": {"name": "geduldiger Ausstieg", "sl": 35, "tp1": 100, "tp1f": 0.5, "tp2": 300, "tp2f": 0.5,
               "trail": 35, "fail_s": 120, "fail_pnl": 5, "crash": 30, "max_s": 600},
}

WINDOWS = [(8, 40), (30, 120), (60, 240)]
GRID = [Variant(a, b, dd, rb, fl, mc, ex)
        for (a, b), dd, rb, fl, mc, ex in itertools.product(
            WINDOWS, (0.0, 0.3, 0.5), (0.0, 0.15, 0.3), (0.5, 1.5, 3.0), (60.0, 150.0), EXITS)
        if not (dd == 0 and rb > 0)]   # Erholung ohne vorherigen Dump ergibt keinen Sinn


def prepare(rec):
    """Einmal pro Aufzeichnung: Hoch, Tief seit Hoch und Index ~15 s zurück je Messpunkt."""
    if rec.get("_p") and rec["_p"][0] == len(rec["s"]):
        return rec["_p"][1]
    s = rec["s"]
    peak, low, back = [], [], []
    pk, lo, j = -1.0, 0.0, 0
    for i, (t, mc, _) in enumerate(s):
        if mc > pk:
            pk, lo = mc, mc
        else:
            lo = min(lo, mc)
        peak.append(pk)
        low.append(lo)
        while j < i and t - s[j][0] > 16:
            j += 1
        back.append(j)
    rec["_p"] = (len(s), (peak, low, back))
    return peak, low, back


def entry_ok(v, s, i, pre):
    """Darf bei Messpunkt i gekauft werden? s = [(t, mc, real), ...]"""
    t, mc, real = s[i]
    if mc > v.mcmax or mc < 29:
        return False
    peak, low, back = pre
    j = back[i]
    if j == i or real - s[j][2] < v.fl:
        return False
    if v.dd > 0:
        if peak[i] <= 0 or 1 - low[i] / peak[i] < v.dd:
            return False
        if v.rb > 0 and mc < low[i] * (1 + v.rb):
            return False
    return True


def cost_for(buy_sol, priority_fee=0.0005):
    """Kosten je Seite: 1 % pump.fun + 1 % PumpPortal + Priority-Fee (fix!) + 0,5 % Rest-Slippage."""
    return 0.02 + priority_fee / max(buy_sol, 1e-6) + 0.005


def simulate_exit(ex, s, k, cost=COST):
    """Kauf zum Kurs von Messpunkt k. Rückgabe Ergebnis in Vielfachen des Einsatzes (−1 … +x)."""
    e = EXITS[ex]
    entry_mc, t0 = s[k][1], s[k][0]
    if entry_mc <= 0:
        return 0.0
    rem, got, peak = 1.0, 0.0, entry_mc
    tp1 = tp2 = False

    def sell(frac, mc):
        nonlocal rem, got
        part = rem * frac
        got += part * (mc / entry_mc) * (1 - cost) * (1 - cost)
        rem -= part

    for idx in range(k + 1, len(s)):
        t, mc, _ = s[idx]
        prev = s[idx - 1][1]
        peak = max(peak, mc)
        pnl = (mc / entry_mc - 1) * 100
        held = t - t0
        if prev > 0 and (prev - mc) / prev * 100 >= e["crash"]:
            sell(1, mc); break
        if pnl <= -e["sl"]:
            sell(1, mc); break
        if tp1 and pnl <= 0:
            sell(1, mc); break
        if not tp1 and pnl >= e["tp1"]:
            sell(e["tp1f"], mc); tp1 = True; continue
        if tp1 and not tp2 and pnl >= e["tp2"]:
            sell(e["tp2f"], mc); tp2 = True; continue
        if tp1 and mc < peak * (1 - e["trail"] / 100):
            sell(1, mc); break
        if not tp1 and held >= e["fail_s"] and pnl < e["fail_pnl"]:
            sell(1, mc); break
        if held >= e["max_s"]:
            sell(1, mc); break
    if rem > 1e-9:          # Aufzeichnung zu Ende -> zum letzten Kurs raus
        sell(1, s[-1][1])
    return got - 1.0


def backtest(v, recs, cost=COST):
    """Ergebnisse (je Trade, in Vielfachen des Einsatzes) über alle Aufzeichnungen."""
    out = []
    for r in recs:
        s = r["s"]
        pre = prepare(r)
        for i in range(len(s) - 1):
            t = s[i][0]
            if t < v.amin:
                continue
            if t > v.amax:
                break
            if entry_ok(v, s, i, pre):
                out.append(simulate_exit(v.ex, s, i + 1, cost))   # Füllung erst beim NÄCHSTEN Kurs
                break
    return out


def _score(res):
    if not res:
        return {"n": 0, "sum": 0.0, "avg": 0.0, "win": 0.0, "pf": 0.0}
    gw = sum(x for x in res if x > 0)
    gl = -sum(x for x in res if x <= 0)
    return {"n": len(res), "sum": round(sum(res), 3), "avg": round(sum(res) / len(res), 4),
            "win": round(100 * sum(1 for x in res if x > 0) / len(res)),
            "pf": round(gw / gl, 2) if gl > 0 else (99.0 if gw > 0 else 0.0)}


def optimize(recs, min_train=15, min_test=8, cost=COST, report=False):
    """Train = ältere 60 %, Test = neueste 40 %. Gewinner muss in BEIDEN im Plus sein."""
    recs = sorted(recs, key=lambda r: r["t0"])
    cut = int(len(recs) * 0.6)
    train, test = recs[:cut], recs[cut:]
    ranked, best_any = [], None
    for v in GRID:
        tr = _score(backtest(v, train, cost))
        if tr["n"] < min_train:
            continue
        if report:   # bester Kandidat unabhängig vom Vorzeichen (für die Analyse)
            te0 = _score(backtest(v, test, cost))
            if te0["n"] >= min_test:
                worst = min(tr["avg"], te0["avg"])
                if best_any is None or worst > best_any[0]:
                    best_any = (worst, v.label(), tr, te0)
        if tr["avg"] <= 0:
            continue
        te = _score(backtest(v, test, cost))
        if te["n"] < min_test or te["avg"] <= 0:
            continue
        # konservativ: schlechterer der beiden Durchschnitte zählt
        ranked.append((min(tr["avg"], te["avg"]), v, tr, te))
    ranked.sort(key=lambda x: -x[0])
    if report:
        return best_any
    if not ranked:
        return None
    _, v, tr, te = ranked[0]
    return {"variant": asdict(v), "label": v.label(), "train": tr, "test": te,
            "candidates": len(ranked), "tested": len(GRID), "recs": len(recs), "t": int(time.time())}


def variant_from(d):
    return Variant(**d) if d else None


def analyze(recs):
    """Wie gut wäre die beste Variante bei verschiedenen Einsatzgrößen (Kosten)?"""
    out = []
    for label, cost in (("ohne Kosten", 0.0), ("0,5 SOL", cost_for(0.5)), ("0,1 SOL", cost_for(0.1)),
                        ("0,02 SOL", cost_for(0.02))):
        r = optimize(recs, cost=cost, report=True)
        if r:
            out.append({"size": label, "cost": round(cost * 100, 1), "worst_avg": round(r[0] * 100, 1),
                        "train": r[2], "test": r[3], "label": r[1]})
    return out


def block0(recs, cost, entry_mc=30.0):
    """Was hätte ein echter Block-0-Sniper verdient? Kauf zum Startpreis (~30 SOL MC, direkt nach dem
    Dev), Verkauf nach den Ausstiegsregeln über die aufgezeichneten Kurse."""
    res = {}
    for ex in EXITS:
        out = []
        for r in recs:
            s = [(0.0, entry_mc, 0.0)] + list(r["s"])
            if max(x[1] for x in r["s"]) > 1500:      # unplausible Werte (Datenfehler) überspringen
                continue
            out.append(simulate_exit(ex, s, 0, cost))
        srt = sorted(out)
        n = len(srt)
        trim = srt[:max(1, int(n * 0.98))]            # ohne die besten 2 % (Ausreißer)
        res[ex] = {"n": n, "median": round(srt[n // 2] * 100, 1) if n else 0,
                   "win": round(100 * sum(1 for x in srt if x > 0) / n) if n else 0,
                   "avg_ohne_top2": round(sum(trim) / len(trim) * 100, 1) if trim else 0,
                   "top5": [round(x * 100) for x in srt[-5:]],
                   "erste_mc": sorted(round(r["s"][0][1]) for r in recs)[len(recs) // 2]}
    return res
