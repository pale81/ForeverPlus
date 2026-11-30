# ForeverPlus – Arbeitsregeln

Addon für WoW Forever (Client 1.60.x, Mainline-12-API, Spieltyp `camelot`). Lua 5.1 im Spiel, kein `io`/`os`.

## Antworten
- Deutsch, kurz, analytisch. Tatsachen, Schlussfolgerungen und Wertungen trennen; Annahmen kennzeichnen.
- Nicht verifizierbares so nennen („nicht verifizierbar“, „im Spiel ungeprüft“); nichts erfinden.
- Priorität: Fehler, die das Ergebnis ändern. Klare Empfehlung statt künstlichem Mittelweg.

## Code
- Handgeschriebene Dateien (Code, Tests, Werkzeuge) höchstens 1000 Zeilen; ausgenommen generierte Dateien in `Data/` und die Locales. Neues in grossen Dateien in eine neue Datei legen statt sie wachsen zu lassen; bestehende grosse Dateien in eigenen Schritten aufteilen, nicht nebenbei.
- Grosse Dateien aufteilen: `python3 tools/split_module.py split <Datei>`, danach `verify <Checkout vor dem Aufteilen> --private <Name>` (gleiche Ausgabe, keine neuen Upvalue-Fehlgriffe), dann `sh tools/check.sh`.
- Spielmechanische Annahmen (Klasse, Volk, Zauber, Stufe, Forever-Abweichungen) vor dem Bau in `docs/wissen/` nachschlagen; fehlt etwas, belegen und dort ergänzen (Regeln in `docs/wissen/README.md`).
- Taint-sicher: nur lesen, eigene Regionen hinzufügen, `hooksecurefunc`; Blizzards geschützte Funktionen nie anfassen.
- Prüfe neue API-Aufrufe gegen den Forever-UI-Quelltext (lokal `~/ForeverPlus-dev/wow-ui-source`, Branch `forever`). Prüfe Secret Values vor Bedingungen, Vergleichen und der Verwendung als Tabellenschlüssel. Für geschützte Arbeit außerhalb des Kampfes gibt es `ns.RunOutOfCombat`. Bei Eingriffen in Blizzard-Oberflächen siehe `docs/fallen/taint-blizzard-zustand.md`.
- Die Ladefolge steht in `ForeverPlus.toc`. Module registrieren sich mit `ns:NewModule`. Nach dem Laden der SavedVariables läuft `OnInitialize`, beim Einloggen `OnLogin`. Gemeinsame UI-Bausteine liegen in `Core/Widgets.lua`, verschiebbare Elemente in `Core/Mover.lua`.
- Jede Funktion bekommt eine Option (Standard sinnvoll wählen). Verschiebbare Elemente starten gesperrt.
- Neue Menüs und Bedienelemente folgen dem originalen WoW-Forever-Stil und nutzen nach Möglichkeit native Blizzard-Elemente. Bei Animationen und Ton Auslöser, Dauer, Überlagerungen und Abschaltbarkeit prüfen. Bei neuen Medien Herkunft und Nutzungsrechte klären.
- Einstellungen einer Funktion immer wenn möglich direkt bei der Funktion selbst zugänglich bzw. einstellbar machen (z. B. Kartenfunktionen wie erkundbare Zonen direkt an der Weltkarte, Minimap-Funktionen direkt an der Minimap usw.), statt sie nur im allgemeinen Einstellungsmenü unterzubringen.
- Eigene Menüabschnitte (z. B. Filter- und Verfolgungsmenüs unter „Zusätze“) immer sauber über `ns.AddSortedMenuEntries` ordnen: Einträge nach Art gruppiert und mit Trennlinien getrennt (einfache Häkchen ohne Pfeil, Häkchen mit Untermenü, Untermenüs, direkte Aktionen), innerhalb jeder Gruppe alphabetisch nach angezeigtem Text (inkl. Umlautsortierung); strukturierte Untermenüs (Titel, Farbauswahl, Radiogruppen wie Größenstufen) behalten ihre feste Reihenfolge.
- Neue Optionen bekommen die NEU-Marke automatisch. Bestehende Optionsschlüssel beibehalten, damit gespeicherte Einstellungen und bereits ausgeblendete Marken erhalten bleiben.
- Texte in `Locales/deDE.lua` und `Locales/enUS.lua`, immer beide. Keine Addon-Namen in Menüs außer aus Urheberrechtsgründen.
- Neue Blizzard-Globale in `.luacheckrc` (`read_globals`).
- Messbar halten: Hooks und Skripte mit `ns.Measured` / `ns.SetUpdate` (siehe `/fp messen`). Prüfe bei häufigen Events unnötige Aufrufe und das Aufräumen von Events und Timern. Für große Durchläufe gibt es `ns.RunSliced`.
- Keine Rückschritte: bestehende Funktionen bleiben, es kommen nur Verbesserungen und neue Punkte dazu.
- README.md (und DATA-SOURCES.md bei Daten) bei jeder Änderung nachziehen.

## Daten
- Eigene Daten statt QuestieDB (bleibt optional). Quellen und Lizenzen: DATA-SOURCES.md.
  GPL-Quellen (cMaNGOS, VMaNGOS, Questie, pfQuest, ForeverTome, ForeverGuide) nicht importieren.
- Generatoren: `tools/build_eg.py`, `build_radar.lua`, `build_points.lua`, `build_database.py`; Spielerbeiträge: `contrib/` und `tools/contrib.py`.

## Prüfen (vor jedem Commit)
`sh tools/check.sh` – Tests (`tests/run.lua`), `luacheck .` und die Prüfung der aufgeteilten Module (`tools/split_module.py audit`) müssen ohne Fehler und mit 0 Warnungen durchlaufen.
Einrichtung einmalig: `sh tools/setup-local.sh`.
Harness: unbekannte Globale sind nachsichtige Platzhalter, die nicht in `_G` landen (ganze Tabellen zuweisen);
`C_Timer.After` läuft sofort; Tests stehen in `tests/suite/` (Aufbau und gemeinsame Variablen: `tests/README.md`); neue Tests in `;(function() … end)()` kapseln (200-Locals-Grenze), eine Datei nie mit `;` beginnen.

Prüfe je nach Änderung auch Reload, vorhandene SavedVariables, Optionswechsel, Kampfgrenzen und fehlende Daten. Nutze bei sprachabhängigem Verhalten zusätzlich `LOC=deDE sh tools/check.sh`.

## Git
- Commits als EphemeraCore, ohne Co-Autor- oder Sitzungszeilen. Keine KI-Erwähnung in Commits, Pull Requests, Code oder Doku.
- Für Commit und direkten Push auf `main` gilt die Projektregel in `AGENTS.md`.

## Im Spiel testen
- Der Ordner liegt im AddOns-Verzeichnis; nach Änderungen `/rl`.
- Fehler: `/fp diagnose` (Bericht zum Kopieren), `/fp fehler`, `/fp messen`; Fehlerprotokolle unter `…/_forever_/Logs/`.
- Gespeicherte Daten: `…/_forever_/WTF/Account/<KONTO>/SavedVariables/ForeverPlus.lua`.
