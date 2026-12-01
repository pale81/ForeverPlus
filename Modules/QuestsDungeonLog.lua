-- Quests: show available dungeon quests in the quest log whenever an instance
-- quest is active there, with click-to-waypoint and map focus.
local _, ns = ...
local L = ns.L
local Quests = ns:GetModule("Quests")
local P = ns.QuestsPrivate

local ROW_HEIGHT = 20
local ROW_WIDTH = 290
local DEFAULT_LEFT_PADDING = 4
local NORMAL_R, NORMAL_G, NORMAL_B = 0.72, 0.86, 1
local HOVER_R, HOVER_G, HOVER_B = 1, 1, 1
local QUEST_ICON_FALLBACK = 132049
local ROW_HIGHLIGHT = [[Interface\QuestFrame\UI-QuestTitleHighlight]]

local rowPool = {}
local activeCount = 0
local requested = {}
local hooked = false
local menuHooked = false

local function Text(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function Less(a, b)
	if strcmputf8i then
		return strcmputf8i(a, b) < 0
	end
	return a:lower() < b:lower()
end

local function QuestTitle(id, bundled, fallback)
	local title = Text(C_QuestLog.GetTitleForQuestID(id))
	if title then
		return title
	end
	if not requested[id] and C_QuestLog.RequestLoadQuestByID then
		requested[id] = true
		C_QuestLog.RequestLoadQuestByID(id)
	end
	return bundled and bundled.Quest and Text(bundled.Quest.Get(id, "name"))
		or fallback
		or L.JOURNAL_QUEST_ID:format(id)
end

local function PickupPoint(id)
	local lib = ns.QuestieDB and ns.QuestieDB.Bundled and ns.QuestieDB.Bundled()
	local starts = lib and lib.Quest and lib.Quest.Get(id, "startPoints")
	local current = ns.Number(C_Map.GetBestMapForUnit("player"))
	local best, bestRank, canSet
	for _, point in ipairs(starts or {}) do
		local mapID, x, y = point[1], point[2], point[3]
		if type(mapID) == "number" and mapID > 0
			and type(x) == "number" and x >= 0 and x <= 100
			and type(y) == "number" and y >= 0 and y <= 100
			and (x > 0 or y > 0) then
			local supported = C_Map.CanSetUserWaypointOnMap(mapID)
			local rank = supported and (mapID == current and 3 or 2) or 1
			if not bestRank or rank > bestRank then
				best, bestRank, canSet = point, rank, supported
				if rank == 3 then
					break
				end
			end
		end
	end
	return best, canSet
end

local function OnRowEnter(self)
	self.Text:SetTextColor(HOVER_R, HOVER_G, HOVER_B)
	if self.HighlightTexture then
		self.HighlightTexture:Show()
	end
	local quest = self.quest
	if not quest then
		return
	end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(quest.name, 1, 1, 1, true)
	if quest.level and quest.level > 0 then
		GameTooltip:AddLine(L.QUESTS_DUNGEON_LOG_SUB:format(quest.instanceName, quest.level), GRAY_FONT_COLOR:GetRGB())
	else
		GameTooltip:AddLine(L.QUESTS_DUNGEON_LOG_AVAILABLE:format(quest.instanceName), GRAY_FONT_COLOR:GetRGB())
	end
	local point, canSet = PickupPoint(quest.id)
	if point then
		local map = C_Map.GetMapInfo(point[1])
		if map and Text(map.name) then
			GameTooltip:AddLine(L.JOURNAL_PICKUP:format(map.name, point[2], point[3]), NORMAL_FONT_COLOR:GetRGB())
		end
	end
	if canSet then
		GameTooltip:AddLine(L.QUESTS_DUNGEON_LOG_CLICK, 0.68, 0.73, 0.81, true)
	elseif point then
		GameTooltip:AddLine(L.QUESTS_DUNGEON_LOG_MAP_ONLY, 0.68, 0.73, 0.81, true)
	else
		GameTooltip:AddLine(L.JOURNAL_PICKUP_UNKNOWN, 0.68, 0.73, 0.81, true)
	end
	if Quests.db.wowheadLink then
		GameTooltip:AddLine(L.JOURNAL_QUEST_RIGHT_CLICK, 0.68, 0.73, 0.81, true)
	end
	GameTooltip:Show()
end

local function OnRowLeave(self)
	self.Text:SetTextColor(NORMAL_R, NORMAL_G, NORMAL_B)
	if self.HighlightTexture then
		self.HighlightTexture:Hide()
	end
	GameTooltip:Hide()
end

local function OnRowClick(self, button)
	local quest = self.quest
	if not quest then
		return
	end
	GameTooltip:Hide()
	if button == "RightButton" then
		if Quests.db.wowheadLink then
			ns.ShowEditWindow("DungeonLogQuest", quest.name, ns.WowheadURL("quest", quest.id), CLOSE, function() end)
		end
		return
	end
	local point, canSet = PickupPoint(quest.id)
	if not point then
		ns.PrintAlways(L.JOURNAL_PICKUP_UNKNOWN)
		return
	end
	local mapID, x, y = point[1], point[2], point[3]
	local way = ns:GetModule("Waypoint")
	local setOk = canSet and way and way.SetOnMap and way.SetOnMap(mapID, x, y, quest.name)
	if not setOk then
		ns.PrintAlways(L.JOURNAL_PICKUP_UNAVAILABLE)
	end
	if WorldMapFrame and WorldMapFrame:IsShown() and type(WorldMapFrame.SetMapID) == "function" then
		WorldMapFrame:SetMapID(mapID)
	end
end

local function AcquireRow(contents, index)
	local row = rowPool[index]
	if not row then
		row = CreateFrame("Button", nil, contents)
		row:SetSize(ROW_WIDTH, ROW_HEIGHT)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

		local highlight = row:CreateTexture(nil, "BORDER")
		if highlight.SetAtlas and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("questlog-quest-glow-yellow") then
			highlight:SetAtlas("questlog-quest-glow-yellow", true)
		else
			highlight:SetTexture(ROW_HIGHLIGHT)
			highlight:SetBlendMode("ADD")
			highlight:SetAllPoints()
		end
		highlight:SetPoint("TOP", row, "TOP", 0, 2)
		highlight:SetPoint("BOTTOM", row, "BOTTOM", 0, -2)
		highlight:Hide()
		row.HighlightTexture = highlight

		local icon = row:CreateTexture(nil, "ARTWORK")
		icon:SetSize(14, 14)
		icon:SetPoint("LEFT", row, "LEFT", 13, 0)
		if icon.SetAtlas and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("QuestNormal") then
			icon:SetAtlas("QuestNormal")
		else
			icon:SetTexture(QUEST_ICON_FALLBACK)
		end
		row.Icon = icon

		local text = row:CreateFontString(nil, "OVERLAY", "GameFontNormalLeft")
		text:SetPoint("LEFT", row, "LEFT", 31, 0)
		text:SetPoint("RIGHT", row, "RIGHT", -10, 0)
		text:SetJustifyH("LEFT")
		text:SetWordWrap(false)
		text:SetTextColor(NORMAL_R, NORMAL_G, NORMAL_B)
		row.Text = text

		row:SetScript("OnEnter", ns.Measured("Quests: dungeon log hover", OnRowEnter))
		row:SetScript("OnLeave", ns.Measured("Quests: dungeon log leave", OnRowLeave))
		row:SetScript("OnClick", ns.Measured("Quests: dungeon log click", OnRowClick))
		rowPool[index] = row
	elseif row:GetParent() ~= contents then
		row:SetParent(contents)
	end
	return row
end

local function HideRows()
	local hadShown = activeCount > 0
	for i = 1, #rowPool do
		local row = rowPool[i]
		row.quest = nil
		row.layoutIndex = nil
		row.ignoreInLayout = true
		row:Hide()
	end
	activeCount = 0
	return hadShown
end

local function SearchFilter()
	local box = QuestScrollFrame and QuestScrollFrame.SearchBox
	if not (box and type(box.GetText) == "function") then
		return nil
	end
	local raw = Text(box:GetText())
	if not raw then
		return nil
	end
	local trimmed = strtrim and strtrim(raw) or raw:match("^%s*(.-)%s*$")
	if not trimmed or trimmed == "" then
		return nil
	end
	return trimmed:lower()
end

local function MatchesFilter(filter, name, instanceName)
	if not filter then
		return true
	end
	return name:lower():find(filter, 1, true) ~= nil
		or instanceName:lower():find(filter, 1, true) ~= nil
end

local function UpdateDungeonQuests()
	local contents = QuestScrollFrame and QuestScrollFrame.Contents
	local headerPool = QuestScrollFrame and QuestScrollFrame.headerFramePool
	local titlePool = QuestScrollFrame and QuestScrollFrame.titleFramePool
	if not (contents and headerPool and titlePool) then
		return
	end

	local hadShown = HideRows()
	local info = ns.MapEntranceInfo
	if not (Quests.db.dungeonLogQuests and info and info.FindInstanceByName and info.AvailableQuests) then
		if hadShown and type(contents.Layout) == "function" then
			contents:Layout()
		end
		return
	end

	local headers = {}
	for button in headerPool:EnumerateActive() do
		local layoutIndex = ns.Number(button.layoutIndex)
		if layoutIndex and button:IsShown() then
			headers[#headers + 1] = {
				layoutIndex = layoutIndex,
				title = Text(button:GetText()),
				logIndex = ns.Number(button.questLogIndex),
			}
		end
	end
	if #headers == 0 then
		if hadShown and type(contents.Layout) == "function" then
			contents:Layout()
		end
		return
	end
	table.sort(headers, function(a, b)
		return a.layoutIndex < b.layoutIndex
	end)

	local titles = {}
	local leftPadding = DEFAULT_LEFT_PADDING
	for button in titlePool:EnumerateActive() do
		local layoutIndex = ns.Number(button.layoutIndex)
		if layoutIndex and button:IsShown() then
			titles[#titles + 1] = layoutIndex
			if type(button.leftPadding) == "number" then
				leftPadding = button.leftPadding
			end
		end
	end
	if #titles == 0 then
		if hadShown and type(contents.Layout) == "function" then
			contents:Layout()
		end
		return
	end

	local bundled = ns.QuestieDB and ns.QuestieDB.Bundled and ns.QuestieDB.Bundled()
	local filter = SearchFilter()
	local usedInstances = {}

	for i, header in ipairs(headers) do
		local logInfo = header.logIndex and C_QuestLog.GetInfo(header.logIndex)
		local collapsed = logInfo and not ns.Secret(logInfo.isCollapsed) and logInfo.isCollapsed
		local headerTitle = header.title or (logInfo and Text(logInfo.title))
		if not collapsed and headerTitle then
			local instanceID = info.FindInstanceByName(headerTitle)
			if instanceID and not usedInstances[instanceID] then
				local nextLayout = headers[i + 1] and headers[i + 1].layoutIndex or math.huge
				local lastTitleLayout
				for _, titleLayout in ipairs(titles) do
					if titleLayout > header.layoutIndex and titleLayout < nextLayout then
						if not lastTitleLayout or titleLayout > lastTitleLayout then
							lastTitleLayout = titleLayout
						end
					end
				end
				if lastTitleLayout then
					usedInstances[instanceID] = true
					local available = info.AvailableQuests(instanceID)
					local rows = {}
					for _, quest in ipairs(available) do
						local name = QuestTitle(quest.id, bundled, quest.fallbackName)
						if MatchesFilter(filter, name, headerTitle) then
							rows[#rows + 1] = {
								id = quest.id,
								name = name,
								level = quest.level,
								instanceID = instanceID,
								instanceName = headerTitle,
							}
						end
					end
					table.sort(rows, function(a, b)
						local levelA, levelB = a.level or 0, b.level or 0
						if levelA ~= levelB then
							return levelA < levelB
						end
						if a.name ~= b.name then
							return Less(a.name, b.name)
						end
						return a.id < b.id
					end)
					for idx, quest in ipairs(rows) do
						if idx >= 999 then
							break
						end
						activeCount = activeCount + 1
						local row = AcquireRow(contents, activeCount)
						row.quest = quest
						row.ignoreInLayout = nil
						row.layoutIndex = lastTitleLayout + idx * 0.001
						row.leftPadding = leftPadding
						row.topPadding = idx == 1 and 4 or 1
						row.Text:SetText(quest.name)
						row.Text:SetTextColor(NORMAL_R, NORMAL_G, NORMAL_B)
						if row.HighlightTexture then
							row.HighlightTexture:Hide()
						end
						row:Show()
					end
				end
			end
		end
	end

	if (activeCount > 0 or hadShown) and type(contents.Layout) == "function" then
		contents:Layout()
	end
end

P.UpdateDungeonLogQuests = UpdateDungeonQuests

function Quests.HookDungeonLogMenu()
	if menuHooked or not (Menu and Menu.ModifyMenu) then
		return
	end
	menuHooked = true
	Menu.ModifyMenu("MENU_QUEST_MAP_FRAME_SETTINGS", function(_, rootDescription)
		rootDescription:CreateDivider()
		ns.AddSortedMenuEntries(rootDescription, function(menu)
			menu:CreateCheckbox(L.QUESTS_DUNGEON_LOG_SHORT, function()
				return Quests.db.dungeonLogQuests
			end, function()
				ns.SetOption("Quests", "dungeonLogQuests", not Quests.db.dungeonLogQuests)
			end)
		end)
	end)
end

local function IsLogVisible()
	return QuestScrollFrame and type(QuestScrollFrame.IsVisible) == "function" and QuestScrollFrame:IsVisible()
end

function P.InitDungeonLog()
	if not hooked and QuestLogQuests_Update then
		hooked = true
		hooksecurefunc("QuestLogQuests_Update", ns.Measured("Quests: dungeon log quests", UpdateDungeonQuests))
	end
	Quests.HookDungeonLogMenu()
	Quests:RegisterEvent("QUEST_DATA_LOAD_RESULT", function(_, _, questID, success)
		if success and requested[questID] then
			requested[questID] = nil
			if IsLogVisible() then
				UpdateDungeonQuests()
			end
		end
	end)
	Quests:RegisterEvent("PLAYER_LEVEL_UP", function()
		if IsLogVisible() then
			UpdateDungeonQuests()
		end
	end)
end
