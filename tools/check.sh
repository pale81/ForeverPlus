#!/bin/sh
# Tests und luacheck. Aufruf im Addon-Ordner: sh tools/check.sh
set -eu
cd "$(dirname "$0")/.."
DEV="${FP_DEV:-$HOME/ForeverPlus-dev}"
LUA=""
# Lua 5.1 kommt aus $DEV/lua51 (gebaut von setup-local.sh, Homebrew fuehrt lua@5.1 nicht mehr) oder aus dem PATH.
for name in "$DEV/lua51/bin/lua" lua5.1 lua-5.1 lua51 /opt/homebrew/opt/lua@5.1/bin/lua5.1 /opt/homebrew/opt/lua@5.1/bin/lua-5.1 /usr/local/opt/lua@5.1/bin/lua5.1 /usr/local/opt/lua@5.1/bin/lua-5.1 lua; do
	if command -v "$name" >/dev/null 2>&1 && "$name" -v 2>&1 | grep -q "Lua 5\.1"; then LUA="$name"; break; fi
done
[ -n "$LUA" ] || { echo "Lua 5.1 fehlt: sh tools/setup-local.sh"; exit 1; }
export QUESTIEDB="${QUESTIEDB:-$DEV/QuestieDB/}"
[ -d "$QUESTIEDB" ] || { echo "QuestieDB fehlt in $QUESTIEDB: sh tools/setup-local.sh"; exit 1; }
OUT="$(mktemp)"
ERR="$(mktemp)"
trap 'rm -f "$OUT" "$ERR"' EXIT
(cd tests && "$LUA" run.lua ..) >"$OUT" 2>"$ERR" || {
	[ -s "$ERR" ] && cat "$ERR"
	tail -n 10 "$OUT"
	echo "TESTS FEHLGESCHLAGEN"
	exit 1
}
tail -n 3 "$OUT"
command -v luacheck >/dev/null 2>&1 || { echo "luacheck fehlt: sh tools/setup-local.sh"; exit 1; }
luacheck . >"$OUT" 2>&1 || { tail -n 30 "$OUT"; echo "LUACHECK FEHLGESCHLAGEN"; exit 1; }
tail -n 2 "$OUT"
sh tools/test_autopull.sh >"$OUT" 2>&1 || { cat "$OUT"; echo "AUTOPULL-TEST FEHLGESCHLAGEN"; exit 1; }
# Aufgeteilte Module (ns.<Name>Private): was die Tests nicht sicher bemerken, z. B. veraltete Kopien.
command -v python3 >/dev/null 2>&1 || { echo "python3 fehlt"; exit 1; }
python3 tools/test_split_module.py >"$OUT" 2>&1 || { tail -n 20 "$OUT"; echo "SPLIT-TESTS FEHLGESCHLAGEN"; exit 1; }
python3 tools/split_module.py audit >"$OUT" 2>&1 || { cat "$OUT"; echo "AUFGETEILTE MODULE FEHLERHAFT"; exit 1; }
tail -n 1 "$OUT"
python3 tools/check_line_limits.py >"$OUT" 2>&1 || { cat "$OUT"; echo "ZEILENLIMIT UEBERSCHRITTEN"; exit 1; }
tail -n 1 "$OUT"
