-- Shift-wheel mode switcher on the player portrait with left-click toggle: Portrait wheel & clickable mode emblem on PlayerFrame
local _, ns = ...
local L = ns.L
local P = ns.PortraitModesPrivate
local AtlasIcon, FeatureSubOptions, IsFeatureSelected = P.AtlasIcon, P.FeatureSubOptions, P.IsFeatureSelected
local IsModeActive, ItemKey, MODES, ModeFeatures = P.IsModeActive, P.ItemKey, P.MODES, P.ModeFeatures
local ModeIcon, ModeIconRotation, OpenModeMenu, PORTRAIT_SHADE = P.ModeIcon, P.ModeIconRotation, P.OpenModeMenu, P.PORTRAIT_SHADE
local PortraitModes, StatusText, ToggleMode, VisualsDB = P.PortraitModes, P.StatusText, P.ToggleMode, P.VisualsDB
local WATCHED_MODULES = P.WATCHED_MODULES

---------------------------------------------------------------------------
-- Portrait wheel & clickable mode emblem on PlayerFrame
---------------------------------------------------------------------------
local portraitWheel, portraitBackground, portraitIcon, portraitShade, portraitShine
local optionListenerRegistered
local wanderlustHidden = false

local function ShowsOwnPortrait()
	local unit = PlayerFrame and PlayerFrame.unit
	return not ns.Secret(unit) and unit == "player"
end

local function PlayerFrameVisible()
	return not wanderlustHidden and PlayerFrame
		and (not PlayerFrame.GetEffectiveAlpha or ns.Number(PlayerFrame:GetEffectiveAlpha(), 1) > 0.05) or false
end

local function CanCyclePortrait()
	local db = VisualsDB()
	return db and db.playerPortraitWheel and ShowsOwnPortrait() and PlayerFrameVisible()
		and not EditModeManagerFrame:IsEditModeActive() or false
end

local function CurrentMode()
	local db, cdb = VisualsDB()
	if not (db and cdb and db.playerPortraitWheel and ShowsOwnPortrait()) then
		return nil
	end
	return MODES[cdb.playerPortraitMode] or MODES[1]
end

local lastWheelEnabled, lastInteractive

local function UpdatePortraitInput(_, event, key)
	if not portraitWheel then return end
	if event == "MODIFIER_STATE_CHANGED" and key and key ~= "LSHIFT" and key ~= "RSHIFT" then
		return
	end
	local canUse = CanCyclePortrait()
	local mode = CurrentMode()
	local interactive = canUse and mode ~= nil and mode.key ~= "normal"
	local wheelEnabled = canUse and IsShiftKeyDown() and true or false
	if lastWheelEnabled ~= wheelEnabled then
		lastWheelEnabled = wheelEnabled
		portraitWheel:EnableMouseWheel(wheelEnabled)
	end
	if lastInteractive ~= interactive then
		lastInteractive = interactive
		portraitWheel:SetMouseClickEnabled(interactive)
		portraitWheel:SetMouseMotionEnabled(interactive)
	end
	if not interactive then
		if portraitShine then portraitShine:Hide() end
		if GameTooltip:IsOwned(portraitWheel) then GameTooltip:Hide() end
		if P.menu and P.menu:IsShown() then P.menu:Hide() end
	end
end

