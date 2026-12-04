-- The world map paints flight points from the character's current taxi-node data.
do
	local zoneID, cityID, continentID = 1429, 1453, 1415
	local db = { flightPoints = true, flightPointDiscoveryColors = ns:GetModule("WorldMap").defaults.flightPointDiscoveryColors }
	local canvas, worldMap = NewFrame("Frame"), NewFrame("Frame")
	worldMap.GetCanvas = function() return canvas end
	worldMap.GetCanvasScale = function() return 1 end
	local activeMap = zoneID
	worldMap.GetMapID = function() return activeMap end
	local events, reads = {}, {}
	local maps = {
		[zoneID] = { mapType = 3, parentMapID = continentID },
		[cityID] = { mapType = 4, parentMapID = zoneID },
		[continentID] = { mapType = 2, parentMapID = 0 },
	}
	local newFlight = { nodeID = 5, isUndiscovered = true }
	local secret = {}
	local taxi = {
		[zoneID] = { { nodeID = 4, isUndiscovered = false }, newFlight, { nodeID = 6, isUndiscovered = secret }, secret },
		[continentID] = { { nodeID = 2, isUndiscovered = false } },
	}
	local fixture = setmetatable({
		GetModule = function() return { db = db } end,
		QuestieDB = { Get = function() end },
		MapQuestCalendar = { MarkDrawn = function() end },
		Measured = function(_, fn) return fn end,
		After = function(_, _, fn) fn() end,
		Secret = function(value) return value == secret end,
		Points = { flights = {
			[2] = { "Stormwind", cityID, 30, 40, "A" },
			[4] = { "Known", zoneID, 30, 40, "A" },
			[5] = { "Undiscovered", zoneID, 50, 60, "N" },
			[6] = { "Missing status", zoneID, 70, 80, "A" },
			[7] = { "Other faction", zoneID, 80, 90, "H" },
		} },
	}, { __index = ns })
	local env = setmetatable({
		WorldMapFrame = worldMap,
		UnitFactionGroup = function() return "Alliance" end,
		GetLocale = function() return "enUS" end,
		Enum = { UIMapType = { Continent = 2, City = 4 } },
		C_Map = {
			GetMapInfo = function(id) return maps[id] end,
			GetMapChildrenInfo = function() return { { mapID = zoneID }, { mapID = cityID } } end,
			GetMapRectOnMap = function() return 0.1, 0.9, 0.2, 0.8 end,
			GetWorldPosFromMapPos = function(_, pos) return 0, pos end,
			GetMapPosFromWorldPos = function(_, pos, id) return id, pos end,
		},
		CreateVector2D = function(x, y) return { GetXY = function() return x, y end } end,
		C_TaxiMap = { GetTaxiNodesForMap = function(id)
			reads[id] = (reads[id] or 0) + 1
			return taxi[id]
		end },
		CreateFrame = function(kind, _, parent)
			local frame = NewFrame(kind)
			frame.RegisterEvent = function(self, event) events[event] = self end
			if parent then
				frame.CreateTexture = function()
					local texture = NewFrame("Texture")
					texture.SetDesaturated = function(self, value) self.desaturated = value end
					return texture
				end
			end
			return frame
		end,
	}, { __index = _G })
	for _, suffix in ipairs({ "", "Sources", "Frames" }) do
		local chunk = assert(loadfile(root .. "/Modules/MapSymbols" .. suffix .. ".lua"))
		setfenv(chunk, env)
		chunk("ForeverPlus", fixture)
	end
	local symbols, private = fixture.MapSymbols, fixture.MapSymbolsPrivate
	local function Marker(id)
		for i = 1, private.used do
			local frame = private.frames[i]
			if frame.symbol.data.nodeID == id then return frame end
		end
	end
	local function Paint(id)
		return assert(Marker(id), "missing flight marker " .. id).Icon.vertexColor
	end
	symbols.Setup()
	symbols.Refresh()
	assert(Paint(4)[2] > Paint(4)[1] and Marker(4).Icon.desaturated, "discovered flight point is green")
	assert(Paint(5)[1] > Paint(5)[2], "undiscovered flight point is red")
	assert(Marker(6).symbol.color == nil and not Marker(7), "unknown status preserves the atlas, and faction filtering still applies")
	assert(Paint(2)[2] > Paint(2)[1] and reads[zoneID] == 1 and reads[cityID] == 1 and reads[continentID] == 1,
		"a projected city marker uses its parent data, with one API call per queried map")
	newFlight.isUndiscovered = false
	local changed = "TAXI_NODE_STATUS_CHANGED"
	events[changed]:GetScript("OnEvent")(events[changed], changed)
	assert(Paint(5)[2] > Paint(5)[1], "a newly discovered flight point turns green while the map is open")
	activeMap = continentID
	symbols.Refresh()
	assert(Paint(4)[2] > Paint(4)[1] and Paint(2)[2] > Paint(2)[1], "continent markers use both continent and zone data")
	db.flightPointDiscoveryColors = false
	local readsBefore = reads[zoneID]
	symbols.Refresh()
	assert(Paint(4)[1] == 1 and Paint(4)[2] == 1 and not Marker(4).Icon.desaturated and reads[zoneID] == readsBefore,
		"turning off colors resets the pooled icon and skips taxi data reads")
	db.flightPoints = false
	symbols.Refresh()
	assert(private.used == 0, "the flight-point filter still hides every marker")
	print("flight point discovery colors OK")
end
