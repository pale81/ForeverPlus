-- Auction house: warns when an auction price per unit is not above the
-- merchant's price, filters the buy list for offers below the merchant's
-- price and sets start tab and duration. Reads Blizzard's data and adds own
-- regions; only the filter and the sorting swap the buy list's data provider,
-- and only while they are switched on.
local _, ns = ...
local P = {} -- shared with the Auction*.lua files after this one in ForeverPlus.toc
ns.AuctionPrivate = P
local L = ns.L

local Auction = ns:NewModule("Auction", {
	title = L.AUCTION_TITLE,
	order = 4.5,
	defaults = {
		vendorWarning = true,
		vendorProfit = false,
		vendorFallbackPrice = true, -- 3x merchant price (ending in 99c from 1s up) when no listing exists yet
		vendorBuyFilter = false,
		vendorMinMargin = 10,
		vendorQuickBuy = false,
		vendorQuickBuyQty = 1,
		vendorProfitSort = true, -- profitable offers with the highest merchant profit first
		scoreSort = false, -- "Upgrades": only items better than what is worn, the biggest gain first
		scoreValueSort = false, -- "Value": only items better than what is worn, the most gain per gold first
		recipeUpgrades = true, -- also mark recipes in the auction house when the crafted item would be better
		hideVendorItems = false, -- the buy list without goods a merchant sells freely for gold
		duration24 = true,
		startTab = "buy",
		craftPrices = true, -- merchant and last known auction price in the tooltip of what one can make
		priceTrend = true, -- 7-/30-day price corridor and trend arrow in item tooltips when holding Shift
		craftProfit = true, -- material cost vs. auction sale value and profit margin in professions and workshop
		saleSound = true, -- cash register sound on auction sales and unread auction sale mail with gold
		saleMailSummary = true, -- chat summary of revenue, costs and net profit when looting auction sale mail
	},
	charDefaults = {
		crafted = {}, -- itemID -> true: made by a recipe this character knows (read when a profession is opened)
		vendorBuyPrices = {}, -- itemID -> observed unit purchase price at a merchant with unlimited stock
	},
})

local WARNING_ICON = [[Interface\DialogFrame\UI-Dialog-Icon-AlertNew]]
local AUCTION_HOUSE_CUT = 0.05

-- C_Item.GetItemInfo is costly and the result lists ask for the same items
-- again and again: a known merchant price is kept per item (an item whose data
-- is not loaded yet is asked again).
local vendorPriceCache = {}
local loadRequested = {}

-- nil while the item data is not loaded: that is asked for once and not
-- queried again and again (the query itself is the costly call).
local function VendorPrice(itemID)
	if not itemID then
		return nil
	end
	local cached = vendorPriceCache[itemID]
	if cached then
		return cached
	end
	if not C_Item.IsItemDataCachedByID(itemID) then
		if not loadRequested[itemID] then
			loadRequested[itemID] = true
			C_Item.RequestLoadItemDataByID(itemID)
		end
		return nil
	end
	local price = select(11, C_Item.GetItemInfo(itemID))
	if price then
		vendorPriceCache[itemID] = price
	end
	return price
end

-- True when the unit price is at or below what a merchant pays.
local function IsBelowVendor(itemID, unitPrice)
	local vendor = VendorPrice(itemID)
	return vendor and vendor > 0 and unitPrice and unitPrice > 0 and unitPrice <= vendor
end

local function NetAuctionPrice(grossPrice)
	return grossPrice and grossPrice > 0 and floor(grossPrice * (1 - AUCTION_HOUSE_CUT)) or nil
end

---------------------------------------------------------------------------
-- Result lists: warning icon in the price cell
---------------------------------------------------------------------------
local icons = setmetatable({}, { __mode = "k" })
local profitHooks = setmetatable({}, { __mode = "k" })

local function SetCellWarning(cell, show)
	local icon = icons[cell]
	if not icon then
		if not show then
			return
		end
		icon = cell:CreateTexture(nil, "OVERLAY")
		icon:SetTexture(WARNING_ICON)
		icon:SetSize(14, 14)
		icon:SetPoint("RIGHT", cell, "LEFT", 2, 0)
		icons[cell] = icon
	end
	icon:SetShown(show)
end

local function ItemIDOf(rowData)
	return rowData.itemID or (rowData.itemKey and rowData.itemKey.itemID)
end

