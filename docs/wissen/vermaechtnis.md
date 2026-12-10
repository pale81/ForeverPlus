# Vermächtnisbäume (Legacy)

## Belegt
- Drei Bäume mit je eigener `TraitTree`-ID, alle über `C_Traits`: Berufe 1187, Abenteuer 1188, dritter Baum 1189 (`LEGACY_TREE_PROGRESSION_ID`, Planer-Seiten nennen ihn „Resourcefulness“). Währung `LEGACY_POINTS_TRAIT_CURRENCY_ID` 4225, Ruf-Track 2802, Talentknoten „Talented“ 110298. Quelle: `Blizzard_APIDocumentationGenerated/LegacyConstantsDocumentation.lua`, Forever-FrameXML (Branch `forever`), geprüft am 10.12.2026.
- Blizzards Fenster `LegacySystemFrame` (Addon `Blizzard_LegacySystem`, LoadOnDemand) zeigt immer einen Baum in `TreePage.LegacyTreeTraitPanel` (`TalentFrameBaseTemplate`); Auswahl über `LegacyTreeData[i].treeID`, Config je Baum über `C_Traits.GetConfigIDByTreeID`. Die Punkte liest Blizzard aus `C_Traits.GetTreeCurrencyInfo` des ersten Baums (`quantity`, `maxQuantity` als „seasonal cap“ im Tooltip). Quelle: `Blizzard_LegacyTree.lua`, `Blizzard_LegacySystemUtil.lua`, geprüft am 10.12.2026.
- Stufen: Stufe 1 offen, Stufe 2 nach 5 Punkten im selben Baum, Stufe 3 nach 10. Je Charakter höchstens 16 ausgegebene Punkte zum Start; 65 Herausforderungen zu je 1 Punkt (kontoweit). Quellen: [WoW Forever Talent Calculator, Legacy Talents](https://wowforevertalentcalculator.org/tools/legacy-talents) (Daten aus Beta-Build 1.60.1.70425) und [allthings.how](https://allthings.how/wow-forever-best-legacy-talents/), beide gelesen am 10.12.2026.
- Perks (englische Namen, Höchstrang, Bedingung) laut denselben Quellen:
  - Abenteuer: Well Rested 5, Thrill of Adventure 5; ab 5: High Alert 2, Talented 5 (Well Rested 5/5), Field Guide 3, Field Medicine 2; ab 10: Frequent Flier 1 (Field Guide voll).
  - Dritter Baum: Gourmand 3, The Quick and the Dead 2, Reinforce 5; ab 5: For Great Honor 5, Diplomat 5, Permanence 2 (Gourmand); ab 10: Reagent Economy 1 (The Quick and the Dead 2/2).
  - Berufe: Working Overtime 5, Bountiful Harvest 5; ab 5: Master Chef 5, Bartering 2, Luremaster 2, Performance Bonus 3 (Bountiful Harvest); ab 10: Dedicated Study 1 (Bartering 2/2).
  - Je Baum zwei weitere, noch nicht enthüllte Plätze.

## Offen
- Knoten-IDs, Zauber-IDs und deutsche Namen der Perks (ohne sie keine Standardverteilungen im Planer).
- Ob `maxQuantity` der Vermächtnispunkte die Ausgabegrenze je Charakter (16) ist; der Planer nimmt sie als Obergrenze.
- Kosten je Rang (Quellen rechnen 1 Punkt je Rang; der Planer liest `C_Traits.GetNodeCost`).
- Ob die Stufenbedingung nur Punkte früherer Stufen zählt (der Planer rechnet so, wie bei den Klassentalenten).
