-- Mover: Companion panel beside EditModeManagerFrame to toggle Action Bars 2–8
-- directly in Edit Mode without leaving it for the game's options window.
local _, ns = ...
local L = ns.L
local Mover = ns:GetModule("Mover")
local P = ns.MoverPrivate

local NUM_BARS = 7 -- Action Bars 2..8
local CACHE_TIMEOUT = 10
local PANEL_GAP = 8
local MIN_WIDTH = 196
local ROW_HEIGHT = 24

local panel
local checks = {}
local togglesCache
local lastCacheTime = 0
local hookedManager

local function IsVisibilityForced()
	return C_GameRules and C_GameRules.IsMultiActionBarVisibilityForced
		and C_GameRules.IsMultiActionBarVisibilityForced() and true or false
end

local function ReadToggles()
	if type(GetActionBarToggles) ~= "function" then
		return { false, false, false, false, false, false, false }
	end
	local b1, b2, b3, b4, b5, b6, b7 = GetActionBarToggles()
	return {
		b1 and true or false,
		b2 and true or false,
		b3 and true or false,
		b4 and true or false,
		b5 and true or false,
		b6 and true or false,
		b7 and true or false,
	}
end

local function BarLabel(index)
	local barNum = index + 1
	if type(OPTION_SHOW_ACTION_BAR) == "string" then
		return OPTION_SHOW_ACTION_BAR:format(barNum)
	end
	return L.MOVER_ACTIONBAR_FMT:format(barNum)
end

local function BarTooltip(index)
	local barNum = index + 1
	local tip = _G["OPTION_SHOW_ACTION_BAR" .. barNum .. "_TOOLTIP"]
	if type(tip) == "string" and tip ~= "" then
		return tip
	end
	return L.MOVER_ACTIONBAR_TIP
end

local function SyncChecks(state)
	local forced = IsVisibilityForced()
	for index = 1, NUM_BARS do
		local check = checks[index]
		if check then
			check:SetChecked(state[index] and true or false)
			check:SetEnabled(not forced)
		end
	end
end

local function RefreshState()
	togglesCache = nil
	SyncChecks(ReadToggles())
end

local function PlacePanel()
	local manager = EditModeManagerFrame
	if not (panel and manager) then
		return
	end
	panel:ClearAllPoints()
	local right = ns.Number(manager:GetRight(), 0)
	local screenWidth = ns.Number(UIParent:GetWidth(), 0)
	local panelWidth = ns.Number(panel:GetWidth(), MIN_WIDTH)
	if screenWidth == 0 or (screenWidth - right >= panelWidth + PANEL_GAP + 8) then
		panel:SetPoint("TOPLEFT", manager, "TOPRIGHT", PANEL_GAP, 0)
	else
		panel:SetPoint("TOPRIGHT", manager, "TOPLEFT", -PANEL_GAP, 0)
	end
end

local function ApplyToggle(index, checked)
	if InCombatLockdown() then
		ns.Print(L.MOVER_ACTIONBARS_COMBAT)
		SyncChecks(togglesCache or ReadToggles())
		return
	end
	if IsVisibilityForced() then
		SyncChecks(ReadToggles())
		return
	end
	local now = GetTime()
	if not togglesCache or (now - lastCacheTime > CACHE_TIMEOUT) then
		togglesCache = ReadToggles()
	end
	lastCacheTime = now
	togglesCache[index] = checked and true or false
	-- Call SetActionBarToggles + MultiActionBar_Update directly rather than Settings.SetValue,
	-- which would evaluate Blizzard's settings panel in a tainted path.
	if type(SetActionBarToggles) == "function" then
		SetActionBarToggles(
			togglesCache[1], togglesCache[2], togglesCache[3], togglesCache[4],
			togglesCache[5], togglesCache[6], togglesCache[7]
		)
	end
	if type(MultiActionBar_Update) == "function" then
		MultiActionBar_Update()
	end
	if StatusTrackingBarManager and StatusTrackingBarManager.UpdateBarTicks then
		StatusTrackingBarManager:UpdateBarTicks()
	end
	SyncChecks(togglesCache)
end

local function CreateActionBarPanel()
	local frame = ns.CreatePanel("ForeverPlusEditModeActionBars", { escape = false })
	frame.Title:SetText(type(ACTIONBARS_LABEL) == "string" and ACTIONBARS_LABEL or L.MOVER_ACTIONBARS_TITLE)

	local maxTextWidth = ns.Number(frame.Title:GetStringWidth(), 0)
	local y = -34
	for index = 1, NUM_BARS do
		local label = BarLabel(index)
		local check = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
		check:SetPoint("TOPLEFT", 10, y)
		check:SetSize(24, 24)
		check.Text:SetText(label)
		local textWidth = ns.Number(check.Text:GetStringWidth(), 0)
		if textWidth > maxTextWidth then
			maxTextWidth = textWidth
		end
		check:SetHitRectInsets(0, -math.max(textWidth, 120), 0, 0)
		check:SetScript("OnClick", ns.Measured("Mover: Edit Mode action bar toggle", function(self)
			ApplyToggle(index, self:GetChecked())
		end))
		ns.SetEditTooltip(check, label, BarTooltip(index))
		checks[index] = check
		y = y - ROW_HEIGHT
	end

	local width = math.max(MIN_WIDTH, math.ceil(maxTextWidth) + 52)
	frame:SetSize(width, -y + 12)
	frame.checks = checks
	return frame
end

local function UpdatePanelVisibility()
	local manager = EditModeManagerFrame
	local shouldShow = Mover.db.actionBarToggles and manager and manager:IsShown() and true or false
	if shouldShow then
		panel = panel or CreateActionBarPanel()
		RefreshState()
		PlacePanel()
		panel:Show()
	elseif panel then
		panel:Hide()
	end
end

P.RefreshActionBarPanel = UpdatePanelVisibility

P.SetupEditModeActionBars = function()
	local manager = EditModeManagerFrame
	if not manager or hookedManager == manager then
		return
	end
	hookedManager = manager
	manager:HookScript("OnShow", ns.Measured("Mover: show Edit Mode action bar panel", UpdatePanelVisibility))
	manager:HookScript("OnHide", ns.Measured("Mover: hide Edit Mode action bar panel", function()
		if panel then
			panel:Hide()
		end
	end))
	manager:HookScript("OnDragStop", ns.Measured("Mover: place Edit Mode action bar panel", function()
		if panel and panel:IsShown() then
			PlacePanel()
		end
	end))
	UpdatePanelVisibility()
end

if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("ActionBarShownSettingUpdated", ns.Measured("Mover: sync Edit Mode action bars", function()
		togglesCache = nil
		if panel and panel:IsShown() then
			SyncChecks(ReadToggles())
		end
	end), Mover)
end
