-- Hunter & Druid evaluations, Weapon Oils, and Shift tooltip info for BuffAdvisor.
-- Loaded after Modules/BuffAdvisorMelee.lua; verified against Forever 1.60.1.71309 DB2 + DBCache.bin hotfixes.
local _, ns = ...
local L = ns.L
local Advisor = ns.BuffAdvisor
local H = Advisor and Advisor.Helpers
if not (Advisor and H) then return end

-- Temporary caster weapon oils (SpellItemEnchantment, Build 1.60.1.71309).
-- Mana Oils in Forever grant both MP5 and healing (+5/+10, +10/+20, +15/+30).
local OIL_LIST = {
	{ itemID = 20744, enchantID = 2623, kind = "wizardOil", rank = 1, reqLevel = 5, sp = 8, heal = 8 },
	{ itemID = 20746, enchantID = 2626, kind = "wizardOil", rank = 2, reqLevel = 30, sp = 16, heal = 16 },
	{ itemID = 20750, enchantID = 2627, kind = "wizardOil", rank = 3, reqLevel = 40, sp = 24, heal = 24 },
	{ itemID = 20749, enchantID = 2628, kind = "wizardOil", rank = 4, reqLevel = 45, sp = 36, heal = 36, spellCrit = 1 },
	{ itemID = 23123, enchantID = 2685, kind = "blessedOil", rank = 1, reqLevel = 50, undeadSP = 58, situational = true },
	{ itemID = 20745, enchantID = 2624, kind = "manaOil", rank = 1, reqLevel = 20, mp5 = 5, heal = 10 },
	{ itemID = 20747, enchantID = 2625, kind = "manaOil", rank = 2, reqLevel = 40, mp5 = 10, heal = 20 },
	{ itemID = 20748, enchantID = 2629, kind = "manaOil", rank = 3, reqLevel = 45, mp5 = 15, heal = 30 },
}

local oilsByEnchant, oilsByItem = {}, {}
for _, oil in ipairs(OIL_LIST) do
	oilsByEnchant[oil.enchantID] = oil
	oilsByItem[oil.itemID] = oil
end
ns.WeaponOils = oilsByEnchant
ns.WeaponOilItems = oilsByItem

-- Hunter spell & talent data (Tree 1091, Build 1.60.1.71309 + DBCache.bin push 113534 / 114597).
local HUNTER_SPELLS = {
	hawk = { 13165, 14318, 14319, 14320, 14321, 14322, 25296 },
	hawkRAP = { [13165] = 20, [14318] = 35, [14319] = 50, [14320] = 70, [14321] = 90, [14322] = 110, [25296] = 120 },
	beast = { 13161, 1299445, 1299446, 1299447 },
	beastAP = { [13161] = 50, [1299445] = 70, [1299446] = 90, [1299447] = 110 },
	monkey = { 13163 },
	travel = { 5118, 13159 },
	wild = { 20043, 20190 },
	wildResist = { [20043] = 45, [20190] = 60 },
	trueshot = { 1299346, 1299348, 19506, 20905, 20906 },
	trueshotRAP = { [1299346] = 15, [1299348] = 30, [19506] = 45, [20905] = 65, [20906] = 90 },
	huntersMark = { 1130, 14323, 14324, 14325 },
	huntersMarkRAP = { [1130] = 15, [14323] = 35, [14324] = 60, [14325] = 90 },
}
local HUNTER_TALENTS = {
	DEADLY_ASPECTS = 19552,    -- 2%/rank proc chance for +30% speed (Quick Shots / Quick Strikes, 12s)
	IMP_MONKEY = 19549,        -- +1%/rank dodge (max 3), pet 50%
	PREDATORS_EDGE = 1310627,  -- melee Hunter crit dmg + OH dmg (max 5)
}
local RANGED_WEAPON_SUBCLASSES = { [2] = true, [3] = true, [18] = true } -- Bow, Gun, Crossbow

