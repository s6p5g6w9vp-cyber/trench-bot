"""Labor: Strategien an aufgezeichneten Coins testen.

Aufzeichnung = [(sekunden_seit_launch, mc_sol, sol_in_curve), ...]
Die Ausstiegs-Logik (ExitState) wird IDENTISCH im Backtest und im Live-Betrieb benutzt.
"""
import itertools
import time
from dataclasses import dataclass, asdict

# ------------------------------------------------------------------ Ausstieg
EXITS = {
    "schnell": {"name": "schneller Ausstieg", "sl": 25, "tp1": 70, "tp1f": 0.5, "tp2": 250, "tp2f": 0.5,
                "trail": 30, "fail_s": 45, "fail_pnl": 10, "crash": 20, "max_s": 480},
    "geduld": {"name": "geduldiger Ausstieg", "sl": 35, "tp1": 100, "tp1f": 0.5, "tp2": 300, "tp2f": 0.5,
               "trail": 35, "fail_s": 120, "fail_pnl": 5, "crash": 30, "max_s": 600},
    "lauf": {"name": "Gewinne laufen lassen", "sl": 30, "tp1": 150, "tp1f": 0.3, "tp2": 500, "tp2f": 0.5,
             "trail": 40, "fail_s": 300, "fail_pnl": 5, "crash": 35, "max_s": 900},
    "sicher": {"name": "Gewinn sichern (−15 % vom Hoch)", "sl": 15, "tp1": 1e9, "tp1f": 0, "tp2": 1e9, "tp2f": 0,
               "trail": 15, "trail_always": True, "fail_s": 1e12, "fail_pnl": -1e9, "crash": 101, "max_s": 900},
    "manuell": {"name": "nur manuell", "sl": 1000, "tp1": 1e9, "tp1f": 0, "tp2": 1e9, "tp2f": 0,
                "trail": 100, "fail_s": 1e12, "fail_pnl": -1e9, "crash": 101, "max_s": 1e12},
}
LAB_EXITS = ("schnell", "geduld", "lauf")


def custom_exit(tp, sl, tp_frac=0.5, trail=35):
    """Eigene Werte aus der App: Take-Profit %, Stop-Loss %, Anteil bei TP, Trailing danach."""
    return {"name": f"TP +{tp:g}% / SL −{sl:g}%", "sl": sl, "tp1": tp, "tp1f": tp_frac, "tp2": 1e9, "tp2f": 0,
            "trail": trail, "fail_s": 1e12, "fail_pnl": -1e9, "crash": 101, "max_s": 1e12}


class ExitState:
    """Ein Trade ab der Füllung. step() mit jedem neuen Kurs aufrufen.
    Rückgabe (anteil_der_RESTPOSITION, grund) oder (0, None)."""

    def __init__(self, ex, entry_mc, t0, params=None):
        self.params = params
        self.e = params or EXITS[ex]
        self.ex, self.entry, self.t0 = ex, entry_mc, t0
        self.prev, self.peak = entry_mc, entry_mc
        self.tp1 = self.tp2 = False

    def to_dict(self):
        return {"ex": self.ex, "entry": self.entry, "t0": self.t0, "prev": self.prev,
                "peak": self.peak, "tp1": self.tp1, "tp2": self.tp2, "params": self.params}

    @classmethod
    def from_dict(cls, d):
        x = cls(d["ex"], d["entry"], d["t0"], d.get("params"))
        x.prev, x.peak, x.tp1, x.tp2 = d["prev"], d["peak"], d["tp1"], d["tp2"]
        return x

    def pnl(self, mc):
        return (mc / self.entry - 1) * 100 if self.entry else 0.0

    def step(self, t, mc):
        e = self.e
        prev, self.prev = self.prev, mc
        self.peak = max(self.peak, mc)
        pnl, held = self.pnl(mc), t - self.t0
        if prev > 0 and (prev - mc) / prev * 100 >= e["crash"]:
            return 1.0, f"Crash −{(prev - mc) / prev * 100:.0f}% ({pnl:+.0f}%)"
        if e.get("trail_always") and mc <= self.peak * (1 - e["trail"] / 100):
            top = self.pnl(self.peak)
            if pnl > 0:
                return 1.0, f"Gewinn gesichert ({pnl:+.0f}%, Hoch {top:+.0f}%)"
            return 1.0, f"Stop −{e['trail']:g}% vom Hoch ({pnl:+.0f}%)"
        if pnl <= -e["sl"]:
            return 1.0, f"Stop-Loss ({pnl:+.0f}%)"
        if self.tp1 and pnl <= 0:
            return 1.0, "Break-even nach TP1"
        if not self.tp1 and pnl >= e["tp1"]:
            self.tp1 = True
            return e["tp1f"], f"TP1 ({pnl:+.0f}%)"
        if self.tp1 and not self.tp2 and pnl >= e["tp2"]:
            self.tp2 = True
            return e["tp2f"], f"TP2 ({pnl:+.0f}%)"
        if self.tp1 and mc < self.peak * (1 - e["trail"] / 100):
            return 1.0, f"Trailing ({pnl:+.0f}%)"
        if not self.tp1 and held >= e["fail_s"] and pnl < e["fail_pnl"]:
            return 1.0, f"Läuft nicht ({pnl:+.0f}%)"
        if held >= e["max_s"]:
            return 1.0, f"Zeit um ({pnl:+.0f}%)"
        return 0.0, None


