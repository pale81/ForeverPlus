-- Items: weighted item value, usability and upgrade states.
local _, ns = ...
local L = ns.L
local Items = ns:GetModule("Items")
local P = ns.ItemsPrivate
local ARMOR, ARMOR_TYPE, GetWeights, IGNORED_WEAPONS = P.ARMOR, P.ARMOR_TYPE, P.GetWeights, P.IGNORED_WEAPONS
local IsRed, PlayerClass, RATING_STATS, RatingPercent = P.IsRed, P.PlayerClass, P.RATING_STATS, P.RatingPercent
local SHARED_WEIGHT, StatName, equippedCache, linkUpgradeCache = P.SHARED_WEIGHT, P.StatName, P.equippedCache, P.linkUpgradeCache
local scoreCache, upgradeCache = P.scoreCache, P.upgradeCache

-- Weighted value of an item; weapon DPS counts per slot (melee/ranged).
-- Weapon DPS from the tooltip line, for clients whose item stats lack it.
local DPS_PATTERN = type(DPS_TEMPLATE) == "string" and "^" .. DPS_TEMPLATE:gsub("[%(%)%.%%%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%%%%%%.1f", "([%%d%%.,]+)") .. "$"

local equipPattern = ns.FormatToPattern(L.ITEMS_EQUIP_EFFECT, true).pattern
local attackPowerPattern = ns.FormatToPattern(L.ITEMS_EFFECT_AP, true).pattern
local attackPowerLongPattern = ns.FormatToPattern(L.ITEMS_EFFECT_AP_LONG, true).pattern
local humanoidPowerPattern = ns.FormatToPattern(L.ITEMS_EFFECT_AP_HUMANOID, true).pattern
local equipLineType = Enum.TooltipDataLineType.ItemSpellTriggerOnEquip
-- "Chance on hit" effects count at the weapon's procs per minute from Data/ProcRates.lua (WoWSims
-- Forever), otherwise at the median of the rates measured on Forever.
-- 14 attack power add 1 damage per second, so a point of extra damage per second is worth 14 AP.
local PROC = { apPerDPS = 14 }

-- Procs per minute of the item and the kind of source (0 = default, see Data/ProcRates.lua).
function PROC.Rate(link)
	local entry = ns.ProcRates and ns.ProcRates[C_Item.GetItemInfoInstant(link)]
	if entry then
		return entry[1], entry[2]
	end
	return ns.ProcRateDefault or 1, 0
