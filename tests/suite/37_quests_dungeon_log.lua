-- Regression tests for available dungeon quests in the quest log (Modules/QuestsDungeonLog.lua).
do
	local quests = ns:GetModule("Quests")
	local way = ns:GetModule("Waypoint")
	local P = ns.QuestsPrivate
	local info = ns.MapEntranceInfo

	local saved = {
		GameTooltip = GameTooltip,
		GRAY_FONT_COLOR = GRAY_FONT_COLOR,
		NORMAL_FONT_COLOR = NORMAL_FONT_COLOR,
		QuestScrollFrame = rawget(_G, "QuestScrollFrame"),
		WorldMapFrame = rawget(_G, "WorldMapFrame"),
		C_QuestLog = C_QuestLog,
		C_Map = C_Map,
		C_SuperTrack = C_SuperTrack,
		UiMapPoint = rawget(_G, "UiMapPoint"),
		UnitFactionGroup = UnitFactionGroup,
		UnitClass = UnitClass,
		UnitRace = UnitRace,
		UnitLevel = UnitLevel,
		GetRealZoneText = GetRealZoneText,
		GetProfessions = GetProfessions,
		Bundled = ns.QuestieDB.Bundled,
		PrintAlways = ns.PrintAlways,
		ShowEditWindow = ns.ShowEditWindow,
		dungeonLogQuests = quests.db.dungeonLogQuests,
		wowheadLink = quests.db.wowheadLink,
		instances = ns.DungeonJournalData.instances,
	}

	-- Minimal fake instance (9999) with character eligibility and prerequisites:
	-- 9001: active in quest log
	-- 9002: available Alliance quest (level 18), startPoint on map 1436 (Westfall)
	-- 9003: available Alliance quest (level 20), startPoint on map 1453 (Stormwind)
	-- 9004: Horde-only quest (must be filtered out for Alliance)
	-- 9005: completed quest (must be filtered out)
	-- 9006: requires level 30 (must be filtered out for level 22)
	-- 9007: locked until the currently active quest is turned in
	local fakeInstances = {
		[9999] = {
			name = { "Test Deadmines", "Test-Todesminen" },
			kind = "dungeon",
			min = 18,
			max = 24,
			quests = {
				{ 9001, "A", 18, nil, "Active Dungeon Quest" },
				{ 9002, "A", 18, nil, "Oh Brother..." },
				{ 9003, "A", 20, nil, "Collecting Memories" },
				{ 9004, "H", 18, nil, "Horde Only Quest" },
				{ 9005, "A", 18, nil, "Already Completed" },
				{ 9006, "A", 30, nil, "Too High Level" },
				{ 9007, "A", 18, nil, "Locked Follow-up" },
			},
		},
		[9998] = {
			name = { "Test Stockade", "Test-Verlies" },
			quests = { { 9010, "A", 18, nil, "Stockade Pickup" } },
		},
	}
	ns.DungeonJournalData.instances = fakeInstances

	local questMeta = {
		[8999] = { name = "First Prerequisite" },
		[9001] = { name = "Active Dungeon Quest", startRequiresAll = { 9005 } },
		[9002] = { name = "Oh Brother...", startPoints = { { 1436, 42.5, 71.2 } }, startRequiresAll = { 9005 } },
		[9003] = { name = "Collecting Memories", startPoints = { { 1453, 60.1, 30.4 } } },
		[9005] = { name = "Direct Prerequisite", startRequiresAll = { 8999 } },
		[9007] = { startRequiresAll = { 9001 } },
	}
	ns.QuestieDB.Bundled = function()
		return {
			Quest = {
				Exists = function(id) return questMeta[id] ~= nil end,
				Get = function(id, field)
					return questMeta[id] and questMeta[id][field]
				end,
				GetAll = function(id, fields)
					local values = {}
					for i, field in ipairs(fields) do
						values[i] = questMeta[id] and questMeta[id][field]
					end
					return values
				end,
			},
		}
	end

	UnitFactionGroup = function() return "Alliance" end
	UnitClass = function() return "Warrior", "WARRIOR", 1 end
	UnitRace = function() return "Human", "HUMAN", 1 end
	UnitLevel = function() return 22 end
	GetRealZoneText = function(id)
		if id == 9999 then return "Test Deadmines" end
	end
	GetProfessions = function() return nil end

	local header = { isHeader = true, title = "Westfall" }
	local active = { isHeader = false, questID = 9001, title = "Active Dungeon Quest", header = header }
	local stockadeHeader = { isHeader = true, title = "Test-Verlies" }
	local stockadeQuest = { isHeader = false, questID = 9011, title = "Live Quest", header = stockadeHeader }
	local log = { header, active, stockadeHeader, stockadeQuest }
	local activeInLog, stockadeInLog = false, false
	local localizedTitles, requests = {}, {}
	C_QuestLog = {
		GetNumQuestLogEntries = function() return stockadeInLog and 4 or activeInLog and 2 or 0 end,
		GetInfo = function(index) return log[index] end,
		IsQuestFlaggedCompleted = function(id) return id == 9005 end,
		GetLogIndexForQuestID = function(id)
			if activeInLog and id == 9001 then return 2 end
			if stockadeInLog and id == 9011 then return 4 end
		end,
		GetTitleForQuestID = function(id) return localizedTitles[id] end,
		RequestLoadQuestByID = function(id) requests[id] = (requests[id] or 0) + 1 end,
	}

	local userWp, superTracked, canSetMap = nil, false, true
	C_Map = {
		GetBestMapForUnit = function() return 1436 end,
		CanSetUserWaypointOnMap = function() return canSetMap end,
		SetUserWaypoint = function(point)
			userWp = point
			return true
		end,
		ClearUserWaypoint = function() userWp = nil end,
		HasUserWaypoint = function() return userWp ~= nil end,
		GetUserWaypoint = function() return userWp end,
		GetMapInfo = function(id)
			if id == 1436 then return { mapID = 1436, name = "Westfall" } end
			if id == 1453 then return { mapID = 1453, name = "Stormwind City" } end
		end,
		GetMapWorldSize = function() return 2000, 1500 end,
		GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.5 end } end,
	}
	C_SuperTrack = {
		SetSuperTrackedUserWaypoint = function(on) superTracked = on end,
	}
	_G.UiMapPoint = {
		CreateFromCoordinates = function(mapID, x, y)
			return { uiMapID = mapID, position = { x = x, y = y } }
		end,
	}

	local printed, editShown, mapShownID = {}, nil, nil
	ns.PrintAlways = function(msg) printed[#printed + 1] = msg end
	ns.ShowEditWindow = function(key, title, url) editShown = { key = key, title = title, url = url } end

	local worldMap = NewFrame("Frame")
	worldMap:Show()
	function worldMap:SetMapID(id) mapShownID = id end
	_G.WorldMapFrame = worldMap

	local layoutCalls = 0
	local contents = NewFrame("Frame")
	function contents:Layout() layoutCalls = layoutCalls + 1 end

	local headerBtn = NewFrame("Button", nil, contents)
	function headerBtn:GetText() return header.title end
	headerBtn.layoutIndex = 1
	headerBtn.questLogIndex = 1
	headerBtn:Show()

	local otherHeader = NewFrame("Button", nil, contents)
	function otherHeader:GetText() return stockadeHeader.title end
	otherHeader.layoutIndex = 3
	otherHeader.questLogIndex = 3
	otherHeader:Show()

	local titleBtn = NewFrame("Button", nil, contents)
	titleBtn.layoutIndex = 2
	titleBtn.leftPadding = 4
	titleBtn.questID, titleBtn.info = active.questID, active
	titleBtn:Hide()

	local otherTitle = NewFrame("Button", nil, contents)
	otherTitle.layoutIndex = 4
	otherTitle.questID, otherTitle.info = stockadeQuest.questID, stockadeQuest
	otherTitle:Hide()

	local tooltip = NewFrame("GameTooltip")
	function tooltip:SetOwner(owner) self.owner, self.lines = owner, {} end
	function tooltip:IsOwned(owner) return self.owner == owner end
	function tooltip:AddLine(line) self.lines[#self.lines + 1] = line end
	function tooltip:Hide() self.owner, self.shown = nil, false end
	GameTooltip = tooltip
	GRAY_FONT_COLOR = { GetRGB = function() return 0.5, 0.5, 0.5 end }
	NORMAL_FONT_COLOR = { GetRGB = function() return 1, 0.82, 0 end }

	local searchText = ""
	local searchBox = NewFrame("EditBox")
	function searchBox:GetText() return searchText end

	local function MakePool(items)
		return {
			EnumerateActive = function()
				local i = 0
				return function()
					i = i + 1
					return items[i]
				end
			end,
		}
	end

	_G.QuestScrollFrame = NewFrame("ScrollFrame")
	_G.QuestScrollFrame.Contents = contents
	_G.QuestScrollFrame.headerFramePool = MakePool({ headerBtn, otherHeader })
	_G.QuestScrollFrame.titleFramePool = MakePool({ otherTitle, titleBtn })
	_G.QuestScrollFrame.SearchBox = searchBox
	_G.QuestScrollFrame:Show()

	local rowPool = uv(uv(P.UpdateDungeonLogQuests, "HideRows"), "rowPool")
	local function ShownRows()
		local out = {}
		for _, row in ipairs(rowPool) do
			if row:IsShown() then
				out[#out + 1] = row
			end
		end
		return out
	end

	-- 1. Available quests appear right under the active dungeon quest with fractional layoutIndex.
	quests.db.dungeonLogQuests = true
	quests.db.wowheadLink = true
	assert(info.FindInstanceByName("Test Deadmines") == 9999, "FindInstanceByName resolves instance")
	P.UpdateDungeonLogQuests()
	assert(#ShownRows() == 0, "no suggestions before a dungeon quest is accepted")
	activeInLog = true
	titleBtn:Show()
	P.UpdateDungeonLogQuests()

	local shown = ShownRows()
	assert(#shown == 2, "only the 2 available Alliance quests are shown, got " .. #shown)
	assert(shown[1].quest.id == 9002 and shown[2].quest.id == 9003, "sorted by level then name")
	assert(shown[1].layoutIndex > 2 and shown[1].layoutIndex < 3, "placed between active quest and next header")
	assert(shown[2].layoutIndex > shown[1].layoutIndex and shown[2].layoutIndex < 3, "strictly increasing layoutIndex")
	assert(layoutCalls == 1, "Contents:Layout called after adding rows")

	-- Both the native title and suggestions use the journal's recursive prerequisites.
	local cursorOverRow = true
	shown[1].IsMouseOver = function() return cursorOverRow end
	shown[1]:GetScript("OnEnter")(shown[1])
	local tip = table.concat(tooltip.lines, "\n")
	assert(tip:find(ns.L.JOURNAL_QUEST_REQUIREMENTS, 1, true)
		and tip:find("Direct Prerequisite  ·  " .. ns.L.JOURNAL_DONE, 1, true)
		and tip:find("    • First Prerequisite", 1, true), "suggestion tooltip shows the full known chain with completion")
	assert(requests[8999] == 1, "unknown prerequisite title is requested once")
	local listeners = uv(ns.RegisterEvent, "listeners")
	local titleLoaded = listeners.QUEST_DATA_LOAD_RESULT[quests]
	local savedNext, titleRefresh, scheduled = ns.NextFrame, nil, 0
	ns.NextFrame = function(_, fn) titleRefresh, scheduled = fn, scheduled + 1 end
	localizedTitles[8999] = "Localized Prerequisite"
	local pending = uv(titleLoaded, "requested")
	pending[8998] = true
	local beforeTitles = layoutCalls
	titleLoaded(quests, "QUEST_DATA_LOAD_RESULT", 8999, true)
	titleLoaded(quests, "QUEST_DATA_LOAD_RESULT", 8998, true)
	assert(scheduled == 1 and layoutCalls == beforeTitles, "loaded titles schedule one deferred layout")
	titleRefresh()
	ns.NextFrame = savedNext
	assert(layoutCalls == beforeTitles + 1, "the title burst updates the layout once")
	assert(table.concat(tooltip.lines, "\n"):find("Localized Prerequisite", 1, true),
		"hovered suggestion refreshes when the prerequisite name arrives")
	shown[1]:GetScript("OnLeave")(shown[1])

	tooltip:SetOwner(titleBtn)
	tooltip:AddLine("Blizzard quest tooltip")
	local onTitleEnter = uv(P.InitDungeonLog, "OnTitleEnter")
	onTitleEnter(nil, titleBtn, titleBtn.questID)
	assert(tooltip.lines[1] == "Blizzard quest tooltip"
		and table.concat(tooltip.lines, "\n"):find("Localized Prerequisite", 1, true),
		"native quest hover keeps existing lines and appends the known prerequisites")

	stockadeInLog = true
	otherTitle:Show()
	P.UpdateDungeonLogQuests()
	shown = ShownRows()
	assert(#shown == 3 and shown[3].quest.id == 9010 and shown[3].layoutIndex > 4,
		"a live quest under a localized dungeon header activates only that dungeon's suggestions")
	tooltip:SetOwner(otherTitle)
	tooltip:AddLine("Stockade native tooltip")
	onTitleEnter(nil, otherTitle, otherTitle.questID)
	assert(#tooltip.lines == 1, "a quest without known prerequisites keeps its original tooltip")
	tooltip:Hide()
	stockadeInLog = false
	otherTitle:Hide()
	P.UpdateDungeonLogQuests()

	-- 2. Left-click sets waypoint + super-track AND switches world map to pickup zone.
	local clickHandler = shown[1]:GetScript("OnClick")
	clickHandler(shown[1], "LeftButton")
	assert(userWp and userWp.uiMapID == 1436, "left-click sets user waypoint on quest giver map")
	assert(superTracked == true, "left-click super-tracks waypoint")
	assert(mapShownID == 1436, "left-click switches world map to quest giver zone")
	local target = way.Target()
	assert(target and target.mapID == 1436 and target.name == "Oh Brother...", "waypoint arrow target set")

	-- 3. When user waypoint is unavailable on map, still switches world map and informs user.
	canSetMap = false
	mapShownID = nil
	printed = {}
	clickHandler(shown[2], "LeftButton")
	assert(mapShownID == 1453, "map still switches to pickup zone even without waypoint support")
	assert(#printed == 1, "prints unavailable message")
	canSetMap = true

	-- 4. Right-click opens Wowhead copy window when enabled.
	editShown = nil
	clickHandler(shown[1], "RightButton")
	assert(editShown and editShown.url:find("9002", 1, true), "right-click opens Wowhead link")

	-- 5. Search filters suggestions and refreshes a pooled row under the cursor.
	shown[1]:GetScript("OnEnter")(shown[1])
	searchText = "memories"
	P.UpdateDungeonLogQuests()
	shown = ShownRows()
	assert(#shown == 1 and shown[1].quest.id == 9003, "search filter narrows available dungeon quests")
	assert(tooltip:IsOwned(shown[1]) and tooltip.lines[1] == "Collecting Memories",
		"a reused row under the cursor shows its new quest tooltip")
	cursorOverRow = false
	searchText = ""
	P.UpdateDungeonLogQuests()
	assert(not tooltip:IsShown(), "moving a refreshed row off the cursor closes its tooltip")
	cursorOverRow = true

	-- 6. Collapsed dungeon header hides available quests.
	shown[1]:GetScript("OnEnter")(shown[1])
	header.isCollapsed = true
	titleBtn:Hide()
	P.UpdateDungeonLogQuests()
	assert(#ShownRows() == 0 and not tooltip:IsShown(), "collapsed header hides its suggestions and hovered tooltip")
	header.isCollapsed = false
	titleBtn:Show()
	P.UpdateDungeonLogQuests()
	assert(#ShownRows() == 2, "expanding header restores available dungeon quests")

	activeInLog = false
	titleBtn:Hide()
	P.UpdateDungeonLogQuests()
	assert(#ShownRows() == 0, "removing the last active dungeon quest removes its suggestions")
	activeInLog = true
	titleBtn:Show()
	P.UpdateDungeonLogQuests()

	-- 7. Turning the option off hides all rows and re-layouts.
	local beforeLayout = layoutCalls
	ns.SetOption("Quests", "dungeonLogQuests", false)
	assert(#ShownRows() == 0, "disabling option hides rows")
	assert(layoutCalls > beforeLayout, "disabling option re-layouts Contents")

	-- 8. Option has new = true for NEU badge.
	local foundOption
	for _, opt in ipairs(quests.options) do
		if opt.key == "dungeonLogQuests" then
			foundOption = opt
			break
		end
	end
	assert(foundOption and foundOption.new == true, "dungeonLogQuests option marked with new = true")

	-- 9. Quests that start inside an instance show an inside-instance pickup note and fall back to the entrance waypoint.
	local journal = ns:GetModule("DungeonJournal")
	local origBundled = ns.QuestieDB.Bundled
	local origMapSymbols = ns.MapSymbols
	local origQuestData = ns.QuestData

	ns.QuestieDB.Bundled = function()
		return {
			Quest = {
				Get = function(id, field)
					if id == 9004 and field == "startInside" then return true end
					if id == 9005 and field == "startDropPoint" then return { { 1436, 33.2, 44.8 } } end
					return nil
				end,
				GetAll = function() return nil end,
			},
		}
	end
	ns.QuestData = {
		npcs = {
			[99001] = { "Test Giver", 1453, 55.1, 66.2, { 9006 }, {} },
		},
	}
	local dropPt, dropCanSet, dropKind = journal.PickupPoint(9005, 36)
	assert(dropKind == "drop" and dropPt and dropPt[1] == 1436 and dropCanSet == true,
		"PickupPoint resolves item-drop quests via startDropPoint")
	local egPt, egCanSet, egKind = journal.PickupPoint(9006, 36)
	assert(egKind == false and egPt and egPt[1] == 1453 and egCanSet == true,
		"PickupPoint falls back to player-recorded EG quest givers")
	ns.MapSymbols = {
		GetEntrance = function(instanceID)
			if instanceID == 36 then return 1436, 0.425, 0.718 end
		end,
	}
	local pt, ptCanSet, ptInside = journal.PickupPoint(9004, 36)
	assert(ptInside == true and pt and pt[1] == 1436 and math.abs(pt[2] - 42.5) < 0.01 and math.abs(pt[3] - 71.8) < 0.01 and ptCanSet == true,
		"PickupPoint resolves an inside-instance quest to the instance entrance")

	local fakeInsideRow = {
		quest = { id = 9004, name = "Inside Quest", level = 20, instanceID = 36, instanceName = "Deadmines" },
		Text = { SetTextColor = function() end },
		HighlightTexture = { Show = function() end, Hide = function() end },
	}
	local savedNormalLine, savedInstrLine = GameTooltip_AddNormalLine, GameTooltip_AddInstructionLine
	GameTooltip_AddNormalLine = function(tip, text) tip:AddLine(text) end
	GameTooltip_AddInstructionLine = function(tip, text) tip:AddLine(text) end
	local enterHandler = shown[1]:GetScript("OnEnter")
	enterHandler(fakeInsideRow)
	GameTooltip_AddNormalLine, GameTooltip_AddInstructionLine = savedNormalLine, savedInstrLine
	local sawInside, sawEntrance, sawEntranceClick, sawUnknown = false, false, false, false
	for _, line in ipairs(tooltip.lines) do
		if line == ns.L.JOURNAL_PICKUP_INSIDE then sawInside = true end
		if line:find("Westfall", 1, true) and line:find("42.5", 1, true) then sawEntrance = true end
		if line == ns.L.QUESTS_DUNGEON_LOG_ENTRANCE_CLICK then sawEntranceClick = true end
		if line == ns.L.JOURNAL_PICKUP_UNKNOWN then sawUnknown = true end
	end
	assert(sawInside and sawEntrance and sawEntranceClick and not sawUnknown,
		"inside-instance quest tooltip shows instance start and entrance waypoint hint instead of unknown")
	userWp, mapShownID = nil, nil
	clickHandler(fakeInsideRow, "LeftButton")
	assert(userWp and userWp.uiMapID == 1436 and mapShownID == 1436,
		"left-clicking an inside-instance quest sets waypoint to the instance entrance")

	ns.MapSymbols = { GetEntrance = function() return nil end }
	local ptNone, _, ptStillInside = journal.PickupPoint(9004, 36)
	assert(ptNone == nil and ptStillInside == true, "inside-instance quest without entrance still reports inside=true")
	printed = {}
	clickHandler(fakeInsideRow, "LeftButton")
	assert(printed[1] == ns.L.JOURNAL_PICKUP_INSIDE_MSG, "clicking inside-instance quest without entrance prints inside message")

	ns.QuestieDB.Bundled = origBundled
	ns.MapSymbols = origMapSymbols
	ns.QuestData = origQuestData

	-- Restore state cleanly.
	way.Clear()
	ns.DungeonJournalData.instances = saved.instances
	quests.db.dungeonLogQuests = saved.dungeonLogQuests
	quests.db.wowheadLink = saved.wowheadLink
	GameTooltip = saved.GameTooltip
	GRAY_FONT_COLOR, NORMAL_FONT_COLOR = saved.GRAY_FONT_COLOR, saved.NORMAL_FONT_COLOR
	_G.QuestScrollFrame = saved.QuestScrollFrame
	_G.WorldMapFrame = saved.WorldMapFrame
	C_QuestLog = saved.C_QuestLog
	C_Map = saved.C_Map
	C_SuperTrack = saved.C_SuperTrack
	_G.UiMapPoint = saved.UiMapPoint
	UnitFactionGroup = saved.UnitFactionGroup
	UnitClass = saved.UnitClass
	UnitRace = saved.UnitRace
	UnitLevel = saved.UnitLevel
	GetRealZoneText = saved.GetRealZoneText
	GetProfessions = saved.GetProfessions
	ns.QuestieDB.Bundled = saved.Bundled
	ns.PrintAlways = saved.PrintAlways
	ns.ShowEditWindow = saved.ShowEditWindow

	print("quests dungeon log OK")
end
