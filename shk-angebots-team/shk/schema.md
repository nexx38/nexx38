# shkdb – Schema- und API-Referenz für das Angebots-Team

Alle Agenten nutzen **nur** die hier stehenden Namen. Jeder Eintrag hat einen Status:

- ✅ **VERIFIZIERT**: live aus der shkdb gelesen (über die n8n-MCP-Tools) oder in `server.js` gefunden
- ⚠️ **UNBESTÄTIGT**: Annahme. Agenten dürfen damit **nicht schreiben**. Lesen ist nur mit Fehlerbehandlung erlaubt.

Wer einen ⚠️-Eintrag prüft, korrigiert ihn hier und setzt ✅. Danach braucht es keine weitere Änderung, denn die Agenten lesen diese Datei bei jedem Lauf.

Letzte Prüfung: 2026-11-15 (n8n-MCP, read-only). `server.js` lag nicht vor.

---

## 1. Zugriffswege

| Weg | Tool / Aufruf | Rechte | Status |
|---|---|---|---|
| Kunden suchen (Name, `%` = alle) | `mcp__SHK_Innovation_n8n__Postgres` `{kundenname}` | lesen | ✅ |
| Angebote eines Kunden | `mcp__SHK_Innovation_n8n__Postgres1` `{kunden_id}` | lesen | ✅ |
| Offene Rechnungen eines Kunden | `mcp__SHK_Innovation_n8n__Postgres2` `{kunden_id}` | lesen | ✅ |
| Nächste Termine eines Kunden | `mcp__SHK_Innovation_n8n__Postgres3` `{kunden_id}` | lesen | ✅ |
| Termine der nächsten X Tage | `mcp__SHK_Innovation_n8n__Postgres4` `{tage}` | lesen | ✅ |
| Datum/Uhrzeit | `mcp__SHK_Innovation_n8n__SHK_Datum` | – | ✅ |
| SHK-Generator-API (server.js) | `$SHK_API_BASE` (z. B. `http://<NAS-IP>:3000`) | lesen + schreiben | ⚠️ |

**Es gibt aktuell kein MCP-Tool, das schreibt.** Schreiben geht nur über die server.js-API, und nur, wenn die Endpunkte unten auf ✅ stehen.

## 2. Tabellen

### `kunden` ✅ (Spalten live gelesen)
| Spalte | Typ (beobachtet) | Bemerkung |
|---|---|---|
| `id` | uuid | PK |
| `vorname` | text, nullable | bei Firmen `null` |
| `nachname` | text | bei Firmen = Firmenname |
| `firma` | text, nullable | `""` oder `null` möglich |
| `email` | text, nullable | |
| `telefon` | text, nullable | |
| `mobil` | text, nullable | |
| `strasse` | text | inkl. Hausnummer |
| `plz` | text | |
| `ort` | text | |

### `angebote` ✅ (Spalten aus `Postgres1` gelesen)
| Spalte | Typ (beobachtet) | Bemerkung |
|---|---|---|
| `id` | uuid | PK |
| `kunden_id` | uuid | FK → `kunden.id` (Filter von `Postgres1`) |
| `angebotsnummer` | text | Format `A-NNN` (z. B. `A-084`), fortlaufend |
| `titel` | text | z. B. „Angebot: Schadensbehebung Rohrbruch“ |
| `status` | text | gesehen: `Abgerechnet`, `Abgelehnt`. **Neue Angebote immer `Entwurf`** |
| `brutto` | numeric (als String geliefert) | Bruttosumme |
| `gueltig_bis` | date, nullable | |
| `erstellt_am` | timestamp | |

⚠️ Vermutlich gibt es weitere Spalten (`netto`, `mwst`, `bemerkung`, …). Sie sind nicht bestätigt.

### `angebot_positionen` ⚠️ (Name und Spalten angenommen)
| Spalte (Annahme) | Bemerkung |
|---|---|
| `id` | uuid |
| `angebot_id` | FK → `angebote.id` |
| `pos_nr` | int / text (`1.01`) |
| `gewerk` | text |
| `beschreibung` | text |
| `menge` | numeric |
| `einheit` | text |
| `einzelpreis` | numeric, netto |
| `gesamtpreis` | numeric, netto |
| `artikel_id` | FK → `artikel.id`, nullable |

### `artikel` / `preislisten` ⚠️ (Name und Spalten angenommen)
| Spalte (Annahme) | Bemerkung |
|---|---|
| `id` | uuid |
| `artikelnummer` | text |
| `bezeichnung` | text |
| `lieferant` | `Gottschall` · `Heinrich Schmidt` · `Richter+Frenzel` |
| `ek_netto` | numeric |
| `einheit` | text |
| `preis_stand` | date: Basis für die Prüfung „Preis älter als X Tage“ |

## 3. server.js-Endpunkte ⚠️ (alle angenommen, Datei lag nicht vor)

| Zweck | Methode + Pfad (Annahme) | Wer darf |
|---|---|---|
| Kunden suchen | `GET /api/kunden?search=` | kunden-agent |
| Kunde anlegen | `POST /api/kunden` | kunden-agent (nur nach Rückfrage) |
| Artikel suchen | `GET /api/artikel?search=&lieferant=` | preis-agent |
| Angebot anlegen | `POST /api/angebote` (Body inkl. `status: "Entwurf"`) | **nur** angebots-agent |
| Positionen anlegen | `POST /api/angebote/:id/positionen` | **nur** angebots-agent |
| Angebot lesen | `GET /api/angebote/:id` | alle lesenden Agenten |
| Angebot löschen | `DELETE /api/angebote/:id` | nur Orchestrator, nur für Test-Entwürfe |
| **Versand / PDF-Mail / Statuswechsel** | z. B. `POST /api/angebote/:id/send`, `PATCH …/status` | **niemand. Nur Tamer manuell** |

### Endpunkte prüfen (auf dem Rechner mit server.js)
```bash
grep -nE "app\.(get|post|put|patch|delete)\(|router\.(get|post|put|patch|delete)\(" /pfad/zu/server.js
grep -nE "FROM|INSERT INTO|UPDATE " /pfad/zu/server.js | grep -oiE "(from|into|update) +[a-z_]+" | sort -u
```
Das Ergebnis in Abschnitt 2 und 3 eintragen und ⚠️ auf ✅ setzen. Die Agenten bauen dann automatisch auf den echten Namen auf.

## 4. Fallback, solange Schreiben nicht möglich ist
Ist ein Schreib-Endpunkt ⚠️ oder nicht erreichbar, speichert der angebots-agent den Entwurf als Datei unter
`~/.claude/shk/entwuerfe/<entwurfsnummer>.json` (Status `Entwurf`). Die Datei ist so aufgebaut, dass sie 1:1 per `POST /api/angebote` nachgereicht werden kann. Die Zusammenfassung weist deutlich auf „**nicht in DB gespeichert**“ hin.
