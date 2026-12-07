-- Character pins use their own canvas layer, like the other ForeverPlus map symbols.
local _, ns = ...
local L = ns.L
local WorldMap = ns:GetModule("WorldMap")
local Atlas = {}
ns.MapAtlas = Atlas

local NOTE_LIMIT, PIN_SIZE = 80, 22
local PIN_RADIUS = PIN_SIZE / 2
local PIN_LEVEL = "PIN_FRAME_LEVEL_MAP_HIGHLIGHT"
local map, canvas, layer, editor, draft, pending, nativePlacementOnPress
local markers, atlasFrames = {}, {}
local used, interactionVersion = 0, 0

local function MapID()
	local id = map and ns.Number(map:GetMapID())
	return id and id > 0 and id < math.huge and id % 1 == 0 and id or nil
end

local function IsCoordinate(value)
	value = ns.Number(value)
	return value and value >= 0 and value <= 1
end

local function IsPin(pin)
	return type(pin) == "table" and IsCoordinate(pin.x) and IsCoordinate(pin.y) and type(pin.note) == "string" and not ns.Secret(pin.note)
end

local function MapPins(id)
	local pins = id and WorldMap.cdb.atlasPins[id]
	return type(pins) == "table" and pins or nil
end

local function PinSlot(id, pin)
	for slot, saved in pairs(MapPins(id) or {}) do
		if saved == pin then return slot end
	end
end

local function CanAct(id)
	return id and WorldMap.db.personalAtlas and map:IsShown() and MapID() == id and not InCombatLockdown()
end

local function CanSetWaypoint(id)
	local allowed = C_Map.CanSetUserWaypointOnMap(id)
	return not ns.Secret(allowed) and allowed == true
end

local function NativePlacement()
	local button = map.WorldMapTrackingPinButton
	local active = button and button.isActive
	return ns.Secret(active) or active == true
end

local function Name(pin)
	return pin.note == "" and L.MAP_ATLAS_PIN or (pin.note:gsub("|", "||"))
end

local function Coordinates(pin)
	return L.MAP_ATLAS_COORDS:format(pin.x * 100, pin.y * 100)
end

local function SetWaypoint(id, pin)
	if not (CanAct(id) and PinSlot(id, pin) and IsPin(pin)) then return end
	if not CanSetWaypoint(id) or not ns:GetModule("Waypoint").SetOnMap(id, pin.x * 100, pin.y * 100, Name(pin)) then
		ns.PrintAlways(L.MAP_ATLAS_NO_WAYPOINT)
	end
end

local function CloseEditor()
	if editor and editor:IsShown() then editor:Hide() end
end

local function SaveNote()
	local current = draft
	if not current then return end
	local id, pin = current.mapID, current.pin
	if not CanAct(id) then
		CloseEditor()
		return
	end

	local note = strtrim((editor.Note:GetText() or ""):gsub("%c", " "))
	if pin then
		if not PinSlot(id, pin) or not IsPin(pin) then
			CloseEditor()
			return
		end
		pin.note = note
	else
		if not CanSetWaypoint(id) then
			CloseEditor()
			return
		end
		local pins = MapPins(id)
		if not pins then
			pins = {}
			WorldMap.cdb.atlasPins[id] = pins
		end
		pins[#pins + 1] = { x = current.x, y = current.y, note = note }
	end
	CloseEditor()
	Atlas.Refresh()
end

local function CreateEditor()
	local frame = CreateFrame("Frame", nil, map, "DialogBorderTemplate")
	frame:Hide()
	frame:SetFrameStrata("FULLSCREEN_DIALOG")
	frame:SetSize(336, 124)
	frame:SetPoint("CENTER", map:GetCanvasContainer(), "CENTER")
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)

	frame.Title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	frame.Title:SetPoint("TOP", 0, -14)
	frame.Coords = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	frame.Coords:SetPoint("TOP", frame.Title, "BOTTOM", 0, -5)

	local note = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
	frame.Note = note
	note:SetAutoFocus(false)
	note:SetSize(284, 22)
	note:SetPoint("TOP", 2, -49)
	note:SetMaxLetters(NOTE_LIMIT)
	note:SetScript("OnEnterPressed", ns.Measured("Map atlas: save note", SaveNote))
	note:SetScript("OnEscapePressed", ns.Measured("Map atlas: cancel note", CloseEditor))

	local save = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	save:SetSize(114, 22)
	save:SetPoint("BOTTOMRIGHT", frame, "BOTTOM", -4, 13)
	save:SetText(SAVE)
	save:SetScript("OnClick", ns.Measured("Map atlas: save note", SaveNote))

	local cancel = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	cancel:SetSize(114, 22)
	cancel:SetPoint("BOTTOMLEFT", frame, "BOTTOM", 4, 13)
	cancel:SetText(CANCEL)
	cancel:SetScript("OnClick", ns.Measured("Map atlas: cancel note", CloseEditor))
	frame:SetScript("OnHide", ns.Measured("Map atlas: clear note focus", function()
		draft = nil
		note:ClearFocus()
	end))
	return frame
