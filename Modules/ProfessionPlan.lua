-- Recipes still to come, per profession, like "spells at the trainer": a visit to a profession trainer keeps
-- their whole list (also what needs more skill); the filter menu of the profession window switches them on below
-- the learned recipes in the window's own list, grouped by required skill.
-- Recipes that come from drops or merchants are not in a trainer's list and do not appear.
local _, ns = ...
local P = {} -- shared with the ProfessionPlan*.lua files after this one in ForeverPlus.toc
ns.ProfessionPlanPrivate = P
local L = ns.L
local BankView = ns:GetModule("BankView")

local ProfessionPlan = ns:NewModule("ProfessionPlan", {
	title = L.PROFPLAN_TITLE,
	order = 6.1,
	defaults = {
		upcoming = false, -- the unlearned section in the profession window (switched in its filter menu)
		preview = true,   -- recipes: Ctrl + click tries the product on, comparison arrow and rating for equipment
		efficientSkillUps = false,
		withMaterials = false,
		extraTabs = true,
	},
	charDefaults = {
		trainers = {}, -- profession name -> { { name, icon, skill, level, cost, known }, ... }
	},
})

local TRAINER_FILTERS = { "available", "unavailable", "used" }

local function Plain(value)
	return not ns.Secret(value) and value or nil
end

---------------------------------------------------------------------------
-- Recipe filters
---------------------------------------------------------------------------
local SKILL_UP_GROUP = -1
local SKILL_UP_LIMIT = 3

local function SkillUpFilterOn()
	return C_TradeSkillUI and C_TradeSkillUI.GetOnlyShowSkillUpRecipes
		and C_TradeSkillUI.GetOnlyShowSkillUpRecipes() and Professions.InLocalCraftingMode()
end

local function MaterialsFilterAvailable()
	return Professions and Professions.InLocalCraftingMode and Professions.InLocalCraftingMode()
		and not C_TradeSkillUI.GetOnlyShowMakeableRecipes()
end

local function LearnedRecipes(provider)
	local indices, recipes = {}, {}
	for _, node in provider:EnumerateEntireRange() do
		local recipe = node:GetData().recipeInfo
		if recipe and recipe.learned then
			local id = recipe.recipeID
			local index = indices[id]
			if not index then
				index = #recipes + 1
				indices[id] = index
				recipes[index] = recipe
			elseif recipes[index].favoritesInstance and not recipe.favoritesInstance then
				recipes[index] = recipe
			end
		end
	end
	return recipes
end

local function HighestLearnedRecipe(recipe)
	if recipe.nextRecipeID or recipe.previousRecipeID then
		return Professions.GetHighestLearnedRecipe(recipe)
	end
	return recipe
end

local BANK_REAGENT = "bank"

local function NewMaterialCheck()
	local bankStock = BankView.GetCraftingBankStock()
	local available = {}
	local function CheckItem(itemID)
		if bankStock then
			if (bankStock[itemID] or 0) > 0 then
				return BANK_REAGENT
			end
		else
			local total = ns.Number(C_Item.GetItemCount(itemID, true))
			local bags = ns.Number(C_Item.GetItemCount(itemID, false))
			if total and bags and total > bags then
				return BANK_REAGENT
			end
		end
		return ns.Number(ItemUtil.GetCraftingReagentCount(itemID, false), 0) > 0
	end
	return function(schematic)
		local found = false
		for _, slot in ipairs(schematic.reagentSlotSchematics) do
			if slot.required and slot.quantityRequired > 0 then
				for _, reagent in ipairs(slot.reagents) do
					local itemID = ns.Number(reagent.itemID)
					if itemID then
						if available[itemID] == nil then
							available[itemID] = CheckItem(itemID)
						end
						if available[itemID] == BANK_REAGENT then
							return BANK_REAGENT
						end
						found = found or available[itemID]
					end
				end
			end
		end
		return found
	end
end

