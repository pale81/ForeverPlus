-- RoutePlanner & RoutePlannerUI: multi-modal Dijkstra routing, landmass isolation,
-- bind learning, known-flight discovery, TransportPaths loops, step-by-step guidance,
-- map overlay, docked panel, HUD, secret-value guards, and combat-safe secure buttons.
(function()
	local rp = ns:GetModule("RoutePlanner")
	local P = ns.RoutePlannerPrivate
	local waypoint = ns:GetModule("Waypoint")
	local flightMod = ns:GetModule("Flight")
	local teleportsMod = ns:GetModule("Teleports")
	local transportsMod = ns:GetModule("Transports")
	local windMod = ns:GetModule("GuidingWind")
	local wm = ns:GetModule("WorldMap")

	assert(rp and P and P.RoutePlanner == rp, "RoutePlanner module and private namespace loaded")
	for _, key in ipairs({
		"enabled", "mapPanel", "mapOverlay", "hud", "guideSteps",
		"onlyKnownFlights", "useTeleports", "useTransports",
	}) do
		assert(rp.db[key] == true, key .. " defaults to true")
		local opt
		for _, entry in ipairs(rp.options or {}) do
			if entry.key == key then
				opt = entry
				break
			end
		end
		assert(opt and opt.new == true, key .. " marked as new = true")
	end

	-- Verify Settings registration under PAGE_INFO right after Waypoint.
	local foundSettings = false
	for _, page in ipairs(ns.SettingsPages or {}) do
		if page.title == ns.L.PAGE_INFO then
			local wpIdx, rpIdx
			for i, item in ipairs(page) do
				if type(item) == "table" then
					if item[1] == "Waypoint" then wpIdx = i end
					if item[1] == "RoutePlanner" then rpIdx = i end
				end
			end
			assert(wpIdx and rpIdx and rpIdx > wpIdx, "RoutePlanner registered in PAGE_INFO after Waypoint")
			foundSettings = true
			break
		end
	end
	assert(foundSettings, "Settings PAGE_INFO contains RoutePlanner")

	-- Save globals & DB state before mocking.
	local saved = {
		C_Map = C_Map,
		C_TaxiMap = rawget(_G, "C_TaxiMap"),
		CreateVector2D = rawget(_G, "CreateVector2D"),
		UiMapPoint = rawget(_G, "UiMapPoint"),
		NumTaxiNodes = rawget(_G, "NumTaxiNodes"),
		TaxiNodeGetType = rawget(_G, "TaxiNodeGetType"),
		TaxiNodeName = rawget(_G, "TaxiNodeName"),
		GetTaxiMapID = rawget(_G, "GetTaxiMapID"),
		GetBindLocation = rawget(_G, "GetBindLocation"),
		GetSubZoneText = rawget(_G, "GetSubZoneText"),
		GetMinimapZoneText = rawget(_G, "GetMinimapZoneText"),
		GetZoneText = rawget(_G, "GetZoneText"),
		GetUnitSpeed = rawget(_G, "GetUnitSpeed"),
		IsMounted = rawget(_G, "IsMounted"),
		UnitOnTaxi = rawget(_G, "UnitOnTaxi"),
		UnitFactionGroup = rawget(_G, "UnitFactionGroup"),
		GetPlayerFacing = rawget(_G, "GetPlayerFacing"),
		GetTime = rawget(_G, "GetTime"),
		InCombatLockdown = rawget(_G, "InCombatLockdown"),
		RegisterStateDriver = rawget(_G, "RegisterStateDriver"),
		CreateFrame = CreateFrame,
		issecretvalue = rawget(_G, "issecretvalue"),
		printAlways = ns.PrintAlways,
		collectTeleports = teleportsMod.Collect,
		windHidesArrow = windMod and windMod.HidesWaypointArrow,
		docksFn = transportsMod and transportsMod.Docks,
		docksByMap = transportsMod and transportsMod.docksByMap,
		flightTimes = flightMod and flightMod.db and flightMod.db.times,
		wpShown = WorldMapFrame:IsShown(),
		wpMapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID(),
		wpGetMapID = rawget(WorldMapFrame, "GetMapID"),
		wpSetMapID = rawget(WorldMapFrame, "SetMapID"),
		wpGetCanvas = rawget(WorldMapFrame, "GetCanvas"),
		wpGetCanvasContainer = rawget(WorldMapFrame, "GetCanvasContainer"),
		wpGetCanvasScale = rawget(WorldMapFrame, "GetCanvasScale"),
		wpIsMaximized = rawget(WorldMapFrame, "IsMaximized"),
		wpGetRight = rawget(WorldMapFrame, "GetRight"),
		wpGetTop = rawget(WorldMapFrame, "GetTop"),
		wpGetCursor = rawget(WorldMapFrame, "GetNormalizedCursorPosition"),
		wpMap = waypoint.db.map,
		wpArrow = waypoint.db.arrow,
		wpClear = waypoint.db.clearOnArrival,
		wpMsg = waypoint.db.message,
	}

	local savedDb = {
		enabled = rp.db.enabled,
		mapPanel = rp.db.mapPanel,
		mapOverlay = rp.db.mapOverlay,
		hud = rp.db.hud,
		guideSteps = rp.db.guideSteps,
		onlyKnownFlights = rp.db.onlyKnownFlights,
		useTeleports = rp.db.useTeleports,
		useTransports = rp.db.useTransports,
		flightNames = rp.db.flightNames,
		bindLocations = rp.db.bindLocations,
	}
	local savedCdb = {
		mountedSpeed = rp.cdb.mountedSpeed,
		discoveredFlights = rp.cdb.discoveredFlights,
		unreachableFlights = rp.cdb.unreachableFlights,
		bindLocation = rp.cdb.bindLocation,
		flightDiscoveryVersion = rp.cdb.flightDiscoveryVersion,
	}

	rp.db.flightNames = {}
	rp.db.bindLocations = {}
	rp.cdb.mountedSpeed = nil
	rp.cdb.discoveredFlights = {}
	rp.cdb.unreachableFlights = {}
	rp.cdb.bindLocation = nil
	rp.cdb.flightDiscoveryVersion = 2
	P.taxiMapStatus = {}
	P.taxiMapScanned = false
	P.taxiMapHasData = false
	P.Invalidate()

	local function RestoreTable(dst, src)
		for k, v in pairs(src) do
			dst[k] = v
		end
	end

	local function Cleanup()
		waypoint.Clear()
		WorldMapFrame:Hide()
		C_Map = saved.C_Map
		C_TaxiMap = saved.C_TaxiMap
		_G.CreateVector2D = saved.CreateVector2D
		_G.UiMapPoint = saved.UiMapPoint
		_G.NumTaxiNodes = saved.NumTaxiNodes
		_G.TaxiNodeGetType = saved.TaxiNodeGetType
		_G.TaxiNodeName = saved.TaxiNodeName
		_G.GetTaxiMapID = saved.GetTaxiMapID
		_G.GetBindLocation = saved.GetBindLocation
		_G.GetSubZoneText = saved.GetSubZoneText
		_G.GetMinimapZoneText = saved.GetMinimapZoneText
		_G.GetZoneText = saved.GetZoneText
		_G.GetUnitSpeed = saved.GetUnitSpeed
		_G.IsMounted = saved.IsMounted
		_G.UnitOnTaxi = saved.UnitOnTaxi
		_G.UnitFactionGroup = saved.UnitFactionGroup
		_G.GetPlayerFacing = saved.GetPlayerFacing
		_G.GetTime = saved.GetTime
		_G.InCombatLockdown = saved.InCombatLockdown
		_G.RegisterStateDriver = saved.RegisterStateDriver
		CreateFrame = saved.CreateFrame
		_G.issecretvalue = saved.issecretvalue
		ns.PrintAlways = saved.printAlways
		teleportsMod.Collect = saved.collectTeleports
		if windMod then windMod.HidesWaypointArrow = saved.windHidesArrow end
		if transportsMod then
			transportsMod.Docks = saved.docksFn
			transportsMod.docksByMap = saved.docksByMap
		end
		if flightMod and flightMod.db then
			flightMod.db.times = saved.flightTimes
		end
		rawset(WorldMapFrame, "GetMapID", saved.wpGetMapID)
		rawset(WorldMapFrame, "SetMapID", saved.wpSetMapID)
		rawset(WorldMapFrame, "GetCanvas", saved.wpGetCanvas)
		rawset(WorldMapFrame, "GetCanvasContainer", saved.wpGetCanvasContainer)
		rawset(WorldMapFrame, "GetCanvasScale", saved.wpGetCanvasScale)
		rawset(WorldMapFrame, "IsMaximized", saved.wpIsMaximized)
		rawset(WorldMapFrame, "GetRight", saved.wpGetRight)
		rawset(WorldMapFrame, "GetTop", saved.wpGetTop)
		rawset(WorldMapFrame, "GetNormalizedCursorPosition", saved.wpGetCursor)
		waypoint.db.map = saved.wpMap
		waypoint.db.arrow = saved.wpArrow
		waypoint.db.clearOnArrival = saved.wpClear
		waypoint.db.message = saved.wpMsg
		RestoreTable(rp.db, savedDb)
		RestoreTable(rp.cdb, savedCdb)
		P.taxiMapStatus = {}
		P.taxiMapScanned = false
		P.taxiMapHasData = false
		P.panelClosedForTarget = false
		P.Invalidate()
	end

	-- Map geometry table (world coords in yards matching continent 0 = EK, 1 = Kalimdor).
	local MAPS = {
		[947]  = { name = "Azeroth",          mapType = Enum.UIMapType.World,     parent = 0,    continent = nil },
		[1414] = { name = "Kalimdor",         mapType = Enum.UIMapType.Continent, parent = 947,  continent = 1, w = 24000, h = 16000, rectOnParent = { 0.05, 0.45, 0.10, 0.90 } },
		[1415] = { name = "Eastern Kingdoms", mapType = Enum.UIMapType.Continent, parent = 947,  continent = 0, w = 24000, h = 16000, rectOnParent = { 0.55, 0.95, 0.10, 0.90 } },
		[1429] = { name = "Elwynn Forest",    mapType = Enum.UIMapType.Zone,      parent = 1415, continent = 0, w = 3000,  h = 2000,  wx0 = -8000,  wy0 = 1500,  rectOnCont = { 0.30, 0.45, 0.65, 0.80 } },
		[1453] = { name = "Stormwind City",   mapType = Enum.UIMapType.City,      parent = 1429, continent = 0, w = 1500,  h = 1000,  wx0 = -8200,  wy0 = 1200,  rectOnCont = { 0.25, 0.32, 0.68, 0.74 } },
		[1436] = { name = "Westfall",         mapType = Enum.UIMapType.Zone,      parent = 1415, continent = 0, w = 3000,  h = 2000,  wx0 = -10000, wy0 = 2000,  rectOnCont = { 0.20, 0.32, 0.72, 0.86 } },
		[1437] = { name = "Wetlands",         mapType = Enum.UIMapType.Zone,      parent = 1415, continent = 0, w = 3000,  h = 2000,  wx0 = -2000,  wy0 = -1500, rectOnCont = { 0.45, 0.60, 0.45, 0.58 } },
		[1424] = { name = "Hillsbrad",        mapType = Enum.UIMapType.Zone,      parent = 1415, continent = 0, w = 3000,  h = 2000,  wx0 = 0,      wy0 = -500,  rectOnCont = { 0.40, 0.54, 0.30, 0.42 } },
		[1439] = { name = "Darkshore",        mapType = Enum.UIMapType.Zone,      parent = 1414, continent = 1, w = 3000,  h = 2000,  wx0 = 5000,   wy0 = 1000,  rectOnCont = { 0.35, 0.48, 0.22, 0.38 } },
		[1438] = { name = "Teldrassil",       mapType = Enum.UIMapType.Zone,      parent = 1414, continent = 1, w = 3000,  h = 2000,  wx0 = 9000,   wy0 = 1200,  rectOnCont = { 0.30, 0.44, 0.05, 0.20 } },
		[1457] = { name = "Darnassus",        mapType = Enum.UIMapType.City,      parent = 1438, continent = 1, w = 1500,  h = 1000,  wx0 = 9800,   wy0 = 2000,  rectOnCont = { 0.32, 0.38, 0.08, 0.14 } },
		[1434] = { name = "Stranglethorn",    mapType = Enum.UIMapType.Zone,      parent = 1415, continent = 0, w = 3000,  h = 2000,  wx0 = -14000, wy0 = 1000,  rectOnCont = { 0.28, 0.42, 0.80, 0.96 } },
		[2548] = { name = "Riverglades",      mapType = Enum.UIMapType.Zone,      parent = 1415, continent = 0, w = 2500,  h = 1800,  wx0 = -5000,  wy0 = 3500 },
		[2521] = { name = "Zephras Isle",     mapType = Enum.UIMapType.Zone,      parent = 1414, continent = 1, w = 2500,  h = 1800,  wx0 = 2000,   wy0 = -3000 },
	}
	local AREAS = {
		[87]   = "Goldshire",
		[150]  = "Menethil Harbor",
		[271]  = "Southshore",
		[442]  = "Auberdine",
		[1637] = "Orgrimmar",
		[117]  = "Grom'gol Base Camp",
		[17203] = "Stormwind Harbor",
	}

	local playerState = {
		mapID = 1429,
		x = 0.42,
		y = 0.66,
		facing = 0,
		faction = "Alliance",
		speed = 7,
		mounted = false,
		onTaxi = false,
		bind = "Goldshire",
		subzone = "Goldshire",
		zone = "Elwynn Forest",
		combat = false,
		now = 100,
	}
	local secretSet = {}
	local activeWorldMapID = 947
	local mockCursorX, mockCursorY = 0.65, 0.50
	local fakeUserWaypoint = nil
	local mockTeleports = {}
	local mockFlightTimes = {}
	local mockTaxiNodes = {}
	local mockTaxiNodesForMap = {}
	local stateDrivers = {}
	local chatMessages = {}

	local function Vec(x, y)
		return { GetXY = function() return x, y end }
	end

	C_Map = {
		GetMapInfo = function(id)
			local m = MAPS[id]
			return m and { mapID = id, name = m.name, mapType = m.mapType, parentMapID = m.parent } or nil
		end,
		GetAreaInfo = function(id)
			return AREAS[id]
		end,
		GetBestMapForUnit = function()
			return playerState.mapID
		end,
		GetPlayerMapPosition = function(mapID)
			if mapID == playerState.mapID then
				return Vec(playerState.x, playerState.y)
			end
			return nil
		end,
		GetWorldPosFromMapPos = function(mapID, vec)
			local m = MAPS[mapID]
			if not (m and vec and m.continent ~= nil) then
				return nil
			end
			local x, y = vec:GetXY()
			if m.wx0 then
				return m.continent, Vec(m.wx0 - y * m.h, m.wy0 - x * m.w)
			end
			-- Continent map: synthetic linear projection.
			return m.continent, Vec(-y * m.h, -x * m.w)
		end,
		GetMapPosFromWorldPos = function(continent, vec, targetMapID)
			local m = targetMapID and MAPS[targetMapID]
			if m and m.wx0 and m.continent == continent then
				local wx, wy = vec:GetXY()
				return targetMapID, Vec((m.wy0 - wy) / m.w, (m.wx0 - wx) / m.h)
			end
			return targetMapID, Vec(0.5, 0.5)
		end,
		GetMapRectOnMap = function(childID, parentID)
			local c = MAPS[childID]
			if not c then return nil end
			if parentID == c.parent and c.rectOnParent then
				return c.rectOnParent[1], c.rectOnParent[2], c.rectOnParent[3], c.rectOnParent[4]
			end
			if c.continent == 0 and parentID == 1415 and c.rectOnCont then
				return c.rectOnCont[1], c.rectOnCont[2], c.rectOnCont[3], c.rectOnCont[4]
			end
			if c.continent == 1 and parentID == 1414 and c.rectOnCont then
				return c.rectOnCont[1], c.rectOnCont[2], c.rectOnCont[3], c.rectOnCont[4]
			end
			return nil
		end,
		GetMapInfoAtPosition = function(mapID, nx, ny)
			if mapID == 947 and nx > 0.5 then
				return { mapID = 1415 }
			elseif mapID == 1415 and nx >= 0.25 and nx <= 0.32 and ny >= 0.68 and ny <= 0.74 then
				return { mapID = 1453 }
			elseif mapID == 1415 and nx >= 0.30 and nx <= 0.45 and ny >= 0.65 and ny <= 0.80 then
				return { mapID = 1429 }
			end
			return nil
		end,
		GetMapWorldSize = function(mapID)
			local m = MAPS[mapID]
			return m and m.w or 0, m and m.h or 0
		end,
		CanSetUserWaypointOnMap = function(mapID)
			return mapID ~= 2548
		end,
		SetUserWaypoint = function(point)
			fakeUserWaypoint = point
			return true
		end,
		HasUserWaypoint = function()
			return fakeUserWaypoint ~= nil
		end,
		GetUserWaypoint = function()
			return fakeUserWaypoint
		end,
		ClearUserWaypoint = function()
			fakeUserWaypoint = nil
		end,
	}

	_G.CreateVector2D = Vec
	_G.UiMapPoint = {
		CreateFromCoordinates = function(mapID, x, y)
			return { uiMapID = mapID, position = { x = x, y = y } }
		end,
	}
	C_TaxiMap = {
		GetTaxiNodesForMap = function(mapID)
			return mockTaxiNodesForMap[mapID] or {}
		end,
		GetAllTaxiNodes = function()
			return {}
		end,
	}
	_G.NumTaxiNodes = function() return #mockTaxiNodes end
	_G.TaxiNodeGetType = function(i) return mockTaxiNodes[i] and mockTaxiNodes[i].type or "NONE" end
	_G.TaxiNodeName = function(i) return mockTaxiNodes[i] and mockTaxiNodes[i].name end
	_G.GetTaxiMapID = function() return 1415 end
	_G.GetBindLocation = function() return playerState.bind end
	_G.GetSubZoneText = function() return playerState.subzone end
	_G.GetMinimapZoneText = function() return playerState.subzone end
	_G.GetZoneText = function() return playerState.zone end
	_G.GetUnitSpeed = function() return 0, playerState.speed end
	_G.IsMounted = function() return playerState.mounted end
	_G.UnitOnTaxi = function() return playerState.onTaxi end
	_G.UnitFactionGroup = function() return playerState.faction end
	_G.GetPlayerFacing = function() return playerState.facing end
	_G.GetTime = function() return playerState.now end
	_G.InCombatLockdown = function() return playerState.combat end
	_G.RegisterStateDriver = function(frame, attr, cond)
		stateDrivers[frame] = { attr = attr, cond = cond }
	end
	_G.issecretvalue = function(val)
		return secretSet[val] == true
	end
	ns.PrintAlways = function(fmt, ...)
		chatMessages[#chatMessages + 1] = select("#", ...) > 0 and string.format(fmt, ...) or tostring(fmt)
	end
	teleportsMod.Collect = function()
		return mockTeleports
	end
	if flightMod and flightMod.db then
		flightMod.db.times = mockFlightTimes
	end
	if windMod then
		windMod.HidesWaypointArrow = function() return false end
	end

	local canvasContainer = CreateFrame("Frame", nil, WorldMapFrame)
	canvasContainer:SetSize(900, 600)
	local mapCanvas = CreateFrame("Frame", nil, canvasContainer)
	mapCanvas:SetSize(900, 600)
	WorldMapFrame.GetCanvas = function() return mapCanvas end
	WorldMapFrame.GetCanvasContainer = function() return canvasContainer end
	WorldMapFrame.GetMapID = function() return activeWorldMapID end
	WorldMapFrame.SetMapID = function(_, id) activeWorldMapID = id end
	WorldMapFrame.GetCanvasScale = function() return 1 end
	WorldMapFrame.IsMaximized = function() return false end
	WorldMapFrame.GetRight = function() return 700 end
	WorldMapFrame.GetTop = function() return 700 end
	WorldMapFrame.GetNormalizedCursorPosition = function() return mockCursorX, mockCursorY end
	WorldMapFrame.GetEffectiveScale = function() return 1 end

	local ok, err = pcall(function()
		-- 1. Landmass isolation & cross-continent walk guard
		assert(rp.LandmassOf(1438, 1) == "teldrassil", "Teldrassil isolated landmass")
		assert(rp.LandmassOf(1457, 1) == "teldrassil", "Darnassus shares Teldrassil landmass")
		assert(rp.LandmassOf(2548, 0) == "riverglades", "Riverglades isolated landmass")
		assert(rp.LandmassOf(2521, 1) == "zephras", "Zephras Isle isolated landmass")
		assert(rp.LandmassOf(1429, 0) == "c:0", "Elwynn on Eastern Kingdoms landmass")

		local swPt = rp.MakePoint(1453, 0.65, 0.65, "Stormwind")
		local dornPt = rp.MakePoint(1457, 0.50, 0.50, "Darnassus")
		local noOceanWalk = rp.ComputeRoute(swPt, dornPt, { useTeleports = false, useTransports = false, flights = {} })
		assert(noOceanWalk and not noOceanWalk.reachable, "Cannot walk across ocean to isolated Teldrassil")

		local orgPt = rp.MakePoint(1414, 0.45, 0.45, "Orgrimmar")
		assert(not rp.WorldDistance(swPt, orgPt), "WorldDistance rejects cross-continent walk")

		-- 2. ResolveMapClick World -> Continent -> City drill-down & ProjectToMap
		local rMap, rX, rY = P.ResolveMapClick(947, 0.664, 0.678)
		assert(rMap == 1453 and rX and rX >= 0 and rX <= 1 and rY and rY >= 0 and rY <= 1, "ResolveMapClick drills Azeroth -> EK -> Stormwind")
		local projX, projY = P.ProjectToMap(swPt, 1415)
		assert(projX and projY and projX > 0.25 and projX < 0.32, "ProjectToMap maps Stormwind onto EK continent")

		-- 3. Mounted speed learning & Secret-Value fallback
		playerState.speed = 14
		playerState.mounted = true
		assert(P.GroundSpeed() == 14 and rp.cdb.mountedSpeed == 14, "GroundSpeed learns mounted speed")
		local secretSpeed = {}
		secretSet[secretSpeed] = true
		playerState.speed = secretSpeed
		playerState.mounted = false
		assert(P.GroundSpeed() == 14, "GroundSpeed preserves learned speed when GetUnitSpeed returns secret value")
		playerState.speed = 7
		rp.cdb.mountedSpeed = nil

		-- 4. Bind location resolution & learning
		playerState.bind = "Goldshire"
		local goldBind = rp.ResolveBindLocation()
		assert(goldBind and goldBind.mapID == 1429, "ResolveBindLocation matches Goldshire via Places/C_Map")
		local secretBind = {}
		secretSet[secretBind] = true
		playerState.bind = secretBind
		assert(rp.ResolveBindLocation() == nil, "ResolveBindLocation ignores secret bind name")

		playerState.bind = "Goldshire"
		playerState.mapID, playerState.x, playerState.y = 1429, 0.43, 0.65
		assert(P.RecordBindIfMatching(true), "RecordBindIfMatching stores exact player coords on HEARTHSTONE_BOUND")
		assert(rp.cdb.bindLocation and rp.cdb.bindLocation.x == 0.43, "Learned bind coordinates saved")
		local exactBind = rp.ResolveBindLocation()
		assert(exactBind and math.abs(exactBind.x - 0.43) < 0.001, "Learned bind coordinates preferred")

		-- 5. Shortest path: direct walk vs Flight (measured Flight.db.times preferred)
		local swFlightPt = rp.MakePoint(1453, 0.66, 0.62, "Stormwind, Elwynn")
		local wfFlightPt = rp.MakePoint(1436, 0.56, 0.53, "Sentinel Hill, Westfall")
		local wfGoal = rp.MakePoint(1436, 0.57, 0.54, "Sentinel Hill Inn")
		local elwynnEast = rp.MakePoint(1429, 0.85, 0.70, "Eastvale")
		mockFlightTimes["Stormwind, Elwynn -> Sentinel Hill, Westfall"] = 75
		local flightList = {
			{ nodeID = 2, point = swFlightPt, names = { "Stormwind, Elwynn" } },
			{ nodeID = 4, point = wfFlightPt, names = { "Sentinel Hill, Westfall" } },
		}
		local walkVsFlight = rp.ComputeRoute(swPt, wfGoal, {
			groundSpeed = 7, flights = flightList, useTeleports = false, useTransports = false,
		})
		assert(walkVsFlight.reachable and #walkVsFlight.steps >= 2, "Flight beats long walk from Stormwind to Westfall")
		local foundMeasuredFlight = false
		for _, s in ipairs(walkVsFlight.steps) do
			if s.kind == "flight" and s.seconds == 75 and s.measured == true then
				foundMeasuredFlight = true
			end
		end
		assert(foundMeasuredFlight, "Flight leg uses measured duration from Flight.db.times")

		-- Short neighbor target walks directly instead of flying.
		local shortElwynn = rp.ComputeRoute(rp.MakePoint(1429, 0.80, 0.68, "Northshire"), elwynnEast, {
			groundSpeed = 7, flights = flightList, useTeleports = false, useTransports = false,
		})
		assert(shortElwynn.reachable and #shortElwynn.steps == 1 and shortElwynn.steps[1].kind == "walk",
			"Short nearby goal chooses direct walk over flight")

		-- 6. Teleports + Cooldown skipping + Astral Recall (spell:556)
		playerState.bind = "Goldshire"
		rp.cdb.bindLocation = { name = "Goldshire", mapID = 1429, x = 0.42, y = 0.66 }
		mockTeleports = {
			{ kind = "item", id = 6948, name = "Hearthstone", hearth = true, remaining = 600, icon = 134414 }, -- on CD
			{ kind = "spell", id = 556, name = "Astral Recall", remaining = 0, icon = 136016 }, -- ready fallback
		}
		local fromStrangle = rp.MakePoint(1434, 0.30, 0.50, "Grom'gol")
		local elwynnGoal = rp.MakePoint(1429, 0.42, 0.65, "Goldshire Square")
		local astralRoute = rp.ComputeRoute(fromStrangle, elwynnGoal, {
			groundSpeed = 7, useTeleports = true, flights = flightList, useTransports = false,
		})
		assert(astralRoute.reachable and astralRoute.steps[1].kind == "hearth" and astralRoute.steps[1].spellOrItem.id == 556,
			"Uses ready Astral Recall when Hearthstone is on cooldown")

		-- 7. Known flights discovery filter + RecordTaxiMap on TAXIMAP_OPENED
		mockFlightTimes["Stormwind, Elwynn -> Sentinel Hill, Westfall"] = nil
		rp.db.onlyKnownFlights = true
		rp.cdb.discoveredFlights = { [2] = true } -- Stormwind known; Booty Bay (19) undiscovered via C_TaxiMap
		P.taxiMapStatus = {}
		P.taxiMapScanned = false
		mockTaxiNodesForMap[1415] = {
			{ nodeID = 2, name = "Stormwind, Elwynn", isUndiscovered = false },
			{ nodeID = 19, name = "Booty Bay, Stranglethorn", isUndiscovered = true },
		}
		mockTaxiNodes = {}
		local bootyBay = rp.MakePoint(1434, 0.27, 0.77, "Booty Bay Docks")
		local knownOnly = rp.ComputeRoute(swPt, bootyBay, { groundSpeed = 7, useTeleports = false, useTransports = false })
		local flightToBB = false
		for _, s in ipairs(knownOnly.steps or {}) do
			if s.kind == "flight" and s.to.mapID == 1434 then flightToBB = true end
		end
		assert(not flightToBB, "Undiscovered Booty Bay flight excluded when onlyKnownFlights = true")

		mockTaxiNodes = {
			{ type = "CURRENT", name = "Stormwind, Elwynn" },
			{ type = "REACHABLE", name = "Booty Bay, Stranglethorn" },
		}
		P.RecordTaxiMap()
		assert(rp.cdb.discoveredFlights[19] == true and not rp.cdb.discoveredFlights[18],
			"RecordTaxiMap learns Alliance Booty Bay (node 19), not Horde node 18")
		local afterDiscovery = rp.ComputeRoute(swPt, bootyBay, { groundSpeed = 7, useTeleports = false, useTransports = false })
		local learnedFlight = false
		for _, s in ipairs(afterDiscovery.steps or {}) do
			if s.kind == "flight" and s.from.mapID == 1453 and s.to.mapID == 1434 then learnedFlight = true end
		end
		assert(learnedFlight, "Booty Bay flight used once discovered via RecordTaxiMap")

		-- 7b. The flight network is built once: later routes (moving, bags, subzones) ask the map for no
		-- flight positions, keep the same result and still follow the current ground speed.
		local worldPos = C_Map.GetWorldPosFromMapPos
		local lookups = 0
		C_Map.GetWorldPosFromMapPos = function(...)
			lookups = lookups + 1
			return worldPos(...)
		end
		local function Kinds(route)
			local out = {}
			for i, s in ipairs(route.steps) do
				out[i] = s.kind .. ":" .. tostring(s.to.mapID) .. ":" .. tostring(s.seconds)
			end
			return table.concat(out, ",")
		end
		P.InvalidateRoute()
		local cachedRoute = rp.ComputeRoute(swPt, bootyBay, { groundSpeed = 7, useTeleports = false, useTransports = false })
		local fasterRoute = rp.ComputeRoute(swPt, bootyBay, { groundSpeed = 14, useTeleports = false, useTransports = false })
		local cachedLookups = lookups
		P.Invalidate()
		rp.ComputeRoute(swPt, bootyBay, { groundSpeed = 7, useTeleports = false, useTransports = false })
		C_Map.GetWorldPosFromMapPos = worldPos
		assert(cachedLookups == 0 and Kinds(cachedRoute) == Kinds(afterDiscovery)
			and cachedRoute.totalSeconds == afterDiscovery.totalSeconds, "later routes reuse the flight network")
		assert(fasterRoute.totalSeconds < cachedRoute.totalSeconds, "cached walk legs follow the current ground speed")
		assert(lookups > 0, "a full invalidation rebuilds the flight network")
		assert(cachedRoute.steps[1] ~= afterDiscovery.steps[1], "each route gets its own step tables")

		-- 7c. Flight discovery migration, DISTANT exclusion, direct single-flight routing & outlier guard
		rp.cdb.flightDiscoveryVersion = 1
		rp.cdb.discoveredFlights = { [74] = true } -- poisoned pre-v2 entry
		P.MigrateFlightDiscovery()
		assert(rp.cdb.flightDiscoveryVersion == 2 and not rp.cdb.discoveredFlights[74],
			"Pre-v2 flightDiscoveryVersion migration wipes poisoned DISTANT entries once")

		P.taxiMapStatus = {}
		P.taxiMapScanned = false
		P.taxiMapHasData = false
		mockTaxiNodesForMap[1415] = {
			{ nodeID = 2, name = "Stormwind, Elwynn", isUndiscovered = false },
			{ nodeID = 74, name = "Thorium Point, Searing Gorge", isUndiscovered = true },
			{ nodeID = 19, name = "Booty Bay, Stranglethorn" }, -- nil isUndiscovered must not mark discovered
		}
		mockTaxiNodes = {
			{ type = "CURRENT", name = "Stormwind, Elwynn" },
			{ type = "DISTANT", name = "Thorium Point, Searing Gorge" },
		}
		P.RecordTaxiMap()
		assert(rp.cdb.discoveredFlights[2] and not rp.cdb.discoveredFlights[74] and rp.cdb.unreachableFlights[74],
			"RecordTaxiMap marks DISTANT nodes unreachable, never discovered")
		assert(P.taxiMapStatus[19] == nil, "Missing boolean isUndiscovered is not treated as discovered")
		rp.cdb.discoveredFlights[74] = true -- stale SavedVars must still lose to C_TaxiMap isUndiscovered = true
		local filtered = P.CollectFlights(true)
		local has74, has19 = false, false
		for _, f in ipairs(filtered) do
			if f.nodeID == 74 then has74 = true end
			if f.nodeID == 19 then has19 = true end
		end
		assert(not has74 and not has19, "C_TaxiMap undiscovered & unknown nodes are excluded when discovery data exists")
		rp.cdb.discoveredFlights[74] = nil

		-- Direct flight Ironforge -> Lakeshire (measured 309s) must NEVER chain via unmeasured Thorium Point.
		local ifPt = rp.MakePoint(1455, 0.55, 0.48, "Ironforge, Dun Morogh", 0, -4821, -1152)
		local thPt = rp.MakePoint(1427, 0.38, 0.31, "Thorium Point, Searing Gorge", 0, -6559, -1169)
		local lkPt = rp.MakePoint(1433, 0.31, 0.59, "Lakeshire, Redridge", 0, -9435, -2234)
		local lkGoal = rp.MakePoint(1433, 0.32, 0.60, "Lakeshire Quest", 0, -9460, -2260)
		mockFlightTimes["Ironforge, Dun Morogh -> Lakeshire, Redridge"] = 309
		local directRoute = rp.ComputeRoute(ifPt, lkGoal, {
			groundSpeed = 7, useTeleports = false, useTransports = false,
			flights = {
				{ nodeID = 6, point = ifPt, names = { "Ironforge, Dun Morogh" } },
				{ nodeID = 74, point = thPt, names = { "Thorium Point, Searing Gorge" } },
				{ nodeID = 5, point = lkPt, names = { "Lakeshire, Redridge" } },
			},
		})
		local flightSteps = {}
		for _, s in ipairs(directRoute.steps) do
			if s.kind == "flight" then flightSteps[#flightSteps + 1] = s end
		end
		assert(#flightSteps == 1 and flightSteps[1].to.name == "Lakeshire, Redridge"
			and flightSteps[1].seconds == 309 and flightSteps[1].measured,
			"Single direct flight chosen instead of multi-hop detour via Thorium Point")
		mockFlightTimes["Ironforge, Dun Morogh -> Lakeshire, Redridge"] = nil

		-- Outlier filter ignores corrupted Flight.db.times (too fast >55 yd/s or too slow <6 yd/s).
		local farA = { point = rp.MakePoint(1436, 0.56, 0.53, "Sentinel Hill", 0, -10513, 1039), names = { "Sentinel Hill" } }
		local farB = { point = rp.MakePoint(1437, 0.09, 0.60, "Menethil", 0, -3792, -781), names = { "Menethil" } }
		mockFlightTimes["Sentinel Hill -> Menethil"] = 82 -- ~85 yd/s (aborted flight)
		local estFast, measFast = P.LookupFlightTime(farA, farB)
		assert(not measFast and estFast > 300, "Impossibly fast recorded flight time ignored as outlier")
		mockFlightTimes["Sentinel Hill -> Menethil"] = 2500 -- ~2.8 yd/s (AFK/DC)
		local estSlow, measSlow = P.LookupFlightTime(farA, farB)
		assert(not measSlow and estSlow < 600, "Impossibly slow recorded flight time ignored as outlier")
		mockFlightTimes["Sentinel Hill -> Menethil"] = nil

		-- Hearthstone is skipped when already near bind point (<250 yd) or only saving trivial time.
		mockTeleports = {
			{ kind = "item", id = 6948, name = "Hearthstone", hearth = true, remaining = 0, icon = 134414 },
		}
		rp.cdb.bindLocation = { name = "Goldshire", mapID = 1429, x = 0.42, y = 0.66 }
		local nearBindRoute = rp.ComputeRoute(rp.MakePoint(1429, 0.44, 0.66, "Near Goldshire"),
			rp.MakePoint(1429, 0.42, 0.65, "Goldshire Inn"), { groundSpeed = 7, useTeleports = true, flights = {}, useTransports = false })
		assert(nearBindRoute.reachable and nearBindRoute.steps[1].kind == "walk",
			"Hearthstone skipped when already close to bind location")

		-- Mid-flight stability: active route and bind recording stay steady while UnitOnTaxi is true.
		waypoint.SetRouteTarget(1429, 85, 70, "Eastvale")
		playerState.mapID, playerState.x, playerState.y = 1429, 0.42, 0.66
		local preTaxi = P.GetActiveRoute(true)
		playerState.onTaxi = true
		playerState.mapID, playerState.x, playerState.y = 1436, 0.50, 0.50
		FireEvent("ZONE_CHANGED_NEW_AREA")
		assert(P.GetActiveRoute(false) == preTaxi, "Active route stays stable across zone borders while on taxi")
		assert(P.RecordBindIfMatching(false) == false, "Bind location is not recorded mid-flight")
		playerState.onTaxi = false
		waypoint.Clear()

		-- 8. Ships/Zeppelins & multi-stop loop 11167 (Menethil -> Southshore -> Auberdine) + faction guard
		local docks = {}
		local function MakeDock(area, mapID, x, y, kind, stop)
			local d = { area = area, mapID = mapID, x = x, y = y, kind = kind, routes = {}, stop = stop }
			docks[area] = d
			return d
		end
		local theramorePier = MakeDock(150, 1437, 0.04745, 0.63756, "ship", { 150, { 1437, 0.04745, 0.63756 } })
		local mDock = MakeDock(150, 1437, 0.04486, 0.56656, "ship", { 150, { 1437, 0.04486, 0.56656 } })
		local ssDock = MakeDock(271, 1424, 0.50668, 0.70434, "ship", { 271, { 1424, 0.50668, 0.70434 } })
		local aubDock = MakeDock(442, 1439, 0.32345, 0.44133, "ship", { 442, { 1439, 0.32345, 0.44133 } })
		local orgZepp = MakeDock(1637, 1411, 0.51, 0.13, "zeppelin", { 1637, { 1411, 0.51, 0.13 } })
		local ggZepp = MakeDock(117, 1434, 0.31, 0.29, "zeppelin", { 117, { 1434, 0.31, 0.29 } })
		theramorePier.routes = {}
		mDock.routes = { { to = ssDock, seconds = { 55 } } }
		ssDock.routes = { { to = aubDock, seconds = { 75 } } }
		aubDock.routes = { { to = mDock, seconds = { 90 } } }
		if transportsMod then
			transportsMod.Docks = function()
				return { [150] = { theramorePier, mDock }, [271] = { ssDock }, [442] = { aubDock }, [1637] = { orgZepp }, [117] = { ggZepp } }
			end
			transportsMod.docksByMap = {
				[1437] = { { dock = theramorePier }, { dock = mDock } },
				[1424] = { { dock = ssDock } },
				[1439] = { { dock = aubDock } },
				[1411] = { { dock = orgZepp } },
				[1434] = { { dock = ggZepp } },
			}
		end

		playerState.faction = "Alliance"
		local menethilPt = rp.MakePoint(1437, 0.10, 0.60, "Menethil")
		local aubGoal = rp.MakePoint(1439, 0.38, 0.45, "Auberdine")
		local loopRoute = rp.ComputeRoute(menethilPt, aubGoal, {
			groundSpeed = 7, useTeleports = false, useTransports = true, flights = {},
		})
		assert(loopRoute.reachable, "Alliance reaches Auberdine across ocean via Menethil ship loop")
		local viaStep
		for _, s in ipairs(loopRoute.steps) do
			if s.kind == "transport" then viaStep = s end
		end
		assert(viaStep and viaStep.from.y < 0.60 and viaStep.via == "Southshore"
			and viaStep.measured and viaStep.rideSeconds == 55 + 25 + 75,
			"Multi-stop ship loop picks nearest Menethil pier, sets via Southshore, sums measured hops + dwell")

		-- Horde player cannot board Alliance ships.
		playerState.faction = "Horde"
		local hordeTry = rp.ComputeRoute(menethilPt, aubGoal, {
			groundSpeed = 7, useTeleports = false, useTransports = true, flights = {},
		})
		assert(not hordeTry.reachable, "Horde cannot use Alliance-only Menethil/Auberdine ports")
		playerState.faction = "Alliance"

		-- 9. Waypoint & intermediate-step guidance + CheckArrival safety
		waypoint.db.enabled = true
		waypoint.db.arrow = true
		waypoint.db.clearOnArrival = true
		waypoint.db.message = false
		rp.db.onlyKnownFlights = false
		rp.db.useTeleports = true
		rp.db.useTransports = true
		rp.db.guideSteps = true
		mockTeleports = {} -- disable teleports so multi-step Flight+Ship route runs

		playerState.mapID, playerState.x, playerState.y = 1429, 0.42, 0.66
		assert(waypoint.SetRouteTarget(1439, 38, 45, "Auberdine Harbor"), "SetRouteTarget works cross-continent")
		local active = P.GetActiveRoute(true)
		assert(active and active.reachable and #active.steps > 1, "Active route computed for cross-continent waypoint")
		assert(rp.IsGuidingIntermediateStep(), "IsGuidingIntermediateStep active for multi-step route")
		local gTarget = rp.GetGuidanceTarget()
		assert(gTarget and gTarget.isRouteStep and gTarget.mapID == 1453, "Guides first to Stormwind flight hub, not Darkshore directly")

		local wDist, wGoal, _, wKind, wReason = waypoint.Guidance()
		assert(wKind == "waypoint" and not wReason and wGoal.isRouteStep and wDist and wDist > 0,
			"Waypoint.Guidance resolves intermediate hub bearing on same continent")

		-- Arriving near the intermediate hub must NOT clear the final waypoint!
		playerState.mapID, playerState.x, playerState.y = gTarget.mapID, gTarget.x, gTarget.y
		assert(waypoint.CheckArrival() == false and waypoint.Target() ~= nil,
			"CheckArrival near intermediate hub keeps final waypoint intact")

		-- Arriving at the final destination DOES clear the waypoint.
		playerState.mapID, playerState.x, playerState.y = 1439, 0.38, 0.45
		assert(waypoint.CheckArrival() == true and waypoint.Target() == nil,
			"CheckArrival at final destination clears waypoint")

		-- Route arrow label & tooltip
		playerState.mapID, playerState.x, playerState.y = 1429, 0.42, 0.66
		waypoint.SetRouteTarget(1439, 38, 45, "Auberdine Harbor")
		local arrowText = rp.GetArrowLabel()
		assert(type(arrowText) == "string" and arrowText:find("Route"), "GetArrowLabel formats step progress + ETA")
		local addedLines = {}
		local mockTooltip = {
			AddLine = function(_, t) addedLines[#addedLines + 1] = t end,
			AddDoubleLine = function(_, l, r) addedLines[#addedLines + 1] = l .. " = " .. r end,
		}
		rp.AddTooltipLines(mockTooltip)
		assert(#addedLines >= 3, "AddTooltipLines adds title and route step rows")

		-- Disabling guideSteps points directly at the final waypoint (elsewhere across continents).
		rp.db.guideSteps = false
		local _, directGoal, _, _, directReason = waypoint.Guidance()
		assert(directGoal and not directGoal.isRouteStep and directReason == "elsewhere",
			"With guideSteps = false, Guidance targets final waypoint directly")
		rp.db.guideSteps = true

		-- 10. Slash command /fp route output
		chatMessages = {}
		rp.Command("route")
		assert(#chatMessages >= 2 and chatMessages[1]:find("Auberdine Harbor"), "/fp route prints route summary & steps")

		-- 11. World Map Filter Menu sorting/compatibility
		assert(wm and wm.AddFilterMenu, "WorldMap AddFilterMenu available")
		local menuButtons = {}
		local function MakeMenuNode(label)
			return {
				label = label,
				children = {},
				CreateCheckbox = function(self, name)
					local c = MakeMenuNode(name)
					self.children[#self.children + 1] = c
					return c
				end,
				CreateButton = function(self, name, fn)
					local b = MakeMenuNode(name)
					b.fn = fn
					self.children[#self.children + 1] = b
					menuButtons[#menuButtons + 1] = b
					return b
				end,
				CreateDivider = function(self)
					self.children[#self.children + 1] = { divider = true }
				end,
				CreateTitle = function() end,
				AddInitializer = function() end,
				QueueDescription = function() end,
				SetTooltip = function() end,
				SetEnabled = function() end,
			}
		end
		local menuRoot = MakeMenuNode("root")
		wm.AddFilterMenu(menuRoot)
		local foundFilterBtn = false
		for _, b in ipairs(menuButtons) do
			if b.label == ns.L.ROUTE_OPEN_PANEL then foundFilterBtn = true end
		end
		assert(foundFilterBtn, "WorldMap filter menu exposes RoutePlanner submenu & Open button")

		-- 12. UI, Map Overlay Lines, HUD & Combat-safe SecureActionButtonTemplate
		-- Track real FrameStrata inheritance on created frames (like WoW's parent chain).
		WorldMapFrame:Hide()
		local origCreateFrame = saved.CreateFrame
		CreateFrame = function(frameType, name, parent, template)
			local f = origCreateFrame(frameType, name, parent, template)
			f.__rpParent = parent
			f.SetFrameStrata = function(self, strata)
				rawset(self, "__rpStrata", strata)
			end
			f.GetFrameStrata = function(self)
				local own = rawget(self, "__rpStrata")
				if own then
					return own
				end
				local p = rawget(self, "__rpParent")
				if p and type(rawget(p, "GetFrameStrata")) == "function" then
					return p:GetFrameStrata()
				end
				return "MEDIUM"
			end
			if template == "ButtonFrameTemplate" then
				f.Inset = CreateFrame("Frame", nil, f, "InsetFrameTemplate")
			end
			return f
		end
		P.mapPanel = nil
		P.routeHUD = nil
		mockTeleports = {
			{ kind = "item", id = 6948, name = "Hearthstone", hearth = true, remaining = 0, icon = 134414 },
		}
		playerState.mapID, playerState.x, playerState.y = 1434, 0.30, 0.50
		rp.db.mapPanel = true
		rp.db.mapOverlay = true
		rp.db.hud = true
		rp.db.onlyKnownFlights = false
		rp.cdb.bindLocation = { name = "Goldshire", mapID = 1429, x = 0.42, y = 0.66 }
		waypoint.SetRouteTarget(1429, 43, 66, "Goldshire Inn")

		P.SetupUI()
		FireEvent("ADDON_LOADED", "Blizzard_WorldMap")
		activeWorldMapID = 1415 -- Eastern Kingdoms shows both start & steps on canvas
		WorldMapFrame:Show()
		P.RefreshUI()

		local mapBtn = _G.ForeverPlusWorldMapRouteButton
		local panel = _G.ForeverPlusRoutePanel
		local hud = _G.ForeverPlusRouteHUD
		assert(mapBtn and mapBtn:IsShown(), "WorldMap route button created and shown")
		assert(mapBtn.ActiveTexture and mapBtn.ActiveTexture:IsShown(), "WorldMap route button lights ActiveTexture while panel is open")
		assert(mapBtn.RouteDot and mapBtn.RouteDot:IsShown(), "WorldMap route button shows RouteDot when a route is active")
		assert(panel and panel:IsShown() and panel.rows and panel.rows[1] and panel.rows[1]:IsShown(),
			"Docked route panel shown with step rows")
		assert(panel.RouteInset and panel.GuideToggle and panel.TeleportToggle and panel.TransportToggle,
			"Native ButtonFrameTemplate panel exposes recessed Inset and 3 icon quick toggles")
		assert(panel.rows[1].ActiveBg:IsShown() and panel.rows[1].ActiveEdge:IsShown(),
			"Active step row renders warm highlight background and left gold edge")
		assert(panel.rows[1].CastGlow:IsShown() and panel.rows[1].CastBadge:IsShown(),
			"Castable Hearthstone step displays glowing icon frame and Cast badge")
		assert(panel.rows[1].LineBottom:IsShown() and not panel.rows[1].LineTop:IsShown(),
			"First timeline step connects downward only")
		assert(hud and hud:IsShown(), "Compact Route HUD shown for multi-step route")
		assert(hud.Accent and hud.CastGlow and hud.CastGlow:IsShown() and hud.dots and hud.dots[1]:IsShown(),
			"Compact Route HUD shows mode accent, cast glow and step progress dots")
		assert(hud:GetScript("OnDragStart") and hud:GetScript("OnDragStop")
			and not (ns.db.unlocked and ns.db.unlocked["M:RouteHUD"]),
			"ForeverPlusRouteHUD registered via ns:RegisterDisplay and starts locked")

		assert(panel.rows[1].step and panel.rows[1].step.kind == "hearth"
			and panel.rows[1].step.spellOrItem and panel.rows[1].step.spellOrItem.id == 6948,
			"Route panel displays active Hearthstone step")

		-- Map pick mode creates a high-contrast banner and updates button text.
		P.StartMapPick()
		assert(panel.PickBtn, "Pick button exists")
		-- Toggle quick-toggle off and back on via click handler.
		local prevTp = rp.db.useTeleports
		panel.TeleportToggle:GetScript("OnClick")(panel.TeleportToggle)
		assert(rp.db.useTeleports == not prevTp, "Header icon quick toggle switches useTeleports option")
		panel.TeleportToggle:GetScript("OnClick")(panel.TeleportToggle)
		assert(rp.db.useTeleports == prevTp, "Header icon quick toggle restores useTeleports option")

		-- Give row[1].IconBox, row[1].CastBadge & hud.IconBox explicit centers so SyncCastButton runs geometry math.
		panel.rows[1].IconBox.GetCenter = function() return 800, 500 end
		panel.rows[1].IconBox.GetEffectiveScale = function() return 1 end
		panel.rows[1].CastBadge.GetCenter = function() return 980, 495 end
		panel.rows[1].CastBadge.GetEffectiveScale = function() return 1 end
		hud.IconBox.GetCenter = function() return 400, 300 end
		hud.IconBox.GetEffectiveScale = function() return 1 end

		-- Combat lockdown check: secure buttons MUST NOT be created/mutated during combat,
		-- and repeated calls while in combat coalesce cleanly instead of flooding regen queue.
		local savedRunOOC = ns.RunOutOfCombat
		local oocQueued = 0
		ns.RunOutOfCombat = function(fn)
			oocQueued = oocQueued + 1
			return savedRunOOC(fn)
		end
		playerState.combat = true
		local castBtn = _G.ForeverPlusRoutePanelCast
		if castBtn then castBtn:Hide() end
		P.RefreshSecureButtons()
		P.RefreshSecureButtons()
		P.RefreshSecureButtons()
		ns.RunOutOfCombat = savedRunOOC
		assert(oocQueued == 1, "RefreshSecureButtons debounces RunOutOfCombat queue to once per combat")
		assert(ForeverPlusRoutePanelCast == nil or not ForeverPlusRoutePanelCast:IsShown(),
			"Secure cast button not shown/mutated during combat lockdown")

		-- Step click during combat must not call WorldMapFrame:SetMapID (avoids tainting map canvas in combat).
		local prevMapID = activeWorldMapID
		panel.rows[1]:GetScript("OnClick")(panel.rows[1])
		assert(activeWorldMapID == prevMapID, "Row click during combat does not call WorldMapFrame:SetMapID")

		-- Leave combat and flush queued RunOutOfCombat work -> secure buttons configure Hearthstone item.
		playerState.combat = false
		FireEvent("PLAYER_REGEN_ENABLED")
		P.RefreshSecureButtons()
		castBtn = _G.ForeverPlusRoutePanelCast
		local hudCast = _G.ForeverPlusRouteHudCast
		assert(castBtn and castBtn:IsShown(), "Panel secure cast button synced after combat ends")
		assert(panel:GetFrameStrata() == "DIALOG",
			"Route panel uses DIALOG strata so FULLSCREEN_DIALOG context menus render above it")
		assert(castBtn:GetFrameStrata() == "DIALOG",
			"Panel secure cast button inherits DIALOG strata below context menus")
		assert(castBtn:GetAttribute("type") == "item" and castBtn:GetAttribute("item") == "item:6948",
			"Secure cast button uses safe item=\"item:6948\" attribute")
		local pillCast = _G.ForeverPlusRoutePanelPillCast
		assert(pillCast and pillCast:IsShown() and pillCast:GetAttribute("item") == "item:6948",
			"Panel Cast pill secure button also casts Hearthstone safely")
		assert(hudCast and hudCast:IsShown() and hudCast:GetAttribute("item") == "item:6948",
			"HUD secure cast button uses safe item=\"item:6948\" attribute")
		assert(hudCast:GetFrameStrata() == hud:GetFrameStrata(),
			"HUD secure cast button inherits HUD strata instead of obscuring higher frames")

		-- Switching from item cast to spell cast clears stale item attribute.
		mockTeleports = {
			{ kind = "spell", id = 3561, name = "Teleport: Stormwind", remaining = 0, icon = 135763 },
		}
		P.Invalidate()
		P.RefreshUI()
		assert(castBtn:GetAttribute("type") == "spell" and castBtn:GetAttribute("spell") == "Teleport: Stormwind"
			and castBtn:GetAttribute("item") == nil,
			"Switching cast button from item to spell clears stale item attribute")

		-- HUD also stays visible for short single-step walk if GuidingWind suppresses WaypointArrow.
		mockTeleports = {}
		playerState.mapID, playerState.x, playerState.y = 1429, 0.42, 0.66
		waypoint.SetRouteTarget(1429, 44, 67, "Nearby Tree")
		windMod.HidesWaypointArrow = function() return false end
		P.RefreshHUD()
		assert(not hud:IsShown(), "HUD hides on trivial <60s walk when arrow is visible")
		windMod.HidesWaypointArrow = function() return true end
		P.RefreshHUD()
		assert(hud:IsShown(), "HUD shows on short walk when GuidingWind suppresses arrow")
	end)

	Cleanup()
	assert(ok, err)
	print("RoutePlanner OK")
end)()
