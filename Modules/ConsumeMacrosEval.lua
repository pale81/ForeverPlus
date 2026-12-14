-- ConsumeMacros: item tooltip parsing, zone/buff evaluation, ranking and macro body builder.
local _, ns = ...
local ConsumeMacros = ns:GetModule("ConsumeMacros")
local P = ns.ConsumeMacrosPrivate
local PlainString = P.PlainString

local MAX_MACRO_LEN = 255
local MIN_ZONE_LEN = 4

local UMLAUTS = {
	["\195\132"] = "\195\164", -- Ä -> ä
	["\195\150"] = "\195\182", -- Ö -> ö
	["\195\156"] = "\195\188", -- Ü -> ü
}

-- Known special Classic/Forever item IDs where tooltip wording alone can be ambiguous
-- or item class may differ from standard Consumable.
local KNOWN_ITEMS = {
	-- Warlock Soulstones (targetable resurrection buff)
	[5232] = { kind = "soulstone", value = 100 },
	[16892] = { kind = "soulstone", value = 200 },
	[16893] = { kind = "soulstone", value = 300 },
	[16895] = { kind = "soulstone", value = 400 },
	[16896] = { kind = "soulstone", value = 500 },
	-- Warlock Healthstones (conjured combat heal, own cooldown)
	[5512] = { kind = "healthstone", value = 100 },
	[19004] = { kind = "healthstone", value = 110 },
	[19005] = { kind = "healthstone", value = 120 },
	[5511] = { kind = "healthstone", value = 250 },
	[19006] = { kind = "healthstone", value = 275 },
	[19007] = { kind = "healthstone", value = 300 },
	[5509] = { kind = "healthstone", value = 500 },
	[19008] = { kind = "healthstone", value = 550 },
	[19009] = { kind = "healthstone", value = 600 },
	[5510] = { kind = "healthstone", value = 800 },
	[19010] = { kind = "healthstone", value = 880 },
	[19011] = { kind = "healthstone", value = 960 },
	[9421] = { kind = "healthstone", value = 1200 },
	[19012] = { kind = "healthstone", value = 1320 },
	[19013] = { kind = "healthstone", value = 1440 },
	-- Mage Mana Gems (conjured combat mana, own cooldown)
	[5514] = { kind = "manaGem", value = 400 },
	[5513] = { kind = "manaGem", value = 600 },
	[8007] = { kind = "manaGem", value = 850 },
	[8008] = { kind = "manaGem", value = 1100 },
	-- Felwood & rune combat items (own cooldown)
	[11951] = { kind = "combatHealSpecial", value = 750 }, -- Whipper Root Tuber
	[11952] = { kind = "nightDragon", value = 425 }, -- Night Dragon's Breath (HP + Mana)
	[12662] = { kind = "manaRune", value = 1200 }, -- Demonic Rune
	[20520] = { kind = "manaRune", value = 1200 }, -- Dark Rune
	-- Troll's Blood & Mageblood regeneration elixirs
	[3382] = { kind = "trollBlood", value = 6 },
	[3388] = { kind = "trollBlood", value = 12 },
	[3826] = { kind = "trollBlood", value = 24 },
	[20004] = { kind = "trollBlood", value = 20 },
	[20007] = { kind = "manaRegen", value = 12 },
	-- Classic & Forever Healing Potions (tooltip amount overrides fallback when present)
	[118] = { kind = "healPotion", value = 80 }, -- Minor Healing Potion
	[287966] = { kind = "healPotion", value = 80 }, -- Forever non-recipe Minor Healing Potion
	[858] = { kind = "healPotion", value = 160 }, -- Lesser Healing Potion
	[287967] = { kind = "healPotion", value = 160 }, -- Forever non-recipe Lesser Healing Potion
	[4596] = { kind = "healPotion", value = 160 }, -- Discolored Healing Potion
	[929] = { kind = "healPotion", value = 320 }, -- Healing Potion
	[1710] = { kind = "healPotion", value = 520 }, -- Greater Healing Potion
	[287977] = { kind = "healPotion", value = 520 }, -- Forever non-recipe Greater Healing Potion
	[3928] = { kind = "healPotion", value = 800 }, -- Superior Healing Potion
	[288896] = { kind = "healPotion", value = 800 }, -- Forever Superior Healing Potion
	[13446] = { kind = "healPotion", value = 1400 }, -- Major Healing Potion
	[17349] = { kind = "healPotion", value = 650, bgOnly = true }, -- Superior Healing Draught
	[17348] = { kind = "healPotion", value = 1175, bgOnly = true }, -- Major Healing Draught
	[18839] = { kind = "healPotion", value = 1400, bgOnly = true }, -- Combat Healing Potion
	-- Classic & Forever Mana Potions
	[2455] = { kind = "manaPotion", value = 160 }, -- Minor Mana Potion
	[287968] = { kind = "manaPotion", value = 160 }, -- Forever non-recipe Minor Mana Potion
	[3385] = { kind = "manaPotion", value = 320 }, -- Lesser Mana Potion
	[287969] = { kind = "manaPotion", value = 320 }, -- Forever non-recipe Lesser Mana Potion
	[3827] = { kind = "manaPotion", value = 520 }, -- Mana Potion
	[6149] = { kind = "manaPotion", value = 800 }, -- Greater Mana Potion
	[13443] = { kind = "manaPotion", value = 1050 }, -- Superior Mana Potion
	[288897] = { kind = "manaPotion", value = 1050 }, -- Forever Superior Mana Potion
	[13444] = { kind = "manaPotion", value = 1800 }, -- Major Mana Potion
	[17352] = { kind = "manaPotion", value = 650, bgOnly = true }, -- Superior Mana Draught
	[17351] = { kind = "manaPotion", value = 1175, bgOnly = true }, -- Major Mana Draught
	[18841] = { kind = "manaPotion", value = 1800, bgOnly = true }, -- Combat Mana Potion
	-- Rejuvenation Potions (HP + Mana)
	[2456] = { kind = "rejuvPotion", value = 120 }, -- Minor Rejuvenation Potion
	[9144] = { kind = "rejuvPotion", value = 575 }, -- Wildvine Potion
	[18253] = { kind = "rejuvPotion", value = 1600 }, -- Major Rejuvenation Potion
}
P.KNOWN_ITEMS = KNOWN_ITEMS