def cost_for(buy_sol, priority_fee=0.0005):
    """Kosten je Seite: 1 % pump.fun + 1 % PumpPortal + Priority-Fee (fix) + 0,5 % Rest-Slippage."""
    return 0.02 + priority_fee / max(buy_sol, 1e-6) + 0.005


def simulate(ex, s, k, cost, params=None):
    """Kauf zum Kurs von Messpunkt k. Ergebnis in Vielfachen des Einsatzes (−1 … +x)."""
    entry = s[k][1]
    if entry <= 0:
        return 0.0
    st = ExitState(ex, entry, s[k][0], params)
    rem, got = 1.0, 0.0
    for t, mc, _ in s[k + 1:]:
        frac, _why = st.step(t, mc)
        if frac:
            part = rem * frac
            got += part * (mc / entry) * (1 - cost) ** 2
            rem -= part
            if rem <= 1e-9:
                break
    if rem > 1e-9:
        got += rem * (s[-1][1] / entry) * (1 - cost) ** 2
    return got - 1.0


# ------------------------------------------------------------------ Einstieg
@dataclass(frozen=True)
class Variant:
    fam: str       # fluss | welle | ausbruch
    amin: int
    amax: int
    p1: float
    p2: float
    mcmax: float
    ex: str

    def label(self):
        w = f"{self.amin}–{self.amax} s nach Launch"
        if self.fam == "fluss":
            core = f"Früher Geldfluss ≥{self.p1:g} SOL/20 s"
        elif self.fam == "welle":
            core = f"Zweite Welle: nach −{self.p1 * 100:.0f}% Dump +{self.p2 * 100:.0f}% Erholung"
        else:
            core = f"Ausbruch auf neues Hoch ab {self.p1:.0f} SOL MC, Zufluss ≥{self.p2:g} SOL"
        return f"{core} · {w} · MC ≤{self.mcmax:.0f} SOL · {EXITS[self.ex]['name']}"


WINDOWS = [(5, 40), (30, 120), (90, 300), (240, 600)]


def _grid():
    out = []
    for (a, b), ex in itertools.product(WINDOWS, LAB_EXITS):
        for fl, mc in itertools.product((0.5, 1.5, 3.0), (60.0, 150.0)):
            out.append(Variant("fluss", a, b, fl, 0.0, mc, ex))
        for dd, rb, mc in itertools.product((0.3, 0.5), (0.15, 0.3), (60.0, 150.0)):
            out.append(Variant("welle", a, b, dd, rb, mc, ex))
        for mmin, fl in itertools.product((40.0, 70.0, 120.0), (0.5, 2.0)):
            out.append(Variant("ausbruch", a, b, mmin, fl, 400.0, ex))
    return out


GRID = _grid()


