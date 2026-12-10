# Spielwissen für WoW Forever

Belegte Spielregeln (Klassen, Völker, Zauber, Forever-Abweichungen), damit sie nicht jedes Mal neu gesucht werden.

## Regeln
- Vor jeder spielmechanischen Annahme hier per grep suchen (`grep -rn -i '<Begriff>' docs/wissen`).
- Fehlt der Eintrag: in der Quelle unten belegen und hier ergänzen. Unbelegtes kommt nicht hinein.
- Jeder Eintrag nennt Quelle, Client-Build und Datum. Widerspricht eine neuere Quelle, den Eintrag ersetzen, nicht ergänzen.
- Offene Fragen stehen getrennt unter „Offen“ in der jeweiligen Datei.

## Wo was steht
| Frage | Quelle |
|---|---|
| Was eine Spieler-Abkürzung bedeutet (SdM, SdK, BoM …) | `abkuerzungen.md`, Namen aus `SpellName` mit `&locale=deDE` |
| Welche Klasse hat welchen Zauber | Client-Tabelle `SkillLineAbility` (Spalten `Spell`, `SkillLine`, `ClassMask`), siehe `klassen.md` |
| Was ein Lehrer lehrt, ab welcher Stufe | `Data/TrainerSpells.lua` (bisher nur Schamane) |
| Welche Menge einer Zutat ein Handwerksrezept direkt verbraucht | `SpellReagents` und `SkillLineAbility`, Forever-Build `1.60.1.71037` (geprüft am 30.11.2026), Quellen und Grenzen unter „Reagent uses“ in `DATA-SOURCES.md` |
| Wie viele Stück eine Herstellung mindestens ergibt | `CraftingRecipeSchematic.quantityMin` in `Blizzard_APIDocumentationGenerated/TradeSkillUITypesDocumentation.lua`, Forever-Build `1.60.1.71037` (geprüft am 04.12.2026) |
| Quests mit Klassen-, Volks-, Stufenbedingungen | `Data/Database.lua` (`startGate`), `Data/QuestsEG.lua`. Die alten Fraktionsmasken in `startGate` sind 77 für die Allianz und 178 für die Horde. Der [EG-Link-Questcache für Build 1.60.1.70938](https://github.com/JIVESCORP/eg-link-output-wowf/blob/30c3bb9c8e792208feab362357471603dc51e12e/data/wowf/1.60.1.70938/quests.enUS.json) belegt für Quest 92596 das Allianz-Bit des Hohen Ordens (32) und für Quest 92595 das Horde-Bit der Windformer (33). Geprüft am 09.12.2026. |
| Namen und Besitzer von Dienern, Gildennamen | `UnitOwnerGUID` und `UnitIsOtherPlayersPet` aus der Forever-API sowie Tooltip-Zeilentyp `UnitOwner`. Die schwebenden Namen steuern die Blizzard-CVars `UnitNamePlayerGuild`, `UnitNameGuildTitle` und `UnitName…MinionName` bzw. die Werte für Pets, Guardians und Totems. Der Client unterstützt temporäre Overrides über `C_CVar.SetTempCVar` und `RemoveTempCVar` (Blizzards Gamepad-Code). Forever-FrameXML (`Blizzard_Commentator.lua`, `Nameplates.lua`) und [CVar-Übersicht](https://warcraft.wiki.gg/wiki/Console_variables), geprüft am 10.12.2026. |
| Zielname und schwebende NPC-Namen | Forever setzt den sichtbaren Namen in `TargetFrame.TargetFrameContent.TargetFrameContentMain.Name`. `UnitFrame_Update` schreibt den Namen beim Zielwechsel und beim Neuaufbau des Porträts. Die schwebenden NPC-Namen nutzen die separaten CVars aus `Blizzard_SettingsDefinitions_Frame/Nameplates.lua`. Ergänzend führt Forever `UnitNameFocused` für den Fokusnamen. Forever-FrameXML (`Blizzard_UnitFrame/Camelot/TargetFrame.lua`, `Mainline/UnitFrame.lua`) und [Forever-CVar-Liste](https://zephras.com/forever/enUS/cvar/), geprüft am 10.12.2026. |
| Beute von Gegnern, Händlerwaren | `Data/LootEG.lua`, `Data/VendorItemsEG.lua` |
| Gegner und unbekannte NPCs im RP-Modus erkennen | Der Forever-Client liefert über `UnitCreatureType` die Kreaturenart und über `PARTY_KILL` die GUIDs von Angreifer und Ziel, soweit sie lesbar sind. Für NPCs ohne lesbares `UnitRace` verbindet `tools/build_rp_npc_races.py` beobachtete Modelle mit Volk und Geschlecht aus den Clienttabellen. Aktualisierung und Quellen in `DATA-SOURCES.md`. [PARTY_KILL](https://warcraft.wiki.gg/wiki/Event:PARTY_KILL) und die lokale Forever-API-Dokumentation (`UnitDocumentation.lua`), geprüft am 10.12.2026. |
| Dungeons, Bosse, Stufen | `Data/Instances.lua`, `Data/DungeonJournal*.lua`, `Data/ZoneLevels.lua` |
| Einstieg und Abschluss von Karten-Geheimnissen | `Data/MapDiscoveries.lua` und „Map discoveries“ in `DATA-SOURCES.md`. Belegt für WoW Forever, Stand 04.12.2026. Quest- und Gegenstands-IDs sind mit den dort verlinkten Forever-Datensätzen und `Data/QuestRewardsEG.lua` abgeglichen. |
| Orte, Gasthäuser, Flug- und Schiffsrouten | `Data/Places.lua`, `Data/Inns.lua`, `Data/TransportPaths.lua` |
| Warum ein Flug am Reittier scheitert und ob Addons absitzen dürfen | Fehler `ERR_TAXIPLAYERALREADYMOUNTED` (deDE „Ihr sitzt bereits auf einem Reittier! Sitzt erst mal ab.“, enUS „You are already mounted! Dismount first.“) aus [GlobalStrings](https://wago.tools/db2/GlobalStrings?build=1.60.1.71309), kommt über `UI_ERROR_MESSAGE` (errorType, message). `Dismount` steht in `PlayerScriptDocumentation.lua` ohne Schutz- oder Secret-Kennzeichen, Blizzards `/dismount` ruft es auf, warcraft.wiki.gg führt es für Forever 1.60.1 ohne Schutzhinweis. Die Flugkarte öffnet bei `TAXIMAP_OPENED` (`Blizzard_Game/Mainline/EventImplementation.lua`). Build `1.60.1.71309`, geprüft am 07.12.2026; im Spiel ungeprüft. |
| Welche Etappen die Flugkarte für ein Ziel auswählt | Blizzards `TaxiFrame.lua` und `FM_FlightPathDataProvider.lua` lesen mit `GetNumRoutes` und `TaxiGetNodeSlot` die Start- und Zielpunkte jeder Etappe. Forever-FrameXML, Build `1.60.1.71139`, geprüft am 07.12.2026. |
| Welche Taschen als normale Plätze zählen, wo das Spiel freie Plätze zeigt | `C_Container.GetContainerNumFreeSlots(bag)` gibt als zweiten Wert die Taschenfamilie; Blizzard zählt nur Familie `0` als Platz für beliebige Gegenstände (`Blizzard_StoreUI/Blizzard_Shared_StoreUISecure.lua`, `Blizzard_CatalogShop.lua`). Die Zahl am Rucksack (`MainMenuBarBackpackButton.FreeSlots`, Format `"(%s)"`) zeigt die CVar `displayFreeBagSlots` (Häkchen in `Blizzard_SettingsDefinitions_Frame/Camelot/InterfaceOverrides.lua`), gezählt mit `C_Container.CalculateTotalNumberOfFreeBagSlots` (`Blizzard_MainMenuBarBagButtons/Shared/MainMenuBarBagButtons.lua`). Forever-FrameXML, Build `1.60.1.71139`, geprüft am 07.12.2026. Offen: ob `CalculateTotalNumberOfFreeBagSlots` Spezialtaschen mitzählt (im C-Code, nicht einsehbar). |
| Talent-Vorlagen | `Data/TalentPresets.lua` |
| Welche Emotes bereits eine Stimme haben | Bei Menschen (Volk 1), Zwergen (Volk 3), Nachtelfen (Volk 4) und Gnomen (Volk 7) dieselben 30 registrierten Emotes für beide Geschlechter. 217 weitere sind stumm. [EmotesTextSound](https://wago.tools/db2/EmotesTextSound?build=1.60.1.71309) und die registrierten Tokens in Blizzards `ChatEmoteConstants.lua`, Build `1.60.1.71309`, geprüft am 08.12.2026. |
| Was ein Essen beim Sattwerden gibt | Tooltip im Spiel bzw. `https://nether.wowhead.com/forever/de/tooltip/item/<ID>`. Forever-Speisen („Nahrhaftes Mahl“, Zauber 1249508) geben nach 10 Sek. Essen „satt“ für 15 Min.: meist einen Wert (Ausdauer, Intelligenz, Stärke, Beweglichkeit, Willenskraft, Rüstung, Zauberschaden, Heilkraft, Angriffskraft, kritische Trefferchance), bei 7 Gegenständen eine Berufsfertigkeit (z. B. Stoppelfühlerwels 4593: 8 Angelfertigkeit; Golddorntee 10841: 15 Kräuterkunde), bei Westfall-Eintopf (733) und Süßtatzenmarmelade (267341) 15 % Tempo nur in Westfall bzw. Hyjal; dazu fast immer 5 % mehr Erfahrung aus Siegen. Manche Mengen stehen mit Nachkommastelle („151.2 Mana“). Alle Texte: `tests/consume_items.lua`. Wowhead-Forever-Datenbank, geprüft am 04.12.2026, Client-Build dort nicht angegeben. |
| Blizzard-API, Templates, Atlanten, Schriften | `~/ForeverPlus-dev/wow-ui-source` (Branch `forever`) |
| Herkunft und Lizenz der Daten | `DATA-SOURCES.md` |
| Wie ein Vorratsmakro im Kampf einen Gegenstand auswählt | `/use` wählt mit `SecureCmdOptionParse` einen Gegenstand und ein Ziel und versucht anschließend genau diese Aktion. Makrobedingungen kennen Kampfzustand und Modifikatortasten, aber keine Taschenbestände. Deshalb werden die Gegenstände vor dem Kampf im Makro hinterlegt und Taschenänderungen im Kampf nach Kampfende übernommen. Forever-FrameXML, `Blizzard_ChatFrameBase/Shared/SlashCommands.lua`, Build `1.60.1.71346`, und [Makrobedingungen](https://warcraft.wiki.gg/wiki/Macro_conditionals), geprüft am 09.12.2026. |

## Client-Tabellen abfragen
Alle Tabellen des Clients als CSV, Build passend zum Client wählen (die Kopfzeilen in `Data/` nennen ihn):

```sh
curl -s "https://wago.tools/db2/<Tabelle>/csv?build=1.60.1.71037" -o <Tabelle>.csv
```
