-- Travel route planner: finds the fastest combination of hearthstone/teleports,
-- measured or estimated flight routes, ships/zeppelins, and walking/riding to an
-- active waypoint or a chosen world-map destination.
local _, ns = ...
local P = {}
ns.RoutePlannerPrivate = P
local L = ns.L

local RoutePlanner = ns:NewModule("RoutePlanner", {
	title = L.ROUTE_TITLE,
	order = 5.37,
	defaults = {
		enabled = true,
		mapPanel = true,
		mapOverlay = true,
		hud = true,
		guideSteps = true,
		onlyKnownFlights = true,
		useTeleports = true,
		useTransports = true,
		bindLocations = {},
		flightNames = {},
	},
	charDefaults = {
		mountedSpeed = nil,
		discoveredFlights = {},
		unreachableFlights = {},
		bindLocation = nil,
		flightDiscoveryVersion = 1,
	},
})

local WALK_SPEED = 7
local WALK_DETOUR_LONG = 1.20
local WALK_DETOUR_SHORT = 1.05
local SHORT_WALK_YARDS = 80
local FLIGHT_SPEED = 21
local FLIGHT_DETOUR = 1.30
local FLIGHT_BASE_SECONDS = 15
local FLIGHT_BOARDING_OVERHEAD = 10
local FLIGHT_MIN_PLAUSIBLE_SPEED = 6
local FLIGHT_MAX_PLAUSIBLE_SPEED = 55
local TELEPORT_CAST_SECONDS = 10
local TELEPORT_READY_TOLERANCE = 5
local HEARTH_PREFERENCE_PENALTY = 45
local TELEPORT_PREFERENCE_PENALTY = 15
local MIN_TELEPORT_DISTANCE_YARDS = 250
local TRANSPORT_DWELL_SECONDS = 25
local SKIP_TRIVIAL_WALK_YARDS = 35
local RECALC_DISTANCE_YARDS = 45
local RECALC_INTERVAL = 1.0
local MIN_SPEED_RECORD = 7.5
local MAX_SPEED_RECORD = 20
local FLIGHT_DISCOVERY_VERSION = 2

-- Maps isolated from mainland continents by sea (prevent walking across the ocean).
local ISOLATED_MAPS = {
	[1438] = "teldrassil",
	[1457] = "teldrassil",
	[2548] = "riverglades",
	[2521] = "zephras",
}

-- Overview continent UiMapIDs used to project into Azeroth (947) and query C_TaxiMap.
local CONTINENT_UIMAP = {
	[0] = 1415, -- Eastern Kingdoms
	[1] = 1414, -- Kalimdor
}
local OVERVIEW_MAPS = { 1414, 1415, 2521, 2548 }
local CITY_MAPS = { 1453, 1455, 1457, 1454, 1456, 1458 }

-- Fixed personal teleport landing spots (mapID, normalized x, y).
local TELEPORT_DESTINATIONS = {
	["spell:3561"] = { mapID = 1453, x = 0.490, y = 0.870 }, -- Teleport: Stormwind
	["spell:3562"] = { mapID = 1455, x = 0.255, y = 0.085 }, -- Teleport: Ironforge
	["spell:3565"] = { mapID = 1457, x = 0.400, y = 0.815 }, -- Teleport: Darnassus
	["spell:3567"] = { mapID = 1454, x = 0.385, y = 0.855 }, -- Teleport: Orgrimmar
	["spell:3563"] = { mapID = 1458, x = 0.845, y = 0.170 }, -- Teleport: Undercity
	["spell:3566"] = { mapID = 1456, x = 0.295, y = 0.290 }, -- Teleport: Thunder Bluff
	["spell:18960"] = { mapID = 1450, x = 0.560, y = 0.320 }, -- Teleport: Moonglade
	["item:21711"] = { mapID = 1450, x = 0.560, y = 0.320 }, -- Lunar Festival Invitation
	["item:18984"] = { mapID = 1452, x = 0.613, y = 0.375 }, -- Dimensional Ripper - Everlook
	["item:18986"] = { mapID = 1446, x = 0.513, y = 0.280 }, -- Ultrasafe Transporter: Gadgetzan
}

