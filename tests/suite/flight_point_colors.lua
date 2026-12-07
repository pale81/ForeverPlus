-- The world map paints flight points from the character's current taxi-node data.
do
	local zoneID, cityID, continentID, teldrassil = 1429, 1453, 1415, 1438
	local db = { flightPoints = true, flightPointDiscoveryColors = ns:GetModule("WorldMap").defaults.flightPointDiscoveryColors }
	local canvas, worldMap = NewFrame("Frame"), NewFrame("Frame")
	canvas.w, canvas.h = 800, 500
	worldMap.GetCanvas = function() return canvas end
	worldMap.GetCanvasScale = function() return 1 end
	local activeMap = zoneID
	worldMap.GetMapID = function() return activeMap end
	local events, reads = {}, {}
	local clock, pending = 0, nil
	local holdRefresh, refreshCallback
	local playerX, playerY = 0.584, 0.94
	local maps = {
		[zoneID] = { mapType = 3, parentMapID = continentID },
		[cityID] = { mapType = 4, parentMapID = zoneID },
		[continentID] = { mapType = 2, parentMapID = 0 },
		[teldrassil] = { mapType = 3, parentMapID = 1414 },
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
		After = function(_, _, fn)
			if holdRefresh then refreshCallback = fn else fn() end
		end,
		RunSliced = function(_, count, visit, done)
			local ticker = { index = 1, Cancel = function(self) self.cancelled = true end }
			ticker.step = function()
				if ticker.cancelled then return end
				visit(ticker.index)
				ticker.index = ticker.index + 1
				if not ticker.cancelled and ticker.index > count then
					ticker:Cancel()
					done()
				end
			end
			pending = ticker
			return ticker
		end,
		Secret = function(value) return value == secret end,
		Points = { flights = {
			[2] = { "Stormwind", cityID, 30, 40, "A" },
			[4] = { "Known", zoneID, 30, 40, "A" },
			[5] = { "Undiscovered", zoneID, 50, 60, "N" },
			[6] = { "Missing status", zoneID, 70, 80, "A" },
			[7] = { "Other faction", zoneID, 80, 90, "H" },
			[27] = ns.Points.flights[27],
		} },
	}, { __index = ns })
	local env = setmetatable({
		WorldMapFrame = worldMap,
		debugprofilestop = function() return clock end,
		UnitFactionGroup = function() return "Alliance" end,
		GetLocale = function() return "enUS" end,
		Enum = { UIMapType = { Continent = 2, City = 4 } },
		C_Map = {
			GetPlayerMapPosition = function(id)
				if id == teldrassil then return { GetXY = function() return playerX, playerY end } end
			end,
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
	for _, name in ipairs({ "MapFlightPoints", "MapSymbols", "MapSymbolsSources", "MapSymbolsFrames" }) do
		local chunk = assert(loadfile(root .. "/Modules/" .. name .. ".lua"))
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
	activeMap = teldrassil
	symbols.Refresh()
	local village = assert(Marker(27), "Rut'theran is drawn at its shipped position")
	assert(math.abs(village.x - 0.584) < 1e-6 and math.abs(village.y - 0.94) < 1e-6 and village.flightOffset >= 24,
		"Rut'theran stays visible when the player stands at the flight master")
	playerX = 0.7
	private.layer:GetScript("OnUpdate")(private.layer, 0.2)
	assert(village.flightOffset == 0, "the marker returns to its exact position when the player leaves")
	db.flightPoints = false
	symbols.Refresh()
	assert(private.used == 0 and not private.layer:GetScript("OnUpdate"), "the flight-point filter hides markers and stops updates")
	local firstCalls, secondCalls = 0, 0
	symbols.AddSource(function(_, add)
		firstCalls = firstCalls + 1
		clock = clock + 1
		add(0.3, 0.3, { kind = "test", atlas = "QuestTurnin", size = 20 })
	end)
	symbols.AddSource(function()
		secondCalls = secondCalls + 1
	end)
	symbols.Refresh()
	assert(firstCalls == 1 and secondCalls == 0 and private.used == 0, "expensive collection defers later sources and rendering")
	activeMap = zoneID
	pending.step()
	assert(pending.cancelled and secondCalls == 0, "the old map stops collecting before the new map starts drawing")
	symbols.Refresh()
	pending.step()
	assert(secondCalls == 1 and private.used == 0, "the next source completes before rendering is queued")
	pending.step()
	assert(private.used == 1, "deferred drawing yields the same marker on the new map")
	symbols.Refresh()
	holdRefresh = true
	local questLogUpdate = events.QUEST_LOG_UPDATE
	questLogUpdate:GetScript("OnEvent")(questLogUpdate, "QUEST_LOG_UPDATE")
	assert(pending.cancelled and refreshCallback, "a same-map update cancels the old slices before the delayed refresh")
	refreshCallback()
	pending.step()
	pending.step()
	assert(private.used == 1, "the delayed refresh draws the current symbols")
	print("flight point discovery colors OK")
end
