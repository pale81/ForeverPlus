-- Flight map ready quest turn-in badges, tooltips, popup counts, and map menu
local function TestFlightTurnIns()
	local flight = ns:GetModule("Flight")
	local turnIns = ns.FlightTurnIns
	assert(flight and turnIns, "Flight and FlightTurnIns loaded")
	assert(flight.db.questTurnIns == true, "questTurnIns defaults to true")

	local hasNewOpt = false
	for _, opt in ipairs(flight.options or {}) do
		if opt.key == "questTurnIns" then
			hasNewOpt = opt.new == true
		end
	end
	assert(hasNewOpt, "questTurnIns option marked new = true")

	-- Save globals and state
	local saved = {
		enabled = flight.db.enabled,
		routePopup = flight.db.routePopup,
		questTurnIns = flight.db.questTurnIns,
		NumTaxiNodes = NumTaxiNodes,
		TaxiNodeGetType = TaxiNodeGetType,
		TaxiNodeName = TaxiNodeName,
		TaxiNodeCost = TaxiNodeCost,
		GetTaxiMapID = GetTaxiMapID,
		C_TaxiMap = C_TaxiMap,
		C_QuestLog = C_QuestLog,
		C_Map = C_Map,
		C_Texture = C_Texture,
		CreateAtlasMarkup = CreateAtlasMarkup,
		CreateVector2D = CreateVector2D,
		UnitFactionGroup = UnitFactionGroup,
		IsQuestReady = ns.IsQuestReady,
		QuestCalendar = ns.QuestCalendar,
		NUM_TAXI_BUTTONS = _G.NUM_TAXI_BUTTONS,
		TaxiButton1 = _G.TaxiButton1,
		TaxiButton2 = _G.TaxiButton2,
		TaxiButton3 = _G.TaxiButton3,
		TaxiFrame = TaxiFrame,
		FlightMapFrame = FlightMapFrame,
		GameTooltipAddLine = GameTooltip.AddLine,
		GameTooltipShow = GameTooltip.Show,
		MenuUtil = MenuUtil,
		Secret = ns.Secret,
	}

	local function Restore()
		flight.db.enabled = saved.enabled
		flight.db.routePopup = saved.routePopup
		flight.db.questTurnIns = saved.questTurnIns
		NumTaxiNodes = saved.NumTaxiNodes
		TaxiNodeGetType = saved.TaxiNodeGetType
		TaxiNodeName = saved.TaxiNodeName
		TaxiNodeCost = saved.TaxiNodeCost
		GetTaxiMapID = saved.GetTaxiMapID
		C_TaxiMap = saved.C_TaxiMap
		C_QuestLog = saved.C_QuestLog
		C_Map = saved.C_Map
		C_Texture = saved.C_Texture
		CreateAtlasMarkup = saved.CreateAtlasMarkup
		CreateVector2D = saved.CreateVector2D
		UnitFactionGroup = saved.UnitFactionGroup
		ns.IsQuestReady = saved.IsQuestReady
		ns.QuestCalendar = saved.QuestCalendar
		_G.NUM_TAXI_BUTTONS = saved.NUM_TAXI_BUTTONS
		_G.TaxiButton1 = saved.TaxiButton1
		_G.TaxiButton2 = saved.TaxiButton2
		_G.TaxiButton3 = saved.TaxiButton3
		TaxiFrame = saved.TaxiFrame
		FlightMapFrame = saved.FlightMapFrame
		GameTooltip.AddLine = saved.GameTooltipAddLine
		GameTooltip.Show = saved.GameTooltipShow
		MenuUtil = saved.MenuUtil
		ns.Secret = saved.Secret
		turnIns.ClearFlightMapBadges()
		turnIns.ResetCache()
	end

	local ok, err = pcall(function()
		flight.db.enabled = true
		flight.db.routePopup = true
		flight.db.questTurnIns = true
		turnIns.ResetCache()

		local atlasAvailable = true
		C_Texture = {
			GetAtlasInfo = function(name)
				if atlasAvailable and (name == "QuestTurnin" or name == "ui-questtrackerbutton-filter" or name == "ui-questtrackerbutton-yellow-highlight") then
					return { width = 16, height = 16 }
				end
			end,
		}
		CreateAtlasMarkup = function(name, w, h)
			return ("|A:%s:%d:%d|a"):format(name, w or 0, h or 0)
		end
		CreateVector2D = function(x, y)
			return { GetXY = function() return x, y end }
		end
		UnitFactionGroup = function() return "Alliance" end
		ns.QuestCalendar = nil

		-- Open Eastern Kingdoms taxi map: Stormwind (CURRENT), Sentinel Hill (REACHABLE), Lakeshire (REACHABLE)
		local nodes = {
			{ name = "Stormwind, Elwynn", kind = "CURRENT", cost = 0, nodeID = 2 },
			{ name = "Sentinel Hill, Westfall", kind = "REACHABLE", cost = 50, nodeID = 4 },
			{ name = "Lakeshire, Redridge", kind = "REACHABLE", cost = 100, nodeID = 5 },
		}
		NumTaxiNodes = function() return #nodes end
		TaxiNodeGetType = function(i) return nodes[i] and nodes[i].kind or "NONE" end
		TaxiNodeName = function(i) return nodes[i] and nodes[i].name end
		TaxiNodeCost = function(i) return nodes[i] and nodes[i].cost or 0 end
		GetTaxiMapID = function() return 1415 end
		C_TaxiMap = {
			GetAllTaxiNodes = function()
				local out = {}
				for i, n in ipairs(nodes) do
					out[i] = { slotIndex = i, nodeID = n.nodeID, name = n.name }
				end
				return out
			end,
		}

		local mapInfos = {
			[1415] = { mapID = 1415, name = "Eastern Kingdoms", mapType = Enum.UIMapType.Continent, parentMapID = 947 },
			[1453] = { mapID = 1453, name = "Stormwind City", mapType = Enum.UIMapType.City, parentMapID = 1415 },
			[1429] = { mapID = 1429, name = "Elwynn Forest", mapType = Enum.UIMapType.Zone, parentMapID = 1415 },
			[1436] = { mapID = 1436, name = "Westfall", mapType = Enum.UIMapType.Zone, parentMapID = 1415 },
			[1433] = { mapID = 1433, name = "Redridge Mountains", mapType = Enum.UIMapType.Zone, parentMapID = 1415 },
			[1434] = { mapID = 1434, name = "Stranglethorn Vale", mapType = Enum.UIMapType.Zone, parentMapID = 1415 },
			[1414] = { mapID = 1414, name = "Kalimdor", mapType = Enum.UIMapType.Continent, parentMapID = 947 },
			[1413] = { mapID = 1413, name = "The Barrens", mapType = Enum.UIMapType.Zone, parentMapID = 1414 },
		}
		local areaNames = {
			[1519] = "Sturmwind",
			[108] = "Späherkuppe",
			[69] = "Seenhain",
		}
		-- World coordinates for exact nearest-flight-point resolution
		local worldLookup = {
			[1453] = { 0, 1000, 1000 }, -- Stormwind
			[1429] = { 0, 1020, 1010 }, -- Elwynn (Goldshire -> closest to Stormwind)
			[1436] = { 0, 2000, 1000 }, -- Westfall -> closest to Sentinel Hill
			[1433] = { 0, 3000, 1000 }, -- Redridge -> closest to Lakeshire
			[1434] = { 0, 5000, 5000 }, -- Stranglethorn (Booty Bay, NOT on open map)
			[1413] = { 1, 1000, 1000 }, -- Barrens (other continent)
		}
		local useWorldPos = true
		C_Map = {
			GetMapInfo = function(id) return mapInfos[id] end,
			GetAreaInfo = function(id) return areaNames[id] end,
			GetWorldPosFromMapPos = function(mapID, vec)
				if not useWorldPos then return nil end
				local base = worldLookup[mapID]
				if not base then return nil end
				local x, y = vec:GetXY()
				return base[1], CreateVector2D(base[2] + x * 10, base[3] + y * 10)
			end,
		}

		local questEntries = {
			{ questID = 9001, title = "Stormwind Turn-in" },
			{ questID = 9002, title = "Goldshire Turn-in" },
			{ questID = 9003, title = "Westfall Turn-in" },
			{ questID = 9004, title = "Booty Bay Turn-in (undiscovered FP)" },
			{ questID = 9005, title = "Barrens Turn-in (other continent)" },
			{ questID = 9006, title = "Incomplete Lakeshire Quest" },
			{ questID = 9007, title = "Hidden Lakeshire Quest", isHidden = true },
			{ questID = 9008, title = "AutoComplete Lakeshire Quest", isAutoComplete = true },
			{ questID = 9009, title = "Header", isHeader = true },
		}
		local readySet = {
			[9001] = true, [9002] = true, [9003] = true,
			[9004] = true, [9005] = true, [9007] = true, [9008] = true,
		}
		local waypoints = {
			[9001] = { 1453, 0.70, 0.70 },
			[9002] = { 1429, 0.42, 0.65 },
			[9003] = { 1436, 0.56, 0.52 },
			[9004] = { 1434, 0.27, 0.77 },
			[9005] = { 1413, 0.51, 0.30 },
			[9006] = { 1433, 0.25, 0.59 },
			[9007] = { 1433, 0.25, 0.59 },
			[9008] = { 1433, 0.25, 0.59 },
		}
		ns.IsQuestReady = function(id) return readySet[id] == true end
		C_QuestLog = {
			GetNumQuestLogEntries = function() return #questEntries end,
			GetInfo = function(i) return questEntries[i] end,
			GetQuestsOnMap = function(mapID)
				if mapID == 1415 then
					-- Duplicate POI for quest 9001 should only count once!
					return {
						{ questID = 9001, mapID = 1453, x = 0.70, y = 0.70 },
						{ questID = 9001, mapID = 1453, x = 0.71, y = 0.71 },
					}
				end
				return {}
			end,
			GetNextWaypoint = function(id)
				local w = waypoints[id]
				if w then return w[1], w[2], w[3] end
			end,
		}

		-- 1. Exact counts with world coordinates (and duplicate POI deduplication)
		-- Note: quest 9001 came from continent POI (1415 -> nil worldLookup), so let's make 1415 project via GetWorldPosFromMapPos too
		worldLookup[1415] = { 0, 1000, 1000 }
		turnIns.ResetCache()
		assert(turnIns.Count(1) == 2, "Stormwind gets SW + Goldshire (expected 2, got " .. tostring(turnIns.Count(1)) .. ")")
		assert(turnIns.Count(2) == 1, "Sentinel Hill gets Westfall (expected 1, got " .. tostring(turnIns.Count(2)) .. ")")
		assert(turnIns.Count(3) == 0, "Lakeshire has 0 ready turn-ins (expected 0, got " .. tostring(turnIns.Count(3)) .. ")")

		-- 2. Fallback path without GetWorldPosFromMapPos (capital fallback 1429 -> 1453)
		useWorldPos = false
		turnIns.ResetCache()
		assert(turnIns.Count(1) == 2, "Capital fallback assigns Elwynn + Stormwind to Stormwind")
		assert(turnIns.Count(2) == 1, "Zone fallback assigns Westfall to Sentinel Hill")
		assert(turnIns.Count(3) == 0, "Lakeshire stays 0 in fallback path")

		-- 3. Localized German node names without C_TaxiMap
		C_TaxiMap = nil
		GetTaxiMapID = nil
		nodes[1].name = "Sturmwind, Wald von Elwynn"
		nodes[2].name = "Späherkuppe, Westfall"
		nodes[3].name = "Seenhain, Rotkammgebirge"
		turnIns.ResetCache()
		assert(turnIns.Count(1) == 2, "German Stormwind matched via localized area/city name")
		assert(turnIns.Count(2) == 1, "German Sentinel Hill matched via C_Map.GetAreaInfo")
		assert(turnIns.Count(3) == 0, "German Lakeshire has 0 turn-ins")

		-- 4. Node badges on TaxiButton1..3 (atlas NOT overwritten by SetTexture)
		local function MakeNodeButton(id)
			local btn = NewFrame("Button")
			btn.id = id
			btn.GetID = function(self) return self.id end
			local created = {}
			btn.CreateTexture = function(_, _, layer, sublevel)
				local tex = NewFrame("Texture")
				tex.layer, tex.sublevel = layer, sublevel
				tex.SetAtlas = function(self, atlas) self.atlas = atlas; self.texture = nil end
				tex.SetTexture = function(self, path) self.texture = path; self.atlas = nil end
				created[#created + 1] = tex
				return tex
			end
			btn._textures = created
			return btn
		end
		_G.NUM_TAXI_BUTTONS = 3
		_G.TaxiButton1 = MakeNodeButton(1)
		_G.TaxiButton2 = MakeNodeButton(2)
		_G.TaxiButton3 = MakeNodeButton(3)
		turnIns.RefreshBadges()
		assert(#_G.TaxiButton1._textures == 1 and _G.TaxiButton1._textures[1]:IsShown(), "Stormwind badge shown")
		assert(rawget(_G.TaxiButton1._textures[1], "atlas") == "QuestTurnin" and rawget(_G.TaxiButton1._textures[1], "texture") == nil,
			"QuestTurnin atlas kept and not overwritten by SetTexture")
		assert(#_G.TaxiButton2._textures == 1 and _G.TaxiButton2._textures[1]:IsShown(), "Sentinel Hill badge shown")
		assert(#_G.TaxiButton3._textures == 0, "No badge created for Lakeshire with 0 turn-ins")

		-- 5. Fallback icon when QuestTurnin atlas is unavailable
		atlasAvailable = false
		local pin = MakeNodeButton(2)
		turnIns.TrackFlightMapPin(pin, 2)
		assert(#pin._textures == 1 and pin._textures[1]:IsShown(), "FlightMap pin badge shown")
		assert(pin._textures[1].texture == [[Interface\GossipFrame\ActiveQuestIcon]], "Fallback texture used when atlas missing")
		atlasAvailable = true

		-- 6. Tooltip line: subtle icon + count, works even when flight times disabled
		local tipLines = {}
		GameTooltip.AddLine = function(_, text, r, g, b)
			tipLines[#tipLines + 1] = { text = text, r = r, g = g, b = b }
		end
		GameTooltip.Show = function() end
		flight.db.enabled = false
		turnIns.AddTooltipLine(1)
		assert(#tipLines == 1 and tipLines[1].text:find("|A:QuestTurnin:13:13|a 2", 1, true),
			"Tooltip shows subtle icon and count 2 even with flight times off")
		wipe(tipLines)
		turnIns.AddTooltipLine(3)
		assert(#tipLines == 0, "No tooltip line for flight point with 0 turn-ins")

		-- 7. Disabling questTurnIns hides badges and suppresses tooltip
		flight.db.questTurnIns = false
		flight:OnOptionChanged("questTurnIns", false)
		assert(not _G.TaxiButton1._textures[1]:IsShown(), "Stormwind badge hidden when option disabled")
		assert(not pin._textures[1]:IsShown(), "FlightMap pin badge hidden when option disabled")
		wipe(tipLines)
		turnIns.AddTooltipLine(1)
		assert(#tipLines == 0, "No tooltip line when questTurnIns disabled")

		-- Re-enable and verify badges return
		flight.db.questTurnIns = true
		flight:OnOptionChanged("questTurnIns", true)
		assert(_G.TaxiButton1._textures[1]:IsShown() and pin._textures[1]:IsShown(), "Badges reappear when re-enabled")

		-- 8. Flight map menu button toggles questTurnIns via sorted menu
		local menuHost = NewFrame("Frame")
		menuHost.CloseButton = NewFrame("Button")
		local menuEntries = {}
		MenuUtil = {
			CreateContextMenu = function(_, gen)
				local root = {
					CreateCheckbox = function(_, label, isOn, toggle)
						local item = { label = label, isOn = isOn, toggle = toggle }
						menuEntries[#menuEntries + 1] = item
						return item
					end,
					CreateDivider = function() end,
				}
				gen(nil, root)
			end,
		}
		local menuBtn = turnIns.EnsureMenuButton(menuHost, menuHost.CloseButton)
		assert(menuBtn, "Flight map menu button created")
		menuBtn:GetScript("OnClick")(menuBtn)
		local foundToggle
		for _, item in ipairs(menuEntries) do
			if item.label == ns.L.FLIGHT_QUEST_TURNINS then
				foundToggle = item
			end
		end
		assert(foundToggle and foundToggle.isOn() == true, "Menu lists questTurnIns checkbox enabled")
		foundToggle.toggle()
		assert(flight.db.questTurnIns == false, "Menu checkbox toggles questTurnIns off")
		foundToggle.toggle()
		assert(flight.db.questTurnIns == true, "Menu checkbox toggles questTurnIns back on")

		-- 9. Secret values do not crash turn-in resolution
		local secretVal = "SECRET_NODE"
		ns.Secret = function(v) return v == secretVal end
		nodes[2].name = secretVal
		turnIns.ResetCache()
		assert(turnIns.Count(1) == 2 and turnIns.Count(2) == 0, "Secret node name ignored safely")
		ns.Secret = saved.Secret

		-- 10. ClearFlightMapBadges hides tracked pins
		turnIns.ClearFlightMapBadges()
		assert(not pin._textures[1]:IsShown(), "ClearFlightMapBadges hides pin badge")
	end)

	Restore()
	assert(ok, err)
	print("flight turn-ins OK")
end

TestFlightTurnIns()
