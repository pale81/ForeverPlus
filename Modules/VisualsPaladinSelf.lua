-- Visuals: Paladin self-buff recommendations on the action bars and the aura bar.
local _, ns = ...
local Visuals = ns:GetModule("Visuals")
local P = ns.VisualsPrivate
local ActionSpell, AurasAreSecret = P.ActionSpell, P.AurasAreSecret

---------------------------------------------------------------------------
-- Paladin self-buff recommendations on the action bars and the aura bar.
---------------------------------------------------------------------------
local MIGHT, WISDOM, KINGS = { 19740, 25782 }, { 19742, 25894 }, { 20217, 25898 }
local DEVOTION, RETRIBUTION, CONCENTRATION = { 465 }, { 7294 }, { 19746 }
local SEAL_WISDOM, SEAL_FURY, SEAL_COMMAND = { 20166 }, { 1311649 }, { 20375 }
local SEAL_LIGHT, SEAL_RIGHTEOUSNESS = { 20165 }, { 20154, 21084 }
local SEAL_DURATION = 30
local PALADIN_RECOMMENDATIONS = {
	{ blessings = { WISDOM, KINGS, MIGHT }, auras = { CONCENTRATION, DEVOTION },
		seals = { SEAL_WISDOM, SEAL_LIGHT, SEAL_RIGHTEOUSNESS } }, -- Holy
	{ blessings = { KINGS, WISDOM, MIGHT }, auras = { DEVOTION },
		seals = { SEAL_FURY, SEAL_RIGHTEOUSNESS } }, -- Protection
	{ blessings = { MIGHT, KINGS, WISDOM }, auras = { RETRIBUTION, DEVOTION },
		seals = { SEAL_COMMAND, SEAL_RIGHTEOUSNESS } }, -- Retribution
}
local PALADIN_BLESSINGS = { MIGHT, WISDOM, KINGS, { 1022, 1044, 6940 } } -- Protection, Freedom, Sacrifice
local PALADIN_AURAS = { DEVOTION, RETRIBUTION, CONCENTRATION, { 19876, 19888, 19891 } } -- Resistance auras
local PALADIN_SEALS = { SEAL_WISDOM, SEAL_FURY, SEAL_COMMAND, SEAL_LIGHT, SEAL_RIGHTEOUSNESS, { 21082, 20164 } } -- Crusader, Justice

local function BuffFamilyNames(families)
	local names = {}
	for _, family in ipairs(families) do
		for _, spellID in ipairs(family) do
			local name = C_Spell.GetSpellName(spellID)
			if name then
				names[name] = true
			end
		end
	end
	return names
end

local function HasPaladinBuff(names)
	for name in pairs(names) do
		if P.activeAuras[name] then
			return true
		end
	end
	return false
end

-- Names match all trained ranks and both versions of a blessing.
local function FirstKnownFamily(families)
	for _, family in ipairs(families) do
		local names, known = {}, false
		for _, spellID in ipairs(family) do
			local name = C_Spell.GetSpellName(spellID)
			if name then
				names[name] = true
				known = known or C_SpellBook.IsSpellKnown(spellID) or C_SpellBook.FindSpellBookSlotForSpell(name) ~= nil
			end
		end
		if known then
			return names
		end
	end
end

local recommendationGlows = setmetatable({}, { __mode = "k" })

local function HideRecommendationGlow(glow)
	ns.HideRecommendationGlow(glow)
end

local function ShowRecommendationGlow(button)
	ns.ShowRecommendationGlow(recommendationGlows, button)
end

local paladinWatch, paladinUpdatePending
local paladinBlessing, paladinAura, paladinSeal
local paladinBlessingNames, paladinAuraNames
local showPaladinBlessing, showPaladinAura, showPaladinSeal
local paladinButtons = {}
local sealTimer

local function StopSealTimer()
	if sealTimer then
		sealTimer:Cancel()
		sealTimer = nil
	end
end

local function SetSealState(expiration, auraID)
	if P.sealExpiration ~= expiration then
		StopSealTimer()
	end
	P.sealExpiration, P.sealAuraID = expiration, auraID
end

