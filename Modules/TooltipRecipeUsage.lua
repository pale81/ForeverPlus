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
