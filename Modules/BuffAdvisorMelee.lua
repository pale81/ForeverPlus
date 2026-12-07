-- Rogue poison and Warrior stance/shout/weapon-stone advisor extensions for BuffAdvisor.
-- Verified against Forever build 1.60.1.71309 + live hotfix cache (DBCache.bin push 114623/113326).
local _, ns = ...
local L = ns.L

local Advisor = ns.BuffAdvisor
local H = Advisor.Helpers

local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII" }

-- Rogue poisons (Forever 1.60.1.71309 + hotfix 114623).
-- Instant base damage: 18/28/40/61/85/106 (+0.01205 * AP, 20% base chance).
-- Deadly tick damage per stack (3s tick, 12s, max 5 stacks): 8/12/19/24/31 (+0.01187 * AP, 30% base chance).
local POISON_GROUPS = {
	{
		kind = "instant", chance = 0.20, apCoeff = 0.01205,
		items = { 6947, 6949, 6950, 8926, 8927, 8928 },
		enchants = { 323, 324, 325, 623, 624, 625 },
		castSpells = { 8679, 8686, 8688, 11338, 11339, 11340 },
		craftSpells = { 8681, 8687, 8691, 11341, 11342, 11343 },
		reqLevels = { 20, 28, 36, 44, 52, 60 },
		values = { 18, 28, 40, 61, 85, 106 },
	},
	{
		kind = "deadly", chance = 0.30, apCoeff = 0.01187, bookRank = 5,
		items = { 2892, 2893, 8984, 8985, 20844 },
		enchants = { 7, 8, 626, 627, 2630 },
		castSpells = { 2823, 2824, 11355, 11356, 25351 },
		craftSpells = { 2835, 2837, 11357, 11358, 25347 },
		reqLevels = { 30, 38, 46, 54, 60 },
		values = { 8, 12, 19, 24, 31 },
	},
	{
		kind = "wound", chance = 0.30, utility = true,
		items = { 10918, 10920, 10921, 10922 },
		enchants = { 703, 704, 705, 706 },
		castSpells = { 13219, 13225, 13226, 13227 },
		craftSpells = { 13220, 13228, 13229, 13230 },
		reqLevels = { 32, 40, 48, 56 },
		values = { 67, 92, 128, 165 },
	},
	{
		kind = "crippling", chance = 0.30, utility = true,
		items = { 3775, 3776 },
		enchants = { 22, 603 },
		castSpells = { 3408, 11202 },
		craftSpells = { 3420, 3421 },
		reqLevels = { 20, 50 },
		values = { 50, 70 },
	},
	{
		kind = "mindNumbing", chance = 0.20, utility = true,
		items = { 5237, 6951, 9186 },
		enchants = { 35, 23, 643 },
		castSpells = { 5761, 8693, 11399 },
		craftSpells = { 5763, 8694, 11400 },
		reqLevels = { 24, 38, 52 },
		values = { 40, 50, 60 },
	},
}

local poisonsByEnchant, poisonsByItem, poisonGroupByKind = {}, {}, {}
for _, group in ipairs(POISON_GROUPS) do
	poisonGroupByKind[group.kind] = group
	for rank, enchantID in ipairs(group.enchants) do
		local entry = {
			kind = group.kind, rank = rank, enchantID = enchantID,
			itemID = group.items[rank], castSpellID = group.castSpells[rank],
			craftSpellID = group.craftSpells[rank], reqLevel = group.reqLevels[rank],
			value = group.values[rank], chance = group.chance,
			apCoeff = group.apCoeff or 0, utility = group.utility == true,
		}
		poisonsByEnchant[enchantID] = entry
		poisonsByItem[entry.itemID] = entry
	end
end
ns.WeaponPoisons = poisonsByEnchant
ns.PoisonItems = poisonsByItem

-- Temporary Warrior weapon stones (Forever 1.60.1.71309 SpellItemEnchantment).
local STONE_LIST = {
	{ kind = "sharpening", rank = 1, itemID = 2862, enchantID = 40, reqLevel = 1, dmg = 2, bladed = true },
	{ kind = "sharpening", rank = 2, itemID = 2863, enchantID = 13, reqLevel = 5, dmg = 3, bladed = true },
	{ kind = "sharpening", rank = 3, itemID = 2871, enchantID = 14, reqLevel = 15, dmg = 4, bladed = true },
	{ kind = "sharpening", rank = 4, itemID = 7964, enchantID = 483, reqLevel = 25, dmg = 6, bladed = true },
	{ kind = "sharpening", rank = 5, itemID = 12404, enchantID = 1643, reqLevel = 35, dmg = 8, bladed = true },
	{ kind = "weightstone", rank = 1, itemID = 3239, enchantID = 19, reqLevel = 1, dmg = 2, blunt = true },
	{ kind = "weightstone", rank = 2, itemID = 3240, enchantID = 20, reqLevel = 5, dmg = 3, blunt = true },
	{ kind = "weightstone", rank = 3, itemID = 3241, enchantID = 21, reqLevel = 15, dmg = 4, blunt = true },
	{ kind = "weightstone", rank = 4, itemID = 7965, enchantID = 484, reqLevel = 25, dmg = 6, blunt = true },
	{ kind = "weightstone", rank = 5, itemID = 12643, enchantID = 1703, reqLevel = 35, dmg = 8, blunt = true },
	{ kind = "elemental", rank = 1, itemID = 18262, enchantID = 2506, reqLevel = 50, crit = 0.02, bladed = true },
	{ kind = "consecrated", rank = 1, itemID = 23122, enchantID = 2684, reqLevel = 50, undeadAP = 100, bladed = true, situational = true },
}

