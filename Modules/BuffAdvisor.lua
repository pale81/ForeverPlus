-- Gear-sensitive buff, aura, seal, imbue, totem, poison, stance and shout advisor
-- for Paladin, Shaman, Rogue and Warrior. Evaluates learned spells outside combat,
-- powers the ranking view in /fp dps and drives dynamic action-bar highlights.
local _, ns = ...
local L = ns.L

local Advisor = {}
ns.BuffAdvisor = Advisor

-- SpellItemEnchantment IDs -> imbue metadata (Forever build 1.60.1.71037).
local IMBUE_LIST = {
	{ kind = "rock", enchants = { 29, 6, 1, 503, 1663, 683, 1664 },
		spells = { 8017, 8018, 8019, 10399, 16314, 16315, 16316 },
		values = { 29, 58, 88, 129, 211, 393, 554 } },
	{ kind = "fire", enchants = { 5, 4, 3, 523, 1665, 1666 },
		spells = { 8024, 8027, 8030, 16339, 16341, 16342 },
		values = { 13.04, 19.16, 28.64, 45.76, 75.04, 99.92 } },
	{ kind = "frost", enchants = { 2, 12, 524, 1667, 1668 },
		spells = { 8033, 8038, 10456, 16355, 16356 },
		values = { 32, 48, 77, 127, 158 } },
	{ kind = "wind", enchants = { 283, 284, 525, 1669 },
		spells = { 8232, 8235, 10486, 16362 },
		values = { 46, 119, 249, 333 } },
}

local imbuesByEnchant, imbuesBySpell = {}, {}
for _, group in ipairs(IMBUE_LIST) do
	for rank, enchantID in ipairs(group.enchants) do
		local spellID = group.spells[rank]
		local imbue = { kind = group.kind, spellID = spellID, rank = rank }
		imbuesByEnchant[enchantID], imbuesBySpell[spellID] = imbue, imbue
	end
end
imbuesByEnchant[7566] = imbuesByEnchant[1668]
imbuesByEnchant[7568] = imbuesByEnchant[1664]
imbuesByEnchant[7569] = imbuesByEnchant[1669]
ns.WeaponImbues = imbuesByEnchant

-- Forever 1.60.1.71037 spell families (ordered lowest -> highest rank).
local PALADIN_SPELLS = {
	might = { 19740, 19834, 19835, 19836, 19837, 19838, 25291 },
	greaterMight = { 25782, 25916 },
	mightValues = { [19740] = 14, [19834] = 25, [19835] = 40, [19836] = 61, [19837] = 83,
		[19838] = 112, [25291] = 133, [25782] = 112, [25916] = 133 },
	wisdom = { 19742, 19850, 19852, 19853, 19854, 25290 },
	greaterWisdom = { 25894, 25918 },
	wisdomValues = { [19742] = 12, [19850] = 18, [19852] = 24, [19853] = 30, [19854] = 36,
		[25290] = 40, [25894] = 36, [25918] = 40 },
	kings = { 20217, 25898 },
	devotion = { 465, 10290, 643, 10291, 1032, 10292, 10293 },
	devotionValues = { [465] = 55, [10290] = 160, [643] = 275, [10291] = 390,
		[1032] = 505, [10292] = 620, [10293] = 735 },
	retribution = { 7294, 10298, 10299, 10300, 10301 },
	retributionValues = { [7294] = 5, [10298] = 8, [10299] = 12, [10300] = 16, [10301] = 20 },
	concentration = { 19746 },
	sealRighteousness = { 20154, 21084, 20287, 20288, 20289, 20290, 20291, 20292, 20293 },
	-- SpellEffect base points (Forever 1.60.1.71037): per-hit holy damage scales as bp * baseSpeed / 100.
	sealRighteousnessBP = { [20154] = 108, [21084] = 108, [20287] = 216, [20288] = 352,
		[20289] = 541, [20290] = 785, [20291] = 1082, [20292] = 1407, [20293] = 1786 },
	sealCommand = { 20375, 20915, 20918, 20919, 20920 },
	sealFury = { 1311649, 1311656, 20163, 20419, 20421, 20422, 20423 },
	-- Triggered per-hit Holy damage (Forever 1.60.1.71037: 1311647, 1311654, 20231, 20415-20418).
	sealFuryDmg = { [1311649] = 6, [1311656] = 9, [20163] = 14, [20419] = 19,
		[20421] = 25, [20422] = 32, [20423] = 35 },
	sealCrusader = { 21082, 20162, 20305, 20306, 20307, 20308 },
	sealWisdom = { 20166, 20356, 20357 },
	-- Triggered mana and healing (Forever 1.60.1.71037: 20168, 20350, 20351 and 20167, 20333, 20334, 20340).
	sealWisdomMana = { [20166] = 50, [20356] = 71, [20357] = 90 },
	sealLight = { 20165, 20347, 20348, 20349 },
	sealLightHeal = { [20165] = 39, [20347] = 53, [20348] = 76, [20349] = 94 },
}

local SHAMAN_SPELLS = {
	lightningShield = { 324, 325, 905, 945, 8134, 10431, 10432 },
	-- Triggered orb damage (Forever 1.60.1.71037: 26364-26370, 26363).
	lightningShieldDmg = { [324] = 13, [325] = 24, [905] = 40, [945] = 64, [8134] = 96, [10431] = 134, [10432] = 178 },
	waterShield = { 408510 },
	waterShieldTalent = 409941,
	strengthOfEarth = { 8075, 8160, 8161, 10442, 25361 },
	strengthOfEarthVal = { [8075] = 7, [8160] = 14, [8161] = 25, [10442] = 42, [25361] = 53 },
	stoneskin = { 8071, 8154, 8155, 10406, 10407, 10408 },
	stoneskinVal = { [8071] = 3, [8154] = 6, [8155] = 11, [10406] = 16, [10407] = 22, [10408] = 30 },
	graceOfAir = { 8835, 10627, 25359 },
	graceOfAirVal = { [8835] = 49, [10627] = 77, [25359] = 89 },
	windfuryTotem = { 8512, 10613, 10614 },
	manaSpring = { 5675, 10495, 10496, 10497 },
	manaSpringMP5 = { [5675] = 10, [10495] = 15, [10496] = 20, [10497] = 25 },
	healingStream = { 5394, 6375, 6377, 10462, 10463 },
	healingStreamHPS = { [5394] = 2.5, [6375] = 3, [6377] = 3.5, [10462] = 4.5, [10463] = 5.5 },
}

