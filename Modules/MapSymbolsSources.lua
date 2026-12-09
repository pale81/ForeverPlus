-- Symbols and names on the world map: the sources. A source is function(mapID, add); add(x, y, symbol) with x, y from 0 to 1
local _, ns = ...
local L = ns.L
local P = ns.MapSymbolsPrivate
local Continent, ENTRANCE_SIZE, FLIGHT_SIZE = P.Continent, P.ENTRANCE_SIZE, P.FLIGHT_SIZE
local Flights = ns.MapFlightPoints
local ForZones, INN_SIZE, IsContinent, Options, PlaceName = P.ForZones, P.INN_SIZE, P.IsContinent, P.Options, P.PlaceName
local PlacePosition, QUEST_START_MERGE, QUEST_START_TOOLTIP_LIMIT = P.PlacePosition, P.QUEST_START_MERGE, P.QUEST_START_TOOLTIP_LIMIT
local QuestCalendar, Rect, Symbols, Text, WorldToMap = P.QuestCalendar, P.Rect, P.Symbols, P.Text, P.WorldToMap
local sources = P.sources

---------------------------------------------------------------------------
-- A source is function(mapID, add); add(x, y, symbol) with x, y from 0 to 1
-- on mapID and symbol = { kind, atlas | texture, size, round, color, label, font,
-- tooltip = function(tooltip, symbol), click = function(symbol, button) }.
Symbols.ForZones = ForZones