-- Port areaID -> faction ("A", "H", or "N" if omitted).
local PORT_FACTIONS = {
	[17203] = "A", -- Stormwind Harbor
	[150] = "A",   -- Menethil Harbor
	[271] = "A",   -- Southshore
	[442] = "A",   -- Auberdine
	[513] = "A",   -- Theramore Isle
	[702] = "A",   -- Rut'theran Village
	[1116] = "A",  -- Feathermoon Stronghold
	[1637] = "H",  -- Orgrimmar
	[1497] = "H",  -- Undercity / Tirisfal
	[117] = "H",   -- Grom'gol Base Camp
	[17045] = "H", -- Mulgore Zeppelin
}

P.activeRoute = nil
P.panelClosedForTarget = false
P.lastWaypointSig = nil
P.taxiMapStatus = {} -- nodeID -> "discovered" | "undiscovered"
P.taxiMapScanned = false
P.taxiMapHasData = false
P.worldPosCache = {}
P.rectCache = {}

---------------------------------------------------------------------------
-- Helpers & formatting
---------------------------------------------------------------------------
local function PlainText(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then
		return value
	end
end

local function NormalizeName(text)
	text = PlainText(text)
	if not text then
		return nil
	end
	return strtrim(ns.LowerCommand(text))
end

local function PlayerFactionLetter()
	local faction = PlainText(UnitFactionGroup("player"))
	if faction == "Alliance" then
		return "A"
	elseif faction == "Horde" then
		return "H"
	end
	return "N"
end

function P.FormatDuration(seconds, approx)
	seconds = math.max(0, math.floor((seconds or 0) + 0.5))
	local prefix = approx and "~" or ""
	if seconds >= 3600 then
		return ("%s%d:%02d:%02d"):format(prefix, math.floor(seconds / 3600), math.floor((seconds % 3600) / 60), seconds % 60)
	elseif seconds >= 60 then
		return ("%s%d:%02d"):format(prefix, math.floor(seconds / 60), seconds % 60)
	end
	return ("%s%d s"):format(prefix, seconds)
end
RoutePlanner.FormatDuration = P.FormatDuration

local function MapName(mapID)
	local info = mapID and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
	return info and PlainText(info.name)
end

local function AreaName(areaID)
	return areaID and areaID > 0 and C_Map and C_Map.GetAreaInfo and PlainText(C_Map.GetAreaInfo(areaID)) or nil
end

local function LandmassOf(mapID, continent)
	if mapID and ISOLATED_MAPS[mapID] then
		return ISOLATED_MAPS[mapID]
	end
	if continent ~= nil then
		return "c:" .. tostring(continent)
	end
	return "m:" .. tostring(mapID or 0)
end
RoutePlanner.LandmassOf = LandmassOf

local function MapRect(child, parent)
	local key = tostring(child) .. ":" .. tostring(parent)
	local cached = P.rectCache[key]
	if cached == nil then
		local l, r, t, b
		if C_Map and C_Map.GetMapRectOnMap then
			l, r, t, b = C_Map.GetMapRectOnMap(child, parent)
		end
		l, r, t, b = ns.Number(l), ns.Number(r), ns.Number(t), ns.Number(b)
		if l and r and t and b and r > l and b > t then
			cached = { l, r, t, b }
		else
			cached = false
		end
		P.rectCache[key] = cached
	end
	return cached or nil
end

local function WorldPos(mapID, x, y)
	if not (mapID and x and y) then
		return nil
	end
	if CreateVector2D and C_Map and C_Map.GetWorldPosFromMapPos then
		local continent, vec = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(x, y))
		continent = ns.Number(continent)
		if continent and vec and not ns.Secret(vec) then
			local wx, wy = vec:GetXY()
			wx, wy = ns.Number(wx), ns.Number(wy)
			if wx and wy then
				return continent, wx, wy
			end
		end
	end
	return nil
end

local function MakePoint(mapID, x, y, name, continent, wx, wy)
	if not (mapID and x and y) then
		return nil
	end
	if continent == nil or wx == nil or wy == nil then
		local wc, rx, ry = WorldPos(mapID, x, y)
		if wc then
			continent, wx, wy = wc, rx, ry
		end
	end
	return {
		mapID = mapID,
		x = x,
		y = y,
		name = name or MapName(mapID) or "?",
		continent = continent,
		wx = wx,
		wy = wy,
		landmass = LandmassOf(mapID, continent),
	}
