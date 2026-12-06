-- Route planner World Map overlay: cartographic curved/dashed routes with dark
-- casing, directional chevrons, circular masked step medallions, and goal marker.
local _, ns = ...
local L = ns.L
local P = ns.RoutePlannerPrivate
local RoutePlanner = P.RoutePlanner

local WALK_ICON = 132535
local FLIGHT_ATLAS = "taxinode_neutral"
local SHIP_ICON = [[Interface\Icons\INV_Misc_Anchor]]
local AIRSHIP_ICON = [[Interface\Icons\INV_Misc_Toy_05]]
local ROUND_MASK = [[Interface\CharacterFrame\TempPortraitAlphaMask]]
local GOAL_PIN_ATLAS = "Waypoint-MapPin-Tracked"
local ACTION_GLOW = [[Interface\Buttons\UI-ActionButton-Border]]

-- Cartographic palette with high legibility on both bright parchment and dark zones.
local LINE_COLORS = {
	walk = { 0.46, 0.88, 0.42, 0.95 },
	flight = { 0.98, 0.80, 0.28, 0.96 },
	transport = { 0.36, 0.80, 0.98, 0.96 },
	teleport = { 0.80, 0.54, 1.00, 0.96 },
	hearth = { 0.80, 0.54, 1.00, 0.96 },
}
local CASING_COLOR = { 0.07, 0.05, 0.04, 0.72 }
local ACTIVE_RING_COLOR = { 1.00, 0.86, 0.36, 1.00 }

local mapLayer
local casingLines, mainLines, arrowLines, mapMarkers = {}, {}, {}, {}
local usedCasing, usedMain, usedArrows, usedMarkers = 0, 0, 0, 0
local goalMarker

local function HasAtlas(name)
	return name and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil or false
end

local function ApplyIconBorder(parent, size)
	local border = parent:CreateTexture(nil, "OVERLAY", nil, 1)
	border:SetPoint("TOPLEFT", -2, 2)
	border:SetPoint("BOTTOMRIGHT", 2, -2)
	if border.SetAtlas and HasAtlas("UI-Frame-IconBorder") then
		border:SetAtlas("UI-Frame-IconBorder")
	else
		border:SetColorTexture(ns.PANEL_BORDER[1], ns.PANEL_BORDER[2], ns.PANEL_BORDER[3], 0.85)
		border:SetSize(size + 2, size + 2)
	end
	return border
end

local function ApplyActionGlow(parent)
	local glow = parent:CreateTexture(nil, "OVERLAY", nil, 2)
	glow:SetPoint("TOPLEFT", -9, 9)
	glow:SetPoint("BOTTOMRIGHT", 9, -9)
	glow:SetTexture(ACTION_GLOW)
	glow:SetBlendMode("ADD")
	glow:SetVertexColor(1.0, 0.84, 0.28, 0.92)
	glow:Hide()
	return glow
end

local function PlayClickSound(on)
	if PlaySound and SOUNDKIT then
		local kit = on and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF
		if kit then
			PlaySound(kit)
		end
	end
end

local function SetIconTexture(tex, step)
	if not (tex and step) then
		return
	end
	if (step.kind == "teleport" or step.kind == "hearth") and step.spellOrItem and step.spellOrItem.icon then
		tex:SetTexture(step.spellOrItem.icon)
		tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		return
	elseif step.kind == "flight" then
		if tex.SetAtlas and HasAtlas(FLIGHT_ATLAS) then
			tex:SetTexCoord(0, 1, 0, 1)
			tex:SetAtlas(FLIGHT_ATLAS)
			return
		end
		tex:SetTexture(132161)
		tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		return
	elseif step.kind == "transport" then
		tex:SetTexture(step.transportKind == "airship" and AIRSHIP_ICON or SHIP_ICON)
		tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		return
	end
	tex:SetTexture(WALK_ICON)
	tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
end