local function ReagentCosts(schematic, priceFor)
	local units, cost, complete = 0, 0, true
	for _, slot in ipairs(schematic.reagentSlotSchematics) do
		local quantity = slot.quantityRequired
		if slot.required and quantity > 0 then
			units = units + quantity
			local best
			for _, reagent in ipairs(slot.reagents) do
				local price = reagent.itemID and priceFor(reagent.itemID)
				if price and (not best or price < best) then
					best = price
				end
			end
			if best then
				cost = cost + best * quantity
			else
				complete = false
			end
		end
	end
	return units, complete and cost or nil
end

local function BetterSkillUp(a, b)
	if a.score ~= b.score then
		if not a.score or not b.score then
			return a.score ~= nil
		end
		return a.score < b.score
	end
	if a.unitsPerPoint ~= b.unitsPerPoint then
		return a.unitsPerPoint < b.unitsPerPoint
	end
	return a.recipeInfo.recipeID < b.recipeInfo.recipeID
end

local function SkillUpScan(recipes, remaining, checkMaterials)
	-- Blizzard exposes difficulty bands. Use approximate odds for yellow and green.
	local difficulty = Enum.TradeskillRelativeDifficulty
	local odds = { [difficulty.Optimal] = 1, [difficulty.Medium] = 0.75, [difficulty.Easy] = 0.25 }
	local prices, rows = {}, {}
	local auction = ns:GetModule("Auction")
	local function PriceFor(itemID)
		if prices[itemID] == nil then
			prices[itemID] = auction.ReagentPrice(itemID) or false
		end
		return prices[itemID]
	end
	local function Scan(index)
		local base = recipes[index]
		if base.favoritesInstance then
			return
		end
		local recipe = HighestLearnedRecipe(base)
		if not recipe then
			return
		end
		local chance = odds[recipe.relativeDifficulty]
		if not chance or not recipe.canSkillUp or recipe.craftable == false or recipe.disabled
			or recipe.isRecraft or recipe.isGatheringRecipe then
			return
		end
		local schematic = C_TradeSkillUI.GetRecipeSchematic(recipe.recipeID, false)
		if not (schematic and schematic.reagentSlotSchematics) then
			return
		end
		local materials = checkMaterials and checkMaterials(schematic)
		if checkMaterials and not materials then
			return
		end
		local units, cost = ReagentCosts(schematic, PriceFor)
		local points = chance * math.min(remaining, math.max(1, recipe.numSkillUps or 1))
		local unitsPerPoint = units / points
		local row = {
			recipeInfo = base, units = units, cost = cost,
			unitsPerPoint = unitsPerPoint,
			bankReagent = materials == BANK_REAGENT,
			-- Fewer materials can offset a higher price, while cost remains the main factor.
			score = cost and cost / points * math.sqrt(math.max(1, unitsPerPoint)),
		}
		local position = #rows + 1
		while position > 1 and BetterSkillUp(row, rows[position - 1]) do
			position = position - 1
		end
		if position <= SKILL_UP_LIMIT then
			table.insert(rows, position, row)
			rows[SKILL_UP_LIMIT + 1] = nil
		end
	end
	return Scan, rows
end

local function AddSkillUpRows(provider, remaining, rows)
	local root = provider:GetRootNode()
	local originals = {}
	local nodes = provider:GetChildrenNodes()
	for i = #nodes, 1, -1 do
		originals[i] = root:Remove(nodes[i], true)
	end
	local top = provider:Insert({ fpPlan = "title", group = SKILL_UP_GROUP, dividerHeight = 24, text = L.PROFPLAN_EFFICIENT })
	if #rows == 0 then
		top:Insert({ fpPlan = "skillNote", dividerHeight = 36, text = remaining <= 0 and L.PROFPLAN_SKILL_CAP or L.PROFPLAN_SKILL_NONE })
	else
		for _, row in ipairs(rows) do
			top:Insert({ recipeInfo = row.recipeInfo, fpSkillUp = row })
		end
	end
	return top, originals
end

local function MaterialScan(recipes, checkMaterials)
	local matches = {}
	local function Scan(index)
		local base = recipes[index]
		local recipe = HighestLearnedRecipe(base)
		if recipe and not (recipe.isRecraft or recipe.isGatheringRecipe) then
			local schematic = C_TradeSkillUI.GetRecipeSchematic(recipe.recipeID, false)
			if schematic and schematic.reagentSlotSchematics then
				matches[base.recipeID] = checkMaterials(schematic) or nil
			end
		end
	end
	return Scan, matches
