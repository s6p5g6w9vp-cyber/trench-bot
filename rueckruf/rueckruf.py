#!/usr/bin/env python3
"""Rückruf-Wächter: sucht bei SPAR, HOFER, dm und Lidl (Österreich) nach
Produktrückrufen und schickt bei neuen Treffern eine Nachricht.

Nur Python-Standardbibliothek. Läuft z. B. alle 2 Stunden per GitHub Actions.

Umgebungsvariablen:
  TELEGRAM_TOKEN, TELEGRAM_CHAT_ID  -> Nachricht per Telegram-Bot
  NTFY_TOPIC                        -> zusätzlich/alternativ Push per ntfy.sh
  MIT_AGES=1                        -> auch alle AGES-Lebensmittelwarnungen melden
  STATE_FILE                        -> Pfad der "schon gesehen"-Datei
"""
import hashlib, html, json, os, re, sys, time
import urllib.parse, urllib.request
import xml.etree.ElementTree as ET
from html.parser import HTMLParser

UA = ("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/130 Safari/537.36")
HERE = os.path.dirname(os.path.abspath(__file__))
STATE_FILE = os.environ.get("STATE_FILE", os.path.join(HERE, "gesehen.json"))

# Händler: Name -> (Rückruf-Seiten, Suchbegriff für Google News)
HAENDLER = {
    "HOFER": (["https://www.hofer.at/de/produktrueckrufe.html"], "Hofer"),
    "SPAR":  (["https://www.spar.at/produktwarnungen",
               "https://www.spar.at/produktrueckrufe"], "Spar"),
    "Lidl":  (["https://www.lidl.at/c/produktrueckrufe/s10007680",
               "https://www.lidl.at/c/rueckrufe/s10007680"], "Lidl"),
    "dm":    (["https://www.dm.at/produktrueckrufe",
               "https://www.dm.at/services/produktrueckrufe"], "dm drogerie"),
}
AGES_URL = "https://www.ages.at/mensch/ernaehrung-lebensmittel/lebensmittelwarnungen"

KEYWORDS = re.compile(r"r(ü|ue)ckruf|warnung|recall|produktinformation|"
                      r"verbraucherinformation|sicherheitshinweis", re.I)


