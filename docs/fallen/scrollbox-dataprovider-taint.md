# Blizzard-`ScrollBox` / `DataProvider`: Taint bis `InvokeInitializers` (Secret-Value-Fehler im Kampf)

**Falle:** Ruft Addon-Code auf einer Blizzard-`ScrollBox` Methoden wie `provider:Sort(...)`, `box:SetDataProvider(...)`,
`box:FullUpdate(...)` oder `view:DataProviderContentsChanged()` auf – oder verändert `provider.collection` direkt –,
entstehen zwei dauerhafte Taint-Pfade:

1. **`provider.collection` wird verunreinigt:** `DataProviderMixin:Sort` (`Blizzard_SharedXML/DataProvider.lua`) sortiert
   `self.collection` im verunreinigten Pfad. Später liest `ScrollBoxListViewMixin:ValidateDataRange` diese Einträge,
   taintet `AcquireInternal` → `self.initializers` und `frame.GetElementData` → `secureexecuterange` führt den
   Blizzard-Initializer (`button:Init(elementData)`) verunreinigt aus.
2. **`OnSizeChanged` wird verunreinigt neu gesetzt:** `OnSort` / `OnDataChanged` ruft `ScrollBoxBaseMixin:FullUpdateInternal()`
   (`Blizzard_SharedXML/Shared/Scroll/ScrollBox.lua`) im verunreinigten Pfad auf. Dort sichert Blizzard
   `local oldOnSizeChanged = self:GetScript("OnSizeChanged")`, löscht das Skript und setzt es am Ende per
   `self:SetScript("OnSizeChanged", oldOnSizeChanged)` neu – aus Addon-Taint heraus. Ab diesem Moment läuft jedes spätere
   `OnSizeChanged` → `Update` → `InvokeInitializers` bis `/reload` verunreinigt.

Sobald der Initializer im Kampf eine 12.0-Secret-Value-API aufruft (z. B. `UnitAttackPower("player")` in
`Blizzard_UIPanels_Game/Camelot/PaperDollFrameStats.lua:393`), schlägt Blizzards eigene Arithmetik mit
`attempt to perform arithmetic on local 'base' (a secret number value, while execution tainted by 'ForeverPlus')` fehl.

**Beispiel (behoben):** `Modules/StatRank.lua` rief im `SetDataProvider`-Hook von `CharacterStatsPaneScrollBox.ScrollBox`
`provider:Sort(...)` auf. Beim Öffnen des Charakterfensters (`C`) im Kampf feuerte `CharacterFrame:Expand()` anschließend
`ScrollBox:OnSizeChanged` → `Update` → `InvokeInitializers` → `PaperDollFrame_SetAttackPower` verunreinigt und warf einen
Lua-Fehler auf `base + posBuff + negBuff`.

**Regel:** Blizzard-`ScrollBox`-Instanzen, deren `DataProvider` (`collection`, `Sort`, `SetDataProvider`, `FullUpdate`)
und deren Initializer niemals aus Addon-Code mutieren, wenn im Initializer Kampf- oder geschützte Werte gelesen werden.
Nur lesend darauf zugreifen (`GetDataProvider`, `GetCollection`, `ForEachFrame`), nachgelagert über
`ScrollUtil.AddInitializedFrameCallback` (isoliert über `CallbackRegistryMixin` / `AttributeDelegate` +
`secureexecuterange`) eigene Regionen/Formatierungen anbringen und Zeilen-Zustand in einer eigenen schwachen Tabelle statt
auf Blizzards Pool-Frames speichern.
