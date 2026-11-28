-- Symbols and names on the world map: Frames
local _, ns = ...
local L = ns.L
local P = ns.MapSymbolsPrivate
local BuildEntrances, BuildNpcs, BuildQuestStarts = P.BuildEntrances, P.BuildNpcs, P.BuildQuestStarts
local Options, QuestCalendar, ROUND_MASK, Symbols = P.Options, P.QuestCalendar, P.ROUND_MASK, P.Symbols
local frames, sources = P.frames, P.sources

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------
local function OnEnter(frame)
	local tooltip = frame.symbol.tooltip
	local movable = frame.offsetKey and Options().labelsMovable
	if not (tooltip or movable) then
		return
	end
	GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
	if tooltip then
		tooltip(GameTooltip, frame.symbol)
	else
		GameTooltip_SetTitle(GameTooltip, frame.symbol.label)
	end
	if movable then
		GameTooltip_AddInstructionLine(GameTooltip, L.WORLDMAP_LABEL_DRAG)
	end
	GameTooltip:Show()
end

local function OnMouseUp(frame, button)
	if frame.symbol.click then
		frame.symbol.click(frame.symbol, button)
	end
end

-- Names can be dragged while "movable" is on (WorldMap option); the place is kept per map and name.
local function DragUpdate(frame)
	local drag = frame.drag
	local canvas = WorldMapFrame:GetCanvas()
	local scale, width, height = ns.Number(canvas:GetEffectiveScale(), 0), canvas:GetWidth(), canvas:GetHeight()
	if not drag or scale <= 0 or width <= 0 or height <= 0 then
		return
	end
	local cx, cy = GetCursorPosition()
	frame.ox = drag.ox + (cx - drag.cx) / scale / width
	frame.oy = drag.oy - (cy - drag.cy) / scale / height
	P.PositionOne(frame)
end

local function DragStart(frame)
	if not (frame.offsetKey and Options().labelsMovable) then
		return
	end
	local cx, cy = GetCursorPosition()
	frame.drag = { cx = cx, cy = cy, ox = ns.Number(frame.ox, 0), oy = ns.Number(frame.oy, 0) }
	GameTooltip:Hide()
	ns.SetUpdate(frame, "Map names: drag", DragUpdate)
end

local function DragStop(frame)
	ns.SetUpdate(frame, "Map names: drag", nil)
	if not frame.drag then
		return
	end
	frame.drag = nil
	local db = Options()
	db.labelOffsets = db.labelOffsets or {}
	local ox, oy = ns.Number(frame.ox, 0), ns.Number(frame.oy, 0)
	if math.abs(ox) < 0.0005 and math.abs(oy) < 0.0005 then
		db.labelOffsets[frame.offsetKey] = nil
	else
		db.labelOffsets[frame.offsetKey] = { math.floor(ox * 10000 + 0.5) / 10000, math.floor(oy * 10000 + 0.5) / 10000 }
	end
end

-- All moved names back to their places.
function Symbols.ResetNames()
	Options().labelOffsets = {}
	Symbols.Refresh()
end

local function Acquire()
	P.used = P.used + 1
	local frame = frames[P.used]
	if not frame then
		frame = CreateFrame("Frame", nil, P.layer)
		frame.Icon = frame:CreateTexture(nil, "ARTWORK")
		frame.Icon:SetAllPoints()
		frame.Mask = frame:CreateMaskTexture()
		frame.Mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		frame.Mask:SetAllPoints(frame.Icon)
		frame.Label = frame:CreateFontString(nil, "OVERLAY")
		frame.Label:SetPoint("CENTER")
		frame:SetScript("OnEnter", OnEnter)
		frame:SetScript("OnLeave", GameTooltip_Hide)
		frame:SetScript("OnMouseUp", OnMouseUp)
		frame:SetScript("OnDragStart", DragStart)
		frame:SetScript("OnDragStop", DragStop)
		frames[P.used] = frame
	end
	frame:SetFrameLevel(P.layer:GetFrameLevel() + 1)
	frame:Show()
	return frame
end

