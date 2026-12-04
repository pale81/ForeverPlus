-- Route planner graph solver: transport loops, shortest-path routing (Dijkstra),
-- active guidance integration, slash command, lifecycle, and module options.
local _, ns = ...
local L = ns.L
local P = ns.RoutePlannerPrivate
local RoutePlanner = P.RoutePlanner

local WALK_DETOUR_LONG = P.WALK_DETOUR_LONG
local WALK_DETOUR_SHORT = P.WALK_DETOUR_SHORT
local SHORT_WALK_YARDS = P.SHORT_WALK_YARDS
local FLIGHT_BOARDING_OVERHEAD = P.FLIGHT_BOARDING_OVERHEAD
local TRANSPORT_DWELL_SECONDS = P.TRANSPORT_DWELL_SECONDS
local SKIP_TRIVIAL_WALK_YARDS = P.SKIP_TRIVIAL_WALK_YARDS
local RECALC_DISTANCE_YARDS = P.RECALC_DISTANCE_YARDS
local RECALC_INTERVAL = P.RECALC_INTERVAL
local PORT_FACTIONS = P.PORT_FACTIONS

local PlayerFactionLetter = P.PlayerFactionLetter
local MapName = P.MapName
local AreaName = P.AreaName
local MakePoint = P.MakePoint
local WorldDistance = P.WorldDistance
local CollectTeleports = P.CollectTeleports
local CollectFlights = P.CollectFlights
local LookupFlightTime = P.LookupFlightTime

---------------------------------------------------------------------------
-- Transport docks & multi-stop loops
---------------------------------------------------------------------------
local function CanUseTransportPort(areaID, faction)
	local req = PORT_FACTIONS[areaID]
	if not req or req == "N" then
		return true
	end
	return faction == req
end

local function TransportWaitSeconds(fromPoint, toPoint)
	if fromPoint.mapID == 1444 and toPoint.mapID == 1444 then
		return 30
	end
	if (fromPoint.mapID == 1438 and toPoint.mapID == 1439) or (fromPoint.mapID == 1439 and toPoint.mapID == 1438) then
		return 40
	end
	return 45
end

local function EstimateRideSeconds(fromPoint, toPoint)
	if fromPoint.mapID == 1444 and toPoint.mapID == 1444 then
		return 45
	end
	if (fromPoint.mapID == 1438 and toPoint.mapID == 1439) or (fromPoint.mapID == 1439 and toPoint.mapID == 1438) then
		return 60
	end
	if fromPoint.continent ~= nil and fromPoint.continent == toPoint.continent then
		return 85
	end
	return 105
end

