-- Route planner World Map UI: native ButtonFrameTemplate side panel with step
-- timeline & icon quick toggles, WorldMapTrackingPinButton-style toggle button,
-- high-contrast map-pick banner, and map filter menu entries.
local _, ns = ...
local L = ns.L
local P = ns.RoutePlannerPrivate
local RoutePlanner = P.RoutePlanner

local SHIP_ICON = P.SHIP_ICON
local ROUND_MASK = P.ROUND_MASK
local GOAL_PIN_ATLAS = P.GOAL_PIN_ATLAS
local LINE_COLORS = P.LINE_COLORS
local HasAtlas = P.HasAtlas
local ApplyIconBorder = P.ApplyIconBorder
local ApplyActionGlow = P.ApplyActionGlow
local PlayClickSound = P.PlayClickSound
local SetIconTexture = P.SetIconTexture
local StepDetailText = P.StepDetailText
local ClearMapOverlay = P.ClearMapOverlay

local PANEL_WIDTH = 320
local HEADER_HEIGHT = 78
local FOOTER_HEIGHT = 30
local ROW_HEIGHT = 44
local MAX_VISIBLE_ROWS = 7
local MAP_REFRESH_INTERVAL = 1.0

local ROUTE_BUTTON_ICON = 237386 -- Cartographer's compass/map kit
local HEARTH_ICON = 134414
local GUIDE_ICON = 134269
local ROW_HIGHLIGHT = [[Interface\QuestFrame\UI-QuestTitleHighlight]]

local mapButton, pickOverlay
local pickActive = false
local userOpenedPanel = false
local uiInitialized = false

---------------------------------------------------------------------------
-- Click-to-pick destination on the World Map (with high-contrast banner)
---------------------------------------------------------------------------
local function UpdateMapButtonVisuals()
	if not mapButton then
		return
	end
	local active = pickActive or (P.mapPanel and P.mapPanel:IsShown())
	if mapButton.ActiveTexture then
		mapButton.ActiveTexture:SetShown(active and true or false)
	end
	if mapButton.RouteDot then
		local route = RoutePlanner.db and RoutePlanner.db.enabled and P.GetActiveRoute()
		mapButton.RouteDot:SetShown(route ~= nil and route.reachable == true)
	end
end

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
	if P.mapPanel and P.mapPanel.PickBtn then
		P.mapPanel.PickBtn:SetText(L.ROUTE_PICK_TARGET)
	end
	UpdateMapButtonVisuals()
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

		local banner = CreateFrame("Frame", nil, pickOverlay, "TooltipBackdropTemplate")
		banner:SetSize(372, 42)
		banner:SetPoint("TOP", pickOverlay, "TOP", 0, -10)
		if banner.NineSlice then
			if banner.NineSlice.SetBorderColor then
				banner.NineSlice:SetBorderColor(ns.PANEL_BORDER[1], ns.PANEL_BORDER[2], ns.PANEL_BORDER[3], 1)
			end
			if banner.NineSlice.SetCenterColor then
				banner.NineSlice:SetCenterColor(0.11, 0.13, 0.18, 0.96)
			end
		end
		local pinIcon = banner:CreateTexture(nil, "ARTWORK")
		pinIcon:SetSize(20, 20)
		pinIcon:SetPoint("LEFT", 12, 0)
		if pinIcon.SetAtlas and HasAtlas(GOAL_PIN_ATLAS) then
			pinIcon:SetAtlas(GOAL_PIN_ATLAS)
		else
			pinIcon:SetTexture(ROUTE_BUTTON_ICON)
			pinIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		end
		banner.Hint = banner:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		banner.Hint:SetPoint("TOPLEFT", pinIcon, "TOPRIGHT", 8, -2)
		banner.Hint:SetPoint("RIGHT", -12, 0)
		banner.Hint:SetJustifyH("LEFT")
		banner.Hint:SetText(L.ROUTE_PICK_ACTIVE)
		banner.Sub = banner:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		banner.Sub:SetPoint("TOPLEFT", banner.Hint, "BOTTOMLEFT", 0, -1)
		banner.Sub:SetPoint("RIGHT", -12, 0)
		banner.Sub:SetJustifyH("LEFT")
		banner.Sub:SetText(L.ROUTE_PICK_CANCEL_HINT)
		pickOverlay.Banner = banner
		pickOverlay.Hint = banner.Hint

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
	if P.mapPanel and P.mapPanel.PickBtn then
		P.mapPanel.PickBtn:SetText(CANCEL)
	end
	UpdateMapButtonVisuals()
end