local function Setup(frame, symbol)
	frame.symbol = symbol
	-- Like Blizzard's pins: hovering a symbol still counts as hovering the map
	-- (coordinates, zone highlight).
	frame.owningMap = WorldMapFrame
	if symbol.label then
		frame.Icon:Hide()
		frame.Label:SetFontObject(symbol.font)
		frame.Label:SetText(symbol.label)
		frame.Label:Show()
		-- Names have their own size and lie behind all symbols (they would cover everything else).
		local db = Options()
		local movable = db.labelsMovable and true or false
		local scale = (db.labelScale or 100) / 100
		frame:SetFrameLevel(P.layer:GetFrameLevel())
		frame.Label:SetScale(scale)
		local width = ns.Number(frame.Label:GetStringWidth(), 0) * scale
		local height = ns.Number(frame.Label:GetStringHeight(), 0) * scale
		if symbol.hiddenLabel then
			width = math.max(width, 44)
			height = math.max(height, 20)
			if movable then
				frame.Label:SetAlpha(0.55)
			else
				frame.Label:SetAlpha(1)
				frame.Label:Hide()
			end
		else
			frame.Label:SetAlpha(1)
		end
		frame:SetSize(width, height)
		-- A name (or invisible hover area) with a text shows it on hover; clicks still reach the map, except while movable.
		frame.offsetKey = tostring(P.currentMap) .. ":" .. symbol.label
		local offset = db.labelOffsets and db.labelOffsets[frame.offsetKey]
		frame.ox, frame.oy = offset and ns.Number(offset[1]), offset and ns.Number(offset[2])
		frame:EnableMouse(movable or symbol.tooltip ~= nil)
		frame:SetMouseClickEnabled(movable)
		if movable then
			frame:RegisterForDrag("LeftButton")
		else
			frame:RegisterForDrag()
		end
		return
	end
	frame.offsetKey, frame.ox, frame.oy = nil, nil, nil
	frame:RegisterForDrag()
	frame.Label:Hide()
	frame.Icon:Show()
	if symbol.atlas then
		if frame.fpAtlas ~= symbol.atlas then
			frame.fpAtlas, frame.fpTexture = symbol.atlas, nil
			frame.Icon:SetAtlas(symbol.atlas)
		end
	elseif frame.fpTexture ~= symbol.texture then
		frame.fpAtlas, frame.fpTexture = nil, symbol.texture
		frame.Icon:SetTexture(symbol.texture)
		frame.Icon:SetTexCoord(0, 1, 0, 1)
	end
	local round = symbol.round and true or false
	if frame.fpRound ~= round then
		frame.fpRound = round
		if round then
			frame.Icon:AddMaskTexture(frame.Mask)
		else
			frame.Icon:RemoveMaskTexture(frame.Mask)
		end
	end
	local size = symbol.size * (Options().symbolScale or 100) / 100
	frame:SetFrameLevel(P.layer:GetFrameLevel() + 2)
	frame:SetSize(size, size)
	-- Hover shows the tooltip; clicks go on to the map unless the symbol
	-- has its own.
	frame:EnableMouse(symbol.tooltip ~= nil)
	frame:SetMouseClickEnabled(symbol.click ~= nil)
end

-- Position in the canvas; the symbols keep their size while zooming. Names can be moved by the player
-- (offset in parts of the canvas, so it stays with the name while zooming).
function P.PositionOne(frame, canvas, scale, width, height)
	canvas = canvas or WorldMapFrame:GetCanvas()
	scale = scale or 1 / ns.Number(WorldMapFrame:GetCanvasScale(), 1)
	width = width or canvas:GetWidth()
	height = height or canvas:GetHeight()
	frame:SetScale(scale)
	frame:ClearAllPoints()
	frame:SetPoint("CENTER", canvas, "TOPLEFT", width * (frame.x + ns.Number(frame.ox, 0)) / scale, -height * (frame.y + ns.Number(frame.oy, 0)) / scale)
end

local function Position()
	if P.used == 0 then
		return
	end
	local canvas = WorldMapFrame:GetCanvas()
	local scale = 1 / ns.Number(WorldMapFrame:GetCanvasScale(), 1)
	local width, height = canvas:GetWidth(), canvas:GetHeight()
	for i = 1, P.used do
		P.PositionOne(frames[i], canvas, scale, width, height)
	end
end