local function StepDetailText(step)
	if not step then
		return ""
	end
	if step.kind == "walk" and step.distanceYards then
		return L.WAYPOINT_DISTANCE:format(step.distanceYards)
	elseif step.kind == "flight" or step.kind == "transport" then
		return step.measured and L.ROUTE_TIME_MEASURED or L.ROUTE_TIME_ESTIMATED
	elseif step.kind == "hearth" or step.kind == "teleport" then
		return L.ROUTE_CLICK_TO_CAST
	end
	return ""
end

local function ClearMapOverlay()
	for i = 1, usedCasing do
		casingLines[i]:Hide()
	end
	usedCasing = 0
	for i = 1, usedMain do
		mainLines[i]:Hide()
	end
	usedMain = 0
	for i = 1, usedArrows do
		arrowLines[i]:Hide()
	end
	usedArrows = 0
	for i = 1, usedMarkers do
		mapMarkers[i]:Hide()
	end
	usedMarkers = 0
	if goalMarker then
		goalMarker:Hide()
	end
end

local function AcquireLineFrom(pool, used, sublevel)
	used = used + 1
	local line = pool[used]
	if not line then
		line = mapLayer:CreateLine(nil, "ARTWORK", nil, sublevel)
		pool[used] = line
	end
	return line, used
end

local function DrawCasedSegment(canvas, x1, y1, x2, y2, thickness, color, isArrow)
	local cLine
	if isArrow then
		cLine, usedArrows = AcquireLineFrom(arrowLines, usedArrows, 2)
		cLine:SetColorTexture(CASING_COLOR[1], CASING_COLOR[2], CASING_COLOR[3], CASING_COLOR[4])
		cLine:SetThickness(thickness + 2.4)
		cLine:SetStartPoint("TOPLEFT", canvas, x1, y1)
		cLine:SetEndPoint("TOPLEFT", canvas, x2, y2)
		cLine:Show()
		local mLine
		mLine, usedArrows = AcquireLineFrom(arrowLines, usedArrows, 3)
		mLine:SetColorTexture(color[1], color[2], color[3], color[4])
		mLine:SetThickness(thickness)
		mLine:SetStartPoint("TOPLEFT", canvas, x1, y1)
		mLine:SetEndPoint("TOPLEFT", canvas, x2, y2)
		mLine:Show()
		return
	end
	cLine, usedCasing = AcquireLineFrom(casingLines, usedCasing, 0)
	cLine:SetColorTexture(CASING_COLOR[1], CASING_COLOR[2], CASING_COLOR[3], CASING_COLOR[4])
	cLine:SetThickness(thickness + 2.6)
	cLine:SetStartPoint("TOPLEFT", canvas, x1, y1)
	cLine:SetEndPoint("TOPLEFT", canvas, x2, y2)
	cLine:Show()

	local mLine
	mLine, usedMain = AcquireLineFrom(mainLines, usedMain, 1)
	mLine:SetColorTexture(color[1], color[2], color[3], color[4])
	mLine:SetThickness(thickness)
	mLine:SetStartPoint("TOPLEFT", canvas, x1, y1)
	mLine:SetEndPoint("TOPLEFT", canvas, x2, y2)
	mLine:Show()
end

-- Evaluates a quadratic Bezier point at t in [0, 1].
local function QuadBezier(t, x1, y1, cx, cy, x2, y2)
	local u = 1 - t
	return u * u * x1 + 2 * u * t * cx + t * t * x2,
		u * u * y1 + 2 * u * t * cy + t * t * y2
end