local TALENT_IDS = {
	ELEMENTAL_WEAPONS = 16266,
	RESTORATIVE_TOTEMS = 16187,
	IMP_LIGHTNING_SHIELD = 16261,
	IMP_SEALS = 20224,
}

local WIND_COOLDOWN, FROST_PPM = 1.5, 9
local FIRE_COEFF, FROST_COEFF = 0.10, 0.10
local WIND_TALENT_BONUS = { 0.13, 0.27, 0.40 }
local ROCK_TALENT_STEP = 0.07
local STORMSTRIKE_ID, STORMSTRIKE_PER_MIN = 17364, 3
local SOC_PPM, SOC_WEAPON_MULT = 7, 0.70

local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function IsKnownSpell(spellID)
	if C_SpellBook and type(C_SpellBook.IsSpellKnown) == "function" then
		local ok, known = pcall(C_SpellBook.IsSpellKnown, spellID)
		if ok and not ns.Secret(known) and known then return true end
	end
	if type(IsPlayerSpell) == "function" then
		local ok, known = pcall(IsPlayerSpell, spellID)
		if ok and not ns.Secret(known) and known then return true end
	end
	return false
end

local function HighestKnown(list, extra)
	local best, bestRank
	for rank = #list, 1, -1 do
		if IsKnownSpell(list[rank]) then
			best, bestRank = list[rank], rank
			break
		end
	end
	if extra then
		for rank = #extra, 1, -1 do
			if IsKnownSpell(extra[rank]) then
				if not best then best, bestRank = extra[rank], rank end
				break
			end
		end
	end
	if not best and C_SpellBook and type(C_SpellBook.FindSpellBookSlotForSpell) == "function" then
		local first = list[1]
		local name = first and C_Spell and C_Spell.GetSpellName and PlainString(C_Spell.GetSpellName(first))
		if name then
			local ok, slot = pcall(C_SpellBook.FindSpellBookSlotForSpell, name)
			if ok and slot and not ns.Secret(slot) then best, bestRank = first, 1 end
		end
	end
	return best, bestRank
end

local function FamilyNames(list, extra)
	local names = {}
	local function Add(ids)
		for _, id in ipairs(ids or {}) do
			local name = C_Spell and C_Spell.GetSpellName and PlainString(C_Spell.GetSpellName(id))
			if name then names[name] = true end
		end
	end
	Add(list)
	Add(extra)
	return names
end

local function SecretTable(value)
	return type(value) ~= "table" or ns.Secret(value) or (issecrettable and issecrettable(value)) or false
end

local function ReadTalentRanks(configID)
	local ranks = {}
	if not (C_ClassTalents and type(C_ClassTalents.GetActiveConfigID) == "function" and C_Traits) then
		return ranks
	end
	configID = configID or ns.Number(C_ClassTalents.GetActiveConfigID())
	local config = configID and type(C_Traits.GetConfigInfo) == "function" and C_Traits.GetConfigInfo(configID)
	local treeIDs = not SecretTable(config) and config.treeIDs
	if SecretTable(treeIDs) or #treeIDs == 0 then
		return ranks
	end
	local complete = true
	for _, treeID in ipairs(treeIDs) do
		local nodes = C_Traits.GetTreeNodes(treeID)
		if SecretTable(nodes) or #nodes == 0 then
			complete = false
			nodes = {}
		end
		for _, nodeID in ipairs(nodes) do
			local node = C_Traits.GetNodeInfo(configID, nodeID)
			local rank = not SecretTable(node) and ns.Number(node.activeRank)
			if not rank then
				complete = false
			elseif rank > 0 then
				local active = node.activeEntry
				local entryID = not SecretTable(active) and ns.Number(active.entryID)
				local entry = entryID and C_Traits.GetEntryInfo(configID, entryID)
				local defID = not SecretTable(entry) and ns.Number(entry.definitionID)
				local def = defID and C_Traits.GetDefinitionInfo(defID)
				local spellID = not SecretTable(def) and ns.Number(def.spellID)
				if spellID then ranks[spellID] = rank else complete = false end
			end
		end
	end
	return ranks, complete
end

local function ResolveContext(mode)
	if mode == "solo" or mode == "group" then return mode end
	if type(IsInGroup) == "function" then
		local ok, inGroup = pcall(IsInGroup)
		if ok and not ns.Secret(inGroup) and inGroup then return "group" end
	end
	return "solo"
end

function Advisor.ReadWeaponEnchant(slot, imbueOnly)
	if not (Enum and Enum.WeaponSlot and C_Item and type(C_Item.GetWeaponEnchantInfo) == "function") then
		return nil
	end
	local list = C_Item.GetWeaponEnchantInfo(slot or Enum.WeaponSlot.MainHand)
	if SecretTable(list) then return nil end
	local permanent = Enum.ItemEnchantType and Enum.ItemEnchantType.Permanent
	local fallback
	for _, enchant in pairs(list) do
		if not SecretTable(enchant)
			and not ns.Secret(enchant.hasEnchant) and enchant.hasEnchant
			and (not permanent or (not ns.Secret(enchant.enchantType) and enchant.enchantType ~= permanent)) then
			local id = ns.Number(enchant.enchantID)
			if id then
				if imbueOnly then
					if imbuesByEnchant[id] then return id end
				elseif (ns.WeaponImbues and ns.WeaponImbues[id])
					or (ns.WeaponPoisons and ns.WeaponPoisons[id])
					or (ns.WeaponStones and ns.WeaponStones[id])
					or (ns.WeaponOils and ns.WeaponOils[id]) then
					return id
				else
					fallback = fallback or id
				end
			end
		end
	end
	return imbueOnly and nil or fallback
end

function Advisor.ReadMainHandEnchant(imbueOnly)
	return Advisor.ReadWeaponEnchant(Enum and Enum.WeaponSlot and Enum.WeaponSlot.MainHand, imbueOnly)
end

function Advisor.ReadOffHandEnchant()
	return Advisor.ReadWeaponEnchant(Enum and Enum.WeaponSlot and Enum.WeaponSlot.OffHand)
