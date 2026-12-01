-- Regression tests for available dungeon quests in the quest log (Modules/QuestsDungeonLog.lua).
do
	local quests = ns:GetModule("Quests")
	local way = ns:GetModule("Waypoint")
	local P = ns.QuestsPrivate
	local info = ns.MapEntranceInfo

	local saved = {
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

	-- Minimal fake instance (9999) with 4 quests:
	-- 9001: active in quest log
	-- 9002: available Alliance quest (level 18), startPoint on map 1436 (Westfall)
	-- 9003: available Alliance quest (level 20), startPoint on map 1453 (Stormwind)
	-- 9004: Horde-only quest (must be filtered out for Alliance)
	-- 9005: completed quest (must be filtered out)
	-- 9006: requires level 30 (must be filtered out for level 22)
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
			},
		},
	}
	ns.DungeonJournalData.instances = fakeInstances

	local questMeta = {
		[9002] = { name = "Oh Brother...", startPoints = { { 1436, 42.5, 71.2 } } },
		[9003] = { name = "Collecting Memories", startPoints = { { 1453, 60.1, 30.4 } } },
	}
	ns.QuestieDB.Bundled = function()
		return {
			Quest = {
				Exists = function(id) return questMeta[id] ~= nil end,
				Get = function(id, field)
					return questMeta[id] and questMeta[id][field]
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

	local headerCollapsed = false
	C_QuestLog = {
		GetNumQuestLogEntries = function() return 2 end,
		GetInfo = function(index)
			if index == 1 then
				return { isHeader = true, title = "Test Deadmines", isCollapsed = headerCollapsed }
			elseif index == 2 then
				return { isHeader = false, questID = 9001, title = "Active Dungeon Quest" }
			end
		end,
		IsQuestFlaggedCompleted = function(id) return id == 9005 end,
		GetLogIndexForQuestID = function(id) return id == 9001 and 2 or nil end,
		GetTitleForQuestID = function(id)
			return questMeta[id] and questMeta[id].name
		end,
		RequestLoadQuestByID = function() end,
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
	function headerBtn:GetText() return "Test Deadmines" end
	headerBtn.layoutIndex = 1
	headerBtn.questLogIndex = 1
	headerBtn:Show()

	local otherHeader = NewFrame("Button", nil, contents)
	function otherHeader:GetText() return "Elwynn Forest" end
	otherHeader.layoutIndex = 3
	otherHeader.questLogIndex = 3
	otherHeader:Show()

	local titleBtn = NewFrame("Button", nil, contents)
	titleBtn.layoutIndex = 2
	titleBtn.leftPadding = 4
	titleBtn:Show()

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
	_G.QuestScrollFrame.titleFramePool = MakePool({ titleBtn })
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

	local shown = ShownRows()
	assert(#shown == 2, "only the 2 available Alliance quests are shown, got " .. #shown)
	assert(shown[1].quest.id == 9002 and shown[2].quest.id == 9003, "sorted by level then name")
	assert(shown[1].layoutIndex > 2 and shown[1].layoutIndex < 3, "placed between active quest and next header")
	assert(shown[2].layoutIndex > shown[1].layoutIndex and shown[2].layoutIndex < 3, "strictly increasing layoutIndex")
	assert(layoutCalls == 1, "Contents:Layout called after adding rows")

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

	-- 5. Search box filters available dungeon quests.
	searchText = "memories"
	P.UpdateDungeonLogQuests()
	shown = ShownRows()
	assert(#shown == 1 and shown[1].quest.id == 9003, "search filter narrows available dungeon quests")
	searchText = ""

	-- 6. Collapsed dungeon header hides available quests.
	headerCollapsed = true
	P.UpdateDungeonLogQuests()
	assert(#ShownRows() == 0, "collapsed header shows no available dungeon quests")
	headerCollapsed = false
	P.UpdateDungeonLogQuests()
	assert(#ShownRows() == 2, "expanding header restores available dungeon quests")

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

	-- Restore state cleanly.
	way.Clear()
	ns.DungeonJournalData.instances = saved.instances
	quests.db.dungeonLogQuests = saved.dungeonLogQuests
	quests.db.wowheadLink = saved.wowheadLink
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
