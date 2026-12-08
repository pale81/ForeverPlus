-- The journal owns its frames and draws client textures without Blizzard's pin system.
local _, ns = ...
local P = {} -- shared with the DungeonJournal*.lua files after this one in ForeverPlus.toc
ns.DungeonJournalPrivate = P
local L = ns.L
local Journal = ns:NewModule("DungeonJournal", {
	title = L.JOURNAL_TITLE, order = 12,
	defaults = { enabled = true, bookButton = true, dungeonMapKey = true, questWaypoint = true, mapZoom = true, bossDetails = true, bossLoot = true,
		lootUpgradesOnly = false, lootWishlist = true, hideCompletedQuests = false },
	charDefaults = { lootWishlist = {} },
})

P.data = ns.DungeonJournalData.instances
local bossData = ns.DungeonJournalBosses
local german = GetLocale() == "deDE"
local WIDTH, HEIGHT = 872, 570
local DETAIL_X, RIGHT_MARGIN = 249, 14
local DETAIL_WIDTH = WIDTH - DETAIL_X - RIGHT_MARGIN
local DETAIL_TOP = -158
local ROW = 36
local PORTRAIT = [[Interface\EncounterJournal\UI-EJ-PortraitIcon]]
local ROW_HIGHLIGHT = [[Interface\QuestFrame\UI-QuestTitleHighlight]]
local ICON = { boss = [[Interface\TargetingFrame\UI-RaidTargetingIcon_8]], quest = 132049, done = 136814 }
local STATES = {
	ready = { 1, 0.82, 0.35 }, active = { 0.50, 0.80, 1 }, done = { 0.51, 0.82, 0.57 },
}
local STATUS = {
	ready = L.JOURNAL_READY, active = L.JOURNAL_ACTIVE, done = L.JOURNAL_DONE, missing = L.JOURNAL_MISSING,
}
local catalog
P.kind, P.characterOnly = "dungeon", true
local requested, requestedItems = {}, {}
local tabs = {
	{ "map", L.JOURNAL_MAP }, { "bosses", L.JOURNAL_BOSSES }, { "quests", L.JOURNAL_QUESTS }, { "loot", L.JOURNAL_LOOT },
}

local function Text(value)
	return not ns.Secret(value) and type(value) == "string" and value ~= "" and value or nil
end

local function Name(id, entry)
	return Text(GetRealZoneText(id)) or german and entry.name[2] or entry.name[1]
end

local function Less(a, b)
	if strcmputf8i then
		return strcmputf8i(a, b) < 0
	end
	return a:lower() < b:lower()
end

