-- Ready quest turn-in indicators on the flight map (node badge, tooltip count,
-- and flight map options menu).
local _, ns = ...
local L = ns.L

local TurnIns = {}
ns.FlightTurnIns = TurnIns

-- Special/conditional flight points (druid-only Nighthaven, Plaguewood Tower)
-- only compete as nearest flight point when actually shown on the open map.
local CONDITIONAL_NODES = { [62] = true, [63] = true, [84] = true }

-- Fallback map association when GetWorldPosFromMapPos is unavailable:
-- starter zones around capitals and Darnassus -> Rut'theran Village.
local CAPITAL_FALLBACK_MAP = {
	[1429] = 1453, -- Elwynn Forest -> Stormwind
	[1426] = 1455, -- Dun Morogh -> Ironforge
	[1420] = 1458, -- Tirisfal Glades -> Undercity
	[1411] = 1454, -- Durotar -> Orgrimmar
	[1412] = 1456, -- Mulgore -> Thunder Bluff
	[1457] = 1438, -- Darnassus -> Teldrassil (Rut'theran Village)
}

local turnInCounts
local flightWorldCache = {}
local nodeBadges = {}
local flightMapPins = {}
local menuButtons = {}

local function Enabled()
	local flight = ns:GetModule("Flight")
	return flight and flight.db and flight.db.questTurnIns and true or false
end

local function Text(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function ValidCoord(x, y)
	x, y = ns.Number(x), ns.Number(y)
	if x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 and not (x == 0 and y == 0) then
		return x, y
	end
end

local function HasAtlas(atlas)
	if not (C_Texture and C_Texture.GetAtlasInfo) then
		return false
	end
	local info = C_Texture.GetAtlasInfo(atlas)
	return type(info) == "table" and not ns.Secret(info)
end

function TurnIns.IconMarkup(size)
	if HasAtlas("QuestTurnin") and type(CreateAtlasMarkup) == "function" then
		return CreateAtlasMarkup("QuestTurnin", size, size)
	end
	return ("|TInterface\\GossipFrame\\ActiveQuestIcon:%d:%d|t"):format(size, size)
end

local function ApplyTurnInIcon(texture)
	if texture.SetAtlas and HasAtlas("QuestTurnin") then
		texture:SetAtlas("QuestTurnin")
	else
		texture:SetTexture([[Interface\GossipFrame\ActiveQuestIcon]])
	end
end

local function WorldPos(mapID, x, y)
	if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D and mapID and x and y) then
		return nil
	end
	local continent, pos = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(x, y))
	continent = ns.Number(continent)
	if not (continent and pos and type(pos.GetXY) == "function") then
		return nil
	end
	local wx, wy = pos:GetXY()
	wx, wy = ns.Number(wx), ns.Number(wy)
	if wx and wy then
		return continent, wx, wy
	end
end

local function CachedFlightWorldPos(nodeID, mapID, x, y)
	local cached = flightWorldCache[nodeID]
	if cached == nil then
		local continent, wx, wy = WorldPos(mapID, x, y)
		cached = continent and { continent, wx, wy } or false
		flightWorldCache[nodeID] = cached
	end
	if cached then
		return cached[1], cached[2], cached[3]
	end
end

local function ContinentUiMap(mapID)
	local continentType = Enum and Enum.UIMapType and Enum.UIMapType.Continent
	local id = ns.Number(mapID)
	for _ = 1, 8 do
		if not (id and id > 0 and C_Map and C_Map.GetMapInfo) then
			return nil
		end
		local info = C_Map.GetMapInfo(id)
		if not info or ns.Secret(info) then
			return nil
		end
		if continentType and info.mapType == continentType then
			return id
		end
		local parent = ns.Number(info.parentMapID)
		if not parent or parent == 0 or parent == id then
			return nil
		end
		id = parent
	end
end

local function ProjectToZone(zoneMapID, continentMapID, x, y)
	if not (C_Map and C_Map.GetMapRectOnMap and zoneMapID and continentMapID) then
		return nil
	end
	local minX, maxX, minY, maxY = C_Map.GetMapRectOnMap(zoneMapID, continentMapID)
	minX, maxX, minY, maxY = ns.Number(minX), ns.Number(maxX), ns.Number(minY), ns.Number(maxY)
	if not (minX and maxX and minY and maxY and minX < maxX and minY < maxY) then
		return nil
	end
	local zx = (x - minX) / (maxX - minX)
	local zy = (y - minY) / (maxY - minY)
	if zx >= 0 and zx <= 1 and zy >= 0 and zy <= 1 then
		return zx, zy
	end
end