local SOULSTONE_BUFF_SPELLS = {
	[20707] = true, [20762] = true, [20763] = true, [20764] = true, [20765] = true,
}
local TROLL_BLOOD_BUFF_SPELLS = {
	[3219] = true, [3220] = true, [3222] = true, [24361] = true,
}
local MAGEBLOOD_BUFF_SPELLS = {
	[24363] = true,
}

---------------------------------------------------------------------------
-- Text and number parsing
---------------------------------------------------------------------------
local function Normalize(text)
	if type(text) ~= "string" then return "" end
	local clean = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[\r\n]+", " ")
	clean = clean:gsub("^%s+", ""):gsub("%s+$", "")
	return (clean:lower():gsub("\195[\132\150\156]", UMLAUTS))
end

local function StripThousands(text)
	local cleaned = text
	while true do
		local nextText, count = cleaned:gsub("(%d)[%.,](%d%d%d)", "%1%2")
		cleaned = nextText
		if count == 0 then break end
	end
	return cleaned
end

-- Normalizes localized unit filler words ("Punkt(e)", "Punkte", "points of"),
-- dashes and cooldown clauses so amounts sit directly before the resource word.
local function CleanUseText(text)
	local clean = StripThousands(text)
	clean = clean:gsub("%([^%)]*abklingzeit[^%)]*%)", "")
	clean = clean:gsub("%([^%)]*cooldown[^%)]*%)", "")
	clean = clean:gsub("\226\128\147", "-"):gsub("\226\128\148", "-")
	clean = clean:gsub("punkt%(en?%)%s+", "")
	clean = clean:gsub("punkten?%s+", "")
	clean = clean:gsub("punkt%s+", "")
	clean = clean:gsub("point%(s%)%s+of%s+", "")
	clean = clean:gsub("points?%s+of%s+", "")
	clean = clean:gsub("insgesamt%s+", "")
	clean = clean:gsub("sofort%s+", "")
	clean = clean:gsub("eurer%s+", "")
	clean = clean:gsub("eures%s+", "")
	clean = clean:gsub("your%s+", "")
	return clean
end

local function IsRed(color)
	return type(color) == "table" and type(color.r) == "number" and not ns.Secret(color.r)
		and color.r > 0.9 and ns.Number(color.g, 1) < 0.2 and ns.Number(color.b, 1) < 0.2
end

local function IsBlockingRedLine(line)
	if not (IsRed(line.leftColor) or IsRed(line.rightColor)) then
		return false
	end
	local lineType = ns.Number(line.type)
	local flavorType = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.FlavorText or 37
	local reqType = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.UsageRequirement or 43
	if lineType == flavorType then
		return false
	end
	local text = Normalize((PlainString(line.leftText) or "") .. " " .. (PlainString(line.rightText) or ""))
	-- Forever non-recipe/non-quest potion notices must never block drinking the potion.
	if text:find("berufsrezepte", 1, true) or text:find("quests eingereicht", 1, true)
		or text:find("profession recipes", 1, true) or text:find("quest turn-ins", 1, true) then
		return false
	end
	if lineType == reqType then
		return true
	end
	return text:find("benötigt", 1, true) ~= nil
		or text:find("requires", 1, true) ~= nil
		or text:find("klassen:", 1, true) ~= nil
		or text:find("classes:", 1, true) ~= nil
		or text:find("völker:", 1, true) ~= nil
		or text:find("races:", 1, true) ~= nil
		or text:find("nur in ", 1, true) ~= nil
		or text:find("nur im ", 1, true) ~= nil
		or text:find("nur auf ", 1, true) ~= nil
		or text:find("kann nur ", 1, true) ~= nil
		or text:find("only usable", 1, true) ~= nil
		or text:find("can only be used", 1, true) ~= nil
		or text:find("bereits bekannt", 1, true) ~= nil
		or text:find("already known", 1, true) ~= nil
