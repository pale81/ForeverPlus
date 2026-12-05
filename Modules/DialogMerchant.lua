-- Dialog: merchant and trainer lists.
local _, ns = ...
local L = ns.L
local Dialog = ns:GetModule("Dialog")
local Observations = ns:GetModule("Observations")
local P = ns.DialogPrivate
local NpcName = P.NpcName

---------------------------------------------------------------------------
-- Merchant: the wares as a list (scrolled with the mouse wheel); a click selects, "Buy" buys one.
-- Hides what cannot be used and what is known already when wanted; buy-back is a list of its own.
---------------------------------------------------------------------------
local merchantPicked = {}; P.merchantMode, P.merchantSaying = "wares", nil
P.merchantScrollReset = false -- the next drawing starts at the top of the list (new merchant, other list)
local REPAIR_GRACE = 2
local merchantQty = {} -- ware index -> how many "Buy" takes of it (counted with the mouse wheel over the row)
local knownWares = {} -- item link -> class of an already known item, or false

local function KnownWareClass(index, link)
	if type(link) ~= "string" or ns.Secret(link) then
		return nil
	end
	local cached = knownWares[link]
	if cached ~= nil then
		return cached
	end
	local classID = select(6, C_Item.GetItemInfoInstant(link))
	if not classID then
		return nil
	end
	if classID == Enum.ItemClass.Recipe or classID == Enum.ItemClass.Miscellaneous then
		local data = C_TooltipInfo and C_TooltipInfo.GetMerchantItem and C_TooltipInfo.GetMerchantItem(index)
		local lines = data and data.lines
		if not lines or #lines == 0 then
			return nil
		end
		for _, line in ipairs(lines) do
			local text = line.leftText
			if type(text) == "string" and not ns.Secret(text) and text == ITEM_SPELL_KNOWN then
				knownWares[link] = classID
				return classID
			end
		end
	end
	knownWares[link] = false
	return false
end

local function WareName(info, link, knownRecipe)
	local color = "ffffffff"
	local quality = link and select(3, C_Item.GetItemInfo(link))
	if quality and C_Item.GetItemQualityColor then
		local _, _, _, hex = C_Item.GetItemQualityColor(quality)
		color = hex or color
	end
	if knownRecipe then
		color = "ff9a9a9a"
	elseif info.isUsable == false then
		color = "ffff4040"
	end
	local text = ("|c%s%s|r"):format(color, info.name or "?")
	if (info.stackCount or 1) > 1 then
		text = text .. " x" .. info.stackCount
	end
	return text
end

-- The price of a ware in money: red when the player's money does not reach it.
function Dialog.PriceText(price, money)
	if (price or 0) <= 0 then
		return nil
	end
	local text = GetMoneyString(price, true)
	return price <= money and text or ("|cffff4040%s|r"):format(text)
end

