-- Route planner UI: World Map docked panel, map canvas route overlay,
-- click-to-pick destination mode, filter menu entries, compact HUD bar,
-- and combat-safe secure teleport buttons.
local _, ns = ...
local L = ns.L
local P = ns.RoutePlannerPrivate
local RoutePlanner = P.RoutePlanner

local PANEL_WIDTH = 276
local ROW_HEIGHT = 32
local MAX_ROWS = 8
local HUD_WIDTH = 248
local HUD_HEIGHT = 42
local MAP_REFRESH_INTERVAL = 1.0

local WALK_ICON = 132535
local FLIGHT_ATLAS = "taxinode_neutral"
local SHIP_ICON = [[Interface\Icons\INV_Misc_Anchor]]
local AIRSHIP_ICON = [[Interface\Icons\INV_Misc_Toy_05]]
local ROUTE_BUTTON_ICON = 134377

local LINE_COLORS = {
	walk = { 0.45, 0.92, 0.45, 0.85 },
	flight = { 1.00, 0.82, 0.25, 0.90 },
	transport = { 0.35, 0.82, 1.00, 0.90 },
	teleport = { 0.78, 0.52, 1.00, 0.90 },
	hearth = { 0.78, 0.52, 1.00, 0.90 },
}

local mapButton, mapPanel, pickOverlay, mapLayer
local routeHUD, secureHolder, panelCastBtn, hudCastBtn
local mapLines, mapMarkers, usedLines, usedMarkers = {}, {}, 0, 0
local pickActive = false
local userOpenedPanel = false
local uiInitialized = false
local secureRefreshPending = false
local hudDragging = false
local hudDragEndedAt = 0

---------------------------------------------------------------------------
-- Step visual helpers
---------------------------------------------------------------------------
local function SetIconTexture(tex, step)
	if not (tex and step) then
		return
	end
	if (step.kind == "teleport" or step.kind == "hearth") and step.spellOrItem and step.spellOrItem.icon then
		tex:SetTexture(step.spellOrItem.icon)
		tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	elseif step.kind == "flight" then
		if tex.SetAtlas then
			tex:SetAtlas(FLIGHT_ATLAS)
		else
			tex:SetTexture([[Interface\TaxiFrame\UI-Taxi-Icon-White]])
		end
		tex:SetTexCoord(0, 1, 0, 1)
	elseif step.kind == "transport" then
		tex:SetTexture(step.transportKind == "ship" and SHIP_ICON or AIRSHIP_ICON)
		tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	else
		tex:SetTexture(WALK_ICON)
		tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	end
end

local function StepDetailText(step)
	if not step then
		return ""
	end
	if step.kind == "walk" and step.distanceYards then
		return L.WAYPOINT_DISTANCE:format(step.distanceYards)
	elseif step.kind == "flight" then
		return step.measured and L.ROUTE_TIME_MEASURED or L.ROUTE_TIME_ESTIMATED
	elseif step.kind == "transport" then
		return step.measured and L.ROUTE_TIME_MEASURED or L.ROUTE_TIME_ESTIMATED
	elseif step.kind == "teleport" or step.kind == "hearth" then
		return L.ROUTE_CLICK_TO_CAST
	end
	return ""
end

---------------------------------------------------------------------------
-- Combat-safe secure action button management
---------------------------------------------------------------------------
local function EnsureSecureHolder()
	if secureHolder then
		return secureHolder
	end
	secureHolder = CreateFrame("Frame", nil, UIParent)
	if RegisterStateDriver then
		RegisterStateDriver(secureHolder, "visibility", "[combat] hide; show")
	end
	return secureHolder
end

local function SetupCastButton(name)
	local holder = EnsureSecureHolder()
	local btn = CreateFrame("Button", name, holder, "SecureActionButtonTemplate")
	btn:SetFrameStrata("FULLSCREEN_DIALOG")
	btn:RegisterForClicks("LeftButtonUp")
	btn.Highlight = btn:CreateTexture(nil, "HIGHLIGHT")
	btn.Highlight:SetAllPoints()
	btn.Highlight:SetColorTexture(1, 1, 1, 0.25)
	btn:SetScript("OnEnter", ns.Measured("RoutePlanner: cast button tooltip", function(self)
		local entry = self.spellOrItem
		if not entry then
			return
		end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if entry.kind == "item" and GameTooltip.SetItemByID then
			GameTooltip:SetItemByID(entry.id)
		elseif entry.kind == "spell" and GameTooltip.SetSpellByID then
			GameTooltip:SetSpellByID(entry.id)
		else
			GameTooltip_SetTitle(GameTooltip, entry.name or L.ROUTE_TITLE)
		end
		GameTooltip_AddInstructionLine(GameTooltip, L.ROUTE_CAST_HINT)
		GameTooltip:Show()
	end))
	btn:SetScript("OnLeave", GameTooltip_Hide)
	btn:HookScript("PostClick", ns.Measured("RoutePlanner: post cast", function()
		ns.After("RoutePlanner: refresh after cast", 0.1, P.Invalidate)
	end))
	btn:Hide()
	return btn
