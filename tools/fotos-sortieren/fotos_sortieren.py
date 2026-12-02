#!/usr/bin/env python3
"""
Fotos sortieren – nach Jahr und darin nach Anlass.

    Ziel/
      2023/
        Urlaub 2023-07-12 bis 2023-07-20/
        Geburtstag Anna/
        Weihnachten/
        Screenshots/
        WhatsApp & Messenger/
        Alltag/
      _Duplikate_pruefen/
      protokoll_<zeit>.csv

Grundsaetze:
  * Es wird NIE etwas geloescht oder ueberschrieben.
  * Ohne --ausfuehren wird nur eine Vorschau erstellt (nichts wird angefasst).
  * Mit --ausfuehren wird KOPIERT (Originale bleiben, wie sie sind).
  * Mit --ausfuehren --verschieben wird verschoben; mit --rueckgaengig <protokoll.csv>
    laesst sich das wieder zurueckschieben.
  * Moegliche Duplikate landen in "_Duplikate_pruefen" statt im Jahresordner.

Benoetigt nur Python 3.8+. Optional: Pillow (pip install pillow) fuer die
Erkennung aehnlicher (nicht byte-gleicher) Duplikate mit --aehnliche.
"""

import argparse
import csv
import datetime as dt
import hashlib
import json
import math
import os
import re
import shutil
import struct
import sys
from collections import Counter, defaultdict

BILD_ENDUNGEN = {
    ".jpg", ".jpeg", ".png", ".heic", ".heif", ".gif", ".webp", ".bmp", ".tif", ".tiff",
    ".dng", ".cr2", ".cr3", ".nef", ".arw", ".orf", ".rw2", ".raf",
}
VIDEO_ENDUNGEN = {".mp4", ".mov", ".m4v", ".3gp", ".avi", ".mkv"}
ALLE_ENDUNGEN = BILD_ENDUNGEN | VIDEO_ENDUNGEN

# Ordner, die nie durchsucht werden (z.B. Synology-Vorschaubilder, Papierkorb)
IGNORIERTE_ORDNER = {"@eaDir", "#recycle", "#snapshot", ".thumbnails", ".Trash", "$RECYCLE.BIN",
                     "lost+found", ".@__thumb", "_Duplikate_pruefen"}

DUPLIKAT_ORDNER = "_Duplikate_pruefen"

SCREENSHOT_MUSTER = re.compile(r"screenshot|screen[ _-]?shot|bildschirmfoto|bildschirmaufnahme|"
                               r"screen[ _-]?recording|bildschirmaufzeichnung", re.I)
MESSENGER_MUSTER = re.compile(r"(IMG|VID|AUD|PTT)-\d{8}-WA\d+|whatsapp|telegram|signal-\d{4}|"
                              r"^received_\d+|^FB_IMG_", re.I)

DATUM_IM_NAMEN = re.compile(
    r"(?<!\d)((?:19|20)\d{2})[-_.]?(0[1-9]|1[0-2])[-_.]?(0[1-9]|[12]\d|3[01])"
    r"(?:[-_. T]?([01]\d|2[0-3])[-_.:]?([0-5]\d)[-_.:]?([0-5]\d))?(?!\d)")

# Feste Anlaesse (MM-TT von, MM-TT bis). Eigene kommen per anlaesse.json dazu.
STANDARD_FEIERTAGE = [
    ("Weihnachten", "12-24", "12-26"),
    ("Silvester & Neujahr", "12-31", "01-01"),
]


# --------------------------------------------------------------------------- #
#  Metadaten lesen (ohne Fremdbibliotheken)
# --------------------------------------------------------------------------- #

