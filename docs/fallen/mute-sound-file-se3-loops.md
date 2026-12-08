# `MuteSoundFile` stoppt bereits laufende SE3-Umgebungsschleifen nicht

**Falle:** `MuteSoundFile(id)` und `UnmuteSoundFile(id)` aktualisieren zwar die interne Stummschaltliste im Forever-Client (1.60.x), beenden aber keine bereits aktiven SE3-Schleifen (Zonenhintergrund, Umgebungs-Emitter, Regen). Auch ein Umschalten von `Sound_EnableAmbience` (`0` → `1`, selbst mit mehreren Sekunden Pause) mutet nur den Ambience-Bus und startet laufende SE3-Schleifen nicht neu – nach dem Wiedereinschalten laufen sie unverändert weiter.

**Beispiel (behoben):**
- `MinimapEmitterSounds` (`Modules/MinimapEmitterSounds.lua`): „Alle Treffer stumm“ setzte die Häkchen und rief `MuteSoundFile` für alle Treffer auf, aber laufende Umgebungsgeräusche liefen weiter (auch nach `Sound_EnableAmbience` `0 → 1`). Erst `Sound_GameSystem_RestartSoundSystem()` lädt das Soundsystem samt SE3-Emittern neu (die `MuteSoundFile`-Liste bleibt dabei erhalten), sodass stummgeschaltete Schleifen sofort dauerhaft aus bleiben.

**Regel:** Nach Änderungen an `MuteSoundFile`/`UnmuteSoundFile` für laufende Umgebungs- oder Wetterschleifen einmalig `Sound_GameSystem_RestartSoundSystem()` aufrufen (bei Massenaktionen einmal am Ende, bei Einzelklicks kurz entprellt, vorherige Vorschau per `StopSound` beenden).