local function NormalizePlace(text)
	text = Text(text)
	if not text then
		return nil
	end
	text = text:lower():gsub("^%s+", ""):gsub("%s+$", "")
	text = text:gsub("^the%s+", ""):gsub("^das%s+", ""):gsub("^der%s+", ""):gsub("^die%s+", "")
	return text ~= "" and text or nil
end

local function LocalFlightNode(flight, nodeID)
	local area = flight[9] and C_Map and C_Map.GetAreaInfo and Text(C_Map.GetAreaInfo(flight[9]))
		or (L.WORLDMAP_FLIGHT_PLACES and L.WORLDMAP_FLIGHT_PLACES[nodeID])
	local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(flight[2])
	local zone = info and not ns.Secret(info) and Text(info.name)
	if area and zone and area ~= zone then
		return L.WORLDMAP_FLIGHT_LOCATION:format(area, zone), area, zone
	end
	return area or zone, area, zone
end

local function CollectReadyQuests()
	local ready = {}
	local count = C_QuestLog and C_QuestLog.GetNumQuestLogEntries and ns.Number(C_QuestLog.GetNumQuestLogEntries(), 0) or 0
	for index = 1, count do
		local info = C_QuestLog.GetInfo and C_QuestLog.GetInfo(index)
		local id = info and not ns.Secret(info) and ns.Number(info.questID, 0) or 0
		if id > 0 and not (info.isHeader or info.isHidden or info.isAutoComplete) and ns.IsQuestReady(id, index) then
			ready[id] = true
		end
	end
	return ready
end

