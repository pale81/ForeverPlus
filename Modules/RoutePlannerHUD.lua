-- Route planner HUD & combat-safe secure teleport/hearthstone buttons.
local _, ns = ...
local L = ns.L
local P = ns.RoutePlannerPrivate
local RoutePlanner = P.RoutePlanner

local WALK_ICON = P.WALK_ICON
local ROUND_MASK = P.ROUND_MASK
local LINE_COLORS = P.LINE_COLORS
local ApplyIconBorder = P.ApplyIconBorder
local ApplyActionGlow = P.ApplyActionGlow
local SetIconTexture = P.SetIconTexture

local HUD_WIDTH = 282
local HUD_HEIGHT = 52
local MAX_HUD_DOTS = 8
local HUD_REFRESH_INTERVAL = 1.0

local secureHolder, panelCastBtn, panelPillCastBtn, hudCastBtn
local secureRefreshPending = false
local hudDragging = false
local hudDragEndedAt = 0

---------------------------------------------------------------------------
-- Combat-safe secure action buttons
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
	btn:SetFrameStrata("DIALOG")
	btn:RegisterForClicks("LeftButtonUp")
	btn.Highlight = btn:CreateTexture(nil, "HIGHLIGHT")
	btn.Highlight:SetAllPoints()
	btn.Highlight:SetColorTexture(1, 0.92, 0.55, 0.25)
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
	local step, activeIdx = nil, nil
	if enabled then
		step, activeIdx = RoutePlanner.GetActiveStep()
	end
	local castEntry = step and (step.kind == "teleport" or step.kind == "hearth") and step.spellOrItem or nil
	local mapPanel = P.mapPanel
	local activeRow = mapPanel and mapPanel.rows and mapPanel.rows[activeIdx or 1]

	if mapPanel and mapPanel:IsShown() and route and route.reachable and castEntry and activeRow and activeRow:IsShown() then
		if not panelCastBtn then
			panelCastBtn = SetupCastButton("ForeverPlusRoutePanelCast")
		end
		SyncCastButton(panelCastBtn, activeRow.IconBox, castEntry)
		if activeRow.CastBadge and activeRow.CastBadge:IsShown() then
			if not panelPillCastBtn then
				panelPillCastBtn = SetupCastButton("ForeverPlusRoutePanelPillCast")
			end
			SyncCastButton(panelPillCastBtn, activeRow.CastBadge, castEntry)
		elseif panelPillCastBtn then
			SyncCastButton(panelPillCastBtn, nil, nil)
		end
	else
		if panelCastBtn then
			SyncCastButton(panelCastBtn, nil, nil)
		end
		if panelPillCastBtn then
			SyncCastButton(panelPillCastBtn, nil, nil)
		end
	end

	local routeHUD = P.routeHUD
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
-- Compact on-screen Route HUD (movable & lockable via ns:RegisterDisplay)
---------------------------------------------------------------------------
local function CreateRouteHUD()
	local routeHUD = ns.CreatePanel("ForeverPlusRouteHUD", { strata = "MEDIUM", escape = false })
	routeHUD:SetSize(HUD_WIDTH, HUD_HEIGHT)

	-- Colored left accent bar reflecting current leg mode (walk/flight/ship/teleport).
	routeHUD.Accent = routeHUD:CreateTexture(nil, "ARTWORK", nil, 0)
	routeHUD.Accent:SetPoint("TOPLEFT", 4, -5)
	routeHUD.Accent:SetPoint("BOTTOMLEFT", 4, 5)
	routeHUD.Accent:SetWidth(3)
	routeHUD.Accent:SetColorTexture(0.95, 0.78, 0.28, 0.95)

	routeHUD.IconBox = CreateFrame("Frame", nil, routeHUD)
	routeHUD.IconBox:SetSize(30, 30)
	routeHUD.IconBox:SetPoint("LEFT", 12, 0)
	routeHUD.Icon = routeHUD.IconBox:CreateTexture(nil, "ARTWORK")
	routeHUD.Icon:SetAllPoints()
	routeHUD.IconBorder = ApplyIconBorder(routeHUD.IconBox, 30)
	routeHUD.CastGlow = ApplyActionGlow(routeHUD.IconBox)

	routeHUD.ETA = routeHUD:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	routeHUD.ETA:SetPoint("TOPRIGHT", -10, -9)
	routeHUD.ETA:SetJustifyH("RIGHT")

	routeHUD.Step = routeHUD:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	routeHUD.Step:SetPoint("TOPLEFT", routeHUD.IconBox, "TOPRIGHT", 9, 0)
	routeHUD.Step:SetPoint("RIGHT", routeHUD.ETA, "LEFT", -8, 0)
	routeHUD.Step:SetJustifyH("LEFT")
	routeHUD.Step:SetWordWrap(false)

	-- Step progress dots anchored neatly at bottom-right.
	routeHUD.dots = {}
	for i = 1, MAX_HUD_DOTS do
		local dot = routeHUD:CreateTexture(nil, "OVERLAY")
		dot:SetSize(6, 6)
		dot:SetTexture(ROUND_MASK)
		dot:Hide()
		routeHUD.dots[i] = dot
	end

	routeHUD.Goal = routeHUD:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	routeHUD.Goal:SetPoint("TOPLEFT", routeHUD.Step, "BOTTOMLEFT", 0, -4)
	routeHUD.Goal:SetPoint("RIGHT", -68, 0)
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
				if P.ToggleMapPanel then
					P.ToggleMapPanel(true)
				end
			else
				ns.PrintAlways(L.ROUTE_OPEN_MAP_HINT)
			end
		elseif button == "MiddleButton" then
			ns.SetOption("RoutePlanner", "guideSteps", not RoutePlanner.db.guideSteps)
		end
	end))

	local elapsed = 0
	local refreshHUD = ns.Measured("RoutePlanner: HUD update", P.RefreshHUD)
	routeHUD:SetScript("OnUpdate", function(_, delta)
		elapsed = elapsed + delta
		if elapsed >= HUD_REFRESH_INTERVAL then
			elapsed = 0
			refreshHUD()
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
	P.routeHUD = routeHUD
	return routeHUD
end

function P.RefreshHUD()
	local db = RoutePlanner.db
	local routeHUD = P.routeHUD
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
		routeHUD = CreateRouteHUD()
	end
	if not route.reachable then
		routeHUD.Accent:SetColorTexture(0.85, 0.30, 0.30, 0.90)
		routeHUD.Icon:SetTexture(WALK_ICON)
		routeHUD.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		routeHUD.CastGlow:Hide()
		routeHUD.Step:SetText(L.ROUTE_UNREACHABLE)
		routeHUD.ETA:SetText("")
		routeHUD.Goal:SetText(route.goal.name or "?")
		for i = 1, MAX_HUD_DOTS do
			routeHUD.dots[i]:Hide()
		end
	else
		local step, idx = RoutePlanner.GetActiveStep()
		local c = step and LINE_COLORS[step.kind] or LINE_COLORS.walk
		local isCastable = step and (step.kind == "teleport" or step.kind == "hearth") and step.spellOrItem ~= nil
		routeHUD.Accent:SetColorTexture(c[1], c[2], c[3], 0.95)
		SetIconTexture(routeHUD.Icon, step)
		routeHUD.CastGlow:SetShown(isCastable and true or false)
		routeHUD.Step:SetText(step and step.label or "")
		routeHUD.ETA:SetText(P.FormatDuration(route.totalSeconds, not route.allMeasured))
		routeHUD.Goal:SetText(route.goal.name or "?")

		local dotCount = #route.steps > 1 and math.min(#route.steps, MAX_HUD_DOTS) or 0
		for i = 1, MAX_HUD_DOTS do
			local dot = routeHUD.dots[i]
			if i <= dotCount then
				dot:ClearAllPoints()
				dot:SetPoint("BOTTOMRIGHT", routeHUD, "BOTTOMRIGHT", -10 - (dotCount - i) * 9, 10)
				if i == (idx or 1) then
					dot:SetVertexColor(1, 0.86, 0.32, 1)
				elseif i < (idx or 1) then
					dot:SetVertexColor(0.45, 0.78, 0.45, 0.80)
				else
					dot:SetVertexColor(0.42, 0.44, 0.48, 0.65)
				end
				dot:Show()
			else
				dot:Hide()
			end
		end
	end
	routeHUD:Show()
	P.RefreshSecureButtons()
end
