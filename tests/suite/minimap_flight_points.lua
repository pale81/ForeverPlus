-- Exercise the minimap's real refresh and update handlers with the shipped Rut'theran point.
do
	local mapID, continentID = 1438, 1414
	local px, py, radius, rotate, filtered, scale = 0.574, 0.94, 100, false, false, 1
	local node = { nodeID = 27, isUndiscovered = true }
	local db = { flightPointDiscoveryColors = ns:GetModule("Minimap").defaults.flightPointDiscoveryColors }
	local minimap, holder, icon = NewFrame("Minimap")
	minimap.w, minimap.h = 200, 200
	local events, reads, icons = {}, 0, 0
	local function Vector(x, y) return { GetXY = function() return x, y end } end
	local fixture = setmetatable({
		GetModule = function() return { db = db } end,
		MinimapPrivate = { SymbolScale = function() return scale end },
		Points = { flights = {
			[27] = ns.Points.flights[27],
			[99] = { "Opposing faction", mapID, 58.4, 94, "H" },
		} },
	}, { __index = ns })
	local env = setmetatable({
		Enum = { MinimapTrackingFilter = { TaxiNode = 8 } },
		Minimap = minimap,
		C_Minimap = {
			GetViewRadius = function() return radius end,
			IsFilteredOut = function(filter)
				assert(filter == 8, "only native flight master tracking is read")
				return filtered
			end,
		},
		C_Map = {
			GetBestMapForUnit = function() return mapID end,
			GetPlayerMapPosition = function() return px and Vector(px, py) end,
			GetMapInfo = function(id) return { parentMapID = id == mapID and continentID or 0 } end,
			GetWorldPosFromMapPos = function(_, position)
				local x, y = position:GetXY()
				return 1, Vector(-y * 1000, -x * 1000)
			end,
		},
		C_TaxiMap = { GetTaxiNodesForMap = function(id)
			reads = reads + 1
			return id == continentID and { node, { nodeID = 99, isUndiscovered = true } } or {}
		end },
		CreateVector2D = Vector,
		GetCVarBool = function() return rotate end,
		GetPlayerFacing = function() return math.pi / 2 end,
		UnitFactionGroup = function() return "Alliance" end,
		CreateFrame = function(kind, _, parent)
			assert(parent == minimap, "overlay uses an independent minimap child")
			holder = NewFrame(kind)
			holder.RegisterEvent = function(_, event) events[event] = true end
			holder.UnregisterEvent = function(_, event) events[event] = nil end
			holder.CreateTexture = function()
				icons = icons + 1
				icon = NewFrame("Texture")
				icon.SetSize = function(self, w, h) self.w, self.h = w, h end
				icon.SetPoint = function(self, _, _, _, x, y) self.x, self.y = x, y end
				return icon
			end
			return holder
		end,
	}, { __index = _G })
	for _, name in ipairs({ "MapFlightPoints", "MinimapFlightPoints" }) do
		local chunk = assert(loadfile(root .. "/Modules/" .. name .. ".lua"))
		setfenv(chunk, env)
		chunk("ForeverPlus", fixture)
	end
	local apply = fixture.MinimapPrivate.ApplyFlightPoints
	local function Fire(event)
		assert(events[event], "registered event " .. event)
		holder:GetScript("OnEvent")(holder, event)
	end
	local function Tick() holder:GetScript("OnUpdate")(holder, 0.2) end
	apply()
	assert(icons == 1 and icon:IsShown() and icon.vertexColor[1] > icon.vertexColor[2] and math.abs(icon.x - 10) < 1e-6,
		"an undiscovered allied node is red, aligned on the minimap, and uses its parent map status")
	rotate, radius = true, 50
	Fire("MINIMAP_UPDATE_ZOOM")
	assert(math.abs(icon.x) < 1e-6 and math.abs(icon.y + 20) < 1e-6 and reads == 2, "rotation and zoom move the overlay without reading taxi data again")
	node.isUndiscovered = false
	Fire("TAXI_NODE_STATUS_CHANGED")
	assert(icon.vertexColor[2] > icon.vertexColor[1], "unlocking immediately turns the nearby icon green")
	px = 0.2
	Tick()
	assert(not icon:IsShown(), "the icon disappears outside minimap range")
	px = nil
	Tick()
	assert(not icon:IsShown(), "an unavailable player position produces no overlay")
	px, filtered = 0.574, true
	Fire("MINIMAP_UPDATE_TRACKING")
	assert(not holder:IsShown(), "the overlay follows Blizzard's tracking filter")
	filtered, scale = false, 1.5
	apply()
	assert(holder:IsShown() and icon:IsShown() and icon:GetWidth() == 24, "the active overlay follows the symbol scale")
	db.flightPointDiscoveryColors = false
	apply()
	assert(not holder:IsShown() and next(events) == nil, "turning off minimap colors hides the overlay and removes its events")
	node.isUndiscovered = nil
	db.flightPointDiscoveryColors = true
	apply()
	assert(not icon:IsShown() and icons == 1, "an unknown status leaves the native icon without a stale tint")
	print("minimap flight point discovery colors OK")
end
