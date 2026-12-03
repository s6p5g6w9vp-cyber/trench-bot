"""Trench Brain – analysiert jeden Coin wie ein Mensch, nur schneller, und lernt aus den Ergebnissen.

Für jeden verfolgten Coin kommt jeder einzelne Kauf/Verkauf live über PumpPortal herein.
Daraus entsteht ein Profil: echte Käufer, Kaufdruck, Holder-Verteilung, Dev-Verhalten,
Bundles, Bot-Spam, bekannte Gewinner-Wallets, Socials und der Ruf des Devs.

Zu festen Zeitpunkten (30 s, 60 s, 120 s nach Launch) wird das Profil eingefroren und mit
dem späteren Kursverlauf gespeichert. Daraus lernt das Brain, welche Merkmale wirklich zu
Gewinnen geführt haben (Training auf älteren, Prüfung auf neueren Daten).
"""
import math
import time

import lab

AGES = (5, 10, 20, 30, 60, 120)
SUPPLY = 1_000_000_000          # pump.fun: 1 Mrd. Token


class Flow:
    """Live-Handelsdaten eines Coins aus dem PumpPortal-Stream."""
    __slots__ = ("buys", "sells", "vb", "vs", "buyers", "sellers", "hold", "dev_sold", "dev_sell_sol",
                 "early_sol", "tiny", "big", "recent", "winners")

    def __init__(self):
        self.buys = self.sells = 0
        self.vb = self.vs = 0.0
        self.buyers, self.sellers = {}, set()
        self.hold = {}
        self.dev_sold, self.dev_sell_sol = False, 0.0
        self.early_sol = 0.0
        self.tiny = 0
        self.big = 0.0
        self.recent = []               # (t, sol signiert)
        self.winners = set()

    def add(self, m, now, created, dev, book):
        w = m.get("traderPublicKey") or ""
        sol = float(m.get("solAmount") or 0)
        bal = m.get("newTokenBalance")
        if bal is not None:
            self.hold[w] = float(bal)
        else:                          # aus Käufen/Verkäufen mitgerechnet
            tok = float(m.get("tokenAmount") or 0)
            self.hold[w] = max(0.0, self.hold.get(w, 0.0) + (tok if m.get("txType") == "buy" else -tok))
        if m.get("txType") == "buy":
            self.buys += 1
            self.vb += sol
            if w != dev:
                self.buyers[w] = self.buyers.get(w, 0.0) + sol
                self.big = max(self.big, self.buyers[w])
                if now - created <= 3:
                    self.early_sol += sol
                if sol < 0.01:
                    self.tiny += 1
                e = book.get(w)
                if e and e.get("w", 0) >= 2 and e["w"] > e.get("l", 0):
                    self.winners.add(w)
            self.recent.append((now, sol))
        else:
            self.sells += 1
            self.vs += sol
            self.sellers.add(w)
            if w == dev:
                self.dev_sold = True
                self.dev_sell_sol += sol
            self.recent.append((now, -sol))
        if len(self.recent) > 300:
            self.recent = self.recent[-300:]


def features(c, now, dev_rep):
    """Momentaufnahme aller Merkmale eines Coins."""
    f = c.flow
    holders = sorted((b for w, b in f.hold.items() if b > 0 and w != c.dev), reverse=True)
    dev_bal = f.hold.get(c.dev, 0.0)
    vol = f.vb + f.vs
    last20 = [s for t, s in f.recent if now - t <= 20]
    meta = c.meta or {}
    rep = dev_rep.get(c.dev) or {}
    return {
        "age": round(c.age(now)),
        "mc": round(c.mc, 2),
        "chg": round(c.chg(10 ** 9), 1),
        "buyers": len(f.buyers),
        "sellers": len(f.sellers),
        "buys": f.buys, "sells": f.sells,
        "bp": round(f.vb / vol, 3) if vol else 0.5,                       # Kaufdruck
        "flow20": round(sum(last20), 3),
        "tx20": len(last20),
        "top1": round(holders[0] / SUPPLY * 100, 2) if holders else 0.0,
        "top10": round(sum(holders[:10]) / SUPPLY * 100, 2),
        "dev_pct": round(dev_bal / SUPPLY * 100, 2),
        "dev_sold": f.dev_sold,
        "dev_sol": round(c.dev_sol, 3),
        "early": round(f.early_sol, 3),                                   # Bundle-Verdacht
        "tiny": round(f.tiny / f.buys, 3) if f.buys else 0.0,             # Bot-Spam
        "whale": round(f.big / f.vb, 3) if f.vb else 0.0,                 # ein Käufer dominiert
        "winners": len(f.winners),
        "socials": sum(1 for k in ("twitter", "telegram", "website") if meta.get(k)),
        "desc": bool(meta.get("description")),
        "dev_n": rep.get("n", 0),                                         # frühere Launches dieses Devs
        "dev_best": rep.get("best", 0.0),
    }


