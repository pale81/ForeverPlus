-- Symbols and invisible place hover areas on the world map: Frames
local _, ns = ...
local P = ns.MapSymbolsPrivate
local BuildEntrances, BuildNpcs, BuildQuestStarts = P.BuildEntrances, P.BuildNpcs, P.BuildQuestStarts
local Options, QuestCalendar, ROUND_MASK, Symbols = P.Options, P.QuestCalendar, P.ROUND_MASK, P.Symbols
local frames, sources = P.frames, P.sources
local flightFrames = {}
local playerX, playerY

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------
local function OnEnter(frame)
	local tooltip = frame.symbol.tooltip
	if not tooltip then
		return
	end
	GameTooltip:SetOwner(frame, frame.symbol.hover and "ANCHOR_CURSOR_RIGHT" or "ANCHOR_RIGHT")
	tooltip(GameTooltip, frame.symbol)
	GameTooltip:Show()
end

local function OnMouseUp(frame, button)
	if frame.symbol.click then
		frame.symbol.click(frame.symbol, button)
	end
end

local function Acquire()
	P.used = P.used + 1
	local frame = frames[P.used]
	if not frame then
		frame = CreateFrame("Frame", nil, P.layer)
		frame.Icon = frame:CreateTexture(nil, "ARTWORK")
		frame.Icon:SetAllPoints()
		frame.fpColor = false
		frame.Mask = frame:CreateMaskTexture()
		frame.Mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		frame.Mask:SetAllPoints(frame.Icon)
		frame:SetScript("OnEnter", ns.Measured("Map symbols: tooltip", OnEnter))
		frame:SetScript("OnLeave", GameTooltip_Hide)
		frame:SetScript("OnMouseUp", ns.Measured("Map symbols: click", OnMouseUp))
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
	if symbol.hover then
		frame.Icon:Hide()
		-- Invisible hover areas sit behind all symbols so pins always win.
		frame:SetFrameLevel(P.layer:GetFrameLevel())
		if not symbol.rect then
			frame:SetSize(symbol.width or 48, symbol.height or 24)
		end
		frame:EnableMouse(symbol.tooltip ~= nil)
		frame:SetMouseClickEnabled(false)
		return
	end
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
	local color = symbol.color or false
	if frame.fpColor ~= color then
		frame.fpColor = color
		frame.Icon:SetDesaturated(color ~= false)
		if color then
			frame.Icon:SetVertexColor(unpack(color))
		else
			frame.Icon:SetVertexColor(1, 1, 1)
		end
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

local function FlightOffset(frame, scale, width, height)
	if not playerX then return 0 end
	local dx = (frame.x - playerX) * width / scale
	local dy = (frame.y - playerY) * height / scale
	-- Blizzard's GroupMembersDataProvider uses a 27-pixel player arrow.
	local clearance = (frame:GetWidth() + 27) / 2 + 3
	if math.abs(dx) < clearance and math.abs(dy) < clearance then
		local side = frame.x > 0.85 and -1 or 1
		return side * clearance - dx
	end
	return 0
end

local function ReadPlayerPosition(mapID)
	local position = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(mapID, "player")
	if ns.Secret(position) or not position then return end
	local x, y = position:GetXY()
	x, y = ns.Number(x), ns.Number(y)
	if x and y then return x, y end
end

-- Position in the canvas: icons keep their screen size while zooming;
-- area hover rects stay locked to the underlying map artwork.
function P.PositionOne(frame, canvas, scale, width, height)
	canvas = canvas or WorldMapFrame:GetCanvas()
	width = width or canvas:GetWidth()
	height = height or canvas:GetHeight()
	local rect = frame.symbol and frame.symbol.rect
	if rect then
		frame:SetScale(1)
		frame:SetSize(width * (rect[3] - rect[1]), height * (rect[4] - rect[2]))
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", canvas, "TOPLEFT", width * rect[1], -height * rect[2])
		return
	end
	scale = scale or 1 / ns.Number(WorldMapFrame:GetCanvasScale(), 1)
	frame:SetScale(scale)
	frame:ClearAllPoints()
	local offset = frame.symbol.kind == "flight" and FlightOffset(frame, scale, width, height) or 0
	frame.flightOffset = offset
	frame:SetPoint("CENTER", canvas, "TOPLEFT", width * frame.x / scale + offset, -height * frame.y / scale)