end

local function ReadActiveStance(activeIDs)
	if type(GetNumShapeshiftForms) == "function" and type(GetShapeshiftFormInfo) == "function" then
		local count = ns.Number(GetNumShapeshiftForms(), 0)
		for index = 1, count do
			local _, isActive, _, spellID = GetShapeshiftFormInfo(index)
			if not ns.Secret(isActive) and isActive then
				local id = ns.Number(spellID)
				if id then return id end
			end
		end
	end
	for _, id in ipairs({ 2457, 71, 2458, 9634, 5487, 768, 24858 }) do
		if activeIDs[id] then return id end
	end
	return nil
end

local function ReadActiveAuras()
	local byID, byName = {}, {}
	if C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret() then
		return byID, byName
	end
	if not (C_UnitAuras and type(C_UnitAuras.GetUnitAuras) == "function") then return byID, byName end
	local ok, auras = pcall(C_UnitAuras.GetUnitAuras, "player", "HELPFUL")
	if not ok or type(auras) ~= "table" or ns.Secret(auras) then return byID, byName end
	for _, aura in ipairs(auras) do
		if type(aura) == "table" and not ns.Secret(aura) then
			local id = ns.Number(aura.spellId)
			local name = PlainString(aura.name)
			if id then byID[id] = true end
			if name then byName[name] = true end
		end
	end
	return byID, byName
end

local function HasAnyAura(activeIDs, activeNames, list, extra)
	local function Match(ids)
		for _, id in ipairs(ids or {}) do
			if activeIDs[id] then return true end
			local name = C_Spell and C_Spell.GetSpellName and PlainString(C_Spell.GetSpellName(id))
			if name and activeNames[name] then return true end
		end
	end
	return Match(list) or Match(extra) or false
end

local SUPPORTED_CLASSES = { PALADIN = true, SHAMAN = true, ROGUE = true, WARRIOR = true, HUNTER = true, DRUID = true }

local function ReadState(armorPct, contextMode, readTalents)
	if InCombatLockdown() then return nil, "combat" end
	local _, class = UnitClass("player")
	if not SUPPORTED_CLASSES[class] then return nil, "unsupported" end
	local weights, specName, weightTree, presetIndex = ns.StatWeights()
	if type(weights) ~= "table" then return nil, "unavailable" end
	local tree = weightTree or (ns.TalentTreeOf and select(3, ns.TalentTreeOf())) or 1

	local stats, statsReadable = {}, true
	for index, key in ipairs({ "STR", "AGI", "STA", "INT", "SPI" }) do
		local val
		if type(UnitStat) == "function" then
			local _, effective = UnitStat("player", index)
			val = ns.Number(effective)
		end
		if val then stats[key] = val else statsReadable = false end
	end

	local apBase, apPos, apNeg = UnitAttackPower("player")
	local ap = math.max(0, ns.Number(apBase, 0) + ns.Number(apPos, 0) + ns.Number(apNeg, 0))
	local crit = math.min(100, math.max(0, ns.Number(GetCritChance(), 5))) / 100
	local haste = ns.Number(GetMeleeHaste(), 0)
	if haste <= -99 then haste = 0 end
	local spellCrit = {}
	for school = 2, 5 do
		spellCrit[school] = math.min(100, math.max(0, ns.Number(GetSpellCritChance(school), 5))) / 100
	end

	local low, high, offLow, offHigh, _, _, mult = UnitDamage("player")
	local speed, offSpeed = UnitAttackSpeed("player")
	low, high, mult, speed = ns.Number(low), ns.Number(high), ns.Number(mult), ns.Number(speed)
	offLow, offHigh, offSpeed = ns.Number(offLow), ns.Number(offHigh), ns.Number(offSpeed)
	local mainID = ns.Number(GetInventoryItemID("player", INVSLOT_MAINHAND))
	local hasWeapon, isTwoHand, mainSubClass, baseSpeed, avgDamage = false, false, nil, nil, nil
	if mainID and low and high and speed and speed > 0 and mult and mult > 0 then
		local _, _, _, equipLoc, _, itemClass, subClass = C_Item.GetItemInfoInstant(mainID)
		if not ns.Secret(itemClass) and not ns.Secret(subClass) and not ns.Secret(equipLoc)
			and itemClass == Enum.ItemClass.Weapon
			and subClass ~= Enum.ItemWeaponSubclass.Fishingpole
			and equipLoc ~= "INVTYPE_RANGED" and equipLoc ~= "INVTYPE_RANGEDRIGHT" and equipLoc ~= "INVTYPE_THROWN" then
			hasWeapon, isTwoHand, mainSubClass = true, equipLoc == "INVTYPE_2HWEAPON", ns.Number(subClass)
			avgDamage, baseSpeed = (low + high) / 2, speed * (1 + haste / 100)
		end
	end

	local offID = ns.Number(GetInventoryItemID("player", INVSLOT_OFFHAND))
	local hasShield, hasOffWeapon, offSubClass, offBaseSpeed, offAvgDamage = false, false, nil, nil, nil
	if offID then
		local _, _, _, offLoc, _, offClass, offSub = C_Item.GetItemInfoInstant(offID)
		if not ns.Secret(offLoc) and not ns.Secret(offClass) and not ns.Secret(offSub) then
			if offLoc == "INVTYPE_SHIELD"
				or (offClass == Enum.ItemClass.Armor and offSub == Enum.ItemArmorSubclass.Shield) then
				hasShield = true
			elseif offClass == Enum.ItemClass.Weapon
				and offSub ~= Enum.ItemWeaponSubclass.Fishingpole
				and offLoc ~= "INVTYPE_RANGED" and offLoc ~= "INVTYPE_RANGEDRIGHT" and offLoc ~= "INVTYPE_THROWN"
				and offSpeed and offSpeed > 0 then
				hasOffWeapon, offSubClass = true, ns.Number(offSub)
				offBaseSpeed = offSpeed * (1 + haste / 100)
				offAvgDamage = (offLow and offHigh and (offLow + offHigh) > 0) and ((offLow + offHigh) / 2) or 0
			end
		end
	end

	local maxMana = type(UnitPowerMax) == "function"
		and ns.Number(UnitPowerMax("player", Enum and Enum.PowerType and Enum.PowerType.Mana or 0), 0) or 0
	local activeIDs, activeNames = ReadActiveAuras()
	return {
		class = class, level = ns.Number(UnitLevel("player"), 60),
		tree = tree or 1, preset = presetIndex or tree or 1, specName = specName, weights = weights,
		stats = stats, statsReadable = statsReadable, ap = ap,
		holySP = ns.Number(GetSpellBonusDamage(2), 0), fireSP = ns.Number(GetSpellBonusDamage(3), 0),
		natureSP = ns.Number(GetSpellBonusDamage(4), 0), frostSP = ns.Number(GetSpellBonusDamage(5), 0),
		crit = crit, spellCrit = spellCrit, haste = haste,
		hasWeapon = hasWeapon, isTwoHand = isTwoHand, mainSubClass = mainSubClass,
		hasShield = hasShield, hasOffWeapon = hasOffWeapon, offSubClass = offSubClass,
		avgDamage = avgDamage, speed = speed, baseSpeed = baseSpeed, dmgMult = mult or 1,
		offAvgDamage = offAvgDamage, offSpeed = offSpeed, offBaseSpeed = offBaseSpeed,
		maxMana = maxMana, armorFactor = 1 - (ns.Number(armorPct, 30) / 100),
		context = ResolveContext(contextMode), talents = (readTalents or ReadTalentRanks)(),
		activeIDs = activeIDs, activeNames = activeNames,
		activeStance = (class == "WARRIOR" or class == "DRUID") and ReadActiveStance(activeIDs) or nil,
		mainEnchant = Advisor.ReadMainHandEnchant(),
		offEnchant = hasOffWeapon and Advisor.ReadOffHandEnchant() or nil,
	}