end
RoutePlanner.MakePoint = MakePoint

local function WorldDistance(a, b)
	if not (a and b) or a.landmass ~= b.landmass then
		return nil
	end
	if a.wx and b.wx and a.continent == b.continent then
		local dx, dy = a.wx - b.wx, a.wy - b.wy
		return math.sqrt(dx * dx + dy * dy)
	end
	if a.mapID == b.mapID and C_Map and C_Map.GetMapWorldSize then
		local w, h = C_Map.GetMapWorldSize(a.mapID)
		w, h = ns.Number(w, 0), ns.Number(h, 0)
		if w > 0 and h > 0 then
			local dx, dy = (a.x - b.x) * w, (a.y - b.y) * h
			return math.sqrt(dx * dx + dy * dy)
		end
	end
	return nil
end
RoutePlanner.WorldDistance = WorldDistance

-- Projects a point onto viewMapID in normalized (0..1) coordinates, or nil if outside.
function P.ProjectToMap(point, viewMapID)
	if not (point and viewMapID) then
		return nil
	end
	if point.mapID == viewMapID then
		return point.x, point.y
	end
	local rect = MapRect(point.mapID, viewMapID)
	if rect then
		local vx = rect[1] + point.x * (rect[2] - rect[1])
		local vy = rect[3] + point.y * (rect[4] - rect[3])
		if vx >= 0 and vx <= 1 and vy >= 0 and vy <= 1 then
			return vx, vy
		end
	end
	if point.continent ~= nil and point.wx and point.wy and CreateVector2D and C_Map and C_Map.GetMapPosFromWorldPos then
		local outMap, vec = C_Map.GetMapPosFromWorldPos(point.continent, CreateVector2D(point.wx, point.wy), viewMapID)
		if ns.Number(outMap) == viewMapID and vec and not ns.Secret(vec) then
			local vx, vy = vec:GetXY()
			vx, vy = ns.Number(vx), ns.Number(vy)
			if vx and vy and vx >= 0 and vx <= 1 and vy >= 0 and vy <= 1 then
				return vx, vy
			end
		end
	end
	-- For Azeroth world map (947), project via continent overview map when direct rect fails.
	local contMap = point.continent ~= nil and CONTINENT_UIMAP[point.continent]
	if contMap and contMap ~= viewMapID then
		local cx, cy = P.ProjectToMap(point, contMap)
		local contRect = cx and cy and MapRect(contMap, viewMapID)
		if contRect then
			local vx = contRect[1] + cx * (contRect[2] - contRect[1])
			local vy = contRect[3] + cy * (contRect[4] - contRect[3])
			if vx >= 0 and vx <= 1 and vy >= 0 and vy <= 1 then
				return vx, vy
			end
		end
	end
	-- Transport stops already carry curated overview/world coordinates.
	if point.mapPositions and point.mapPositions[viewMapID] then
		local mp = point.mapPositions[viewMapID]
		return mp[1], mp[2]
	end
	return nil
end
RoutePlanner.ProjectToMap = P.ProjectToMap

-- Drills down from World/Continent coordinates into the underlying child zone map.
function P.ResolveMapClick(mapID, nx, ny)
	if not (mapID and nx and ny) then
		return nil
	end
	for _ = 1, 3 do
		local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
		local mtype = info and info.mapType
		if not (mtype == Enum.UIMapType.World or mtype == Enum.UIMapType.Continent) then
			break
		end
		local child = C_Map.GetMapInfoAtPosition and C_Map.GetMapInfoAtPosition(mapID, nx, ny)
		local childID = type(child) == "table" and not ns.Secret(child) and ns.Number(child.mapID)
		if not childID or childID == mapID then
			break
		end
		local rect = MapRect(childID, mapID)
		if not rect then
			break
		end
		local cx = (nx - rect[1]) / (rect[2] - rect[1])
		local cy = (ny - rect[3]) / (rect[4] - rect[3])
		if cx < 0 or cx > 1 or cy < 0 or cy > 1 then
			break
		end
		mapID, nx, ny = childID, cx, cy
	end
	return mapID, nx, ny
end
RoutePlanner.ResolveMapClick = P.ResolveMapClick

