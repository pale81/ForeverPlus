-- Auction house: Cash register sound on live sales and unread auction house sale mail.
local _, ns = ...
local L = ns.L
local Auction = ns:GetModule("Auction")
local P = ns.AuctionPrivate
local ApplyBuyFilter, ApplyStartTab, HookBrowsePrices = P.ApplyBuyFilter, P.ApplyStartTab, P.HookBrowsePrices
local HookBuyFilter, HookBuyFrames, HookSellFrames, OnBrowseResults = P.HookBuyFilter, P.HookBuyFrames, P.HookSellFrames, P.OnBrowseResults
local OnBuyoutCell, OnCommodityResults = P.OnBuyoutCell, P.OnCommodityResults
local OnItemCell, OnItemCellCleared, OnItemCellTruncated = P.OnItemCell, P.OnItemCellCleared, P.OnItemCellTruncated
local OnItemResults, OnMinPriceCell, OnQuickBuyCell = P.OnItemResults, P.OnMinPriceCell, P.OnQuickBuyCell
local OnUnitPriceCell, Plain, ReadCrafted, RecordMerchantPrices = P.OnUnitPriceCell, P.Plain, P.ReadCrafted, P.RecordMerchantPrices
local SaveQueuedPrices = P.SaveQueuedPrices

---------------------------------------------------------------------------
-- Cash register sound on live sales and unread auction house sale mail.
---------------------------------------------------------------------------
local ApplySaleSound
do
	local SALE_SOUND_FILE = [[Interface\AddOns\ForeverPlus\Media\AuctionKaChing.mp3]]
	local SALE_SOUND_GAP = 2.5 -- seconds: multiple sales in the same moment play one sound
	local lastSaleSoundAt
	local seenSaleMails = {}
	local soldChatFormat, soldChatPattern
	local soldMailFormat, soldMailPattern

	local function PatternFor(formatString, cachedFormat, cachedPattern)
		if type(formatString) ~= "string" or formatString == "" then
			return formatString, nil
		end
		if cachedFormat ~= formatString then
			cachedFormat = formatString
			cachedPattern = ns.FormatToPattern(formatString, true).pattern
		end
		return cachedFormat, cachedPattern
	end

	function Auction.PlaySaleSound(force)
		if not force then
			if not Auction.db.saleSound then
				return false
			end
			local now = GetTime()
			if lastSaleSoundAt and now - lastSaleSoundAt < SALE_SOUND_GAP then
				return false
			end
			lastSaleSoundAt = now
		end
		if not PlaySoundFile(SALE_SOUND_FILE, "Master") then
			local kit = SOUNDKIT and SOUNDKIT.LOOT_WINDOW_COIN_SOUND
			if kit then
				PlaySound(kit, "Master")
			end
		end
		return true
	end

	function Auction.IsSaleSystemMessage(message)
		local text = Plain(message)
		if type(text) ~= "string" then
			return false
		end
		soldChatFormat, soldChatPattern = PatternFor(ERR_AUCTION_SOLD_S, soldChatFormat, soldChatPattern)
		return soldChatPattern ~= nil and text:match(soldChatPattern) ~= nil
	end

	-- Read-only check for an unread auction sale mail with proceeds attached.
	-- Uses GetInboxHeaderInfo and GetInboxInvoiceInfo only (never GetInboxText,
	-- which marks mail as read).
	function Auction.SaleMailKey(index)
		if not GetInboxHeaderInfo then
			return nil
		end
		local _, _, sender, subject, money, _, _, _, wasRead = GetInboxHeaderInfo(index)
		sender = Plain(sender)
		subject = Plain(subject)
		money = Plain(money)
		wasRead = Plain(wasRead)
		if wasRead or type(money) ~= "number" or money <= 0 then
			return nil
		end
		local invoiceType, itemName, _, bid
		if GetInboxInvoiceInfo then
			invoiceType, itemName, _, bid = GetInboxInvoiceInfo(index)
			invoiceType = Plain(invoiceType)
			itemName = Plain(itemName)
			bid = Plain(bid)
		end
		if invoiceType ~= nil then
			if invoiceType ~= "seller" then
				return nil
			end
		else
			soldMailFormat, soldMailPattern = PatternFor(AUCTION_SOLD_MAIL_SUBJECT, soldMailFormat, soldMailPattern)
			if not soldMailPattern or type(subject) ~= "string" or not subject:match(soldMailPattern) then
				return nil
			end
		end
		return ("%s\0%s\0%d\0%s\0%d"):format(sender or "", subject or "", money, itemName or "", type(bid) == "number" and bid or 0)
	end

	function Auction.ScanSaleMail(allowEmpty)
		local numItems = GetInboxNumItems and Plain(GetInboxNumItems()) or 0
		if numItems == 0 and not allowEmpty then
			return false
		end
		local current, foundNew = {}, false
		for index = 1, numItems do
			local key = Auction.SaleMailKey(index)
			if key then
				local count = (current[key] or 0) + 1
				current[key] = count
				if count > (seenSaleMails[key] or 0) then
					foundNew = true
				end
			end
		end
		seenSaleMails = current
		if foundNew then
			return Auction.PlaySaleSound()
		end
		return false
	end

	function Auction.ResetSaleMailState()
		seenSaleMails = {}
		lastSaleSoundAt = nil
	end

	local onNotification = ns.Measured("Auction: sale notification", function(_, _, notification)
		local kind = Plain(notification)
		local sold = Enum and Enum.AuctionHouseNotification and Enum.AuctionHouseNotification.AuctionSold
		if sold ~= nil and kind == sold then
			Auction.PlaySaleSound()
		end
	end)

	local onSystemMessage = ns.Measured("Auction: sale chat", function(_, _, message)
		if Auction.IsSaleSystemMessage(message) then
			Auction.PlaySaleSound()
		end
	end)

	local onMailShow = ns.Measured("Auction: sale mail", function()
		Auction.ScanSaleMail(false)
	end)

	local onMailInboxUpdate = ns.Measured("Auction: sale mail", function()
		Auction.ScanSaleMail(true)
	end)

	ApplySaleSound = function()
		local enabled = Auction.db.saleSound
		if not enabled then
			Auction.ResetSaleMailState()
		end
		Auction:ToggleEvent("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", enabled, onNotification)
		Auction:ToggleEvent("AUCTION_HOUSE_SHOW_NOTIFICATION", enabled, onNotification)
		Auction:ToggleEvent("CHAT_MSG_SYSTEM", enabled, onSystemMessage)
		Auction:ToggleEvent("MAIL_SHOW", enabled, onMailShow)
		Auction:ToggleEvent("MAIL_INBOX_UPDATE", enabled, onMailInboxUpdate)
	end