local function ShowPortraitTooltip()
	local mode = CurrentMode()
	if not (portraitWheel and mode and mode.key ~= "normal" and CanCyclePortrait()) then
		return
	end
	local checkMark = AtlasIcon("common-icon-checkmark", 12)
	local crossMark = AtlasIcon("common-icon-redx", 12)
	-- Active lines white, inactive gray: green stays reserved for the click hints below.
	local function AddFeatureLine(text, selected, on, active, leftOffset)
		local mark
		if not selected then
			mark = "-"
		elseif on then
			mark = checkMark ~= "" and checkMark or "+"
		else
			mark = crossMark ~= "" and crossMark or "-"
		end
		local color = active and HIGHLIGHT_FONT_COLOR or GRAY_FONT_COLOR
		GameTooltip_AddColoredLine(GameTooltip, mark .. " " .. text, color, false, leftOffset)
	end
	GameTooltip:SetOwner(portraitWheel, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, ("%s (%s)"):format(mode.name, StatusText(mode.key)))
	local features = ModeFeatures(mode.key)
	if #features == 0 then
		GameTooltip_AddColoredLine(GameTooltip, L.PORTRAIT_MODES_EMPTY_SHORT, GRAY_FONT_COLOR)
	else
		for _, feature in ipairs(features) do
			local selected = IsFeatureSelected(ItemKey(feature))
			local on = feature.isOn()
			AddFeatureLine(feature.name, selected, on, selected and on)
			if not feature.isSub then
				local subs = FeatureSubOptions(feature, mode.key)
				if subs then
					for _, sub in ipairs(subs) do
						local subOn = sub.isOn()
						AddFeatureLine(sub.name, selected, subOn, selected and on and subOn, 16)
					end
				end
			end
		end
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip_AddInstructionLine(GameTooltip, L.PORTRAIT_MODE_HINT_LEFT, false)
	GameTooltip_AddInstructionLine(GameTooltip, L.PORTRAIT_MODE_HINT_RIGHT, false)
	GameTooltip_AddInstructionLine(GameTooltip, L.PORTRAIT_MODE_HINT_WHEEL, false)
	GameTooltip:Show()
end

P.UpdatePlayerPortrait = function()
	if not portraitWheel then return end
	if wanderlustHidden then
		portraitIcon:Hide()
		portraitBackground:Hide()
		if portraitShade then portraitShade:Hide() end
		if portraitShine then portraitShine:Hide() end
		UpdatePortraitInput()
		return
	end
	local mode = CurrentMode()
	local iconShown = false
	local icon = mode and mode.key ~= "normal" and ModeIcon(mode.key)
	if icon then
		local active = IsModeActive(mode.key)
		local rotation = ModeIconRotation(mode.key, icon)
		iconShown = portraitIcon:SetTexture(icon) ~= false
		portraitIcon:SetRotation(rotation)
		portraitIcon:SetDesaturated(not active)
		if active then
			-- Slightly warm, toned brightness so icons sit naturally inside the bronze portrait frame.
			portraitIcon:SetVertexColor(0.92, 0.90, 0.86)
			portraitIcon:SetAlpha(1)
		else
			portraitIcon:SetVertexColor(0.68, 0.68, 0.68)
			portraitIcon:SetAlpha(0.84)
		end
		if portraitShine then
			portraitShine:SetTexture(icon)
			portraitShine:SetRotation(rotation)
		end
	end
	portraitIcon:SetShown(iconShown)
	portraitBackground:SetShown(iconShown)
	if portraitShade then
		portraitShade:SetShown(iconShown)
	end
	if not iconShown and portraitShine then
		portraitShine:Hide()
	end
	UpdatePortraitInput()
	if portraitWheel:IsMouseOver() and iconShown then
		ShowPortraitTooltip()
	end
end

local function OnAnyOptionChanged(moduleName)
	if not P.suppressOptionNotify and WATCHED_MODULES[moduleName] then
		P.UpdatePlayerPortrait()
		P.RefreshMenu()
	end
end

function PortraitModes.SetWanderlustHidden(hidden)
	hidden = hidden and true or false
	if hidden == wanderlustHidden then return end
	wanderlustHidden = hidden
	P.UpdatePlayerPortrait()
end

function PortraitModes.Refresh()
	if not portraitWheel then return end
	P.UpdatePlayerPortrait()
	local visuals = ns:GetModule("Visuals")
	local enabled = visuals and visuals.db and visuals.db.playerPortraitWheel or false
	if visuals then
		visuals:ToggleEvent("MODIFIER_STATE_CHANGED", enabled, UpdatePortraitInput)
		visuals:ToggleEvent("PLAYER_ENTERING_WORLD", enabled, P.UpdatePlayerPortrait)
	end
end

