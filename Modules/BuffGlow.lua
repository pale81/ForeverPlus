-- Action-button recommendation glow and Shaman/Rogue/Warrior bar highlights.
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

local function ActionItemID(slot)
	local actionType, id = GetActionInfo(slot)
	if ns.Secret(actionType) or ns.Secret(id) or not id then return nil end
	if actionType == "macro" and type(GetMacroItem) == "function" then
		local _, link = GetMacroItem(id)
		local itemID = link and not ns.Secret(link) and C_Item and C_Item.GetItemInfoInstant and C_Item.GetItemInfoInstant(link)
		return ns.Number(itemID)
	end
	return actionType == "item" and ns.Number(id) or nil
end

local function HasMeleeWeapon(slot)
	local id = ns.Number(GetInventoryItemID("player", slot))
	if not id then return false end
	local _, _, _, equipLoc, _, itemClass, subClass = C_Item.GetItemInfoInstant(id)
	return not ns.Secret(itemClass) and not ns.Secret(subClass) and not ns.Secret(equipLoc)
		and itemClass == Enum.ItemClass.Weapon
		and subClass ~= Enum.ItemWeaponSubclass.Fishingpole
		and equipLoc ~= "INVTYPE_RANGED" and equipLoc ~= "INVTYPE_RANGEDRIGHT" and equipLoc ~= "INVTYPE_THROWN"
end

local BAR_ONLY_EVENTS = {
	ACTIONBAR_SLOT_CHANGED = true, ACTIONBAR_PAGE_CHANGED = true,
	UPDATE_BONUS_ACTIONBAR = true, UPDATE_MACROS = true,
}

local function RegisterWatchEvents(frame, events, unitEvents)
	for _, event in ipairs(events) do
		if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then
			frame:RegisterEvent(event)
		end
	end
	for _, event in ipairs(unitEvents) do
		if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then
			frame:RegisterUnitEvent(event, "player")
		end
	end
end

---------------------------------------------------------------------------
-- Rogue poison recommendation on the action bars (uses BuffAdvisor).
---------------------------------------------------------------------------
local rogueWatch, roguePending, rogueDirty
local rogueButtons = {}
local rogueGlows = setmetatable({}, { __mode = "k" })

local function ClearRogueGlows()
	for button in pairs(rogueButtons) do
		ns.HideRecommendationGlow(rogueGlows[button])
	end
	wipe(rogueButtons)
end

local function UpdateRogueHighlights()
	roguePending = false
	local visuals = ns:GetModule("Visuals")
	local resting = IsResting()
	if not (visuals and visuals.db and visuals.db.rogueRecommendations)
		or select(2, UnitClass("player")) ~= "ROGUE"
		or InCombatLockdown()
		or (not ns.Secret(resting) and resting == true) then
		ClearRogueGlows()
		return
	end
	local hasMH = HasMeleeWeapon(INVSLOT_MAINHAND)
	local hasOH = HasMeleeWeapon(INVSLOT_OFFHAND)
	if not hasMH and not hasOH then
		ClearRogueGlows()
		return
	end
	local poisons = ns.WeaponPoisons or {}
	local mainEnch = hasMH and Advisor.ReadMainHandEnchant() or nil
	local offEnch = hasOH and Advisor.ReadOffHandEnchant() or nil
	local missingMH = hasMH and not (mainEnch and poisons[mainEnch])
	local missingOH = hasOH and not (offEnch and poisons[offEnch])
	if not missingMH and not missingOH then
		ClearRogueGlows()
		return
	end
	if rogueDirty then
		rogueDirty = false
		Advisor.Invalidate()
	end
	local best = Advisor.Best("poisonCombos", nil, nil, true)
	ClearRogueGlows()
	if not (best and best.dps and best.dps > 0) then
		return
	end
	local neededKinds = {}
	if missingMH and best.mhKind then neededKinds[best.mhKind] = true end
	if missingOH and best.ohKind then neededKinds[best.ohKind] = true end
	local poisonItems = ns.PoisonItems or {}
	for _, button in pairs(ActionBarButtonEventsFrame and ActionBarButtonEventsFrame.frames or {}) do
		local slot = ns.Number(button.action)
		local itemID = slot and ActionItemID(slot)
		local info = itemID and poisonItems[itemID]
		if info and neededKinds[info.kind] then
			rogueButtons[button] = true
			ns.ShowRecommendationGlow(rogueGlows, button)
		end
	end
end

