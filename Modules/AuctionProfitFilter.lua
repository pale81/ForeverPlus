-- Auction house: Profit filter: the buy list shows only items whose cheapest offer costs
local _, ns = ...
local L = ns.L
local Auction = ns:GetModule("Auction")
local P = ns.AuctionPrivate
local ItemIDOf, OnItemCell, OnItemCellCleared, OnItemCellTruncated = P.ItemIDOf, P.OnItemCell, P.OnItemCellCleared, P.OnItemCellTruncated
local Rated, VendorPrice = P.Rated, P.VendorPrice

---------------------------------------------------------------------------
-- Profit filter: the buy list shows only items whose cheapest offer costs
-- less than a merchant pays (buy at the auction, sell to the merchant; the
-- 5 % auction cut does not apply to a merchant sale). Blizzard's list keeps
-- its own results; only its data provider is swapped for a view onto them.
-- The view grows with the pages that arrive and asks for more pages while it
-- holds less than a screenful or the list is scrolled to its end.
---------------------------------------------------------------------------
local FILTER_WANTED = 30      -- profitable rows to collect before paging stops by itself
local FILTER_AUTO_PAGES = 20  -- pages requested by itself per search
local FILTER_AUTO_SECONDS = 10 -- seconds after which the search for the first hits is given up
local FILTER_NEAR_END = 8     -- rows before the end of the view that ask for more
local FILTER_RETRY = 2        -- seconds until a request without an answer is repeated
local FILTER_BATCH = 150      -- rows judged per slice at most; the rest follows on the next frame
local FILTER_BUDGET = 0.5     -- milliseconds per slice
local REDRAW_INTERVAL = 0.5   -- seconds between redraws of Blizzard's list while the scan goes on (one costs ~4.5 ms)

local filter = {
	source = nil,      -- Blizzard's results table the view was built from
	verdict = {},      -- [row index] = true/false once judged
	judged = 0,        -- rows of the source judged so far (rows waiting for item data included)
	list = {},         -- profitable rows in the order of Blizzard's list
	late = {},         -- rows shown after a late verdict (item data arrived), placed on the next refresh
	waiting = {},      -- [item ID] = row indexes waiting for the merchant price
	requests = 0,      -- pages requested by itself for this search
	requestedAt = -1,  -- row count at the last request
	requestTime = 0,
	capped = false,    -- no further pages are requested by itself
	keys = {},         -- [row] = { rank, value, index }: place of a shown row in the view
	loading = {},      -- rows that passed but wait for item data to be rated
	rerate = false,    -- item data arrived: the loading rows are rated again on the next refresh
	requested = {},    -- [item ID] = true: item data requested during this search
}
local originalProvider
local ownCount -- the view's count function while it is in place
local refreshQueued, redrawOwed, refreshDelay, refreshGen = false, false, 0, 0
local lastRedraw -- GetTime() of the last redraw in this search; nil: the first one may come at once

-- The merchant price; 0 for an item that is loaded but has none, nil until its data is there.
local function KnownVendorPrice(itemID)
	if not itemID then
		return 0
	end
	return VendorPrice(itemID) or (C_Item.IsItemDataCachedByID(itemID) and 0 or nil)
end

-- true/false, or nil while the merchant price of the item is not known.
function P.Profitable(rowData)
	if rowData.isVirtualEntry or rowData.totalQuantity == 0 then
		return false
	end
	local price = rowData.minPrice
	if type(price) ~= "number" or price <= 0 then
		return false
	end
	local itemID = ItemIDOf(rowData)
	local vendor = KnownVendorPrice(itemID)
	if not vendor then
		return nil, itemID
	end
	local margin = (Auction.db.vendorMinMargin or 0) / 100
	return vendor > price and price <= vendor * (1 - margin)
end

-- The view is Blizzard's list filtered for profit or without merchant goods, and/or sorted by rating.
local function ViewActive()
	return Auction.db.vendorBuyFilter or Auction.db.hideVendorItems or Rated()