---------------------------------------------------------------------------
-- Native Blizzard ButtonFrameTemplate World Map Side Panel
---------------------------------------------------------------------------
local function PositionMapPanel()
	if not (P.mapPanel and WorldMapFrame and WorldMapFrame:IsShown()) then
		return
	end
	P.mapPanel:ClearAllPoints()
	local right = ns.Number(WorldMapFrame:GetRight(), 0)
	local screenWidth = GetScreenWidth and ns.Number(GetScreenWidth(), 1024) or 1024
	local mapScale = ns.Number(WorldMapFrame:GetEffectiveScale(), 1)
	local panelScale = ns.Number(P.mapPanel:GetEffectiveScale(), 1)
	if panelScale <= 0 then
		panelScale = 1
	end
	local scale = mapScale / panelScale
	local top = ns.Number(WorldMapFrame:GetTop(), 600)
	local maximized = type(WorldMapFrame.IsMaximized) == "function" and WorldMapFrame:IsMaximized() == true
	if not maximized and right > 0 and (right * scale + PANEL_WIDTH + 10) <= screenWidth then
		P.mapPanel:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", right * scale + 4, top * scale)
	else
		local container = WorldMapFrame.GetCanvasContainer and WorldMapFrame:GetCanvasContainer() or WorldMapFrame
		P.mapPanel:SetPoint("TOPRIGHT", container, "TOPRIGHT", -44, -8)
	end
end

local function OpenPanelOptionsMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		ns.AddSortedMenuEntries(root, function(menu)
			ns.CreateOptionCheckbox(menu, L.ROUTE_GUIDE_STEPS, "RoutePlanner", "guideSteps", L.ROUTE_GUIDE_STEPS_DESC)
			ns.CreateOptionCheckbox(menu, L.ROUTE_KNOWN_FLIGHTS, "RoutePlanner", "onlyKnownFlights", L.ROUTE_KNOWN_FLIGHTS_DESC)
			ns.CreateOptionCheckbox(menu, L.ROUTE_USE_TELEPORTS, "RoutePlanner", "useTeleports", L.ROUTE_USE_TELEPORTS_DESC)
			ns.CreateOptionCheckbox(menu, L.ROUTE_USE_TRANSPORTS, "RoutePlanner", "useTransports", L.ROUTE_USE_TRANSPORTS_DESC)
			ns.CreateOptionCheckbox(menu, L.ROUTE_MAP_OVERLAY, "RoutePlanner", "mapOverlay", L.ROUTE_MAP_OVERLAY_DESC)
			ns.CreateOptionCheckbox(menu, L.ROUTE_HUD, "RoutePlanner", "hud", L.ROUTE_HUD_DESC)
			ns.CreateOptionCheckbox(menu, L.ROUTE_MAP_PANEL, "RoutePlanner", "mapPanel", L.ROUTE_MAP_PANEL_DESC)
		end)
	end)
end

local function CreateQuickToggle(parent, key, iconTexture, label, desc)
	local btn = CreateFrame("Button", nil, parent)
	btn:SetSize(24, 24)
	btn.key = key
	btn.label = label
	btn.desc = desc

	btn.Icon = btn:CreateTexture(nil, "ARTWORK")
	btn.Icon:SetAllPoints()
	btn.Icon:SetTexture(iconTexture)
	btn.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	btn.Border = ApplyIconBorder(btn, 24)
	btn.Glow = ApplyActionGlow(btn)

	local hl = btn:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.20)

	function btn:SyncState(active)
		self.active = active and true or false
		self.Icon:SetDesaturated(not self.active)
		self.Icon:SetAlpha(self.active and 1 or 0.45)
		self.Glow:SetShown(self.active)
	end

	btn:SetScript("OnClick", ns.Measured("RoutePlanner: quick toggle " .. key, function(self)
		local nextVal = not (RoutePlanner.db and RoutePlanner.db[self.key])
		PlayClickSound(nextVal)
		ns.SetOption("RoutePlanner", self.key, nextVal)
	end))
	btn:SetScript("OnEnter", ns.Measured("RoutePlanner: quick toggle tip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, self.label)
		if self.desc then
			GameTooltip_AddNormalLine(GameTooltip, self.desc)
		end
		local state = self.active and GREEN_FONT_COLOR:WrapTextInColorCode(L.PORTRAIT_MODE_ON)
			or GRAY_FONT_COLOR:WrapTextInColorCode(L.PORTRAIT_MODE_OFF)
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip:AddLine(state)
		GameTooltip:Show()
	end))
	btn:SetScript("OnLeave", GameTooltip_Hide)
	return btn
end

