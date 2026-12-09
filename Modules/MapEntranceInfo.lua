-- Instance entrance tooltip details: level range, approximate run duration,
-- character quest counts (in log / available), and BiS upgrade drops for the
-- current character (strict upgrades only, best per equipment slot).
local _, ns = ...
local L = ns.L
local QuestCalendar = ns.MapQuestCalendar

local Info = {}
ns.MapEntranceInfo = Info

local MAX_BIS_SINGLE = 5
local MAX_BIS_MERGED = 2

-- Approximate run durations in minutes ({ min, max }) for typical groups.
-- Rough reference values based on instance size, boss count and Classic/Forever runs.
Info.DURATIONS = {
	[33] = { 35, 50 },    -- Shadowfang Keep
	[34] = { 15, 25 },    -- Stormwind Stockade
	[36] = { 35, 50 },    -- Deadmines
	[43] = { 45, 60 },    -- Wailing Caverns
	[47] = { 40, 55 },    -- Razorfen Kraul
	[48] = { 40, 55 },    -- Blackfathom Deeps
	[70] = { 45, 65 },    -- Uldaman
	[90] = { 45, 65 },    -- Gnomeregan
	[109] = { 50, 75 },   -- Sunken Temple
	[129] = { 40, 55 },   -- Razorfen Downs
	[189] = { 25, 45 },   -- Scarlet Monastery (per wing)
	[209] = { 40, 55 },   -- Zul'Farrak
	[229] = { 50, 80 },   -- Blackrock Spire
	[230] = { 60, 120 },  -- Blackrock Depths
	[249] = { 15, 30 },   -- Onyxia's Lair
	[289] = { 50, 75 },   -- Scholomance
	[309] = { 90, 150 },  -- Zul'Gurub
	[329] = { 45, 75 },   -- Stratholme
	[349] = { 45, 75 },   -- Maraudon
	[389] = { 15, 25 },   -- Ragefire Chasm
	[409] = { 90, 150 },  -- Molten Core
	[429] = { 35, 55 },   -- Dire Maul (per wing)
	[469] = { 90, 150 },  -- Blackwing Lair
	[509] = { 60, 90 },   -- Ruins of Ahn'Qiraj
	[531] = { 120, 180 }, -- Ahn'Qiraj Temple
	[533] = { 120, 240 }, -- Naxxramas
	[2784] = { 45, 60 },  -- Demon Fall Canyon
	[2789] = { 15, 30 },  -- The Tainted Scar
	[2791] = { 15, 30 },  -- Storm Cliffs
	[2804] = { 15, 30 },  -- The Crystal Vale
	[2832] = { 30, 60 },  -- Nightmare Grove
	[2856] = { 90, 150 }, -- Scarlet Enclave
	[2875] = { 45, 75 },  -- Karazhan Crypts
	[2959] = { 40, 60 },  -- City of Dalaran
	[2970] = { 35, 50 },  -- The Drowned City
	[2974] = { 45, 60 },  -- Blackmaw Hold
	[2994] = { 30, 45 },  -- Alcaz Prison
	[2998] = { 25, 40 },  -- Excavation Site: Wetlands
	[2999] = { 35, 50 },  -- Ruins of Lordaeron
	[3001] = { 45, 70 },  -- The Shaper's Terrace
	[3039] = { 30, 45 },  -- Krol'dok Stronghold
	[3065] = { 20, 35 },  -- The Hall of Thanes
}

local requestedItems = {}
local questRewardIndex
local refreshFrame, pendingOwner, pendingSymbol, refreshQueued

