#!/bin/bash
# SPDX-License-Identifier: EUPL-1.2
# Spielt eine neue Version des XMR-Ledgers auf der NAS ein – im Ordner mit compose.yaml und .env.
#
#   sudo bash update-ledger.sh             neueste Ledger-Version von GitHub vorschlagen und nach Rückfrage einspielen
#   sudo bash update-ledger.sh 1.2.0       genau diese Version einspielen
#   sudo bash update-ledger.sh --check     nur anzeigen: Version, compose.yaml und dieses Skript, nichts ändern
#                                          (Rückgabe 0 = aktuell, 3 = Update verfügbar, 1 = Fehler)
#   -y                                     ohne Rückfrage (compose.yaml bleibt dann unverändert)
#   --compose                              compose.yaml ohne Rückfrage durch die Vorlage des Release ersetzen
#
# Ablauf: neue Fassung dieses Skripts anbieten → Image ziehen (vorher wird nichts geändert) → Datenbank sichern
# (SQLite-Backup im laufenden Container, also inkl. WAL) → LEDGER_VERSION in .env setzen → compose.yaml mit der
# Vorlage des Release (deploy/nas/compose.yaml am Tag ledger-vX.Y.Z) abgleichen und nach Rückfrage ersetzen
# (mit Sicherung) → Container neu starten → Log zeigen.
# Die Version bleibt fest in .env eingetragen; das Skript aktualisiert nichts von selbst.
#
# Umgebungsvariablen: MONETA_DIR (Standard: aktueller Ordner), COMPOSE_PROJECT (Standard: monero-pool),
# MONETA_REPO (Standard: nexovaanalytics-oss/Moneta, für Forks), MONETA_NO_SELF_UPDATE=1 (Skript nicht abgleichen).
set -euo pipefail

DIR="${MONETA_DIR:-$PWD}"
PROJECT="${COMPOSE_PROJECT:-monero-pool}"
REPO="${MONETA_REPO:-nexovaanalytics-oss/Moneta}"
RAW="https://raw.githubusercontent.com/$REPO"
SERVICES=(wallet-rpc ledger)
SELF="$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")"

die() { echo "Fehler: $*" >&2; exit 1; }

usage() { sed -n '3,10s/^# \{0,1\}//p' "$0"; }

check_only=0
assume_yes=0
compose_yes=0
target=""
for arg in "$@"; do
  case "$arg" in
    --check) check_only=1 ;;
    -y|--yes) assume_yes=1 ;;
    --compose) compose_yes=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unbekannte Option: $arg (Hilfe: --help)" ;;
    *) [ -z "$target" ] || die "nur eine Version angeben"; target="${arg#ledger-v}"; target="${target#v}" ;;
  esac
done

