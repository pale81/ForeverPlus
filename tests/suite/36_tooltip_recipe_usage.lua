(function()
	local module = ns:GetModule("Tooltip")
	local onItem = uv(module.OnInitialize, "OnItemTooltip")
	local onShift = uv(module.OnLogin, "OnShiftChanged")
	local savedTooltip, savedItemRef, savedShopping = GameTooltip, ItemRefTooltip, ShoppingTooltip1
	local savedShift, savedSecrets, savedSecretTable = IsShiftKeyDown, issecretvalue, issecrettable
	local savedSpell, savedTradeSkill = C_Spell.GetSpellName, C_TradeSkillUI
	local savedShiftInfo, savedRecipeUsage = module.db.shiftInfo, module.db.recipeUsage
	local savedTooltipTypes = Enum.TooltipDataType
	local savedGetProfessions, savedGetProfessionInfo = GetProfessions, GetProfessionInfo
	Enum.TooltipDataType = { Item = 0, Unit = 2 }
	GetProfessions = function() return 1 end
	GetProfessionInfo = function() return "Engineering", 0, 50, 150, 0, 0, 202 end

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
	local displayed, lines = text(GameTooltip), GameTooltip.lines
	local professions = ns.L.TOOLTIP_RECIPE_PROFESSIONS
	assert(GameTooltip.refreshed == 1 and lines[2] == header
		and lines[3] == professions[202] .. ns.L.TOOLTIP_RECIPE_MORE:format(1)
		and lines[4] == "Recipe 1266905" .. ns.L.TOOLTIP_RECIPE_QUANTITY:format(1)
		and lines[8] == "Recipe 3926" .. ns.L.TOOLTIP_RECIPE_QUANTITY:format(2),
		"own profession comes first, one recipe per line with up to five recipes and the overflow count")
	assert(lines[9] == professions[129] and lines[12] == professions[164]
		and displayed:find("Recipe 2963" .. ns.L.TOOLTIP_RECIPE_QUANTITY:format(2), 1, true)
		and not displayed:find("Recipe 8339", 1, true),
		"other professions follow in data order without an overflow note when complete")
	assert(ItemRefTooltip.refreshed == 1 and text(ItemRefTooltip):find("Client profession", 1, true)
		and text(ItemRefTooltip):find("Recipe 2657" .. ns.L.TOOLTIP_RECIPE_QUANTITY:format(1), 1, true),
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
	GetProfessions, GetProfessionInfo = savedGetProfessions, savedGetProfessionInfo
	print("Shift recipe usage tooltips OK")
end)();

(function()
	local module = ns:GetModule("Tooltip")
	local P = ns.TooltipPrivate
	local onItem = uv(module.OnInitialize, "OnItemTooltip")
	local savedTradeSkill = C_TradeSkillUI
	local savedGetProfessions, savedGetProfessionInfo = GetProfessions, GetProfessionInfo
	local savedCreateAtlasMarkup = CreateAtlasMarkup
	local savedDiff = Enum.TradeskillRelativeDifficulty
	local savedTooltipTypes = Enum.TooltipDataType
	local savedSkillUp, savedMin = module.db.reagentSkillUp, module.db.reagentSkillUpMin
	local savedCdb = module.cdb.skillUpReagents

	Enum.TooltipDataType = { Item = 0, Unit = 2 }
	Enum.TradeskillRelativeDifficulty = { Optimal = 0, Medium = 1, Easy = 2, Trivial = 3 }
	CreateAtlasMarkup = function(atlas, w, h)
		return ("|A:%s:%d:%d|a"):format(atlas, w or 0, h or 0)
	end

	local profRanks = { [164] = { 100, 150 }, [197] = { 150, 150 } }
	GetProfessions = function() return 1, 2 end
	GetProfessionInfo = function(idx)
		local skillLine = idx == 1 and 164 or 197
		local r = profRanks[skillLine]
		if not r then return nil end
		return "Prof", 0, r[1], r[2], 0, 0, skillLine
	end

	local recipes = {
		[1] = { learned = true, canSkillUp = true, relativeDifficulty = 2 }, -- green: copper (2770)
		[2] = { learned = true, canSkillUp = true, relativeDifficulty = 1 }, -- yellow: tin (2771) + copper (2770)
		[3] = { learned = true, canSkillUp = true, relativeDifficulty = 0 }, -- orange: iron (2772)
		[4] = { learned = false, canSkillUp = true, relativeDifficulty = 0 }, -- unlearned: mithril (3858)
		[5] = { learned = true, canSkillUp = false, relativeDifficulty = 0 }, -- cannot skill up: thorium (10620)
		[6] = { learned = true, canSkillUp = true, relativeDifficulty = 3 }, -- trivial: silver (2775)
	}
	local schematics = {
		[1] = { reagentSlotSchematics = {
			{ required = true, quantityRequired = 2, reagents = { { itemID = 2770 } } },
			{ required = false, quantityRequired = 1, reagents = { { itemID = 9999 } } },
		} },
		[2] = { reagentSlotSchematics = {
			{ required = true, quantityRequired = 1, reagents = { { itemID = 2771 }, { itemID = 2770 } } },
		} },
		[3] = { reagentSlotSchematics = { { required = true, quantityRequired = 1, reagents = { { itemID = 2772 } } } } },
		[4] = { reagentSlotSchematics = { { required = true, quantityRequired = 1, reagents = { { itemID = 3858 } } } } },
		[5] = { reagentSlotSchematics = { { required = true, quantityRequired = 1, reagents = { { itemID = 10620 } } } } },
		[6] = { reagentSlotSchematics = { { required = true, quantityRequired = 1, reagents = { { itemID = 2775 } } } } },
	}
	local linked = false
	C_TradeSkillUI = {
		IsTradeSkillReady = function() return true end,
		IsTradeSkillLinked = function() return linked end,
		IsTradeSkillGuild = function() return false end,
		IsNPCCrafting = function() return false end,
		IsRuneforging = function() return false end,
		GetBaseProfessionInfo = function() return { professionID = 164 } end,
		GetAllRecipeIDs = function() return { 1, 2, 3, 4, 5, 6 } end,
		GetRecipeInfo = function(id) return recipes[id] end,
		GetRecipeSchematic = function(id) return schematics[id] end,
	}

	module.cdb.skillUpReagents = {}
	module.db.reagentSkillUp = true
	linked = true
	P.ScanSkillUpReagents()
	assert(module.cdb.skillUpReagents[164] == nil, "linked profession window is ignored")

	linked = false
	WithMocks({ { _G, "RUN_TICKERS", true } }, P.ScanSkillUpReagents)
	P.CancelSkillUpScan()
	local bs = module.cdb.skillUpReagents[164]
	assert(bs and bs[2770] == 1 and bs[2771] == 1 and bs[2772] == 0, "best difficulty per reagent is stored")
	assert(bs[9999] == nil and bs[3858] == nil and bs[10620] == nil and bs[2775] == nil,
		"optional, unlearned, non-skillup and trivial recipes are ignored")

	-- Add a green-only reagent for blacksmithing and a maxed profession entry for tailoring.
	bs[2589] = 2
	module.cdb.skillUpReagents[197] = { [4306] = 0 } -- tailoring is at 150/150
	module.cdb.skillUpReagents[333] = { [10940] = 0 } -- unlearned profession

	local function makeTip(name)
		local line1 = { text = name, GetText = function(self) return self.text end, SetText = function(self, value) self.text = value end }
		local frame = NewFrame("GameTooltip")
		frame.GetLeftLine = function(_, index) return index == 1 and line1 or nil end
		frame.AddLine = function() end
		frame.AddDoubleLine = function() end
		frame.GetPrimaryTooltipData = function() return nil end
		return frame, line1
	end

	module.db.reagentSkillUp = true
	module.db.reagentSkillUpMin = "easy"
	local tip, line = makeTip("Copper Ore")
	onItem(tip, { id = 2770, type = 0, lines = {} })
	assert(line.text == "Copper Ore |A:Professions-Icon-Skill-Medium:0:0|a", "yellow icon shown for copper")
	onItem(tip, { id = 2770, type = 0, lines = {} })
	assert(line.text == "Copper Ore |A:Professions-Icon-Skill-Medium:0:0|a", "repeated tooltip call does not duplicate icon")

	tip, line = makeTip("Iron Ore")
	onItem(tip, { id = 2772, type = 0, lines = {} })
	assert(line.text == "Iron Ore |A:Professions-Icon-Skill-High:0:0|a", "orange icon shown for iron")

	tip, line = makeTip("Linen Cloth")
	onItem(tip, { id = 2589, type = 0, lines = {} })
	assert(line.text == "Linen Cloth |A:Professions-Icon-Skill-Low:0:0|a", "green icon shown when threshold is green")

	module.db.reagentSkillUpMin = "medium"
	tip, line = makeTip("Linen Cloth")
	onItem(tip, { id = 2589, type = 0, lines = {} })
	assert(line.text == "Linen Cloth", "green reagent hidden when threshold is yellow")

	module.db.reagentSkillUpMin = "optimal"
	tip, line = makeTip("Copper Ore")
	onItem(tip, { id = 2770, type = 0, lines = {} })
	assert(line.text == "Copper Ore", "yellow reagent hidden when threshold is orange")
	tip, line = makeTip("Iron Ore")
	onItem(tip, { id = 2772, type = 0, lines = {} })
	assert(line.text == "Iron Ore |A:Professions-Icon-Skill-High:0:0|a", "orange reagent shown when threshold is orange")

	module.db.reagentSkillUpMin = "easy"
	tip, line = makeTip("Silk Cloth")
	onItem(tip, { id = 4306, type = 0, lines = {} })
	assert(line.text == "Silk Cloth", "maxed profession does not show skill-up icon")

	P.PruneSkillUpProfessions()
	assert(module.cdb.skillUpReagents[333] == nil and module.cdb.skillUpReagents[164] ~= nil,
		"unlearned professions are pruned while learned ones remain")

	module.db.reagentSkillUp = false
	tip, line = makeTip("Iron Ore")
	onItem(tip, { id = 2772, type = 0, lines = {} })
	assert(line.text == "Iron Ore", "disabled option omits skill-up icon")

	C_TradeSkillUI = savedTradeSkill
	GetProfessions, GetProfessionInfo = savedGetProfessions, savedGetProfessionInfo
	CreateAtlasMarkup = savedCreateAtlasMarkup
	Enum.TradeskillRelativeDifficulty = savedDiff
	Enum.TooltipDataType = savedTooltipTypes
	module.db.reagentSkillUp, module.db.reagentSkillUpMin = savedSkillUp, savedMin
	module.cdb.skillUpReagents = savedCdb
	print("Reagent skill-up tooltip icon OK")
end)()