end

local function SortEntries(entries)
	table.sort(entries, function(a, b)
		if math.abs(a.score - b.score) > 1e-4 then return a.score > b.score end
		return (a.tieOrder or 99) < (b.tieOrder or 99)
	end)
	return entries
end

local function SpellLabel(spellID)
	local name = C_Spell and C_Spell.GetSpellName and PlainString(C_Spell.GetSpellName(spellID))
	local icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(spellID)
	return name or ("#" .. tostring(spellID)), not ns.Secret(icon) and icon or nil
end

local function SealWeaponStats(state)
	if not state.hasWeapon then return nil end
	local hasCrusader = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.sealCrusader)
	local multiplier = hasCrusader and 1.4 or 1
	return {
		speed = state.speed * multiplier, baseSpeed = state.baseSpeed * multiplier, damage = state.avgDamage * multiplier,
		talent = 1 + 0.03 * math.min(5, state.talents[TALENT_IDS.IMP_SEALS] or 0),
	}
end

local function SealDamage(state, weapon, kind, id)
	if not weapon then return 0 end
	if kind == "command" then
		local chance = math.min(1, SOC_PPM * weapon.baseSpeed / 60)
		return chance * (SOC_WEAPON_MULT * weapon.damage + 0.20 * state.holySP) * weapon.talent * (1 + state.crit) / weapon.speed
	end
	if kind == "fury" then
		return (PALADIN_SPELLS.sealFuryDmg[id] + state.holySP * 0.09 * weapon.baseSpeed / 3)
			* weapon.talent / weapon.speed
	end
	local coefficient = state.isTwoHand and 0.12 or 0.10
	local base = PALADIN_SPELLS.sealRighteousnessBP[id] * weapon.baseSpeed / 100
	return (base + state.holySP * coefficient * weapon.baseSpeed / 3) * weapon.talent / weapon.speed
end

local commandSeals = {}
for _, id in ipairs(PALADIN_SPELLS.sealCommand) do commandSeals[id] = true end

function Advisor.SealThroughput(id)
	local healing = PALADIN_SPELLS.sealLightHeal[id]
	local kind = (commandSeals[id] and "command") or (PALADIN_SPELLS.sealFuryDmg[id] and "fury")
		or (PALADIN_SPELLS.sealRighteousnessBP[id] and "righteousness")
	if not healing and not kind then return nil end
	if InCombatLockdown() then return nil end
	local _, class = UnitClass("player")
	if ns.Secret(class) or class ~= "PALADIN" then return nil end
	local state = ReadState(30, "auto")
	local weapon = state and SealWeaponStats(state)
	if not weapon then return nil end
	if healing then
		local chance = math.min(1, 15 * weapon.baseSpeed / 60)
		return nil, healing * chance / weapon.speed
	end
	return SealDamage(state, weapon, kind, id)
end

