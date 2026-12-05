-- Services: depositing reagents reads a large bank in slices within a time budget per step, then moves one stack per
-- step without reading the whole bank again, and asks the item data once per item for the run.
(function()
	local services = ns:GetModule("Services")
	local depositReagents = uv(services.Apply, "CreateDepositButton")
	depositReagents = uv(depositReagents, "DepositReagents")
	local step = uv(depositReagents, "Step")
	local saved = {
		slots = C_Container.GetContainerNumSlots, item = C_Container.GetContainerItemInfo,
		split = C_Container.SplitContainerItem, pickup = C_Container.PickupContainerItem,
		info = C_Item.GetItemInfo, maxStack = C_Item.GetItemMaxStackSizeByID, cached = C_Item.IsItemDataCachedByID,
		bank = C_Bank, cursor = GetCursorInfo, clear = ClearCursor, bankFrame = rawget(_G, "BankFrame"),
		combat = InCombatLockdown, ticker = ns.NewTicker, print = ns.Print, clock = debugprofilestop,
	}
	-- Six bank tabs of 98 slots, full of other items except one stack of linen and the last slots.
	local TABS = { 6, 7, 8, 9, 10, 11 }
	local bags = {}
	for _, tab in ipairs(TABS) do
		bags[tab] = {}
		for slot = 1, 98 do
			bags[tab][slot] = { itemID = 1000 + slot, stackCount = 1 }
		end
	end
	bags[6][5] = { itemID = 2589, stackCount = 10 }
	bags[11][97], bags[11][98] = nil, nil
	bags[0] = {
		[1] = { itemID = 2589, stackCount = 15 },
		[2] = { itemID = 118, stackCount = 3 },
		[3] = { itemID = 2592, stackCount = 4 },
		[4] = { itemID = 118, stackCount = 2 },
	}
	local now, reads = 0, 0
	debugprofilestop = function() return now end
	local playerSlots = 4
	C_Container.GetContainerNumSlots = function(bag)
		return (bag == 0 and playerSlots) or (bags[bag] and 98) or 0
	end
	C_Container.GetContainerItemInfo = function(bag, slot)
		now, reads = now + 0.01, reads + 1
		local item = bags[bag] and bags[bag][slot]
		return item and { itemID = item.itemID, stackCount = item.stackCount, hyperlink = "item:" .. item.itemID } or nil
	end
	local cursor
	C_Container.SplitContainerItem = function(bag, slot, count)
		local item = bags[bag][slot]
		item.stackCount = item.stackCount - count
		cursor = { itemID = item.itemID, stackCount = count }
	end
	C_Container.PickupContainerItem = function(bag, slot)
		local item = bags[bag] and bags[bag][slot]
		if not cursor then
			bags[bag][slot], cursor = nil, item
		elseif not item then
			bags[bag][slot], cursor = cursor, nil
		elseif item.itemID == cursor.itemID then
			item.stackCount, cursor = item.stackCount + cursor.stackCount, nil
		end
	end
	GetCursorInfo = function() return cursor and "item" or nil end
	ClearCursor = function() cursor = nil end
	local infoReads = {}
	C_Item.GetItemInfo = function(link)
		infoReads[link] = (infoReads[link] or 0) + 1
		local reagent = link == "item:2589" or link == "item:2592"
		return "x", nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, reagent
	end
	C_Item.GetItemMaxStackSizeByID = function() return 20 end
	C_Item.IsItemDataCachedByID = function() return true end
	C_Bank = { CanUseBank = function() return true end, FetchPurchasedBankTabIDs = function() return TABS end }
	BankFrame = { IsShown = function() return true end }
	InCombatLockdown = function() return false end
	ns.NewTicker = function() return { Cancel = function() end } end
	ns.Print = function() end
	ns:GetModule("Restock").cdb.items = {}

	depositReagents()
	local steps, maxReads = 0, 0
	while uv(step, "run") and steps < 60 do
		reads = 0
		step()
		maxReads = math.max(maxReads, reads)
		steps = steps + 1
	end
	assert(not uv(step, "run"), "the deposit run ends")
	assert(maxReads <= 210, "each step reads the bank within its budget: " .. maxReads)
	assert(bags[6][5].stackCount == 20 and not bags[0][1], "10 linen fill the bank stack")
	assert(bags[11][97] and bags[11][97].itemID == 2589 and bags[11][97].stackCount == 5
		and bags[11][98] and bags[11][98].itemID == 2592, "the other 5 linen and then the thread take the free slots in order")
	assert(bags[0][2] and bags[0][4], "the potions stay in the bags")
	assert((infoReads["item:118"] or 0) <= 1, "the item data of the potion is asked once for the run")

	-- First-time item classification can also be expensive, even after the bank is indexed.
	playerSlots = 40
	bags[0], bags[11][98] = {}, nil
	for slot = 1, playerSlots - 1 do
		bags[0][slot] = { itemID = 5000 + slot, stackCount = 1 }
	end
	bags[0][playerSlots] = { itemID = 2592, stackCount = 3 }
	local getItem = C_Item.GetItemInfo
	C_Item.GetItemInfo = function(...)
		now = now + 0.24
		return getItem(...)
	end
	depositReagents()
	local maxElapsed = 0
	for _ = 1, 60 do
		local start = now
		step()
		maxElapsed = math.max(maxElapsed, now - start)
		if not uv(step, "run") then break end
	end
	assert(not uv(step, "run") and not bags[0][playerSlots] and bags[11][98].itemID == 2592,
		"the bag scan resumes across steps and reaches the reagent after the non-reagents")
	assert(maxElapsed <= 2.25, "the bank and player bags share the per-step scan budget: " .. maxElapsed)

	-- No matching stack has room, so a search across all tabs must yield before trying a free slot.
	C_Item.GetItemInfo = getItem
	playerSlots = 1
	bags[0] = { { itemID = 2589, stackCount = 6 } }
	for _, tab in ipairs(TABS) do
		for slot = 1, 98 do
			bags[tab][slot] = { itemID = 2589, stackCount = 20 }
		end
	end
	bags[11][98] = nil
	local savedLimit = uv(step, "MAX_STEPS")
	setuv(step, "MAX_STEPS", 3)
	depositReagents()
	maxElapsed = 0
	for _ = 1, 60 do
		local start = now
		step()
		maxElapsed = math.max(maxElapsed, now - start)
		if not uv(step, "run") then break end
	end
	setuv(step, "MAX_STEPS", savedLimit)
	assert(not uv(step, "run") and not bags[0][1] and bags[11][98].stackCount == 6,
		"the target search resumes until it reaches a free slot")
	assert(maxElapsed <= 2.02, "checking full stacks stays within the budget: " .. maxElapsed)

	C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo = saved.slots, saved.item
	C_Container.SplitContainerItem, C_Container.PickupContainerItem = saved.split, saved.pickup
	C_Item.GetItemInfo, C_Item.GetItemMaxStackSizeByID, C_Item.IsItemDataCachedByID = saved.info, saved.maxStack, saved.cached
	C_Bank, GetCursorInfo, ClearCursor, BankFrame = saved.bank, saved.cursor, saved.clear, saved.bankFrame
	InCombatLockdown, ns.NewTicker, ns.Print, debugprofilestop = saved.combat, saved.ticker, saved.print, saved.clock
	print("services deposit in slices OK")
end)()