local function ShowVendorProfit(cell)
	local profit = cell.foreverPlusVendorProfit
	if not profit then
		return
	end
	GameTooltip:SetOwner(cell, "ANCHOR_RIGHT")
	GameTooltip:AddLine(L.AUCTION_VENDOR_PROFIT:format(GetMoneyString(profit.unit, true)),
		GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b, true)
	if profit.total then
		GameTooltip:AddLine(L.AUCTION_VENDOR_PROFIT_TOTAL:format(profit.quantity, GetMoneyString(profit.total, true)),
			GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b, true)
	end
	GameTooltip:Show()
end

local function SetCellProfit(cell, itemID, unitPrice, quantity, totalPrice)
	cell.foreverPlusVendorProfit = nil
	if not Auction.db.vendorProfit or not itemID or not unitPrice then
		return
	end
	local vendor = VendorPrice(itemID)
	if not vendor or vendor <= unitPrice then
		return
	end
	if not profitHooks[cell] then
		cell:HookScript("OnEnter", ns.Measured("Auction: vendor profit tooltip", ShowVendorProfit))
		cell:HookScript("OnLeave", function(self)
			if GameTooltip:GetOwner() == self then
				GameTooltip_Hide()
			end
		end)
		profitHooks[cell] = true
	end
	local perItem = vendor - unitPrice
	quantity = ns.Number(quantity, 1)
	quantity = quantity > 1 and floor(quantity) or nil
	local total
	if quantity then
		if type(totalPrice) == "number" and totalPrice > 0 then
			total = vendor * quantity - totalPrice
		else
			total = perItem * quantity
		end
		if total <= 0 then
			total = nil
		end
	end
	cell.foreverPlusVendorProfit = {
		unit = perItem,
		quantity = quantity,
		total = total,
	}
end

-- Link of the item a result row shows: the auction's own link, else the sample link of its item key.
-- Nothing for pets and other rows that are no item.
function Auction.RowLink(rowData, itemKey)
	local link = rowData and rowData.itemLink
	if not link and itemKey and C_AuctionHouse and C_AuctionHouse.GetItemKeySampleLink then
		link = C_AuctionHouse.GetItemKeySampleLink(itemKey)
	end
	if type(link) == "string" and not ns.Secret(link) and link:find("item:", 1, true) then
		return link
	end
end

-- The equipment comparison arrow beside the icon in the browse list.
local itemArrows = setmetatable({}, { __mode = "k" })
-- With the list sorted by rating: the gain over what is worn at the right end of the name cell.
local gainLabels = setmetatable({}, { __mode = "k" })

-- The buy list rated against what is worn: "Upgrades" (the biggest gain first) or "Value" (the most gain per gold
-- first). Both show only items better than what is worn; they exclude each other.
local function Rated()
	return (Auction.db.scoreSort or Auction.db.scoreValueSort) and ns.ItemLinkRating ~= nil
end

-- The label text (with the gain per gold when that sorts) and whether it is a gain; nil for no rated equipment.
function Auction.GainText(gain, perGold, percent)
	if type(gain) ~= "number" then
		return nil
	end
	local text = ns.FormatItemRatingGain(gain, percent)
	if perGold and Auction.db.scoreValueSort then
		local digits = perGold >= 10 and "%.0f" or perGold >= 0.1 and "%.1f" or "%.2f"
		text = text .. " · " .. L.AUCTION_PER_GOLD:format(digits:format(perGold))
	end
	return text, gain > 0.01
end

local function AnchorCellText(cell, label)
	if not (cell.Text and cell.Text.SetPoint) then
		return
	end
	if label and label:IsShown() then
		cell.Text:SetPoint("RIGHT", label, "LEFT", -6, 0)
	elseif cell.ExtraInfo and cell.ExtraInfo.IsShown and cell.ExtraInfo:IsShown() then
		cell.Text:SetPoint("RIGHT", cell.ExtraInfo, "LEFT", 0, 0)
	else
		cell.Text:SetPoint("RIGHT", cell, "RIGHT", 1, 0)
	end
end