local stonesByEnchant, stonesByItem = {}, {}
for _, stone in ipairs(STONE_LIST) do
	stonesByEnchant[stone.enchantID] = stone
	stonesByItem[stone.itemID] = stone
end
ns.WeaponStones = stonesByEnchant
ns.WeaponStoneItems = stonesByItem

-- Rogue talent & spell IDs (Tree 1111, Build 1.60.1.71309).
local ROGUE_TALENTS = {
	VILE_POISONS = 16513,      -- +4%/rank poison damage (max 5)
	IMP_POISONS = 14113,       -- +2%/rank poison apply chance (max 5)
	VENOM = 1329328,           -- Shank grants +30% poison dmg & +20% apply chance for 6s
	FLASH_OF_STEEL = 1329284,  -- -0.4s/rank Shank CD (max 5)
	PRECISION = 13705,         -- +1%/rank hit (max 3)
	HACK_AND_SLASH = 13960,    -- Sword/Axe 1-5% extra MH hit
}
local ROGUE_SPELLS = {
	POISONS_SKILL = 2842,
	SLICE_AND_DICE = { 5171, 6774 },
	SND_HASTE = { [5171] = 0.20, [6774] = 0.30 },
	SHANK = { 1329283, 1329549 },
	MUTILATE = { 399956, 1241582, 1241584 },
	HEMORRHAGE = { 16511 },
}

-- Warrior spell & talent IDs (Tree 1117, Build 1.60.1.71309 + DBCache.bin 113326).
local WARRIOR_STANCES = {
	BATTLE = 2457,
	DEFENSIVE = 71,
	BERSERKER = 2458,
}
local WARRIOR_SPELLS = {
	battleShout = { 6673, 5242, 6192, 11549, 11550, 11551, 25289 },
	battleShoutAP = { [6673] = 9, [5242] = 21, [6192] = 33, [11549] = 51, [11550] = 78, [11551] = 111, [25289] = 139 },
	demoShout = { 1160, 6190, 11554, 11555, 11556 },
	demoShoutAP = { [1160] = 49, [6190] = 77, [11554] = 98, [11555] = 147, [11556] = 196 },
	whirlwind = { 1680 },
	overpower = { 7384, 7887, 11584, 11585 },
}
local WARRIOR_TALENTS = {
	FLURRY = 12319,            -- +10%/rank melee haste for 3 swings on crit (max 3)
	DEEP_WOUNDS = 12834,       -- 20%/rank weapon avg bleed on crit (max 3)
	IMP_WHIRLWIND = 1310315,   -- -1s/rank WW CD, +15%/rank closest dmg (max 2)
	IMP_OVERPOWER = 12290,     -- +25%/rank Overpower crit (max 2)
	BLOODTHRILL = 1289682,     -- 10%/rank Rend MH Overpower proc (max 2)
	DEFIANCE = 12792,          -- +7/13/20% threat in Defensive Stance with shield (max 3)
	DUAL_WIELD_SPEC = 23584,   -- +5%/rank OH damage (max 5)
}
local DEFIANCE_BONUS = { 0.07, 0.13, 0.20 }

local BLADED_SUBCLASSES = { [0] = true, [1] = true, [6] = true, [7] = true, [8] = true, [15] = true }
local BLUNT_SUBCLASSES = { [4] = true, [5] = true, [10] = true }
local EXTRA_HIT_SUBCLASSES = { [0] = true, [7] = true } -- 1H Axe, 1H Sword

local function ItemCount(itemID)
	if not (C_Item and type(C_Item.GetItemCount) == "function") then return 0 end
	local ok, count = pcall(C_Item.GetItemCount, itemID)
	return ok and ns.Number(count, 0) or 0
end

local function ItemNameAndIcon(itemID, fallback)
	local name = C_Item and type(C_Item.GetItemNameByID) == "function" and H.PlainString(C_Item.GetItemNameByID(itemID))
	local icon = C_Item and type(C_Item.GetItemIconByID) == "function" and C_Item.GetItemIconByID(itemID)
	if ns.Secret(icon) then icon = nil end
	return name or fallback or ("#" .. tostring(itemID)), icon
end

local function PoisonShortLabel(kind, rank)
	local key = "BUFFADV_POISON_SHORT_" .. kind
	local base = L[key] or L["BUFFS_POISON_" .. kind] or kind
	local suffix = rank and ROMAN[rank]
	return suffix and (base .. " " .. suffix) or base
end