end

---------------------------------------------------------------------------
-- Auction sale mail summary: revenue, AH cut and net profit per looted sale
-- mail, plus an overall total line after rapid sequences or on mailbox close.
-- Read-only (GetInboxHeaderInfo + GetInboxInvoiceInfo only, never GetInboxText)
-- and taint-safe via hooksecurefunc on TakeInboxMoney and AutoLootMailItem.
---------------------------------------------------------------------------
local ApplySaleMailSummary, InstallSaleMailHooks
do
	local MAIL_BATCH_WINDOW = 3 -- seconds after the last looted sale mail
	local PENDING_TIMEOUT = 10 -- seconds before an unconfirmed take expires
	local mailSummaryOwner = {}
	local inboxSnapshot = {}
	local snapshotCounts = {}
	local pending = {}
	local batch = nil
	local batchToken = 0
	local hooksInstalled = false

	local function ToggleSummaryEvent(event, enabled, fn)
		if enabled then
			ns:RegisterEvent(event, mailSummaryOwner, fn)
		else
			ns:UnregisterEvent(event, mailSummaryOwner)
		end
	end

	local function MoneyText(value)
		if value < 0 then
			return "−" .. GetMoneyString(math.abs(value), true)
		end
		return GetMoneyString(value, true)
	end

	-- Read-only inspection of an auction sale mail with gold attached.
	-- Blizzard computes attached gold as bid + deposit - consignment (MailFrame.lua);
	-- deposit is refunded (not a cost and not profit), so net proceeds = bid - consignment.
	function Auction.ReadSaleMail(index)
		index = ns.Number(index)
		if not index or index < 1 or not GetInboxHeaderInfo or not GetInboxInvoiceInfo then
			return nil
		end
		local _, _, _, subject, money = GetInboxHeaderInfo(index)
		subject = Plain(subject)
		money = ns.Number(money)
		if not money or money <= 0 then
			return nil
		end
		local invoiceType, itemName, _, bid, buyout, deposit, consignment, _, _, _, count = GetInboxInvoiceInfo(index)
		invoiceType = Plain(invoiceType)
		if invoiceType ~= "seller" then
			return nil
		end
		itemName = Plain(itemName)
		deposit = math.max(0, ns.Number(deposit, 0))
		consignment = math.max(0, ns.Number(consignment, 0))
		local revenue = ns.Number(bid, 0)
		if revenue <= 0 then
			revenue = ns.Number(buyout, 0)
		end
		if revenue <= 0 then
			revenue = math.max(0, money - deposit + consignment)
		end
		count = ns.Number(count, 1)
		count = count > 1 and floor(count) or 1
		if type(itemName) ~= "string" or itemName == "" then
			itemName = (type(subject) == "string" and subject ~= "") and subject or "?"
		end
		local net = revenue - consignment
		local key = ("%s\0%d\0%d\0%d\0%d\0%d"):format(itemName, count, revenue, consignment, deposit, money)
		return {
			itemName = itemName,
			count = count,
			revenue = revenue,
			cost = consignment,
			deposit = deposit,
			net = net,
			money = money,
			key = key,
		}
	end

	function Auction.FormatSaleMailLine(info)
		local label = info.count > 1 and ("%s x%d"):format(info.itemName, info.count) or info.itemName
		local text = L.AUCTION_SALE_MAIL_LINE:format(label, MoneyText(info.revenue), MoneyText(info.cost), MoneyText(info.net))
		if info.deposit > 0 then
			text = text .. L.AUCTION_SALE_MAIL_DEPOSIT:format(MoneyText(info.deposit))
		end
		return text
	end

	function Auction.FormatSaleMailTotal(summary)
		local text = L.AUCTION_SALE_MAIL_TOTAL:format(summary.count, MoneyText(summary.revenue),
			MoneyText(summary.cost), MoneyText(summary.net))
		if summary.deposit > 0 then
			text = text .. L.AUCTION_SALE_MAIL_DEPOSIT:format(MoneyText(summary.deposit))
		end
		return text
	end

	local function SnapshotSaleMails()
		local snap, counts = {}, {}
		local numItems = GetInboxNumItems and ns.Number(GetInboxNumItems(), 0) or 0
		for index = 1, numItems do
			local info = Auction.ReadSaleMail(index)
			if info then
				snap[index] = info
				counts[info.key] = (counts[info.key] or 0) + 1
			end
		end
		return snap, counts, numItems
	end

	local function PrunePending(now)
		for i = #pending, 1, -1 do
			if now - pending[i].time > PENDING_TIMEOUT then
				tremove(pending, i)
			end
		end
	end

	function Auction.FlushSaleMailBatch()
		batchToken = batchToken + 1
		local current = batch
		batch = nil
		if current and current.count > 1 and Auction.db.saleMailSummary then
			ns.Print(Auction.FormatSaleMailTotal(current))
		end
	end

	local function CommitSaleMail(info)
		if not Auction.db.saleMailSummary then
			return
		end
		ns.Print(Auction.FormatSaleMailLine(info))
		if not batch then
			batch = { count = 0, revenue = 0, cost = 0, deposit = 0, net = 0 }
		end
		batch.count = batch.count + 1
		batch.revenue = batch.revenue + info.revenue
		batch.cost = batch.cost + info.cost
		batch.deposit = batch.deposit + info.deposit
		batch.net = batch.net + info.net
		batchToken = batchToken + 1
		local token = batchToken
		ns.After("Auction: sale mail summary", MAIL_BATCH_WINDOW, function()
			if token == batchToken then
				Auction.FlushSaleMailBatch()
			end
		end)
	end

	function Auction.OnTakeSaleMail(index)
		if not Auction.db.saleMailSummary then
			return
		end
		index = ns.Number(index)
		if not index or index < 1 then
			return
		end
		local info = Auction.ReadSaleMail(index) or inboxSnapshot[index]
		if not info then
			return
		end
		local now = GetTime()
		PrunePending(now)
		if (snapshotCounts[info.key] or 0) == 0 then
			snapshotCounts[info.key] = 1
		end
		for _, entry in ipairs(pending) do
			if entry.index == index and entry.info.key == info.key then
				entry.time = now
				return
			end
		end
		pending[#pending + 1] = { index = index, info = info, time = now }
	end

	function Auction.ResetSaleMailSummaryState()
		inboxSnapshot = {}
		snapshotCounts = {}
		pending = {}
		batch = nil
		batchToken = batchToken + 1
	end

	local onMailShow = ns.Measured("Auction: sale mail summary", function()
		local snap, counts, numItems = SnapshotSaleMails()
		if numItems > 0 then
			inboxSnapshot, snapshotCounts = snap, counts
		end
	end)

	local onMailInboxUpdate = ns.Measured("Auction: sale mail summary", function()
		local snap, counts = SnapshotSaleMails()
		if #pending > 0 then
			PrunePending(GetTime())
			for key, prevCount in pairs(snapshotCounts) do
				local diff = prevCount - (counts[key] or 0)
				if diff > 0 then
					local i = 1
					while diff > 0 and i <= #pending do
						if pending[i].info.key == key then
							local entry = tremove(pending, i)
							CommitSaleMail(entry.info)
							diff = diff - 1
						else
							i = i + 1
						end
					end
				end
			end
		end
		inboxSnapshot, snapshotCounts = snap, counts
	end)

	local onMailSuccess = ns.Measured("Auction: sale mail summary", function(_, _, itemID)
		if Plain(itemID) ~= nil or #pending == 0 then
			return
		end
		PrunePending(GetTime())
		if #pending == 0 then
			return
		end
		local entry = tremove(pending, 1)
		local key = entry.info.key
		if snapshotCounts[key] and snapshotCounts[key] > 0 then
			snapshotCounts[key] = snapshotCounts[key] - 1
		end
		CommitSaleMail(entry.info)
	end)

	local onMailFailed = ns.Measured("Auction: sale mail summary", function()
		if #pending > 0 then
			tremove(pending, 1)
		end
	end)

	local onMailClosed = ns.Measured("Auction: sale mail summary", function()
		inboxSnapshot = {}
		snapshotCounts = {}
		pending = {}
		Auction.FlushSaleMailBatch()
	end)

	InstallSaleMailHooks = function()
		if hooksInstalled then
			return
		end
		hooksInstalled = true
		local onTake = ns.Measured("Auction: sale mail take", Auction.OnTakeSaleMail)
		if TakeInboxMoney then
			hooksecurefunc("TakeInboxMoney", onTake)
		end
		if AutoLootMailItem then
			hooksecurefunc("AutoLootMailItem", onTake)
		end
	end

	ApplySaleMailSummary = function()
		local enabled = Auction.db.saleMailSummary
		if not enabled then
			Auction.ResetSaleMailSummaryState()
		end
		ToggleSummaryEvent("MAIL_SHOW", enabled, onMailShow)
		ToggleSummaryEvent("MAIL_INBOX_UPDATE", enabled, onMailInboxUpdate)
		ToggleSummaryEvent("MAIL_SUCCESS", enabled, onMailSuccess)
		ToggleSummaryEvent("MAIL_FAILED", enabled, onMailFailed)
		ToggleSummaryEvent("MAIL_CLOSED", enabled, onMailClosed)
		if enabled then
			local snap, counts, numItems = SnapshotSaleMails()
			if numItems > 0 then
				inboxSnapshot, snapshotCounts = snap, counts
			end
		end
	end
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
function Auction:OnLogin()
	self.db.scoreOnlyBetter = nil -- merged into "Upgrades" and "Value", which always show only better items
	if self.db.scoreSort and self.db.scoreValueSort then
		self.db.scoreSort = false -- before they excluded each other, "Value" was a sub-option of the rating sort
	end
	self:ApplyDuration()
	ApplySaleSound()
	InstallSaleMailHooks()
	ApplySaleMailSummary()
	-- Auction prices are noted on every look (also with the tooltip line switched off: they are there when it is on).
	self:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", OnBrowseResults)
	self:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", OnBrowseResults)
	self:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED", OnCommodityResults)
	self:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED", OnItemResults)
	self:RegisterEvent("PLAYER_LOGOUT", function() SaveQueuedPrices(true) end)
	local recordMerchant = ns.Measured("Auction: merchant prices", RecordMerchantPrices)
	self:RegisterEvent("MERCHANT_SHOW", recordMerchant)
	self:RegisterEvent("MERCHANT_UPDATE", recordMerchant)
	self:RegisterEvent("TRADE_SKILL_LIST_UPDATE", ns.Measured("Auction: crafted items", ReadCrafted))
	self:RegisterEvent("MODIFIER_STATE_CHANGED", Auction.OnTrendShiftChanged)
	if Auction.PrunePriceHistory then
		ns.After("Auction: prune price history", 5, function()
			Auction.PrunePriceHistory(ns.db and ns.db.auctionPrices, time())
		end)
	end
	ns.OnAddOnLoaded("Blizzard_Professions", function()
		if Auction.HookProfessionProfit then
			Auction.HookProfessionProfit()
		end
	end)
	-- The filter's switch in Blizzard's search filter menu.
	if Menu and Menu.ModifyMenu then
		Menu.ModifyMenu("MENU_AUCTION_HOUSE_SEARCH_FILTER", ns.Measured("Auction: filter menu", function(_, rootDescription)
			rootDescription:CreateDivider()
			ns.AddSortedMenuEntries(rootDescription, function(menu)
				ns.CreateOptionCheckbox(menu, L.AUCTION_VENDOR_BUY_FILTER_MENU:format(Auction.db.vendorMinMargin or 0),
					"Auction", "vendorBuyFilter",
					L.AUCTION_VENDOR_BUY_FILTER_DESC)
				if ns.ItemLinkRating then
					ns.CreateOptionCheckbox(menu, L.AUCTION_SCORE_SORT, "Auction", "scoreSort", L.AUCTION_SCORE_SORT_DESC)
					ns.CreateOptionCheckbox(menu, L.AUCTION_SCORE_VALUE_SORT, "Auction", "scoreValueSort",
						L.AUCTION_SCORE_VALUE_SORT_DESC)
				end
				ns.CreateOptionCheckbox(menu, L.AUCTION_HIDE_VENDOR_ITEMS, "Auction", "hideVendorItems",
					L.AUCTION_HIDE_VENDOR_ITEMS_DESC)
			end)
		end))
	end
	ns.OnAddOnLoaded("Blizzard_AuctionHouseUI", function()
		-- Cells are created from these mixins after the addon loaded.
		local hooks = {
			AuctionHouseTableCellUnitPriceMixin = OnUnitPriceCell,
			AuctionHouseTableCellMinPriceMixin = OnMinPriceCell,
			AuctionHouseTableCellBuyoutMixin = OnBuyoutCell,
		}
		for mixinName, fn in pairs(hooks) do
			local mixin = _G[mixinName]
			if mixin and mixin.Populate then
				hooksecurefunc(mixin, "Populate", ns.Measured("Auction: " .. mixinName, fn))
			end
		end
		local minPriceCell = _G.AuctionHouseTableCellMinPriceMixin
		if minPriceCell and minPriceCell.Populate then
			hooksecurefunc(minPriceCell, "Populate", ns.Measured("Auction: quick buy", OnQuickBuyCell))
		end
		local itemCell = _G.AuctionHouseTableCellItemDisplayMixin
		if itemCell and itemCell.UpdateDisplay then
			hooksecurefunc(itemCell, "UpdateDisplay", ns.Measured("Auction: upgrade arrow", OnItemCell))
			if itemCell.ClearDisplay then
				hooksecurefunc(itemCell, "ClearDisplay", ns.Measured("Auction: upgrade arrow", OnItemCellCleared))
			end
			if itemCell.HandleItemNameTruncation then
				hooksecurefunc(itemCell, "HandleItemNameTruncation", ns.Measured("Auction: upgrade arrow", OnItemCellTruncated))
			end
		end
		if AuctionHouseFrame then
			HookBrowsePrices(AuctionHouseFrame.BrowseResultsFrame)
			HookBuyFilter()
			local bar = AuctionHouseFrame.SearchBar
			if bar and bar.FilterButton and bar.FilterButton.Reset then
				hooksecurefunc(bar.FilterButton, "Reset", ns.Measured("Auction: clear filters", Auction.ClearOwnFilters))
			end
			local updateClear = ns.Measured("Auction: update clear button", P.UpdateClearButton)
			if bar and bar.UpdateClearFiltersButton then
				hooksecurefunc(bar, "UpdateClearFiltersButton", updateClear)
			end
			if bar and bar.HookScript then
				bar:HookScript("OnShow", updateClear)
			end
			HookSellFrames()
			HookBuyFrames()
			hooksecurefunc(AuctionHouseFrame, "OnShow", ns.Measured("Auction: start tab", ApplyStartTab))
		end
	end)
end

function Auction:OnOptionChanged(key)
	-- "Upgrades" and "Value" exclude each other
	if key == "scoreSort" and self.db.scoreSort then
		self.db.scoreValueSort = false
	elseif key == "scoreValueSort" and self.db.scoreValueSort then
		self.db.scoreSort = false
	end
	if key == "duration24" then
		self:ApplyDuration()
	elseif key == "startTab" then
		ApplyStartTab()
	elseif key == "saleSound" then
		ApplySaleSound()
	elseif key == "saleMailSummary" then
		ApplySaleMailSummary()
	elseif key == "vendorBuyFilter" or key == "vendorMinMargin" or key == "vendorProfitSort" or key == "scoreSort"
		or key == "hideVendorItems" or key == "scoreValueSort" then
		ApplyBuyFilter()
		P.UpdateClearButton()
	elseif key == "recipeUpgrades" then
		if P.Rated() then
			ApplyBuyFilter()
		else
			local browseFrame = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame
			if browseFrame and browseFrame.ItemList and browseFrame.ItemList.RefreshScrollFrame then
				browseFrame.ItemList:RefreshScrollFrame()
			end
		end
	elseif key == "vendorQuickBuy" then
		local browseFrame = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame
		if browseFrame and browseFrame.ItemList and browseFrame.ItemList.RefreshScrollFrame then
			browseFrame.ItemList:RefreshScrollFrame()
		end
	elseif key == "priceTrend" then
		if Auction.RefreshTrendPanels then
			Auction.RefreshTrendPanels()
		end
		if IsShiftKeyDown() and Auction.IsPriceTrendTooltip and ns.RefreshTooltipFrame then
			for _, tooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
				if Auction.IsPriceTrendTooltip(tooltip, true) then
					ns.RefreshTooltipFrame(tooltip)
				end
			end
		end
	elseif key == "craftProfit" then
		if Auction.RefreshProfessionProfit then
			Auction.RefreshProfessionProfit()
		end
		local workshop = ns:GetModule("Workshop")
		if workshop and workshop.RefreshIfShown then
			workshop.RefreshIfShown()
		end
	end
end

Auction.options = {
	{ key = "vendorWarning", type = "toggle", name = L.AUCTION_VENDOR_WARNING, desc = L.AUCTION_VENDOR_WARNING_DESC },
	{ key = "vendorProfit", type = "toggle", name = L.AUCTION_VENDOR_PROFIT_OPTION, desc = L.AUCTION_VENDOR_PROFIT_DESC, new = true },
	{ key = "vendorFallbackPrice", type = "toggle", name = L.AUCTION_FALLBACK_PRICE, desc = L.AUCTION_FALLBACK_PRICE_DESC, new = true },
	{ key = "vendorBuyFilter", type = "toggle", name = L.AUCTION_VENDOR_BUY_FILTER, desc = L.AUCTION_VENDOR_BUY_FILTER_DESC, new = true },
	{ key = "vendorMinMargin", type = "slider", name = L.AUCTION_VENDOR_MIN_MARGIN, desc = L.AUCTION_VENDOR_MIN_MARGIN_DESC, parent = "vendorBuyFilter",
		min = 0, max = 90, step = 1, format = function(v) return ("%d%%"):format(v) end },
	{ key = "vendorProfitSort", type = "toggle", name = L.AUCTION_PROFIT_SORT, desc = L.AUCTION_PROFIT_SORT_DESC, parent = "vendorBuyFilter", new = true },
	{ key = "vendorQuickBuy", type = "toggle", name = L.AUCTION_QUICK_BUY_OPTION, desc = L.AUCTION_QUICK_BUY_DESC, parent = "vendorBuyFilter", new = true },
	{ key = "vendorQuickBuyQty", type = "slider", name = L.AUCTION_QUICK_BUY_QTY, desc = L.AUCTION_QUICK_BUY_QTY_DESC, parent = "vendorQuickBuy",
		min = 1, max = 200, step = 1 },
	{ key = "scoreSort", type = "toggle", name = L.AUCTION_SCORE_SORT, desc = L.AUCTION_SCORE_SORT_DESC, new = true },
	{ key = "scoreValueSort", type = "toggle", name = L.AUCTION_SCORE_VALUE_SORT, desc = L.AUCTION_SCORE_VALUE_SORT_DESC,
		new = true },
	{ key = "recipeUpgrades", type = "toggle", name = L.AUCTION_RECIPE_UPGRADES, desc = L.AUCTION_RECIPE_UPGRADES_DESC, new = true },
	{ key = "hideVendorItems", type = "toggle", name = L.AUCTION_HIDE_VENDOR_ITEMS, desc = L.AUCTION_HIDE_VENDOR_ITEMS_DESC, new = true },
	{ key = "craftPrices", type = "toggle", name = L.AUCTION_CRAFT_PRICES, desc = L.AUCTION_CRAFT_PRICES_DESC, new = true },
	{ key = "priceTrend", type = "toggle", name = L.AUCTION_PRICE_TREND, desc = L.AUCTION_PRICE_TREND_DESC, new = true },
	{ key = "craftProfit", type = "toggle", name = L.AUCTION_CRAFT_PROFIT, desc = L.AUCTION_CRAFT_PROFIT_DESC, new = true },
	{ key = "duration24", type = "toggle", name = L.AUCTION_DURATION_24, desc = L.AUCTION_DURATION_24_DESC },
	{ key = "startTab", type = "dropdown", name = L.AUCTION_START_TAB, desc = L.AUCTION_START_TAB_DESC, new = true, values = {
		{ "buy", L.AUCTION_TAB_BUY },
		{ "sell", L.AUCTION_TAB_SELL },
		{ "auctions", L.AUCTION_TAB_AUCTIONS },
	} },
	{ key = "saleSound", type = "toggle", name = L.AUCTION_SALE_SOUND, desc = L.AUCTION_SALE_SOUND_DESC },
	{ type = "button", name = L.AUCTION_SALE_SOUND_TEST, text = L.QUESTS_TEST, func = function()
		Auction.PlaySaleSound(true)
	end },
	{ key = "saleMailSummary", type = "toggle", name = L.AUCTION_SALE_MAIL_SUMMARY, desc = L.AUCTION_SALE_MAIL_SUMMARY_DESC, new = true },
}
