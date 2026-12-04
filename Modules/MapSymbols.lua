-- Symbols and names on the world map: instance entrances, flight masters,
-- inns, names of towns and capitals and the recipe radar's vendors. Own
-- frames over Blizzard's map canvas instead of its pin system: pins acquired
-- from addon code set protected mouse settings (SetPassThroughButtons) and
-- are blocked in combat. Options live in the WorldMap module and the radar.
local _, ns = ...
local P = {} -- shared with the MapSymbols*.lua files after this one in ForeverPlus.toc
ns.MapSymbolsPrivate = P
local L = ns.L
local QuestCalendar = ns.MapQuestCalendar

local Symbols = {}
ns.MapSymbols = Symbols

local ENTRANCE_SIZE, FLIGHT_SIZE, INN_SIZE = 22, 16, 15
local MERGE_DISTANCE = 1 -- entrances closer than this (map percent) share a symbol
local QUEST_START_MERGE, QUEST_START_TOOLTIP_LIMIT = 0.008, 15 -- canvas fraction; max quest lines per tooltip
-- npcFlags bits in QuestieDB's Forever data (checked on known flight masters
-- and innkeepers); the inn flag also marks some mount vendors, so innkeepers
-- are recognised by their base title as well.
local FLIGHT_MASTER_FLAG, INNKEEPER_FLAG = 8, 128
local INNKEEPER_TITLE = "Innkeeper"
local FLIGHT_ATLAS = { A = "taxinode_alliance", H = "taxinode_horde", AH = "taxinode_neutral" }
local ROUND_MASK = [[Interface\CharacterFrame\TempPortraitAlphaMask]]

local frames = {}; P.used = 0
local sources = {}
local npcsBuilding = false
local questStartsBuilding = false
local rects = {}      -- "child:parent" -> { left, right, top, bottom } or false
local continents = {} -- uiMapID -> continent (instance map) ID or false
local positions = {}  -- uiMapID -> { [place] = { x, y } or false }

local function Text(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then
		return value
	end
end

local function Options()
	return ns:GetModule("WorldMap").db
end

---------------------------------------------------------------------------
-- Map geometry
---------------------------------------------------------------------------
local function IsContinent(mapID)
	local info = C_Map.GetMapInfo(mapID)
	return info and info.mapType == Enum.UIMapType.Continent or false
end

-- Position of a child map on a continent map (0–1), cached.
local function Rect(child, parent)
	local key = child .. ":" .. parent
	local rect = rects[key]
	if rect == nil then
		local left, right, top, bottom = C_Map.GetMapRectOnMap(child, parent)
		rect = left and right and top and bottom and { left, right, top, bottom } or false
		rects[key] = rect
	end
	return rect or nil
end

-- Calls fn(zoneMapID, toMap) for the map itself and, on continents, for its
-- zones; toMap(x, y) turns a zone position in percent into one on the map (0–1).
local function ForZones(mapID, fn)
	fn(mapID, function(x, y)
		return x / 100, y / 100
	end)
	if not IsContinent(mapID) then
		return
	end
	for _, child in ipairs(C_Map.GetMapChildrenInfo(mapID) or {}) do
		local rect = child.mapID and Rect(child.mapID, mapID)
		if rect then
			fn(child.mapID, function(x, y)
				return rect[1] + x / 100 * (rect[2] - rect[1]), rect[3] + y / 100 * (rect[4] - rect[3])
			end)
		end
	end
end

local function Continent(mapID)
	local continent = continents[mapID]
	if continent == nil then
		local id = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(0.5, 0.5))
		continent = ns.Number(id) or false
		continents[mapID] = continent
	end
	return continent or nil
end

-- Map of a world position and the position on that map, or on mapID.
local function WorldToMap(continent, x, y, mapID)
	local uiMapID, position = C_Map.GetMapPosFromWorldPos(continent, CreateVector2D(x, y), mapID)
	if not position then
		return nil
	end
	local px, py = position:GetXY()
	return ns.Number(uiMapID), ns.Number(px), ns.Number(py)
end

