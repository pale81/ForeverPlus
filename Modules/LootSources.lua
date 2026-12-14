-- Loot sources: where items drop. Every loot window counts once per source
-- (corpse or node) and once per item found there; item tooltips
-- show the best sources with their share. Data from the open Efficient Games
-- recordings (Data/LootEG.lua) plus the player's own windows, which can be
-- exported (/fp daten export) to complete a later update.
local _, ns = ...
local L = ns.L
local decimalComma = GetLocale() == "deDE"

local LootSources = ns:NewModule("LootSources", {
	title = L.LOOTSRC_TITLE,
	order = 11.8,
	defaults = {
		record = true,
		tooltip = true,
		unitLoot = true,
	},
})

local MAX_SOURCES = 3000   -- recorded sources
local MAX_ITEMS = 80       -- items per source
local TOOLTIP_SOURCES = 3
local TOOLTIP_DROPS = 20
local MIN_WINDOWS = 2      -- below this the unit tooltip says "seen once"
local MAX_LOCATIONS = 6    -- maps remembered per creature
local creatureDrops = {}
LootSources.objectListeners = {} -- fn("object:<id>", { itemID, ... }, { [itemID] = name }, meta) for each newly opened object
LootSources.fishingListeners = {} -- fn(objectID, { itemID, ... }, { [itemID] = name }, meta) for fishing loot windows
local NON_CORPSE_SPELLS = { [921] = true, [8613] = true, [8617] = true, [8618] = true, [10768] = true }
local CAST_GRACE = 6
local OBJECT_HOVER_GRACE = 8
local lastNonCorpseCast, lastLootCastGUID, lastObjectHover

---------------------------------------------------------------------------
-- Recording
---------------------------------------------------------------------------
-- "npc:<id>" or "object:<id>" of a loot source GUID; containers (item GUIDs
-- carry no item ID) and everything else are left out.
function LootSources.SourceKey(guid)
	local kind, id = ns.GuidParts(guid)
	if not id then
		return
	elseif kind == "Creature" then
		return "npc:" .. id
	elseif kind == "GameObject" then
		return "object:" .. id
	end
end

local function ItemID(link)
	if type(link) ~= "string" or ns.Secret(link) then
		return
	end
	return tonumber(link:match("item:(%d+)"))
end

local opened = {} -- GUIDs counted in this session
local fishingCaptured = false

