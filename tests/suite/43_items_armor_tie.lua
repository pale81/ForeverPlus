-- Items without bonuses: the higher armor decides, even where the small armor weight leaves the ratings level.
(function()
	local savedProfile = upvalue(getW, "weights")
	local savedEquipped, savedEquippable = GetInventoryItemLink, C_Item.IsEquippableItem
	local savedInfo, savedStats, savedTooltip = C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_TooltipInfo.GetHyperlink
	C_TooltipInfo.GetHyperlink = function() return { lines = {} } end
	C_Item.GetItemInfoInstant = function(link)
		local item = ITEMS[link]
		return 1, nil, nil, item[1], nil, item[2], item[3]
	end
	C_Item.GetItemStats = function(link) return ITEMS[link][4] end
	local clear = uv(uv(itemsMod.OnOptionChanged, "QueueWeighRefresh"), "ClearWeighCaches")
	local worn, thicker, thinner, bonus = "plainCloak10", "plainCloak12", "plainCloak8", "intCloak9"
	ITEMS[worn] = { "INVTYPE_CLOAK", 4, 1, { RESISTANCE0_NAME = 10 } }
	ITEMS[thicker] = { "INVTYPE_CLOAK", 4, 1, { RESISTANCE0_NAME = 12 } }
	ITEMS[thinner] = { "INVTYPE_CLOAK", 4, 1, { RESISTANCE0_NAME = 8 } }
	ITEMS[bonus] = { "INVTYPE_CLOAK", 4, 1, { RESISTANCE0_NAME = 9, ITEM_MOD_INTELLECT_SHORT = 1 } }
	GetInventoryItemLink = function(_, slot) return slot == 15 and worn or nil end
	C_Item.IsEquippableItem = function() return true end
	setuv(getW, "weights", upvalue(getW, "WEIGHTS").MAGE[3])
	clear()

	local score, equippedScore = compare(thicker)
	assert(math.abs(score - equippedScore) <= 0.01, "two more armor stay within the tie of a caster's ratings")
	assert(ns.ItemLinkUpgradeState(thicker) == true, "the cloak with more armor is an upgrade")
	assert(BagComparisonState(0, 1, thinner) == "worse", "the cloak with less armor is worse")
	assert(ns.ItemLinkUpgradeState(worn) == false, "the same armor stays level")
	local winner = ns.CompareWinner(thicker, { worn })
	assert(winner == "hovered", "the comparison tooltip follows the armor")
	winner = ns.CompareWinner(thinner, { worn })
	assert(winner == "worn", "the comparison tooltip marks the worn cloak with more armor")
	assert(ns.ItemLinkUpgradeState(bonus) == true, "a bonus still outweighs one point less armor")

	ITEMS[worn][4], ITEMS[bonus][4] = { ITEM_MOD_INTELLECT_SHORT = 53 }, { ITEM_MOD_INTELLECT_SHORT = 112 }
	setuv(getW, "weights", { INT = 0.1 })
	clear()
	local gain, block, percent = ns.ItemLinkRating(bonus)
	assert(math.abs(gain - 5.9) < 0.001 and block == "ok" and math.floor(percent + 0.5) == 111,
		"the rated item gains 111 percent on its equipped counterpart")
	local savedGetItem, savedAddLine, savedShow = GameTooltip.GetItem, GameTooltip.AddLine, GameTooltip.Show
	local savedRating = itemsMod.db.upgradeScore
	local line, hovered = nil, bonus
	itemsMod.db.upgradeScore = true
	GameTooltip.GetItem = function() return nil, hovered end
	GameTooltip.AddLine = function(_, text) line = text end
	GameTooltip.Show = function() end
	ns.ItemsPrivate.AddScoreLine(GameTooltip)
	local spec = select(2, getW()) or ns.L.ITEMS_SCORE_DEFAULT
	assert(line == ns.L.ITEMS_SCORE_LINE:format(11.2, 5.3, "+5.9 (+111 %)", spec),
		"the equipment tooltip shows the point gain and the same percentage as the loot toast")

	ITEMS[worn][4], ITEMS[bonus][4] = { ITEM_MOD_INTELLECT_SHORT = 3130 }, { ITEM_MOD_INTELLECT_SHORT = 3567 }
	GetInventoryItemLink = function(_, slot) return slot == 15 and bonus or nil end
	hovered = worn
	clear()
	ns.ItemsPrivate.AddScoreLine(GameTooltip)
	assert(line == ns.L.ITEMS_SCORE_LINE:format(313, 356.7, "-43.7 (-12 %)", spec),
		"the equipment tooltip shows the signed percentage for a lower rating")

	ITEMS[bonus][4] = {}
	clear()
	ns.ItemsPrivate.AddScoreLine(GameTooltip)
	assert(line == ns.L.ITEMS_SCORE_LINE:format(313, 0, "+313.0", spec),
		"the equipment tooltip shows only points against a zero rating")
	itemsMod.db.upgradeScore = savedRating
	GameTooltip.GetItem, GameTooltip.AddLine, GameTooltip.Show = savedGetItem, savedAddLine, savedShow

	clear()
	ITEMS[worn], ITEMS[thicker], ITEMS[thinner], ITEMS[bonus] = nil, nil, nil, nil
	GetInventoryItemLink, C_Item.IsEquippableItem = savedEquipped, savedEquippable
	C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_TooltipInfo.GetHyperlink = savedInfo, savedStats, savedTooltip
	setuv(getW, "weights", savedProfile)
	print("armor decides between items without bonuses OK")
end)()
-- Lower usable armor type (e.g. starter cloth boots on a hunter, or leather at level 40):
-- compared while the slot is empty or wears no higher armor type, including grey items with more armor.
;(function()
	local isBest = upvalue(compare, "IsBestArmorType")
	local playerClassFn = upvalue(isBest, "PlayerClass")
	local savedClass = upvalue(playerClassFn, "playerClass")
	local savedProfile = upvalue(getW, "weights")
	local savedLevel, savedExists = UnitLevel, C_Item.DoesItemExist
	local savedEquipped, savedEquippable = GetInventoryItemLink, C_Item.IsEquippableItem
	local savedInfo, savedStats, savedTooltip = C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_TooltipInfo.GetHyperlink
	C_TooltipInfo.GetHyperlink = function() return { lines = {} } end
	C_Item.GetItemInfoInstant = function(link)
		local item = ITEMS[link]
		return 1, nil, nil, item[1], nil, item[2], item[3]
	end
	C_Item.GetItemStats = function(link) return ITEMS[link][4] end
	C_Item.IsEquippableItem = function() return true end
	local clear = uv(uv(itemsMod.OnOptionChanged, "QueueWeighRefresh"), "ClearWeighCaches")

	local starterCloth = "trapperClothBoots2"
	local greyCloth = "frayedClothShoes5"
	local leatherBoots = "hunterLeatherBoots4"
	local betterLeather = "hunterLeatherBoots12"
	ITEMS[starterCloth] = { "INVTYPE_FEET", 4, 1, { RESISTANCE0_NAME = 2 } }
	ITEMS[greyCloth] = { "INVTYPE_FEET", 4, 1, { RESISTANCE0_NAME = 5 } }
	ITEMS[leatherBoots] = { "INVTYPE_FEET", 4, 2, { RESISTANCE0_NAME = 4 } }
	ITEMS[betterLeather] = { "INVTYPE_FEET", 4, 2, { RESISTANCE0_NAME = 12 } }

	setuv(playerClassFn, "playerClass", "HUNTER")
	setuv(getW, "weights", upvalue(getW, "WEIGHTS").HUNTER[1])
	UnitLevel = function() return 3 end
	C_Item.DoesItemExist = function() return true end
	GetInventoryItemLink = function(_, slot) return slot == 8 and starterCloth or nil end
	clear()

	assert(ns.ItemLinkUpgradeState(greyCloth) == true, "grey cloth with more armor upgrades worn starter cloth")
	assert(BagComparisonState(0, 1, greyCloth) == true, "bag arrow marks grey cloth upgrade over worn cloth")
	assert(ns.CompareWinner(greyCloth, { starterCloth }) == "hovered", "comparison tooltip recommends grey cloth with 5 armor")

	-- Once leather is worn in that slot, cloth is ignored again even if it had more armor.
	GetInventoryItemLink = function(_, slot) return slot == 8 and leatherBoots or nil end
	clear()
	assert(ns.ItemLinkUpgradeState(greyCloth) == false, "cloth is not recommended once leather is worn")

	-- Empty slot: lower usable armor type counts as an upgrade.
	C_Item.DoesItemExist = function() return false end
	GetInventoryItemLink = function() return nil end
	clear()
	assert(ns.ItemLinkUpgradeState(greyCloth) == true, "empty slot recommends usable cloth")

	-- Equipped item still loading: CompareScores returns nil instead of caching false.
	C_Item.DoesItemExist = function() return true end
	GetInventoryItemLink = function() return nil end
	clear()
	assert(compare(greyCloth) == nil, "loading equipped item defers lower-armor comparison")

	-- Level 40 hunter (best = mail) still wearing leather: better leather upgrades, cloth does not.
	UnitLevel = function() return 40 end
	GetInventoryItemLink = function(_, slot) return slot == 8 and leatherBoots or nil end
	clear()
	assert(ns.ItemLinkUpgradeState(betterLeather) == true, "level 40 hunter wearing leather still gets leather upgrades")
	assert(ns.ItemLinkUpgradeState(greyCloth) == false, "level 40 hunter wearing leather ignores cloth")

	clear()
	ITEMS[starterCloth], ITEMS[greyCloth], ITEMS[leatherBoots], ITEMS[betterLeather] = nil, nil, nil, nil
	setuv(playerClassFn, "playerClass", savedClass)
	setuv(getW, "weights", savedProfile)
	UnitLevel, C_Item.DoesItemExist = savedLevel, savedExists
	GetInventoryItemLink, C_Item.IsEquippableItem = savedEquipped, savedEquippable
	C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_TooltipInfo.GetHyperlink = savedInfo, savedStats, savedTooltip
	print("lower armor type upgrades while worn slot is empty or same/lower OK")
end)()
