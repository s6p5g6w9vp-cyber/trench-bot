"""Smart Money: merkt sich, welche Wallets bei früheren Coins Gewinn gemacht haben.

Nach jeder fertigen 5-Min.-Aufzeichnung wird für jeden Käufer ausgerechnet, was er bei diesem Coin
verdient hat (erhaltene SOL + Wert der restlichen Tokens − ausgegebene SOL). Eine Wallet gilt als
„smart“, wenn sie bei mind. MIN_COINS Coins dabei war, mind. WIN_RATE davon im Plus und insgesamt
im Gewinn ist. Die Statistik wird erst NACH einer Aufzeichnung aktualisiert – ein Coin kann also nie
mit seinem eigenen Ergebnis bewertet werden (kein Blick in die Zukunft).
"""
import time

from strategy import SUPPLY

# Wallet-Statistik: [Coins, Gewinner, Gewinn SOL, zuletzt gesehen, Copy-Trades, Copy-Summe (Anteile), Copy-Gewinner]
COINS, WINS, PNL, LAST, CN, CSUM, CWINS = range(7)

MIN_COINS = 3
WIN_RATE = 0.6
MIN_SPENT = 0.05          # Mini-Käufe (Staub, Bots mit 0,001 SOL) zählen nicht


class Wallets:
    def __init__(self, max_wallets=150_000):
        self.w = {}           # Wallet -> Statistik (siehe oben)
        self.max = max_wallets
        self.coins = 0

    def __len__(self):
        return len(self.w)

    def is_smart(self, addr):
        s = self.w.get(addr)
        return bool(s) and s[0] >= MIN_COINS and s[1] >= s[0] * WIN_RATE and s[2] > 0

    def smart_count(self):
        return sum(1 for a in self.w if self.is_smart(a))

    def learn(self, flow, final_mc, now=None):
        """Ergebnis eines fertig aufgezeichneten Coins für alle Käufer verbuchen."""
        now = now or time.time()
        price = final_mc / SUPPLY if final_mc else 0.0
        for addr, spent in flow.buyers.items():
            if spent < MIN_SPENT:
                continue
            pnl = flow.got.get(addr, 0.0) + flow.hold.get(addr, 0.0) * price - spent
            s = self._get(addr, now)
            s[0] += 1
            s[1] += pnl > 0
            s[2] = round(s[2] + pnl, 4)
            s[3] = now
        self.coins += 1
        if len(self.w) > self.max:
            self.prune()

    def _get(self, addr, now):
        s = self.w.get(addr)
        if s is None:
            s = self.w[addr] = [0, 0, 0.0, now, 0, 0.0, 0]
        return s

    # ---------------- Copy-Trading
    def learn_copy(self, addr, result, now=None):
        """Was HÄTTEN wir verdient, wenn wir diese Wallet bei diesem Coin kopiert hätten (Anteil, inkl. Gebühren)."""
        s = self._get(addr, now or time.time())
        s[CN] += 1
        s[CSUM] = round(s[CSUM] + result, 4)
        s[CWINS] += result > 0

    def is_copy(self, addr, min_trades=4):
        s = self.w.get(addr)
        return bool(s) and s[CN] >= min_trades and s[CSUM] > 0 and s[CWINS] >= s[CN] * 0.5

    def copy_count(self, min_trades=4):
        return sum(1 for a in self.w if self.is_copy(a, min_trades))

    def copy_top(self, n=10, min_trades=4):
        best = sorted((kv for kv in self.w.items() if self.is_copy(kv[0], min_trades)),
                      key=lambda kv: -kv[1][CSUM] / kv[1][CN])[:n]
        return [{"wallet": a, "n": s[CN], "avg": round(s[CSUM] / s[CN] * 100, 1),
                 "win": round(s[CWINS] / s[CN] * 100), "pnl": round(s[PNL], 3), "coins": s[COINS]} for a, s in best]

    def prune(self):
        """Einmal-Wallets, die am längsten nicht mehr aktiv waren, zuerst vergessen."""
        target = int(self.max * 0.8)
        order = sorted(self.w.items(), key=lambda kv: (kv[1][0] > 1 or kv[1][CN] > 1, kv[1][3]))
        for addr, _s in order[: len(self.w) - target]:
            del self.w[addr]

    def top(self, n=10):
        best = sorted((kv for kv in self.w.items() if self.is_smart(kv[0])), key=lambda kv: -kv[1][2])[:n]
        return [{"wallet": a, "coins": s[0], "wins": s[1], "pnl": round(s[2], 3)} for a, s in best]

    def dump(self):
        # Einmal-Wallets lohnen das Speichern nicht
        return {"coins": self.coins, "w": {a: s for a, s in self.w.items() if s[0] >= 2 or s[CN] >= 2}}

    def load(self, d):
        if not d:
            return
        self.coins = int(d.get("coins", 0))
        for a, s in (d.get("w") or {}).items():
            s = list(s) + [0, 0.0, 0][max(0, len(s) - 4):]          # ältere Speicherstände ohne Copy-Werte
            self.w[a] = s[:7]