local function Catalog()
	if catalog then return catalog end
	catalog = {}
	for id, entry in pairs(P.data) do
		local title = Name(id, entry)
		catalog[#catalog + 1] = { id = id, title = title, key = ns.LowerCommand(title), data = entry }
	end
	table.sort(catalog, function(a, b)
		if a.data.min ~= b.data.min then return a.data.min < b.data.min end
		return Less(a.title, b.title)
	end)
	return catalog
end

local function FormatLevel(low, high)
	if not low or low == 0 then return "" end
	return L.JOURNAL_LEVEL:format(high > low and (low .. "–" .. high) or low)
end

local function CurrentInstance()
	local _, instanceType, _, _, _, _, _, id = GetInstanceInfo()
	if not ns.Secret(instanceType) and (instanceType == "party" or instanceType == "raid") then
		return ns.Number(id), instanceType
	end
end

local function QuestState(id)
	if C_QuestLog.IsQuestFlaggedCompleted(id) then return "done" end
	local index = ns.Number(C_QuestLog.GetLogIndexForQuestID(id))
	if index and index > 0 then
		return ns.IsQuestReady(id, index) and "ready" or "active"
	end
	return "missing"
end

local function QuestTitle(id, bundled, fallback)
	local title = Text(C_QuestLog.GetTitleForQuestID(id))
	if title then return title end
	if not requested[id] and C_QuestLog.RequestLoadQuestByID then
		requested[id] = true
		C_QuestLog.RequestLoadQuestByID(id)
	end
	return bundled and Text(bundled.Quest.Get(id, "name")) or fallback or L.JOURNAL_QUEST_ID:format(id)
end

-- Add live quests only when the quest-log header names this instance. An
-- unrelated Dungeon-tagged quest could belong to any other instance.
local function ActiveQuests(id, into)
	local names = { [P.data[id].name[1]] = true }
	names[Name(id, P.data[id])] = true
	if P.data[id].name[2] then names[P.data[id].name[2]] = true end
	local header
	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(index)
		if info and not ns.Secret(info.isHeader) then
			if info.isHeader then
				header = Text(info.title)
			elseif names[header] then
				local questID = ns.Number(info.questID)
				if questID and questID > 0 and not into[questID] then
					into[questID] = { questID }
				end
			end
		end
	end
end

local function QuestRows(id, forCharacter)
	local faction = UnitFactionGroup("player")
	local _, _, class = UnitClass("player")
	local bundled = ns.QuestieDB.Bundled()
	local hideCompleted = Journal.db.hideCompletedQuests
	local list, unique = {}, {}
	for _, quest in ipairs(P.data[id].quests or {}) do
		unique[quest[1]] = quest
	end
	ActiveQuests(id, unique)
	for questID, quest in pairs(unique) do
		local side, matchesClass = quest[2], not quest[4]
		for _, classID in ipairs(quest[4] or {}) do
			matchesClass = matchesClass or class == classID
		end
		local matchesSide = not side or side == "-" or side == "A" and faction == "Alliance"
			or side == "H" and faction == "Horde"
		if not forCharacter or matchesSide and matchesClass then
			local state = QuestState(questID)
			if not (hideCompleted and state == "done") then
				list[#list + 1] = { id = questID, name = QuestTitle(questID, bundled, quest[5]), state = state, level = quest[3], side = side }
			end
		end
	end
	local order = { ready = 1, active = 2, missing = 3, done = 4 }
	table.sort(list, function(a, b)
		if a.state ~= b.state then return order[a.state] < order[b.state] end
		if a.name ~= b.name then return Less(a.name, b.name) end
		return a.id < b.id
	end)
	return list
end

local function Label(parent, font, point, x, y, title)
	local label = parent:CreateFontString(nil, "OVERLAY", font)
	label:SetPoint(point, x, y)
	label:SetText(title)
	label:SetJustifyH("LEFT")
	return label
end

local function PanelButton(parent, width, title, onClick)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, 22)
	button:SetText(title)
	button:SetScript("OnClick", ns.Measured("DungeonJournal: click", onClick))
	return button
end

local function Tab(parent, title, onClick)
	local tab = CreateFrame("Button", nil, parent, "PanelTopTabButtonTemplate")
	tab:SetText(title)
	tab:SetScript("OnClick", ns.Measured("DungeonJournal: tab", onClick))
	return tab
end

local function SelectTab(tab, selected)
	if selected then
		PanelTemplates_SelectTab(tab)
	else
		PanelTemplates_DeselectTab(tab)
	end
end

local function PageButton(parent, direction, onClick)
	local button = CreateFrame("Button", nil, parent)
	local texture = [[Interface\Buttons\UI-SpellbookIcon-]] .. direction .. "Page"
	button:SetSize(26, 26)
	button:SetNormalTexture(texture .. "-Up")
	button:SetPushedTexture(texture .. "-Down")
	button:SetHighlightTexture([[Interface\Buttons\UI-Common-MouseHilight]], "ADD")
	button:SetScript("OnClick", ns.Measured("DungeonJournal: page", onClick))
	return button
end

local function List(parent, width, height)
	local scroll = CreateFrame("ScrollFrame", nil, parent, "ScrollFrameTemplate")
	scroll:SetSize(width, height)
	scroll:EnableMouseWheel(true)
	scroll.ScrollBar:ClearAllPoints()
	scroll.ScrollBar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 4, 0)
	scroll.ScrollBar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 4, 0)
	scroll.ScrollBar:SetHideIfUnscrollable(true)
	scroll:SetPanExtent(ROW)
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(width, height)
	scroll:SetScrollChild(child)
	scroll.content, scroll.rows, scroll.range = child, {}, 0
	return scroll
