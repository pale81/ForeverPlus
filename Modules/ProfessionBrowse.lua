-- ProfessionBrowse: read-only per-character recipe browser for all learned professions.
-- Lets players inspect any other profession, live bag/bank materials, upgrades and profit
-- while smelting or crafting without switching C_TradeSkillUI or aborting the active craft.
local _, ns = ...
local L = ns.L
local BankView = ns:GetModule("BankView")

local ProfessionBrowse = ns:NewModule("ProfessionBrowse", {
	title = L.PROFBROWSE_TITLE,
	order = 6.15,
	defaults = {
		enabled = true,
	},
	charDefaults = {
		professions = {}, -- [skillLineID] = { skillLineID, name, icon, skillLevel, maxSkillLevel, skillModifier, updated, recipes = { ... } }
	},
	options = {
		{ key = "enabled", type = "toggle", name = L.PROFBROWSE_TITLE, desc = L.PROFBROWSE_DESC, new = true },
	},
})

local P = {}
ns.ProfessionBrowsePrivate = P

local MINING_SKILL = 186
local SMELTING_SPELL = 2656
local EXTRA_SKILL_SPELLS = { [40] = 2842 } -- Poisons (not returned by GetProfessions)
local SCAN_BUDGET = 1.5

local scanQueued, scanTicker
local lastCraftName, lastCraftIcon
local lastScannedSkill, lastScannedRank, lastScannedMod, lastScannedCount

---------------------------------------------------------------------------
-- Safe value helpers
---------------------------------------------------------------------------
local function PlainTable(value)
	return type(value) == "table" and not ns.Secret(value)
end

