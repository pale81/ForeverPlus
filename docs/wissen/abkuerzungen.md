# Abkürzungen der Spieler

Deutsche Spieler kürzen Zauber mit den Anfangsbuchstaben des deutschen Namens ab, Artikel klein: *Segen der Macht* → **SdM**. Englisch entsprechend: *Blessing of Might* → **BoM**, *Seal of Righteousness* → **SoR**. Die Regel ist Spielergebrauch, keine Client-Angabe. Die Namen unten sind belegt.

Vorgehen bei einer unbekannten Abkürzung: Klasse und Zusammenhang bestimmen (Buff-Leiste, Siegel, Aura), dann hier oder in `SpellName` (deDE) nach passenden Anfangsbuchstaben suchen. Doppeldeutige Kürzel nachfragen oder aus dem Zusammenhang entscheiden (z. B. eine Buff-Rangliste im DPS-Simulator → Segen).

## Belegt: Paladin
Namen aus `SpellName` (Locale `deDE`), Klassenzugehörigkeit aus `SkillLineAbility` (ClassMask 2), Build 1.60.1.71037, geprüft 2026-11-28.

| Kürzel | Zauber (ID) | Englisch |
|---|---|---|
| SdM | Segen der Macht (`19740`), Großer Segen der Macht (`25782`, „gSdM“) | BoM |
| SdK | Segen der Könige (`20217`), Großer Segen der Könige (`25898`) | BoK |
| SdW | Segen der Weisheit (`19742`), Großer Segen der Weisheit (`25894`) | BoW |
| SdF | Segen der Freiheit (`1044`) | BoF |
| SdS | Segen des Schutzes (`1022`) | BoP |
| SdO | Segen der Opferung (`6940`) | BoSac |
| SdR | Siegel der Rechtschaffenheit (`20154`) | SoR |
| SdB | Siegel des Befehls (`20375`) | SoC |
| SdK | Siegel des Kreuzfahrers (`21082`) | SotC |
| SdW | Siegel der Weisheit (`20166`) | SoW |
| SdL | Siegel des Lichts (`20165`) | SoL |
| SdG | Siegel der Gerechtigkeit (`20164`) | SoJ |
| SdF | Siegel des Furors (`1311649`, Forever-eigen) | – |
| HdG | Hammer der Gerechtigkeit (`853`) | HoJ |
| HdZ | Hammer des Zorns (`24275`) | HoW |
| HL | Heiliges Licht (`635`) | HL |
| LB | Lichtblitz (`19750`) | FoL |
| HZ | Heiliger Zorn (`2812`) | – |
| HA | Handauflegung (`633`) | LoH |
| – | Gottesschild (`642`, „Bubble“), Göttlicher Schutz (`498`), Richturteil (`20271`), Weihe (`26573`), Exorzismus (`879`), Zorn der Gerechtigkeit (`25780`), Buße (`20066`), Göttlicher Sturm (`407778`) | DS (Gottesschild), Judgement, Cons, RF, Repentance, DS (Göttlicher Sturm) |
| – | Auren: Hingabe (`465`), Vergeltung (`7294`), Konzentration (`19746`), Schatten-/Frost-/Feuerwiderstand (`19876`/`19888`/`19891`) | Devo, Ret Aura, Conc |

**Doppeldeutig:** SdK (Segen der Könige / Siegel des Kreuzfahrers), SdW (Segen / Siegel der Weisheit), SdF (Segen der Freiheit / Siegel des Furors), DS (Divine Shield / Divine Storm). In einer Segen-Empfehlung heisst SdK fast immer *Segen der Könige*.

## Offen
- Segen des Lichts (`19977`) und Segen der Rettung (`1038`) stehen in `SkillLineAbility` (ClassMask 2), aber ohne Eintrag in `SpellName` deDE dieses Builds. Deutsche Namen im Spiel prüfen.
