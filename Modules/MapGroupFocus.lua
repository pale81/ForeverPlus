-- World map group focus: a small button below the route planner button hides every symbol on
-- the world map (Blizzard pins, ForeverPlus layers, other addons' pins) and marks the group
-- members with large, gently pulsing class-coloured rings.
-- Blizzard's group pin stays untouched: its AddUnit takes secret values only when untainted,
-- so resizing it from here would taint it. Blizzard pins are only faded (alpha, no Hide/Show),
-- so none of their Lua runs on our path. Hidden symbols take no mouse; a click-only shield
-- above them hands clicks on to the map (zoom, pan, zone clicks).
local _, ns = ...
local L = ns.L

local Focus = {}
ns.MapGroupFocus = Focus

local BUTTON_ICON = [[Interface\Icons\achievement_guildperk_havegroup]]
local ROUND_MASK = [[Interface\CharacterFrame\TempPortraitAlphaMask]]
local RING_TEXTURE = [[Interface\Minimap\UI-Minimap-Ping-Expand]]
local MARKER_SIZE = 22
local SHIELD_LEVEL = 9500
local UPDATE_INTERVAL = 0.1

-- Map art and the group itself stay visible.
local KEEP_TEMPLATES = {
	GroupMembersPinTemplate = true,
	MapExplorationPinTemplate = true,
	FogOfWarPinTemplate = true,
	MapHighlightPinTemplate = true,
}

local active = false
local button, shield, routeHooked
local saved = {} -- frame -> original alpha (and mouse state for Blizzard pins)
local markers = {}
local elapsed = 0

local function Enabled()
	local db = ns:GetModule("WorldMap").db
	return not (db and db.groupFocus == false)
end
Focus.Enabled = Enabled

function Focus.IsActive()
	return active
end

-- Unit tokens of the other group members (raid or party), never the player.
function Focus.Units()
	local units = {}
	local prefix, count
	if IsInRaid() then
		prefix, count = "raid", ns.Number(GetNumGroupMembers(), 0)
	elseif IsInGroup() then
		prefix, count = "party", ns.Number(GetNumSubgroupMembers(), 0)
	else
		return units
	end
	for i = 1, count do
		local unit = prefix .. i
		local isPlayer = UnitIsUnit(unit, "player")
		if ns.Secret(isPlayer) or not isPlayer then
			units[#units + 1] = unit
		end
	end
	return units
end

-- Whether a child frame of the map canvas is a symbol to hide.
function Focus.ShouldHide(frame)
	if frame == shield then
		return false
	end
	local template = frame.pinTemplate
	if template then
		return not KEEP_TEMPLATES[template]
	end
	-- Blizzard's map tiles are canvas children without a pin template.
	return type(frame.SetMapAndLayer) ~= "function"
end

-- Hidden symbols take no mouse: no tooltips, and the map keeps the mouse focus it needs for
-- zone names and highlights. Addon layers hold their symbols as child frames.
local function MuteMouse(frame, entry, deep)
	if not entry then
		entry = {}
		saved[frame] = entry
	end
	-- Protected frames (secure buttons of other addons) cannot be changed in combat.
	if entry.click == nil and frame.IsMouseClickEnabled and not frame:IsProtected() then
		entry.click = frame:IsMouseClickEnabled()
		entry.motion = frame:IsMouseMotionEnabled()
		frame:SetMouseClickEnabled(false)
		frame:SetMouseMotionEnabled(false)
	end
	if deep and frame.GetChildren then
		for _, child in ipairs({ frame:GetChildren() }) do
			MuteMouse(child, saved[child], true)
		end
	end
end

local function HideFrame(frame, rescale)
	local entry = saved[frame]
	if not entry then
		entry = { alpha = ns.Number(frame:GetAlpha(), 1) }
		saved[frame] = entry
	elseif rescale and frame.alphaFactor then
		-- Blizzard just put its own zoom alpha back: remember that one for later.
		local alpha = ns.Number(frame:GetAlpha(), 0)
		if alpha > 0 then
			entry.alpha = alpha
		end
	end
	if ns.Number(frame:GetAlpha(), 1) ~= 0 then
		frame:SetAlpha(0)
	end
	-- Blizzard pins: only the pin itself, nothing inside.
	MuteMouse(frame, entry, not frame.pinTemplate)
end

function Focus.HideSymbols(canvas, rescale)
	local children = { canvas:GetChildren() }
	for _, frame in ipairs(children) do
		if Focus.ShouldHide(frame) then
			HideFrame(frame, rescale)
		end
	end
end

function Focus.RestoreSymbols()
	for frame, entry in pairs(saved) do
		if entry.alpha then
			frame:SetAlpha(entry.alpha)
		end
		if entry.click ~= nil then
			frame:SetMouseClickEnabled(entry.click)
			frame:SetMouseMotionEnabled(entry.motion)
		end
	end
	wipe(saved)
end

local function ClassColor(unit)
	local _, classFile = UnitClass(unit)
	if classFile and not ns.Secret(classFile) and C_ClassColor and C_ClassColor.GetClassColor then
		local color = C_ClassColor.GetClassColor(classFile)
		if color then
			return color:GetRGB()
		end
	end
	return 1, 0.82, 0
end

local function MarkerTooltip(self)
	if not self.unit then
		return
	end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(UnitName(self.unit) or self.unit, self.r, self.g, self.b)
	GameTooltip:Show()
end

local function CreateMarker()
	local marker = CreateFrame("Frame", nil, shield)
	marker:SetSize(MARKER_SIZE, MARKER_SIZE)
	marker:EnableMouse(true)
	marker:SetPropagateMouseClicks(true)

	marker.Ring = marker:CreateTexture(nil, "BACKGROUND")
	marker.Ring:SetPoint("CENTER")
	marker.Ring:SetSize(MARKER_SIZE * 2, MARKER_SIZE * 2)
	marker.Ring:SetTexture(RING_TEXTURE)
	marker.Ring:SetBlendMode("ADD")

	marker.Border = marker:CreateTexture(nil, "ARTWORK")
	marker.Border:SetAllPoints()
	marker.Border:SetTexture(ROUND_MASK)
	marker.Border:SetVertexColor(0, 0, 0, 0.9)

	marker.Dot = marker:CreateTexture(nil, "ARTWORK", nil, 1)
	marker.Dot:SetPoint("CENTER")
	marker.Dot:SetSize(MARKER_SIZE - 4, MARKER_SIZE - 4)
	marker.Dot:SetTexture(ROUND_MASK)

	-- Gentle pulse: the ring breathes, the marker grows a little.
	local pulse = marker:CreateAnimationGroup()
	pulse:SetLooping("BOUNCE")
	local grow = pulse:CreateAnimation("Scale")
	grow:SetScaleFrom(1, 1)
	grow:SetScaleTo(1.18, 1.18)
	grow:SetDuration(0.7)
	grow:SetSmoothing("IN_OUT")
	local ring = pulse:CreateAnimation("Alpha")
	ring:SetTarget(marker.Ring)
	ring:SetFromAlpha(0.35)
	ring:SetToAlpha(1)
	ring:SetDuration(0.7)
	ring:SetSmoothing("IN_OUT")
	marker.Pulse = pulse

	marker:SetScript("OnEnter", ns.Measured("Group focus: marker tooltip", MarkerTooltip))
	marker:SetScript("OnLeave", GameTooltip_Hide)
	return marker
end

local function UpdateMarkers()
	local mapID = ns.Number(WorldMapFrame:GetMapID())
	local canvas = WorldMapFrame:GetCanvas()
	local width, height = ns.Number(canvas:GetWidth(), 0), ns.Number(canvas:GetHeight(), 0)
	local scale = 1 / ns.Number(WorldMapFrame:GetCanvasScale(), 1)
	local used = 0
	if mapID and width > 0 and height > 0 then
		for _, unit in ipairs(Focus.Units()) do
			local position = C_Map.GetPlayerMapPosition(mapID, unit)
			local x, y
			if position and not ns.Secret(position) then
				x, y = position:GetXY()
				x, y = ns.Number(x), ns.Number(y)
			end
			if x and y and (x > 0 or y > 0) then
				used = used + 1
				local marker = markers[used] or CreateMarker()
				markers[used] = marker
				marker.unit = unit
				marker.r, marker.g, marker.b = ClassColor(unit)
				marker.Dot:SetVertexColor(marker.r, marker.g, marker.b)
				marker.Ring:SetVertexColor(marker.r, marker.g, marker.b)
				marker:SetScale(scale)
				marker:ClearAllPoints()
				marker:SetPoint("CENTER", canvas, "TOPLEFT", width * x / scale, -height * y / scale)
				marker:Show()
				if not marker.Pulse:IsPlaying() then
					marker.Pulse:Play()
				end
			end
		end
	end
	for i = used + 1, #markers do
		markers[i]:Hide()
		markers[i].unit = nil
	end
end

local function Refresh(rescale)
	if not (active and shield and WorldMapFrame:IsShown()) then
		return
	end
	Focus.HideSymbols(WorldMapFrame:GetCanvas(), rescale)
	UpdateMarkers()
end

local function OnUpdate(_, dt)
	elapsed = elapsed + dt
	if elapsed < UPDATE_INTERVAL then
		return
	end
	elapsed = 0
	Refresh()
end

local function EnsureShield()
	if shield then
		return
	end
	shield = CreateFrame("Frame", nil, WorldMapFrame:GetCanvas())
	shield:SetAllPoints(WorldMapFrame:GetCanvas())
	shield:SetFrameLevel(SHIELD_LEVEL)
	-- Catches clicks on symbols that were missed and hands them on to the map. No mouse
	-- motion: Blizzard shows zone names and highlights only while the map has the motion focus.
	shield:SetMouseClickEnabled(true)
	shield:SetMouseMotionEnabled(false)
	shield:SetPropagateMouseClicks(true)
	ns.SetUpdate(shield, "Group focus: update", OnUpdate)
	shield:Hide()
end

local function UpdateButton()
	if button then
		button.ActiveTexture:SetShown(active)
	end
end

function Focus.SetActive(on)
	on = on and Enabled() and true or false
	if on == active then
		return
	end
	active = on
	if on then
		EnsureShield()
		shield:Show()
		elapsed = 0
		Refresh()
	else
		if shield then
			shield:Hide()
		end
		for _, marker in ipairs(markers) do
			marker:Hide()
			marker.Pulse:Stop()
		end
		Focus.RestoreSymbols()
	end
	UpdateButton()
end

local PositionButton

local function OnRouteButtonShown()
	PositionButton()
end

function PositionButton()
	if not button then
		return
	end
	button:ClearAllPoints()
	-- The route planner may create its button after this one.
	local route = rawget(_G, "ForeverPlusWorldMapRouteButton")
	if route and not routeHooked then
		routeHooked = true
		local hook = ns.Measured("Group focus: route button", OnRouteButtonShown)
		route:HookScript("OnShow", hook)
		route:HookScript("OnHide", hook)
	end
	local anchor
	if route and route:IsShown() then
		anchor = route
	elseif WorldMapFrame.WorldMapTrackingPinButton and WorldMapFrame.WorldMapTrackingPinButton:IsShown() then
		anchor = WorldMapFrame.WorldMapTrackingPinButton
	elseif WorldMapFrame.WorldMapTrackingOptionsButton and WorldMapFrame.WorldMapTrackingOptionsButton:IsShown() then
		anchor = WorldMapFrame.WorldMapTrackingOptionsButton
	end
	if anchor then
		button:SetPoint("TOP", anchor, "BOTTOM", 0, 0)
	else
		button:SetPoint("TOPRIGHT", WorldMapFrame:GetCanvasContainer(), "TOPRIGHT", -4, -66)
	end
end

-- Same look as the route planner button (WorldMapTrackingPinButton style).
local function CreateButton()
	local container = WorldMapFrame:GetCanvasContainer()
	button = CreateFrame("Button", nil, container)
	button:SetSize(32, 32)
	button:SetFrameStrata("HIGH")

	local background = button:CreateTexture(nil, "BACKGROUND")
	background:SetSize(25, 25)
	background:SetPoint("TOPLEFT", 3, -4)
	background:SetTexture([[Interface\Minimap\UI-Minimap-Background]])

	button.Icon = button:CreateTexture(nil, "ARTWORK")
	button.Icon:SetSize(20, 20)
	button.Icon:SetPoint("TOPLEFT", 7, -6)
	button.Icon:SetTexture(BUTTON_ICON)
	button.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local mask = button:CreateMaskTexture()
	mask:SetAllPoints(button.Icon)
	mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	button.Icon:AddMaskTexture(mask)

	local border = button:CreateTexture(nil, "OVERLAY", nil, 1)
	border:SetSize(54, 54)
	border:SetPoint("TOPLEFT", 0, 0)
	border:SetTexture([[Interface\Minimap\MiniMap-TrackingBorder]])

	button.ActiveTexture = button:CreateTexture(nil, "OVERLAY", nil, 2)
	button.ActiveTexture:SetSize(37, 37)
	button.ActiveTexture:SetPoint("TOPLEFT", border, "TOPLEFT", -2, 1)
	button.ActiveTexture:SetTexture([[Interface\Minimap\UI-Minimap-ZoomButton-Toggle]])
	button.ActiveTexture:SetBlendMode("ADD")
	button.ActiveTexture:Hide()

	local highlight = button:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints()
	highlight:SetBlendMode("ADD")
	highlight:SetTexture([[Interface\Minimap\UI-Minimap-ZoomButton-Highlight]])

	button:SetScript("OnMouseDown", function(self)
		self.Icon:SetPoint("TOPLEFT", 8, -8)
	end)
	button:SetScript("OnMouseUp", function(self)
		self.Icon:SetPoint("TOPLEFT", 7, -6)
	end)
	button:SetScript("OnClick", ns.Measured("Group focus: button", function()
		Focus.SetActive(not active)
	end))
	button:SetScript("OnEnter", ns.Measured("Group focus: button tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, L.MAP_GROUP_FOCUS)
		GameTooltip_AddNormalLine(GameTooltip, L.MAP_GROUP_FOCUS_DESC)
		if not IsInGroup() then
			GameTooltip_AddDisabledLine(GameTooltip, L.MAP_GROUP_FOCUS_NO_GROUP)
		end
		GameTooltip:Show()
	end))
	button:SetScript("OnLeave", GameTooltip_Hide)
end

function Focus.Apply()
	if not button then
		return
	end
	local enabled = Enabled()
	if not enabled then
		Focus.SetActive(false)
	end
	button:SetShown(enabled)
	PositionButton()
end

function Focus.Setup()
	if button or not (WorldMapFrame and WorldMapFrame.GetCanvas) then
		return
	end
	CreateButton()
	local reposition = ns.Measured("Group focus: reposition", function()
		PositionButton()
		Refresh(true)
	end)
	WorldMapFrame:HookScript("OnShow", reposition)
	for _, method in ipairs({ "OnMapChanged", "OnCanvasScaleChanged", "OnCanvasSizeChanged" }) do
		if type(WorldMapFrame[method]) == "function" then
			hooksecurefunc(WorldMapFrame, method, reposition)
		end
	end
	Focus.Apply()
end

ns.AddMapFilterEntry(function(root)
	ns.CreateOptionCheckbox(root, L.MAP_GROUP_FOCUS_OPTION, "WorldMap", "groupFocus", L.MAP_GROUP_FOCUS_OPTION_DESC)
end)
