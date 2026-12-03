#!/bin/sh
# Prueft "sh tools/autopull.sh run" an Beispiel-Repos: offene Arbeit bleibt erhalten, alles andere wird nachgezogen.
# Aufruf im Addon-Ordner: sh tools/test_autopull.sh (laeuft in tools/check.sh mit)
set -eu
SCRIPT="$(cd "$(dirname "$0")" && pwd)/autopull.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export FP_AUTOPULL_LOG="$TMP/log" GIT_CONFIG_NOSYSTEM=1 HOME="$TMP"
git config --global user.name Test
git config --global user.email test@example.invalid
git config --global init.defaultBranch main

fail() { echo "autopull: $*"; exit 1; }
check() { [ "$(cat "$1")" = "$2" ] || fail "$1: erwartet '$2', ist '$(cat "$1")'"; }

# Quelle (origin) und Spielordner (clone mit tools/autopull.sh darin).
git init -q "$TMP/src"
cd "$TMP/src"
mkdir tools
cp "$SCRIPT" tools/autopull.sh
printf 'a\nb\nc\nd\ne\n' > shared.lua
echo clean1 > clean.lua
echo gone1 > gone.lua
echo wip1 > clash.lua
echo keep > staged.lua
echo stale1 > stale.lua
git add -A && git commit -qm eins
git clone -q "$TMP/src" "$TMP/game"
echo stale2 > stale.lua && git commit -qam zwischen
cd "$TMP/game"

# Offene Arbeit im Spielordner.
printf 'A\nb\nc\nd\ne\n' > shared.lua          # oben geaendert, oben im Ursprung nichts
echo lokal > clash.lua                           # ueberschneidet sich mit dem Ursprung
echo eigen > untracked.lua                       # nicht im Ursprung
echo stale2 > "$TMP/game/stale.lua"              # veraltete Kopie eines committeten Zwischenstands

# Neuer Stand im Ursprung.
cd "$TMP/src"
printf 'a\nb\nc\nd\nE\n' > shared.lua
echo clean2 > clean.lua
git rm -q gone.lua
echo neu > added.lua
echo wip2 > clash.lua
echo stale3 > stale.lua
printf '#!/bin/sh\n' > tools/run.sh && chmod 755 tools/run.sh
git add -A && git commit -qm zwei
NEW="$(git rev-parse HEAD)"

cd "$TMP/game"
OLD="$(git rev-parse HEAD)"
sh tools/autopull.sh run
check shared.lua "$(printf 'A\nb\nc\nd\nE')"
check clean.lua clean2
check added.lua neu
[ ! -e gone.lua ] || fail "gone.lua sollte entfernt sein"
[ -x tools/run.sh ] || fail "tools/run.sh sollte ausfuehrbar sein"
check clash.lua lokal
check untracked.lua eigen
check stale.lua stale3
[ "$(git rev-parse HEAD)" = "$OLD" ] || fail "HEAD darf bei offener Ueberschneidung nicht vorruecken"
grep -q "offen.*clash.lua" "$TMP/log" || fail "Ueberschneidung fehlt im Protokoll"

# Ein zweiter Lauf ohne neuen Commit und ohne Aenderung an den offenen Dateien rechnet nicht neu.
lines="$(wc -l < "$TMP/log")"
sh tools/autopull.sh run
[ "$(wc -l < "$TMP/log")" = "$lines" ] || fail "unveraenderter Stand sollte nicht neu bearbeitet werden"
check shared.lua "$(printf 'A\nb\nc\nd\nE')"

# Ueberschneidung aufgeloest: HEAD rueckt vor, die offene Arbeit bleibt als einzige Aenderung.
echo wip2 > clash.lua
sh tools/autopull.sh run
[ "$(git rev-parse HEAD)" = "$NEW" ] || fail "HEAD sollte auf dem neuen Stand sein"
[ "$(git diff --name-only)" = "shared.lua" ] || fail "nur shared.lua sollte geaendert bleiben: $(git diff --name-only)"
check shared.lua "$(printf 'A\nb\nc\nd\nE')"

# Gestagte Aenderungen: Dateien ja, HEAD nein.
echo staged2 > staged.lua && git add staged.lua
cd "$TMP/src" && echo clean3 > clean.lua && git commit -qam drei && cd "$TMP/game"
sh tools/autopull.sh run
check clean.lua clean3
[ "$(git rev-parse HEAD)" = "$NEW" ] || fail "HEAD darf bei gestagten Aenderungen nicht vorruecken"
[ "$(git diff --cached --name-only)" = "staged.lua" ] || fail "der Index muss erhalten bleiben"
git reset -q && git checkout -q -- staged.lua
sh tools/autopull.sh run
[ "$(git rev-parse HEAD)" = "$(git -C "$TMP/src" rev-parse HEAD)" ] || fail "HEAD sollte nach dem Entstagen vorruecken"

# Eigene Commits: nichts anfassen.
git commit -qm eigen --allow-empty
cd "$TMP/src" && echo clean4 > clean.lua && git commit -qam vier && cd "$TMP/game"
sh tools/autopull.sh run
check clean.lua clean3
grep -q "eigene Commits" "$TMP/log" || fail "eigene Commits fehlen im Protokoll"
echo "autopull OK"
