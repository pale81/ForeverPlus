#!/bin/sh
# Holt neue Versionen von ForeverPlus automatisch (macOS): ein Hintergrundauftrag fuehrt alle 30 Sekunden
# "sh tools/autopull.sh run" im Addon-Ordner aus. Danach genuegt /rl im Spiel.
#
#   sh tools/autopull.sh install     einrichten (einmalig, im Addon-Ordner ausfuehren)
#   sh tools/autopull.sh status      zeigt, ob der Auftrag laeuft, und die letzten Zeilen des Protokolls
#   sh tools/autopull.sh uninstall   entfernt den Auftrag
#   sh tools/autopull.sh run         einmal nachziehen (das tut der Auftrag)
#
# "run" schuetzt offene Arbeit im Ordner (andere Sitzungen arbeiten oft ungesichert darin):
# - Dateien ohne eigene Aenderung bekommen den neuen Stand.
# - Dateien mit eigener Aenderung werden mit dem neuen Stand zusammengefuehrt (git merge-file), aber nur, wenn
#   sich die Aenderungen nicht ueberschneiden. Sonst bleiben sie unveraendert und stehen im Protokoll.
# - HEAD und Index ruecken erst vor, wenn keine Datei uebersprungen wurde und nichts gestaged ist; bis dahin
#   versucht jeder Lauf die uebrigen Dateien erneut.
# - Eigene Commits, laufende Git-Vorgaenge (Merge, Rebase, index.lock) oder ein anderer Zweig: es passiert nichts.
# Restrisiko: Schreibt eine Sitzung genau im Moment des Ersetzens in dieselbe Datei, kann ihre Aenderung verloren
# gehen (vor dem Schreiben wird erneut geprueft, das Fenster ist kurz).
set -eu

DIR="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="com.foreverplus.autopull"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="${FP_AUTOPULL_LOG:-$HOME/Library/Logs/ForeverPlus-autopull.log}"
BRANCH="${FP_BRANCH:-main}"
REMOTE="${FP_REMOTE:-origin}"

log() {
	echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
}

# Blob-ID einer Datei in einem Commit, leer wenn es sie dort nicht gibt.
blob_in() {
	git rev-parse -q --verify "$1:$2" 2>/dev/null || true
}

# Blob-ID der Datei im Ordner, leer wenn sie fehlt (oder ein Ordner ist).
blob_here() {
	if [ -f "$1" ] && [ ! -L "$1" ]; then git hash-object -- "$1"; fi
}

# Schreibt Inhalt aus $2 nach $1, mit Modus aus dem Zielcommit; nur wenn $1 seit dem Lesen ($3) unveraendert ist.
replace() {
	path="$1" source="$2" expected="$3" mode="$4"
	if [ "$(blob_here "$path")" != "$expected" ]; then
		return 1
	fi
	mkdir -p "$(dirname "$path")"
	tmp="$(dirname "$path")/.autopull.$$.tmp"
	cat "$source" > "$tmp"
	if [ "$mode" = "100755" ]; then chmod 755 "$tmp"; else chmod 644 "$tmp"; fi
	mv -f "$tmp" "$path"
}