function PortraitModes.Setup()
	local container = PlayerFrame and PlayerFrame.PlayerFrameContainer
	local portrait = container and container.PlayerPortrait
	local mask = container and container.PlayerPortraitMask
	if not (portrait and mask) then return end

	portraitWheel = CreateFrame("Button", "ForeverPlusPlayerPortraitWheel", container)
	portraitWheel:SetAllPoints(portrait)
	portraitWheel:SetFrameLevel(PlayerFrame:GetFrameLevel() + 12)
	portraitWheel:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	portraitWheel:SetPassThroughButtons("MiddleButton", "Button4", "Button5")
	portraitWheel:SetMouseClickEnabled(false)
	portraitWheel:SetMouseMotionEnabled(false)

	portraitWheel:SetScript("OnMouseWheel", ns.Measured("PortraitModes: cycle mode", function(_, delta)
		if delta == 0 or not IsShiftKeyDown() or not CanCyclePortrait() then return end
		local _, cdb = VisualsDB()
		if not cdb then return end
		local current = cdb.playerPortraitMode
		if not MODES[current] then current = 1 end
		local step = delta > 0 and 1 or -1
		cdb.playerPortraitMode = (current - 1 + step) % #MODES + 1
		P.UpdatePlayerPortrait()
		local mode = CurrentMode()
		if P.menu and P.menu:IsShown() then
			if mode and mode.key ~= "normal" then
				P.selectedMenuMode = mode.key
				P.listScrollOffset = 0
				P.RefreshMenu()
			else
				P.menu:Hide()
			end
		end
	end))

	portraitWheel:SetScript("OnClick", ns.Measured("PortraitModes: portrait click", function(self, button)
		if IsModifierKeyDown() or not CanCyclePortrait() then return end
		local mode = CurrentMode()
		if not (mode and mode.key ~= "normal") then return end
		if button == "LeftButton" then
			ToggleMode(mode.key)
		elseif button == "RightButton" then
			if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
			OpenModeMenu(self, mode.key)
		end
	end))

	portraitWheel:SetScript("OnEnter", ns.Measured("PortraitModes: portrait enter", function()
		local mode = CurrentMode()
		if mode and mode.key ~= "normal" and CanCyclePortrait() then
			if portraitShine then portraitShine:Show() end
			ShowPortraitTooltip()
		end
	end))

	portraitWheel:SetScript("OnLeave", ns.Measured("PortraitModes: portrait leave", function()
		if portraitShine then portraitShine:Hide() end
		if GameTooltip:IsOwned(portraitWheel) then GameTooltip:Hide() end
	end))

	portraitWheel:SetScript("OnHide", ns.Measured("PortraitModes: portrait hide", function()
		if portraitShine then portraitShine:Hide() end
		if P.menu and P.menu:IsShown() then P.menu:Hide() end
	end))

	-- Fill the portrait circle edge-to-edge under the portrait's own mask.
	portraitBackground = container:CreateTexture(nil, "ARTWORK", nil, 0)
	portraitBackground:SetAllPoints(portrait)
	portraitBackground:AddMaskTexture(mask)
	portraitBackground:SetColorTexture(0.06, 0.05, 0.04, 1)

	portraitIcon = container:CreateTexture(nil, "ARTWORK", nil, 1)
	portraitIcon:SetAllPoints(portrait)
	portraitIcon:SetTexCoord(0.04, 0.96, 0.04, 0.96)
	portraitIcon:AddMaskTexture(mask)

	-- Soft inner edge vignette embeds the icon smoothly inside the portrait ring.
	portraitShade = container:CreateTexture(nil, "ARTWORK", nil, 2)
	portraitShade:SetAllPoints(portrait)
	portraitShade:SetTexture(PORTRAIT_SHADE)
	portraitShade:AddMaskTexture(mask)

	portraitShine = container:CreateTexture(nil, "ARTWORK", nil, 3)
	portraitShine:SetAllPoints(portrait)
	portraitShine:SetTexCoord(0.04, 0.96, 0.04, 0.96)
	portraitShine:AddMaskTexture(mask)
	portraitShine:SetBlendMode("ADD")
	portraitShine:SetAlpha(0.18)
	portraitShine:Hide()

	hooksecurefunc("UnitFrame_SetUnit", ns.Measured("PortraitModes: unit changed", function(frame)
		local db = VisualsDB()
		if frame == PlayerFrame and db and db.playerPortraitWheel then
			P.UpdatePlayerPortrait()
		end
	end))

	local visuals = ns:GetModule("Visuals")
	local onEditMode = ns.Measured("PortraitModes: edit mode", UpdatePortraitInput)
	EventRegistry:RegisterCallback("EditMode.Enter", onEditMode, visuals)
	EventRegistry:RegisterCallback("EditMode.Exit", onEditMode, visuals)
	if not optionListenerRegistered then
		optionListenerRegistered = true
		ns.RegisterOptionListener(OnAnyOptionChanged)
	end
	PortraitModes.Refresh()
end