end

local function OpenEditor(id, point, edit)
	if not CanAct(id) then return end
	if edit and not (PinSlot(id, point) and IsPin(point)) then return end
	editor = editor or CreateEditor()
	draft = { mapID = id, x = point.x, y = point.y, pin = edit and point or nil }
	editor.Title:SetText(edit and L.MAP_ATLAS_EDIT or L.MAP_ATLAS_ADD)
	editor.Coords:SetText(Coordinates(point))
	editor.Note:SetText(edit and point.note or "")
	editor:Show()
	editor.Note:SetFocus()
	editor.Note:HighlightText()
end

local function RemovePin(id, pin)
	if not CanAct(id) then return end
	local slot = PinSlot(id, pin)
	if not slot then return end
	if draft and draft.pin == pin then CloseEditor() end
	local pins = MapPins(id)
	pins[slot] = nil
	if not next(pins) then WorldMap.cdb.atlasPins[id] = nil end
	Atlas.Refresh()
end

local function AddPinActions(menu, id, pin)
	local version = interactionVersion
	local function Add(label, action)
		menu:CreateButton(label, function()
			if interactionVersion == version then action(id, pin) end
		end)
	end
	Add(L.MAP_ATLAS_WAYPOINT, SetWaypoint)
	Add(L.MAP_ATLAS_EDIT, function() OpenEditor(id, pin, true) end)
	Add(L.MAP_ATLAS_REMOVE, RemovePin)
end

local function HideTooltip(marker)
	if GameTooltip:GetOwner() == marker then GameTooltip:Hide() end
end

local function ShowTooltip(marker)
	local pin = marker.pin
	if not pin then return end
	GameTooltip:SetOwner(marker, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, Name(pin), nil, true)
	GameTooltip:AddLine(Coordinates(pin), 0.75, 0.75, 0.75, true)
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip_AddInstructionLine(GameTooltip, L.MAP_ATLAS_PIN_CLICKS)
	GameTooltip:Show()
end

local function OpenPinMenu(marker, id, pin)
	if marker.pin ~= pin or not PinSlot(id, pin) then return end
	HideTooltip(marker)
	MenuUtil.CreateContextMenu(marker, function(_, root)
		root:CreateTitle(L.MAP_ATLAS_PIN)
		ns.AddSortedMenuEntries(root, function(menu) AddPinActions(menu, id, pin) end)
	end)
end

local function AcquireMarker()
	used = used + 1
	local marker = markers[used]
	if not marker then
		marker = CreateFrame("Frame", nil, layer)
		marker.owningMap = map
		marker:SetFrameLevel(layer:GetFrameLevel())
		marker:SetSize(PIN_SIZE, PIN_SIZE)
		marker:SetMouseClickEnabled(false)
		local icon = marker:CreateTexture(nil, "ARTWORK")
		icon:SetAllPoints()
		icon:SetAtlas("Waypoint-MapPin-Untracked")
		icon:SetDesaturated(true)
		icon:SetVertexColor(0.86, 0.62, 1)
		local highlight = marker:CreateTexture(nil, "HIGHLIGHT")
		highlight:SetAllPoints()
		highlight:SetAtlas("Waypoint-MapPin-Highlight")
		marker:SetScript("OnEnter", ns.Measured("Map atlas: pin tooltip", ShowTooltip))
		marker:SetScript("OnLeave", ns.Measured("Map atlas: hide tooltip", HideTooltip))
		marker:SetScript("OnHide", ns.Measured("Map atlas: hide tooltip", HideTooltip))
		markers[used] = marker
		atlasFrames[marker] = true
	end
	return marker
