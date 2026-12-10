-- Items: a one-hand weapon or an off hand against a worn two-hand weapon counts together with the best
-- partner from the bags; without a partner there is no "worse" arrow.
(function()
	local saved = {
		info = C_Item.GetItemInfoInstant, stats = C_Item.GetItemStats, cached = C_Item.IsItemDataCachedByID,
		link = GetInventoryItemLink, exists = C_Item.DoesItemExist, location = ItemLocation.CreateFromEquipmentSlot,
		hyperlink = C_TooltipInfo.GetHyperlink, bagItem = C_TooltipInfo.GetBagItem,
		slots = C_Container.GetContainerNumSlots, item = C_Container.GetContainerItemInfo,
		dual = rawget(_G, "CanDualWield"), weights = upvalue(getW, "weights"),
	}
	local P = ns.ItemsPrivate
	local WEAPON, ARMOR = Enum.ItemClass.Weapon, Enum.ItemClass.Armor
	local items = {
		great = { "INVTYPE_2HWEAPON", WEAPON, 1, 10 },
		mace = { "INVTYPE_WEAPON", WEAPON, 4, 8 },
		strongMace = { "INVTYPE_WEAPON", WEAPON, 4, 12 },
		weakMace = { "INVTYPE_WEAPONMAINHAND", WEAPON, 4, 3 },
		sword = { "INVTYPE_WEAPON", WEAPON, 7, 6 },
		shield = { "INVTYPE_SHIELD", ARMOR, 6, 4 },
		bigShield = { "INVTYPE_SHIELD", ARMOR, 6, 5 },
		redShield = { "INVTYPE_SHIELD", ARMOR, 6, 9 },
	}
	local bag = {}
	C_Item.GetItemInfoInstant = function(link)
		local d = items[link]
		return 1, nil, nil, d[1], nil, d[2], d[3]
	end
	C_Item.GetItemStats = function(link) return { ITEM_MOD_STRENGTH_SHORT = items[link][4] } end
	C_Item.IsItemDataCachedByID = function() return true end
	GetInventoryItemLink = function(_, slot) return slot == INVSLOT_MAINHAND and "great" or nil end
	ItemLocation.CreateFromEquipmentSlot = function(_, slot) return { slot = slot } end
	C_Item.DoesItemExist = function(location) return location.slot == INVSLOT_MAINHAND end
	C_TooltipInfo.GetHyperlink = function() return { lines = {} } end
	C_TooltipInfo.GetBagItem = function(_, slot)
		local red = bag[slot] == "redShield"
		return { lines = red and { { leftText = "Shield", leftColor = { r = 1, g = 0.1, b = 0.1 } } } or {} }
	end
	C_Container.GetContainerNumSlots = function(b) return b == 0 and #bag or 0 end
	C_Container.GetContainerItemInfo = function(b, slot)
		return b == 0 and bag[slot] and { hyperlink = bag[slot] } or nil
	end
	CanDualWield = function() return false end
	setuv(getW, "weights", { STR = 1 })
	P.ClearWeighCaches()
	local BagState = P.BagComparisonState

	-- One-hand weapon plus the shield from the bags against the two-hand weapon.
	bag = { "shield", "mace" }
	local score, worn = compare("mace")
	assert(score == 12 and worn == 10, "mace with the shield from the bags: 8 + 4 against 10")
	assert(BagState(0, 2, "mace") == true, "the pair is an upgrade")
	-- An off hand gets the best one-hand weapon from the bags as partner.
	bag = { "bigShield", "mace", "weakMace" }
	score, worn = compare("bigShield")
	assert(score == 13 and worn == 10, "shield with the best weapon from the bags: 5 + 8 against 10")
	-- A weak pair is honestly worse.
	bag = { "weakMace", "shield" }
	assert(BagState(0, 1, "weakMace") == "worse", "3 + 4 against 10 is worse")
	-- No partner: no false "worse" arrow, but a weapon better on its own still shows.
	bag = { "mace" }
	assert(compare("mace") == false, "no partner, no comparison")
	assert(BagState(0, 1, "mace") == false, "no partner, no arrow")
	bag = { "strongMace" }
	assert(BagState(0, 1, "strongMace") == true, "12 on its own beats 10")
	-- An off hand the player cannot use (red tooltip) is no partner.
	bag = { "redShield", "mace" }
	assert(compare("mace") == false, "an unusable shield does not count")
	-- Dual wield: a second one-hand weapon is a partner, the item itself is not.
	CanDualWield = function() return true end
	bag = { "mace", "sword" }
	score, worn = compare("mace")
	assert(score == 14 and worn == 10, "mace with the sword from the bags: 8 + 6 against 10")
	bag = { "mace" }
	assert(compare("mace") == false, "the item does not pair with itself")
	-- The result follows the bags without clearing the caches.
	CanDualWield = function() return false end
	bag = { "shield", "mace" }
	assert(BagState(0, 2, "mace") == true, "pair upgrade")
	bag = { "mace" }
	assert(BagState(0, 1, "mace") == false, "the shield is gone: no arrow any more")

	C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_Item.IsItemDataCachedByID = saved.info, saved.stats, saved.cached
	GetInventoryItemLink, C_Item.DoesItemExist, ItemLocation.CreateFromEquipmentSlot = saved.link, saved.exists, saved.location
	C_TooltipInfo.GetHyperlink, C_TooltipInfo.GetBagItem = saved.hyperlink, saved.bagItem
	C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo = saved.slots, saved.item
	CanDualWield = saved.dual
	setuv(getW, "weights", saved.weights)
	P.ClearWeighCaches()
	print("weapon pairs against a two-hand weapon OK")
end)()
-- Side-by-side and rating tooltips can compare a weapon without a bag partner.
-- Bag arrows and actionable ratings still require a complete downgrade comparison.
;(function()
	local saved = {
		info = C_Item.GetItemInfoInstant, stats = C_Item.GetItemStats, cached = C_Item.IsItemDataCachedByID,
		equippable = C_Item.IsEquippableItem, link = GetInventoryItemLink, exists = C_Item.DoesItemExist,
		location = ItemLocation.CreateFromEquipmentSlot, hyperlink = C_TooltipInfo.GetHyperlink,
		bagItem = C_TooltipInfo.GetBagItem, slots = C_Container.GetContainerNumSlots,
		item = C_Container.GetContainerItemInfo, dual = rawget(_G, "CanDualWield"),
		weights = upvalue(getW, "weights"), weightsName = upvalue(getW, "weightsName"),
		upgradeScore = itemsMod.db.upgradeScore, upgradeArrow = itemsMod.db.upgradeArrow,
		getItem = GameTooltip.GetItem, addLine = GameTooltip.AddLine, show = GameTooltip.Show,
	}
	local P = ns.ItemsPrivate
	local WEAPON, ARMOR = Enum.ItemClass.Weapon, Enum.ItemClass.Armor
	local GENERIC_WEAPON = Enum.ItemWeaponSubclass.Generic
	local items = {
		axe = { "INVTYPE_2HWEAPON", WEAPON, 1, 10 },
		twilight = { "INVTYPE_2HWEAPON", WEAPON, 5, 356.7 },
		pick = { "INVTYPE_WEAPONMAINHAND", WEAPON, 0, 86.4 },
		mace = { "INVTYPE_WEAPON", WEAPON, 4, 8 },
		holdable = { "INVTYPE_HOLDABLE", ARMOR, 0, 5 },
		offhand = { "INVTYPE_WEAPONOFFHAND", WEAPON, 7, 6 },
		knife = { "INVTYPE_WEAPON", WEAPON, GENERIC_WEAPON, 1 },
	}
	local bag, equipped, equippedOffhand = {}, "axe", nil
	C_Item.GetItemInfoInstant = function(link)
		local d = items[link]
		return 1, nil, nil, d[1], nil, d[2], d[3]
	end
	C_Item.GetItemStats = function(link) return { ITEM_MOD_STRENGTH_SHORT = items[link][4] } end
	C_Item.IsItemDataCachedByID = function() return true end
	C_Item.IsEquippableItem = function() return true end
	GetInventoryItemLink = function(_, slot)
		if slot == INVSLOT_MAINHAND then return equipped end
		if slot == INVSLOT_OFFHAND then return equippedOffhand end
	end
	ItemLocation.CreateFromEquipmentSlot = function(_, slot) return { slot = slot } end
	C_Item.DoesItemExist = function(location)
		return location.slot == INVSLOT_MAINHAND or (location.slot == INVSLOT_OFFHAND and equippedOffhand ~= nil)
	end
	local blocked = false
	local function TooltipData(link)
		local red = { r = 1, g = 0.1, b = 0.1 }
		return { lines = link == "pick" and blocked and { { rightText = "Axe", rightColor = red } } or {} }
	end
	C_TooltipInfo.GetHyperlink = TooltipData
	C_TooltipInfo.GetBagItem = function(_, slot) return TooltipData(bag[slot]) end
	C_Container.GetContainerNumSlots = function(b) return b == 0 and #bag or 0 end
	C_Container.GetContainerItemInfo = function(b, slot)
		return b == 0 and bag[slot] and { hyperlink = bag[slot] } or nil
	end
	CanDualWield = function() return false end
	setuv(getW, "weights", { STR = 1 })
	setuv(getW, "weightsName", "Enhancement")
	itemsMod.db.upgradeScore, itemsMod.db.upgradeArrow = true, true
	P.ClearWeighCaches()

	local lines, currentLink = {}, nil
	local savedShift = IsShiftKeyDown
	IsShiftKeyDown = function() return true end
	GameTooltip.GetItem = function() return nil, currentLink end
	GameTooltip.AddLine = function(_, line) lines[#lines + 1] = line end
	GameTooltip.Show = function() end
	local function RunTooltip(link)
		lines, currentLink = {}, link
		P.AddScoreLine(GameTooltip)
		return lines
	end

	-- Only a skinning knife (Generic tool) in the bags: ignored as partner, so no arrow,
	-- yet the tooltip still shows the holdable item's own rating.
	bag = { "knife" }
	assert(compare("holdable") == false, "skinning knife is no partner for holdable")
	local shown = RunTooltip("holdable")
	assert(#shown == 1 and shown[1] == ns.L.ITEMS_SCORE_NO_PARTNER:format(5, 10, "-5.0 (-100 %)", "Enhancement"),
		"holdable without partner shows its own rating against the two-hand weapon")

	-- Same for a one-hand weapon without a partner, including recipe previews.
	bag = { "mace" }
	local recipeLines = {}
	ns.AddRecipeScoreLine({ AddLine = function(_, line) recipeLines[#recipeLines + 1] = line end }, "mace")
	assert(#recipeLines == 1 and recipeLines[1] == ns.L.ITEMS_SCORE_NO_PARTNER:format(8, 10, "-2.0 (-25 %)", "Enhancement"),
		"one-hand weapon without partner shows its own rating")

	-- The screenshot's main-hand axe is rated against the worn two-hander with an empty off hand.
	bag, equipped, blocked = { "pick" }, "twilight", true
	P.ClearWeighCaches()
	shown = RunTooltip("pick")
	assert(#shown == 1 and shown[1] == ns.L.ITEMS_SCORE_NO_PARTNER:format(86.4, 356.7, "-270.3 (-313 %)", "Enhancement"),
		"an unusable main-hand axe shows its rating difference without a bag partner")
	local winner, which, _, showWorse = ns.CompareWinner("pick", { "twilight" })
	assert(winner == "worn" and which == 1 and not showWorse,
		"a blocked weapon marks the better worn weapon without claiming an equippable downgrade")
	blocked = false
	winner, which, _, showWorse = ns.CompareWinner("pick", { "twilight" })
	assert(winner == "worn" and which == 1 and showWorse,
		"a usable weapon without a partner also gets a red arrow in comparison tooltips")
	assert(not P.BagComparisonState(0, 1, "pick") and ns.ItemLinkRating("pick") == false,
		"the side-by-side comparison does not flag an incomplete pair for bag or auction decisions")

	-- With a real partner in the bags, the regular paired comparison line is used.
	bag, equipped = { "mace" }, "axe"
	P.ClearWeighCaches()
	shown = RunTooltip("holdable")
	assert(#shown == 1 and shown[1] == ns.L.ITEMS_SCORE_LINE:format(13, 10, "+3.0 (+30 %)", "Enhancement"),
		"holdable with a real partner uses the paired rating line")

	-- When native comparison tooltips reveal no link, the fallback includes the weapon(s) they replace.
	local wornLinksFor = uv(uv(ns:GetModule("Tooltip").OnInitialize, "UpdateCompareArrows"), "WornLinksFor")
	assert(wornLinksFor("holdable")[1] == "axe", "an off hand compares against the worn two-hander")
	equipped, equippedOffhand = "mace", "offhand"
	local hands = wornLinksFor("axe")
	assert(hands[1] == "mace" and hands[2] == "offhand", "a two-hander compares against both worn slots")
	-- A weapon can rate higher in the main hand due to weapon-speed abilities.
	local proc = uv(uv(compare, "Score"), "PROC")
	local savedExtras = proc.WeaponExtras
	proc.WeaponExtras = function(link, _, _, _, _, offhand)
		return 0, link == "offhand" and not offhand and 3 or 0
	end
	setuv(getW, "weights", { STR = 1, AP = 1 })
	P.ClearWeighCaches()
	winner, which = ns.CompareWinner("axe", hands)
	assert(winner == "worn" and which == 1, "the better worn weapon uses the actual hand of each comparison item")
	proc.WeaponExtras = savedExtras
	setuv(getW, "weights", { STR = 1 })
	equipped, equippedOffhand = "axe", nil
	P.ClearWeighCaches()

	-- A native comparison may show the prospective bag partner as a second tooltip without a link.
	local methods = Enum.TooltipComparisonMethod
	Enum.TooltipComparisonMethod = { WithBagMainHandItem = 2, WithBagOffHandItem = 3 }
	local update = uv(ns:GetModule("Tooltip").OnInitialize, "UpdateCompareArrows")
	local wornTip, partnerTip, mainTip = NewFrame("GameTooltip"), NewFrame("GameTooltip"), NewFrame("GameTooltip")
	for _, tip in ipairs({ wornTip, partnerTip, mainTip }) do
		tip.IsForbidden = function() return false end
		tip:Show()
	end
	mainTip.GetItem = function() return "Weak weapon", "pick" end
	mainTip.shoppingTooltips = { wornTip, partnerTip }
	bag, equipped = { "pick", "holdable" }, "twilight"
	P.ClearWeighCaches()
	update({ tooltip = mainTip, compareInfo = { method = Enum.TooltipComparisonMethod.WithBagOffHandItem } })
	local arrows = uv(uv(update, "ShowCompareArrow"), "compareArrows")
	assert(arrows[wornTip] and arrows[wornTip]:IsShown() and not arrows[partnerTip],
		"an unreadable bag partner neither hides the worn arrow nor receives one")
	uv(update, "HideCompareArrows")()
	Enum.TooltipComparisonMethod = methods
	equipped = "axe"
	P.ClearWeighCaches()

	-- Tools and unusable off-hand weapons without dual wield still get no rating line.
	bag = {}
	assert(#RunTooltip("knife") == 0, "ignored weapon tool stays unrated")
	assert(#RunTooltip("offhand") == 0, "off-hand weapon without dual wield stays unrated")

	C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_Item.IsItemDataCachedByID = saved.info, saved.stats, saved.cached
	C_Item.IsEquippableItem, GetInventoryItemLink, C_Item.DoesItemExist = saved.equippable, saved.link, saved.exists
	ItemLocation.CreateFromEquipmentSlot, C_TooltipInfo.GetHyperlink, C_TooltipInfo.GetBagItem = saved.location, saved.hyperlink, saved.bagItem
	C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo = saved.slots, saved.item
	CanDualWield = saved.dual
	setuv(getW, "weights", saved.weights)
	setuv(getW, "weightsName", saved.weightsName)
	IsShiftKeyDown = savedShift
	itemsMod.db.upgradeScore, itemsMod.db.upgradeArrow = saved.upgradeScore, saved.upgradeArrow
	GameTooltip.GetItem, GameTooltip.AddLine, GameTooltip.Show = saved.getItem, saved.addLine, saved.show
	P.ClearWeighCaches()
	print("tooltip rating without bag partner OK")
end)()