end

local function SyncCastButton(btn, targetFrame, spellOrItem)
	if not btn or InCombatLockdown() then
		return
	end
	if not (targetFrame and targetFrame:IsShown() and spellOrItem) then
		btn.spellOrItem = nil
		btn:SetAttribute("type", nil)
		btn:SetAttribute("item", nil)
		btn:SetAttribute("spell", nil)
		btn:Hide()
		return
	end
	local cx, cy = targetFrame:GetCenter()
	local width = ns.Number(targetFrame:GetWidth(), 0)
	local height = ns.Number(targetFrame:GetHeight(), 0)
	local targetScale = ns.Number(targetFrame:GetEffectiveScale(), 1)
	local btnScale = ns.Number(btn:GetEffectiveScale(), 1)
	if btnScale <= 0 then
		btnScale = 1
	end
	cx, cy = ns.Number(cx), ns.Number(cy)
	if not (cx and cy) or width <= 0 or height <= 0 or targetScale <= 0 then
		btn.spellOrItem = nil
		btn:SetAttribute("type", nil)
		btn:SetAttribute("item", nil)
		btn:SetAttribute("spell", nil)
		btn:Hide()
		return
	end
	local ratio = targetScale / btnScale
	local strata = targetFrame.GetFrameStrata and targetFrame:GetFrameStrata()
	if strata then
		btn:SetFrameStrata(strata)
	end
	btn.spellOrItem = spellOrItem
	if spellOrItem.kind == "item" then
		btn:SetAttribute("type", "item")
		btn:SetAttribute("item", "item:" .. spellOrItem.id)
		btn:SetAttribute("spell", nil)
	else
		btn:SetAttribute("type", spellOrItem.kind)
		btn:SetAttribute(spellOrItem.kind, spellOrItem.name)
		btn:SetAttribute("item", nil)
	end
	btn:ClearAllPoints()
	btn:SetSize(width * ratio, height * ratio)
	btn:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cx * ratio, cy * ratio)
	btn:SetFrameLevel(math.max(10, targetFrame:GetFrameLevel() + 5))
	btn:Show()
end

function P.RefreshSecureButtons()
	if InCombatLockdown() then
		if not secureRefreshPending then
			secureRefreshPending = true
			ns.RunOutOfCombat(function()
				secureRefreshPending = false
				if P.RefreshSecureButtons then
					P.RefreshSecureButtons()
				end
			end)
		end
		return
	end
	local enabled = RoutePlanner.db and RoutePlanner.db.enabled
	local route = enabled and P.GetActiveRoute()
	local step = enabled and RoutePlanner.GetActiveStep()
	local castEntry = step and (step.kind == "teleport" or step.kind == "hearth") and step.spellOrItem or nil

	if mapPanel and mapPanel:IsShown() and route and route.reachable and castEntry and mapPanel.rows[1] and mapPanel.rows[1]:IsShown() then
		if not panelCastBtn then
			panelCastBtn = SetupCastButton("ForeverPlusRoutePanelCast")
		end
		SyncCastButton(panelCastBtn, mapPanel.rows[1].IconBox, castEntry)
	elseif panelCastBtn then
		SyncCastButton(panelCastBtn, nil, nil)
	end

	if routeHUD and routeHUD:IsShown() and castEntry then
		if not hudCastBtn then
			hudCastBtn = SetupCastButton("ForeverPlusRouteHudCast")
		end
		SyncCastButton(hudCastBtn, routeHUD.IconBox, castEntry)
	elseif hudCastBtn then
		SyncCastButton(hudCastBtn, nil, nil)
	end
end

---------------------------------------------------------------------------
-- World Map route overlay (lines + numbered step pins)
---------------------------------------------------------------------------
local function ClearMapOverlay()
	for i = 1, usedLines do
		mapLines[i]:Hide()
	end
	usedLines = 0
	for i = 1, usedMarkers do
		mapMarkers[i]:Hide()
	end
	usedMarkers = 0
end

local function AcquireLine()
	usedLines = usedLines + 1
	local line = mapLines[usedLines]
	if not line then
		line = mapLayer:CreateLine(nil, "ARTWORK", nil, 1)
		mapLines[usedLines] = line
	end
	return line
end