local function DrawRouteLeg(canvas, sx1, sy1, sx2, sy2, step, scale)
	local dx, dy = sx2 - sx1, sy2 - sy1
	local pixelLen = math.sqrt(dx * dx + dy * dy)
	if pixelLen < 3 then
		return
	end
	local color = LINE_COLORS[step.kind] or LINE_COLORS.walk
	local thickness = math.max(1.8, 2.8 * scale)
	local curved = step.kind == "flight" or step.kind == "transport" or step.kind == "teleport" or step.kind == "hearth"
	local dashed = step.kind == "flight" or step.kind == "teleport" or step.kind == "hearth"

	-- Quadratic control point gently arched upward/outward like flight-map arcs.
	local mx, my = (sx1 + sx2) * 0.5, (sy1 + sy2) * 0.5
	local cx, cy = mx, my
	if curved then
		local nx, ny = -dy / pixelLen, dx / pixelLen
		-- Keep the arch arching predominantly "up" (positive Y on screen) for a natural flight arc.
		if ny < 0 then
			nx, ny = -nx, -ny
		end
		local lift = math.min(44 * scale, math.max(10 * scale, pixelLen * (step.kind == "flight" and 0.16 or 0.12)))
		cx, cy = mx + nx * lift, my + ny * lift
	end

	local segCount
	if dashed then
		local dashStride = math.max(10 * scale, 12 * scale)
		segCount = math.max(3, math.min(28, math.floor(pixelLen / dashStride + 0.5)))
	elseif curved then
		segCount = math.max(6, math.min(16, math.floor(pixelLen / (26 * scale) + 0.5)))
	else
		segCount = 1
	end

	for s = 0, segCount - 1 do
		local t0 = s / segCount
		local t1 = (s + 1) / segCount
		if dashed then
			-- 62% dash, 38% gap for a crisp cartographic dashed arc.
			t1 = t0 + (t1 - t0) * 0.62
		end
		local ax, ay = QuadBezier(t0, sx1, sy1, cx, cy, sx2, sy2)
		local bx, by = QuadBezier(t1, sx1, sy1, cx, cy, sx2, sy2)
		DrawCasedSegment(canvas, ax, ay, bx, by, thickness, color, false)
	end

	-- Directional chevron at the arc midpoint for segments long enough to read cleanly.
	if pixelLen >= 42 * scale then
		local tipX, tipY = QuadBezier(0.54, sx1, sy1, cx, cy, sx2, sy2)
		local backX, backY = QuadBezier(0.46, sx1, sy1, cx, cy, sx2, sy2)
		local tdx, tdy = tipX - backX, tipY - backY
		local tLen = math.sqrt(tdx * tdx + tdy * tdy)
		if tLen > 0.001 then
			local ux, uy = tdx / tLen, tdy / tLen
			local px, py = -uy, ux
			local headLen = 6.5 * scale
			local wing = 4.6 * scale
			local leftX = tipX - ux * headLen + px * wing
			local leftY = tipY - uy * headLen + py * wing
			local rightX = tipX - ux * headLen - px * wing
			local rightY = tipY - uy * headLen - py * wing
			DrawCasedSegment(canvas, leftX, leftY, tipX, tipY, thickness, color, true)
			DrawCasedSegment(canvas, rightX, rightY, tipX, tipY, thickness, color, true)
		end
	end
end