end

local function UpdateMouseMotion()
	if used == 0 then return end
	-- Yield hover and the cursor as well as clicks during native placement.
	local enabled = not (InCombatLockdown() or NativePlacement() or IsControlKeyDown() or IsShiftKeyDown())
	for i = 1, used do markers[i]:SetMouseMotionEnabled(enabled) end
end

local function Position()
	if used == 0 then return end
	local scale = ns.Number(map:GetCanvasScale())
	if not scale or scale <= 0 then return end
	local width, height = canvas:GetWidth(), canvas:GetHeight()
	for i = 1, used do
		local marker, pin = markers[i], markers[i].pin
		marker:SetScale(1 / scale)
		marker:ClearAllPoints()
		marker:SetPoint("CENTER", canvas, "TOPLEFT", width * pin.x * scale, -height * pin.y * scale)
	end
end

local function HideMarkers()
	for i = 1, used do
		local marker = markers[i]
		marker:Hide()
		marker.pin, marker.mapID = nil, nil
	end
	used = 0
end

local function InvalidateActions()
	interactionVersion = interactionVersion + 1
	pending = nil
end

function Atlas.Refresh()
	if not map then return end
	InvalidateActions()
	HideMarkers()
	if WorldMap.db.personalAtlas and map:IsShown() then
		local id = MapID()
		for _, pin in pairs(MapPins(id) or {}) do
			if IsPin(pin) then
				local marker = AcquireMarker()
				marker.pin, marker.mapID = pin, id
				marker:Show()
			end
		end
		Position()
		UpdateMouseMotion()
	else
		CloseEditor()
	end
end

local function AfterCanvasClick(id, action)
	-- The native canvas has distinguished a click from a drag. Let its navigation finish first.
	local token = {}
	pending = token
	ns.NextFrame("Map atlas: act after canvas click", function()
		if pending ~= token then return end
		pending = nil
		if CanAct(id) and not draft then action() end
	end)
end

local function IsPlaceHint(focus)
	-- Place labels have invisible, click-through hover rectangles over otherwise empty artwork.
	local owner = focus and focus.owningMap
	local symbol = not ns.Secret(owner) and owner == map and focus.symbol
	return type(symbol) == "table" and not ns.Secret(symbol) and not ns.Secret(symbol.hover) and symbol.hover == true
end

local function FindMarker(x, y)
	if used == 0 then return end
	-- Blizzard reports the canvas as the click receiver for our click-through markers.
	-- Convert its normalized click to the same zoomed UI units as the marker footprint.
	local scale = ns.Number(map:GetCanvasScale(), 0)
	local width = ns.Number(canvas:GetWidth(), 0) * scale
	local height = ns.Number(canvas:GetHeight(), 0) * scale
	if width <= 0 or height <= 0 then return end
	local nearest, bestDistance
	for i = used, 1, -1 do
		local marker = markers[i]
		local dx, dy = (x - marker.pin.x) * width, (y - marker.pin.y) * height
		if math.abs(dx) <= PIN_RADIUS and math.abs(dy) <= PIN_RADIUS then
			local distance = dx * dx + dy * dy
			if not bestDistance or distance < bestDistance then
				nearest, bestDistance = marker, distance
			end
		end
	end
	return nearest
end

