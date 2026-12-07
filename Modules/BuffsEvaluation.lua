-- Buffs: Evaluation
local _, ns = ...
local L = ns.L
local Buffs = ns:GetModule("Buffs")
local P = ns.BuffsPrivate
local BINDING, COMMON_REMINDERS, CastIdentifier, ChoiceKey = P.BINDING, P.COMMON_REMINDERS, P.CastIdentifier, P.ChoiceKey
local CreateButton, FindAura, HasWeapon, IsKnown = P.CreateButton, P.FindAura, P.HasWeapon, P.IsKnown
local IsLowLevel, KINGS_MIN_LEVEL, LayoutButtons, MAX_BUTTONS = P.IsLowLevel, P.KINGS_MIN_LEVEL, P.LayoutButtons, P.MAX_BUTTONS
local POISONS, PickSpell, Plain, REMINDERS, RIGHTEOUS_FURY = P.POISONS, P.PickSpell, P.Plain, P.REMINDERS, P.RIGHTEOUS_FURY
local SetupButton, SpellName, Trace, TrackingActive = P.SetupButton, P.SpellName, P.Trace, P.TrackingActive
local UPDATE_DELAY, WISDOM_MIN_LEVEL, WeaponEnchantTime = P.UPDATE_DELAY, P.WISDOM_MIN_LEVEL, P.WeaponEnchantTime
local buttons, watchedPower = P.buttons, P.watchedPower

---------------------------------------------------------------------------
-- Evaluation
---------------------------------------------------------------------------
local function IsEnabled(reminder)
	local value = P.classDB[reminder.key]
	if value == nil then
		return reminder.default ~= false
	end
	return value
end

local function LacksPower(spell)
	local _, noPower = C_Spell.IsSpellUsable(spell)
	if not ns.Secret(noPower) and noPower == true then
		return true
	end
	-- Check mana directly when the usability flag does not report a shortage.
	local costs = C_Spell.GetSpellPowerCost and C_Spell.GetSpellPowerCost(spell)
	if type(costs) ~= "table" or ns.Secret(costs) or #costs == 0 then
		return false
	end
	local manaType = Enum.PowerType.Mana
	local mana = ns.Number(UnitPower("player", manaType))
	if not mana then
		return false
	end
	for _, info in ipairs(costs) do
		if not ns.Secret(info) and ns.Number(info.type) == manaType then
			local aura = ns.Number(info.requiredAuraID, 0)
			local applies = aura == 0 or (not ns.Secret(info.hasRequiredAura) and info.hasRequiredAura == true)
			local cost = ns.Number(info.minCost) or ns.Number(info.cost, 0)
			if applies and mana < cost then
				return true
			end
		end
	end
	return false
end

local function CanAfford(reminder, unit, spellID, powerStates)
	local spell = CastIdentifier(reminder, unit, spellID)
	local lacksPower = powerStates and powerStates[spell]
	if lacksPower == nil then
		lacksPower = LacksPower(spell)
	end
	if powerStates then
		powerStates[spell] = lacksPower
	end
	return not lacksPower
end

-- Returns shown (bool), seconds until it should be re-checked, whether the
-- buff is only about to expire (not missing yet), and the spell to cast.
local OwnBlessing -- set below, with the blessings

local function Evaluate(reminder, threshold, powerStates)
	local remaining, spellID
	if reminder.blessings then
		return OwnBlessing(reminder, threshold, powerStates)
	elseif reminder.weapon then
		if reminder.slot and not HasWeapon(reminder.slot) then
			return false
		end
		if reminder.weapon == "MainHand" and not HasWeapon(INVSLOT_MAINHAND) then
			return false
		end
		remaining = WeaponEnchantTime(reminder.weapon)
		spellID = reminder.cast and PickSpell(reminder)
	elseif reminder.tracking then
		-- Tracking has no timer: missing while none of the abilities is switched on.
		spellID = PickSpell(reminder)
		if not spellID or TrackingActive(reminder.exclusive or reminder.cast) or FindAura(reminder.auras) then
			return false
		end
	else
		spellID = PickSpell(reminder)
		if not spellID then
			return false
		end
		remaining = FindAura(reminder.auras)
	end
	if remaining == 0 then
		return false
	end
	if remaining and remaining > threshold then
		return false, remaining - threshold
	end
	if spellID and not CanAfford(reminder, "player", spellID, powerStates) then
		return false
	end
	return true, nil, remaining ~= nil, spellID
