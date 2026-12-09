-- Auction house: 7-/30-day compact price corridor, Shift-gated trend tooltip,
-- and crafting cost vs. auction sale value & profit margin (Profession window + Workshop).
local _, ns = ...
local L = ns.L
local Auction = ns:GetModule("Auction")

local DAY_SECONDS = 86400
local MAX_HISTORY_DAYS = 30
local SHORT_WINDOW_DAYS = 7
local TREND_THRESHOLD = 0.05
local AUCTION_HOUSE_CUT = 0.05

local function IsSecretData(value)
	return ns.Secret(value) or (type(value) == "table" and issecrettable and issecrettable(value))
end

local function PlainTable(value)
	return type(value) == "table" and not IsSecretData(value)
end

local function PlainText(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then
		return value
	end
end

local function FiniteNumber(value)
	value = ns.Number(value)
	if value and value < math.huge and value > -math.huge and value == value then
		return value
	end
end

local function PositiveNumber(value)
	value = ns.Number(value)
	if value and value > 0 and value < math.huge then
		return value
	end
end

local function PositiveInteger(value)
	value = ns.Number(value)
	if value and value > 0 and value < math.huge and value == floor(value) then
		return value
	end
end

local function SignedRound(value)
	return value >= 0 and floor(value + 0.5) or -floor(-value + 0.5)
end

local function Money(copper)
	return GetMoneyString(math.max(0, floor(copper + 0.5)), true)
end

local function SignedMoney(copper)
	copper = SignedRound(copper)
	return (copper >= 0 and "+" or "−") .. Money(math.abs(copper))
end

local function ColorText(color, text)
	return ("|cff%s%s|r"):format(color, text)
end

local COLOR_GREEN = "33ff33"
local COLOR_RED = "ff4d4d"
local COLOR_GOLD = "ffd100"
local COLOR_GRAY = "cccccc"

---------------------------------------------------------------------------
-- Compact daily snapshot storage (capped at 30 days, one string per item)
-- Format: "<baseDay>;<dayOffset>:<price>,<dayOffset>:<price>,..."
---------------------------------------------------------------------------
function Auction.ParsePriceHistory(entry)
	local points = {}
	if not PlainTable(entry) then
		return points
	end
	local encoded = entry[3]
	if type(encoded) == "string" and not ns.Secret(encoded) and encoded ~= "" then
		local baseStr, rest = encoded:match("^(%-?%d+);(.*)$")
		local base = tonumber(baseStr)
		if base and rest then
			for offStr, priceStr in rest:gmatch("(%d+):(%d+)") do
				local off, price = tonumber(offStr), tonumber(priceStr)
				if off and price and price > 0 then
					points[#points + 1] = { day = base + off, price = price }
				end
			end
			if #points > 0 then
				return points
			end
		end
	end
	local price = PositiveNumber(entry[1])
	local when = FiniteNumber(entry[2])
	if price and when then
		points[1] = { day = floor(when / DAY_SECONDS), price = math.max(1, floor(price + 0.5)) }
	end
	return points
end

local function SerializeHistory(points)
	if #points == 0 then
		return nil
	end
	local base = points[1].day
	local parts = {}
	for i = 1, #points do
		parts[i] = ("%d:%d"):format(points[i].day - base, points[i].price)
	end
	return base .. ";" .. table.concat(parts, ",")
end

function Auction.UpdatePriceHistory(entry, price, now, legacyPrice, legacyTime)
	price = PositiveNumber(price)
	now = FiniteNumber(now)
	if not (PlainTable(entry) and price and now) then
		return
	end
	local day = floor(now / DAY_SECONDS)
	local rounded = math.max(1, floor(price + 0.5))
	local points
	if type(entry[3]) == "string" and not ns.Secret(entry[3]) and entry[3] ~= "" then
		points = Auction.ParsePriceHistory(entry)
	else
		points = {}
		local oldPrice = PositiveNumber(legacyPrice)
		local oldTime = FiniteNumber(legacyTime)
		if oldPrice and oldTime then
			points[1] = { day = floor(oldTime / DAY_SECONDS), price = math.max(1, floor(oldPrice + 0.5)) }
		end
	end
	local updated = false
	local newest = day
	for i = 1, #points do
		if points[i].day > newest then
			newest = points[i].day
		end
		if points[i].day == day then
			points[i].price = rounded
			updated = true
		end
	end
	if not updated then
		points[#points + 1] = { day = day, price = rounded }
	end
	local cutoff = newest - (MAX_HISTORY_DAYS - 1)
	local kept = {}
	local sorted = true
	for i = 1, #points do
		local pt = points[i]
		if pt.day >= cutoff and pt.day <= newest then
			if #kept > 0 and pt.day < kept[#kept].day then
				sorted = false
			end
			kept[#kept + 1] = pt
		end
	end
	if not sorted then
		table.sort(kept, function(a, b) return a.day < b.day end)
	end
	entry[3] = SerializeHistory(kept)
end

-- Drops expired 30-day history strings without touching last-seen price/timestamp.
function Auction.PrunePriceHistory(store, now)
	if not PlainTable(store) then
		return 0
	end
	now = FiniteNumber(now) or time()
	local cutoff = floor(now / DAY_SECONDS) - (MAX_HISTORY_DAYS - 1)
	local pruned = 0
	for _, entry in pairs(store) do
		if PlainTable(entry) and type(entry[3]) == "string" and not ns.Secret(entry[3]) then
			local when = FiniteNumber(entry[2])
			if when and floor(when / DAY_SECONDS) < cutoff then
				entry[3] = nil
				pruned = pruned + 1
			end
		end
	end
	return pruned
end

---------------------------------------------------------------------------
-- 7-/30-day price corridor (min, median) and trend arrow
---------------------------------------------------------------------------
local function MedianOf(sorted)
	local n = #sorted
	if n == 0 then
		return nil
	end
	if n % 2 == 1 then
		return sorted[(n + 1) / 2]
	end
	return floor((sorted[n / 2] + sorted[n / 2 + 1]) / 2 + 0.5)
end

local function WindowStats(points)
	local n = #points
	if n == 0 then
		return nil
	end
	local prices = {}
	for i = 1, n do
		prices[i] = points[i].price
	end
	table.sort(prices)
	return {
		min = prices[1],
		median = MedianOf(prices),
		max = prices[n],
		count = n,
	}
end

function Auction.PriceCorridor(entry, now)
	if not PlainTable(entry) then
		return nil
	end
	now = FiniteNumber(now) or time()
	local today = floor(now / DAY_SECONDS)
	local cutoff30 = today - (MAX_HISTORY_DAYS - 1)
	local cutoff7 = today - (SHORT_WINDOW_DAYS - 1)
	local points = Auction.ParsePriceHistory(entry)
	local in30, in7, older = {}, {}, {}
	for i = 1, #points do
		local pt = points[i]
		if pt.day >= cutoff30 and pt.day <= today then
			in30[#in30 + 1] = pt
			if pt.day >= cutoff7 then
				in7[#in7 + 1] = pt
			else
				older[#older + 1] = pt
			end
		end
	end
	if #in30 == 0 then
		return nil
	end
	local d30 = WindowStats(in30)
	local d7 = #in7 > 0 and WindowStats(in7) or nil
	local trend, deltaPct
	if #in30 >= 2 then
		local recent, baseline
		if #in7 >= 1 and #older >= 1 then
			recent = d7.median
			baseline = WindowStats(older).median
		else
			local mid = floor(#in30 / 2)
			local olderHalf, newerHalf = {}, {}
			for i = 1, mid do
				olderHalf[i] = in30[i]
			end
			for i = mid + 1, #in30 do
				newerHalf[#newerHalf + 1] = in30[i]
			end
			baseline = WindowStats(olderHalf).median
			recent = WindowStats(newerHalf).median
		end
		if baseline and baseline > 0 then
			local delta = (recent - baseline) / baseline
			deltaPct = SignedRound(delta * 100)
			if delta >= TREND_THRESHOLD then
				trend = "up"
			elseif delta <= -TREND_THRESHOLD then
				trend = "down"
			else
				trend = "flat"
			end
		end
	end
	return {
		d7 = d7,
		d30 = d30,
		trend = trend,
		deltaPct = deltaPct,
	}
end

function Auction.TrendArrowText(trend, deltaPct)
	if trend == "up" then
		return ColorText(COLOR_GREEN, L.AUCTION_TREND_UP:format(math.abs(deltaPct or 0)))
	elseif trend == "down" then
		return ColorText(COLOR_RED, L.AUCTION_TREND_DOWN:format(math.abs(deltaPct or 0)))
	elseif trend == "flat" then
		return ColorText(COLOR_GRAY, L.AUCTION_TREND_FLAT)
	end
end

function Auction.TrendTooltipLines(itemID, now)
	itemID = PositiveInteger(itemID)
	local store = ns.db and ns.db.auctionPrices
	if not (itemID and PlainTable(store)) then
		return nil
	end
	local stats = Auction.PriceCorridor(store[itemID], now)
	if not (stats and stats.d30 and stats.d30.count >= 2) then
		return nil
	end
	local arrow = Auction.TrendArrowText(stats.trend, stats.deltaPct)
	local lines = {}
	if stats.d7 then
		local c7 = L.AUCTION_TREND_CORRIDOR:format(Money(stats.d7.min), Money(stats.d7.median))
		lines[1] = { left = L.AUCTION_TREND_7D, right = arrow and (c7 .. " · " .. arrow) or c7 }
		if stats.d30.count > stats.d7.count then
			local c30 = L.AUCTION_TREND_CORRIDOR:format(Money(stats.d30.min), Money(stats.d30.median))
			lines[2] = { left = L.AUCTION_CORRIDOR_30D, right = c30 }
		end
	else
		local c30 = L.AUCTION_TREND_CORRIDOR:format(Money(stats.d30.min), Money(stats.d30.median))
		lines[1] = { left = L.AUCTION_TREND_30D, right = arrow and (c30 .. " · " .. arrow) or c30 }
	end
	return lines, stats
end

-- Compact multi-line corridor text for the AH sell and buy detail panels (Shift-only).
function Auction.TrendPanelText(itemID, now)
	if not (Auction.db and Auction.db.priceTrend) or not IsShiftKeyDown() then
		return nil
	end
	local lines = Auction.TrendTooltipLines(itemID, now or time())
	if not lines then
		return nil
	end
	local out = {}
	for i = 1, #lines do
		out[i] = ColorText("ffd200", lines[i].left .. ":") .. " " .. lines[i].right
	end
	return table.concat(out, "\n")
end

---------------------------------------------------------------------------
-- Shift-gated item tooltip trend display (mirrors TooltipRecipeUsage)
---------------------------------------------------------------------------
local function ReadableParent(frame)
	if not ns.Secret(frame) and frame and not frame:IsForbidden() and frame.GetParent then
		local parent = frame:GetParent()
		if not ns.Secret(parent) and parent and not parent:IsForbidden() then
			return parent
		end
	end
end

local function SupportsTrendTooltip(tooltip)
	if ns.IsShoppingTooltip and ns.IsShoppingTooltip(tooltip) then
		return false
	end
	if tooltip == GameTooltip then
		local owner = tooltip.GetOwner and tooltip:GetOwner()
		local slot = ReadableParent(owner)
		local form = ReadableParent(ReadableParent(slot))
		return not form or form.enchantSlot ~= slot
	end
	return tooltip == ItemRefTooltip
end

function Auction.IsPriceTrendTooltip(tooltip, ignoreOption)
	if not ignoreOption and not (Auction.db and Auction.db.priceTrend) then
		return false
	end
	if not (tooltip and tooltip.IsShown and tooltip:IsShown() and not tooltip:IsForbidden() and SupportsTrendTooltip(tooltip)) then
		return false
	end
	local data = tooltip.GetPrimaryTooltipData and tooltip:GetPrimaryTooltipData()
	if not PlainTable(data) then
		return false
	end
	local itemType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
	if itemType ~= nil and ns.Number(data.type) ~= itemType then
		return false
	end
	local itemID = PositiveInteger(data.id)
	if not itemID then
		return false
	end
	local store = ns.db and ns.db.auctionPrices
	local stats = PlainTable(store) and Auction.PriceCorridor(store[itemID], time())
	return stats ~= nil and stats.d30 ~= nil and stats.d30.count >= 2
end

function Auction.TrendSectionLines(tooltip, data, now)
	if not (Auction.db and Auction.db.priceTrend) or not IsShiftKeyDown() or not PlainTable(data) then
		return
	end
	if tooltip then
		if tooltip:IsForbidden() or not SupportsTrendTooltip(tooltip) then
			return
		end
		if tooltip.GetPrimaryTooltipData then
			local primary = tooltip:GetPrimaryTooltipData()
			if primary ~= nil and (IsSecretData(primary) or primary ~= data) then
				return
			end
		end
	end
	local itemID = PositiveInteger(data.id)
	return itemID and Auction.TrendTooltipLines(itemID, now or time()) or nil
end

function Auction.AddTrendTooltip(tooltip, data)
	if not tooltip then
		return
	end
	local lines = Auction.TrendSectionLines(tooltip, data, time())
	if not lines then
		return
	end
	local gold = NORMAL_FONT_COLOR
	local r, g, b = gold and gold.r or 1, gold and gold.g or 0.82, gold and gold.b or 0
	for i = 1, #lines do
		tooltip:AddDoubleLine(lines[i].left, lines[i].right, r, g, b, 1, 1, 1)
	end
end

---------------------------------------------------------------------------
-- Craft cost vs. AH sale value and profit margin (shared by Professions + Workshop)
---------------------------------------------------------------------------
function Auction.EvaluateCraft(ingredients, outputItemID, yield, crafts, extraMissing)
	yield = PositiveInteger(yield) or 1
	crafts = PositiveInteger(crafts) or 1
	outputItemID = PositiveInteger(outputItemID)
	extraMissing = PositiveInteger(extraMissing) or 0
	local outputCount = yield * crafts
	local ids = {}
	if PlainTable(ingredients) then
		for id, qty in pairs(ingredients) do
			local itemID = PositiveInteger(id)
			local perCraft = PositiveNumber(qty)
			if itemID and perCraft then
				ids[#ids + 1] = itemID
			end
		end
	end
	table.sort(ids)
	local rawCost, pricedReagents, missingReagents = 0, 0, extraMissing
	local details = {}
	for i = 1, #ids do
		local id = ids[i]
		local qty = ingredients[id] * crafts
		local unit = PositiveNumber(Auction.ReagentPrice(id))
		if unit then
			local total = unit * qty
			rawCost = rawCost + total
			pricedReagents = pricedReagents + 1
			details[#details + 1] = { id = id, quantity = qty, unitPrice = unit, totalCost = floor(total + 0.5) }
		else
			missingReagents = missingReagents + 1
			details[#details + 1] = { id = id, quantity = qty, unitPrice = nil, totalCost = nil }
		end
	end
	local materialCost = pricedReagents > 0 and floor(rawCost + 0.5) or nil
	local costComplete = missingReagents == 0 and pricedReagents > 0

	local store = ns.db and ns.db.auctionPrices
	local outEntry = outputItemID and PlainTable(store) and store[outputItemID]
	local ahUnit = PlainTable(outEntry) and PositiveNumber(outEntry[1]) or nil
	local ahTime = PlainTable(outEntry) and ns.Number(outEntry[2]) or nil
	local ahGross = ahUnit and floor(ahUnit * outputCount + 0.5) or nil
	local ahNet = ahGross and ahGross > 0 and (ahGross - floor(ahGross * AUCTION_HOUSE_CUT)) or nil
	local profit = (costComplete and ahNet and materialCost) and (ahNet - materialCost) or nil
	local marginPct = (profit and materialCost and materialCost > 0) and SignedRound(profit / materialCost * 100) or nil
	return {
		crafts = crafts,
		outputItemID = outputItemID,
		outputCount = outputCount,
		materialCost = materialCost,
		costComplete = costComplete,
		pricedReagents = pricedReagents,
		missingReagents = missingReagents,
		reagentDetails = details,
		ahUnitPrice = ahUnit,
		ahTime = ahTime,
		ahGross = ahGross,
		ahNet = ahNet,
		ahComplete = ahNet ~= nil,
		missingOutputs = ahNet and 0 or 1,
		profit = profit,
		marginPct = marginPct,
		hasAnyData = pricedReagents > 0 or ahGross ~= nil,
	}
end

function Auction.EvaluateWorkshop(recipes, materials)
	local rawCost, pricedReagents, missingReagents = 0, 0, 0
	local totalGross, totalNet, pricedOutputs, missingOutputs = 0, 0, 0, 0
	local missingReagentIDs = {}
	if PlainTable(recipes) then
		for _, recipe in pairs(recipes) do
			if PlainTable(recipe) then
				local yield = PositiveInteger(recipe.yield) or 1
				local qty = PositiveInteger(recipe.quantity) or 1
				local crafts = math.ceil(qty / yield)
				local eval = Auction.EvaluateCraft(recipe.ingredients, recipe.outputItemID, yield, crafts)
				if eval.materialCost then
					rawCost = rawCost + eval.materialCost
				end
				pricedReagents = pricedReagents + eval.pricedReagents
				for _, det in ipairs(eval.reagentDetails) do
					if not det.unitPrice and not missingReagentIDs[det.id] then
						missingReagentIDs[det.id] = true
						missingReagents = missingReagents + 1
					end
				end
				if eval.ahGross and eval.ahNet then
					totalGross = totalGross + eval.ahGross
					totalNet = totalNet + eval.ahNet
					pricedOutputs = pricedOutputs + 1
				else
					missingOutputs = missingOutputs + 1
				end
			end
		end
	end
	local missingBuyRaw, missingBuyPriced, missingBuyUnknown = 0, 0, 0
	if PlainTable(materials) then
		for _, mat in ipairs(materials) do
			local missing = PlainTable(mat) and PositiveNumber(mat.missing)
			local id = PlainTable(mat) and PositiveInteger(mat.id)
			if missing and id then
				local unit = PositiveNumber(Auction.ReagentPrice(id))
				if unit then
					missingBuyRaw = missingBuyRaw + unit * missing
					missingBuyPriced = missingBuyPriced + 1
				else
					missingBuyUnknown = missingBuyUnknown + 1
				end
			end
		end
	end
	local materialCost = pricedReagents > 0 and floor(rawCost + 0.5) or nil
	local costComplete = missingReagents == 0 and pricedReagents > 0
	local ahGross = pricedOutputs > 0 and totalGross or nil
	local ahNet = pricedOutputs > 0 and totalNet or nil
	local ahComplete = missingOutputs == 0 and pricedOutputs > 0
	local profit = (costComplete and ahComplete and ahNet and materialCost) and (ahNet - materialCost) or nil
	local marginPct = (profit and materialCost and materialCost > 0) and SignedRound(profit / materialCost * 100) or nil
	return {
		isWorkshop = true,
		materialCost = materialCost,
		costComplete = costComplete,
		pricedReagents = pricedReagents,
		missingReagents = missingReagents,
		missingBuyCost = missingBuyPriced > 0 and floor(missingBuyRaw + 0.5) or nil,
		missingBuyComplete = missingBuyUnknown == 0 and missingBuyPriced > 0,
		ahGross = ahGross,
		ahNet = ahNet,
		ahComplete = ahComplete,
		missingOutputs = missingOutputs,
		profit = profit,
		marginPct = marginPct,
		hasAnyData = pricedReagents > 0 or pricedOutputs > 0,
	}
end

local function ProfitColor(profit)
	if profit > 0 then
		return COLOR_GREEN
	elseif profit < 0 then
		return COLOR_RED
	end
	return COLOR_GOLD
end

function Auction.FormatShortProfit(eval)
	if not (PlainTable(eval) and eval.profit ~= nil) then
		return nil
	end
	return ColorText(ProfitColor(eval.profit), SignedMoney(eval.profit))
end

function Auction.FormatCraftSummary(eval)
	if not (PlainTable(eval) and eval.hasAnyData) then
		return nil
	end
	local matText
	if eval.materialCost then
		matText = (eval.costComplete and "" or "~") .. Money(eval.materialCost)
	else
		matText = L.AUCTION_PROFIT_UNKNOWN
	end
	local ahText
	if eval.ahGross then
		ahText = (eval.ahComplete and "" or "~") .. Money(eval.ahGross)
	else
		ahText = L.AUCTION_PROFIT_UNKNOWN
	end
	local parts = {
		L.AUCTION_PROFIT_MATERIAL:format(matText),
		L.AUCTION_PROFIT_AH:format(ahText),
	}
	if eval.profit ~= nil then
		local amount = SignedMoney(eval.profit)
		if eval.marginPct ~= nil then
			local sign = eval.marginPct >= 0 and "+" or "−"
			amount = L.AUCTION_PROFIT_MARGIN_PCT:format(amount, sign, math.abs(eval.marginPct))
		end
		local fmt = eval.profit < 0 and L.AUCTION_PROFIT_LOSS or L.AUCTION_PROFIT_GAIN
		parts[#parts + 1] = ColorText(ProfitColor(eval.profit), fmt:format(amount))
	end
	return table.concat(parts, "  ·  ")
end

local function ItemNameFor(itemID)
	local name = C_Item and C_Item.GetItemInfo and PlainText((C_Item.GetItemInfo(itemID)))
	return name or L.WORKSHOP_ITEM:format(itemID)
end

function Auction.ShowCraftProfitTooltip(owner, title, eval, anchor)
	if not (owner and PlainTable(eval) and eval.hasAnyData) then
		return
	end
	GameTooltip:SetOwner(owner, anchor or "ANCHOR_TOP")
	local gold = NORMAL_FONT_COLOR
	local gr, gg, gb = gold and gold.r or 1, gold and gold.g or 0.82, gold and gold.b or 0
	GameTooltip:AddLine(title or L.AUCTION_PROFIT_TOOLTIP_TITLE, 1, 1, 1, true)
	if eval.materialCost then
		local label = eval.costComplete and L.AUCTION_PROFIT_TOOLTIP_MATERIAL or L.AUCTION_PROFIT_TOOLTIP_MATERIAL_PARTIAL
		local value = (eval.costComplete and "" or "~") .. Money(eval.materialCost)
		GameTooltip:AddDoubleLine(label, value, gr, gg, gb, 1, 1, 1)
	else
		GameTooltip:AddDoubleLine(L.AUCTION_PROFIT_TOOLTIP_MATERIAL, L.AUCTION_PROFIT_TOOLTIP_NO_PRICE, gr, gg, gb, 0.7, 0.7, 0.7)
	end
	if PlainTable(eval.reagentDetails) then
		for _, det in ipairs(eval.reagentDetails) do
			local left = L.AUCTION_PROFIT_TOOLTIP_REAGENT_LINE:format(det.quantity, ItemNameFor(det.id))
			if det.totalCost then
				GameTooltip:AddDoubleLine(left, Money(det.totalCost), 0.85, 0.85, 0.85, 1, 1, 1, true, 8)
			else
				GameTooltip:AddDoubleLine(left, L.AUCTION_PROFIT_TOOLTIP_NO_PRICE, 0.85, 0.85, 0.85, 0.65, 0.65, 0.65, true, 8)
			end
		end
	end
	if eval.missingBuyCost then
		local value = (eval.missingBuyComplete and "" or "~") .. Money(eval.missingBuyCost)
		GameTooltip:AddDoubleLine(L.AUCTION_PROFIT_TOOLTIP_MISSING_SHOP, value, gr, gg, gb, 1, 1, 1)
	end
	if eval.ahGross or eval.outputItemID then GameTooltip_AddBlankLineToTooltip(GameTooltip) end
	if eval.ahGross then
		local prefix = eval.ahComplete and "" or "~"
		GameTooltip:AddDoubleLine(L.AUCTION_PROFIT_TOOLTIP_AH_GROSS, prefix .. Money(eval.ahGross), gr, gg, gb, 1, 1, 1)
		if eval.ahNet then
			GameTooltip:AddDoubleLine(L.AUCTION_PROFIT_TOOLTIP_AH_NET, prefix .. Money(eval.ahNet), gr, gg, gb, 1, 1, 1)
		end
	elseif eval.outputItemID then
		GameTooltip:AddDoubleLine(L.AUCTION_PROFIT_TOOLTIP_AH_GROSS, L.AUCTION_PROFIT_TOOLTIP_NO_PRICE, gr, gg, gb, 0.7, 0.7, 0.7)
	end
	if eval.profit ~= nil then
		local amount = SignedMoney(eval.profit)
		if eval.marginPct ~= nil then
			local sign = eval.marginPct >= 0 and "+" or "−"
			amount = L.AUCTION_PROFIT_MARGIN_PCT:format(amount, sign, math.abs(eval.marginPct))
		end
		local pr, pg, pb = 1, 0.82, 0
		if eval.profit > 0 then
			pr, pg, pb = 0.2, 1, 0.2
		elseif eval.profit < 0 then
			pr, pg, pb = 1, 0.3, 0.3
		end
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip:AddDoubleLine(L.AUCTION_PROFIT_TOOLTIP_PROFIT, amount, gr, gg, gb, pr, pg, pb, true)
	end
	if eval.outputItemID and Auction.db and Auction.db.priceTrend then
		local trendLines = Auction.TrendTooltipLines(eval.outputItemID, time())
		if trendLines then
			GameTooltip_AddBlankLineToTooltip(GameTooltip)
			for i = 1, #trendLines do
				GameTooltip:AddDoubleLine(trendLines[i].left, trendLines[i].right, gr, gg, gb, 1, 1, 1)
			end
		end
	end
	if eval.missingReagents and eval.missingReagents > 0 and (eval.isWorkshop or not PlainTable(eval.reagentDetails)) then
		GameTooltip:AddLine(L.AUCTION_PROFIT_TOOLTIP_MISSING_REAGENTS:format(eval.missingReagents), 0.7, 0.7, 0.7, true)
	end
	if eval.isWorkshop and eval.missingOutputs and eval.missingOutputs > 0 then
		GameTooltip:AddLine(L.AUCTION_PROFIT_TOOLTIP_MISSING_OUTPUTS:format(eval.missingOutputs), 0.7, 0.7, 0.7, true)
	end
	GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Profession window: material cost vs. AH sale value & profit margin
---------------------------------------------------------------------------
local profBar, profForm, profPage

local function ReadSlotIngredient(ingredients, slot, index, transaction)
	local reagents = slot.reagents
	if not PlainTable(reagents) then
		return false
	end
	local variables = PlainTable(slot.variableQuantities) and slot.variableQuantities
	local hasVariables = variables and #variables > 0
	local remaining = PositiveInteger(slot.quantityRequired)
	local allowed = {}
	local choice
	local bestPrice
	for _, reagent in ipairs(reagents) do
		local id = PlainTable(reagent) and PositiveInteger(reagent.itemID)
		if id then
			allowed[id] = true
			local p = PositiveNumber(Auction.ReagentPrice(id))
			if not choice or (p and (not bestPrice or p < bestPrice)) then
				choice = id
				bestPrice = p
			end
		end
	end
	local source = #reagents > 1 and transaction and transaction.GetReagentSlotSchematic and transaction:GetReagentSlotSchematic(index)
	if PlainTable(source) and ns.Number(source.slotIndex) == ns.Number(slot.slotIndex)
		and ns.Number(source.dataSlotIndex) == ns.Number(slot.dataSlotIndex) and transaction.EnumerateAllocations then
		for _, allocation in transaction:EnumerateAllocations(index) do
			local reg = allocation and allocation.GetReagent and allocation:GetReagent()
			local id = PlainTable(reg) and PositiveInteger(reg.itemID)
			local allocated = allocation and allocation.GetQuantity and PositiveInteger(allocation:GetQuantity())
			if id and allowed[id] and allocated then
				choice = id
				if hasVariables then
					break
				end
				if not remaining then
					return false
				end
				local used = math.min(remaining, allocated)
				ingredients[id] = (ingredients[id] or 0) + used
				remaining = remaining - used
				if remaining == 0 then
					return true
				end
			end
		end
	end
	if not choice then
		return false
	end
	if hasVariables then
		for _, variable in ipairs(variables) do
			if PlainTable(variable) and PlainTable(variable.reagent) and PositiveInteger(variable.reagent.itemID) == choice then
				remaining = PositiveInteger(variable.quantity)
				break
			end
		end
	end
	if not remaining then
		return false
	end
	ingredients[choice] = (ingredients[choice] or 0) + remaining
	return true
end

function Auction.ReadProfessionCraft(form)
	if not PlainTable(form) or ns.Secret(form.isRecraft) or form.isRecraft or ns.Secret(form.isInspection) or form.isInspection then
		return nil
	end
	local recipe = form.GetRecipeInfo and form:GetRecipeInfo()
	if not PlainTable(recipe) or ns.Secret(recipe.isGatheringRecipe) or recipe.isGatheringRecipe then
		return nil
	end
	local id = PositiveInteger(recipe.recipeID)
	if not id then
		return nil
	end
	local level = form.GetCurrentRecipeLevel and PositiveInteger(form:GetCurrentRecipeLevel())
	local schematic = form.recipeSchematic
	if level and C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic then
		schematic = C_TradeSkillUI.GetRecipeSchematic(id, false, level)
	end
	if not PlainTable(schematic) or PositiveInteger(schematic.recipeID) ~= id
		or not PlainTable(schematic.reagentSlotSchematics) or ns.Secret(schematic.isRecraft) or schematic.isRecraft then
		return nil
	end
	local rType = ns.Number(schematic.recipeType)
	local types = Enum and Enum.TradeskillRecipeType
	if types and rType ~= types.Item and rType ~= types.Enchant then
		return nil
	end
	local transaction = form.GetTransaction and form:GetTransaction()
	if not PlainTable(transaction) then
		transaction = nil
	end
	local ingredients, extraMissing = {}, 0
	for index, slot in ipairs(schematic.reagentSlotSchematics) do
		if not PlainTable(slot) or ns.Secret(slot.required) or ns.Secret(slot.hiddenInCraftingForm) then
			return nil
		end
		if slot.required and not slot.hiddenInCraftingForm and not ReadSlotIngredient(ingredients, slot, index, transaction) then
			extraMissing = extraMissing + 1
		end
	end
	local outputItemID = PositiveInteger(schematic.outputItemID)
	local yield = PositiveInteger(schematic.quantityMin) or 1
	local name = PlainText(recipe.name) or PlainText(schematic.name)
	return {
		name = name,
		outputItemID = outputItemID,
		yield = yield,
		ingredients = ingredients,
		extraMissing = extraMissing,
	}
end

local function EnsureProfessionBar(form)
	if profBar and profBar:GetParent() == form then
		return profBar
	end
	local bar = CreateFrame("Frame", nil, form)
	bar:SetHeight(20)
	bar:EnableMouse(true)
	local text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	text:SetPoint("LEFT", bar, "LEFT", 0, 0)
	text:SetPoint("RIGHT", bar, "RIGHT", 0, 0)
	text:SetJustifyH("LEFT")
	text:SetWordWrap(false)
	bar.text = text
	bar:SetScript("OnEnter", ns.Measured("Auction: craft profit tooltip", function(self)
		if self.eval then
			Auction.ShowCraftProfitTooltip(self, self.title, self.eval, "ANCHOR_TOP")
		end
	end))
	bar:SetScript("OnLeave", ns.Measured("Auction: hide craft profit tooltip", function(self)
		if GameTooltip:IsOwned(self) then
			GameTooltip_Hide()
		end
	end))
	bar:SetScript("OnHide", ns.Measured("Auction: hide craft profit tooltip", function(self)
		if GameTooltip:IsOwned(self) then
			GameTooltip_Hide()
		end
	end))
	profBar = bar
	return bar
end

function Auction.RefreshProfessionProfit()
	if not profForm then
		return
	end
	local bar = profBar
	if not (Auction.db and Auction.db.craftProfit and profPage and profPage:IsVisible())
		or (Professions and Professions.InLocalCraftingMode and not Professions.InLocalCraftingMode())
		or (ProfessionsUtil and ProfessionsUtil.IsCraftingMinimized and ProfessionsUtil.IsCraftingMinimized()) then
		if bar then
			bar:Hide()
		end
		return
	end
	local craft = Auction.ReadProfessionCraft(profForm)
	local eval = craft and Auction.EvaluateCraft(craft.ingredients, craft.outputItemID, craft.yield, 1, craft.extraMissing)
	local summary = eval and Auction.FormatCraftSummary(eval)
	if not summary then
		if bar then
			bar.eval = nil
			bar:Hide()
		end
		return
	end
	bar = EnsureProfessionBar(profForm)
	local trackShown = profForm.TrackRecipeCheckbox and profForm.TrackRecipeCheckbox.IsShown and profForm.TrackRecipeCheckbox:IsShown()
	local bestShown = profForm.AllocateBestQualityCheckbox and profForm.AllocateBestQualityCheckbox.IsShown
		and profForm.AllocateBestQualityCheckbox:IsShown()
	local bottomY = (trackShown or bestShown) and 42 or 14
	bar:ClearAllPoints()
	bar:SetPoint("BOTTOMLEFT", profForm, "BOTTOMLEFT", 20, bottomY)
	bar:SetPoint("BOTTOMRIGHT", profForm, "BOTTOMRIGHT", -16, bottomY)
	bar.eval = eval
	bar.title = craft.name
	bar.text:SetText(summary)
	bar:Show()
	if GameTooltip:IsOwned(bar) then
		Auction.ShowCraftProfitTooltip(bar, bar.title, bar.eval, "ANCHOR_TOP")
	end
end

function Auction.HookProfessionProfit()
	local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
	local form = page and page.SchematicForm
	if not form or profForm == form then
		return
	end
	if profBar and profBar:GetParent() ~= form then
		profBar:Hide()
		profBar = nil
	end
	profPage, profForm = page, form
	local refresh = ns.Measured("Auction: profession profit", Auction.RefreshProfessionProfit)
	if form.Init then
		hooksecurefunc(form, "Init", refresh)
	end
	if form.RegisterCallback and ProfessionsRecipeSchematicFormMixin and ProfessionsRecipeSchematicFormMixin.Event
		and ProfessionsRecipeSchematicFormMixin.Event.AllocationsModified then
		form:RegisterCallback(ProfessionsRecipeSchematicFormMixin.Event.AllocationsModified, refresh, Auction)
	end
	if page.HookScript then
		page:HookScript("OnShow", refresh)
		page:HookScript("OnHide", ns.Measured("Auction: hide profession profit", function()
			if profBar then
				profBar:Hide()
			end
		end))
	end
	Auction.RefreshProfessionProfit()
end