end

local function ExtractDurationSeconds(text)
	return tonumber(text:match("(%d+)%s*sek") or text:match("(%d+)%s*sec"))
end

local function ExtractAmount(text, words, maxPool)
	for _, word in ipairs(words) do
		local a, b = text:match("(%d+)%s+bis%s+(%d+)%s+" .. word)
		if not a then a, b = text:match("(%d+)%s+to%s+(%d+)%s+" .. word) end
		if not a then a, b = text:match("(%d+)%s*%-%s*(%d+)%s+" .. word) end
		if a and b then
			return (tonumber(a) + tonumber(b)) / 2, false
		end

		local pct = text:match("(%d+)%%%s+[^%.]-" .. word) or text:match("(%d+)%%%s+" .. word)
		if pct then
			local value = tonumber(pct)
			if text:find("pro sek", 1, true) or text:find("per sec", 1, true) or text:find("every sec", 1, true) then
				value = value * (ExtractDurationSeconds(text) or 20)
			end
			if maxPool and maxPool > 0 then
				return math.floor(maxPool * value / 100 + 0.5), true
			end
			return value * 20, true
		end

		-- Forever writes some amounts with a decimal ("151.2 Mana"); the whole part counts.
		local exact = text:match("(%d+)[%.,]?%d*%s+" .. word)
		if exact then
			return tonumber(exact), false
		end
	end
	return 0, false
end

local function ExtractBandageHeal(text)
	local val = text:match("heilt[^%.]-(%d+)%s+schaden")
		or text:match("heals[^%.]-(%d+)%s+damage")
		or text:match("(%d+)%s+schaden")
		or text:match("(%d+)%s+damage")
		or text:match("(%d+)%s+gesundheit")
		or text:match("(%d+)%s+health")
	return tonumber(val) or 0
end

local function IsUseLine(lowerLine)
	if lowerLine:find("^benutzen:") or lowerLine:find("^use:") then
		return true
	end
	local trigger = PlainString(_G.ITEM_SPELL_TRIGGER_ONUSE)
	if trigger then
		local lowTrigger = Normalize(trigger)
		return lowerLine:sub(1, #lowTrigger) == lowTrigger
	end
	return false
end

local function IsConjuredLine(lowerLine)
	if lowerLine:find("herbeigezaubert", 1, true) or lowerLine:find("conjured item", 1, true) then
		return true
	end
	local conj = PlainString(_G.ITEM_CONJURED)
	return conj ~= nil and lowerLine == Normalize(conj)
end

---------------------------------------------------------------------------
-- Zone & active buff context
---------------------------------------------------------------------------
local function ReadZoneContext()
	local names, seen = {}, {}
	local function Add(raw)
		local s = PlainString(raw)
		if not s then return end
		local low = Normalize(s)
		if #low >= MIN_ZONE_LEN and not seen[low] then
			seen[low] = true
			names[#names + 1] = low
		end
	end

	Add(GetRealZoneText and GetRealZoneText())
	Add(GetZoneText and GetZoneText())
	Add(GetSubZoneText and GetSubZoneText())

	local instanceType = "none"
	if GetInstanceInfo then
		local instName, instType = GetInstanceInfo()
		Add(instName)
		instanceType = PlainString(instType) or "none"
	end
	return { names = names, instanceType = instanceType }
end
P.ReadZoneContext = ReadZoneContext

local function ReadActiveBuffs()
	local spellIDs, names = {}, {}
	if ns.AurasAreSecret() then
		return { spellIDs = spellIDs, names = names, secret = true }
	end
	if C_UnitAuras and type(C_UnitAuras.GetAuraDataByIndex) == "function" then
		for index = 1, 40 do
			local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", index, "HELPFUL")
			if not ok then
				return { spellIDs = spellIDs, names = names, secret = true }
			end
			if not aura then break end
			if not ns.Secret(aura) and type(aura) == "table" then
				local sid = ns.Number(aura.spellId)
				if sid then spellIDs[sid] = true end
				local name = PlainString(aura.name)
				if name then names[Normalize(name)] = true end
			end
		end
	end
	return { spellIDs = spellIDs, names = names }
end
P.ReadActiveBuffs = ReadActiveBuffs

local function HasAnySpell(buffs, spellSet)
	local canQuery = not buffs.secret and not ns.AurasAreSecret()
		and C_UnitAuras and type(C_UnitAuras.GetPlayerAuraBySpellID) == "function"
	for sid in pairs(spellSet) do
		if buffs.spellIDs[sid] then return true end
		if canQuery then
			local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, sid)
			if ok and aura and not ns.Secret(aura) then return true end
		end
	end
	return false
end

local function HasAuraByName(buffs, patterns)
	for name in pairs(buffs.names) do
		for _, pat in ipairs(patterns) do
			if name:find(pat, 1, true) then return true end
		end
	end
	return false
end

local function HasItemBuff(item, buffs)
	if not buffs then return false end
	if item.spellID then
		if buffs.spellIDs[item.spellID] then return true end
		if not buffs.secret and not ns.AurasAreSecret()
			and C_UnitAuras and type(C_UnitAuras.GetPlayerAuraBySpellID) == "function" then
			local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, item.spellID)
			if ok and aura and not ns.Secret(aura) then return true end
		end
	end
	if item.spellName and buffs.names[Normalize(item.spellName)] then
		return true
	end
	if item.kind == "soulstone" then
		return HasAnySpell(buffs, SOULSTONE_BUFF_SPELLS)
			or HasAuraByName(buffs, { "seelenstein", "soulstone" })
	elseif item.kind == "trollBlood" then
		return HasAnySpell(buffs, TROLL_BLOOD_BUFF_SPELLS)
			or HasAuraByName(buffs, { "trollblut", "troll's blood", "regeneration" })
	elseif item.kind == "manaRegen" then
		return HasAnySpell(buffs, MAGEBLOOD_BUFF_SPELLS)
			or HasAuraByName(buffs, { "magierblut", "mageblood" })
	elseif item.zoneBuff then
		if item.name and buffs.names[Normalize(item.name)] then return true end
		return HasAuraByName(buffs, { "satt", "well fed" })
	end
	return false
