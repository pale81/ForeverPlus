-- Bag sorting: category/sort-flag changes invalidate the cached sorted state,
-- manual clean-up button tracks completion, and timeouts do not mark unfinished bags as sorted.
(function()
	local items = ns:GetModule("Items")
	local SortOnOpen = upvalue(upvalue(items.OnLogin, "QueueSort"), "SortOnOpen")
	local SortBlocker = upvalue(SortOnOpen, "SortBlocker")
	local InvalidateBagLayout = upvalue(items.OnLogin, "InvalidateBagLayout")
	local UpdateSortOverlay = upvalue(items.OnLogin, "UpdateSortOverlay")
	local BagsUnchanged = upvalue(UpdateSortOverlay, "BagsUnchanged")
	local listeners = upvalue(ns.RegisterEvent, "listeners")
	assert(SortOnOpen and SortBlocker and InvalidateBagLayout and UpdateSortOverlay and BagsUnchanged, "sort internals")
	local flagHandler = listeners and listeners.BAG_SLOT_FLAGS_UPDATED and listeners.BAG_SLOT_FLAGS_UPDATED[items]
	assert(type(flagHandler) == "function", "BAG_SLOT_FLAGS_UPDATED registered on Items")

	-- Earlier tests may leave a watched sort unfinished; start from a clean idle state.
	local function ResetUpvalue(fn, name, value)
		for i = 1, 200 do
			local n = debug.getupvalue(fn, i)
			if not n then return end
			if n == name then debug.setupvalue(fn, i, value) return end
		end
	end
	ResetUpvalue(SortBlocker, "sorting", false)
	ResetUpvalue(SortOnOpen, "sortQueued", false)
	ResetUpvalue(SortOnOpen, "lastSort", 0)
	ResetUpvalue(SortOnOpen, "sortedLayout", nil)
	ResetUpvalue(SortOnOpen, "sortedRevision", nil)

	local saved = {
		sortBags = C_Container.SortBags,
		getInfo = C_Container.GetContainerItemInfo,
		getSlots = C_Container.GetContainerNumSlots,
		getFlag = C_Container.GetBagSlotFlag,
		getBpDisabled = C_Container.GetBackpackAutosortDisabled,
		getRtl = C_Container.GetSortBagsRightToLeft,
		newTicker = C_Timer.NewTicker,
		getTime = GetTime,
		inCombat = InCombatLockdown,
		getCursor = GetCursorInfo,
		autoSort = items.db.autoSort,
		sortSkip = items.db.sortSkip,
		sortButton = rawget(_G, "BagItemAutoSortButton"),
	}

	local sorts, locked, now, ticker = 0, false, 500, nil
	local bagFlags = { [1] = {}, [2] = {}, [3] = {}, [4] = {}, [5] = {} }
	local bpDisabled, rtl = false, false

	C_Container.SortBags = function()
		sorts = sorts + 1
	end
	C_Container.GetContainerNumSlots = function(bag)
		return bag == 0 and 2 or 0
	end
	C_Container.GetContainerItemInfo = function(bag, slot)
		return bag == 0 and slot == 1 and { isLocked = locked, itemID = 100, stackCount = 1 } or nil
	end
	C_Container.GetBagSlotFlag = function(bag, flag)
		return bagFlags[bag] and bagFlags[bag][flag] or false
	end
	C_Container.GetBackpackAutosortDisabled = function()
		return bpDisabled
	end
	C_Container.GetSortBagsRightToLeft = function()
		return rtl
	end
	C_Timer.NewTicker = function(_, fn)
		ticker = { fn = fn, Cancel = function(self) self.dead = true end }
		return ticker
	end
	GetTime = function()
		return now
	end
	InCombatLockdown = function()
		return false
	end
	GetCursorInfo = function()
		return nil
	end
	for _, name in ipairs({ "MerchantFrame", "MailFrame", "TradeFrame", "BankFrame", "GuildBankFrame",
		"AuctionHouseFrame", "ScrappingMachineFrame", "ItemSocketingFrame" }) do
		_G[name] = false
	end
	ns.ItemsPrivate.sellTicker = nil
	items.db.autoSort = true
	items.db.sortSkip = true

	-- Ensure sortOverlay is created on a mock BagItemAutoSortButton.
	local parentButton = NewFrame("Button", "BagItemAutoSortButton")
	_G.BagItemAutoSortButton = parentButton
	UpdateSortOverlay()
	local sortOverlay = upvalue(UpdateSortOverlay, "sortOverlay")
	assert(sortOverlay and sortOverlay:IsShown(), "sortOverlay created and shown")

	local function FinishSort()
		assert(ticker and not ticker.dead, "watch ticker active")
		now = now + 2
		ticker.fn(ticker)
		now = now + 2
		ticker.fn(ticker)
		assert(ticker.dead, "sort settled")
	end

	-- Initial sort finishes and caches layout + flags.
	SortOnOpen()
	assert(sorts == 1, "initial sort runs")
	FinishSort()
	now = now + 5
	assert(BagsUnchanged(), "bags count as unchanged right after finished sort")
	SortOnOpen()
	assert(sorts == 1, "unchanged layout skips automatic sort")
	sortOverlay:GetScript("OnClick")(sortOverlay)
	assert(sorts == 1, "unchanged layout skips clean-up button click")

	-- Assigning a bag category fires BAG_SLOT_FLAGS_UPDATED and invalidates the cached sorted layout.
	bagFlags[1][Enum.BagSlotFlags.ClassConsumables] = true
	flagHandler(items, "BAG_SLOT_FLAGS_UPDATED", 1)
	assert(not BagsUnchanged(), "category change invalidates unchanged state")
	SortOnOpen()
	assert(sorts == 2, "category change triggers automatic sort")
	FinishSort()
	now = now + 5
	assert(BagsUnchanged(), "new category layout is cached once settled")

	-- Toggling backpack auto-sort ignore invalidates the cached layout and button click starts watching.
	bpDisabled = true
	InvalidateBagLayout()
	assert(not BagsUnchanged(), "backpack autosort toggle invalidates unchanged state")
	sortOverlay:GetScript("OnClick")(sortOverlay)
	assert(sorts == 3, "clean-up button runs after backpack ignore change")
	FinishSort()
	now = now + 5
	assert(BagsUnchanged(), "manual button sort caches settled state")

	-- Toggling right-to-left sort direction invalidates the cached layout.
	rtl = true
	InvalidateBagLayout()
	assert(not BagsUnchanged(), "sort direction change invalidates unchanged state")
	SortOnOpen()
	assert(sorts == 4, "sort direction change triggers automatic sort")

	-- Timeout while an item stays locked must NOT record the unfinished layout as sorted.
	locked = true
	for _ = 1, 40 do
		if ticker.dead then
			break
		end
		now = now + 0.4
		ticker.fn(ticker)
	end
	assert(ticker.dead, "timeout ends watch ticker")
	locked = false
	now = now + 5
	assert(not BagsUnchanged(), "timed-out sort is not recorded as sorted")
	SortOnOpen()
	assert(sorts == 5, "next open sorts again after a timed-out sort")
	FinishSort()

	-- Restore global mocks and options.
	items.db.autoSort = saved.autoSort
	items.db.sortSkip = saved.sortSkip
	_G.BagItemAutoSortButton = saved.sortButton
	C_Container.SortBags = saved.sortBags
	C_Container.GetContainerItemInfo = saved.getInfo
	C_Container.GetContainerNumSlots = saved.getSlots
	C_Container.GetBagSlotFlag = saved.getFlag
	C_Container.GetBackpackAutosortDisabled = saved.getBpDisabled
	C_Container.GetSortBagsRightToLeft = saved.getRtl
	C_Timer.NewTicker = saved.newTicker
	GetTime = saved.getTime
	InCombatLockdown = saved.inCombat
	GetCursorInfo = saved.getCursor
	print("bag sort flags OK")
end)()