-- Druid spell & talent data (Tree 1089, Build 1.60.1.71309 + DBCache.bin push 113283 / 114344).
local DRUID_FORMS = {
	BEAR = 5487,
	DIRE_BEAR = 9634,
	CAT = 768,
	MOONKIN = 24858,
}
local DRUID_SPELLS = {
	motw = { 1126, 5232, 6756, 5234, 8907, 9884, 9885 },
	gotw = { 21849, 21850 },
	motwArmor = {
		[1126] = 34, [5232] = 88, [6756] = 142, [5234] = 203, [8907] = 263, [9884] = 324, [9885] = 385,
		[21849] = 324, [21850] = 385,
	},
	motwStats = {
		[1126] = 0, [5232] = 3, [6756] = 5, [5234] = 8, [8907] = 11, [9884] = 14, [9885] = 16,
		[21849] = 14, [21850] = 16,
	},
	thorns = { 467, 782, 1075, 8914, 9756, 9910 },
	thornsDmg = { [467] = 3, [782] = 6, [1075] = 9, [8914] = 12, [9756] = 15, [9910] = 18 },
	omen = { 16864 },
}
local DRUID_TALENTS = {
	IMP_MOTW = 17050,          -- +7%/rank MotW & GotW (max 5)
	IMP_THORNS = 16836,        -- +25%/rank Thorns damage (max 3)
	LEADER_OF_THE_PACK = 17007, -- +3% crit aura in Bear / Cat
}

local function ItemCount(itemID)
	return C_Item and type(C_Item.GetItemCount) == "function" and ns.Number(C_Item.GetItemCount(itemID), 0) or 0
end

local function ItemNameAndIcon(itemID, fallback)
	local name = C_Item and type(C_Item.GetItemNameByID) == "function" and H.PlainString(C_Item.GetItemNameByID(itemID))
	local icon = C_Item and type(C_Item.GetItemIconByID) == "function" and C_Item.GetItemIconByID(itemID)
	if ns.Secret(icon) then icon = nil end
	return name or fallback or ("#" .. tostring(itemID)), icon
end

local function HighestOilFor(kind, state)
	local bagPick, levelPick
	for _, oil in ipairs(OIL_LIST) do
		if oil.kind == kind then
			local active = state.mainEnchant == oil.enchantID
			local usableLevel = oil.reqLevel <= state.level
			if active or (usableLevel and ItemCount(oil.itemID) > 0) then
				if not bagPick or oil.rank > bagPick.rank then bagPick = oil end
			end
			if usableLevel and not oil.situational then
				if not levelPick or oil.rank > levelPick.rank then levelPick = oil end
			end
		end
	end
	return bagPick or levelPick
end

-- Reusable caster weapon oil evaluation (Druid Balance/Resto and caster classes).
function Advisor.EvaluateWeaponOils(state)
	if not state.hasWeapon then return nil end
	local w = state.weights or {}
	local isHealer = (w.HEAL or 0) > (w.SP or 0)
	local entries = {}
	local function AddOil(oil, tieOrder)
		if not oil then return end
		local ep
		if oil.undeadSP then
			ep = isHealer and 0 or oil.undeadSP * (w.SP or 1)
		elseif isHealer then
			ep = (oil.heal or 0) * (w.HEAL or 1) + (oil.mp5 or 0) * (w.MP5 or 0.5)
				+ (oil.spellCrit or 0) * (w.SCRIT or 5)
		else
			ep = (oil.sp or 0) * (w.SP or 1) + (oil.mp5 or 0) * (w.MP5 or 0.2)
				+ (oil.spellCrit or 0) * (w.SCRIT or 9.5)
		end
		if oil.situational and ep <= 0 then return end
		local name, icon = ItemNameAndIcon(oil.itemID, L["BUFFADV_OIL_" .. oil.kind])
		local metric
		if oil.undeadSP then
			metric = L.BUFFADV_METRIC_EP_UNDEAD:format(ep, oil.undeadSP)
		elseif oil.mp5 then
			metric = L.BUFFADV_METRIC_EP_MP5:format(ep, oil.mp5)
		else
			metric = L.BUFFADV_METRIC_EP_SP:format(ep, isHealer and (oil.heal or 0) or (oil.sp or 0))
		end
		entries[#entries + 1] = {
			key = oil.kind, itemID = oil.itemID, enchantID = oil.enchantID,
			name = name, icon = icon, active = state.mainEnchant == oil.enchantID,
			score = oil.situational and (ep * 0.25) or ep, ep = ep,
			metric = metric, tieOrder = tieOrder,
		}
	end
	AddOil(HighestOilFor("wizardOil", state), 1)
	AddOil(HighestOilFor("manaOil", state), 2)
	AddOil(HighestOilFor("blessedOil", state), 3)
	if #entries == 0 then return nil end
	return {
		id = "weaponOils", title = L.BUFFADV_GROUP_WEAPON_OILS,
		entries = H.SortEntries(entries), reliable = state.hasWeapon,
	}