local function ReadSlotSources(sources, itemID, itemName, isMoney, ...)
	if select("#", ...) == 0 then
		return false
	end
	for i = 1, select("#", ...), 2 do
		local guid = select(i, ...)
		local key = LootSources.SourceKey(guid)
		if not key then
			return false
		end
		local source = sources[guid]
		if not source then
			source = { key = key, items = {} }
			sources[guid] = source
		end
		if isMoney then
			source.hasMoney = true
		end
		if itemID then
			source.items[#source.items + 1] = itemID
			if itemName and key:sub(1, 7) == "object:" then
				source.itemNames = source.itemNames or {}
				source.itemNames[itemID] = itemName
			end
		end
	end
	return true
end

local function FirstGameObjectID(...)
	for i = 1, select("#", ...), 2 do
		local guid = select(i, ...)
		local kind, id = ns.GuidParts(guid)
		if kind == "GameObject" and id then
			return id, guid
		end
	end
end

local function ReadFishingWindow()
	local items, itemNames, hasMoney, objectID, objectGUID = {}, nil, false, nil, nil
	for slot = 1, ns.Number(GetNumLootItems(), 0) do
		local slotType = ns.Number(GetLootSlotType(slot))
		if slotType == Enum.LootSlotType.Item then
			local link = GetLootSlotLink(slot)
			local itemID = ItemID(link)
			if itemID then
				items[#items + 1] = itemID
				local itemName = link:match("|h%[(.+)%]|h")
				if itemName then
					itemNames = itemNames or {}
					itemNames[itemID] = itemName
				end
			end
		elseif slotType == Enum.LootSlotType.Money then
			hasMoney = true
		end
		if not objectID and GetLootSourceInfo then
			objectID, objectGUID = FirstGameObjectID(GetLootSourceInfo(slot))
		end
	end
	if #items == 0 and not hasMoney then
		return
	end
	return items, itemNames, hasMoney, objectID, objectGUID
end

-- An unreadable slot could hide a drop, so discard the whole incomplete snapshot.
local function ReadWindow()
	local sources = {}
	for slot = 1, ns.Number(GetNumLootItems(), 0) do
		local slotType = ns.Number(GetLootSlotType(slot))
		if not slotType or slotType == Enum.LootSlotType.None then
			return
		end
		local isItem = slotType == Enum.LootSlotType.Item
		local isMoney = slotType == Enum.LootSlotType.Money
		local link = isItem and GetLootSlotLink(slot)
		local itemID = isItem and ItemID(link)
		local itemName = itemID and link:match("|h%[(.+)%]|h")
		if (isItem and not itemID) or not ReadSlotSources(sources, itemID, itemName, isMoney, GetLootSourceInfo(slot)) then
			return
		end
	end
	return next(sources) and sources
end

function LootSources.Record(guid, key, items, name, location)
	local sources = ns.db.lootSources
	local entry = sources[key]
	if not entry then
		if LootSources.count >= MAX_SOURCES then
			return
		end
		LootSources.count = LootSources.count + 1
		entry = { windows = 0, items = {} }
		sources[key] = entry
	end
	opened[guid] = true
	entry.windows = entry.windows + 1
	if name and not entry.name then
		entry.name = name
	end
	if location then
		entry.locations = entry.locations or {}
		if #entry.locations < MAX_LOCATIONS and not tContains(entry.locations, location) then
			entry.locations[#entry.locations + 1] = location
		end
	end
	local known = 0
	for _ in pairs(entry.items) do
		known = known + 1
	end
	local seen = {}
	for _, id in ipairs(items) do
		if not seen[id] and (entry.items[id] or known < MAX_ITEMS) then
			seen[id] = true
			if not entry.items[id] then
				known = known + 1
			end
			entry.items[id] = (entry.items[id] or 0) + 1
		end
	end
	local cache = LootSources.merged
	if cache and cache.sourcesRef == sources then
		local ownByItem, byItem = cache.ownByItem, cache.byItem
		-- The merged index only needs invalidating when a source first records the item.
		for id in pairs(seen) do
			local list = ownByItem[id]
			if not list then
				list = {}
				ownByItem[id] = list
			end
			if not list[key] then
				list[key] = true
				byItem[id] = nil
			end
		end
	else
		LootSources.merged = nil
	end
	creatureDrops[key] = nil
end

local MAX_NAMES = 2000  -- learned names

-- Learns the name of a unit in the client language when its source is not
-- named yet or only by the shipped (English) name. Cheap: a lookup per event.
local function LearnName(unit)
	local key = LootSources.SourceKey(UnitGUID(unit))
	if not key or ns.db.lootNames[key] or ns.db.lootSources[key] and ns.db.lootSources[key].name then
		return
	end
	local names = ns.LootData and ns.LootData.names
	local known = names and names[key]
	if not known and not ns.db.lootSources[key] and not key:find("^npc:") then
		return
	end
	local name = UnitName(unit)
	if type(name) ~= "string" or ns.Secret(name) or name == "" then
		return
	end
	if LootSources.nameCount < MAX_NAMES and (known or ns.db.lootSources[key]) then
		ns.db.lootNames[key] = name
		LootSources.nameCount = LootSources.nameCount + 1
	end
end

LootSources.LearnName = LearnName

local function OnTargetChanged()
	LearnName("target")
end

local function OnMouseoverChanged()
	LearnName("mouseover")
end

local function OnSpellSent(_, _, unit, _, castGUID, spellID)
	if not ns.Secret(unit) and unit == "player" then
		local id = ns.Number(spellID)
		lastNonCorpseCast = id and NON_CORPSE_SPELLS[id] and GetTime() or nil
		lastLootCastGUID = lastNonCorpseCast and not ns.Secret(castGUID) and castGUID or nil
	end
end

local function OnSpellFailed(_, _, unit, castGUID)
	if lastLootCastGUID and not ns.Secret(unit) and unit == "player" and not ns.Secret(castGUID) and castGUID == lastLootCastGUID then
		lastNonCorpseCast, lastLootCastGUID = nil, nil
	end
end

-- Fast loot calls this before taking slots. The two loot events cover manual
-- looting, the game's auto-loot, and clients whose slots only appear on opening.
local function LootInstance()
	local _, instanceType, _, _, _, _, _, mapID = GetInstanceInfo()
	if not ns.Secret(instanceType) and (instanceType == "party" or instanceType == "raid") then
		mapID = ns.Number(mapID)
		return mapID and mapID > 0 and -mapID or nil
	end
end

local function ReadLootLocation(observations)
	-- Location reads must never stop fast loot. One player position serves all corpses in the window.
	local instanceOK, instance = pcall(LootInstance)
	local mapOK, uiMap = pcall(C_Map.GetBestMapForUnit, "player")
	uiMap = mapOK and ns.Number(uiMap)
	uiMap = uiMap and uiMap > 0 and uiMap or nil
	local mapID, x, y
	if uiMap and observations.db.record then
		local readable, map, playerX, playerY = pcall(observations.MapPosition, uiMap)
		if readable then mapID, x, y = map, playerX, playerY end
	end
	return instanceOK and instance or uiMap, mapID or false, x, y
end

function LootSources.CaptureWindow()
	if not LootSources.db.record or not GetLootSourceInfo then
		return
	end
	local fishing = IsFishingLoot and IsFishingLoot()
	if ns.Secret(fishing) then
		return
	end
	if fishing then
		if not fishingCaptured and #LootSources.fishingListeners > 0 then
			local ok, items, itemNames, hasMoney, objectID = pcall(ReadFishingWindow)
			if ok and items then
				fishingCaptured = true
				local meta = { hasMoney = hasMoney }
				for _, listener in ipairs(LootSources.fishingListeners) do
					pcall(listener, objectID or 0, items, itemNames, meta)
				end
			end
		end
		return
	end
	-- A restricted loot API call must not interrupt fast loot.
	local ok, sources = pcall(ReadWindow)
	if not ok or not sources then
		return
	end
	-- Pick Pocket and Skinning open loot on the same GUID as ordinary corpse loot.
	local nonCorpseLoot = lastNonCorpseCast and GetTime() - lastNonCorpseCast <= CAST_GRACE
	for _, unit in ipairs({ "target", "mouseover" }) do
		local guid = UnitGUID(unit)
		local source = not ns.Secret(guid) and sources[guid]
		if source and not source.name then
			local name = UnitName(unit)
			if type(name) == "string" and not ns.Secret(name) and name ~= "" then
				source.name = name
			end
		end
	end
	local observations = ns:GetModule("Observations")
	local hoverName = lastObjectHover and GetTime() - lastObjectHover.time <= OBJECT_HOVER_GRACE and lastObjectHover.name or nil
	local objectCount = 0
	for _, source in pairs(sources) do
		if source.key:sub(1, 7) == "object:" then
			objectCount = objectCount + 1
		end
	end
	local location, pointMap, x, y
	for guid, source in pairs(sources) do
		local npcID = tonumber(source.key:match("^npc:(%d+)$"))
		local isObject = source.key:sub(1, 7) == "object:"
		if isObject and objectCount == 1 and hoverName and not source.name then
			source.name = hoverName
		end
		if not opened[guid] and isObject then
			-- Other modules learn about opened nodes and chests; an error there must not stop fast loot.
			local meta = { hasMoney = source.hasMoney and true or false }
			for _, listener in ipairs(LootSources.objectListeners) do
				pcall(listener, source.key, source.items, source.itemNames, meta)
			end
		end
		if not opened[guid] and not (npcID and nonCorpseLoot) then
			if (npcID or isObject) and pointMap == nil then
				location, pointMap, x, y = ReadLootLocation(observations)
			end
			LootSources.Record(guid, source.key, source.items, source.name, (npcID or isObject) and location)
			if npcID then
				observations.Creature(npcID, pointMap, x, y)
			end
		end
	end
end

local function OnLootReady()
	-- Fast loot takes the snapshot itself, before mutating any of the slots.
	if not ns:GetModule("Items").db.fastLoot then
		LootSources.CaptureWindow()
	end
end

local function OnLootOpened(_, _, _, isFromItem)
	if not ns.Secret(isFromItem) and not isFromItem then
		LootSources.CaptureWindow()
	end
end

local function OnLootClosed()
	fishingCaptured = false
end

---------------------------------------------------------------------------
-- Lookup: shipped data and the player's own windows together
---------------------------------------------------------------------------
-- Lazy per-item merge cache: rebuilding all shipped items on every loot would allocate ~1.6 MB of tables.
local function EnsureMergeCache()
	local sources = ns.db.lootSources
	local shipped = ns.LootData and ns.LootData.items
	local cache = LootSources.merged
	if cache and cache.sourcesRef == sources and cache.shippedRef == shipped then
		return cache
	end
	local ownByItem = {}
	for key, entry in pairs(sources or {}) do
		for item in pairs(entry.items) do
			local list = ownByItem[item]
			if not list then
				list = {}
				ownByItem[item] = list
			end
			list[key] = true
		end
	end
	cache = {
		sourcesRef = sources,
		shippedRef = shipped,
		ownByItem = ownByItem,
		byItem = {},
	}
	LootSources.merged = cache
	return cache
end

local function MergedForItem(itemID)
	local cache = EnsureMergeCache()
	local cached = cache.byItem[itemID]
	if cached ~= nil then
		return cached or nil
	end
	local shippedRows = cache.shippedRef and cache.shippedRef[itemID]
	local ownRows = cache.ownByItem[itemID]
	if not shippedRows and not ownRows then
		cache.byItem[itemID] = false
		return nil
	end
	local list = {}
	if shippedRows then
		for _, row in ipairs(shippedRows) do
			list[row[1]] = { drops = row[2], windows = row[3] }
		end
	end
	for key in pairs(ownRows or {}) do
		if not list[key] then
			list[key] = { drops = 0, windows = 0 }
		end
	end
	cache.byItem[itemID] = list
	return list
end

local shippedLookupRef, shippedLookup = nil, {}

-- Whether the recordings (shipped and own) have the item dropping from the source ("npc:<id>").
function LootSources.DropsFrom(itemID, key)
	local own = ns.db.lootSources and ns.db.lootSources[key]
	if own and own.items and own.items[itemID] then
		return true
	end
	local shipped = ns.LootData and ns.LootData.items
	local rows = shipped and shipped[itemID]
	if not rows then
		return false
	end
	if shippedLookupRef ~= shipped then
		shippedLookupRef, shippedLookup = shipped, {}
	end
	local lookup = shippedLookup[itemID]
	if not lookup then
		lookup = {}
		for _, row in ipairs(rows) do
			lookup[row[1]] = true
		end
		shippedLookup[itemID] = lookup
	end
	return lookup[key] == true
end

-- The best sources of an item: { { key, drops, windows }, ... } by share.
function LootSources.Sources(itemID)
	local list = MergedForItem(itemID)
	if not list then
		return {}
	end
	local sorted = {}
	for key, row in pairs(list) do
		-- Include all local windows, even when none has yielded this shipped item.
		local own = ns.db.lootSources[key]
		sorted[#sorted + 1] = {
			key = key, drops = row.drops + (own and own.items[itemID] or 0),
			windows = row.windows + (own and own.windows or 0), multiple = row.drops > row.windows,
		}
	end
	-- By the lower end of the share (95 % interval): 40 of 60 windows are a better
	-- hint than 2 of 2.
	for _, source in ipairs(sorted) do
		local n, p = source.windows, source.drops / source.windows
		local z2 = 1.96 * 1.96
		source.score = not source.multiple and p <= 1
			and (p + z2 / (2 * n) - 1.96 * math.sqrt((p * (1 - p) + z2 / (4 * n)) / n)) / (1 + z2 / n) or -1
	end
	table.sort(sorted, function(a, b)
		if a.score ~= b.score then
			return a.score > b.score
		end
		if a.windows ~= b.windows then
			return a.windows > b.windows
		end
		return a.key < b.key
	end)
	return sorted
end

local function Text(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value ~= "?" and value or nil
end

local function GermanBossName(key)
	local data = ns.LootData
	local name = data and data.names and data.names[key]
	local locations = data and data.locations and data.locations[key]
	local instances = ns.DungeonJournalData and ns.DungeonJournalData.instances
	if not (name and locations and instances) then return end
	for _, location in ipairs(locations) do
		local entry = location < 0 and instances[-location]
		for _, boss in ipairs(entry and entry.bosses or {}) do
			if boss[2] == name then return Text(boss[3]) end
		end
	end
end

local function GermanName(key, kind, id)
	local translated = ns.LootData and ns.LootData.namesDE and ns.LootData.namesDE[key]
		or ns.LootNamesDE and ns.LootNamesDE[key]
	if translated or (kind ~= "npc" and kind ~= "object") then return translated end
	if kind == "npc" then
		local boss = GermanBossName(key)
		if boss then return boss end
	end
	local lib = ns.QuestieDB.Get()
	local tableName = kind == "npc" and "Npc" or "Object"
	local l10n, entity = lib and lib.l10n, lib and lib[tableName]
	if l10n and l10n.currentLocale == "deDE" and type(l10n.GetProvenance) == "function"
		and entity and type(entity.Get) == "function" and l10n.GetProvenance(tableName, id, "name") then
		return Text(entity.Get(id, "name"))
	end
end

local function SourceName(key)
	local own = ns.db.lootSources[key]
	local kind, id = key:match("^(%a+):(%d+)$")
	local numID = tonumber(id)
	local name = decimalComma and GermanName(key, kind, numID) or nil
	name = name or Text(own and own.name) or Text(ns.db.lootNames[key])
	if not name and kind == "npc" then
		local npc = ns:GetModule("Observations").Npc(numID)
		name = Text(npc and npc.name)
	end
	if not name and kind == "item" then
		name = Text(C_Item.GetItemNameByID(numID))
	end
	if not name and kind == "object" and numID then
		local lib = ns.QuestieDB.Get()
		local object = lib and lib.Object
		if object and type(object.Get) == "function" then
			name = Text(object.Get(numID, "name"))
		end
	end
	name = name or ns.LootData and ns.LootData.names and Text(ns.LootData.names[key])
	if name then
		return name
	end
	return kind == "npc" and L.LOOTSRC_NPC:format(id) or kind == "object" and L.LOOTSRC_OBJECT:format(id)
		or kind == "item" and L.LOOTSRC_ITEM:format(id) or key
end

LootSources.SourceName = SourceName

function LootSources.InstanceLocation(id)
	local entry = ns.DungeonJournalData and ns.DungeonJournalData.instances[id]
	local kind = entry and entry.kind or ns.Instances and ns.Instances[id]
	local name = entry and (decimalComma and entry.name[2] or entry.name[1]) or Text(GetRealZoneText(id))
	if not name then return end
	local format = kind == "raid" and L.LOOTSRC_LOCATION_RAID
		or kind == "dungeon" and L.LOOTSRC_LOCATION_DUNGEON or L.LOOTSRC_LOCATION_INSTANCE
	return format:format(name)
end

local function SourceLocation(key, compact)
	local places, seen = {}, {}
	local function Add(location)
		if not location or location == 0 then return end
		local label
		if location < 0 then
			label = LootSources.InstanceLocation(-location)
		else
			local info = C_Map.GetMapInfo(location)
			local name = not ns.Secret(info) and info and Text(info.name)
			label = name and (compact and name or L.LOOTSRC_LOCATION_ZONE:format(name))
		end
		if label and not seen[label] then
			seen[label] = true
			places[#places + 1] = label
		end
	end
	local shipped = ns.LootData and ns.LootData.locations and ns.LootData.locations[key]
	local own = ns.db.lootSources[key]
	for _, location in ipairs(shipped or {}) do Add(location) end
	for _, location in ipairs(own and own.locations or {}) do Add(location) end
	local npcID = tonumber(key:match("^npc:(%d+)$"))
	if npcID and #places == 0 then
		for _, point in ipairs(ns:GetModule("Observations").CreaturePoints(npcID)) do Add(point[1]) end
	end
	return #places > 0 and table.concat(places, " · ") or npcID and L.LOOTSRC_LOCATION_UNKNOWN or nil
end

LootSources.SourceLocation = SourceLocation

function LootSources.DropChance(drops, windows, multiple)
	if multiple or not windows or windows <= 0 or drops > windows then
		return L.LOOTSRC_CHANCE_UNKNOWN
	end
	local rate = drops / windows * 100
	if rate > 0 and rate < 0.1 then return L.LOOTSRC_UNIT_BELOW end
	local tenths = math.floor(rate * 10 + 0.5)
	if tenths == 1000 and drops < windows then return L.LOOTSRC_CHANCE_NEAR_FULL end
	if tenths % 10 == 0 then return L.LOOTSRC_CHANCE_WHOLE:format(tenths / 10) end
	local share = L.LOOTSRC_UNIT_PERCENT:format(tenths / 10)
	return decimalComma and (share:gsub("%.", ",")) or share
end

-- A section of the extra block of item tooltips: a heading and the best sources.
ns.AddItemSection(20, function(data)
	if not LootSources.db.tooltip then
		return
	end
	local id = data and ns.Number(data.id)
	local sources = id and LootSources.Sources(id)
	if not sources or #sources == 0 then
		return
	end
	local lines = { { left = L.LOOTSRC_HEADER, right = L.LOOTSRC_HEADER_CHANCE, lc = { 1, 0.82, 0 }, rc = { 0.7, 0.7, 0.7 } } }
	for i = 1, math.min(TOOLTIP_SOURCES, #sources) do
		local source = sources[i]
		local chance = LootSources.DropChance(source.drops, source.windows, source.multiple)
		lines[#lines + 1] = { left = SourceName(source.key), right = chance, lc = { 1, 1, 1 }, rc = { 1, 1, 1 }, wrap = true, indent = 8 }
		local sample = ("%d/%d"):format(source.drops, source.windows)
		local place = SourceLocation(source.key, true)
		lines[#lines + 1] = { left = (place and place .. " · " or "") .. sample, lc = { 0.7, 0.7, 0.7 }, wrap = true, indent = 16 }
	end
	if #sources > TOOLTIP_SOURCES then
		lines[#lines + 1] = { left = L.LOOTSRC_MORE:format(#sources - TOOLTIP_SOURCES), lc = { 0.7, 0.7, 0.7 }, wrap = true, indent = 8 }
	end
	return lines
end)

---------------------------------------------------------------------------
-- Loot of the creature under the cursor
---------------------------------------------------------------------------
local shippedByCreature

local function CreatureDrops(key)
	if creatureDrops[key] then
		return creatureDrops[key]
	end
	if not shippedByCreature then
		shippedByCreature = {}
		for item, rows in pairs(ns.LootData and ns.LootData.items or {}) do
			for _, row in ipairs(rows) do
				local source = row[1]
				if source:sub(1, 4) == "npc:" then
					local entry = shippedByCreature[source] or { windows = row[3], items = {} }
					entry.items[item] = row[2]
					shippedByCreature[source] = entry
				end
			end
		end
	end
	local shipped, own = shippedByCreature[key], ns.db.lootSources[key]
	if not shipped and not (own and next(own.items)) then
		return
	end
	local rows = {}
	for item, drops in pairs(shipped and shipped.items or {}) do
		rows[#rows + 1] = { id = item, drops = drops + (own and own.items[item] or 0) }
	end
	for item, drops in pairs(own and own.items or {}) do
		if not shipped or not shipped.items[item] then
			rows[#rows + 1] = { id = item, drops = drops }
		end
	end
	table.sort(rows, function(a, b)
		if a.drops ~= b.drops then
			return a.drops > b.drops
		end
		return a.id < b.id
	end)
	rows.windows = (shipped and shipped.windows or 0) + (own and own.windows or 0)
	rows.ownWindows = own and own.windows or 0
	creatureDrops[key] = rows
	return rows
end

LootSources.CreatureDrops = CreatureDrops

local function MouseoverCreatureKey(data)
	local guid = data and data.guid
	local kind, id = ns.GuidParts(guid)
	if kind ~= "Creature" or not id then
		return
	end
	local mouseover = UnitGUID("mouseover")
	if ns.Secret(mouseover) or mouseover ~= guid then
		return
	end
	local attackable = UnitCanAttack("player", "mouseover")
	if not ns.Secret(attackable) and attackable == true then
		return "npc:" .. id
	end
end

local requestedItems, pendingItems = {}, {}
local lootTooltipData, itemRefreshQueued

function LootSources.ShouldRefreshUnitLoot(data)
	return not ns.Secret(data) and data
		and (data == lootTooltipData or LootSources.db.unitLoot and MouseoverCreatureKey(data) ~= nil)
end

local function RefreshLoadedItems()
	itemRefreshQueued = false
	local tooltip = GameTooltip
	if not LootSources.db.unitLoot or not IsShiftKeyDown() or not tooltip:IsShown() or tooltip:IsForbidden() then
		return
	end
	local data = tooltip:GetPrimaryTooltipData()
	if not ns.Secret(data) and lootTooltipData == data and MouseoverCreatureKey(data) then
		ns.RefreshGameTooltip()
	end
end

local function OnItemData(_, _, itemID, success)
	if ns.Number(itemID) and pendingItems[itemID] then
		pendingItems[itemID] = nil
		if not ns.Secret(success) and success and not itemRefreshQueued then
			itemRefreshQueued = true
			ns.After("LootSources: loaded item names", 0, RefreshLoadedItems)
		end
	end
end

local function DropRate(drops, windows)
	-- The source can count several slots for one item in the same window.
	if drops > windows then
		return L.LOOTSRC_UNIT_COUNT:format(drops, windows)
	elseif windows < MIN_WINDOWS then
		return L.LOOTSRC_ONCE
	end
	local rate = drops / windows * 100
	local share = rate < 0.1 and L.LOOTSRC_UNIT_BELOW or L.LOOTSRC_UNIT_PERCENT:format(rate)
	if decimalComma then
		share = share:gsub("%.", ",")
	end
	return L.LOOTSRC_SHARE:format(share, drops, windows)
end

LootSources.DropRate = DropRate

local function OnUnitTooltip(tooltip, data)
	if not LootSources.db.unitLoot or tooltip ~= GameTooltip or tooltip:IsForbidden()
		or not IsShiftKeyDown() or ns.Secret(data) or data ~= tooltip:GetPrimaryTooltipData() then
		return
	end
	local key = MouseoverCreatureKey(data)
	if not key then
		return
	end
	lootTooltipData = data
	wipe(pendingItems)
	local rows = CreatureDrops(key)
	ns.AddTooltipSeparator(tooltip)
	tooltip:AddLine(L.LOOTSRC_UNIT_HEADER, 1, 0.82, 0)
	if not rows then
		tooltip:AddLine(L.LOOTSRC_UNIT_EMPTY, 0.7, 0.7, 0.7)
		return
	end
	if rows.ownWindows > 0 then
		tooltip:AddLine(L.LOOTSRC_UNIT_OWN_WINDOWS:format(rows.ownWindows), 0.7, 0.7, 0.7)
	end
	for i = 1, math.min(TOOLTIP_DROPS, #rows) do
		local row = rows[i]
		local name, _, quality = C_Item.GetItemInfo(row.id)
		if type(name) ~= "string" or ns.Secret(name) or name == "" then
			name = L.LOOTSRC_UNIT_ITEM:format(row.id)
			pendingItems[row.id] = true
			if not requestedItems[row.id] then
				requestedItems[row.id] = true
				C_Item.RequestLoadItemDataByID(row.id)
			end
		end
		quality = ns.Number(quality)
		local color = quality and ITEM_QUALITY_COLORS[quality]
		tooltip:AddDoubleLine(name, DropRate(row.drops, rows.windows), color and color.r or 1, color and color.g or 1,
			color and color.b or 1, 0.85, 0.85, 0.85, true)
	end
	if #rows > TOOLTIP_DROPS then
		tooltip:AddLine(L.LOOTSRC_UNIT_MORE:format(#rows - TOOLTIP_DROPS), 0.7, 0.7, 0.7)
	end
end

---------------------------------------------------------------------------
-- Export
---------------------------------------------------------------------------
function LootSources.ExportText(sources)
	local lines = { ns.ExportTag("loot"), L.LOOTSRC_EXPORT_HEADER }
	local keys = {}
	for key in pairs(sources) do
		keys[#keys + 1] = key
	end
	table.sort(keys)
	for _, key in ipairs(keys) do
		local entry = sources[key]
		local ids = {}
		for id in pairs(entry.items) do
			ids[#ids + 1] = id
		end
		table.sort(ids)
		local parts = {}
		for _, id in ipairs(ids) do
			parts[#parts + 1] = ("[%d] = %d"):format(id, entry.items[id])
		end
		lines[#lines + 1] = ("{ %q, %q, %d, { %s } },"):format(key, entry.name or "?", entry.windows, table.concat(parts, ", "))
	end
	return table.concat(lines, "\n")
end

ns.AddDataSection(function()
	return next(ns.db.lootSources) ~= nil and LootSources.ExportText(ns.db.lootSources) or nil
end, function()
	ns.db.lootSources = {}
	ns.db.lootNames = {}
	LootSources.nameCount = 0
	LootSources.count = 0
	LootSources.merged = nil
	wipe(creatureDrops)
end)

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
function LootSources:Apply()
	self:ToggleEvent("LOOT_OPENED", self.db.record, OnLootOpened)
	self:ToggleEvent("LOOT_READY", self.db.record, OnLootReady)
	self:ToggleEvent("LOOT_CLOSED", self.db.record, OnLootClosed)
	self:TogglePlayerEvent("UNIT_SPELLCAST_SENT", self.db.record, OnSpellSent)
	self:TogglePlayerEvent("UNIT_SPELLCAST_FAILED", self.db.record, OnSpellFailed)
	self:TogglePlayerEvent("UNIT_SPELLCAST_INTERRUPTED", self.db.record, OnSpellFailed)
	if not self.db.record then
		lastNonCorpseCast, lastLootCastGUID, lastObjectHover = nil, nil, nil
		fishingCaptured = false
	end
	self:ToggleEvent("PLAYER_TARGET_CHANGED", self.db.record, OnTargetChanged)
	self:ToggleEvent("UPDATE_MOUSEOVER_UNIT", self.db.record, OnMouseoverChanged)
	self:ToggleEvent("ITEM_DATA_LOAD_RESULT", self.db.unitLoot, OnItemData)
end

local function OnObjectTooltip(tooltip)
	if not (LootSources.db and LootSources.db.record) or tooltip ~= GameTooltip or tooltip:IsForbidden() then
		return
	end
	local first = GameTooltipTextLeft1
	local name = first and first.GetText and Text(first:GetText())
	if name then
		lastObjectHover = { name = name, time = GetTime() }
	end
end

function LootSources:OnInitialize()
	ns.db.lootSources = ns.db.lootSources or {}
	ns.db.lootNames = ns.db.lootNames or {}
	local names = 0
	for _ in pairs(ns.db.lootNames) do
		names = names + 1
	end
	self.nameCount = names
	local count = 0
	for _ in pairs(ns.db.lootSources) do
		count = count + 1
	end
	self.count = count
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, ns.Measured("LootSources: unit tooltip", OnUnitTooltip))
	if Enum.TooltipDataType and Enum.TooltipDataType.Object then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, ns.Measured("LootSources: object hover", OnObjectTooltip))
	end
end

function LootSources:OnLogin()
	self:Apply()
end

function LootSources:OnOptionChanged()
	self:Apply()
end

function LootSources:PrintStatus()
	local windows = 0
	for _, source in pairs(ns.db.lootSources) do
		windows = windows + source.windows
	end
	ns.PrintAlways(L.LOOTSRC_STATUS, self.db.record and YES or NO, self.count, windows)
end

LootSources.options = {
	{ key = "tooltip", type = "toggle", name = L.LOOTSRC_TOOLTIP, desc = L.LOOTSRC_TOOLTIP_DESC },
	{ key = "unitLoot", type = "toggle", name = L.LOOTSRC_UNIT_TOOLTIP, desc = L.LOOTSRC_UNIT_TOOLTIP_DESC },
	{ key = "record", type = "toggle", name = L.LOOTSRC_RECORD, desc = L.LOOTSRC_RECORD_DESC },
}
