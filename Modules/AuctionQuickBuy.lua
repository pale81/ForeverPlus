-- Auction house: Quick buy: a button in the price cell of a profitable commodity row starts Blizzard's own purchase for the
local _, ns = ...
local L = ns.L
local Auction = ns:GetModule("Auction")
local P = ns.AuctionPrivate
local ItemIDOf, NetAuctionPrice, VendorPrice = P.ItemIDOf, P.NetAuctionPrice, P.VendorPrice

---------------------------------------------------------------------------
-- Quick buy: a button in the price cell of a profitable commodity row starts Blizzard's own purchase for the
-- cheapest offer (the buy dialog with its confirmation stays; it shows the real total). One click, one purchase.
-- Item auctions (gear) need an auction ID from a search of their own: their row opens Blizzard's buy view as before.
---------------------------------------------------------------------------
-- itemID, quantity, unit price and expected total of a quick buy; nil for a row that cannot be bought this way.
function Auction.QuickBuyPlan(rowData, quantity)
	if not rowData or rowData.isVirtualEntry then
		return nil
	end
	local unitPrice, available, itemID = rowData.minPrice, rowData.totalQuantity, ItemIDOf(rowData)
	if not itemID or type(unitPrice) ~= "number" or unitPrice <= 0 or type(available) ~= "number" or available <= 0 then
		return nil
	end
	local count = min(max(floor(quantity or 1), 1), available)
	return itemID, count, unitPrice, unitPrice * count
end

local quickButtons = setmetatable({}, { __mode = "k" })

local function ShowQuickBuyTooltip(button)
	local row = button.rowData
	local itemID, count, unitPrice = Auction.QuickBuyPlan(row, Auction.db.vendorQuickBuyQty)
	if not itemID then
		return
	end
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip:AddLine(L.AUCTION_QUICK_BUY_TOOLTIP:format(count, GetMoneyString(unitPrice, true)), 1, 1, 1, true)
	local vendor = VendorPrice(itemID)
	if vendor and vendor > unitPrice then
		local perItem = vendor - unitPrice
		if count > 1 then
			GameTooltip:AddLine(L.AUCTION_VENDOR_PROFIT:format(GetMoneyString(perItem, true)),
				GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b, true)
			GameTooltip:AddLine(L.AUCTION_QUICK_BUY_PROFIT_TOTAL:format(count, GetMoneyString(perItem * count, true)),
				GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b, true)
		else
			GameTooltip:AddLine(L.AUCTION_QUICK_BUY_PROFIT:format(GetMoneyString(perItem, true)),
				GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b, true)
		end
	end
	GameTooltip:Show()
end

-- Only from a real click: the purchase functions need a hardware event.
local function OnQuickBuyClick(button)
	local row, frame = button.rowData, AuctionHouseFrame
	if not row or not frame or not frame.StartCommoditiesPurchase or not P.Profitable(row) then
		return
	end
	local itemID, count, unitPrice, total = Auction.QuickBuyPlan(row, Auction.db.vendorQuickBuyQty)
	if itemID then
		frame:StartCommoditiesPurchase(itemID, count, unitPrice, total)
	end
end

local function IsCommodityRow(rowData)
	local info = rowData.itemKey and C_AuctionHouse.GetItemKeyInfo(rowData.itemKey)
	return info and info.isCommodity and true or false
end

local function OnQuickBuyCell(cell, rowData)
	local button = quickButtons[cell]
	local show = Auction.db.vendorBuyFilter and Auction.db.vendorQuickBuy and rowData
		and Auction.QuickBuyPlan(rowData, 1) ~= nil and IsCommodityRow(rowData)
	if not button then
		if not show then
			return
		end
		button = CreateFrame("Button", nil, cell, "UIPanelButtonTemplate")
		button:SetSize(52, 18)
		button:SetPoint("LEFT", cell, "LEFT", 0, 0)
		button:SetText(L.AUCTION_QUICK_BUY)
		button:SetScript("OnClick", ns.Measured("Auction: quick buy click", OnQuickBuyClick))
		button:SetScript("OnEnter", ns.Measured("Auction: quick buy tooltip", ShowQuickBuyTooltip))
		button:SetScript("OnLeave", GameTooltip_Hide)
		quickButtons[cell] = button
	end
	button.rowData = show and rowData or nil
	button:SetShown(show and true or false)
end

---------------------------------------------------------------------------
-- Sell frames: merchant comparison and warning below the post button (above it sits the game's total price, which
-- the lines covered)
---------------------------------------------------------------------------
local sellVendorInfo = {}

