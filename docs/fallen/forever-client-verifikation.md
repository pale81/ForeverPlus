# Forever-Client-Verifikation vor dem Ingame-Test

**Falle:** Tests mit ausgedachten Mock-Tooltips (z. B. `243 Gesundheit`) werden grün, scheitern aber im echten deutschen Forever-Client an realen Wortlauten (`243 Punkt(e) Gesundheit`, `insgesamt 435 Mana`, `280–360`, `Mana und Gesundheit`), an Forever-eigenen ItemIDs/Warnhinweisen (z. B. `287966–287977`: „Dieser Trank kann nicht für Berufsrezepte verwendet…“) oder an Tastenbindungs-Kollisionen (`[mod:shift]`/`[mod:alt]` im Kampf).

**Effiziente Vorabprüfung (1–2 Befehle, bevor der Nutzer `/rl` macht):**
1. **Echte Client-Texte & Forever-Items prüfen:** Bei jedem Tooltip-/Chat-/Item-Parser reale Strings aus `Cache/ADB/deDE/DBCache.bin`, `ItemSparse*.tmp`, `Spell*.tmp` und `~/ForeverPlus-dev/eg/data/wowf/` ziehen und exakt diese als Testfälle in `tests/suite/` aufnehmen.
2. **APIs & Typen belegen:** In `~/ForeverPlus-dev/wow-ui-source` (`forever`) Signatur, Rückgabewerte und Enums prüfen (z. B. `Enum.TooltipDataLineType.UsageRequirement` statt pauschal „jede rote Zeile blockt“).
3. **Lua-5.1- & Makro-Randfälle prüfen:** Keine PCRE-Quantoren (`*?`, `-?`), En-Dash `–` (`\226\128\147`), Cooldown-Klammern vor Dauer-Checks entfernen, Makro-Modifier dürfen `[combat]` bei `Shift`/`Alt`-Keybinds nicht blockieren.
4. **Live-Fakten bei Fehlern zuerst lesen:** `WTF/Account/*/*/macros-cache.txt`, `SavedVariables/ForeverPlus.lua` und `Logs/` prüfen; komplexe Parser mit einer kleinen On-Demand-Diagnose (z. B. Menüpunkt „Diagnose im Chat“) ausstatten.
