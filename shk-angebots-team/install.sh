#!/usr/bin/env bash
# Installiert das SHK-Angebots-Team nach ~/.claude (agents, commands, shk).
# Existiert eine Zieldatei bereits mit anderem Inhalt, wird vorher <datei>.bak angelegt
# (bei vorhandener .bak mit Zeitstempel).
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
DST="${CLAUDE_HOME:-$HOME/.claude}"

copy() {  # copy <quelle> <ziel>
  local s="$1" d="$2"
  mkdir -p "$(dirname "$d")"
  if [ -f "$d" ]; then
    if cmp -s "$s" "$d"; then echo "  = $d (unveraendert)"; return; fi
    local bak="$d.bak"; [ -e "$bak" ] && bak="$d.$(date +%Y%m%d-%H%M%S).bak"
    cp -p "$d" "$bak"; echo "  ! Backup: $bak"
  fi
  cp "$s" "$d"; echo "  + $d"
}

echo "Agenten:";  for f in "$SRC"/agents/*.md;   do copy "$f" "$DST/agents/$(basename "$f")"; done
echo "Commands:"; for f in "$SRC"/commands/*.md; do copy "$f" "$DST/commands/$(basename "$f")"; done
echo "Config/Tools:"
for f in shk-config.json foerderung.json schema.md tools/shk_kalk.py; do copy "$SRC/shk/$f" "$DST/shk/$f"; done
chmod +x "$DST/shk/tools/shk_kalk.py"
mkdir -p "$DST/shk/entwuerfe" "$DST/shk/laeufe"
echo "Fertig. Claude Code neu starten, damit /angebot und die Agenten geladen werden."