-- Expected effective Deadly Poison stacks (max 5, 3s tick interval, 12s duration) over `duration` seconds.
-- Accounts for the 3s delay until the first tick, end-of-fight tick clipping, and 12s drop risk on longer fights.
local function DeadlyAverageStacks(procRate, duration)
	if procRate <= 0 or duration <= 3 then return 0 end
	local steps = 16
	local window = duration - 3
	local ds = window / steps
	local totalStackTicks = 0
	for i = 1, steps do
		local s = (i - 0.5) * ds
		local probS = procRate * math.exp(-procRate * s) * ds
		local nTicks = math.floor((duration - s) / 3)
		local tickSum = 0
		for k = 1, nTicks do
			local lam = procRate * (3 * k)
			local eLam = math.exp(-lam)
			local term, cdf, extra = eLam, eLam, 0
			for j = 1, 4 do
				extra = extra + (1 - cdf)
				term = term * lam / j
				cdf = cdf + term
			end
			tickSum = tickSum + 1 + extra
		end
		totalStackTicks = totalStackTicks + probS * tickSum
	end
	local dropScale = math.max(0, (duration - 12) / duration)
	local dropPenalty = 1 / (1 + 3.5 * dropScale * math.exp(-procRate * 12))
	return (totalStackTicks / (duration / 3)) * dropPenalty
end

-- Shared poison proc DPS calculation (used by both BuffAdvisor and DPSSim).
-- When `includeAbilities` is false, models pure steady-state autoattacks (for /fp dps simulator).
function Advisor.PoisonProcDPS(mhInfo, ohInfo, mhSpeed, ohSpeed, ap, natureCrit, talents, context, includeAbilities, extra)
	if not (mhSpeed and mhSpeed > 0) then return 0 end
	talents = talents or {}
	extra = extra or {}
	local vileRank = math.min(5, talents[ROGUE_TALENTS.VILE_POISONS] or 0)
	local impRank = math.min(5, talents[ROGUE_TALENTS.IMP_POISONS] or 0)
	local hasShank = H.IsKnownSpell(ROGUE_SPELLS.SHANK[1]) or H.IsKnownSpell(ROGUE_SPELLS.SHANK[2])
	local hasVenom = (talents[ROGUE_TALENTS.VENOM] or 0) > 0 and hasShank
	local flashRank = math.min(5, talents[ROGUE_TALENTS.FLASH_OF_STEEL] or 0)
	local shankCD = 10 - 0.4 * flashRank
	local venomUptime = (includeAbilities and hasVenom) and math.min(1, 6 / shankCD) or 0
	local dmgMult = (1 + 0.04 * vileRank) * (1 + 0.30 * venomUptime)
	local chanceAdd = 0.02 * impRank + 0.20 * venomUptime
	local critMult = 1 + 0.5 * math.min(1, math.max(0, natureCrit or 0))
	local fightDuration = (includeAbilities and context == "solo") and 12 or 60

	local mhHits, ohHits
	if includeAbilities then
		local hitBonus = 0.01 * math.min(3, talents[ROGUE_TALENTS.PRECISION] or 0)
		local hasOH = ohSpeed and ohSpeed > 0
		local mhLand = math.min(0.95, (hasOH and 0.80 or 0.92) + hitBonus)
		local ohLand = math.min(0.92, 0.72 + hitBonus)
		local sndMult = 1
		if context == "group" then
			local sndID = H.HighestKnown(ROGUE_SPELLS.SLICE_AND_DICE)
			if sndID then sndMult = 1 + (ROGUE_SPELLS.SND_HASTE[sndID] or 0.20) * 0.80 end
		end
		mhHits = (mhLand / mhSpeed) * sndMult
		ohHits = hasOH and ((ohLand / ohSpeed) * sndMult) or 0
		if extra.hasMutilate and extra.dualDaggers then
			mhHits = mhHits + 0.16
			ohHits = ohHits + 0.16
		elseif extra.tree == 3 and H.IsKnownSpell(ROGUE_SPELLS.HEMORRHAGE[1]) then
			mhHits = mhHits + 0.24
		else
			mhHits = mhHits + 0.20
		end
		if hasOH and hasShank then
			ohHits = ohHits + (1 / shankCD)
		end
		local hackRank = math.min(5, talents[ROGUE_TALENTS.HACK_AND_SLASH] or 0)
		if hackRank > 0 and (EXTRA_HIT_SUBCLASSES[extra.mainSubClass] or EXTRA_HIT_SUBCLASSES[extra.offSubClass]) then
			local extraChance = 0.01 * hackRank
			mhHits = mhHits + extraChance * (mhHits + ohHits)
		end
	else
		mhHits = 1 / mhSpeed
		ohHits = (ohSpeed and ohSpeed > 0) and (1 / ohSpeed) or 0
	end

	local totalDPS = 0
	local deadlyRate, deadlyRankInfo = 0, nil
	local function ApplyHand(info, hits)
		if not info or hits <= 0 then return end
		if info.kind == "instant" then
			local chance = math.min(1, info.chance + chanceAdd)
			local hit = (info.value + info.apCoeff * ap) * dmgMult * critMult
			totalDPS = totalDPS + hits * chance * hit
		elseif info.kind == "deadly" then
			local chance = math.min(1, info.chance + chanceAdd)
			deadlyRate = deadlyRate + hits * chance
			if not deadlyRankInfo or info.rank > deadlyRankInfo.rank then
				deadlyRankInfo = info
			end
		end
	end
	ApplyHand(mhInfo, mhHits)
	ApplyHand(ohInfo, ohHits)

	local deadlyUptime = 0
	if deadlyRankInfo and deadlyRate > 0 then
		local avgStacks = DeadlyAverageStacks(deadlyRate, fightDuration)
		local perTick = (deadlyRankInfo.value + deadlyRankInfo.apCoeff * ap) * dmgMult
		totalDPS = totalDPS + (avgStacks * perTick / 3)
		deadlyUptime = 1 - math.exp(-deadlyRate * fightDuration)
	end

	-- Mutilate (+50% damage against poisoned targets in hotfix 114623) strongly rewards keeping a poison debuff up.
	if includeAbilities and extra.hasMutilate and extra.dualDaggers then
		local debuffUptime = deadlyUptime
		if debuffUptime == 0 and ((mhInfo and mhInfo.kind == "wound") or (ohInfo and ohInfo.kind == "wound")) then
			local rate = ((mhInfo and mhInfo.kind == "wound") and mhHits or 0)
				+ ((ohInfo and ohInfo.kind == "wound") and ohHits or 0)
			debuffUptime = 1 - math.exp(-rate * math.min(1, 0.30 + chanceAdd) * fightDuration)
		end
		if debuffUptime > 0 and extra.mutilateBonusDPS and extra.mutilateBonusDPS > 0 then
			totalDPS = totalDPS + extra.mutilateBonusDPS * debuffUptime
		end
	end
	return totalDPS, deadlyUptime
