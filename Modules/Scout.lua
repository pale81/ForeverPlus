-- Scout: a message when the nameplate of a rare creature appears, and remembered herbs, ore veins,
-- fishing pools (fishing loot) and treasure chests by place on the world map, with per-category toggles,
-- a specific herb/ore filter in the world map filter menu, and Shift-gated extra tooltip details.
local _, ns = ...
local L = ns.L

local Scout = ns:NewModule("Scout", {
	title = L.SCOUT_TITLE,
	order = 12.5,
	defaults = {
		rareAlert = true,
		rareFocus = true,
		rareSound = true,
		rareSoundChoice = "warning",
		gatherRecord = true,
		gatherMap = true,
		gatherHerbs = true,
		gatherOre = true,
		gatherFishing = true,
		gatherChests = true,
		gatherFilter = "",
		gatherTooltipShift = true,
	},
})

local RARE = { rare = true, rareelite = true }
local RARE_PAUSE = 600 -- seconds before the same creature is announced again
local SAME_NODE = 0.006 -- closer than this (fraction of the map) is the same spot
local MAX_NODES = 400 -- per map
local MAX_NODE_ITEMS = 12 -- remembered item names per spot
local MAX_OBJECT_NAMES = 500 -- cached localized object names
local MAX_TOOLTIP_ITEMS = 8 -- extra loot rows shown in the Shift tooltip
local CAST_GRACE = 8 -- seconds between spellcast and loot window
local HOVER_GRACE = 10 -- seconds for a hovered chest/object name
local POOL_HOVER_GRACE = 35 -- seconds for a hovered fishing pool (covers a full cast)
local BOBBER_OBJECT = 35591

local TRADE_GOODS = Enum.ItemClass and ns.Number(Enum.ItemClass.Tradegoods) or 7
local QUEST_ITEM = Enum.ItemClass and ns.Number(Enum.ItemClass.Questitem) or 12
local KINDS = { [9] = "herb", [7] = "ore" } -- trade goods subclasses: herb, metal and stone
local KIND_OPTIONS = {
	herb = "gatherHerbs",
	ore = "gatherOre",
	fish = "gatherFishing",
	chest = "gatherChests",
}
local ICONS = {
	herb = [[Interface\Icons\INV_Misc_Flower_02]],
	ore = [[Interface\Icons\INV_Ore_Copper_01]],
	fish = [[Interface\Icons\INV_Misc_Fish_02]],
	chest = [[Interface\Icons\Racial_Dwarf_FindTreasure]],
}

local HERB_SPELLS = {
	[2366] = true, [2368] = true, [3570] = true, [11993] = true,
	[28695] = true, [50300] = true, [74519] = true, [110413] = true,
}
local ORE_SPELLS = {
	[2575] = true, [2576] = true, [3564] = true, [10248] = true,
	[29354] = true, [50310] = true, [74517] = true, [102161] = true,
}
local CHEST_SPELLS = {
	[3365] = true, -- Opening
	[1804] = true, -- Pick Lock
}
local IGNORED_OBJECT_SPELLS = {
	[6477] = true, -- Opening - No Text (quest objects / books)
	[6478] = true,
	[22810] = true, -- Opening - No Text (quest objects)
}

local UMLAUT_FOLD = {
	["\195\132"] = "a", ["\195\164"] = "a",
	["\195\150"] = "o", ["\195\182"] = "o",
	["\195\156"] = "u", ["\195\188"] = "u",
	["\195\159"] = "ss",
}

local CHEST_KEYWORDS = {
	"truhe", "kiste", "schatz", "kassette", "schliess", "spind",
	"chest", "crate", "footlocker", "strongbox", "coffer", "lockbox", "junkbox", "trunk", "cache", "stash", "treasure",
}
local POOL_KEYWORDS = {
	"schwarm", "school", "swarm", "wrack", "wreckage", "treibgut", "debris",
	"olfleck", "oil spill", "flotsam", "angelloch", "fishing hole",
	"reines wasser", "pure water", "elementarwasser", "elemental water",
	"schlammig", "muddy", "fischteich", "pool",
}

local announced = {}
local requestedItems = {}
local lastCast, lastObjectHover, lastPoolHover
local decimalComma = GetLocale() == "deDE"