---------------------------------------------------------------------------
-- Ground speed & player start position
---------------------------------------------------------------------------
function P.GroundSpeed()
	local speed = WALK_SPEED
	local cdb = RoutePlanner.cdb
	if cdb and type(cdb.mountedSpeed) == "number" and cdb.mountedSpeed > speed then
		speed = cdb.mountedSpeed
	end
	if GetUnitSpeed and not (UnitOnTaxi and UnitOnTaxi("player")) then
		local _, runSpeed = GetUnitSpeed("player")
		runSpeed = ns.Number(runSpeed)
		if runSpeed and runSpeed > WALK_SPEED and runSpeed <= MAX_SPEED_RECORD then
			if IsMounted and IsMounted() and runSpeed >= MIN_SPEED_RECORD and cdb then
				cdb.mountedSpeed = math.max(cdb.mountedSpeed or 0, runSpeed)
			end
			if runSpeed > speed then
				speed = runSpeed
			end
		end
	end
	return speed
end
RoutePlanner.GroundSpeed = P.GroundSpeed

function P.PlayerPoint()
	if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then
		return nil
	end
	local mapID = ns.Number(C_Map.GetBestMapForUnit("player"))
	if not mapID or mapID <= 0 then
		return nil
	end
	local walkID = mapID
	while walkID and walkID > 0 do
		local pos = C_Map.GetPlayerMapPosition(walkID, "player")
		if pos and not ns.Secret(pos) then
			local px, py = pos:GetXY()
			px, py = ns.Number(px), ns.Number(py)
			if px and py and (px ~= 0 or py ~= 0) then
				local continent, wx, wy = WorldPos(walkID, px, py)
				if continent or walkID == mapID then
					return MakePoint(walkID, px, py, MapName(walkID), continent, wx, wy)
				end
			end
		end
		local info = C_Map.GetMapInfo and C_Map.GetMapInfo(walkID)
		if not info or info.mapType == Enum.UIMapType.Continent or info.mapType == Enum.UIMapType.World then
			break
		end
		walkID = ns.Number(info.parentMapID)
	end
	-- Inside a dungeon or raid: fall back to the bundled outdoor entrance coordinates.
	if IsInInstance and ns.MapSymbols and ns.MapSymbols.GetEntrance then
		local inInst, instType = IsInInstance()
		if not ns.Secret(inInst) and inInst and (instType == "party" or instType == "raid") and GetInstanceInfo then
			local _, _, _, _, _, _, _, instID = GetInstanceInfo()
			instID = ns.Number(instID)
			if instID then
				local emap, ex, ey = ns.MapSymbols.GetEntrance(instID)
				if emap and ex and ey then
					return MakePoint(emap, ex, ey, MapName(emap))
				end
			end
		end
	end
	return nil
end
RoutePlanner.PlayerPoint = P.PlayerPoint