def _tiff_lesen(daten, start):
    """Liest Datum, Kamera und GPS aus einem TIFF/EXIF-Block ab Position start."""
    ergebnis = {}
    try:
        bo = daten[start:start + 2]
        if bo == b"II":
            e = "<"
        elif bo == b"MM":
            e = ">"
        else:
            return ergebnis
        if struct.unpack(e + "H", daten[start + 2:start + 4])[0] != 42:
            return ergebnis

        def ifd(offset):
            eintraege = {}
            pos = start + offset
            if pos + 2 > len(daten):
                return eintraege
            anzahl = struct.unpack(e + "H", daten[pos:pos + 2])[0]
            for i in range(min(anzahl, 500)):
                p = pos + 2 + i * 12
                if p + 12 > len(daten):
                    break
                tag, typ, cnt = struct.unpack(e + "HHI", daten[p:p + 8])
                groesse = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 7: 1, 9: 4, 10: 8}.get(typ, 1) * cnt
                wert_pos = p + 8 if groesse <= 4 else start + struct.unpack(e + "I", daten[p + 8:p + 12])[0]
                roh = daten[wert_pos:wert_pos + groesse]
                if typ == 2:
                    wert = roh.split(b"\x00")[0].decode("ascii", "ignore").strip()
                elif typ == 3:
                    wert = struct.unpack(e + "H" * cnt, roh[:2 * cnt]) if len(roh) >= 2 * cnt else ()
                elif typ == 4:
                    wert = struct.unpack(e + "I" * cnt, roh[:4 * cnt]) if len(roh) >= 4 * cnt else ()
                elif typ == 5:
                    zahlen = struct.unpack(e + "I" * (2 * cnt), roh[:8 * cnt]) if len(roh) >= 8 * cnt else ()
                    wert = tuple(zahlen[k] / zahlen[k + 1] if zahlen[k + 1] else 0.0
                                 for k in range(0, len(zahlen), 2))
                else:
                    wert = roh
                eintraege[tag] = wert
            return eintraege

        ifd0_offset = struct.unpack(e + "I", daten[start + 4:start + 8])[0]
        ifd0 = ifd(ifd0_offset)
        exif = ifd(ifd0[0x8769][0]) if 0x8769 in ifd0 and ifd0[0x8769] else {}
        gps = ifd(ifd0[0x8825][0]) if 0x8825 in ifd0 and ifd0[0x8825] else {}

        for quelle, tag in ((exif, 0x9003), (exif, 0x9004), (ifd0, 0x0132)):
            wert = quelle.get(tag)
            if isinstance(wert, str):
                try:
                    datum = dt.datetime.strptime(wert[:19], "%Y:%m:%d %H:%M:%S")
                    if datum.year > 1970:
                        ergebnis["datum"] = datum
                        break
                except ValueError:
                    pass

        if isinstance(ifd0.get(0x010F), str) and ifd0[0x010F]:
            ergebnis["kamera"] = ifd0[0x010F]

        if gps.get(2) and gps.get(4) and len(gps[2]) == 3 and len(gps[4]) == 3:
            lat = gps[2][0] + gps[2][1] / 60 + gps[2][2] / 3600
            lon = gps[4][0] + gps[4][1] / 60 + gps[4][2] / 3600
            if gps.get(1) == "S":
                lat = -lat
            if gps.get(3) == "W":
                lon = -lon
            if (lat, lon) != (0.0, 0.0) and abs(lat) <= 90 and abs(lon) <= 180:
                ergebnis["gps"] = (lat, lon)
    except (struct.error, IndexError, KeyError, TypeError, ValueError):
        pass
    return ergebnis


def exif_lesen(pfad):
    """EXIF aus JPEG, HEIC, PNG, TIFF und RAW-Dateien (sucht den EXIF-Block im Dateianfang)."""
    try:
        with open(pfad, "rb") as f:
            daten = f.read(4 * 1024 * 1024)
    except OSError:
        return {}
    if daten[:4] in (b"II*\x00", b"MM\x00*"):
        return _tiff_lesen(daten, 0)
    pos = daten.find(b"Exif\x00\x00")
    while pos != -1:
        erg = _tiff_lesen(daten, pos + 6)
        if erg:
            return erg
        pos = daten.find(b"Exif\x00\x00", pos + 6)
    pos = daten.find(b"eXIf")  # PNG-Chunk
    if pos != -1:
        return _tiff_lesen(daten, pos + 4)
    return {}