local function EvaluatePaladin(state)
	local w, isHoly, isProt = state.weights, state.tree == 1, state.tree == 2
	local groups = {}

	-- 1. Blessings: Might (+AP), Kings (+10% stats) and Wisdom (+MP5) on current gear.
	local blessings = {}
	local hasKings = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.kings)
	local kingsDiv = hasKings and 1.10 or 1.0
	local mightID = HighestKnown(PALADIN_SPELLS.might, PALADIN_SPELLS.greaterMight)
	if mightID then
		local ap = PALADIN_SPELLS.mightValues[mightID] or 14
		local score = ap * (w.AP or 0)
		local name, icon = SpellLabel(mightID)
		blessings[#blessings + 1] = {
			key = "might", spellID = mightID, name = name, icon = icon,
			families = FamilyNames(PALADIN_SPELLS.might, PALADIN_SPELLS.greaterMight),
			active = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.might, PALADIN_SPELLS.greaterMight),
			score = score, metric = L.BUFFADV_METRIC_EP_AP:format(score, ap), tieOrder = isHoly and 3 or 1,
		}
	end
	local kingsID = HighestKnown(PALADIN_SPELLS.kings)
	if kingsID then
		local score = 0
		if state.statsReadable then
			for _, stat in ipairs({ "STR", "AGI", "STA", "INT", "SPI" }) do
				score = score + ((state.stats[stat] or 0) / kingsDiv * 0.10) * (w[stat] or 0)
			end
		end
		local name, icon = SpellLabel(kingsID)
		blessings[#blessings + 1] = {
			key = "kings", spellID = kingsID, name = name, icon = icon,
			families = FamilyNames(PALADIN_SPELLS.kings), active = hasKings, score = score,
			metric = state.statsReadable and L.BUFFADV_METRIC_EP:format(score) or L.BUFFADV_NO_STATS,
			tieOrder = isProt and 1 or 2,
		}
	end
	local wisdomID = HighestKnown(PALADIN_SPELLS.wisdom, PALADIN_SPELLS.greaterWisdom)
	if wisdomID then
		local mp5 = PALADIN_SPELLS.wisdomValues[wisdomID] or 12
		local score = mp5 * (isHoly and math.max(w.MP5 or 0.5, 1.1) or (w.MP5 or 0.15))
		local name, icon = SpellLabel(wisdomID)
		blessings[#blessings + 1] = {
			key = "wisdom", spellID = wisdomID, name = name, icon = icon,
			families = FamilyNames(PALADIN_SPELLS.wisdom, PALADIN_SPELLS.greaterWisdom),
			active = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.wisdom, PALADIN_SPELLS.greaterWisdom),
			score = score, metric = L.BUFFADV_METRIC_EP_MP5:format(score, mp5), tieOrder = isHoly and 1 or 3,
		}
	end
	if #blessings > 0 then
		groups[#groups + 1] = {
			id = "blessings", title = L.BUFFADV_GROUP_BLESSINGS,
			entries = SortEntries(blessings), reliable = state.statsReadable,
		}
	end

	-- 2. Seals: weapon speed/damage, holy spell power, shield and spec.
	local seals = {}
	local sealWeapon = SealWeaponStats(state)

	local socID = HighestKnown(PALADIN_SPELLS.sealCommand)
	if socID then
		local dps = SealDamage(state, sealWeapon, "command", socID)
		local name, icon = SpellLabel(socID)
		seals[#seals + 1] = {
			key = "sealCommand", spellID = socID, name = name, icon = icon,
			families = FamilyNames(PALADIN_SPELLS.sealCommand),
			active = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.sealCommand),
			score = isHoly and (dps * 0.2) or dps, dps = dps,
			metric = state.hasWeapon and L.BUFFADV_METRIC_DPS:format(dps) or L.BUFFADV_NO_WEAPON, tieOrder = 1,
		}
	end
	local sorID = HighestKnown(PALADIN_SPELLS.sealRighteousness)
	if sorID then
		local dps = SealDamage(state, sealWeapon, "righteousness", sorID)
		local name, icon = SpellLabel(sorID)
		seals[#seals + 1] = {
			key = "sealRighteousness", spellID = sorID, name = name, icon = icon,
			families = FamilyNames(PALADIN_SPELLS.sealRighteousness),
			active = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.sealRighteousness),
			score = isHoly and (dps * 0.2) or dps, dps = dps,
			metric = state.hasWeapon and L.BUFFADV_METRIC_DPS:format(dps) or L.BUFFADV_NO_WEAPON, tieOrder = 2,
		}
	end
	local sofID = HighestKnown(PALADIN_SPELLS.sealFury)
	if sofID then
		local dps = SealDamage(state, sealWeapon, "fury", sofID)
		local shieldBonus = (isProt and (state.hasShield or not state.hasWeapon)) and 1000 or (state.hasShield and dps * 0.35 or 0)
		local name, icon = SpellLabel(sofID)
		seals[#seals + 1] = {
			key = "sealFury", spellID = sofID, name = name, icon = icon,
			families = FamilyNames(PALADIN_SPELLS.sealFury),
			active = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.sealFury),
			score = isHoly and (dps * 0.1) or (dps + shieldBonus), dps = dps,
			metric = state.hasWeapon
				and (state.hasShield and L.BUFFADV_METRIC_DPS_SHIELD:format(dps) or L.BUFFADV_METRIC_DPS:format(dps))
				or L.BUFFADV_TANK_NOTE,
			tieOrder = isProt and 1 or 3,
		}
	end
	local sowID = HighestKnown(PALADIN_SPELLS.sealWisdom)
	if sowID then
		local name, icon = SpellLabel(sowID)
		seals[#seals + 1] = {
			key = "sealWisdom", spellID = sowID, name = name, icon = icon,
			families = FamilyNames(PALADIN_SPELLS.sealWisdom),
			active = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.sealWisdom),
			score = isHoly and (1000 + (PALADIN_SPELLS.sealWisdomMana[sowID] or 30)) or 0.5,
			metric = L.BUFFADV_MANA_NOTE, tieOrder = isHoly and 1 or 4,
		}
	end
	local solID = HighestKnown(PALADIN_SPELLS.sealLight)
	if solID then
		local name, icon = SpellLabel(solID)
		seals[#seals + 1] = {
			key = "sealLight", spellID = solID, name = name, icon = icon,
			families = FamilyNames(PALADIN_SPELLS.sealLight),
			active = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.sealLight),
			score = isHoly and (500 + (PALADIN_SPELLS.sealLightHeal[solID] or 25)) or 0.2,
			metric = L.BUFFADV_HEAL_NOTE, tieOrder = isHoly and 2 or 5,
		}
	end
	if #seals > 0 then
		groups[#groups + 1] = {
			id = "seals", title = L.BUFFADV_GROUP_SEALS,
			entries = SortEntries(seals), reliable = state.hasWeapon,
		}
	end

	-- 3. Auras: context-dependent (solo hits taken vs. group tank/healer/DD).
	local auras = {}
	local retID = HighestKnown(PALADIN_SPELLS.retribution)
	if retID then
		local dmg = PALADIN_SPELLS.retributionValues[retID] or 5
		local hitRate = isProt and 0.65 or (state.context == "solo" and 0.45 or 0)
		local dps = dmg * hitRate
		local score = dps > 0 and (dps * 14 * (w.AP or 0.8)) or 0
		if isProt then score = score * 0.4 end
		local name, icon = SpellLabel(retID)
		auras[#auras + 1] = {
			key = "retribution", spellID = retID, name = name, icon = icon,
			families = FamilyNames(PALADIN_SPELLS.retribution),
			active = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.retribution),
			score = score, dps = dps,
			metric = dps > 0 and L.BUFFADV_METRIC_DPS:format(dps) or L.BUFFADV_SITUATIONAL_NO_HITS,
			tieOrder = (not isHoly and not isProt) and 1 or 2,
		}
	end
	local devoID = HighestKnown(PALADIN_SPELLS.devotion)
	if devoID then
		local bonusArmor = PALADIN_SPELLS.devotionValues[devoID] or 55
		local score = bonusArmor * (w.ARMOR or 0.01) + (isProt and 100 or 0)
		local name, icon = SpellLabel(devoID)
		auras[#auras + 1] = {
			key = "devotion", spellID = devoID, name = name, icon = icon,
			families = FamilyNames(PALADIN_SPELLS.devotion),
			active = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.devotion),
			score = score, metric = L.BUFFADV_METRIC_ARMOR:format(bonusArmor), tieOrder = isProt and 1 or 2,
		}
	end
	local concID = HighestKnown(PALADIN_SPELLS.concentration)
	if concID then
		local name, icon = SpellLabel(concID)
		auras[#auras + 1] = {
			key = "concentration", spellID = concID, name = name, icon = icon,
			families = FamilyNames(PALADIN_SPELLS.concentration),
			active = HasAnyAura(state.activeIDs, state.activeNames, PALADIN_SPELLS.concentration),
			score = isHoly and 500 or 0.1, metric = L.BUFFADV_CAST_PROTECT_NOTE, tieOrder = isHoly and 1 or 3,
		}
	end
	if #auras > 0 then
		groups[#groups + 1] = {
			id = "auras", title = L.BUFFADV_GROUP_AURAS,
			entries = SortEntries(auras), reliable = state.statsReadable,
		}
	end

	return { class = "PALADIN", specName = state.specName, context = state.context, groups = groups }
