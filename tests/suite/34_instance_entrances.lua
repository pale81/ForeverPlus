-- Instance entrances: full 42-instance coverage (zone maps, continent dedup, multi-portal)
-- and entrance tooltip details (level, duration, quests in log/available, BiS upgrades only).
(function()
	local wm = ns:GetModule("WorldMap")
	local S = ns.MapSymbols
	local Info = ns.MapEntranceInfo
	local journal = ns:GetModule("DungeonJournal")
	local saved = {
		instances = ns.Instances,
		entrances = ns.MapSymbolsPrivate.entrances,
		getRealZone = GetRealZoneText,
		unitLevel = UnitLevel,
		unitClass = UnitClass,
		unitRace = UnitRace,
		unitFaction = UnitFactionGroup,
		getProfessions = GetProfessions,
		getProfessionInfo = GetProfessionInfo,
		questCompleted = C_QuestLog.IsQuestFlaggedCompleted,
		questLogIndex = C_QuestLog.GetLogIndexForQuestID,
		questNumEntries = C_QuestLog.GetNumQuestLogEntries,
		questInfo = C_QuestLog.GetInfo,
		bossLoot = journal.BossLoot,
		itemInfoInstant = C_Item.GetItemInfoInstant,
		itemInfo = C_Item.GetItemInfo,
		requestItem = C_Item.RequestLoadItemDataByID,
		itemLinkRating = ns.ItemLinkRating,
		equipSlots = ns.EquipSlots,
		questRewardsEG = ns.QuestRewardsEG,
		mapInfo = C_Map.GetMapInfo,
		mapChildren = C_Map.GetMapChildrenInfo,
		mapRect = C_Map.GetMapRectOnMap,
		worldMapFrame = WorldMapFrame,
		locale = GetLocale,
		entranceDetails = wm.db.entranceDetails,
		placeInfo = wm.db.placeInfo,
		entrancesOpt = wm.db.entrances,
		flightPoints = wm.db.flightPoints,
		inns = wm.db.inns,
		places = wm.db.places,
		questStarts = wm.db.questStarts,
		questTurnIns = wm.db.questTurnIns,
		discoveries = wm.db.discoveries,
		weaponMasters = wm.db.weaponMasters,
		librarySymbols = ns:GetModule("Library").db.symbols,
		radarMap = ns:GetModule("RecipeRadar").db.worldMap,
	}

	-- 1. Verify all 42 shipped instances from Data/Instances.lua have valid entrances and durations.
	local freshInstances = {}
	assert(loadfile(root .. "/Data/Instances.lua"))("ForeverPlus", freshInstances)
	ns.Instances = freshInstances.Instances
	local totalInstances = 0
	for id in pairs(ns.Instances) do
		totalInstances = totalInstances + 1
		local row = ns.Points.entrances[id]
		assert(row ~= nil, "missing entrance in Data/Points.lua for instance " .. id)
		assert(Info.DURATIONS[id] ~= nil, "missing duration for instance " .. id)
		if row[2] == "m" then
			assert(type(row[3]) == "number" and row[3] > 0, "invalid mapID for " .. id)
			assert(not (row[4] == 50 and row[5] == 50), "placeholder (50, 50) still present for " .. id)
			assert(row[4] > 0 and row[4] < 100 and row[5] > 0 and row[5] < 100, "coords out of range for " .. id)
		elseif row[2] == "p" then
			assert(type(row[3]) == "table" and #row[3] >= 2, "multi-point list expected for " .. id)
			for _, pt in ipairs(row[3]) do
				assert(pt[1] > 0 and pt[2] > 0 and pt[2] < 100 and pt[3] > 0 and pt[3] < 100, "multi-point out of range for " .. id)
			end
		end
	end
	assert(totalInstances == 42, "expected 42 instances, got " .. totalInstances)

	-- Rebuild entrances from shipped Points.lua without QuestieDB.
	GetRealZoneText = function(id) return id == 36 and "Todesminen" or nil end
	ns.MapSymbolsPrivate.entrances = nil
	uv(S.Refresh, "BuildEntrances")(nil)

	-- Deadmines must be directly on Westfall (1436), not only on continent 1415.
	local dmMap, dmX, dmY = S.GetEntrance(36)
	assert(dmMap == 1436 and dmX > 0.3 and dmX < 0.5 and dmY > 0.7 and dmY < 0.85,
		"Deadmines entrance expected on Westfall (1436), got " .. tostring(dmMap))

	-- Every single one of the 42 instances resolves via GetEntrance to a zone/city map (not 1414/1415).
	for id in pairs(ns.Instances) do
		local mapID, x, y = S.GetEntrance(id)
		assert(mapID and mapID ~= 1414 and mapID ~= 1415 and x and y,
			"GetEntrance failed for instance " .. id .. ": " .. tostring(mapID))
	end

	-- Nightmare Grove (2832) has all 4 Emerald Dream portals across 4 zones.
	local ngCount = 0
	for _, z in ipairs({ 1431, 1440, 1425, 1444 }) do
		for _, e in ipairs(ns.MapSymbolsPrivate.entrances[z] or {}) do
			for _, n in ipairs(e.names) do
				if n[3] == 2832 then ngCount = ngCount + 1 end
			end
		end
	end
	assert(ngCount == 4, "Nightmare Grove should have 4 portals, got " .. ngCount)

	-- Zone-only mirror (Stormwind Stockade on Elwynn 1429) shows on Elwynn, NOT duplicated on Eastern Kingdoms (1415).
	wm.db.entrances, wm.db.flightPoints, wm.db.inns, wm.db.places = true, false, false, false
	wm.db.questStarts, wm.db.questTurnIns, wm.db.discoveries, wm.db.weaponMasters = false, false, false, false
	ns:GetModule("Library").db.symbols = false
	ns:GetModule("RecipeRadar").db.worldMap = false
	C_Map.GetMapInfo = function(id) return { mapType = (id == 1415 or id == 1414) and 2 or 3 } end
	C_Map.GetMapChildrenInfo = function(id)
		if id == 1415 then return { { mapID = 1453 }, { mapID = 1429 }, { mapID = 1436 } } end
		return {}
	end
	C_Map.GetMapRectOnMap = function() return 0.2, 0.5, 0.2, 0.5 end
	local collect = uv(S.Count, "Collect")
	local elwynnSymbols = collect(1429)
	local stockadeOnElwynn = 0
	for _, sym in ipairs(elwynnSymbols) do
		if sym.kind == "entrance" then
			for _, n in ipairs(sym.data.names) do
				if n[3] == 34 then stockadeOnElwynn = stockadeOnElwynn + 1 end
			end
		end
	end
	assert(stockadeOnElwynn == 1, "Stockade mirror should appear on Elwynn (1429), got " .. stockadeOnElwynn)

	local ekSymbols = collect(1415)
	local stockadeOnEK, dmOnEK = 0, 0
	for _, sym in ipairs(ekSymbols) do
		if sym.kind == "entrance" then
			for _, n in ipairs(sym.data.names) do
				if n[3] == 34 then stockadeOnEK = stockadeOnEK + 1 end
				if n[3] == 36 then dmOnEK = dmOnEK + 1 end
			end
		end
	end
	assert(stockadeOnEK == 1 and dmOnEK == 1, "Eastern Kingdoms should show Stockade once and Deadmines once, got " .. stockadeOnEK .. "/" .. dmOnEK)

	-- 2. Duration formatting (minutes vs hours).
	GetLocale = function() return "deDE" end
	assert(Info.FormatDuration(35, 50):find("35", 1, true) and Info.FormatDuration(35, 50):find("50", 1, true), "minute duration format")
	local hoursDe = Info.FormatDuration(90, 150)
	assert(hoursDe:find("1,5", 1, true) and hoursDe:find("2,5", 1, true), "German decimal comma for hours: " .. tostring(hoursDe))
	local wholeHours = Info.FormatDuration(120, 180)
	assert(wholeHours:find("2", 1, true) and wholeHours:find("3", 1, true) and not wholeHours:find("2,", 1, true), "whole hours without .0")
	GetLocale = saved.locale

	-- 3. Quest counting: in log vs available (respecting completed, level, faction, prereqs, log header).
	UnitLevel = function() return 18 end
	UnitClass = function() return "Rogue", "ROGUE", 4 end
	UnitRace = function() return "Human", "Human", 1 end
	UnitFactionGroup = function() return "Alliance" end
	GetProfessions = function() return end
	-- Deadmines quests in DungeonJournal: 166 (req 155), 167, 168, 214 (req 155), 373, 2040, 92753 (req 92752), 92819 (req 92753)
	-- Suppose: 167 is in log, 168 is completed, 155 is completed (unlocking 166 & 214), 92752 NOT completed (blocking 92753 & 92819).
	local completed = { [168] = true, [155] = true }
	local inLogMap = { [167] = 2 }
	C_QuestLog.IsQuestFlaggedCompleted = function(id) return completed[id] or false end
	C_QuestLog.GetLogIndexForQuestID = function(id) return inLogMap[id] end
	C_QuestLog.GetNumQuestLogEntries = function() return 2 end
	C_QuestLog.GetInfo = function(i)
		if i == 1 then return { isHeader = true, title = "Deadmines" } end
		return { isHeader = false, questID = 999999 } -- extra live quest under Deadmines header
	end
	inLogMap[999999] = 2
	local inLog, available, total = Info.QuestCounts(36)
	-- In log: 167 + 999999 = 2. Available: 166, 214, 373, 2040 = 4 (168 done; 92753/92819 blocked by prereq 92752).
	assert(inLog == 2, "expected 2 quests in log, got " .. inLog)
	assert(available == 4, "expected 4 quests available, got " .. available)
	assert(total == 9, "expected 9 total Alliance Deadmines quests (8 + 1 live), got " .. total)

	-- Horde character should see 0 Alliance Deadmines quests (except live header if any).
	UnitFactionGroup = function() return "Horde" end
	C_QuestLog.GetNumQuestLogEntries = function() return 0 end
	local hLog, hAvail, hTotal = Info.QuestCounts(36)
	assert(hLog == 0 and hAvail == 0 and hTotal == 0, "Horde should have 0 Alliance Deadmines quests")
	UnitFactionGroup = function() return "Alliance" end

	-- 4. BiS upgrades: strict upgrades only, best per slot, usable now before level-gated, skips completed quest rewards.
	local requested = {}
	C_Item.RequestLoadItemDataByID = function(id) requested[id] = true end
	ns.EquipSlots = function(loc)
		local map = {
			INVTYPE_WEAPON = { 16, 17 },
			INVTYPE_CHEST = { 5 },
			INVTYPE_ROBE = { 5 },
			INVTYPE_CLOAK = { 15 },
		}
		return map[loc]
	end
	local mockItems = {
		[5191] = { name = "Cruel Barb", link = "item:5191", quality = 3, minLevel = 18, loc = "INVTYPE_WEAPON", gain = 14.5, block = "ok" },
		[5200] = { name = "Weak Sword", link = "item:5200", quality = 2, minLevel = 15, loc = "INVTYPE_WEAPON", gain = 5.0, block = "ok" },
		[5201] = { name = "Downgrade Dagger", link = "item:5201", quality = 2, minLevel = 15, loc = "INVTYPE_WEAPON", gain = -3.0, block = "ok" },
		[5202] = { name = "Unusable Plate", link = "item:5202", quality = 3, minLevel = 18, loc = "INVTYPE_CHEST", gain = 20.0, block = "no" },
		[5203] = { name = "Later Chest", link = "item:5203", quality = 3, minLevel = 22, loc = "INVTYPE_ROBE", gain = 25.0, block = "level" },
		[5204] = { name = "Unloaded Cloak", link = nil, quality = 3, minLevel = 18, loc = "INVTYPE_CLOAK" },
		[5205] = { name = "Quest Tunic", link = "item:5205", quality = 3, minLevel = 18, loc = "INVTYPE_CHEST", gain = 11.0, block = "ok" },
		[5206] = { name = "Done Quest Cloak", link = "item:5206", quality = 3, minLevel = 18, loc = "INVTYPE_CLOAK", gain = 30.0, block = "ok" },
	}
	journal.BossLoot = function(boss)
		if boss[1] == 2747 then -- Edwin VanCleef
			return { { id = 5191 }, { id = 5200 }, { id = 5201 }, { id = 5202 }, { id = 5203 }, { id = 5204 } }
		end
		return {}
	end
	ns.QuestRewardsEG = {
		quests = { [166] = { "The Defias Brotherhood", 1436, "A" }, [168] = { "Collecting Memories", 1436, "A" } },
		items = { [5205] = { 166 }, [5206] = { 168 } },
	}
	setuv(uv(Info.BestUpgrades, "QuestRewardsByQuest"), "questRewardIndex", nil)
	C_Item.GetItemInfoInstant = function(id)
		local it = mockItems[id]
		return id, nil, nil, it and it.loc or ""
	end
	C_Item.GetItemInfo = function(id)
		local it = mockItems[id]
		if not it or not it.link then return nil end
		return it.name, it.link, it.quality, 20, it.minLevel
	end
	ns.ItemLinkRating = function(lnk)
		for _, it in pairs(mockItems) do
			if it.link == lnk then return it.gain, it.block end
		end
		return false
	end

	local upgrades, loading, hasLootData = Info.BestUpgrades(36)
	assert(hasLootData == true, "instance has loot data")
	assert(loading == 1 and requested[5204], "unloaded item requested once, loading=1")
	-- Slot 16 (weapon): Cruel Barb (14.5) beats Weak Sword (5.0); Downgrade (-3.0) excluded.
	-- Slot 5 (chest/robe): Quest Tunic (ok, 11.0) beats Later Chest (level, 25.0) because usable-now ranks above level-gated; Unusable Plate (no) excluded.
	-- Slot 15 (cloak): Done Quest Cloak excluded because quest 168 is completed; Unloaded Cloak is loading.
	assert(#upgrades == 2, "expected 2 per-slot BiS upgrades, got " .. #upgrades)
	assert(upgrades[1].id == 5191 and upgrades[1].state == true, "best slot upgrade first: Cruel Barb")
	assert(upgrades[2].id == 5205 and upgrades[2].state == true and upgrades[2].source == ns.L.WORLDMAP_ENTRANCE_BIS_QUEST,
		"usable quest reward beats level-gated drop for chest slot")

	-- Now finish quest 166 too -> Later Chest (level-gated) becomes best for slot 5.
	completed[166] = true
	upgrades = Info.BestUpgrades(36)
	assert(#upgrades == 2 and upgrades[1].id == 5191 and upgrades[2].id == 5203 and upgrades[2].state == "later",
		"level-gated BiS upgrade shown after usable-now upgrades")

	-- 5. Full tooltip rendering with entranceDetails on vs off, and no-loot-data honesty.
	local L = ns.L
	local lines = {}
	local mockTip = {
		AddLine = function(_, text, _, _, _, wrap, indent)
			lines[#lines + 1] = { text = text, wrap = wrap, indent = indent }
		end,
		AddDoubleLine = function(_, label, value) lines[#lines + 1] = { text = label, value = value } end,
		GetOwner = function() return nil end,
	}
	local stats = ns:GetModule("InstanceStats")
	local savedStats, savedInfo = stats.Get, ns.InstanceInfo
	local savedBlank, savedNormal, savedInstruction =
		GameTooltip_AddBlankLineToTooltip, GameTooltip_AddNormalLine, GameTooltip_AddInstructionLine
	GameTooltip_AddBlankLineToTooltip = function(tip) tip:AddLine(" ") end
	GameTooltip_AddNormalLine = function(tip, text) tip:AddLine(text) end
	GameTooltip_AddInstructionLine = function(tip, text) tip:AddLine(text) end
	local function Index(text, first)
		for i = first or 1, #lines do
			if lines[i].text == text then return i end
		end
	end
	local function Joined()
		local text = {}
		for i, row in ipairs(lines) do text[i] = row.text .. (row.value or "") end
		return table.concat(text, "\n")
	end

	stats.Get = function(id) if id == 36 then return 1, 0 end end
	ns.InstanceInfo = { [36] = { de = "Testbeschreibung", en = "Test description" } }
	wm.db.entranceDetails = true
	wm.db.placeInfo = true
	local westfallSymbols = collect(1436)
	assert(#westfallSymbols == 1 and westfallSymbols[1].kind == "entrance", "Westfall entrance symbol")
	local entrance = westfallSymbols[1]
	entrance.click = function() end
	entrance.tooltip(mockTip, entrance)
	local joined = Joined()
	assert(lines[1].text == "Todesminen" and lines[2].text == L.WORLDMAP_ENTRANCE, "title and pin type lead")
	assert(lines[3].text == L.WORLDMAP_ENTRANCE_LEVEL and lines[3].value:find("17–26", 1, true), "level range")
	assert(lines[4].text == L.WORLDMAP_ENTRANCE_DURATION and lines[4].value:find("35–50", 1, true), "approx duration")
	assert(lines[5].text == L.JOURNAL_QUESTS and lines[5].value, "quest counts have a separate label")
	assert(lines[6].text == L.WORLDMAP_ENTRANCE_HISTORY and lines[6].value == L.INSTSTATS_LINE:format(1, 0),
		"personal history belongs with summary")
	local upgradeHeader = assert(Index(L.WORLDMAP_ENTRANCE_BIS_HEADER_LOADING))
	assert(upgradeHeader == 8 and lines[7].text == " " and lines[9].wrap and lines[9].indent > 0,
		"upgrades are separated and wrap with indentation")
	assert(lines[#lines - 3].text == " " and lines[#lines - 2].wrap
		and joined:find(GetLocale() == "deDE" and "Testbeschreibung" or "Test description", 1, true)
		and lines[#lines - 1].text == " " and lines[#lines].text == L.JOURNAL_ENTRANCE_CLICK,
		"description separated from click hint")
	assert(joined:find("Cruel Barb", 1, true) and joined:find("Later Chest", 1, true), "BiS upgrades listed")
	assert(not joined:find("Weak Sword", 1, true) and not joined:find("Downgrade Dagger", 1, true) and not joined:find("Unusable Plate", 1, true),
		"non-BiS, downgrades and unusable items omitted")

	-- Turning off entranceDetails hides level/duration/quests/BiS cleanly.
	lines = {}
	wm.db.entranceDetails = false
	entrance.tooltip(mockTip, entrance)
	joined = Joined()
	assert(lines[3].text == L.WORLDMAP_ENTRANCE_HISTORY and not Index(L.WORLDMAP_ENTRANCE_DURATION)
		and not joined:find("Cruel Barb", 1, true), "disabling details leaves personal history and description")

	wm.db.placeInfo = false
	lines = {}
	entrance.tooltip(mockTip, { data = { names = { { "Unknown entrance" } } } })
	assert(#lines == 2 and lines[1].text == "Unknown entrance" and lines[2].text == L.WORLDMAP_ENTRANCE,
		"unlinked pins without detail data or action show no empty sections")

	-- Loaded loot replaces the loading header. Shared portals list fewer upgrades.
	wm.db.entranceDetails = true
	mockItems[5204].link, mockItems[5204].gain, mockItems[5204].block = "item:5204", 9, "ok"
	lines = {}
	entrance.tooltip(mockTip, entrance)
	assert(Index(L.WORLDMAP_ENTRANCE_BIS_HEADER) and not Index(L.WORLDMAP_ENTRANCE_BIS_HEADER_LOADING)
		and Joined():find("Unloaded Cloak", 1, true) and Joined():find("Later Chest", 1, true),
		"loaded single entrance lists all three upgrades")
	lines = {}
	local merged = { data = { names = { { "First dungeon", "dungeon", 36 }, { "Second raid", "raid", 409 } } }, click = entrance.click }
	entrance.tooltip(mockTip, merged)
	local second = assert(Index(L.WORLDMAP_RAID:format("Second raid")))
	assert(lines[1].text == L.WORLDMAP_ENTRANCE and lines[2].text == " " and lines[3].text == "First dungeon"
		and lines[second - 1].text == " " and lines[second + 1].text == L.WORLDMAP_ENTRANCE_LEVEL
		and Index(L.WORLDMAP_ENTRANCE_BIS_MORE:format(1)) == second - 2
		and Index(L.JOURNAL_ENTRANCE_CLICK) == #lines, "shared portal layout and compact loot limit")

	-- Instance with no loot data shows honest no-data line rather than claiming no upgrades.
	journal.BossLoot = function() return {} end
	lines = {}
	entrance.tooltip(mockTip, { data = { names = { { "No loot info", "raid", 409 } } } })
	assert(lines[#lines - 1].text == " " and lines[#lines].text == L.WORLDMAP_ENTRANCE_BIS_NO_DATA,
		"absent loot data is shown in its own block")

	stats.Get, ns.InstanceInfo = savedStats, savedInfo
	GameTooltip_AddBlankLineToTooltip, GameTooltip_AddNormalLine, GameTooltip_AddInstructionLine =
		savedBlank, savedNormal, savedInstruction

	-- Option exists with new = true in WorldMap.options.
	local foundOpt
	for _, opt in ipairs(wm.options) do
		if opt.key == "entranceDetails" then foundOpt = opt break end
	end
	assert(foundOpt and foundOpt.new == true and foundOpt.parent == "entrances", "entranceDetails option marked new = true under entrances")

	-- Restore all mocked state cleanly.
	ns.Instances = saved.instances
	ns.MapSymbolsPrivate.entrances = saved.entrances
	GetRealZoneText = saved.getRealZone
	UnitLevel, UnitClass, UnitRace, UnitFactionGroup = saved.unitLevel, saved.unitClass, saved.unitRace, saved.unitFaction
	GetProfessions, GetProfessionInfo = saved.getProfessions, saved.getProfessionInfo
	C_QuestLog.IsQuestFlaggedCompleted, C_QuestLog.GetLogIndexForQuestID = saved.questCompleted, saved.questLogIndex
	C_QuestLog.GetNumQuestLogEntries, C_QuestLog.GetInfo = saved.questNumEntries, saved.questInfo
	journal.BossLoot = saved.bossLoot
	C_Item.GetItemInfoInstant, C_Item.GetItemInfo, C_Item.RequestLoadItemDataByID = saved.itemInfoInstant, saved.itemInfo, saved.requestItem
	ns.ItemLinkRating, ns.EquipSlots = saved.itemLinkRating, saved.equipSlots
	ns.QuestRewardsEG = saved.questRewardsEG
	setuv(uv(Info.BestUpgrades, "QuestRewardsByQuest"), "questRewardIndex", nil)
	C_Map.GetMapInfo, C_Map.GetMapChildrenInfo, C_Map.GetMapRectOnMap = saved.mapInfo, saved.mapChildren, saved.mapRect
	WorldMapFrame, GetLocale = saved.worldMapFrame, saved.locale
	wm.db.entranceDetails, wm.db.placeInfo, wm.db.entrances = saved.entranceDetails, saved.placeInfo, saved.entrancesOpt
	wm.db.flightPoints, wm.db.inns, wm.db.places = saved.flightPoints, saved.inns, saved.places
	wm.db.questStarts, wm.db.questTurnIns, wm.db.discoveries, wm.db.weaponMasters = saved.questStarts, saved.questTurnIns, saved.discoveries, saved.weaponMasters
	ns:GetModule("Library").db.symbols = saved.librarySymbols
	ns:GetModule("RecipeRadar").db.worldMap = saved.radarMap
	print("instance entrances & tooltip details OK")
end)()