end

-- The view leaves rows out: it pages by itself, since Blizzard asks for more only near the end of its own list.
local function Hiding()
	return Auction.db.vendorBuyFilter or Auction.db.hideVendorItems or Rated()
end

-- Goods a merchant sells for gold: the bundled list, the recipes of the recipe vendors (Data/Radar.lua) and what this
-- character saw at merchants.
local merchantGoods

function Auction.IsMerchantGood(itemID)
	if not itemID then
		return false
	end
	if not merchantGoods then
		merchantGoods = {}
		for _, id in ipairs(ns.VendorItemsEG or {}) do
			merchantGoods[id] = true
		end
		for _, vendor in pairs(ns.RadarData and ns.RadarData.vendors or {}) do
			for _, id in ipairs(type(vendor[5]) == "table" and vendor[5] or {}) do
				merchantGoods[id] = true
			end
		end
	end
	return merchantGoods[itemID] or (Auction.cdb and Auction.cdb.vendorBuyPrices[itemID] ~= nil) or false
end

-- Ranks by rating: better and wearable now, better once the level is reached, other equipment, nothing to compare,
-- rating not known yet (item data loading).
local RANK_UPGRADE, RANK_LATER, RANK_WORSE, RANK_NONE, RANK_LOADING = 1, 2, 3, 4, 5

-- Key of a rated row: by gain, or with the value sort by gain per gold of the cheapest offer.
-- Also keeps the absolute gain, gain per gold and percentage for the label.
local function RatedKey(rank, gain, percent, rowData, index)
	local perGold
	local price = ns.Number(rowData.minPrice)
	if price and price > 0 then
		perGold = gain / (price / 10000)
	end
	if Auction.db.scoreValueSort then
		return { rank, perGold or 0, index, gain, perGold, percent }
	end
	return { rank, gain, index, gain, perGold, percent }
end

local function ValidItemLink(link)
	return type(link) == "string" and not ns.Secret(link) and link:find("item:", 1, true) and link or nil
end

local function RequestItemData(itemID)
	if not itemID or C_Item.IsItemDataCachedByID(itemID) then
		return
	end
	if not filter.requested[itemID] then
		filter.requested[itemID] = true
		C_Item.RequestLoadItemDataByID(itemID)
	end
end

-- Item link of a row for rating and whether its data is still loading.
-- Asks Blizzard for the item key info when no sample link is there yet so random-enchant suffixes
-- (itemSuffix ~= 0) are not rated by the bare base item without their bonus stats.
local function RatedLink(rowData)
	local itemKey = rowData and rowData.itemKey
	local itemID = ItemIDOf(rowData)
	if not itemID or (itemKey and itemKey.battlePetSpeciesID and itemKey.battlePetSpeciesID > 0) then
		return nil, false
	end
	local link = Auction.RowLink(rowData, itemKey)
	if link then
		return link, false
	end
	if C_Item.IsEquippableItem and not C_Item.IsEquippableItem(itemID) then
		return nil, false
	end
	local keyLoaded = true
	if itemKey and C_AuctionHouse and C_AuctionHouse.GetItemKeyInfo then
		if not C_AuctionHouse.GetItemKeyInfo(itemKey) then
			keyLoaded = false
		else
			link = Auction.RowLink(rowData, itemKey)
			if link then
				return link, false
			end
		end
	end
	local suffix = itemKey and itemKey.itemSuffix or 0
	if suffix ~= 0 then
		if not keyLoaded then
			return nil, true
		end
		if C_TooltipInfo and C_TooltipInfo.GetItemKey then
			local reqLevel = C_AuctionHouse and C_AuctionHouse.GetItemKeyRequiredLevel
				and C_AuctionHouse.GetItemKeyRequiredLevel(itemKey) or nil
			local tip = C_TooltipInfo.GetItemKey(itemID, itemKey.itemLevel or 0, suffix, reqLevel)
			link = ValidItemLink(tip and tip.hyperlink)
			if link then
				return link, false
			end
		end
		if C_Item.IsItemDataCachedByID(itemID) then
			link = ValidItemLink(select(2, C_Item.GetItemInfo(("item:%d::::::%d"):format(itemID, suffix))))
			return link, false
		end
		return nil, true
	end
	if C_Item.IsItemDataCachedByID(itemID) then
		link = ValidItemLink(select(2, C_Item.GetItemInfo(itemID)))
		return link, not link and not keyLoaded
	end
	return nil, true