end

local function ShowRows(scroll, count, reset)
	for index = count + 1, #scroll.rows do scroll.rows[index]:Hide() end
	local height = scroll:GetHeight()
	local contentHeight = math.max(height, count * ROW)
	local offset = reset and 0 or ns.Number(scroll:GetVerticalScroll(), 0)
	scroll.range = contentHeight - height
	scroll.content:SetHeight(contentHeight)
	scroll:UpdateScrollChildRect()
	scroll:SetVerticalScroll(math.min(offset, scroll.range))
end

local function Row(scroll, index, onClick)
	local row = scroll.rows[index]
	if not row then
		row = CreateFrame("Button", nil, scroll.content)
		row:SetSize(scroll:GetWidth(), ROW)
		row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW)
		row:SetHighlightTexture(ROW_HIGHLIGHT, "ADD")
		row.selectedArt = row:CreateTexture(nil, "ARTWORK")
		row.selectedArt:SetTexture(ROW_HIGHLIGHT)
		row.selectedArt:SetBlendMode("ADD")
		row.selectedArt:SetAlpha(0.48)
		row.selectedArt:SetAllPoints()
		row.selectedArt:Hide()
		local line = row:CreateTexture(nil, "BORDER")
		line:SetColorTexture(0.65, 0.48, 0.28, 0.22)
		line:SetPoint("BOTTOMLEFT", 4, 0)
		line:SetPoint("BOTTOMRIGHT", -4, 0)
		line:SetHeight(1)

		row.icon = row:CreateTexture(nil, "ARTWORK", nil, 1)
		row.icon:SetPoint("LEFT", 8, 0)
		row.icon:SetSize(23, 23)
		row.text = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		row.text:SetPoint("LEFT", row.icon, "RIGHT", 8, 6)
		row.text:SetPoint("RIGHT", -8, 0)
		row.text:SetJustifyH("LEFT")
		row.text:SetWordWrap(false)
		row.sub = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.sub:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -2)
		row.sub:SetPoint("RIGHT", -8, 0)
		row.sub:SetJustifyH("LEFT")
		row.sub:SetWordWrap(false)
		if onClick then row:SetScript("OnClick", ns.Measured("DungeonJournal: row", onClick)) end
		row:SetScript("OnLeave", GameTooltip_Hide)
		scroll.rows[index] = row
	end
	row:Show()
	return row
end

local function Tooltip(button, title, note)
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip:AddLine(title, 1, 1, 1, true)
	if note then GameTooltip:AddLine(note, GRAY_FONT_COLOR:GetRGB()) end
end

local function BestPoint(points, current)
	local best, bestRank, canSet
	for _, point in ipairs(points or {}) do
		local mapID, x, y = point[1], point[2], point[3]
		if type(mapID) == "number" and mapID > 0
			and type(x) == "number" and x >= 0 and x <= 100
			and type(y) == "number" and y >= 0 and y <= 100
			and (x > 0 or y > 0) then
			local supported = C_Map.CanSetUserWaypointOnMap(mapID)
			local rank = supported and (mapID == current and 3 or 2) or 1
			if not bestRank or rank > bestRank then
				best, bestRank, canSet = point, rank, supported
				if rank == 3 then break end
			end
		end
	end
	return best, canSet
end

