-- Auction house: evaluate equippable items crafted by recipe auctions so better
-- craftable gear shows upgrade arrows, appears in Upgrades/Value filters and
-- gets a hint in auction house tooltips.
local _, ns = ...
local L = ns.L
local Auction = ns:GetModule("Auction")

local function RecipeClassID()
	return Enum and Enum.ItemClass and ns.Number(Enum.ItemClass.Recipe) or 9
end

-- Recipe item subclass -> profession skill line (matches RecipeRadar).
local RECIPE_SKILL = {
	[1] = 165, -- Leatherworking
	[2] = 197, -- Tailoring
	[3] = 202, -- Engineering
	[4] = 164, -- Blacksmithing
	[5] = 185, -- Cooking
	[6] = 171, -- Alchemy
	[7] = 129, -- First Aid
	[8] = 333, -- Enchanting
	[9] = 356, -- Fishing
	[10] = 755, -- Jewelcrafting
}

local outputCache = {} -- recipeItemID -> outputItemID (number) or false
local requestedItems = {} -- itemID -> true: already requested from the server

local function PlainString(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then
		return value
	end
end

local function PositiveID(value)
	local id = ns.Number(value)
	if id and id > 0 then
		return id
	end
end

local function StripColors(text)
	return strtrim(text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[%w_]+:", ""):gsub("|r", ""))
end

local function RequestItem(itemID)
	if itemID and not requestedItems[itemID] then
		requestedItems[itemID] = true
		if C_Item and C_Item.RequestLoadItemDataByID then
			C_Item.RequestLoadItemDataByID(itemID)
		end
	end
end

local function IsCached(itemID)
	return C_Item and C_Item.IsItemDataCachedByID and C_Item.IsItemDataCachedByID(itemID) and true or false
end

local function ItemIDFromLink(link)
	if type(link) == "string" and not ns.Secret(link) then
		return PositiveID(tonumber(link:match("item:(%d+)")))
	end
end

local function RecipeMeta(linkOrID, itemKey)
	local probe = linkOrID or (itemKey and PositiveID(itemKey.itemID))
	if not probe or not (C_Item and C_Item.GetItemInfoInstant) then
		return nil
	end
	local itemID, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(probe)
	itemID = PositiveID(itemID) or (itemKey and PositiveID(itemKey.itemID)) or PositiveID(linkOrID) or ItemIDFromLink(linkOrID)
	classID = ns.Number(classID)
	subClassID = ns.Number(subClassID)
	if not itemID or classID ~= RecipeClassID() then
		return nil
	end
	return itemID, subClassID
end

function Auction.IsRecipeItem(linkOrID, itemKey)
	return RecipeMeta(linkOrID, itemKey) ~= nil
end

local function MatchesRecipeProfession(spellID, subClassID)
	local expected = subClassID and RECIPE_SKILL[subClassID]
	if not expected or not (C_TradeSkillUI and C_TradeSkillUI.GetProfessionInfoByRecipeID) then
		return true
	end
	local ok, info = pcall(C_TradeSkillUI.GetProfessionInfoByRecipeID, spellID)
	if not ok or type(info) ~= "table" or ns.Secret(info) then
		return true
	end
	local profID = PositiveID(info.professionID)
	local parentID = PositiveID(info.parentProfessionID)
	if not profID and not parentID then
		return true
	end
	return profID == expected or parentID == expected
end

local function OutputFromSpellID(spellID, recipeItemID, subClassID, checkProfession)
	spellID = PositiveID(spellID)
	if not spellID or not C_TradeSkillUI then
		return nil
	end
	if checkProfession and not MatchesRecipeProfession(spellID, subClassID) then
		return nil
	end
	if C_TradeSkillUI.GetRecipeSchematic then
		local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, spellID, false)
		if ok and type(schematic) == "table" and not ns.Secret(schematic) then
			local outID = PositiveID(schematic.outputItemID)
			if outID and outID ~= recipeItemID then
				return outID
			end
		end
	end
	if C_TradeSkillUI.GetRecipeOutputItemData then
		local ok, output = pcall(C_TradeSkillUI.GetRecipeOutputItemData, spellID)
		if ok and type(output) == "table" and not ns.Secret(output) then
			local outID = PositiveID(output.itemID) or ItemIDFromLink(output.hyperlink)
			if outID and outID ~= recipeItemID then
				return outID
			end
		end
	end
end

local function OutputFromCraftedName(name, recipeItemID, subClassID)
	name = PlainString(name)
	if not name then
		return nil
	end
	name = StripColors(name)
	if name == "" then
		return nil
	end
	if C_Item and C_Item.GetItemInfoInstant then
		local id, _, _, equipLoc = C_Item.GetItemInfoInstant(name)
		id = PositiveID(id)
		equipLoc = PlainString(equipLoc)
		if id and id ~= recipeItemID and equipLoc and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE" then
			return id
		end
	end
	if C_Spell and C_Spell.GetSpellIDForSpellIdentifier then
		local ok, spellID = pcall(C_Spell.GetSpellIDForSpellIdentifier, name)
		if ok then
			local outID = OutputFromSpellID(spellID, recipeItemID, subClassID, true)
			if outID then
				return outID
			end
		end
	end
end

local function LineArgNumber(line, fieldName)
	local direct = PositiveID(line[fieldName])
	if direct then
		return direct
	end
	local args = not ns.Secret(line.args) and type(line.args) == "table" and line.args
	if not args then
		return nil
	end
	for _, arg in ipairs(args) do
		if type(arg) == "table" and not ns.Secret(arg) and PlainString(arg.field) == fieldName then
			local value = PositiveID(arg.intVal)
			if value then
				return value
			end
		end
	end
end

local function OutputFromTooltipData(data, recipeItemID, subClassID)
	if type(data) ~= "table" or ns.Secret(data) or ns.Secret(data.lines) or type(data.lines) ~= "table" then
		return nil, false
	end
	local lines = data.lines
	local lineTypes = Enum and Enum.TooltipDataLineType
	local dataTypes = Enum and Enum.TooltipDataType
	local nestedType = lineTypes and lineTypes.NestedBlock
	local itemNameType = lineTypes and lineTypes.ItemName
	local itemDataType = dataTypes and dataTypes.Item
	local spellDataType = dataTypes and dataTypes.Spell
	local nameCandidates = {}
	local namedLines = {}

	for i, line in ipairs(lines) do
		if type(line) == "table" and not ns.Secret(line) then
			local ltype = ns.Number(line.type)
			if nestedType and ltype == nestedType then
				local tType = ns.Number(line.tooltipType)
				local tID = LineArgNumber(line, "tooltipID")
				if tID then
					if tType == itemDataType and tID ~= recipeItemID then
						return tID, true
					elseif tType == spellDataType then
						local outID = OutputFromSpellID(tID, recipeItemID, subClassID, false)
						if outID then
							return outID, true
						end
					end
				end
			end
			local lineItemID = LineArgNumber(line, "itemID")
			if lineItemID and lineItemID ~= recipeItemID then
				return lineItemID, true
			end
			local lineSpellID = LineArgNumber(line, "spellID")
			if lineSpellID then
				local outID = OutputFromSpellID(lineSpellID, recipeItemID, subClassID, false)
				if outID then
					return outID, true
				end
			end
			if i >= 2 then
				local text = PlainString(line.leftText)
				if text then
					if itemNameType and ltype == itemNameType then
						namedLines[#namedLines + 1] = text
					elseif i <= 14 then
						nameCandidates[#nameCandidates + 1] = text
					end
				end
			end
		end
	end

	for _, text in ipairs(namedLines) do
		local outID = OutputFromCraftedName(text, recipeItemID, subClassID)
		if outID then
			return outID, true
		end
	end
	for _, text in ipairs(nameCandidates) do
		local outID = OutputFromCraftedName(text, recipeItemID, subClassID)
		if outID then
			return outID, true
		end
	end
	return nil, #lines >= 2
end

local function RecipeNameSuffix(recipeItemID, link, tooltipData)
	local name
	if type(tooltipData) == "table" and not ns.Secret(tooltipData) and type(tooltipData.lines) == "table"
		and not ns.Secret(tooltipData.lines) and type(tooltipData.lines[1]) == "table"
		and not ns.Secret(tooltipData.lines[1]) then
		name = PlainString(tooltipData.lines[1].leftText)
	end
	if not name and C_Item and C_Item.GetItemNameByID then
		name = PlainString(C_Item.GetItemNameByID(recipeItemID))
	end
	if not name and C_Item and C_Item.GetItemInfo then
		name = PlainString((C_Item.GetItemInfo(link or recipeItemID)))
	end
	if not name then
		return nil
	end
	local suffix = StripColors(name):match(":%s*(.+)$")
	return suffix and suffix ~= "" and suffix or nil
end

local function OutputLinkFor(outputItemID)
	if not IsCached(outputItemID) then
		RequestItem(outputItemID)
		return nil, outputItemID, outputItemID
	end
	local link
	if C_Item and C_Item.GetItemInfo then
		link = PlainString(select(2, C_Item.GetItemInfo(outputItemID)))
	end
	return link or ("item:" .. outputItemID), outputItemID, nil
end

-- Resolves a recipe item (link or ID) to the item it crafts:
-- returns outputLink, outputItemID, missingItemID (non-nil while item data is still loading).
function Auction.ResolveRecipeOutput(linkOrID, itemKey, tooltipData)
	local recipeItemID, subClassID = RecipeMeta(linkOrID, itemKey)
	if not recipeItemID then
		return nil, nil, nil
	end
	local cached = outputCache[recipeItemID]
	if cached == false then
		return nil, nil, nil
	elseif type(cached) == "number" then
		return OutputLinkFor(cached)
	end

	if not IsCached(recipeItemID) then
		RequestItem(recipeItemID)
		return nil, nil, recipeItemID
	end

	local link = type(linkOrID) == "string" and not ns.Secret(linkOrID) and linkOrID or nil
	local outID

	-- 1. Item spell -> recipe schematic / output item.
	if C_Item and C_Item.GetItemSpell then
		local _, spellID = C_Item.GetItemSpell(link or recipeItemID)
		outID = OutputFromSpellID(spellID, recipeItemID, subClassID, false)
	end

	-- 2. Tooltip data (provided or queried via C_TooltipInfo).
	local complete = false
	if not outID then
		local data = tooltipData
		if not data and C_TooltipInfo then
			if link and C_TooltipInfo.GetHyperlink then
				data = C_TooltipInfo.GetHyperlink(link)
			elseif C_TooltipInfo.GetItemByID then
				data = C_TooltipInfo.GetItemByID(recipeItemID)
			end
		end
		outID, complete = OutputFromTooltipData(data, recipeItemID, subClassID)
		tooltipData = data
	end

	-- 3. Recipe title suffix ("Plans: Phantom Blade" -> "Phantom Blade").
	if not outID then
		local suffix = RecipeNameSuffix(recipeItemID, link, tooltipData)
		if suffix then
			outID = OutputFromCraftedName(suffix, recipeItemID, subClassID)
		end
	end

	if outID then
		outputCache[recipeItemID] = outID
		return OutputLinkFor(outID)
	end
	if complete then
		outputCache[recipeItemID] = false
	end
	return nil, nil, nil
end

-- Upgrade state of the craftable item for a recipe auction row:
-- returns true (better now), "later" (better once level is reached), false (not better/unsuitable),
-- or nil plus missingItemID while item data is still loading. Never returns "worse".
function Auction.RecipeUpgradeState(rowData, itemKey, link, tooltipData)
	if not (Auction.db and Auction.db.recipeUpgrades and ns.ItemLinkUpgradeState) then
		return false, nil, nil
	end
	link = link or (Auction.RowLink and Auction.RowLink(rowData, itemKey))
	local outputLink, _, missingID = Auction.ResolveRecipeOutput(link or (itemKey and itemKey.itemID), itemKey, tooltipData)
	if missingID then
		return nil, nil, missingID
	end
	if not outputLink then
		return false, nil, nil
	end
	local state = ns.ItemLinkUpgradeState(outputLink)
	if state == true or state == "later" then
		return state, outputLink, nil
	end
	if state == nil then
		local outID = ItemIDFromLink(outputLink)
		if outID then
			RequestItem(outID)
		end
		return nil, nil, outID
	end
	return false, outputLink, nil
end

-- Rating for Upgrades / Value sort in the auction house: only better craftable gear counts.
function Auction.RecipeRating(rowData, link)
	if not (Auction.db and Auction.db.recipeUpgrades and ns.ItemLinkRating) then
		return false, nil, nil
	end
	local itemKey = rowData and rowData.itemKey
	local outputLink, _, missingID = Auction.ResolveRecipeOutput(link or (itemKey and itemKey.itemID), itemKey)
	if missingID then
		return nil, nil, missingID
	end
	if not outputLink then
		return false, nil, nil
	end
	local gain, block, percent = ns.ItemLinkRating(outputLink)
	if gain == nil then
		local outID = ItemIDFromLink(outputLink)
		if outID then
			RequestItem(outID)
		end
		return nil, nil, outID
	end
	if gain and gain > 0.01 and (block == "ok" or block == "level") then
		return gain, block, nil, percent
	end
	return false, nil, nil
end

---------------------------------------------------------------------------
-- Deferred arrow refresh for browse cells whose recipe or crafted item
-- arrived asynchronously after the row was populated.
---------------------------------------------------------------------------
local pendingCells = setmetatable({}, { __mode = "k" }) -- cell -> { itemKey, rowData, waitingID }
local waitingCounts = {} -- itemID -> count of pending cells
local pendingEventsOn = false
local recipeEventOwner = {}

local function SyncPendingEvents()
	local need = next(waitingCounts) ~= nil
	if need == pendingEventsOn then
		return
	end
	pendingEventsOn = need
	if need then
		ns:RegisterEvent("GET_ITEM_INFO_RECEIVED", recipeEventOwner, Auction.OnRecipeItemLoaded)
		ns:RegisterEvent("ITEM_DATA_LOAD_RESULT", recipeEventOwner, Auction.OnRecipeItemLoaded)
		ns:RegisterEvent("AUCTION_HOUSE_CLOSED", recipeEventOwner, Auction.ClearPendingRecipeCells)
	else
		ns:UnregisterEvent("GET_ITEM_INFO_RECEIVED", recipeEventOwner)
		ns:UnregisterEvent("ITEM_DATA_LOAD_RESULT", recipeEventOwner)
		ns:UnregisterEvent("AUCTION_HOUSE_CLOSED", recipeEventOwner)
	end
end

function Auction.UntrackPendingRecipeCell(cell)
	local entry = pendingCells[cell]
	if not entry then
		return
	end
	pendingCells[cell] = nil
	local id = entry.waitingID
	if id and waitingCounts[id] then
		if waitingCounts[id] <= 1 then
			waitingCounts[id] = nil
		else
			waitingCounts[id] = waitingCounts[id] - 1
		end
	end
	SyncPendingEvents()
end

function Auction.TrackPendingRecipeCell(cell, itemKey, missingItemID)
	missingItemID = PositiveID(missingItemID)
	if not cell or not missingItemID then
		return
	end
	Auction.UntrackPendingRecipeCell(cell)
	pendingCells[cell] = { itemKey = itemKey, rowData = cell.rowData, waitingID = missingItemID }
	waitingCounts[missingItemID] = (waitingCounts[missingItemID] or 0) + 1
	SyncPendingEvents()
end

function Auction.ClearPendingRecipeCells()
	wipe(pendingCells)
	wipe(waitingCounts)
	SyncPendingEvents()
end

Auction.OnRecipeItemLoaded = ns.Measured("Auction: recipe item loaded", function(_, _, itemID)
	itemID = PositiveID(itemID)
	if not itemID or not waitingCounts[itemID] then
		return
	end
	local toRefresh = {}
	for cell, entry in pairs(pendingCells) do
		if entry.waitingID == itemID then
			toRefresh[#toRefresh + 1] = { cell = cell, itemKey = entry.itemKey, rowData = entry.rowData }
		end
	end
	for _, item in ipairs(toRefresh) do
		Auction.UntrackPendingRecipeCell(item.cell)
		if item.cell.rowData == item.rowData and Auction.Filter and Auction.Filter.ItemCell then
			Auction.Filter.ItemCell(item.cell, item.itemKey)
		end
	end
end)

---------------------------------------------------------------------------
-- Auction house tooltip hint for recipes whose crafted item is an upgrade
---------------------------------------------------------------------------
local function IsAuctionHouseOwner(tooltip)
	if not (AuctionHouseFrame and AuctionHouseFrame.IsShown and AuctionHouseFrame:IsShown()) then
		return false
	end
	local owner = tooltip.GetOwner and tooltip:GetOwner()
	if not owner or (owner.IsForbidden and owner:IsForbidden()) then
		return false
	end
	if owner == AuctionHouseFrame then
		return true
	end
	if DoesAncestryInclude then
		return DoesAncestryInclude(AuctionHouseFrame, owner) and true or false
	end
	local parent = owner.GetParent and owner:GetParent()
	while parent do
		if parent == AuctionHouseFrame then
			return true
		end
		parent = parent.GetParent and parent:GetParent()
	end
	return false
end

local function OnRecipeTooltip(tooltip, data)
	if not (Auction.db and Auction.db.recipeUpgrades) or not tooltip or tooltip:IsForbidden()
		or (ns.IsShoppingTooltip and ns.IsShoppingTooltip(tooltip)) or not IsAuctionHouseOwner(tooltip) then
		return
	end
	local itemID = data and PositiveID(data.id)
	local link = data and PlainString(data.hyperlink)
	if not Auction.IsRecipeItem(link or itemID, itemID and { itemID = itemID } or nil) then
		return
	end
	local state, outputLink = Auction.RecipeUpgradeState(nil, itemID and { itemID = itemID } or nil, link, data)
	if state ~= true and state ~= "later" then
		return
	end
	local gain = outputLink and ns.ItemUpgradeGain and ns.ItemUpgradeGain(outputLink)
	local text
	if state == "later" then
		text = gain and L.AUCTION_RECIPE_UPGRADE_LATER_GAIN:format(gain) or L.AUCTION_RECIPE_UPGRADE_LATER
	else
		text = gain and L.AUCTION_RECIPE_UPGRADE_GAIN:format(gain) or L.AUCTION_RECIPE_UPGRADE
	end
	local color = state == "later" and GRAY_FONT_COLOR or GREEN_FONT_COLOR
	local r, g, b = color and color.r, color and color.g, color and color.b
	if not (r and g and b) and color and color.GetRGB then
		r, g, b = color:GetRGB()
	end
	if not (r and g and b) then
		r, g, b = state == "later" and 0.5 or 0.1, state == "later" and 0.5 or 1, state == "later" and 0.5 or 0.1
	end
	tooltip:AddLine(text, r, g, b, true)
	if outputLink and ns.AddRecipeScoreLine then
		ns.AddRecipeScoreLine(tooltip, outputLink)
	end
end

Auction.OnRecipeTooltip = OnRecipeTooltip

function Auction.ClearRecipeOutputCache()
	wipe(outputCache)
	wipe(requestedItems)
	Auction.ClearPendingRecipeCells()
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, ns.Measured("Auction: recipe tooltip", OnRecipeTooltip))
end
