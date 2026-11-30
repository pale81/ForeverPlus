(function()
	local module = ns:GetModule("Tooltip")
	local onItem = uv(module.OnInitialize, "OnItemTooltip")
	local onShift = uv(module.OnLogin, "OnShiftChanged")
	local savedTooltip, savedItemRef, savedShopping = GameTooltip, ItemRefTooltip, ShoppingTooltip1
	local savedShift, savedSecrets, savedSecretTable = IsShiftKeyDown, issecretvalue, issecrettable
	local savedSpell, savedTradeSkill = C_Spell.GetSpellName, C_TradeSkillUI
	local savedShiftInfo, savedRecipeUsage = module.db.shiftInfo, module.db.recipeUsage
	local savedTooltipTypes = Enum.TooltipDataType
	Enum.TooltipDataType = { Item = 0, Unit = 2 }

	local function item(id)
		return { id = id, type = Enum.TooltipDataType.Item, lines = {} }
	end
	local function tip(data)
		local frame = NewFrame("GameTooltip")
		frame.AddLine = function(self, line) self.lines[#self.lines + 1] = line end
		frame.AddDoubleLine = function(self, left, right) self:AddLine(left .. right) end
		frame.GetOwner = function(self) return self.owner end
		frame.GetPrimaryTooltipData = function(self) return self.infoList[1].tooltipData end
		frame.RefreshData = function(self)
			self.lines = {}
			self.refreshed = self.refreshed + 1
			onItem(self, self:GetPrimaryTooltipData())
		end
		frame.infoList = { { tooltipData = data } }
		frame.lines, frame.refreshed = {}, 0
		frame:Show()
		return frame
	end
	local function text(tooltip)
		return table.concat(tooltip.lines, "\n")
	end

	local shift, nameReads = false, 0
	IsShiftKeyDown = function() return shift end
	C_Spell.GetSpellName = function(id)
		nameReads = nameReads + 1
		return "Recipe " .. id
	end
	C_TradeSkillUI = { GetProfessionInfoBySkillLineID = function(id)
		return id == 186 and { professionName = "Client profession" } or nil
	end }
	module.db.shiftInfo, module.db.recipeUsage = false, true
	local linen, copper, unrelated = item(2589), item(2770), item(1)
	GameTooltip, ItemRefTooltip, ShoppingTooltip1 = tip(linen), tip(copper), tip(copper)
	local header = ns.L.TOOLTIP_RECIPE_HEADER
	onItem(GameTooltip, linen)
	assert(nameReads == 0 and not text(GameTooltip):find(header, 1, true), "reagents require Shift")

	shift = true
	onShift(nil, nil, "LCTRL")
	assert(GameTooltip.refreshed == 0 and ItemRefTooltip.refreshed == 0, "other modifiers do not rebuild")
	onShift(nil, nil, "LSHIFT")
	local displayed = text(GameTooltip)
	assert(GameTooltip.refreshed == 1 and displayed:find(header, 1, true)
		and displayed:find(ns.L.TOOLTIP_RECIPE_PROFESSIONS[197], 1, true)
		and displayed:find(ns.L.TOOLTIP_RECIPE_QUANTITY:format("Recipe 2963", 2), 1, true)
		and displayed:find(ns.L.TOOLTIP_RECIPE_MORE:format(1), 1, true), "linen displays recipes, quantities and overflow")
	assert(ItemRefTooltip.refreshed == 1 and text(ItemRefTooltip):find("Client profession", 1, true)
		and text(ItemRefTooltip):find(ns.L.TOOLTIP_RECIPE_QUANTITY:format("Recipe 2657", 1), 1, true),
		"an open chat item link also refreshes and uses the client's profession name")
	onItem(ShoppingTooltip1, copper)
	assert(not text(ShoppingTooltip1):find(header, 1, true), "comparison tooltips omit recipe usage")

	module.db.recipeUsage = false
	module:OnOptionChanged("recipeUsage")
	assert(not text(GameTooltip):find(header, 1, true) and not text(ItemRefTooltip):find(header, 1, true),
		"disabling the option clears existing recipe lines")
	module.db.recipeUsage = true
	module:OnOptionChanged("recipeUsage")
	assert(text(GameTooltip):find(header, 1, true) and text(ItemRefTooltip):find(header, 1, true),
		"enabling the option restores the lines with Shift still held")
	shift = false
	onShift(nil, nil, "RSHIFT")
	assert(not text(GameTooltip):find(header, 1, true) and not text(ItemRefTooltip):find(header, 1, true),
		"releasing Shift clears both tooltips")

	local secretLines, secretData = {}, item(2770)
	issecretvalue = function(value) return value == copper.id end
	issecrettable = function(value) return value == secretLines or value == secretData end
	GameTooltip.infoList = { { tooltipData = unrelated } }
	ItemRefTooltip.infoList = { { tooltipData = copper } }
	local regularRefreshes, linkRefreshes = GameTooltip.refreshed, ItemRefTooltip.refreshed
	shift = true
	onShift(nil, nil, "LSHIFT")
	assert(GameTooltip.refreshed == regularRefreshes and ItemRefTooltip.refreshed == linkRefreshes,
		"unrelated items and secret item IDs do not trigger a rebuild")
	issecretvalue = savedSecrets
	GameTooltip.infoList[1].tooltipData = secretData
	ItemRefTooltip.infoList[1].tooltipData.lines = secretLines
	onShift(nil, nil, "LSHIFT")
	assert(GameTooltip.refreshed == regularRefreshes and ItemRefTooltip.refreshed == linkRefreshes,
		"secret tooltip tables and line data do not trigger a rebuild")

	local function child(parent)
		return { GetParent = function() return parent end, IsForbidden = function() return false end }
	end
	local schematic = child()
	local slots = child(schematic)
	schematic.enchantSlot = child(slots)
	GameTooltip.owner = child(schematic.enchantSlot)
	GameTooltip.infoList[1].tooltipData = item(2870) -- Shining Silver Breastplate (also a crafting reagent)
	assert(ns.RecipeUsage[2870], "the test item has genuine reagent uses")
	onItem(GameTooltip, GameTooltip:GetPrimaryTooltipData())
	onShift(nil, nil, "LSHIFT")
	assert(GameTooltip.refreshed == regularRefreshes and not text(GameTooltip):find(header, 1, true),
		"the profession target tooltip keeps its native interaction hint")

	GameTooltip, ItemRefTooltip, ShoppingTooltip1 = savedTooltip, savedItemRef, savedShopping
	IsShiftKeyDown, issecretvalue, issecrettable = savedShift, savedSecrets, savedSecretTable
	C_Spell.GetSpellName, C_TradeSkillUI = savedSpell, savedTradeSkill
	module.db.shiftInfo, module.db.recipeUsage = savedShiftInfo, savedRecipeUsage
	Enum.TooltipDataType = savedTooltipTypes
	print("Shift recipe usage tooltips OK")
end)()