end

local function EvaluateOwn(reminder, threshold, powerStates)
	local mutedUntil = Buffs.cdb.mutedUntil
	local deadline = mutedUntil[reminder.key]
	if deadline and Buffs.db.middleClickMute then
		local remaining = deadline - GetServerTime()
		if remaining > 0 then
			return false, remaining
		end
		mutedUntil[reminder.key] = nil
	end
	return Evaluate(reminder, threshold, powerStates)
end

-- Paladin blessings by kind: the normal and the greater one count the same. Each paladin gives a target one
-- blessing; two paladins give two different kinds. Order per class of the target (classic guides): Kings for
-- eligible targets first, then what the class gets from it. Below level 10 only rank 1 Wisdom and Might are offered.
local BLESSING_KINDS = {
	kings = { 20217, 25898 }, might = { 19740, 25782 }, wisdom = { 19742, 25894 }, salvation = { 1038, 25895 },
	light = { 19977, 25890 }, sanctuary = { 20911, 25899 },
}
local BLESSING_ORDER = {
	WARRIOR = { "kings", "might", "light" },
	ROGUE = { "kings", "might", "salvation", "light" },
	HUNTER = { "kings", "wisdom", "salvation", "light" },
	MAGE = { "kings", "wisdom", "salvation", "light" },
	PRIEST = { "kings", "wisdom", "salvation", "light" },
	WARLOCK = { "kings", "wisdom", "salvation", "light" },
	PALADIN = { "kings", "wisdom", "might", "light" },
	SHAMAN = { "kings", "wisdom", "might", "light" },
	DRUID = { "kings", "wisdom", "might", "light" },
}
local MANA_CLASSES = { MAGE = true, PRIEST = true, WARLOCK = true, PALADIN = true, SHAMAN = true, DRUID = true,
	HUNTER = true }
local NO_MANA_CLASSES = { WARRIOR = true, ROGUE = true }
local TANK_PALADIN_ORDER = { "kings", "wisdom", "light" }
local LOW_LEVEL_MANA_ORDER = { "wisdom", "might" }
local LOW_LEVEL_MELEE_ORDER = { "might" }

-- Whether a player of this class has mana (another class: what the game says, usesMana).
function Buffs.HasMana(class, usesMana)
	if MANA_CLASSES[class] then
		return true
	elseif NO_MANA_CLASSES[class] then
		return false
	end
	return usesMana and true or false
end

local function CanSuggestBlessing(kind, level, paladinTank, preferred)
	if IsLowLevel(level) then
		-- Classic allows Wisdom rank 1, learned at 14, on recipients from level 4.
		return kind == "might" or (kind == "wisdom" and level >= WISDOM_MIN_LEVEL)
	end
	return (kind ~= "kings" or level >= KINGS_MIN_LEVEL)
		and (kind ~= "might" or not paladinTank or preferred == "might")
end

-- Keep one's own blessing until it is due. Then renew it if eligible, or pick a free blessing.
-- The preferred kind is only passed for the player, never for a friendly target.
function Buffs.ChooseBlessing(class, usesMana, known, onTarget, threshold, level, paladinTank, preferred)
	for kind, aura in pairs(onTarget) do
		if aura.mine then
			if aura.remaining == 0 or aura.remaining > threshold then
				return nil, false, aura.remaining ~= 0 and aura.remaining - threshold or nil
			end
			if CanSuggestBlessing(kind, level, paladinTank, preferred) then
				return kind, true
			end
			break
		end
	end
	if preferred and known[preferred] and not onTarget[preferred] and CanSuggestBlessing(preferred, level, paladinTank, preferred) then
		return preferred, false
	end
	local order
	if IsLowLevel(level) then
		order = Buffs.HasMana(class, usesMana) and LOW_LEVEL_MANA_ORDER or LOW_LEVEL_MELEE_ORDER
	else
		order = paladinTank and TANK_PALADIN_ORDER or BLESSING_ORDER[class]
			or (Buffs.HasMana(class, usesMana) and { "kings", "wisdom", "light" } or { "kings", "might", "light" })
	end
	for _, kind in ipairs(order) do
		if known[kind] and not onTarget[kind] and CanSuggestBlessing(kind, level, paladinTank, preferred) then
			return kind, false
		end
	end
end