local function SealMissingInCombat()
	if not (P.paladinEnabled and Visuals.db.paladinSealRecommendation and paladinSeal and InCombatLockdown()) then
		StopSealTimer()
		return false
	end
	if type(P.sealExpiration) ~= "number" then
		return false
	end
	local remaining = P.sealExpiration - GetTime()
	if remaining <= 0 then
		return true
	end
	if not sealTimer then
		sealTimer = ns.NewTimer("Visuals: seal expires", remaining, function()
			sealTimer = nil
			P.UpdatePaladinHighlights()
		end)
	end
	return false
end

local function DynamicPaladinChoice(groupID, fallback)
	local best = ns.BuffAdvisor and ns.BuffAdvisor.Best(groupID, nil, nil, true)
	return best and best.families or FirstKnownFamily(fallback)
end

function P.UpdatePaladinHighlights(force)
	if P.paladinEnabled and P.refreshPaladinSpells then
		-- Stats are unreadable in combat: keep the advisor's last ranking and rank again after combat.
		local inCombat = InCombatLockdown()
		if ns.BuffAdvisor and not inCombat then
			ns.BuffAdvisor.Invalidate()
		end
		local _, _, tree = ns.TalentTreeOf()
		local profile = PALADIN_RECOMMENDATIONS[tree] or PALADIN_RECOMMENDATIONS[3]
		paladinBlessing = DynamicPaladinChoice("blessings", profile.blessings)
		paladinAura = DynamicPaladinChoice("auras", profile.auras)
		paladinSeal = DynamicPaladinChoice("seals", profile.seals)
		paladinBlessingNames = BuffFamilyNames(PALADIN_BLESSINGS)
		paladinAuraNames = BuffFamilyNames(PALADIN_AURAS)
		P.refreshPaladinSpells = inCombat
		force = true
	end
	local readable = P.paladinEnabled and Visuals.db.paladinRecommendations and P.auraReadable
	local blessing = readable and paladinBlessing ~= nil and not HasPaladinBuff(paladinBlessingNames)
	local aura = readable and paladinAura ~= nil and not HasPaladinBuff(paladinAuraNames)
	local seal = SealMissingInCombat()
	if not force and blessing == showPaladinBlessing and aura == showPaladinAura and seal == showPaladinSeal then
		return
	end
	showPaladinBlessing, showPaladinAura, showPaladinSeal = blessing, aura, seal
	for button in pairs(paladinButtons) do
		HideRecommendationGlow(recommendationGlows[button])
	end
	wipe(paladinButtons)
	if not (blessing or aura or seal) then
		return
	end
	for _, button in pairs(ActionBarButtonEventsFrame and ActionBarButtonEventsFrame.frames or {}) do
		local slot = ns.Number(button.action)
		local spellID = slot and ActionSpell(slot)
		local name = spellID and C_Spell.GetSpellName(spellID)
		if name and ((blessing and paladinBlessing[name]) or (aura and paladinAura[name]) or (seal and paladinSeal[name])) then
			paladinButtons[button] = true
			ShowRecommendationGlow(button)
		end
	end
	if aura and StanceBar and StanceBar.actionButtons then
		for index = 1, ns.Number(GetNumShapeshiftForms(), 0) do
			local button = StanceBar.actionButtons[index]
			local spellID = ns.Number(select(4, GetShapeshiftFormInfo(index)))
			local name = spellID and C_Spell.GetSpellName(spellID)
			if button and name and paladinAura[name] then
				paladinButtons[button] = true
				ShowRecommendationGlow(button)
			end
		end
	end
end

local PALADIN_BUTTON_EVENTS = {
	"ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR",
	"UPDATE_MACROS", "UPDATE_SHAPESHIFT_FORMS", "UPDATE_SHAPESHIFT_FORM",
}
local PALADIN_SPELL_EVENTS = {
	PLAYER_ENTERING_WORLD = true, SPELLS_CHANGED = true, ACTIVE_TALENT_GROUP_CHANGED = true,
	PLAYER_SPECIALIZATION_CHANGED = true, TRAIT_CONFIG_UPDATED = true, TRAIT_TREE_CURRENCY_INFO_UPDATED = true,
	PLAYER_EQUIPMENT_CHANGED = true, SPELL_POWER_CHANGED = true, UNIT_STATS = true, UNIT_ATTACK_POWER = true,
}
local PALADIN_UNIT_EVENTS = { "UNIT_STATS", "UNIT_ATTACK_POWER" }

