# ForeverPlus

- Die Arbeitsregeln für Code, Daten und Tests stehen in `tools/local/rules.md`.
- Prüfe jede Aufgabe mit `sh tools/check.sh` und den für die Aufgabe nötigen Funktionsprüfungen. Sobald die Aufgabe fehlerfrei läuft und alle Prüfungen ohne Fehler oder Warnungen bestehen, committe alle dazugehörigen Projektdateien und pushe direkt zu `origin/main` (`pale81/ForeverPlus`). Prüfe danach, ob der Commit auf GitHub in `main` angekommen ist.
- Bei Fehlern, Warnungen oder fehlgeschlagenen Prüfungen bleiben die betroffenen Änderungen lokal. Melde das konkrete Problem. Prüfe nach der Behebung erneut und pushe direkt, sobald die Aufgabe fehlerfrei läuft.

## Entwicklung und Delegation

GPT-6.2 Sol mit High Reasoning ist der Projektstandard. Für besonders schwierige oder folgenreiche Aufgaben kann der Nutzer GPT-6.2 Astra mit High Reasoning im Modellwähler oder per `codex -m gpt-6.2-astra` wählen.

1. Lege vor der Umsetzung überprüfbare Akzeptanzkriterien und die Teststrategie fest. Leite sie aus dem normalen Spielablauf, betroffenen Optionen und relevanten Randfällen ab.
2. Der Hauptagent bearbeitet Routineaufgaben selbst. Bei konkretem Risiko für Taint, gespeicherte Daten oder andere schwerwiegende Regressionen sowie bei ausdrücklich gewünschtem Review beauftragt er einen Subagenten mit Sol/High für eine unabhängige Prüfung des fertigen Diffs. Gib ihm nur Akzeptanzkriterien, Prüffrage und relevante Pfade oder den Diff. Starte ihn möglichst ohne Chatverlauf. Er arbeitet lesend, delegiert nicht weiter und meldet konkrete Befunde mit Datei, Auslöser und Auswirkung. Der Hauptagent entscheidet über Befunde, ändert Projektdateien und führt Git-Schreiboperationen aus. Falls kein Subagent verfügbar ist, prüft er selbst und nennt die fehlende unabhängige Prüfung.
3. Prüfe zuerst mit Quelltext, vorhandenen Daten und Tests. Verwende den WoW-Client nur für notwendige Prüfungen, die sich offline nicht klären lassen. Vermerke im Ergebnis, welche relevanten Punkte im Spiel ungeprüft sind.