local function UpdateGainLabel(cell)
	local gain, perGold, percent
	if not cell.Prefix and Rated() then
		gain, perGold, percent = P.RowGain(cell.rowData)
	end
	local text, better = Auction.GainText(gain, perGold, percent)
	local label = gainLabels[cell]
	if not label and text then
		label = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		label:SetPoint("RIGHT", cell, "RIGHT", -4, 0)
		gainLabels[cell] = label
	end
	if not label then
		return
	end
	label:SetText(text or "")
	if better then
		label:SetTextColor(GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b)
	else
		label:SetTextColor(GRAY_FONT_COLOR.r, GRAY_FONT_COLOR.g, GRAY_FONT_COLOR.b)
	end
	-- keep the rating visible and let long item names truncate before it (same anchor pattern as Blizzard's ExtraInfo)
	label:SetShown(text ~= nil)
	AnchorCellText(cell, label)
end

local function OnItemCell(cell, itemKey)
	if Auction.UntrackPendingRecipeCell then
		Auction.UntrackPendingRecipeCell(cell)
	end
	local state = false
	-- Not in the list of one's own auctions (its cells have a prefix).
	if not cell.Prefix and cell.Icon and cell.Icon:IsShown() and ns.ItemLinkUpgradeState then
		local link = Auction.RowLink(cell.rowData, itemKey)
		state = link and ns.ItemLinkUpgradeState(link) or false
		if not state and Auction.RecipeUpgradeState then
			local recipeState, _, missingID = Auction.RecipeUpgradeState(cell.rowData, itemKey, link)
			if recipeState then
				state = recipeState
			elseif missingID and Auction.TrackPendingRecipeCell then
				Auction.TrackPendingRecipeCell(cell, itemKey, missingID)
			end
		end
	end
	local arrow = itemArrows[cell]
	if not arrow and state then
		arrow = cell:CreateTexture(nil, "OVERLAY", nil, 7)
		arrow:SetAtlas("bags-greenarrow")
		-- beside the icon, where it can be bigger than on it
		arrow:SetSize(12, 12)
		arrow:SetPoint("RIGHT", cell.Icon, "LEFT", -1, 0)
		itemArrows[cell] = arrow
	end
	if arrow then
		ns.SetItemComparisonArrow(arrow, state)
	end
	UpdateGainLabel(cell)
end

local function OnItemCellCleared(cell)
	if Auction.UntrackPendingRecipeCell then
		Auction.UntrackPendingRecipeCell(cell)
	end
	if itemArrows[cell] then
		itemArrows[cell]:Hide()
	end
	local label = gainLabels[cell]
	if label then
		label:Hide()
		AnchorCellText(cell, label)
	end
end

local function OnItemCellTruncated(cell)
	local label = gainLabels[cell]
	if label and label:IsShown() then
		AnchorCellText(cell, label)
	end
end

local function OnUnitPriceCell(cell, rowData)
	local itemID = rowData and ItemIDOf(rowData)
	local show = Auction.db.vendorWarning and rowData and IsBelowVendor(itemID, rowData.unitPrice)
	SetCellWarning(cell, show and true or false)
	SetCellProfit(cell, itemID, rowData and rowData.unitPrice, rowData and rowData.quantity)
end

local function OnMinPriceCell(cell, rowData)
	local itemID = rowData and ItemIDOf(rowData)
	local available = rowData and rowData.totalQuantity ~= 0
	local show = Auction.db.vendorWarning and available and IsBelowVendor(itemID, rowData.minPrice)
	SetCellWarning(cell, show and true or false)
	SetCellProfit(cell, itemID, available and rowData.minPrice or nil)
end

local function OnBuyoutCell(cell, rowData)
	local show = false
	if rowData and rowData.buyoutAmount and not rowData.isVirtualEntry then
		local quantity = rowData.quantity and rowData.quantity > 0 and rowData.quantity or 1
		local unitPrice = floor(rowData.buyoutAmount / quantity)
		local itemID = ItemIDOf(rowData)
		show = Auction.db.vendorWarning and IsBelowVendor(itemID, unitPrice)
		SetCellProfit(cell, itemID, unitPrice, quantity, rowData.buyoutAmount)
	else
		SetCellProfit(cell, rowData and ItemIDOf(rowData), nil)
	end
	SetCellWarning(cell, show and true or false)
end

-- For the Auction*.lua files loaded after this one.
P.ItemIDOf = ItemIDOf
P.NetAuctionPrice = NetAuctionPrice
P.OnBuyoutCell = OnBuyoutCell
P.OnItemCell = OnItemCell
P.OnItemCellCleared = OnItemCellCleared
P.OnItemCellTruncated = OnItemCellTruncated
P.OnMinPriceCell = OnMinPriceCell
P.OnUnitPriceCell = OnUnitPriceCell
P.Rated = Rated
P.VendorPrice = VendorPrice