local function CreateStepRow(index)
	local content = P.mapPanel.ListContent
	local row = CreateFrame("Button", nil, content)
	row:SetHeight(ROW_HEIGHT)
	row:SetHighlightTexture(ROW_HIGHLIGHT, "ADD")

	row.ActiveBg = row:CreateTexture(nil, "BACKGROUND", nil, 0)
	row.ActiveBg:SetAllPoints()
	row.ActiveBg:SetColorTexture(0.58, 0.35, 0.12, 0.28)
	row.ActiveBg:Hide()

	row.ActiveEdge = row:CreateTexture(nil, "ARTWORK", nil, 0)
	row.ActiveEdge:SetPoint("TOPLEFT", 0, 0)
	row.ActiveEdge:SetPoint("BOTTOMLEFT", 0, 0)
	row.ActiveEdge:SetWidth(2)
	row.ActiveEdge:SetColorTexture(0.95, 0.72, 0.29, 0.95)
	row.ActiveEdge:Hide()

	row.Sep = row:CreateTexture(nil, "BORDER")
	row.Sep:SetPoint("BOTTOMLEFT", 44, 0)
	row.Sep:SetPoint("BOTTOMRIGHT", -6, 0)
	row.Sep:SetHeight(1)
	row.Sep:SetColorTexture(1, 1, 1, 0.06)

	row.LineTop = row:CreateTexture(nil, "BACKGROUND", nil, 1)
	row.LineTop:SetWidth(2)
	row.LineTop:SetPoint("TOP", row, "TOPLEFT", 22, 0)
	row.LineTop:SetPoint("BOTTOM", row, "LEFT", 22, 0)
	row.LineTop:Hide()

	row.LineBottom = row:CreateTexture(nil, "BACKGROUND", nil, 1)
	row.LineBottom:SetWidth(2)
	row.LineBottom:SetPoint("TOP", row, "LEFT", 22, 0)
	row.LineBottom:SetPoint("BOTTOM", row, "BOTTOMLEFT", 22, 0)
	row.LineBottom:Hide()

	row.IconBox = CreateFrame("Frame", nil, row)
	row.IconBox:SetSize(26, 26)
	row.IconBox:SetPoint("LEFT", 9, 0)
	row.Icon = row.IconBox:CreateTexture(nil, "ARTWORK")
	row.Icon:SetAllPoints()
	row.IconBorder = ApplyIconBorder(row.IconBox, 26)
	row.CastGlow = ApplyActionGlow(row.IconBox)

	row.Badge = CreateFrame("Frame", nil, row.IconBox)
	row.Badge:SetSize(14, 14)
	row.Badge:SetPoint("TOPLEFT", -4, 4)
	row.Badge:SetFrameLevel(row.IconBox:GetFrameLevel() + 3)
	row.BadgeRim = row.Badge:CreateTexture(nil, "BACKGROUND", nil, 0)
	row.BadgeRim:SetAllPoints()
	row.BadgeRim:SetTexture(ROUND_MASK)
	row.BadgeRim:SetVertexColor(0.84, 0.66, 0.34, 0.96)
	row.BadgeFill = row.Badge:CreateTexture(nil, "BACKGROUND", nil, 1)
	row.BadgeFill:SetPoint("TOPLEFT", 1, -1)
	row.BadgeFill:SetPoint("BOTTOMRIGHT", -1, 1)
	row.BadgeFill:SetTexture(ROUND_MASK)
	row.BadgeFill:SetVertexColor(0.09, 0.10, 0.14, 0.98)
	row.BadgeNum = row.Badge:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.BadgeNum:SetPoint("CENTER", 0, 0)
	row.BadgeNum:SetFont(ns.GetFontFace(), 9, "OUTLINE")

	row.Time = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.Time:SetPoint("TOPRIGHT", -8, -7)
	row.Time:SetJustifyH("RIGHT")

	row.CastBadge = CreateFrame("Frame", nil, row)
	row.CastBadge:SetSize(48, 15)
	row.CastBadge:SetPoint("BOTTOMRIGHT", -8, 6)
	row.CastBadgeBorder = row.CastBadge:CreateTexture(nil, "BACKGROUND", nil, 0)
	row.CastBadgeBorder:SetPoint("TOPLEFT", -1, 1)
	row.CastBadgeBorder:SetPoint("BOTTOMRIGHT", 1, -1)
	row.CastBadgeBorder:SetColorTexture(0.95, 0.74, 0.32, 0.85)
	row.CastBadgeBg = row.CastBadge:CreateTexture(nil, "BACKGROUND", nil, 1)
	row.CastBadgeBg:SetAllPoints()
	row.CastBadgeBg:SetColorTexture(0.54, 0.34, 0.12, 0.78)
	row.CastBadgeText = row.CastBadge:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.CastBadgeText:SetPoint("CENTER", 0, 0)
	row.CastBadgeText:SetFont(ns.GetFontFace(), 9, "OUTLINE")
	row.CastBadgeText:SetTextColor(1, 0.90, 0.45)
	row.CastBadgeText:SetText(L.ROUTE_CAST_BADGE)
	row.CastBadge:Hide()

	row.Label = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.Label:SetPoint("TOPLEFT", row.IconBox, "TOPRIGHT", 9, 1)
	row.Label:SetPoint("RIGHT", row.Time, "LEFT", -8, 0)
	row.Label:SetJustifyH("LEFT")
	row.Label:SetWordWrap(false)

	row.Detail = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	row.Detail:SetPoint("TOPLEFT", row.Label, "BOTTOMLEFT", 0, -2)
	row.Detail:SetPoint("RIGHT", -60, 0)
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
		GameTooltip_SetTitle(GameTooltip, ("%d. %s"):format(self.stepIndex or 1, step.label or ""))
		local detail = StepDetailText(step)
		if detail ~= "" then
			GameTooltip_AddNormalLine(GameTooltip, ("%s · %s"):format(
				P.FormatDuration(step.seconds, not step.measured), detail))
		end
		GameTooltip_AddInstructionLine(GameTooltip, L.ROUTE_STEP_MAP_HINT)
		GameTooltip:Show()
	end))
	row:SetScript("OnLeave", GameTooltip_Hide)
	P.mapPanel.rows[index] = row
	return row