---------------------------------------------------------------------------
-- Helpers & pure logic
---------------------------------------------------------------------------
local function PlainText(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then
		return value
	end
end

local function FoldText(text)
	if type(text) ~= "string" then
		return ""
	end
	local clean = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	clean = clean:gsub("\195[\132\150\156\159\164\182\188]", UMLAUT_FOLD)
	return clean:lower()
end

local function MatchesKeyword(text, keywords)
	local folded = PlainText(text) and FoldText(text)
	if not folded or folded == "" then
		return false
	end
	for _, keyword in ipairs(keywords) do
		if folded:find(keyword, 1, true) then
			return true
		end
	end
	return false
end

local function Timestamp()
	if type(GetServerTime) == "function" then
		local t = ns.Number(GetServerTime())
		if t and t > 0 then return t end
	end
	if type(time) == "function" then
		local t = ns.Number(time())
		if t and t > 0 then return t end
	end
end

local function ItemKind(itemID)
	local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(itemID)
	if ns.Number(classID) == TRADE_GOODS then
		return KINDS[ns.Number(subclassID)]
	end
end

local function IsQuestOnlyItem(itemID)
	local _, _, _, _, _, classID = C_Item.GetItemInfoInstant(itemID)
	return ns.Number(classID) == QUEST_ITEM
end

local function HasNonQuestLoot(items, hasMoney)
	if hasMoney then
		return true
	end
	for _, itemID in ipairs(items or {}) do
		if not IsQuestOnlyItem(itemID) then
			return true
		end
	end
	return false
end

local function ItemName(itemID)
	return PlainText(C_Item.GetItemNameByID(itemID))
end

local function LoadItemName(itemID)
	local name = ItemName(itemID)
	if not name and not requestedItems[itemID] then
		requestedItems[itemID] = true
		C_Item.RequestLoadItemDataByID(itemID)
	end
	return name
end

local function ObjectNamesTable()
	if type(ns.db.gatherObjectNames) ~= "table" then
		ns.db.gatherObjectNames = {}
	end
	return ns.db.gatherObjectNames
end

local function RememberObjectName(object, name)
	if not (type(object) == "number" and object > 0 and PlainText(name) and name ~= "?") then
		return
	end
	local map = ObjectNamesTable()
	if map[object] == name then
		return
	end
	if not map[object] then
		local count = 0
		for _ in pairs(map) do
			count = count + 1
		end
		if count >= MAX_OBJECT_NAMES then
			return
		end
	end
	map[object] = name
end

-- Adds a node to the list of a map, or counts it again at a known spot. Returns the entry.
function Scout.AddNode(list, object, kind, x, y)
	for _, node in ipairs(list) do
		local sameKind = node[4] == kind
		local sameObject = node[3] == object or (kind == "fish" and (node[3] == 0 or object == 0))
		if sameKind and sameObject and math.abs(node[1] - x) < SAME_NODE and math.abs(node[2] - y) < SAME_NODE then
			node[5] = (node[5] or 1) + 1
			if kind == "fish" and node[3] == 0 and object > 0 then
				node[3] = object
			end
			return node
		end
	end
	if #list >= MAX_NODES then table.remove(list, 1) end
	local node = { x, y, object, kind, 1 }
	list[#list + 1] = node
	return node
end

-- Whether a rare creature (by GUID) should be announced now.
function Scout.ShouldAnnounce(guid, now, last)
	if last[guid] and now - last[guid] < RARE_PAUSE then return false end
	last[guid] = now
	return true
end

local function SpellName(spellID)
	if C_Spell and type(C_Spell.GetSpellName) == "function" then
		return PlainText(C_Spell.GetSpellName(spellID))
	end
end

local function CastKind(spellID)
	if not spellID then return nil end
	if HERB_SPELLS[spellID] then return "herb" end
	if ORE_SPELLS[spellID] then return "ore" end
	if CHEST_SPELLS[spellID] then return "chest" end
	if IGNORED_OBJECT_SPELLS[spellID] then return "ignore" end
	local name = SpellName(spellID)
	if not name then return nil end
	if name == SpellName(2366) then return "herb" end
	if name == SpellName(2575) then return "ore" end
	if name == SpellName(3365) or name == SpellName(1804) then return "chest" end
end

-- Pure classification for an opened world object: returns kind ("herb", "ore", "chest") or nil, and preferred node name.
function Scout.ClassifyObjectLoot(object, items, meta, cast, hoveredName)
	local hasMoney = type(meta) == "table" and meta.hasMoney == true
	local shippedName = object and ns.LootData and ns.LootData.names and PlainText(ns.LootData.names["object:" .. object])
	if shippedName == "?" then shippedName = nil end
	local castTarget = cast and PlainText(cast.target)
	local chestHover = MatchesKeyword(hoveredName, CHEST_KEYWORDS) and PlainText(hoveredName) or nil

	if cast and cast.kind then
		if cast.kind == "herb" or cast.kind == "ore" then
			if hasMoney then
				return "chest", chestHover or shippedName
			end
			if not HasNonQuestLoot(items, false) then
				return nil
			end
			return cast.kind, castTarget or shippedName
		elseif cast.kind == "chest" then
			if not HasNonQuestLoot(items, hasMoney) then
				return nil
			end
			local chestName = castTarget or chestHover or shippedName
			if cast.spellID == 1804 or hasMoney or MatchesKeyword(chestName, CHEST_KEYWORDS) then
				return "chest", chestName
			end
			return nil
		elseif cast.kind == "ignore" then
			return nil
		end
	end

	local chestName = chestHover or shippedName
	if hasMoney then
		return "chest", chestName
	end
	if MatchesKeyword(chestName, CHEST_KEYWORDS) and HasNonQuestLoot(items, hasMoney) then
		return "chest", chestName
	end
	for _, itemID in ipairs(items or {}) do
		local itemKind = ItemKind(itemID)
		if itemKind then
			return itemKind, shippedName
		end
	end
end

-- Old pins only have the object ID. Use the local loot history if it identifies a single material.
local function LegacyItemID(node)
	local source = ns.db.lootSources and ns.db.lootSources["object:" .. node[3]]
	local match
	for itemID in pairs(source and source.items or {}) do
		if ItemKind(itemID) == node[4] then
			if match then return end
			match = itemID
		end
	end
	return match
end

local function KindLabel(kind)
	if kind == "herb" then return L.SCOUT_HERB end
	if kind == "ore" then return L.SCOUT_ORE end
	if kind == "fish" then return L.SCOUT_FISHING end
	if kind == "chest" then return L.SCOUT_CHEST end
	return L.SCOUT_ORE
end

function Scout.NodeDisplayName(node)
	local name = PlainText(node.name)
	if name and name ~= "?" then
		return name
	end
	local object = node[3]
	if type(object) == "number" and object > 0 then
		local cached = type(ns.db.gatherObjectNames) == "table" and PlainText(ns.db.gatherObjectNames[object])
		if cached and cached ~= "?" then
			return cached
		end
	end
end

local function NodeFallbackName(node)
	local object = node[3]
	if type(object) == "number" and object > 0 then
		local name = ns.LootData and ns.LootData.names and PlainText(ns.LootData.names["object:" .. object])
		if name and name ~= "?" then
			return name
		end
	end
	return KindLabel(node[4])
end

local function CollectNodeItemNames(node, requestMissing)
	local names, seen = {}, {}
	local function Add(name)
		if name and not seen[name] then
			seen[name] = true
			names[#names + 1] = name
		end
	end
	if type(node.items) == "table" then
		for itemID, savedName in pairs(node.items) do
			local name = PlainText(savedName) or (requestMissing and LoadItemName(itemID) or ItemName(itemID))
			if name then
				node.items[itemID] = name
				Add(name)
			end
		end
	elseif node[4] == "herb" or node[4] == "ore" then
		local itemID = LegacyItemID(node)
		local name = itemID and (requestMissing and LoadItemName(itemID) or ItemName(itemID))
		Add(name)
	end
	table.sort(names)
	return names
end

-- Names under which a herb or ore node appears in the world map filter menu.
function Scout.NodeFilterNames(node)
	local kind = node[4]
	if kind ~= "herb" and kind ~= "ore" then
		return {}
	end
	local displayName = Scout.NodeDisplayName(node)
	if kind == "ore" and displayName then
		return { displayName }
	end
	local names, seen = {}, {}
	local function Add(name)
		if name and not seen[name] then
			seen[name] = true
			names[#names + 1] = name
		end
	end
	if displayName then
		Add(displayName)
	end
	for _, name in ipairs(CollectNodeItemNames(node, false)) do
		Add(name)
	end
	if #names == 0 then
		local fallback = NodeFallbackName(node)
		if fallback ~= KindLabel(kind) then
			Add(fallback)
		end
	end
	return names
end

function Scout.ParseFilter(filter)
	if type(filter) ~= "string" or filter == "" then
		return nil, nil
	end
	local kind, target = filter:match("^(%a+):(.+)$")
	if (kind == "herb" or kind == "ore") and target ~= "" then
		return kind, target
	end
	return nil, nil
end

function Scout.MatchesFilter(node, filter)
	local filterKind, target = Scout.ParseFilter(filter)
	if not filterKind then
		return true
	end
	if node[4] ~= filterKind then
		return false
	end
	local displayName = Scout.NodeDisplayName(node)
	if displayName and displayName == target then
		return true
	end
	for _, name in ipairs(CollectNodeItemNames(node, false)) do
		if name == target then
			return true
		end
	end
	return NodeFallbackName(node) == target
end

function Scout.ShouldShowNode(node, db)
	if not (db and db.gatherMap) then
		return false
	end
	local filterKind = Scout.ParseFilter(db.gatherFilter)
	if filterKind then
		local optKey = KIND_OPTIONS[filterKind]
		if optKey and db[optKey] == false then
			return false
		end
		return Scout.MatchesFilter(node, db.gatherFilter)
	end
	local optKey = KIND_OPTIONS[node[4]]
	if optKey and db[optKey] == false then
		return false
	end
	return true
end

-- Distinct collected herb or ore names across all maps, sorted alphabetically (with umlaut folding).
function Scout.CollectedNames(kind, currentMapID)
	local byName = {}
	for mapID, nodes in pairs(type(ns.db.gatherNodes) == "table" and ns.db.gatherNodes or {}) do
		for _, node in ipairs(nodes) do
			if node[4] == kind then
				for _, name in ipairs(Scout.NodeFilterNames(node)) do
					local entry = byName[name]
					if not entry then
						entry = { name = name, sortKey = FoldText(name), total = 0, mapCount = 0 }
						byName[name] = entry
					end
					entry.total = entry.total + 1
					if currentMapID and mapID == currentMapID then
						entry.mapCount = entry.mapCount + 1
					end
				end
			end
		end
	end
	local list = {}
	for _, entry in pairs(byName) do
		list[#list + 1] = entry
	end
	table.sort(list, function(a, b)
		if a.sortKey ~= b.sortKey then
			return a.sortKey < b.sortKey
		end
		return a.name < b.name
	end)
	return list
end

---------------------------------------------------------------------------
-- Gathering, fishing pools, and treasure chests
---------------------------------------------------------------------------
local function Nodes(mapID)
	if type(ns.db.gatherNodes) ~= "table" then ns.db.gatherNodes = {} end
	ns.db.gatherNodes[mapID] = ns.db.gatherNodes[mapID] or {}
	return ns.db.gatherNodes[mapID]
end

local function PlayerMapPosition()
	local mapID = ns.Number(C_Map.GetBestMapForUnit("player"))
	if not mapID then return end
	local position = C_Map.GetPlayerMapPosition(mapID, "player")
	local x, y = position and ns.Number(position.x), position and ns.Number(position.y)
	if not (x and y) or (x == 0 and y == 0) then return end
	return mapID, x, y
end

local function StoreNodeItems(node, items, itemNames, filterKind)
	node.items = node.items or {}
	local count = 0
	for _ in pairs(node.items) do
		count = count + 1
	end
	for _, itemID in ipairs(items or {}) do
		local keep = not filterKind or ItemKind(itemID) == filterKind
		if keep and (node.items[itemID] ~= nil or count < MAX_NODE_ITEMS) then
			if node.items[itemID] == nil then
				count = count + 1
			end
			local name = (itemNames and PlainText(itemNames[itemID])) or ItemName(itemID)
			node.items[itemID] = name or node.items[itemID] or false
		end
	end
end

local function ActiveCast()
	if lastCast and GetTime() - lastCast.time <= CAST_GRACE then
		return lastCast
	end
end

local function ActiveObjectHover()
	if lastObjectHover and GetTime() - lastObjectHover.time <= HOVER_GRACE then
		return lastObjectHover.name
	end
end

local function ActivePoolHover()
	if lastPoolHover and GetTime() - lastPoolHover.time <= POOL_HOVER_GRACE then
		return lastPoolHover.name
	end
end

local function OnObjectLoot(key, items, itemNames, meta)
	if not Scout.db.gatherRecord then return end
	local object = tonumber(key:match("^object:(%d+)$"))
	if not object then return end
	local cast = ActiveCast()
	local hovered = ActiveObjectHover()
	lastCast, lastObjectHover = nil, nil
	local kind, objectName = Scout.ClassifyObjectLoot(object, items, meta, cast, hovered)
	if not kind then return end
	local mapID, x, y = PlayerMapPosition()
	if not mapID then return end
	local node = Scout.AddNode(Nodes(mapID), object, kind, x, y)
	if objectName then
		node.name = objectName
		RememberObjectName(object, objectName)
	end
	if type(meta) == "table" and meta.hasMoney then
		node.hasMoney = true
	end
	local stamp = Timestamp()
	if stamp then
		node.lastSeen = stamp
	end
	local filterKind = (kind == "herb" or kind == "ore") and kind or nil
	StoreNodeItems(node, items, itemNames, filterKind)
	ns.MapSymbols.Refresh()
end

local function OnFishingLoot(objectID, items, itemNames, meta)
	if not Scout.db.gatherRecord then return end
	local hasMoney = type(meta) == "table" and meta.hasMoney == true
	if #(items or {}) == 0 and not hasMoney then return end
	local object = ns.Number(objectID, 0)
	if object == BOBBER_OBJECT then object = 0 end
	local mapID, x, y = PlayerMapPosition()
	if not mapID then return end
	local poolName = ActivePoolHover()
	if not poolName and object > 0 then
		local shipped = ns.LootData and ns.LootData.names and PlainText(ns.LootData.names["object:" .. object])
		if shipped and shipped ~= "?" then
			poolName = shipped
		end
	end
	local node = Scout.AddNode(Nodes(mapID), object, "fish", x, y)
	if poolName then
		node.name = poolName
		RememberObjectName(object, poolName)
	end
	if hasMoney then
		node.hasMoney = true
	end
	local stamp = Timestamp()
	if stamp then
		node.lastSeen = stamp
	end
	StoreNodeItems(node, items, itemNames, nil)
	ns.MapSymbols.Refresh()
end

local function OnSpellSent(_, _, unit, target, castGUID, spellID)
	if ns.Secret(unit) or unit ~= "player" then return end
	local id = ns.Number(spellID)
	local kind = CastKind(id)
	if not kind then
		lastCast = nil
		return
	end
	lastCast = {
		spellID = id,
		kind = kind,
		target = PlainText(target),
		castGUID = not ns.Secret(castGUID) and castGUID or nil,
		time = GetTime(),
	}
end

local function OnSpellFailed(_, _, unit, castGUID)
	if lastCast and not ns.Secret(unit) and unit == "player" and not ns.Secret(castGUID) and castGUID == lastCast.castGUID then
		lastCast = nil
	end
end

local function OnObjectTooltip(tooltip)
	if not (Scout.db and Scout.db.gatherRecord) or tooltip ~= GameTooltip or tooltip:IsForbidden() then
		return
	end
	local first = GameTooltipTextLeft1
	local name = first and first.GetText and PlainText(first:GetText())
	if not name then
		return
	end
	local now = GetTime()
	lastObjectHover = { name = name, time = now }
	if MatchesKeyword(name, POOL_KEYWORDS) then
		lastPoolHover = { name = name, time = now }
	end
end

---------------------------------------------------------------------------
-- World map symbols & Shift-gated tooltip details
---------------------------------------------------------------------------
function Scout.ShowsDetails()
	local shiftOnly = not Scout.db or Scout.db.gatherTooltipShift ~= false
	if not shiftOnly then
		return true
	end
	return type(IsShiftKeyDown) == "function" and IsShiftKeyDown() and true or false
end

local function FormatCoord(value)
	local text = ("%.1f"):format(value)
	return decimalComma and (text:gsub("%.", ",")) or text
end

local function CountLine(kind, count)
	if kind == "fish" then
		return L.SCOUT_FISHED:format(count)
	elseif kind == "chest" then
		return L.SCOUT_OPENED:format(count)
	end
	return L.SCOUT_GATHERED:format(count)
end

local function NodeTooltip(tooltip, symbol)
	local node = symbol.data
	local kind = node[4]
	local displayName = Scout.NodeDisplayName(node)
	local itemNames = CollectNodeItemNames(node, true)
	local legacyMaterialsAsTitle = (kind == "herb" or kind == "ore") and not displayName

	if legacyMaterialsAsTitle then
		if #itemNames == 0 then
			itemNames[1] = NodeFallbackName(node)
		end
		for _, name in ipairs(itemNames) do
			tooltip:AddLine(name, 1, 1, 1)
		end
	else
		tooltip:AddLine(displayName or NodeFallbackName(node), 1, 1, 1)
	end
	tooltip:AddLine(CountLine(kind, node[5] or 1), 0.7, 0.7, 0.7)

	if not Scout.ShowsDetails() then
		return
	end
	local nc = NORMAL_FONT_COLOR
	local nr, ng, nb = nc and nc.r or 1, nc and nc.g or 0.82, nc and nc.b or 0
	tooltip:AddLine(L.SCOUT_DETAIL_KIND:format(KindLabel(kind)), 0.8, 0.8, 0.8)
	tooltip:AddLine(L.SCOUT_DETAIL_COORDS:format(FormatCoord((node[1] or 0) * 100), FormatCoord((node[2] or 0) * 100)), 0.8, 0.8, 0.8)
	if type(node.lastSeen) == "number" and node.lastSeen > 0 then
		tooltip:AddLine(L.SCOUT_DETAIL_LAST_SEEN:format(date(L.SCOUT_DATE, node.lastSeen)), 0.7, 0.7, 0.7)
	end
	if type(node[3]) == "number" and node[3] > 0 then
		tooltip:AddLine(L.SCOUT_DETAIL_OBJECT:format(node[3]), 0.6, 0.6, 0.6)
	end
	if not legacyMaterialsAsTitle and (#itemNames > 0 or node.hasMoney) then
		GameTooltip_AddBlankLineToTooltip(tooltip)
		tooltip:AddLine(L.SCOUT_DETAIL_LOOT, nr, ng, nb)
		local shown = math.min(#itemNames, MAX_TOOLTIP_ITEMS)
		for i = 1, shown do
			tooltip:AddLine(itemNames[i], 1, 1, 1, true, 8)
		end
		if #itemNames > shown then
			tooltip:AddLine(L.SCOUT_DETAIL_MORE:format(#itemNames - shown), 0.7, 0.7, 0.7, true, 8)
		end
		if node.hasMoney then
			tooltip:AddLine(L.SCOUT_DETAIL_COINS, 0.9, 0.82, 0.4, true, 8)
		end
	end
end

local function OnModifierChanged(_, _, key)
	if ns.Secret(key) or (key ~= "LSHIFT" and key ~= "RSHIFT") then
		return
	end
	if not GameTooltip or GameTooltip:IsForbidden() or not GameTooltip:IsShown() then
		return
	end
	local owner = GameTooltip.GetOwner and GameTooltip:GetOwner()
	if ns.Secret(owner) or type(owner) ~= "table" or (owner.IsForbidden and owner:IsForbidden()) then
		return
	end
	local symbol = owner.symbol
	if type(symbol) ~= "table" or symbol.tooltip ~= NodeTooltip then
		return
	end
	GameTooltip:SetOwner(owner, symbol.hover and "ANCHOR_CURSOR_RIGHT" or "ANCHOR_RIGHT")
	NodeTooltip(GameTooltip, symbol)
	GameTooltip:Show()
end

ns.MapSymbols.AddSource(function(mapID, add)
	local db = Scout.db
	local nodes = db and db.gatherMap and type(ns.db.gatherNodes) == "table" and ns.db.gatherNodes[mapID]
	for _, node in ipairs(nodes or {}) do
		if Scout.ShouldShowNode(node, db) then
			add(node[1], node[2], { kind = "gather", nodeKind = node[4], texture = ICONS[node[4]] or ICONS.ore,
				size = 14, round = true, data = node, mapID = mapID, tooltip = NodeTooltip })
		end
	end
end)

---------------------------------------------------------------------------
-- World map filter menu (under "Zusätze" via ns.AddSortedMenuEntries)
---------------------------------------------------------------------------
local function AddCategoryCheckbox(parent, text, kind, key, desc)
	local function IsShownKind()
		if not (Scout.db.gatherMap and Scout.db[key] ~= false) then
			return false
		end
		local filterKind = Scout.ParseFilter(Scout.db.gatherFilter)
		return not filterKind or filterKind == kind
	end
	local box = parent:CreateCheckbox(text, IsShownKind, function()
		local filterKind = Scout.ParseFilter(Scout.db.gatherFilter)
		if filterKind and filterKind ~= kind then
			ns.SetOption("Scout", "gatherFilter", "")
			if not Scout.db.gatherMap then
				ns.SetOption("Scout", "gatherMap", true)
			end
			ns.SetOption("Scout", key, true)
			return
		end
		local on = not IsShownKind()
		if on and not Scout.db.gatherMap then
			ns.SetOption("Scout", "gatherMap", true)
		end
		ns.SetOption("Scout", key, on)
	end)
	if desc and box and box.SetTooltip then
		box:SetTooltip(function(tip)
			GameTooltip_SetTitle(tip, text)
			GameTooltip_AddNormalLine(tip, desc)
		end)
	end
	return box
end

local function AddResourceFilterSubmenu(parent, buttonText, titleText, kind, kindOption, currentMapID)
	local sub = parent:CreateButton(buttonText)
	if sub and sub.SetTooltip then
		sub:SetTooltip(function(tip)
			GameTooltip_SetTitle(tip, buttonText)
			local activeKind, activeName = Scout.ParseFilter(Scout.db.gatherFilter)
			if activeKind == kind and activeName then
				GameTooltip_AddNormalLine(tip, L.SCOUT_FILTER_ACTIVE:format(activeName))
			else
				GameTooltip_AddNormalLine(tip, L.SCOUT_FILTER_DESC)
			end
		end)
	end
	sub:CreateTitle(titleText)
	ns.CreateMenuRadio(sub, L.SCOUT_FILTER_ALL, function()
		return Scout.ParseFilter(Scout.db.gatherFilter) == nil
	end, function()
		ns.SetOption("Scout", "gatherFilter", "")
	end)
	local entries = Scout.CollectedNames(kind, currentMapID)
	if #entries == 0 then
		local empty = sub:CreateButton(L.SCOUT_FILTER_EMPTY, function() end)
		if empty and empty.SetEnabled then
			empty:SetEnabled(false)
		end
		return
	end
	if #entries > 12 and sub.SetScrollMode then
		sub:SetScrollMode(280)
	end
	for _, entry in ipairs(entries) do
		local label = entry.mapCount > 0 and L.SCOUT_FILTER_ITEM_COUNT:format(entry.name, entry.mapCount) or entry.name
		local filterValue = kind .. ":" .. entry.name
		ns.CreateMenuRadio(sub, label, function()
			return Scout.db.gatherFilter == filterValue
		end, function()
			if not Scout.db.gatherMap then
				ns.SetOption("Scout", "gatherMap", true)
			end
			if Scout.db[kindOption] == false then
				ns.SetOption("Scout", kindOption, true)
			end
			ns.SetOption("Scout", "gatherFilter", filterValue)
		end)
	end
end

ns.AddMapFilterEntry(function(root)
	local gather = ns.CreateOptionCheckbox(root, L.SCOUT_MAP_MENU, "Scout", "gatherMap", L.SCOUT_MAP_MENU_DESC)
	AddCategoryCheckbox(gather, L.SCOUT_MAP_HERBS, "herb", "gatherHerbs", L.SCOUT_MAP_HERBS_DESC)
	AddCategoryCheckbox(gather, L.SCOUT_MAP_ORE, "ore", "gatherOre", L.SCOUT_MAP_ORE_DESC)
	AddCategoryCheckbox(gather, L.SCOUT_MAP_FISHING, "fish", "gatherFishing", L.SCOUT_MAP_FISHING_DESC)
	AddCategoryCheckbox(gather, L.SCOUT_MAP_CHESTS, "chest", "gatherChests", L.SCOUT_MAP_CHESTS_DESC)
	ns.CreateOptionCheckbox(gather, L.SCOUT_TOOLTIP_SHIFT, "Scout", "gatherTooltipShift", L.SCOUT_TOOLTIP_SHIFT_DESC)
	local currentMapID = WorldMapFrame and WorldMapFrame.IsShown and WorldMapFrame:IsShown()
		and WorldMapFrame.GetMapID and ns.Number(WorldMapFrame:GetMapID()) or nil
	AddResourceFilterSubmenu(gather, L.SCOUT_FILTER_HERB, L.SCOUT_FILTER_HERB_TITLE, "herb", "gatherHerbs", currentMapID)
	AddResourceFilterSubmenu(gather, L.SCOUT_FILTER_ORE, L.SCOUT_FILTER_ORE_TITLE, "ore", "gatherOre", currentMapID)
	local _, activeName = Scout.ParseFilter(Scout.db.gatherFilter)
	if activeName then
		gather:CreateButton(L.SCOUT_FILTER_CLEAR:format(activeName), function()
			ns.SetOption("Scout", "gatherFilter", "")
		end)
	end
end)

---------------------------------------------------------------------------
-- Rare creatures
---------------------------------------------------------------------------
local FOCUS_MACRO = "/focus [@target,nocombat,exists,nodead]"
local rareFocusButton, pendingRare, focusUpdateQueued, trackingRare

local function UnitMatches(unit, guid)
	local current = UnitGUID(unit)
	return not ns.Secret(current) and current == guid
end

local function RareStillPresent()
	if not pendingRare or not UnitMatches(pendingRare.unit, pendingRare.guid) then return false end
	local dead = UnitIsDead(pendingRare.unit)
	return not ns.Secret(dead) and not dead
end

local function GetRareMacro()
	return UnitMatches("target", pendingRare.guid) and FOCUS_MACRO or pendingRare.targetMacro
end

local function RefreshRareFocus()
	if focusUpdateQueued then return end
	focusUpdateQueued = true
	ns.RunOutOfCombat(function()
		focusUpdateQueued = false
		if not RareStillPresent() or UnitMatches("focus", pendingRare.guid) then pendingRare = nil end
		local track = pendingRare ~= nil
		if trackingRare ~= track then
			trackingRare = track
			Scout:ToggleEvent("PLAYER_TARGET_CHANGED", track, RefreshRareFocus)
			Scout:ToggleEvent("PLAYER_FOCUS_CHANGED", track, RefreshRareFocus)
			Scout:ToggleEvent("PLAYER_REGEN_ENABLED", track, RefreshRareFocus)
			Scout:ToggleEvent("UNIT_HEALTH", track, function(_, _, unit)
				if pendingRare and not ns.Secret(unit) and unit == pendingRare.unit and not RareStillPresent() then RefreshRareFocus() end
			end)
		end
		if not pendingRare and not rareFocusButton then return end

		if not rareFocusButton then
			local holder = CreateFrame("Frame", nil, UIParent)
			RegisterStateDriver(holder, "visibility", "[combat] hide; show")
			local button = CreateFrame("Button", nil, holder, "UIPanelButtonTemplate, SecureActionButtonTemplate")
			button:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 230)
			button:SetSize(180, 25)
			button:RegisterForClicks("LeftButtonUp")
			button:SetAttribute("useOnKeyDown", false)
			button:SetAttribute("type", "macro")
			button.rareName = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			button.rareName:SetPoint("BOTTOM", button, "TOP", 0, 3)
			button.rareName:SetWidth(270)
			button.rareName:SetWordWrap(false)
			button:HookScript("PreClick", ns.Measured("Scout: validate focus click", function(self)
				if InCombatLockdown() then return end
				if not RareStillPresent() or UnitMatches("focus", pendingRare.guid)
					or self:GetAttribute("macrotext") ~= GetRareMacro() then
					ns.RunOutOfCombat(function() self:SetAttribute("macrotext", nil) end)
				end
			end))
			button:HookScript("PostClick", ns.Measured("Scout: refresh focus button", RefreshRareFocus))
			rareFocusButton = button
		end

		-- Nameplate tokens can identify the rare in Lua, but cannot be used as action targets.
		-- Only focus the current target after checking that it has the rare's GUID.
		local macro = pendingRare and GetRareMacro()
		rareFocusButton:SetAttribute("macrotext", macro)
		rareFocusButton:SetText(macro == FOCUS_MACRO and L.SCOUT_FOCUS_BUTTON or L.SCOUT_TARGET_BUTTON)
		rareFocusButton.rareName:SetText(pendingRare and pendingRare.name or "")
		rareFocusButton:SetShown(macro ~= nil)
	end)
end

local function ClearRareFocus()
	if not pendingRare then return end
	pendingRare = nil
	RefreshRareFocus()
end

local function OnNameplateRemoved(_, _, unit)
	if pendingRare and not ns.Secret(unit) and pendingRare.unit == unit then ClearRareFocus() end
end

local function OnNameplate(_, _, unit)
	if ns.Secret(unit) or type(unit) ~= "string" then return end
	local classification, dead, guid = UnitClassification(unit), UnitIsDead(unit), UnitGUID(unit)
	if ns.Secret(classification) or ns.Secret(dead) or ns.Secret(guid) or not RARE[classification] or dead or not guid then
		return
	end
	local shouldAnnounce = Scout.ShouldAnnounce(guid, GetTime(), announced)
	local name = PlainText(UnitName(unit))
	if not name then return end
	if shouldAnnounce then
		local level = ns.Number(UnitLevel(unit))
		ns.PrintAlways(L.SCOUT_RARE, name, level and level > 0 and tostring(level) or "??")
		if Scout.db.rareSound then ns.AlertSounds.PlayWarning(Scout.db.rareSoundChoice) end
	end
	if Scout.db.rareFocus then
		local targetMacro
		if not name:find("[%c%[%];]") then targetMacro = "/targetexact [nocombat] " .. name end
		pendingRare = { unit = unit, guid = guid, name = name, targetMacro = targetMacro }
		RefreshRareFocus()
	end
end

local function SyncGatherEvents()
	local record = Scout.db.gatherRecord
	Scout:TogglePlayerEvent("UNIT_SPELLCAST_SENT", record, OnSpellSent)
	Scout:TogglePlayerEvent("UNIT_SPELLCAST_FAILED", record, OnSpellFailed)
	Scout:TogglePlayerEvent("UNIT_SPELLCAST_INTERRUPTED", record, OnSpellFailed)
	if not record then
		lastCast, lastObjectHover, lastPoolHover = nil, nil, nil
	end
	Scout:ToggleEvent("MODIFIER_STATE_CHANGED", Scout.db.gatherMap and Scout.db.gatherTooltipShift ~= false, OnModifierChanged)
end

local function SyncRareEvents()
	Scout:ToggleEvent("NAME_PLATE_UNIT_ADDED", Scout.db.rareAlert, OnNameplate)
	local showFocus = Scout.db.rareAlert and Scout.db.rareFocus
	Scout:ToggleEvent("NAME_PLATE_UNIT_REMOVED", showFocus, OnNameplateRemoved)
	Scout:ToggleEvent("PLAYER_LEAVING_WORLD", showFocus, ClearRareFocus)
	if not showFocus then ClearRareFocus() end
end

function Scout:OnOptionChanged()
	SyncRareEvents()
	SyncGatherEvents()
	if self.db.gatherMap then
		ns.MapSymbols.Setup()
	end
	ns.MapSymbols.Refresh()
end

function Scout:OnLogin()
	local sources = ns:GetModule("LootSources")
	sources.objectListeners[#sources.objectListeners + 1] = ns.Measured("Scout: object loot", OnObjectLoot)
	sources.fishingListeners[#sources.fishingListeners + 1] = ns.Measured("Scout: fishing loot", OnFishingLoot)
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType and Enum.TooltipDataType.Object then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, ns.Measured("Scout: object tooltip", OnObjectTooltip))
	end
	SyncRareEvents()
	SyncGatherEvents()
	ns.OnAddOnLoaded("Blizzard_WorldMap", function()
		if self.db.gatherMap then
			ns.MapSymbols.Setup()
		end
	end)
end

Scout.options = {
	{ key = "rareAlert", type = "toggle", name = L.SCOUT_RARE_OPTION, desc = L.SCOUT_RARE_OPTION_DESC },
	{ key = "rareFocus", type = "toggle", name = L.SCOUT_FOCUS_OPTION, desc = L.SCOUT_FOCUS_DESC, parent = "rareAlert" },
	{ key = "rareSound", type = "toggle", name = L.SCOUT_RARE_SOUND, parent = "rareAlert" },
	{ key = "rareSoundChoice", type = "dropdown", name = L.ITEMS_FULL_SOUND_CHOICE, parent = "rareSound",
		values = function() return ns.AlertSounds.WarningChoices() end },
	{ type = "button", name = L.ITEMS_FULL_SOUND_TEST, text = L.QUESTS_TEST,
		func = function() ns.AlertSounds.PlayWarning(Scout.db.rareSoundChoice) end },
	{ key = "gatherRecord", type = "toggle", name = L.SCOUT_GATHER_OPTION, desc = L.SCOUT_GATHER_OPTION_DESC },
	{ key = "gatherMap", type = "toggle", name = L.SCOUT_GATHER_MAP, desc = L.SCOUT_GATHER_MAP_DESC },
	{ key = "gatherHerbs", type = "toggle", name = L.SCOUT_MAP_HERBS, desc = L.SCOUT_MAP_HERBS_DESC, parent = "gatherMap", new = true },
	{ key = "gatherOre", type = "toggle", name = L.SCOUT_MAP_ORE, desc = L.SCOUT_MAP_ORE_DESC, parent = "gatherMap", new = true },
	{ key = "gatherFishing", type = "toggle", name = L.SCOUT_MAP_FISHING, desc = L.SCOUT_MAP_FISHING_DESC, parent = "gatherMap", new = true },
	{ key = "gatherChests", type = "toggle", name = L.SCOUT_MAP_CHESTS, desc = L.SCOUT_MAP_CHESTS_DESC, parent = "gatherMap", new = true },
	{ key = "gatherTooltipShift", type = "toggle", name = L.SCOUT_TOOLTIP_SHIFT, desc = L.SCOUT_TOOLTIP_SHIFT_DESC, parent = "gatherMap", new = true },
}