-- What the sell frame shows below the post button: one large line (warning, profit or loss per item) plus, for
-- quantities above 1, the total profit or loss; for the tooltip, the full calculation behind it. nil when nothing is shown.
function Auction.SellSummary(vendor, unitGross, profitOn, warningOn, quantity)
	if not vendor or not (profitOn or warningOn) then
		return nil
	end
	quantity = ns.Number(quantity, 1)
	quantity = quantity > 1 and floor(quantity) or 1
	local multi = quantity > 1
	local unitNet = NetAuctionPrice(unitGross)
	local profit = unitNet and (unitNet - vendor) or nil
	local totalVendor = multi and (vendor * quantity) or nil
	local totalGross = multi and unitGross and unitGross > 0 and (unitGross * quantity) or nil
	local totalNet = totalGross and NetAuctionPrice(totalGross) or nil
	local totalProfit = totalNet and (totalNet - totalVendor) or nil
	local money = function(value)
		return GetMoneyString(value, true)
	end
	local signed = function(value)
		return (value >= 0 and "+" or "−") .. money(math.abs(value))
	end
	local merchantLine = L.AUCTION_SELL_MERCHANT:format(money(vendor))
	local priceLine = L.AUCTION_SELL_PRICE:format(unitGross and unitGross > 0 and money(unitGross) or L.AUCTION_SELL_NO_PRICE)
	local netLine = L.AUCTION_SELL_NET:format(unitNet and money(unitNet) or L.AUCTION_SELL_NO_PRICE)
	if multi then
		merchantLine = merchantLine .. L.AUCTION_SELL_STACK_SUFFIX:format(quantity, money(totalVendor))
		if totalGross then
			priceLine = priceLine .. L.AUCTION_SELL_STACK_SUFFIX:format(quantity, money(totalGross))
		end
		if totalNet then
			netLine = netLine .. L.AUCTION_SELL_STACK_SUFFIX:format(quantity, money(totalNet))
		end
	end
	local summary = { lines = { merchantLine, priceLine, netLine } }
	if not profit then
		summary.text, summary.color = L.AUCTION_SELL_NO_PRICE, { 1, 0.82, 0 }
		return summary
	end
	local amount = signed(profit)
	summary.lines[#summary.lines + 1] = L.AUCTION_SELL_RESULT:format(amount)
	if totalProfit then
		local totalAmount = signed(totalProfit)
		summary.total = totalProfit
		local totalFmt = totalProfit < 0 and L.AUCTION_SELL_LOSS_TOTAL or L.AUCTION_SELL_PROFIT_TOTAL
		summary.subtext = totalFmt:format(totalAmount, quantity)
		summary.lines[#summary.lines + 1] = L.AUCTION_SELL_RESULT_TOTAL:format(quantity, totalAmount)
	end
	if warningOn and profit <= 0 then
		summary.text, summary.color = L.AUCTION_SELL_BELOW:format(amount), { 1, 0.25, 0.25 }
		summary.lines[#summary.lines + 1] = L.AUCTION_BELOW_VENDOR:format(money(vendor))
	elseif not profitOn then
		return nil
	elseif profit > 0 then
		summary.text, summary.color = L.AUCTION_SELL_PROFIT:format(amount), { 0.2, 1, 0.2 }
	elseif profit < 0 then
		summary.text, summary.color = L.AUCTION_SELL_LOSS:format(amount), { 1, 0.25, 0.25 }
	else
		summary.text, summary.color = L.AUCTION_SELL_PROFIT:format(amount), { 1, 0.82, 0 }
	end
	return summary
end

local function ShowSellTooltip(hover)
	local summary = hover.summary
	if not summary then
		return
	end
	GameTooltip:SetOwner(hover, "ANCHOR_TOP")
	GameTooltip:AddLine(summary.text, unpack(summary.color))
	if summary.subtext then
		GameTooltip:AddLine(summary.subtext, unpack(summary.color))
	end
	for _, line in ipairs(summary.lines) do
		GameTooltip:AddLine(line, 1, 1, 1)
	end
	GameTooltip:Show()
end

local UpdateSellCorridor

local function UpdateSellWarning(frame, unitPrice)
	local location = frame:GetItem()
	local itemID = location and C_Item.DoesItemExist(location) and C_Item.GetItemID(location)
	local vendor = VendorPrice(itemID)
	if vendor and vendor <= 0 then
		vendor = nil -- cannot be sold to a merchant
	end
	local quantity = 1
	if frame.GetQuantity then
		quantity = frame:GetQuantity() or 1
	elseif location and C_Item.DoesItemExist(location) then
		quantity = C_Item.GetStackCount(location) or 1
	end
	quantity = ns.Number(quantity, 1)
	quantity = quantity > 1 and floor(quantity) or 1
	-- Item auctions in multisell enter a per-item price (GetTotalPrice == price * quantity);
	-- normalize if a stack price (GetTotalPrice == price) is ever given.
	local unitGross = unitPrice
	if frame.GetPrice and not frame.GetUnitPrice and quantity > 1 and unitPrice then
		local total = frame.GetTotalPrice and ns.Number(frame:GetTotalPrice())
		if not total or total == unitPrice then
			unitGross = floor(unitPrice / quantity)
		end
	end
	local info = sellVendorInfo[frame]
	if not info then
		info = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
		info:SetPoint("TOP", frame.PostButton, "BOTTOM", 0, -6)
		info:SetJustifyH("CENTER")
		-- A font string takes no mouse: a frame over it carries the tooltip with the calculation.
		info.hover = CreateFrame("Frame", nil, frame)
		info.hover:SetAllPoints(info)
		info.hover:SetScript("OnEnter", ns.Measured("Auction: sell profit tooltip", ShowSellTooltip))
		info.hover:SetScript("OnLeave", GameTooltip_Hide)
		sellVendorInfo[frame] = info
	end
	local summary = Auction.SellSummary(vendor, unitGross, Auction.db.vendorProfit, Auction.db.vendorWarning, quantity)
	info.hover.summary = summary
	if summary then
		info:SetText(summary.subtext and (summary.text .. "\n" .. summary.subtext) or summary.text)
		info:SetTextColor(unpack(summary.color))
		info:Show()
		info.hover:Show()
		if GameTooltip:GetOwner() == info.hover then
			ShowSellTooltip(info.hover)
		end
	else
		info:Hide()
		info.hover:Hide()
	end
	UpdateSellCorridor(frame, itemID)
end

local fallbackReady = setmetatable({}, { __mode = "k" })

function Auction.FallbackSellPrice(vendor, supportsCopper)
	vendor = ns.Number(vendor)
	if not vendor or vendor <= 0 then
		return nil
	end
	local raw = floor(vendor) * 3
	if raw <= 0 then
		return nil
	end
	if supportsCopper == nil then
		supportsCopper = not (C_AuctionHouse and C_AuctionHouse.SupportsCopperValues) or C_AuctionHouse.SupportsCopperValues()
	end
	if not supportsCopper then
		return max(100, floor((raw + 50) / 100) * 100)
	end
	if raw < 100 then
		return raw
	end
	return floor((raw + 50) / 100) * 100 - 1
end

local function SellItemVendorPrice(location, itemID)
	local link = location and C_Item.GetItemLink and C_Item.GetItemLink(location)
	if type(link) == "string" and not ns.Secret(link) then
		local price = ns.Number(select(11, C_Item.GetItemInfo(link)))
		if price and price > 0 then
			return price
		end
	end
	local price = ns.Number(VendorPrice(itemID))
	return price and price > 0 and price or nil
end

local function ApplyCommodityFallback(frame, updatedItemID)
	if not Auction.db.vendorFallbackPrice or not fallbackReady[frame] or not frame.PriceInput then
		return
	end
	local location = frame.GetItem and frame:GetItem()
	if not location or not C_Item.DoesItemExist(location) then
		fallbackReady[frame] = false
		return
	end
	local itemID = ns.Number(C_Item.GetItemID(location))
	if not itemID then
		return
	end
	if updatedItemID ~= nil then
		local eventID = ns.Number(updatedItemID)
		if not eventID or eventID ~= itemID then
			return
		end
	end
	local numResults = C_AuctionHouse and C_AuctionHouse.GetNumCommoditySearchResults
		and ns.Number(C_AuctionHouse.GetNumCommoditySearchResults(itemID))
	local firstResult = C_AuctionHouse and C_AuctionHouse.GetCommoditySearchResultInfo
		and C_AuctionHouse.GetCommoditySearchResultInfo(itemID, 1)
	if (numResults and numResults > 0) or firstResult ~= nil then
		fallbackReady[frame] = false
		return
	end
	if C_AuctionHouse and C_AuctionHouse.HasFullCommoditySearchResults
		and not C_AuctionHouse.HasFullCommoditySearchResults(itemID) then
		return
	end
	fallbackReady[frame] = false
	local current = frame.GetUnitPrice and ns.Number(frame:GetUnitPrice(), 0)
		or ns.Number(frame.PriceInput:GetAmount(), 0)
	local defaultPrice = frame.GetDefaultPrice and ns.Number(frame:GetDefaultPrice(), 0) or 0
	if current ~= 0 and current ~= defaultPrice then
		return
	end
	local fallback = Auction.FallbackSellPrice(SellItemVendorPrice(location, itemID))
	if fallback and fallback ~= current then
		frame.PriceInput:SetAmount(fallback)
	end
end

local function ApplyItemFallback(frame, updatedItemKey)
	if not Auction.db.vendorFallbackPrice or not fallbackReady[frame] or not frame.PriceInput then
		return
	end
	local location = frame.GetItem and frame:GetItem()
	if not location or not C_Item.DoesItemExist(location) then
		fallbackReady[frame] = false
		return
	end
	local itemID = ns.Number(C_Item.GetItemID(location))
	local key = frame.listDisplayedItemKey
	if not itemID or ns.Secret(key) or type(key) ~= "table" then
		return
	end
	if updatedItemKey ~= nil then
		if ns.Secret(updatedItemKey) or type(updatedItemKey) ~= "table" then
			return
		end
		local eventItemID = ns.Number(updatedItemKey.itemID)
		if not eventItemID or eventItemID ~= itemID then
			return
		end
	end
	local numResults = C_AuctionHouse and C_AuctionHouse.GetNumItemSearchResults
		and ns.Number(C_AuctionHouse.GetNumItemSearchResults(key), 0) or 0
	if numResults == 0 then
		if C_AuctionHouse and C_AuctionHouse.HasFullItemSearchResults
			and not C_AuctionHouse.HasFullItemSearchResults(key) then
			return
		end
	else
		local canCheckBest = frame.GetBestEntry
			and (not (C_AuctionHouse and C_AuctionHouse.GetItemKeyInfo) or C_AuctionHouse.GetItemKeyInfo(key) ~= nil)
		local bestEntry = canCheckBest and frame:GetBestEntry() or nil
		if not canCheckBest or (bestEntry ~= nil and not bestEntry.isVirtualEntry) then
			fallbackReady[frame] = false
			return
		end
	end
	fallbackReady[frame] = false
	if frame.SecondaryPriceInput and frame.SecondaryPriceInput:IsShown()
		and ns.Number(frame.SecondaryPriceInput:GetAmount(), 0) > 0 then
		return
	end
	local current = ns.Number(frame.PriceInput:GetAmount(), 0)
	local defaultPrice = frame.GetDefaultPrice and ns.Number(frame:GetDefaultPrice(), 0) or 0
	if current ~= 0 and current ~= defaultPrice then
		return
	end
	local fallback = Auction.FallbackSellPrice(SellItemVendorPrice(location, itemID))
	if fallback and fallback ~= current then
		frame.PriceInput:SetAmount(fallback)
	end
end

local trendLabels = setmetatable({}, { __mode = "k" })

local function SellFrameItemID(frame)
	local location = frame and frame.GetItem and frame:GetItem()
	if location and C_Item.DoesItemExist(location) then
		return ns.Number(C_Item.GetItemID(location))
	end
end

local function SetTrendLabel(key, text, createLabel, anchorLabel)
	local label = trendLabels[key]
	if not text then
		if label then
			label:Hide()
		end
		return
	end
	if not label then
		label = createLabel()
		trendLabels[key] = label
	end
	if anchorLabel then
		anchorLabel(label)
	end
	label:SetText(text)
	label:Show()
end

function UpdateSellCorridor(frame, itemID)
	if not (frame and frame.PostButton) then
		return
	end
	local id = ns.Number(itemID) or SellFrameItemID(frame)
	local text = id and Auction.TrendPanelText and Auction.TrendPanelText(id) or nil
	SetTrendLabel(frame, text, function()
		local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetJustifyH("CENTER")
		fs:SetSpacing(2)
		return fs
	end, function(fs)
		local info = sellVendorInfo[frame]
		local anchor = (info and info:IsShown()) and info or frame.PostButton
		fs:ClearAllPoints()
		fs:SetPoint("TOP", anchor, "BOTTOM", 0, -6)
		fs:SetPoint("LEFT", frame, "LEFT", 14, 0)
		fs:SetPoint("RIGHT", frame, "RIGHT", -14, 0)
	end)
end

local function UpdateCommodityBuyCorridor(frame, itemID)
	local display = frame and frame.BuyDisplay
	if not (display and display.BuyButton) then
		return
	end
	local id = ns.Number(itemID) or (frame.GetItemID and ns.Number(frame:GetItemID()))
	local text = id and Auction.TrendPanelText and Auction.TrendPanelText(id) or nil
	SetTrendLabel(frame, text, function()
		local fs = display:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetJustifyH("CENTER")
		fs:SetSpacing(2)
		fs:SetPoint("TOP", display.BuyButton, "BOTTOM", 0, -10)
		fs:SetPoint("LEFT", display, "LEFT", 16, 0)
		fs:SetPoint("RIGHT", display, "RIGHT", -16, 0)
		return fs
	end)
end

local function UpdateItemBuyCorridor(frame, itemKey)
	if not (frame and frame.BackButton and frame.ItemDisplay) then
		return
	end
	local key = itemKey or frame.itemKey
	local id = (type(key) == "table" and not ns.Secret(key)) and ns.Number(key.itemID) or nil
	local text = id and Auction.TrendPanelText and Auction.TrendPanelText(id) or nil
	SetTrendLabel(frame, text, function()
		local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetJustifyH("RIGHT")
		fs:SetSpacing(1)
		fs:SetPoint("TOP", frame.BackButton, "TOP", 0, 2)
		fs:SetPoint("LEFT", frame.BackButton, "RIGHT", 12, 0)
		fs:SetPoint("RIGHT", frame.ItemDisplay, "RIGHT", -6, 0)
		return fs
	end)
end

function Auction.RefreshTrendPanels()
	local frame = AuctionHouseFrame
	if not frame then
		return
	end
	if frame.CommoditiesSellFrame then
		UpdateSellCorridor(frame.CommoditiesSellFrame)
	end
	if frame.ItemSellFrame then
		UpdateSellCorridor(frame.ItemSellFrame)
	end
	if frame.CommoditiesBuyFrame then
		UpdateCommodityBuyCorridor(frame.CommoditiesBuyFrame)
	end
	if frame.ItemBuyFrame then
		UpdateItemBuyCorridor(frame.ItemBuyFrame)
	end
end

function Auction.OnTrendShiftChanged(_, _, key)
	if key ~= "LSHIFT" and key ~= "RSHIFT" then
		return
	end
	if AuctionHouseFrame and AuctionHouseFrame.IsShown and AuctionHouseFrame:IsShown() then
		Auction.RefreshTrendPanels()
	end
end

local function HookBuyFrames()
	local frame = AuctionHouseFrame
	local cb = frame and frame.CommoditiesBuyFrame
	if cb and cb.BuyDisplay and cb.BuyDisplay.BuyButton then
		if cb.SetItemIDAndPrice then
			hooksecurefunc(cb, "SetItemIDAndPrice", ns.Measured("Auction: buy trend", function(self, itemID)
				UpdateCommodityBuyCorridor(self, itemID)
			end))
		end
		if cb.HookScript then
			cb:HookScript("OnShow", ns.Measured("Auction: buy trend", function(self)
				UpdateCommodityBuyCorridor(self)
			end))
		end
	end
	local ib = frame and frame.ItemBuyFrame
	if ib and ib.BackButton and ib.ItemDisplay then
		if ib.SetItemKey then
			hooksecurefunc(ib, "SetItemKey", ns.Measured("Auction: buy trend", function(self, itemKey)
				UpdateItemBuyCorridor(self, itemKey)
			end))
		end
		if ib.HookScript then
			ib:HookScript("OnShow", ns.Measured("Auction: buy trend", function(self)
				UpdateItemBuyCorridor(self)
			end))
		end
	end
end

local function HookSellFrames()
	local frame = AuctionHouseFrame
	if frame.CommoditiesSellFrame and frame.CommoditiesSellFrame.PostButton then
		hooksecurefunc(frame.CommoditiesSellFrame, "UpdatePostState", ns.Measured("Auction: sell summary", function(self)
			UpdateSellWarning(self, self:GetUnitPrice())
		end))
		if frame.CommoditiesSellFrame.SetItem then
			hooksecurefunc(frame.CommoditiesSellFrame, "SetItem", ns.Measured("Auction: fallback sell price", function(self, itemLocation)
				fallbackReady[self] = itemLocation ~= nil and self.GetItem ~= nil and self:GetItem() == itemLocation
				UpdateSellCorridor(self)
			end))
		end
		if frame.CommoditiesSellFrame.HookScript then
			frame.CommoditiesSellFrame:HookScript("OnShow", ns.Measured("Auction: sell trend", function(self)
				UpdateSellCorridor(self)
			end))
			frame.CommoditiesSellFrame:HookScript("OnEvent", ns.Measured("Auction: fallback sell price", function(self, event, arg1)
				if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
					ApplyCommodityFallback(self, arg1)
					UpdateSellCorridor(self)
				end
			end))
		end
	end
	if frame.ItemSellFrame and frame.ItemSellFrame.PostButton then
		hooksecurefunc(frame.ItemSellFrame, "UpdatePostState", ns.Measured("Auction: sell summary", function(self)
			local _, buyout = self:GetPrice()
			UpdateSellWarning(self, buyout)
		end))
		if frame.ItemSellFrame.SetItem then
			hooksecurefunc(frame.ItemSellFrame, "SetItem", ns.Measured("Auction: fallback sell price", function(self, itemLocation)
				fallbackReady[self] = itemLocation ~= nil and self.GetItem ~= nil and self:GetItem() == itemLocation
				UpdateSellCorridor(self)
			end))
		end
		if frame.ItemSellFrame.HookScript then
			frame.ItemSellFrame:HookScript("OnShow", ns.Measured("Auction: sell trend", function(self)
				UpdateSellCorridor(self)
			end))
			frame.ItemSellFrame:HookScript("OnEvent", ns.Measured("Auction: fallback sell price", function(self, event, arg1)
				if event == "ITEM_SEARCH_RESULTS_UPDATED" then
					ApplyItemFallback(self, arg1)
					UpdateSellCorridor(self)
				end
			end))
		end
	end
end

---------------------------------------------------------------------------
-- Duration: Blizzard's sell frames start each session with the duration
-- stored in a CVar and keep the last choice afterwards. Only the CVar is set,
-- the frames themselves stay untouched.
---------------------------------------------------------------------------
local DURATION_CVAR = "auctionHouseDurationDropdown"

local function ApplyStartTab()
	if not AuctionHouseFrame or not AuctionHouseFrame:IsShown() then
		return
	end
	local mode = Auction.db.startTab
	if mode == "sell" then
		AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.ItemSell)
	elseif mode == "auctions" then
		AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.Auctions)
	else
		AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	end
end

function Auction:ApplyDuration()
	if not self.db.duration24 then
		return
	end
	for index, text in ipairs({ AUCTION_DURATION_ONE, AUCTION_DURATION_TWO, AUCTION_DURATION_THREE }) do
		if type(text) == "string" and text:find("24", 1, true) then
			SetCVar(DURATION_CVAR, index)
			return
		end
	end
end

---------------------------------------------------------------------------
-- Auction prices: the lowest buyout seen per item (per unit for stacks), with the time it was seen, kept for
-- the whole account. A new visit replaces what an older one found; within one visit the lowest price counts.
-- Shown in the tooltip of the items a recipe of this character makes, next to the merchant's price.
---------------------------------------------------------------------------
local VISIT = 1800 -- seconds within which prices count as one look at the auction house

-- store: itemID -> { price, time, history }. Returns whether the entry changed.
function Auction.RecordPrice(store, itemID, price, now)
	itemID = ns.Number(itemID)
	price = ns.Number(price)
	now = ns.Number(now)
	if not (itemID and itemID > 0 and itemID < math.huge and itemID == floor(itemID)) then
		return false
	end
	if not (price and price > 0 and price < math.huge) then
		return false
	end
	if not (now and now < math.huge and now > -math.huge) then
		return false
	end
	local entry = store[itemID]
	local oldPrice = type(entry) == "table" and not ns.Secret(entry) and ns.Number(entry[1]) or nil
	local oldTime = type(entry) == "table" and not ns.Secret(entry) and ns.Number(entry[2]) or nil
	local validEntry = oldPrice and oldPrice > 0 and oldPrice < math.huge
		and oldTime and oldTime < math.huge and oldTime > -math.huge and oldTime == oldTime
	if validEntry and now - oldTime < VISIT and oldPrice <= price then
		return false
	end
	local oldHistory = validEntry and type(entry[3]) == "string" and not ns.Secret(entry[3]) and entry[3] or nil
	local updated = { price, now, oldHistory }
	if Auction.UpdatePriceHistory then
		Auction.UpdatePriceHistory(updated, price, now, validEntry and oldPrice or nil, validEntry and oldTime or nil)
	end
	store[itemID] = updated
	return true
end

-- How old a price is, in words.
function Auction.PriceAge(seconds)
	seconds = math.max(0, seconds)
	if seconds < 3600 then
		return L.AUCTION_AGE_NOW
	elseif seconds < 86400 then
		return L.AUCTION_AGE_HOURS:format(math.floor(seconds / 3600))
	end
	return L.AUCTION_AGE_DAYS:format(math.floor(seconds / 86400))
end

local function PriceStore()
	if type(ns.db.auctionPrices) ~= "table" then
		ns.db.auctionPrices = {}
	end
	return ns.db.auctionPrices
end

function Auction.ReagentPrice(itemID)
	local store = ns.db.auctionPrices
	local entry = type(store) == "table" and store[itemID]
	local auction = type(entry) == "table" and ns.Number(entry[1])
	local vendor = ns.Number(Auction.cdb.vendorBuyPrices[itemID])
	if auction and auction > 0 then
		return vendor and math.min(auction, vendor) or auction
	end
	return vendor
end

local function RecordMerchantPrices()
	local prices = Auction.cdb.vendorBuyPrices
	for index = 1, GetMerchantNumItems() or 0 do
		local info = C_MerchantFrame.GetItemInfo(index)
		if info and info.isPurchasable and not info.hasExtendedCost and not info.currencyID and info.numAvailable == -1 then
			local price, count = ns.Number(info.price, 0), ns.Number(info.stackCount, 0)
			if price > 0 and count > 0 then
				local itemID = ns.Number(GetMerchantItemID(index))
				if itemID and itemID > 0 then
					local unit = price / count
					prices[itemID] = math.min(prices[itemID] or unit, unit)
				end
			end
		end
	end
end

local function Plain(value)
	return not ns.Secret(value) and value or nil
end

local PRICE_BATCH = 150
local PRICE_BUDGET = 0.4 -- milliseconds per slice
local priceBatches, firstBatch, lastBatch = {}, 1, 0

-- Keep snapshots in event order, even if the next search starts before the
-- first one has been saved. At logout, finish before saved variables are written.
local function SaveQueuedPrices(flush)
	if firstBatch > lastBatch then
		return
	end
	local deadline = not flush and debugprofilestop() + PRICE_BUDGET
	local store = PriceStore()
	local remaining = PRICE_BATCH
	while true do
		local batch = priceBatches[firstBatch]
		local itemID, price = batch.read(batch.index)
		Auction.RecordPrice(store, itemID, price, batch.now)
		if batch.index < batch.count then
			batch.index = batch.index + 1
		else
			priceBatches[firstBatch] = nil
			if firstBatch == lastBatch then
				firstBatch, lastBatch = 1, 0
				if not flush then
					if Auction.RefreshProfessionProfit then
						Auction.RefreshProfessionProfit()
					end
					local workshop = ns:GetModule("Workshop")
					if workshop and workshop.RefreshIfShown then
						workshop.RefreshIfShown()
					end
				end
				return
			end
			firstBatch = firstBatch + 1
		end
		if not flush then
			remaining = remaining - 1
			if remaining == 0 or debugprofilestop() >= deadline then
				return
			end
		end
	end
end

local function SavePriceSlice()
	SaveQueuedPrices(false)
	if firstBatch <= lastBatch then
		ns.After("Auction: note prices", 0, SavePriceSlice)
	end
end

local function QueuePrices(count, read)
	if count == 0 then
		return
	end
	lastBatch = lastBatch + 1
	priceBatches[lastBatch] = { count = count, read = read, index = 1, now = time() }
	if firstBatch == lastBatch then
		ns.After("Auction: note prices", 0, SavePriceSlice)
	end
end

local function QueueBrowsePrices(rows)
	if rows then
		QueuePrices(#rows, function(index)
			local result = rows[index]
			local key = result.itemKey
			return key and Plain(key.itemID), Plain(result.minPrice)
		end)
	end
end

local function OnBrowseResults(_, _, addedResults)
	QueueBrowsePrices(addedResults or C_AuctionHouse.GetBrowseResults())
end

local function HookBrowsePrices(frame)
	if not (frame and frame.UpdateBrowseResults) then
		return
	end
	-- Blizzard already fetched the full snapshot, or received just the new page.
	hooksecurefunc(frame, "UpdateBrowseResults", ns.Measured("Auction: queue browse prices", function(browseFrame, addedResults)
		QueueBrowsePrices(addedResults or browseFrame.browseResults)
	end))
	Auction:UnregisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
	Auction:UnregisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
end

local function QueuePrice(itemID, price)
	if itemID and price then
		QueuePrices(1, function() return itemID, price end)
	end
end

local function OnCommodityResults(_, _, itemID)
	local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, 1)
	QueuePrice(Plain(itemID), info and Plain(info.unitPrice))