end

local elapsed = 0
local function MoveFlightsFromPlayer(_, dt)
	elapsed = elapsed + dt
	if elapsed < 0.1 then return end
	elapsed = 0
	local x, y = ReadPlayerPosition(P.currentMap)
	if x == playerX and y == playerY then return end
	playerX, playerY = x, y
	local canvas = WorldMapFrame:GetCanvas()
	local scale = 1 / ns.Number(WorldMapFrame:GetCanvasScale(), 1)
	local width, height = canvas:GetWidth(), canvas:GetHeight()
	for _, frame in ipairs(flightFrames) do
		if FlightOffset(frame, scale, width, height) ~= frame.flightOffset then
			P.PositionOne(frame, canvas, scale, width, height)
		end
	end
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

local function NewCollection()
	local items = {}
	local function Add(x, y, symbol)
		if type(x) == "number" and type(y) == "number" then
			symbol.x, symbol.y = x, y
			items[#items + 1] = symbol
		end
	end
	return items, Add
end

local function Collect(mapID)
	local items, add = NewCollection()
	for _, source in ipairs(sources) do
		source(mapID, add)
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
	if symbol.kind == "flight" then
		if #flightFrames == 0 then
			playerX, playerY = ReadPlayerPosition(P.currentMap)
			ns.SetUpdate(P.layer, "Map symbols: flight point positions", MoveFlightsFromPlayer)
		end
		flightFrames[#flightFrames + 1] = frame
	end
	P.PositionOne(frame, canvas, scale, width, height)
end

local function IsCurrentMap(mapID)
	return P.layer and WorldMapFrame:IsShown() and WorldMapFrame:GetMapID() == mapID
end

local function DrawSymbols(mapID, items, first)
	drawTicker = ns.RunSliced("Map symbols: draw", #items - first + 1, function(offset)
		if not IsCurrentMap(mapID) then
			CancelDraw()
			return
		end
		local canvas = WorldMapFrame:GetCanvas()
		local scale = 1 / ns.Number(WorldMapFrame:GetCanvasScale(), 1)
		PlaceSymbol(items[first + offset - 1], canvas, scale, canvas:GetWidth(), canvas:GetHeight())
	end, function()
		drawTicker = nil
	end, DRAW_BUDGET)
end

local function Draw()
	CancelDraw()
	if #flightFrames > 0 then
		wipe(flightFrames)
		ns.SetUpdate(P.layer, "Map symbols: flight point positions", nil)
	end
	local deadline = debugprofilestop() + DRAW_BUDGET
	for i = 1, P.used do
		frames[i]:Hide()
	end
	P.used = 0
	local mapID = P.layer and WorldMapFrame:IsShown() and WorldMapFrame:GetMapID()
	if not mapID then
		return
	end
	P.currentMap = mapID
	local items, add = NewCollection()
	for i, source in ipairs(sources) do
		source(mapID, add)
		if i < #sources and debugprofilestop() >= deadline then
			drawTicker = ns.RunSliced("Map symbols: collect", #sources - i, function(offset)
				if not IsCurrentMap(mapID) then
					CancelDraw()
					return
				end
				sources[i + offset](mapID, add)
			end, function()
				drawTicker = nil
				if IsCurrentMap(mapID) then
					QuestCalendar.MarkDrawn()
					if items[1] then DrawSymbols(mapID, items, 1) end
				end
			end, DRAW_BUDGET)
			return
		end
	end
	QuestCalendar.MarkDrawn()
	if not items[1] then
		return
	end
	local canvas = WorldMapFrame:GetCanvas()
	local scale = 1 / ns.Number(WorldMapFrame:GetCanvasScale(), 1)
	local width, height = canvas:GetWidth(), canvas:GetHeight()
	local first = 1
	while first <= math.min(#items, DRAW_SYNC_LIMIT) and debugprofilestop() < deadline do
		PlaceSymbol(items[first], canvas, scale, width, height)
		first = first + 1
	end
	if first <= #items then
		DrawSymbols(mapID, items, first)
	end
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
function Symbols.Refresh()
	if not (P.layer and WorldMapFrame:IsShown()) then
		StopCalendarTimer()
		Draw()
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
	CheckCalendarWhileShown()
end

function Symbols.Setup()
	if P.layer or not (WorldMapFrame and WorldMapFrame.GetCanvas) then
		return
	end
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
	local queueRefresh = ns.Measured("Map symbols: queue refresh", QueueRefresh)
	local hooks = {
		OnMapChanged = queueRefresh,
		OnCanvasScaleChanged = position,
		OnCanvasSizeChanged = position,
	}
	for method, fn in pairs(hooks) do
		if type(WorldMapFrame[method]) == "function" then
			hooksecurefunc(WorldMapFrame, method, fn)
		end
	end
	WorldMapFrame:HookScript("OnShow", queueRefresh)
	WorldMapFrame:HookScript("OnHide", ns.Measured("Map symbols: stop drawing", function()
		CancelDraw()
		StopCalendarTimer()
	end))
	local events = CreateFrame("Frame")
	events:RegisterEvent("QUEST_LOG_UPDATE")
	events:RegisterEvent("QUEST_WATCH_LIST_CHANGED")
	events:RegisterEvent("QUEST_POI_UPDATE")
	events:RegisterEvent("CVAR_UPDATE")
	events:RegisterEvent("SKILL_LINES_CHANGED")
	events:RegisterEvent("SPELLS_CHANGED")
	events:RegisterEvent("CALENDAR_UPDATE_EVENT_LIST")
	events:RegisterEvent("TAXI_NODE_STATUS_CHANGED")
	-- Coalesce bursts of events into one refresh.
	local queued = false
	events:SetScript("OnEvent", ns.Measured("Map symbols: refresh event", function(_, event, cvar)
		if event == "CALENDAR_UPDATE_EVENT_LIST" or (event == "CVAR_UPDATE" and not ns.Secret(cvar) and calendarFilters[cvar]) then
			QuestCalendar.Invalidate()
			if not ShowsQuests() then return end
		elseif (event == "QUEST_POI_UPDATE" or event == "CVAR_UPDATE")
			and (not Options().questTurnIns or (event == "CVAR_UPDATE" and cvar ~= "questPOI")) then
			return
		end
		if (event == "SKILL_LINES_CHANGED" and not Options().questStarts)
			or (event == "SPELLS_CHANGED" and not Options().weaponMasters)
			or (event == "TAXI_NODE_STATUS_CHANGED" and not (Options().flightPoints and Options().flightPointDiscoveryColors)) then
			return
		end
		if not WorldMapFrame:IsShown() then
			return
		end
		CancelDraw()
		if queued then return end
		queued = true
		ns.After("Map symbols: refresh after events", 0.4, function()
			queued = false
			if WorldMapFrame:IsShown() then
				Symbols.Refresh()
			end
		end)
	end))
end

-- All symbols of a map (x, y from 0 to 1 on it), for the Movie Mode's compass.
function Symbols.Collect(mapID)
	return Collect(mapID)
end

-- Number of symbols per kind on a map, for /fp karte.
function Symbols.Count(mapID)
	local counts = {}
	for _, symbol in ipairs(Collect(mapID)) do
		counts[symbol.kind] = (counts[symbol.kind] or 0) + 1
	end
	return counts
end