end
local TooltipStats
do
	local procPattern = ns.FormatToPattern(L.ITEMS_PROC_EFFECT, true).pattern
	local procLineType = Enum.TooltipDataLineType.ItemSpellTriggerOnProc
	-- Instant attacks that add the weapon's own hit: a slower weapon of the same DPS hits harder.
	-- Uses per minute are rotation estimates; `swing` attacks also scale attack power with the weapon
	-- speed, the others use the normalized speed (WoWSims Forever). Only spells the player knows count.
	local BACKSTAB = { 53, 2589, 2590, 2591, 8721, 11279, 11280, 11281, 25300 }
	local OVERPOWER = { 7384, 7887, 11584, 11585, perMinute = 1 }
	local AIMED_SHOT = { 19434, 20900, 20901, 20902, 20903, 20904, perMinute = 6, ranged = true }
	local MULTI_SHOT = { 2643, perMinute = 6, ranged = true }
	local HUNTER = { AIMED_SHOT, MULTI_SHOT }
	local ABILITIES = {
		WARRIOR = {
			{ { 12294, 21551, 21552, 21553, perMinute = 10 }, { 1680, perMinute = 6 },
				{ 1240193, 1464, 8820, 11604, 11605, perMinute = 4, swing = true }, OVERPOWER },
			{ { 1680, perMinute = 6 }, OVERPOWER },
		},
		-- Stormstrike's hit also brings the main hand's Windfury or Flametongue (DPS simulator values).
		SHAMAN = { nil, { { 17364, perMinute = 3, imbue = true } } },
		-- Seal of Command: 7 procs per minute, each 70% of a weapon swing.
		PALADIN = { nil, nil, { { 20375, 20915, 20918, 20919, 20920, perMinute = 4.9, swing = true } } },
		ROGUE = {
			{ { 399956, 1241582, 1241584, unpack(BACKSTAB) } },
			{ { 1752, 1757, 1758, 1759, 1760, 8621, 11293, 11294 } },
			{ { 16511, unpack(BACKSTAB) } },
		},
		HUNTER = { HUNTER, HUNTER, HUNTER },
	}
	-- Instant Poison gains damage from extra swings. Deadly Poison mostly keeps its stacks up.
	local poisons = ns.WeaponBuffData
	-- Weapon skill names on items and the weapon subclasses they raise (checked: Edgemaster's Handguards,
	-- Aged Core Leather Gloves). Each point lowers miss and dodge by 0.1% each (Classic and Forever).
	local SKILL_SUBCLASS = { [L.ITEMS_SKILL_AXES:lower()] = 0, [L.ITEMS_SKILL_SWORDS:lower()] = 7,
		[L.ITEMS_SKILL_DAGGERS:lower()] = 15 }
	local SKILL_HIT = 0.2
	for _, trees in pairs(ABILITIES) do
		for _, tree in pairs(trees) do
			for _, ability in ipairs(tree) do
				ability.perMinute = ability.perMinute or 10
			end
		end
	end

	-- Average damage of a "Chance on hit" effect text ("… 155 to 197 Fire damage"), 0 without damage.
	function Items.ProcDamage(effect)
		local text = effect:lower()
		local low, high = text:match(L.ITEMS_PROC_DAMAGE_RANGE)
		if low then
			return (tonumber(low) + tonumber(high)) / 2
		end
		return tonumber(text:match(L.ITEMS_PROC_DAMAGE)) or 0
	end

	-- Extra attacks granted by an effect text ("Grants 2 extra attacks"), 0 without.
	function Items.ExtraAttacks(effect)
		local count = effect:lower():match(L.ITEMS_EXTRA_ATTACK)
		return count and (tonumber(count) or 1) or 0
	end

	-- Attack speed increase in percent and its duration in seconds, nil without.
	function Items.ProcHaste(effect)
		local text = effect:lower()
		local percent = tonumber(text:match(L.ITEMS_PROC_HASTE))
		local duration = tonumber(text:match(L.ITEMS_PROC_DURATION))
		if percent and duration then
			return percent, duration
		end
	end

	local function Readable(value)
		return type(value) == "number" and not ns.Secret(value) and value or 0
	end

	local function AttackPower(ranged)
		local base, plus, minus = (ranged and UnitRangedAttackPower or UnitAttackPower)("player")
		return math.max(0, Readable(base) + Readable(plus) + Readable(minus))
	end

	-- Temporary enchant (imbue, poison) on a hand, 0 without or while unreadable.
	local function HandEnchant(slot)
		local list = Enum.WeaponSlot and C_Item.GetWeaponEnchantInfo and C_Item.GetWeaponEnchantInfo(slot)
		if type(list) ~= "table" or ns.Secret(list) then
			return 0
		end
		local fallback
		for _, enchant in pairs(list) do
			if not ns.Secret(enchant) and type(enchant) == "table" and not ns.Secret(enchant.hasEnchant)
				and enchant.hasEnchant and not ns.Secret(enchant.enchantID) then
				local id = tonumber(enchant.enchantID)
				if poisons.instantPoison[id] or (ns.WeaponImbues and ns.WeaponImbues[id]) then return id end
				fallback = fallback or id
			end
		end
		return fallback or 0
	end

	-- Both hands' temporary enchants, part of the rating's cache key.
	function PROC.Enchants()
		if not Enum.WeaponSlot then
			return 0, 0
		end
		return HandEnchant(Enum.WeaponSlot.MainHand), HandEnchant(Enum.WeaponSlot.OffHand)
	end

	-- Weapon subclass held in a hand, nil without a weapon.
	local function HandSubclass(slot)
		local link = GetInventoryItemLink("player", slot)
		return link and not ns.Secret(link) and select(7, C_Item.GetItemInfoInstant(link)) or nil
	end

	-- Weapon skill bonus of an Equip line ("Daggers +5") counted for the weapons in hand, 0 otherwise.
	function Items.WeaponSkill(effect)
		local name, points = effect:lower():match(L.ITEMS_SKILL)
		local subclass = name and SKILL_SUBCLASS[name]
		if subclass and (HandSubclass(INVSLOT_MAINHAND) == subclass or HandSubclass(INVSLOT_OFFHAND) == subclass) then
			return tonumber(points)
		end
		return 0
	end

	local function MainHandDPS()
		local link = GetInventoryItemLink("player", INVSLOT_MAINHAND)
		local stats = link and not ns.Secret(link) and C_Item.GetItemStats(link)
		return stats and stats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT or 0
	end

	-- Normalized speed of the weapon type, the reference for the weapon speed rating.
	local function NormalSpeed(link, ranged)
		local _, _, _, equipLoc, _, _, subClassID = C_Item.GetItemInfoInstant(link)
		if ranged then
			return 2.8
		elseif equipLoc == "INVTYPE_2HWEAPON" then
			return 3.3
		elseif subClassID == Enum.ItemWeaponSubclass.Dagger then
			return 1.7
		end
		return 2.4
	end

	local function Known(ability)
		for _, spellID in ipairs(ability) do
			if IsPlayerSpell(spellID) then
				return true
			end
		end
	end

	-- Extra damage per second of weapon speed through the known instant attacks, compared with the
	-- weapon type's normalized speed.
	local function SpeedDPS(link, info, tree, ranged, offhand, ap)
		local normal = NormalSpeed(link, ranged)
		local speedGain = info.speed - normal
		local abilities = ABILITIES[PlayerClass()]
		local mainEnchant, offEnchant = PROC.Enchants()
		local dps = 0
		for _, ability in ipairs(not offhand and abilities and abilities[tree] or {}) do
			if (not ability.ranged) == (not ranged) and Known(ability) then
				local hit = info.dps + (ability.swing and ap / PROC.apPerDPS or 0)
				dps = dps + ability.perMinute / 60 * hit * speedGain
				local imbued = ability.imbue and ns.ImbueHitDamage
					and ns.ImbueHitDamage(mainEnchant, info.speed, info.dps, ap)
				if imbued then
					dps = dps + ability.perMinute / 60 * (imbued - ns.ImbueHitDamage(mainEnchant, normal, info.dps, ap))
				end
			end
		end
		local poison = poisons.instantPoison[offhand and offEnchant or mainEnchant]
		if poison and not ranged then
			dps = dps + poisons.instantChance * (poison + poisons.instantAP * ap) * (1 / info.speed - 1 / normal)
		end
		return dps
	end

	-- Rating of the effects the item stats leave out: "Chance on hit" damage, extra attacks and attack
	-- speed, the Equip chance of an extra attack, and the weapon speed. Returns proc and speed points.
	function PROC.WeaponExtras(link, info, w, tree, ranged, offhand)
		local apWeight = w[ranged and "RAP" or "AP"] or 0
		if apWeight <= 0 then
			return 0, 0
		end
		local ap = AttackPower(ranged)
		local perMinute = PROC.Rate(link)
		local perSecond = perMinute / 60
		local dps = info.procDamage * perSecond
		if info.speed and info.dps then
			dps = dps + perSecond * info.extraAttacks * (info.dps + ap / PROC.apPerDPS) * info.speed
		end
		if info.equipExtraChance > 0 then
			dps = dps + info.equipExtraChance / 100 * info.equipExtraAttacks * (MainHandDPS() + ap / PROC.apPerDPS)
		end
		local procPoints = apWeight * PROC.apPerDPS * dps
		if info.haste > 0 and not ranged then
			procPoints = procPoints + (w.HASTE or 0) * info.haste * math.min(1, perMinute * info.hasteDuration / 60)
		end
		local speedPoints = 0
		if info.speed and info.dps then
			speedPoints = apWeight * PROC.apPerDPS * SpeedDPS(link, info, tree, ranged, offhand, ap)
		end
		if info.weaponSkill > 0 and not ranged then
			procPoints = procPoints + (w.HIT or 0) * SKILL_HIT * info.weaponSkill
		end
		return procPoints, speedPoints
	end

	function TooltipStats(link, readDPS, readAP, readProc)
		local data = type(C_TooltipInfo.GetHyperlink) == "function" and C_TooltipInfo.GetHyperlink(link)
		local info = { ap = 0, humanoidAP = 0, procDamage = 0, extraAttacks = 0, haste = 0, hasteDuration = 0,
			equipExtraChance = 0, equipExtraAttacks = 0, weaponSkill = 0, creatureAP = {} }
		for _, line in ipairs(data and data.lines or {}) do
			local value = line.leftText
			if not ns.Secret(value) and type(value) == "string" then
				if readDPS and not info.dps then
					local number = value:match(DPS_PATTERN)
					info.dps = number and tonumber((number:gsub(",", ".")))
				end
				local right = line.rightText
				if readProc and not info.speed and type(right) == "string" and not ns.Secret(right) then
					local number = right:match("(%d+[%.,]%d%d)$")
					info.speed = number and tonumber((number:gsub(",", ".")))
				end
				if readAP or readProc then
					local plain = value:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("%s+$", "")
					local effect = readAP and (plain:match(equipPattern) or (equipLineType and line.type == equipLineType and plain))
					if effect then
						effect = effect:gsub("%.?%s*$", "")
						info.ap = info.ap + (tonumber(effect:match(attackPowerPattern) or effect:match(attackPowerLongPattern)) or 0)
						info.humanoidAP = info.humanoidAP + (tonumber(effect:match(humanoidPowerPattern)) or 0)
						info.weaponSkill = info.weaponSkill + Items.WeaponSkill(effect)
						local creatureAP, creatures = effect:match(L.ITEMS_EFFECT_AP_CREATURE)
						if creatureAP and not effect:match(humanoidPowerPattern) then
							info.creatureAP[#info.creatureAP + 1] = { tonumber(creatureAP), creatures }
						end
						local extra = Items.ExtraAttacks(effect)
						local chance = tonumber(effect:match("(%d+)%%"))
						if extra > 0 and chance then
							info.equipExtraChance, info.equipExtraAttacks = chance, extra
						end
					end
					local proc = readProc and (plain:match(procPattern) or (procLineType and line.type == procLineType and plain))
					if proc then
						info.procDamage = info.procDamage + Items.ProcDamage(proc)
						info.extraAttacks = info.extraAttacks + Items.ExtraAttacks(proc)
						local haste, duration = Items.ProcHaste(proc)
						if haste then
							info.haste, info.hasteDuration = haste, duration
						end
					end
				end
			end
		end
		return info
	end
end

local function Score(link, ranged, offhand)
	local mainEnchant, offEnchant = PROC.Enchants()
	local cacheKey = link .. (ranged and "#r" or "") .. (offhand and "#o" or "") .. "#" .. mainEnchant .. ":" .. offEnchant
	local cached = scoreCache[cacheKey]
	if cached then
		return cached[1], cached[2], cached[3], cached[4], cached[5], cached[6], cached[7]
	end
	local w, _, tree = GetWeights()
	local score, humanoidBonus, hasDPS, hasAP, weaponDPS, armor = 0, 0, false, false, nil, 0
	for key, value in pairs(C_Item.GetItemStats(link) or {}) do
		local name = StatName(key)
		if name == "ARMOR" then
			armor = armor + value
		elseif name == "DPS" then
			hasDPS, weaponDPS = true, value
			if ranged then
				name = "RDPS"
			end
		elseif name == "AP" and value ~= 0 then
			hasAP = true
		end
		local weight = name and w[name]
		if name == "SD" then
			weight = w.SP
		elseif SHARED_WEIGHT[name] and not key:find("_MELEE", 1, true) and not key:find("_RANGED", 1, true) then
			-- Weigh a shared gear bonus once, using the stronger contribution.
			weight = ns.SharedStatWeight(w, name)
		end
		if weight and weight > 0 then
			local rating = RATING_STATS[name]
			if rating and key:find("_RATING", 1, true) then
				value = RatingPercent(rating, value)
			end
			score = score + weight * value
		end
	end
	local dpsWeight = w[ranged and "RDPS" or "DPS"]
	-- Also read without a DPS weight: the weapon DPS decides a tie of the ratings (casters).
	local readDPS = not hasDPS and DPS_PATTERN
		and select(6, C_Item.GetItemInfoInstant(link)) == Enum.ItemClass.Weapon
	local readAP = w.AP and w.AP > 0
	local procWeight = w[ranged and "RAP" or "AP"]
	local readProc = procWeight and procWeight > 0
	local procPoints, speedPoints, creatures = 0, 0, nil
	if readDPS or readAP or readProc then
		local info = TooltipStats(link, readDPS, readAP, readProc)
		if info.dps and dpsWeight then
			score = score + dpsWeight * info.dps
		end
		info.dps = weaponDPS or info.dps
		weaponDPS = info.dps
		if readAP then
			if not hasAP then
				score = score + w.AP * info.ap
			end
			humanoidBonus = w.AP * info.humanoidAP
			creatures = info.creatureAP
		end
		if readProc then
			procPoints, speedPoints = PROC.WeaponExtras(link, info, w, tree, ranged, offhand)
			score = score + procPoints + speedPoints
		end
	end
	scoreCache[cacheKey] = { score, humanoidBonus, procPoints, speedPoints, creatures, armor, weaponDPS or 0 }
	return score, humanoidBonus, procPoints, speedPoints, creatures, armor, weaponDPS or 0
end

-- Red lines in the item tooltip mean the player cannot use it (class, armor type, level): "ok", "level" when the
-- only red line is the level the item needs (usable later), "no" otherwise.
function Items.UseBlock(lines, levelPattern)
	if not lines then
		return "no"
	end
	local level = false
	for _, line in ipairs(lines) do
		if IsRed(line.leftColor) or IsRed(line.rightColor) then
			local text = line.leftText
			if levelPattern and type(text) == "string" and not ns.Secret(text) and text:find(levelPattern) then
				level = true
			else
				return "no"
			end
		end
	end
	return level and "level" or "ok"
end

local function LevelPattern()
	if Items.levelPattern == nil then
		Items.levelPattern = type(ITEM_MIN_LEVEL) == "string" and ns.FormatToPattern(ITEM_MIN_LEVEL, true).pattern or false
	end
	return Items.levelPattern or nil
end

local function BagUseBlock(bag, slot)
	local data = C_TooltipInfo.GetBagItem(bag, slot)
	return Items.UseBlock(data and data.lines, LevelPattern())
end

local function LinkUseBlock(link)
	local data = C_TooltipInfo.GetHyperlink(link)
	if data and data.lines then
		return Items.UseBlock(data.lines, LevelPattern())
	end
end

local function CanUse(bag, slot)
	return BagUseBlock(bag, slot) == "ok"
end

-- Returns the link of the equipped item, nil for an empty slot, false while loading.
local function EquippedLink(invSlot)
	local location = ItemLocation:CreateFromEquipmentSlot(invSlot)
	if not C_Item.DoesItemExist(location) then
		return nil
	end
	local link = GetInventoryItemLink("player", invSlot)
	if not link or not C_Item.IsItemDataCachedByID(link) then
		return false
	end
	return link
end

local function IsBestArmorType(classID, subClassID, equipLoc, invSlot)
	if classID ~= Enum.ItemClass.Armor or equipLoc == "INVTYPE_CLOAK"
		or subClassID < ARMOR.Cloth or subClassID > ARMOR.Plate then
		return true -- jewellery, cloaks, shields, off hands
	end
	local types = ARMOR_TYPE[PlayerClass()]
	if not types then
		return true
	end
	local best = UnitLevel("player") >= 40 and types[2] or types[1]
	if subClassID == best then
		return true
	end
	if subClassID > best or not invSlot then
		return false
	end
	-- Lower usable armor type (e.g. starter cloth on a hunter, or leather after level 40):
	-- still compare while the slot is empty or wears no higher armor type.
	local worn = EquippedLink(invSlot)
	if worn == false then
		return nil
	end
	if not worn then
		return true
	end
	local _, _, _, _, _, wornClass, wornSub = C_Item.GetItemInfoInstant(worn)
	if wornClass == Enum.ItemClass.Armor and wornSub >= ARMOR.Cloth and wornSub <= ARMOR.Plate then
		return subClassID >= wornSub
	end
	return false
end

local function EquippedScore(invSlot)
	local cached = equippedCache[invSlot]
	if cached then
		return cached[1], cached[2], cached[3], cached[4]
	end
	local link = EquippedLink(invSlot)
	if link == false then
		return false
	end
	local value, bonus, armor, dps = 0, 0, 0, 0
	if link then
		local _
		value, bonus, _, _, _, armor, dps = Score(link, invSlot == INVSLOT_RANGED, invSlot == INVSLOT_OFFHAND)
	end
	equippedCache[invSlot] = { value, bonus, armor, dps }
	return value, bonus, armor, dps
end

-- Results that depend on the bag partner, kept while the bag frames weigh (P.weighActive) until the next full bag
-- update empties it, so the passes for the items over budget do not weigh them again and again.
P.partnerCache = {}

-- Everything that depends on what is worn or on the stat weights.
local function ClearWeighCaches()
	wipe(upgradeCache)
	wipe(linkUpgradeCache)
	wipe(scoreCache)
	wipe(equippedCache)
	wipe(P.partnerCache)
end

local function IsTwoHand(link)
	return link and select(4, C_Item.GetItemInfoInstant(link)) == "INVTYPE_2HWEAPON"
end

local function HasEquippedTwoHand()
	return IsTwoHand(EquippedLink(INVSLOT_MAINHAND))
end

local MAIN_HAND_TYPES = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true }
local OFF_HAND_TYPES = { INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }

