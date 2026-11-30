#!/bin/bash
# SPDX-License-Identifier: EUPL-1.2
# Steuert XMRig als launchd-Agent. Wird von deploy/mac/install.sh eingerichtet und auch von der
# Menüleisten-App „Moneta Miner“ benutzt.
#
#   moneta-miner.sh start | stop | restart
#   moneta-miner.sh status            Zustand, Autostart, Threads
#   moneta-miner.sh status --plain    dasselbe als key=value (für die App)
#   moneta-miner.sh autostart on|off  XMRig beim Anmelden starten
#   moneta-miner.sh threads [N|all]   Thread-Zahl anzeigen bzw. setzen (läuft XMRig, startet er neu)
#   moneta-miner.sh log [-f]          letzte Zeilen des Logs (bzw. mitlesen)
#   moneta-miner.sh heartbeat         beim gekoppelten Ledger melden (IP, Threads) – läuft nach start automatisch
#   moneta-miner.sh update [--check]  neuen Stand von GitHub holen und install.sh ohne Rückfragen erneut ausführen
set -euo pipefail

LABEL="${MONETA_LABEL:-moneta.xmrig}"
CONF_DIR="${CONF_DIR:-$HOME/.config/moneta}"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG_DIR="$HOME/Library/Logs/Moneta"
LOG="$LOG_DIR/xmrig.log"
LOG_MAX_BYTES=$((10 * 1024 * 1024))
SUPPORT_DIR="${SUPPORT_DIR:-$HOME/Library/Application Support/Moneta}"
INSTALLED="$SUPPORT_DIR/installed"   # von install.sh geschrieben: commit, date, repo, installed, dirty
API_PORT="${API_PORT:-18000}"
DOMAIN="gui/$(id -u)"

die() { echo "$*" >&2; exit 1; }
need_plist() { [ -f "$PLIST" ] || die "LaunchAgent fehlt: $PLIST – zuerst deploy/mac/install.sh ausführen"; }
loaded() { launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; }
# Nicht geladen (gestoppt) ist kein Fehler: launchctl print scheitert dann, pid bleibt leer.
pid() { { launchctl print "$DOMAIN/$LABEL" 2>/dev/null || true; } | awk '$1 == "pid" && $2 == "=" {print $3; exit}'; }

cpu_count() { sysctl -n hw.ncpu 2>/dev/null || getconf _NPROCESSORS_ONLN; }

autostart_state() {
  [ -f "$PLIST" ] || { echo 0; return; }
  if [ "$(plutil -extract RunAtLoad raw -o - "$PLIST" 2>/dev/null)" = "true" ]; then echo 1; else echo 0; fi
}

threads_state() {
  local t=""
  [ -r "$CONF_DIR/threads" ] && t="$(tr -d '[:space:]' < "$CONF_DIR/threads")"
  echo "${t:-all}"
}

# installed_get commit|date|repo|installed|dirty – Wert aus der Stand-Datei von install.sh
installed_get() {
  [ -r "$INSTALLED" ] || return 0
  awk -F= -v k="$1" '$1 == k { sub(/^[^=]*=/, ""); print; exit }' "$INSTALLED"
}

# „b4e2e10 vom 27.11.2026“ bzw. „unbekannt“ (vor dem Update-Befehl installiert)
version_text() {
  local c d
  c="$(installed_get commit)"
  d="$(installed_get date)"
  if [ -z "$c" ]; then echo "unbekannt"; return; fi
  if [[ "$d" =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})$ ]]; then
    d="${BASH_REMATCH[3]}.${BASH_REMATCH[2]}.${BASH_REMATCH[1]}"
  fi
  printf '%s%s%s\n' "${c:0:7}" "${d:+ vom $d}" "$([ "$(installed_get dirty)" = 1 ] && echo ' (mit lokalen Änderungen)')"
}

ledger_url() {
  [ -r "$CONF_DIR/ledger" ] && tr -d '[:space:]' < "$CONF_DIR/ledger" || true
}