local function PlainText(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then
		return value
	end
end

local function PlainBool(value)
	if not ns.Secret(value) and type(value) == "boolean" then
		return value
	end
end

local function PositiveInteger(value)
	value = ns.Number(value)
	if value and value > 0 and value < math.huge and value == math.floor(value) then
		return value
	end
end

local function NormalizeDifficulty(value)
	value = ns.Number(value)
	local diff = Enum and Enum.TradeskillRelativeDifficulty
	if not (value and diff) then
		return
	end
	if value == diff.Optimal then return 0 end
	if value == diff.Medium then return 1 end
	if value == diff.Easy then return 2 end
	if value == diff.Trivial then return 3 end
end

local function CanShowCraftingUI(spellID)
	if not (spellID and C_TradeSkillUI and C_TradeSkillUI.CanTradeSkillShowCraftingUI) then
		return false
	end
	local ok, canShow = pcall(C_TradeSkillUI.CanTradeSkillShowCraftingUI, spellID)
	return ok and PlainBool(canShow) == true
end

local function ProfessionTexture(skillLineID, fallback)
	if skillLineID and C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillTexture then
		local ok, tex = pcall(C_TradeSkillUI.GetTradeSkillTexture, skillLineID)
		local num = ok and PositiveInteger(tex)
		if num then
			return num
		end
		local text = ok and PlainText(tex)
		if text then
			return text
		end
	end
	return fallback or 134400
end

---------------------------------------------------------------------------
-- Active crafting state (read-only; never touches C_TradeSkillUI state)
---------------------------------------------------------------------------
local function GetActiveCraft()
	local isTradeskill = false
	local name, icon
	if type(UnitCastingInfo) == "function" then
		local castName, displayName, texture, _, _, tradeskill = UnitCastingInfo("player")
		if PlainBool(tradeskill) == true then
			isTradeskill = true
			name = PlainText(displayName) or PlainText(castName)
			icon = PositiveInteger(texture) or PlainText(texture)
			if name then lastCraftName = name end
			if icon then lastCraftIcon = icon end
		end
	end
	local remaining = 0
	if C_TradeSkillUI and type(C_TradeSkillUI.GetRemainingRecasts) == "function" then
		remaining = ns.Number(C_TradeSkillUI.GetRemainingRecasts(), 0)
		if remaining < 0 then remaining = 0 end
	end
	local active = isTradeskill or remaining > 0
	if not active then
		lastCraftName, lastCraftIcon = nil, nil
		return { active = false, remaining = 0 }
	end
	return {
		active = true,
		casting = isTradeskill,
		name = name or lastCraftName,
		icon = icon or lastCraftIcon,
		remaining = remaining,
		totalRemaining = remaining + (isTradeskill and 1 or 0),
	}
end

function ProfessionBrowse.IsCrafting()
	return GetActiveCraft().active
end

---------------------------------------------------------------------------
-- Profession discovery (all learned crafting / smelting professions)
---------------------------------------------------------------------------
local function OpenableSpellForSlot(skillLineID, numSpells, spellOffset, bank)
	local firstOpenable
	if numSpells and spellOffset and C_SpellBook and C_SpellBook.GetSpellBookItemInfo then
		for slot = spellOffset + 1, spellOffset + numSpells do
			local info = C_SpellBook.GetSpellBookItemInfo(slot, bank)
			if PlainTable(info) and not PlainBool(info.isPassive) then
				local id = PositiveInteger(info.spellID)
				if id and CanShowCraftingUI(id) then
					firstOpenable = id
					break
				end
			end
		end
	end
	if not firstOpenable and skillLineID == MINING_SKILL and C_SpellBook and C_SpellBook.IsSpellKnown then
		local ok, known = pcall(C_SpellBook.IsSpellKnown, SMELTING_SPELL, bank)
		if ok and PlainBool(known) == true and CanShowCraftingUI(SMELTING_SPELL) then
			firstOpenable = SMELTING_SPELL
		end
	end
	return firstOpenable
end

local function LearnedSkillLines()
	if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then
		return nil
	end
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
	local indices = { GetProfessions() }
	local found, any = {}, false
	for i = 1, 7 do
		local index = indices[i]
		if index then
			local name, texture, rank, maxRank, numSpells, spellOffset, skillLine, rankMod = GetProfessionInfo(index)
			skillLine = PositiveInteger(skillLine)
			name = PlainText(name)
			if skillLine and name then
				any = true
				local openSpell = OpenableSpellForSlot(skillLine, ns.Number(numSpells), ns.Number(spellOffset), bank)
				found[skillLine] = {
					skillLineID = skillLine,
					name = name,
					icon = PositiveInteger(texture) or PlainText(texture) or ProfessionTexture(skillLine),
					skillLevel = ns.Number(rank, 0),
					maxSkillLevel = ns.Number(maxRank, 0),
					skillModifier = ns.Number(rankMod, 0),
					openSpellID = openSpell,
					order = i,
				}
			end
		end
	end
	return any and found or nil
end

local function ListProfessions()
	local saved = ProfessionBrowse.cdb and ProfessionBrowse.cdb.professions or {}
	local learned = LearnedSkillLines()
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
	local list, seen = {}, {}
	if learned then
		local ordered = {}
		for _, entry in pairs(learned) do
			ordered[#ordered + 1] = entry
		end
		table.sort(ordered, function(a, b) return a.order < b.order end)
		for _, entry in ipairs(ordered) do
			local cached = PlainTable(saved[entry.skillLineID]) and saved[entry.skillLineID] or nil
			if entry.openSpellID or cached then
				seen[entry.skillLineID] = true
				list[#list + 1] = {
					skillLineID = entry.skillLineID,
					name = entry.name,
					icon = entry.icon or (cached and cached.icon) or ProfessionTexture(entry.skillLineID),
					skillLevel = entry.skillLevel,
					maxSkillLevel = entry.maxSkillLevel,
					skillModifier = entry.skillModifier,
					openSpellID = entry.openSpellID or (cached and cached.openSpellID),
					cached = cached,
					recipeCount = cached and PlainTable(cached.recipes) and #cached.recipes or 0,
				}
			end
		end
	end
	-- Include spell-based crafting skills outside GetProfessions() (e.g. Rogue Poisons) and cached entries.
	local extra = {}
	local function TryAddExtra(skillLineID, cached, fallbackSpellID)
		if seen[skillLineID] then
			return
		end
		local spellID = (cached and PositiveInteger(cached.openSpellID)) or fallbackSpellID
		local stillKnown = not learned
		if not stillKnown and spellID and C_SpellBook and C_SpellBook.IsSpellKnown then
			local ok, known = pcall(C_SpellBook.IsSpellKnown, spellID, bank)
			stillKnown = ok and PlainBool(known) == true
		end
		if not stillKnown then
			return
		end
		seen[skillLineID] = true
		local spellInfo = spellID and C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(spellID)
		local spellName = PlainTable(spellInfo) and PlainText(spellInfo.name)
		local spellIcon = PlainTable(spellInfo) and PositiveInteger(spellInfo.iconID)
		extra[#extra + 1] = {
			skillLineID = skillLineID,
			name = (cached and PlainText(cached.name)) or spellName
				or (L.TOOLTIP_RECIPE_PROFESSIONS and L.TOOLTIP_RECIPE_PROFESSIONS[skillLineID])
				or tostring(skillLineID),
			icon = (cached and cached.icon) or spellIcon or ProfessionTexture(skillLineID),
			skillLevel = cached and ns.Number(cached.skillLevel, 0) or 0,
			maxSkillLevel = cached and ns.Number(cached.maxSkillLevel, 0) or 0,
			skillModifier = cached and ns.Number(cached.skillModifier, 0) or 0,
			openSpellID = spellID,
			cached = cached,
			recipeCount = cached and PlainTable(cached.recipes) and #cached.recipes or 0,
		}
	end
	for skillLineID, cached in pairs(saved) do
		skillLineID = PositiveInteger(skillLineID)
		if skillLineID and PlainTable(cached) then
			TryAddExtra(skillLineID, cached, EXTRA_SKILL_SPELLS[skillLineID])
		end
	end
	for skillLineID, spellID in pairs(EXTRA_SKILL_SPELLS) do
		if not seen[skillLineID] then
			TryAddExtra(skillLineID, nil, spellID)
		end
	end
	table.sort(extra, function(a, b)
		if a.name ~= b.name then return a.name < b.name end
		return a.skillLineID < b.skillLineID
	end)
	for _, entry in ipairs(extra) do
		list[#list + 1] = entry
	end
	return list
end

local function PruneUnlearned()
	local saved = ProfessionBrowse.cdb and ProfessionBrowse.cdb.professions
	if not PlainTable(saved) then
		return
	end
	local learned = LearnedSkillLines()
	if not learned then
		return
	end
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
	for skillLineID, cached in pairs(saved) do
		if not learned[skillLineID] then
			local spellID = (PlainTable(cached) and PositiveInteger(cached.openSpellID)) or EXTRA_SKILL_SPELLS[skillLineID]
			local known = false
			if spellID and C_SpellBook and C_SpellBook.IsSpellKnown then
				local ok, res = pcall(C_SpellBook.IsSpellKnown, spellID, bank)
				known = ok and PlainBool(res) == true
			end
			if not known then
				saved[skillLineID] = nil
			end
		end
	end
end

---------------------------------------------------------------------------
-- Own profession capture (runs passively when any own profession is opened)
---------------------------------------------------------------------------
local function IsFalse(fn)
	if not fn then
		return true
	end
	local value = fn()
	return not ns.Secret(value) and not value
end

local function IsOwnProfessionWindow()
	if not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs and C_TradeSkillUI.GetRecipeInfo and C_TradeSkillUI.GetRecipeSchematic) then
		return false
	end
	if C_TradeSkillUI.IsTradeSkillReady and PlainBool(C_TradeSkillUI.IsTradeSkillReady()) ~= true then
		return false
	end
	if not IsFalse(C_TradeSkillUI.IsDataSourceChanging) then return false end
	if not IsFalse(C_TradeSkillUI.IsTradeSkillLinked) then return false end
	if not IsFalse(C_TradeSkillUI.IsTradeSkillGuild) then return false end
	if not IsFalse(C_TradeSkillUI.IsTradeSkillGuildMember) then return false end
	if not IsFalse(C_TradeSkillUI.IsNPCCrafting) then return false end
	if not IsFalse(C_TradeSkillUI.IsRuneforging) then return false end
	return true
end

local function CurrentOpenSkillLine()
	if not IsOwnProfessionWindow() then
		return
	end
	local info = C_TradeSkillUI.GetBaseProfessionInfo and C_TradeSkillUI.GetBaseProfessionInfo()
	if not PlainTable(info) then
		return
	end
	return PositiveInteger(info.professionID), info
end

local function ReadSlotReagents(slot)
	local qty = PositiveInteger(slot.quantityRequired)
	if not qty then
		return nil, true
	end
	local reagents = slot.reagents
	if not PlainTable(reagents) then
		return nil, true
	end
	local ids, seen = {}, {}
	for _, reagent in ipairs(reagents) do
		local itemID = PlainTable(reagent) and PositiveInteger(reagent.itemID)
		if itemID and not seen[itemID] then
			seen[itemID] = true
			ids[#ids + 1] = itemID
		end
	end
	if #ids == 0 then
		return nil, true
	end
	if #ids == 1 then
		return { id = ids[1], qty = qty }, false
	end
	return { ids = ids, qty = qty }, false
end

local function CaptureRecipe(recipeID, categoryCache)
	local info = recipeID and C_TradeSkillUI.GetRecipeInfo(recipeID)
	if not PlainTable(info) or not PlainBool(info.learned) then
		return
	end
	if PlainBool(info.isRecraft) or PlainBool(info.isDummyRecipe) or PlainBool(info.isGatheringRecipe) then
		return
	end
	local nextID = PositiveInteger(info.nextRecipeID)
	if nextID then
		local nextInfo = C_TradeSkillUI.GetRecipeInfo(nextID)
		if PlainTable(nextInfo) and PlainBool(nextInfo.learned) then
			return
		end
	end
	local name = PlainText(info.name)
	if not name then
		return
	end
	local level = PositiveInteger(info.unlockedRecipeLevel)
	local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false, level)
	if not PlainTable(schematic) or PlainBool(schematic.isRecraft) then
		return
	end
	local ingredients, unknownReagent = {}, false
	if PlainTable(schematic.reagentSlotSchematics) then
		for _, slot in ipairs(schematic.reagentSlotSchematics) do
			if PlainTable(slot) and PlainBool(slot.required) and not PlainBool(slot.hiddenInCraftingForm) then
				local entry, unknown = ReadSlotReagents(slot)
				if entry then
					ingredients[#ingredients + 1] = entry
				elseif unknown then
					unknownReagent = true
				end
			end
		end
	end
	local catID = PositiveInteger(info.categoryID) or 0
	local cat = categoryCache[catID]
	if cat == nil then
		local raw = catID > 0 and C_TradeSkillUI.GetCategoryInfo and C_TradeSkillUI.GetCategoryInfo(catID)
		if PlainTable(raw) then
			cat = {
				name = PlainText(raw.name) or L.PROFBROWSE_UNCATEGORIZED,
				order = ns.Number(raw.uiOrder, 9999),
			}
		else
			cat = { name = L.PROFBROWSE_UNCATEGORIZED, order = 9999 }
		end
		categoryCache[catID] = cat
	end
	return {
		id = recipeID,
		name = name,
		icon = PositiveInteger(schematic.icon) or PositiveInteger(info.icon) or 134400,
		categoryID = catID,
		categoryName = cat.name,
		categoryOrder = cat.order,
		difficulty = NormalizeDifficulty(info.relativeDifficulty),
		numSkillUps = ns.Number(info.numSkillUps, 0),
		canSkillUp = PlainBool(info.canSkillUp) == true,
		outputItemID = PositiveInteger(schematic.outputItemID),
		yield = PositiveInteger(schematic.quantityMin) or 1,
		yieldMax = PositiveInteger(schematic.quantityMax) or PositiveInteger(schematic.quantityMin) or 1,
		recipeType = ns.Number(schematic.recipeType),
		level = level,
		ingredients = ingredients,
		unknownReagent = unknownReagent or nil,
	}
end

local function CancelScan()
	scanQueued = false
	if scanTicker then
		scanTicker:Cancel()
		scanTicker = nil
	end
end

local function ResolveExtraOpenSpell(skillLineID, profName, existing)
	if existing and PositiveInteger(existing.openSpellID) then
		return existing.openSpellID
	end
	if EXTRA_SKILL_SPELLS[skillLineID] then
		return EXTRA_SKILL_SPELLS[skillLineID]
	end
	if profName and C_Spell and C_Spell.GetSpellIDForSpellIdentifier then
		local ok, id = pcall(C_Spell.GetSpellIDForSpellIdentifier, profName)
		id = ok and PositiveInteger(id)
		if id and CanShowCraftingUI(id) then
			return id
		end
	end
end

local function FinishCapture(skillLineID, profInfo, recipes, sourceCount)
	if not (ProfessionBrowse.db.enabled and ProfessionBrowse.cdb) then
		return
	end
	local current = CurrentOpenSkillLine()
	if current ~= skillLineID then
		return
	end
	table.sort(recipes, function(a, b)
		if a.categoryOrder ~= b.categoryOrder then return a.categoryOrder < b.categoryOrder end
		if a.categoryName ~= b.categoryName then return a.categoryName < b.categoryName end
		if a.name ~= b.name then return a.name < b.name end
		return a.id < b.id
	end)
	local learned = LearnedSkillLines()
	local slot = learned and learned[skillLineID]
	local saved = ProfessionBrowse.cdb.professions
	if not PlainTable(saved) then
		saved = {}
		ProfessionBrowse.cdb.professions = saved
	end
	local existing = PlainTable(saved[skillLineID]) and saved[skillLineID] or nil
	local profName = (slot and slot.name) or PlainText(profInfo.parentProfessionName) or PlainText(profInfo.professionName)
		or tostring(skillLineID)
	local rank = ns.Number(profInfo.skillLevel, slot and slot.skillLevel or 0)
	local mod = ns.Number(profInfo.skillModifier, slot and slot.skillModifier or 0)
	saved[skillLineID] = {
		skillLineID = skillLineID,
		name = profName,
		icon = (slot and slot.icon) or ProfessionTexture(skillLineID),
		skillLevel = rank,
		maxSkillLevel = ns.Number(profInfo.maxSkillLevel, slot and slot.maxSkillLevel or 0),
		skillModifier = mod,
		openSpellID = (slot and slot.openSpellID) or ResolveExtraOpenSpell(skillLineID, profName, existing),
		updated = time(),
		recipes = recipes,
	}
	lastScannedSkill, lastScannedRank, lastScannedMod, lastScannedCount = skillLineID, rank, mod, sourceCount or #recipes
	if P.OnCacheUpdated then
		P.OnCacheUpdated(skillLineID)
	end
end

local function RunScan(force)
	scanQueued = false
	if not ProfessionBrowse.db.enabled then
		return
	end
	local skillLineID, profInfo = CurrentOpenSkillLine()
	if not skillLineID then
		return
	end
	local ids = C_TradeSkillUI.GetAllRecipeIDs()
	if not PlainTable(ids) then
		return
	end
	local rank = ns.Number(profInfo.skillLevel, 0)
	local mod = ns.Number(profInfo.skillModifier, 0)
	local existing = ProfessionBrowse.cdb and PlainTable(ProfessionBrowse.cdb.professions)
		and PlainTable(ProfessionBrowse.cdb.professions[skillLineID]) and ProfessionBrowse.cdb.professions[skillLineID] or nil
	if not force and existing and lastScannedSkill == skillLineID
		and lastScannedRank == rank and lastScannedMod == mod and lastScannedCount == #ids then
		return
	end
	if #ids == 0 and existing and PlainTable(existing.recipes) and #existing.recipes > 0 then
		return -- Keep existing cache if the data source temporarily yields an empty recipe list.
	end
	if scanTicker then
		scanTicker:Cancel()
		scanTicker = nil
	end
	local recipes, categoryCache = {}, {}
	if #ids == 0 then
		FinishCapture(skillLineID, profInfo, recipes, 0)
		return
	end
	local sourceCount = #ids
	scanTicker = ns.RunSliced("ProfessionBrowse: capture recipes", sourceCount, function(index)
		local recipe = CaptureRecipe(PositiveInteger(ids[index]), categoryCache)
		if recipe then
			recipes[#recipes + 1] = recipe
		end
	end, ns.Measured("ProfessionBrowse: finish capture", function()
		scanTicker = nil
		FinishCapture(skillLineID, profInfo, recipes, sourceCount)
	end), SCAN_BUDGET)
end

local scanForce = false
local function ScheduleScan(force)
	if not (ProfessionBrowse.db.enabled and IsOwnProfessionWindow()) then
		CancelScan()
		return
	end
	if force then
		scanForce = true
	end
	if scanQueued then
		return
	end
	scanQueued = true
	ns.NextFrame("ProfessionBrowse: schedule capture", function()
		if not scanQueued then
			return
		end
		local forced = scanForce
		scanForce = false
		RunScan(forced)
	end)
end

---------------------------------------------------------------------------
-- Live material evaluation, filtering and Workshop conversion
---------------------------------------------------------------------------
local function FlattenBags(bags)
	local totals = {}
	if PlainTable(bags) then
		for _, bag in pairs(bags) do
			if PlainTable(bag) then
				for id, count in pairs(bag) do
					totals[id] = (totals[id] or 0) + count
				end
			end
		end
	end
	return totals
end

local function EvaluateRecipe(recipe, bagTotals, bankStock)
	local slots = recipe.ingredients
	if not PlainTable(slots) or #slots == 0 then
		local count = recipe.unknownReagent and 0 or 1
		return {
			craftable = count,
			craftableBags = count,
			hasAnyMaterial = count > 0,
			usesBank = false,
			slots = {},
		}
	end
	local craftable, craftableBags = math.huge, math.huge
	local hasAny, usesBank = false, false
	local details = {}
	for index, slot in ipairs(slots) do
		local qty = PositiveInteger(slot.qty) or 1
		local inBags, inBank = 0, 0
		local primaryID = slot.id or (slot.ids and slot.ids[1])
		if slot.ids then
			for _, id in ipairs(slot.ids) do
				inBags = inBags + (bagTotals[id] or 0)
				if bankStock then
					inBank = inBank + (bankStock[id] or 0)
				end
			end
		elseif primaryID then
			inBags = bagTotals[primaryID] or 0
			if bankStock then
				inBank = bankStock[primaryID] or 0
			end
		end
		local total = inBags + inBank
		if total > 0 then hasAny = true end
		if inBank > 0 then usesBank = true end
		craftableBags = math.min(craftableBags, math.floor(inBags / qty))
		craftable = math.min(craftable, math.floor(total / qty))
		details[index] = {
			itemID = primaryID,
			itemIDs = slot.ids,
			required = qty,
			bags = inBags,
			bank = bankStock and inBank or nil,
			total = total,
			enough = total >= qty,
		}
	end
	if recipe.unknownReagent then
		craftable, craftableBags = 0, 0
	end
	return {
		craftable = craftable == math.huge and 0 or craftable,
		craftableBags = craftableBags == math.huge and 0 or craftableBags,
		hasAnyMaterial = hasAny,
		usesBank = usesBank,
		slots = details,
	}
end

local function ItemNameCached(itemID, itemNameCache, missingItems)
	if not itemID then return end
	local cached = itemNameCache[itemID]
	if cached ~= nil then
		return cached ~= false and cached or nil
	end
	local name = C_Item and C_Item.GetItemInfo and PlainText(C_Item.GetItemInfo(itemID))
	if name then
		itemNameCache[itemID] = name
		return name
	end
	itemNameCache[itemID] = false
	if missingItems then
		missingItems[itemID] = true
	end
end

local function MatchesQuery(recipe, query, itemNameCache, missingItems)
	if not query or query == "" then
		return true
	end
	if recipe.name:lower():find(query, 1, true) then
		return true
	end
	if recipe.categoryName and recipe.categoryName:lower():find(query, 1, true) then
		return true
	end
	for _, slot in ipairs(recipe.ingredients or {}) do
		if slot.ids then
			for _, id in ipairs(slot.ids) do
				local itemName = ItemNameCached(id, itemNameCache, missingItems)
				if itemName and itemName:lower():find(query, 1, true) then
					return true
				end
			end
		elseif slot.id then
			local itemName = ItemNameCached(slot.id, itemNameCache, missingItems)
			if itemName and itemName:lower():find(query, 1, true) then
				return true
			end
		end
	end
	return false
end

local function BuildDisplayRows(cachedProfession, filter, collapsed, bagTotals, bankStock, missingItems)
	local rows, evalByID = {}, {}
	if not (PlainTable(cachedProfession) and PlainTable(cachedProfession.recipes)) then
		return rows, evalByID
	end
	local query = filter and PlainText(filter.query) and strtrim(filter.query):lower() or ""
	local onlyMakeable = filter and filter.onlyMakeable
	local onlySkillUp = filter and filter.onlySkillUp
	local withMaterials = filter and filter.withMaterials
	local itemNameCache = {}
	local groups, groupList = {}, {}

	for _, recipe in ipairs(cachedProfession.recipes) do
		local keep = true
		if onlySkillUp and not (recipe.canSkillUp and recipe.difficulty and recipe.difficulty < 3) then
			keep = false
		end
		local eval
		if keep then
			eval = EvaluateRecipe(recipe, bagTotals, bankStock)
			if onlyMakeable and eval.craftable <= 0 then
				keep = false
			elseif withMaterials and not onlyMakeable and not eval.hasAnyMaterial then
				keep = false
			end
		end
		if keep and not MatchesQuery(recipe, query, itemNameCache, missingItems) then
			keep = false
		end
		if keep then
			evalByID[recipe.id] = eval
			local catKey = ("%05d:%s"):format(recipe.categoryOrder or 9999, recipe.categoryName or L.PROFBROWSE_UNCATEGORIZED)
			local group = groups[catKey]
			if not group then
				group = {
					key = catKey,
					name = recipe.categoryName or L.PROFBROWSE_UNCATEGORIZED,
					order = recipe.categoryOrder or 9999,
					recipes = {},
				}
				groups[catKey] = group
				groupList[#groupList + 1] = group
			end
			group.recipes[#group.recipes + 1] = recipe
		end
	end

	table.sort(groupList, function(a, b)
		if a.order ~= b.order then return a.order < b.order end
		return a.name < b.name
	end)

	for _, group in ipairs(groupList) do
		local isCollapsed = query == "" and collapsed and collapsed[group.key] == true or false
		rows[#rows + 1] = {
			kind = "category",
			key = group.key,
			name = group.name,
			count = #group.recipes,
			collapsed = isCollapsed,
		}
		if not isCollapsed then
			for _, recipe in ipairs(group.recipes) do
				rows[#rows + 1] = {
					kind = "recipe",
					recipe = recipe,
					eval = evalByID[recipe.id],
				}
			end
		end
	end
	return rows, evalByID
end

local function BuildWorkshopRecipe(recipe)
	if not PlainTable(recipe) or recipe.unknownReagent then
		return
	end
	local recipeType = ns.Number(recipe.recipeType)
	local types = Enum and Enum.TradeskillRecipeType
	if types and recipeType and recipeType ~= types.Item and recipeType ~= types.Enchant then
		return
	end
	local ingredients = {}
	for _, slot in ipairs(recipe.ingredients or {}) do
		local itemID = PositiveInteger(slot.id or (slot.ids and slot.ids[1]))
		local qty = PositiveInteger(slot.qty)
		if not (itemID and qty) then
			return
		end
		ingredients[itemID] = (ingredients[itemID] or 0) + qty
	end
	local level = PositiveInteger(recipe.level)
	local key = level and ("%d:%d"):format(recipe.id, level) or tostring(recipe.id)
	return {
		key = key,
		name = recipe.name,
		level = level,
		icon = PositiveInteger(recipe.icon),
		outputItemID = PositiveInteger(recipe.outputItemID),
		yield = PositiveInteger(recipe.yield) or 1,
		ingredients = ingredients,
	}
end

local function PickInitialProfession(professions, requestedSkillLine, lastSelected)
	if #professions == 0 then
		return
	end
	if requestedSkillLine then
		for _, prof in ipairs(professions) do
			if prof.skillLineID == requestedSkillLine then
				return prof.skillLineID
			end
		end
	end
	-- When Blizzard's profession window is open (e.g. Smelting), default to another learned profession.
	local openSkill = ProfessionsFrame and ProfessionsFrame:IsShown() and CurrentOpenSkillLine()
	if openSkill then
		if lastSelected and lastSelected ~= openSkill then
			for _, prof in ipairs(professions) do
				if prof.skillLineID == lastSelected then
					return lastSelected
				end
			end
		end
		for _, prof in ipairs(professions) do
			if prof.skillLineID ~= openSkill then
				return prof.skillLineID
			end
		end
	end
	if lastSelected then
		for _, prof in ipairs(professions) do
			if prof.skillLineID == lastSelected then
				return lastSelected
			end
		end
	end
	return professions[1].skillLineID
end

-- Only called on explicit user click when no crafting cast is active and out of combat.
local function SwitchToProfession(skillLineID, recipeID)
	if InCombatLockdown() or GetActiveCraft().active then
		return false
	end
	if type(ProfessionsFrame_LoadUI) == "function" and not ProfessionsFrame then
		ProfessionsFrame_LoadUI()
	end
	if recipeID and C_TradeSkillUI and C_TradeSkillUI.OpenRecipe then
		C_TradeSkillUI.OpenRecipe(recipeID)
		return true
	end
	if skillLineID and C_TradeSkillUI and C_TradeSkillUI.OpenTradeSkill then
		return C_TradeSkillUI.OpenTradeSkill(skillLineID) ~= false
	end
	return false
end

local function GetStock()
	local bags, bank, recorded = BankView.GetCraftingStock()
	return FlattenBags(bags), bank, recorded
end

local function ScheduleForcedScan()
	ScheduleScan(true)
end

local function ScheduleUpdateScan()
	ScheduleScan(false)
end

function ProfessionBrowse:OnOptionChanged()
	local enabled = self.db.enabled
	self:ToggleEvent("TRADE_SKILL_SHOW", enabled, ScheduleForcedScan)
	self:ToggleEvent("TRADE_SKILL_LIST_UPDATE", enabled, ScheduleUpdateScan)
	self:ToggleEvent("TRADE_SKILL_DATA_SOURCE_CHANGED", enabled, ScheduleForcedScan)
	self:ToggleEvent("NEW_RECIPE_LEARNED", enabled, ScheduleForcedScan)
	self:ToggleEvent("TRADE_SKILL_CLOSE", enabled, CancelScan)
	self:ToggleEvent("SKILL_LINES_CHANGED", enabled, function()
		PruneUnlearned()
		if P.OnProfessionsChanged then P.OnProfessionsChanged() end
	end)
	if not enabled then
		CancelScan()
	else
		PruneUnlearned()
		if CurrentOpenSkillLine() then
			ScheduleScan(true)
		end
	end
	if P.OnOptionChangedUI then
		P.OnOptionChangedUI(enabled)
	end
end

function ProfessionBrowse:OnLogin()
	self:OnOptionChanged()
	if P.InitUI then
		P.InitUI()
	end
end

P.BuildDisplayRows = BuildDisplayRows
P.BuildWorkshopRecipe = BuildWorkshopRecipe
P.CancelScan = CancelScan
P.CaptureRecipe = CaptureRecipe
P.CurrentOpenSkillLine = CurrentOpenSkillLine
P.EvaluateRecipe = EvaluateRecipe
P.FlattenBags = FlattenBags
P.GetActiveCraft = GetActiveCraft
P.GetStock = GetStock
P.IsOwnProfessionWindow = IsOwnProfessionWindow
P.ListProfessions = ListProfessions
P.MINING_SKILL = MINING_SKILL
P.PickInitialProfession = PickInitialProfession
P.PlainText = PlainText
P.PositiveInteger = PositiveInteger
P.PruneUnlearned = PruneUnlearned
P.RunScan = RunScan
P.SMELTING_SPELL = SMELTING_SPELL
P.ScheduleScan = ScheduleScan
P.SwitchToProfession = SwitchToProfession