local function UpdatePaladinWatch()
	if select(2, UnitClass("player")) ~= "PALADIN" then
		return
	end
	P.paladinEnabled = Visuals.db.paladinRecommendations or Visuals.db.paladinSealRecommendation
	if Visuals.db.paladinSealRecommendation then
		P.paladinSealNames = BuffFamilyNames(PALADIN_SEALS)
	else
		P.paladinSealNames = nil
		SetSealState(nil)
	end
	if P.paladinEnabled then
		if not paladinWatch then
			paladinWatch = CreateFrame("Frame")
			paladinWatch:SetScript("OnEvent", ns.Measured("Visuals: paladin recommendation event", function(_, event, _, _, spellID)
				if event == "UNIT_SPELLCAST_SUCCEEDED" then
					local id = ns.Number(spellID)
					local name = id and C_Spell.GetSpellName(id)
					if name and P.paladinSealNames and P.paladinSealNames[name] then
						SetSealState(GetTime() + SEAL_DURATION)
						P.UpdatePaladinHighlights()
					elseif ns.Secret(spellID) and AurasAreSecret() then
						SetSealState(nil)
						P.UpdatePaladinHighlights()
					end
					return
				end
				P.refreshPaladinSpells = P.refreshPaladinSpells or PALADIN_SPELL_EVENTS[event]
				if not paladinUpdatePending then
					paladinUpdatePending = true
					ns.After("Visuals: paladin recommendations", 0, function()
						paladinUpdatePending = false
						P.UpdatePaladinHighlights(true)
					end)
				end
			end))
		end
		for _, event in ipairs(PALADIN_BUTTON_EVENTS) do
			if C_EventUtils.IsEventValid(event) then
				paladinWatch:RegisterEvent(event)
			end
		end
		for event in pairs(PALADIN_SPELL_EVENTS) do
			if event ~= "UNIT_STATS" and event ~= "UNIT_ATTACK_POWER" and C_EventUtils.IsEventValid(event) then
				paladinWatch:RegisterEvent(event)
			end
		end
		for _, event in ipairs(PALADIN_UNIT_EVENTS) do
			if C_EventUtils.IsEventValid(event) then
				paladinWatch:RegisterUnitEvent(event, "player")
			end
		end
		if P.paladinSealNames then
			paladinWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
			paladinWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
			paladinWatch:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
		else
			paladinWatch:UnregisterEvent("PLAYER_REGEN_DISABLED")
			paladinWatch:UnregisterEvent("PLAYER_REGEN_ENABLED")
			paladinWatch:UnregisterEvent("UNIT_SPELLCAST_SUCCEEDED")
		end
	elseif paladinWatch then
		paladinWatch:UnregisterAllEvents()
	end
	P.refreshPaladinSpells = true
	P.UpdatePaladinHighlights(true)
end

---------------------------------------------------------------------------
-- Optional in-combat buff recommendations for the other supported classes.
---------------------------------------------------------------------------
local LIGHTNING_SHIELD, WATER_SHIELD = { 324 }, { 408510 }
local BATTLE_SHOUT_DURATION = 3 * 60
local COMBAT_BUFF_FAMILIES = {
	SHAMAN = { LIGHTNING_SHIELD, WATER_SHIELD },
	ROGUE = { { 5171, 6774 } }, -- Slice and Dice
	WARRIOR = { { 6673 } }, -- Battle Shout
}

local combatBuffWatch, combatBuffClass, combatBuffPending
local combatBuffChoice, combatBuffNames
local combatBuffExpiration, combatBuffAuraID, combatBuffTimer -- nil = unknown, false = active, 0 = absent
local refreshCombatAuras, refreshCombatButtons
local combatStatsChanged = false -- stats changed out of combat: choose anew at the pull
local combatBuffButtons = {}

local function ReadCombatBuff()
	local readable = true
	for name in pairs(combatBuffNames) do
		-- Query only the relevant buffs. The client can deny the read or return secret data in combat.
		local ok, buff = pcall(C_UnitAuras.GetAuraDataBySpellName, "player", name, "HELPFUL")
		if not ok or ns.Secret(buff) then
			readable = false
		elseif buff then
			local expiration = ns.Number(buff.expirationTime, 0)
			return expiration > 0 and expiration or false, ns.Number(buff.auraInstanceID)
		end
	end
	return readable and 0 or nil