---------------------------------------------------------------------------
-- Bind location & teleport collection
---------------------------------------------------------------------------
local function MatchBindPoint(bindName)
	local norm = NormalizeName(bindName)
	if not norm then
		return nil
	end
	local cdb = RoutePlanner.cdb
	if cdb and type(cdb.bindLocation) == "table" and NormalizeName(cdb.bindLocation.name) == norm then
		local b = cdb.bindLocation
		return MakePoint(b.mapID, b.x, b.y, bindName)
	end
	local db = RoutePlanner.db
	local learned = db and db.bindLocations and db.bindLocations[norm]
	if type(learned) == "table" and learned.mapID and learned.x and learned.y then
		return MakePoint(learned.mapID, learned.x, learned.y, bindName)
	end
	for _, place in ipairs(ns.Places or {}) do
		local localized = AreaName(place[4])
		if NormalizeName(localized) == norm or NormalizeName(place[5]) == norm then
			local targetMap = place[7] ~= 0 and place[7] or CONTINENT_UIMAP[place[1]] or 0
			if CreateVector2D and C_Map and C_Map.GetMapPosFromWorldPos then
				local umap, vec = C_Map.GetMapPosFromWorldPos(place[1], CreateVector2D(place[2], place[3]), targetMap ~= 0 and targetMap or nil)
				umap = ns.Number(umap)
				if umap and vec and not ns.Secret(vec) then
					local px, py = vec:GetXY()
					px, py = ns.Number(px), ns.Number(py)
					if px and py then
						return MakePoint(umap, px, py, bindName, place[1], place[2], place[3])
					end
				end
			end
			if targetMap > 0 then
				return MakePoint(targetMap, 0.5, 0.5, bindName, place[1], place[2], place[3])
			end
		end
	end
	for nodeID, flight in pairs(ns.Points and ns.Points.flights or {}) do
		local area = AreaName(flight[9]) or (L.WORLDMAP_FLIGHT_PLACES and L.WORLDMAP_FLIGHT_PLACES[nodeID])
		local enPrefix = type(flight[1]) == "string" and flight[1]:match("^([^,]+)")
		if NormalizeName(area) == norm or NormalizeName(enPrefix) == norm or NormalizeName(flight[1]) == norm then
			return MakePoint(flight[2], flight[3] / 100, flight[4] / 100, bindName)
		end
	end
	for _, path in ipairs(ns.TransportPaths or {}) do
		for _, stop in ipairs(path[2] or {}) do
			if NormalizeName(AreaName(stop[1])) == norm and stop[2] then
				return MakePoint(stop[2][1], stop[2][2], stop[2][3], bindName)
			end
		end
	end
	for _, cityMapID in ipairs(CITY_MAPS) do
		if NormalizeName(MapName(cityMapID)) == norm then
			return MakePoint(cityMapID, 0.5, 0.5, bindName)
		end
	end
	return nil
end

function P.ResolveBindLocation()
	local bindName = GetBindLocation and PlainText(GetBindLocation())
	return bindName and MatchBindPoint(bindName) or nil
end
RoutePlanner.ResolveBindLocation = P.ResolveBindLocation

function P.RecordBindIfMatching(force)
	local bindName = GetBindLocation and PlainText(GetBindLocation())
	local norm = NormalizeName(bindName)
	if not norm then
		return false
	end
	if not force then
		if UnitOnTaxi and UnitOnTaxi("player") then
			return false
		end
		local sub = GetSubZoneText and NormalizeName(GetSubZoneText())
		local mini = GetMinimapZoneText and NormalizeName(GetMinimapZoneText())
		local zone = GetZoneText and NormalizeName(GetZoneText())
		if norm ~= sub and norm ~= mini and norm ~= zone then
			return false
		end
	end
	local pt = P.PlayerPoint()
	if not pt then
		return false
	end
	if RoutePlanner.cdb then
		RoutePlanner.cdb.bindLocation = { name = bindName, mapID = pt.mapID, x = pt.x, y = pt.y }
	end
	if RoutePlanner.db then
		RoutePlanner.db.bindLocations = RoutePlanner.db.bindLocations or {}
		RoutePlanner.db.bindLocations[norm] = { mapID = pt.mapID, x = pt.x, y = pt.y }
	end
	return true
end

local function CollectTeleports(startPoint)
	local teleports = ns:GetModule("Teleports")
	if not (teleports and teleports.Collect) then
		return {}
	end
	local out, bindPoint = {}, nil
	local bindResolved = false
	for _, entry in ipairs(teleports:Collect()) do
		local remaining = ns.Number(entry.remaining, 999999)
		if not entry.portal and remaining <= TELEPORT_READY_TOLERANCE then
			local key = entry.kind .. ":" .. tostring(entry.id)
			local isHearth = entry.hearth or key == "spell:556"
			local point
			if isHearth then
				if not bindResolved then
					bindResolved = true
					bindPoint = P.ResolveBindLocation()
				end
				point = bindPoint
			else
				local fixed = TELEPORT_DESTINATIONS[key]
				if fixed then
					point = MakePoint(fixed.mapID, fixed.x, fixed.y, entry.name)
				end
			end
			local nearStart = point and startPoint and WorldDistance(startPoint, point)
			if point and not (nearStart and nearStart <= MIN_TELEPORT_DISTANCE_YARDS) then
				local seconds = TELEPORT_CAST_SECONDS + math.max(0, remaining)
				local penalty = isHearth and HEARTH_PREFERENCE_PENALTY or TELEPORT_PREFERENCE_PENALTY
				out[#out + 1] = {
					key = key,
					kind = isHearth and "hearth" or "teleport",
					spellOrItem = { kind = entry.kind, id = entry.id, name = entry.name, icon = entry.icon },
					point = point,
					seconds = seconds,
					cost = seconds + penalty,
				}
			end
		end
	end
	return out