function Symbols.AddSource(source)
	sources[#sources + 1] = source
end

local function EntranceTooltip(tooltip, symbol)
	local db = Options()
	local showInfo = db.placeInfo and ns.InstanceInfo
	local details = db.entranceDetails and ns.MapEntranceInfo
	local names = symbol.data.names
	local compact = #names > 1
	if compact then
		tooltip:AddLine(L.WORLDMAP_ENTRANCE, 1, 1, 1)
	end
	for _, entry in ipairs(names) do
		local instanceID = entry[3]
		local name = entry[2] == "raid" and L.WORLDMAP_RAID:format(entry[1]) or entry[1]
		if compact then
			GameTooltip_AddBlankLineToTooltip(tooltip)
			GameTooltip_AddNormalLine(tooltip, name)
		else
			tooltip:AddLine(name, 1, 1, 1, true)
			tooltip:AddLine(L.WORLDMAP_ENTRANCE, 0.7, 0.7, 0.7, true)
		end
		local characterQuests = details and instanceID and details.AddSummary(tooltip, instanceID)
		local stats = instanceID and ns:GetModule("InstanceStats")
		if stats then
			local runs, deaths = stats.Get(instanceID)
			if runs then
				tooltip:AddDoubleLine(L.WORLDMAP_ENTRANCE_HISTORY, L.INSTSTATS_LINE:format(runs, deaths),
					0.85, 0.85, 0.85, 1, 1, 1, true)
			end
		end
		if characterQuests then
			details.AddUpgrades(tooltip, instanceID, characterQuests, compact, symbol)
		end
		local info = showInfo and instanceID and ns.InstanceInfo[instanceID]
		if info then
			GameTooltip_AddBlankLineToTooltip(tooltip)
			tooltip:AddLine(ns.PlaceText(GetLocale() == "deDE" and info.de or info.en), 0.8, 0.8, 0.8, true)
		end
	end
	if symbol.click then
		GameTooltip_AddBlankLineToTooltip(tooltip)
		GameTooltip_AddInstructionLine(tooltip, L.JOURNAL_ENTRANCE_CLICK)
	end
end

local function OpenEntrance(symbol, button)
	if button ~= "LeftButton" then return end
	local journal = ns:GetModule("DungeonJournal")
	local names = symbol.data.names
	local function Open(entry)
		GameTooltip:Hide()
		journal.Open(entry[3], symbol.mapID, symbol.data.x / 100, symbol.data.y / 100)
	end
	if #names == 1 then
		Open(names[1])
	else
		MenuUtil.CreateContextMenu(WorldMapFrame, function(_, root)
			root:CreateTitle(L.JOURNAL_TITLE)
			for _, entry in ipairs(names) do
				root:CreateButton(entry[1], Open, entry)
			end
		end)
	end
end

local function NpcTooltip(tooltip, symbol)
	local name = symbol.data.name or symbol.fallback
	local title = symbol.data.title or symbol.fallback
	tooltip:AddLine(name, 1, 1, 1)
	if title ~= name then
		tooltip:AddLine(title, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
	end
	if symbol.data.node then
		tooltip:AddLine(symbol.data.node, 0.8, 0.8, 0.8)
	end
end

Symbols.AddSource(function(mapID, add)
	if not (Options().entrances and P.entrances) then
		return
	end
	ForZones(mapID, function(zoneMapID, toMap)
		local onContinent = zoneMapID ~= mapID
		local journal = ns:GetModule("DungeonJournal")
		local clickable = journal and journal.IsEnabled()
		for _, entrance in ipairs(P.entrances[zoneMapID] or {}) do
			if not (onContinent and entrance.zoneOnly) then
				local raid = true
				for _, entry in ipairs(entrance.names) do
					raid = raid and entry[2] == "raid"
				end
				local x, y = toMap(entrance.x, entrance.y)
				add(x, y, { kind = "entrance", atlas = raid and "raid" or "dungeon", size = ENTRANCE_SIZE,
					data = entrance, mapID = zoneMapID, tooltip = EntranceTooltip, click = clickable and OpenEntrance or nil })
			end
		end
	end)
end)

local function HasMaskBit(mask, bitValue)
	return type(mask) == "number" and mask > 0 and math.floor(mask / bitValue) % 2 == 1
end

local function QuestCompleted(questID)
	local completed = C_QuestLog.IsQuestFlaggedCompleted(questID)
	return not ns.Secret(completed) and completed
end

local function QuestActive(questID)
	return ns.Number(C_QuestLog.GetLogIndexForQuestID(questID), 0) > 0
end

local function CompletedOrActive(questID)
	return QuestCompleted(questID) or QuestActive(questID)
end

local function CollectSkills(skills, ...)
	for i = 1, select("#", ...) do
		local index = select(i, ...)
		if index then
			local _, _, rank, _, _, _, skillLine = GetProfessionInfo(index)
			skillLine = ns.Number(skillLine)
			if skillLine then
				skills[skillLine] = ns.Number(rank, 0)
			end
		end
	end
	return skills
end

local function PlayerQuestCriteria(lib)
	local level = ns.Number(UnitLevel("player"), 1)
	local _, _, classID = UnitClass("player")
	local _, _, raceID = UnitRace("player")
	classID, raceID = ns.Number(classID), ns.Number(raceID)
	local faction = UnitFactionGroup("player")
	if ns.Secret(faction) then faction = nil end
	local enum = type(lib) == "table" and lib.Enum
	local raceMask = type(enum) == "table" and type(enum.raceMaskById) == "table" and enum.raceMaskById[raceID]
	if not raceMask and raceID then raceMask = 2 ^ (raceID - 1) end
	local classMask = classID and 2 ^ (classID - 1)
	local skills = type(GetProfessions) == "function" and type(GetProfessionInfo) == "function"
		and CollectSkills({}, GetProfessions()) or nil
	return level, raceMask, classMask, skills, faction
end

local function QuestStartAvailable(entry, lib, playerLevel, playerRaceMask, playerClassMask, playerSkills, faction)
	local quest = entry.data or entry
	if CompletedOrActive(quest.id) then
		return false
	end
	if playerLevel == nil then
		playerLevel, playerRaceMask, playerClassMask, playerSkills, faction = PlayerQuestCriteria(lib)
	end
	local gate = type(quest.gate) == "number" and quest.gate or 0
	local requiredLevel = math.floor(gate / 100000000000)
	if requiredLevel > 0 and playerLevel < requiredLevel then
		return false
	end
	if type(quest.maxLevel) == "number" and quest.maxLevel > 0 and playerLevel > quest.maxLevel then
		return false
	end
	local raceMask = math.floor((gate % 100000000) / 10000)
	local classMask = gate % 10000
	if not ns.QuestieDB.MatchesQuestStartRace(raceMask, playerRaceMask, faction) then
		return false
	end
	if classMask ~= 0 and playerClassMask and not HasMaskBit(classMask, playerClassMask) then
		return false
	end
	if type(quest.skill) == "number" and quest.skill > 0 and playerSkills then
		local skillLine = math.floor(quest.skill / 10000)
		local requiredSkill = quest.skill % 10000
		if (playerSkills[skillLine] or 0) < requiredSkill then
			return false
		end
	end
	if quest.any then
		local anyFound, anyCompleted = false, false
		for _, id in ipairs(quest.any) do
			anyFound = true
			if QuestCompleted(id) then
				anyCompleted = true
				break
			end
		end
		if anyFound and not anyCompleted then return false end
	end
	if quest.all then
		for _, id in ipairs(quest.all) do
			if not QuestCompleted(id) then return false end
		end
	end
	if quest.excluded then
		for _, id in ipairs(quest.excluded) do
			if CompletedOrActive(id) then return false end
		end
	end
	if quest.blockedBy and CompletedOrActive(quest.blockedBy) then return false end
	if quest.parent and not QuestActive(quest.parent) then return false end
	return true
end

local function QuestStartTooltip(tooltip, symbol)
	local entries, lib = symbol.data, ns.QuestieDB.Get()
	if entries.id then
		entries = { entries }
	end
	local titles = {}
	for _, entry in ipairs(entries) do
		titles[#titles + 1] = ns.QuestieDB.QuestName(lib, entry.id) or entry.name or L.JOURNAL_QUEST_ID:format(entry.id)
	end
	if #titles == 1 then
		tooltip:AddLine(titles[1], 1, 1, 1, true)
		tooltip:AddLine(L.WORLDMAP_QUEST_START, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
	else
		table.sort(titles)
		tooltip:AddLine(L.WORLDMAP_QUEST_START_GROUP:format(#titles), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
		local shown = math.min(#titles, QUEST_START_TOOLTIP_LIMIT)
		for i = 1, shown do
			tooltip:AddLine(titles[i], 1, 1, 1, true)
		end
		if #titles > shown then
			tooltip:AddLine(L.WORLDMAP_QUEST_START_MORE:format(#titles - shown), 0.8, 0.8, 0.8)
		end
	end
	GameTooltip_AddBlankLineToTooltip(tooltip)
	tooltip:AddLine(L.WORLDMAP_QUEST_START_REQUIREMENTS, 0.7, 0.7, 0.7, true)
end

Symbols.AddSource(function(mapID, add)
	local db = Options()
	if not (db.questStarts and P.questStarts) then
		return
	end
	local lib = ns.QuestieDB.Get()
	if not lib then return end
	local calendar = QuestCalendar.Read()
	local playerLevel, playerRaceMask, playerClassMask, playerSkills, faction = PlayerQuestCriteria(lib)
	local availability = {}
	-- The discovery marker already shows these quest starts on the zone map.
	local discoveries = db.discoveries and ns.MapDiscoveries[mapID]
	if discoveries then
		for _, discovery in ipairs(discoveries) do
			if discovery.replacesQuestStart and (not discovery.faction or discovery.faction == faction) then
				for _, questID in ipairs(discovery.quests or {}) do
					availability[questID] = false
				end
			end
		end
	end
	local groups = {}
	ForZones(mapID, function(zoneMapID, toMap)
		for _, entry in ipairs(P.questStarts[zoneMapID] or {}) do
			local id = entry.data.id
			local isAvailable = availability[id]
			if isAvailable == nil then
				isAvailable = QuestStartAvailable(entry, lib, playerLevel, playerRaceMask, playerClassMask, playerSkills, faction)
				availability[id] = isAvailable
			end
			if isAvailable and QuestCalendar.Allows(calendar, id, zoneMapID) then
				local x, y = toMap(entry.x, entry.y)
				local group
				for _, existing in ipairs(groups) do
					if math.abs(existing.x - x) < QUEST_START_MERGE and math.abs(existing.y - y) < QUEST_START_MERGE then
						group = existing
						break
					end
				end
				if not group then
					group = { x = x, y = y, entries = {}, quests = {} }
					groups[#groups + 1] = group
				end
				if not group.quests[id] then
					group.quests[id] = true
					group.entries[#group.entries + 1] = entry.data
				end
			end
		end
	end)
	for _, group in ipairs(groups) do
		add(group.x, group.y, { kind = "questStart", atlas = "QuestNormal", size = 16, data = group.entries, tooltip = QuestStartTooltip })
	end
end)

local function DiscoveryMarks()
	return ns:GetModule("WorldMap").cdb.collectedDiscoveries
end

local function DiscoveryQuestReached(id, onAccept, event, questID)
	local completed = C_QuestLog.IsQuestFlaggedCompleted(id)
	if (not ns.Secret(completed) and completed) or (event == "QUEST_TURNED_IN" and questID == id) then
		return true
	end
	if onAccept then
		local active = C_QuestLog.IsOnQuest(id)
		return (not ns.Secret(active) and active) or (event == "QUEST_ACCEPTED" and questID == id)
	end
	return false
end

local function DiscoveryFound(discovery, faction, event, questID)
	local fullScan = not event or event == "PLAYER_ENTERING_WORLD"
	if discovery.items and (fullScan or event == "BAG_UPDATE_DELAYED") then
		for _, item in ipairs(discovery.items) do
			if ns.Number(C_Item.GetItemCount(item, true), 0) > 0 then return true end
		end
	end
	if discovery.pet and (fullScan or event == "PET_JOURNAL_LIST_UPDATE") and C_PetJournal and C_PetJournal.GetNumPetsInJournal then
		local _, count = C_PetJournal.GetNumPetsInJournal(discovery.pet)
		if ns.Number(count, 0) > 0 then return true end
	end
	if discovery.toy and (fullScan or event == "NEW_TOY_ADDED") and PlayerHasToy then
		local owned = PlayerHasToy(discovery.toy)
		if not ns.Secret(owned) and owned then return true end
	end
	local quests = discovery.quests
	if not quests or not (fullScan or event == "QUEST_ACCEPTED" or event == "QUEST_TURNED_IN") then return false end
	if quests[faction] then
		return DiscoveryQuestReached(quests[faction], discovery.onAccept, event, questID)
	end
	for _, id in ipairs(quests) do
		if DiscoveryQuestReached(id, discovery.onAccept, event, questID) then return true end
	end
	return false
end

-- A live read also covers discoveries made since the last map scan.
function Symbols.IsUnfoundDiscovery(discovery, faction)
	return (not discovery.faction or discovery.faction == faction)
		and not DiscoveryMarks()[discovery.id] and not DiscoveryFound(discovery, faction)
end

function Symbols.ScanDiscoveries(_, event, questID)
	local collected = DiscoveryMarks()
	local faction = UnitFactionGroup("player")
	local changed = false
	for _, discoveries in pairs(ns.MapDiscoveries) do
		for _, discovery in ipairs(discoveries) do
			local id = discovery.id
			if collected[id] ~= true and (not discovery.faction or discovery.faction == faction)
				and DiscoveryFound(discovery, faction, event, questID) then
				changed = changed or not collected[id]
				collected[id] = true
			end
		end
	end
	if changed and Options().discoveries then Symbols.Refresh() end
end

function Symbols.ResetDiscoveryMarks()
	local collected = DiscoveryMarks()
	for id, status in pairs(collected) do
		if status == "manual" then collected[id] = nil end
	end
	Symbols.Refresh()
end

local function ClickDiscovery(symbol, button)
	if button == "LeftButton" and Options().discoveryWaypoint then
		local point = symbol.point
		local name = L.WORLDMAP_DISCOVERY_TEXT[symbol.data.name]
		GameTooltip:Hide()
		if not ns:GetModule("Waypoint").SetOnMap(symbol.mapID, point[1], point[2], name) then
			ns.PrintAlways(L.WAYPOINT_NOT_HERE)
		end
		return
	end
	if button ~= "RightButton" then return end
	local collected, id = DiscoveryMarks(), symbol.data.id
	if not collected[id] then collected[id] = "manual" end
	GameTooltip:Hide()
	Symbols.Refresh()
end

local function DiscoveryTooltip(tooltip, symbol)
	local discovery, point = symbol.data, symbol.point
	local strings = L.WORLDMAP_DISCOVERY_TEXT
	tooltip:AddLine(strings[discovery.name], 1, 1, 1, true)
	local start = discovery.start
	if type(start) == "table" then
		start = start[UnitFactionGroup("player")] or start.default
	end
	tooltip:AddLine(L.WORLDMAP_DISCOVERY_START:format(strings[start]), 0.9, 0.9, 0.9, true)
	local coordinates = (discovery.approximate or #discovery.points > 1) and L.WORLDMAP_DISCOVERY_POSSIBLE
		or L.WORLDMAP_DISCOVERY_COORDS
	tooltip:AddLine(coordinates:format(point[1], point[2]), 0.8, 0.8, 0.8, true)
	GameTooltip_AddBlankLineToTooltip(tooltip)
	tooltip:AddLine(strings[discovery.hint], 1, 0.82, 0, true)
	GameTooltip_AddBlankLineToTooltip(tooltip)
	if Options().discoveryWaypoint then
		GameTooltip_AddInstructionLine(tooltip, L.WORLDMAP_DISCOVERY_WAYPOINT_CLICK)
	end
	GameTooltip_AddInstructionLine(tooltip, L.WORLDMAP_DISCOVERY_MARK)
end

Symbols.AddSource(function(mapID, add)
	local discoveries = Options().discoveries and ns.MapDiscoveries[mapID]
	if not discoveries then return end
	local collected, faction = DiscoveryMarks(), UnitFactionGroup("player")
	for _, discovery in ipairs(discoveries) do
		if not collected[discovery.id] and (not discovery.faction or discovery.faction == faction) then
			for _, point in ipairs(discovery.points) do
				add(point[1] / 100, point[2] / 100, { kind = "discovery", texture = 1518645, round = true, size = 17,
					mapID = mapID, data = discovery, point = point, tooltip = DiscoveryTooltip, click = ClickDiscovery })
			end
		end
	end
end)

local function QuestTurnInTooltip(tooltip, symbol)
	tooltip:AddLine(L.QUEST_PREVIEW_TURNIN_NOW, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
	for _, title in ipairs(symbol.data) do
		tooltip:AddLine(title, 1, 1, 1, true)
	end
	if symbol.click then
		GameTooltip_AddInstructionLine(tooltip, L.WAYPOINT_QUEST_CLICK)
	end
end

local ClickQuestTurnIn = ns.Measured("Map symbols: quest turn-in click", function(symbol, button)
	if button ~= "LeftButton" or (IsShiftKeyDown and IsShiftKeyDown()) then
		return
	end
	local waypoint = ns:GetModule("Waypoint")
	if not (waypoint and waypoint.ToggleQuestPoint and waypoint.IsQuestClickEnabled and waypoint.IsQuestClickEnabled()) then
		return
	end
	GameTooltip:Hide()
	waypoint.ToggleQuestPoint(symbol.mapID, symbol.targetX * 100, symbol.targetY * 100, symbol.data[1], symbol.questIDs)
end)

Symbols.AddSource(function(mapID, add)
	-- Blizzard draws its own hand-in pins while its quest objectives filter is on.
	if not Options().questTurnIns or GetCVarBool("questPOI") then
		return
	end
	local ready = {}
	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(index)
		local id = info and ns.Number(info.questID, 0) or 0
		if id > 0 and not (info.isHeader or info.isHidden or info.isAutoComplete) and ns.IsQuestReady(id, index) then
			ready[id] = info
		end
	end
	if not next(ready) then
		return
	end

	local bundled = ns.QuestieDB.Bundled()
	local calendar = QuestCalendar.Read()
	local continent = IsContinent(mapID)
	local waypoint = ns:GetModule("Waypoint")
	local pins = {}
	local function AddPoint(id, x, y, zone, targetMapID, targetX, targetY)
		if not QuestCalendar.Allows(calendar, id, zone) then return false end
		x, y = ns.Number(x), ns.Number(y)
		if not (x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1) or (x == 0 and y == 0) then
			return false
		end
		local tx, ty = ns.Number(targetX), ns.Number(targetY)
		if not (tx and ty and tx >= 0 and tx <= 1 and ty >= 0 and ty <= 1) then
			targetMapID, tx, ty = mapID, x, y
		end
		local key = ("%.5f:%.5f"):format(x, y)
		local pin = pins[key]
		if not pin then
			pin = { x = x, y = y, titles = {}, quests = {}, questIDs = {},
				targetMapID = targetMapID or mapID, targetX = tx, targetY = ty }
			pins[key] = pin
		end
		if not pin.quests[id] then
			pin.quests[id] = true
			pin.questIDs[#pin.questIDs + 1] = id
			local title = Text(ready[id].title) or ns.QuestieDB.QuestName(bundled, id) or L.JOURNAL_QUEST_ID:format(id)
			pin.titles[#pin.titles + 1] = title
		end
		return true
	end

	local fromClient = {}
	local clientPoints = C_QuestLog.GetQuestsOnMap and C_QuestLog.GetQuestsOnMap(mapID)
	for _, point in ipairs(clientPoints or {}) do
		local id = ns.Number(point.questID)
		if ready[id] and not (point.isQuestStart or point.isMapIndicatorQuest) then
			local zone = ns.Number(point.mapID) or mapID
			local tMap, tx, ty = mapID, point.x, point.y
			if continent then
				local wMap, wx, wy
				if waypoint and waypoint.QuestPoint then
					wMap, wx, wy = waypoint.QuestPoint(id)
				end
				if wMap and wMap ~= mapID and wx and wy then
					tMap, tx, ty = wMap, wx, wy
				elseif zone ~= mapID then
					local rect = Rect(zone, mapID)
					if rect and rect[1] < rect[2] and rect[3] < rect[4] then
						local px, py = ns.Number(point.x), ns.Number(point.y)
						local zx = px and (px - rect[1]) / (rect[2] - rect[1])
						local zy = py and (py - rect[3]) / (rect[4] - rect[3])
						if zx and zy and zx >= 0 and zx <= 1 and zy >= 0 and zy <= 1 then
							tMap, tx, ty = zone, zx, zy
						end
					end
				end
			end
			if AddPoint(id, point.x, point.y, zone, tMap, tx, ty) then
				fromClient[id] = true
			end
		end
	end
	-- The bundled hand-in locations also work for quests missing from the client POIs.
	if bundled then
		for id in pairs(ready) do
			if not fromClient[id] then
				for _, point in ipairs(bundled.Quest.Get(id, "turnInPoint") or {}) do
					local zone, x, y = point[1], point[2] / 100, point[3] / 100
					local rect = continent and zone ~= mapID and Rect(zone, mapID)
					if zone == mapID then
						AddPoint(id, x, y, zone, zone, x, y)
					elseif rect and rect[1] < rect[2] and rect[3] < rect[4] then
						AddPoint(id, rect[1] + x * (rect[2] - rect[1]), rect[3] + y * (rect[4] - rect[3]), zone, zone, x, y)
					end
				end
			end
		end
	end
	local clickable = waypoint and waypoint.IsQuestClickEnabled and waypoint.IsQuestClickEnabled() or false
	for _, pin in pairs(pins) do
		table.sort(pin.titles)
		add(pin.x, pin.y, { kind = "questTurnIn", atlas = "QuestTurnin", size = 20, data = pin.titles,
			mapID = pin.targetMapID, targetX = pin.targetX, targetY = pin.targetY, questIDs = pin.questIDs,
			tooltip = QuestTurnInTooltip, click = clickable and ClickQuestTurnIn or nil })
	end
end)

local cityFlightsCache, cityFlightsNpcs = {}, nil

Symbols.AddSource(function(mapID, add)
	local db = Options()
	if not (db.flightPoints and P.npcs) then
		return
	end
	local taxiStatus = db.flightPointDiscoveryColors and {}
	local function AddFlight(x, y, flight, flightMapID)
		add(x, y, { kind = "flight", atlas = Flights.atlas[flight.faction] or Flights.atlas.N, size = FLIGHT_SIZE, data = flight,
			color = Flights.Color(flight.nodeID, mapID, flightMapID, taxiStatus), fallback = L.WORLDMAP_FLIGHT, tooltip = NpcTooltip })
	end
	ForZones(mapID, function(zoneMapID, toMap)
		for _, flight in ipairs(P.npcs.flights[zoneMapID] or {}) do
			local x, y = toMap(flight.x, flight.y)
			AddFlight(x, y, flight, zoneMapID)
		end
	end)
	-- The flight masters of the capitals sit on the city maps; the zone map around a city shows them too.
	if not IsContinent(mapID) then
		if cityFlightsNpcs ~= P.npcs then
			wipe(cityFlightsCache)
			cityFlightsNpcs = P.npcs
		end
		local extra = cityFlightsCache[mapID]
		if not extra then
			extra = {}
			for flightMap, list in pairs(P.npcs.flights) do
				local info = flightMap ~= mapID and C_Map.GetMapInfo(flightMap)
				if info and info.mapType == Enum.UIMapType.City then
					for _, flight in ipairs(list) do
						local continent, world = C_Map.GetWorldPosFromMapPos(flightMap, CreateVector2D(flight.x / 100, flight.y / 100))
						local worldX, worldY
						if world then
							worldX, worldY = world:GetXY()
						end
						worldX, worldY = ns.Number(worldX), ns.Number(worldY)
						if worldX and worldY and ns.Number(continent) then
							local _, x, y = WorldToMap(continent, worldX, worldY, mapID)
							if x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
								extra[#extra + 1] = { x = x, y = y, flight = flight, mapID = flightMap }
							end
						end
					end
				end
			end
			cityFlightsCache[mapID] = extra
		end
		for _, item in ipairs(extra) do
			AddFlight(item.x, item.y, item.flight, item.mapID)
		end
	end
end)

-- Inns only on zone and city maps (on continents they would cover the towns).
-- Besides QuestieDB's: the shipped list (Data/Inns.lua) and the inns the player
-- bound his hearthstone at (Modules/Innkeepers.lua), unless QuestieDB has them.
Symbols.AddSource(function(mapID, add)
	if not (Options().inns and P.npcs) or IsContinent(mapID) then
		return
	end
	local known = {}
	for _, inn in ipairs(P.npcs.inns[mapID] or {}) do
		known[inn.id or 0] = true
		add(inn.x / 100, inn.y / 100, { kind = "inn", atlas = "innkeeper", size = INN_SIZE, data = inn, fallback = L.WORLDMAP_INN, tooltip = NpcTooltip })
	end
	local faction = UnitFactionGroup("player")
	local letter = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
	local function AddKnown(id, map, x, y, team, name)
		if map == mapID and not known[id] and (team == "N" or team == letter) then
			known[id] = true
			add(x / 100, y / 100, { kind = "inn", atlas = "innkeeper", size = INN_SIZE, fallback = L.WORLDMAP_INN, tooltip = NpcTooltip,
				data = { id = id, x = x, y = y, name = name, faction = team == "N" and "AH" or team } })
		end
	end
	for id, inn in pairs(ns.db.innkeepers or {}) do
		AddKnown(id, inn[2], inn[3], inn[4], inn[5], inn[1])
	end
	for _, inn in ipairs(ns.InnData or {}) do
		AddKnown(inn[1], inn[2], inn[3], inn[4], inn[5], inn[6])
	end
end)

local function HasUnlearnedWeapons(master, classFile)
	if not classFile then return true end
	local isKnown = C_SpellBook and C_SpellBook.IsSpellKnown
	for _, skill in ipairs(master[6]) do
		local classes = ns.WeaponSkillClasses[skill]
		if not classes then return true end
		if classes[classFile] then
			local spellID = ns.WeaponSkillSpells[skill]
			local known = spellID and type(isKnown) == "function" and isKnown(spellID)
			if ns.Secret(known) or known ~= true then return true end
		end
	end
	return false
end

-- Weapon masters of the player's faction on their city map. Nearby masters with skills still to teach share a symbol.
function Symbols.WeaponMasterGroups(mapID, faction, classFile)
	local groups = {}
	for _, master in ipairs(ns.WeaponMasters or {}) do
		if master[1] == mapID and master[4] == faction and HasUnlearnedWeapons(master, classFile) then
			local group
			for _, known in ipairs(groups) do
				if math.abs(known.x - master[2]) < 1.5 and math.abs(known.y - master[3]) < 1.5 then
					group = known
				end
			end
			if not group then
				group = { x = master[2], y = master[3], masters = {} }
				groups[#groups + 1] = group
			end
			group.masters[#group.masters + 1] = master
		end
	end
	return groups
end

local function WeaponMasterTooltip(tooltip, symbol)
	local classFile = Text(select(2, UnitClass("player")))
	for _, master in ipairs(symbol.data.masters) do
		tooltip:AddLine(master[5], 1, 1, 1)
		tooltip:AddLine(L.WORLDMAP_WEAPON_MASTER, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
		for _, skill in ipairs(master[6]) do
			local usable = ns.WeaponSkillClasses[skill] and ns.WeaponSkillClasses[skill][classFile]
			local shade = usable and 0.95 or 0.5
			tooltip:AddLine("  " .. (L["WEAPON_" .. skill] or skill), shade, shade, shade)
		end
	end
	tooltip:AddLine(L.WORLDMAP_WEAPON_COST, 0.6, 0.6, 0.6, true)
end

Symbols.AddSource(function(mapID, add)
	if not Options().weaponMasters or IsContinent(mapID) then
		return
	end
	local faction = UnitFactionGroup("player")
	local letter = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
	local classFile = Text(select(2, UnitClass("player")))
	for _, group in ipairs(Symbols.WeaponMasterGroups(mapID, letter, classFile)) do
		add(group.x / 100, group.y / 100, { kind = "weapons", texture = [[Interface\Icons\INV_Sword_04]], round = true, size = INN_SIZE + 2, data = group,
			tooltip = WeaponMasterTooltip })
	end
end)

local overlayAreaCache = {} -- artID -> { { areaID, l, t, r, b }, ... } or false

local function OverlayAreasForArt(artID)
	local cached = artID and overlayAreaCache[artID]
	if cached ~= nil then
		return cached or nil
	end
	local raw = artID and ns.MapOverlayAreas and ns.MapOverlayAreas[artID]
	if not raw then
		if artID then overlayAreaCache[artID] = false end
		return nil
	end
	local list = {}
	for part in raw:gmatch("[^;]+") do
		local l, t, r, b, areaID = part:match("(%-?%d+),(%-?%d+),(%-?%d+),(%-?%d+),(%-?%d+)")
		l, t, r, b, areaID = tonumber(l), tonumber(t), tonumber(r), tonumber(b), tonumber(areaID)
		if areaID and areaID > 0 and l and t and r and b and r > l and b > t then
			list[#list + 1] = { areaID, l, t, r, b }
		end
	end
	overlayAreaCache[artID] = list
	return list
end

local function PlaceTooltip(name, text)
	return function(tooltip)
		tooltip:AddLine(name, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
		tooltip:AddLine(text, 1, 1, 1, true)
	end
end

local function FallbackAreaName(areaID)
	for _, place in ipairs(ns.Places or {}) do
		if place[4] == areaID then
			return place[5]
		end
	end
end

-- Invisible hover areas for towns, capitals and known landmarks (Data/PlaceInfo.lua):
-- on zone maps, MapOverlayAreas HitRects match the painted map text and zoom with it;
-- remaining places and capitals on continent maps fall back to Places.lua positions.
Symbols.AddSource(function(mapID, add)
	if not Options().placeInfo then
		return
	end
	local seenAreas = {}
	if ns.MapOverlayAreas and not IsContinent(mapID) and C_Map.GetMapArtID and C_Map.GetMapArtLayers then
		local artID = ns.Number(C_Map.GetMapArtID(mapID))
		local entries = artID and OverlayAreasForArt(artID)
		local layers = entries and C_Map.GetMapArtLayers(mapID)
		local layer = layers and layers[1]
		local lw = layer and ns.Number(layer.layerWidth, 0) or 0
		local lh = layer and ns.Number(layer.layerHeight, 0) or 0
		if entries and lw > 0 and lh > 0 then
			for _, entry in ipairs(entries) do
				local areaID = entry[1]
				local info = not seenAreas[areaID] and ((ns.PlaceInfo and ns.PlaceInfo[areaID]) or (ns.AreaInfo and ns.AreaInfo[areaID]))
				if info then
					local name = Text(C_Map.GetAreaInfo(areaID)) or FallbackAreaName(areaID)
					local text = name and ns.PlaceText(GetLocale() == "deDE" and info.de or info.en)
					if text then
						seenAreas[areaID] = true
						local l, t, r, b = entry[2] / lw, entry[3] / lh, entry[4] / lw, entry[5] / lh
						add((l + r) / 2, (t + b) / 2, { kind = "place", hover = true, name = name,
							rect = { l, t, r, b }, tooltip = PlaceTooltip(name, text) })
					end
				end
			end
		end
	end
	if ns.Places and ns.PlaceInfo then
		local continent = Continent(mapID)
		for _, place in ipairs(ns.Places) do
			local areaID = place[4]
			local info = not seenAreas[areaID] and ns.PlaceInfo[areaID]
			local city, home = place[6] == "city", place[7]
			local position = info and place[1] == continent and (city and home ~= mapID or not city and home == mapID)
				and PlacePosition(place, mapID)
			if position then
				local name = PlaceName(place)
				local text = ns.PlaceText(GetLocale() == "deDE" and info.de or info.en)
				if text then
					if areaID and areaID > 0 then
						seenAreas[areaID] = true
					end
					add(position[1], position[2], { kind = "place", hover = true, name = name,
						width = city and 64 or 48, height = city and 32 or 24,
						tooltip = PlaceTooltip(name, text) })
				end
			end
		end
	end
end)

