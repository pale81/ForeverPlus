-- Items without bonuses: the higher armor decides, even where the small armor weight leaves the ratings level.
(function()
	local savedProfile = upvalue(getW, "weights")
	local savedEquipped, savedEquippable, savedInvCount = GetInventoryItemLink, C_Item.IsEquippableItem, GetInventoryItemCount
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
	local equipped = worn
	GetInventoryItemLink = function(_, slot) return slot == 15 and equipped or nil end
	GetInventoryItemCount = function() return 1 end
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

	-- Swap the plain cloaks from the reported comparison (3 and 5 armor).
	ITEMS[worn][4], ITEMS[thicker][4] = { RESISTANCE0_NAME = 3 }, { RESISTANCE0_NAME = 5 }
	clear()
	local side, _, percent = ns.CompareWinner(thicker, { worn })
	assert(side == "hovered" and percent == 67, "the comparison tooltip shows +67% for 5 vs. 3 armor")
	local state, arrowPercent = ns.TooltipItemArrow(thicker)
	assert(state == true and arrowPercent == percent, "the standalone tooltip shows the same upgrade")
	equipped = thicker
	clear()
	side, _, percent = ns.CompareWinner(worn, { thicker })
	assert(side == "worn" and percent == -67, "swapping the cloaks only changes the percentage sign")
	state, arrowPercent = ns.TooltipItemArrow(worn)
	assert(state == "worse" and arrowPercent == percent, "the standalone tooltip shows the same downgrade")
	assert(BagComparisonState(0, 1, worn) == "worse", "the swapped cloak gets a red bag arrow")
	equipped = worn

	ITEMS[worn][4], ITEMS[bonus][4] = { ITEM_MOD_INTELLECT_SHORT = 53 }, { ITEM_MOD_INTELLECT_SHORT = 112 }
	setuv(getW, "weights", { INT = 0.1 })
	clear()
	local gain, block, upgradePercent = ns.ItemLinkRating(bonus)
	assert(math.abs(gain - 5.9) < 0.001 and block == "ok" and upgradePercent == 111,
		"the rated item gains 111 percent on its equipped counterpart")
	local savedGetItem, savedAddLine, savedShow, savedShift = GameTooltip.GetItem, GameTooltip.AddLine, GameTooltip.Show, IsShiftKeyDown
	local savedRating = itemsMod.db.upgradeScore
	local line, hovered = nil, bonus
	itemsMod.db.upgradeScore = true
	GameTooltip.GetItem = function() return nil, hovered end
	GameTooltip.AddLine = function(_, text) line = text end
	GameTooltip.Show = function() end
	IsShiftKeyDown = function() return false end
	ns.ItemsPrivate.AddScoreLine(GameTooltip)
	assert(line == nil, "without Shift the item tooltip shows no rating line")
	IsShiftKeyDown = function() return true end
	ns.ItemsPrivate.AddScoreLine(GameTooltip)
	local spec = select(2, getW()) or ns.L.ITEMS_SCORE_DEFAULT
	assert(line == ns.L.ITEMS_SCORE_LINE:format(11.2, 5.3, "+5.9 (+111 %)", spec),
		"with Shift the equipment tooltip shows the point gain and the same percentage as the loot toast")

	equipped = bonus
	hovered = worn
	clear()
	ns.ItemsPrivate.AddScoreLine(GameTooltip)
	assert(line == ns.L.ITEMS_SCORE_LINE:format(5.3, 11.2, "-5.9 (-111 %)", spec),
		"the Shift rating line shows the opposite percentage for the same two items")

	ITEMS[bonus][4] = {}
	clear()
	ns.ItemsPrivate.AddScoreLine(GameTooltip)
	assert(line == ns.L.ITEMS_SCORE_LINE:format(5.3, 0, "+5.3", spec),
		"with Shift the equipment tooltip shows only points against a zero rating")
	IsShiftKeyDown = savedShift
	itemsMod.db.upgradeScore = savedRating
	GameTooltip.GetItem, GameTooltip.AddLine, GameTooltip.Show = savedGetItem, savedAddLine, savedShow

	clear()
	ITEMS[worn], ITEMS[thicker], ITEMS[thinner], ITEMS[bonus] = nil, nil, nil, nil
	GetInventoryItemLink, C_Item.IsEquippableItem, GetInventoryItemCount = savedEquipped, savedEquippable, savedInvCount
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
	local savedEquipped, savedEquippable, savedInvCount = GetInventoryItemLink, C_Item.IsEquippableItem, GetInventoryItemCount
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
	GetInventoryItemLink, C_Item.IsEquippableItem, GetInventoryItemCount = savedEquipped, savedEquippable, savedInvCount
	C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_TooltipInfo.GetHyperlink = savedInfo, savedStats, savedTooltip
	print("lower armor type upgrades while worn slot is empty or same/lower OK")
end)()