end

-- Highest usable rank of a poison kind: bags/equipped -> learned recipe -> level-appropriate (excluding book rank V).
local function BestPoisonRank(kind, state)
	local group = poisonGroupByKind[kind]
	if not group then return nil end
	local activeMH = state.mainEnchant and poisonsByEnchant[state.mainEnchant]
	local activeOH = state.offEnchant and poisonsByEnchant[state.offEnchant]
	local bagRank, knownRank, levelRank
	for rank = #group.items, 1, -1 do
		local itemID = group.items[rank]
		local active = (activeMH and activeMH.kind == kind and activeMH.rank == rank)
			or (activeOH and activeOH.kind == kind and activeOH.rank == rank)
		local usableLevel = group.reqLevels[rank] <= state.level
		if not bagRank and (active or (usableLevel and ItemCount(itemID) > 0)) then
			bagRank = rank
		end
		if not knownRank and usableLevel and H.IsKnownSpell(group.craftSpells[rank]) then
			knownRank = rank
		end
		if not levelRank and usableLevel and rank ~= group.bookRank then
			levelRank = rank
		end
	end
	local chosen = bagRank or knownRank
	if not chosen and (H.IsKnownSpell(ROGUE_SPELLS.POISONS_SKILL) or state.level >= group.reqLevels[1]) then
		chosen = levelRank
	end
	if not chosen then return nil end
	local info = poisonsByItem[group.items[chosen]]
	return {
		kind = kind, rank = chosen, info = info, itemID = info.itemID,
		inBags = ItemCount(info.itemID) > 0,
	}
end

