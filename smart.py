"""Smart Money: Wallets finden, die immer wieder früh in spätere Gewinner einsteigen.
Reine Logik (ohne Netzwerk) -> testbar. Netzwerk-Teil liegt in services.py."""


def pick_coins(recs, done, n_each=10):
    """Gewinner (Hoch >= 3x Start) und Verlierer (nie über 1,5x) aus den Aufzeichnungen,
    die noch nicht untersucht wurden und eine Curve-Adresse haben."""
    win, lose = [], []
    for r in reversed(list(recs)):          # neueste zuerst
        if not r.get("c") or r.get("m") in done or len(r["s"]) < 6:
            continue
        first = r["s"][0][1]
        top = max(x[1] for x in r["s"])
        if first <= 0 or top > 1500:        # Datenfehler
            continue
        if (top >= 3 * first or top >= 100) and len(win) < n_each:
            win.append(r)
        elif top < 1.5 * first and len(lose) < n_each:
            lose.append(r)
        if len(win) >= n_each and len(lose) >= n_each:
            break
    return win, lose


def early_buyers(txs, launch_ts, max_s=60):
    """txs: [(signer, blockTime, ok)] älteste zuerst (erste = Create durch den Dev).
    Rückgabe {wallet: sekunden_nach_launch} für Käufer in den ersten max_s Sekunden (ohne Dev)."""
    if not txs:
        return {}
    dev = txs[0][0]
    out = {}
    for signer, bt, ok in txs[1:]:
        if not ok or not signer or signer == dev or bt is None:
            continue
        dt = bt - launch_ts
        if dt <= max_s and signer not in out:
            out[signer] = max(dt, 0)
    return out


def update_scores(book, buyers, winner):
    """book: {wallet: {"w": n, "l": n, "dt": [sekunden...]}}"""
    for wallet, dt in buyers.items():
        e = book.setdefault(wallet, {"w": 0, "l": 0, "dt": []})
        e["w" if winner else "l"] += 1
        e["dt"] = (e["dt"] + [round(dt, 1)])[-10:]


def rank(book, min_wins=2, min_ratio=0.6, min_delay=2.0, top=40):
    """Beste Wallets: oft in Gewinnern, selten in Verlierern, und NICHT nur Block-0-Bots
    (die kauft man nie rechtzeitig nach)."""
    out = []
    for wallet, e in book.items():
        w, l = e["w"], e["l"]
        if w < min_wins:
            continue
        ratio = (w + 1) / (w + l + 2)                # vorsichtig geglättet
        typical = sorted(e["dt"])[len(e["dt"]) // 2] if e["dt"] else 0
        if ratio < min_ratio or typical < min_delay:
            continue
        out.append({"wallet": wallet, "w": w, "l": l, "score": round(ratio, 2), "dt": typical})
    out.sort(key=lambda x: (-x["score"], -x["w"]))
    return out[:top]


def parse_buy(tx, wallet):
    """Aus einer jsonParsed-Transaktion: welchen Token hat `wallet` gekauft? (mint oder None)
    Kauf = Token-Bestand der Wallet steigt UND SOL sinkt."""
    try:
        meta = tx["meta"]
        if meta.get("err"):
            return None
        keys = [k["pubkey"] if isinstance(k, dict) else k for k in tx["transaction"]["message"]["accountKeys"]]
        i = keys.index(wallet)
        if meta["postBalances"][i] >= meta["preBalances"][i]:
            return None
        pre = {b["mint"]: float(b["uiTokenAmount"]["uiAmount"] or 0)
               for b in meta.get("preTokenBalances", []) if b.get("owner") == wallet}
        for b in meta.get("postTokenBalances", []):
            if b.get("owner") != wallet:
                continue
            m = b["mint"]
            if float(b["uiTokenAmount"]["uiAmount"] or 0) > pre.get(m, 0) \
                    and m != "So11111111111111111111111111111111111111112":
                return m
    except (KeyError, ValueError, TypeError, IndexError):
        return None
    return None


def parse_sell(tx, wallet):
    """Welchen Token hat `wallet` (teilweise) verkauft? Token-Bestand sinkt UND SOL steigt."""
    try:
        meta = tx["meta"]
        if meta.get("err"):
            return None
        keys = [k["pubkey"] if isinstance(k, dict) else k for k in tx["transaction"]["message"]["accountKeys"]]
        i = keys.index(wallet)
        if meta["postBalances"][i] <= meta["preBalances"][i]:
            return None
        post = {b["mint"]: float(b["uiTokenAmount"]["uiAmount"] or 0)
                for b in meta.get("postTokenBalances", []) if b.get("owner") == wallet}
        for b in meta.get("preTokenBalances", []):
            if b.get("owner") == wallet and float(b["uiTokenAmount"]["uiAmount"] or 0) > post.get(b["mint"], 0):
                return b["mint"]
    except (KeyError, ValueError, TypeError, IndexError):
        return None
    return None