local function Collect(mapID)
	local items = {}
	local function Add(x, y, symbol)
		if type(x) == "number" and type(y) == "number" then
			symbol.x, symbol.y = x, y
			items[#items + 1] = symbol
		end
	end
	for _, source in ipairs(sources) do
		source(mapID, Add)
	end
	return items
end

local drawTicker
local DRAW_SYNC_LIMIT, DRAW_BUDGET = 10, 0.8

local function CancelDraw()
	if drawTicker then
		drawTicker:Cancel()
		drawTicker = nil
	end
end

local function PlaceSymbol(symbol, canvas, scale, width, height)
	local frame = Acquire()
	frame.x, frame.y = symbol.x, symbol.y
	Setup(frame, symbol)
	P.PositionOne(frame, canvas, scale, width, height)
end

local function Draw()
	CancelDraw()
	for i = 1, P.used do
		frames[i]:Hide()
	end
	P.used = 0
	local mapID = P.layer and WorldMapFrame:IsShown() and WorldMapFrame:GetMapID()
	if not mapID then
		return
	end
	P.currentMap = mapID
	local items = Collect(mapID)
	QuestCalendar.MarkDrawn()
	local count = #items
	if count == 0 then
		return
	end
	local canvas = WorldMapFrame:GetCanvas()
	local scale = 1 / ns.Number(WorldMapFrame:GetCanvasScale(), 1)
	local width, height = canvas:GetWidth(), canvas:GetHeight()
	local immediate = math.min(count, DRAW_SYNC_LIMIT)
	for i = 1, immediate do
		PlaceSymbol(items[i], canvas, scale, width, height)
	end
	if count <= immediate then
		return
	end
	local generation = mapID
	drawTicker = ns.RunSliced("Map symbols: draw", count - immediate, function(offset)
		if P.currentMap ~= generation or not (P.layer and WorldMapFrame:IsShown()) then
			CancelDraw()
			return
		end
		local liveCanvas = WorldMapFrame:GetCanvas()
		local liveScale = 1 / ns.Number(WorldMapFrame:GetCanvasScale(), 1)
		PlaceSymbol(items[immediate + offset], liveCanvas, liveScale, liveCanvas:GetWidth(), liveCanvas:GetHeight())
	end, function()
		drawTicker = nil
	end, DRAW_BUDGET)
end

local calendarTimer
local calendarFilters = { calendarShowHolidays = true, calendarShowDarkmoon = true, calendarShowWeeklyHolidays = true }

local function ShowsQuests()
	local db = Options()
	return db.questStarts or (db.questTurnIns and not GetCVarBool("questPOI"))
end

local function StopCalendarTimer()
	if calendarTimer then
		calendarTimer:Cancel()
		calendarTimer = nil
	end
end

local function CheckCalendarWhileShown()
	if not WorldMapFrame:IsShown() or not ShowsQuests() then
		StopCalendarTimer()
	elseif not calendarTimer then
		-- Event start/end times can pass while the player keeps the map open.
		calendarTimer = ns.NewTimer("Map symbols: calendar time", 30, function()
			calendarTimer = nil
			if WorldMapFrame:IsShown() and ShowsQuests() and QuestCalendar.HasChanged() then Draw() end
			CheckCalendarWhileShown()
		end)
	end
end

-- Data on first use (the map open with an option on); the NPCs arrive a few
-- frames later and are drawn then.
local RefreshAreaTexts

function Symbols.Refresh()
	if not (P.layer and WorldMapFrame:IsShown()) then
		StopCalendarTimer()
		Draw()
		if RefreshAreaTexts then
			RefreshAreaTexts()
		end
		return
	end
	local db = Options()
	local lib = (db.entrances or db.flightPoints or db.inns or db.questStarts) and ns.QuestieDB.Get()
	if db.entrances and not P.entrances then
		BuildEntrances(lib)
	end
	if db.flightPoints or db.inns then
		BuildNpcs(lib, Draw)
	end
	if lib and db.questStarts then
		BuildQuestStarts(lib, Draw)
	end
	Draw()
	if RefreshAreaTexts then
		RefreshAreaTexts()
	end
	CheckCalendarWhileShown()
end

-- The text of an area (Data/PlaceInfo.lua) under the name that the map shows while the mouse is over it.
local areaTexts -- localized area name -> { de, en }

local function AreaText(name)
	if not areaTexts then
		areaTexts = {}
		for _, source in ipairs({ ns.PlaceInfo or {}, ns.AreaInfo or {} }) do
			for id, info in pairs(source) do
				local areaName = C_Map.GetAreaInfo(id)
				if type(areaName) == "string" and areaName ~= "" and not ns.Secret(areaName) then
					areaTexts[areaName] = info
				end
			end
		end
	end
	local info = areaTexts[name]
	return info and ns.PlaceText(GetLocale() == "deDE" and info.de or info.en)
end

local function UpdateAreaText(label)
	local db = Options()
	local name = db.areaInfo and label.Name:GetText() or nil
	if name == label.fpName then
		return
	end
	label.fpName = name
	local text
	if type(name) == "string" and not ns.Secret(name) then
		text = AreaText((name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("%s*%(%d+%-?%d*%)$", "")))
	end
	label.fpInfo:SetText(text or "")
end

-- The area label of the map is Blizzard's; our line is added below it.
local function HookAreaLabel()
	for provider in pairs(WorldMapFrame and WorldMapFrame.dataProviders or {}) do
		local label = type(provider) == "table" and provider.Label
		if label and label.EvaluateLabels and label.Description and not label.fpInfo then
			local line = label:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
			line:SetPoint("TOP", label.Description, "BOTTOM", 0, -6)
			line:SetWidth(560)
			line:SetJustifyH("CENTER")
			line:SetShadowOffset(1, -1)
			label.fpInfo = line
			hooksecurefunc(label, "EvaluateLabels", ns.Measured("Map: area text", UpdateAreaText))
		end
	end
end

RefreshAreaTexts = function()
	HookAreaLabel()
	for provider in pairs(WorldMapFrame and WorldMapFrame.dataProviders or {}) do
		local label = type(provider) == "table" and provider.Label
		if label and label.fpInfo then
			UpdateAreaText(label)
		end
	end
end

function Symbols.Setup()
	if P.layer or not (WorldMapFrame and WorldMapFrame.GetCanvas) then
		return
	end
	HookAreaLabel()
	local canvas = WorldMapFrame:GetCanvas()
	P.layer = CreateFrame("Frame", nil, canvas)
	P.layer:SetAllPoints(canvas)
	-- Between Blizzard's map layers and its pins, where its own entrance pins would be.
	local levels = WorldMapFrame.GetPinFrameLevelsManager and WorldMapFrame:GetPinFrameLevelsManager()
	local level = levels and ns.Number(levels:GetFrameLevelStart("PIN_FRAME_LEVEL_DUNGEON_ENTRANCE"))
	if level then
		P.layer:SetFrameLevel(level)
	end
	local position = ns.Measured("Map symbols: position", Position)
	local refreshQueued = false
	-- OnShow and OnMapChanged fire together when opening the world map; coalesce into one next-frame draw.
	local function QueueRefresh()
		if refreshQueued then
			return
		end
		refreshQueued = true
		ns.After("Map symbols: refresh", 0, function()
			refreshQueued = false
			if WorldMapFrame:IsShown() then
				Symbols.Refresh()
			end
		end)
	end
	local hooks = {
		OnMapChanged = QueueRefresh,
		OnCanvasScaleChanged = position,
		OnCanvasSizeChanged = position,
	}
	for method, fn in pairs(hooks) do
		if type(WorldMapFrame[method]) == "function" then
			hooksecurefunc(WorldMapFrame, method, fn)
		end
	end
	WorldMapFrame:HookScript("OnShow", QueueRefresh)
	WorldMapFrame:HookScript("OnShow", ns.Measured("Map symbols: area label", HookAreaLabel))
	WorldMapFrame:HookScript("OnHide", ns.Measured("Map symbols: stop calendar timer", StopCalendarTimer))
	local events = CreateFrame("Frame")
	events:RegisterEvent("QUEST_LOG_UPDATE")
	events:RegisterEvent("QUEST_WATCH_LIST_CHANGED")
	events:RegisterEvent("QUEST_POI_UPDATE")
	events:RegisterEvent("CVAR_UPDATE")
	events:RegisterEvent("SKILL_LINES_CHANGED")
	events:RegisterEvent("CALENDAR_UPDATE_EVENT_LIST")
	-- The quest log changes in bursts: one refresh after the last change, not one per event.
	local queued = false
	events:SetScript("OnEvent", ns.Measured("Map symbols: quest event", function(_, event, cvar)
		if event == "CALENDAR_UPDATE_EVENT_LIST" or (event == "CVAR_UPDATE" and not ns.Secret(cvar) and calendarFilters[cvar]) then
			QuestCalendar.Invalidate()
			if not ShowsQuests() then return end
		elseif (event == "QUEST_POI_UPDATE" or event == "CVAR_UPDATE")
			and (not Options().questTurnIns or (event == "CVAR_UPDATE" and cvar ~= "questPOI")) then
			return
		end
		if event == "SKILL_LINES_CHANGED" and not Options().questStarts then
			return
		end
		if queued or not WorldMapFrame:IsShown() then
			return
		end
		queued = true
		ns.After("MapSymbols: Setup (timer)", 0.4, function()
			queued = false
			if WorldMapFrame:IsShown() then
				Symbols.Refresh()
			end
		end)
	end))
end

-- Number of symbols per kind on a map, for /fp karte.
function Symbols.Count(mapID)
	local counts = {}
	for _, symbol in ipairs(Collect(mapID)) do
		counts[symbol.kind] = (counts[symbol.kind] or 0) + 1
	end
	return counts
end