end

-- Place of a shown row: rank first (lower first), then value (higher first), then Blizzard's order.
function Auction.SortKey(rowData, index)
	if Rated() then
		local itemID = ItemIDOf(rowData)
		local link, wait = RatedLink(rowData)
		if wait then
			RequestItemData(itemID)
			return { RANK_LOADING, 0, index }
		end
		local gain, block, percent = ns.ItemLinkRating(link)
		if gain == false and Auction.RecipeRating then
			local recipeGain, recipeBlock, missingID, recipePercent = Auction.RecipeRating(rowData, link)
			if missingID then
				return { RANK_LOADING, 0, index }
			elseif recipeGain then
				gain, block, percent = recipeGain, recipeBlock, recipePercent
			end
		end
		if gain == nil then
			RequestItemData(itemID)
			return { RANK_LOADING, 0, index }
		elseif not gain then
			return { RANK_NONE, 0, index }
		elseif block == "ok" then
			return RatedKey(RANK_UPGRADE, gain, percent, rowData, index)
		elseif block == "level" then
			return RatedKey(RANK_LATER, gain, percent, rowData, index)
		elseif block then
			return { RANK_NONE, 0, index } -- better, but never wearable (class, profession)
		end
		return RatedKey(RANK_WORSE, gain, percent, rowData, index)
	elseif Auction.db.vendorBuyFilter and Auction.db.vendorProfitSort then
		return { 0, (KnownVendorPrice(ItemIDOf(rowData)) or 0) - rowData.minPrice, index }
	end
	return { 0, 0, index }
end

-- Absolute gain, gain per gold and percentage of a rated row; nil for rows without a rating or comparison.
function P.RowGain(rowData)
	local key = rowData and filter.keys[rowData]
	if key and (key[1] == RANK_UPGRADE or key[1] == RANK_LATER or key[1] == RANK_WORSE) then
		return key[4], key[5], key[6]
	end
end

local function Before(a, b)
	local ka, kb = filter.keys[a], filter.keys[b]
	if ka[1] ~= kb[1] then
		return ka[1] < kb[1]
	elseif ka[2] ~= kb[2] then
		return ka[2] > kb[2]
	end
	return ka[3] < kb[3]
end