local function AcquireMarker()
	usedMarkers = usedMarkers + 1
	local marker = mapMarkers[usedMarkers]
	if not marker then
		marker = CreateFrame("Frame", nil, mapLayer)
		marker:SetSize(18, 18)
		marker.owningMap = WorldMapFrame
		marker.Bg = marker:CreateTexture(nil, "BACKGROUND")
		marker.Bg:SetAllPoints()
		marker.Bg:SetTexture([[Interface\CharacterFrame\TempPortraitAlphaMask]])
		marker.Bg:SetVertexColor(0.08, 0.10, 0.16, 0.92)
		marker.Icon = marker:CreateTexture(nil, "ARTWORK")
		marker.Icon:SetPoint("TOPLEFT", 2, -2)
		marker.Icon:SetPoint("BOTTOMRIGHT", -2, 2)
		marker.Num = marker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		marker.Num:SetPoint("BOTTOMRIGHT", 3, -2)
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
			GameTooltip:Show()
		end))
		marker:SetScript("OnLeave", GameTooltip_Hide)
		mapMarkers[usedMarkers] = marker
	end
	return marker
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
	local thickness = math.max(2, 3 * scale)
	for index, step in ipairs(route.steps) do
		local x1, y1 = P.ProjectToMap(step.from, mapID)
		local x2, y2 = P.ProjectToMap(step.to, mapID)
		if x1 and y1 and x2 and y2 then
			local line = AcquireLine()
			local c = LINE_COLORS[step.kind] or LINE_COLORS.walk
			line:SetColorTexture(c[1], c[2], c[3], c[4])
			line:SetThickness(thickness)
			line:SetStartPoint("TOPLEFT", canvas, width * x1, -height * y1)
			line:SetEndPoint("TOPLEFT", canvas, width * x2, -height * y2)
			line:Show()
		end
		local mx, my = x1, y1
		if not mx and x2 and y2 then
			mx, my = x2, y2
		end
		if mx and my and not (index == 1 and step.kind == "walk") then
			local marker = AcquireMarker()
			marker.step = step
			marker.stepIndex = index
			marker:SetScale(scale)
			marker:ClearAllPoints()
			marker:SetPoint("CENTER", canvas, "TOPLEFT", width * mx / scale, -height * my / scale)
			SetIconTexture(marker.Icon, step)
			marker.Num:SetText(index)
			marker:EnableMouse(true)
			marker:Show()
		end
	end
end

---------------------------------------------------------------------------
-- Click-to-pick destination on the World Map
---------------------------------------------------------------------------
local function SetPickedTarget(mapID, nx, ny)
	local resolvedMap, rx, ry = P.ResolveMapClick(mapID, nx, ny)
	if not (resolvedMap and rx and ry) then
		return false
	end
	local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(resolvedMap)
	local name = info and P.PlainText(info.name)
	local waypoint = ns:GetModule("Waypoint")
	if waypoint and waypoint.SetRouteTarget then
		waypoint.SetRouteTarget(resolvedMap, rx * 100, ry * 100, name)
	elseif waypoint and waypoint.SetOnMap then
		waypoint.SetOnMap(resolvedMap, rx * 100, ry * 100, name)
	end
	userOpenedPanel = true
	P.panelClosedForTarget = false
	P.Invalidate()
	return true
end

local function StopMapPick()
	pickActive = false
	if pickOverlay then
		pickOverlay:Hide()
	end
	if mapPanel and mapPanel.PickBtn then
		mapPanel.PickBtn:SetText(L.ROUTE_PICK_TARGET)
	end
end

function P.StartMapPick()
	if not (WorldMapFrame and WorldMapFrame:IsShown()) then
		return
	end
	local container = WorldMapFrame.GetCanvasContainer and WorldMapFrame:GetCanvasContainer()
	if not container then
		return
	end
	if not pickOverlay then
		pickOverlay = CreateFrame("Button", nil, container)
		pickOverlay:SetAllPoints(container)
		pickOverlay:SetFrameStrata("DIALOG")
		pickOverlay:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		pickOverlay.Hint = pickOverlay:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		pickOverlay.Hint:SetPoint("TOP", pickOverlay, "TOP", 0, -10)
		pickOverlay.Hint:SetText(L.ROUTE_PICK_ACTIVE)
		pickOverlay:SetScript("OnClick", ns.Measured("RoutePlanner: pick destination", function(_, button)
			if button == "RightButton" then
				StopMapPick()
				return
			end
			local mapID = ns.Number(WorldMapFrame:GetMapID())
			local nx, ny = WorldMapFrame:GetNormalizedCursorPosition()
			nx, ny = ns.Number(nx), ns.Number(ny)
			StopMapPick()
			if mapID and nx and ny and nx >= 0 and nx <= 1 and ny >= 0 and ny <= 1 then
				SetPickedTarget(mapID, nx, ny)
			end
		end))
		pickOverlay:HookScript("OnHide", ns.Measured("RoutePlanner: stop map pick", StopMapPick))
	end
	pickActive = true
	pickOverlay:Show()
	if mapPanel and mapPanel.PickBtn then
		mapPanel.PickBtn:SetText(CANCEL)
	end
end