def video_datum_lesen(pfad):
    """Aufnahmedatum aus MP4/MOV (mvhd-Atom, Sekunden seit 1904, UTC)."""
    try:
        with open(pfad, "rb") as f:
            groesse_datei = os.fstat(f.fileno()).st_size

            def boxen(start, ende):
                pos = start
                while pos + 8 <= ende:
                    f.seek(pos)
                    kopf = f.read(8)
                    if len(kopf) < 8:
                        return
                    groesse, typ = struct.unpack(">I4s", kopf)
                    kopf_len = 8
                    if groesse == 1:
                        groesse = struct.unpack(">Q", f.read(8))[0]
                        kopf_len = 16
                    elif groesse == 0:
                        groesse = ende - pos
                    if groesse < kopf_len:
                        return
                    yield typ, pos + kopf_len, pos + groesse
                    pos += groesse

            for typ, inhalt, ende in boxen(0, groesse_datei):
                if typ == b"moov":
                    for typ2, inhalt2, _ in boxen(inhalt, ende):
                        if typ2 == b"mvhd":
                            f.seek(inhalt2)
                            version = f.read(4)[0]
                            sek = struct.unpack(">Q" if version == 1 else ">I",
                                                f.read(8 if version == 1 else 4))[0]
                            if sek:
                                datum = dt.datetime(1904, 1, 1) + dt.timedelta(seconds=sek)
                                if datum.year > 1970:
                                    # UTC -> lokale Zeit
                                    ts = datum.replace(tzinfo=dt.timezone.utc).timestamp()
                                    return dt.datetime.fromtimestamp(ts)
                            return None
    except (OSError, struct.error, IndexError, OverflowError, ValueError):
        pass
    return None


def datum_aus_namen(name):
    for m in DATUM_IM_NAMEN.finditer(name):
        j, mo, t, h, mi, s = m.groups()
        try:
            datum = dt.datetime(int(j), int(mo), int(t), int(h or 12), int(mi or 0), int(s or 0))
        except ValueError:
            continue
        if 1990 <= datum.year <= dt.date.today().year + 1:
            return datum
    return None


# --------------------------------------------------------------------------- #
#  Hilfsfunktionen
# --------------------------------------------------------------------------- #

def entfernung_km(a, b):
    lat1, lon1, lat2, lon2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lon2 - lon1) / 2) ** 2
    return 6371 * 2 * math.asin(math.sqrt(h))


def datei_hash(pfad):
    h = hashlib.sha256()
    with open(pfad, "rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def bild_dhash(pfad):
    """Wahrnehmungs-Hash (findet verkleinerte/neu komprimierte Kopien). Braucht Pillow."""
    try:
        from PIL import Image, ImageOps
    except ImportError:
        return None
    try:
        with Image.open(pfad) as img:
            img = ImageOps.exif_transpose(img).convert("RGB")
            seitenverh = img.width / img.height if img.height else 0
            farbe = tuple(img.resize((1, 1)).tobytes())
            px = img.convert("L").resize((9, 8)).tobytes()
    except Exception:
        return None
    bits = 0
    for zeile in range(8):
        for spalte in range(8):
            bits = (bits << 1) | (px[zeile * 9 + spalte] > px[zeile * 9 + spalte + 1])
    return bits, farbe, seitenverh


def gleich_aussehend(a, b):
    """Gleiches Muster (<= 3 Bits Abweichung), aehnliche Grundfarbe, gleiches Seitenverhaeltnis."""
    (ha, fa, sa), (hb, fb, sb) = a, b
    return (bin(ha ^ hb).count("1") <= 3
            and all(abs(x - y) <= 12 for x, y in zip(fa, fb))
            and abs(sa - sb) <= 0.02 * max(sa, sb))


def im_zeitraum(datum, von_mmtt, bis_mmtt):
    """True, wenn das Datum (ohne Jahr) zwischen von und bis liegt – auch ueber den Jahreswechsel."""
    mmtt = datum.strftime("%m-%d")
    if von_mmtt <= bis_mmtt:
        return von_mmtt <= mmtt <= bis_mmtt
    return mmtt >= von_mmtt or mmtt <= bis_mmtt


def sicherer_dateiname(name):
    name = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "_", name).strip(" .")
    return name or "Unbenannt"


