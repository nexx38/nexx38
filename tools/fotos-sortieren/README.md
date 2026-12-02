# Fotos sortieren – nach Jahr und Anlass

Sortiert alle Fotos und Videos eines Ordners (auch Unterordner) so:

```
Sortiert/
  2023/
    Urlaub 2023-07-12 bis 2023-07-26/
    Geburtstag Anna/
    Weihnachten/
    Screenshots/
    WhatsApp & Messenger/
    Alltag/
  2024/ ...
  _Duplikate_pruefen/      <- mögliche Duplikate, zum Prüfen
  protokoll_<datum>.csv    <- jede Datei: alter Pfad -> neuer Pfad
```

**Es wird nichts gelöscht und nichts überschrieben.**

## Benutzung auf dem Server

Nur Python 3 nötig (auf Linux/NAS meist schon vorhanden).

```bash
# 1. Vorschau – ändert nichts, zeigt nur an, was passieren würde
python3 fotos_sortieren.py /pfad/zu/Fotos

# 2. Ausführen – KOPIERT nach /pfad/zu/Fotos/Sortiert, Originale bleiben
python3 fotos_sortieren.py /pfad/zu/Fotos --ausfuehren

# Eigenes Ziel, eigene Anlässe, auch optisch gleiche Bilder als Duplikat
python3 fotos_sortieren.py /pfad/zu/Fotos /pfad/zu/Fotos_sortiert \
        --anlaesse anlaesse.json --aehnliche --ausfuehren

# Verschieben statt kopieren (spart Platz) – und notfalls rückgängig machen
python3 fotos_sortieren.py /pfad/zu/Fotos --ausfuehren --verschieben
python3 fotos_sortieren.py --rueckgaengig /pfad/zu/Fotos/Sortiert/protokoll_XXXX.csv
```

## Wie wird sortiert?

**Jahr** – aus dem Aufnahmedatum (EXIF), bei Videos aus den Video-Metadaten,
sonst aus dem Dateinamen (`IMG_20230514_…`, `Screenshot_2023-05-14…`,
`IMG-20230514-WA0001`), zuletzt aus dem Dateidatum (im Protokoll als „unsicher“ markiert).

**Anlass** – in dieser Reihenfolge:

| Anlass | Erkennung |
|---|---|
| Screenshots | Dateiname (Screenshot, Bildschirmfoto …) oder PNG ohne Kameradaten |
| Eigene Zeiträume | aus `anlaesse.json` (z. B. „Urlaub Italien“, „Hochzeit“) |
| Geburtstage & Co. | jährliche Termine aus `anlaesse.json` |
| Weihnachten, Silvester & Neujahr | eingebaut (abschaltbar mit `"standard_feiertage": false`) |
| Urlaub / Ausflug | GPS: Fotos > 80 km von zuhause, zusammenhängende Tage = eine Reise. Zuhause wird automatisch erkannt (häufigster Ort) oder mit `--zuhause 51.51,7.46` gesetzt, Entfernung mit `--radius` |
| WhatsApp & Messenger | Dateiname (WhatsApp, Telegram, Signal, Facebook) |
| Alltag | alles andere |

Vorlage für eigene Anlässe: `anlaesse.beispiel.json` kopieren und anpassen.

**Duplikate** – byte-gleiche Dateien immer; mit `--aehnliche` (benötigt
`pip install pillow`) auch verkleinerte oder neu komprimierte Kopien. Behalten wird
jeweils die beste Version (mit Aufnahmedatum, größte Datei); die anderen landen in
`_Duplikate_pruefen/<Jahr>/<Anlass>/`. Im Protokoll steht bei jedem Duplikat, welches
Original behalten wurde.

Ignoriert werden versteckte Dateien sowie Systemordner wie `@eaDir`, `#recycle` (Synology).