local function CanvasClick(_, button, x, y)
	if button ~= "LeftButton" then return end
	local wasNativePlacement = nativePlacementOnPress
	nativePlacementOnPress = nil
	if wasNativePlacement or IsShiftKeyDown() or IsControlKeyDown() then return end
	local id = MapID()
	if not (CanAct(id) and not draft and not NativePlacement() and canvas:IsMouseOver()
		and IsCoordinate(x) and IsCoordinate(y)) then return end

	local alt, focus = IsAltKeyDown(), GetMouseFoci()[1]
	if ns.Secret(focus) or (focus and focus:IsForbidden()) then return end
	local canvasFocus = not focus or focus == map or focus == canvas or focus == map:GetCanvasContainer()
	local placeHint = not canvasFocus and IsPlaceHint(focus)
	local focusedMarker = atlasFrames[focus] and focus.mapID == id and focus
	if not (canvasFocus or placeHint or focusedMarker) then return end

	local marker = focusedMarker or FindMarker(x, y)
	if marker then
		local pin = marker.pin
		AfterCanvasClick(id, function()
			if alt then OpenPinMenu(marker, id, pin) else SetWaypoint(id, pin) end
		end)
	elseif alt and (placeHint or (canvasFocus and map:IsCanvasMouseFocus())) then
		local point = { x = x, y = y }
		AfterCanvasClick(id, function()
			if CanSetWaypoint(id) then OpenEditor(id, point) end
		end)
	end
end

local function CancelDraft()
	nativePlacementOnPress = nil
	InvalidateActions()
	CloseEditor()
end

function Atlas.Setup(worldMap)
	if map or not worldMap or type(worldMap.ProcessCanvasClickHandlers) ~= "function" then return end
	map = worldMap
	canvas = map:GetCanvas()
	layer = CreateFrame("Frame", nil, canvas)
	layer:SetAllPoints(canvas)
	-- Keep native pins and the other interactive map symbols above Atlas pins.
	local levels = map:GetPinFrameLevelsManager()
	local level = levels and ns.Number(levels:GetFrameLevelStart(PIN_LEVEL))
	if level then layer:SetFrameLevel(level) end

	-- A native waypoint can deactivate its placement button synchronously during the click.
	map:GetCanvasContainer():HookScript("OnMouseDown", ns.Measured("Map atlas: capture native placement", function(_, button)
		if button == "LeftButton" then nativePlacementOnPress = NativePlacement() end
	end))
	hooksecurefunc(map, "ProcessCanvasClickHandlers", ns.Measured("Map atlas: canvas click", CanvasClick))
	hooksecurefunc(map, "OnMapChanged", ns.Measured("Map atlas: change map", function()
		CancelDraft()
		Atlas.Refresh()
	end))
	local position = ns.Measured("Map atlas: position pins", Position)
	hooksecurefunc(map, "OnCanvasScaleChanged", position)
	hooksecurefunc(map, "OnCanvasSizeChanged", position)
	map:HookScript("OnShow", ns.Measured("Map atlas: show pins", Atlas.Refresh))
	map:HookScript("OnHide", ns.Measured("Map atlas: hide pins", function()
		CancelDraft()
		HideMarkers()
	end))
	if map.WorldMapTrackingPinButton then
		hooksecurefunc(map.WorldMapTrackingPinButton, "SetActive", ns.Measured("Map atlas: native placement", UpdateMouseMotion))
	end
	local events = CreateFrame("Frame")
	events:RegisterEvent("MODIFIER_STATE_CHANGED")
	events:RegisterEvent("PLAYER_REGEN_DISABLED")
	events:RegisterEvent("PLAYER_REGEN_ENABLED")
	events:SetScript("OnEvent", ns.Measured("Map atlas: input state", function(_, event)
		if event == "PLAYER_REGEN_DISABLED" then CancelDraft() end
		UpdateMouseMotion()
	end))

	Atlas.Refresh()
end

ns.AddMapFilterEntry(function(root)
	local atlas = ns.CreateOptionCheckbox(root, L.MAP_ATLAS, "WorldMap", "personalAtlas", L.MAP_ATLAS_DESC)
	atlas:CreateTitle(L.MAP_ATLAS_ADD_HINT)
	local id = MapID()
	if not CanAct(id) then return end
	local pins = MapPins(id)
	if not pins then return end
	local list
	for _, pin in pairs(pins) do
		if IsPin(pin) then
			if not list then
				list = atlas:CreateButton(L.MAP_ATLAS_THIS_MAP)
				list:SetScrollMode(280)
			end
			local entry = list:CreateButton(("%s (%s)"):format(Name(pin), Coordinates(pin)))
			ns.AddSortedMenuEntries(entry, function(menu) AddPinActions(menu, id, pin) end)
		end
	end
end)