local function Median(values)
	local copy = {}
	for i = 1, #values do
		copy[i] = values[i]
	end
	table.sort(copy)
	return copy[math.ceil(#copy / 2)]
end

local function FindDockForStop(docksByMap, stop, kind)
	local primary = stop[2]
	if not primary then
		return nil
	end
	local candidates = docksByMap[primary[1]] or {}
	for _, entry in ipairs(candidates) do
		local dock = entry.dock
		if dock and dock.stop == stop then
			return dock
		end
	end
	local bestDock, bestDistSq = nil, math.huge
	for _, entry in ipairs(candidates) do
		local dock = entry.dock
		if dock and dock.area == stop[1] and dock.kind == kind then
			local dx = (dock.x or 0) - primary[2]
			local dy = (dock.y or 0) - primary[3]
			local distSq = dx * dx + dy * dy
			if distSq < bestDistSq then
				bestDock, bestDistSq = dock, distSq
			end
		end
	end
	return bestDock
end

local function CollectTransports()
	local transports = ns:GetModule("Transports")
	local faction = PlayerFactionLetter()
	local docksByZone = transports and transports.Docks and transports:Docks() or {}
	local docksByMap = transports and transports.docksByMap or {}
	local dockNodes = {}
	local dockToIndex = {}

	local function EnsureDockNode(dock)
		local existing = dockToIndex[dock]
		if existing then
			return existing
		end
		local name = AreaName(dock.area) or MapName(dock.mapID) or "?"
		local pt = MakePoint(dock.mapID, dock.x, dock.y, name)
		if not pt then
			return nil
		end
		if dock.stop then
			pt.mapPositions = {}
			for i = 2, #dock.stop do
				local pos = dock.stop[i]
				if pos and pos[1] and pos[2] and pos[3] then
					pt.mapPositions[pos[1]] = { pos[2], pos[3] }
				end
			end
		end
		local idx = #dockNodes + 1
		dockNodes[idx] = { dock = dock, point = pt, edges = {} }
		dockToIndex[dock] = idx
		return idx
	end

	local coveredPairs = {}
	for _, path in ipairs(ns.TransportPaths or {}) do
		local kind, stops = path[1], path[2]
		if type(stops) == "table" and #stops >= 2 then
			for i = 1, #stops do
				local fromStop = stops[i]
				local fromDock = FindDockForStop(docksByMap, fromStop, kind)
				if fromDock and CanUseTransportPort(fromStop[1], faction) then
					local fromIdx = EnsureDockNode(fromDock)
					local legTime, legMeasured, viaNames = 0, true, {}
					local prevDock = fromDock
					for offset = 1, #stops - 1 do
						local nextStop = stops[(i + offset - 1) % #stops + 1]
						local nextDock = FindDockForStop(docksByMap, nextStop, kind)
						if not (nextDock and CanUseTransportPort(nextStop[1], faction)) then
							break
						end
						local hopRoute
						for _, r in ipairs(prevDock.routes or {}) do
							if r.to == nextDock then
								hopRoute = r
								break
							end
						end
						local hopSec, hopMeasured
						if hopRoute and hopRoute.seconds and #hopRoute.seconds > 0 then
							hopSec, hopMeasured = Median(hopRoute.seconds), true
						else
							local nextIdxTmp = EnsureDockNode(nextDock)
							local prevNode = dockNodes[EnsureDockNode(prevDock)]
							local nextNode = nextIdxTmp and dockNodes[nextIdxTmp]
							hopSec = prevNode and nextNode and EstimateRideSeconds(prevNode.point, nextNode.point) or 90
							hopMeasured = false
						end
						if offset > 1 then
							legTime = legTime + TRANSPORT_DWELL_SECONDS
						end
						legTime = legTime + hopSec
						legMeasured = legMeasured and hopMeasured
						local toIdx = EnsureDockNode(nextDock)
						if fromIdx and toIdx then
							coveredPairs[tostring(fromIdx) .. ":" .. tostring(toIdx)] = true
							-- If the player directly recorded the multi-stop ride, prefer that duration.
							local directSec, directMeasured = legTime, legMeasured
							for _, r in ipairs(fromDock.routes or {}) do
								if r.to == nextDock and r.seconds and #r.seconds > 0 then
									directSec, directMeasured = Median(r.seconds), true
									break
								end
							end
							local waitSec = TransportWaitSeconds(dockNodes[fromIdx].point, dockNodes[toIdx].point)
							local via = #viaNames > 0 and table.concat(viaNames, " → ") or nil
							dockNodes[fromIdx].edges[#dockNodes[fromIdx].edges + 1] = {
								to = toIdx,
								kind = kind,
								rideSeconds = directSec,
								waitSeconds = waitSec,
								seconds = waitSec + directSec,
								measured = directMeasured,
								via = via,
							}
						end
						viaNames[#viaNames + 1] = AreaName(nextStop[1]) or MapName(nextDock.mapID) or "?"
						prevDock = nextDock
					end
				end
			end
		end
	end

	-- Include any user-recorded rides not already part of TransportPaths.
	for _, list in pairs(docksByZone) do
		for _, dock in ipairs(list) do
			local fromIdx = CanUseTransportPort(dock.area, faction) and EnsureDockNode(dock)
			if fromIdx then
				for _, route in ipairs(dock.routes or {}) do
					local toIdx = route.to and CanUseTransportPort(route.to.area, faction) and EnsureDockNode(route.to)
					local pairKey = toIdx and (tostring(fromIdx) .. ":" .. tostring(toIdx))
					if toIdx and not coveredPairs[pairKey] then
						local rideSec, measured
						if route.seconds and #route.seconds > 0 then
							rideSec, measured = Median(route.seconds), true
						else
							rideSec, measured = EstimateRideSeconds(dockNodes[fromIdx].point, dockNodes[toIdx].point), false
						end
						local waitSec = TransportWaitSeconds(dockNodes[fromIdx].point, dockNodes[toIdx].point)
						dockNodes[fromIdx].edges[#dockNodes[fromIdx].edges + 1] = {
							to = toIdx,
							kind = dock.kind or "ship",
							rideSeconds = rideSec,
							waitSeconds = waitSec,
							seconds = waitSec + rideSec,
							measured = measured,
						}
					end
				end
			end
		end
	end
	return dockNodes
end

---------------------------------------------------------------------------
-- Graph builder & Dijkstra shortest-path solver
---------------------------------------------------------------------------
local function WalkTime(a, b, groundSpeed)
	local dist = WorldDistance(a, b)
	if not dist then
		return nil
	end
	local factor = dist < SHORT_WALK_YARDS and WALK_DETOUR_SHORT or WALK_DETOUR_LONG
	return math.max(1, math.floor(dist * factor / groundSpeed + 0.5)), math.floor(dist + 0.5)
end

local function StepLabel(edge)
	if edge.kind == "walk" then
		return L.ROUTE_STEP_WALK:format(edge.to.name)
	elseif edge.kind == "hearth" then
		return L.ROUTE_STEP_HEARTH:format(edge.to.name)
	elseif edge.kind == "teleport" then
		return L.ROUTE_STEP_TELEPORT:format(edge.spellOrItem and edge.spellOrItem.name or edge.to.name)
	elseif edge.kind == "flight" then
		return L.ROUTE_STEP_FLIGHT:format(edge.to.name)
	elseif edge.kind == "transport" then
		local key = edge.transportKind == "zeppelin" and "ROUTE_STEP_ZEPPELIN"
			or edge.transportKind == "airship" and "ROUTE_STEP_AIRSHIP" or "ROUTE_STEP_SHIP"
		if edge.via then
			return L[key .. "_VIA"]:format(edge.to.name, edge.via)
		end
		return L[key]:format(edge.to.name)
	end
	return edge.to.name or "?"
end

-- Computes the fastest route between startPoint and goalPoint.
-- Optional overrides in opts: groundSpeed, onlyKnownFlights, useTeleports, useTransports, teleports, flights, docks.
function RoutePlanner.ComputeRoute(startPoint, goalPoint, opts)
	opts = opts or {}
	local db = RoutePlanner.db or RoutePlanner.defaults
	local groundSpeed = opts.groundSpeed or P.GroundSpeed()
	local onlyKnown = opts.onlyKnownFlights
	if onlyKnown == nil then
		onlyKnown = db.onlyKnownFlights
	end
	local useTeleports = opts.useTeleports
	if useTeleports == nil then
		useTeleports = db.useTeleports
	end
	local useTransports = opts.useTransports
	if useTransports == nil then
		useTransports = db.useTransports
	end

	if not (startPoint and goalPoint) then
		return nil
	end

	local nodes = {}
	local adj = {}
	local function AddNode(point)
		local id = #nodes + 1
		nodes[id] = point
		adj[id] = {}
		return id
	end
	local function AddEdge(u, v, edge)
		edge.from = nodes[u]
		edge.to = nodes[v]
		adj[u][#adj[u] + 1] = { to = v, cost = edge.cost or edge.seconds, edge = edge }
	end

	local startID = AddNode(startPoint)
	local goalID = AddNode(goalPoint)

	-- Teleport nodes (only reachable from start).
	local tpNodes = {}
	if useTeleports then
		local tps = opts.teleports or CollectTeleports()
		for _, tp in ipairs(tps) do
			local nid = AddNode(tp.point)
			tpNodes[#tpNodes + 1] = nid
			AddEdge(startID, nid, {
				kind = tp.kind,
				seconds = tp.seconds,
				measured = true,
				spellOrItem = tp.spellOrItem,
			})
		end
	end

	-- Flight nodes.
	local flightList = opts.flights or CollectFlights(onlyKnown)
	local flightNodeIDs = {}
	for i, f in ipairs(flightList) do
		flightNodeIDs[i] = AddNode(f.point)
	end
	for i = 1, #flightList do
		for j = 1, #flightList do
			if i ~= j then
				local a, b = flightList[i], flightList[j]
				if a.point.continent ~= nil and a.point.continent == b.point.continent then
					local sec, measured = LookupFlightTime(a, b)
					AddEdge(flightNodeIDs[i], flightNodeIDs[j], {
						kind = "flight",
						seconds = sec,
						cost = sec + FLIGHT_BOARDING_OVERHEAD,
						measured = measured,
					})
				end
			end
		end
	end

	-- Transport dock nodes.
	local dockList
	local dockNodeIDs = {}
	if useTransports then
		dockList = opts.docks or CollectTransports()
		for i, d in ipairs(dockList) do
			dockNodeIDs[i] = AddNode(d.point)
		end
		for i, d in ipairs(dockList) do
			for _, edge in ipairs(d.edges or {}) do
				local toNode = dockNodeIDs[edge.to]
				if toNode then
					AddEdge(dockNodeIDs[i], toNode, {
						kind = "transport",
						transportKind = edge.kind,
						seconds = edge.seconds,
						waitSeconds = edge.waitSeconds,
						rideSeconds = edge.rideSeconds,
						measured = edge.measured,
						via = edge.via,
					})
				end
			end
		end
	end

	-- Walk edges between any pair of nodes on the same landmass.
	-- Teleports are destinations only (never walked TO).
	local isTeleportNode = {}
	for _, nid in ipairs(tpNodes) do
		isTeleportNode[nid] = true
	end
	for u = 1, #nodes do
		if u ~= goalID then
			for v = 1, #nodes do
				if u ~= v and v ~= startID and not isTeleportNode[v] then
					local sec, distYards = WalkTime(nodes[u], nodes[v], groundSpeed)
					if sec then
						AddEdge(u, v, {
							kind = "walk",
							seconds = sec,
							measured = false,
							distanceYards = distYards,
						})
					end
				end
			end
		end
	end

	-- Dijkstra (N <= ~75, simple array scan is faster and allocation-free).
	local n = #nodes
	local dist, prevEdge, visited = {}, {}, {}
	for i = 1, n do
		dist[i] = math.huge
	end
	dist[startID] = 0

	for _ = 1, n do
		local u, best = nil, math.huge
		for i = 1, n do
			if not visited[i] and dist[i] < best then
				u, best = i, dist[i]
			end
		end
		if not u or u == goalID then
			break
		end
		visited[u] = true
		for _, item in ipairs(adj[u]) do
			local v = item.to
			if not visited[v] then
				local cand = best + item.cost
				if cand < dist[v] then
					dist[v] = cand
					prevEdge[v] = { from = u, edge = item.edge }
				end
			end
		end
	end

	if not prevEdge[goalID] then
		return {
			start = startPoint,
			goal = goalPoint,
			steps = {},
			totalSeconds = 0,
			allMeasured = false,
			reachable = false,
		}
	end

	local rev, cur = {}, goalID
	while cur ~= startID do
		local link = prevEdge[cur]
		rev[#rev + 1] = link.edge
		cur = link.from
	end
	local steps, totalSeconds, allMeasured = {}, 0, true
	for i = #rev, 1, -1 do
		local edge = rev[i]
		edge.label = StepLabel(edge)
		steps[#steps + 1] = edge
		totalSeconds = totalSeconds + edge.seconds
		if not edge.measured and edge.kind ~= "walk" then
			allMeasured = false
		elseif edge.kind == "walk" and (edge.distanceYards or 0) > SKIP_TRIVIAL_WALK_YARDS then
			allMeasured = false
		end
	end

	return {
		start = startPoint,
		goal = goalPoint,
		steps = steps,
		totalSeconds = totalSeconds,
		allMeasured = allMeasured,
		reachable = true,
	}
end

---------------------------------------------------------------------------
-- Live route state, waypoint & guidance integration
---------------------------------------------------------------------------
local function TargetSignature(goal)
	if not goal then
		return nil
	end
	return ("%d:%.4f:%.4f:%s"):format(goal.mapID or 0, goal.x or 0, goal.y or 0, goal.name or "")
end

function P.Invalidate()
	P.activeRoute = nil
	P.lastCalcAt = nil
	P.lastPlayerPt = nil
	wipe(P.rectCache)
	if P.RefreshUI then
		P.RefreshUI()
	end
end

function RoutePlanner.OnWaypointChanged()
	local waypoint = ns:GetModule("Waypoint")
	local goal = waypoint and waypoint.Target and waypoint.Target()
	local sig = TargetSignature(goal)
	if sig ~= P.lastWaypointSig then
		P.lastWaypointSig = sig
		P.panelClosedForTarget = false
	end
	P.Invalidate()
end

function P.GetActiveRoute(forceRecalc)
	if not (RoutePlanner.db and RoutePlanner.db.enabled) then
		return nil
	end
	local waypoint = ns:GetModule("Waypoint")
	local target = waypoint and waypoint.Target and waypoint.Target()
	if not target then
		P.activeRoute = nil
		return nil
	end
	local sig = TargetSignature(target)
	if sig ~= P.lastWaypointSig then
		P.lastWaypointSig = sig
		P.panelClosedForTarget = false
		P.activeRoute = nil
	end
	local now = GetTime and ns.Number(GetTime(), 0) or 0
	if not forceRecalc and P.activeRoute and P.lastCalcAt and (now - P.lastCalcAt) < RECALC_INTERVAL then
		return P.activeRoute
	end
	local player = P.PlayerPoint()
	if not player then
		return P.activeRoute
	end
	if not forceRecalc and P.activeRoute and P.lastPlayerPt and P.lastPlayerPt.mapID == player.mapID then
		local moved = WorldDistance(P.lastPlayerPt, player)
		if moved and moved < RECALC_DISTANCE_YARDS then
			P.lastCalcAt = now
			return P.activeRoute
		end
	end
	local goalPoint = MakePoint(target.mapID, target.x, target.y, target.name)
	if not goalPoint then
		return nil
	end
	P.activeRoute = RoutePlanner.ComputeRoute(player, goalPoint)
	P.lastCalcAt = now
	P.lastPlayerPt = player
	return P.activeRoute
end
RoutePlanner.GetActiveRoute = P.GetActiveRoute

-- Index of the step the player should act on right now (skips tiny initial walks to a hub).
function P.ActiveStepIndex(route)
	if not (route and route.reachable and route.steps and #route.steps > 0) then
		return nil
	end
	local first = route.steps[1]
	if #route.steps > 1 and first.kind == "walk" and (first.distanceYards or 0) <= SKIP_TRIVIAL_WALK_YARDS then
		return 2
	end
	return 1
end

function RoutePlanner.GetActiveStep()
	local route = P.GetActiveRoute()
	local idx = P.ActiveStepIndex(route)
	return idx and route.steps[idx] or nil, idx, route
end

-- Returns an intermediate guidance target { mapID, x, y, name, isRouteStep = true } when
-- step-by-step guidance is enabled and the next step leads to a hub rather than the final goal.
function RoutePlanner.GetGuidanceTarget()
	if not (RoutePlanner.db and RoutePlanner.db.enabled and RoutePlanner.db.guideSteps) then
		return nil
	end
	local step, _, route = RoutePlanner.GetActiveStep()
	if not (step and route and #route.steps > 1) then
		return nil
	end
	if step.kind == "walk" and step.to then
		return {
			mapID = step.to.mapID,
			x = step.to.x,
			y = step.to.y,
			name = step.to.name,
			isRouteStep = true,
			step = step,
			route = route,
		}
	elseif (step.kind == "flight" or step.kind == "transport") and step.from then
		-- At the flight master or dock: keep pointing gently at the departure point until boarded.
		return {
			mapID = step.from.mapID,
			x = step.from.x,
			y = step.from.y,
			name = step.from.name,
			isRouteStep = true,
			step = step,
			route = route,
		}
	end
	return nil
end

function RoutePlanner.IsGuidingIntermediateStep()
	return RoutePlanner.GetGuidanceTarget() ~= nil
end

function RoutePlanner.GetArrowLabel()
	if not (RoutePlanner.db and RoutePlanner.db.enabled) then
		return nil
	end
	local route = P.GetActiveRoute()
	if not route then
		return nil
	end
	if not route.reachable then
		return L.ROUTE_UNREACHABLE
	end
	local step, idx = RoutePlanner.GetActiveStep()
	local eta = P.FormatDuration(route.totalSeconds, not route.allMeasured)
	if not step or #route.steps <= 1 then
		return eta
	end
	return L.ROUTE_ARROW_SUMMARY:format(idx, #route.steps, step.label, eta)
end

function RoutePlanner.AddTooltipLines(tooltip)
	if not (tooltip and RoutePlanner.db and RoutePlanner.db.enabled) then
		return
	end
	local route = P.GetActiveRoute()
	if not route then
		return
	end
	tooltip:AddLine(" ")
	if not route.reachable then
		tooltip:AddLine(L.ROUTE_UNREACHABLE, 1, 0.4, 0.4)
		return
	end
	tooltip:AddDoubleLine(L.ROUTE_TITLE, P.FormatDuration(route.totalSeconds, not route.allMeasured),
		1, 0.82, 0, 1, 1, 1)
	local activeIdx = P.ActiveStepIndex(route)
	for i, step in ipairs(route.steps) do
		local color = i == activeIdx and HIGHLIGHT_FONT_COLOR or NORMAL_FONT_COLOR
		local timeText = P.FormatDuration(step.seconds, not step.measured)
		tooltip:AddDoubleLine(("%d. %s"):format(i, step.label), timeText,
			color.r, color.g, color.b, 0.85, 0.85, 0.85)
	end
end

---------------------------------------------------------------------------
-- Slash command & lifecycle
---------------------------------------------------------------------------
function RoutePlanner.Command(msg)
	local tail = strtrim(msg:gsub("^%S+%s*", ""))
	if tail == "pick" or tail == "ziel" then
		if not (WorldMapFrame and WorldMapFrame:IsShown()) then
			ns.PrintAlways(L.ROUTE_OPEN_MAP_HINT)
			return
		end
		if P.StartMapPick then
			P.StartMapPick()
		end
		return
	elseif tail == "panel" or tail == "fenster" then
		if not (WorldMapFrame and WorldMapFrame:IsShown()) then
			ns.PrintAlways(L.ROUTE_OPEN_MAP_HINT)
			return
		end
		if P.ToggleMapPanel then
			P.ToggleMapPanel(true)
		end
		return
	elseif tail == "clear" or tail == "löschen" then
		local waypoint = ns:GetModule("Waypoint")
		if waypoint and waypoint.Clear then
			waypoint.Clear()
		end
		ns.PrintAlways(L.WAYPOINT_CLEARED)
		return
	end
	local route = P.GetActiveRoute(true)
	if not route then
		ns.PrintAlways(L.ROUTE_NO_TARGET)
		return
	end
	if not route.reachable then
		ns.PrintAlways(L.ROUTE_UNREACHABLE)
		return
	end
	ns.PrintAlways(L.ROUTE_CHAT_SUMMARY, route.goal.name or "?", P.FormatDuration(route.totalSeconds, not route.allMeasured))
	for i, step in ipairs(route.steps) do
		ns.PrintAlways("  %d. %s (%s)", i, step.label, P.FormatDuration(step.seconds, not step.measured))
	end
end

local function OnZoneOrBind(_, event)
	P.RecordBindIfMatching(event == "HEARTHSTONE_BOUND")
	P.Invalidate()
end

local lastTeleportSig
local function OnCooldownUpdate()
	local waypoint = ns:GetModule("Waypoint")
	if not (waypoint and waypoint.Target and waypoint.Target()) then
		lastTeleportSig = nil
		return
	end
	local sig = P.TeleportReadySignature and P.TeleportReadySignature() or ""
	if sig ~= lastTeleportSig then
		lastTeleportSig = sig
		P.Invalidate()
	end
end

function RoutePlanner:Apply()
	local enabled = self.db.enabled and true or false
	self:ToggleEvent("HEARTHSTONE_BOUND", enabled, OnZoneOrBind)
	self:ToggleEvent("PLAYER_ENTERING_WORLD", enabled, OnZoneOrBind)
	self:ToggleEvent("ZONE_CHANGED", enabled, OnZoneOrBind)
	self:ToggleEvent("ZONE_CHANGED_INDOORS", enabled, OnZoneOrBind)
	self:ToggleEvent("ZONE_CHANGED_NEW_AREA", enabled, OnZoneOrBind)
	self:ToggleEvent("TAXIMAP_OPENED", enabled, function()
		P.RecordTaxiMap()
	end)
	self:ToggleEvent("TAXI_NODE_STATUS_CHANGED", enabled, function()
		P.taxiMapScanned = false
		P.Invalidate()
	end)
	self:ToggleEvent("SPELL_UPDATE_COOLDOWN", enabled, OnCooldownUpdate)
	self:ToggleEvent("BAG_UPDATE_DELAYED", enabled, P.Invalidate)
	self:ToggleEvent("PLAYER_CONTROL_GAINED", enabled, P.Invalidate)
	self:ToggleEvent("PLAYER_MOUNT_DISPLAY_CHANGED", enabled, P.Invalidate)
	if P.RefreshUI then
		P.RefreshUI()
	end
end

function RoutePlanner:OnLogin()
	P.RecordBindIfMatching(false)
	self:Apply()
	if P.SetupUI then
		P.SetupUI()
	end
end

function RoutePlanner:OnOptionChanged()
	P.taxiMapScanned = false
	P.Invalidate()
	self:Apply()
	local waypoint = ns:GetModule("Waypoint")
	if waypoint and waypoint.Refresh then
		waypoint.Refresh()
	end
end

RoutePlanner.options = {
	{ key = "enabled", type = "toggle", name = L.ROUTE_ENABLE, desc = L.ROUTE_ENABLE_DESC, new = true },
	{ key = "mapPanel", type = "toggle", name = L.ROUTE_MAP_PANEL, desc = L.ROUTE_MAP_PANEL_DESC, parent = "enabled", new = true },
	{ key = "mapOverlay", type = "toggle", name = L.ROUTE_MAP_OVERLAY, desc = L.ROUTE_MAP_OVERLAY_DESC, parent = "enabled", new = true },
	{ key = "hud", type = "toggle", name = L.ROUTE_HUD, desc = L.ROUTE_HUD_DESC, parent = "enabled", new = true },
	{ key = "guideSteps", type = "toggle", name = L.ROUTE_GUIDE_STEPS, desc = L.ROUTE_GUIDE_STEPS_DESC, parent = "enabled", new = true },
	{ key = "onlyKnownFlights", type = "toggle", name = L.ROUTE_KNOWN_FLIGHTS, desc = L.ROUTE_KNOWN_FLIGHTS_DESC, parent = "enabled", new = true },
	{ key = "useTeleports", type = "toggle", name = L.ROUTE_USE_TELEPORTS, desc = L.ROUTE_USE_TELEPORTS_DESC, parent = "enabled", new = true },
	{ key = "useTransports", type = "toggle", name = L.ROUTE_USE_TRANSPORTS, desc = L.ROUTE_USE_TRANSPORTS_DESC, parent = "enabled", new = true },
}