end

local function OnItemResults(_, _, itemKey)
	if not itemKey then
		return
	end
	local lowest
	for index = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0 do
		local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, index)
		local buyout = info and Plain(info.buyoutAmount)
		if buyout and buyout > 0 then
			local unit = math.floor(buyout / math.max(1, info.quantity or 1))
			lowest = lowest and math.min(lowest, unit) or unit
		end
	end
	QueuePrice(Plain(itemKey.itemID), lowest)
end

-- What the recipes of this character make (a profession window lists them while it is open).
local lastCraftedRead = {} -- profession -> time of the last read (the list updates with every craft)

local function ReadCrafted()
	if not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs) then
		return
	end
	local profession = C_TradeSkillUI.GetBaseProfessionInfo and C_TradeSkillUI.GetBaseProfessionInfo()
	local key = profession and Plain(profession.professionID) or "?"
	if lastCraftedRead[key] and GetTime() - lastCraftedRead[key] < 300 then
		return
	end
	lastCraftedRead[key] = GetTime()
	local ids = C_TradeSkillUI.GetAllRecipeIDs() or {}
	local crafted = Auction.cdb.crafted
	ns.RunSliced("Auction: crafted items", #ids, function(index)
		local recipeID = ids[index]
		local info = C_TradeSkillUI.GetRecipeInfo(recipeID)
		if info and info.learned then
			local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
			local itemID = schematic and schematic.outputItemID
			if itemID then
				crafted[itemID] = true
			end
		end
	end)