local function Text(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then
		return value
	end
end

local function ColorHex(color)
	local r = type(color) == "table" and ns.Number(color.r) or 1
	local g = type(color) == "table" and ns.Number(color.g) or 1
	local b = type(color) == "table" and ns.Number(color.b) or 1
	return ("|cff%02x%02x%02x"):format(
		math.floor(math.max(0, math.min(1, r)) * 255 + 0.5),
		math.floor(math.max(0, math.min(1, g)) * 255 + 0.5),
		math.floor(math.max(0, math.min(1, b)) * 255 + 0.5)
	)
end

local function FormatHourNumber(minutes)
	if minutes % 60 == 0 then
		return tostring(minutes / 60)
	end
	local formatted = ("%.1f"):format(minutes / 60)
	if GetLocale() == "deDE" then
		formatted = formatted:gsub("%.", ",")
	end
	return formatted
end

function Info.FormatDuration(low, high)
	if not (type(low) == "number" and type(high) == "number" and low > 0 and high >= low) then
		return nil
	end
	if high >= 90 then
		return L.WORLDMAP_ENTRANCE_DURATION_HOURS:format(FormatHourNumber(low), FormatHourNumber(high))
	end
	return L.WORLDMAP_ENTRANCE_DURATION_MIN:format(low, high)
end

local function InstanceEntry(instanceID)
	local instances = ns.DungeonJournalData and ns.DungeonJournalData.instances
	return instances and instances[instanceID]
end

local function InstanceNames(instanceID, entry)
	local names = {}
	local clientName = Text(GetRealZoneText(instanceID))
	if clientName then names[clientName] = true end
	if entry and entry.name then
		if type(entry.name[1]) == "string" then names[entry.name[1]] = true end
		if type(entry.name[2]) == "string" then names[entry.name[2]] = true end
	end
	return names
end

function Info.FindInstanceByName(title)
	title = Text(title)
	if not title then
		return nil
	end
	local instances = ns.DungeonJournalData and ns.DungeonJournalData.instances
	if type(instances) ~= "table" then
		return nil
	end
	for instanceID, entry in pairs(instances) do
		if InstanceNames(instanceID, entry)[title] then
			return instanceID, entry
		end
	end
end

---------------------------------------------------------------------------
-- Quests (in log / available for this character)
---------------------------------------------------------------------------
local function HasMaskBit(mask, bitValue)
	return type(mask) == "number" and mask > 0 and math.floor(mask / bitValue) % 2 == 1
end

local function CompletedOrActive(questID)
	return C_QuestLog.IsQuestFlaggedCompleted(questID) or ns.Number(C_QuestLog.GetLogIndexForQuestID(questID), 0) > 0
end

local function CollectSkills(skills, ...)
	for i = 1, select("#", ...) do
		local index = select(i, ...)
		if index then
			local _, _, rank, _, _, _, skillLine = GetProfessionInfo(index)
			skillLine = ns.Number(skillLine)
			if skillLine then
				skills[skillLine] = ns.Number(rank, 0)
			end
		end
	end
	return skills
end

local function PlayerCriteria(lib)
	local level = ns.Number(UnitLevel("player"), 1)
	local _, _, classID = UnitClass("player")
	local _, _, raceID = UnitRace("player")
	classID, raceID = ns.Number(classID), ns.Number(raceID)
	local faction = UnitFactionGroup("player")
	if ns.Secret(faction) then faction = nil end
	local enum = type(lib) == "table" and lib.Enum
	local raceMask = type(enum) == "table" and type(enum.raceMaskById) == "table" and raceID and enum.raceMaskById[raceID]
	if not raceMask and raceID then
		raceMask = 2 ^ (raceID - 1)
	end
	local classMask = classID and 2 ^ (classID - 1)
	local skills = type(GetProfessions) == "function" and type(GetProfessionInfo) == "function"
		and CollectSkills({}, GetProfessions()) or nil
	return level, faction, classID, raceMask, classMask, skills
end

local function IsQuestAvailable(quest, bundled, calendar, playerLevel, raceMask, classMask, skills, faction)
	local id = quest[1]
	if CompletedOrActive(id) then
		return false
	end
	if calendar and QuestCalendar and QuestCalendar.Allows and not QuestCalendar.Allows(calendar, id) then
		return false
	end
	local qdb = bundled and bundled.Quest
	if qdb and type(qdb.Exists) == "function" and qdb.Exists(id) then
		local gate = qdb.Get(id, "startGate")
		if type(gate) == "number" and gate > 0 then
			local requiredLevel = math.floor(gate / 100000000000)
			if requiredLevel > 0 and playerLevel < requiredLevel then
				return false
			end
			local reqRace = math.floor((gate % 100000000) / 10000)
			local reqClass = gate % 10000
			if not ns.QuestieDB.MatchesQuestStartRace(reqRace, raceMask, faction) then
				return false
			end
			if reqClass ~= 0 and classMask and not HasMaskBit(reqClass, classMask) then
				return false
			end
		elseif type(quest[3]) == "number" and quest[3] > 0 and playerLevel < quest[3] then
			return false
		end
		local maxLevel = qdb.Get(id, "startMaxLevel")
		if type(maxLevel) == "number" and maxLevel > 0 and playerLevel > maxLevel then
			return false
		end
		local skill = qdb.Get(id, "startSkill")
		if type(skill) == "number" and skill > 0 and skills then
			local skillLine = math.floor(skill / 10000)
			local requiredSkill = skill % 10000
			if (skills[skillLine] or 0) < requiredSkill then
				return false
			end
		end
		local reqAny = qdb.Get(id, "startRequiresAny")
		if type(reqAny) == "table" then
			local anyFound, anyCompleted = false, false
			for _, reqID in ipairs(reqAny) do
				anyFound = true
				if C_QuestLog.IsQuestFlaggedCompleted(reqID) then
					anyCompleted = true
					break
				end
			end
			if anyFound and not anyCompleted then
				return false
			end
		end
		local reqAll = qdb.Get(id, "startRequiresAll")
		if type(reqAll) == "table" then
			for _, reqID in ipairs(reqAll) do
				if not C_QuestLog.IsQuestFlaggedCompleted(reqID) then
					return false
				end
			end
		end
		local excluded = qdb.Get(id, "startExcluded")
		if type(excluded) == "table" then
			for _, exclID in ipairs(excluded) do
				if CompletedOrActive(exclID) then
					return false
				end
			end
		end
		local blockedBy = qdb.Get(id, "startBlockedBy")
		if blockedBy and CompletedOrActive(blockedBy) then
			return false
		end
		local parent = qdb.Get(id, "startParent")
		if parent and ns.Number(C_QuestLog.GetLogIndexForQuestID(parent), 0) <= 0 then
			return false
		end
		return true
	end
	if type(quest[3]) == "number" and quest[3] > 0 and playerLevel < quest[3] then
		return false
	end
	return true
end

local function CharacterQuests(instanceID, entry, faction, classID)
	local unique = {}
	for _, quest in ipairs(entry and entry.quests or {}) do
		local side, matchesClass = quest[2], not quest[4]
		for _, allowedClass in ipairs(quest[4] or {}) do
			matchesClass = matchesClass or classID == allowedClass
		end
		local matchesSide = not side or side == "-"
			or (side == "A" and faction == "Alliance")
			or (side == "H" and faction == "Horde")
		if matchesSide and matchesClass then
			unique[quest[1]] = quest
		end
	end
	local names = InstanceNames(instanceID, entry)
	local header
	local numEntries = C_QuestLog.GetNumQuestLogEntries and ns.Number(C_QuestLog.GetNumQuestLogEntries(), 0) or 0
	for index = 1, numEntries do
		local qinfo = C_QuestLog.GetInfo(index)
		if qinfo and not ns.Secret(qinfo.isHeader) then
			if qinfo.isHeader then
				header = Text(qinfo.title)
			elseif header and names[header] then
				local questID = ns.Number(qinfo.questID)
				if questID and questID > 0 and not unique[questID] then
					unique[questID] = { questID }
				end
			end
		end
	end
	return unique
end

function Info.QuestCounts(instanceID)
	local entry = InstanceEntry(instanceID)
	local bundled = ns.QuestieDB and ns.QuestieDB.Bundled and ns.QuestieDB.Bundled()
	local calendar = QuestCalendar and QuestCalendar.Read and QuestCalendar.Read()
	local playerLevel, faction, classID, raceMask, classMask, skills = PlayerCriteria(bundled)
	local unique = CharacterQuests(instanceID, entry, faction, classID)
	local inLog, available, total = 0, 0, 0
	for questID, quest in pairs(unique) do
		total = total + 1
		if not C_QuestLog.IsQuestFlaggedCompleted(questID) then
			local logIndex = ns.Number(C_QuestLog.GetLogIndexForQuestID(questID), 0)
			if logIndex > 0 then
				inLog = inLog + 1
			elseif IsQuestAvailable(quest, bundled, calendar, playerLevel, raceMask, classMask, skills, faction) then
				available = available + 1
			end
		end
	end
	return inLog, available, total, unique
end

function Info.AvailableQuests(instanceID)
	local entry = InstanceEntry(instanceID)
	if not entry then
		return {}
	end
	local bundled = ns.QuestieDB and ns.QuestieDB.Bundled and ns.QuestieDB.Bundled()
	local calendar = QuestCalendar and QuestCalendar.Read and QuestCalendar.Read()
	local playerLevel, faction, classID, raceMask, classMask, skills = PlayerCriteria(bundled)
	local unique = CharacterQuests(instanceID, entry, faction, classID)
	local list = {}
	for questID, quest in pairs(unique) do
		if IsQuestAvailable(quest, bundled, calendar, playerLevel, raceMask, classMask, skills, faction) then
			list[#list + 1] = {
				id = questID,
				level = quest[3],
				side = quest[2],
				fallbackName = quest[5],
			}
		end
	end
	return list
end

---------------------------------------------------------------------------
-- BiS upgrades obtainable in this instance (strict upgrades, best per slot)
---------------------------------------------------------------------------
local function QuestRewardsByQuest()
	if questRewardIndex then
		return questRewardIndex
	end
	questRewardIndex = {}
	local items = ns.QuestRewardsEG and ns.QuestRewardsEG.items
	if type(items) == "table" then
		for itemID, questIDs in pairs(items) do
			if type(questIDs) == "table" then
				for _, questID in ipairs(questIDs) do
					local list = questRewardIndex[questID]
					if not list then
						list = {}
						questRewardIndex[questID] = list
					end
					list[#list + 1] = itemID
				end
			end
		end
	end
	return questRewardIndex
end

local function BossName(boss)
	if GetLocale() == "deDE" and type(boss[3]) == "string" and boss[3] ~= "" then
		return boss[3]
	end
	return boss[2]
end

local function IsBetterCandidate(candidate, existing)
	if not existing then
		return true
	end
	if (candidate.state == true) ~= (existing.state == true) then
		return candidate.state == true
	end
	if candidate.gain ~= existing.gain then
		return candidate.gain > existing.gain
	end
	return candidate.id < existing.id
end

function Info.BestUpgrades(instanceID, characterQuests)
	local entry = InstanceEntry(instanceID)
	if not entry then
		return {}, 0, false
	end
	local journal = ns:GetModule("DungeonJournal")
	local candidates, seen, totalRecorded = {}, {}, 0
	local function AddCandidate(itemID, source)
		if type(itemID) ~= "number" or seen[itemID] then
			return
		end
		seen[itemID] = true
		totalRecorded = totalRecorded + 1
		local _, _, _, equipLoc = C_Item.GetItemInfoInstant(itemID)
		local slots = type(equipLoc) == "string" and equipLoc ~= "" and ns.EquipSlots and ns.EquipSlots(equipLoc)
		if slots and slots[1] then
			candidates[#candidates + 1] = { id = itemID, slot = slots[1], equipLoc = equipLoc, source = source }
		end
	end
	if journal and journal.BossLoot then
		for _, boss in ipairs(entry.bosses or {}) do
			local bossLabel = BossName(boss)
			for _, drop in ipairs(journal.BossLoot(boss)) do
				AddCandidate(drop.id, bossLabel)
			end
		end
	end
	local rewards = QuestRewardsByQuest()
	local questMap = characterQuests
	if not questMap then
		local _, faction, classID = PlayerCriteria(nil)
		questMap = CharacterQuests(instanceID, entry, faction, classID)
	end
	for questID in pairs(questMap) do
		if not C_QuestLog.IsQuestFlaggedCompleted(questID) then
			for _, itemID in ipairs(rewards[questID] or {}) do
				AddCandidate(itemID, L.WORLDMAP_ENTRANCE_BIS_QUEST)
			end
		end
	end

	local bySlot, loading = {}, 0
	local playerLevel = ns.Number(UnitLevel("player"), 1)
	for _, candidate in ipairs(candidates) do
		local name, link, quality, _, minLevel = C_Item.GetItemInfo(candidate.id)
		if type(link) ~= "string" or ns.Secret(link) then
			loading = loading + 1
			if not requestedItems[candidate.id] and C_Item.RequestLoadItemDataByID then
				requestedItems[candidate.id] = true
				C_Item.RequestLoadItemDataByID(candidate.id)
			end
		elseif ns.ItemLinkRating then
			local gain, block = ns.ItemLinkRating(link)
			if gain == nil then
				loading = loading + 1
			elseif type(gain) == "number" and gain > 0.01 and (block == "ok" or block == "level") then
				local reqLevel = ns.Number(minLevel, 0)
				local state = (block == "ok" and reqLevel <= playerLevel) and true or "later"
				local row = {
					id = candidate.id,
					name = Text(name) or link,
					link = link,
					quality = ns.Number(quality, 1),
					minLevel = reqLevel,
					slot = candidate.slot,
					equipLoc = candidate.equipLoc,
					source = candidate.source,
					gain = gain,
					state = state,
				}
				if IsBetterCandidate(row, bySlot[row.slot]) then
					bySlot[row.slot] = row
				end
			end
		end
	end
	local list = {}
	for _, row in pairs(bySlot) do
		list[#list + 1] = row
	end
	table.sort(list, IsBetterCandidate)
	return list, loading, totalRecorded > 0
end

---------------------------------------------------------------------------
-- Async tooltip refresh while pending item data finishes loading
---------------------------------------------------------------------------
local function StopRefreshWatch()
	pendingOwner, pendingSymbol = nil, nil
	if refreshFrame then
		refreshFrame:UnregisterEvent("ITEM_DATA_LOAD_RESULT")
	end
end

local function WatchItemLoad(tooltip, symbol)
	local owner = tooltip and tooltip.GetOwner and tooltip:GetOwner()
	if not (owner and symbol and symbol.tooltip) then
		return
	end
	pendingOwner, pendingSymbol = owner, symbol
	if not refreshFrame then
		refreshFrame = CreateFrame("Frame")
		refreshFrame:SetScript("OnEvent", ns.Measured("MapEntranceInfo: item load", function(_, _, itemID, success)
			local id = ns.Number(itemID)
			if not (id and requestedItems[id] and not ns.Secret(success) and success) then
				return
			end
			if not (pendingOwner and pendingSymbol) then
				StopRefreshWatch()
				return
			end
			if refreshQueued then
				return
			end
			refreshQueued = true
			ns.After("MapEntranceInfo: refresh", 0.2, function()
				refreshQueued = false
				local ownerFrame, sym = pendingOwner, pendingSymbol
				if ownerFrame and sym and GameTooltip:IsShown() and GameTooltip:GetOwner() == ownerFrame
					and ownerFrame.symbol == sym then
					GameTooltip:SetOwner(ownerFrame, "ANCHOR_RIGHT")
					sym.tooltip(GameTooltip, sym)
					GameTooltip:Show()
				else
					StopRefreshWatch()
				end
			end)
		end))
	end
	refreshFrame:RegisterEvent("ITEM_DATA_LOAD_RESULT")
end

---------------------------------------------------------------------------
-- Tooltip formatting
---------------------------------------------------------------------------
local function SlotLabel(equipLoc)
	local text = type(equipLoc) == "string" and _G[equipLoc]
	if type(text) == "string" and text ~= "" and not ns.Secret(text) then
		return text
	end
	return nil
end

function Info.AddSummary(tooltip, instanceID)
	local entry = InstanceEntry(instanceID)
	if not entry then
		return nil
	end
	local WorldMap = ns:GetModule("WorldMap")
	if type(entry.min) == "number" and entry.min > 0 then
		local low, high = entry.min, type(entry.max) == "number" and entry.max >= entry.min and entry.max or entry.min
		local level = high > low and (low .. "–" .. high) or tostring(low)
		if WorldMap and WorldMap.LevelText then
			local _, color = WorldMap.LevelText(low, high, ns.Number(UnitLevel("player"), 1))
			level = ColorHex(color) .. level .. "|r"
		end
		tooltip:AddDoubleLine(L.WORLDMAP_ENTRANCE_LEVEL, level, 0.85, 0.85, 0.85, 1, 1, 1)
	end
	local duration = Info.DURATIONS[instanceID]
	local durationText = duration and Info.FormatDuration(duration[1], duration[2])
	if durationText then
		tooltip:AddDoubleLine(L.WORLDMAP_ENTRANCE_DURATION, durationText,
			0.85, 0.85, 0.85, 1, 1, 1)
	end
	local inLog, available, total, characterQuests = Info.QuestCounts(instanceID)
	if total > 0 then
		local summary = L.WORLDMAP_ENTRANCE_QUESTS:format(inLog, available)
		local shade = inLog == 0 and available == 0 and 0.65 or 1
		tooltip:AddDoubleLine(L.JOURNAL_QUESTS, summary, 0.85, 0.85, 0.85, shade, shade, shade)
	end
	return characterQuests
end

function Info.AddUpgrades(tooltip, instanceID, characterQuests, compact, symbol)
	GameTooltip_AddBlankLineToTooltip(tooltip)
	local upgrades, loading, hasLootData = Info.BestUpgrades(instanceID, characterQuests)
	if loading > 0 and symbol then
		WatchItemLoad(tooltip, symbol)
	end
	if #upgrades > 0 then
		local header = loading > 0 and L.WORLDMAP_ENTRANCE_BIS_HEADER_LOADING or L.WORLDMAP_ENTRANCE_BIS_HEADER
		GameTooltip_AddNormalLine(tooltip, header)
		local limit = compact and MAX_BIS_MERGED or MAX_BIS_SINGLE
		local shown = math.min(#upgrades, limit)
		for i = 1, shown do
			local row = upgrades[i]
			local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[row.quality]
			local itemText = (color and ColorHex(color) or "|cffffffff") .. row.name .. "|r"
			local meta = {}
			local slotName = SlotLabel(row.equipLoc)
			if slotName then meta[#meta + 1] = slotName end
			if row.source then meta[#meta + 1] = row.source end
			local suffix = #meta > 0 and (" |cffb8b8b8· " .. table.concat(meta, " · ") .. "|r") or ""
			if row.state == "later" and row.minLevel > 0 then
				suffix = suffix .. " |cff999999" .. L.UPGRADES_LEVEL:format(row.minLevel) .. "|r"
			end
			tooltip:AddLine(itemText .. suffix, 1, 1, 1, true, 8)
		end
		if #upgrades > shown then
			tooltip:AddLine(L.WORLDMAP_ENTRANCE_BIS_MORE:format(#upgrades - shown), 0.7, 0.7, 0.7, true, 8)
		end
	elseif loading > 0 then
		tooltip:AddLine(L.WORLDMAP_ENTRANCE_BIS_LOADING, 0.7, 0.7, 0.7)
	elseif hasLootData then
		tooltip:AddLine(L.WORLDMAP_ENTRANCE_BIS_NONE, 0.65, 0.65, 0.65)
	else
		tooltip:AddLine(L.WORLDMAP_ENTRANCE_BIS_NO_DATA, 0.65, 0.65, 0.65)
	end
end