local function CollectTurnInPoints(ready, continentMaps)
	local pointsByQuest = {}
	local calendar = ns.QuestCalendar and ns.QuestCalendar.Read and ns.QuestCalendar.Read()
	local function AddPoint(id, mapID, x, y, continent, wx, wy)
		mapID = ns.Number(mapID)
		x, y = ValidCoord(x, y)
		if not (mapID and mapID > 0 and x) then
			return false
		end
		if calendar and ns.QuestCalendar.Allows and not ns.QuestCalendar.Allows(calendar, id, mapID) then
			return false
		end
		if not continent then
			continent, wx, wy = WorldPos(mapID, x, y)
		end
		local list = pointsByQuest[id]
		if not list then
			list = {}
			pointsByQuest[id] = list
		end
		list[#list + 1] = { mapID = mapID, x = x, y = y, continent = continent, wx = wx, wy = wy }
		return true
	end

	-- 1. Client POIs on the continent(s) of the open flight map.
	if C_QuestLog and C_QuestLog.GetQuestsOnMap then
		for continentMapID in pairs(continentMaps) do
			local clientPoints = C_QuestLog.GetQuestsOnMap(continentMapID)
			if type(clientPoints) == "table" and not ns.Secret(clientPoints) then
				for _, point in ipairs(clientPoints) do
					if type(point) == "table" and not ns.Secret(point) then
						local id = ns.Number(point.questID)
						if id and ready[id] and not (point.isQuestStart or point.isMapIndicatorQuest) then
							local px, py = ValidCoord(point.x, point.y)
							if px then
								local zone = ns.Number(point.mapID) or continentMapID
								local continent, wx, wy = WorldPos(continentMapID, px, py)
								if continent then
									AddPoint(id, zone, px, py, continent, wx, wy)
								elseif zone == continentMapID then
									AddPoint(id, zone, px, py)
								else
									local zx, zy = ProjectToZone(zone, continentMapID, px, py)
									if zx then
										AddPoint(id, zone, zx, zy)
									end
								end
							end
						end
					end
				end
			end
		end
	end

	-- 2. Next waypoint from the client (also covers Forever quests missing from bundled data).
	if C_QuestLog and C_QuestLog.GetNextWaypoint then
		for id in pairs(ready) do
			if not pointsByQuest[id] then
				local mapID, x, y = C_QuestLog.GetNextWaypoint(id)
				AddPoint(id, mapID, x, y)
			end
		end
	end

	-- 3. ForeverPlus bundled turn-in points.
	local bundled = ns.QuestieDB and ns.QuestieDB.Bundled and ns.QuestieDB.Bundled()
	if bundled and bundled.Quest and bundled.Quest.Get then
		for id in pairs(ready) do
			if not pointsByQuest[id] then
				for _, point in ipairs(bundled.Quest.Get(id, "turnInPoint") or {}) do
					AddPoint(id, point[1], point[2] / 100, point[3] / 100)
				end
			end
		end
	end

	-- 4. Optional external QuestieDB (finishedBy -> NPC/object spawns).
	local lib = ns.QuestieDB and ns.QuestieDB.Get and ns.QuestieDB.Get()
	if lib and lib ~= bundled and lib.Quest and lib.Quest.Get and ns.QuestieDB.SpawnsByMap then
		for id in pairs(ready) do
			if not pointsByQuest[id] then
				local finishedBy = lib.Quest.Get(id, "finishedBy")
				if type(finishedBy) == "table" then
					for kindIndex, entity in ipairs({ lib.Npc, lib.Object }) do
						local list = entity and entity.Get and finishedBy[kindIndex]
						if type(list) == "table" then
							for _, entityID in ipairs(list) do
								for mapID, coords in pairs(ns.QuestieDB.SpawnsByMap(lib, entity.Get(entityID, "spawns"))) do
									if coords[1] then
										AddPoint(id, mapID, coords[1][1] / 100, coords[1][2] / 100)
									end
								end
							end
						end
					end
				end
			end
		end
	end

	-- 5. Player's own recorded observations.
	local observations = ns:GetModule("Observations")
	if observations and observations.Takers then
		for id in pairs(ready) do
			if not pointsByQuest[id] then
				for _, taker in ipairs(observations.Takers(id) or {}) do
					for mapID, cells in pairs(taker.cells or {}) do
						local cell = next(cells)
						if type(cell) == "number" then
							local cx, cy = floor(cell / 100), cell % 100
							AddPoint(id, mapID, (cx + 0.5) / 100, (cy + 0.5) / 100)
						end
					end
				end
			end
		end
	end

	return pointsByQuest
end

local function BuildTurnInCounts()
	if not Enabled() then
		return {}
	end
	local ready = CollectReadyQuests()
	if not next(ready) then
		return {}
	end

	local faction = UnitFactionGroup and Text(UnitFactionGroup("player"))
	local playerTeam = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil

	-- Collect open taxi nodes from C_TaxiMap (if available) and classic TaxiNode API.
	local taxiMapID = GetTaxiMapID and ns.Number(GetTaxiMapID())
	local slotToNodeID, slotToTaxiNode = {}, {}
	local taxiNodes = taxiMapID and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and C_TaxiMap.GetAllTaxiNodes(taxiMapID)
	if type(taxiNodes) == "table" and not ns.Secret(taxiNodes) then
		for _, node in ipairs(taxiNodes) do
			if type(node) == "table" and not ns.Secret(node) then
				local slot = ns.Number(node.slotIndex)
				local nodeID = ns.Number(node.nodeID)
				if slot and slot > 0 then
					slotToTaxiNode[slot] = node
					if nodeID and nodeID > 0 then
						slotToNodeID[slot] = nodeID
					end
				end
			end
		end
	end

	local openSlots = {}
	local numNodes = NumTaxiNodes and ns.Number(NumTaxiNodes(), 0) or 0
	for slot = 1, numNodes do
		local kind = TaxiNodeGetType and Text(TaxiNodeGetType(slot))
		local name = TaxiNodeName and Text(TaxiNodeName(slot))
		if kind and kind ~= "NONE" and name then
			openSlots[slot] = name
		end
	end
	for slot, node in pairs(slotToTaxiNode) do
		if not openSlots[slot] then
			local name = Text(node.name)
			if name then
				openSlots[slot] = name
			end
		end
	end
	if not next(openSlots) then
		return {}
	end

	-- Index faction-valid flight points from Data/Points.lua.
	local flights = ns.Points and ns.Points.flights or {}
	local byExact, byPlace, byZone, zoneCount = {}, {}, {}, {}
	local candidates = {}
	for nodeID, flight in pairs(flights) do
		local team = flight[5]
		if not playerTeam or team == "N" or team == playerTeam then
			local mapID, x, y = flight[2], flight[3] / 100, flight[4] / 100
			local continent, wx, wy = CachedFlightWorldPos(nodeID, mapID, x, y)
			candidates[nodeID] = {
				mapID = mapID, x = x, y = y,
				continent = continent, wx = wx, wy = wy,
				conditional = CONDITIONAL_NODES[nodeID] and true or false,
			}
			local enFull = flight[1]
			byExact[enFull] = nodeID
			local localFull, area, zone = LocalFlightNode(flight, nodeID)
			if localFull then
				byExact[localFull] = nodeID
			end
			local enPlace = enFull:match("^(.-)%s*,") or enFull
			local p1 = NormalizePlace(enPlace)
			if p1 then byPlace[p1] = nodeID end
			local p2 = NormalizePlace(area)
			if p2 then byPlace[p2] = nodeID end
			local mapInfo = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
			local cityType = Enum and Enum.UIMapType and Enum.UIMapType.City
			if mapInfo and not ns.Secret(mapInfo) and cityType and mapInfo.mapType == cityType then
				local p3 = NormalizePlace(mapInfo.name)
				if p3 then byPlace[p3] = nodeID end
			end
			for _, zoneName in ipairs({ enFull:match(",%s*(.+)$"), zone }) do
				local normZone = NormalizePlace(zoneName)
				if normZone then
					zoneCount[normZone] = (zoneCount[normZone] or 0) + 1
					byZone[normZone] = nodeID
				end
			end
		end
	end

	-- Match every open slot to a candidate flight point.
	local nodeKeyToSlots = {}
	local continentMaps = {}
	local function LinkSlot(key, slot)
		local list = nodeKeyToSlots[key]
		if not list then
			list = {}
			nodeKeyToSlots[key] = list
		end
		list[#list + 1] = slot
		local cand = candidates[key]
		if cand then
			cand.onMap = true
			local cMap = ContinentUiMap(cand.mapID)
			if cMap then
				continentMaps[cMap] = true
			end
		end
	end

	if taxiMapID then
		local cMap = ContinentUiMap(taxiMapID)
		if cMap then
			continentMaps[cMap] = true
		end
	end

	for slot, name in pairs(openSlots) do
		local key = slotToNodeID[slot]
		if key and not candidates[key] then
			key = nil
		end
		if not key then
			key = byExact[name]
		end
		if not key then
			local place = NormalizePlace(name:match("^(.-)%s*,") or name)
			key = place and byPlace[place]
		end
		if not key then
			local zone = NormalizePlace(name:match(",%s*(.+)$"))
			if zone and zoneCount[zone] == 1 then
				key = byZone[zone]
			end
		end
		-- Fallback for flight points not in Data/Points.lua: use C_TaxiMap position if available.
		if not key then
			local node = slotToTaxiNode[slot]
			local pos = node and node.position
			if taxiMapID and pos and type(pos.GetXY) == "function" then
				local px, py = ValidCoord(pos:GetXY())
				if px then
					local continent, wx, wy = WorldPos(taxiMapID, px, py)
					local sub = C_Map and C_Map.GetMapInfoAtPosition and C_Map.GetMapInfoAtPosition(taxiMapID, px, py)
					local subMapID = sub and not ns.Secret(sub) and ns.Number(sub.mapID) or taxiMapID
					key = -slot
					candidates[key] = { mapID = subMapID, x = px, y = py, continent = continent, wx = wx, wy = wy }
				end
			end
		end
		if key then
			LinkSlot(key, slot)
		end
	end

	if not next(nodeKeyToSlots) then
		return {}
	end

	-- Resolve turn-in points for all ready quests and assign each to its nearest candidate flight point.
	local pointsByQuest = CollectTurnInPoints(ready, continentMaps)
	local counts, seen = {}, {}
	for questID, points in pairs(pointsByQuest) do
		for _, point in ipairs(points) do
			local bestKey, bestDist
			if point.continent and point.wx and point.wy then
				for key, cand in pairs(candidates) do
					if (not cand.conditional or cand.onMap) and cand.continent == point.continent and cand.wx and cand.wy then
						local dx, dy = point.wx - cand.wx, point.wy - cand.wy
						local dist = dx * dx + dy * dy
						if not bestDist or dist < bestDist then
							bestKey, bestDist = key, dist
						end
					end
				end
			end
			-- Fallback when world coordinates are unavailable: match by same map (or capital fallback).
			if not bestKey then
				local targetMap = point.mapID
				local fallbackMap = CAPITAL_FALLBACK_MAP[targetMap]
				for key, cand in pairs(candidates) do
					if (not cand.conditional or cand.onMap) and (cand.mapID == targetMap or cand.mapID == fallbackMap) then
						local dx, dy = point.x - cand.x, point.y - cand.y
						local dist = (cand.mapID == targetMap and 0 or 10) + dx * dx + dy * dy
						if not bestDist or dist < bestDist then
							bestKey, bestDist = key, dist
						end
					end
				end
			end
			if bestKey and nodeKeyToSlots[bestKey] then
				for _, slot in ipairs(nodeKeyToSlots[bestKey]) do
					local slotSeen = seen[slot]
					if not slotSeen then
						slotSeen = {}
						seen[slot] = slotSeen
					end
					if not slotSeen[questID] then
						slotSeen[questID] = true
						counts[slot] = (counts[slot] or 0) + 1
					end
				end
			end
		end
	end
	return counts
end

function TurnIns.Invalidate()
	turnInCounts = nil
end

function TurnIns.ResetCache()
	turnInCounts = nil
	wipe(flightWorldCache)
end

function TurnIns.Count(index)
	if not Enabled() or not index then
		return 0
	end
	if not turnInCounts then
		turnInCounts = BuildTurnInCounts()
	end
	return turnInCounts[index] or 0
end

function TurnIns.SetNodeBadge(button, count)
	if not button then
		return
	end
	local badge = nodeBadges[button]
	if not (Enabled() and count and count > 0) then
		if badge then
			badge:Hide()
		end
		return
	end
	if not badge then
		badge = button:CreateTexture(nil, "OVERLAY", nil, 7)
		badge:SetSize(12, 12)
		badge:SetPoint("TOPRIGHT", button, "TOPRIGHT", 3, 3)
		ApplyTurnInIcon(badge)
		nodeBadges[button] = badge
	end
	badge:Show()
end

function TurnIns.TrackFlightMapPin(pin, slotIndex)
	if not pin then
		return
	end
	flightMapPins[pin] = slotIndex
	TurnIns.SetNodeBadge(pin, TurnIns.Count(slotIndex))
end

function TurnIns.ClearFlightMapBadges()
	for pin in pairs(flightMapPins) do
		TurnIns.SetNodeBadge(pin, 0)
	end
	wipe(flightMapPins)
end

function TurnIns.IsMapShown()
	return (TaxiFrame and TaxiFrame:IsShown()) or (FlightMapFrame and FlightMapFrame:IsShown()) or false
end

function TurnIns.RefreshBadges()
	turnInCounts = nil
	local numNodes = NumTaxiNodes and ns.Number(NumTaxiNodes(), 0) or 0
	local total = max(numNodes, ns.Number(_G.NUM_TAXI_BUTTONS, 0))
	for i = 1, total do
		local button = _G["TaxiButton" .. i]
		if button then
			local count = (i <= numNodes and TaxiNodeGetType and Text(TaxiNodeGetType(i)) ~= "NONE") and TurnIns.Count(i) or 0
			TurnIns.SetNodeBadge(button, count)
		end
	end
	for pin, slotIndex in pairs(flightMapPins) do
		TurnIns.SetNodeBadge(pin, TurnIns.Count(slotIndex))
	end
end

function TurnIns.AddTooltipLine(index)
	local count = TurnIns.Count(index)
	if count <= 0 then
		return
	end
	GameTooltip:AddLine(("%s %d"):format(TurnIns.IconMarkup(13), count),
		NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
	GameTooltip:Show()
end

function TurnIns.EnsureMenuButton(parent, closeButton)
	if not (parent and closeButton and MenuUtil and MenuUtil.CreateContextMenu) or menuButtons[parent] then
		return menuButtons[parent]
	end
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(16, 16)
	button:SetPoint("RIGHT", closeButton, "LEFT", -4, 0)
	if closeButton.GetFrameLevel then
		button:SetFrameLevel(closeButton:GetFrameLevel())
	end
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	if icon.SetAtlas and HasAtlas("ui-questtrackerbutton-filter") then
		icon:SetAtlas("ui-questtrackerbutton-filter")
	else
		icon:SetTexture([[Interface\ChatFrame\ChatFrameExpandArrow]])
	end
	if button.SetHighlightAtlas and HasAtlas("ui-questtrackerbutton-yellow-highlight") then
		button:SetHighlightAtlas("ui-questtrackerbutton-yellow-highlight", "ADD")
	end
	button:SetScript("OnClick", ns.Measured("Flight: map menu", function(self)
		MenuUtil.CreateContextMenu(self, function(_, root)
			ns.AddSortedMenuEntries(root, function(menu)
				ns.CreateOptionCheckbox(menu, L.FLIGHT_ENABLE, "Flight", "enabled", L.FLIGHT_ENABLE_DESC)
				ns.CreateOptionCheckbox(menu, L.FLIGHT_POPUP, "Flight", "routePopup", L.FLIGHT_POPUP_DESC)
				ns.CreateOptionCheckbox(menu, L.FLIGHT_QUEST_TURNINS, "Flight", "questTurnIns", L.FLIGHT_QUEST_TURNINS_DESC)
			end)
		end)
	end))
	button:SetScript("OnEnter", ns.Measured("Flight: menu tip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(L.FLIGHT_MAP_MENU, 1, 1, 1)
		GameTooltip:Show()
	end))
	button:SetScript("OnLeave", ns.Measured("Flight: menu leave", function()
		GameTooltip:Hide()
	end))
	menuButtons[parent] = button
	return button
end