end

local function CreateMapPanel()
	local panel = CreateFrame("Frame", "ForeverPlusRoutePanel", UIParent, "ButtonFrameTemplate")
	if ButtonFrameTemplate_HidePortrait then
		ButtonFrameTemplate_HidePortrait(panel)
	end
	panel:SetWidth(PANEL_WIDTH)
	panel:SetHeight(280)
	-- Keep below FULLSCREEN_DIALOG so Blizzard MenuUtil context menus render in front of the panel.
	panel:SetFrameStrata("DIALOG")
	panel:SetToplevel(true)
	panel:SetClampedToScreen(true)
	panel:EnableMouse(true)
	if panel.SetTitle then
		panel:SetTitle(L.ROUTE_TITLE)
	end
	ns.FadeIn(panel)

	local closeBtn = panel.CloseButton
	if closeBtn then
		closeBtn:HookScript("OnClick", ns.Measured("RoutePlanner: close panel", function()
			userOpenedPanel = false
			P.panelClosedForTarget = true
			P.RefreshSecureButtons()
			UpdateMapButtonVisuals()
		end))
		local filterBtn = CreateFrame("Button", nil, panel)
		filterBtn:SetSize(16, 16)
		filterBtn:SetPoint("RIGHT", closeBtn, "LEFT", -3, 0)
		if closeBtn.GetFrameLevel then
			filterBtn:SetFrameLevel(closeBtn:GetFrameLevel())
		end
		local fIcon = filterBtn:CreateTexture(nil, "ARTWORK")
		fIcon:SetAllPoints()
		if fIcon.SetAtlas and HasAtlas("ui-questtrackerbutton-filter") then
			fIcon:SetAtlas("ui-questtrackerbutton-filter")
		else
			fIcon:SetTexture([[Interface\ChatFrame\ChatFrameExpandArrow]])
		end
		if filterBtn.SetHighlightAtlas and HasAtlas("ui-questtrackerbutton-yellow-highlight") then
			filterBtn:SetHighlightAtlas("ui-questtrackerbutton-yellow-highlight", "ADD")
		end
		filterBtn:SetScript("OnClick", ns.Measured("RoutePlanner: panel options menu", function(self)
			GameTooltip:Hide()
			OpenPanelOptionsMenu(self)
		end))
		filterBtn:SetScript("OnEnter", ns.Measured("RoutePlanner: panel options tip", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, L.ROUTE_OPTIONS_TIP)
			GameTooltip:Show()
		end))
		filterBtn:SetScript("OnLeave", GameTooltip_Hide)
		panel.FilterBtn = filterBtn
	end

	panel.TransportToggle = CreateQuickToggle(panel, "useTransports", SHIP_ICON, L.ROUTE_USE_TRANSPORTS, L.ROUTE_USE_TRANSPORTS_DESC)
	panel.TransportToggle:SetPoint("TOPRIGHT", -12, -34)
	panel.TeleportToggle = CreateQuickToggle(panel, "useTeleports", HEARTH_ICON, L.ROUTE_USE_TELEPORTS, L.ROUTE_USE_TELEPORTS_DESC)
	panel.TeleportToggle:SetPoint("RIGHT", panel.TransportToggle, "LEFT", -6, 0)
	panel.GuideToggle = CreateQuickToggle(panel, "guideSteps", GUIDE_ICON, L.ROUTE_GUIDE_STEPS, L.ROUTE_GUIDE_STEPS_DESC)
	panel.GuideToggle:SetPoint("RIGHT", panel.TeleportToggle, "LEFT", -6, 0)

	panel.GoalIcon = panel:CreateTexture(nil, "ARTWORK")
	panel.GoalIcon:SetSize(18, 18)
	panel.GoalIcon:SetPoint("TOPLEFT", 12, -31)
	if panel.GoalIcon.SetAtlas and HasAtlas(GOAL_PIN_ATLAS) then
		panel.GoalIcon:SetAtlas(GOAL_PIN_ATLAS)
	else
		panel.GoalIcon:SetTexture(ROUTE_BUTTON_ICON)
		panel.GoalIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	end

	panel.Goal = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	panel.Goal:SetPoint("LEFT", panel.GoalIcon, "RIGHT", 6, 0)
	panel.Goal:SetPoint("RIGHT", panel.GuideToggle, "LEFT", -8, 0)
	panel.Goal:SetJustifyH("LEFT")
	panel.Goal:SetWordWrap(false)

	panel.Summary = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	panel.Summary:SetPoint("TOPLEFT", panel.GoalIcon, "BOTTOMLEFT", 2, -4)
	panel.Summary:SetPoint("RIGHT", panel.GuideToggle, "LEFT", -8, 0)
	panel.Summary:SetJustifyH("LEFT")
	panel.Summary:SetWordWrap(false)

	local inset = panel.Inset or CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
	inset:ClearAllPoints()
	inset:SetPoint("TOPLEFT", 6, -HEADER_HEIGHT)
	inset:SetPoint("BOTTOMRIGHT", -6, FOOTER_HEIGHT)
	panel.RouteInset = inset

	local scroll = CreateFrame("ScrollFrame", nil, inset, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 4, -4)
	scroll:SetPoint("BOTTOMRIGHT", -4, 4)
	scroll:EnableMouseWheel(true)
	if scroll.SetPanExtent then
		scroll:SetPanExtent(ROW_HEIGHT)
	end
	if scroll.ScrollBar then
		scroll.ScrollBar:ClearAllPoints()
		scroll.ScrollBar:SetPoint("TOPRIGHT", inset, "TOPRIGHT", -5, -6)
		scroll.ScrollBar:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -5, 6)
		if scroll.ScrollBar.SetHideIfUnscrollable then
			scroll.ScrollBar:SetHideIfUnscrollable(true)
		end
	end
	local content = CreateFrame("Frame", nil, scroll)
	content:SetWidth(PANEL_WIDTH - 24)
	content:SetHeight(ROW_HEIGHT)
	scroll:SetScrollChild(content)
	panel.Scroll = scroll
	panel.ListContent = content
	panel.rows = {}

	local emptyBox = CreateFrame("Frame", nil, inset)
	emptyBox:SetAllPoints()
	local emptyIconBox = CreateFrame("Frame", nil, emptyBox)
	emptyIconBox:SetSize(34, 34)
	emptyIconBox:SetPoint("CENTER", 0, 18)
	local emptyIcon = emptyIconBox:CreateTexture(nil, "ARTWORK")
	emptyIcon:SetAllPoints()
	emptyIcon:SetTexture(ROUTE_BUTTON_ICON)
	emptyIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	emptyIcon:SetDesaturated(true)
	emptyIcon:SetAlpha(0.55)
	ApplyIconBorder(emptyIconBox, 34)
	panel.Empty = emptyBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	panel.Empty:SetPoint("TOP", emptyIconBox, "BOTTOM", 0, -10)
	panel.Empty:SetPoint("LEFT", 18, 0)
	panel.Empty:SetPoint("RIGHT", -18, 0)
	panel.Empty:SetJustifyH("CENTER")
	panel.Empty:SetWordWrap(true)
	panel.Empty:SetText(L.ROUTE_NO_TARGET_PANEL)
	panel.EmptyBox = emptyBox

	panel.PickBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	panel.PickBtn:SetSize(148, 22)
	panel.PickBtn:SetPoint("BOTTOMLEFT", 8, 5)
	panel.PickBtn:SetText(L.ROUTE_PICK_TARGET)
	panel.PickBtn:SetScript("OnClick", ns.Measured("RoutePlanner: pick button", function()
		if pickActive then
			StopMapPick()
		else
			P.StartMapPick()
		end
	end))

	panel.ClearBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	panel.ClearBtn:SetSize(148, 22)
	panel.ClearBtn:SetPoint("BOTTOMRIGHT", -8, 5)
	panel.ClearBtn:SetText(L.ROUTE_CLEAR)
	panel.ClearBtn:SetScript("OnClick", ns.Measured("RoutePlanner: clear waypoint", function()
		StopMapPick()
		local waypoint = ns:GetModule("Waypoint")
		if waypoint and waypoint.Clear then
			waypoint.Clear()
		end
	end))

	local elapsed = 0
	ns.SetUpdate(panel, "RoutePlanner: map panel update", function(_, delta)
		elapsed = elapsed + delta
		if elapsed >= MAP_REFRESH_INTERVAL then
			elapsed = 0
			P.RefreshMapPanel()
		end
	end)
	P.mapPanel = panel
	return panel