local egStartIndex, egStartSource
local function EGStartPoints(id)
	local npcs = ns.QuestData and ns.QuestData.npcs
	if not npcs then return nil end
	if npcs ~= egStartSource then
		egStartSource, egStartIndex = npcs, {}
		for _, rec in pairs(npcs) do
			local mapID, x, y, offers = rec[2], rec[3], rec[4], rec[5]
			if type(mapID) == "number" and mapID > 0 and type(x) == "number" and type(y) == "number" and type(offers) == "table" then
				for _, qid in ipairs(offers) do
					local list = egStartIndex[qid]
					if not list then
						list = {}
						egStartIndex[qid] = list
					end
					list[#list + 1] = { mapID, x, y }
				end
			end
		end
	end
	return egStartIndex[id]
end

-- Keep the known pickup location in the tooltip even if the game cannot put a pin there.
-- Checks outdoor givers, item-drop points, player-recorded EG givers, and instance entrances.
function Journal.PickupPoint(id, instanceID)
	local lib = ns.QuestieDB and ns.QuestieDB.Bundled and ns.QuestieDB.Bundled()
	local current = ns.Number(C_Map.GetBestMapForUnit("player"))
	local best, canSet = BestPoint(lib and lib.Quest and lib.Quest.Get(id, "startPoints"), current)
	if best then return best, canSet, false end
	best, canSet = BestPoint(lib and lib.Quest and lib.Quest.Get(id, "startDropPoint"), current)
	if best then return best, canSet, "drop" end
	best, canSet = BestPoint(EGStartPoints(id), current)
	if best then return best, canSet, false end
	if not (lib and lib.Quest and lib.Quest.Get(id, "startInside")) then
		return nil, nil, false
	end
	local getEntrance = instanceID and ns.MapSymbols and ns.MapSymbols.GetEntrance
	local mapID, rx, ry
	if getEntrance then mapID, rx, ry = getEntrance(instanceID) end
	if type(mapID) == "number" and mapID > 0 and type(rx) == "number" and type(ry) == "number" then
		local x, y = rx * 100, ry * 100
		if x >= 0 and x <= 100 and y >= 0 and y <= 100 and (x > 0 or y > 0) then
			return { mapID, x, y }, C_Map.CanSetUserWaypointOnMap(mapID), true
		end
	end
	return nil, nil, true
end

local REQUIREMENT_FIELDS = { "startRequiresAll", "startRequiresAny", "startParent" }

local function IsRequirementMet(id, needsActive)
	if needsActive then return ns.Number(C_QuestLog.GetLogIndexForQuestID(id), 0) > 0 end
	local completed = C_QuestLog.IsQuestFlaggedCompleted(id)
	return not ns.Secret(completed) and completed
end

local function AddQuestRequirements(id, name, bundled, resolveTitle, path, depth)
	local requirements = bundled.Quest.GetAll(id, REQUIREMENT_FIELDS)
	if not requirements then return end
	local all, any, parent = unpack(requirements, 1, 3)
	if not ((all and #all > 0) or (any and #any > 0) or parent) then return end
	if depth == 0 then
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip:AddLine(L.JOURNAL_QUEST_REQUIREMENTS, NORMAL_FONT_COLOR:GetRGB())
	end
	path[id] = true
	local indent = string.rep("    ", depth)
	local function AddGroup(group, label, needsActive)
		if not group then return end
		local prefix = indent
		if label then
			GameTooltip:AddLine(indent .. label, 0.85, 0.85, 0.85, true)
			prefix = indent .. "    "
		end
		for _, requiredID in ipairs(group) do
			if not path[requiredID] then
				local requiredName = resolveTitle(requiredID, bundled)
				local title = requiredName
				if (requiredName == name or label == L.JOURNAL_QUEST_REQUIREMENTS_ANY) and requiredName ~= L.JOURNAL_QUEST_ID:format(requiredID) then
					title = title .. (" |cffaaaaaa#%d|r"):format(requiredID)
				end
				local r, g, b = 0.85, 0.85, 0.85
				if IsRequirementMet(requiredID, needsActive) then
					r, g, b = unpack(STATES.done)
					if not needsActive then title = title .. "  ·  " .. STATUS.done end
				end
				GameTooltip:AddLine(prefix .. "• " .. title, r, g, b, true)
				AddQuestRequirements(requiredID, requiredName, bundled, resolveTitle, path, depth + (label and 2 or 1))
			end
		end
	end
	AddGroup(all)
	AddGroup(any, any and #any > 1 and L.JOURNAL_QUEST_REQUIREMENTS_ANY)
	if parent then AddGroup({ parent }, L.JOURNAL_QUEST_REQUIREMENTS_ACTIVE, true) end
	path[id] = nil
	return true
end

function Journal.AddQuestRequirements(id, name, resolveTitle)
	local bundled = ns.QuestieDB.Bundled()
	if bundled and bundled.Quest and bundled.Quest.GetAll then
		return AddQuestRequirements(id, name, bundled, resolveTitle or QuestTitle, {}, 0)
	end
end

local function QuestTooltip(row)
	local quest = row.quest
	if not quest then return end
	Tooltip(row, quest.name, STATUS[quest.state])
	for _, objective in ipairs((quest.state == "active" or quest.state == "ready")
		and C_QuestLog.GetQuestObjectives(quest.id) or {}) do
		local text = Text(objective.text)
		if text then GameTooltip:AddLine(text, 0.85, 0.85, 0.85, true) end
	end
	Journal.AddQuestRequirements(quest.id, quest.name)
	local point, canSet, kind = Journal.PickupPoint(quest.id, P.selection)
	local inside = kind == true
	if inside or point then
		local map = point and C_Map.GetMapInfo(point[1])
		local mapName = map and Text(map.name)
		if inside or mapName then
			GameTooltip_AddBlankLineToTooltip(GameTooltip)
		end
		if inside then
			GameTooltip_AddNormalLine(GameTooltip, L.JOURNAL_PICKUP_INSIDE)
			if mapName then
				GameTooltip_AddNormalLine(GameTooltip, L.JOURNAL_PICKUP_ENTRANCE:format(mapName, point[2], point[3]))
			end
		elseif mapName then
			local label = kind == "drop" and L.JOURNAL_PICKUP_DROP or L.JOURNAL_PICKUP
			GameTooltip_AddNormalLine(GameTooltip, label:format(mapName, point[2], point[3]))
		end
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	if Journal.db.questWaypoint then
		if canSet then
			GameTooltip_AddInstructionLine(GameTooltip, inside and L.JOURNAL_PICKUP_ENTRANCE_CLICK or L.JOURNAL_PICKUP_CLICK)
		elseif point then
			GameTooltip:AddLine(L.JOURNAL_PICKUP_UNAVAILABLE, 0.68, 0.73, 0.81, true)
		elseif not inside then
			GameTooltip:AddLine(L.JOURNAL_PICKUP_UNKNOWN, 0.68, 0.73, 0.81, true)
		end
	end
	GameTooltip_AddInstructionLine(GameTooltip, Journal.db.questWaypoint and L.JOURNAL_QUEST_RIGHT_CLICK or L.JOURNAL_QUEST_LINK)
	GameTooltip:Show()
end

function P.RefreshQuestRows()
	local owner = GameTooltip:IsShown() and GameTooltip:GetOwner()
	P.Render(false)
	if owner and owner:GetParent() == P.frame.entries.content then
		if owner.quest and owner:IsShown() then QuestTooltip(owner) else GameTooltip:Hide() end
	end
end

function P.CreateHideCompletedOption(detail)
	local checkbox = CreateFrame("CheckButton", nil, detail, "UICheckButtonTemplate")
	checkbox:SetSize(26, 26)
	checkbox.Text:SetText(L.JOURNAL_HIDE_COMPLETED)
	local width = checkbox.Text:GetStringWidth()
	checkbox:SetPoint("TOPLEFT", DETAIL_WIDTH - 205 - width - 26, -5)
	checkbox:SetHitRectInsets(0, -width, 0, 0)
	checkbox:SetScript("OnClick", ns.Measured("DungeonJournal: hide completed quests", function(button)
		ns.SetOption("DungeonJournal", "hideCompletedQuests", button:GetChecked() and true or false)
	end))
	return checkbox
end

local function OpenQuest(row, button)
	local quest = row.quest
	if not quest then return end
	GameTooltip:Hide()
	if Journal.db.questWaypoint and button ~= "RightButton" then
		local point, canSet, kind = Journal.PickupPoint(quest.id, P.selection)
		if not point then
			ns.PrintAlways(kind == true and L.JOURNAL_PICKUP_INSIDE_MSG or L.JOURNAL_PICKUP_UNKNOWN)
		elseif not canSet or not ns:GetModule("Waypoint").SetOnMap(point[1], point[2], point[3], quest.name) then
			ns.PrintAlways(L.JOURNAL_PICKUP_UNAVAILABLE)
		end
		return
	end
	if (quest.state == "active" or quest.state == "ready") and QuestMapFrame_OpenToQuestDetails and not InCombatLockdown() then
		P.frame:Hide()
		QuestMapFrame_OpenToQuestDetails(quest.id)
	else
		ns.ShowEditWindow("JournalQuest", quest.name, ns.WowheadURL("quest", quest.id), CLOSE, function() end)
	end
end

local function Entrance(id)
	if P.frame.entrance and P.frame.entrance.id == id then
		return P.frame.entrance.mapID, P.frame.entrance.x, P.frame.entrance.y
	end
	return ns.MapSymbols.GetEntrance(id)
end

local function EntranceArt(id)
	local mapID, x, y = Entrance(id)
	local layers = mapID and C_Map.GetMapArtLayers(mapID)
	local layer = layers and layers[1]
	local textures = layer and C_Map.GetMapArtLayerTextures(mapID, 1)
	if not textures or #textures == 0 or not x or not y or layer.layerWidth <= 0 or layer.layerHeight <= 0
		or layer.tileWidth <= 0 or layer.tileHeight <= 0 then return end
	return layer.layerWidth, layer.layerHeight, layer.tileWidth, layer.tileHeight, textures, x, y
end

local function DrawTile(image, index, file, x, y, tileW, tileH, width, height, scale)
	local tile = image.tiles[index]
	if not tile then
		tile = image.canvas:CreateTexture(nil, "ARTWORK")
		image.tiles[index] = tile
	end
	local left, top = math.max(0, x), math.max(0, y)
	local right, bottom = math.min(x + tileW, width), math.min(y + tileH, height)
	tile:SetTexture(file, "CLAMP", "CLAMP")
	tile:SetTexCoord((left - x) / tileW, (right - x) / tileW, (top - y) / tileH, (bottom - y) / tileH)
	tile:SetSize((right - left) * scale, (bottom - top) * scale)
	tile:ClearAllPoints()
	tile:SetPoint("TOPLEFT", image.canvas, "TOPLEFT", left * scale, -top * scale)
	tile:Show()
end

local function BossName(boss)
	return german and boss[3] or boss[2]
end

local function BossPage(entry, info)
	local tile = info and info.position and info.position[1]
	if not tile then return end
	for index, floor in ipairs(entry.floors or {}) do
		if floor[1] == tile then return index end
	end
	for index, section in ipairs(entry.minimap or {}) do
		if section[3][1][1] == tile then return index end
	end
end

local function BossSpellName(id)
	return Text(C_Spell.GetSpellName(id)) or L.JOURNAL_SPELL_ID:format(id)
end

local function BossPositionSource(info)
	if info then
		if info.classic then return L.JOURNAL_CLASSIC_BOSS end
		if info.approximate then return L.JOURNAL_APPROX_BOSS end
	end
end

local function BossTooltip(button)
	if not button.boss or not Journal.db.bossDetails then return end
	if button.overlaps then
		Tooltip(button, L.JOURNAL_BOSSES, L.JOURNAL_SHARED_BOSS_POINT)
		for _, entry in ipairs(button.overlaps) do
			GameTooltip:AddLine(BossName(entry[1]), 1, 1, 1, true, 8)
		end
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip_AddInstructionLine(GameTooltip, L.JOURNAL_SHARED_BOSS_CLICK)
		GameTooltip:Show()
		return
	end
	local info = bossData[button.boss[1]]
	Tooltip(button, BossName(button.boss), L.JOURNAL_ENCOUNTER:format(button.bossIndex))
	if info and info.note then
		GameTooltip:AddLine(info.note[german and 2 or 1], 0.85, 0.85, 0.85, true)
	end
	local source = BossPositionSource(info)
	if source then
		GameTooltip:AddLine(source, 0.68, 0.73, 0.81, true)
	end
	local spells = info and info.spells or {}
	if #spells > 0 then
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip_AddNormalLine(GameTooltip, L.JOURNAL_BOSS_ABILITIES)
		for index = 1, math.min(#spells, 5) do
			GameTooltip:AddLine(BossSpellName(spells[index]), 1, 1, 1, true, 8)
		end
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip_AddInstructionLine(GameTooltip, L.JOURNAL_BOSS_CLICK)
	GameTooltip:Show()
end

local function SelectBoss(index)
	P.selectedBoss, P.selectedTab = index, "bosses"
	P.Render(true)
end

-- Creature name (lower case) -> set of "npc:<id>" keys, from the shipped loot data and the player's own
-- loot windows; own names are in the client language, so German boss names find them too.
local function AddLootName(index, name, key)
	if type(name) ~= "string" or name == "" or name == "?" or key:sub(1, 4) ~= "npc:" then return end
	local lower = name:lower()
	index[lower] = index[lower] or {}
	index[lower][key] = true
end

local function LootIndex()
	if P.lootIndex then return P.lootIndex end
	P.lootIndex = {}
	for key, name in pairs(ns.LootData and ns.LootData.names or {}) do AddLootName(P.lootIndex, name, key) end
	for key, entry in pairs(ns.db.lootSources or {}) do AddLootName(P.lootIndex, entry.name, key) end
	for key, name in pairs(ns.db.lootNames or {}) do AddLootName(P.lootIndex, name, key) end
	return P.lootIndex
end

-- Loot of a boss: { { id, drops, windows }, ... }, highest share first. Group loot rolls of the encounter
-- (windows = recorded kills) come first; items seen on corpses of creatures with the boss's English or
-- German name are added when the rolls do not list them.
function Journal.BossLoot(boss)
	local index, sources = LootIndex(), ns:GetModule("LootSources")
	local keys = {}
	for field = 2, 3 do
		for key in pairs(boss[field] and index[boss[field]:lower()] or {}) do keys[key] = true end
	end
	local drops, windows, list = {}, 0, {}
	for key in pairs(keys) do
		local rows = sources.CreatureDrops(key)
		if rows then
			windows = windows + rows.windows
			for _, row in ipairs(rows) do drops[row.id] = (drops[row.id] or 0) + row.drops end
		end
	end
	local listed = {}
	local rolls = ns.LootData and ns.LootData.encounters and ns.LootData.encounters[boss[1]]
	for _, row in ipairs(rolls and rolls[2] or {}) do
		list[#list + 1] = { id = row[1], drops = row[2], windows = rolls[1] }
		listed[row[1]] = true
	end
	for id, count in pairs(drops) do
		if not listed[id] then list[#list + 1] = { id = id, drops = count, windows = windows } end
	end
	table.sort(list, function(a, b)
		local shareA, shareB = a.drops / a.windows, b.drops / b.windows
		if shareA ~= shareB then return shareA > shareB end
		return a.id < b.id
	end)
	return list
end

function Journal.LootWishlistEnabled()
	return Journal.db and Journal.db.enabled and Journal.db.bossLoot and Journal.db.lootWishlist
end

local function WantedLoot(mapID)
	return Journal.LootWishlistEnabled() and Journal.cdb and Journal.cdb.lootWishlist[mapID]
end

function Journal.WantedLootCount(mapID)
	local count = 0
	for _ in pairs(WantedLoot(mapID) or {}) do count = count + 1 end
	return count
end

local function BossHasWantedLoot(wanted, boss)
	if not wanted then return false end
	for _, item in ipairs(Journal.BossLoot(boss)) do
		if wanted[item.id] then return true end
	end
	return false
end

local function ToggleWantedLoot(mapID, itemID)
	if not Journal.LootWishlistEnabled() or not Journal.cdb then return end
	local wishlist = Journal.cdb.lootWishlist
	local wanted = wishlist[mapID]
	if wanted and wanted[itemID] then
		wanted[itemID] = nil
		if not next(wanted) then wishlist[mapID] = nil end
	else
		wanted = wanted or {}
		wanted[itemID] = true
		wishlist[mapID] = wanted
	end
end

local function LootRows(entry)
	local rows = {}
	local wanted = not P.lootBoss and WantedLoot(P.selection)
	local found = wanted and {}
	for index, boss in ipairs(entry.bosses) do
		if not P.lootBoss or P.lootBoss == index then
			for _, item in ipairs(Journal.BossLoot(boss)) do
				item.boss = boss
				rows[#rows + 1] = item
				if found and wanted[item.id] then found[item.id] = true end
			end
		end
	end
	if wanted then
		-- Keep wishes removable if the loot observations used to mark them were cleared.
		local missing = {}
		for id in pairs(wanted) do
			if not found[id] then missing[#missing + 1] = id end
		end
		table.sort(missing)
		for _, id in ipairs(missing) do rows[#rows + 1] = { id = id } end
	end
	return rows
end

local function ItemInfo(id)
	local name, link, quality = C_Item.GetItemInfo(id)
	if type(name) ~= "string" or ns.Secret(name) or name == "" then
		if not requestedItems[id] then
			requestedItems[id] = true
			C_Item.RequestLoadItemDataByID(id)
		end
		return L.LOOTSRC_UNIT_ITEM:format(id)
	end
	return name, not ns.Secret(link) and link or nil, ns.Number(quality)
end

-- For the DungeonJournal*.lua files loaded after this one.
P.BossName = BossName
P.BossPage = BossPage
P.BossPositionSource = BossPositionSource
P.BossSpellName = BossSpellName
P.BossTooltip = BossTooltip
P.Catalog = Catalog
P.CurrentInstance = CurrentInstance
P.DETAIL_TOP = DETAIL_TOP
P.DETAIL_WIDTH = DETAIL_WIDTH
P.DETAIL_X = DETAIL_X
P.DrawTile = DrawTile
P.Entrance = Entrance
P.EntranceArt = EntranceArt
P.FormatLevel = FormatLevel
P.HEIGHT = HEIGHT
P.ICON = ICON
P.ItemInfo = ItemInfo
P.Label = Label
P.List = List
P.LootRows = LootRows
P.WantedLoot = WantedLoot
P.BossHasWantedLoot = BossHasWantedLoot
P.ToggleWantedLoot = ToggleWantedLoot
P.Name = Name
P.OpenQuest = OpenQuest
P.PORTRAIT = PORTRAIT
P.PageButton = PageButton
P.PanelButton = PanelButton
P.QuestRows = QuestRows
P.QuestTooltip = QuestTooltip
P.RIGHT_MARGIN = RIGHT_MARGIN
P.ROW = ROW
P.Row = Row
P.STATES = STATES
P.STATUS = STATUS
P.SelectBoss = SelectBoss
P.SelectTab = SelectTab
P.ShowRows = ShowRows
P.Tab = Tab
P.Tooltip = Tooltip
P.WIDTH = WIDTH
P.bossData = bossData
P.german = german
P.requested = requested
P.requestedItems = requestedItems
P.tabs = tabs