-- The blessings on a unit: kind -> { remaining (0 = no end), mine }.
local function UnitBlessings(unit)
	local found = {}
	for kind, spellIDs in pairs(BLESSING_KINDS) do
		for _, spellID in ipairs(spellIDs) do
			local name = SpellName(spellID)
			local aura = name and C_UnitAuras.GetAuraDataBySpellName(unit, name, "HELPFUL")
			if aura then
				local expires = aura.expirationTime
				local remaining = (ns.Secret(expires) or not expires or expires == 0) and 0
					or expires - GetTime()
				local source = aura.sourceUnit
				local mine = not ns.Secret(source) and source == "player"
				if not found[kind] or mine then
					found[kind] = { remaining = remaining, mine = mine }
				end
			end
		end
	end
	return found
end

local function KnownBlessings()
	local known = {}
	for kind, spellIDs in pairs(BLESSING_KINDS) do
		known[kind] = IsKnown(spellIDs[1]) or nil
	end
	return known
end

local function IsPaladinTank(unit)
	local role = UnitGroupRolesAssigned(unit)
	if not ns.Secret(role) and role == "TANK" then
		return true
	end
	if unit == "player" then
		local items = ns:GetModule("Items")
		local scoreSpec = items and items.cdb and items.cdb.scoreSpec
		if scoreSpec and scoreSpec ~= 0 then
			if scoreSpec == 2 then
				return true
			end
		else
			local _, _, tree = ns.TalentTreeOf()
			if tree == 2 then -- Protection is the second Paladin tree.
				return true
			end
		end
	end
	local name = SpellName(RIGHTEOUS_FURY)
	return name and C_UnitAuras.GetAuraDataBySpellName(unit, name, "HELPFUL") ~= nil
end

local function AdvisorBlessingKind(level, paladinTank)
	if not (ns.BuffAdvisor and ns.BuffAdvisor.Best) then
		return nil
	end
	local best = ns.BuffAdvisor.Best("blessings", nil, nil, true)
	local kind = best and best.key
	if kind and BLESSING_KINDS[kind] and CanSuggestBlessing(kind, level, paladinTank, nil) then
		return kind
	end
end

-- Shown, seconds until the next check, only expiring, the blessing to cast.
OwnBlessing = function(reminder, threshold, powerStates)
	local paladinTank = IsPaladinTank("player")
	local level = ns.Number(UnitLevel("player"), 0)
	local choice = P.classDB[ChoiceKey(reminder)]
	local preferred = choice and choice ~= 0 and IsKnown(choice) and choice or nil
	local preferredKind
	if preferred then
		for kind, spellIDs in pairs(BLESSING_KINDS) do
			if spellIDs[1] == preferred or spellIDs[2] == preferred then
				preferredKind = kind
				break
			end
		end
	else
		preferredKind = AdvisorBlessingKind(level, paladinTank)
	end
	local kind, renew, recheck = Buffs.ChooseBlessing("PALADIN", true, KnownBlessings(), UnitBlessings("player"), threshold,
		level, paladinTank, preferredKind)
	if not kind then
		return false, recheck
	end
	local blessing = kind == preferredKind and preferred or BLESSING_KINDS[kind][1]
	if not CanAfford(reminder, "player", blessing, powerStates) then
		return false
	end
	return true, nil, renew, blessing
end

local function TargetClass()
	local _, class = UnitClass("target")
	local mana = UnitPowerMax("target", 0) -- 0: mana
	return not ns.Secret(class) and class or nil,
		ns.Number(mana, 0) > 0
end

-- A friendly, living player other than oneself in the target, who could get a buff.
local function FriendlyTarget()
	local function Yes(value)
		return value and not ns.Secret(value) and true or false
	end
	return Yes(UnitExists("target")) and Yes(UnitIsPlayer("target")) and not Yes(UnitIsUnit("target", "player"))
		and Yes(UnitCanAssist("player", "target")) and not Yes(UnitIsDeadOrGhost("target"))
		and UnitIsConnected("target") ~= false
end