end

local function MatchesZoneRestriction(restriction, zoneCtx)
	if zoneCtx.instanceType == "pvp"
		and (restriction:find("schlachtfeld", 1, true) or restriction:find("battleground", 1, true)) then
		return true
	end
	if zoneCtx.instanceType == "arena" and restriction:find("arena", 1, true) then
		return true
	end
	if (zoneCtx.instanceType == "party" or zoneCtx.instanceType == "raid")
		and (restriction:find("instanz", 1, true) or restriction:find("dungeon", 1, true) or restriction:find("raid", 1, true)) then
		return true
	end
	for _, zname in ipairs(zoneCtx.names) do
		if restriction:find(zname, 1, true) then return true end
	end
	return false
end

local function ExtractZoneRestriction(lowerText)
	return lowerText:match("kann nur in ([^%.]+)")
		or lowerText:match("kann nur im ([^%.]+)")
		or lowerText:match("kann nur auf ([^%.]+)")
		or lowerText:match("nur in ([^%.]+) benutzbar")
		or lowerText:match("nur im ([^%.]+) benutzbar")
		or lowerText:match("nur auf ([^%.]+) benutzbar")
		or lowerText:match("only usable in ([^%.]+)")
		or lowerText:match("can only be used in ([^%.]+)")
		or lowerText:match("only usable on ([^%.]+)")
end