valid_version() { [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }

# Vergleicht zwei Versionen X.Y.Z; Ausgabe -1, 0 oder 1.
version_cmp() {
  local i a b
  IFS=. read -r -a a <<< "$1"
  IFS=. read -r -a b <<< "$2"
  for i in 0 1 2; do
    if (( a[i] < b[i] )); then echo -1; return; fi
    if (( a[i] > b[i] )); then echo 1; return; fi
  done
  echo 0
}

# Neueste veröffentlichte Ledger-Version (Tag ledger-vX.Y.Z, keine Entwürfe/Vorabversionen ohne X.Y.Z-Form).
latest_version() {
  local json
  json=$(curl -fsSL --max-time 20 -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/$REPO/releases?per_page=30") \
    || die "GitHub nicht erreichbar (https://api.github.com/repos/$REPO/releases)"
  printf '%s\n' "$json" \
    | grep -o '"tag_name"[[:space:]]*:[[:space:]]*"ledger-v[0-9]*\.[0-9]*\.[0-9]*"' \
    | grep -o '[0-9]*\.[0-9]*\.[0-9]*' \
    | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1
}

ask_yes() {  # ask_yes "Frage" – j/J/ja/y = ja; ohne Terminal nein
  local answer
  [ -t 0 ] || return 1
  read -r -p "$1 [j/N] " answer
  case "$answer" in j|J|ja|Ja|y|Y) return 0 ;; *) return 1 ;; esac
}

tmp_files=()
cleanup() { [ ${#tmp_files[@]} -eq 0 ] || rm -f "${tmp_files[@]}"; }
trap cleanup EXIT

# --- Dieses Skript: neue Fassung auf main? ------------------------------------------------------------------
# Das Skript gehört nicht zu einem Ledger-Release, daher Abgleich mit main. Übernommen wird nur nach Rückfrage
# (oder mit -y) und nur, wenn die neue Fassung ein gültiges Bash-Skript ist; danach startet es sich neu.
script_new=0
if [ "${MONETA_NO_SELF_UPDATE:-0}" != 1 ] && [ "${MONETA_SELF_UPDATED:-0}" != 1 ]; then
  self_tmp="$(mktemp)"; tmp_files+=("$self_tmp")
  if curl -fsSL --max-time 20 -o "$self_tmp" "$RAW/main/deploy/nas/update-ledger.sh" \
     && head -n 1 "$self_tmp" | grep -q '^#!/bin/bash' && bash -n "$self_tmp" 2>/dev/null; then
    if ! cmp -s "$self_tmp" "$SELF"; then
      script_new=1
      echo "Neue Fassung von update-ledger.sh auf GitHub: $RAW/main/deploy/nas/update-ledger.sh"
      if [ "$check_only" != 1 ] && { [ "$assume_yes" = 1 ] || ask_yes "Übernehmen und damit weitermachen?"; }; then
        [ -w "$SELF" ] || die "$SELF nicht beschreibbar – mit sudo starten"
        cp -p "$SELF" "$SELF.alt"
        cat "$self_tmp" > "$SELF.neu" && chmod 755 "$SELF.neu" && mv -f "$SELF.neu" "$SELF"
        echo "→ übernommen (vorherige Fassung: $SELF.alt), starte neu …"
        echo
        MONETA_SELF_UPDATED=1 exec bash "$SELF" "$@"
      fi
    fi
  else
    echo "Hinweis: neue Fassung dieses Skripts nicht abrufbar ($RAW/main/deploy/nas/update-ledger.sh) – es geht mit dieser weiter."
  fi
fi

cd "$DIR" || die "Ordner $DIR nicht gefunden"
if [ -f compose.yaml ]; then compose_file=compose.yaml
elif [ -f docker-compose.yml ]; then compose_file=docker-compose.yml
else die "keine compose.yaml in $DIR – im NAS-Ordner des Stacks starten oder MONETA_DIR setzen"
fi
[ -f .env ] || die "keine .env in $DIR"
[ -r .env ] || die "$DIR/.env nicht lesbar – mit sudo starten"
current=$(sed -n 's/^LEDGER_VERSION=//p' .env | tail -n 1 | tr -d "\"' \r")
[ -n "$current" ] || die "LEDGER_VERSION fehlt in $DIR/.env"

if [ -z "$target" ]; then
  target=$(latest_version)
  [ -n "$target" ] || die "keine Ledger-Version (ledger-vX.Y.Z) unter github.com/$REPO/releases gefunden"
  source_note="neueste Version auf GitHub"
else
  source_note="angegeben"
fi
valid_version "$target" || die "ungültige Version: $target (erwartet X.Y.Z)"

# --- compose.yaml mit der Vorlage des Release vergleichen ------------------------------------------------
compose_url="$RAW/ledger-v$target/deploy/nas/compose.yaml"
compose_tmp="$(mktemp)"; tmp_files+=("$compose_tmp")
compose_state=unknown   # same | differs | unknown
if curl -fsSL --max-time 20 -o "$compose_tmp" "$compose_url" && [ -s "$compose_tmp" ]; then
  if cmp -s "$compose_tmp" "$compose_file"; then compose_state=same; else compose_state=differs; fi
fi

echo "Ordner:       $DIR (Projekt $PROJECT)"
echo "Eingetragen:  $current"
echo "Ziel:         $target ($source_note)"
echo "Änderungen:   https://github.com/$REPO/releases/tag/ledger-v$target"
case "$compose_state" in
  same)    echo "compose.yaml: entspricht der Vorlage aus ledger-v$target" ;;
  differs) echo "compose.yaml: weicht von der Vorlage aus ledger-v$target ab ($compose_url)" ;;
  *)       echo "compose.yaml: Vorlage nicht abrufbar ($compose_url)" ;;
esac

show_compose_diff() {
  echo "Unterschied (− hier, + Vorlage):"
  diff -u "$compose_file" "$compose_tmp" | tail -n +3 | head -n 60 | sed 's/^/    /' || true
}

if [ "$check_only" = 1 ]; then
  rc=0
  if valid_version "$current" && [ "$(version_cmp "$current" "$target")" -lt 0 ]; then
    echo "→ Update verfügbar: sudo bash $SELF $target"
    rc=3
  else
    echo "→ Ledger: kein Update nötig."
  fi
  if [ "$compose_state" = differs ]; then
    show_compose_diff
    echo "→ compose.yaml abgleichen: sudo bash $SELF $target (fragt vor dem Ersetzen)"
    rc=3
  fi
  if [ "$script_new" = 1 ]; then
    echo "→ update-ledger.sh: neue Fassung (wird beim nächsten Lauf ohne --check angeboten)"
    rc=3
  fi
  exit "$rc"
fi

[ "$(id -u)" = 0 ] || die "bitte mit sudo starten: sudo bash $SELF ${*:-}"
command -v docker >/dev/null || die "docker nicht gefunden"

version_change=1
if [ "$current" = "$target" ]; then
  version_change=0
  if [ "$compose_state" != differs ]; then
    echo "→ Version $target ist bereits eingetragen – nichts zu tun."
    exit 0
  fi
  echo "→ Version $target ist bereits eingetragen; nur compose.yaml weicht ab."
fi
if [ "$version_change" = 1 ] && valid_version "$current" && [ "$(version_cmp "$current" "$target")" -gt 0 ]; then
  echo
  echo "Achtung: $target ist älter als $current. Datenbank-Migrationen gehen nur vorwärts – eine ältere"
  echo "Version kann mit dem neueren Schema scheitern. Zurück nur zusammen mit der passenden Sicherung."
fi

# compose.yaml: vorab entscheiden und prüfen, ersetzt wird erst nach der Datenbank-Sicherung
replace_compose=0
if [ "$compose_state" = differs ]; then
  echo
  show_compose_diff
  if [ "$compose_yes" = 1 ]; then
    replace_compose=1
  elif [ "$assume_yes" = 1 ]; then
    echo "Hinweis: compose.yaml bleibt unverändert (-y). Ersetzen mit --compose."
  elif ask_yes "compose.yaml durch die Vorlage aus ledger-v$target ersetzen (eigene Änderungen gehen verloren, Sicherung bleibt)?"; then
    replace_compose=1
  else
    echo "compose.yaml bleibt unverändert."
  fi
  if [ "$replace_compose" = 1 ]; then
    cp "$compose_tmp" compose.yaml.neu
    tmp_files+=("$DIR/compose.yaml.neu")
    LEDGER_VERSION="$target" docker compose -p "$PROJECT" -f compose.yaml.neu config -q \
      || die "die Vorlage lässt sich mit dieser .env nicht auswerten – nichts geändert"
  fi
fi

if [ "$version_change" = 0 ] && [ "$replace_compose" = 0 ]; then
  echo "Nichts geändert."
  exit 0
fi

if [ "$assume_yes" != 1 ]; then
  echo
  if [ "$version_change" = 1 ]; then question="Ledger von $current auf $target umstellen?"
  else question="compose.yaml ersetzen und Container neu starten?"; fi
  ask_yes "$question" || { echo "Abgebrochen, nichts geändert."; exit 1; }
fi

echo
echo "1/4 Image $target ziehen …"
LEDGER_VERSION="$target" docker compose -p "$PROJECT" pull "${SERVICES[@]}" \
  || die "Image $target nicht verfügbar (Release-Workflow fertig?) – nichts geändert"

echo "2/4 Datenbank sichern …"
container=$(docker compose -p "$PROJECT" ps -q ledger 2>/dev/null || true)
backup="ledger-vor-$target-$(date +%Y%m%d-%H%M%S).sqlite"
if [ -n "$container" ] && [ "$(docker inspect -f '{{.State.Running}}' "$container" 2>/dev/null)" = true ]; then
  docker exec "$container" python -c \
    "import sqlite3; sqlite3.connect('/data/ledger.sqlite').backup(sqlite3.connect('/data/$backup'))" \
    || die "Sicherung fehlgeschlagen – nichts geändert"
  echo "    ledger/data/$backup"
else
  die "Ledger-Container läuft nicht – Sicherung im laufenden Container nicht möglich. Zuerst starten:
  sudo docker compose -p $PROJECT up -d ledger"
fi

echo "3/4 LEDGER_VERSION=$target in .env eintragen …"
sed -i "s/^LEDGER_VERSION=.*/LEDGER_VERSION=$target/" .env
compose_backup=""
if [ "$replace_compose" = 1 ]; then
  compose_backup="$compose_file.vor-$target-$(date +%Y%m%d-%H%M%S)"
  cp -p "$compose_file" "$compose_backup"
  mv -f compose.yaml.neu compose.yaml
  [ "$compose_file" = compose.yaml ] || mv -f "$compose_file" "$compose_file.ersetzt"
  echo "    compose.yaml ersetzt (Sicherung: $compose_backup)"
fi

if [ "$replace_compose" = 1 ]; then
  echo "4/4 Container neu starten (docker compose up -d: nur geänderte Dienste) …"
  docker compose -p "$PROJECT" up -d
else
  echo "4/4 wallet-rpc und ledger neu starten …"
  docker compose -p "$PROJECT" up -d "${SERVICES[@]}"
fi

sleep 5
echo
echo "Log (Startzeile zeigt Version und DB-Schema):"
container=$(docker compose -p "$PROJECT" ps -q ledger)
docker logs --tail 15 "$container" 2>&1 || true

echo
echo "Fertig: Ledger $current → $target$([ "$replace_compose" = 1 ] && echo ', compose.yaml aus ledger-v'"$target")."
echo "Sicherung: ledger/data/$backup (löschen, wenn alles passt)."
echo "Zurück auf $current (nur zusammen mit der Sicherung, Migrationen gehen nur vorwärts):"
echo "  sudo docker compose -p $PROJECT stop ledger"
echo "  sudo cp ledger/data/$backup ledger/data/ledger.sqlite"
echo "  sudo rm -f ledger/data/ledger.sqlite-wal ledger/data/ledger.sqlite-shm"
echo "  sudo sed -i 's/^LEDGER_VERSION=.*/LEDGER_VERSION=$current/' .env"
if [ -n "$compose_backup" ]; then
  echo "  sudo cp $compose_backup $compose_file"
  [ "$compose_file" = compose.yaml ] || echo "  sudo rm compose.yaml"
  echo "  sudo docker compose -p $PROJECT up -d"
else
  echo "  sudo docker compose -p $PROJECT up -d ${SERVICES[*]}"
fi
