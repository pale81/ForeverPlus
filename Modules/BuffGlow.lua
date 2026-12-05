-- Action-button recommendation glow and Shaman weapon-imbue bar highlight.
local _, ns = ...

local Advisor = ns.BuffAdvisor
local PROC_FLIPBOOK_ATLAS = "rotationhelper-procloopblue-flipbook"
local BORDER_ATLAS = "ui-hud-actionbar-iconframe-border"
local FALLBACK_ATLAS = "ui-hud-actionbar-iconframe-mouseover"
local GLOW_COLOR = { 0.30, 0.82, 1.0 }

local function HasAtlas(name)
	return C_Texture and type(C_Texture.GetAtlasInfo) == "function" and C_Texture.GetAtlasInfo(name) ~= nil
end

local function SizeGlow(glow, button)
	local w, h
	if button.GetSize then w, h = button:GetSize() end
	w, h = ns.Number(w, 45), ns.Number(h, 45)
	if w <= 0 then w = 45 end
	if h <= 0 then h = 45 end
	glow:SetSize(w, h)
	if glow.flipbook then
		glow.flipbook:SetSize(w * 1.38, h * 1.38)
	end
	if glow.edge then
		glow.edge:SetSize(w * (46 / 45), h)
	end
end

local function StartGlowAnimations(glow)
	if glow.flipAnim and (not glow.flipAnim.IsPlaying or not glow.flipAnim:IsPlaying()) then
		glow.flipAnim:Play()
	end
	if glow.pulse and (not glow.pulse.IsPlaying or not glow.pulse:IsPlaying()) then
		glow.pulse:Play()
	end
end

local function StopGlowAnimations(glow)
	if glow.flipAnim then glow.flipAnim:Stop() end
	if glow.flipbook then glow.flipbook:SetAlpha(0) end
	if glow.pulse then glow.pulse:Stop() end
end

function ns.HideRecommendationGlow(glow)
	if glow and glow:IsShown() then
		StopGlowAnimations(glow)
		glow:Hide()
	end
end

function ns.ShowRecommendationGlow(store, button)
	local glow = store[button]
	if not glow then
		glow = CreateFrame("Frame", nil, button)
		glow:Hide()
		glow:EnableMouse(false)
		glow:SetPoint("CENTER", button, "CENTER")
		glow:SetFrameLevel(ns.Number(button:GetFrameLevel(), 1) + 4)

		-- Crisp edge glow flush with the modern rounded action button frame.
		local edge = glow:CreateTexture(nil, "OVERLAY", nil, 5)
		edge:SetPoint("CENTER", glow, "CENTER")
		edge:SetBlendMode("ADD")
		if HasAtlas(BORDER_ATLAS) then
			edge:SetAtlas(BORDER_ATLAS)
		elseif HasAtlas(FALLBACK_ATLAS) then
			edge:SetAtlas(FALLBACK_ATLAS)
		else
			edge:SetColorTexture(GLOW_COLOR[1], GLOW_COLOR[2], GLOW_COLOR[3], 0.55)
		end
		edge:SetVertexColor(GLOW_COLOR[1], GLOW_COLOR[2], GLOW_COLOR[3])
		glow.edge = edge

		local pulse = edge:CreateAnimationGroup()
		pulse:SetLooping("BOUNCE")
		local fade = pulse:CreateAnimation("Alpha")
		fade:SetFromAlpha(1)
		fade:SetToAlpha(0.55)
		fade:SetDuration(0.85)
		fade:SetSmoothing("IN_OUT")
		glow.pulse = pulse

		-- Native Blizzard blue animated proc loop when the atlas is present.
		-- Base alpha stays 0 so the raw 6x5 spritesheet can never show when the
		-- FlipBook animation is stopped (e.g. parent hide/show or first frame).
		if HasAtlas(PROC_FLIPBOOK_ATLAS) then
			local flipbook = glow:CreateTexture(nil, "OVERLAY", nil, 6)
			flipbook:SetPoint("CENTER", glow, "CENTER")
			flipbook:SetAtlas(PROC_FLIPBOOK_ATLAS)
			flipbook:SetBlendMode("ADD")
			flipbook:SetAlpha(0)
			glow.flipbook = flipbook

			local anim = flipbook:CreateAnimationGroup()
			anim:SetLooping("REPEAT")
			if anim.SetToFinalAlpha then anim:SetToFinalAlpha(false) end
			local showAlpha = anim:CreateAnimation("Alpha")
			showAlpha:SetFromAlpha(1)
			showAlpha:SetToAlpha(1)
			showAlpha:SetDuration(1.0)
			showAlpha:SetOrder(1)
			local fb = anim:CreateAnimation("FlipBook")
			if fb.SetFlipBookRows then
				fb:SetFlipBookRows(6)
				fb:SetFlipBookColumns(5)
				fb:SetFlipBookFrames(30)
				fb:SetFlipBookFrameWidth(0)
				fb:SetFlipBookFrameHeight(0)
			end
			fb:SetDuration(1.0)
			fb:SetOrder(1)
			glow.flipAnim = anim
		end

		glow:SetScript("OnShow", StartGlowAnimations)
		glow:SetScript("OnHide", StopGlowAnimations)
		store[button] = glow
	end
	SizeGlow(glow, button)
	if not glow:IsShown() then
		glow:Show()
	end
	StartGlowAnimations(glow)
	return glow