function Advisor.EvaluateRogue(state)
	local groups = {}
	local activeMH = state.mainEnchant and poisonsByEnchant[state.mainEnchant]
	local activeOH = state.offEnchant and poisonsByEnchant[state.offEnchant]
	local hasMutilate = H.HighestKnown(ROGUE_SPELLS.MUTILATE) ~= nil
	local dualDaggers = state.hasWeapon and state.hasOffWeapon and state.mainSubClass == 15 and state.offSubClass == 15
	local mutilateBonusDPS = 0
	if hasMutilate and dualDaggers and state.avgDamage then
		-- 0.16 casts/s * 50% poisoned bonus * both daggers average damage * armor * crit.
		local pairDmg = state.avgDamage + (state.offAvgDamage or state.avgDamage * 0.5)
		mutilateBonusDPS = 0.16 * 0.50 * pairDmg * (1 + state.crit) * state.armorFactor
	end
	local extra = {
		tree = state.tree, hasMutilate = hasMutilate, dualDaggers = dualDaggers,
		mainSubClass = state.mainSubClass, offSubClass = state.offSubClass,
		mutilateBonusDPS = mutilateBonusDPS,
	}

	-- 1. Poison combinations (MH + OH when dual-wielding, or MH alone).
	local instant = BestPoisonRank("instant", state)
	local deadly = BestPoisonRank("deadly", state)
	local wound = BestPoisonRank("wound", state)
	local combos = {}
	local function AddCombo(key, mhPick, ohPick, tieOrder, noteMetric)
		local dps = 0
		if state.hasWeapon then
			dps = Advisor.PoisonProcDPS(
				mhPick and mhPick.info or nil,
				state.hasOffWeapon and ohPick and ohPick.info or nil,
				state.speed, state.hasOffWeapon and state.offSpeed or nil,
				state.ap, state.spellCrit[4], state.talents, state.context, true, extra
			)
		end
		local label
		if state.hasOffWeapon and ohPick then
			label = L.BUFFADV_POISON_PAIR:format(
				PoisonShortLabel(mhPick.kind, mhPick.rank),
				PoisonShortLabel(ohPick.kind, ohPick.rank)
			)
		else
			label = PoisonShortLabel(mhPick.kind, mhPick.rank)
		end
		local _, icon = ItemNameAndIcon(mhPick.itemID)
		if not icon then
			_, icon = H.SpellLabel(mhPick.info.castSpellID)
		end
		local isActive = activeMH ~= nil and activeMH.kind == mhPick.kind
			and (not state.hasOffWeapon or (activeOH ~= nil and activeOH.kind == (ohPick and ohPick.kind)))
		combos[#combos + 1] = {
			key = key, name = label, icon = icon, active = isActive,
			mhKind = mhPick.kind, ohKind = state.hasOffWeapon and ohPick and ohPick.kind or nil,
			mhItemID = mhPick.itemID, ohItemID = state.hasOffWeapon and ohPick and ohPick.itemID or nil,
			mhRank = mhPick.rank, ohRank = state.hasOffWeapon and ohPick and ohPick.rank or nil,
			score = dps, dps = dps,
			metric = not state.hasWeapon and L.BUFFADV_NO_WEAPON or noteMetric or L.BUFFADV_METRIC_DPS:format(dps),
			tieOrder = tieOrder,
		}
	end

	if state.hasOffWeapon then
		if instant and deadly then
			AddCombo("instant_deadly", instant, deadly, 1)
			AddCombo("deadly_instant", deadly, instant, 2)
		end
		if instant then
			AddCombo("instant_instant", instant, instant, 3)
		end
		if deadly then
			AddCombo("deadly_deadly", deadly, deadly, 4)
		end
		if wound and (not instant or not deadly) then
			local other = instant or deadly or wound
			AddCombo(other.kind .. "_wound", other, wound, 5, other == wound and L.BUFFADV_HEAL_REDUCE_NOTE or nil)
		end
	else
		if instant then AddCombo("instant", instant, nil, 1) end
		if deadly then AddCombo("deadly", deadly, nil, 2) end
		if wound then AddCombo("wound", wound, nil, 3, L.BUFFADV_HEAL_REDUCE_NOTE) end
	end
	if #combos > 0 then
		groups[#groups + 1] = {
			id = "poisonCombos",
			title = state.hasOffWeapon and L.BUFFADV_GROUP_POISONS_DW or L.BUFFADV_GROUP_POISONS_1H,
			entries = H.SortEntries(combos),
			reliable = state.hasWeapon,
		}
	end

	-- 2. Slice and Dice combat buff DPS gain.
	local sndID = H.HighestKnown(ROGUE_SPELLS.SLICE_AND_DICE)
	if sndID then
		local sndHaste = ROGUE_SPELLS.SND_HASTE[sndID] or 0.20
		local activeSnD = H.HasAnyAura(state.activeIDs, state.activeNames, ROGUE_SPELLS.SLICE_AND_DICE)
		local dps = 0
		if state.hasWeapon then
			local white = state.avgDamage / state.speed
			if state.hasOffWeapon and state.offAvgDamage and state.offAvgDamage > 0 then
				white = white + state.offAvgDamage / state.offSpeed
			end
			if activeSnD then white = white / (1 + sndHaste) end
			local poisonBase = combos[1] and combos[1].dps or 0
			dps = (white * (1 + state.crit) * state.armorFactor + poisonBase * 0.55) * sndHaste
		end
		local name, icon = H.SpellLabel(sndID)
		groups[#groups + 1] = {
			id = "rogueCombat", title = L.BUFFADV_GROUP_COMBAT_BUFFS, reliable = state.hasWeapon,
			entries = { {
				key = "sliceAndDice", spellID = sndID, name = name, icon = icon,
				families = H.FamilyNames(ROGUE_SPELLS.SLICE_AND_DICE),
				active = activeSnD, score = dps, dps = dps,
				metric = state.hasWeapon and L.BUFFADV_METRIC_DPS_HASTE:format(dps, math.floor(sndHaste * 100 + 0.5)) or L.BUFFADV_NO_WEAPON,
				tieOrder = 1,
			} },
		}
	end

	return { class = "ROGUE", specName = state.specName, context = state.context, groups = groups }
end

function Advisor.BestRoguePoison(hand, armorPct, contextMode, requireReliable)
	local best = Advisor.Best("poisonCombos", armorPct, contextMode, requireReliable)
	if not best then return nil end
	local isOff = hand == "OffHand" or hand == INVSLOT_OFFHAND
	local kind = isOff and best.ohKind or best.mhKind
	if not kind then return nil end
	local itemID = isOff and best.ohItemID or best.mhItemID
	local rank = isOff and best.ohRank or best.mhRank
	return { kind = kind, itemID = itemID, rank = rank, combo = best }
end

local function WarriorOffHandFactor(state)
	local dwSpec = math.min(5, state.talents[WARRIOR_TALENTS.DUAL_WIELD_SPEC] or 0)
	return 0.5 * (1 + 0.05 * dwSpec)
end