end

local function TeleportReadySignature()
	local teleports = ns:GetModule("Teleports")
	if not (teleports and teleports.Collect) then
		return ""
	end
	local parts = {}
	for _, entry in ipairs(teleports:Collect()) do
		local remaining = ns.Number(entry.remaining, 999999)
		if not entry.portal then
			parts[#parts + 1] = ("%s:%s:%d"):format(tostring(entry.kind), tostring(entry.id), remaining <= TELEPORT_READY_TOLERANCE and 1 or 0)
		end
	end
	return table.concat(parts, ",")
end
P.TeleportReadySignature = TeleportReadySignature

---------------------------------------------------------------------------
-- Flight network & measured times
---------------------------------------------------------------------------
local function LocalFlightName(flight, nodeID)
	local area = AreaName(flight[9]) or (L.WORLDMAP_FLIGHT_PLACES and L.WORLDMAP_FLIGHT_PLACES[nodeID])
	local zone = MapName(flight[2])
	if area and zone and area ~= zone then
		return L.WORLDMAP_FLIGHT_LOCATION:format(area, zone)
	end
	return area or zone or flight[1]
end

local function FlightDisplayName(flight, nodeID)
	local learned = RoutePlanner.db and RoutePlanner.db.flightNames and RoutePlanner.db.flightNames[nodeID]
	if PlainText(learned) then
		return learned
	end
	if GetLocale() == "deDE" then
		return LocalFlightName(flight, nodeID)
	end
	return flight[1]
end

local function CandidateFlightNames(flight, nodeID)
	local names = {}
	local learned = RoutePlanner.db and RoutePlanner.db.flightNames and RoutePlanner.db.flightNames[nodeID]
	if PlainText(learned) then
		names[#names + 1] = learned
	end
	local localized = LocalFlightName(flight, nodeID)
	if localized and localized ~= learned then
		names[#names + 1] = localized
	end
	if type(flight[1]) == "string" and flight[1] ~= learned and flight[1] ~= localized then
		names[#names + 1] = flight[1]
	end
	return names
end

function P.MigrateFlightDiscovery()
	local cdb = RoutePlanner.cdb
	if not cdb or (cdb.flightDiscoveryVersion or 0) >= FLIGHT_DISCOVERY_VERSION then
		return
	end
	-- Pre-v2 saved DISTANT (undiscovered) nodes as discovered; reset once to rebuild cleanly.
	cdb.discoveredFlights = {}
	cdb.unreachableFlights = {}
	cdb.flightDiscoveryVersion = FLIGHT_DISCOVERY_VERSION
	wipe(P.taxiMapStatus)
	P.taxiMapScanned = false
	P.taxiMapHasData = false
end

local function ScanTaxiNodesOnMap(mapID, visited)
	if not (mapID and mapID > 0) or visited[mapID] then
		return
	end
	visited[mapID] = true
	local list = C_TaxiMap.GetTaxiNodesForMap(mapID)
	if type(list) ~= "table" or ns.Secret(list) then
		return
	end
	local db, cdb = RoutePlanner.db, RoutePlanner.cdb
	local flights = ns.Points and ns.Points.flights
	for _, node in ipairs(list) do
		if type(node) == "table" and not ns.Secret(node) then
			local id = ns.Number(node.nodeID)
			if id and flights and flights[id] then
				local name = PlainText(node.name)
				if name and db and db.flightNames then
					db.flightNames[id] = name
				end
				local undiscovered = node.isUndiscovered
				if type(undiscovered) == "boolean" and not ns.Secret(undiscovered) then
					P.taxiMapHasData = true
					P.taxiMapStatus[id] = undiscovered and "undiscovered" or "discovered"
					if undiscovered and cdb and cdb.discoveredFlights then
						cdb.discoveredFlights[id] = nil
					end
				end
			end
		end
	end
end

local function RefreshTaxiDiscoveryFromMap()
	if P.taxiMapScanned or not (C_TaxiMap and type(C_TaxiMap.GetTaxiNodesForMap) == "function") then
		return
	end
	P.taxiMapScanned = true
	local visited = {}
	for _, mapID in ipairs(OVERVIEW_MAPS) do
		ScanTaxiNodesOnMap(mapID, visited)
	end
	for _, flight in pairs(ns.Points and ns.Points.flights or {}) do
		local mapID = flight[2]
		while mapID and mapID > 0 and mapID ~= 947 and not visited[mapID] do
			ScanTaxiNodesOnMap(mapID, visited)
			local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
			mapID = type(info) == "table" and not ns.Secret(info) and ns.Number(info.parentMapID) or 0
		end
	end
end

local function IsFlightAllowed(nodeID, onlyKnown)
	if not onlyKnown then
		return true
	end
	P.MigrateFlightDiscovery()
	RefreshTaxiDiscoveryFromMap()
	local status = P.taxiMapStatus[nodeID]
	if status == "undiscovered" then
		return false
	end
	if status == "discovered" then
		return true
	end
	local cdb = RoutePlanner.cdb
	if cdb and cdb.discoveredFlights and cdb.discoveredFlights[nodeID] then
		return true
	end
	if cdb and cdb.unreachableFlights and cdb.unreachableFlights[nodeID] then
		return false
	end
	local hasSaved = cdb and (
		(cdb.discoveredFlights and next(cdb.discoveredFlights) ~= nil)
		or (cdb.unreachableFlights and next(cdb.unreachableFlights) ~= nil)
	)
	if P.taxiMapHasData or hasSaved then
		return false
	end
	return true
end

local function MatchTaxiSlotToNodeID(slotName)
	local norm = NormalizeName(slotName)
	if not norm then
		return nil
	end
	local slotPrefix = NormalizeName(slotName:match("^([^,]+)"))
	local faction = PlayerFactionLetter()
	local flights = ns.Points and ns.Points.flights or {}
	local partial
	for nodeID, flight in pairs(flights) do
		local team = flight[5]
		if team == "N" or team == faction or faction == "N" then
			for _, candidate in ipairs(CandidateFlightNames(flight, nodeID)) do
				if NormalizeName(candidate) == norm then
					return nodeID
				end
			end
			if not partial and slotPrefix then
				local area = AreaName(flight[9]) or (L.WORLDMAP_FLIGHT_PLACES and L.WORLDMAP_FLIGHT_PLACES[nodeID])
				local enPrefix = type(flight[1]) == "string" and flight[1]:match("^([^,]+)")
				if (area and NormalizeName(area) == slotPrefix) or (enPrefix and NormalizeName(enPrefix) == slotPrefix) then
					partial = nodeID
				end
			end
		end
	end
	return partial
end

function P.RecordTaxiMap()
	if not (NumTaxiNodes and TaxiNodeName and TaxiNodeGetType) then
		return
	end
	local cdb = RoutePlanner.cdb
	local db = RoutePlanner.db
	if not cdb then
		return
	end
	P.MigrateFlightDiscovery()
	cdb.discoveredFlights = cdb.discoveredFlights or {}
	cdb.unreachableFlights = cdb.unreachableFlights or {}
	if db then
		db.flightNames = db.flightNames or {}
	end
	P.taxiMapScanned = false
	RefreshTaxiDiscoveryFromMap()
	local byName = {}
	local taxiMapID = GetTaxiMapID and ns.Number(GetTaxiMapID())
	if taxiMapID and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes then
		local allNodes = C_TaxiMap.GetAllTaxiNodes(taxiMapID)
		if type(allNodes) == "table" and not ns.Secret(allNodes) then
			for _, node in ipairs(allNodes) do
				local nid = type(node) == "table" and not ns.Secret(node) and ns.Number(node.nodeID)
				local nname = type(node) == "table" and not ns.Secret(node) and PlainText(node.name)
				if nid and nname then
					byName[NormalizeName(nname)] = nid
				end
			end
		end
	end
	local count = ns.Number(NumTaxiNodes(), 0)
	for i = 1, count do
		local t = PlainText(TaxiNodeGetType(i))
		local name = PlainText(TaxiNodeName(i))
		if name and t and t ~= "NONE" then
			local nodeID = byName[NormalizeName(name)] or MatchTaxiSlotToNodeID(name)
			if nodeID then
				if db then
					db.flightNames[nodeID] = name
				end
				if t == "CURRENT" or t == "REACHABLE" then
					cdb.discoveredFlights[nodeID] = true
					cdb.unreachableFlights[nodeID] = nil
					P.taxiMapStatus[nodeID] = "discovered"
				elseif t == "DISTANT" or t == "UNREACHABLE" then
					if P.taxiMapStatus[nodeID] ~= "discovered" then
						cdb.unreachableFlights[nodeID] = true
						cdb.discoveredFlights[nodeID] = nil
					end
				end
			end
		end
	end
	P.Invalidate()
end

local function IsPlausibleFlightTime(sec, dist)
	if not (sec and sec > 0) then
		return false
	end
	if dist and dist > 200 then
		local speed = dist / sec
		if speed < FLIGHT_MIN_PLAUSIBLE_SPEED or speed > FLIGHT_MAX_PLAUSIBLE_SPEED then
			return false
		end
	end
	return true
end

local function LookupFlightTime(a, b)
	local dist
	if a.point.wx and b.point.wx and a.point.continent == b.point.continent then
		local dx, dy = a.point.wx - b.point.wx, a.point.wy - b.point.wy
		dist = math.sqrt(dx * dx + dy * dy)
	end
	local flight = ns:GetModule("Flight")
	local times = flight and flight.db and flight.db.times
	if type(times) == "table" then
		for _, na in ipairs(a.names) do
			for _, nb in ipairs(b.names) do
				local direct = ns.Number(times[na .. " -> " .. nb])
				if IsPlausibleFlightTime(direct, dist) then
					return direct, true
				end
			end
		end
		for _, na in ipairs(a.names) do
			for _, nb in ipairs(b.names) do
				local reverse = ns.Number(times[nb .. " -> " .. na])
				if IsPlausibleFlightTime(reverse, dist) then
					return reverse, false
				end
			end
		end
	end
	local est = math.max(10, math.floor(FLIGHT_BASE_SECONDS + (dist or 1500) * FLIGHT_DETOUR / FLIGHT_SPEED + 0.5))
	return est, false
end

local function CollectFlights(onlyKnown)
	local faction = PlayerFactionLetter()
	local nodes = {}
	for nodeID, flight in pairs(ns.Points and ns.Points.flights or {}) do
		local team = flight[5]
		if (team == "N" or team == faction or faction == "N") and IsFlightAllowed(nodeID, onlyKnown) then
			local displayName = FlightDisplayName(flight, nodeID)
			local pt = MakePoint(flight[2], flight[3] / 100, flight[4] / 100, displayName)
			if pt then
				nodes[#nodes + 1] = {
					nodeID = nodeID,
					point = pt,
					names = CandidateFlightNames(flight, nodeID),
				}
			end
		end
	end
	table.sort(nodes, function(a, b) return a.nodeID < b.nodeID end)
	return nodes
end

-- Shared across RoutePlannerGraph.lua and RoutePlannerUI.lua
P.WALK_DETOUR_LONG = WALK_DETOUR_LONG
P.WALK_DETOUR_SHORT = WALK_DETOUR_SHORT
P.SHORT_WALK_YARDS = SHORT_WALK_YARDS
P.FLIGHT_BOARDING_OVERHEAD = FLIGHT_BOARDING_OVERHEAD
P.TRANSPORT_DWELL_SECONDS = TRANSPORT_DWELL_SECONDS
P.SKIP_TRIVIAL_WALK_YARDS = SKIP_TRIVIAL_WALK_YARDS
P.RECALC_DISTANCE_YARDS = RECALC_DISTANCE_YARDS
P.RECALC_INTERVAL = RECALC_INTERVAL
P.PORT_FACTIONS = PORT_FACTIONS
P.TELEPORT_DESTINATIONS = TELEPORT_DESTINATIONS
P.PlainText = PlainText
P.PlayerFactionLetter = PlayerFactionLetter
P.MapName = MapName
P.AreaName = AreaName
P.MakePoint = MakePoint
P.WorldDistance = WorldDistance
P.CollectTeleports = CollectTeleports
P.CollectFlights = CollectFlights
P.LookupFlightTime = LookupFlightTime
P.RoutePlanner = RoutePlanner