end

local function FilterMaterialRows(provider, matches)
	local keep, removed = {}, {}
	for _, node in provider:EnumerateEntireRange() do
		local recipe = node:GetData().recipeInfo
		if recipe and recipe.learned and matches[recipe.recipeID] then
			while node and not keep[node] do
				keep[node] = true
				node = node:GetParent()
			end
		end
	end
	local function Prune(parent)
		local children = parent:GetNodes()
		for index = #children, 1, -1 do
			local node = children[index]
			local data = node:GetData()
			if keep[node] then
				Prune(node)
			elseif not (keep[parent] and (data.topPadding or data.bottomPadding)) then
				parent:Remove(node, true)
				removed[#removed + 1] = { parent = parent, node = node, index = index }
			end
		end
	end
	Prune(provider:GetRootNode())
	return removed
end

-- Old trainer lists have only the name. Check the spell's profession before using a name match.
local function RecipeID(name, profession)
	local spellID = C_Spell.GetSpellIDForSpellIdentifier and ns.Number(C_Spell.GetSpellIDForSpellIdentifier(name))
	local info = spellID and C_TradeSkillUI.GetProfessionInfoByRecipeID and C_TradeSkillUI.GetProfessionInfoByRecipeID(spellID)
	if info and (Plain(info.professionName) == profession or Plain(info.parentProfessionName) == profession) then
		return spellID
	end
end

local function SavedTrainerLookup()
	local byProfession = {}
	for profession, list in pairs(ProfessionPlan.cdb.trainers or {}) do
		local map = {}
		for _, entry in ipairs(list) do
			if entry.name and (entry.recipeID or entry.link) then
				map[entry.name] = entry
			end
		end
		byProfession[profession] = map
	end
	return byProfession
end

local TRAINER_TOOLTIP_BUDGET = 1.5 -- ms before leaving optional lookups for later
local trainerScanTimer
local trainerTooltipMisses = {}
local trainerAttempt = 0

local function ReadTrainerRecipe(entry, profession, index)
	entry.recipeID = RecipeID(entry.name, profession)
	if entry.recipeID or not C_TooltipInfo.GetTrainerService then
		return
	end
	local tooltip = C_TooltipInfo.GetTrainerService(index)
	local id = tooltip and ns.Number(tooltip.id)
	if id and Plain(tooltip.type) == Enum.TooltipDataType.Item then
		entry.link = "item:" .. id
	else
		entry.recipeID = id
	end
end

local function ResolveTrainerTooltips(unresolved)
	local hasMisses = false
	for _, row in ipairs(unresolved) do
		local misses = trainerTooltipMisses[row.profession]
		row.lastAttempt = misses and misses[row.entry.name] or 0
		hasMisses = hasMisses or row.lastAttempt > 0
	end
	-- Try untouched rows first and rotate retries across visits when a tooltip has no ID.
	if hasMisses then
		table.sort(unresolved, function(a, b)
			if a.lastAttempt == b.lastAttempt then return a.index < b.index end
			return a.lastAttempt < b.lastAttempt
		end)
	end
	local started = debugprofilestop()
	for _, row in ipairs(unresolved) do
		if debugprofilestop() - started >= TRAINER_TOOLTIP_BUDGET then return end
		row.attempted = true
		local entry = row.entry
		ReadTrainerRecipe(entry, row.profession, row.index)
		local misses = trainerTooltipMisses[row.profession]
		if not (entry.recipeID or entry.link) then
			trainerAttempt = trainerAttempt + 1
			misses = misses or {}
			misses[entry.name] = trainerAttempt
			trainerTooltipMisses[row.profession] = misses
		elseif misses then
			misses[entry.name] = nil
		end
	end
end

local function CaptureTrainerRows(cachedByProfession, changedFilters)
	for _, filter in ipairs(TRAINER_FILTERS) do
		if not GetTrainerServiceTypeFilter(filter) then
			changedFilters[#changedFilters + 1] = filter
			SetTrainerServiceTypeFilter(filter, true)
		end
	end
	local found, unresolved = {}, {}
	for index = 1, GetNumTrainerServices() do
		local name, serviceType, icon = GetTrainerServiceInfo(index)
		name, serviceType = Plain(name), Plain(serviceType)
		if name and serviceType ~= "header" then
			local skillName, skillRank = GetTrainerServiceSkillReq(index)
			local line = GetTrainerServiceSkillLine and Plain(GetTrainerServiceSkillLine(index))
			local profession = line or Plain(skillName)
			if profession then
				local cached = cachedByProfession[profession] and cachedByProfession[profession][name]
				local entry = {
					name = name, icon = Plain(icon), skill = Plain(skillRank) or 0,
					level = GetTrainerServiceLevelReq and Plain(GetTrainerServiceLevelReq(index)) or 0,
					cost = GetTrainerServiceCost and Plain((GetTrainerServiceCost(index))) or 0,
					known = serviceType == "used" or nil,
					recipeID = cached and cached.recipeID, link = cached and cached.link,
				}
				if not entry.known and not (entry.recipeID or entry.link) then
					entry.link = GetTrainerServiceItemLink and ns.RecipeLink(GetTrainerServiceItemLink(index))
					if not entry.link then
						unresolved[#unresolved + 1] = { entry = entry, profession = profession, index = index }
					end
				end
				found[profession] = found[profession] or {}
				table.insert(found[profession], entry)
			end
		end
	end
	ResolveTrainerTooltips(unresolved)
	return found, unresolved
end

local function ScanTrainer()
	local trainerType = C_Trainer and C_Trainer.GetTrainerType and Plain(C_Trainer.GetTrainerType())
	if trainerType ~= Enum.TrainerType.Tradeskills then
		return
	end
	local cachedByProfession = SavedTrainerLookup()
	local changedFilters = {}
	-- Service indices depend on the current native filters. Restore them before yielding or saving.
	local ok, found, unresolved = pcall(CaptureTrainerRows, cachedByProfession, changedFilters)
	for _, filter in ipairs(changedFilters) do
		SetTrainerServiceTypeFilter(filter, false)
	end
	if not ok then
		error(found, 0)
	end
	local trainers = ProfessionPlan.cdb.trainers
	for profession, list in pairs(found) do
		trainers[profession] = list
	end
	local deferred = {}
	for _, row in ipairs(unresolved) do
		if not row.attempted then deferred[#deferred + 1] = row end
	end
	if #deferred > 0 then
		ns.RunSliced("ProfessionPlan: resolve trainer recipes", #deferred, function(index)
			local row = deferred[index]
			if trainers[row.profession] == found[row.profession] then
				row.entry.recipeID = RecipeID(row.entry.name, row.profession)
			end
		end)
	end
end

local function CancelTrainerScan()
	if trainerScanTimer then
		trainerScanTimer:Cancel()
		trainerScanTimer = nil
	end
end

function P.WatchTrainer(module)
	module:RegisterEvent("TRAINER_SHOW", function()
		CancelTrainerScan()
		trainerScanTimer = ns.NewTimer("ProfessionPlan: ScanTrainer", 0.3, function()
			trainerScanTimer = nil
			ScanTrainer()
		end)
	end)
	module:RegisterEvent("TRAINER_CLOSED", CancelTrainerScan)
end

-- For the ProfessionPlan*.lua files loaded after this one.
P.AddSkillUpRows = AddSkillUpRows
P.BANK_REAGENT = BANK_REAGENT
P.FilterMaterialRows = FilterMaterialRows
P.LearnedRecipes = LearnedRecipes
P.MaterialScan = MaterialScan
P.MaterialsFilterAvailable = MaterialsFilterAvailable
P.NewMaterialCheck = NewMaterialCheck
P.Plain = Plain
P.SkillUpFilterOn = SkillUpFilterOn
P.SkillUpScan = SkillUpScan
P.RecipeID = RecipeID
P.ScanTrainer = ScanTrainer