local ROGUE_EVENTS = {
	"PLAYER_ENTERING_WORLD", "PLAYER_UPDATE_RESTING", "PLAYER_EQUIPMENT_CHANGED",
	"SPELLS_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_SPECIALIZATION_CHANGED",
	"TRAIT_CONFIG_UPDATED", "TRAIT_TREE_CURRENCY_INFO_UPDATED",
	"ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR", "UPDATE_MACROS",
	"BAG_UPDATE_DELAYED", "GROUP_ROSTER_UPDATE",
	"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
}

function Advisor.UpdateRogueWatch()
	local visuals = ns:GetModule("Visuals")
	local enabled = visuals and visuals.db and visuals.db.rogueRecommendations
		and select(2, UnitClass("player")) == "ROGUE"
	if enabled then
		if not rogueWatch then
			rogueWatch = CreateFrame("Frame")
			rogueWatch:SetScript("OnEvent", ns.Measured("BuffAdvisor: rogue event", function(_, event)
				if event == "PLAYER_REGEN_DISABLED" then
					ClearRogueGlows()
					return
				end
				if not BAR_ONLY_EVENTS[event] then rogueDirty = true end
				if InCombatLockdown() then return end
				if not roguePending then
					roguePending = true
					ns.After("BuffAdvisor: rogue update", 0.05, UpdateRogueHighlights)
				end
			end))
		end
		RegisterWatchEvents(rogueWatch, ROGUE_EVENTS, SHAMAN_UNIT_EVENTS)
	elseif rogueWatch then
		rogueWatch:UnregisterAllEvents()
	end
	rogueDirty = true
	UpdateRogueHighlights()
end

---------------------------------------------------------------------------
-- Warrior stance recommendation on the stance and action bars (BuffAdvisor).
---------------------------------------------------------------------------
local warriorWatch, warriorPending, warriorDirty
local warriorTalentConfig, warriorTalentRanks
local warriorButtons = {}
local warriorGlows = setmetatable({}, { __mode = "k" })

local WARRIOR_TALENT_EVENTS = {
	PLAYER_ENTERING_WORLD = true, SPELLS_CHANGED = true,
	ACTIVE_TALENT_GROUP_CHANGED = true, PLAYER_SPECIALIZATION_CHANGED = true,
	ACTIVE_PLAYER_SPECIALIZATION_CHANGED = true,
	TRAIT_CONFIG_UPDATED = true, TRAIT_TREE_CURRENCY_INFO_UPDATED = true,
}

local function WarriorTalentRanks()
	local configID = C_ClassTalents and C_ClassTalents.GetActiveConfigID and ns.Number(C_ClassTalents.GetActiveConfigID())
	if configID and configID == warriorTalentConfig and warriorTalentRanks then
		return warriorTalentRanks
	end
	local ranks, complete = Advisor.Helpers.ReadTalentRanks(configID)
	warriorTalentConfig, warriorTalentRanks = configID, complete and ranks or nil
	return ranks
end

local function ClearWarriorGlows()
	for button in pairs(warriorButtons) do
		ns.HideRecommendationGlow(warriorGlows[button])
	end
	wipe(warriorButtons)
end

local function UpdateWarriorHighlights()
	warriorPending = false
	local visuals = ns:GetModule("Visuals")
	local resting = IsResting()
	if not (visuals and visuals.db and visuals.db.warriorRecommendations)
		or select(2, UnitClass("player")) ~= "WARRIOR"
		or InCombatLockdown()
		or (not ns.Secret(resting) and resting == true) then
		ClearWarriorGlows()
		return
	end
	if warriorDirty or not warriorTalentRanks then
		warriorDirty = false
		Advisor.Invalidate()
	end
	local best = Advisor.Best("stances", nil, nil, true, WarriorTalentRanks)
	if not (best and not best.active and best.families) then
		ClearWarriorGlows()
		return
	end
	local families = best.families
	-- Mark the current buttons so unchanged recommendations keep their running animation.
	for button in pairs(warriorButtons) do warriorButtons[button] = false end
	for _, button in pairs(ActionBarButtonEventsFrame and ActionBarButtonEventsFrame.frames or {}) do
		local slot = ns.Number(button.action)
		local spellID = slot and ActionSpellID(slot)
		local name = spellID and PlainString(C_Spell.GetSpellName(spellID))
		if name and families[name] then
			warriorButtons[button] = true
			ns.ShowRecommendationGlow(warriorGlows, button)
		end
	end
	if StanceBar and StanceBar.actionButtons then
		for index = 1, ns.Number(GetNumShapeshiftForms(), 0) do
			local button = StanceBar.actionButtons[index]
			local spellID = ns.Number(select(4, GetShapeshiftFormInfo(index)))
			local name = spellID and PlainString(C_Spell.GetSpellName(spellID))
			if button and name and families[name] then
				warriorButtons[button] = true
				ns.ShowRecommendationGlow(warriorGlows, button)
			end
		end
	end
	for button, active in pairs(warriorButtons) do
		if not active then
			ns.HideRecommendationGlow(warriorGlows[button])
			warriorButtons[button] = nil
		end
	end