end

-- Reads Hunter ranged weapon speed, damage, AP, crit, and haste with Secret-Value guards.
function Advisor.ReadHunterRanged()
	local rangedID = INVSLOT_RANGED and ns.Number(GetInventoryItemID("player", INVSLOT_RANGED))
	local hasRanged, rSpeed, rAvg, rBaseSpeed, rCrit, rap = false, nil, nil, nil, 0.05, 0
	if type(UnitRangedAttackPower) == "function" then
		local base, pos, neg = UnitRangedAttackPower("player")
		rap = math.max(0, ns.Number(base, 0) + ns.Number(pos, 0) + ns.Number(neg, 0))
	end
	if type(GetRangedCritChance) == "function" then
		rCrit = math.min(100, math.max(0, ns.Number(GetRangedCritChance(), 5))) / 100
	end
	local rHaste = type(GetRangedHaste) == "function" and ns.Number(GetRangedHaste(), 0) or 0
	if rHaste <= -99 then rHaste = 0 end
	if rangedID and type(UnitRangedDamage) == "function" then
		local _, _, _, _, _, itemClass, subClass = C_Item.GetItemInfoInstant(rangedID)
		if not ns.Secret(itemClass) and not ns.Secret(subClass)
			and itemClass == Enum.ItemClass.Weapon and RANGED_WEAPON_SUBCLASSES[subClass] then
			local speed, low, high = UnitRangedDamage("player")
			speed, low, high = ns.Number(speed), ns.Number(low), ns.Number(high)
			if speed and speed > 0 and low and high and (low + high) > 0 then
				hasRanged = true
				rSpeed = speed
				rBaseSpeed = speed * (1 + rHaste / 100)
				rAvg = (low + high) / 2
			end
		end
	end
	return {
		hasRanged = hasRanged, speed = rSpeed, baseSpeed = rBaseSpeed,
		avgDamage = rAvg, crit = rCrit, rap = rap, haste = rHaste,
	}
end

-- Expected steady-state haste multiplier from Deadly Aspects (19552): 2%/rank for +30% speed for 12s.
function Advisor.DeadlyAspectsHasteBonus(speed, talents)
	if not (speed and speed > 0) then return 0 end
	local rank = math.min(5, talents and talents[HUNTER_TALENTS.DEADLY_ASPECTS] or 0)
	if rank <= 0 then return 0 end
	local procRate = (0.02 * rank) / speed
	local uptime = 1 - math.exp(-procRate * 12)
	return 0.30 * uptime
end

local function ActiveHighestFrom(list, activeIDs, activeNames)
	for i = #list, 1, -1 do
		local id = list[i]
		if activeIDs[id] then return id end
	end
	if H.HasAnyAura(activeIDs, activeNames, list) then
		return H.HighestKnown(list) or list[1]
	end
	return nil
end