---------------------------------------------------------------------------
-- World Map Route Panel
---------------------------------------------------------------------------
local function PositionMapPanel()
	if not (mapPanel and WorldMapFrame and WorldMapFrame:IsShown()) then
		return
	end
	mapPanel:ClearAllPoints()
	local right = ns.Number(WorldMapFrame:GetRight(), 0)
	local screenWidth = GetScreenWidth and ns.Number(GetScreenWidth(), 1024) or 1024
	local mapScale = ns.Number(WorldMapFrame:GetEffectiveScale(), 1)
	local panelScale = ns.Number(mapPanel:GetEffectiveScale(), 1)
	if panelScale <= 0 then
		panelScale = 1
	end
	local scale = mapScale / panelScale
	local top = ns.Number(WorldMapFrame:GetTop(), 600)
	local maximized = type(WorldMapFrame.IsMaximized) == "function" and WorldMapFrame:IsMaximized() == true
	if not maximized and right > 0 and (right * scale + PANEL_WIDTH + 12) <= screenWidth then
		mapPanel:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", right * scale + 6, top * scale - 24)
	else
		local container = WorldMapFrame.GetCanvasContainer and WorldMapFrame:GetCanvasContainer() or WorldMapFrame
		mapPanel:SetPoint("TOPRIGHT", container, "TOPRIGHT", -40, -10)
	end
end

local function CreateStepRow(index)
	local row = CreateFrame("Button", nil, mapPanel)
	row:SetHeight(ROW_HEIGHT)
	local hl = row:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.08)
	row.IconBox = CreateFrame("Frame", nil, row)
	row.IconBox:SetSize(22, 22)
	row.IconBox:SetPoint("LEFT", 2, 0)
	row.Icon = row.IconBox:CreateTexture(nil, "ARTWORK")
	row.Icon:SetAllPoints()
	row.Time = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.Time:SetPoint("TOPRIGHT", -2, -3)
	row.Time:SetJustifyH("RIGHT")
	row.Label = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	row.Label:SetPoint("TOPLEFT", row.IconBox, "TOPRIGHT", 6, -2)
	row.Label:SetPoint("RIGHT", row.Time, "LEFT", -6, 0)
	row.Label:SetJustifyH("LEFT")
	row.Label:SetWordWrap(false)
	row.Detail = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	row.Detail:SetPoint("TOPLEFT", row.Label, "BOTTOMLEFT", 0, -1)
	row.Detail:SetPoint("RIGHT", -4, 0)
	row.Detail:SetJustifyH("LEFT")
	row.Detail:SetWordWrap(false)
	row:SetScript("OnClick", ns.Measured("RoutePlanner: step click", function(self)
		local step = self.step
		if not (step and WorldMapFrame and WorldMapFrame.SetMapID) or InCombatLockdown() then
			return
		end
		local focus = (step.kind == "walk" and step.to) or step.from or step.to
		if focus and focus.mapID then
			WorldMapFrame:SetMapID(focus.mapID)
		end
	end))
	row:SetScript("OnEnter", ns.Measured("RoutePlanner: step tooltip", function(self)
		local step = self.step
		if not step then
			return
		end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, step.label or "")
		local detail = StepDetailText(step)
		if detail ~= "" then
			GameTooltip_AddNormalLine(GameTooltip, ("%s · %s"):format(
				P.FormatDuration(step.seconds, not step.measured), detail))
		end
		GameTooltip_AddInstructionLine(GameTooltip, L.ROUTE_STEP_MAP_HINT)
		GameTooltip:Show()
	end))
	row:SetScript("OnLeave", GameTooltip_Hide)
	mapPanel.rows[index] = row
	return row
end