end

local function SetCombatBuffState(expiration, auraID)
	if combatBuffTimer and combatBuffExpiration ~= expiration then
		combatBuffTimer:Cancel()
		combatBuffTimer = nil
	end
	combatBuffExpiration, combatBuffAuraID = expiration, auraID
end

local function ReadCombatBuffInstance()
	if not combatBuffAuraID or not C_UnitAuras.GetUnitAuraInstanceIDs then
		return
	end
	local ok, ids = pcall(C_UnitAuras.GetUnitAuraInstanceIDs, "player", "HELPFUL")
	if not ok or ns.Secret(ids) or type(ids) ~= "table" then
		return
	end
	for _, id in ipairs(ids) do
		if ns.Secret(id) or id == combatBuffAuraID then
			return
		end
	end
	return 0
end

local function ClearCombatBuffButtons()
	for button in pairs(combatBuffButtons) do
		HideRecommendationGlow(recommendationGlows[button])
	end
	wipe(combatBuffButtons)
end

local function UpdateCombatBuffHighlights()
	combatBuffPending = false
	if not combatBuffClass then
		SetCombatBuffState(nil)
		ClearCombatBuffButtons()
		return
	end
	if P.refreshCombatChoice then
		local families = COMBAT_BUFF_FAMILIES[combatBuffClass]
		local _, _, tree = ns.TalentTreeOf()
		local dynamic = combatBuffClass == "SHAMAN" and ns.BuffAdvisor and ns.BuffAdvisor.Best("shields", nil, nil, true)
		if dynamic and dynamic.families then
			combatBuffChoice = dynamic.families
		else
			local order = combatBuffClass == "SHAMAN" and tree == 3 and { WATER_SHIELD, LIGHTNING_SHIELD } or families
			-- The Restoration talent grants a separate spell for casting Water Shield.
			if order ~= families and C_SpellBook.IsSpellKnown(409941) then
				combatBuffChoice = BuffFamilyNames({ WATER_SHIELD })
			else
				combatBuffChoice = FirstKnownFamily(order)
			end
		end
		combatBuffNames = BuffFamilyNames(families)
		P.refreshCombatChoice = false
		refreshCombatAuras, refreshCombatButtons = true, true
	end
	local inCombat = InCombatLockdown()
	if refreshCombatAuras then
		local expiration, auraID = ReadCombatBuff()
		if expiration == 0 and inCombat and combatBuffClass == "WARRIOR"
			and (combatBuffAuraID or (type(combatBuffExpiration) == "number" and combatBuffExpiration > GetTime())) then
			-- A combat lookup can miss a known shout. Keep it until removal or expiry is confirmed.
			expiration = nil
		end
		if expiration == nil then
			expiration = ReadCombatBuffInstance()
		end
		if expiration ~= nil or not inCombat then
			SetCombatBuffState(expiration, auraID)
		end
		refreshCombatAuras = false
	end
	if not inCombat then
		if combatBuffTimer then
			combatBuffTimer:Cancel()
			combatBuffTimer = nil
		end
		ClearCombatBuffButtons()
		return
	end
	local remaining = type(combatBuffExpiration) == "number" and (combatBuffExpiration - GetTime())
	local missing = remaining and remaining <= 0
	if remaining and remaining > 0 and not combatBuffTimer then
		combatBuffTimer = ns.NewTimer("Visuals: combat buff expires", remaining, function()
			combatBuffTimer = nil
			refreshCombatAuras = true
			UpdateCombatBuffHighlights()
		end)
	end
	if refreshCombatButtons then
		ClearCombatBuffButtons()
		if combatBuffChoice then
			for _, button in pairs(ActionBarButtonEventsFrame and ActionBarButtonEventsFrame.frames or {}) do
				local slot = ns.Number(button.action)
				local id = slot and ActionSpell(slot)
				local name = id and C_Spell.GetSpellName(id)
				if name and combatBuffChoice[name] then
					combatBuffButtons[button] = slot
				end
			end
		end
		refreshCombatButtons = false
	end
	for button, slot in pairs(combatBuffButtons) do
		local usable = missing and C_ActionBar.IsUsableAction(slot)
		if not ns.Secret(usable) and usable then
			ShowRecommendationGlow(button)
		else
			HideRecommendationGlow(recommendationGlows[button])
		end
	end