end

-- The tooltip line: merchant price and the last known auction price (or that none is known).
function Auction.CraftPriceText(vendor, entry, now)
	local parts = {}
	if vendor and vendor > 0 then
		parts[#parts + 1] = L.AUCTION_CRAFT_VENDOR:format(GetMoneyString(vendor, true))
	end
	if entry then
		parts[#parts + 1] = L.AUCTION_CRAFT_AUCTION:format(GetMoneyString(entry[1], true), Auction.PriceAge(now - entry[2]))
	else
		parts[#parts + 1] = L.AUCTION_CRAFT_UNKNOWN
	end
	return table.concat(parts, "  ")
end

-- Whether the price line goes into an item's tooltip: what this character makes (also with no price yet), and
-- every other item once an auction price of it is known (it is sold at the auction house). With "extra lines
-- only with Shift" only while Shift is held.
function Auction.ShowsPriceLine(crafted, known, extraShown)
	return extraShown and (crafted or known) and true or false
end

-- Structured price block for item tooltips (vendor, last auction price, optional 7d/30d trend).
function Auction.PriceSectionLines(data, tooltip, now)
	if not (Auction.db and Auction.cdb) then
		return
	end
	if tooltip and tooltip.IsForbidden and tooltip:IsForbidden() then
		return
	end
	local itemID = data and Plain(data.id)
	if not itemID then
		return
	end
	now = now or time()
	local gold = { NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b }
	local label, white, gray = { 0.85, 0.85, 0.85 }, { 1, 1, 1 }, { 0.7, 0.7, 0.7 }
	local lines = { { left = L.AUCTION_TOOLTIP_PRICES_HEADER, lc = gold } }
	if Auction.db.craftPrices then
		local entry = PriceStore()[itemID]
		if Auction.ShowsPriceLine(Auction.cdb.crafted[itemID], entry ~= nil, true) then
			local vendor = VendorPrice(itemID)
			if vendor and vendor > 0 then
				lines[#lines + 1] = { left = L.AUCTION_TOOLTIP_VENDOR, right = GetMoneyString(vendor, true),
					lc = label, rc = white, indent = 8 }
			end
			if entry then
				lines[#lines + 1] = {
					left = L.AUCTION_TOOLTIP_AUCTION_AGE:format(Auction.PriceAge(now - entry[2])),
					right = GetMoneyString(entry[1], true),
					lc = label, rc = white, indent = 8,
				}
			else
				lines[#lines + 1] = { left = L.AUCTION_TOOLTIP_AUCTION, right = L.AUCTION_TOOLTIP_NO_PRICE,
					lc = label, rc = gray, indent = 8 }
			end
		end
	end
	if Auction.TrendSectionLines then
		local trendLines = Auction.TrendSectionLines(tooltip, data, now)
		for i = 1, trendLines and #trendLines or 0 do
			lines[#lines + 1] = {
				left = trendLines[i].left, right = trendLines[i].right,
				lc = label, rc = white, indent = 8,
			}
		end
	end
	if #lines > 1 then
		return lines
	end
end

ns.AddItemSection(15, function(data, tooltip)
	return Auction.PriceSectionLines(data, tooltip, time())
end)

-- For the Auction*.lua files loaded after this one.
P.ApplyStartTab = ApplyStartTab
P.HookBrowsePrices = HookBrowsePrices
P.HookBuyFrames = HookBuyFrames
P.HookSellFrames = HookSellFrames
P.OnBrowseResults = OnBrowseResults
P.OnCommodityResults = OnCommodityResults
P.OnItemResults = OnItemResults
P.OnQuickBuyCell = OnQuickBuyCell
P.Plain = Plain
P.ReadCrafted = ReadCrafted
P.RecordMerchantPrices = RecordMerchantPrices
P.SaveQueuedPrices = SaveQueuedPrices