local function CreateMapPanel()
	mapPanel = ns.CreatePanel("ForeverPlusRoutePanel", { strata = "FULLSCREEN_DIALOG", close = true, escape = false })
	mapPanel:SetWidth(PANEL_WIDTH)
	mapPanel.Title:SetText(L.ROUTE_TITLE)
	if mapPanel.Close then
		mapPanel.Close:HookScript("OnClick", ns.Measured("RoutePlanner: close panel", function()
			userOpenedPanel = false
			P.panelClosedForTarget = true
			P.RefreshSecureButtons()
		end))
	end

	mapPanel.Goal = mapPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	mapPanel.Goal:SetPoint("TOPLEFT", ns.PANEL_PADDING + 2, -(ns.PANEL_PADDING + 22))
	mapPanel.Goal:SetPoint("RIGHT", -(ns.PANEL_PADDING + 2), 0)
	mapPanel.Goal:SetJustifyH("LEFT")
	mapPanel.Goal:SetWordWrap(false)

	mapPanel.Summary = mapPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	mapPanel.Summary:SetPoint("TOPLEFT", mapPanel.Goal, "BOTTOMLEFT", 0, -4)
	mapPanel.Summary:SetPoint("RIGHT", -(ns.PANEL_PADDING + 2), 0)
	mapPanel.Summary:SetJustifyH("LEFT")

	mapPanel.Empty = mapPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	mapPanel.Empty:SetPoint("TOPLEFT", mapPanel.Summary, "BOTTOMLEFT", 0, -8)
	mapPanel.Empty:SetPoint("RIGHT", -(ns.PANEL_PADDING + 2), 0)
	mapPanel.Empty:SetJustifyH("LEFT")
	mapPanel.Empty:SetWordWrap(true)
	mapPanel.Empty:SetText(L.ROUTE_NO_TARGET_PANEL)

	mapPanel.rows = {}

	mapPanel.PickBtn = CreateFrame("Button", nil, mapPanel, "UIPanelButtonTemplate")
	mapPanel.PickBtn:SetSize(122, 22)
	mapPanel.PickBtn:SetText(L.ROUTE_PICK_TARGET)
	mapPanel.PickBtn:SetScript("OnClick", ns.Measured("RoutePlanner: pick button", function()
		if pickActive then
			StopMapPick()
		else
			P.StartMapPick()
		end
	end))

	mapPanel.ClearBtn = CreateFrame("Button", nil, mapPanel, "UIPanelButtonTemplate")
	mapPanel.ClearBtn:SetSize(122, 22)
	mapPanel.ClearBtn:SetText(L.ROUTE_CLEAR)
	mapPanel.ClearBtn:SetScript("OnClick", ns.Measured("RoutePlanner: clear waypoint", function()
		StopMapPick()
		local waypoint = ns:GetModule("Waypoint")
		if waypoint and waypoint.Clear then
			waypoint.Clear()
		end
	end))

	-- Direct quick toggles right on the map panel.
	local function QuickToggle(key, label)
		local cb = CreateFrame("CheckButton", nil, mapPanel, "UICheckButtonTemplate")
		cb:SetSize(20, 20)
		cb.Text = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		cb.Text:SetPoint("LEFT", cb, "RIGHT", 2, 0)
		cb.Text:SetText(label)
		cb.key = key
		cb:SetScript("OnClick", ns.Measured("RoutePlanner: toggle " .. key, function(self)
			ns.SetOption("RoutePlanner", self.key, self:GetChecked() and true or false)
		end))
		return cb
	end
	mapPanel.GuideCheck = QuickToggle("guideSteps", L.ROUTE_SHORT_GUIDE)
	mapPanel.TeleportCheck = QuickToggle("useTeleports", L.ROUTE_SHORT_TELEPORTS)
	mapPanel.TransportCheck = QuickToggle("useTransports", L.ROUTE_SHORT_TRANSPORTS)

	local elapsed = 0
	ns.SetUpdate(mapPanel, "RoutePlanner: map panel update", function(_, delta)
		elapsed = elapsed + delta
		if elapsed >= MAP_REFRESH_INTERVAL then
			elapsed = 0
			P.RefreshMapPanel()
		end
	end)
	return mapPanel
end

