"""Wie schnell ist der Bot WIRKLICH? Misst laufend:

- Erkennung: wie lange ein Trade braucht, bis er beim Bot ankommt (Blockzeit des pump.fun-TradeEvents → Empfang)
- Netz: Antwortzeit des Solana-RPC und von PumpPortal (baut die Transaktion)
- Ausführung live: Entscheidung → Transaktion abgeschickt (echte Messung, sobald live gehandelt wird)

Daraus ergibt sich die Verzögerung, mit der Simulation, Papier- und Probe-Trades rechnen. Gemessen statt geschätzt:
ein schneller Server lernt mit kürzerer Verzögerung, ein langsamer mit längerer – nie schöner als echt.
"""
import math
import time
from collections import deque

SLOT_S = 0.8            # Transaktion abgeschickt → im Block (Solana-Slots ≈ 0,4 s, meist 1–2 Slots)
BUILD_S = 0.15          # PumpPortal baut die Transaktion (zusätzlich zur reinen Netz-Antwortzeit)
TS_ROUND_S = 0.5        # Blockzeit hat nur ganze Sekunden → im Mittel 0,5 s zu früh
MIN_LAT, MAX_LAT, STEP = 0.5, 5.0, 0.5
MIN_DETECT, MIN_RTT = 50, 5


def pct(xs, q):
    s = sorted(xs)
    if not s:
        return None
    return s[min(len(s) - 1, int(q * len(s)))]


class Speed:
    def __init__(self):
        self.detect = deque(maxlen=500)
        self.rpc = deque(maxlen=100)
        self.pp = deque(maxlen=100)
        self.live = deque(maxlen=50)
        self.lightning = False        # Kauf über PumpPortal-Lightning (ein Aufruf statt Bauen + Senden)
        self.used = None              # aktuell genutzte Verzögerung (ändert sich nur in 0,5-s-Schritten)

    # ---------------------------------------------------------------- Messen
    def add_detect(self, recv, block_ts):
        if not block_ts:
            return
        lag = recv - block_ts - TS_ROUND_S
        if -2.0 < lag < 30.0:                  # Uhr-/Datenfehler ignorieren
            self.detect.append(max(lag, 0.0))

    def add_rpc(self, sec):
        self.rpc.append(sec)

    def add_pp(self, sec):
        self.pp.append(sec)

    def add_live(self, sec):
        """Live: Entscheidung → Transaktion abgeschickt (gemessen)."""
        self.live.append(sec)

    # ---------------------------------------------------------------- Auswerten
    def ready(self):
        return len(self.detect) >= MIN_DETECT and len(self.rpc) >= MIN_RTT

    def parts(self):
        """(Erkennung, Ausführung) in Sekunden – jeweils das 75-%-Quantil, also eher vorsichtig."""
        det = pct(self.detect, 0.75) or 0.0
        rpc = pct(self.rpc, 0.75) or 0.0
        if len(self.live) >= 5:
            send = pct(self.live, 0.75)
        elif self.lightning:                       # Lightning: ein Aufruf, PumpPortal sendet selbst
            send = (pct(self.pp, 0.75) or rpc) + BUILD_S
        else:
            send = (pct(self.pp, 0.75) or rpc) + BUILD_S + rpc
        return det, send + SLOT_S

    def latency(self, fallback):
        """Verzögerung für Simulation/Papier. Ohne genug Messungen: der eingestellte Wert."""
        if not self.ready():
            return fallback
        det, ex = self.parts()
        want = min(MAX_LAT, max(MIN_LAT, math.ceil((det + ex) / STEP) * STEP))
        if self.used is None or abs(want - self.used) >= STEP:    # nicht bei jedem Wackler neu rechnen
            self.used = want
        return self.used

    def view(self, fallback, auto):
        det, ex = self.parts()
        return {"ready": self.ready(), "auto": auto, "detect": round(det, 2), "exec": round(ex, 2),
                "total": round(det + ex, 2), "used": self.latency(fallback) if auto else fallback,
                "rpc_ms": int((pct(self.rpc, 0.5) or 0) * 1000), "pp_ms": int((pct(self.pp, 0.5) or 0) * 1000),
                "samples": len(self.detect), "live": len(self.live)}


class Timer:
    def __init__(self):
        self.t = time.perf_counter()

    def __call__(self):
        return time.perf_counter() - self.t
