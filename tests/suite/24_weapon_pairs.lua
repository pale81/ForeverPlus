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