def freier_zielpfad(pfad, vergeben):
    """Haengt _1, _2 ... an, falls der Name schon existiert oder schon verplant ist."""
    basis, endung = os.path.splitext(pfad)
    kandidat, n = pfad, 1
    while kandidat in vergeben or os.path.exists(kandidat):
        kandidat = f"{basis}_{n}{endung}"
        n += 1
    vergeben.add(kandidat)
    return kandidat


# --------------------------------------------------------------------------- #
#  Anlaesse
# --------------------------------------------------------------------------- #

def anlaesse_laden(pfad):
    """
    anlaesse.json, Beispiel:
    {
      "zeitraeume": [ {"name": "Urlaub Italien", "von": "2023-07-12", "bis": "2023-07-26"},
                      {"name": "Hochzeit Tom & Lisa", "von": "2024-06-08", "bis": "2024-06-08"} ],
      "jaehrlich":  [ {"name": "Geburtstag Anna", "datum": "03-14"},
                      {"name": "Ostern", "von": "04-18", "bis": "04-21"} ],
      "standard_feiertage": true
    }
    """
    konfig = {"zeitraeume": [], "jaehrlich": [], "standard_feiertage": True}
    if pfad:
        with open(pfad, encoding="utf-8") as f:
            konfig.update(json.load(f))
    zeitraeume = []
    for z in konfig.get("zeitraeume", []):
        von = dt.date.fromisoformat(z["von"])
        bis = dt.date.fromisoformat(z.get("bis", z["von"]))
        zeitraeume.append((z["name"], von, bis))
    jaehrlich = []
    for j in konfig.get("jaehrlich", []):
        von = j.get("von", j.get("datum"))
        bis = j.get("bis", von)
        jaehrlich.append((j["name"], von, bis))
    if konfig.get("standard_feiertage", True):
        jaehrlich.extend(STANDARD_FEIERTAGE)
    return zeitraeume, jaehrlich


def zuhause_ermitteln(fotos):
    """Haeufigster Aufnahmeort (auf ca. 10 km gerundet) = Zuhause."""
    zellen = Counter((round(f["gps"][0], 1), round(f["gps"][1], 1)) for f in fotos if f.get("gps"))
    return zellen.most_common(1)[0][0] if zellen else None


def reisen_bilden(fotos, zuhause, radius_km, luecke_tage=3):
    """Fasst Fotos weit weg von zuhause zu Reisen zusammen (Luecke <= luecke_tage)."""
    weg = sorted((f for f in fotos if f.get("gps") and entfernung_km(f["gps"], zuhause) > radius_km),
                 key=lambda f: f["datum"])
    reisen, aktuell = [], []
    for f in weg:
        if aktuell and (f["datum"].date() - aktuell[-1]["datum"].date()).days > luecke_tage:
            reisen.append(aktuell)
            aktuell = []
        aktuell.append(f)
    if aktuell:
        reisen.append(aktuell)

    zuordnung = []  # (von, bis, name)
    for r in reisen:
        von, bis = r[0]["datum"].date(), r[-1]["datum"].date()
        if von == bis:
            name = f"Ausflug {von.isoformat()}"
        else:
            name = f"Urlaub {von.isoformat()} bis {bis.isoformat()}"
        zuordnung.append((von, bis, name))
    return zuordnung


def anlass_bestimmen(foto, zeitraeume, jaehrlich, reisen):
    name = foto["name"]
    endung = foto["endung"]
    d = foto["datum"]

    if SCREENSHOT_MUSTER.search(name) or (endung == ".png" and not foto.get("kamera")):
        return "Screenshots"
    for anlass, von, bis in zeitraeume:
        if von <= d.date() <= bis:
            return anlass
    for anlass, von, bis in jaehrlich:
        if im_zeitraum(d, von, bis):
            return anlass
    for von, bis, anlass in reisen:
        if von <= d.date() <= bis:
            return anlass
    if MESSENGER_MUSTER.search(name):
        return "WhatsApp & Messenger"
    return "Alltag"


