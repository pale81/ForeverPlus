# APIs mit `HasRestrictions = true`

**Tatsache:** `C_RecentAllies.TryRequestRecentAlliesData` (in `Blizzard_APIDocumentationGenerated/RecentAlliesDocumentation.lua` mit `HasRestrictions = true` markiert) löste aus `Roleplay: OnLogin` beim ersten Login nach einem vollen Spielstart `ADDON_ACTION_FORBIDDEN: UNKNOWN()` aus. Nach `/rl` kam die Meldung nicht, weil die Daten dann schon geladen waren und die Abfrage übersprungen wurde.

- `pcall` hilft nicht: der Aufruf wird blockiert und das Event feuert trotzdem.
- Die Blizzard-Meldung nennt nur den Addon-Namen. Die Funktion erscheint als `UNKNOWN()`.

**Regel:** Funktionen mit `HasRestrictions = true` in der API-Dokumentation nicht aus Addon-Code aufrufen. Stattdessen auf das passende Event warten (hier `RECENT_ALLIES_DATA_READY`), das kommt, sobald Blizzard die Daten selbst lädt.

**Diagnose:** `/fp fehler` zeigt verbotene Aufrufe mit Ladeschritt (z. B. `[Roleplay: OnLogin]`). Nach `/rl` oder `/quit` steht dazu der Stack in `ForeverPlusDB.blockedLog`.