end

local function ShamanImbueDPS(kind, rank, state, baseDamage, elemRank, hasStormstrike)
	if not state.hasWeapon then return 0 end
	local group
	for _, entry in ipairs(IMBUE_LIST) do
		if entry.kind == kind then group = entry break end
	end
	local val = group and group.values[rank] or 0
	local speed, baseSpeed, mult = state.speed, state.baseSpeed, state.dmgMult
	if kind == "rock" then
		local rockAP = val * (1 + ROCK_TALENT_STEP * elemRank)
		return (rockAP / 14 * baseSpeed * mult / speed) * (1 + state.crit) * state.armorFactor
	elseif kind == "fire" then
		local perHit = math.max(0, val * baseSpeed / 4 + FIRE_COEFF * state.fireSP) * (1 + 0.05 * elemRank)
		local ss = hasStormstrike and (STORMSTRIKE_PER_MIN / 60 * perHit) or 0
		return (perHit / speed + ss) * (1 + state.spellCrit[3] / 2)
	elseif kind == "frost" then
		local perHit = math.max(0, val + FROST_COEFF * state.frostSP) * (1 + 0.05 * elemRank)
		return perHit * (1 + state.spellCrit[5] / 2) * math.min(1, FROST_PPM * baseSpeed / 60) / speed
	elseif kind == "wind" then
		local extraAP = val * (1 + (WIND_TALENT_BONUS[elemRank] or 0))
		local skipped = math.max(0, math.ceil(WIND_COOLDOWN / speed - 1e-6) - 1)
		local activations = 0.20 / ((1 + 0.20 * skipped) * speed)
		local perAttack = baseDamage + extraAP / 14 * baseSpeed * mult
		local ss = hasStormstrike and (STORMSTRIKE_PER_MIN / 60 * 0.20 * 2 * perAttack) or 0
		return (activations * 2 * perAttack + ss) * (1 + state.crit) * state.armorFactor
	end
	return 0
end

local function UnimbuedWeaponDamage(state, activeImbue, elemRank)
	local baseDamage = state.avgDamage
	if state.hasWeapon and activeImbue and activeImbue.kind == "rock" then
		local rockAP = IMBUE_LIST[1].values[activeImbue.rank] * (1 + ROCK_TALENT_STEP * elemRank)
		baseDamage = math.max(1, baseDamage - rockAP / 14 * state.baseSpeed * state.dmgMult)
	end
	return baseDamage
end

local tooltipEstimate

-- A nil spell ID asks for the exact enchant on the main hand. The buff bar rebuilds
-- its item tooltip while hovered, so throttle stat/talent queries without caching the enchant itself.
function Advisor.MainHandImbueDPS(spellID)
	if (spellID and not imbuesBySpell[spellID]) or InCombatLockdown() then return nil end
	local _, class = UnitClass("player")
	if ns.Secret(class) or class ~= "SHAMAN" then return nil end
	local itemID = ns.Number(GetInventoryItemID("player", INVSLOT_MAINHAND))
	if not itemID then return nil end
	local active = imbuesByEnchant[Advisor.ReadMainHandEnchant(true)]
	local imbue = spellID and imbuesBySpell[spellID] or active
	if not imbue then return nil end

	local sim = ns:GetModule("DPSSim")
	local armor = ns.Number(sim and sim.cdb and sim.cdb.armor, 30)
	local now = GetTime()
	if tooltipEstimate and tooltipEstimate.itemID == itemID and tooltipEstimate.imbue == imbue
		and tooltipEstimate.active == active and tooltipEstimate.armor == armor and now < tooltipEstimate.expires then
		return tooltipEstimate.dps
	end

	local _, _, _, equipLoc, _, itemClass, subClass = C_Item.GetItemInfoInstant(itemID)
	if ns.Secret(itemClass) or ns.Secret(subClass) or ns.Secret(equipLoc) or itemClass ~= Enum.ItemClass.Weapon
		or subClass == Enum.ItemWeaponSubclass.Fishingpole or equipLoc == "INVTYPE_RANGED"
		or equipLoc == "INVTYPE_RANGEDRIGHT" or equipLoc == "INVTYPE_THROWN" then return nil end

	local low, high, _, _, _, _, mult = UnitDamage("player")
	local speed, haste = ns.Number(UnitAttackSpeed("player")), ns.Number(GetMeleeHaste())
	local crit = ns.Number(GetCritChance())
	low, high, mult = ns.Number(low), ns.Number(high), ns.Number(mult)
	if not low or not high or not mult or mult <= 0 or not speed or speed <= 0
		or not haste or haste <= -100 or not crit then return nil end

	local state = {
		hasWeapon = true, avgDamage = (low + high) / 2, speed = speed, baseSpeed = speed * (1 + haste / 100),
		dmgMult = mult, crit = math.min(100, math.max(0, crit)) / 100, armorFactor = 1 - armor / 100, spellCrit = {},
	}
	if imbue.kind == "fire" or imbue.kind == "frost" then
		local school = imbue.kind == "fire" and 3 or 5
		local power, chance = ns.Number(GetSpellBonusDamage(school)), ns.Number(GetSpellCritChance(school))
		if not power or not chance then return nil end
		state.fireSP, state.frostSP = power, power
		state.spellCrit[school] = math.min(100, math.max(0, chance)) / 100
	end
	local elemRank = math.min(3, ReadTalentRanks()[TALENT_IDS.ELEMENTAL_WEAPONS] or 0)
	local damage = UnimbuedWeaponDamage(state, active, elemRank)
	local dps = ShamanImbueDPS(imbue.kind, imbue.rank, state, damage, elemRank, IsKnownSpell(STORMSTRIKE_ID))
	tooltipEstimate = { itemID = itemID, imbue = imbue, active = active, armor = armor, expires = now + 0.5, dps = dps }
	return dps