# ------------------------------------------------------------------ Merkmale → Regeln
# (Schlüssel, Text, Test, Startgewicht vor dem Lernen)
RULES = [
    ("buyers15", "≥ 15 echte Käufer", lambda f: f["buyers"] >= 15, 1.0),
    ("buyers40", "≥ 40 echte Käufer", lambda f: f["buyers"] >= 40, 1.0),
    ("bp65", "Kaufdruck > 65 %", lambda f: f["bp"] > 0.65, 1.0),
    ("bp45", "mehr Verkäufe als Käufe", lambda f: f["bp"] < 0.45, -1.5),
    ("flow", "Geld fließt gerade rein (20 s)", lambda f: f["flow20"] > 0.5, 1.0),
    ("outflow", "Geld fließt gerade raus (20 s)", lambda f: f["flow20"] < -0.3, -1.5),
    ("active", "viel Handel (≥ 15 Tx / 20 s)", lambda f: f["tx20"] >= 15, 0.5),
    ("devsold", "Dev hat verkauft", lambda f: f["dev_sold"], -2.5),
    ("devheavy", "Dev hält > 8 %", lambda f: f["dev_pct"] > 8, -1.0),
    ("top1", "ein Holder > 6 %", lambda f: f["top1"] > 6, -1.0),
    ("top10", "Top 10 halten > 35 %", lambda f: f["top10"] > 35, -1.0),
    ("bundle", "Bundle beim Launch (> 3 SOL in 3 s)", lambda f: f["early"] > 3, -1.0),
    ("spam", "Bot-Spam (> 40 % Mini-Käufe)", lambda f: f["tiny"] > 0.4, -1.0),
    ("whale", "ein Käufer > 35 % des Volumens", lambda f: f["whale"] > 0.35, -0.5),
    ("winners", "bekannte Gewinner-Wallets kaufen", lambda f: f["winners"] >= 1, 1.5),
    ("socials", "hat Socials", lambda f: f["socials"] >= 1, 0.3),
    ("nosocial", "keine Socials, keine Beschreibung", lambda f: f["socials"] == 0 and not f["desc"], -0.5),
    ("serial", "Serien-Dev (≥ 3 Launches)", lambda f: f["dev_n"] >= 3, -1.5),
    ("devgood", "Dev hatte schon einen 3×-Coin", lambda f: f["dev_best"] >= 3, 1.0),
    ("pumped", "schon > +150 % gelaufen", lambda f: f["chg"] > 150, -0.5),
    ("early", "noch früh (< +40 %)", lambda f: f["chg"] < 40, 0.3),
]
PRIOR_THR = 2.5


def analyse(f, weights=None):
    """Punktzahl + Begründung (✅ gut, ⚠️ schlecht)."""
    w = weights or {k: p for k, _, _, p in RULES}
    total, why = 0.0, []
    for key, text, test, _p in RULES:
        try:
            hit = test(f)
        except Exception:  # noqa: BLE001
            hit = False
        if hit and abs(w.get(key, 0)) >= 0.05:
            total += w[key]
            why.append(("✅ " if w[key] > 0 else "⚠️ ") + text)
    return round(total, 2), why