local function AcquireMarker()
	usedMarkers = usedMarkers + 1
	local marker = mapMarkers[usedMarkers]
	if not marker then
		marker = CreateFrame("Button", nil, mapLayer)
		marker:SetSize(24, 24)
		marker.owningMap = WorldMapFrame
		marker:RegisterForClicks("LeftButtonUp")

		-- Outer colored medallion ring.
		marker.Ring = marker:CreateTexture(nil, "BACKGROUND", nil, 0)
		marker.Ring:SetPoint("TOPLEFT", -1, 1)
		marker.Ring:SetPoint("BOTTOMRIGHT", 1, -1)
		marker.Ring:SetTexture(ROUND_MASK)

		-- Dark inner disc behind the circular icon.
		marker.Bg = marker:CreateTexture(nil, "BACKGROUND", nil, 1)
		marker.Bg:SetPoint("TOPLEFT", 1, -1)
		marker.Bg:SetPoint("BOTTOMRIGHT", -1, 1)
		marker.Bg:SetTexture(ROUND_MASK)
		marker.Bg:SetVertexColor(0.08, 0.09, 0.13, 0.96)

		-- Circular masked step icon (no square corners poking out).
		marker.Icon = marker:CreateTexture(nil, "ARTWORK")
		marker.Icon:SetPoint("TOPLEFT", 3, -3)
		marker.Icon:SetPoint("BOTTOMRIGHT", -3, 3)
		marker.Mask = marker:CreateMaskTexture()
		marker.Mask:SetAllPoints(marker.Icon)
		marker.Mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		marker.Icon:AddMaskTexture(marker.Mask)

		-- Numbered corner badge with dark disc + gold rim.
		marker.Badge = CreateFrame("Frame", nil, marker)
		marker.Badge:SetSize(14, 14)
		marker.Badge:SetPoint("BOTTOMRIGHT", 4, -4)
		marker.Badge:SetFrameLevel(marker:GetFrameLevel() + 3)
		marker.BadgeRim = marker.Badge:CreateTexture(nil, "BACKGROUND", nil, 0)
		marker.BadgeRim:SetAllPoints()
		marker.BadgeRim:SetTexture(ROUND_MASK)
		marker.BadgeRim:SetVertexColor(0.86, 0.68, 0.34, 0.98)
		marker.BadgeFill = marker.Badge:CreateTexture(nil, "BACKGROUND", nil, 1)
		marker.BadgeFill:SetPoint("TOPLEFT", 1, -1)
		marker.BadgeFill:SetPoint("BOTTOMRIGHT", -1, 1)
		marker.BadgeFill:SetTexture(ROUND_MASK)
		marker.BadgeFill:SetVertexColor(0.09, 0.10, 0.14, 0.98)
		marker.Num = marker.Badge:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		marker.Num:SetPoint("CENTER", 0, 0)
		marker.Num:SetFont(ns.GetFontFace(), 9, "OUTLINE")

		marker:SetScript("OnClick", ns.Measured("RoutePlanner: map marker click", function(self)
			local step = self.step
			if not (step and WorldMapFrame and WorldMapFrame.SetMapID) or InCombatLockdown() then
				return
			end
			local focus = (step.kind == "walk" and step.to) or step.from or step.to
			if focus and focus.mapID then
				WorldMapFrame:SetMapID(focus.mapID)
			end
		end))
		marker:SetScript("OnEnter", ns.Measured("RoutePlanner: map marker tooltip", function(self)
			if not self.step then
				return
			end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, ("%d. %s"):format(self.stepIndex or 1, self.step.label or ""))
			local detail = StepDetailText(self.step)
			if detail ~= "" then
				GameTooltip_AddNormalLine(GameTooltip, ("%s · %s"):format(
					P.FormatDuration(self.step.seconds, not self.step.measured), detail))
			end
			GameTooltip_AddInstructionLine(GameTooltip, L.ROUTE_STEP_MAP_HINT)
			GameTooltip:Show()
		end))
		marker:SetScript("OnLeave", GameTooltip_Hide)
		mapMarkers[usedMarkers] = marker
	end
	return marker
end

local function EnsureGoalMarker()
	if goalMarker then
		return goalMarker
	end
	goalMarker = CreateFrame("Frame", nil, mapLayer)
	goalMarker:SetSize(22, 22)
	goalMarker.owningMap = WorldMapFrame
	goalMarker.Icon = goalMarker:CreateTexture(nil, "OVERLAY")
	goalMarker.Icon:SetAllPoints()
	if goalMarker.Icon.SetAtlas and HasAtlas(GOAL_PIN_ATLAS) then
		goalMarker.Icon:SetAtlas(GOAL_PIN_ATLAS)
	else
		goalMarker.Icon:SetTexture(ROUND_MASK)
		goalMarker.Icon:SetVertexColor(1, 0.82, 0.25, 0.95)
	end
	goalMarker:SetScript("OnEnter", ns.Measured("RoutePlanner: goal pin tooltip", function(self)
		if not self.goal then
			return
		end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, self.goal.name or L.ROUTE_TITLE)
		RoutePlanner.AddTooltipLines(GameTooltip)
		GameTooltip:Show()
	end))
	goalMarker:SetScript("OnLeave", GameTooltip_Hide)
	return goalMarker
end

