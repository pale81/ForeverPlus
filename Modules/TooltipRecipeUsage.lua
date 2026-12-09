local _, ns = ...
local P, L = ns.TooltipPrivate, ns.L
local Tooltip = ns:GetModule("Tooltip")
local MAX_RECIPES_PER_PROFESSION = 5
local professionNames = {}

local function RecipeGroups(data)
	if type(data) ~= "table" or P.IsSecretData(data) then
		return
	end
	local itemID = ns.Number(data.id)
	return itemID and ns.RecipeUsage[itemID]
end

local function ReadableParent(frame)
	if not ns.Secret(frame) and frame and not frame:IsForbidden() then
		local parent = frame:GetParent()
		if not ns.Secret(parent) and parent and not parent:IsForbidden() then
			return parent
		end
	end
end

local function SupportsRecipeUsage(tooltip)
	if tooltip == GameTooltip then
		-- The enchant target appends an interaction hint that a data rebuild would drop.
		local slot = ReadableParent(tooltip:GetOwner())
		local form = ReadableParent(ReadableParent(slot))
		return not form or form.enchantSlot ~= slot
	end
	return tooltip == ItemRefTooltip
end

local function PlainName(name)
	return type(name) == "string" and not ns.Secret(name) and name ~= "" and name or nil
end

local function ProfessionName(skillLineID)
	if not professionNames[skillLineID] then
		local info = C_TradeSkillUI.GetProfessionInfoBySkillLineID(skillLineID)
		local name = type(info) == "table" and not P.IsSecretData(info) and PlainName(info.professionName)
		professionNames[skillLineID] = name or L.TOOLTIP_RECIPE_PROFESSIONS[skillLineID]
	end
	return professionNames[skillLineID]
end

