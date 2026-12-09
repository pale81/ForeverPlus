-- Auction house: item keys with random suffixes, missing tooltip data, empty-slice redraws and scroll reset
(function()
	local A = ns:GetModule("Auction")
	local F = A.Filter
	local savedRating, savedAPI, savedAfter, savedClock = ns.ItemLinkRating, C_AuctionHouse, C_Timer.After, debugprofilestop
	local savedCached, savedRequest, savedInfo = C_Item.IsItemDataCachedByID, C_Item.RequestLoadItemDataByID, C_Item.GetItemInfo
	local savedEquippable, savedTipKey, savedTipLink = C_Item.IsEquippableItem, C_TooltipInfo.GetItemKey, C_TooltipInfo.GetHyperlink
	local savedInstant, savedStats = C_Item.GetItemInfoInstant, C_Item.GetItemStats
	local savedExist = C_Item.DoesItemExist
	-- ItemLinkRating returns nil (loading) when tooltip lines are missing instead of discarding the item as unusable
	local tipReady = false
	local testLink = "|Hitem:77701|h[Test Neck]|h"
	C_Item.IsEquippableItem = function(x) return x == testLink or x == 101 or x == 102 or x == 103 end
	C_Item.IsItemDataCachedByID = function() return true end
	C_Item.GetItemInfoInstant = function() return 77701, nil, nil, "INVTYPE_NECK", nil, Enum.ItemClass.Armor, 0 end
	C_Item.GetItemStats = function() return { ITEM_MOD_INTELLECT_SHORT = 1000, ITEM_MOD_STAMINA_SHORT = 1000, ITEM_MOD_STRENGTH_SHORT = 1000 } end
	C_Item.DoesItemExist = function() return false end
	Fire("PLAYER_EQUIPMENT_CHANGED")
	C_TooltipInfo.GetHyperlink = function() return tipReady and { lines = {} } or nil end
	assert(ns.ItemLinkRating(testLink) == nil, "missing tooltip lines keep item loading instead of unusable")
	tipReady = true
	local g, blk, percent = ns.ItemLinkRating(testLink)
	assert(type(g) == "number" and g > 0 and blk == "ok" and percent == nil,
		"once tooltip lines arrive, the empty slot upgrade rates in points without a percentage")
	C_Item.GetItemInfoInstant, C_Item.GetItemStats, C_Item.DoesItemExist = savedInstant, savedStats, savedExist
	C_TooltipInfo.GetHyperlink = savedTipLink
	Fire("PLAYER_EQUIPMENT_CHANGED")
	-- Suffix items wait for ITEM_KEY_ITEM_INFO_RECEIVED instead of falling back to the bare base link; non-equippable items skip loading
	local queue, clock, requested, keyInfoReady, sampleLinks, tipKeyLinks = {}, 0, {}, {}, {}, {}
	local redraws, scrolledToBegin = 0, 0
	C_Timer.After = function(delay, fn) queue[#queue + 1] = { delay = delay, fn = fn } end
	local function Flush()
		while #queue > 0 do
			table.remove(queue, 1).fn()
		end
	end
	debugprofilestop = function() return clock end
	C_Item.IsEquippableItem = function(id) return id == 101 or id == 102 or id == 103 end
	C_Item.IsItemDataCachedByID = function() return true end
	C_Item.RequestLoadItemDataByID = function(id) requested[id] = (requested[id] or 0) + 1 end
	C_Item.GetItemInfo = function(arg)
		if arg == 101 then return "Bare", "|Hitem:101|h" end
		if arg == 102 then return "Bare", "|Hitem:102|h" end
		return nil
	end
	C_AuctionHouse = {
		HasFullBrowseResults = function() return true end,
		RequestMoreBrowseResults = function() end,
		GetItemKeyInfo = function(key) return keyInfoReady[key.itemID] and { itemName = "Item" } or nil end,
		GetItemKeySampleLink = function(key) return sampleLinks[key.itemID] end,
		GetItemKeyRequiredLevel = function() return 20 end,
	}
	C_TooltipInfo.GetItemKey = function(id, _, suffix)
		return tipKeyLinks[id .. ":" .. suffix] and { hyperlink = tipKeyLinks[id .. ":" .. suffix] } or nil
	end
	ns.ItemLinkRating = function(link)
		if link == "|Hitem:101::::::590|h" then return 12, "ok" end
		if link == "|Hitem:102::::::610|h" then return 6, "ok" end
		if link == "|Hitem:101|h" or link == "|Hitem:102|h" then return -5 end -- bare item without suffix stats
		return false
	end
	keyInfoReady[102] = true
	tipKeyLinks["102:610"] = "|Hitem:102::::::610|h"
	local rows = {
		{ itemKey = { itemID = 999, itemSuffix = 0 }, minPrice = 10000, totalQuantity = 5 }, -- non-equippable
		{ itemKey = { itemID = 101, itemSuffix = 590 }, minPrice = 20000, totalQuantity = 1 }, -- suffix loading
		{ itemKey = { itemID = 102, itemSuffix = 610 }, minPrice = 10000, totalQuantity = 1 }, -- suffix via TooltipInfo
	}
	local provider
	local frame = { browseResults = rows, IsShown = function() return true end,
		ItemList = { isInitialized = true, getNumEntries = function() return 0 end, searchStartedFunc = function() return true end,
			ScrollBox = { ScrollToBegin = function() scrolledToBegin = scrolledToBegin + 1 end },
			SetDataProvider = function(_, _, entry, count, hasFull) provider = { entry = entry, count = count, hasFull = hasFull } end,
			RefreshScrollFrame = function() redraws = redraws + 1; provider.count() end } }
	AuctionHouseFrame = { BrowseResultsFrame = frame }
	A.db.vendorBuyFilter, A.db.scoreSort, A.db.scoreValueSort, A.db.hideVendorItems = false, true, false, false
	F.Apply()
	assert(scrolledToBegin == 1, "switching sort scrolls list to the top")
	assert(not requested[999], "non-equippable rows do not request item data")
	assert(provider.count() == 1 and provider.entry(1) == rows[3], "tooltip itemKey fallback rates suffix item; pending suffix waits")
	assert(#F.State.loading == 1 and F.State.loading[1] == rows[2], "unloaded suffix row waits in loading")
	keyInfoReady[101] = true
	sampleLinks[101] = "|Hitem:101::::::590|h"
	F.ItemInfo(A, "ITEM_KEY_ITEM_INFO_RECEIVED", 101)
	Flush()
	assert(provider.count() == 2 and provider.entry(1) == rows[2] and provider.entry(2) == rows[3],
		"after ITEM_KEY_ITEM_INFO_RECEIVED suffix upgrade joins above smaller gain")
	-- Switching to Value (gain per gold): row 2 is 12 / 2g = 6/g, row 3 is 6 / 1g = 6/g (tie -> row 2 earlier index); raise row 2 price to 4g -> 3/g < 6/g
	rows[2].minPrice = 40000
	A.db.scoreValueSort = true
	A:OnOptionChanged("scoreValueSort")
	assert(not A.db.scoreSort and scrolledToBegin == 2, "switching to value disables upgrades and scrolls to top")
	assert(provider.count() == 2 and provider.entry(1) == rows[3] and provider.entry(2) == rows[2],
		"value sort puts higher gain per gold first")
	-- Empty scan slices do not redraw unnecessarily, keep hasFull false while scanning, and redraw once on completion
	local worseRows = {}
	for i = 1, 6 do worseRows[i] = { itemKey = { itemID = 103, itemSuffix = 0 }, minPrice = 10000, totalQuantity = 1 } end
	sampleLinks[103] = "|Hitem:103|h"
	ns.ItemLinkRating = function()
		clock = clock + 0.3
		return -1
	end
	frame.browseResults = worseRows
	redraws = 0
	F.Apply()
	assert(provider.count() == 0 and provider.hasFull() == false, "hasFull stays false while slices remain")
	redraws = 0
	Flush()
	assert(provider.count() == 0 and provider.hasFull() == true and redraws == 1,
		"empty slices avoid mid-scan redraws and redraw once when scan finishes: " .. redraws)
	A.ClearOwnFilters()
	ns.ItemLinkRating, C_AuctionHouse, C_Timer.After, debugprofilestop = savedRating, savedAPI, savedAfter, savedClock
	C_Item.IsItemDataCachedByID, C_Item.RequestLoadItemDataByID, C_Item.GetItemInfo = savedCached, savedRequest, savedInfo
	C_Item.IsEquippableItem, C_TooltipInfo.GetItemKey, C_TooltipInfo.GetHyperlink = savedEquippable, savedTipKey, savedTipLink
	print("auction suffix and scan redraw OK")
end)()
-- Auction house: a scan that finds hits in every slice redraws Blizzard's list at most every half second
;(function()
	local A = ns:GetModule("Auction")
	local F = A.Filter
	local savedRating, savedAPI, savedAfter, savedClock, savedTime = ns.ItemLinkRating, C_AuctionHouse, C_Timer.After, debugprofilestop, GetTime
	local savedCached = C_Item.IsItemDataCachedByID
	local queue, clock, now, redraws = {}, 0, 100, 0
	C_Timer.After = function(_, fn) queue[#queue + 1] = fn end
	local function Tick() table.remove(queue, 1)() end
	debugprofilestop = function() return clock end
	GetTime = function() return now end
	-- every rating costs 0.3 ms of the 0.5 ms slice: two rows per slice, each an upgrade
	ns.ItemLinkRating = function(link)
		clock = clock + 0.3
		return tonumber(link:match("item:(%d+)")), "ok"
	end
	C_AuctionHouse = { HasFullBrowseResults = function() return true end, RequestMoreBrowseResults = function() end,
		GetItemKeySampleLink = function(key) return "|Hitem:" .. key.itemID .. "|h" end }
	C_Item.IsItemDataCachedByID = function() return true end
	local rows, provider = {}, nil
	for i = 1, 20 do rows[i] = { itemKey = { itemID = i }, minPrice = 10, totalQuantity = 1 } end
	local frame = { browseResults = rows, IsShown = function() return true end,
		ItemList = { getNumEntries = function() return 0 end, searchStartedFunc = function() return true end,
			SetDataProvider = function(_, _, entry, count) provider = { entry = entry, count = count } end,
			RefreshScrollFrame = function() redraws = redraws + 1 end } }
	AuctionHouseFrame = { BrowseResultsFrame = frame }
	A.db.vendorBuyFilter, A.db.scoreSort, A.db.scoreValueSort, A.db.hideVendorItems = false, true, false, false
	F.Apply()
	redraws = 0
	provider.count()
	for _ = 1, 40 do
		if #queue > 0 then Tick() end
	end
	assert(F.State.judged == 20 and #F.State.list == 20, "the scan goes on while the redraw waits")
	assert(redraws == 1, "within half a second only the first slice with hits redraws: " .. redraws)
	now = now + 0.5
	while #queue > 0 do Tick() end
	assert(redraws == 2 and provider.count() == 20, "the owed redraw comes after half a second: " .. redraws)
	A.db.scoreSort = false
	F.Apply()
	ns.ItemLinkRating, C_AuctionHouse, C_Timer.After, debugprofilestop, GetTime = savedRating, savedAPI, savedAfter, savedClock, savedTime
	C_Item.IsItemDataCachedByID = savedCached
	print("auction redraw throttle OK")
end)()
