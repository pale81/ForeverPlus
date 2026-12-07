-- Blizzard draws flight-master tracking blips internally. Own textures add discovery colors at their positions.
local _, ns = ...
local P = ns.MinimapPrivate
local module = ns:GetModule("Minimap")
local Flights = ns.MapFlightPoints
local ICON_SIZE, POSITION_INTERVAL = 16, 0.1
local holder, points
local byMap = {}
local mapID, lastView

local function WorldPosition(uiMapID, position)
	if ns.Secret(position) or not position then return end
	local continent, world = C_Map.GetWorldPosFromMapPos(uiMapID, position)
	if ns.Secret(world) or not world then return end
	local north, west = world:GetXY()
	return ns.Number(continent), ns.Number(north), ns.Number(west)
end

local function BuildPoints()
	local faction = UnitFactionGroup("player")
	local team = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
	points = {}
	for nodeID, flight in pairs(ns.Points.flights) do
		if flight[5] == "N" or flight[5] == team then
			local continent, north, west = WorldPosition(flight[2], CreateVector2D(flight[3] / 100, flight[4] / 100))
			if continent and north and west then
				points[#points + 1] = { nodeID = nodeID, mapID = flight[2], continent = continent,
					north = north, west = west, atlas = Flights.atlas[flight[5]] }
			end
		end
	end
end

local function Position()
	local uiMapID = ns.Number(C_Map.GetBestMapForUnit("player"))
	if uiMapID ~= mapID then
		mapID = uiMapID
		wipe(byMap)
		lastView = nil
	end
	local continent, north, west
	if mapID then
		continent, north, west = WorldPosition(mapID, C_Map.GetPlayerMapPosition(mapID, "player"))
	end
	local radius = ns.Number(C_Minimap.GetViewRadius(), 0)
	local width, height = Minimap:GetSize()
	local facing = GetCVarBool("rotateMinimap") and ns.Number(GetPlayerFacing(), 0) or 0
	local view = lastView
	if view and continent == view.continent and north == view.north and west == view.west and radius == view.radius
		and facing == view.facing and width == view.width and height == view.height then return end
	lastView = { continent = continent, north = north, west = west, radius = radius, facing = facing, width = width, height = height }
	local scale = P.SymbolScale()
	local sin, cos = math.sin(facing), math.cos(facing)
	for _, point in ipairs(points) do
		local x, y, color
		if continent and north and west and radius > 0 and point.continent == continent then
			x, y = west - point.west, point.north - north
			if x * x + y * y <= radius * radius then
				color = Flights.Color(point.nodeID, mapID, point.mapID, byMap)
			end
		end
		if color then
			local icon = point.icon
			if not icon then
				icon = holder:CreateTexture(nil, "ARTWORK")
				icon:SetAtlas(point.atlas)
				icon:SetDesaturated(true)
				point.icon = icon
			end
			icon:SetSize(ICON_SIZE * scale, ICON_SIZE * scale)
			icon:SetVertexColor(unpack(color))
			icon:SetPoint("CENTER", holder, "CENTER", (x * cos + y * sin) / radius * width / 2,
				(-x * sin + y * cos) / radius * height / 2)
			icon:Show()
		elseif point.icon then
			point.icon:Hide()
		end
	end
end

local function Refresh(_, event)
	if event == "TAXI_NODE_STATUS_CHANGED" or event == "PLAYER_ENTERING_WORLD" then wipe(byMap) end
	lastView = nil
	local filtered = C_Minimap.IsFilteredOut(Enum.MinimapTrackingFilter.TaxiNode)
	holder:SetShown(module.db.flightPointDiscoveryColors and not ns.Secret(filtered) and filtered == false)
	if holder:IsVisible() then
		if not points then BuildPoints() end
		Position()
	end
end

function P.ApplyFlightPoints()
	if not holder then
		if not (type(C_Minimap.IsFilteredOut) == "function" and C_Minimap.GetViewRadius and Enum.MinimapTrackingFilter
			and Enum.MinimapTrackingFilter.TaxiNode and ns.Points) then return end
		holder = CreateFrame("Frame", nil, Minimap)
		holder:SetAllPoints()
		holder:SetFrameLevel(Minimap:GetFrameLevel() + 1)
		holder:SetScript("OnEvent", ns.Measured("Minimap: flight point refresh", Refresh))
		local elapsed = 0
		ns.SetUpdate(holder, "Minimap: flight point positions", function(_, dt)
			elapsed = elapsed + dt
			if elapsed >= POSITION_INTERVAL then
				elapsed = 0
				if not points then BuildPoints() end
				Position()
			end
		end)
	end
	for _, event in ipairs({ "MINIMAP_UPDATE_TRACKING", "MINIMAP_UPDATE_ZOOM", "TAXI_NODE_STATUS_CHANGED", "PLAYER_ENTERING_WORLD" }) do
		if module.db.flightPointDiscoveryColors then holder:RegisterEvent(event) else holder:UnregisterEvent(event) end
	end
	-- Discovery can change while the option is off.
	wipe(byMap)
	Refresh()
end