end

function P.RefreshMapPanel()
	local db = RoutePlanner.db
	if not (db and db.enabled and WorldMapFrame and WorldMapFrame:IsShown()) then
		if P.mapPanel then
			P.mapPanel:Hide()
		end
		UpdateMapButtonVisuals()
		P.RefreshSecureButtons()
		return
	end
	local route = P.GetActiveRoute()
	local shouldShow = userOpenedPanel or (db.mapPanel and route ~= nil and not P.panelClosedForTarget)
	if not shouldShow then
		if P.mapPanel then
			P.mapPanel:Hide()
		end
		UpdateMapButtonVisuals()
		P.RefreshSecureButtons()
		return
	end
	local panel = P.mapPanel or CreateMapPanel()

	panel.GuideToggle:SyncState(db.guideSteps)
	panel.TeleportToggle:SyncState(db.useTeleports)
	panel.TransportToggle:SyncState(db.useTransports)

	local shownRows = 0
	local listHeight
	if not route then
		panel.Goal:SetText(L.ROUTE_GOAL_NONE)
		panel.Summary:SetText("")
		panel.Empty:SetText(L.ROUTE_NO_TARGET_PANEL)
		panel.EmptyBox:Show()
		panel.ClearBtn:Disable()
		listHeight = 128
	elseif not route.reachable then
		panel.Goal:SetText(route.goal.name or "?")
		panel.Summary:SetText(RED_FONT_COLOR and RED_FONT_COLOR:WrapTextInColorCode(L.ROUTE_UNREACHABLE) or L.ROUTE_UNREACHABLE)
		panel.Empty:SetText(L.ROUTE_UNREACHABLE_HINT)
		panel.EmptyBox:Show()
		panel.ClearBtn:Enable()
		listHeight = 128
	else
		panel.EmptyBox:Hide()
		panel.Goal:SetText(route.goal.name or "?")
		local totalText = P.FormatDuration(route.totalSeconds, not route.allMeasured)
		local countFmt = #route.steps == 1 and L.ROUTE_STEP_SINGLE or L.ROUTE_STEPS_SUMMARY
		local statusWord = route.allMeasured and L.ROUTE_TIME_MEASURED or L.ROUTE_TIME_ESTIMATED
		local meta = #route.steps == 1 and countFmt:format(statusWord) or countFmt:format(#route.steps, statusWord)
		panel.Summary:SetText(("%s  |cff9aa3b2%s|r"):format(totalText, meta))
		panel.ClearBtn:Enable()

		local activeIdx = P.ActiveStepIndex(route)
		local scrollable = #route.steps > MAX_VISIBLE_ROWS
		local rowWidth = PANEL_WIDTH - (scrollable and 36 or 22)
		panel.ListContent:SetWidth(rowWidth)

		for i, step in ipairs(route.steps) do
			local row = panel.rows[i] or CreateStepRow(i)
			local isActive = i == activeIdx
			local isCastable = isActive and (step.kind == "teleport" or step.kind == "hearth") and step.spellOrItem ~= nil
			local c = LINE_COLORS[step.kind] or LINE_COLORS.walk

			row.step = step
			row.stepIndex = i
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", panel.ListContent, "TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
			row:SetWidth(rowWidth)

			row.ActiveBg:SetShown(isActive)
			row.ActiveEdge:SetShown(isActive)
			row.Sep:SetShown(i < #route.steps)

			if i > 1 then
				local prevColor = LINE_COLORS[route.steps[i - 1].kind] or LINE_COLORS.walk
				row.LineTop:SetColorTexture(prevColor[1], prevColor[2], prevColor[3], 0.65)
				row.LineTop:Show()
			else
				row.LineTop:Hide()
			end
			if i < #route.steps then
				row.LineBottom:SetColorTexture(c[1], c[2], c[3], 0.65)
				row.LineBottom:Show()
			else
				row.LineBottom:Hide()
			end

			SetIconTexture(row.Icon, step)
			row.CastGlow:SetShown(isCastable)
			row.CastBadge:SetShown(isCastable)
			row.BadgeNum:SetText(i)
			if isActive then
				row.BadgeRim:SetVertexColor(1, 0.84, 0.30, 1)
				row.Label:SetFontObject("GameFontHighlight")
				row.Label:SetTextColor(1, 0.93, 0.58)
			else
				row.BadgeRim:SetVertexColor(c[1], c[2], c[3], 0.9)
				row.Label:SetFontObject("GameFontNormalSmall")
				row.Label:SetTextColor(0.92, 0.90, 0.85)
			end
			row.Label:SetText(step.label or "?")
			row.Time:SetText(P.FormatDuration(step.seconds, not step.measured))
			if step.measured then
				row.Time:SetTextColor(0.62, 0.94, 0.62)
			else
				row.Time:SetTextColor(0.86, 0.86, 0.86)
			end
			row.Detail:SetText(StepDetailText(step))
			if isCastable then
				row.Detail:SetTextColor(1, 0.84, 0.38)
			elseif step.measured and (step.kind == "flight" or step.kind == "transport") then
				row.Detail:SetTextColor(0.55, 0.84, 0.58)
			else
				row.Detail:SetTextColor(0.64, 0.66, 0.70)
			end
			row:Show()
			shownRows = shownRows + 1
		end
		local visible = math.min(MAX_VISIBLE_ROWS, math.max(1, shownRows))
		listHeight = visible * ROW_HEIGHT + 10
		panel.ListContent:SetHeight(math.max(visible * ROW_HEIGHT, shownRows * ROW_HEIGHT))
		if panel.Scroll and panel.Scroll.UpdateScrollChildRect then
			panel.Scroll:UpdateScrollChildRect()
		end
	end
	for i = shownRows + 1, #panel.rows do
		panel.rows[i]:Hide()
	end

	panel:SetHeight(HEADER_HEIGHT + listHeight + FOOTER_HEIGHT)
	PositionMapPanel()
	panel:Show()
	UpdateMapButtonVisuals()
	P.RefreshSecureButtons()
end

function P.ToggleMapPanel(forceShow)
	if not (RoutePlanner.db and RoutePlanner.db.enabled) then
		return
	end
	if forceShow ~= nil then
		userOpenedPanel = forceShow and true or false
	else
		userOpenedPanel = not (P.mapPanel and P.mapPanel:IsShown())
	end
	P.panelClosedForTarget = not userOpenedPanel
	PlayClickSound(userOpenedPanel)
	P.RefreshMapPanel()
end

---------------------------------------------------------------------------
-- Native World Map Button (matches WorldMapTrackingPinButtonTemplate)
---------------------------------------------------------------------------
local function PositionMapButton()
	if not (mapButton and WorldMapFrame and WorldMapFrame.GetCanvasContainer) then
		return
	end
	local container = WorldMapFrame:GetCanvasContainer()
	mapButton:ClearAllPoints()
	local anchor
	if WorldMapFrame.WorldMapTrackingPinButton and WorldMapFrame.WorldMapTrackingPinButton.IsShown
		and WorldMapFrame.WorldMapTrackingPinButton:IsShown() then
		anchor = WorldMapFrame.WorldMapTrackingPinButton
	elseif WorldMapFrame.WorldMapTrackingOptionsButton and WorldMapFrame.WorldMapTrackingOptionsButton.IsShown
		and WorldMapFrame.WorldMapTrackingOptionsButton:IsShown() then
		anchor = WorldMapFrame.WorldMapTrackingOptionsButton
	end
	if anchor then
		mapButton:SetPoint("TOP", anchor, "BOTTOM", 0, 0)
	else
		mapButton:SetPoint("TOPRIGHT", container, "TOPRIGHT", -4, -66)
	end
end

local function CreateMapButton()
	if mapButton or not (WorldMapFrame and WorldMapFrame.GetCanvasContainer) then
		return
	end
	local container = WorldMapFrame:GetCanvasContainer()
	mapButton = CreateFrame("Button", "ForeverPlusWorldMapRouteButton", container)
	mapButton:SetSize(32, 32)
	mapButton:SetFrameStrata("HIGH")

	if HasAtlas("MapCornerShadow-Right") then
		local shadow = mapButton:CreateTexture(nil, "BACKGROUND", nil, -1)
		shadow:SetAtlas("MapCornerShadow-Right", true)
		shadow:SetPoint("TOPRIGHT", 4, 1)
		shadow:SetTexCoord(0, 1, 1, 0)
	end

	mapButton.Background = mapButton:CreateTexture(nil, "BACKGROUND")
	mapButton.Background:SetSize(25, 25)
	mapButton.Background:SetPoint("TOPLEFT", 3, -4)
	mapButton.Background:SetTexture([[Interface\Minimap\UI-Minimap-Background]])

	mapButton.Icon = mapButton:CreateTexture(nil, "ARTWORK")
	mapButton.Icon:SetSize(20, 20)
	mapButton.Icon:SetPoint("TOPLEFT", 7, -6)
	mapButton.Icon:SetTexture(ROUTE_BUTTON_ICON)
	mapButton.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	mapButton.Mask = mapButton:CreateMaskTexture()
	mapButton.Mask:SetAllPoints(mapButton.Icon)
	mapButton.Mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mapButton.Icon:AddMaskTexture(mapButton.Mask)

	mapButton.IconOverlay = mapButton:CreateTexture(nil, "OVERLAY")
	mapButton.IconOverlay:SetAllPoints(mapButton.Icon)
	mapButton.IconOverlay:SetColorTexture(0, 0, 0, 0.30)
	mapButton.IconOverlay:Hide()

	mapButton.Border = mapButton:CreateTexture(nil, "OVERLAY", nil, 1)
	mapButton.Border:SetSize(54, 54)
	mapButton.Border:SetPoint("TOPLEFT", 0, 0)
	mapButton.Border:SetTexture([[Interface\Minimap\MiniMap-TrackingBorder]])

	mapButton.ActiveTexture = mapButton:CreateTexture(nil, "OVERLAY", nil, 2)
	mapButton.ActiveTexture:SetSize(37, 37)
	mapButton.ActiveTexture:SetPoint("TOPLEFT", mapButton.Border, "TOPLEFT", -2, 1)
	mapButton.ActiveTexture:SetTexture([[Interface\Minimap\UI-Minimap-ZoomButton-Toggle]])
	mapButton.ActiveTexture:SetBlendMode("ADD")
	mapButton.ActiveTexture:Hide()

	mapButton.RouteDot = mapButton:CreateTexture(nil, "OVERLAY", nil, 3)
	mapButton.RouteDot:SetSize(8, 8)
	mapButton.RouteDot:SetPoint("BOTTOMRIGHT", -2, 2)
	mapButton.RouteDot:SetTexture(ROUND_MASK)
	mapButton.RouteDot:SetVertexColor(1, 0.84, 0.28, 0.98)
	mapButton.RouteDot:Hide()

	local hl = mapButton:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetBlendMode("ADD")
	hl:SetTexture([[Interface\Minimap\UI-Minimap-ZoomButton-Highlight]])

	mapButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	mapButton:SetScript("OnMouseDown", ns.Measured("RoutePlanner: map button down", function(self)
		self.Icon:ClearAllPoints()
		self.Icon:SetPoint("TOPLEFT", 8, -8)
		self.IconOverlay:Show()
	end))
	mapButton:SetScript("OnMouseUp", ns.Measured("RoutePlanner: map button up", function(self)
		self.Icon:ClearAllPoints()
		self.Icon:SetPoint("TOPLEFT", 7, -6)
		self.IconOverlay:Hide()
	end))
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
	PositionMapButton()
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
		PositionMapButton()
		mapButton:SetShown(RoutePlanner.db and RoutePlanner.db.enabled and true or false)
		UpdateMapButtonVisuals()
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
			PositionMapButton()
			P.DrawMapOverlay()
			if P.mapPanel and P.mapPanel:IsShown() then
				PositionMapPanel()
				P.RefreshSecureButtons()
			end
		end)
		for _, method in ipairs({ "OnCanvasScaleChanged", "OnCanvasSizeChanged", "SynchronizeDisplayState" }) do
			if type(WorldMapFrame[method]) == "function" then
				hooksecurefunc(WorldMapFrame, method, reposition)
			end
		end
		WorldMapFrame:HookScript("OnShow", refresh)
		WorldMapFrame:HookScript("OnHide", ns.Measured("RoutePlanner: map hide", function()
			StopMapPick()
			if P.mapPanel then
				P.mapPanel:Hide()
			end
			ClearMapOverlay()
			UpdateMapButtonVisuals()
			P.RefreshSecureButtons()
		end))
		P.RefreshUI()
	end)
end
