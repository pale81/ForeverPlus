-- WorldMap: unexplored area core bounds (HitRect) and center markers
(function()
	local wm = ns:GetModule("WorldMap")
	assert(wm.db.revealAreas == true, "revealAreas defaults to true")
	local opt
	for _, entry in ipairs(wm.options) do
		if entry.key == "revealAreas" then opt = entry end
	end
	assert(opt and opt.new == true and opt.parent == "reveal", "revealAreas option has new = true and parent reveal")

	-- Shipped Data/MapOverlays.lua integrity: ns.MapOverlayAreas matches ns.MapOverlays 1:1
	-- (re-read original table before line 5152 replaced ns.MapOverlays with test data)
	local origOverlays, origAreas
	do
		local env = {}
		assert(loadfile("../Data/MapOverlays.lua"))("ForeverPlus", env)
		origOverlays, origAreas = env.MapOverlays, env.MapOverlayAreas
	end
	assert(origOverlays and origAreas, "Data/MapOverlays.lua exports MapOverlays and MapOverlayAreas")
	local totalAreas = 0
	for art, raw in pairs(origOverlays) do
		local rawAreas = origAreas[art]
		assert(type(rawAreas) == "string", "missing MapOverlayAreas for art " .. art)
		local nOverlays, nAreas = 0, 0
		for _ in raw:gmatch("[^;]+") do nOverlays = nOverlays + 1 end
		for part in rawAreas:gmatch("[^;]+") do
			local nums = {}
			for num in part:gmatch("-?%d+") do nums[#nums + 1] = tonumber(num) end
			assert(#nums == 5, "5 numbers per MapOverlayAreas entry in art " .. art)
			nAreas = nAreas + 1
			totalAreas = totalAreas + 1
		end
		assert(nOverlays == nAreas, "overlay/area count mismatch in art " .. art)
	end
	assert(totalAreas >= 1000, "shipped area entries present: " .. totalAreas)

	-- CoreRect unit tests: valid HitRect, zero HitRect fallback, and clamping
	local l, t, r, b, aid = wm.CoreRect({ 256, 256, 208, 375 }, { 260, 420, 365, 510, 921 }, 1002, 668)
	assert(l == 260 and t == 420 and r == 365 and b == 510 and aid == 921, "uses HitRect when valid")
	l, t, r, b, aid = wm.CoreRect({ 200, 100, 100, 200 }, { 0, 0, 0, 0, 161 }, 1002, 668)
	assert(l == 150 and t == 225 and r == 250 and b == 275 and aid == 161, "falls back to centered inner 50% when HitRect is zero")
	l, t, r, b = wm.CoreRect({ 200, 200, 900, 600 }, { 950, 620, 1200, 700, 1 }, 1002, 668)
	assert(l == 950 and t == 620 and r == 1002 and b == 668, "clamps CoreRect to map layer bounds")

	-- End-to-end rendering, hover tooltip, waypoint click, Paint(), and toggle off
	local saved = {
		ns.MapOverlays, ns.MapOverlayAreas, C_Map.GetMapArtID, C_Map.GetMapArtLayers, C_Map.GetAreaInfo,
		C_MapExplorationInfo, WorldMapFrame.GetCanvas, WorldMapFrame.GetCanvasScale,
		wm.db.reveal, wm.db.revealTint, wm.db.revealAreas, wm.db.revealColor,
		ns:GetModule("Waypoint").SetOnMap,
	}
	local drawFn = uv(wm.Apply, "Draw")
	local paintFn = uv(wm.ChooseTint, "Paint")
	local pinObj = uv(wm.Apply, "pin")
	local origCreateTex = pinObj.CreateTexture
	local origGetMap = pinObj.GetMap
	local areaTexMade = {}
	local markerTextures = {}
	local origCreateFrame = CreateFrame
	CreateFrame = function(kind, ...)
		local frame = origCreateFrame(kind, ...)
		if kind == "Button" then
			local createTexture = frame.CreateTexture
			frame.CreateTexture = function(self, ...)
				local tex = createTexture(self, ...)
				tex.SetAllPoints = function(_, target) tex.anchor = target end
				tex.SetAtlas = function(_, atlas, useAtlasSize)
					tex.atlas, tex.useAtlasSize = atlas, useAtlasSize
				end
				markerTextures[#markerTextures + 1] = tex
				return tex
			end
		end
		return frame
	end
	pinObj.CreateTexture = function(self, name, layer, tmpl, sub)
		local tex = origCreateTex(self, name, layer, tmpl, sub)
		if sub == 2 then areaTexMade[#areaTexMade + 1] = tex end
		return tex
	end
	local isShown = false
	local mockMap = { GetMapID = function() return 1436 end, IsShown = function() return isShown end,
		GetCanvasContainer = function() return { GetCurrentLayerIndex = function() return 1 end } end }
	pinObj.GetMap = function() return mockMap end

	local canvas = NewFrame("Frame")
	canvas.GetWidth = function() return 1002 end
	canvas.GetHeight = function() return 668 end
	WorldMapFrame.GetCanvas = function() return canvas end
	WorldMapFrame.GetCanvasScale = function() return 2 end

	ns.MapOverlays = { [2165] = "256,256,208,375,5001;256,256,317,331,5002" }
	ns.MapOverlayAreas = { [2165] = "260,420,365,510,921;390,370,495,505,20" }
	C_Map.GetMapArtID = function(id) return id == 1436 and 2165 or nil end
	C_Map.GetMapArtLayers = function() return { { tileWidth = 256, tileHeight = 256, layerWidth = 1002, layerHeight = 668 } } end
	C_Map.GetAreaInfo = function(id) return id == 921 and "Demonts Platz" or nil end
	-- 5002 (Moonbrook) is already explored; only 5001 (Demonts Platz) is unexplored!
	C_MapExplorationInfo = { GetExploredMapTextures = function() return { { fileDataIDs = { 5002 } } } end }

	wm.db.reveal, wm.db.revealTint, wm.db.revealAreas = true, false, true
	wm.db.revealColor = { r = 0.2, g = 0.9, b = 0.4 }
	local scheduled, originalAfter = nil, ns.After
	ns.After = function(_, delay, fn)
		assert(delay == 0 and not scheduled, "native map opening and refresh must share one deferred draw")
		scheduled = fn
	end
	local symbols, questAreas = ns.MapSymbols, ns.MapQuestAreas
	ns.MapSymbols = { Setup = function() end, Refresh = function() end }
	ns.MapQuestAreas = { Apply = function() end }
	local hook, hookScript, enumerate = hooksecurefunc, WorldMapFrame.HookScript, WorldMapFrame.EnumeratePinsByTemplate
	local refresh, onShow
	hooksecurefunc = function(object, method, fn)
		if object == pinObj and method == "RefreshOverlays" then refresh = fn end
	end
	WorldMapFrame.HookScript = function(_, script, fn)
		if script == "OnShow" then onShow = fn end
	end
	WorldMapFrame.EnumeratePinsByTemplate = function()
		return function(_, previous) if not previous then return pinObj end end
	end
	setuv(wm.Apply, "pin", nil)
	wm:Apply()
	hooksecurefunc, WorldMapFrame.HookScript, WorldMapFrame.EnumeratePinsByTemplate = hook, hookScript, enumerate

	isShown = true
	refresh()
	onShow()
	wm:Apply()
	ns.MapSymbols, ns.MapQuestAreas = symbols, questAreas
	assert(#markerTextures == 0 and scheduled, "native map opening must not create markers synchronously")
	scheduled()
	scheduled = nil
	CreateFrame = origCreateFrame

	assert(#areaTexMade == 0, "no rectangular core outline or fill textures drawn, got " .. #areaTexMade)

	local releaseFn = uv(drawFn, "Release")
	local markers = uv(releaseFn, "areaMarkers")
	local usedMarkers = uv(releaseFn, "usedAreaMarkers")
	assert(usedMarkers == 1 and markers[1]:IsShown(), "one center target marker shown for unexplored area")
	local m = markers[1]
	assert(#markerTextures == 1, "marker has one icon")
	local icon = markerTextures[1]
	assert(icon.atlas == "questlog-tab-icon-maplegend" and icon.useAtlasSize == false and icon.anchor == m,
		"marker uses the native map icon at the marker size")
	assert(math.abs(m.nx - (260 + 365) / 2 / 1002) < 1e-6 and math.abs(m.ny - (420 + 510) / 2 / 668) < 1e-6, "marker centered in HitRect")

	-- Hover tooltip shows localized area name and hint
	local tipTitle, tipNormal
	local savedTitle, savedNormal = GameTooltip_SetTitle, GameTooltip_AddNormalLine
	GameTooltip_SetTitle = function(_, text) tipTitle = text end
	GameTooltip_AddNormalLine = function(_, text) tipNormal = text end
	m:GetScript("OnEnter")(m)
	GameTooltip_SetTitle, GameTooltip_AddNormalLine = savedTitle, savedNormal
	assert(tipTitle == "Demonts Platz" and tipNormal == ns.L.WORLDMAP_UNEXPLORED_AREA_HINT, "hover tooltip shows localized subzone name and hint")

	-- Left-click sets waypoint at HitRect center with localized area name
	local wpCall
	ns:GetModule("Waypoint").SetOnMap = function(mapID, x, y, name)
		wpCall = { mapID = mapID, x = x, y = y, name = name }
		return true
	end
	m:GetScript("OnClick")(m, "LeftButton")
	assert(wpCall and wpCall.mapID == 1436 and wpCall.name == "Demonts Platz"
		and math.abs(wpCall.x - (260 + 365) / 2 / 1002 * 100) < 1e-4, "click sets waypoint on HitRect center")

	-- Live recoloring of the map tint leaves the icon alone.
	wm.db.revealTint = true
	wm.db.revealColor = { r = 1, g = 0.4, b = 0.1 }
	paintFn()
	assert(rawget(icon, "vertexColor") == nil, "Paint does not tint the marker icon")

	-- Closing before a queued draw must not leave markers visible.
	refresh()
	isShown = false
	scheduled()
	ns.After = originalAfter
	assert(not m:IsShown(), "deferred draw must ignore a map that was closed meanwhile")
	isShown = true
	drawFn()
	assert(m:IsShown(), "reopening reuses the center marker")

	-- Turning revealAreas off hides markers
	wm.db.revealAreas = false
	drawFn()
	assert(not m:IsShown(), "revealAreas off hides center markers")

	-- Restore
	pinObj.CreateTexture = origCreateTex
	pinObj.GetMap = origGetMap
	ns.MapOverlays, ns.MapOverlayAreas = saved[1], saved[2]
	C_Map.GetMapArtID, C_Map.GetMapArtLayers, C_Map.GetAreaInfo = saved[3], saved[4], saved[5]
	C_MapExplorationInfo, WorldMapFrame.GetCanvas, WorldMapFrame.GetCanvasScale = saved[6], saved[7], saved[8]
	wm.db.reveal, wm.db.revealTint, wm.db.revealAreas, wm.db.revealColor = saved[9], saved[10], saved[11], saved[12]
	ns:GetModule("Waypoint").SetOnMap = saved[13]
	print("worldmap unexplored core areas OK")
end)()

;(function()
	-- Helpers: ForeverPlusOpenButton uses type="macro" + macrotext "/use bag slot" (avoids Blizzard's
	-- C_Item.IsEquippableItem(nil) crash in SECURE_ACTIONS.item when a bag slot empties) and verifies
	-- the slot in PreClick out of combat.
	local helpers = ns:GetModule("Helpers")
	local button = ForeverPlusOpenButton
	assert(button, "ForeverPlusOpenButton exists")
	assert(button:GetAttribute("type") == "macro", "open button uses secure macro type")

	local saved = {
		helpers.db.openButton,
		helpers.db.openButtonMute,
		helpers.cdb.openButtonMutedUntil,
		C_Container.GetContainerNumSlots,
		C_Container.GetContainerItemInfo,
		C_Container.GetContainerItemQuestInfo,
		C_TooltipInfo.GetBagItem,
		C_Item.GetItemCount,
		InCombatLockdown,
		ns.IsEditModeActive,
	}

	local bagState = {}
	local slotScans = 0
	C_Container.GetContainerNumSlots = function(bag)
		return bag == 3 and 8 or 0
	end
	C_Container.GetContainerItemInfo = function(bag, slot)
		slotScans = slotScans + 1
		return bagState[bag .. ":" .. slot]
	end
	C_Container.GetContainerItemQuestInfo = function() return nil end
	C_TooltipInfo.GetBagItem = function() return { lines = {} } end
	C_Item.GetItemCount = function() return 1 end
	InCombatLockdown = function() return false end
	ns.IsEditModeActive = function() return false end

	helpers.db.openButton = true
	helpers.db.openButtonMute = true
	helpers.cdb.openButtonMutedUntil = nil

	-- Populate bag 3 slot 7 with a lootable clam (itemID 5523) and slot 8 with a second clam.
	bagState["3:7"] = { itemID = 5523, iconFileID = 134432, hasLoot = true, isLocked = false }
	bagState["3:8"] = { itemID = 5523, iconFileID = 134432, hasLoot = true, isLocked = false }
	helpers:Update()

	assert(button:IsShown(), "open button shown for lootable item")
	assert(button:GetAttribute("type") == "macro", "open button keeps macro action type")
	assert(button:GetAttribute("macrotext") == "/use 3 7", "open button sets /use bag slot macrotext")
	assert(button:GetAttribute("item") == nil, "open button does not set deprecated item attribute")
	assert(button:GetAttribute("*type3") == "", "open button keeps middle-click mute suppression")

	-- PreClick with unchanged item does a single slot check without rescanning all bags.
	slotScans = 0
	button.scripts.PreClick(button, "LeftButton", true)
	assert(slotScans == 1 and button:GetAttribute("macrotext") == "/use 3 7",
		"PreClick keeps macrotext without rescanning when slot is still valid")

	-- If slot 3:7 empties before the debounced bag update runs, PreClick refreshes immediately to 3:8.
	bagState["3:7"] = nil
	button.scripts.PreClick(button, "LeftButton", true)
	assert(button.bag == 3 and button.slot == 8 and button:GetAttribute("macrotext") == "/use 3 8",
		"PreClick refreshes open button to next lootable slot when previous slot emptied")

	-- If a different item was moved into 3:8 before the click, PreClick clears macrotext and hides the button.
	bagState["3:8"] = { itemID = 6948, iconFileID = 134414, hasLoot = false, isLocked = false }
	button.scripts.PreClick(button, "LeftButton", true)
	assert(not button:IsShown() and button:GetAttribute("macrotext") == nil and rawget(button, "bag") == nil,
		"PreClick clears macrotext and hides button when slot now holds a different non-lootable item")

	-- Locked item in slot also triggers PreClick refresh, while MiddleButton and combat skip attribute changes.
	bagState["3:7"] = { itemID = 5523, iconFileID = 134432, hasLoot = true, isLocked = false }
	helpers:Update()
	assert(button:GetAttribute("macrotext") == "/use 3 7", "open button restored to 3:7")

	bagState["3:7"] = nil
	button.scripts.PreClick(button, "MiddleButton", true)
	assert(button:GetAttribute("macrotext") == "/use 3 7", "PreClick ignores MiddleButton")

	InCombatLockdown = function() return true end
	button.scripts.PreClick(button, "LeftButton", true)
	assert(button:GetAttribute("macrotext") == "/use 3 7", "PreClick skips attribute changes in combat")

	InCombatLockdown = function() return false end
	bagState["3:7"] = { itemID = 5523, iconFileID = 134432, hasLoot = true, isLocked = true }
	button.scripts.PreClick(button, "LeftButton", true)
	assert(not button:IsShown() and button:GetAttribute("macrotext") == nil,
		"PreClick clears macrotext when slot item becomes locked")

	-- Restore
	helpers.db.openButton = saved[1]
	helpers.db.openButtonMute = saved[2]
	helpers.cdb.openButtonMutedUntil = saved[3]
	C_Container.GetContainerNumSlots = saved[4]
	C_Container.GetContainerItemInfo = saved[5]
	C_Container.GetContainerItemQuestInfo = saved[6]
	C_TooltipInfo.GetBagItem = saved[7]
	C_Item.GetItemCount = saved[8]
	InCombatLockdown = saved[9]
	ns.IsEditModeActive = saved[10]
	helpers:Update()
	print("helpers open button macrotext and preclick OK")
end)()

;(function()
	-- Own world map quest turn-in question marks: left-click sets/clears waypoint and drives arrow or Guiding Wind.
	local wm, way, wind, symbols = ns:GetModule("WorldMap"), ns:GetModule("Waypoint"), ns:GetModule("GuidingWind"), ns.MapSymbols
	local collect = uv(symbols.Count, "Collect")
	local listeners = uv(ns.RegisterEvent, "listeners")
	local saved = {
		C_QuestLog = C_QuestLog,
		GetCVarBool = GetCVarBool,
		GetNumQuestLeaderBoards = GetNumQuestLeaderBoards,
		Bundled = ns.QuestieDB.Bundled,
		CanSet = C_Map.CanSetUserWaypointOnMap,
		SetUserWp = C_Map.SetUserWaypoint,
		ClearUserWp = C_Map.ClearUserWaypoint,
		HasUserWp = C_Map.HasUserWaypoint,
		GetUserWp = C_Map.GetUserWaypoint,
		SuperTrackUser = C_SuperTrack.SetSuperTrackedUserWaypoint,
		UiMapPoint = rawget(_G, "UiMapPoint"),
		GetMapInfo = C_Map.GetMapInfo,
		GetMapRect = C_Map.GetMapRectOnMap,
		GetBestMap = C_Map.GetBestMapForUnit,
		GetPlayerPos = C_Map.GetPlayerMapPosition,
		GetMapSize = C_Map.GetMapWorldSize,
		GetFacing = GetPlayerFacing,
		IsShift = IsShiftKeyDown,
		Print = ns.Print,
		RefreshSymbols = symbols.Refresh,
		AddInst = GameTooltip_AddInstructionLine,
		NewTimer = ns.NewTimer,
		InCombat = InCombatLockdown,
		IsInInstance = IsInInstance,
		questTurnIns = wm.db.questTurnIns,
		wayEnabled = way.db.enabled,
		wayQuest = way.db.questWaypoint,
		wayArrow = way.db.arrow,
		windEnabled = wind.db.enabled,
		windAuto = wind.db.autoGusts,
		windSound = wind.db.sound,
	}

	local userWp, superTrackedUser, shiftDown, canSetMap, symbolRefreshes = nil, false, false, true, 0
	C_Map.CanSetUserWaypointOnMap = function() return canSetMap end
	C_Map.SetUserWaypoint = function(point)
		userWp = point
		return true
	end
	C_Map.ClearUserWaypoint = function() userWp = nil end
	C_Map.HasUserWaypoint = function() return userWp ~= nil end
	C_Map.GetUserWaypoint = function() return userWp end
	C_SuperTrack.SetSuperTrackedUserWaypoint = function(on) superTrackedUser = on end
	_G.UiMapPoint = {
		CreateFromCoordinates = function(mapID, x, y)
			return { uiMapID = mapID, position = { x = x, y = y } }
		end,
	}
	C_Map.GetMapInfo = function(id)
		if id == 1415 then return { mapID = 1415, mapType = Enum.UIMapType.Continent, name = "Eastern Kingdoms" } end
		return { mapID = id, mapType = Enum.UIMapType.Zone, name = "Westfall" }
	end
	C_Map.GetMapRectOnMap = function(child, parent)
		if child == 1436 and parent == 1415 then return 0.4, 0.5, 0.7, 0.8 end
	end
	C_Map.GetBestMapForUnit = function() return 1436 end
	C_Map.GetPlayerMapPosition = function(mapID)
		if mapID == 1436 then return { GetXY = function() return 0.5, 0.5 end } end
	end
	C_Map.GetMapWorldSize = function() return 2000, 1500 end
	GetPlayerFacing = function() return 0 end
	IsShiftKeyDown = function() return shiftDown end
	InCombatLockdown = function() return false end
	IsInInstance = function() return false, "none" end
	ns.Print = function() end
	symbols.Refresh = function() symbolRefreshes = symbolRefreshes + 1 end
	local timers = {}
	ns.NewTimer = function(_, _, fn)
		local handle = { cancelled = false, fn = fn }
		function handle:Cancel() self.cancelled = true end
		timers[#timers + 1] = handle
		return handle
	end

	local entries = {
		{ questID = 101, title = "Keeper of the Flame", isComplete = true },
		{ questID = 102, title = "Red Silk Bandanas", isComplete = true },
		{ questID = 103, title = "Westfall Stew", isComplete = true },
	}
	C_QuestLog = {
		GetNumQuestLogEntries = function() return #entries end,
		GetInfo = function(i) return entries[i] end,
		IsComplete = function() return true end,
		IsFailed = function() return false end,
		GetQuestObjectives = function() return { { finished = true } } end,
		GetQuestsOnMap = function(mapID)
			if mapID == 1436 then
				return {
					{ questID = 101, x = 0.30, y = 0.86 },
					{ questID = 102, x = 0.30, y = 0.86 },
				}
			end
			return {}
		end,
		GetNextWaypoint = function() return nil end,
		GetNextWaypointForMap = function() return nil end,
		IsQuestFlaggedCompleted = function() return false end,
		GetLogIndexForQuestID = function() return nil end,
	}
	ns.QuestieDB.Bundled = function()
		return { Quest = { Get = function(id, field)
			if field == "turnInPoint" and id == 103 then
				return { { 1436, 56, 31 } }
			end
		end } }
	end
	GetCVarBool = function() return false end
	GetNumQuestLeaderBoards = function() return 1 end

	wm.db.questTurnIns = true
	way.db.enabled, way.db.questWaypoint, way.db.arrow = true, true, true
	wind.db.enabled, wind.db.autoGusts, wind.db.sound = false, true, false
	way.Clear()

	local function turnInPins(mapID)
		local out = {}
		for _, pin in ipairs(collect(mapID)) do
			if pin.kind == "questTurnIn" then out[#out + 1] = pin end
		end
		table.sort(out, function(a, b) return a.x < b.x end)
		return out
	end

	local zonePins = turnInPins(1436)
	assert(#zonePins == 2, "two turn-in pins on Westfall map")
	local multiPin, singlePin = zonePins[1], zonePins[2]
	assert(type(multiPin.click) == "function" and type(singlePin.click) == "function",
		"turn-in pins are clickable when questWaypoint is enabled")

	-- Tooltip includes click hint when clickable
	local lines = {}
	local tip = { AddLine = function(_, text) lines[#lines + 1] = text end }
	GameTooltip_AddInstructionLine = function(_, text) lines[#lines + 1] = text end
	singlePin.tooltip(tip, singlePin)
	assert(lines[#lines] == ns.L.WAYPOINT_QUEST_CLICK, "turn-in tooltip shows waypoint click hint")

	-- Right-click and Shift+Left-click are ignored
	singlePin.click(singlePin, "RightButton")
	assert(way.Target() == nil, "right-click on turn-in pin ignored")
	shiftDown = true
	singlePin.click(singlePin, "LeftButton")
	assert(way.Target() == nil, "shift-click on turn-in pin ignored")
	shiftDown = false

	-- Left-click sets waypoint + shows arrow when Guiding Wind is off
	singlePin.click(singlePin, "LeftButton")
	local goal = way.Target()
	assert(goal and goal.mapID == 1436 and math.abs(goal.x - 0.56) < 1e-6 and math.abs(goal.y - 0.31) < 1e-6
		and goal.name == "Westfall Stew" and goal.questID == 103, "left-click on turn-in pin sets named waypoint")
	assert(userWp and userWp.uiMapID == 1436 and superTrackedUser == true, "sets and super-tracks game waypoint")
	assert(_G.ForeverPlusWaypointArrow and _G.ForeverPlusWaypointArrow:IsShown(), "shows waypoint arrow when Guiding Wind is off")

	-- Second left-click on the same pin clears the waypoint
	singlePin.click(singlePin, "LeftButton")
	assert(way.Target() == nil and userWp == nil and not _G.ForeverPlusWaypointArrow:IsShown(),
		"second left-click on same turn-in pin clears waypoint and hides arrow")

	-- With Guiding Wind enabled, left-click keeps arrow hidden, schedules auto-gust, and directs Guiding Wind to the turn-in
	wind.db.enabled = true
	wind:Apply()
	singlePin.click(singlePin, "LeftButton")
	assert(way.Target() ~= nil and not _G.ForeverPlusWaypointArrow:IsShown(),
		"Guiding Wind suppresses waypoint arrow after turn-in click")
	assert(wind.GetState().timerActive == true, "turn-in click schedules Guiding Wind auto-gust")
	local okWind, windKind = wind.Summon(true)
	assert(okWind and windKind == "waypoint" and wind.GetState().active, "Guiding Wind summons toward clicked turn-in")
	singlePin.click(singlePin, "LeftButton")
	assert(way.Target() == nil and wind.GetState().timerActive == false,
		"toggling off turn-in waypoint cancels Guiding Wind auto-gust")
	wind.db.enabled = false
	wind:Apply()

	-- Continent pin resolves to its zone map and zone coordinates (even if CanSetUserWaypointOnMap is false)
	local contPins = turnInPins(1415)
	assert(#contPins == 1, "bundled turn-in appears on continent map")
	canSetMap = false
	contPins[1].click(contPins[1], "LeftButton")
	goal = way.Target()
	assert(goal and goal.mapID == 1436 and math.abs(goal.x - 0.56) < 1e-6 and math.abs(goal.y - 0.31) < 1e-6,
		"continent turn-in click targets zone map and works as arrow/wind-only when map disallows user waypoints")
	canSetMap = true
	way.Clear()

	-- Shared turn-in pin (2 quests): stays active until every linked quest is turned in / removed
	multiPin.click(multiPin, "LeftButton")
	goal = way.Target()
	assert(goal and goal.mapID == 1436 and math.abs(goal.x - 0.30) < 1e-6 and math.abs(goal.y - 0.86) < 1e-6
		and goal.name == "Keeper of the Flame", "shared turn-in pin sets waypoint")
	listeners.QUEST_TURNED_IN[way](way, "QUEST_TURNED_IN", 999)
	assert(way.Target() ~= nil, "unrelated quest turn-in keeps shared turn-in waypoint")
	listeners.QUEST_TURNED_IN[way](way, "QUEST_TURNED_IN", 101)
	assert(way.Target() ~= nil, "turning in first of two quests keeps shared turn-in waypoint")
	listeners.QUEST_REMOVED[way](way, "QUEST_REMOVED", 102)
	assert(way.Target() == nil, "turning in/removing last linked quest clears shared turn-in waypoint")

	-- Disabling questWaypoint removes click handler, tooltip hint, and refreshes map symbols
	symbolRefreshes = 0
	way.db.questWaypoint = false
	way:OnOptionChanged("questWaypoint")
	assert(symbolRefreshes == 1, "toggling questWaypoint refreshes map symbols")
	local disabledPins = turnInPins(1436)
	lines = {}
	disabledPins[2].tooltip(tip, disabledPins[2])
	assert(disabledPins[2].click == nil and lines[#lines] ~= ns.L.WAYPOINT_QUEST_CLICK,
		"disabling questWaypoint removes turn-in click handler and tooltip hint")

	-- Restore
	way.Clear()
	C_QuestLog = saved.C_QuestLog
	GetCVarBool = saved.GetCVarBool
	GetNumQuestLeaderBoards = saved.GetNumQuestLeaderBoards
	ns.QuestieDB.Bundled = saved.Bundled
	C_Map.CanSetUserWaypointOnMap = saved.CanSet
	C_Map.SetUserWaypoint = saved.SetUserWp
	C_Map.ClearUserWaypoint = saved.ClearUserWp
	C_Map.HasUserWaypoint = saved.HasUserWp
	C_Map.GetUserWaypoint = saved.GetUserWp
	C_SuperTrack.SetSuperTrackedUserWaypoint = saved.SuperTrackUser
	_G.UiMapPoint = saved.UiMapPoint
	C_Map.GetMapInfo = saved.GetMapInfo
	C_Map.GetMapRectOnMap = saved.GetMapRect
	C_Map.GetBestMapForUnit = saved.GetBestMap
	C_Map.GetPlayerMapPosition = saved.GetPlayerPos
	C_Map.GetMapWorldSize = saved.GetMapSize
	GetPlayerFacing = saved.GetFacing
	IsShiftKeyDown = saved.IsShift
	ns.Print = saved.Print
	symbols.Refresh = saved.RefreshSymbols
	GameTooltip_AddInstructionLine = saved.AddInst
	ns.NewTimer = saved.NewTimer
	InCombatLockdown = saved.InCombat
	IsInInstance = saved.IsInInstance
	wm.db.questTurnIns = saved.questTurnIns
	way.db.enabled, way.db.questWaypoint, way.db.arrow = saved.wayEnabled, saved.wayQuest, saved.wayArrow
	wind.db.enabled, wind.db.autoGusts, wind.db.sound = saved.windEnabled, saved.windAuto, saved.windSound
	wind:Apply()
	print("quest turn-in waypoint and guiding wind OK")
end)()