-- Neutral Warrior melee DPS baseline (de-biased for active Defensive/Berserker stance and active stones).
local function WarriorBaseline(state)
	if not state.hasWeapon then return 0, state.crit, 0 end
	local mhStone = state.mainEnchant and stonesByEnchant[state.mainEnchant]
	local ohStone = state.offEnchant and stonesByEnchant[state.offEnchant]
	local baseCrit = state.crit
	if state.activeStance == WARRIOR_STANCES.BERSERKER then
		baseCrit = math.max(0, baseCrit - 0.03)
	end
	if mhStone and mhStone.crit then baseCrit = math.max(0, baseCrit - mhStone.crit) end
	if ohStone and ohStone.crit then baseCrit = math.max(0, baseCrit - ohStone.crit) end

	local stanceDmgDiv = state.activeStance == WARRIOR_STANCES.DEFENSIVE and 0.90 or 1.0
	local ohFactor = WarriorOffHandFactor(state)
	local mhAvg = math.max(1, state.avgDamage / stanceDmgDiv - (mhStone and mhStone.dmg or 0))
	local white = mhAvg / state.speed
	if state.hasOffWeapon and state.offAvgDamage and state.offAvgDamage > 0 then
		local ohAvg = math.max(1, state.offAvgDamage / stanceDmgDiv - (ohStone and (ohStone.dmg * ohFactor) or 0))
		white = white + ohAvg / state.offSpeed
	end
	local physBase = white * state.armorFactor
	return physBase, baseCrit, mhAvg
end

-- Relative DPS multiplier from crit chance including Flurry (12319) and Deep Wounds (12834).
local function WarriorCritFactor(crit, state)
	local c = math.min(0.95, math.max(0, crit))
	local flurryRank = math.min(3, state.talents[WARRIOR_TALENTS.FLURRY] or 0)
	local flurryUptime = flurryRank > 0 and (1 - (1 - c) ^ 3) or 0
	local hasteMult = 1 + 0.10 * flurryRank * flurryUptime
	local dwRank = math.min(3, state.talents[WARRIOR_TALENTS.DEEP_WOUNDS] or 0)
	local dwBonus = dwRank > 0 and (c * 0.10 * dwRank) or 0
	return (1 + c + dwBonus) * hasteMult
end

local function HighestStoneFor(kind, state)
	local bagPick, levelPick
	for _, stone in ipairs(STONE_LIST) do
		if stone.kind == kind then
			local active = state.mainEnchant == stone.enchantID or state.offEnchant == stone.enchantID
			local usableLevel = stone.reqLevel <= state.level
			if active or (usableLevel and ItemCount(stone.itemID) > 0) then
				if not bagPick or stone.rank > bagPick.rank then bagPick = stone end
			end
			if usableLevel and not stone.situational then
				if not levelPick or stone.rank > levelPick.rank then levelPick = stone end
			end
		end
	end
	return bagPick or levelPick
end

local function StoneEligibleHands(stone, state)
	local mhOk, ohOk = false, false
	if state.hasWeapon then
		mhOk = (stone.bladed and BLADED_SUBCLASSES[state.mainSubClass])
			or (stone.blunt and BLUNT_SUBCLASSES[state.mainSubClass]) or false
	end
	if state.hasOffWeapon then
		ohOk = (stone.bladed and BLADED_SUBCLASSES[state.offSubClass])
			or (stone.blunt and BLUNT_SUBCLASSES[state.offSubClass]) or false
	end
	return mhOk, ohOk
end