end

local function EvaluateShaman(state)
	local w, isEle, isResto = state.weights, state.tree == 1, state.tree == 3
	local elemRank = math.min(3, state.talents[TALENT_IDS.ELEMENTAL_WEAPONS] or 0)
	local hasStormstrike = IsKnownSpell(STORMSTRIKE_ID)
	local activeImbue = state.mainEnchant and imbuesByEnchant[state.mainEnchant] or nil
	local groups = {}

	-- 1. Weapon imbues compared simultaneously on neutral weapon damage.
	local baseDamage = UnimbuedWeaponDamage(state, activeImbue, elemRank)
	local imbues = {}
	for index, group in ipairs(IMBUE_LIST) do
		local id, rank = HighestKnown(group.spells)
		if id then
			local dps = ShamanImbueDPS(group.kind, rank, state, baseDamage, elemRank, hasStormstrike)
			local name, icon = SpellLabel(id)
			imbues[#imbues + 1] = {
				key = group.kind, spellID = id, name = name, icon = icon,
				families = FamilyNames(group.spells),
				active = activeImbue and activeImbue.kind == group.kind or false,
				score = dps, dps = dps,
				metric = state.hasWeapon and L.BUFFADV_METRIC_DPS:format(dps) or L.BUFFADV_NO_WEAPON, tieOrder = index,
			}
		end
	end
	if #imbues > 0 then
		groups[#groups + 1] = {
			id = "imbues", title = L.BUFFADV_GROUP_IMBUES,
			entries = SortEntries(imbues), reliable = state.hasWeapon,
		}
	end

	-- 2. Elemental Shields: Lightning Shield vs. Water Shield.
	local shields = {}
	local lsID = HighestKnown(SHAMAN_SPELLS.lightningShield)
	if lsID then
		local impLS = 1 + 0.05 * math.min(3, state.talents[TALENT_IDS.IMP_LIGHTNING_SHIELD] or 0)
		local baseDmg = SHAMAN_SPELLS.lightningShieldDmg[lsID] or 13
		local dps = (baseDmg + 0.267 * state.natureSP) * impLS * (state.context == "solo" and 0.28 or 0.05)
		local score = isResto and (dps * 0.2) or (dps * 14 * math.max(w.AP or 0.6, w.SP or 0.6))
		local name, icon = SpellLabel(lsID)
		shields[#shields + 1] = {
			key = "lightningShield", spellID = lsID, name = name, icon = icon,
			families = FamilyNames(SHAMAN_SPELLS.lightningShield),
			active = HasAnyAura(state.activeIDs, state.activeNames, SHAMAN_SPELLS.lightningShield),
			score = score, dps = dps, metric = L.BUFFADV_METRIC_DPS:format(dps), tieOrder = isResto and 2 or 1,
		}
	end
	if IsKnownSpell(SHAMAN_SPELLS.waterShield[1]) or IsKnownSpell(SHAMAN_SPELLS.waterShieldTalent) then
		local wsID = SHAMAN_SPELLS.waterShield[1]
		local mp5 = state.maxMana * 0.02 * (state.context == "solo" and 1.1 or (0.3 + 2.0 * state.spellCrit[4]))
		local mp5Weight = isResto and math.max(w.MP5 or 0.45, 2.5) or (isEle and math.max(w.MP5 or 0.35, 0.8) or (w.MP5 or 0.2))
		local score = mp5 > 0 and (mp5 * mp5Weight) or (isResto and 100 or 1)
		local name, icon = SpellLabel(wsID)
		shields[#shields + 1] = {
			key = "waterShield", spellID = wsID, name = name, icon = icon,
			families = FamilyNames(SHAMAN_SPELLS.waterShield),
			active = HasAnyAura(state.activeIDs, state.activeNames, SHAMAN_SPELLS.waterShield),
			score = score,
			metric = mp5 > 0 and L.BUFFADV_METRIC_EP_MP5:format(score, mp5) or L.BUFFADV_MANA_NOTE,
			tieOrder = isResto and 1 or 2,
		}
	end
	if #shields > 0 then
		groups[#groups + 1] = {
			id = "shields", title = L.BUFFADV_GROUP_SHIELDS,
			entries = SortEntries(shields), reliable = state.maxMana > 0,
		}
	end

	-- 3. Buff Totems (Earth, Air, Water).
	local earth = {}
	local soeID = HighestKnown(SHAMAN_SPELLS.strengthOfEarth)
	if soeID then
		local str = SHAMAN_SPELLS.strengthOfEarthVal[soeID] or 7
		local score = str * (w.STR or 0)
		local name, icon = SpellLabel(soeID)
		earth[#earth + 1] = {
			key = "strengthOfEarth", spellID = soeID, name = name, icon = icon, score = score,
			metric = L.BUFFADV_METRIC_EP_STAT:format(score, str, PlainString(ITEM_MOD_STRENGTH_SHORT) or "STR"), tieOrder = 1,
		}
	end
	local skinID = HighestKnown(SHAMAN_SPELLS.stoneskin)
	if skinID then
		local dr = SHAMAN_SPELLS.stoneskinVal[skinID] or 3
		local name, icon = SpellLabel(skinID)
		earth[#earth + 1] = {
			key = "stoneskin", spellID = skinID, name = name, icon = icon,
			score = state.context == "solo" and (dr * 0.6) or (dr * 0.1),
			metric = L.BUFFADV_METRIC_DR:format(dr), tieOrder = 2,
		}
	end
	if #earth > 0 then
		groups[#groups + 1] = { id = "earthTotems", title = L.BUFFADV_GROUP_EARTH_TOTEMS, entries = SortEntries(earth), reliable = true }
	end

	local air = {}
	local goaID = HighestKnown(SHAMAN_SPELLS.graceOfAir)
	if goaID then
		local agi = SHAMAN_SPELLS.graceOfAirVal[goaID] or 49
		local score = agi * (w.AGI or 0)
		local name, icon = SpellLabel(goaID)
		air[#air + 1] = {
			key = "graceOfAir", spellID = goaID, name = name, icon = icon, score = score,
			metric = L.BUFFADV_METRIC_EP_STAT:format(score, agi, PlainString(ITEM_MOD_AGILITY_SHORT) or "AGI"), tieOrder = 1,
		}
	end
	local wftID = HighestKnown(SHAMAN_SPELLS.windfuryTotem)
	if wftID then
		local dps = 0
		if state.hasWeapon then
			local bonusAP = ns.WeaponBuffData.windfuryTotem[wftID]
			dps = 0.20 * (state.avgDamage + bonusAP / 14 * state.baseSpeed * state.dmgMult)
				* (1 + state.crit) * state.armorFactor / state.speed
		end
		local name, icon = SpellLabel(wftID)
		air[#air + 1] = {
			key = "windfuryTotem", spellID = wftID, name = name, icon = icon,
			score = dps * 14 * (w.AP or 0), dps = dps,
			metric = state.hasWeapon and L.BUFFADV_METRIC_DPS:format(dps) or L.BUFFADV_NO_WEAPON, tieOrder = 2,
		}
	end
	if #air > 0 then
		groups[#groups + 1] = { id = "airTotems", title = L.BUFFADV_GROUP_AIR_TOTEMS, entries = SortEntries(air), reliable = true }
	end

	local water = {}
	local restMult = 1 + 0.05 * math.min(5, state.talents[TALENT_IDS.RESTORATIVE_TOTEMS] or 0)
	local msID = HighestKnown(SHAMAN_SPELLS.manaSpring)
	if msID then
		local mp5 = (SHAMAN_SPELLS.manaSpringMP5[msID] or 10) * restMult
		local score = mp5 * math.max(w.MP5 or 0.35, isResto and 1.0 or 0.35)
		local name, icon = SpellLabel(msID)
		water[#water + 1] = {
			key = "manaSpring", spellID = msID, name = name, icon = icon, score = score,
			metric = L.BUFFADV_METRIC_EP_MP5:format(score, mp5), tieOrder = 1,
		}
	end
	local hsID = HighestKnown(SHAMAN_SPELLS.healingStream)
	if hsID then
		local hps = (SHAMAN_SPELLS.healingStreamHPS[hsID] or 2.5) * restMult
		local name, icon = SpellLabel(hsID)
		water[#water + 1] = {
			key = "healingStream", spellID = hsID, name = name, icon = icon,
			score = hps * (isResto and 2.0 or 0.5), metric = L.BUFFADV_METRIC_HPS:format(hps), tieOrder = 2,
		}
	end
	if #water > 0 then
		groups[#groups + 1] = { id = "waterTotems", title = L.BUFFADV_GROUP_WATER_TOTEMS, entries = SortEntries(water), reliable = true }
	end

	return { class = "SHAMAN", specName = state.specName, context = state.context, groups = groups }
end

local cachedResult, cachedKey

function Advisor.Invalidate()
	cachedResult, cachedKey = nil, nil
	tooltipEstimate = nil
end

local function EvaluateClass(state)
	if state.class == "PALADIN" then
		return EvaluatePaladin(state)
	elseif state.class == "SHAMAN" then
		return EvaluateShaman(state)
	elseif state.class == "ROGUE" and Advisor.EvaluateRogue then
		return Advisor.EvaluateRogue(state)
	elseif state.class == "WARRIOR" and Advisor.EvaluateWarrior then
		return Advisor.EvaluateWarrior(state)
	elseif state.class == "HUNTER" and Advisor.EvaluateHunter then
		return Advisor.EvaluateHunter(state)
	elseif state.class == "DRUID" and Advisor.EvaluateDruid then
		return Advisor.EvaluateDruid(state)
	end
end

function Advisor.Evaluate(armorPct, contextMode, force, readTalents)
	local resolved = ResolveContext(contextMode or "auto")
	local key = tostring(armorPct or 30) .. ":" .. resolved
	if not force and cachedResult and cachedKey == key then
		return cachedResult
	end
	local state, err = ReadState(armorPct, resolved, readTalents)
	if not state then
		if err == "combat" and cachedResult then
			return cachedResult, "cached"
		end
		return nil, err
	end
	local result = EvaluateClass(state)
	if not result then return nil, "unsupported" end
	cachedResult, cachedKey = result, key
	return result
end

-- Shared helpers for BuffAdvisorMelee.lua.
Advisor.Helpers = {
	PlainString = PlainString,
	IsKnownSpell = IsKnownSpell,
	HighestKnown = HighestKnown,
	FamilyNames = FamilyNames,
	HasAnyAura = HasAnyAura,
	SortEntries = SortEntries,
	SpellLabel = SpellLabel,
	ReadTalentRanks = ReadTalentRanks,
}

function Advisor.EvaluateConfigured(armorPct, contextMode, force, readTalents)
	local sim = ns:GetModule("DPSSim")
	local armor = armorPct or (sim and sim.cdb and sim.cdb.armor) or 30
	local mode = contextMode or (sim and sim.cdb and sim.cdb.context) or "auto"
	return Advisor.Evaluate(armor, mode, force, readTalents)
end

function Advisor.Best(groupID, armorPct, contextMode, requireReliable, readTalents)
	local result = Advisor.EvaluateConfigured(armorPct, contextMode, nil, readTalents)
	if not result then return nil end
	for _, group in ipairs(result.groups) do
		if group.id == groupID and group.entries[1] then
			if requireReliable and not group.reliable then return nil end
			return group.entries[1]
		end
	end
	return nil
end
