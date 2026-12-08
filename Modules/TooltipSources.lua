-- Tooltip: marks vendor goods (with purchase price and where to buy) and
-- quest rewards (quest name and zone) in the item tooltip's extra block.
local _, ns = ...
local L = ns.L
local Tooltip = ns:GetModule("Tooltip")

local MAX_VENDORS = 3
local MAX_QUESTS = 3
local GOLD = { 1, 0.82, 0 }
local WHITE = { 1, 1, 1 }
local GRAY = { 0.7, 0.7, 0.7 }

local radarIndex -- lazily built: itemID -> { { npc, name, mapID, team }, ... }

local function PlainString(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then
		return value
	end
end

local function PlayerTeam()
	if not UnitFactionGroup then
		return nil
	end
	local faction = PlainString(UnitFactionGroup("player"))
	if faction == "Alliance" then
		return "A"
	elseif faction == "Horde" then
		return "H"
	end
end

local function TeamSuffix(team)
	if team == "A" then
		return " (" .. L.TOOLTIP_SOURCE_ALLIANCE .. ")"
	elseif team == "H" then
		return " (" .. L.TOOLTIP_SOURCE_HORDE .. ")"
	end
	return ""
end

local function MapName(mapID)
	mapID = ns.Number(mapID)
	if not mapID or mapID <= 0 or not (C_Map and C_Map.GetMapInfo) then
		return nil
	end
	local info = C_Map.GetMapInfo(mapID)
	return type(info) == "table" and not ns.Secret(info) and PlainString(info.name) or nil
end

local function RadarVendorsFor(itemID)
	if not radarIndex then
		radarIndex = {}
		for npc, vendor in pairs(ns.RadarData and ns.RadarData.vendors or {}) do
			local name = vendor[1]
			local team = vendor[3] or "N"
			local firstMap = type(vendor[4]) == "table" and type(vendor[4][1]) == "table" and vendor[4][1][1] or 0
			for _, id in ipairs(type(vendor[5]) == "table" and vendor[5] or {}) do
				local list = radarIndex[id]
				if not list then
					list = {}
					radarIndex[id] = list
				end
				list[#list + 1] = { npc = npc, name = name, map = firstMap, team = team }
			end
		end
	end
	return radarIndex[itemID]
end

local function ObservedVendorPrice(itemID)
	local auction = ns:GetModule("Auction")
	local prices = auction and auction.cdb and auction.cdb.vendorBuyPrices
	local price = prices and ns.Number(prices[itemID])
	if price and price > 0 then
		return math.floor(price + 0.5)
	end
end

local function VendorPriceText(price, stack)
	price = ns.Number(price)
	if not price or price <= 0 then
		return nil
	end
	local money = GetMoneyString(price, true)
	stack = ns.Number(stack, 1)
	if stack > 1 then
		return L.TOOLTIP_VENDOR_PRICE_STACK:format(money, stack)
	end
	return money
end

local function CollectVendorInfo(itemID)
	local catalog = ns.VendorCatalogEG
	local entry = catalog and catalog.items and catalog.items[itemID]
	local price, stack, total = nil, 1, 0
	local list, seen = {}, {}

	local function Add(npc, name, mapID, team)
		if seen[npc] then
			return
		end
		seen[npc] = true
		list[#list + 1] = { npc = npc, name = name or "?", map = ns.Number(mapID, 0), team = team or "N" }
	end

	if entry then
		price = ns.Number(entry[1])
		stack = ns.Number(entry[2], 1)
		local npcs = entry[3]
		local vendorMap = catalog.vendors or {}
		for _, npc in ipairs(type(npcs) == "table" and npcs or {}) do
			local v = vendorMap[npc]
			if v then
				Add(npc, v[1], v[2], v[3])
			end
		end
		total = ns.Number(entry[4], #list)
	end

	local radarList = RadarVendorsFor(itemID)
	if radarList then
		for _, v in ipairs(radarList) do
			if not seen[v.npc] then
				Add(v.npc, v.name, v.map, v.team)
				total = math.max(total, #list)
			end
		end
	end

	if not price or price <= 0 then
		price = ObservedVendorPrice(itemID)
		stack = 1
	end

	if #list == 0 and not price then
		return nil
	end
	return { price = price, stack = stack, vendors = list, total = math.max(total, #list) }
end

-- Returns tooltip lines for a vendor-sold item, or nil when not known as vendor ware.
function Tooltip.VendorSourceLines(itemID)
	itemID = ns.Number(itemID)
	if not itemID or itemID <= 0 then
		return nil
	end
	local info = CollectVendorInfo(itemID)
	if not info then
		return nil
	end
	local team = PlayerTeam()
	local own, other = {}, {}
	for _, v in ipairs(info.vendors) do
		if not team or v.team == "N" or v.team == team then
			own[#own + 1] = v
		else
			other[#other + 1] = v
		end
	end
	local chosen = #own > 0 and own or other
	local markForeign = #own == 0 and team ~= nil
	local lines = {
		{ left = L.TOOLTIP_VENDOR_HEADER, right = VendorPriceText(info.price, info.stack), lc = GOLD, rc = WHITE },
	}
	local shown = math.min(MAX_VENDORS, #chosen)
	for i = 1, shown do
		local v = chosen[i]
		local label = "  " .. v.name .. (markForeign and TeamSuffix(v.team) or "")
		lines[#lines + 1] = { left = label, right = MapName(v.map), lc = WHITE, rc = GRAY }
	end
	local extra = math.max(#chosen, info.total) - shown
	if markForeign then
		extra = #chosen - shown
	end
	if extra > 0 then
		lines[#lines + 1] = { left = "  " .. L.TOOLTIP_VENDOR_MORE:format(extra), lc = GRAY }
	end
	return lines
end

local function QuestTitle(questID, fallback)
	if C_QuestLog and C_QuestLog.GetTitleForQuestID then
		local title = PlainString(C_QuestLog.GetTitleForQuestID(questID))
		if title then
			return title
		end
	end
	local lib = ns.QuestieDB and ns.QuestieDB.Get and ns.QuestieDB.Get()
	local qdbTitle = lib and ns.QuestieDB.QuestName and PlainString(ns.QuestieDB.QuestName(lib, questID))
	if qdbTitle then
		return qdbTitle
	end
	return PlainString(fallback) or L.TOOLTIP_QUEST_REWARD_FALLBACK:format(questID)
end

local function QuestMapID(questID, shippedMap)
	shippedMap = ns.Number(shippedMap)
	if shippedMap and shippedMap > 0 then
		return shippedMap
	end
	local db = ns.BundledDatabaseAPI
	local quest = db and db.Quest
	if quest and quest.Get then
		for _, field in ipairs({ "startPoints", "startDropPoint", "turnInPoint" }) do
			local points = quest.Get(questID, field)
			local first = type(points) == "table" and points[1]
			local mapID = type(first) == "table" and ns.Number(first[1])
			if mapID and mapID > 0 then
				return mapID
			end
		end
	end
	return 0
end

-- Returns tooltip lines for a quest reward item, or nil when not a known quest reward.
function Tooltip.QuestRewardLines(itemID)
	itemID = ns.Number(itemID)
	if not itemID or itemID <= 0 then
		return nil
	end
	local data = ns.QuestRewardsEG
	local questIDs = data and data.items and data.items[itemID]
	if type(questIDs) ~= "table" or #questIDs == 0 then
		return nil
	end
	local team = PlayerTeam()
	local own, other = {}, {}
	local quests = data.quests or {}
	for _, questID in ipairs(questIDs) do
		local q = quests[questID]
		local qTeam = (type(q) == "table" and q[3]) or "N"
		local entry = {
			id = questID,
			title = QuestTitle(questID, type(q) == "table" and q[1] or nil),
			map = QuestMapID(questID, type(q) == "table" and q[2] or 0),
			team = qTeam,
		}
		if not team or qTeam == "N" or qTeam == team then
			own[#own + 1] = entry
		else
			other[#other + 1] = entry
		end
	end
	local chosen = #own > 0 and own or other
	local markForeign = #own == 0 and team ~= nil
	local lines = { { left = L.TOOLTIP_QUEST_REWARD_HEADER, lc = GOLD } }
	local shown = math.min(MAX_QUESTS, #chosen)
	for i = 1, shown do
		local q = chosen[i]
		local label = "  " .. q.title .. (markForeign and TeamSuffix(q.team) or "")
		lines[#lines + 1] = { left = label, right = MapName(q.map), lc = WHITE, rc = GRAY }
	end
	local extra = #chosen - shown
	if extra > 0 then
		lines[#lines + 1] = { left = "  " .. L.TOOLTIP_QUEST_REWARD_MORE:format(extra), lc = GRAY }
	end
	return lines
end

-- Used by RecipeRadar and QuestieInfo to avoid duplicate vendor / quest-reward lines.
function ns.ItemSourceShown(itemID)
	itemID = ns.Number(itemID)
	if not itemID or itemID <= 0 or not Tooltip.db then
		return false, false
	end
	local vendor = Tooltip.db.vendorSource and CollectVendorInfo(itemID) ~= nil or false
	local rewards = ns.QuestRewardsEG and ns.QuestRewardsEG.items and ns.QuestRewardsEG.items[itemID]
	local quest = Tooltip.db.questRewardSource and type(rewards) == "table" and #rewards > 0 or false
	return vendor, quest
end

function Tooltip.ResetSourceIndex()
	radarIndex = nil
end

ns.AddItemSection(25, function(data)
	local itemID = data and ns.Number(data.id)
	if not itemID or itemID <= 0 then
		return
	end
	local out
	if Tooltip.db.vendorSource then
		local vLines = Tooltip.VendorSourceLines(itemID)
		if vLines then
			out = vLines
		end
	end
	if Tooltip.db.questRewardSource then
		local qLines = Tooltip.QuestRewardLines(itemID)
		if qLines then
			if out then
				for _, line in ipairs(qLines) do
					out[#out + 1] = line
				end
			else
				out = qLines
			end
		end
	end
	return out
end)