---------------------------------------------------------------------------
-- Item classification
---------------------------------------------------------------------------
local function AnalyzeItem(itemID, itemInfo, tooltipLines, ctx)
	local known = KNOWN_ITEMS[itemID]
	local classID = itemInfo and itemInfo.classID
	local subclassID = itemInfo and itemInfo.subclassID
	local reqLevel = itemInfo and ns.Number(itemInfo.reqLevel, 0) or 0
	if reqLevel > (ctx and ctx.playerLevel or 60) then
		return nil, "reqLevel:" .. reqLevel
	end

	local consumableClass = Enum and Enum.ItemClass and Enum.ItemClass.Consumable or 0
	local miscClass = Enum and Enum.ItemClass and Enum.ItemClass.Miscellaneous or 15
	if not known and classID ~= consumableClass and classID ~= miscClass then
		return nil, "class:" .. tostring(classID)
	end

	local useParts, bodyParts = {}, {}
	local conjured = false
	for index, line in ipairs(tooltipLines or {}) do
		if IsBlockingRedLine(line) then
			return nil, "red:" .. (PlainString(line.leftText) or PlainString(line.rightText) or "")
		end
		local left = PlainString(line.leftText)
		if left then
			local low = Normalize(left)
			if IsConjuredLine(low) then conjured = true end
			if index > 1 then bodyParts[#bodyParts + 1] = low end
			if IsUseLine(low) then useParts[#useParts + 1] = low end
		end
		local right = PlainString(line.rightText)
		if right and index > 1 then
			bodyParts[#bodyParts + 1] = Normalize(right)
		end
	end

	local fullBody = table.concat(bodyParts, " ")
	local useText = CleanUseText(table.concat(useParts, " "))
	local zoneCtx = ctx and ctx.zone or { names = {}, instanceType = "none" }
	local restriction = ExtractZoneRestriction(fullBody)
	local zoneOnly, zoneMatch = false, false
	if restriction then
		if not MatchesZoneRestriction(restriction, zoneCtx) then
			return nil, "zone:" .. restriction
		end
		zoneOnly, zoneMatch = true, true
	elseif known and known.bgOnly then
		if zoneCtx.instanceType ~= "pvp" then
			return nil, "zone:pvp"
		end
		zoneOnly, zoneMatch = true, true
	end

	local spellName, spellID
	if C_Item and type(C_Item.GetItemSpell) == "function" then
		local sn, sid = C_Item.GetItemSpell(itemID)
		spellName, spellID = PlainString(sn), ns.Number(sid)
	end

	local entry = {
		itemID = itemID,
		name = itemInfo and itemInfo.name or ("item:" .. itemID),
		count = itemInfo and itemInfo.count or 1,
		reqLevel = reqLevel,
		conjured = conjured,
		zoneOnly = zoneOnly,
		zoneMatch = zoneMatch,
		zoneBuff = false,
		spellName = spellName,
		spellID = spellID,
		food = 0, drink = 0, combatHeal = 0, combatMana = 0, bandage = 0, specialValue = 0,
		kind = nil,
		targetSelfOrHelp = false,
	}

	if known then
		entry.kind = known.kind
		entry.specialValue = known.value
		if known.kind == "healthstone" then
			entry.conjured = true
			local hp = ExtractAmount(useText, { "gesundheit", "lebenspunkte", "health" }, ctx and ctx.maxHealth)
			entry.combatHeal = hp > 0 and hp or known.value
		elseif known.kind == "healPotion" or known.kind == "combatHealSpecial" then
			local hp = ExtractAmount(useText, { "gesundheit", "lebenspunkte", "health" }, ctx and ctx.maxHealth)
			entry.combatHeal = hp > 0 and hp or known.value
		elseif known.kind == "manaGem" then
			entry.conjured = true
			local mp = ExtractAmount(useText, { "manas", "mana" }, ctx and ctx.maxMana)
			entry.combatMana = mp > 0 and mp or known.value
		elseif known.kind == "manaPotion" or known.kind == "manaRune" then
			local mp = ExtractAmount(useText, { "manas", "mana" }, ctx and ctx.maxMana)
			entry.combatMana = mp > 0 and mp or known.value
		elseif known.kind == "nightDragon" or known.kind == "rejuvPotion" then
			local hp = ExtractAmount(useText, { "gesundheit", "lebenspunkte", "health" }, ctx and ctx.maxHealth)
			local mp = ExtractAmount(useText, { "manas", "mana" }, ctx and ctx.maxMana)
			entry.combatHeal = hp > 0 and hp or known.value
			entry.combatMana = mp > 0 and mp or known.value
		elseif known.kind == "soulstone" then
			entry.targetSelfOrHelp = true
		end
		return entry
	end

	if useText == "" then return nil, "no-use" end

	local costFreeUse = useText:gsub("auf kosten von[^%.]+", ""):gsub("at the cost of[^%.]+", "")
	local hasHealthCost = costFreeUse ~= useText

	if (useText:find("speichert die seele", 1, true) or useText:find("store the target's soul", 1, true)
		or useText:find("seelenstein", 1, true) or useText:find("soulstone", 1, true))
		and (useText:find("wiederbeleb", 1, true) or useText:find("resurrect", 1, true)) then
		entry.kind = "soulstone"
		entry.targetSelfOrHelp = true
		entry.specialValue = reqLevel > 0 and (reqLevel * 10) or 100
		return entry
	end

	local subBandage = Enum and Enum.ItemConsumableSubclass and Enum.ItemConsumableSubclass.Bandage or 7
	local subFood = Enum and Enum.ItemConsumableSubclass and Enum.ItemConsumableSubclass.Fooddrink or 5
	local subElixir = Enum and Enum.ItemConsumableSubclass and Enum.ItemConsumableSubclass.Elixir or 2

	local isSeated = useText:find("sitzen", 1, true) or useText:find("seated", 1, true)
		or useText:find("beim essen", 1, true) or useText:find("while eating", 1, true)
		or useText:find("beim trinken", 1, true) or useText:find("while drinking", 1, true)

	local isBandage = subclassID == subBandage
		or fullBody:find("erste hilfe", 1, true) or fullBody:find("first aid", 1, true)
		or (not isSeated and (useText:find("heilt", 1, true) or useText:find("heals", 1, true))
			and (useText:find("schaden", 1, true) or useText:find("damage", 1, true)))

	if isBandage then
		local heal = ExtractBandageHeal(useText)
		if heal <= 0 then return nil, "no-bandage-amount" end
		entry.kind = "bandage"
		entry.bandage = heal
		entry.targetSelfOrHelp = true
		return entry
	end

	local hp = ExtractAmount(costFreeUse, { "gesundheit", "lebenspunkte", "health" }, ctx and ctx.maxHealth)
	local mp = ExtractAmount(costFreeUse, { "manas", "mana" }, ctx and ctx.maxMana)
	-- Shared wording such as "Stellt 450 Punkt(e) Mana und Gesundheit wieder her."
	if hp > 0 and mp == 0
		and (costFreeUse:find("gesundheit und mana", 1, true) or costFreeUse:find("health and mana", 1, true)) then
		mp = hp
	elseif mp > 0 and hp == 0
		and (costFreeUse:find("mana und gesundheit", 1, true) or costFreeUse:find("mana and health", 1, true)) then
		hp = mp
	end

	-- Some instant potions say "Stellt sofort Gesundheit wieder her." without a number in the spell text.
	if hp == 0 and mp == 0 and not isSeated then
		if (costFreeUse:find("stellt", 1, true) or costFreeUse:find("restores", 1, true))
			and (costFreeUse:find("gesundheit", 1, true) or costFreeUse:find("health", 1, true))
			and not costFreeUse:find("mana", 1, true) then
			hp = math.max(50, reqLevel * 20)
		elseif (costFreeUse:find("stellt", 1, true) or costFreeUse:find("restores", 1, true))
			and costFreeUse:find("mana", 1, true)
			and not (costFreeUse:find("gesundheit", 1, true) or costFreeUse:find("health", 1, true)) then
			mp = math.max(50, reqLevel * 20)
		end
	end

	local isPeriodicBuff = not isSeated and (
		useText:find("alle %d+ sek") or useText:find("every %d+ sec")
		or useText:find("per %d+ sec") or useText:find("pro %d+ sek")
		or useText:find("hält %d+ std") or useText:find("for %d+ hour")
		or (subclassID == subElixir and (useText:find("std", 1, true) or useText:find("hour", 1, true) or useText:find("min", 1, true)))
	)
	if isPeriodicBuff then
		if hp > 0 and mp == 0 then
			entry.kind, entry.specialValue = "trollBlood", hp
			return entry
		elseif mp > 0 and hp == 0 then
			entry.kind, entry.specialValue = "manaRegen", mp
			return entry
		end
		return nil, "periodic-other"
	end

	if isSeated or (subclassID == subFood and (hp > 0 or mp > 0)) then
		if hp <= 0 and mp <= 0 then return nil, "no-food-amount" end
		entry.food, entry.drink = hp, mp
		entry.kind = (hp > 0 and mp > 0) and "combo" or (hp > 0 and "food" or "drink")
		-- What the Well Fed buff of Forever's "nutritious" food gives decides, not loose keywords:
		-- a profession skill (fishing, herbalism) is useless when resting and would replace a better
		-- Well Fed buff, so such food is the last resort; movement speed counts only in its own zone.
		local wellFed = useText:match("satt und (.*)") or useText:match("well fed and (.*)")
		entry.skillFood = wellFed ~= nil
			and (wellFed:find("fertigkeit", 1, true) or wellFed:find(" skill", 1, true)) ~= nil
		local buffZone = wellFed and (wellFed:match("während ihr euch in (.-) befindet") or wellFed:match("while in (.-) for "))
		if buffZone and not entry.skillFood and MatchesZoneRestriction(buffZone, zoneCtx) then
			entry.zoneMatch, entry.zoneBuff = true, true
		end
		return entry
	end

	if hp > 0 and mp > 0 then
		entry.kind, entry.combatHeal, entry.combatMana = "rejuvPotion", hp, mp
		return entry
	elseif hp > 0 then
		entry.kind = conjured and "healthstone" or "healPotion"
		entry.combatHeal = hp
		return entry
	elseif mp > 0 then
		entry.kind = hasHealthCost and "manaRune" or (conjured and "manaGem" or "manaPotion")
		entry.combatMana = mp
		return entry
	end
	return nil, "no-amount"
end
P.AnalyzeItem = AnalyzeItem
ConsumeMacros.AnalyzeItem = AnalyzeItem

---------------------------------------------------------------------------
-- Ranking, selection and macro body builder
---------------------------------------------------------------------------
local function BetterScore(aScore, aItem, bScore, bItem)
	if not bItem then return true end
	if aScore ~= bScore then return aScore > bScore end
	if aItem.count ~= bItem.count then return aItem.count < bItem.count end
	return aItem.itemID < bItem.itemID
end

local function RestScore(base, item, opts, buffs)
	local score = base
	if item.skillFood then
		return score - 10000000
	end
	if opts.preferZone and item.zoneMatch then
		if item.zoneBuff then
			if not HasItemBuff(item, buffs) then score = score + 1000000 end
		else
			score = score + 500000
		end
	end
	if opts.preferConjured and item.conjured then score = score + 100000 end
	return score
end

local function CombatHealScore(item, opts)
	local score = item.combatHeal
	if opts.preferZone and item.zoneOnly then score = score + 250000 end
	if item.kind == "healthstone" then
		score = score + (opts.preferHealthstone and 500000 or -1)
	end
	return score
end

local function CombatManaScore(item, opts)
	local score = item.combatMana
	if item.kind == "manaRune" then return score - 1000000 end
	if opts.preferZone and item.zoneOnly then score = score + 250000 end
	if opts.preferConjured and item.kind == "manaGem" then score = score + 500000 end
	return score
end

local function CooldownGroup(item)
	if not item then return nil end
	if item.kind == "healthstone" or item.kind == "manaGem" or item.kind == "manaRune" or item.kind == "bandage" then
		return item.kind
	elseif item.kind == "combatHealSpecial" or item.kind == "nightDragon" then
		return "felwood"
	end
	return "potion"
end

local function Select(items, opts, buffs)
	opts = opts or ConsumeMacros.db
	local bestFood, bestFoodScore
	local bestDrink, bestDrinkScore
	local bestCombatHeal, bestCombatHealScore
	local bestCombatMana, bestCombatManaScore
	local bestBandage, bestBandageScore
	local bestSoulstone, bestSoulstoneScore
	local bestTrollBlood, bestTrollBloodScore
	local bestMageblood, bestMagebloodScore
	local buffRelevant = false

	for _, item in ipairs(items) do
		if item.zoneBuff or item.kind == "soulstone" or item.kind == "trollBlood" or item.kind == "manaRegen" then
			buffRelevant = true
		end
		if item.food > 0 then
			local s = RestScore(item.food, item, opts, buffs)
			if BetterScore(s, item, bestFoodScore, bestFood) then bestFood, bestFoodScore = item, s end
		end
		if item.drink > 0 then
			local s = RestScore(item.drink, item, opts, buffs)
			if BetterScore(s, item, bestDrinkScore, bestDrink) then bestDrink, bestDrinkScore = item, s end
		end
		if item.combatHeal > 0 then
			local s = CombatHealScore(item, opts)
			if BetterScore(s, item, bestCombatHealScore, bestCombatHeal) then bestCombatHeal, bestCombatHealScore = item, s end
		end
		if item.combatMana > 0 then
			local s = CombatManaScore(item, opts)
			if BetterScore(s, item, bestCombatManaScore, bestCombatMana) then bestCombatMana, bestCombatManaScore = item, s end
		end
		if item.bandage > 0 then
			local s = item.bandage + (opts.preferZone and item.zoneOnly and 250000 or 0)
			if BetterScore(s, item, bestBandageScore, bestBandage) then bestBandage, bestBandageScore = item, s end
		end
		if item.kind == "soulstone" and BetterScore(item.specialValue, item, bestSoulstoneScore, bestSoulstone) then
			bestSoulstone, bestSoulstoneScore = item, item.specialValue
		elseif item.kind == "trollBlood" and BetterScore(item.specialValue, item, bestTrollBloodScore, bestTrollBlood) then
			bestTrollBlood, bestTrollBloodScore = item, item.specialValue
		elseif item.kind == "manaRegen" and BetterScore(item.specialValue, item, bestMagebloodScore, bestMageblood) then
			bestMageblood, bestMagebloodScore = item, item.specialValue
		end
	end

	local bestAltCombatHeal, bestAltCombatHealScore
	local primaryHealGroup = CooldownGroup(bestCombatHeal)
	for _, item in ipairs(items) do
		if item.combatHeal > 0 and item ~= bestCombatHeal and CooldownGroup(item) ~= primaryHealGroup then
			local s = item.combatHeal + (item.kind == "healthstone" and 100000 or 0)
			if BetterScore(s, item, bestAltCombatHealScore, bestAltCombatHeal) then
				bestAltCombatHeal, bestAltCombatHealScore = item, s
			end
		end
	end

	local bestAltCombatMana, bestAltCombatManaScore
	local primaryManaGroup = CooldownGroup(bestCombatMana)
	for _, item in ipairs(items) do
		if item.combatMana > 0 and item ~= bestCombatMana and CooldownGroup(item) ~= primaryManaGroup then
			local s = item.combatMana + (item.kind == "manaGem" and 100000 or 0) - (item.kind == "manaRune" and 100000 or 0)
			if BetterScore(s, item, bestAltCombatManaScore, bestAltCombatMana) then
				bestAltCombatMana, bestAltCombatManaScore = item, s
			end
		end
	end

	local missingSoulstone = bestSoulstone and not HasItemBuff(bestSoulstone, buffs) and bestSoulstone or nil
	local missingTrollBlood = bestTrollBlood and not HasItemBuff(bestTrollBlood, buffs) and bestTrollBlood or nil
	local missingMageblood = bestMageblood and not HasItemBuff(bestMageblood, buffs) and bestMageblood or nil

	local hpSuggestedBuff = opts.suggestSpecialBuffs and (missingSoulstone or missingTrollBlood) or nil
	local hpMainOut = hpSuggestedBuff or bestFood or bestBandage
	local useMods = opts.useModifiers ~= false
	local hpShiftOut, hpAlt
	if useMods then
		if hpSuggestedBuff and bestFood then
			hpShiftOut = bestFood
		elseif bestBandage and bestBandage ~= hpMainOut then
			hpShiftOut = bestBandage
		elseif not hpMainOut and bestCombatHeal then
			hpShiftOut = bestCombatHeal
		elseif bestCombatHeal and bestCombatHeal.kind == "healthstone" then
			hpShiftOut = bestCombatHeal
		end

		for _, candidate in ipairs({ missingSoulstone, missingTrollBlood, bestSoulstone, bestTrollBlood, bestBandage }) do
			if candidate and candidate ~= hpMainOut and candidate ~= hpShiftOut then
				hpAlt = candidate
				break
			end
		end
	end

	local mpSuggestedBuff = opts.suggestSpecialBuffs and missingMageblood or nil
	local mpMainOut = mpSuggestedBuff or bestDrink
	local mpShiftOut, mpAlt
	if useMods then
		if mpSuggestedBuff and bestDrink then
			mpShiftOut = bestDrink
		elseif not mpMainOut and bestCombatMana then
			mpShiftOut = bestCombatMana
		elseif bestAltCombatMana and bestAltCombatMana.kind == "manaGem" then
			mpShiftOut = bestAltCombatMana
		elseif bestCombatMana and bestCombatMana.kind == "manaGem" then
			mpShiftOut = bestCombatMana
		end
		mpAlt = bestMageblood and bestMageblood ~= mpMainOut and bestMageblood or nil
	else
		bestAltCombatMana = nil
	end

	return {
		buffRelevant = buffRelevant,
		hp = {
			mainOut = hpMainOut, combat = bestCombatHeal or bestBandage,
			shiftCombat = useMods and (bestBandage or bestAltCombatHeal) or nil,
			altCombat = useMods and bestBandage and bestAltCombatHeal or nil,
			shiftOut = hpShiftOut, alt = hpAlt, food = bestFood,
		},
		mp = {
			mainOut = mpMainOut, combat = bestCombatMana,
			shiftCombat = bestAltCombatMana, shiftOut = mpShiftOut, alt = mpAlt, drink = bestDrink,
		},
	}
end
P.Select = Select
ConsumeMacros.Select = Select

local function FormatClause(cond, item)
	if not item then return nil end
	local token = "item:" .. item.itemID
	if item.targetSelfOrHelp then
		if cond and cond ~= "" then
			return ("[%s,@target,help,nodead][%s,@player] %s"):format(cond, cond, token)
		end
		return ("[@target,help,nodead][@player] %s"):format(token)
	end
	return (cond and cond ~= "") and ("[%s] %s"):format(cond, token) or token
end

local function BuildMacroBody(slot)
	local function Build(includeAltOut, includeModifiers)
		local clauses = {}
		local shiftCombat = includeModifiers and slot.shiftCombat
		local shiftOut = includeModifiers and slot.shiftOut
		local altCombat = includeModifiers and slot.altCombat
		-- When Shift in combat uses the out-of-combat default, let it fall through
		-- to that clause. This keeps the friendly/self targeting within the length limit.
		local combatCondition = "combat"
		if shiftCombat and shiftCombat == slot.mainOut and slot.combat and slot.combat ~= shiftCombat then
			shiftCombat = nil
			combatCondition = "nomod:shift,combat"
		end
		if includeAltOut and slot.alt then
			clauses[#clauses + 1] = FormatClause("mod:alt,nocombat", slot.alt)
		end
		if shiftCombat and shiftOut and shiftCombat.itemID == shiftOut.itemID then
			clauses[#clauses + 1] = FormatClause("mod:shift", shiftCombat)
		else
			if shiftCombat then clauses[#clauses + 1] = FormatClause("mod:shift,combat", shiftCombat) end
			if shiftOut then clauses[#clauses + 1] = FormatClause("mod:shift,nocombat", shiftOut) end
		end
		if altCombat then
			clauses[#clauses + 1] = FormatClause("mod:alt," .. combatCondition, altCombat)
		end
		if slot.combat then
			-- An unmodified combat heal is for the player, even with a friendly target selected.
			if slot.combat.kind == "bandage" then
				clauses[#clauses + 1] = "[combat,@player] item:" .. slot.combat.itemID
			else
				clauses[#clauses + 1] = FormatClause(combatCondition, slot.combat)
			end
		end
		if slot.mainOut then clauses[#clauses + 1] = FormatClause(nil, slot.mainOut) end
		if #clauses == 0 then return "#showtooltip" end
		return "#showtooltip\n/use " .. table.concat(clauses, "; ")
	end

	local body = Build(true, true)
	if #body <= MAX_MACRO_LEN then return body end
	body = Build(false, true)
	if #body <= MAX_MACRO_LEN then return body end
	return Build(false, false)
end
P.BuildMacroBody = BuildMacroBody
ConsumeMacros.BuildMacroBody = BuildMacroBody
