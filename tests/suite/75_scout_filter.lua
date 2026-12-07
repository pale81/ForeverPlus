-- Scout: specific herb/ore filter in WorldMap filter menu (ns.AddSortedMenuEntries),
-- fishing pools (fishing loot) and treasure chests recording & toggles, Shift-gated tooltip details
-- with MODIFIER_STATE_CHANGED live refresh, and secret-value guards.
(function()
	local Scout = ns:GetModule("Scout")
	local LootSources = ns:GetModule("LootSources")
	local WM = ns:GetModule("WorldMap")
	local L = ns.L
	assert(Scout and LootSources and WM, "Scout, LootSources, and WorldMap loaded")

	-- Defaults & new = true option flags
	assert(Scout.db.gatherHerbs == true and Scout.db.gatherOre == true
		and Scout.db.gatherFishing == true and Scout.db.gatherChests == true
		and Scout.db.gatherTooltipShift == true and Scout.db.gatherFilter == "",
		"Scout new defaults enabled with Shift-only tooltip details")
	local newFlags = {}
	for _, opt in ipairs(Scout.options or {}) do
		if opt.key and opt.new == true then
			newFlags[opt.key] = true
		end
	end
	for _, key in ipairs({ "gatherHerbs", "gatherOre", "gatherFishing", "gatherChests", "gatherTooltipShift" }) do
		assert(newFlags[key], "Scout option marked new = true: " .. key)
	end

	-- Save globals and DB state
	local saved = {
		gatherNodes = ns.db.gatherNodes,
		gatherObjectNames = ns.db.gatherObjectNames,
		lootSources = ns.db.lootSources,
		lootCount = LootSources.count,
		cMap = C_Map,
		cItem = C_Item,
		cSpell = C_Spell,
		enumLootSlot = Enum.LootSlotType,
		getNumLoot = GetNumLootItems,
		getLootType = GetLootSlotType,
		getLootLink = GetLootSlotLink,
		getLootSource = GetLootSourceInfo,
		isFishing = IsFishingLoot,
		unitGUID = UnitGUID,
		isShift = IsShiftKeyDown,
		getTime = GetTime,
		getServerTime = GetServerTime,
		gameTooltip = GameTooltip,
		tooltipLeft1 = GameTooltipTextLeft1,
		worldMap = WorldMapFrame,
		issecret = issecretvalue,
		filterMenu = WM.db.filterMenu,
		dbCopy = {},
	}
	for k, v in pairs(Scout.db) do
		saved.dbCopy[k] = v
	end

	local now = 1000
	GetTime = function() return now end
	GetServerTime = function() return 1765080000 end

	local de = GetLocale() == "deDE"
	local lotusName = de and "Schwarzer Lotus" or "Black Lotus"
	local richThorium = de and "Reiches Thoriumvorkommen" or "Rich Thorium Vein"
	local smallThorium = de and "Kleines Thoriumvorkommen" or "Small Thorium Vein"
	local thoriumOre = de and "Thoriumerz" or "Thorium Ore"
	local denseStone = de and "Dichter Stein" or "Dense Stone"
	local copperOre = de and "Kupfererz" or "Copper Ore"
	local solidChest = de and "Robuste Truhe" or "Solid Chest"
	local footlocker = de and "Ramponierte Schließkiste" or "Battered Footlocker"
	local poolName = de and "Schwarm kleiner Ölflossenfische" or "Oily Blackmouth School"
	local blackmouth = de and "Kleiner Ölflossenfisch" or "Oily Blackmouth"
	local sagefish = de and "Roher Weisenfisch" or "Raw Sagefish"
	local potionName = de and "Heiltrank" or "Healing Potion"
	local goldBar = de and "Goldbarren" or "Gold Bar"
	local kingsblood = de and "Königsblut" or "Kingsblood"
	local questRelic = de and "Questrelikt" or "Quest Relic"

	ns.db.gatherNodes = {}
	ns.db.gatherObjectNames = {}
	ns.db.lootSources = {}
	LootSources.count = 0
	Scout.db.gatherRecord = true
	Scout.db.gatherMap = true
	Scout.db.gatherHerbs = true
	Scout.db.gatherOre = true
	Scout.db.gatherFishing = true
	Scout.db.gatherChests = true
	Scout.db.gatherFilter = ""
	Scout.db.gatherTooltipShift = true

	local curMap, curX, curY = 1423, 0.25, 0.35
	C_Map = setmetatable({
		GetBestMapForUnit = function() return curMap end,
		GetPlayerMapPosition = function() return { x = curX, y = curY, GetXY = function(self) return self.x, self.y end } end,
		GetMapInfo = function(id) return { mapID = id, mapType = Enum.UIMapType and Enum.UIMapType.Zone or 3, name = "Zone " .. tostring(id) } end,
	}, { __index = saved.cMap })
	C_Item = {
		GetItemInfoInstant = function(id)
			if id == 13468 or id == 3356 then return id, nil, nil, nil, nil, 7, 9 end -- herb
			if id == 10620 or id == 12365 or id == 2770 or id == 3577 then return id, nil, nil, nil, nil, 7, 7 end -- ore/metal/stone
			if id == 99999 then return id, nil, nil, nil, nil, 12, 0 end -- quest item
			return id, nil, nil, nil, nil, 0, 1 -- consumable / fish
		end,
		GetItemNameByID = function(id)
			local map = {
				[13468] = lotusName, [10620] = thoriumOre, [12365] = denseStone, [2770] = copperOre,
				[3577] = goldBar, [3356] = kingsblood, [929] = potionName, [6358] = blackmouth, [21071] = sagefish,
			}
			return map[id]
		end,
		RequestLoadItemDataByID = function() end,
	}
	C_Spell = { GetSpellName = function() return nil end }
	Enum.LootSlotType = { None = 0, Item = 1, Money = 2 }
	UnitGUID = function() return nil end

	local syncGather = uv(Scout.OnLogin, "SyncGatherEvents")
	local onSpellSent = uv(syncGather, "OnSpellSent")
	local onModifier = uv(syncGather, "OnModifierChanged")
	local onObjectTooltip = uv(Scout.OnLogin, "OnObjectTooltip")
	local onLootClosed = uv(LootSources.Apply, "OnLootClosed")
	assert(onSpellSent and onModifier and onObjectTooltip and onLootClosed, "Scout/LootSources handlers available")

	local lootSlots = {}
	local lootSourceGUID = nil
	local fishingLoot = false
	GetNumLootItems = function() return #lootSlots end
	GetLootSlotType = function(slot) return lootSlots[slot].slotType end
	GetLootSlotLink = function(slot)
		local s = lootSlots[slot]
		return s.id and ("|Hitem:%d|h[%s]|h"):format(s.id, s.name) or nil
	end
	GetLootSourceInfo = function()
		if lootSourceGUID then return lootSourceGUID, 1 end
	end
	IsFishingLoot = function() return fishingLoot end

	-- 1. Herb: Black Lotus
	curMap, curX, curY = 1423, 0.20, 0.30
	fishingLoot = false
	onSpellSent(nil, "UNIT_SPELLCAST_SENT", "player", lotusName, "cast-1", 11993)
	lootSourceGUID = "GameObject-0-1-2-3-176589-0001"
	lootSlots = { { slotType = Enum.LootSlotType.Item, id = 13468, name = lotusName } }
	LootSources.CaptureWindow()

	-- 1b. Immediate instant-open quest object after herb cast must NOT inherit stale herb cast
	curX, curY = 0.22, 0.32
	lootSourceGUID = "GameObject-0-1-2-3-777777-0010"
	lootSlots = { { slotType = Enum.LootSlotType.Item, id = 99999, name = questRelic } }
	LootSources.CaptureWindow()

	-- 2. Ore: Rich Thorium Vein
	curX, curY = 0.45, 0.55
	onSpellSent(nil, "UNIT_SPELLCAST_SENT", "player", richThorium, "cast-2", 10248)
	lootSourceGUID = "GameObject-0-1-2-3-175404-0002"
	lootSlots = {
		{ slotType = Enum.LootSlotType.Item, id = 10620, name = thoriumOre },
		{ slotType = Enum.LootSlotType.Item, id = 12365, name = denseStone },
	}
	LootSources.CaptureWindow()

	-- 3. Ore: Small Thorium Vein (same ore item, distinct node name)
	curX, curY = 0.60, 0.25
	onSpellSent(nil, "UNIT_SPELLCAST_SENT", "player", smallThorium, "cast-3", 10248)
	lootSourceGUID = "GameObject-0-1-2-3-324-0003"
	lootSlots = { { slotType = Enum.LootSlotType.Item, id = 10620, name = thoriumOre } }
	LootSources.CaptureWindow()

	-- 4. Treasure Chest: Solid Chest containing Gold Bar, Kingsblood, Healing Potion, AND Money -> MUST be "chest"!
	curX, curY = 0.72, 0.68
	onSpellSent(nil, "UNIT_SPELLCAST_SENT", "player", solidChest, "cast-4", 3365)
	lootSourceGUID = "GameObject-0-1-2-3-2850-0004"
	lootSlots = {
		{ slotType = Enum.LootSlotType.Money },
		{ slotType = Enum.LootSlotType.Item, id = 3577, name = goldBar },
		{ slotType = Enum.LootSlotType.Item, id = 3356, name = kingsblood },
		{ slotType = Enum.LootSlotType.Item, id = 929, name = potionName },
	}
	LootSources.CaptureWindow()

	-- 5. Locked chest via Pick Lock (spell 1804), no money -> still "chest"
	curX, curY = 0.78, 0.72
	onSpellSent(nil, "UNIT_SPELLCAST_SENT", "player", footlocker, "cast-5", 1804)
	lootSourceGUID = "GameObject-0-1-2-3-179486-0005"
	lootSlots = { { slotType = Enum.LootSlotType.Item, id = 929, name = potionName } }
	LootSources.CaptureWindow()

	-- 6. Quest-only object with Opening (3365) -> MUST NOT be recorded
	curX, curY = 0.85, 0.85
	onSpellSent(nil, "UNIT_SPELLCAST_SENT", "player", "Relic Chest", "cast-6", 3365)
	lootSourceGUID = "GameObject-0-1-2-3-642945-0006"
	lootSlots = { { slotType = Enum.LootSlotType.Item, id = 99999, name = questRelic } }
	LootSources.CaptureWindow()

	-- 7. Fishing pool via hover tooltip + IsFishingLoot() (bobber GUID ignored, duplicate CaptureWindow deduped)
	curX, curY = 0.30, 0.80
	GameTooltip = {
		IsForbidden = function() return false end,
		IsShown = function() return true end,
	}
	GameTooltipTextLeft1 = { GetText = function() return poolName end }
	onObjectTooltip(GameTooltip)
	fishingLoot = true
	lootSourceGUID = "GameObject-0-1-2-3-35591-0007" -- Fishing Bobber -> ignored as object 0
	lootSlots = { { slotType = Enum.LootSlotType.Item, id = 6358, name = blackmouth } }
	LootSources.CaptureWindow()
	LootSources.CaptureWindow() -- duplicate before LOOT_CLOSED must not double count
	onLootClosed()
	-- Second catch at same pool merges count to 2 and adds Sagefish (even when pool returns a stable GameObject GUID)
	lootSourceGUID = "GameObject-0-1-2-3-180656-0099"
	lootSlots = { { slotType = Enum.LootSlotType.Item, id = 21071, name = sagefish } }
	LootSources.CaptureWindow()
	onLootClosed()
	-- Third catch from the exact same pool GUID must still count (count = 3)
	lootSourceGUID = "GameObject-0-1-2-3-180656-0099"
	lootSlots = { { slotType = Enum.LootSlotType.Item, id = 6358, name = blackmouth } }
	LootSources.CaptureWindow()
	onLootClosed()

	-- Legacy ore node on another map (no node.name, only saved items)
	ns.db.gatherNodes[1429] = { { 0.31, 0.35, 1731, "ore", 2, items = { [2770] = copperOre } } }

	local recorded = ns.db.gatherNodes[1423]
	assert(#recorded == 6, "6 valid nodes recorded (herb, 2 ores, 2 chests, 1 fishing pool; quest object ignored), got " .. #recorded)
	assert(recorded[1][4] == "herb" and recorded[1].name == lotusName, "Black Lotus recorded as herb")
	assert(recorded[2][4] == "ore" and recorded[2].name == richThorium, "Rich Thorium recorded as ore")
	assert(recorded[3][4] == "ore" and recorded[3].name == smallThorium, "Small Thorium recorded as ore")
	assert(recorded[4][4] == "chest" and recorded[4].name == solidChest and recorded[4].hasMoney == true,
		"Solid Chest with herb/bar/money classified as chest, not herb or ore")
	assert(recorded[5][4] == "chest" and recorded[5].name == footlocker, "Pick Lock footlocker classified as chest")
	assert(recorded[6][4] == "fish" and recorded[6][3] == 180656 and recorded[6][5] == 3 and recorded[6].name == poolName
		and recorded[6].items[6358] == blackmouth and recorded[6].items[21071] == sagefish,
		"fishing pool recorded with hover name, upgraded pool objectID, merged count 3 across same pool GUID")

	-- Helper to collect Scout symbols for a map
	local function CollectScout(mapID)
		local list = {}
		for _, source in ipairs(uv(ns.MapSymbols.AddSource, "sources")) do
			pcall(source, mapID, function(_, _, sym)
				if sym.kind == "gather" then list[#list + 1] = sym end
			end)
		end
		return list
	end

	-- Separate category toggles
	assert(#CollectScout(1423) == 6, "all 6 nodes shown by default")
	Scout.db.gatherFishing = false
	assert(#CollectScout(1423) == 5, "disabling fishing hides only fishing pools")
	Scout.db.gatherChests = false
	assert(#CollectScout(1423) == 3, "disabling chests hides both chests")
	Scout.db.gatherOre = false
	assert(#CollectScout(1423) == 1 and CollectScout(1423)[1].data.name == lotusName, "disabling ore leaves only herbs")
	Scout.db.gatherHerbs = false
	assert(#CollectScout(1423) == 0, "disabling herbs leaves none")
	Scout.db.gatherHerbs, Scout.db.gatherOre, Scout.db.gatherFishing, Scout.db.gatherChests = true, true, true, true

	-- WorldMap filter menu (via ns.AddSortedMenuEntries) & specific herb/ore filter
	WorldMapFrame = setmetatable({
		IsShown = function() return true end,
		GetMapID = function() return 1423 end,
		GetCanvas = function() return { GetWidth = function() return 1000 end, GetHeight = function() return 700 end } end,
		GetCanvasScale = function() return 1 end,
	}, { __index = saved.worldMap })
	WM.db.filterMenu = true

	local function BuildFilterMenu()
		local function MakeNode(name)
			local node = { text = name, children = {} }
			local methods = {
				CreateDivider = function()
					node.children[#node.children + 1] = { kind = "divider" }
				end,
				CreateTitle = function(_, t)
					node.children[#node.children + 1] = { kind = "title", text = t }
				end,
				CreateRadio = function(_, t, isSel, setSel)
					local item = { kind = "radio", text = t, isSelected = isSel, setSelected = setSel, SetResponse = function() end }
					node.children[#node.children + 1] = item
					return item
				end,
				CreateColorSwatch = function(_, t)
					local item = { kind = "swatch", text = t, SetTooltip = function() end }
					node.children[#node.children + 1] = item
					return item
				end,
				CreateButton = function(_, t, onClick)
					local sub = MakeNode(t)
					sub.kind, sub.onClick = "button", onClick
					sub.SetTooltip, sub.SetEnabled = function() end, function(_, en) sub.enabled = en end
					node.children[#node.children + 1] = sub
					return sub
				end,
				CreateCheckbox = function(_, t, isOn, setOn)
					local sub = MakeNode(t)
					sub.kind, sub.isOn, sub.setOn = "checkbox", isOn, setOn
					sub.SetTooltip = function() end
					node.children[#node.children + 1] = sub
					return sub
				end,
			}
			for k, v in pairs(methods) do node[k] = v end
			return node
		end
		local rootNode = MakeNode("root")
		WM.AddFilterMenu(rootNode)
		return rootNode
	end

	local function FindChild(parent, textPrefix)
		for _, child in ipairs(parent.children) do
			if child.text and child.text:find(textPrefix, 1, true) == 1 then
				return child
			end
		end
	end

	local menu = BuildFilterMenu()
	local gatherMenu = FindChild(menu, L.SCOUT_MAP_MENU)
	assert(gatherMenu and gatherMenu.kind == "checkbox" and #gatherMenu.children > 0,
		"Scout submenu present under Extras via ns.AddSortedMenuEntries")
	local herbSub = FindChild(gatherMenu, L.SCOUT_FILTER_HERB)
	local oreSub = FindChild(gatherMenu, L.SCOUT_FILTER_ORE)
	assert(herbSub and oreSub, "specific herb and ore filter submenus exist")
	assert(FindChild(gatherMenu, L.SCOUT_MAP_FISHING) and FindChild(gatherMenu, L.SCOUT_MAP_CHESTS),
		"fishing and chest toggles exist in WorldMap filter menu")

	-- Pick Black Lotus in herb filter submenu
	local lotusRadio = FindChild(herbSub, lotusName)
	assert(lotusRadio and lotusRadio.kind == "radio", "Black Lotus listed in herb filter")
	lotusRadio.setSelected()
	assert(Scout.db.gatherFilter == "herb:" .. lotusName, "Black Lotus filter stored")
	local filtered = CollectScout(1423)
	assert(#filtered == 1 and filtered[1].data.name == lotusName, "only Black Lotus shown when filtered")

	-- Clear button now appears in menu
	local menuWithClear = BuildFilterMenu()
	local gatherWithClear = FindChild(menuWithClear, L.SCOUT_MAP_MENU)
	local clearBtn = FindChild(gatherWithClear, L.SCOUT_FILTER_CLEAR:format(lotusName))
	assert(clearBtn and clearBtn.onClick, "clear filter action shown when filter is active")

	-- Pick Rich Thorium in ore filter submenu -> hides Small Thorium, herbs, chests, fishing
	local richRadio = FindChild(oreSub, richThorium)
	local legacyCopperRadio = FindChild(oreSub, copperOre)
	assert(richRadio and legacyCopperRadio, "Rich Thorium and legacy Copper Ore both listed in ore filter")
	richRadio.setSelected()
	filtered = CollectScout(1423)
	assert(#filtered == 1 and filtered[1].data.name == richThorium,
		"filtering Rich Thorium shows only Rich Thorium, not Small Thorium")

	-- Clicking fishing checkbox while ore filter is active clears filter and shows fishing pools
	local fishBox = FindChild(gatherMenu, L.SCOUT_MAP_FISHING)
	assert(fishBox.isOn() == false, "fishing checkbox reflects hidden state during ore filter")
	fishBox.setOn()
	assert(Scout.db.gatherFilter == "" and Scout.db.gatherFishing == true and #CollectScout(1423) == 6,
		"toggling another category clears specific filter and shows all enabled categories")

	-- Re-apply filter and clear via Clear button
	lotusRadio.setSelected()
	assert(#CollectScout(1423) == 1, "filter re-applied")
	clearBtn.onClick()
	assert(Scout.db.gatherFilter == "" and #CollectScout(1423) == 6, "clear button restores all enabled nodes")

	-- Tooltip Shift-key rule + MODIFIER_STATE_CHANGED live refresh
	local shiftDown = false
	IsShiftKeyDown = function() return shiftDown end

	local tipLines, tipOwner, tipShown, tipForbidden = {}, nil, false, false
	GameTooltip = {
		SetOwner = function(_, owner)
			tipOwner = owner
			tipLines = {}
		end,
		AddLine = function(_, text)
			tipLines[#tipLines + 1] = text
		end,
		Show = function() tipShown = true end,
		IsShown = function() return tipShown end,
		IsForbidden = function() return tipForbidden end,
		GetOwner = function() return tipOwner end,
	}

	local symbols = CollectScout(1423)
	local chestSym = symbols[4]
	local pinFrame = { symbol = chestSym }
	GameTooltip:SetOwner(pinFrame, "ANCHOR_RIGHT")
	chestSym.tooltip(GameTooltip, chestSym)
	GameTooltip:Show()
	assert(#tipLines == 2 and tipLines[1] == solidChest and tipLines[2] == L.SCOUT_OPENED:format(1),
		"without Shift: only basic title and count shown")

	-- Press LSHIFT -> MODIFIER_STATE_CHANGED live-refreshes the open tooltip with extra details
	shiftDown = true
	onModifier(nil, "MODIFIER_STATE_CHANGED", "LSHIFT")
	local joined = table.concat(tipLines, "\n")
	assert(#tipLines > 2
		and joined:find(L.SCOUT_DETAIL_KIND:format(L.SCOUT_CHEST), 1, true)
		and joined:find(L.SCOUT_DETAIL_LOOT, 1, true)
		and joined:find(potionName, 1, true)
		and joined:find(L.SCOUT_DETAIL_COINS, 1, true)
		and joined:find(L.SCOUT_DETAIL_OBJECT:format(2850), 1, true),
		"holding Shift live-updates tooltip with kind, coords, loot, coins, timestamp, and object ID")

	-- Release RSHIFT -> live-refreshes back to compact 2 lines
	shiftDown = false
	onModifier(nil, "MODIFIER_STATE_CHANGED", "RSHIFT")
	assert(#tipLines == 2 and tipLines[1] == solidChest, "releasing Shift live-updates tooltip back to compact form")

	-- Non-shift key or foreign owner must not rebuild tooltip
	local beforeLines = #tipLines
	shiftDown = true
	onModifier(nil, "MODIFIER_STATE_CHANGED", "LCTRL")
	assert(#tipLines == beforeLines, "non-Shift modifier leaves tooltip untouched")
	tipOwner = { symbol = { tooltip = function() error("foreign tooltip should not be called") end } }
	onModifier(nil, "MODIFIER_STATE_CHANGED", "LSHIFT")

	-- Option gatherTooltipShift = false shows details without Shift
	shiftDown = false
	Scout.db.gatherTooltipShift = false
	GameTooltip:SetOwner(pinFrame, "ANCHOR_RIGHT")
	chestSym.tooltip(GameTooltip, chestSym)
	assert(#tipLines > 2, "disabling Shift-only option shows details without Shift")
	Scout.db.gatherTooltipShift = true

	-- Forbidden tooltip / forbidden owner guards (IsForbidden checked before IsShown / field access)
	tipForbidden = true
	local shownCalled = false
	GameTooltip.IsShown = function() shownCalled = true; return true end
	onModifier(nil, "MODIFIER_STATE_CHANGED", "LSHIFT")
	assert(not shownCalled, "IsForbidden checked before IsShown on GameTooltip")
	tipForbidden = false
	GameTooltip.IsShown = function() return tipShown end
	tipOwner = setmetatable({ IsForbidden = function() return true end }, {
		__index = function() error("forbidden owner must not be indexed") end,
	})
	onModifier(nil, "MODIFIER_STATE_CHANGED", "LSHIFT")

	-- Secret-value guards
	local secretTag = {}
	issecretvalue = function(v) return v == secretTag end
	onSpellSent(nil, "UNIT_SPELLCAST_SENT", secretTag, secretTag, secretTag, secretTag)
	onModifier(nil, "MODIFIER_STATE_CHANGED", secretTag)
	tipOwner = secretTag
	onModifier(nil, "MODIFIER_STATE_CHANGED", "LSHIFT")
	IsFishingLoot = function() return secretTag end
	LootSources.CaptureWindow()

	-- Restore globals and DB
	ns.db.gatherNodes = saved.gatherNodes
	ns.db.gatherObjectNames = saved.gatherObjectNames
	ns.db.lootSources = saved.lootSources
	LootSources.count = saved.lootCount
	for k in pairs(Scout.db) do Scout.db[k] = nil end
	for k, v in pairs(saved.dbCopy) do Scout.db[k] = v end
	WM.db.filterMenu = saved.filterMenu
	C_Map, C_Item, C_Spell = saved.cMap, saved.cItem, saved.cSpell
	Enum.LootSlotType = saved.enumLootSlot
	GetNumLootItems, GetLootSlotType, GetLootSlotLink = saved.getNumLoot, saved.getLootType, saved.getLootLink
	GetLootSourceInfo, IsFishingLoot, UnitGUID = saved.getLootSource, saved.isFishing, saved.unitGUID
	IsShiftKeyDown, GetTime, GetServerTime = saved.isShift, saved.getTime, saved.getServerTime
	GameTooltip, GameTooltipTextLeft1 = saved.gameTooltip, saved.tooltipLeft1
	WorldMapFrame, issecretvalue = saved.worldMap, saved.issecret

	print("Scout filter & nodes OK")
end)()