# ------------------------------------------------------------------ Lernen
def outcomes(recs, cost, ex="sicher"):
    """Für jede Momentaufnahme: Ergebnis, wenn man beim nächsten Messpunkt gekauft hätte."""
    rows = []
    for r in recs:
        fs, s = r.get("f"), r.get("s")
        if not fs or not s:
            continue
        for age, f in fs.items():
            k = next((i for i, x in enumerate(s) if x[0] > float(age)), None)
            if k is None or k >= len(s) - 2:
                continue
            rows.append((r["t0"], f, lab.simulate(ex, s, k, cost)))
    rows.sort(key=lambda x: x[0])
    return rows


def _fit(rows):
    if not rows:
        return {}
    base = sum(p for _, _, p in rows) / len(rows)
    w = {}
    for key, _t, test, prior in RULES:
        hit = [p for _, f, p in rows if _safe(test, f)]
        n = len(hit)
        if n < 8:
            w[key] = prior * 0.5
            continue
        diff = (sum(hit) / n - base) * 10          # 10 % besser = +1 Punkt
        shrink = n / (n + 40)
        w[key] = round(max(-3, min(3, diff * shrink + prior * 0.5 * (1 - shrink))), 2)
    return w


def _safe(test, f):
    try:
        return bool(test(f))
    except Exception:  # noqa: BLE001
        return False


def learn(recs, cost, min_rows=150):
    rows = outcomes(recs, cost)
    rep = {"t": time.time(), "rows": len(rows), "need": min_rows, "weights": None, "thr": PRIOR_THR,
           "train": None, "test": None, "insights": [], "active": False}
    if len(rows) < min_rows:
        return rep
    cut = int(len(rows) * 2 / 3)
    train, test = rows[:cut], rows[cut:]
    w = _fit(train)
    sc = sorted(analyse(f, w)[0] for _, f, _ in train)
    best = None
    for q in (0.6, 0.7, 0.8, 0.9, 0.95):
        thr = sc[min(len(sc) - 1, int(len(sc) * q))]
        pick = [p for _, f, p in train if analyse(f, w)[0] >= thr]
        if len(pick) >= 12:
            m = sum(pick) / len(pick)
            if best is None or m > best[1]:
                best = (thr, m, len(pick))
    if not best:
        return rep
    thr = best[0]
    tp = [p for _, f, p in test if analyse(f, w)[0] >= thr]
    allp = [p for _, _, p in test]
    rep.update(weights=w, thr=thr,
               train={"n": best[2], "avg": round(best[1] * 100, 1)},
               test={"n": len(tp), "avg": round(sum(tp) / len(tp) * 100, 1) if tp else 0.0,
                     "win": round(sum(1 for p in tp if p > 0) / len(tp) * 100) if tp else 0,
                     "all": round(sum(allp) / len(allp) * 100, 1) if allp else 0.0},
               active=bool(tp) and len(tp) >= 5 and sum(tp) / len(tp) > 0)
    # Was das Brain gelernt hat: stärkste Merkmale in beide Richtungen
    base = sum(p for _, _, p in rows) / len(rows)
    ins = []
    for key, text, test_fn, _p in RULES:
        hit = [p for _, f, p in rows if _safe(test_fn, f)]
        if len(hit) >= 15:
            ins.append({"k": key, "text": text, "n": len(hit), "avg": round(sum(hit) / len(hit) * 100, 1),
                        "vs": round((sum(hit) / len(hit) - base) * 100, 1)})
    ins.sort(key=lambda x: -abs(x["vs"]))
    rep["insights"] = ins[:8]
    rep["base"] = round(base * 100, 1)
    return rep


def rug_risk(f):
    """Harte Rug-Filter: egal wie gut der Rest aussieht, diese Coins kauft das Brain nicht."""
    if f["dev_sold"]:
        return "Dev hat verkauft"
    if f["top1"] > 8:
        return "ein Holder > 8 %"
    if f["top10"] > 30:
        return "Top 10 > 30 %"
    if f["dev_pct"] > 10:
        return "Dev hält > 10 %"
    if f["mc"] > 120:
        return "MC schon > 120 SOL"
    if f["early"] > 3:
        return "Bundle beim Launch"
    return None


def to_pct(score, thr):
    """Punktzahl → 0–100 für die Anzeige (Kaufschwelle = 70)."""
    thr = thr if thr and thr > 0 else PRIOR_THR
    return max(0, min(100, round(100 / (1 + math.exp(-((score - thr) * 1.1 + 0.85))))))