end

local WARRIOR_EVENTS = {
	"PLAYER_UPDATE_RESTING", "PLAYER_EQUIPMENT_CHANGED",
	"ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR", "UPDATE_MACROS",
	"UPDATE_SHAPESHIFT_FORMS", "UPDATE_SHAPESHIFT_FORM", "GROUP_ROSTER_UPDATE",
	"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
}
for event in pairs(WARRIOR_TALENT_EVENTS) do
	WARRIOR_EVENTS[#WARRIOR_EVENTS + 1] = event
end

function Advisor.UpdateWarriorWatch()
	local visuals = ns:GetModule("Visuals")
	local enabled = visuals and visuals.db and visuals.db.warriorRecommendations
		and select(2, UnitClass("player")) == "WARRIOR"
	if enabled then
		if not warriorWatch then
			warriorWatch = CreateFrame("Frame")
			warriorWatch:SetScript("OnEvent", ns.Measured("BuffAdvisor: warrior event", function(_, event)
				if event == "PLAYER_REGEN_DISABLED" then
					ClearWarriorGlows()
					return
				end
				if WARRIOR_TALENT_EVENTS[event] then warriorTalentRanks = nil end
				if not BAR_ONLY_EVENTS[event] then warriorDirty = true end
				if InCombatLockdown() then return end
				if not warriorPending then
					warriorPending = true
					ns.After("BuffAdvisor: warrior update", 0.05, UpdateWarriorHighlights)
				end
			end))
		end
		RegisterWatchEvents(warriorWatch, WARRIOR_EVENTS, SHAMAN_UNIT_EVENTS)
	elseif warriorWatch then
		warriorWatch:UnregisterAllEvents()
	end
	warriorTalentRanks = nil
	warriorDirty = true
	UpdateWarriorHighlights()
end

---------------------------------------------------------------------------
-- Hunter aspect & Trueshot recommendation on action / stance bars.
---------------------------------------------------------------------------
local hunterWatch, hunterPending, hunterDirty
local hunterButtons = {}
local hunterGlows = setmetatable({}, { __mode = "k" })

local function ClearHunterGlows()
	for button in pairs(hunterButtons) do
		ns.HideRecommendationGlow(hunterGlows[button])
	end
	wipe(hunterButtons)
end

local function HighlightSpellFamilies(families, store, activeButtons)
	if not families then return end
	for _, button in pairs(ActionBarButtonEventsFrame and ActionBarButtonEventsFrame.frames or {}) do
		local slot = ns.Number(button.action)
		local spellID = slot and ActionSpellID(slot)
		local name = spellID and PlainString(C_Spell.GetSpellName(spellID))
		if name and families[name] then
			activeButtons[button] = true
			ns.ShowRecommendationGlow(store, button)
		end
	end
	if StanceBar and StanceBar.actionButtons then
		for index = 1, ns.Number(GetNumShapeshiftForms(), 0) do
			local button = StanceBar.actionButtons[index]
			local spellID = ns.Number(select(4, GetShapeshiftFormInfo(index)))
			local name = spellID and PlainString(C_Spell.GetSpellName(spellID))
			if button and name and families[name] then
				activeButtons[button] = true
				ns.ShowRecommendationGlow(store, button)
			end
		end
	end
end

local AURA_UNIT_EVENTS = { "UNIT_INVENTORY_CHANGED", "UNIT_STATS", "UNIT_ATTACK_POWER", "UNIT_RANGED_ATTACK_POWER", "UNIT_AURA" }

local function UpdateHunterHighlights()
	hunterPending = false
	local visuals = ns:GetModule("Visuals")
	local resting = IsResting()
	if not (visuals and visuals.db and visuals.db.hunterRecommendations)
		or select(2, UnitClass("player")) ~= "HUNTER"
		or InCombatLockdown()
		or (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret())
		or (not ns.Secret(resting) and resting == true) then
		ClearHunterGlows()
		return
	end
	if hunterDirty then
		hunterDirty = false
		Advisor.Invalidate()
	end
	local result = Advisor.EvaluateConfigured()
	ClearHunterGlows()
	if not result then return end
	local families = {}
	for _, group in ipairs(result.groups) do
		if group.id == "aspects" then
			local anyActive = group.anyActive
			if not anyActive then
				for _, entry in ipairs(group.entries) do
					if entry.active then anyActive = true break end
				end
			end
			local best = not anyActive and group.reliable and group.entries[1]
			if best and best.families then
				for name in pairs(best.families) do families[name] = true end
			end
		elseif group.id == "hunterBuffs" then
			for _, entry in ipairs(group.entries) do
				if entry.key == "trueshot" and not entry.active and entry.families then
					for name in pairs(entry.families) do families[name] = true end
				end
			end
		end
	end
	if next(families) then
		HighlightSpellFamilies(families, hunterGlows, hunterButtons)
	end
end

function Advisor.UpdateHunterWatch()
	local visuals = ns:GetModule("Visuals")
	local enabled = visuals and visuals.db and visuals.db.hunterRecommendations
		and select(2, UnitClass("player")) == "HUNTER"
	if enabled then
		if not hunterWatch then
			hunterWatch = CreateFrame("Frame")
			hunterWatch:SetScript("OnEvent", ns.Measured("BuffAdvisor: hunter event", function(_, event)
				if event == "PLAYER_REGEN_DISABLED" then
					ClearHunterGlows()
					return
				end
				if not BAR_ONLY_EVENTS[event] then hunterDirty = true end
				if InCombatLockdown() then return end
				if not hunterPending then
					hunterPending = true
					ns.After("BuffAdvisor: hunter update", 0.05, UpdateHunterHighlights)
				end
			end))
		end
		RegisterWatchEvents(hunterWatch, WARRIOR_EVENTS, AURA_UNIT_EVENTS)
	elseif hunterWatch then
		hunterWatch:UnregisterAllEvents()
	end
	hunterDirty = true
	UpdateHunterHighlights()
end

---------------------------------------------------------------------------
-- Druid form & core buff recommendation on action / stance bars.
---------------------------------------------------------------------------
local druidWatch, druidPending, druidDirty
local druidButtons = {}
local druidGlows = setmetatable({}, { __mode = "k" })

local function ClearDruidGlows()
	for button in pairs(druidButtons) do
		ns.HideRecommendationGlow(druidGlows[button])
	end
	wipe(druidButtons)
end

local function UpdateDruidHighlights()
	druidPending = false
	local visuals = ns:GetModule("Visuals")
	local resting = IsResting()
	if not (visuals and visuals.db and visuals.db.druidRecommendations)
		or select(2, UnitClass("player")) ~= "DRUID"
		or InCombatLockdown()
		or (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret())
		or (not ns.Secret(resting) and resting == true) then
		ClearDruidGlows()
		return
	end
	if druidDirty then
		druidDirty = false
		Advisor.Invalidate()
	end
	local result = Advisor.EvaluateConfigured()
	ClearDruidGlows()
	if not result then return end
	local families = {}
	for _, group in ipairs(result.groups) do
		if group.id == "druidForms" and group.entries[1] and not group.entries[1].active and group.entries[1].families then
			for name in pairs(group.entries[1].families) do families[name] = true end
		elseif group.id == "druidBuffs" then
			for _, entry in ipairs(group.entries) do
				if (entry.key == "motw" or entry.key == "omen") and not entry.active and entry.families then
					for name in pairs(entry.families) do families[name] = true end
				end
			end
		end
	end
	if next(families) then
		HighlightSpellFamilies(families, druidGlows, druidButtons)
	end
end

function Advisor.UpdateDruidWatch()
	local visuals = ns:GetModule("Visuals")
	local enabled = visuals and visuals.db and visuals.db.druidRecommendations
		and select(2, UnitClass("player")) == "DRUID"
	if enabled then
		if not druidWatch then
			druidWatch = CreateFrame("Frame")
			druidWatch:SetScript("OnEvent", ns.Measured("BuffAdvisor: druid event", function(_, event)
				if event == "PLAYER_REGEN_DISABLED" then
					ClearDruidGlows()
					return
				end
				if not BAR_ONLY_EVENTS[event] then druidDirty = true end
				if InCombatLockdown() then return end
				if not druidPending then
					druidPending = true
					ns.After("BuffAdvisor: druid update", 0.05, UpdateDruidHighlights)
				end
			end))
		end
		RegisterWatchEvents(druidWatch, WARRIOR_EVENTS, AURA_UNIT_EVENTS)
	elseif druidWatch then
		druidWatch:UnregisterAllEvents()
	end
	druidDirty = true
	UpdateDruidHighlights()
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
	UpdateRogueHighlights()
	UpdateWarriorHighlights()
	UpdateHunterHighlights()
	UpdateDruidHighlights()
end

Advisor.ShamanGlows = shamanGlows
Advisor.RogueGlows = rogueGlows
Advisor.WarriorGlows = warriorGlows
Advisor.HunterGlows = hunterGlows
Advisor.DruidGlows = druidGlows
