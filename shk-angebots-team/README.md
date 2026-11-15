# SHK-Angebots-Team (Claude Code Subagenten)

`/angebot <Anfragetext>` führt eine Anfrage in 7 Schritten bis zum geprüften **Entwurf**. Freigabe, Statuswechsel und Versand macht nur Tamer.

```
anfrage-analyst → kunden-agent → technik-pruefer → preis-agent → foerder-agent* → angebots-agent → qualitaets-pruefer
                                                                   (*nur bei Wärmeerzeuger/WP)
```

| Agent | Aufgabe | Tools | Schreibt |
|---|---|---|---|
| anfrage-analyst | Text/Fotos/Aufmaß → Leistungsliste + Rückfragen | Read, Glob, Grep | – |
| kunden-agent | Kunde in `kunden`, frühere `angebote`, Rechnungen, Termine | Read, n8n-Postgres (lesen) | – |
| technik-pruefer | Heizlast-Plausibilität, fehlende Posten ergänzen | Read, Glob, Grep | – |
| preis-agent | EK nach Lieferanten-Priorität, Kalkulation über shk_kalk.py | Read, Write, Bash, Glob, Grep | nur Laufordner |
| foerder-agent | BEG/KfW aus `foerderung.json`, Wirtschaftlichkeit | Read, Write, Bash | nur Laufordner |
| angebots-agent | Angebot bauen, speichern **nur als Entwurf** | Read, Write, Bash, n8n-Postgres1 | API (wenn ✅) oder Entwurfsdatei |
| qualitaets-pruefer | Ampel-Liste | Read, Glob, Grep, n8n-Postgres1 | – |

## Dateien
- `agents/*.md` → `~/.claude/agents/`
- `commands/angebot.md` → `~/.claude/commands/`
- `shk/shk-config.json`: Stundensätze, 20 % Aufschlag, 19 % MwSt, Lieferanten-Priorität, Margen-Ziele, Pflichtposten
- `shk/foerderung.json`: Fördersätze mit `stand_datum` (Warnung ab 3 Monaten)
- `shk/schema.md`: Tabellen- und API-Namen (✅ verifiziert / ⚠️ unbestätigt)
- `shk/tools/shk_kalk.py`: `kalk`, `foerder`, `check` rechnen deterministisch, damit das Sprachmodell nichts im Kopf rechnet
- `test/testlauf-2026-11-15.md`: Protokoll des Testfalls

## Installation (auf dem Rechner mit Claude Code)
```bash
./install.sh          # legt vor dem Überschreiben <datei>.bak an
```
Danach Claude Code neu starten.

## Vor dem ersten echten Einsatz
1. **schema.md**: Die Endpunkte von `server.js` und die Tabellen `angebot_positionen`, `artikel`/`preislisten` prüfen (grep-Befehle stehen in der Datei) und auf ✅ setzen. Solange sie ⚠️ sind, schreibt der angebots-agent nur eine Entwurfsdatei, nicht in die DB.
2. **shk-config.json**: Stundensätze und interne Lohnkosten eintragen, `_verifiziert: true` setzen.
3. **foerderung.json**: Mit dem KfW-Merkblatt 458 abgleichen, `offiziell_verifiziert: true` setzen und `stand_datum` aktualisieren.
4. Umgebungsvariablen: `SHK_API_BASE` (z. B. `http://<NAS-IP>:3000`), optional `SHK_SERVER_JS` (Pfad zur server.js für den Endpunkt-Abgleich).