-- Tooltip arrows + signed percentages appear on all item tooltips (not only comparison tooltips)
-- for all currently or future usable items; item ratings appear only while Shift is held.
;(function()
	local savedProfile = upvalue(getW, "weights")
	local savedEquipped, savedEquippable, savedInvCount = GetInventoryItemLink, C_Item.IsEquippableItem, GetInventoryItemCount
	local savedInfo, savedStats, savedTooltip, savedShift = C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_TooltipInfo.GetHyperlink, IsShiftKeyDown
	local savedMinLevel, savedLevelPat = ITEM_MIN_LEVEL, itemsMod.levelPattern
	local savedArrowOpt, savedPctOpt, savedScoreOpt = itemsMod.db.upgradeArrow, itemsMod.db.upgradePercent, itemsMod.db.upgradeScore
	local savedSections = ns.itemSections
	local clear = ns.ItemsPrivate.ClearWeighCaches
	local worn, better, worse, futureBetter, futureWorse, unusable =
		"tipWorn", "tipBetter", "tipWorse", "tipFutureBetter", "tipFutureWorse", "tipUnusable"
	ITEMS[worn] = { "INVTYPE_CLOAK", 4, 1, { ITEM_MOD_INTELLECT_SHORT = 100 } }
	ITEMS[better] = { "INVTYPE_CLOAK", 4, 1, { ITEM_MOD_INTELLECT_SHORT = 125 } }
	ITEMS[worse] = { "INVTYPE_CLOAK", 4, 1, { ITEM_MOD_INTELLECT_SHORT = 80 } }
	ITEMS[futureBetter] = { "INVTYPE_CLOAK", 4, 1, { ITEM_MOD_INTELLECT_SHORT = 150 } }
	ITEMS[futureWorse] = { "INVTYPE_CLOAK", 4, 1, { ITEM_MOD_INTELLECT_SHORT = 60 } }
	ITEMS[unusable] = { "INVTYPE_CLOAK", 4, 1, { ITEM_MOD_INTELLECT_SHORT = 200 } }
	C_Item.GetItemInfoInstant = function(link)
		local item = ITEMS[link]
		if not item then return nil end
		return 1, nil, nil, item[1], nil, item[2], item[3]
	end
	C_Item.GetItemStats = function(link) return ITEMS[link] and ITEMS[link][4] or {} end
	local redColor = { r = 1, g = 0.125, b = 0.125 }
	ITEM_MIN_LEVEL, itemsMod.levelPattern = "Requires Level %d", nil
	local levelText = ITEM_MIN_LEVEL:format(60)
	C_TooltipInfo.GetHyperlink = function(link)
		if link == futureBetter or link == futureWorse then
			return { lines = { { leftText = levelText, leftColor = redColor } } }
		elseif link == unusable then
			return { lines = { { leftText = "Classes: Warrior", leftColor = redColor } } }
		end
		return { lines = {} }
	end
	GetInventoryItemLink = function(_, slot) return slot == 15 and worn or nil end
	GetInventoryItemCount = function() return 1 end
	C_Item.IsEquippableItem = function(link) return ITEMS[link] ~= nil end
	setuv(getW, "weights", { INT = 1 })
	itemsMod.db.upgradeArrow, itemsMod.db.upgradePercent, itemsMod.db.upgradeScore = true, true, true
	ns.itemSections = {}
	clear()

	assert(ns.ComparisonPercent(125, 100) == 25 and ns.ComparisonPercent(100, 125) == -25
		and ns.ComparisonPercent(1.4, 0.3) == 367, "the lower rating is the shared percentage basis")
	assert(ns.ComparisonPercent(201, 200) == 1 and ns.ComparisonPercent(200, 201) == -1
		and ns.ComparisonPercent(100.4, 100) == nil and ns.ComparisonPercent(100, 100.4) == nil
		and ns.ComparisonPercent(100, 100) == nil, "percentage rounding is symmetric and hides zero")
	assert(ns.ComparisonPercent(50, 0) == nil and ns.ComparisonPercent(0, 50) == nil
		and ns.ComparisonPercent(1, -1) == nil and ns.ComparisonPercent(-1, 1) == nil
		and ns.ComparisonPercent(nil, 1) == nil and ns.ComparisonPercent(1, nil) == nil,
		"missing and nonpositive ratings have no percentage in either direction")

	local state, pct = ns.TooltipItemArrow(better)
	assert(state == true and pct == 25, "usable upgrade gets green arrow and +25 %")
	state, pct = ns.TooltipItemArrow(worse)
	assert(state == "worse" and pct == -25, "usable downgrade gets red arrow and -25 %")
	state, pct = ns.TooltipItemArrow(futureBetter)
	assert(state == "later" and pct == 50, "future upgrade gets grey arrow and +50 %")
	state, pct = ns.TooltipItemArrow(futureWorse)
	assert(state == "worse" and pct == -67, "future downgrade gets red arrow and -67 %")
	assert(ns.TooltipItemArrow(unusable) == nil, "unusable item gets no tooltip arrow")
	assert(ns.TooltipItemArrow(worn) == nil, "equal rating gets no tooltip arrow")

	-- Standalone item tooltip (GameTooltip and ItemRefTooltip) gets arrow + signed percent without comparison open.
	local tooltipMod = ns:GetModule("Tooltip")
	local onItem = uv(tooltipMod.OnInitialize, "OnItemTooltip")
	local clearArrows = uv(tooltipMod.OnInitialize, "ClearCompareArrows")
	local function makeTip(link, primaryInfo)
		local tip = NewFrame("Frame")
		tip:SetWidth(200)
		tip.IsForbidden = function() return false end
		tip.GetItem = function() return link, link end
		tip.GetLeftLine = function() return { GetStringWidth = function() return 80 end } end
		tip.GetPadding = function() return 0, 0, 0, 0 end
		tip.SetPadding = function() end
		tip.GetPrimaryTooltipInfo = function() return primaryInfo end
		tip.CreateTexture = function(self)
			self.arrow = NewFrame("Texture")
			return self.arrow
		end
		tip.CreateFontString = function(self)
			self.label = NewFrame("FontString")
			self.label.SetText = function(s, text) s.text = text end
			self.label.SetTextColor = function(s, r, g, b) s.color = { r, g, b } end
			return self.label
		end
		return tip
	end
	local tip = makeTip(futureWorse)
	onItem(tip, { hyperlink = futureWorse, lines = {} })
	assert(tip.arrow and tip.arrow:IsShown() and tip.arrow.rotation == math.pi
		and tip.label and tip.label:IsShown() and tip.label.text == ns.L.ITEMS_UPGRADE_PERCENT:format(-67)
		and tip.label.color[1] == 1 and tip.label.color[2] < 0.3,
		"standalone tooltip shows red arrow and -67 % for future-usable downgrade")

	-- Own equipped slot (1..19) suppresses the arrow; bank slot (>= 40) keeps it.
	local wornSlotTip = makeTip(better, { getterName = "GetInventoryItem", getterArgs = { "player", 15 } })
	onItem(wornSlotTip, { hyperlink = better, lines = {} })
	assert(rawget(wornSlotTip, "arrow") == nil, "equipped player slot 1..19 shows no arrow")
	local bankTip = makeTip(better, { getterName = "GetInventoryItem", getterArgs = { "player", 40 } })
	onItem(bankTip, { hyperlink = better, lines = {} })
	assert(bankTip.arrow and bankTip.arrow:IsShown() and bankTip.label.text == ns.L.ITEMS_UPGRADE_PERCENT:format(25),
		"bank inventory slot still shows arrow and percent")
	clearArrows(tip)
	clearArrows(bankTip)

	-- AddRecipeScoreLine respects Shift, and IsScoreTooltip reports equippable tooltips for Shift refresh.
	local recipeLines = {}
	IsShiftKeyDown = function() return false end
	ns.AddRecipeScoreLine({ AddLine = function(_, line) recipeLines[#recipeLines + 1] = line end }, better)
	assert(#recipeLines == 0, "recipe rating stays hidden without Shift")
	IsShiftKeyDown = function() return true end
	ns.AddRecipeScoreLine({ AddLine = function(_, line) recipeLines[#recipeLines + 1] = line end }, better)
	assert(#recipeLines == 1, "recipe rating shows with Shift")
	assert(itemsMod.IsScoreTooltip(tip), "IsScoreTooltip detects equippable item tooltips for Shift refresh")

	clear()
	ITEMS[worn], ITEMS[better], ITEMS[worse], ITEMS[futureBetter], ITEMS[futureWorse], ITEMS[unusable] = nil, nil, nil, nil, nil, nil
	itemsMod.db.upgradeArrow, itemsMod.db.upgradePercent, itemsMod.db.upgradeScore = savedArrowOpt, savedPctOpt, savedScoreOpt
	ns.itemSections = savedSections
	GetInventoryItemLink, C_Item.IsEquippableItem, GetInventoryItemCount = savedEquipped, savedEquippable, savedInvCount
	C_Item.GetItemInfoInstant, C_Item.GetItemStats = savedInfo, savedStats
	C_TooltipInfo.GetHyperlink, IsShiftKeyDown = savedTooltip, savedShift
	ITEM_MIN_LEVEL, itemsMod.levelPattern = savedMinLevel, savedLevelPat
	setuv(getW, "weights", savedProfile)
	print("tooltip arrows on all tooltips and Shift-only rating OK")
end)()

-- Worse soulbound quest reward in a lower armor type than the one worn (cloth gloves on a paladin in mail):
-- no arrow, but the same rating still puts it on the sell list. Stats from the "Bierbefleckte Handschuhe" tooltip.
;(function()
	local isBest = upvalue(compare, "IsBestArmorType")
	local playerClassFn = upvalue(isBest, "PlayerClass")
	local savedClass, savedProfile = upvalue(playerClassFn, "playerClass"), upvalue(getW, "weights")
	local savedLevel, savedExists, savedEquipped = UnitLevel, C_Item.DoesItemExist, GetInventoryItemLink
	local savedEquippable, savedInstant, savedInfo = C_Item.IsEquippableItem, C_Item.GetItemInfoInstant, C_Item.GetItemInfo
	local savedStats, savedTooltip, savedSpell = C_Item.GetItemStats, C_TooltipInfo.GetHyperlink, C_Item.GetItemSpell
	local savedOption, savedPerChar, savedMessage = itemsMod.db.markWorseReward, itemsMod.db.junkPerCharacter, itemsMod.db.markMessage
	local clear = ns.ItemsPrivate.ClearWeighCaches
	local wornMail = "|cff1eff00|Hitem:90901::::::::24:::::::|h[Bronzene Stulpen mit Versilberung]|h|r"
	local clothGloves = "|cff1eff00|Hitem:3565::::::::24:1486::11:::::::|h[Bierbefleckte Handschuhe]|h|r"
	local goodCloth = "|cff1eff00|Hitem:90902::::::::24:::::::|h[Strong Cloth Gloves]|h|r"
	ITEMS[wornMail] = { "INVTYPE_HAND", 4, 3, { RESISTANCE0_NAME = 118, ITEM_MOD_STRENGTH_SHORT = 4,
		ITEM_MOD_STAMINA_SHORT = 4, ITEM_MOD_SPIRIT_SHORT = 3 }, 965 }
	ITEMS[clothGloves] = { "INVTYPE_HAND", 4, 1, { RESISTANCE0_NAME = 21, ITEM_MOD_STRENGTH_SHORT = 3,
		ITEM_MOD_STAMINA_SHORT = 3 }, 280 }
	ITEMS[goodCloth] = { "INVTYPE_HAND", 4, 1, { RESISTANCE0_NAME = 30, ITEM_MOD_STRENGTH_SHORT = 40 }, 300 }
	C_Item.GetItemInfoInstant = function(link)
		local item = ITEMS[link]
		return tonumber(link:match("item:(%d+)")), nil, nil, item[1], nil, item[2], item[3]
	end
	C_Item.GetItemInfo = function(link)
		local item = ITEMS[link]
		return "x", link, 2, 24, 22, nil, nil, 1, item[1], 1, item[5], item[2], item[3], 1
	end
	C_Item.GetItemStats = function(link) return ITEMS[link][4] end
	C_Item.IsEquippableItem = function(link) return ITEMS[link] ~= nil end
	C_Item.GetItemSpell = function() return nil end
	C_TooltipInfo.GetHyperlink = function() return { lines = {} } end
	C_Item.DoesItemExist = function() return true end
	GetInventoryItemLink = function(_, slot) return slot == 10 and wornMail or nil end
	UnitLevel = function() return 24 end
	setuv(playerClassFn, "playerClass", "PALADIN")
	setuv(getW, "weights", upvalue(getW, "WEIGHTS").PALADIN[3])
	itemsMod.db.markWorseReward, itemsMod.db.junkPerCharacter, itemsMod.db.markMessage = true, false, false
	itemsMod.db.junk[3565], itemsMod.db.junk[90902] = nil, nil
	clear()

	assert(ns.ItemLinkUpgradeState(clothGloves) == false, "cloth gloves get no arrow against worn mail")
	assert(itemsMod.CheckWorseQuestReward(clothGloves) == true and itemsMod.db.junk[3565] == true,
		"worse cloth quest reward goes on the sell list although mail is worn")
	assert(itemsMod.CheckWorseQuestReward(goodCloth) == false and not itemsMod.db.junk[90902],
		"cloth quest reward with the better rating stays off the sell list")

	clear()
	itemsMod.db.junk[3565], itemsMod.db.junk[90902] = nil, nil
	ITEMS[wornMail], ITEMS[clothGloves], ITEMS[goodCloth] = nil, nil, nil
	setuv(playerClassFn, "playerClass", savedClass)
	setuv(getW, "weights", savedProfile)
	UnitLevel, C_Item.DoesItemExist, GetInventoryItemLink = savedLevel, savedExists, savedEquipped
	C_Item.IsEquippableItem, C_Item.GetItemInfoInstant, C_Item.GetItemInfo = savedEquippable, savedInstant, savedInfo
	C_Item.GetItemStats, C_TooltipInfo.GetHyperlink, C_Item.GetItemSpell = savedStats, savedTooltip, savedSpell
	itemsMod.db.markWorseReward, itemsMod.db.junkPerCharacter, itemsMod.db.markMessage = savedOption, savedPerChar, savedMessage
	print("worse quest reward in a lower armor type goes on the sell list OK")
end)()
-- Weapons without bonuses for a class that does not rate weapon DPS (Affliction warlock, reported with
-- "Abgenutzter Dolch" 0.9 DPS worn against "Anvilmar-Messer" 1.9 DPS): the higher weapon DPS decides the tie.
;(function()
	local savedProfile = upvalue(getW, "weights")
	local savedEquipped, savedEquippable, savedInvCount = GetInventoryItemLink, C_Item.IsEquippableItem, GetInventoryItemCount
	local savedInfo, savedStats, savedTooltip = C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_TooltipInfo.GetHyperlink
	local savedDual, savedCached = rawget(_G, "CanDualWield"), C_Item.IsItemDataCachedByID
	local scoreFn = upvalue(upvalue(compare, "EquippedScore"), "Score")
	local savedPattern = upvalue(scoreFn, "DPS_PATTERN")
	local TOOLTIP_DPS = { wornDagger = "0,9", anvilmarKnife = "1,9" }
	C_TooltipInfo.GetHyperlink = function(link)
		local dps = TOOLTIP_DPS[link]
		return { lines = dps and { { leftText = "(" .. dps .. " Schaden pro Sekunde)" } } or {} }
	end
	C_Item.GetItemInfoInstant = function(link)
		local item = ITEMS[link]
		return 1, nil, nil, item[1], nil, item[2], item[3]
	end
	C_Item.GetItemStats = function(link) return ITEMS[link][4] end
	C_Item.IsItemDataCachedByID = function() return true end
	CanDualWield = function() return false end
	local clear = uv(uv(itemsMod.OnOptionChanged, "QueueWeighRefresh"), "ClearWeighCaches")
	local worn, better = "wornDagger", "anvilmarKnife"
	ITEMS[worn] = { "INVTYPE_WEAPON", Enum.ItemClass.Weapon, 15, {} }
	ITEMS[better] = { "INVTYPE_WEAPON", Enum.ItemClass.Weapon, 15, {} }
	local equipped = worn
	GetInventoryItemLink = function(_, slot) return slot == INVSLOT_MAINHAND and equipped or nil end
	GetInventoryItemCount = function() return 1 end
	C_Item.IsEquippableItem = function() return true end
	setuv(getW, "weights", upvalue(getW, "WEIGHTS").WARLOCK[1])

	-- DPS read from the tooltip line (client without the DPS item stat).
	setuv(scoreFn, "DPS_PATTERN", "^%(([%d%.,]+) Schaden pro Sekunde%)$")
	clear()
	local score, equippedScore = compare(better)
	assert(score == 0 and equippedScore == 0, "an Affliction warlock rates both plain daggers at 0")
	assert(ns.ItemLinkUpgradeState(better) == true, "the dagger with more DPS is an upgrade")
	local savedPercent = itemsMod.db.upgradePercent
	itemsMod.db.upgradePercent = true
	local side, _, percent = ns.CompareWinner(better, { worn })
	assert(side == "hovered" and percent == 111, "the comparison tooltip follows the weapon DPS with +111 %")
	local state, arrowPercent = ns.TooltipItemArrow(better)
	assert(state == true and arrowPercent == 111, "the standalone tooltip shows the same DPS percentage")
	equipped = better
	clear()
	assert(ns.ItemLinkUpgradeState(worn) == "worse", "the dagger with less DPS is worse")
	side, _, percent = ns.CompareWinner(worn, { better })
	assert(side == "worn" and percent == -111, "swapping the daggers only changes the percentage sign")
	itemsMod.db.upgradePercent = savedPercent
	assert(ns.ItemLinkUpgradeState(better) == false, "the same dagger stays level")

	-- DPS from the item stats.
	setuv(scoreFn, "DPS_PATTERN", false)
	ITEMS[worn][4], ITEMS[better][4] = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 0.9 }, { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 1.9 }
	equipped = worn
	clear()
	assert(ns.ItemLinkUpgradeState(better) == true, "the DPS item stat also decides the tie")

	setuv(scoreFn, "DPS_PATTERN", savedPattern)
	clear()
	ITEMS[worn], ITEMS[better] = nil, nil
	GetInventoryItemLink, C_Item.IsEquippableItem, GetInventoryItemCount = savedEquipped, savedEquippable, savedInvCount
	C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_TooltipInfo.GetHyperlink = savedInfo, savedStats, savedTooltip
	CanDualWield, C_Item.IsItemDataCachedByID = savedDual, savedCached
	setuv(getW, "weights", savedProfile)
	print("weapon DPS decides between plain weapons OK")
end)()