function Advisor.EvaluateWarrior(state)
	local w = state.weights
	local isArms, isProt = state.tree == 1, state.tree == 3
	local physBase, baseCrit = WarriorBaseline(state)
	local baseFactor = WarriorCritFactor(baseCrit, state)
	local neutralDPS = physBase * baseFactor
	local groups = {}

	-- 1. Stances: Berserker (+3% crit, +10% dmg taken) vs Battle (neutral, Overpower) vs Defensive (-10% dmg, -10% taken, +80% threat).
	local stances = {}
	if H.IsKnownSpell(WARRIOR_STANCES.BATTLE) then
		local opKnown = H.HighestKnown(WARRIOR_SPELLS.overpower) ~= nil
		local bloodthrill = math.min(2, state.talents[WARRIOR_TALENTS.BLOODTHRILL] or 0)
		local impOP = math.min(2, state.talents[WARRIOR_TALENTS.IMP_OVERPOWER] or 0)
		local opBonus = (state.hasWeapon and opKnown and isArms)
			and (neutralDPS * (0.012 + 0.015 * bloodthrill + 0.006 * impOP)) or 0
		local name, icon = H.SpellLabel(WARRIOR_STANCES.BATTLE)
		stances[#stances + 1] = {
			key = "battle", spellID = WARRIOR_STANCES.BATTLE, name = name, icon = icon,
			families = H.FamilyNames({ WARRIOR_STANCES.BATTLE }),
			active = state.activeStance == WARRIOR_STANCES.BATTLE,
			score = isProt and (neutralDPS * 0.2) or (neutralDPS + opBonus),
			dps = opBonus,
			metric = opBonus > 0.05 and L.BUFFADV_METRIC_DPS_OP:format(opBonus) or L.BUFFADV_STANCE_BALANCED,
			tieOrder = 2,
		}
	end
	if H.IsKnownSpell(WARRIOR_STANCES.BERSERKER) then
		local zerkFactor = WarriorCritFactor(baseCrit + 0.03, state)
		local critGain = physBase * (zerkFactor - baseFactor)
		local hasWW = H.IsKnownSpell(WARRIOR_SPELLS.whirlwind[1])
		local impWW = math.min(2, state.talents[WARRIOR_TALENTS.IMP_WHIRLWIND] or 0)
		local wwBonus = (state.hasWeapon and hasWW) and (neutralDPS * (0.035 + 0.015 * impWW)) or 0
		local soloPenalty = (state.context == "solo" and not hasWW) and (neutralDPS * 0.025) or 0
		local deltaDPS = critGain + wwBonus
		local score = isProt and (neutralDPS * 0.1) or (neutralDPS + deltaDPS - soloPenalty)
		local name, icon = H.SpellLabel(WARRIOR_STANCES.BERSERKER)
		stances[#stances + 1] = {
			key = "berserker", spellID = WARRIOR_STANCES.BERSERKER, name = name, icon = icon,
			families = H.FamilyNames({ WARRIOR_STANCES.BERSERKER }),
			active = state.activeStance == WARRIOR_STANCES.BERSERKER,
			score = score, dps = deltaDPS,
			metric = state.hasWeapon and L.BUFFADV_METRIC_DPS_CRIT:format(deltaDPS) or L.BUFFADV_STANCE_BERSERKER,
			tieOrder = isProt and 3 or 1,
		}
	end
	if H.IsKnownSpell(WARRIOR_STANCES.DEFENSIVE) then
		local defRank = math.min(3, state.talents[WARRIOR_TALENTS.DEFIANCE] or 0)
		local threatPct = 80
		if defRank > 0 and state.hasShield then
			threatPct = math.floor((1.80 * (1 + DEFIANCE_BONUS[defRank]) - 1) * 100 + 0.5)
		end
		local dpsDelta = -neutralDPS * 0.10
		local tankScore = isProt and (neutralDPS + 500 + threatPct) or (neutralDPS * 0.90)
		local name, icon = H.SpellLabel(WARRIOR_STANCES.DEFENSIVE)
		stances[#stances + 1] = {
			key = "defensive", spellID = WARRIOR_STANCES.DEFENSIVE, name = name, icon = icon,
			families = H.FamilyNames({ WARRIOR_STANCES.DEFENSIVE }),
			active = state.activeStance == WARRIOR_STANCES.DEFENSIVE,
			score = tankScore, dps = dpsDelta,
			metric = L.BUFFADV_METRIC_DEF_STANCE:format(threatPct),
			tieOrder = isProt and 1 or 3,
		}
	end
	if #stances > 0 then
		groups[#groups + 1] = {
			id = "stances", title = L.BUFFADV_GROUP_STANCES,
			entries = H.SortEntries(stances), reliable = state.hasWeapon or isProt,
		}
	end

	-- 2. Shouts: Battle Shout (+9..139 AP) vs Demoralizing Shout (-49..-196 enemy AP).
	local shouts = {}
	local bsID = H.HighestKnown(WARRIOR_SPELLS.battleShout)
	if bsID then
		local ap = WARRIOR_SPELLS.battleShoutAP[bsID] or 9
		local score = ap * (w.AP or 0.9)
		local name, icon = H.SpellLabel(bsID)
		shouts[#shouts + 1] = {
			key = "battleShout", spellID = bsID, name = name, icon = icon,
			families = H.FamilyNames(WARRIOR_SPELLS.battleShout),
			active = H.HasAnyAura(state.activeIDs, state.activeNames, WARRIOR_SPELLS.battleShout),
			score = score, metric = L.BUFFADV_METRIC_EP_AP:format(score, ap), tieOrder = 1,
		}
	end
	local demoID = H.HighestKnown(WARRIOR_SPELLS.demoShout)
	if demoID then
		local apRed = WARRIOR_SPELLS.demoShoutAP[demoID] or 49
		local score = isProt and (apRed * 0.55) or (state.context == "solo" and apRed * 0.25 or apRed * 0.05)
		local name, icon = H.SpellLabel(demoID)
		shouts[#shouts + 1] = {
			key = "demoShout", spellID = demoID, name = name, icon = icon,
			families = H.FamilyNames(WARRIOR_SPELLS.demoShout),
			active = false, score = score,
			metric = L.BUFFADV_METRIC_ENEMY_AP:format(apRed), tieOrder = 2,
		}
	end
	if #shouts > 0 then
		groups[#groups + 1] = {
			id = "shouts", title = L.BUFFADV_GROUP_SHOUTS,
			entries = H.SortEntries(shouts), reliable = true,
		}
	end

	-- 3. Weapon buff options (Sharpening Stones / Weightstones / Elemental / Consecrated).
	local stones = {}
	local ohFactor = WarriorOffHandFactor(state)
	local function AddStone(stone, tieOrder)
		if not stone then return end
		local mhOk, ohOk = StoneEligibleHands(stone, state)
		if not mhOk and not ohOk then return end
		local dps = 0
		if state.hasWeapon then
			if stone.dmg then
				local raw = (mhOk and stone.dmg / state.speed or 0)
					+ ((ohOk and state.offSpeed) and (stone.dmg * ohFactor / state.offSpeed) or 0)
				dps = raw * baseFactor * state.armorFactor
			elseif stone.crit then
				local hands = (mhOk and 1 or 0) + (ohOk and 1 or 0)
				local factor = WarriorCritFactor(baseCrit + stone.crit * hands, state)
				dps = physBase * (factor - baseFactor)
			elseif stone.undeadAP then
				local hands = (mhOk and 1 or 0) + (ohOk and 1 or 0)
				dps = (stone.undeadAP * hands / 14) * baseFactor * state.armorFactor
			end
		end
		local name, icon = ItemNameAndIcon(stone.itemID, L["BUFFADV_STONE_" .. stone.kind])
		local active = state.mainEnchant == stone.enchantID or state.offEnchant == stone.enchantID
		local metric = stone.situational and L.BUFFADV_METRIC_DPS_UNDEAD:format(dps) or L.BUFFADV_METRIC_DPS:format(dps)
		stones[#stones + 1] = {
			key = stone.kind, itemID = stone.itemID, enchantID = stone.enchantID,
			name = name, icon = icon, active = active,
			mhEligible = mhOk, ohEligible = ohOk,
			score = stone.situational and (dps * 0.25) or dps, dps = dps,
			metric = metric, tieOrder = tieOrder,
		}
	end
	if state.hasWeapon then
		AddStone(HighestStoneFor("elemental", state), 1)
		AddStone(HighestStoneFor("sharpening", state), 2)
		AddStone(HighestStoneFor("weightstone", state), 3)
		AddStone(HighestStoneFor("consecrated", state), 4)
	end
	if #stones > 0 then
		groups[#groups + 1] = {
			id = "weaponStones", title = L.BUFFADV_GROUP_WEAPON_STONES,
			entries = H.SortEntries(stones), reliable = state.hasWeapon,
		}
	end

	return {
		class = "WARRIOR", specName = state.specName, context = state.context, groups = groups,
		hasWeapon = state.hasWeapon, hasOffWeapon = state.hasOffWeapon,
		mainSubClass = state.mainSubClass, offSubClass = state.offSubClass,
	}