end

---------------------------------------------------------------------------
-- Shaman weapon-imbue recommendation on the action bars (uses BuffAdvisor).
---------------------------------------------------------------------------
local shamanWatch, shamanPending
local shamanButtons = {}
local shamanGlows = setmetatable({}, { __mode = "k" })

local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function ActionSpellID(slot)
	local actionType, id = GetActionInfo(slot)
	if actionType == "macro" then
		id = GetMacroSpell(id)
		actionType = id and "spell"
	end
	return actionType == "spell" and ns.Number(id) or nil
end

local function ClearShamanGlows()
	for button in pairs(shamanButtons) do
		ns.HideRecommendationGlow(shamanGlows[button])
	end
	wipe(shamanButtons)
end

local function UpdateShamanHighlights()
	shamanPending = false
	local visuals = ns:GetModule("Visuals")
	local resting = IsResting()
	if not (visuals and visuals.db and visuals.db.shamanRecommendations)
		or select(2, UnitClass("player")) ~= "SHAMAN"
		or InCombatLockdown()
		or (not ns.Secret(resting) and resting == true) then
		ClearShamanGlows()
		return
	end
	local mainEnchant = Advisor.ReadMainHandEnchant()
	if mainEnchant and ns.WeaponImbues and ns.WeaponImbues[mainEnchant] then
		ClearShamanGlows()
		return
	end
	Advisor.Invalidate()
	local best = Advisor.Best("imbues", nil, nil, true)
	local families = best and best.dps and best.dps > 0 and best.families
	ClearShamanGlows()
	if not families then
		return
	end
	for _, button in pairs(ActionBarButtonEventsFrame and ActionBarButtonEventsFrame.frames or {}) do
		local slot = ns.Number(button.action)
		local spellID = slot and ActionSpellID(slot)
		local name = spellID and PlainString(C_Spell.GetSpellName(spellID))
		if name and families[name] then
			shamanButtons[button] = true
			ns.ShowRecommendationGlow(shamanGlows, button)
		end
	end
end

local SHAMAN_EVENTS = {
	"PLAYER_ENTERING_WORLD", "PLAYER_UPDATE_RESTING", "PLAYER_EQUIPMENT_CHANGED",
	"SPELLS_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_SPECIALIZATION_CHANGED",
	"TRAIT_CONFIG_UPDATED", "TRAIT_TREE_CURRENCY_INFO_UPDATED",
	"ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR", "UPDATE_MACROS",
	"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "SPELL_POWER_CHANGED",
}
local SHAMAN_UNIT_EVENTS = { "UNIT_INVENTORY_CHANGED", "UNIT_STATS", "UNIT_ATTACK_POWER" }

function Advisor.UpdateShamanWatch()
	local visuals = ns:GetModule("Visuals")
	local enabled = visuals and visuals.db and visuals.db.shamanRecommendations
		and select(2, UnitClass("player")) == "SHAMAN"
	if enabled then
		if not shamanWatch then
			shamanWatch = CreateFrame("Frame")
			shamanWatch:SetScript("OnEvent", ns.Measured("BuffAdvisor: shaman event", function(_, event)
				if event == "PLAYER_REGEN_DISABLED" then
					ClearShamanGlows()
					return
				end
				if not shamanPending then
					shamanPending = true
					ns.After("BuffAdvisor: shaman update", 0.05, UpdateShamanHighlights)
				end
			end))
		end
		for _, event in ipairs(SHAMAN_EVENTS) do
			if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then
				shamanWatch:RegisterEvent(event)
			end
		end
		for _, event in ipairs(SHAMAN_UNIT_EVENTS) do
			if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then
				shamanWatch:RegisterUnitEvent(event, "player")
			end
		end
	elseif shamanWatch then
		shamanWatch:UnregisterAllEvents()
	end
	UpdateShamanHighlights()
end

local settingsListeners = {}

function Advisor.OnSettingsChanged(callback)
	if type(callback) == "function" then
		settingsListeners[#settingsListeners + 1] = callback
	end
end

function Advisor.NotifySettingsChanged(source)
	Advisor.Invalidate()
	if Advisor.onSettingsChanged then
		Advisor.onSettingsChanged(source)
	end
	for _, callback in ipairs(settingsListeners) do
		callback(source)
	end
	UpdateShamanHighlights()
end

Advisor.ShamanGlows = shamanGlows
