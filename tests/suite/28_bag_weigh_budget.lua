-- Items: the bag weighing budget. Items that run out of budget are weighed a moment later, only those, in one
-- timer per frame, and the follow-up passes end even when every item depends on a partner from the bags
-- (one-hand weapons and shields against a worn two-hand weapon are never cached for good).
(function()
	local saved = {
		info = C_Item.GetItemInfoInstant, stats = C_Item.GetItemStats, cached = C_Item.IsItemDataCachedByID,
		link = GetInventoryItemLink, exists = C_Item.DoesItemExist, location = ItemLocation.CreateFromEquipmentSlot,
		hyperlink = C_TooltipInfo.GetHyperlink, bagItem = C_TooltipInfo.GetBagItem,
		slots = C_Container.GetContainerNumSlots, item = C_Container.GetContainerItemInfo,
		equippable = C_Item.IsEquippableItem, dual = rawget(_G, "CanDualWield"), weights = upvalue(getW, "weights"),
		after = ns.After, clock = debugprofilestop, arrow = itemsMod.db.upgradeArrow, frameButton = ns.FrameItemButton,
	}
	local P = ns.ItemsPrivate
	local WEAPON, ARMOR = Enum.ItemClass.Weapon, Enum.ItemClass.Armor
	local items = {
		great = { "INVTYPE_2HWEAPON", WEAPON, 1, 10 },
		mace = { "INVTYPE_WEAPON", WEAPON, 4, 8 },
		weakMace = { "INVTYPE_WEAPONMAINHAND", WEAPON, 4, 3 },
		shield = { "INVTYPE_SHIELD", ARMOR, 6, 4 },
		bigShield = { "INVTYPE_SHIELD", ARMOR, 6, 5 },
	}
	local bag = { "mace", "weakMace", "shield", "bigShield", "mace", "shield" }
	-- Every bag tooltip costs 0.5 ms on the fake clock, so one partner comparison alone uses up the budget.
	local now = 0
	debugprofilestop = function() return now end
	C_Item.GetItemInfoInstant = function(link)
		local d = items[link]
		return 1, nil, nil, d[1], nil, d[2], d[3]
	end
	C_Item.GetItemStats = function(link)
		return { ITEM_MOD_STRENGTH_SHORT = items[link][4] }
	end
	local equippableReads = 0
	C_Item.IsEquippableItem = function(link)
		equippableReads = equippableReads + 1
		return items[link] ~= nil
	end
	C_Item.IsItemDataCachedByID = function() return true end
	GetInventoryItemLink = function(_, slot) return slot == INVSLOT_MAINHAND and "great" or nil end
	ItemLocation.CreateFromEquipmentSlot = function(_, slot) return { slot = slot } end
	C_Item.DoesItemExist = function(location) return location.slot == INVSLOT_MAINHAND end
	C_TooltipInfo.GetHyperlink = function() return { lines = {} } end
	C_TooltipInfo.GetBagItem = function()
		now = now + 0.5
		return { lines = {} }
	end
	C_Container.GetContainerNumSlots = function(b) return b == 0 and #bag or 0 end
	C_Container.GetContainerItemInfo = function(b, slot)
		return b == 0 and bag[slot] and { hyperlink = bag[slot], quality = 2 } or nil
	end
	CanDualWield = function() return false end
	ns.FrameItemButton = nil
	setuv(getW, "weights", { STR = 1 })
	itemsMod.db.upgradeArrow = true
	P.ClearWeighCaches()

	local buttons = {}
	for slot = 1, #bag do
		local button = NewFrame("ItemButton")
		button.GetBagID = function() return 0 end
		button.GetID = function() return slot end
		button.UpgradeIcon = NewFrame("Texture")
		button.UpgradeIcon.shown = false
		buttons[slot] = button
	end
	local frame = NewFrame("Frame")
	frame.EnumerateValidItems = function()
		local i = 0
		return function()
			i = i + 1
			if buttons[i] then
				return i, buttons[i]
			end
		end
	end
	local timers = {}
	ns.After = function(name, _, fn) timers[#timers + 1] = { name = name, fn = fn } end

	local UpdateAllBags = upvalue(itemsMod.OnOptionChanged, "UpdateAllBags")
	local UpdateContainerFrame = upvalue(UpdateAllBags, "UpdateContainerFrame")
	UpdateContainerFrame(frame)
	assert(#timers == 1, "the items over budget wait in one timer")
	-- A second full update while the timer waits adds no second timer for the same frame.
	UpdateContainerFrame(frame)
	assert(#timers == 1, "one timer per frame")

	local passes, maxReads = 0, 0
	while timers[1] and passes < 3 * #bag do
		local timer = table.remove(timers, 1)
		assert(timer.name == "Items: UpdateContainerFrame (timer)", "the follow-up pass keeps its measured name")
		equippableReads = 0
		timer.fn()
		maxReads = math.max(maxReads, equippableReads)
		assert(#timers <= 1, "the follow-up pass schedules at most one timer")
		passes = passes + 1
	end
	assert(not timers[1], "the follow-up passes end even when every item depends on a partner")
	assert(maxReads < #bag, "a follow-up pass revisits only the buttons that waited, not the whole bag")
	assert(buttons[1].UpgradeIcon.shown == true, "the mace with the shield from the bags is an upgrade")
	assert(buttons[4].UpgradeIcon.shown == true, "the big shield with the mace is an upgrade")

	-- Outside a pass the comparison still follows the bags at once.
	bag = { "mace" }
	assert(P.BagComparisonState(0, 1, "mace") == false, "the shield is gone: no arrow any more")

	local savedCombined, savedFrames = rawget(_G, "ContainerFrameCombinedBags"), ContainerFrameContainer.ContainerFrames
	local savedBagLink, savedPopup = C_Container.GetContainerItemLink, itemsMod.db.upgradePopup
	local otherBag = { "shield" }
	bag = { "mace", "weakMace" }
	debugprofilestop = function() return 0 end
	ContainerFrameCombinedBags, ContainerFrameContainer.ContainerFrames = false, { frame }
	itemsMod.db.upgradePopup = false
	C_Container.GetContainerNumSlots = function(id)
		return id == 0 and #bag or id == 1 and #otherBag or 0
	end
	C_Container.GetContainerItemLink = function(id, slot)
		return id == 0 and bag[slot] or id == 1 and otherBag[slot] or nil
	end
	C_Container.GetContainerItemInfo = function(id, slot)
		local link = C_Container.GetContainerItemLink(id, slot)
		return link and { hyperlink = link, quality = 2 }
	end
	local onBagUpdate = upvalue(itemsMod.Refresh, "OnBagUpdateDelayed")
	onBagUpdate(itemsMod)
	assert(itemsMod:IsBagItemDowngrade(buttons[2], 0, 2), "the weak mace pairs with a shield in another bag")
	otherBag[1] = nil
	onBagUpdate(itemsMod)
	assert(not itemsMod:IsBagItemDowngrade(buttons[2], 0, 2), "removing a partner in another bag reweighs the original slot")
	ContainerFrameCombinedBags, ContainerFrameContainer.ContainerFrames = savedCombined, savedFrames
	C_Container.GetContainerItemLink, itemsMod.db.upgradePopup = savedBagLink, savedPopup

	C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_Item.IsItemDataCachedByID = saved.info, saved.stats, saved.cached
	GetInventoryItemLink, C_Item.DoesItemExist, ItemLocation.CreateFromEquipmentSlot = saved.link, saved.exists, saved.location
	C_TooltipInfo.GetHyperlink, C_TooltipInfo.GetBagItem = saved.hyperlink, saved.bagItem
	C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo = saved.slots, saved.item
	C_Item.IsEquippableItem, CanDualWield = saved.equippable, saved.dual
	ns.After, debugprofilestop, itemsMod.db.upgradeArrow, ns.FrameItemButton = saved.after, saved.clock, saved.arrow, saved.frameButton
	setuv(getW, "weights", saved.weights)
	P.ClearWeighCaches()
	print("bag weighing budget OK")
end)()
-- Items: in a weigh pass the bags are searched for weapon partners once per hand, not once per weapon; a bag
-- update that leaves the weapons, shields and off hands as they were does not weigh the other bags again.
;(function()
	local saved = {
		info = C_Item.GetItemInfoInstant, stats = C_Item.GetItemStats, cached = C_Item.IsItemDataCachedByID,
		link = GetInventoryItemLink, exists = C_Item.DoesItemExist, location = ItemLocation.CreateFromEquipmentSlot,
		hyperlink = C_TooltipInfo.GetHyperlink, bagItem = C_TooltipInfo.GetBagItem,
		slots = C_Container.GetContainerNumSlots, item = C_Container.GetContainerItemInfo,
		bagLink = C_Container.GetContainerItemLink, equippable = C_Item.IsEquippableItem,
		dual = rawget(_G, "CanDualWield"), weights = upvalue(getW, "weights"), clock = debugprofilestop,
		arrow = itemsMod.db.upgradeArrow, popup = itemsMod.db.upgradePopup, frameButton = ns.FrameItemButton,
		combined = rawget(_G, "ContainerFrameCombinedBags"), frames = ContainerFrameContainer.ContainerFrames,
	}
	local P = ns.ItemsPrivate
	local WEAPON, ARMOR = Enum.ItemClass.Weapon, Enum.ItemClass.Armor
	local items = {
		great = { "INVTYPE_2HWEAPON", WEAPON, 1, 10 },
		mace = { "INVTYPE_WEAPON", WEAPON, 4, 8 },
		weakMace = { "INVTYPE_WEAPONMAINHAND", WEAPON, 4, 3 },
		shield = { "INVTYPE_SHIELD", ARMOR, 6, 4 },
		bigShield = { "INVTYPE_SHIELD", ARMOR, 6, 5 },
		cloth = { "INVTYPE_CHEST", ARMOR, 1, 1 },
	}
	local bag = { "mace", "weakMace", "shield", "bigShield", "mace", "shield" }
	local otherBag = { "cloth" }
	local reads = 0
	debugprofilestop = function() return 0 end
	C_Item.GetItemInfoInstant = function(link)
		local d = items[link]
		return 1, nil, nil, d[1], nil, d[2], d[3]
	end
	C_Item.GetItemStats = function(link) return { ITEM_MOD_STRENGTH_SHORT = items[link][4] } end
	C_Item.IsEquippableItem = function(link) return items[link] ~= nil end
	C_Item.IsItemDataCachedByID = function() return true end
	GetInventoryItemLink = function(_, slot) return slot == INVSLOT_MAINHAND and "great" or nil end
	ItemLocation.CreateFromEquipmentSlot = function(_, slot) return { slot = slot } end
	C_Item.DoesItemExist = function(location) return location.slot == INVSLOT_MAINHAND end
	C_TooltipInfo.GetHyperlink = function() return { lines = {} } end
	C_TooltipInfo.GetBagItem = function() return { lines = {} } end
	C_Container.GetContainerNumSlots = function(id) return id == 0 and #bag or id == 1 and #otherBag or 0 end
	C_Container.GetContainerItemLink = function(id, slot)
		return id == 0 and bag[slot] or id == 1 and otherBag[slot] or nil
	end
	C_Container.GetContainerItemInfo = function(id, slot)
		reads = reads + 1
		local link = C_Container.GetContainerItemLink(id, slot)
		return link and { hyperlink = link, quality = 2 }
	end
	CanDualWield = function() return false end
	ns.FrameItemButton = nil
	setuv(getW, "weights", { STR = 1 })
	itemsMod.db.upgradeArrow, itemsMod.db.upgradePopup = true, false
	P.ClearWeighCaches()

	local buttons = {}
	for slot = 1, #bag do
		local button = NewFrame("ItemButton")
		button.GetBagID = function() return 0 end
		button.GetID = function() return slot end
		button.UpgradeIcon = NewFrame("Texture")
		button.UpgradeIcon.shown = false
		buttons[slot] = button
	end
	local frame = NewFrame("Frame")
	frame.EnumerateValidItems = function()
		local i = 0
		return function()
			i = i + 1
			if buttons[i] then
				return i, buttons[i]
			end
		end
	end
	local UpdateAllBags = upvalue(itemsMod.OnOptionChanged, "UpdateAllBags")
	local UpdateContainerFrame = upvalue(UpdateAllBags, "UpdateContainerFrame")
	local slots = #bag + #otherBag
	UpdateContainerFrame(frame)
	-- One read per button, plus one search of the bags for each hand.
	assert(reads <= #bag + 2 * slots, "one partner search per hand and pass (" .. reads .. " reads)")
	assert(buttons[1].UpgradeIcon.shown == true, "the mace with the shield from the bags is an upgrade")
	assert(buttons[4].UpgradeIcon.shown == true, "the big shield with the mace is an upgrade")
	assert(itemsMod:IsBagItemDowngrade(buttons[2], 0, 2), "the weak mace with the big shield is worse")

	ContainerFrameCombinedBags, ContainerFrameContainer.ContainerFrames = false, { frame }
	local onBagUpdate = upvalue(itemsMod.Refresh, "OnBagUpdateDelayed")
	onBagUpdate(itemsMod)
	reads = 0
	otherBag[2] = "cloth"
	onBagUpdate(itemsMod)
	assert(reads == 0, "another chest piece leaves the weapon ratings as they were")
	bag[3], bag[4], bag[6] = nil, nil, nil
	onBagUpdate(itemsMod)
	assert(reads > 0 and not itemsMod:IsBagItemDowngrade(buttons[2], 0, 2), "a shield gone: the weapons are weighed again")
	-- Bags closed meanwhile: the next update weighs again, whatever the weapons were before.
	frame:Hide()
	onBagUpdate(itemsMod)
	frame:Show()
	reads = 0
	onBagUpdate(itemsMod)
	assert(reads > 0, "after the bags were closed the next update weighs again")

	ContainerFrameCombinedBags, ContainerFrameContainer.ContainerFrames = saved.combined, saved.frames
	C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_Item.IsItemDataCachedByID = saved.info, saved.stats, saved.cached
	GetInventoryItemLink, C_Item.DoesItemExist, ItemLocation.CreateFromEquipmentSlot = saved.link, saved.exists, saved.location
	C_TooltipInfo.GetHyperlink, C_TooltipInfo.GetBagItem = saved.hyperlink, saved.bagItem
	C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo = saved.slots, saved.item
	C_Container.GetContainerItemLink, C_Item.IsEquippableItem, CanDualWield = saved.bagLink, saved.equippable, saved.dual
	debugprofilestop, itemsMod.db.upgradeArrow, itemsMod.db.upgradePopup = saved.clock, saved.arrow, saved.popup
	ns.FrameItemButton = saved.frameButton
	setuv(getW, "weights", saved.weights)
	P.ClearWeighCaches()
	print("bag partner search OK")
end)()