end

local function UpdateCombatBuffWatch()
	local _, class = UnitClass("player")
	combatBuffClass = Visuals.db.combatBuffRecommendation and COMBAT_BUFF_FAMILIES[class] and class or nil
	if combatBuffClass then
		if not combatBuffWatch then
			combatBuffWatch = CreateFrame("Frame")
			combatBuffWatch:SetScript("OnEvent", ns.Measured("Visuals: combat buff event", function(_, event, _, updateInfo, spellID)
				if event == "UNIT_STATS" or event == "UNIT_ATTACK_POWER" then
					-- They fire all through a fight. Only the shaman's shield choice reads stats, and the advisor keeps
					-- that unchanged in combat: a change before the pull is picked up at the pull.
					if not InCombatLockdown() then
						combatStatsChanged = true
					end
					return
				elseif PALADIN_SPELL_EVENTS[event] then
					P.refreshCombatChoice = true
				elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
					local id = ns.Number(spellID)
					local name = id and C_Spell.GetSpellName(id)
					if not (name and combatBuffNames and combatBuffNames[name]) then
						return
					end
					-- An observed cast hides the hint even if the new aura cannot be read yet.
					SetCombatBuffState(combatBuffClass == "WARRIOR" and GetTime() + BATTLE_SHOUT_DURATION or false)
				elseif event == "UNIT_AURA" or event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
					if event == "UNIT_AURA" and combatBuffAuraID and not ns.Secret(updateInfo) then
						local removedIDs = updateInfo and updateInfo.removedAuraInstanceIDs
						if not ns.Secret(removedIDs) then
							for _, id in ipairs(removedIDs or {}) do
								if ns.Number(id) == combatBuffAuraID then
									SetCombatBuffState(0)
									break
								end
							end
						end
					end
					refreshCombatAuras = true
					refreshCombatButtons = refreshCombatButtons or event == "PLAYER_REGEN_DISABLED"
					if event == "PLAYER_REGEN_DISABLED" and combatStatsChanged then
						combatStatsChanged = false
						P.refreshCombatChoice = true
					end
				elseif event ~= "ACTION_USABLE_CHANGED" and event ~= "ACTIONBAR_UPDATE_USABLE" then
					refreshCombatButtons = true
				elseif not (P.refreshCombatChoice or refreshCombatAuras or refreshCombatButtons or next(combatBuffButtons)) then
					return
				end
				if not combatBuffPending then
					combatBuffPending = true
					ns.After("Visuals: combat buff recommendations", 0, UpdateCombatBuffHighlights)
				end
			end))
		end
		for _, event in ipairs(PALADIN_BUTTON_EVENTS) do
			if C_EventUtils.IsEventValid(event) then
				combatBuffWatch:RegisterEvent(event)
			end
		end
		for event in pairs(PALADIN_SPELL_EVENTS) do
			if event ~= "UNIT_STATS" and event ~= "UNIT_ATTACK_POWER" and C_EventUtils.IsEventValid(event) then
				combatBuffWatch:RegisterEvent(event)
			end
		end
		for _, event in ipairs(PALADIN_UNIT_EVENTS) do
			if C_EventUtils.IsEventValid(event) then
				combatBuffWatch:RegisterUnitEvent(event, "player")
			end
		end
		local usableEvent = C_EventUtils.IsEventValid("ACTION_USABLE_CHANGED") and "ACTION_USABLE_CHANGED" or "ACTIONBAR_UPDATE_USABLE"
		combatBuffWatch:RegisterEvent(usableEvent)
		combatBuffWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
		combatBuffWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
		combatBuffWatch:RegisterUnitEvent("UNIT_AURA", "player")
		combatBuffWatch:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	elseif combatBuffWatch then
		combatBuffWatch:UnregisterAllEvents()
	end
	P.refreshCombatChoice = true
	UpdateCombatBuffHighlights()
end

-- For the Visuals*.lua files loaded after this one.
P.SetSealState = SetSealState
P.UpdateCombatBuffHighlights = UpdateCombatBuffHighlights
P.UpdateCombatBuffWatch = UpdateCombatBuffWatch
P.UpdatePaladinWatch = UpdatePaladinWatch