def prepare(rec):
    """Pro Messpunkt: Hoch davor, Tief seit Hoch, Index ~20 s zurück (oder -1)."""
    s = rec["s"]
    if rec.get("_p") and rec["_p"][0] == len(s):
        return rec["_p"][1]
    peak_before, low, back = [], [], []
    pk, lo, j = 0.0, 0.0, 0
    for i, (t, mc, _) in enumerate(s):
        peak_before.append(pk)
        if mc > pk:
            pk, lo = mc, mc
        else:
            lo = min(lo, mc)
        low.append(lo)
        while j + 1 < i and t - s[j + 1][0] >= 15:
            j += 1
        back.append(j if i > 0 and 15 <= t - s[j][0] <= 45 else -1)
    rec["_p"] = (len(s), (peak_before, low, back))
    return peak_before, low, back


def entry_ok(v, s, i, pre):
    t, mc, real = s[i]
    if mc > v.mcmax:
        return False
    peak_before, low, back = pre
    j = back[i]
    inflow = real - s[j][2] if j >= 0 else None
    if v.fam == "fluss":
        return inflow is not None and inflow >= v.p1
    if v.fam == "welle":
        pk = max(peak_before[i], mc)
        lo = low[i]
        return pk > 0 and 1 - lo / pk >= v.p1 and mc >= lo * (1 + v.p2)
    # ausbruch
    return (mc >= v.p1 and peak_before[i] > 0 and mc > peak_before[i]
            and inflow is not None and inflow >= v.p2)


def backtest(v, recs, cost):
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
                out.append(simulate(v.ex, s, i + 1, cost))     # Füllung erst beim NÄCHSTEN Kurs
                break
    return out


def score(res):
    if not res:
        return {"n": 0, "avg": 0.0, "win": 0, "pf": 0.0}
    gw = sum(x for x in res if x > 0)
    gl = -sum(x for x in res if x <= 0)
    return {"n": len(res), "avg": round(sum(res) / len(res), 4),
            "win": round(100 * sum(1 for x in res if x > 0) / len(res)),
            "pf": round(gw / gl, 2) if gl > 0 else (99.0 if gw > 0 else 0.0)}


def evaluate(recs, cost, folds=3, min_fold=6):
    """Walk-forward: Coins zeitlich in 3 Abschnitte teilen, jede Variante muss in JEDEM Abschnitt
    im Plus sein. Rückgabe: alle Varianten mit Ergebnissen, beste zuerst (nach schwächstem Abschnitt)."""
    recs = sorted(recs, key=lambda r: r["t0"])
    size = max(1, len(recs) // folds)
    parts = [recs[k * size:(k + 1) * size if k < folds - 1 else None] for k in range(folds)]
    rows = []
    for v in GRID:
        fs = [score(backtest(v, p, cost)) for p in parts]
        if min(f["n"] for f in fs) < min_fold:
            continue
        worst = min(f["avg"] for f in fs)
        total = score(backtest(v, recs, cost)) if worst > 0 else None
        rows.append({"v": v, "worst": worst, "folds": fs, "total": total})
    rows.sort(key=lambda r: -r["worst"])
    return rows


def optimize(recs, cost):
    rows = evaluate(recs, cost)
    good = [r for r in rows if r["worst"] > 0]
    top = [{"variant": asdict(r["v"]), "label": r["v"].label(), "fam": r["v"].fam, "worst": round(r["worst"] * 100, 1),
            "folds": r["folds"]} for r in rows[:5]]
    fams = {}
    for r in rows:
        fams.setdefault(r["v"].fam, round(r["worst"] * 100, 1))
    res = {"t": int(time.time()), "recs": len(recs), "tested": len(GRID), "cost": round(cost * 100, 1),
           "profitable": len(good), "top": top, "families": fams, "best": None}
    if good:
        b = good[0]
        res["best"] = {"variant": asdict(b["v"]), "label": b["v"].label(), "worst": round(b["worst"] * 100, 1),
                       "folds": b["folds"], "total": b["total"]}
    return res


def variant_from(d):
    return Variant(**d) if d else None