-- A ware as two columns: the name (with pack size and what is left) and the price.
local function MerchantRowText(info, index, money, link, knownRecipe)
	local name = WareName(info, link, knownRecipe)
	if (info.numAvailable or -1) >= 0 then
		name = ("%s |cff9a9a9a(%s)|r"):format(name, L.DIALOG_MERCHANT_LEFT:format(info.numAvailable))
	end
	local coins = Dialog.PriceText(info.price, money)
	if info.hasExtendedCost then
		-- Special price (honor, currencies, items): the icons and amounts of the game's own cost list.
		local costs = {}
		for item = 1, GetMerchantItemCostInfo and GetMerchantItemCostInfo(index) or 0 do
			local texture, value = GetMerchantItemCostItem(index, item)
			if texture and value and value > 0 then
				costs[#costs + 1] = ("%d |T%s:14:14|t"):format(value, tostring(texture))
			end
		end
		costs[#costs + 1] = coins
		return name, #costs > 0 and table.concat(costs, " ") or L.DIALOG_MERCHANT_SPECIAL
	end
	return name, coins or ""
end

-- The wares in groups: each group under its heading ({ header = text }), the groups in the order the merchant first
-- lists them, the merchant's order kept inside a group. A single group stays without heading.
-- groupOf(entry) -> key, heading.
function Dialog.GroupWares(entries, groupOf)
	local order, members, headings = {}, {}, {}
	for _, entry in ipairs(entries) do
		local key, heading = groupOf(entry)
		if not members[key] then
			members[key] = {}
			order[#order + 1] = key
			headings[key] = heading
		end
		local list = members[key]
		list[#list + 1] = entry
	end
	if #order < 2 then
		return entries
	end
	local grouped = {}
	for _, key in ipairs(order) do
		grouped[#grouped + 1] = { header = headings[key] }
		for _, entry in ipairs(members[key]) do
			grouped[#grouped + 1] = entry
		end
	end
	return grouped
end

-- The group of a ware: the equipment slot (robe counts as chest), else the item class, else "other".
local SLOT_ALIAS = { INVTYPE_ROBE = "INVTYPE_CHEST", INVTYPE_RANGEDRIGHT = "INVTYPE_RANGED" }
local function WareGroup(entry)
	local link = entry.link
	if link then
		local _, _, _, equipLoc, _, classID = C_Item.GetItemInfoInstant(link)
		if type(equipLoc) == "string" and equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE" then
			equipLoc = SLOT_ALIAS[equipLoc] or equipLoc
			local slot = _G[equipLoc]
			if type(slot) == "string" and slot ~= "" then
				return equipLoc, slot
			end
		end
		local class = classID and C_Item.GetItemClassInfo and C_Item.GetItemClassInfo(classID)
		if type(class) == "string" and class ~= "" then
			return "class" .. classID, class
		end
	end
	return "other", L.DIALOG_MERCHANT_OTHER
end
-- From this many wares on (more than fit in the bubble at once) the list is grouped.
local GROUP_FROM = 9

-- What the merchant says: a random saying per visit, shown on the page of the wares or before it.
local function PickSaying()
	return L["DIALOG_MERCHANT_SAY" .. math.random(1, 8)]
end

local function MerchantEntries()
	local entries, hidden = {}, 0
	local hide = Dialog.db.merchantHide
	local npc = hide and Observations.NpcID(UnitGUID("npc"))
	local radar = npc and ns:GetModule("RecipeRadar")
	for index = 1, GetMerchantNumItems() or 0 do
		local info = C_MerchantFrame.GetItemInfo(index)
		if info and info.name then
			local link = GetMerchantItemLink and GetMerchantItemLink(index)
			local unusable = hide and info.isUsable == false
			if unusable and radar and type(link) == "string" and not ns.Secret(link) then
				local itemID = tonumber(link:match("item:(%d+)"))
				unusable = not radar:ShowsVendorRecipe(npc, itemID)
			end
			local knownClass = not unusable and KnownWareClass(index, link)
			if unusable or (hide and knownClass) then
				hidden = hidden + 1
			else
				entries[#entries + 1] = { index = index, info = info, link = link,
					knownRecipe = knownClass == Enum.ItemClass.Recipe }
			end
		end
	end
	return entries, hidden
end

local function BuybackEntries()
	local entries = {}
	for index = 1, GetNumBuybackItems and GetNumBuybackItems() or 0 do
		local name, texture, price, quantity, _, isUsable = GetBuybackItemInfo(index)
		if name then
			entries[#entries + 1] = { index = index, info = {
				name = name, texture = texture, price = price, stackCount = quantity, numAvailable = -1, isUsable = isUsable,
				isPurchasable = true,
			} }
		end
	end
	return entries
end

local function RefreshMerchant()
	Dialog:OnConversation("MERCHANT_UPDATE")
end

-- Stock and money updates and loaded ware data redraw the list at most once per frame, in the next one (one
-- callback per ware still loading would otherwise redraw the whole list once per ware).
local merchantRefreshQueued = false
local function QueueMerchantRefresh()
	if merchantRefreshQueued then
		return
	end
	merchantRefreshQueued = true
	ns.NextFrame("Dialog: merchant refresh", function()
		merchantRefreshQueued = false
		RefreshMerchant()
	end)
end

function Dialog.MerchantView()
	local money = GetMoney()
	local buyback = P.merchantMode == "buyback"
	local entries, hidden
	if buyback then
		entries, hidden = BuybackEntries(), 0
	else
		entries, hidden = MerchantEntries()
	end
	local total = #entries
	-- Several wares can be chosen: a click on a row picks it or puts it back.
	local byIndex = {}
	for _, entry in ipairs(entries) do
		byIndex[entry.index] = entry.info
	end
	-- A pick belongs to the ware it was made on: when the list shifted (sold out), the pick is dropped.
	for index, mark in pairs(merchantPicked) do
		if not byIndex[index] or (not buyback and type(mark) == "string" and mark ~= GetMerchantItemLink(index)) then
			merchantPicked[index], merchantQty[index] = nil, nil
		end
	end
	local function Mark(index)
		return not buyback and GetMerchantItemLink and GetMerchantItemLink(index) or true
	end
	local function QuantityOf(index)
		return buyback and 1 or math.max(1, merchantQty[index] or 1)
	end
	local picks, cost, payable = {}, 0, true
	for index in pairs(merchantPicked) do
		picks[#picks + 1] = index
	end
	table.sort(picks)
	-- Special prices (tokens, honor, items) of the basket, summed per kind in the order met; money counts with them.
	local special, specialOrder = {}, {}
	for _, index in ipairs(picks) do
		local info = byIndex[index]
		local amount = QuantityOf(index)
		if info.isPurchasable == false or (info.numAvailable or -1) == 0 then
			payable = false
		else
			cost = cost + (info.price or 0) * amount
			for item = 1, info.hasExtendedCost and GetMerchantItemCostInfo and GetMerchantItemCostInfo(index) or 0 do
				local texture, value = GetMerchantItemCostItem(index, item)
				if texture and value and value > 0 then
					if not special[texture] then
						special[texture] = 0
						specialOrder[#specialOrder + 1] = texture
					end
					special[texture] = special[texture] + value * amount
				end
			end
		end
	end
	local rows = {}
	-- All rows leave room for the arrow when the option for upgrade arrows is on (so the texts stay aligned).
	local arrowSlot = not buyback and ns.RewardComparisonState ~= nil and ns:GetModule("Items").db.rewardUpgrade
	-- While something is in the basket every row leaves room for the quantity field: the prices stay in one column.
	local reserve = #picks > 0 and not buyback and 48 or nil
	local shown = entries
	if not buyback and Dialog.db.merchantGroups and total >= GROUP_FROM then
		shown = Dialog.GroupWares(entries, WareGroup)
	end
	local wareNumber = 0
	for _, entry in ipairs(shown) do
		if entry.header then
			rows[#rows + 1] = { header = entry.header }
		else
			wareNumber = wareNumber + 1
			local index, info = entry.index, entry.info
			local isPicked = merchantPicked[index] and true or false
			local limit = (info.numAvailable or -1) >= 0 and info.numAvailable or 999
			local name, price
			if buyback then
				name, price = WareName(info), Dialog.PriceText(info.price, money) or ""
			else
				name, price = MerchantRowText(info, index, money, entry.link, entry.knownRecipe)
			end
			rows[#rows + 1] = {
				text = name,
				price = price,
				icon = info.texture,
				desaturateIcon = entry.knownRecipe,
				number = wareNumber,
				arrowSlot = arrowSlot,
				upgrade = arrowSlot and info.isUsable ~= false
					and ns.RewardComparisonState(entry.link, QueueMerchantRefresh) or false,
				dim = info.isPurchasable == false,
				picked = isPicked, -- in the basket: a tick on the icon, a green tint and the quantity field
				counter = isPicked and not buyback and QuantityOf(index) or nil,
				reserve = reserve,
				-- A click chooses this ware alone; on a chosen ware left clicks count up, right clicks down (the last
				-- one takes it out). Shift + click adds a ware to the choice or takes it out (several wares at once).
				action = function(mouseButton)
					if IsShiftKeyDown() then
						if isPicked then
							merchantPicked[index], merchantQty[index] = nil, nil
						else
							merchantPicked[index], merchantQty[index] = Mark(index), 1
						end
					elseif isPicked and not buyback then
						local quantity = QuantityOf(index) + (mouseButton == "RightButton" and -1 or 1)
						if quantity < 1 then
							merchantPicked[index], merchantQty[index] = nil, nil
						else
							merchantQty[index] = math.min(quantity, limit)
						end
					elseif isPicked then
						merchantPicked[index] = nil
					else
						wipe(merchantPicked)
						wipe(merchantQty)
						merchantPicked[index], merchantQty[index] = Mark(index), 1
					end
					RefreshMerchant()
				end,
				onQuantity = isPicked and not buyback and function(number)
					if number < 1 then
						merchantPicked[index], merchantQty[index] = nil, nil
					else
						merchantQty[index] = math.min(math.floor(number), limit)
					end
					RefreshMerchant()
				end or nil,
				tooltip = function(tooltip)
					if buyback then
						if tooltip.SetBuybackItem then
							tooltip:SetBuybackItem(index)
						end
					elseif tooltip.SetMerchantItem then
						tooltip:SetMerchantItem(index)
						-- The game's hint ("Shift-click to buy another quantity") does not fit here: what a click does now.
						local hint = isPicked and L.DIALOG_CLICK_PICKED or L.DIALOG_CLICK_FREE
						local stackHint = _G.ITEM_VENDOR_STACK_BUY
						for line = 1, tooltip:NumLines() do
							local left = _G[tooltip:GetName() .. "TextLeft" .. line]
							local text = left and left:GetText()
							if type(text) == "string" and not ns.Secret(text)
								and ((stackHint and text == stackHint) or text:lower():find("umschalt", 1, true) or text:lower():find("shift", 1, true)) then
								left:SetText(hint)
							end
						end
						tooltip:Show()
					end
				end,
			}
		end
	end
	local blocks = {}
	if P.merchantSaying and not buyback then
		blocks[#blocks + 1] = { text = P.merchantSaying, dim = true, serviceIntro = true }
	end
	if #rows > 0 then
		blocks[#blocks + 1] = { rows = rows, scroll = true, columns = true }
	else
		-- All wares hidden by the book at the lower right: said so (the list looked empty, as if nothing was sold).
		blocks[#blocks + 1] = { text = hidden > 0 and L.DIALOG_MERCHANT_HIDDEN:format(hidden) or L.DIALOG_MERCHANT_NONE, dim = true }
	end
	local moneyText = L.DIALOG_MONEY:format(GetMoneyString(money, true))
	local basketText = ""
	if #picks > 0 then
		local pieces = 0
		for _, index in ipairs(picks) do
			pieces = pieces + QuantityOf(index)
		end
		local prices = {}
		for _, texture in ipairs(specialOrder) do
			prices[#prices + 1] = ("%d |T%s:14:14|t"):format(special[texture], tostring(texture))
		end
		if cost > 0 or #prices == 0 then
			prices[#prices + 1] = GetMoneyString(cost, true)
		end
		basketText = L.DIALOG_MERCHANT_CHOSEN:format(pieces, table.concat(prices, " "))
	end
	-- The basket and the player's money each get their own line.
	blocks[#blocks + 1] = { money = basketText, right = moneyText }
	-- What the mouse does, as one small line below (before: symbols at the top right that were hard to read).
	if not buyback and #rows > 0 then
		blocks[#blocks + 1] = { text = L.DIALOG_MERCHANT_KEYS, dim = true, small = true }
	end
	local canBuy = #picks > 0 and payable and cost <= money
	local available = {} -- the symbols beside the book: repair, sell, restock
	local buttons = {
		{ text = buyback and L.DIALOG_BUYBACK_DO or L.DIALOG_BUY, primary = true, spends = true, enabled = canBuy, action = function()
			if buyback then
				-- Buy-back numbers shift with every purchase: from the back to the front.
				for position = #picks, 1, -1 do
					BuybackItem(picks[position])
				end
			else
				for _, index in ipairs(picks) do
					-- The quantity counts packs as the merchant sells them (a pack of 200 arrows is one), the game's
					-- BuyMerchantItem counts items: packs times the pack size, in portions of whole packs of at most
					-- the maximum the game takes at once.
					local pack = math.max(1, byIndex[index].stackCount or 1)
					local wanted = QuantityOf(index) * pack
					local remaining = wanted
					local chunk = math.max(pack, math.floor(math.max(1, GetMerchantItemMaxStack and GetMerchantItemMaxStack(index) or 1) / pack) * pack)
					while remaining > 0 do
						BuyMerchantItem(index, math.min(remaining, chunk))
						remaining = remaining - chunk
					end
					-- Said in the chat so a purchase can be checked against what was meant.
					ns.Print(L.DIALOG_BOUGHT, wanted, byIndex[index].name or "?")
				end
			end
			-- The basket is empty after a purchase: nothing is bought a second time by accident.
			wipe(merchantPicked)
			wipe(merchantQty)
			RefreshMerchant()
		end },
	}
	if buyback then
		buttons[#buttons + 1] = { text = L.DIALOG_WARES, action = function()
			P.merchantMode, P.merchantScrollReset = "wares", true
			wipe(merchantPicked)
			RefreshMerchant()
		end }
	else
		if GetNumBuybackItems and GetNumBuybackItems() > 0 then
			buttons[#buttons + 1] = { text = L.DIALOG_BUYBACK, action = function()
				P.merchantMode, P.merchantScrollReset = "buyback", true
				wipe(merchantPicked)
				RefreshMerchant()
			end }
		end
		local tools = ns.MerchantTools
		if tools then
			local junkCount = tools.JunkValue()
			if junkCount > 0 then
				buttons[#buttons + 1] = { text = L.DIALOG_SELL_JUNK:format(junkCount), action = tools.SellJunk }
				available.sell = true
			end
		end
		-- Only the symbol beside the book (no button with text), and only while something is worn. The list is
		-- rebuilt often and the game briefly reports nothing to repair while items move: a symbol seen a moment
		-- ago stays.
		if CanMerchantRepair and CanMerchantRepair() then
			local repairCost, canRepair = GetRepairAllCost()
			if canRepair and repairCost > 0 then
				P.repairSeen = { time = GetTime(), cost = repairCost }
			elseif P.repairSeen and GetTime() - P.repairSeen.time < REPAIR_GRACE and not Dialog.repairDone then
				repairCost, canRepair = P.repairSeen.cost, true
			end
			if canRepair and repairCost > 0 then
				available.repair = repairCost <= money -- false: shown dim
			end
		end
		local restock = ns:GetModule("Restock")
		if restock and restock.MerchantPlan and #restock.MerchantPlan() > 0 then
			available.restock = true
		end
	end
	-- Lists refresh often: their text does not appear letter by letter (only the first page of the merchant).
	-- "Goodbye" at the lower left (the first button), like at every other step.
	table.insert(buttons, 1, { text = GOODBYE or CLOSE, action = Dialog.CloseCurrent })
	local scrollReset = P.merchantScrollReset
	P.merchantScrollReset = false
	return { name = NpcName(), blocks = blocks, buttons = buttons, filter = not buyback, tools = available,
		scrollReset = scrollReset }
end

-- For the Dialog*.lua files loaded after this one.
P.PickSaying = PickSaying
P.knownWares = knownWares
P.merchantPicked = merchantPicked
P.merchantQty = merchantQty
P.QueueMerchantRefresh = QueueMerchantRefresh
