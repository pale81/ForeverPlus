-- EquipGuard: fishing pole & riding trinket alerts, out-of-combat weapon restore,
-- instance prep checks (durability, ammo, reagents, bag space) and cooldowns.
(function()
	local mod = ns:GetModule("EquipGuard")
	assert(mod, "EquipGuard module loaded")
	assert(mod.db.enabled == true and mod.db.checkFishingPole == true and mod.db.checkRidingGear == true and mod.db.checkInstancePrep == true, "defaults enabled")

	local newCount = 0
	for _, opt in ipairs(mod.options or {}) do
		if opt.key and opt.new == true then
			newCount = newCount + 1
		end
	end
	assert(newCount == 5, "all EquipGuard options marked new = true")

	local saved = {
		getInvID = GetInventoryItemID,
		getInvDur = GetInventoryItemDurability,
		getInvCount = GetInventoryItemCount,
		getItemInstant = C_Item.GetItemInfoInstant,
		getItemCount = C_Item.GetItemCount,
		getItemName = C_Item.GetItemNameByID,
		equipByName = C_Item.EquipItemByName,
		isSpellKnown = C_SpellBook.IsSpellKnown,
		getFreeSlots = C_Container.GetContainerNumFreeSlots,
		unitClass = UnitClass,
		unitChannel = UnitChannelInfo,
		isMounted = IsMounted,
		inCombat = InCombatLockdown,
		getTime = GetTime,
		printAlways = ns.PrintAlways,
		enabled = mod.db.enabled,
		checkPole = mod.db.checkFishingPole,
		checkRiding = mod.db.checkRidingGear,
		checkPrep = mod.db.checkInstancePrep,
		threshold = mod.db.durabilityThreshold,
		lastWeapons = mod.cdb.lastWeapons,
	}

	local WEAPON = ns.Number(Enum and Enum.ItemClass and Enum.ItemClass.Weapon, 2)
	local POLE = ns.Number(Enum and Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Fishingpole, 20)
	local SWORD = ns.Number(Enum and Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Sword1H, 7)
	local BOW = ns.Number(Enum and Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Bows, 2)

	local equipped = {
		[16] = 6256,  -- Fishing Pole
		[13] = 11122, -- Carrot on a Stick
		[18] = 2504,  -- Worn Shortbow
	}
	local itemTypes = {
		[6256] = { WEAPON, POLE },
		[9001] = { WEAPON, SWORD },
		[9002] = { WEAPON, SWORD },
		[2504] = { WEAPON, BOW },
	}
	local bagCounts = { [9001] = 1, [9002] = 1, [17030] = 0 }
	local durability = { [1] = { 30, 100 }, [5] = { 80, 100 } }
	local freeBags = { [0] = { 1, 0 }, [1] = { 1, 0 }, [2] = { 12, 1 } } -- bag 2 is quiver (bagType=1), must not count
	local ammoCount = 50
	local knownSpells = { [20608] = true } -- Reincarnation
	local classToken = "HUNTER"
	local mounted = false
	local channeling = nil
	local combat = false
	local now = 1000
	local equippedCalls = {}
	local printed = {}

	GetInventoryItemID = function(_, slot) return equipped[slot] end
	GetInventoryItemDurability = function(slot)
		local d = durability[slot]
		if d then return d[1], d[2] end
	end
	GetInventoryItemCount = function(_, slot)
		if slot == 0 then return ammoCount end
		return 1
	end
	C_Item.GetItemInfoInstant = function(id)
		local t = itemTypes[id]
		if t then return id, nil, nil, nil, nil, t[1], t[2] end
		return id, nil, nil, nil, nil, 0, 0
	end
	C_Item.GetItemCount = function(id) return bagCounts[id] or 0 end
	C_Item.GetItemNameByID = function(id)
		if id == 11122 then return "Carrot on a Stick" end
		if id == 17030 then return "Ankh" end
	end
	C_Item.EquipItemByName = function(itemID, slot)
		equippedCalls[#equippedCalls + 1] = { itemID = itemID, slot = slot }
		equipped[slot] = itemID
	end
	C_SpellBook.IsSpellKnown = function(id) return knownSpells[id] == true end
	C_Container.GetContainerNumFreeSlots = function(bag)
		local b = freeBags[bag]
		if b then return b[1], b[2] end
		return 0, 0
	end
	UnitClass = function() return classToken, classToken, 3 end
	UnitChannelInfo = function() return channeling end
	IsMounted = function() return mounted end
	InCombatLockdown = function() return combat end
	GetTime = function() return now end
	ns.PrintAlways = function(fmt, ...)
		printed[#printed + 1] = select("#", ...) > 0 and fmt:format(...) or fmt
	end

	mod.db.enabled = true
	mod.db.checkFishingPole = true
	mod.db.checkRidingGear = true
	mod.db.checkInstancePrep = true
	mod.db.durabilityThreshold = 40
	mod.cdb.lastWeapons = { main = 9001, off = 9002 }

	-- 1. Channeling (active fishing) suppresses target warning for fishing pole
	channeling = "Fishing"
	local issues = mod.CollectIssues("target")
	local hasPole, hasRiding = false, false
	for _, it in ipairs(issues) do
		if it.kind == "fishingPole" then hasPole = true end
		if it.kind == "ridingGear" then hasRiding = true end
	end
	assert(not hasPole, "active fishing channel suppresses target pole warning")
	assert(hasRiding, "dismounted riding trinket still flagged")

	-- 2. Mounted suppresses riding trinket warning, but flags fishing pole
	channeling = nil
	mounted = true
	issues = mod.CollectIssues("mount")
	assert(#issues == 1 and issues[1].kind == "fishingPole" and issues[1].canRestore == true, "mounted flags fishing pole with restore available")

	-- 3. Instance check collects all issues (pole, riding, durability, hunter ammo, normal bag space)
	mounted = false
	issues = mod.CollectIssues("instance")
	local kinds = {}
	for _, it in ipairs(issues) do kinds[it.kind] = true end
	assert(kinds.fishingPole and kinds.ridingGear and kinds.durability and kinds.ammo and kinds.bags, "all hunter instance issues detected")

	-- 4. Shaman class reagent check only triggers when spell is known
	classToken = "SHAMAN"
	issues = mod.CollectIssues("instance")
	kinds = {}
	for _, it in ipairs(issues) do kinds[it.kind] = true end
	assert(kinds.reagent == true, "missing Ankh detected for Shaman with Reincarnation")
	knownSpells[20608] = false
	issues = mod.CollectIssues("instance")
	kinds = {}
	for _, it in ipairs(issues) do kinds[it.kind] = true end
	assert(not kinds.reagent, "no reagent warning when spell is not learned")

	-- 5. Evaluate shows banner with Restore button and honors combat deferral on RestoreWeapons
	mod.Evaluate("instance", true)
	local frame = _G.ForeverPlusEquipGuardFrame
	assert(frame and frame:IsShown(), "EquipGuard banner shown")
	assert(frame.RestoreButton and frame.RestoreButton:IsShown(), "Restore weapon button shown for fishing pole")

	combat = true
	equippedCalls = {}
	printed = {}
	mod.RestoreWeapons()
	assert(#equippedCalls == 0, "RestoreWeapons does not equip in combat")
	assert(#printed == 1 and printed[1] == ns.L.EQUIPGUARD_COMBAT_QUEUED, "combat deferral printed")

	combat = false
	local queue = ns.CorePrivate and ns.CorePrivate.regenQueue
	assert(queue and #queue > 0, "weapon restore queued in RunOutOfCombat")
	ns.CorePrivate.regenQueue = {}
	for i = 1, #queue do queue[i]() end
	assert(#equippedCalls == 2 and equippedCalls[1].itemID == 9001 and equippedCalls[2].itemID == 9002, "main and off hand restored after combat")

	-- 6. Clean state reports all ok on manual check
	equipped[13] = nil
	durability[1] = { 100, 100 }
	ammoCount = 400
	freeBags[0] = { 10, 0 }
	printed = {}
	mod.Command("ready")
	assert(#printed == 1 and printed[1] == ns.L.EQUIPGUARD_ALL_OK, "manual check prints all ready when no issues exist")
	assert(not frame:IsShown(), "banner hidden once all issues resolved")

	-- Restore globals
	GetInventoryItemID = saved.getInvID
	GetInventoryItemDurability = saved.getInvDur
	GetInventoryItemCount = saved.getInvCount
	C_Item.GetItemInfoInstant = saved.getItemInstant
	C_Item.GetItemCount = saved.getItemCount
	C_Item.GetItemNameByID = saved.getItemName
	C_Item.EquipItemByName = saved.equipByName
	C_SpellBook.IsSpellKnown = saved.isSpellKnown
	C_Container.GetContainerNumFreeSlots = saved.getFreeSlots
	UnitClass = saved.unitClass
	UnitChannelInfo = saved.unitChannel
	IsMounted = saved.isMounted
	InCombatLockdown = saved.inCombat
	GetTime = saved.getTime
	ns.PrintAlways = saved.printAlways
	mod.db.enabled = saved.enabled
	mod.db.checkFishingPole = saved.checkPole
	mod.db.checkRidingGear = saved.checkRiding
	mod.db.checkInstancePrep = saved.checkPrep
	mod.db.durabilityThreshold = saved.threshold
	mod.cdb.lastWeapons = saved.lastWeapons
	mod:UpdateWatch()
	print("EquipGuard OK")
end)()