# --------------------------------------------------------------------------- #
#  Ablauf
# --------------------------------------------------------------------------- #

def dateien_finden(quelle, ziel):
    ziel_abs = os.path.abspath(ziel)
    for wurzel, ordner, dateien in os.walk(quelle):
        ordner[:] = sorted(o for o in ordner
                           if o not in IGNORIERTE_ORDNER and not o.startswith(".")
                           and os.path.abspath(os.path.join(wurzel, o)) != ziel_abs)
        for d in sorted(dateien):
            if d.startswith("."):
                continue
            if os.path.splitext(d)[1].lower() in ALLE_ENDUNGEN:
                yield os.path.join(wurzel, d)


def foto_analysieren(pfad):
    name = os.path.basename(pfad)
    endung = os.path.splitext(name)[1].lower()
    info = {"pfad": pfad, "name": name, "endung": endung, "groesse": os.path.getsize(pfad)}

    meta = exif_lesen(pfad) if endung in BILD_ENDUNGEN else {}
    info.update({k: v for k, v in meta.items() if k in ("kamera", "gps")})
    if meta.get("datum"):
        info["datum"], info["datum_quelle"] = meta["datum"], "EXIF"
    elif endung in VIDEO_ENDUNGEN and video_datum_lesen(pfad):
        info["datum"], info["datum_quelle"] = video_datum_lesen(pfad), "Video-Metadaten"
    elif datum_aus_namen(name):
        info["datum"], info["datum_quelle"] = datum_aus_namen(name), "Dateiname"
    else:
        info["datum"] = dt.datetime.fromtimestamp(os.path.getmtime(pfad))
        info["datum_quelle"] = "Dateidatum (unsicher)"
    return info


def duplikate_finden(fotos, aehnliche):
    """Markiert Duplikate. Behalten wird jeweils die 'beste' Datei (EXIF, groesste, kuerzester Pfad)."""
    def rang(f):
        return (f["datum_quelle"] != "EXIF", -f["groesse"], len(f["pfad"]), f["pfad"])

    # 1) Byte-gleiche Dateien: erst nach Groesse vorsortieren, dann hashen
    nach_groesse = defaultdict(list)
    for f in fotos:
        nach_groesse[f["groesse"]].append(f)
    for gruppe in nach_groesse.values():
        if len(gruppe) < 2:
            continue
        nach_hash = defaultdict(list)
        for f in gruppe:
            try:
                nach_hash[datei_hash(f["pfad"])].append(f)
            except OSError:
                pass
        for gleiche in nach_hash.values():
            if len(gleiche) > 1:
                gleiche.sort(key=rang)
                for dup in gleiche[1:]:
                    dup["duplikat_von"], dup["duplikat_art"] = gleiche[0], "identisch"

    # 2) Optisch gleiche Bilder (andere Groesse/Kompression): dHash mit max. 3 abweichenden Bits.
    #    Der Hash wird in 4 Teile zerlegt; bei <= 3 Abweichungen stimmt mindestens ein Teil exakt.
    if aehnliche:
        kandidaten = []
        for i, f in enumerate(fotos):
            if "duplikat_von" in f or f["endung"] not in BILD_ENDUNGEN:
                continue
            h = bild_dhash(f["pfad"])
            if h is not None and h[0] not in (0, 2 ** 64 - 1):
                kandidaten.append((f, h))
            if (i + 1) % 500 == 0:
                print(f"  {i + 1} Bilder verglichen ...")
        kandidaten.sort(key=lambda fh: rang(fh[0]))
        index = defaultdict(list)  # (teil, wert) -> [(foto, hash)] der behaltenen Bilder
        for f, h in kandidaten:
            teile = [(t, (h[0] >> (16 * t)) & 0xFFFF) for t in range(4)]
            treffer = None
            for teil in teile:
                for g, gh in index[teil]:
                    if gleich_aussehend(h, gh):
                        treffer = g
                        break
                if treffer:
                    break
            if treffer:
                f["duplikat_von"], f["duplikat_art"] = treffer, "aehnlich"
            else:
                for teil in teile:
                    index[teil].append((f, h))