def holen(url, timeout=25):
    req = urllib.request.Request(url, headers={
        "User-Agent": UA, "Accept-Language": "de-AT,de;q=0.9"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read().decode(r.headers.get_content_charset() or "utf-8", "replace")


class Links(HTMLParser):
    """Sammelt alle <a href> mit ihrem sichtbaren Text."""
    def __init__(self):
        super().__init__()
        self.links, self._href, self._txt = [], None, []

    def handle_starttag(self, tag, attrs):
        if tag == "a":
            a = dict(attrs)
            self._href, self._txt = a.get("href"), [a.get("title") or ""]

    def handle_data(self, data):
        if self._href is not None:
            self._txt.append(data)

    def handle_endtag(self, tag):
        if tag == "a" and self._href:
            text = re.sub(r"\s+", " ", " ".join(self._txt)).strip()
            self.links.append((self._href, text))
            self._href = None


def seiten_treffer(quelle, url):
    """Rückruf-Links von einer Händler- oder AGES-Seite."""
    seite = holen(url)
    p = Links(); p.feed(seite)
    treffer = []
    for href, text in p.links:
        voll = urllib.parse.urljoin(url, href)
        if voll.rstrip("/") == url.rstrip("/") or len(text) < 12:
            continue
        pfad = urllib.parse.urlparse(voll).path.lower()
        if KEYWORDS.search(text) or KEYWORDS.search(pfad) or pfad.endswith(".pdf"):
            # Navigationslinks wie "Produktrückrufe" selbst überspringen
            if text.lower() in ("produktrückrufe", "produktrueckrufe", "rückrufe",
                                "produktwarnungen", "lebensmittelwarnungen"):
                continue
            treffer.append({"quelle": quelle, "titel": text, "link": voll})
    return treffer


def news_treffer(quelle, begriff):
    """Google-News-RSS (Österreich) der letzten 14 Tage."""
    q = f'(Rückruf OR Produktrückruf OR Produktwarnung) "{begriff}" when:14d'
    url = ("https://news.google.com/rss/search?" + urllib.parse.urlencode(
        {"q": q, "hl": "de", "gl": "AT", "ceid": "AT:de"}))
    root = ET.fromstring(holen(url))
    name = begriff.split()[0].lower()
    treffer = []
    for item in root.iter("item"):
        titel = html.unescape(item.findtext("title") or "")
        t = titel.lower()
        if name in t and (KEYWORDS.search(t) or re.search(r"ruft\b.*\bzur(ü|ue)ck", t)):
            treffer.append({"quelle": f"{quelle} (News)", "titel": titel,
                            "link": item.findtext("link") or ""})
    return treffer


def schluessel(e):
    # News-Links sind lang/variabel -> Titel als Schlüssel; sonst Link
    basis = e["titel"].lower() if "(News)" in e["quelle"] else e["link"]
    return hashlib.sha1(basis.encode()).hexdigest()[:16]


def alle_treffer():
    gefunden, fehler = [], []
    for name, (urls, begriff) in HAENDLER.items():
        seite_ok = False
        for url in urls:
            try:
                gefunden += seiten_treffer(name, url); seite_ok = True; break
            except Exception as ex:
                fehler.append(f"{name} {url}: {ex}")
        try:
            gefunden += news_treffer(name, begriff)
        except Exception as ex:
            fehler.append(f"{name} News: {ex}")
        if not seite_ok:
            print(f"Hinweis: keine Rückrufseite von {name} erreichbar", file=sys.stderr)
    if os.environ.get("MIT_AGES") == "1":
        try:
            gefunden += seiten_treffer("AGES", AGES_URL)
        except Exception as ex:
            fehler.append(f"AGES: {ex}")
    # doppelte entfernen
    eindeutig = {}
    for e in gefunden:
        eindeutig.setdefault(schluessel(e), e)
    return eindeutig, fehler


def senden(text):
    gesendet = False
    tok, chat = os.environ.get("TELEGRAM_TOKEN"), os.environ.get("TELEGRAM_CHAT_ID")
    if tok and chat:
        data = urllib.parse.urlencode({"chat_id": chat, "text": text,
                                       "disable_web_page_preview": "true"}).encode()
        urllib.request.urlopen(f"https://api.telegram.org/bot{tok}/sendMessage",
                               data=data, timeout=20)
        gesendet = True
    topic = os.environ.get("NTFY_TOPIC")
    if topic:
        req = urllib.request.Request(f"https://ntfy.sh/{topic}", data=text.encode(),
                                     headers={"Title": "Produktrueckruf", "Tags": "warning"})
        urllib.request.urlopen(req, timeout=20)
        gesendet = True
    if not gesendet:
        print("(kein Benachrichtigungskanal gesetzt)\n" + text)


def main():
    try:
        with open(STATE_FILE) as f:
            gesehen = json.load(f)
    except FileNotFoundError:
        gesehen = None

    treffer, fehler = alle_treffer()
    for f in fehler:
        print("Fehler:", f, file=sys.stderr)

    if gesehen is None:
        # Erster Lauf: alles als bekannt merken, nur kurze Startmeldung
        gesehen = {k: int(time.time()) for k in treffer}
        zeilen = [f"✅ Rückruf-Wächter aktiv (SPAR, HOFER, dm, Lidl).",
                  f"{len(treffer)} aktuelle Einträge gefunden – ab jetzt melde ich nur Neues."]
        for e in list(treffer.values())[:10]:
            zeilen.append(f"• [{e['quelle']}] {e['titel']}\n  {e['link']}")
        senden("\n".join(zeilen))
    else:
        neu = [(k, e) for k, e in treffer.items() if k not in gesehen]
        for k, e in neu:
            senden(f"⚠️ RÜCKRUF – {e['quelle']}\n{e['titel']}\n{e['link']}")
            gesehen[k] = int(time.time())
        print(f"{len(treffer)} Einträge, {len(neu)} neu")

    # Einträge älter als 1 Jahr vergessen
    grenze = time.time() - 365 * 86400
    gesehen = {k: t for k, t in gesehen.items() if t > grenze}
    with open(STATE_FILE, "w") as f:
        json.dump(gesehen, f, indent=0, sort_keys=True)


if __name__ == "__main__":
    main()