function Advisor.EvaluateHunter(state)
	local w = state.weights
	local ranged = Advisor.ReadHunterRanged()
	local predEdge = math.min(5, state.talents[HUNTER_TALENTS.PREDATORS_EDGE] or 0)
	local isMeleeHunter = (not ranged.hasRanged and state.hasWeapon) or (state.tree == 3 and predEdge >= 3)
	local groups = {}

	-- Neutral ranged & melee auto-DPS baselines (de-biased for active Hawk / Beast).
	local activeHawkID = ActiveHighestFrom(HUNTER_SPELLS.hawk, state.activeIDs, state.activeNames)
	local activeBeastID = ActiveHighestFrom(HUNTER_SPELLS.beast, state.activeIDs, state.activeNames)
	local activeHawkRAP = activeHawkID and (HUNTER_SPELLS.hawkRAP[activeHawkID] or 0) or 0
	local activeBeastAP = activeBeastID and (HUNTER_SPELLS.beastAP[activeBeastID] or 0) or 0

	local neutralRangedDPS = 0
	if ranged.hasRanged then
		local baseAvg = math.max(1, ranged.avgDamage - (activeHawkRAP / 14) * ranged.baseSpeed)
		neutralRangedDPS = (baseAvg / ranged.speed) * (1 + ranged.crit) * state.armorFactor
	end
	local neutralMeleeDPS = 0
	if state.hasWeapon then
		local baseAvg = math.max(1, state.avgDamage - (activeBeastAP / 14) * state.baseSpeed)
		local white = baseAvg / state.speed
		if state.hasOffWeapon and state.offAvgDamage and state.offAvgDamage > 0 then
			local ohBase = math.max(1, state.offAvgDamage - (activeBeastAP / 14) * state.offBaseSpeed * 0.5)
			white = white + ohBase / state.offSpeed
		end
		neutralMeleeDPS = white * (1 + state.crit) * state.armorFactor
	end

	-- 1. Aspects: Hawk (ranged AP + Quick Shots) vs Beast (melee AP + Quick Strikes) vs Monkey vs Wild.
	local aspects = {}
	local hawkID = H.HighestKnown(HUNTER_SPELLS.hawk)
	if hawkID then
		local rap = HUNTER_SPELLS.hawkRAP[hawkID] or 20
		local dps = 0
		if ranged.hasRanged then
			local hasteScale = ranged.baseSpeed / ranged.speed
			local apGain = (rap / 14) * hasteScale * (1 + ranged.crit) * state.armorFactor
			local hasteGain = neutralRangedDPS * Advisor.DeadlyAspectsHasteBonus(ranged.speed, state.talents)
			dps = apGain + hasteGain
		end
		local rangedScale = isMeleeHunter and 0.25 or 1.0
		local score = ranged.hasRanged and (dps * rangedScale) or (rap * (w.RAP or 0.6) * rangedScale)
		local name, icon = H.SpellLabel(hawkID)
		aspects[#aspects + 1] = {
			key = "hawk", spellID = hawkID, name = name, icon = icon,
			families = H.FamilyNames(HUNTER_SPELLS.hawk),
			active = activeHawkID ~= nil,
			score = score, dps = dps,
			metric = ranged.hasRanged and L.BUFFADV_METRIC_DPS_RAP:format(dps, rap) or L.BUFFADV_METRIC_EP_RAP:format(score, rap),
			tieOrder = 1,
		}
	end
	local beastID = H.HighestKnown(HUNTER_SPELLS.beast)
	if beastID then
		local map = HUNTER_SPELLS.beastAP[beastID] or 50
		local dps = 0
		if state.hasWeapon then
			local hasteScale = state.baseSpeed / state.speed
			local ohScale = (state.hasOffWeapon and state.offSpeed and state.offSpeed > 0)
				and (0.5 * state.offBaseSpeed / state.offSpeed) or 0
			local apGain = (map / 14) * (hasteScale + ohScale) * (1 + state.crit) * state.armorFactor
			local hasteGain = neutralMeleeDPS * Advisor.DeadlyAspectsHasteBonus(state.speed, state.talents)
			dps = apGain + hasteGain
		end
		local meleeScale = isMeleeHunter and 1.0 or (state.tree == 3 and 0.45 or 0.20)
		local score = state.hasWeapon and (dps * meleeScale) or (map * (w.AP or 0.2) * meleeScale)
		local name, icon = H.SpellLabel(beastID)
		aspects[#aspects + 1] = {
			key = "beast", spellID = beastID, name = name, icon = icon,
			families = H.FamilyNames(HUNTER_SPELLS.beast),
			active = activeBeastID ~= nil,
			score = score, dps = dps,
			metric = state.hasWeapon and L.BUFFADV_METRIC_DPS_AP:format(dps, map) or L.BUFFADV_NO_WEAPON,
			tieOrder = 2,
		}
	end
	local monkeyID = H.HighestKnown(HUNTER_SPELLS.monkey)
	if monkeyID then
		local dodge = 8 + math.min(3, state.talents[HUNTER_TALENTS.IMP_MONKEY] or 0)
		local score = (not hawkID and not beastID) and (dodge * 2) or (state.context == "solo" and dodge * 0.15 or dodge * 0.03)
		local name, icon = H.SpellLabel(monkeyID)
		aspects[#aspects + 1] = {
			key = "monkey", spellID = monkeyID, name = name, icon = icon,
			families = H.FamilyNames(HUNTER_SPELLS.monkey),
			active = H.HasAnyAura(state.activeIDs, state.activeNames, HUNTER_SPELLS.monkey),
			score = score,
			metric = L.BUFFADV_METRIC_DODGE:format(dodge),
			tieOrder = 3,
		}
	end
	local wildID = H.HighestKnown(HUNTER_SPELLS.wild)
	if wildID then
		local resist = HUNTER_SPELLS.wildResist[wildID] or 45
		local name, icon = H.SpellLabel(wildID)
		aspects[#aspects + 1] = {
			key = "wild", spellID = wildID, name = name, icon = icon,
			families = H.FamilyNames(HUNTER_SPELLS.wild),
			active = H.HasAnyAura(state.activeIDs, state.activeNames, HUNTER_SPELLS.wild),
			score = 0.01,
			metric = L.BUFFADV_METRIC_NATURE_RES:format(resist),
			tieOrder = 4,
		}
	end
	if #aspects > 0 then
		local travelActive = H.HasAnyAura(state.activeIDs, state.activeNames, HUNTER_SPELLS.travel)
		groups[#groups + 1] = {
			id = "aspects", title = L.BUFFADV_GROUP_ASPECTS,
			entries = H.SortEntries(aspects),
			anyActive = travelActive or nil,
			reliable = ranged.hasRanged or state.hasWeapon or (not hawkID and not beastID),
		}
	end

	-- 2. Hunter Auras & Combat Buffs (Trueshot Aura, Hunter's Mark — live Push 114597 values).
	local buffs = {}
	local trueshotID = H.HighestKnown(HUNTER_SPELLS.trueshot)
	if trueshotID then
		local rap = HUNTER_SPELLS.trueshotRAP[trueshotID] or 15
		local score = rap * (w.RAP or 0.6)
		local name, icon = H.SpellLabel(trueshotID)
		buffs[#buffs + 1] = {
			key = "trueshot", spellID = trueshotID, name = name, icon = icon,
			families = H.FamilyNames(HUNTER_SPELLS.trueshot),
			active = H.HasAnyAura(state.activeIDs, state.activeNames, HUNTER_SPELLS.trueshot),
			score = score,
			metric = L.BUFFADV_METRIC_EP_RAP:format(score, rap),
			tieOrder = 1,
		}
	end
	local markID = H.HighestKnown(HUNTER_SPELLS.huntersMark)
	if markID then
		local rap = HUNTER_SPELLS.huntersMarkRAP[markID] or 15
		local score = rap * (w.RAP or 0.6)
		local name, icon = H.SpellLabel(markID)
		buffs[#buffs + 1] = {
			key = "huntersMark", spellID = markID, name = name, icon = icon,
			families = H.FamilyNames(HUNTER_SPELLS.huntersMark),
			active = false, score = score,
			metric = L.BUFFADV_METRIC_EP_RAP:format(score, rap),
			tieOrder = 2,
		}
	end
	if #buffs > 0 then
		groups[#groups + 1] = {
			id = "hunterBuffs", title = L.BUFFADV_GROUP_COMBAT_BUFFS,
			entries = H.SortEntries(buffs), reliable = true,
		}
	end

	return { class = "HUNTER", specName = state.specName, context = state.context, groups = groups }
end

function Advisor.EvaluateDruid(state)
	local w = state.weights
	local preset = state.preset or state.tree
	local isBalance = preset == 1
	local isCat = preset == 2
	local isResto = preset == 3
	local isBear = preset == 4
	local hasLotP = (state.talents[DRUID_TALENTS.LEADER_OF_THE_PACK] or 0) > 0
	local groups = {}

	-- 1. Forms (role-specific combat form recommendation; Restoration stays caster).
	local forms = {}
	local bearID = H.IsKnownSpell(DRUID_FORMS.DIRE_BEAR) and DRUID_FORMS.DIRE_BEAR
		or (H.IsKnownSpell(DRUID_FORMS.BEAR) and DRUID_FORMS.BEAR or nil)
	if bearID then
		local isDire = bearID == DRUID_FORMS.DIRE_BEAR
		local armorPct = isDire and 360 or 180
		local name, icon = H.SpellLabel(bearID)
		forms[#forms + 1] = {
			key = "bear", spellID = bearID, name = name, icon = icon,
			families = H.FamilyNames({ DRUID_FORMS.BEAR, DRUID_FORMS.DIRE_BEAR }),
			active = state.activeStance == DRUID_FORMS.BEAR or state.activeStance == DRUID_FORMS.DIRE_BEAR,
			score = isBear and 100 or (isCat and 20 or 5),
			metric = hasLotP and L.BUFFADV_METRIC_BEAR_LOTP:format(armorPct) or L.BUFFADV_METRIC_BEAR:format(armorPct),
			tieOrder = isBear and 1 or 3,
		}
	end
	if H.IsKnownSpell(DRUID_FORMS.CAT) then
		local name, icon = H.SpellLabel(DRUID_FORMS.CAT)
		forms[#forms + 1] = {
			key = "cat", spellID = DRUID_FORMS.CAT, name = name, icon = icon,
			families = H.FamilyNames({ DRUID_FORMS.CAT }),
			active = state.activeStance == DRUID_FORMS.CAT,
			score = isCat and 100 or (isBear and 25 or (state.context == "solo" and not isBalance and 15 or 5)),
			metric = hasLotP and L.BUFFADV_METRIC_CAT_LOTP or L.BUFFADV_METRIC_CAT,
			tieOrder = isCat and 1 or 2,
		}
	end
	if H.IsKnownSpell(DRUID_FORMS.MOONKIN) then
		local name, icon = H.SpellLabel(DRUID_FORMS.MOONKIN)
		forms[#forms + 1] = {
			key = "moonkin", spellID = DRUID_FORMS.MOONKIN, name = name, icon = icon,
			families = H.FamilyNames({ DRUID_FORMS.MOONKIN }),
			active = state.activeStance == DRUID_FORMS.MOONKIN,
			score = isBalance and 100 or 2,
			metric = L.BUFFADV_METRIC_MOONKIN,
			tieOrder = isBalance and 1 or 4,
		}
	end
	if #forms > 0 and not isResto and (not isBalance or H.IsKnownSpell(DRUID_FORMS.MOONKIN)) then
		groups[#groups + 1] = {
			id = "druidForms", title = L.BUFFADV_GROUP_FORMS,
			entries = H.SortEntries(forms), reliable = true,
		}
	end

	-- 2. Class Buffs (Mark/Gift of the Wild, Thorns, Omen of Clarity).
	local buffs = {}
	local motwID = H.HighestKnown(DRUID_SPELLS.motw)
	local gotwID = H.HighestKnown(DRUID_SPELLS.gotw)
	local wildID = (gotwID and state.context == "group") and gotwID or motwID or gotwID
	if wildID then
		local impMult = 1 + 0.07 * math.min(5, state.talents[DRUID_TALENTS.IMP_MOTW] or 0)
		local armor = math.floor((DRUID_SPELLS.motwArmor[wildID] or 34) * impMult + 0.5)
		local stat = math.floor((DRUID_SPELLS.motwStats[wildID] or 0) * impMult + 0.5)
		local statSum = (w.STR or 0) + (w.AGI or 0) + (w.STA or 0) + (w.INT or 0) + (w.SPI or 0)
		local score = stat * statSum + armor * (w.ARMOR or 0.01)
		local name, icon = H.SpellLabel(wildID)
		buffs[#buffs + 1] = {
			key = "motw", spellID = wildID, name = name, icon = icon,
			families = H.FamilyNames(DRUID_SPELLS.motw, DRUID_SPELLS.gotw),
			active = H.HasAnyAura(state.activeIDs, state.activeNames, DRUID_SPELLS.motw, DRUID_SPELLS.gotw),
			score = score,
			metric = stat > 0 and L.BUFFADV_METRIC_EP_ALLSTATS:format(score, stat) or L.BUFFADV_METRIC_ARMOR:format(armor),
			tieOrder = 1,
		}
	end
	local omenID = H.HighestKnown(DRUID_SPELLS.omen)
	if omenID then
		local name, icon = H.SpellLabel(omenID)
		local inMoonkin = isBalance and H.IsKnownSpell(DRUID_FORMS.MOONKIN)
		buffs[#buffs + 1] = {
			key = "omen", spellID = omenID, name = name, icon = icon,
			families = H.FamilyNames(DRUID_SPELLS.omen),
			active = H.HasAnyAura(state.activeIDs, state.activeNames, DRUID_SPELLS.omen),
			score = inMoonkin and 45 or 35,
			metric = inMoonkin and L.BUFFADV_OMEN_MOONKIN_NOTE or L.BUFFADV_OMEN_NOTE,
			tieOrder = 2,
		}
	end
	local thornsID = H.HighestKnown(DRUID_SPELLS.thorns)
	if thornsID then
		local impMult = 1 + 0.25 * math.min(3, state.talents[DRUID_TALENTS.IMP_THORNS] or 0)
		local dmg = (DRUID_SPELLS.thornsDmg[thornsID] or 3) * impMult
		local hitRate = isBear and 0.65 or (state.context == "solo" and 0.45 or 0)
		local dps = dmg * hitRate
		local name, icon = H.SpellLabel(thornsID)
		buffs[#buffs + 1] = {
			key = "thorns", spellID = thornsID, name = name, icon = icon,
			families = H.FamilyNames(DRUID_SPELLS.thorns),
			active = H.HasAnyAura(state.activeIDs, state.activeNames, DRUID_SPELLS.thorns),
			score = dps, dps = dps,
			metric = hitRate > 0 and L.BUFFADV_METRIC_DPS:format(dps) or L.BUFFADV_SITUATIONAL_NO_HITS,
			tieOrder = 3,
		}
	end
	if #buffs > 0 then
		groups[#groups + 1] = {
			id = "druidBuffs", title = L.BUFFADV_GROUP_CLASS_BUFFS,
			entries = H.SortEntries(buffs), reliable = true,
		}
	end

	-- 3. Weapon Oils (Wizard Oil vs Mana Oil for Balance & Restoration).
	if isBalance or isResto then
		local oilGroup = Advisor.EvaluateWeaponOils(state)
		if oilGroup then
			groups[#groups + 1] = oilGroup
		end
	end

	return {
		class = "DRUID", specName = state.specName, context = state.context,
		preset = preset, groups = groups,
	}
end

-- Extend Shift-only tooltip support cleanly to Weapon Oils (Druid Balance/Resto).
local prevIsTooltipItem = Advisor.IsTooltipItem
function Advisor.IsTooltipItem(itemID)
	if prevIsTooltipItem and prevIsTooltipItem(itemID) then return true end
	itemID = ns.Number(itemID)
	if not itemID then return false end
	local _, class = UnitClass("player")
	return class == "DRUID" and oilsByItem[itemID] ~= nil
end

local prevTooltipItemLines = Advisor.TooltipItemLines
function Advisor.TooltipItemLines(itemID)
	local lines = prevTooltipItemLines and prevTooltipItemLines(itemID)
	if lines then return lines end
	itemID = ns.Number(itemID)
	if not itemID or not oilsByItem[itemID] then return nil end
	local _, class = UnitClass("player")
	if class ~= "DRUID" then return nil end
	local result = Advisor.EvaluateConfigured()
	if not result then return nil end
	local group
	for _, g in ipairs(result.groups) do
		if g.id == "weaponOils" then group = g break end
	end
	if not (group and group.entries[1]) then return nil end
	local gold = NORMAL_FONT_COLOR and { NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b } or { 1, 0.82, 0 }
	local green = { 0.45, 0.95, 0.55 }
	local white = { 1, 1, 1 }
	local out = { { left = L.TOOLTIP_BUFFADV_OIL_HEADER, lc = gold } }
	local best, match = group.entries[1], nil
	for _, entry in ipairs(group.entries) do
		if entry.itemID == itemID then match = entry break end
	end
	if match then
		local isBest = match == best
		local tag = isBest and (" " .. L.TOOLTIP_BUFFADV_BEST_TAG) or ""
		out[#out + 1] = {
			left = match.name .. tag, right = match.metric,
			lc = isBest and green or white, rc = isBest and green or white,
		}
	else
		out[#out + 1] = {
			left = L.TOOLTIP_BUFFADV_BEST:format(best.name), right = best.metric,
			lc = green, rc = green,
		}
	end
	return out
end