def rueckgaengig(protokoll):
    with open(protokoll, encoding="utf-8-sig", newline="") as f:
        zeilen = list(csv.DictReader(f, delimiter=";"))
    zurueck = fehler = 0
    for z in zeilen:
        if z.get("aktion") != "verschoben":
            continue
        alt, neu = z["original"], z["neu"]
        if os.path.exists(neu) and not os.path.exists(alt):
            os.makedirs(os.path.dirname(alt), exist_ok=True)
            shutil.move(neu, alt)
            zurueck += 1
        else:
            print(f"  uebersprungen: {neu}")
            fehler += 1
    print(f"{zurueck} Dateien zurueckverschoben, {fehler} uebersprungen.")


def main():
    p = argparse.ArgumentParser(
        description="Sortiert Fotos nach Jahr und Anlass. Loescht nie etwas. "
                    "Ohne --ausfuehren nur Vorschau.")
    p.add_argument("quelle", nargs="?", help="Ordner mit den Fotos")
    p.add_argument("ziel", nargs="?", help="Zielordner (Standard: <quelle>/Sortiert)")
    p.add_argument("--ausfuehren", action="store_true", help="Wirklich kopieren (sonst nur Vorschau)")
    p.add_argument("--verschieben", action="store_true", help="Verschieben statt kopieren")
    p.add_argument("--anlaesse", help="JSON-Datei mit eigenen Anlaessen (Urlaube, Geburtstage ...)")
    p.add_argument("--zuhause", help="Breite,Laenge des Wohnorts, z.B. 51.51,7.46 (sonst automatisch)")
    p.add_argument("--radius", type=float, default=80, help="Ab wie vielen km von zuhause = Urlaub/Ausflug (80)")
    p.add_argument("--aehnliche", action="store_true",
                   help="Auch optisch gleiche Bilder als moegliche Duplikate erkennen (braucht Pillow)")
    p.add_argument("--rueckgaengig", metavar="PROTOKOLL", help="Verschieben anhand des Protokolls rueckgaengig machen")
    a = p.parse_args()

    if a.rueckgaengig:
        rueckgaengig(a.rueckgaengig)
        return
    if not a.quelle:
        p.error("Bitte den Fotoordner angeben.")
    quelle = os.path.abspath(a.quelle)
    ziel = os.path.abspath(a.ziel or os.path.join(quelle, "Sortiert"))
    if not os.path.isdir(quelle):
        p.error(f"Ordner nicht gefunden: {quelle}")

    zeitraeume, jaehrlich = anlaesse_laden(a.anlaesse)

    print(f"Durchsuche {quelle} ...")
    fotos = []
    for i, pfad in enumerate(dateien_finden(quelle, ziel), 1):
        try:
            fotos.append(foto_analysieren(pfad))
        except OSError as e:
            print(f"  nicht lesbar: {pfad} ({e})")
        if i % 500 == 0:
            print(f"  {i} Dateien gelesen ...")
    if not fotos:
        print("Keine Fotos oder Videos gefunden.")
        return
    print(f"{len(fotos)} Fotos/Videos gefunden. Suche Duplikate ...")
    duplikate_finden(fotos, a.aehnliche)

    if a.zuhause:
        zuhause = tuple(float(x) for x in a.zuhause.split(","))
    else:
        zuhause = zuhause_ermitteln(fotos)
    reisen = reisen_bilden(fotos, zuhause, a.radius) if zuhause else []
    if zuhause:
        print(f"Zuhause: {zuhause[0]:.2f}, {zuhause[1]:.2f}  ->  {len(reisen)} Reisen/Ausfluege erkannt")
    else:
        print("Keine GPS-Daten gefunden – Urlaube nur ueber --anlaesse erkennbar.")

    # Plan erstellen
    vergeben, plan = set(), []
    for f in fotos:
        f["anlass"] = sicherer_dateiname(anlass_bestimmen(f, zeitraeume, jaehrlich, reisen))
    for f in sorted(fotos, key=lambda x: (x["datum"], x["pfad"])):
        if "duplikat_von" in f:
            # Duplikat neben Jahr/Anlass des behaltenen Originals legen – so findet man es beim Pruefen
            orig = f["duplikat_von"]
            ordner = os.path.join(ziel, DUPLIKAT_ORDNER, str(orig["datum"].year), orig["anlass"])
        else:
            ordner = os.path.join(ziel, str(f["datum"].year), f["anlass"])
        f["neu"] = freier_zielpfad(os.path.join(ordner, f["name"]), vergeben)
        plan.append(f)

    # Uebersicht
    zaehler = Counter((os.path.relpath(os.path.dirname(f["neu"]), ziel)) for f in plan)
    print("\nGeplante Ordner:")
    for ordner, anzahl in sorted(zaehler.items()):
        print(f"  {anzahl:6d}  {ordner}")
    unsicher = sum(1 for f in plan if f["datum_quelle"].startswith("Dateidatum"))
    duplikate = sum(1 for f in plan if "duplikat_von" in f)
    print(f"\n{duplikate} moegliche Duplikate -> {DUPLIKAT_ORDNER}/")
    if unsicher:
        print(f"{unsicher} Dateien ohne Aufnahmedatum (Jahr nach Dateidatum geschaetzt, siehe Protokoll)")

    # Protokoll
    zeit = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    aktion = "verschoben" if a.verschieben else "kopiert"
    if a.ausfuehren:
        os.makedirs(ziel, exist_ok=True)
        protokoll = os.path.join(ziel, f"protokoll_{zeit}.csv")
    else:
        protokoll = os.path.join(os.getcwd(), f"vorschau_{zeit}.csv")
        aktion = "vorschau"

    fertig = 0
    with open(protokoll, "w", encoding="utf-8-sig", newline="") as pf:
        w = csv.writer(pf, delimiter=";")
        w.writerow(["aktion", "original", "neu", "jahr", "anlass", "aufnahmedatum", "datum_quelle",
                    "duplikat_art", "duplikat_von_original", "duplikat_von_neu"])
        for f in plan:
            status = aktion
            if a.ausfuehren:
                try:
                    os.makedirs(os.path.dirname(f["neu"]), exist_ok=True)
                    if os.path.exists(f["neu"]):  # nie ueberschreiben
                        raise FileExistsError(f["neu"])
                    if a.verschieben:
                        shutil.move(f["pfad"], f["neu"])
                    else:
                        shutil.copy2(f["pfad"], f["neu"])
                    fertig += 1
                except OSError as e:
                    status = f"FEHLER: {e}"
                    print(f"  {status}")
            orig = f.get("duplikat_von")
            w.writerow([status, f["pfad"], f["neu"], f["datum"].year, f["anlass"],
                        f["datum"].strftime("%Y-%m-%d %H:%M:%S"), f["datum_quelle"],
                        f.get("duplikat_art", ""), orig["pfad"] if orig else "", orig["neu"] if orig else ""])

    if a.ausfuehren:
        print(f"\nFertig: {fertig} Dateien {aktion}. Nichts wurde geloescht.")
        print(f"Protokoll: {protokoll}")
        if a.verschieben:
            print(f"Rueckgaengig: python3 {sys.argv[0]} --rueckgaengig \"{protokoll}\"")
    else:
        print(f"\nNUR VORSCHAU – es wurde nichts veraendert. Details: {protokoll}")
        print("Zum Ausfuehren denselben Befehl mit --ausfuehren starten "
              "(kopiert; mit --verschieben wird verschoben).")


if __name__ == "__main__":
    main()