local function EnsureMapLayer()
	if mapLayer or not (WorldMapFrame and WorldMapFrame.GetCanvas) then
		return mapLayer
	end
	local canvas = WorldMapFrame:GetCanvas()
	if not canvas then
		return nil
	end
	mapLayer = CreateFrame("Frame", nil, canvas)
	mapLayer:SetAllPoints(canvas)
	local levels = WorldMapFrame.GetPinFrameLevelsManager and WorldMapFrame:GetPinFrameLevelsManager()
	local level = levels and ns.Number(levels:GetFrameLevelStart("PIN_FRAME_LEVEL_WAYPOINT_LOCATION"))
	if level and level > 1 then
		mapLayer:SetFrameLevel(level - 1)
	end
	return mapLayer
end

function P.DrawMapOverlay()
	ClearMapOverlay()
	local db = RoutePlanner.db
	if not (db and db.enabled and db.mapOverlay and WorldMapFrame and WorldMapFrame:IsShown()) then
		return
	end
	local route = P.GetActiveRoute()
	if not (route and route.reachable and #route.steps > 0) then
		return
	end
	if not EnsureMapLayer() then
		return
	end
	local mapID = ns.Number(WorldMapFrame:GetMapID())
	local canvas = WorldMapFrame:GetCanvas()
	local width = canvas and ns.Number(canvas:GetWidth(), 0) or 0
	local height = canvas and ns.Number(canvas:GetHeight(), 0) or 0
	local canvasScale = ns.Number(WorldMapFrame.GetCanvasScale and WorldMapFrame:GetCanvasScale(), 1)
	if canvasScale <= 0 then
		canvasScale = 1
	end
	local scale = 1 / canvasScale
	if not mapID or width <= 0 or height <= 0 then
		return
	end

	local activeIdx = P.ActiveStepIndex(route)
	for index, step in ipairs(route.steps) do
		local x1, y1 = P.ProjectToMap(step.from, mapID)
		local x2, y2 = P.ProjectToMap(step.to, mapID)
		if x1 and y1 and x2 and y2 then
			DrawRouteLeg(canvas, width * x1, -height * y1, width * x2, -height * y2, step, scale)
		end
		local mx, my = x1, y1
		if not mx and x2 and y2 then
			mx, my = x2, y2
		end
		if mx and my and not (index == 1 and step.kind == "walk") then
			local marker = AcquireMarker()
			marker.step = step
			marker.stepIndex = index
			local ring = index == activeIdx and ACTIVE_RING_COLOR or (LINE_COLORS[step.kind] or LINE_COLORS.walk)
			marker.Ring:SetVertexColor(ring[1], ring[2], ring[3], ring[4])
			marker:SetScale(scale)
			marker:ClearAllPoints()
			marker:SetPoint("CENTER", canvas, "TOPLEFT", width * mx / scale, -height * my / scale)
			SetIconTexture(marker.Icon, step)
			marker.Num:SetText(index)
			marker:EnableMouse(true)
			marker:Show()
		end
	end

	-- Show a clean destination pin on overview maps where Blizzard's user pin is not rendered.
	if route.goal and route.goal.mapID ~= mapID then
		local gx, gy = P.ProjectToMap(route.goal, mapID)
		if gx and gy then
			local pin = EnsureGoalMarker()
			pin.goal = route.goal
			pin:SetScale(scale)
			pin:ClearAllPoints()
			pin:SetPoint("CENTER", canvas, "TOPLEFT", width * gx / scale, -height * gy / scale)
			pin:EnableMouse(true)
			pin:Show()
		end
	end
end

-- Shared with RoutePlannerUI.lua
P.WALK_ICON = WALK_ICON
P.FLIGHT_ATLAS = FLIGHT_ATLAS
P.SHIP_ICON = SHIP_ICON
P.AIRSHIP_ICON = AIRSHIP_ICON
P.ROUND_MASK = ROUND_MASK
P.GOAL_PIN_ATLAS = GOAL_PIN_ATLAS
P.LINE_COLORS = LINE_COLORS
P.HasAtlas = HasAtlas
P.ApplyIconBorder = ApplyIconBorder
P.ApplyActionGlow = ApplyActionGlow
P.PlayClickSound = PlayClickSound
P.SetIconTexture = SetIconTexture
P.StepDetailText = StepDetailText
P.ClearMapOverlay = ClearMapOverlay
