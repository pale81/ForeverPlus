-- Real innkeeper event handlers, discovery data and option changes with a mocked conversation.
(function()
	local innkeepers = ns:GetModule("Innkeepers")
	local map, waypoint = ns:GetModule("WorldMap"), ns:GetModule("Waypoint")
	local listeners = upvalue(ns.RegisterEvent, "listeners")
	local savedOptions, savedGUID, savedCreate = C_GossipInfo.GetOptions, UnitGUID, CreateFrame
	local savedMap, savedPosition = C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition
	local savedComplete, savedActive, savedCount = C_QuestLog.IsQuestFlaggedCompleted, C_QuestLog.IsOnQuest, C_Item.GetItemCount
	local savedNext, savedSet, savedPrint, savedRefresh = ns.NextFrame, waypoint.SetOnMap, ns.PrintAlways, ns.MapSymbols.Refresh
	local savedMarks, savedDiscoveries = map.cdb.collectedDiscoveries, map.db.discoveries
	local savedRecording, savedRumors, savedGossip, savedCombat = innkeepers.db.record, innkeepers.db.rumors, GossipFrame, InCombatLockdown
	local savedFaction, savedInns = UnitFactionGroup, ns.db.innkeepers
	local marks, completed, active, items, pending = {}, {}, {}, {}, {}
	local guid, mapID, hasBinder, faction = "Creature-0-0-0-0-987654-00000000", 1436, true, "Alliance"
	local canSet, goal, calls, message = true, nil, 0
	local page, body, buttons
	map.cdb.collectedDiscoveries, map.db.discoveries = marks, false
	ns.db.innkeepers = {}
	C_GossipInfo.GetOptions = function() return hasBinder and { { icon = 132052 } } or {} end
	UnitGUID = function(unit) if unit == "npc" then return guid end end
	UnitFactionGroup = function() return faction end
	C_Map.GetBestMapForUnit = function() return mapID end
	C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.49, 0.54 end } end
	C_QuestLog.IsQuestFlaggedCompleted = function(id) return completed[id] or false end
	C_QuestLog.IsOnQuest = function(id) return active[id] or false end
	C_Item.GetItemCount = function(id) return items[id] or 0 end
	GossipFrame = false
	ns.NextFrame = function(_, fn) pending[#pending + 1] = fn end
	waypoint.SetOnMap = function(...)
		calls, goal = calls + 1, { ... }
		return canSet
	end
	ns.PrintAlways = function(text) message = text end
	ns.MapSymbols.Refresh = function() end
	CreateFrame = function(kind, name, parent, template)
		local frame = savedCreate(kind, name, parent, template)
		if kind == "Frame" and parent == UIParent then
			page, buttons = frame, {}
			local newText = frame.CreateFontString
			frame.CreateFontString = function(...)
				body = newText(...)
				body.SetText = function(self, text) self.text = text end
				return body
			end
		elseif kind == "Button" and parent == page then
			buttons[template] = frame
		end
		return frame
	end
	local function Fire(event)
		local handler = listeners[event] and listeners[event][innkeepers]
		if handler then handler(innkeepers, event) end
	end
	local function Flush()
		for _, fn in ipairs(pending) do fn() end
		pending = {}
	end
	local function Visit()
		Fire("GOSSIP_SHOW")
		Flush()
	end
	local function Visible(key)
		return page and page:IsShown() and body.text == ns.L.INNS_RUMOR_TEXT[key]
	end
	local function Click(template)
		local button = buttons[template]
		button:GetScript("OnClick")(button)
	end

	assert(innkeepers.db.rumors, "the new option is enabled for existing settings")
	ns.SetOption("Innkeepers", "record", false)
	Fire("GOSSIP_SHOW")
	assert(not page and not goal, "opening a rumor is deferred and cannot set a waypoint")
	Flush()
	assert(Visible("SANDER_COAST") and next(ns.db.innkeepers) == nil, "a binder works without inn recording or map pins")
	assert(not goal and not marks.sanderFootlocker, "reading does not change the map or mark the find")
	Click("UIPanelButtonTemplate")
	assert(goal[1] == 1436 and goal[2] == 25.96 and goal[3] == 47.85
		and goal[4] == ns.L.WORLDMAP_DISCOVERY_TEXT.SANDER_FOOTLOCKER, "the waypoint uses the original discovery")
	canSet = false
	Click("UIPanelButtonTemplate")
	assert(message == ns.L.WAYPOINT_NOT_HERE, "a rejected waypoint is reported")
	canSet = true
	Click("UIPanelCloseButton")
	assert(not page:IsShown(), "closing the page dismisses the rumor")
	Fire("GOSSIP_SHOW")
	Fire("GOSSIP_CLOSED")
	Flush()
	assert(not page:IsShown(), "a deferred page cannot open after the conversation closes")

	completed[136] = true
	Visit()
	assert(Visible("SANDER_BARREL"), "live quest progress advances the Westfall chain without a scan")
	marks.sanderBarrel = "manual"
	local previousCalls = calls
	Click("UIPanelButtonTemplate")
	assert(calls == previousCalls and not page:IsShown(), "a changed discovery cannot set a stale waypoint")
	Visit()
	assert(Visible("SANDER_JUG"), "manual marks are honored")
	Fire("QUEST_DETAIL")
	assert(not page:IsShown(), "opening a quest closes the page")
	completed[139], completed[140] = true, true
	Visit()
	assert(not page:IsShown(), "no page after the covered finds are exhausted")

	mapID, faction, hasBinder = 1432, "Horde", false
	Visit()
	assert(not page:IsShown(), "an ordinary NPC does not show a rumor")
	ns.db.innkeepers[987654] = { "Innkeeper", mapID, 49, 54, "N" }
	Visit()
	assert(Visible("BAG_DAM"), "known innkeepers work and faction-specific finds are skipped")
	active[79975] = true
	Visit()
	assert(Visible("CONDOR"), "on-accept discovery criteria are reused")
	Click("UIPanelButtonTemplate")
	assert(goal[1] == 1432 and goal[2] == 62.0 and goal[3] == 77.4, "the nearest of multiple points is used")
	items[282637] = 1
	Visit()
	assert(not page:IsShown(), "an item still in the bags excludes the find")

	mapID, faction, hasBinder = 1436, "Alliance", true
	completed[136] = nil
	Visit()
	ns.SetOption("Innkeepers", "rumors", false)
	assert(not page:IsShown() and not (listeners.GOSSIP_SHOW and listeners.GOSSIP_SHOW[innkeepers]),
		"disabling rumors hides the page and stops listening when recording is also off")
	ns.SetOption("Innkeepers", "record", true)
	Fire("GOSSIP_SHOW")
	Flush()
	assert(ns.db.innkeepers[987654] and not page:IsShown(), "recording can stay enabled with rumors off")
	ns.SetOption("Innkeepers", "rumors", true)
	InCombatLockdown = function() return true end
	Visit()
	assert(not page:IsShown(), "the page stays closed in combat")

	local en, de, savedLocale = {}, { L = {} }, GetLocale
	assert(loadfile(root .. "/Locales/enUS.lua"))("ForeverPlus", en)
	GetLocale = function() return "deDE" end
	assert(loadfile(root .. "/Locales/deDE.lua"))("ForeverPlus", de)
	GetLocale = savedLocale
	for _, discoveries in pairs(ns.MapDiscoveries) do
		for _, discovery in ipairs(discoveries) do
			local key = discovery.rumor
			if key then
				assert(en.L.INNS_RUMOR_TEXT[key] and de.L.INNS_RUMOR_TEXT[key] and #discovery.points > 0,
					"each rumor has both localizations and an existing destination")
			end
		end
	end
	C_GossipInfo.GetOptions, UnitGUID, CreateFrame = savedOptions, savedGUID, savedCreate
	C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition = savedMap, savedPosition
	C_QuestLog.IsQuestFlaggedCompleted, C_QuestLog.IsOnQuest, C_Item.GetItemCount = savedComplete, savedActive, savedCount
	ns.NextFrame, waypoint.SetOnMap, ns.PrintAlways, ns.MapSymbols.Refresh = savedNext, savedSet, savedPrint, savedRefresh
	map.cdb.collectedDiscoveries, map.db.discoveries = savedMarks, savedDiscoveries
	GossipFrame, InCombatLockdown, UnitFactionGroup, ns.db.innkeepers = savedGossip, savedCombat, savedFaction, savedInns
	ns.SetOption("Innkeepers", "record", savedRecording)
	ns.SetOption("Innkeepers", "rumors", savedRumors)
	print("inn rumors OK")
end)()