run() {
	cd "$DIR"
	gitdir="$(git rev-parse --git-dir)"
	if [ -e "$gitdir/index.lock" ] || [ -e "$gitdir/MERGE_HEAD" ] || [ -e "$gitdir/REBASE_HEAD" ] \
		|| [ -d "$gitdir/rebase-merge" ] || [ -d "$gitdir/rebase-apply" ] || [ -e "$gitdir/CHERRY_PICK_HEAD" ]; then
		return 0
	fi
	if [ "$(git symbolic-ref -q HEAD || true)" != "refs/heads/$BRANCH" ]; then
		return 0
	fi
	git fetch -q "$REMOTE" "$BRANCH" 2>> "$LOG" || { log "fetch fehlgeschlagen"; return 0; }
	old="$(git rev-parse HEAD)"
	new="$(git rev-parse "$REMOTE/$BRANCH")"
	[ "$old" = "$new" ] && return 0
	if ! git merge-base --is-ancestor "$old" "$new"; then
		log "uebersprungen: $BRANCH hat eigene Commits, die nicht auf $REMOTE/$BRANCH liegen"
		return 0
	fi

	work="$(mktemp -d)"
	trap 'rm -rf "$work"' EXIT
	git -c core.quotepath=off diff --name-only --no-renames "$old" "$new" > "$work/paths"
	updated=0 merged=0 skipped=""
	while IFS= read -r path; do
		oldb="$(blob_in "$old" "$path")"
		newb="$(blob_in "$new" "$path")"
		here="$(blob_here "$path")"
		[ "$here" = "$newb" ] && continue
		mode="$(git ls-tree "$new" -- "$path" | cut -c1-6)"
		if [ "$here" = "$oldb" ]; then
			# Keine eigene Aenderung: neuer Stand oder entfernen.
			if [ -z "$newb" ]; then
				rm -f "$path"
			else
				git cat-file blob "$newb" > "$work/new"
				replace "$path" "$work/new" "$here" "$mode" || { skipped="$skipped $path"; continue; }
			fi
			updated=$((updated + 1))
			continue
		fi
		# Eigene Aenderung: dreifach zusammenfuehren, nur ohne Ueberschneidung.
		if [ -z "$here" ] || [ -z "$newb" ]; then
			skipped="$skipped $path"
			continue
		fi
		if [ -n "$oldb" ]; then git cat-file blob "$oldb" > "$work/base"; else : > "$work/base"; fi
		git cat-file blob "$newb" > "$work/theirs"
		cp "$path" "$work/ours"
		if git merge-file -q -p "$work/ours" "$work/base" "$work/theirs" > "$work/result" 2> /dev/null \
			&& replace "$path" "$work/result" "$here" "$mode"; then
			merged=$((merged + 1))
		else
			skipped="$skipped $path"
		fi
	done < "$work/paths"

	short="$(git rev-parse --short "$new")"
	if [ -n "$skipped" ]; then
		log "$short: $updated aktualisiert, $merged zusammengefuehrt; offen (Ueberschneidung mit offener Arbeit):$skipped"
		return 0
	fi
	if ! git diff --cached --quiet "$old"; then
		log "$short: $updated aktualisiert, $merged zusammengefuehrt; HEAD bleibt, weil Aenderungen gestaged sind"
		return 0
	fi
	# Index war gleich HEAD: HEAD und Index ruecken vor, der Ordner bleibt wie er ist.
	git reset -q "$new"
	log "$short: $updated aktualisiert, $merged zusammengefuehrt"
}

case "${1:-}" in
run)
	run
	;;
install)
	[ -d "$DIR/.git" ] || [ -f "$DIR/.git" ] || { echo "Kein Git-Ordner: $DIR"; exit 1; }
	mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
	cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key><string>$LABEL</string>
	<key>ProgramArguments</key>
	<array>
		<string>/bin/sh</string>
		<string>$DIR/tools/autopull.sh</string>
		<string>run</string>
	</array>
	<key>EnvironmentVariables</key>
	<dict>
		<key>PATH</key><string>/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin</string>
	</dict>
	<key>StartInterval</key><integer>30</integer>
	<key>RunAtLoad</key><true/>
	<key>StandardOutPath</key><string>$LOG</string>
	<key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
EOF
	launchctl unload "$PLIST" 2>/dev/null || true
	launchctl load "$PLIST"
	echo "Eingerichtet: alle 30 s wird $BRANCH in $DIR nachgezogen. Protokoll: $LOG"
	;;
uninstall)
	launchctl unload "$PLIST" 2>/dev/null || true
	rm -f "$PLIST"
	echo "Entfernt."
	;;
status)
	if launchctl list | grep -q "$LABEL"; then echo "Laeuft ($LABEL)."; else echo "Nicht eingerichtet."; fi
	[ -f "$LOG" ] && tail -n 5 "$LOG" || true
	;;
*)
	echo "Aufruf: sh tools/autopull.sh install | status | uninstall | run"
	exit 1
	;;
esac