local function GroupLine(group)
	local recipes = {}
	for index = 2, math.min(#group, 2 * MAX_RECIPES_PER_PROFESSION), 2 do
		local name = PlainName(C_Spell.GetSpellName(group[index]))
		if name then
			recipes[#recipes + 1] = L.TOOLTIP_RECIPE_QUANTITY:format(name, group[index + 1])
		end
	end
	if #recipes == 0 then
		return
	end
	local more = (#group - 1) / 2 - #recipes
	if more > 0 then
		recipes[#recipes + 1] = L.TOOLTIP_RECIPE_MORE:format(more)
	end
	return {
		left = L.TOOLTIP_RECIPE_GROUP:format(ProfessionName(group[1]), table.concat(recipes, " · ")),
		wrap = true,
	}
end

function P.RecipeUsageLines(tooltip, data)
	if not Tooltip.db.recipeUsage or not IsShiftKeyDown() or (tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip) then
		return
	end
	local groups = RecipeGroups(data)
	if not groups or not SupportsRecipeUsage(tooltip) then
		return
	end
	local primary = tooltip:GetPrimaryTooltipData()
	if P.IsSecretData(primary) or primary ~= data then
		return
	end
	local lines = {}
	for _, group in ipairs(groups) do
		local line = GroupLine(group)
		if line then
			lines[#lines + 1] = line
		end
	end
	if #lines > 0 then
		table.insert(lines, 1, { left = L.TOOLTIP_RECIPE_HEADER, lc = { NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b } })
		return lines
	end
end

function P.IsRecipeUsageTooltip(tooltip)
	if tooltip and tooltip:IsShown() and not tooltip:IsForbidden() then
		local data = tooltip:GetPrimaryTooltipData()
		return RecipeGroups(data) ~= nil and ns.Number(data.type) == Enum.TooltipDataType.Item and SupportsRecipeUsage(tooltip)
	end
	return false
end

---------------------------------------------------------------------------
-- Reagent skill-up icon: marks crafting materials usable in a learned
-- recipe that can still raise one of this character's professions.
---------------------------------------------------------------------------
local THRESHOLD_MAX = {
	optimal = 0,
	medium = 1,
	easy = 2,
}

local SKILLUP_ATLAS = {
	[0] = "Professions-Icon-Skill-High",
	[1] = "Professions-Icon-Skill-Medium",
	[2] = "Professions-Icon-Skill-Low",
}

local SKILLUP_TAG_PATTERN = "%s*|A:Professions%-Icon%-Skill%-[^|]+|a$"
local scanTimer, scanTicker
local SCAN_BUDGET = 0.5 -- ms per frame, plus at most one recipe

local function NormalizeDifficulty(relativeDifficulty)
	local difficulty = Enum and Enum.TradeskillRelativeDifficulty
	if difficulty then
		if relativeDifficulty == difficulty.Optimal then
			return 0
		elseif relativeDifficulty == difficulty.Medium then
			return 1
		elseif relativeDifficulty == difficulty.Easy then
			return 2
		end
		return nil
	end
	if relativeDifficulty == 0 or relativeDifficulty == 1 or relativeDifficulty == 2 then
		return relativeDifficulty
	end
	return nil
end

local function SkillUpIconMarkup(difficulty)
	local atlas = SKILLUP_ATLAS[difficulty]
	if not atlas then
		return nil
	end
	if type(CreateAtlasMarkup) == "function" then
		return CreateAtlasMarkup(atlas, 0, 0)
	end
	return "|A:" .. atlas .. ":0:0|a"
end

local function ActiveProfessions()
	if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then
		return nil
	end
	local active = {}
	for _, index in pairs({ GetProfessions() }) do
		if index then
			local _, _, rank, maxRank, _, _, skillLine = GetProfessionInfo(index)
			skillLine = ns.Number(skillLine)
			if skillLine then
				rank = ns.Number(rank) or 0
				maxRank = ns.Number(maxRank) or 0
				active[skillLine] = maxRank == 0 or rank < maxRank
			end
		end
	end
	return active
end

local function PruneSkillUpProfessions()
	local saved = Tooltip.cdb and Tooltip.cdb.skillUpReagents
	if type(saved) ~= "table" then
		return
	end
	local active = ActiveProfessions()
	if not active then
		return
	end
	for skillLineID in pairs(saved) do
		if active[skillLineID] == nil then
			saved[skillLineID] = nil
		end
	end
end

local function IsOwnProfessionWindow()
	if not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs and C_TradeSkillUI.GetRecipeInfo and C_TradeSkillUI.GetRecipeSchematic) then
		return false
	end
	if C_TradeSkillUI.IsTradeSkillReady and not C_TradeSkillUI.IsTradeSkillReady() then
		return false
	end
	if C_TradeSkillUI.IsTradeSkillLinked and C_TradeSkillUI.IsTradeSkillLinked() then
		return false
	end
	if C_TradeSkillUI.IsTradeSkillGuild and C_TradeSkillUI.IsTradeSkillGuild() then
		return false
	end
	if C_TradeSkillUI.IsNPCCrafting and C_TradeSkillUI.IsNPCCrafting() then
		return false
	end
	if C_TradeSkillUI.IsRuneforging and C_TradeSkillUI.IsRuneforging() then
		return false
	end
	return true
end

local function CurrentSkillLine()
	if not IsOwnProfessionWindow() then
		return
	end
	local profInfo = C_TradeSkillUI.GetBaseProfessionInfo and C_TradeSkillUI.GetBaseProfessionInfo()
	if type(profInfo) == "table" and not P.IsSecretData(profInfo) then
		return ns.Number(profInfo.professionID)
	end
end

local function CancelSkillUpScan()
	if scanTimer then
		scanTimer:Cancel()
		scanTimer = nil
	end
	if scanTicker then
		scanTicker:Cancel()
		scanTicker = nil
	end
end

local function ReadSkillUpRecipe(reagents, recipeID)
	local info = recipeID and C_TradeSkillUI.GetRecipeInfo(recipeID)
	if type(info) ~= "table" or P.IsSecretData(info) then
		return false
	end
	local diff = info.learned and info.canSkillUp and info.craftable ~= false
		and not info.disabled and not info.isRecraft and not info.isGatheringRecipe
		and NormalizeDifficulty(info.relativeDifficulty)
	if not diff then
		return true
	end
	local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
	local slots = type(schematic) == "table" and not P.IsSecretData(schematic) and schematic.reagentSlotSchematics
	if type(slots) ~= "table" or P.IsSecretData(slots) then
		return false
	end
	for _, slot in ipairs(slots) do
		local qty = ns.Number(slot.quantityRequired)
		if slot.required and qty and qty > 0 and type(slot.reagents) == "table" then
			for _, reagent in ipairs(slot.reagents) do
				local itemID = ns.Number(reagent.itemID)
				if itemID and (reagents[itemID] == nil or diff < reagents[itemID]) then
					reagents[itemID] = diff
				end
			end
		end
	end
	return true
end

local function ScanSkillUpReagents()
	local skillLineID = Tooltip.db.reagentSkillUp and Tooltip.cdb and CurrentSkillLine()
	if not skillLineID then
		return
	end
	local ids = C_TradeSkillUI.GetAllRecipeIDs()
	if type(ids) ~= "table" or P.IsSecretData(ids) then
		return
	end
	local reagents = {}
	local count, completed = #ids, 0
	scanTicker = ns.RunSliced("Tooltip: skill-up reagents", count, function(index)
		if ReadSkillUpRecipe(reagents, ns.Number(ids[index])) then
			completed = completed + 1
		end
	end, function()
		scanTicker = nil
		if completed ~= count or not Tooltip.db.reagentSkillUp or CurrentSkillLine() ~= skillLineID then
			return
		end
		local saved = Tooltip.cdb.skillUpReagents
		if type(saved) ~= "table" then
			saved = {}
			Tooltip.cdb.skillUpReagents = saved
		end
		saved[skillLineID] = reagents
	end, SCAN_BUDGET)
end

local function ScheduleSkillUpScan()
	CancelSkillUpScan()
	scanTimer = ns.NewTimer("Tooltip: start skill-up reagent scan", 0.15, function()
		scanTimer = nil
		ScanSkillUpReagents()
	end)
end

local function BestReagentSkillUp(itemID)
	local saved = Tooltip.cdb and Tooltip.cdb.skillUpReagents
	if type(saved) ~= "table" then
		return nil
	end
	local maxDiff = THRESHOLD_MAX[Tooltip.db.reagentSkillUpMin]
	if maxDiff == nil then
		maxDiff = 2
	end
	local active = ActiveProfessions()
	local best
	for skillLineID, reagents in pairs(saved) do
		if type(reagents) == "table" and (active == nil or active[skillLineID] == true) then
			local diff = reagents[itemID]
			if type(diff) == "number" and diff <= maxDiff and (best == nil or diff < best) then
				best = diff
				if best == 0 then
					break
				end
			end
		end
	end
	return best
end

function P.ApplyReagentSkillUpIcon(tooltip, data)
	if not Tooltip.db.reagentSkillUp or ns.IsShoppingTooltip(tooltip) then
		return
	end
	if type(data) ~= "table" or P.IsSecretData(data) then
		return
	end
	local itemID = ns.Number(data.id)
	if not itemID then
		return
	end
	local diff = BestReagentSkillUp(itemID)
	if not diff then
		return
	end
	local icon = SkillUpIconMarkup(diff)
	if not icon then
		return
	end
	local titleLine = tooltip.GetLeftLine and tooltip:GetLeftLine(1)
	if not titleLine or (titleLine.IsForbidden and titleLine:IsForbidden()) then
		return
	end
	local text = titleLine:GetText()
	if type(text) ~= "string" or ns.Secret(text) or text == "" then
		return
	end
	local base = text:gsub(SKILLUP_TAG_PATTERN, "")
	titleLine:SetText(base .. " " .. icon)
end

P.ScanSkillUpReagents = ScanSkillUpReagents
P.ScheduleSkillUpScan = ScheduleSkillUpScan
P.CancelSkillUpScan = CancelSkillUpScan
P.PruneSkillUpProfessions = PruneSkillUpProfessions
P.BestReagentSkillUp = BestReagentSkillUp
