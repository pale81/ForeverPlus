-- Items: best-per-slot bag upgrade filter (single slots, pairs, dual wield, shields/off-hands, later, UI).
(function()
	local P = ns.ItemsPrivate
	local ARMOR, WEAPON = Enum.ItemClass.Armor, Enum.ItemClass.Weapon
	local MAIL = Enum.ItemArmorSubclass and Enum.ItemArmorSubclass.Mail or 3
	local SHIELD = Enum.ItemArmorSubclass and Enum.ItemArmorSubclass.Shield or 6
	local isBest = upvalue(compare, "IsBestArmorType")
	local playerClassFn = upvalue(isBest, "PlayerClass")
	local savedClass = upvalue(playerClassFn, "playerClass")
	local savedWeights = upvalue(getW, "weights")
	local savedBestOnly = itemsMod.db.upgradeBestOnly
	local savedArrow = itemsMod.db.upgradeArrow

	local itemDefs = {
		-- Equipped baselines
		eqPants = { 101, "INVTYPE_LEGS", ARMOR, MAIL, { ITEM_MOD_STRENGTH_SHORT = 5, RESISTANCE0_NAME = 20 } },
		eqBelt = { 102, "INVTYPE_WAIST", ARMOR, MAIL, { ITEM_MOD_STRENGTH_SHORT = 5, RESISTANCE0_NAME = 10 } },
		eqChest = { 103, "INVTYPE_CHEST", ARMOR, MAIL, { RESISTANCE0_NAME = 15 } },
		eqRing1 = { 104, "INVTYPE_FINGER", ARMOR, 0, { ITEM_MOD_STRENGTH_SHORT = 10 } },
		eqRing2 = { 105, "INVTYPE_FINGER", ARMOR, 0, { ITEM_MOD_STRENGTH_SHORT = 12 } },
		eqRingHigh = { 106, "INVTYPE_FINGER", ARMOR, 0, { ITEM_MOD_STRENGTH_SHORT = 28 } },
		eqMH = { 107, "INVTYPE_WEAPON", WEAPON, 4, { ITEM_MOD_STRENGTH_SHORT = 10 } },
		eqOH = { 108, "INVTYPE_WEAPON", WEAPON, 4, { ITEM_MOD_STRENGTH_SHORT = 12 } },
		eqOHHigh = { 109, "INVTYPE_WEAPON", WEAPON, 4, { ITEM_MOD_STRENGTH_SHORT = 25 } },
		eq2H30 = { 110, "INVTYPE_2HWEAPON", WEAPON, 1, { ITEM_MOD_STRENGTH_SHORT = 30 } },
		eq2H40 = { 111, "INVTYPE_2HWEAPON", WEAPON, 1, { ITEM_MOD_STRENGTH_SHORT = 40 } },
		-- Bag items
		pantsDup = { 201, "INVTYPE_LEGS", ARMOR, MAIL, { ITEM_MOD_STRENGTH_SHORT = 12, RESISTANCE0_NAME = 20 } },
		pantsWorse = { 202, "INVTYPE_LEGS", ARMOR, MAIL, { ITEM_MOD_STRENGTH_SHORT = 2, RESISTANCE0_NAME = 20 } },
		belt10 = { 203, "INVTYPE_WAIST", ARMOR, MAIL, { ITEM_MOD_STRENGTH_SHORT = 10 } },
		belt25 = { 204, "INVTYPE_WAIST", ARMOR, MAIL, { ITEM_MOD_STRENGTH_SHORT = 25 } },
		belt18 = { 205, "INVTYPE_WAIST", ARMOR, MAIL, { ITEM_MOD_STRENGTH_SHORT = 18 } },
		beltLater18 = { 206, "INVTYPE_WAIST", ARMOR, MAIL, { ITEM_MOD_STRENGTH_SHORT = 18 }, later = true },
		beltLater30 = { 207, "INVTYPE_WAIST", ARMOR, MAIL, { ITEM_MOD_STRENGTH_SHORT = 30 }, later = true },
		beltLater28 = { 208, "INVTYPE_WAIST", ARMOR, MAIL, { ITEM_MOD_STRENGTH_SHORT = 28 }, later = true },
		chest20 = { 209, "INVTYPE_CHEST", ARMOR, MAIL, { RESISTANCE0_NAME = 20 } },
		chest35 = { 210, "INVTYPE_CHEST", ARMOR, MAIL, { RESISTANCE0_NAME = 35 } },
		ring30 = { 211, "INVTYPE_FINGER", ARMOR, 0, { ITEM_MOD_STRENGTH_SHORT = 30 } },
		ring25 = { 212, "INVTYPE_FINGER", ARMOR, 0, { ITEM_MOD_STRENGTH_SHORT = 25 } },
		ring20 = { 213, "INVTYPE_FINGER", ARMOR, 0, { ITEM_MOD_STRENGTH_SHORT = 20 } },
		ring15 = { 214, "INVTYPE_FINGER", ARMOR, 0, { ITEM_MOD_STRENGTH_SHORT = 15 } },
		ringUniq30 = { 215, "INVTYPE_FINGER", ARMOR, 0, { ITEM_MOD_STRENGTH_SHORT = 30 }, unique = true },
		wep2H35 = { 220, "INVTYPE_2HWEAPON", WEAPON, 1, { ITEM_MOD_STRENGTH_SHORT = 35 } },
		wep2H32 = { 221, "INVTYPE_2HWEAPON", WEAPON, 1, { ITEM_MOD_STRENGTH_SHORT = 32 } },
		wep1H20 = { 222, "INVTYPE_WEAPON", WEAPON, 4, { ITEM_MOD_STRENGTH_SHORT = 20 } },
		wep1H18 = { 223, "INVTYPE_WEAPON", WEAPON, 4, { ITEM_MOD_STRENGTH_SHORT = 18 } },
		wep1H15 = { 224, "INVTYPE_WEAPON", WEAPON, 4, { ITEM_MOD_STRENGTH_SHORT = 15 } },
		wep1H12 = { 225, "INVTYPE_WEAPON", WEAPON, 4, { ITEM_MOD_STRENGTH_SHORT = 12 } },
		shield25 = { 230, "INVTYPE_SHIELD", ARMOR, SHIELD, { ITEM_MOD_STRENGTH_SHORT = 25 } },
		shield15 = { 231, "INVTYPE_SHIELD", ARMOR, SHIELD, { ITEM_MOD_STRENGTH_SHORT = 15 } },
		holdable22 = { 232, "INVTYPE_HOLDABLE", ARMOR, 0, { ITEM_MOD_STRENGTH_SHORT = 22 } },
		holdable14 = { 233, "INVTYPE_HOLDABLE", ARMOR, 0, { ITEM_MOD_STRENGTH_SHORT = 14 } },
	}

	local worn, bags, dualWield = {}, {}, false
	local function ResetState()
		P.ClearWeighCaches()
	end

	WithMocks({
		{ C_Item, "GetItemInfoInstant", function(link)
			local d = itemDefs[link]
			if d then return d[1], nil, nil, d[2], nil, d[3], d[4] end
		end },
		{ C_Item, "GetItemStats", function(link) return itemDefs[link] and itemDefs[link][5] or {} end },
		{ C_Item, "IsItemDataCachedByID", function() return true end },
		{ C_Item, "IsEquippableItem", function(link) return itemDefs[link] ~= nil end },
		{ C_Item, "DoesItemExist", function(loc) return worn[loc.slot] ~= nil end },
		{ C_Item, "GetItemUniquenessByID", function(link)
			local d = itemDefs[link]
			return d and d.unique or false
		end },
		{ ItemLocation, "CreateFromEquipmentSlot", function(_, slot) return { slot = slot } end },
		{ _G, "GetInventoryItemLink", function(_, slot) return worn[slot] end },
		{ _G, "UnitLevel", function() return 40 end },
		{ _G, "CanDualWield", function() return dualWield end },
		{ _G, "ITEM_MIN_LEVEL", "Requires Level %d" },
		{ itemsMod, "levelPattern", MOCK_NIL },
		{ C_TooltipInfo, "GetBagItem", function(bag, slot)
			local link = bags[bag] and bags[bag][slot]
			local d = link and itemDefs[link]
			if d and d.later then
				return { lines = { { leftText = "Requires Level 50", leftColor = { r = 1, g = 0.1, b = 0.1 } } } }
			end
			return { lines = {} }
		end },
		{ C_Container, "GetContainerNumSlots", function(bag) return bags[bag] and #bags[bag] or 0 end },
		{ C_Container, "GetContainerItemInfo", function(bag, slot)
			local link = bags[bag] and bags[bag][slot]
			return link and { hyperlink = link } or nil
		end },
		{ C_Container, "GetContainerItemLink", function(bag, slot) return bags[bag] and bags[bag][slot] end },
	}, function()
		setuv(playerClassFn, "playerClass", "SHAMAN")
		setuv(getW, "weights", { STR = 1 })
		itemsMod.db.upgradeArrow = true
		itemsMod.db.upgradeBestOnly = true

		-- 1. Six identical pants + weaker/stronger belts + armor tie + level-gated upgrades.
		worn = { [5] = "eqChest", [6] = "eqBelt", [7] = "eqPants" }
		bags = {
			[0] = { "pantsDup", "pantsDup", "pantsDup", "pantsWorse", "belt10", "belt25", "belt18", "chest20", "chest35" },
			[1] = { "pantsDup", "pantsDup", "pantsDup", "beltLater18", "beltLater28", "beltLater30" },
		}
		ResetState()
		local w = P.ComputeBestBagUpgrades(false)
		assert(w[1] == true and not w[2] and not w[3] and not w[1001] and not w[1002] and not w[1003],
			"only the first of 6 identical pants keeps the green arrow")
		assert(not w[4], "worse pants are not in upgrade winners")
		assert(w[6] == true and not w[5] and not w[7], "only the strongest usable belt (25) wins")
		assert(w[1006] == "later" and not w[1004] and not w[1005],
			"only the strongest level-gated belt (30 > 25) keeps the grey arrow")
		assert(w[9] == true and not w[8], "armor tie-breaker picks higher armor chest (35 > 20)")

		-- 2. Shields, off-hand holdables, 2H weapons and 1H weapons rank in separate categories.
		dualWield = false
		worn = { [INVSLOT_MAINHAND] = "eqMH", [INVSLOT_OFFHAND] = "eqOH" }
		bags = { [0] = { "wep2H32", "wep2H35", "wep1H15", "wep1H20", "shield15", "shield25", "holdable14", "holdable22" } }
		ResetState()
		w = P.ComputeBestBagUpgrades(false)
		assert(w[2] == true and not w[1], "best 2H weapon wins its own bucket")
		assert(w[4] == true and not w[3], "best 1H weapon wins its own bucket")
		assert(w[6] == true and not w[5], "best shield wins its own bucket without hiding weapons/holdables")
		assert(w[8] == true and not w[7], "best off-hand holdable wins its own bucket without hiding shield/weapons")

		-- 3. Rings: 2 slots, second slot only if it beats the stronger worn ring, unique-equipped respected.
		worn = { [11] = "eqRing1", [12] = "eqRing2" }
		bags = { [0] = { "ring15", "ring30", "ring25" } }
		ResetState()
		w = P.ComputeBestBagUpgrades(false)
		assert(w[2] == true and w[3] == true and not w[1], "top 2 rings win when both beat worn rings")

		worn = { [11] = "eqRing1", [12] = "eqRingHigh" }
		bags = { [0] = { "ring25", "ring20" } }
		ResetState()
		w = P.ComputeBestBagUpgrades(false)
		assert(w[1] == true and not w[2], "second bag ring is hidden when it does not beat the stronger worn ring")

		worn = { [11] = "eqRing1", [12] = "eqRing2" }
		bags = { [0] = { "ringUniq30", "ringUniq30", "ring25" } }
		ResetState()
		w = P.ComputeBestBagUpgrades(false)
		assert(w[1] == true and not w[2] and w[3] == true, "duplicate unique-equipped ring skips the second copy")

		-- 4. Dual wield: up to 2 weapons when both hands improve; shield stays separate; 2H pairing exact.
		dualWield = true
		worn = { [INVSLOT_MAINHAND] = "eqMH", [INVSLOT_OFFHAND] = "eqOH" }
		bags = { [0] = { "wep1H15", "wep1H20", "wep1H18", "shield25" } }
		ResetState()
		w = P.ComputeBestBagUpgrades(false)
		assert(w[2] == true and w[3] == true and not w[1] and w[4] == true,
			"dual wield keeps top 2 weapons and best shield")

		worn = { [INVSLOT_MAINHAND] = "eqMH", [INVSLOT_OFFHAND] = "eqOHHigh" }
		bags = { [0] = { "wep1H20", "wep1H18" } }
		ResetState()
		w = P.ComputeBestBagUpgrades(false)
		assert(w[1] == true and not w[2], "dual wield keeps only 1 weapon when off-hand is already stronger")

		worn = { [INVSLOT_MAINHAND] = "eq2H40" }
		bags = { [0] = { "wep1H20", "wep1H18", "shield25" } }
		ResetState()
		w = P.ComputeBestBagUpgrades(false)
		assert(w[1] == true and not w[2] and w[3] == true,
			"against worn 2H (40): 1H (20) + Shield (25) win; 1H (18) hidden because 20+18 < 40")

		worn = { [INVSLOT_MAINHAND] = "eq2H30" }
		bags = { [0] = { "wep1H20", "wep1H18", "wep1H12", "shield15" } }
		ResetState()
		w = P.ComputeBestBagUpgrades(false)
		assert(w[1] == true and w[2] == true and not w[3] and w[4] == true,
			"against worn 2H (30): top 2 DW weapons (20+18) and shield (15) win; weaker 1H (12) hidden")

		-- 5. End-to-end ContainerFrame pass and option toggle (keeps red downgrade arrows intact).
		dualWield = false
		worn = { [7] = "eqPants" }
		bags = { [0] = { "pantsDup", "pantsDup", "pantsWorse" } }
		ResetState()
		local function MakeSlotButton(bagID, slotID)
			local b = NewFrame("Button")
			b.GetBagID = function() return bagID end
			b.GetID = function() return slotID end
			b.JunkIcon = false
			b.UpgradeIcon = NewFrame("Texture")
			return b
		end
		local b1, b2, b3 = MakeSlotButton(0, 1), MakeSlotButton(0, 2), MakeSlotButton(0, 3)
		local buttons = { b1, b2, b3 }
		local fakeFrame = NewFrame("Frame")
		fakeFrame:Show()
		fakeFrame.EnumerateValidItems = function() return ipairs(buttons) end
		WithMocks({
			{ _G, "ContainerFrameCombinedBags", fakeFrame },
			{ _G, "ContainerFrameContainer", { ContainerFrames = {} } },
		}, function()
			P.UpdateAllBags()
			assert(b1.UpgradeIcon:IsShown() and not b2.UpgradeIcon:IsShown() and not b3.UpgradeIcon:IsShown(),
				"bag frame shows green arrow only on best slot")
			assert(itemsMod:IsBagItemDowngrade(b3, 0, 3), "red downgrade arrow remains intact")

			itemsMod.db.upgradeBestOnly = false
			P.UpdateAllBags()
			assert(b1.UpgradeIcon:IsShown() and b2.UpgradeIcon:IsShown(),
				"disabling upgradeBestOnly restores arrows on all upgrades")
		end)
	end)

	setuv(playerClassFn, "playerClass", savedClass)
	setuv(getW, "weights", savedWeights)
	itemsMod.db.upgradeBestOnly = savedBestOnly
	itemsMod.db.upgradeArrow = savedArrow
	P.ClearWeighCaches()
	print("items_bag_best OK")
end)()