-- A buff for others that the friendly target lacks (or that runs out within the threshold): shown, whether it is
-- only expiring, seconds until it should be checked again.
local function EvaluateTarget(reminder, threshold, powerStates)
	local class, usesMana = TargetClass()
	if (reminder.forMana and not Buffs.HasMana(class, usesMana))
		or (reminder.forClasses and not reminder.forClasses[class]) then
		return false
	end
	if reminder.blessings then
		local level = ns.Number(UnitLevel("target"), 0)
		local paladinTank = class == "PALADIN" and IsPaladinTank("target")
		local known = KnownBlessings()
		local onTarget = UnitBlessings("target")
		local kind, renew, recheck = Buffs.ChooseBlessing(class, usesMana, known, onTarget, threshold, level, paladinTank)
		local seen = {}
		for name, aura in pairs(onTarget) do
			seen[#seen + 1] = ("%s(%s, %d s)"):format(name, aura.mine and L.BUFFS_TRACE_OWN or L.BUFFS_TRACE_OTHER, aura.remaining)
		end
		local key = ("%s|%s|%d|%s|%s|%s"):format(Plain(UnitName("target")), tostring(class), level,
			tostring(paladinTank), table.concat(seen, " "), tostring(kind))
		if key ~= Buffs.lastBlessingTrace then
			Buffs.lastBlessingTrace = key
			Trace(L.BUFFS_TRACE_TARGET,
				Plain(UnitName("target")), tostring(class), level, tostring(Buffs.HasMana(class, usesMana)),
				tostring(paladinTank), #seen > 0 and table.concat(seen, " ") or L.BUFFS_TRACE_NO_BLESSING, tostring(kind),
				Plain(kind and SpellName(BLESSING_KINDS[kind][1])))
		end
		if not kind then
			return false, false, recheck
		end
		local blessing = BLESSING_KINDS[kind][1]
		if not CanAfford(reminder, "target", blessing, powerStates) then
			return false
		end
		return true, renew, nil, blessing
	end
	local spellID = PickSpell(reminder)
	if not spellID then
		return false
	end
	local remaining = FindAura(reminder.auras, "target")
	if remaining == 0 then
		return false
	end
	if remaining and remaining > threshold then
		return false, false, remaining - threshold
	end
	if not CanAfford(reminder, "target", spellID, powerStates) then
		return false
	end
	return true, remaining ~= nil, nil, spellID
end
Buffs.EvaluateTarget = EvaluateTarget

-- The game's answer to "is the target within reach of this spell": false (or 0 in older clients) means out of
-- reach; nil (no range, unknown) and a secret value count as within reach, the reminder then stays.
function Buffs.OutOfRange(value)
	if ns.Secret(value) then
		return false
	end
	return value == false or value == 0
end

local function TargetOutOfRange(spellID)
	return Buffs.OutOfRange(C_Spell.IsSpellInRange and C_Spell.IsSpellInRange(spellID, "target"))
end

-- No event tells of a change in distance: while the target lacks a buff, a look every half second; the
-- reminder is rebuilt only when the target comes into or leaves reach.
local CheckRange
CheckRange = ns.Measured("Buffs: target range", function()
	P.rangeTicker = nil
	if not P.rangeSpell then
		return
	end
	if TargetOutOfRange(P.rangeSpell) ~= P.rangeOut then
		P.rangeOut = not P.rangeOut
		P.RequestUpdate()
	end
	P.rangeTicker = C_Timer.NewTimer(0.5, CheckRange)
end)

local function WatchRange(spellID, out)
	P.rangeSpell, P.rangeOut = spellID, out
	if spellID and not P.rangeTicker then
		P.rangeTicker = C_Timer.NewTimer(0.5, CheckRange)
	elseif not spellID and P.rangeTicker then
		P.rangeTicker:Cancel()
		P.rangeTicker = nil
	end
end

-- Who one button buffs: the target first (the player's own buff follows once the target has it), else the player.
function Buffs.BuffUnit(selfMissing, targetMissing)
	if targetMissing then
		return "target"
	elseif selfMissing then
		return "player"
	end
end

local wheelBoundName

-- Hides the buttons from index `first` on. Nothing to cast: the key does nothing (it would cast the last buff shown).
local function HideButtons(first)
	for index = first, #buttons do
		local button = buttons[index]
		if button.ownReminder or button:IsShown() or button:GetAttribute("type") ~= nil then
			button.ownReminder = false
			button:SetAttribute("type", nil)
			button:Hide()
			button.Alert.ProcStartAnim:Stop()
			button.Alert:Hide()
		end
	end
end

local function SyncWheelBindings(buttonName)
	if wheelBoundName == buttonName then
		return
	end
	ClearOverrideBindings(P.wheelHandler)
	if buttonName then
		SetOverrideBindingClick(P.wheelHandler, true, "MOUSEWHEELUP", buttonName)
		SetOverrideBindingClick(P.wheelHandler, true, "MOUSEWHEELDOWN", buttonName)
	end
	wheelBoundName = buttonName
end

-- What the buff advisor reads changes with these (stats, talents, gear, group; stats changed in a fight count at
-- its end).
local ADVISOR_EVENTS = {
	UNIT_STATS = true, UNIT_ATTACK_POWER = true, UNIT_RANGED_ATTACK_POWER = true,
	SPELL_POWER_CHANGED = true, UNIT_INVENTORY_CHANGED = true,
	PLAYER_EQUIPMENT_CHANGED = true, SPELLS_CHANGED = true, UNIT_LEVEL = true, GROUP_ROSTER_UPDATE = true,
	PLAYER_ROLES_ASSIGNED = true, TRAIT_CONFIG_UPDATED = true, ACTIVE_TALENT_GROUP_CHANGED = true,
	TRAIT_TREE_CURRENCY_INFO_UPDATED = true, PLAYER_SPECIALIZATION_CHANGED = true, PLAYER_ENTERING_WORLD = true,
	PLAYER_REGEN_ENABLED = true, BAG_UPDATE_DELAYED = true,
}

local function Update()
	P.updatePending = false
	if InCombatLockdown() or not P.bar then
		return
	end
	if P.thresholdTimer then
		P.thresholdTimer:Cancel()
		P.thresholdTimer = nil
	end
	wipe(watchedPower)
	-- Secret auras read as missing: no reminders where addons cannot see the auras. What was shown before goes
	-- (it would stay clickable with a state that is no longer checked).
	if C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret() == true then
		HideButtons(1)
		SyncWheelBindings(nil)
		WatchRange(nil)
		P.events:UnregisterEvent("UNIT_POWER_UPDATE")
		return
	end

	local count = 0
	local nextCheck
	local watchSpell, watchOut
	-- In rest areas (inns, cities) only when wanted; never during a flight.
	local resting = IsResting() and not Buffs.db.restingZones
	local flying = UnitOnTaxi("player") or IsFlying()
	local fishing = Buffs.db.skipFishing and ns.HasFishingPole and ns.HasFishingPole()
	-- The same rules for oneself and for a friendly target (rest areas only when wanted, not while fishing or flying).
	local active = Buffs.db.enabled and not flying and not fishing and not resting and not UnitIsDeadOrGhost("player")
	local target = active and Buffs.db.targetBuffs and FriendlyTarget()
	if active then
		local threshold = Buffs.db.threshold * 60
		for _, reminder in ipairs(P.reminders) do
			if IsEnabled(reminder) and count < MAX_BUTTONS then
				local missing, recheck, expiring, ownSpell = EvaluateOwn(reminder, threshold, watchedPower)
				local targetMissing, targetExpiring, targetRecheck, targetSpell
				if target and reminder.others then
					targetMissing, targetExpiring, targetRecheck, targetSpell = EvaluateTarget(reminder, threshold, watchedPower)
					if targetRecheck then
						nextCheck = nextCheck and min(nextCheck, targetRecheck) or targetRecheck
					end
					-- Out of reach: no reminder for the target (the own one still shows).
					if targetMissing and targetSpell and Buffs.db.targetRange then
						local out = TargetOutOfRange(targetSpell)
						if not watchSpell then
							watchSpell, watchOut = targetSpell, out
						end
						if out then
							targetMissing = false
						end
					end
				end
				local unit = Buffs.BuffUnit(missing, targetMissing)
				if unit then
					if unit == "target" then
						expiring = targetExpiring
					end
					local button = buttons[count + 1] or CreateButton(count + 1)
					if SetupButton(button, reminder, unit, unit == "target" and targetSpell or ownSpell) then
						count = count + 1
						-- Buffs about to expire are shown faded, missing ones fully.
						button:SetAlpha(expiring and Buffs.db.expiringAlpha or 1)
						button:Show()
						if not button.Alert:IsShown() then
							button.Alert:Show()
							button.Alert.ProcStartAnim:Play()
						end
					end
				end
				if recheck then
					nextCheck = nextCheck and min(nextCheck, recheck) or recheck
				end
			end
		end
	end
	WatchRange(watchSpell, watchOut)
	-- The key shows on the first button.
	local key = GetBindingKey(BINDING)
	if buttons[1] and buttons[1].HotKey then
		buttons[1].HotKey:SetText(key and GetBindingText(key, true) or "")
	end
	HideButtons(count + 1)
	LayoutButtons()
	P.placeholder:SetShown(ns:IsEditModeActive() and count == 0)

	-- The plain mouse wheel casts the first missing buff while a reminder is
	-- shown (camera zoom pauses meanwhile; Shift + wheel keeps its binding).
	SyncWheelBindings(Buffs.db.wheelCast and count > 0 and buttons[1]:GetName() or nil)

	if next(watchedPower) then
		P.events:RegisterUnitEvent("UNIT_POWER_UPDATE", "player")
	else
		P.events:UnregisterEvent("UNIT_POWER_UPDATE")
	end

	if nextCheck then
		P.thresholdTimer = ns.NewTimer("Buffs: Update", nextCheck + 0.5, function()
			P.thresholdTimer = nil
			Update()
		end)
	end
end

function P.RequestUpdate()
	if not P.updatePending then
		P.updatePending = true
		ns.After("Buffs: Update", UPDATE_DELAY, Update)
	end
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
local function CreateBar()
	P.bar = CreateFrame("Frame", "ForeverPlusBuffBar", UIParent)
	P.bar:SetSize(45, 45)
	P.bar:SetScale(Buffs.db.scale)
	P.bar:SetClampedToScreen(true)
	RegisterStateDriver(P.bar, "visibility", "[combat] hide; show")

	-- Secure handler drops the wheel bindings the moment combat starts.
	P.wheelHandler = CreateFrame("Frame", nil, UIParent, "SecureHandlerStateTemplate")
	P.wheelHandler:SetAttribute("_onstate-combat", [=[
		if newstate == "1" then
			self:ClearBindings()
		end
	]=])
	RegisterStateDriver(P.wheelHandler, "combat", "[combat] 1; 0")

	CreateButton(1) -- the key binding needs the button from the start

	P.placeholder = P.bar:CreateTexture(nil, "ARTWORK")
	P.placeholder:SetAllPoints()
	P.placeholder:SetTexture(134400) -- question mark icon
	P.placeholder:Hide()

	ns:RegisterEditFrame(P.bar, "BuffBar", L.BUFFS_TITLE, { "CENTER", UIParent, "CENTER", 0, -120 }, function()
		Update()
	end)

	P.events = CreateFrame("Frame")
	P.events:RegisterUnitEvent("UNIT_AURA", "player", "target")
	P.events:RegisterEvent("PLAYER_TARGET_CHANGED")
	P.events:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
	P.events:RegisterEvent("PLAYER_REGEN_ENABLED")
	P.events:RegisterEvent("PLAYER_ENTERING_WORLD")
	P.events:RegisterEvent("SPELLS_CHANGED")
	local usesAdvisor = P.playerClass == "PALADIN" or P.playerClass == "SHAMAN"
		or P.playerClass == "ROGUE" or P.playerClass == "WARRIOR"
		or P.playerClass == "HUNTER" or P.playerClass == "DRUID"
	local function RegisterAdvisorUnitEvents(frame)
		if not usesAdvisor then
			return
		end
		for _, event in ipairs({ "UNIT_STATS", "UNIT_ATTACK_POWER", "UNIT_RANGED_ATTACK_POWER" }) do
			if C_EventUtils.IsEventValid(event) then
				frame:RegisterUnitEvent(event, "player")
			end
		end
	end
	if P.playerClass == "PALADIN" then
		P.events:RegisterUnitEvent("UNIT_LEVEL", "player", "target")
		if C_EventUtils.IsEventValid("PLAYER_ROLES_ASSIGNED") then
			P.events:RegisterEvent("PLAYER_ROLES_ASSIGNED")
		end
	end
	if usesAdvisor then
		for _, event in ipairs({ "GROUP_ROSTER_UPDATE", "TRAIT_CONFIG_UPDATED", "ACTIVE_TALENT_GROUP_CHANGED",
			"TRAIT_TREE_CURRENCY_INFO_UPDATED", "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_EQUIPMENT_CHANGED",
			"SPELL_POWER_CHANGED" }) do
			if C_EventUtils.IsEventValid(event) then
				P.events:RegisterEvent(event)
			end
		end
		RegisterAdvisorUnitEvents(P.events)
		if ns.BuffAdvisor and ns.BuffAdvisor.OnSettingsChanged then
			ns.BuffAdvisor.OnSettingsChanged(P.RequestUpdate)
		end
	end
	P.events:RegisterEvent("UPDATE_BINDINGS")
	P.events:RegisterEvent("PLAYER_UNGHOST")
	P.events:RegisterEvent("PLAYER_ALIVE")
	P.events:RegisterEvent("PLAYER_UPDATE_RESTING")
	if C_EventUtils.IsEventValid("MINIMAP_UPDATE_TRACKING") then
		P.events:RegisterEvent("MINIMAP_UPDATE_TRACKING")
	end
	-- Flights start and end with the loss and return of control.
	P.events:RegisterEvent("PLAYER_CONTROL_LOST")
	P.events:RegisterEvent("PLAYER_CONTROL_GAINED")
	if P.playerClass == "ROGUE" then
		P.events:RegisterEvent("BAG_UPDATE_DELAYED")
	end
	-- The bar is hidden in combat and nothing is rebuilt then: aura changes (many in a fight) are not listened to.
	P.events:RegisterEvent("PLAYER_REGEN_DISABLED")
	P.events:SetScript("OnEvent", ns.Measured("Buffs: event", function(self, event)
		-- The advisor's choice is read anew only when what it reads changed (stats, talents, gear, group), not on
		-- every aura or target change: reading it costs several milliseconds.
		if (P.playerClass == "PALADIN" or P.playerClass == "SHAMAN"
			or P.playerClass == "ROGUE" or P.playerClass == "WARRIOR"
			or P.playerClass == "HUNTER" or P.playerClass == "DRUID")
			and ADVISOR_EVENTS[event] and ns.BuffAdvisor and ns.BuffAdvisor.Invalidate then
			ns.BuffAdvisor.Invalidate()
		end
		if event == "PLAYER_REGEN_DISABLED" then
			wheelBoundName = nil -- SecureHandlerStateTemplate clears the override bindings on combat entry
			self:UnregisterEvent("UNIT_AURA")
			self:UnregisterEvent("UNIT_POWER_UPDATE")
			if usesAdvisor then
				self:UnregisterEvent("UNIT_STATS")
				self:UnregisterEvent("UNIT_ATTACK_POWER")
			end
			return
		elseif event == "PLAYER_REGEN_ENABLED" then
			self:RegisterUnitEvent("UNIT_AURA", "player", "target")
			RegisterAdvisorUnitEvents(self)
		elseif event == "UNIT_POWER_UPDATE" then
			for spell, lackedPower in pairs(watchedPower) do
				if LacksPower(spell) ~= lackedPower then
					P.RequestUpdate()
					break
				end
			end
			return
		end
		P.RequestUpdate()
	end))
	-- What the game really cast (for the trace).
	local casts = CreateFrame("Frame")
	casts:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
	casts:SetScript("OnEvent", ns.Measured("Buffs: cast trace", function(_, _, _, target, _, spellID)
		if P.bar and P.bar:IsShown() and buttons[1] and buttons[1]:IsShown() then
			Trace(L.BUFFS_TRACE_CAST, Plain(spellID and SpellName(spellID)), Plain(spellID), Plain(target))
		end
	end))
end

function Buffs:OnInitialize()
	P.playerClass = select(2, UnitClass("player"))
	P.reminders = {}
	for _, reminder in ipairs(REMINDERS[P.playerClass] or {}) do
		P.reminders[#P.reminders + 1] = reminder
	end
	for _, reminder in ipairs(COMMON_REMINDERS) do
		P.reminders[#P.reminders + 1] = reminder
	end
	self.db.classes[P.playerClass] = self.db.classes[P.playerClass] or {}
	P.classDB = self.db.classes[P.playerClass]
end

function Buffs:OnLogin()
	if #P.reminders == 0 then
		return
	end
	CreateBar()
	Update()
end

function Buffs:OnOptionChanged(key)
	if key == "middleClickMute" and not self.db.middleClickMute then
		wipe(self.cdb.mutedUntil)
	end
	if not P.bar then
		return
	end
	ns.RunOutOfCombat(function()
		if key == "scale" then
			P.bar:SetScale(self.db.scale)
		end
		Update()
	end)
end

---------------------------------------------------------------------------
-- Options (built for the current class)
---------------------------------------------------------------------------
local function SpellChoices(reminder)
	return function()
		local values = { { 0, L.BUFFS_AUTO } }
		for _, spellID in ipairs(reminder.cast) do
			-- Spells the client does not have (no name) are left out.
			local name = SpellName(spellID)
			if name then
				values[#values + 1] = { spellID, name }
			end
		end
		return values
	end
end

local function PoisonChoices()
	local values = { { "auto", L.BUFFS_AUTO } }
	for _, poison in ipairs(POISONS) do
		local name = C_Item.GetItemNameByID(poison[2][#poison[2]])
		values[#values + 1] = { poison[1], name or L["BUFFS_POISON_" .. poison[1]] }
	end
	return values
end

function Buffs:options()
	local options = {
		{ key = "enabled", type = "toggle", name = L.BUFFS_ENABLE, desc = L.BUFFS_ENABLE_DESC },
		{ key = "direction", type = "dropdown", name = L.BUFFS_DIRECTION, parent = "enabled", values = {
			{ "RIGHT", L.DIRECTION_RIGHT }, { "LEFT", L.DIRECTION_LEFT }, { "UP", L.DIRECTION_UP }, { "DOWN", L.DIRECTION_DOWN },
		} },
		{ key = "scale", type = "slider", name = L.BUFFS_SCALE, parent = "enabled", min = 0.5, max = 1.5, step = 0.05,
			format = function(v) return ("%d%%"):format(v * 100 + 0.5) end },
		{ key = "wheelCast", type = "toggle", name = L.BUFFS_WHEEL, desc = L.BUFFS_WHEEL_DESC, parent = "enabled" },
		{ key = "middleClickMute", type = "toggle", name = L.BUFFS_MUTE, desc = L.BUFFS_MUTE_DESC, parent = "enabled" },
		{ key = "targetBuffs", type = "toggle", name = L.BUFFS_TARGET, desc = L.BUFFS_TARGET_DESC, parent = "enabled",
			new = true },
		{ key = "targetRange", type = "toggle", name = L.BUFFS_TARGET_RANGE, desc = L.BUFFS_TARGET_RANGE_DESC,
			parent = "targetBuffs", new = true },
		{ key = "restingZones", type = "toggle", name = L.BUFFS_RESTING, desc = L.BUFFS_RESTING_DESC, parent = "enabled" },
		{ key = "skipFishing", type = "toggle", name = L.BUFFS_SKIP_FISHING, desc = L.BUFFS_SKIP_FISHING_DESC, parent = "enabled" },
		{ key = "threshold", type = "slider", name = L.BUFFS_THRESHOLD, desc = L.BUFFS_THRESHOLD_DESC, parent = "enabled",
			min = 0, max = 10, step = 1, format = function(v) return ("%d min"):format(v) end },
		{ key = "expiringAlpha", type = "slider", name = L.BUFFS_EXPIRING_ALPHA, desc = L.BUFFS_EXPIRING_ALPHA_DESC, parent = "enabled",
			min = 0.1, max = 1, step = 0.05, format = function(v) return ("%d%%"):format(v * 100 + 0.5) end },
	}
	if #P.reminders > 0 then
		options[#options + 1] = { type = "header", name = LOCALIZED_CLASS_NAMES_MALE[P.playerClass] or P.playerClass, desc = L.BUFFS_CLASS_DESC }
	end
	-- Each class has its own baseline, so logging into an alt doesn't mark its existing buffs as new.
	local newScope = "Buffs:" .. P.playerClass
	for _, reminder in ipairs(P.reminders) do
		local label = L["BUFFS_" .. reminder.key] or reminder.key
		options[#options + 1] = {
			key = reminder.key, type = "toggle", name = label, db = P.classDB,
			default = reminder.default ~= false, variable = P.playerClass .. "_" .. reminder.key, newScope = newScope,
		}
		if reminder.items then
			options[#options + 1] = {
				key = ChoiceKey(reminder), type = "dropdown", name = L.BUFFS_CHOICE, db = P.classDB, parent = reminder.key,
				default = "auto", values = PoisonChoices, variable = P.playerClass .. "_" .. ChoiceKey(reminder), newScope = newScope,
			}
		elseif #reminder.cast > 1 then
			options[#options + 1] = {
				key = ChoiceKey(reminder), type = "dropdown", name = L.BUFFS_CHOICE, db = P.classDB, parent = reminder.key,
				default = 0, values = SpellChoices(reminder), variable = P.playerClass .. "_" .. ChoiceKey(reminder),
				newScope = newScope, new = reminder.choiceNew,
			}
		end
	end
	return options
end