-- Whether the view shows a row (nil while its merchant price is not known, with the item ID); notes its place.
local function Judge(rowData, index)
	if Auction.db.hideVendorItems and Auction.IsMerchantGood(ItemIDOf(rowData)) then
		return false
	end
	if Auction.db.vendorBuyFilter then
		local verdict, itemID = P.Profitable(rowData)
		if not verdict then
			return verdict, itemID
		end
	end
	local key = Auction.SortKey(rowData, index)
	filter.keys[rowData] = key
	if key[1] == RANK_LOADING then
		filter.loading[#filter.loading + 1] = rowData
	end
	return true
end

-- A row that passed the filters, if only better items are wanted: rated better than what is worn.
local function Visible(rowData)
	if not Rated() then
		return true
	end
	local key = filter.keys[rowData]
	return key ~= nil and key[1] <= RANK_LATER
end

-- The sorted view with the changed rows (new, or with a new key) at their place: the others keep their order, so
-- only the changed rows are sorted and then merged in (a full sort of a long list costs several milliseconds).
local function Place(list, changed)
	local moved, add = {}, {}
	for _, rowData in ipairs(changed) do
		if not moved[rowData] then
			moved[rowData] = true
			if Visible(rowData) then
				add[#add + 1] = rowData
			end
		end
	end
	if #add == 0 then
		local remove = false
		for _, rowData in ipairs(list) do
			if moved[rowData] then
				remove = true
				break
			end
		end
		if not remove then
			return list
		end
	end
	table.sort(add, Before)
	local out, a = {}, 1
	for _, rowData in ipairs(list) do
		if not moved[rowData] then
			while add[a] and Before(add[a], rowData) do
				out[#out + 1] = add[a]
				a = a + 1
			end
			out[#out + 1] = rowData
		end
	end
	for k = a, #add do
		out[#out + 1] = add[k]
	end
	return out
end

-- Rates the loading rows again, as many as the slice allows; the rated ones go to `changed`.
-- Returns true while rows are left for the next slice.
local function Rerate(changed)
	local loading, still = filter.loading, {}
	local deadline = debugprofilestop() + FILTER_BUDGET
	local n, i = #loading, 1
	while i <= n do
		local rowData = loading[i]
		i = i + 1
		local key = Auction.SortKey(rowData, filter.keys[rowData][3])
		if key[1] == RANK_LOADING then
			still[#still + 1] = rowData
		else
			filter.keys[rowData] = key
			changed[#changed + 1] = rowData
		end
		if debugprofilestop() >= deadline then
			break
		end
	end
	local rest = {}
	for k = i, n do
		rest[#rest + 1] = loading[k]
	end
	for _, rowData in ipairs(still) do
		rest[#rest + 1] = rowData
	end
	filter.loading = rest
	return i <= n
end

local function ResetFilter()
	filter.source, filter.verdict, filter.judged, filter.list = nil, {}, 0, {}
	filter.waiting, filter.keys, filter.late, filter.loading, filter.rerate = {}, {}, {}, {}, false
	filter.requested = {}
	filter.scanPending = false
	filter.requests, filter.requestedAt, filter.capped = 0, -1, false
	filter.searchId, filter.timerStarted = (filter.searchId or 0) + 1, false
	redrawOwed, lastRedraw = false, nil
end

local QueueRefresh -- below, after the paging

-- Judges the rows that arrived since the last call (a part of them per call).
local function SyncFilter(browseFrame, applyLateVerdicts)
	local rows = browseFrame.browseResults
	if type(rows) ~= "table" then
		return
	end
	if rows ~= filter.source or #rows < filter.judged then
		-- Blizzard replaces the table on an update and appends to it on paging.
		-- Verdicts and waiting indexes belong to the original table.
		if #rows < filter.judged then
			ResetFilter()
		else
			filter.verdict, filter.waiting, filter.list, filter.judged = {}, {}, {}, 0
			filter.scanPending, filter.keys, filter.late, filter.loading, filter.rerate = false, {}, {}, {}, false
			filter.requested = {}
		end
		filter.source = rows
	end
	if not filter.scanPending and filter.judged < #rows then
		local last = min(#rows, filter.judged + FILTER_BATCH)
		local deadline = debugprofilestop() + FILTER_BUDGET
		local fresh = {}
		for i = filter.judged + 1, last do
			local verdict, itemID = Judge(rows[i], i)
			if verdict == nil then
				local waiting = filter.waiting[itemID]
				if not waiting then
					waiting = {}
					filter.waiting[itemID] = waiting
				end
				waiting[#waiting + 1] = i
			else
				filter.verdict[i] = verdict
				if verdict then
					fresh[#fresh + 1] = rows[i]
				end
			end
			if debugprofilestop() >= deadline then
				last = i
				break
			end
		end
		filter.judged = last
		if #fresh > 0 then
			filter.list = Place(filter.list, fresh)
		end
	end
	if applyLateVerdicts then
		local changed = filter.late
		filter.late = {}
		if filter.rerate then
			filter.rerate = Rerate(changed)
		end
		if #changed > 0 then
			filter.list = Place(filter.list, changed)
		end
		if filter.rerate then
			QueueRefresh(0)
		end
	elseif #filter.late > 0 or filter.rerate then
		QueueRefresh(0.25)
	end
	if filter.judged < #rows and not filter.scanPending then
		filter.scanPending = true
		QueueRefresh(0)
	end
end

-- Item data arrived: the rows waiting for it are judged now.
local function OnItemInfo(_, _, itemID)
	local waiting = filter.waiting[itemID]
	local rows = filter.source
	if not rows or not (waiting or #filter.loading > 0) then
		return
	end
	filter.waiting[itemID] = nil
	-- a loading row may wait for this item or for a worn one: the refresh rates them all again
	local changed = #filter.loading > 0
	filter.rerate = filter.rerate or changed
	for _, i in ipairs(waiting or {}) do
		local verdict = rows[i] and Judge(rows[i], i) or false
		filter.verdict[i] = verdict
		if verdict then
			filter.late[#filter.late + 1] = rows[i]
			changed = true
		end
	end
	if changed then
		QueueRefresh(0.25)
	end
end

local MeasuredSync = ns.Measured("Auction: filter sync", SyncFilter)

local function FilterDone()
	if filter.capped then
		return true
	end
	if (filter.source and filter.judged < #filter.source) or filter.rerate or #filter.late > 0 then
		return false
	end
	return C_AuctionHouse.HasFullBrowseResults()
end

local function SetFilterProvider(browseFrame, on)
	local itemList = browseFrame and browseFrame.ItemList
	if not itemList or not itemList.SetDataProvider or not itemList.getNumEntries then
		return
	end
	if on then
		if not originalProvider then
			originalProvider = {
				itemList.searchStartedFunc, itemList.getEntry, itemList.getNumEntries, itemList.hasFullResultsFunc,
			}
		end
		ownCount = function()
			MeasuredSync(browseFrame)
			return #filter.list
		end
		itemList:SetDataProvider(originalProvider[1],
			function(index)
				return filter.list[index]
			end,
			ownCount,
			-- with no hit yet the list shows "searching" until the scan and paging are complete or given up
			FilterDone)
	elseif originalProvider then
		ownCount = nil
		itemList:SetDataProvider(unpack(originalProvider, 1, 4))
	end
end

-- The line under the turning symbol while the filter has no hit yet: how far the search is, so a long search does
-- not look stuck; after it ended without hits, how much was searched.
function Auction.FilterStatusText(pages, hits, done, other)
	if hits > 0 then
		return nil
	elseif done then
		return (other and L.AUCTION_FILTER_STATUS_OTHER_DONE or L.AUCTION_FILTER_STATUS_DONE):format(pages)
	end
	return (other and L.AUCTION_FILTER_STATUS_OTHER or L.AUCTION_FILTER_STATUS):format(pages, FILTER_AUTO_PAGES,
		FILTER_AUTO_SECONDS)
end

local function UpdateFilterStatus(browseFrame)
	local itemList = browseFrame and browseFrame.ItemList
	if not (itemList and itemList.CreateFontString) then
		return
	end
	local status = itemList.fpFilterStatus
	local text = Hiding() and Auction.FilterStatusText(filter.requests + 1, #filter.list,
		FilterDone(), not Auction.db.vendorBuyFilter) or nil
	if itemList.fpFilterStatusText == text then
		return
	end
	itemList.fpFilterStatusText = text
	if not status then
		status = itemList:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		status:SetPoint("TOP", itemList.LoadingSpinner or itemList, itemList.LoadingSpinner and "BOTTOM" or "CENTER", 0, -24)
		status:SetWidth(360)
		itemList.fpFilterStatus = status
	end
	status:SetText(text or "")
	status:SetShown(text ~= nil)
end

-- Asks for the next page when the view is short or scrolled to its end.
local PageFilterStep

local function PageFilter(browseFrame)
	PageFilterStep(browseFrame)
	UpdateFilterStatus(browseFrame)
end

function PageFilterStep(browseFrame)
	if not Hiding() or not browseFrame:IsShown() or C_AuctionHouse.HasFullBrowseResults() then
		return
	end
	SyncFilter(browseFrame)
	if not filter.source or filter.judged < #filter.source then
		return -- the next slice finishes judging the rows first
	end
	local itemList = browseFrame.ItemList
	local shown = itemList and itemList.ScrollBox and itemList.ScrollBox.GetDataIndexEnd and itemList.ScrollBox:GetDataIndexEnd() or 0
	local atEnd = #filter.list > 0 and shown >= #filter.list - FILTER_NEAR_END
	local short = #filter.list < FILTER_WANTED
	if not (short or atEnd) then
		return
	end
	if short and not atEnd then
		if not filter.timerStarted then
			-- the spinner must not turn for ever (a slow server, a search with few hits)
			filter.timerStarted = true
			local searchId = filter.searchId
			ns.After("Auction: PageFilter (timer)", FILTER_AUTO_SECONDS, function()
				if searchId == filter.searchId and not filter.capped and Hiding() then
					filter.capped = true
					QueueRefresh(0, #filter.list == 0)
				end
			end)
		end
		if filter.capped or filter.requests >= FILTER_AUTO_PAGES then
			if not filter.capped then
				filter.capped = true
				QueueRefresh(0, #filter.list == 0)
			end
			return
		end
	end
	-- one request at a time: wait for new rows, repeat after a while
	local count = #filter.source
	if count == filter.requestedAt and GetTime() - filter.requestTime < FILTER_RETRY then
		return
	end
	filter.requestedAt, filter.requestTime = count, GetTime()
	filter.requests = filter.requests + 1
	C_AuctionHouse.RequestMoreBrowseResults()
end

-- If Blizzard has already scheduled a refresh, let it pick up the new view.
local Redraw = ns.Measured("Auction: list redraw", function(itemList)
	if itemList and itemList.RefreshScrollFrame and not itemList.scrollFrameDirty then
		itemList:RefreshScrollFrame()
	end
end)

-- Seconds until the owed redraw may come: the first one of a search at once, then at most one per REDRAW_INTERVAL
-- (seen in game: a scan finding hits in every slice redrew about 13 times a second, each over 4.5 ms).
local function RedrawWait()
	return lastRedraw and max(0, lastRedraw + REDRAW_INTERVAL - GetTime()) or 0
end

-- Continue the scan independently of Blizzard's redraw. A slice that changed the view redraws Blizzard's list on
-- the next frame, not in the same one (both together cost over 5 ms), and not sooner than RedrawWait allows; the
-- scan goes on meanwhile. A slice with no new hits keeps paging without a redraw.
function QueueRefresh(delay, redraw)
	redrawOwed = redrawOwed or redraw or false
	if refreshQueued and delay >= refreshDelay then
		return
	end
	refreshQueued, refreshDelay = true, delay
	refreshGen = refreshGen + 1
	local gen = refreshGen
	ns.After("Auction: QueueRefresh (timer)", delay, function()
		if gen ~= refreshGen then
			return
		end
		refreshQueued = false
		local browseFrame = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame
		if not (ViewActive() and browseFrame and browseFrame:IsShown()) then
			redrawOwed, filter.scanPending = false, false
			if ViewActive() and browseFrame then
				UpdateFilterStatus(browseFrame)
			end
			return
		end
		if redrawOwed and RedrawWait() == 0 then
			redrawOwed, lastRedraw = false, GetTime()
			Redraw(browseFrame.ItemList)
			PageFilter(browseFrame)
			if filter.scanPending or filter.rerate or #filter.late > 0 then
				QueueRefresh(0)
			end
			return
		end
		filter.scanPending = false
		local list = filter.list
		local wasDone = FilterDone()
		SyncFilter(browseFrame, true)
		if list ~= filter.list or (#filter.list == 0 and not wasDone and FilterDone()) then
			redrawOwed = true
		end
		if redrawOwed then
			QueueRefresh(RedrawWait())
			return
		end
		PageFilter(browseFrame)
	end)
end


local function ApplyBuyFilter()
	local browseFrame = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame
	if not browseFrame then
		return
	end
	local on = ViewActive()
	ResetFilter()
	SetFilterProvider(browseFrame, on)
	Auction:ToggleEvent("GET_ITEM_INFO_RECEIVED", on, OnItemInfo)
	Auction:ToggleEvent("ITEM_KEY_ITEM_INFO_RECEIVED", on, OnItemInfo)
	local itemList = browseFrame.ItemList
	if itemList then
		if itemList.isInitialized and itemList.ScrollBox and itemList.ScrollBox.ScrollToBegin then
			itemList.ScrollBox:ScrollToBegin()
		end
		if itemList.RefreshScrollFrame then
			itemList:RefreshScrollFrame()
		end
	end
	if on then
		PageFilter(browseFrame)
	else
		UpdateFilterStatus(browseFrame)
	end
end

-- A view that is switched on but not in place (seen in game: the first search after opening showed Blizzard's own
-- list until a filter was switched again; the cause is not known) is put back.
local function EnsureProvider(browseFrame)
	local itemList = browseFrame and browseFrame.ItemList
	if ViewActive() and itemList and itemList.getNumEntries ~= ownCount then
		ApplyBuyFilter()
	end
end

-- Own switches in Blizzard's filter menu: its clear button (the X) clears them too, and shows while one is on.
local OWN_FILTERS = { "vendorBuyFilter", "hideVendorItems", "scoreSort", "scoreValueSort" }

function Auction.OwnFiltersOn()
	for _, key in ipairs(OWN_FILTERS) do
		if Auction.db[key] then
			return true
		end
	end
	return false
end

function Auction.ClearOwnFilters()
	if not Auction.OwnFiltersOn() then
		return
	end
	for _, key in ipairs(OWN_FILTERS) do
		Auction.db[key] = false
	end
	ApplyBuyFilter()
end

function P.UpdateClearButton()
	local bar = AuctionHouseFrame and AuctionHouseFrame.SearchBar
	local button = bar and bar.FilterButton and bar.FilterButton.ClearFiltersButton
	if button and Auction.OwnFiltersOn() then
		button:Show()
	end
end

Auction.Filter = { Ensure = EnsureProvider, Profitable = P.Profitable, Sync = SyncFilter, Provider = SetFilterProvider, Page = PageFilter,
	Apply = ApplyBuyFilter, ItemInfo = OnItemInfo, State = filter, ItemCell = OnItemCell,
	ItemCellCleared = OnItemCellCleared, ItemCellTruncated = OnItemCellTruncated }

local function HookBuyFilter()
	local browseFrame = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame
	if not browseFrame or not browseFrame.UpdateBrowseResults then
		return
	end
	-- Instance hooks: the frame was built from the mixins before this ran.
	hooksecurefunc(browseFrame, "UpdateBrowseResults", ns.Measured("Auction: filter paging", function(frame)
		EnsureProvider(frame)
		PageFilter(frame)
	end))
	if browseFrame.ItemList and browseFrame.ItemList.CallRefreshCallback then
		hooksecurefunc(browseFrame.ItemList, "CallRefreshCallback", ns.Measured("Auction: filter paging", function()
			PageFilter(browseFrame)
		end))
	end
	-- Every query (new search, new sort order) starts the view and the page budget afresh.
	for _, name in ipairs({ "SendBrowseQuery", "SearchForFavorites" }) do
		if C_AuctionHouse[name] then
			hooksecurefunc(C_AuctionHouse, name, ns.Measured("Auction: query reset", function()
				if ViewActive() then
					ResetFilter()
					EnsureProvider(browseFrame)
				end
			end))
		end
	end
	if ViewActive() then
		ApplyBuyFilter()
	end
end

-- For the Auction*.lua files loaded after this one.
P.ApplyBuyFilter = ApplyBuyFilter
P.HookBuyFilter = HookBuyFilter