-- Whether an item can go to the main hand (main true) or the off hand.
local function FitsHand(equipLoc, main)
	if main then
		return MAIN_HAND_TYPES[equipLoc] or false
	elseif equipLoc == "INVTYPE_WEAPON" or equipLoc == "INVTYPE_WEAPONOFFHAND" then
		return CanDualWield()
	end
	return OFF_HAND_TYPES[equipLoc] or false
end

-- Set by CompareScores when its result depends on the bags; such results are not cached.
local partnerDependent = false
-- Set by CompareScores: the armor the item adds over what it replaces, which decides a tie of the ratings
-- (items without bonuses, whose small armor weight leaves them level).
local armorGain = 0
-- Set by CompareScores: the weapon DPS the item adds over what it replaces, which decides a tie of the ratings
-- with the same armor (weapons without bonuses for a class that does not rate weapon DPS).
local dpsGain = 0
-- Set by CompareScores: the weapon DPS of what the item replaces (basis of the arrow percentage in such a tie).
local dpsBase = 0

-- The usable items in the bags for one hand (main true: the main hand) in bag order, with their score and
-- bonus against Humanoids; first[link] is the entry of the first slot holding that link (false: not usable).
local function PartnerCandidates(main)
	local list, first = {}, {}
	for bag = BACKPACK_CONTAINER, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local other = info and info.hyperlink
			if other then
				local entry = false
				local _, _, _, equipLoc, _, classID, subClassID = C_Item.GetItemInfoInstant(other)
				if FitsHand(equipLoc, main) and not (classID == Enum.ItemClass.Weapon and IGNORED_WEAPONS[subClassID])
					and C_Item.IsItemDataCachedByID(other) and CanUse(bag, slot) then
					local value, bonus = Score(other, false, not main)
					entry = { value = value, bonus = bonus }
					list[#list + 1] = entry
				end
				if first[other] == nil then
					first[other] = entry
				end
			end
		end
	end
	list.first = first
	return list
end

-- The best usable item in the bags for the other hand (main true: the main hand), skipping one copy of
-- the compared item itself. Returns its score and bonus against Humanoids, nil when there is none.
-- During a bag weigh pass the bags are searched once per hand: the lists wait in P.partnerCache under the
-- keys true and false (the item results there have link strings as keys) until the next full pass empties it.
local function BestPartner(link, main)
	local cacheable = P.weighActive or P.partnerCacheActive
	local list = cacheable and P.partnerCache[main]
	if not list then
		list = PartnerCandidates(main)
		if cacheable then
			P.partnerCache[main] = list
		end
	end
	local skip = list.first[link]
	local best, bestBonus
	for _, entry in ipairs(list) do
		if entry ~= skip and (not best or entry.value > best) then
			best, bestBonus = entry.value, entry.bonus
		end
	end
	return best, bestBonus
end

-- The weapons, shields and off hands in the bags (sorted links, "?" for one still loading): what the partner
-- ratings depend on, so a bag update that leaves it as it was does not have to weigh the other bags again.
local function HandItemsSignature()
	local links = {}
	for bag = BACKPACK_CONTAINER, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local link = C_Container.GetContainerItemLink(bag, slot)
			if link and not ns.Secret(link) then
				local equipLoc = select(4, C_Item.GetItemInfoInstant(link))
				if MAIN_HAND_TYPES[equipLoc] or OFF_HAND_TYPES[equipLoc] or equipLoc == "INVTYPE_WEAPONOFFHAND" then
					links[#links + 1] = C_Item.IsItemDataCachedByID(link) and link or link .. "?"
				end
			end
		end
	end
	table.sort(links)
	return table.concat(links, "\n")
end

-- Returns the weighted value of the item and of the weakest equipped item it
-- could replace, with a second comparison against Humanoids when different.
-- False if it is unsuitable for comparison, nil while loading.
-- Tooltips can include the item on its own; the fifth result flags a missing bag partner.
-- anyArmorType also rates an armor type without arrow (sell list of quest rewards).
local function CompareScores(link, showWithoutPartner, anyArmorType)
	partnerDependent, armorGain, dpsGain, dpsBase = false, 0, 0, 0
	local _, _, _, equipLoc, _, classID, subClassID = C_Item.GetItemInfoInstant(link)
	local slots = ns.EquipSlots(equipLoc)
	if not slots or (classID == Enum.ItemClass.Weapon and IGNORED_WEAPONS[subClassID]) then
		return false
	end
	local armorOK = anyArmorType or IsBestArmorType(classID, subClassID, equipLoc, slots[1])
	if not armorOK then
		return armorOK
	end
	if not C_Item.IsItemDataCachedByID(link) then
		return nil
	end

	local ranged = slots[1] == INVSLOT_RANGED
	local score, bonus, equippedScore, equippedHumanoidScore, humanoidScore, noPartner
	if equipLoc == "INVTYPE_2HWEAPON" then
		-- Replaces main and off hand together.
		local mainScore, mainBonus, mainArmor, mainDPS = EquippedScore(INVSLOT_MAINHAND)
		local offScore, offBonus, offArmor, offDPS = EquippedScore(INVSLOT_OFFHAND)
		if mainScore == false or offScore == false then
			return nil
		end
		equippedScore = mainScore + offScore
		equippedHumanoidScore = equippedScore + mainBonus + offBonus
		local armor, dps
		score, bonus, _, _, _, armor, dps = Score(link, ranged)
		humanoidScore = score + bonus
		armorGain, dpsGain, dpsBase = armor - mainArmor - offArmor, dps - mainDPS - offDPS, mainDPS + offDPS
	elseif (FitsHand(equipLoc, true) or FitsHand(equipLoc, false)) and HasEquippedTwoHand() then
		-- Against a worn two-hand weapon: together with the best partner for the other hand from the bags.
		-- Bag and upgrade decisions only count an item without a partner if it is better on its own.
		partnerDependent = true
		local worn, wornBonus = EquippedScore(INVSLOT_MAINHAND)
		if worn == false then
			return nil
		end
		for _, main in ipairs({ true, false }) do
			if FitsHand(equipLoc, main) then
				local own, ownBonus = Score(link, false, not main)
				local partner, partnerBonus = BestPartner(link, not main)
				local value = own + (partner or 0)
				if (partner or value > worn) and (not score or value > score) then
					score, bonus = value, ownBonus + (partnerBonus or 0)
				end
			end
		end
		if not score then
			if not showWithoutPartner then
				return false
			end
			score, bonus = Score(link, false, not FitsHand(equipLoc, true))
			noPartner = true
		end
		equippedScore, equippedHumanoidScore, humanoidScore = worn, worn + wornBonus, score + bonus
	elseif slots[1] == INVSLOT_OFFHAND and HasEquippedTwoHand() then
		-- No off hand next to a two-hand weapon (one this class cannot pair).
		return false
	else
		-- The slot with the largest gain; an off-hand weapon has no weapon speed rating.
		for _, invSlot in ipairs(slots) do
			local value, equippedBonus, equippedArmor, equippedDPS = EquippedScore(invSlot)
			if value == false then
				return nil
			end
			local own, ownBonus, _, _, _, ownArmor, ownDPS = Score(link, ranged, invSlot == INVSLOT_OFFHAND)
			if not score or own - value > score - equippedScore then
				score, bonus, equippedScore = own, ownBonus, value
				armorGain, dpsGain, dpsBase = ownArmor - equippedArmor, ownDPS - equippedDPS, equippedDPS
			end
			local humanoidValue = value + equippedBonus
			if not humanoidScore or own + ownBonus - humanoidValue > humanoidScore - equippedHumanoidScore then
				humanoidScore, equippedHumanoidScore = own + ownBonus, humanoidValue
			end
		end
	end
	if bonus ~= 0 or equippedScore ~= equippedHumanoidScore or humanoidScore ~= score + bonus then
		return score, equippedScore, humanoidScore, equippedHumanoidScore, noPartner
	end
	return score, equippedScore, nil, nil, noPartner
end

-- Arrow states: true for an upgrade, "later" for a level-gated upgrade, "worse"
-- for an equippable downgrade, false for a tie or unsuitable gear. A tie of the ratings goes to the
-- higher armor, then to the higher weapon DPS (armorGain and dpsGain of the CompareScores call that gave the scores).
local function ScoreDirection(score, equippedScore)
	if score then
		local gain = score - equippedScore
		local tie = armorGain ~= 0 and armorGain or dpsGain
		if gain > 0.01 or (gain >= -0.01 and tie > 0) then
			return true
		elseif gain < -0.01 or tie < 0 then
			return "worse"
		end
	end
	return false
end

local function UsableArrowState(direction, block)
	if block == "ok" then
		return direction
	end
	return direction == true and block == "level" and "later" or false
end

local WEIGH_BUDGET = 0.6 -- ms per bag update: the rest of the new items is weighed a moment later
P.weighStart, P.weighDone, P.weighDeferred, P.weighActive = 0, 0, false, false

local function BagComparisonState(bag, slot, link)
	local cacheable = P.weighActive or P.partnerCacheActive
	local cached = upgradeCache[link]
	if cached == nil and cacheable then
		cached = P.partnerCache[link]
	end
	if cached ~= nil then
		return cached
	end
	if P.weighActive then
		if P.weighDone > 0 and debugprofilestop() - P.weighStart > WEIGH_BUDGET then
			P.weighDeferred = true
			return false
		end
		P.weighDone = P.weighDone + 1
	end
	local score, equippedScore = CompareScores(link)
	if score == nil then
		return false
	end
	local result = ScoreDirection(score, equippedScore)
	if result then
		result = UsableArrowState(result, BagUseBlock(bag, slot))
	end
	if not partnerDependent then
		upgradeCache[link] = result
	elseif cacheable then
		P.partnerCache[link] = result
	end
	return result
end

-- As in the bags, using the linked item tooltip. Nil while data is loading.
local function LinkComparisonState(link)
	if type(link) ~= "string" or ns.Secret(link)
		or not C_Item.IsEquippableItem(link) then
		return false
	end
	local cached = linkUpgradeCache[link]
	if cached ~= nil then
		return cached
	end
	local score, equippedScore = CompareScores(link)
	if score == nil then
		return nil
	end
	local result = ScoreDirection(score, equippedScore)
	if result then
		local block = LinkUseBlock(link)
		if not block then
			return nil
		end
		result = UsableArrowState(result, block)
	end
	if not partnerDependent then
		linkUpgradeCache[link] = result
	end
	return result
end

local function LinkUpgradeState(link)
	return Items.db and Items.db.upgradeArrow and LinkComparisonState(link)
end

ns.ItemLinkUpgradeState = LinkUpgradeState

-- How much an item (a link) adds over what it would replace, by the same rating as the arrows; nil if unknown.
function ns.ItemUpgradeGain(link)
	if type(link) ~= "string" or ns.Secret(link) then return end
	local score, equippedScore = CompareScores(link)
	if score and equippedScore then return score - equippedScore end
end
ns.RecipeUpgradeState = LinkUpgradeState

-- Use the lower rating as the basis so swapping the items only flips the sign.
function ns.ComparisonPercent(score, equippedScore)
	if type(score) ~= "number" or type(equippedScore) ~= "number" or score <= 0 or equippedScore <= 0 then
		return nil
	end
	local magnitude = math.floor(math.abs(score - equippedScore) / math.min(score, equippedScore) * 100 + 0.5)
	if magnitude < 1 then
		return nil
	end
	return score > equippedScore and magnitude or -magnitude
end

-- The arrow percentage of the last CompareScores call: of the ratings, or of the weapon DPS when that decided a tie.
local function ArrowPercent(score, equippedScore)
	if math.abs(score - equippedScore) <= 0.01 and armorGain == 0 and dpsGain ~= 0 then
		return ns.ComparisonPercent(dpsBase + dpsGain, dpsBase)
	end
	return ns.ComparisonPercent(score, equippedScore)
end

function ns.FormatItemRatingGain(gain, percent)
	local text = ("%+.1f"):format(gain)
	if percent then
		text = text .. " (" .. L.ITEMS_UPGRADE_GAIN_PERCENT:format(percent) .. ")"
	end
	return text
end

-- For lists sorted by rating (auction house): the weighted value an item adds over the weakest worn item it would
-- replace (negative if worse) and, for a gain, whether it can be worn ("ok", "level", "no") and the percentage. False for items that are
-- never compared (no equipment, another armor type), nil while data loads. Independent of the arrow option.
function ns.ItemLinkRating(link)
	if not Items.db or type(link) ~= "string" or ns.Secret(link) or not C_Item.IsEquippableItem(link) then
		return false
	end
	local score, equippedScore = CompareScores(link)
	if not score then
		return score
	end
	local gain = score - equippedScore
	if gain <= 0.01 then
		return gain
	end
	local block = LinkUseBlock(link)
	if not block then
		return nil
	end
	return gain, block, ns.ComparisonPercent(score, equippedScore)
end

-- Arrow state (true, "later", or "worse") and signed percentage for any item tooltip:
-- shown for all equippable items usable now or at a higher level.
function ns.TooltipItemArrow(link)
	if not Items.db or not Items.db.upgradeArrow or type(link) ~= "string" or ns.Secret(link)
		or not C_Item.IsEquippableItem(link) then
		return nil
	end
	local score, equippedScore = CompareScores(link, true)
	if not score then
		return nil
	end
	local direction = ScoreDirection(score, equippedScore)
	if not direction then
		return nil
	end
	local block = LinkUseBlock(link)
	if block ~= "ok" and block ~= "level" then
		return nil
	end
	local state = direction == true and (block == "level" and "later" or true) or "worse"
	local percent = Items.db.upgradePercent and ArrowPercent(score, equippedScore) or nil
	return state, percent
end

-- Comparison tooltips: the hovered item (a link) against the worn items shown beside it (`worn`, links).
-- Returns "hovered", its upgrade state (true or "later") and the gain in percent (option "upgradePercent"),
-- or "worn", the position of the best worn item, and whether to show the red arrow as the fourth result.
-- The red arrow requires a usable item. The comparison can show a weapon without a bag partner.
function ns.CompareWinner(link, worn)
	if not Items.db or not Items.db.upgradeArrow or type(link) ~= "string" or ns.Secret(link)
		or not C_Item.IsEquippableItem(link) then
		return nil
	end
	local score, equippedScore = CompareScores(link, true)
	if not score then
		return nil
	end
	local direction = ScoreDirection(score, equippedScore)
	if direction == true then
		local state = LinkUpgradeState(link)
		if state then
			return "hovered", state, Items.db.upgradePercent and ArrowPercent(score, equippedScore) or nil
		end
		return nil
	end
	if direction == "worse" then
		local equipLoc = select(4, C_Item.GetItemInfoInstant(link))
		local slots = ns.EquipSlots(equipLoc)
		local ranged = slots and slots[1] == INVSLOT_RANGED
		local offhandLink = (equipLoc == "INVTYPE_2HWEAPON" or (slots and slots[2] == INVSLOT_OFFHAND))
			and EquippedLink(INVSLOT_OFFHAND)
		local mainhandLink = offhandLink and EquippedLink(INVSLOT_MAINHAND)
		local best, bestScore
		for index, wornLink in ipairs(worn) do
			if type(wornLink) == "string" and not ns.Secret(wornLink) then
				local offhand = wornLink == offhandLink and (wornLink ~= mainhandLink or index == 2)
				local value = Score(wornLink, ranged, offhand)
				if not bestScore or value > bestScore then
					best, bestScore = index, value
				end
			end
		end
		if best then
			local block = LinkUseBlock(link)
			local showWorse = block == "ok" or block == "level"
			local percent = showWorse and Items.db.upgradePercent and ArrowPercent(score, equippedScore) or nil
			return "worn", best, percent, showWorse
		end
	end
	return nil
end

local function AddRatingLines(tooltip, link, score, equippedScore, humanoidScore, equippedHumanoidScore, noPartner)
	local _, treeName = GetWeights()
	local gain = score - equippedScore
	local percent = ns.ComparisonPercent(score, equippedScore)
	local format = noPartner and L.ITEMS_SCORE_NO_PARTNER or L.ITEMS_SCORE_LINE
	tooltip:AddLine(format:format(score, equippedScore, ns.FormatItemRatingGain(gain, percent), treeName or L.ITEMS_SCORE_DEFAULT),
		0.5, 0.7, 1, true)
	if humanoidScore then
		tooltip:AddLine(L.ITEMS_SCORE_HUMANOID_LINE:format(humanoidScore, equippedHumanoidScore), 0.8, 0.85, 0.95, true, 8)
	end
	local equipLoc = select(4, C_Item.GetItemInfoInstant(link))
	local slots = ns.EquipSlots(equipLoc)
	local offhand = noPartner and not FitsHand(equipLoc, true) or false
	local _, _, procPoints, speedPoints, creatures = Score(link, slots and slots[1] == INVSLOT_RANGED, offhand)
	local apWeight = GetWeights().AP or 0
	for _, bonus in ipairs(creatures or {}) do
		tooltip:AddLine(L.ITEMS_SCORE_CREATURE_LINE:format(bonus[2], score + apWeight * bonus[1]), 0.8, 0.85, 0.95, true, 8)
	end
	if procPoints and procPoints ~= 0 then
		local perMinute, kind = PROC.Rate(link)
		tooltip:AddLine(L.ITEMS_SCORE_PROC_LINE:format(procPoints, perMinute, L["ITEMS_PROC_RATE_" .. kind]), 0.8, 0.85, 0.95, true, 8)
	end
	if speedPoints and speedPoints ~= 0 then
		tooltip:AddLine(L.ITEMS_SCORE_SPEED_LINE:format(speedPoints), 0.8, 0.85, 0.95, true, 8)
	end
end

-- The rating of a recipe's product in another tooltip (trainer, list of recipes), shown with Shift.
function ns.AddRecipeScoreLine(tooltip, link)
	if not (Items.db and Items.db.upgradeScore) or not IsShiftKeyDown() or type(link) ~= "string" or ns.Secret(link)
		or not C_Item.IsEquippableItem(link) then
		return
	end
	local score, equippedScore, humanoidScore, equippedHumanoidScore, noPartner = CompareScores(link, true)
	if score then
		AddRatingLines(tooltip, link, score, equippedScore, humanoidScore, equippedHumanoidScore, noPartner)
	end
end

local rewardRetries = {}

-- Rewards and merchant wares have a separate option and only mark currently usable equipment.
function ns.RewardComparisonState(link, onLoaded)
	if not Items.db or not Items.db.rewardUpgrade then
		return false
	end
	local state = LinkComparisonState(link)
	if state == nil then
		local tries = rewardRetries[link] or 0
		if onLoaded and tries < 3 then
			rewardRetries[link] = tries + 1
			ns.After("Items: onLoaded", 1, onLoaded)
		end
	end
	return state ~= "later" and state
end

-- Optional tooltip line with both values, shown while Shift is held.
local function AddScoreLine(tooltip)
	if not Items.db.upgradeScore or not IsShiftKeyDown() or tooltip:IsForbidden()
		or (tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip) then
		return
	end
	local _, link = tooltip:GetItem()
	if not link or ns.Secret(link) or not C_Item.IsEquippableItem(link) then
		return
	end
	local score, equippedScore, humanoidScore, equippedHumanoidScore, noPartner = CompareScores(link, true)
	if not score then
		return
	end
	GameTooltip_AddBlankLineToTooltip(tooltip)
	AddRatingLines(tooltip, link, score, equippedScore, humanoidScore, equippedHumanoidScore, noPartner)
	tooltip:Show()
end

-- Whether pressing/releasing Shift changes the rating lines on this open tooltip.
function Items.IsScoreTooltip(tooltip)
	if not (Items.db and Items.db.upgradeScore) or not tooltip or tooltip:IsForbidden()
		or not tooltip:IsShown() or type(tooltip.GetItem) ~= "function" then
		return false
	end
	local _, link = tooltip:GetItem()
	if type(link) ~= "string" or ns.Secret(link) then
		return false
	end
	if C_Item.IsEquippableItem(link) then
		return true
	end
	local classID = select(6, C_Item.GetItemInfoInstant(link))
	return Enum and Enum.ItemClass and classID == Enum.ItemClass.Recipe or false
end

-- For the Items*.lua files loaded after this one.
P.AddScoreLine = AddScoreLine
P.BagComparisonState = BagComparisonState
P.CanUse = CanUse
P.ClearWeighCaches = ClearWeighCaches
P.CompareScores = CompareScores
P.EquippedScore = EquippedScore
P.HandItemsSignature = HandItemsSignature
P.HasEquippedTwoHand = HasEquippedTwoHand
P.LinkComparisonState = LinkComparisonState
P.LinkUpgradeState = LinkUpgradeState
P.LinkUseBlock = LinkUseBlock
P.Score = Score
P.ScoreDirection = ScoreDirection