---------------------------------------------------------------------------
-- Data
---------------------------------------------------------------------------
local function AddEntrance(uiMapID, x, y, name, kind, instanceID, zoneOnly)
	local list = P.entrances[uiMapID]
	if not list then
		list = {}
		P.entrances[uiMapID] = list
	end
	local onlyZone = zoneOnly and true or false
	for _, entrance in ipairs(list) do
		if (entrance.zoneOnly and true or false) == onlyZone
			and math.abs(entrance.x - x) < MERGE_DISTANCE and math.abs(entrance.y - y) < MERGE_DISTANCE then
			for _, known in ipairs(entrance.names) do
				if known[1] == name then
					return
				end
			end
			entrance.names[#entrance.names + 1] = { name, kind, instanceID }
			return
		end
	end
	list[#list + 1] = { x = x, y = y, zoneOnly = onlyZone or nil, names = { { name, kind, instanceID } } }
end

-- Entrances of the instances in the client's group finder
-- (Data/Instances.lua): positions from the shipped data (Data/Points.lua),
-- QuestieDB's for the instances it does not cover; names from the client.
local function BuildEntrances(lib)
	P.entrances = {}
	local covered = {}
	local points = ns.Points and ns.Points.entrances or {}
	for instanceID, kind in pairs(ns.Instances or {}) do
		local row = points[instanceID]
		if row then
			local name = Text(GetRealZoneText(instanceID)) or row[1]
			if row[2] == "p" and type(row[3]) == "table" then
				for _, pt in ipairs(row[3]) do
					if type(pt) == "table" and pt[1] and pt[2] and pt[3] then
						covered[instanceID] = true
						AddEntrance(pt[1], pt[2], pt[3], name, kind, instanceID, pt[4])
					end
				end
			else
				local uiMapID, x, y
				if row[2] == "w" then
					uiMapID, x, y = WorldToMap(row[3], row[4], row[5], row[6])
					if not (x and y and x > 0 and x < 1 and y > 0 and y < 1) then
						uiMapID = nil
					end
					x, y = x and x * 100, y and y * 100
				else
					uiMapID, x, y = row[3], row[4], row[5]
				end
				if uiMapID and x and y then
					covered[instanceID] = true
					AddEntrance(uiMapID, x, y, name, kind, instanceID)
				end
			end
		end
	end
	if not lib then
		return
	end
	local ok, zoneDB = pcall(lib.Support.Get, "ZoneDB")
	local dungeons = ok and type(zoneDB) == "table" and type(zoneDB.private) == "table" and zoneDB.private.dungeons
	local instanceAreas = ok and type(zoneDB) == "table" and zoneDB.instanceIdToAreaId
	if type(dungeons) ~= "table" or type(instanceAreas) ~= "table" then
		return
	end
	for instanceID, kind in pairs(ns.Instances or {}) do
		local areaID = not covered[instanceID] and instanceAreas[instanceID]
		local entry = areaID and dungeons[areaID]
		if type(entry) == "table" and type(entry[4]) == "table" then
			local name = Text(GetRealZoneText(instanceID)) or Text(entry[1]) or tostring(instanceID)
			for _, location in ipairs(entry[4]) do
				local uiMapID = type(location) == "table" and ns.QuestieDB.UiMapForArea(lib, location[1])
				local x, y = uiMapID and location[2], uiMapID and location[3]
				if type(x) == "number" and type(y) == "number" then
					AddEntrance(uiMapID, x, y, name, kind, instanceID)
				end
			end
		end
	end
end

function Symbols.GetEntrance(instanceID)
	if not P.entrances then BuildEntrances(ns.QuestieDB.Get()) end
	local fallbackMap, fallbackX, fallbackY
	for mapID, entries in pairs(P.entrances) do
		for _, entrance in ipairs(entries) do
			for _, entry in ipairs(entrance.names) do
				if entry[3] == instanceID then
					if not entrance.zoneOnly then
						return mapID, entrance.x / 100, entrance.y / 100
					elseif not fallbackMap then
						fallbackMap, fallbackX, fallbackY = mapID, entrance.x / 100, entrance.y / 100
					end
				end
			end
		end
	end
	return fallbackMap, fallbackX, fallbackY
end

local function HasFlag(flags, flag)
	return type(flags) == "number" and math.floor(flags / flag) % 2 == 1
end

local function AddNpc(list, lib, npc, id, faction)
	for uiMapID, points in pairs(ns.QuestieDB.SpawnsByMap(lib, npc.Get(id, "spawns"))) do
		local entries = list[uiMapID]
		if not entries then
			entries = {}
			list[uiMapID] = entries
		end
		entries[#entries + 1] = { id = id, x = points[1][1], y = points[1][2], name = Text(npc.Get(id, "name")),
			title = Text(npc.Get(id, "subName")), faction = faction }
	end
end

local function LocalFlightNode(flight, nodeID)
	local area = flight[9] and Text(C_Map.GetAreaInfo(flight[9])) or L.WORLDMAP_FLIGHT_PLACES[nodeID]
	local info = C_Map.GetMapInfo(flight[2])
	local zone = info and Text(info.name)
	if area and zone and area ~= zone then
		return L.WORLDMAP_FLIGHT_LOCATION:format(area, zone)
	end
	return area or zone
end

-- Flight masters of the player's faction and neutral ones from Data/Points.lua.
local function BundledFlights(letter)
	local list = {}
	local german = GetLocale() == "deDE"
	for nodeID, flight in pairs(ns.Points and ns.Points.flights or {}) do
		local team = flight[5]
		if team == "N" or team == letter then
			local uiMapID = flight[2]
			local name, title, node = flight[6] or flight[1], flight[7], flight[1]
			if german then
				local special = L.WORLDMAP_FLIGHT_MASTERS[flight[8]]
				name = special and special[1] or flight[6]
				title = special and special[2] or L.WORLDMAP_FLIGHT_TITLES[title]
				node = LocalFlightNode(flight, nodeID)
			end
			list[uiMapID] = list[uiMapID] or {}
			tinsert(list[uiMapID], { nodeID = nodeID, x = flight[3], y = flight[4], name = name, title = title,
				node = node, faction = team == "N" and "AH" or team })
		end
	end
	return list
end

-- Flight masters (shipped data, else QuestieDB's) and innkeepers (QuestieDB)
-- of the player's faction and neutral ones, read once in the background.
local function BuildNpcs(lib, onDone)
	if P.npcs or npcsBuilding then
		return
	end
	local faction = UnitFactionGroup("player")
	local letter = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
	local found = { flights = BundledFlights(letter), inns = {} }
	local bundledFlights = next(found.flights) ~= nil
	local npc = lib and lib.Npc
	if type(npc) ~= "table" or type(npc.GetAllIds) ~= "function" or type(npc.Get) ~= "function" then
		P.npcs = found
		return
	end
	npcsBuilding = true
	local raw = type(npc.GetRaw) == "function" and npc.GetRaw or npc.Get
	local ids = npc.GetAllIds() or {}
	ns.RunSliced("Map symbols: NPCs", #ids, function(i)
		local id = ids[i]
		local flags = npc.Get(id, "npcFlags")
		local flight, inn = HasFlag(flags, FLIGHT_MASTER_FLAG) and not bundledFlights, HasFlag(flags, INNKEEPER_FLAG)
		if flight or inn then
			local friendly = npc.Get(id, "friendlyToFaction")
			if type(friendly) == "string" and letter and friendly:find(letter, 1, true) then
				if flight then
					AddNpc(found.flights, lib, npc, id, friendly)
				end
				if inn and raw(id, "subName") == INNKEEPER_TITLE then
					AddNpc(found.inns, lib, npc, id, friendly)
				end
			end
		end
	end, function()
		P.npcs, npcsBuilding = found, false
		onDone()
	end)
end

local function BuildQuestStarts(lib, onDone)
	if P.questStarts or questStartsBuilding then
		return
	end
	local bundled = ns.QuestieDB.Bundled()
	local quest = bundled and bundled.Quest or lib.Quest
	if type(quest) ~= "table" or type(quest.GetAllIds) ~= "function" or type(quest.Get) ~= "function" then
		P.questStarts = {}
		return
	end
	questStartsBuilding = true
	local ids = quest.GetAllIds() or {}
	local found = {}
	ns.RunSliced("Map symbols: quest starts", #ids, function(i)
		local id = ids[i]
		local points = quest.Get(id, "startPoints")
		if type(points) == "table" then
			local entry = {
				id = id, gate = quest.Get(id, "startGate"),
				any = quest.Get(id, "startRequiresAny"), all = quest.Get(id, "startRequiresAll"),
				excluded = quest.Get(id, "startExcluded"), blockedBy = quest.Get(id, "startBlockedBy"),
				parent = quest.Get(id, "startParent"), skill = quest.Get(id, "startSkill"),
				maxLevel = quest.Get(id, "startMaxLevel"), name = quest.Get(id, "name"),
			}
			for _, point in ipairs(points) do
				if type(point) == "table" and type(point[1]) == "number"
					and type(point[2]) == "number" and type(point[3]) == "number" then
					local list = found[point[1]] or {}
					found[point[1]] = list
					-- Share metadata for every point of this quest. Copying all of
					-- these fields per point created thousands of table fields while
					-- opening the world map.
					list[#list + 1] = { x = point[2], y = point[3], data = entry }
				end
			end
		end
	end, function()
		P.questStarts, questStartsBuilding = found, false
		onDone()
	end)
end

-- Position of a place from Data/Places.lua on a map (0–1), cached per map.
local function PlacePosition(place, mapID)
	local cache = positions[mapID]
	if not cache then
		cache = {}
		positions[mapID] = cache
	end
	local cached = cache[place]
	if cached == nil then
		local _, x, y = WorldToMap(place[1], place[2], place[3], mapID)
		cached = x and y and x > 0 and x < 1 and y > 0 and y < 1 and { x, y } or false
		cache[place] = cached
	end
	return cached or nil
end

local function PlaceName(place)
	local info = place[4] ~= 0 and C_Map.GetAreaInfo(place[4])
	return Text(info) or place[5]
end

---------------------------------------------------------------------------
-- Sources

-- For the MapSymbols*.lua files loaded after this one.
P.BuildEntrances = BuildEntrances
P.BuildNpcs = BuildNpcs
P.BuildQuestStarts = BuildQuestStarts
P.Continent = Continent
P.ENTRANCE_SIZE = ENTRANCE_SIZE
P.FLIGHT_ATLAS = FLIGHT_ATLAS
P.FLIGHT_SIZE = FLIGHT_SIZE
P.ForZones = ForZones
P.INN_SIZE = INN_SIZE
P.IsContinent = IsContinent
P.Options = Options
P.PlaceName = PlaceName
P.PlacePosition = PlacePosition
P.QUEST_START_MERGE = QUEST_START_MERGE
P.QUEST_START_TOOLTIP_LIMIT = QUEST_START_TOOLTIP_LIMIT
P.QuestCalendar = QuestCalendar
P.ROUND_MASK = ROUND_MASK
P.Rect = Rect
P.Symbols = Symbols
P.Text = Text
P.WorldToMap = WorldToMap
P.frames = frames
P.sources = sources