end

-- Shift-only tooltip lines for Rogue poison items and Warrior weapon stones.
function Advisor.IsTooltipItem(itemID)
	itemID = ns.Number(itemID)
	if not itemID then return false end
	local _, class = UnitClass("player")
	if class == "ROGUE" then
		return poisonsByItem[itemID] ~= nil
	elseif class == "WARRIOR" then
		return stonesByItem[itemID] ~= nil
	end
	return false
end

function Advisor.TooltipItemLines(itemID)
	itemID = ns.Number(itemID)
	if not itemID then return nil end
	local _, class = UnitClass("player")
	if class ~= "ROGUE" and class ~= "WARRIOR" then return nil end
	local gold = NORMAL_FONT_COLOR and { NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b } or { 1, 0.82, 0 }
	local green = { 0.45, 0.95, 0.55 }
	local white = { 1, 1, 1 }

	if class == "ROGUE" and poisonsByItem[itemID] then
		local poison = poisonsByItem[itemID]
		local best = Advisor.Best("poisonCombos", nil, nil, true)
		if not best then return nil end
		local lines = { { left = L.TOOLTIP_BUFFADV_POISON_HEADER, lc = gold } }
		lines[#lines + 1] = { left = L.TOOLTIP_BUFFADV_BEST:format(best.name), right = best.metric, lc = green, rc = green }
		local hands
		if best.mhKind == poison.kind and best.ohKind == poison.kind then
			hands = L.TOOLTIP_BUFFADV_HAND_BOTH
		elseif best.mhKind == poison.kind then
			hands = L.TOOLTIP_BUFFADV_HAND_MH
		elseif best.ohKind == poison.kind then
			hands = L.TOOLTIP_BUFFADV_HAND_OH
		end
		if hands then
			lines[#lines + 1] = { left = L.TOOLTIP_BUFFADV_RECOMMENDED_FOR:format(hands), lc = white }
		end
		return lines
	elseif class == "WARRIOR" and stonesByItem[itemID] then
		local stone = stonesByItem[itemID]
		local result = Advisor.EvaluateConfigured()
		if not result then return nil end
		local lines = { { left = L.TOOLTIP_BUFFADV_STONE_HEADER, lc = gold } }
		local mhOk, ohOk = StoneEligibleHands(stone, result)
		if not mhOk and not ohOk then
			lines[#lines + 1] = { left = L.TOOLTIP_BUFFADV_STONE_INCOMPATIBLE, lc = { 0.8, 0.5, 0.5 } }
			return lines
		end
		local group
		for _, g in ipairs(result.groups) do
			if g.id == "weaponStones" then group = g break end
		end
		local match, bestForHand
		if group then
			for _, entry in ipairs(group.entries) do
				local sameHand = (mhOk and entry.mhEligible) or (ohOk and entry.ohEligible)
				if sameHand and not bestForHand then bestForHand = entry end
				if entry.itemID == stone.itemID then match = entry end
			end
		end
		if match then
			local isBest = match == bestForHand
			local tag = isBest and (" " .. L.TOOLTIP_BUFFADV_BEST_TAG) or ""
			lines[#lines + 1] = {
				left = match.name .. tag, right = match.metric,
				lc = isBest and green or white, rc = isBest and green or white,
			}
		elseif bestForHand then
			lines[#lines + 1] = {
				left = L.TOOLTIP_BUFFADV_BEST:format(bestForHand.name), right = bestForHand.metric,
				lc = green, rc = green,
			}
		end
		return lines
	end
end