# Meldet dem Ledger (nach der Kopplung) die aktuelle IP und Thread-Einstellung; übernimmt eine geänderte IP.
heartbeat() {
  local url ip token t
  url="$(ledger_url)"
  [ -n "$url" ] || die "Kein Ledger gekoppelt ($CONF_DIR/ledger fehlt)"
  [ -r "$CONF_DIR/xmrig-token" ] || die "Token-Datei fehlt"
  token="$(tr -d '[:space:]' < "$CONF_DIR/xmrig-token")"
  ip="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || true)"
  t="$(threads_state)"
  case "$t" in all|[0-9]*) ;; *) t=all ;; esac
  local body="{\"threads\":\"$t\""
  if [[ "$ip" =~ ^[0-9.]+$ ]]; then body="$body,\"url\":\"http://$ip:$API_PORT\""; fi
  body="$body}"
  local resp name
  resp="$(curl -sS -m 5 -X POST -H "Content-Type: application/json" -H "Authorization: Bearer $token" \
    --data "$body" "$url/api/heartbeat")"
  echo "$resp"
  # Gerätenamen aus dem Ledger übernehmen (XMRig-Login für die Zuordnung der Auszahlungen; gilt ab dem nächsten Start)
  name="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("name") or "")' "$resp" 2>/dev/null || true)"
  if [ -n "$name" ] && [ "$name" != "$( { [ -r "$CONF_DIR/name" ] && head -n 1 "$CONF_DIR/name"; } || true )" ]; then
    printf '%s\n' "$name" > "$CONF_DIR/name"
  fi
}

rotate_log() {
  mkdir -p "$LOG_DIR"
  if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt "$LOG_MAX_BYTES" ]; then
    mv -f "$LOG" "$LOG.1"
  fi
}

start() {
  need_plist
  rotate_log
  loaded || launchctl bootstrap "$DOMAIN" "$PLIST"
  [ -n "$(pid)" ] || launchctl kickstart "$DOMAIN/$LABEL" || true   # Erfolg zeigt die PID-Prüfung
  local p=""
  for _ in 1 2 3 4 5 6; do
    p="$(pid)"
    [ -n "$p" ] && break
    sleep 0.5
  done
  if [ -z "$p" ]; then
    echo "XMRig ist nicht gestartet. Letzte Log-Zeilen:" >&2
    tail -n 5 "$LOG" >&2 2>/dev/null || true
    exit 1
  fi
  echo "XMRig läuft (PID $p)."
  if [ -n "$(ledger_url)" ]; then (heartbeat || true) >/dev/null 2>&1 & fi
}

stop() {
  if loaded; then
    launchctl bootout "$DOMAIN/$LABEL"
  fi
  echo "XMRig gestoppt."
}

restart() {
  if [ -n "$(pid)" ]; then
    rotate_log
    launchctl kickstart -k "$DOMAIN/$LABEL"
    echo "XMRig neu gestartet."
    if [ -n "$(ledger_url)" ]; then (heartbeat || true) >/dev/null 2>&1 & fi
  else
    start
  fi
}

status() {
  local p state
  p="$(pid)"
  if [ -n "$p" ]; then state=running; else state=stopped; fi
  if [ "${1:-}" = "--plain" ]; then
    printf 'state=%s\npid=%s\nautostart=%s\nthreads=%s\ncpus=%s\nledger=%s\npaired=%s\nversion=%s\n' \
      "$state" "$p" "$(autostart_state)" "$(threads_state)" "$(cpu_count)" "$(ledger_url)" \
      "$([ -e "$CONF_DIR/paired" ] && echo 1 || echo 0)" "$(version_text)"
    return
  fi
  if [ "$state" = running ]; then echo "XMRig läuft (PID $p)"; else echo "XMRig gestoppt"; fi
  if [ "$(autostart_state)" = 1 ]; then echo "Autostart: an"; else echo "Autostart: aus"; fi
  echo "Threads:   $(threads_state) (von $(cpu_count))"
  echo "Log:       $LOG"
  echo "Stand:     $(version_text)"
  if [ -n "$(ledger_url)" ]; then
    echo "Ledger:    $(ledger_url) ($([ -e "$CONF_DIR/paired" ] && echo gekoppelt || echo nicht gekoppelt))"
  fi
}

autostart() {
  need_plist
  case "${1:-}" in
    on)  plutil -replace RunAtLoad -bool true "$PLIST";  echo "Autostart an (ab der nächsten Anmeldung)." ;;
    off) plutil -replace RunAtLoad -bool false "$PLIST"; echo "Autostart aus." ;;
    *)   die "Aufruf: $0 autostart on|off" ;;
  esac
}

threads() {
  local n="${1:-}"
  if [ -z "$n" ]; then threads_state; return; fi
  if [ "$n" != all ]; then
    case "$n" in *[!0-9]*) die "Thread-Zahl muss eine Zahl oder 'all' sein" ;; esac
    { [ "$n" -ge 1 ] && [ "$n" -le "$(cpu_count)" ]; } || die "Thread-Zahl muss zwischen 1 und $(cpu_count) liegen"
  fi
  mkdir -p "$CONF_DIR"
  echo "$n" > "$CONF_DIR/threads"
  echo "Threads: $n"
  if [ -n "$(pid)" ]; then restart; fi
}