function P.RefreshMapPanel()
	local db = RoutePlanner.db
	if not (db and db.enabled and WorldMapFrame and WorldMapFrame:IsShown()) then
		if mapPanel then
			mapPanel:Hide()
		end
		P.RefreshSecureButtons()
		return
	end
	local route = P.GetActiveRoute()
	local shouldShow = userOpenedPanel or (db.mapPanel and route ~= nil and not P.panelClosedForTarget)
	if not shouldShow then
		if mapPanel then
			mapPanel:Hide()
		end
		P.RefreshSecureButtons()
		return
	end
	if not mapPanel then
		CreateMapPanel()
	end
	mapPanel.GuideCheck:SetChecked(db.guideSteps and true or false)
	mapPanel.TeleportCheck:SetChecked(db.useTeleports and true or false)
	mapPanel.TransportCheck:SetChecked(db.useTransports and true or false)

	local pad = ns.PANEL_PADDING
	local y = -(pad + 58)
	local shownRows = 0
	if not route then
		mapPanel.Goal:SetText(L.ROUTE_GOAL_NONE)
		mapPanel.Summary:SetText("")
		mapPanel.Empty:SetText(L.ROUTE_NO_TARGET_PANEL)
		mapPanel.Empty:Show()
		mapPanel.ClearBtn:Disable()
		y = y - 34
	elseif not route.reachable then
		mapPanel.Goal:SetText(L.ROUTE_GOAL:format(route.goal.name or "?"))
		mapPanel.Summary:SetText(L.ROUTE_UNREACHABLE)
		mapPanel.Empty:SetText(L.ROUTE_UNREACHABLE_HINT)
		mapPanel.Empty:Show()
		mapPanel.ClearBtn:Enable()
		y = y - 34
	else
		mapPanel.Empty:Hide()
		mapPanel.Goal:SetText(L.ROUTE_GOAL:format(route.goal.name or "?"))
		local totalText = P.FormatDuration(route.totalSeconds, not route.allMeasured)
		mapPanel.Summary:SetText(L.ROUTE_TOTAL_TIME:format(totalText))
		mapPanel.ClearBtn:Enable()
		local activeIdx = P.ActiveStepIndex(route)
		for i = 1, math.min(#route.steps, MAX_ROWS) do
			local step = route.steps[i]
			local row = mapPanel.rows[i] or CreateStepRow(i)
			row.step = step
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", mapPanel, "TOPLEFT", pad, y)
			row:SetPoint("RIGHT", mapPanel, "RIGHT", -pad, 0)
			SetIconTexture(row.Icon, step)
			row.Label:SetText(("%d. %s"):format(i, step.label))
			if i == activeIdx then
				row.Label:SetTextColor(1, 0.92, 0.45)
			else
				row.Label:SetTextColor(1, 1, 1)
			end
			row.Time:SetText(P.FormatDuration(step.seconds, not step.measured))
			row.Detail:SetText(StepDetailText(step))
			row:Show()
			y = y - ROW_HEIGHT
			shownRows = shownRows + 1
		end
	end
	for i = shownRows + 1, #mapPanel.rows do
		mapPanel.rows[i]:Hide()
	end

	y = y - 6
	mapPanel.PickBtn:ClearAllPoints()
	mapPanel.PickBtn:SetPoint("TOPLEFT", mapPanel, "TOPLEFT", pad, y)
	mapPanel.ClearBtn:ClearAllPoints()
	mapPanel.ClearBtn:SetPoint("TOPRIGHT", mapPanel, "TOPRIGHT", -pad, y)
	y = y - 28

	mapPanel.GuideCheck:ClearAllPoints()
	mapPanel.GuideCheck:SetPoint("TOPLEFT", mapPanel, "TOPLEFT", pad, y)
	mapPanel.TeleportCheck:ClearAllPoints()
	mapPanel.TeleportCheck:SetPoint("TOPLEFT", mapPanel, "TOPLEFT", pad + 132, y)
	y = y - 22
	mapPanel.TransportCheck:ClearAllPoints()
	mapPanel.TransportCheck:SetPoint("TOPLEFT", mapPanel, "TOPLEFT", pad, y)
	y = y - 24

	mapPanel:SetHeight(-y + pad)
	PositionMapPanel()
	mapPanel:Show()
	P.RefreshSecureButtons()
end

function P.ToggleMapPanel(forceShow)
	if not (RoutePlanner.db and RoutePlanner.db.enabled) then
		return
	end
	if forceShow ~= nil then
		userOpenedPanel = forceShow and true or false
	else
		userOpenedPanel = not (mapPanel and mapPanel:IsShown())
	end
	P.panelClosedForTarget = not userOpenedPanel
	P.RefreshMapPanel()
end

local function CreateMapButton()
	if mapButton or not (WorldMapFrame and WorldMapFrame.GetCanvasContainer) then
		return
	end
	local container = WorldMapFrame:GetCanvasContainer()
	mapButton = CreateFrame("Button", "ForeverPlusWorldMapRouteButton", container)
	mapButton:SetSize(32, 32)
	mapButton:SetFrameStrata("HIGH")
	mapButton:SetPoint("TOPRIGHT", container, "TOPRIGHT", -4, -66)

	mapButton.Background = mapButton:CreateTexture(nil, "BACKGROUND")
	mapButton.Background:SetSize(25, 25)
	mapButton.Background:SetPoint("TOPLEFT", 3, -4)
	mapButton.Background:SetTexture([[Interface\Minimap\UI-Minimap-Background]])

	mapButton.Icon = mapButton:CreateTexture(nil, "ARTWORK")
	mapButton.Icon:SetSize(19, 19)
	mapButton.Icon:SetPoint("TOPLEFT", 7, -6)
	mapButton.Icon:SetTexture(ROUTE_BUTTON_ICON)
	mapButton.Mask = mapButton:CreateMaskTexture()
	mapButton.Mask:SetAllPoints(mapButton.Icon)
	mapButton.Mask:SetTexture([[Interface\CharacterFrame\TempPortraitAlphaMask]], "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mapButton.Icon:AddMaskTexture(mapButton.Mask)

	mapButton.Border = mapButton:CreateTexture(nil, "OVERLAY", nil, 1)
	mapButton.Border:SetSize(54, 54)
	mapButton.Border:SetPoint("TOPLEFT", 0, 0)
	mapButton.Border:SetTexture([[Interface\Minimap\MiniMap-TrackingBorder]])

	local hl = mapButton:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetBlendMode("ADD")
	hl:SetTexture([[Interface\Minimap\UI-Minimap-ZoomButton-Highlight]])

	mapButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	mapButton:SetScript("OnClick", ns.Measured("RoutePlanner: map button click", function(_, button)
		if button == "RightButton" then
			if pickActive then
				StopMapPick()
			else
				P.StartMapPick()
			end
			return
		end
		P.ToggleMapPanel()
	end))
	mapButton:SetScript("OnEnter", ns.Measured("RoutePlanner: map button tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, L.ROUTE_TITLE)
		GameTooltip_AddInstructionLine(GameTooltip, L.ROUTE_BUTTON_LEFT)
		GameTooltip_AddInstructionLine(GameTooltip, L.ROUTE_BUTTON_RIGHT)
		RoutePlanner.AddTooltipLines(GameTooltip)
		GameTooltip:Show()
	end))
	mapButton:SetScript("OnLeave", GameTooltip_Hide)
end

---------------------------------------------------------------------------
-- Compact on-screen Route HUD (movable & lockable via ns:RegisterDisplay)
---------------------------------------------------------------------------
local function CreateRouteHUD()
	routeHUD = ns.CreatePanel("ForeverPlusRouteHUD", { strata = "MEDIUM", escape = false })
	routeHUD:SetSize(HUD_WIDTH, HUD_HEIGHT)

	routeHUD.IconBox = CreateFrame("Frame", nil, routeHUD)
	routeHUD.IconBox:SetSize(26, 26)
	routeHUD.IconBox:SetPoint("LEFT", 8, 0)
	routeHUD.Icon = routeHUD.IconBox:CreateTexture(nil, "ARTWORK")
	routeHUD.Icon:SetAllPoints()

	routeHUD.ETA = routeHUD:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	routeHUD.ETA:SetPoint("TOPRIGHT", -8, -7)
	routeHUD.ETA:SetJustifyH("RIGHT")

	routeHUD.Step = routeHUD:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	routeHUD.Step:SetPoint("TOPLEFT", routeHUD.IconBox, "TOPRIGHT", 7, 1)
	routeHUD.Step:SetPoint("RIGHT", routeHUD.ETA, "LEFT", -6, 0)
	routeHUD.Step:SetJustifyH("LEFT")
	routeHUD.Step:SetWordWrap(false)

	routeHUD.Goal = routeHUD:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	routeHUD.Goal:SetPoint("TOPLEFT", routeHUD.Step, "BOTTOMLEFT", 0, -2)
	routeHUD.Goal:SetPoint("RIGHT", -8, 0)
	routeHUD.Goal:SetJustifyH("LEFT")
	routeHUD.Goal:SetWordWrap(false)

	routeHUD:SetScript("OnEnter", ns.Measured("RoutePlanner: HUD tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip_SetTitle(GameTooltip, L.ROUTE_TITLE)
		RoutePlanner.AddTooltipLines(GameTooltip)
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip_AddInstructionLine(GameTooltip, L.ROUTE_HUD_HINT)
		GameTooltip_AddInstructionLine(GameTooltip, L.DISPLAY_HINT)
		GameTooltip:Show()
	end))
	routeHUD:SetScript("OnLeave", GameTooltip_Hide)
	routeHUD:SetScript("OnMouseUp", ns.Measured("RoutePlanner: HUD click", function(_, button)
		if button == "LeftButton" then
			local now = GetTime and ns.Number(GetTime(), 0) or 0
			if hudDragging or (now - hudDragEndedAt) < 0.1 then
				return
			end
			if WorldMapFrame and WorldMapFrame:IsShown() then
				local route = P.GetActiveRoute()
				if route and route.goal and route.goal.mapID and type(WorldMapFrame.SetMapID) == "function" and not InCombatLockdown() then
					WorldMapFrame:SetMapID(route.goal.mapID)
				end
				P.ToggleMapPanel(true)
			else
				ns.PrintAlways(L.ROUTE_OPEN_MAP_HINT)
			end
		elseif button == "MiddleButton" then
			ns.SetOption("RoutePlanner", "guideSteps", not RoutePlanner.db.guideSteps)
		end
	end))

	local elapsed = 0
	ns.SetUpdate(routeHUD, "RoutePlanner: HUD update", function(_, delta)
		elapsed = elapsed + delta
		if elapsed >= MAP_REFRESH_INTERVAL then
			elapsed = 0
			P.RefreshHUD()
		end
	end)

	ns:RegisterDisplay(routeHUD, "RouteHUD", function(self)
		self:SetPoint("TOP", UIParent, "TOP", 0, -206)
	end)
	routeHUD:HookScript("OnDragStart", ns.Measured("RoutePlanner: HUD drag start", function()
		hudDragging = true
	end))
	routeHUD:HookScript("OnDragStop", ns.Measured("RoutePlanner: HUD dragged", function()
		hudDragging = false
		hudDragEndedAt = GetTime and ns.Number(GetTime(), 0) or 0
		P.RefreshSecureButtons()
	end))
	routeHUD:HookScript("OnMouseWheel", ns.Measured("RoutePlanner: HUD scaled", function()
		P.RefreshSecureButtons()
	end))
	routeHUD:HookScript("OnHide", ns.Measured("RoutePlanner: HUD hidden", function()
		hudDragging = false
		P.RefreshSecureButtons()
	end))
	routeHUD:Hide()
end

function P.RefreshHUD()
	local db = RoutePlanner.db
	if not (db and db.enabled and db.hud) then
		if routeHUD then
			routeHUD:Hide()
		end
		P.RefreshSecureButtons()
		return
	end
	local route = P.GetActiveRoute()
	if not route then
		if routeHUD then
			routeHUD:Hide()
		end
		P.RefreshSecureButtons()
		return
	end
	-- Keep screen tidy for trivial single-step walks under 60s unless GuidingWind suppressed the arrow.
	local wind = ns:GetModule("GuidingWind")
	local arrowHidden = wind and wind.HidesWaypointArrow and wind.HidesWaypointArrow()
	if route.reachable and #route.steps <= 1 and route.totalSeconds < 60 and not arrowHidden then
		if routeHUD then
			routeHUD:Hide()
		end
		P.RefreshSecureButtons()
		return
	end
	if not routeHUD then
		CreateRouteHUD()
	end
	if not route.reachable then
		routeHUD.Icon:SetTexture(WALK_ICON)
		routeHUD.Step:SetText(L.ROUTE_UNREACHABLE)
		routeHUD.ETA:SetText("")
		routeHUD.Goal:SetText(route.goal.name or "?")
	else
		local step, idx = RoutePlanner.GetActiveStep()
		SetIconTexture(routeHUD.Icon, step)
		if #route.steps > 1 then
			routeHUD.Step:SetText(("%d/%d · %s"):format(idx or 1, #route.steps, step and step.label or ""))
		else
			routeHUD.Step:SetText(step and step.label or "")
		end
		routeHUD.ETA:SetText(P.FormatDuration(route.totalSeconds, not route.allMeasured))
		routeHUD.Goal:SetText(L.ROUTE_GOAL:format(route.goal.name or "?"))
	end
	routeHUD:Show()
	P.RefreshSecureButtons()
end

---------------------------------------------------------------------------
-- Map filter menu & UI lifecycle
---------------------------------------------------------------------------
ns.AddMapFilterEntry(function(root)
	local rp = ns.CreateOptionCheckbox(root, L.ROUTE_TITLE, "RoutePlanner", "enabled", L.ROUTE_ENABLE_DESC)
	ns.CreateOptionCheckbox(rp, L.ROUTE_MAP_PANEL, "RoutePlanner", "mapPanel", L.ROUTE_MAP_PANEL_DESC)
	ns.CreateOptionCheckbox(rp, L.ROUTE_MAP_OVERLAY, "RoutePlanner", "mapOverlay", L.ROUTE_MAP_OVERLAY_DESC)
	ns.CreateOptionCheckbox(rp, L.ROUTE_HUD, "RoutePlanner", "hud", L.ROUTE_HUD_DESC)
	ns.CreateOptionCheckbox(rp, L.ROUTE_GUIDE_STEPS, "RoutePlanner", "guideSteps", L.ROUTE_GUIDE_STEPS_DESC)
	ns.CreateOptionCheckbox(rp, L.ROUTE_KNOWN_FLIGHTS, "RoutePlanner", "onlyKnownFlights", L.ROUTE_KNOWN_FLIGHTS_DESC)
	ns.CreateOptionCheckbox(rp, L.ROUTE_USE_TELEPORTS, "RoutePlanner", "useTeleports", L.ROUTE_USE_TELEPORTS_DESC)
	ns.CreateOptionCheckbox(rp, L.ROUTE_USE_TRANSPORTS, "RoutePlanner", "useTransports", L.ROUTE_USE_TRANSPORTS_DESC)
	rp:CreateButton(L.ROUTE_OPEN_PANEL, function()
		P.ToggleMapPanel(true)
	end)
end)

function P.RefreshUI()
	if mapButton then
		mapButton:SetShown(RoutePlanner.db and RoutePlanner.db.enabled and true or false)
	end
	P.RefreshMapPanel()
	P.DrawMapOverlay()
	P.RefreshHUD()
end

function P.SetupUI()
	if uiInitialized then
		return
	end
	uiInitialized = true
	ns.OnAddOnLoaded("Blizzard_WorldMap", function()
		if not WorldMapFrame then
			return
		end
		CreateMapButton()
		local refresh = ns.Measured("RoutePlanner: map sync", function()
			P.RefreshUI()
		end)
		if type(WorldMapFrame.OnMapChanged) == "function" then
			hooksecurefunc(WorldMapFrame, "OnMapChanged", refresh)
		end
		local reposition = ns.Measured("RoutePlanner: map overlay scale", function()
			P.DrawMapOverlay()
			if mapPanel and mapPanel:IsShown() then
				PositionMapPanel()
				P.RefreshSecureButtons()
			end
		end)
		for _, method in ipairs({ "OnCanvasScaleChanged", "OnCanvasSizeChanged" }) do
			if type(WorldMapFrame[method]) == "function" then
				hooksecurefunc(WorldMapFrame, method, reposition)
			end
		end
		WorldMapFrame:HookScript("OnShow", refresh)
		WorldMapFrame:HookScript("OnHide", ns.Measured("RoutePlanner: map hide", function()
			StopMapPick()
			if mapPanel then
				mapPanel:Hide()
			end
			ClearMapOverlay()
			P.RefreshSecureButtons()
		end))
		P.RefreshUI()
	end)
end