log() {
  [ -f "$LOG" ] || die "Noch kein Log: $LOG"
  if [ "${1:-}" = "-f" ]; then tail -n 20 -f "$LOG"; else tail -n "${1:-50}" "$LOG"; fi
}

# Holt den neuen Stand von GitHub (nur deploy/mac ist für den Mac relevant) und führt install.sh ohne
# Rückfragen mit den gespeicherten Einstellungen erneut aus. --check vergleicht nur (Rückgabe 3 = Update da).
update() {
  local check=0 force=0 arg
  for arg in "$@"; do
    case "$arg" in
      --check) check=1 ;;
      --force) force=1 ;;
      *) die "Aufruf: $0 update [--check|--force]" ;;
    esac
  done
  local repo inst remote branch changes
  repo="$(installed_get repo)"
  [ -n "$repo" ] || repo="${MONETA_REPO_DIR:-$HOME/Moneta}"
  [ -f "$repo/deploy/mac/install.sh" ] && git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 \
    || die "Kein Moneta-Checkout unter $repo – mit MONETA_REPO_DIR=<Pfad> angeben (git clone https://github.com/nexovaanalytics-oss/Moneta.git)"
  inst="$(installed_get commit)"
  echo "Installiert: $(version_text)"
  echo "Checkout:    $repo ($(git -C "$repo" rev-parse --abbrev-ref HEAD), $(git -C "$repo" log -1 --format='%h vom %cd' --date=format:%d.%m.%Y))"
  echo "Quelle:      $(git -C "$repo" remote get-url origin 2>/dev/null || echo '–')"
  git -C "$repo" fetch -q origin main || die "GitHub nicht erreichbar (git fetch origin main in $repo)"
  remote="$(git -C "$repo" rev-parse FETCH_HEAD)"
  echo "GitHub main: $(git -C "$repo" log -1 --format='%h vom %cd' --date=format:%d.%m.%Y "$remote")"

  if [ -n "$inst" ] && git -C "$repo" cat-file -e "$inst^{commit}" 2>/dev/null; then
    if [ "$force" = 0 ] && { git -C "$repo" diff --quiet "$inst" "$remote" -- deploy/mac \
         || git -C "$repo" merge-base --is-ancestor "$remote" "$inst"; }; then
      echo "→ Aktuell: keine Änderungen an deploy/mac seit dem installierten Stand."
      return 0
    fi
    changes="$(git -C "$repo" log --oneline --no-merges "$inst..$remote" -- deploy/mac)"
    if [ -n "$changes" ]; then
      echo "Neu für den Mac:"
      printf '%s\n' "$changes" | sed 's/^/  /'
    fi
  else
    echo "→ Installierter Stand unbekannt (eingerichtet vor dem Update-Befehl) – einmal aktualisieren."
  fi
  if [ "$check" = 1 ]; then
    echo "→ Update verfügbar: $0 update"
    return 3
  fi

  branch="$(git -C "$repo" rev-parse --abbrev-ref HEAD)"
  [ "$branch" = main ] || die "Der Checkout steht auf '$branch' – update nur auf main (git -C \"$repo\" switch main)."
  git -C "$repo" diff --quiet && git -C "$repo" diff --cached --quiet \
    || die "Lokale Änderungen in $repo – erst sichern oder verwerfen (git -C \"$repo\" status)."
  git -C "$repo" merge -q --ff-only "$remote" \
    || die "main lässt sich nicht vorspulen (eigene Commits?) – git -C \"$repo\" status prüfen."
  echo "Checkout auf $(git -C "$repo" log -1 --format=%h) gebracht. Starte install.sh ohne Rückfragen …"
  # exec: install.sh ersetzt dabei diese Datei; die Shell liest danach nicht mehr aus ihr.
  # Firewall nur ohne sudo prüfen; fehlt die Freigabe (z. B. nach brew upgrade xmrig), nennt install.sh die Befehle.
  exec env FIREWALL="${FIREWALL:-n}" MEASURE=n /bin/bash "$repo/deploy/mac/install.sh" < /dev/null
}

cmd="${1:-status}"
[ $# -gt 0 ] && shift
case "$cmd" in
  start|stop|restart|status|autostart|threads|log|heartbeat|update) "$cmd" "$@" ;;
  -h|--help|help) sed -n '3,13p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) die "Unbekannter Befehl: $cmd (start|stop|restart|status|autostart|threads|log|heartbeat|update)" ;;
esac
