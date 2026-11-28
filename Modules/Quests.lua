-- Quests: sounds on quest progress and completion, quest icon with progress
-- on the nameplates of units related to an active quest.
local addonName, ns = ...
local L = ns.L

local Quests = ns:NewModule("Quests", {
	title = L.QUESTS_TITLE,
	order = 5.2,
	defaults = {
		sounds = true,
		completeSound = "peon",
		progressSound = "peonReady",
		nameplateIcons = true,
		dropObjectives = true,
		itemButton = true,
		trackerSort = "default",
		classFirst = true,
		instanceTab = true,
		instancePreQuests = true,
		regionOnly = false,
		readyOnly = false,
		readyButton = true,
		trackerPreview = true,
		wowheadLink = true,
		foreverMark = true,
		foreverMarkStyle = "BAR",
		foreverWatermark = true,
		shareDone = false,
		sharePartial = false,
		lootSparkle = false,
		-- sparkleBefore: the game's value before the option set it (comes back when it is turned off)
	},
	charDefaults = {
		trackerTab = "world",
		-- watched = { [questID] = true }: quests the player wants tracked
	},
})

local SCAN_DELAY = 0.3
-- File IDs: sound/creature/peon/peonbuildingcomplete1.ogg ("Work complete")
-- and peonready1.ogg ("Ready to work").
local PEON_DONE, PEON_READY = 558132, 558137

---------------------------------------------------------------------------
-- Sounds
---------------------------------------------------------------------------
local SOUNDS = {
	peon = function()
		-- Falls back to Blizzard's sound when the client cannot find the file.
		if not PlaySoundFile(PEON_DONE, "Master") then
			PlaySound(SOUNDKIT.IG_QUEST_LIST_COMPLETE, "Master")
		end
	end,
	peonReady = function()
		if not PlaySoundFile(PEON_READY, "Master") then
			PlaySound(SOUNDKIT.MAP_PING, "Master")
		end
	end,
	complete = function()
		PlaySound(SOUNDKIT.IG_QUEST_LIST_COMPLETE, "Master")
	end,
	ping = function()
		PlaySound(SOUNDKIT.MAP_PING, "Master")
	end,
	select = function()
		PlaySound(SOUNDKIT.IG_QUEST_LIST_SELECT, "Master")
	end,
}

local function Play(key)
	local fn = SOUNDS[key]
	if fn then
		fn()
	end
end

local state = {} -- questID -> { done = fulfilled objectives, complete = bool, counts = { [objective] = fulfilled } }
local scanPending, initialized = false, false

-- A line to the group chat (party, raid or instance group); nothing outside a group.
local function ShareLine(text)
	if ns.Secret(text) or type(text) ~= "string" or text == "" then
		return
	end
	local channel = (IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and "INSTANCE_CHAT") or (IsInRaid() and "RAID") or (IsInGroup() and "PARTY")
	if channel then
		pcall(C_ChatInfo.SendChatMessage, text, channel)
	end
end

local scanGeneration = 0

-- Reads objectives through GetQuestObjectiveInfo (values, no tables) and updates the state tables in place, so a scan
-- leaves little garbage behind.
local function ScanQuests()
	scanPending = false
	scanGeneration = scanGeneration + 1
	local generation = scanGeneration
	local progressed, completed = false, false
	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(index)
		if info and not info.isHeader and info.questID and info.questID > 0 then
			local questID = info.questID
			local entry = state[questID]
			local known = initialized and entry ~= nil
			if not entry then
				entry = { done = 0, complete = false, counts = {} }
				state[questID] = entry
			end
			local counts = entry.counts
			local done = 0
			local numObjectives = C_QuestLog.GetNumQuestObjectives(questID) or 0
			for objectiveIndex = 1, numObjectives do
				local text, _, _, fulfilled, required = GetQuestObjectiveInfo(questID, objectiveIndex, true)
				fulfilled = fulfilled or 0
				done = done + fulfilled
				-- Objectives that moved on, for the group: every step, or only the finished ones.
				if known and fulfilled > (counts[objectiveIndex] or 0) then
					local finished = fulfilled >= (required or math.huge)
					if Quests.db.sharePartial or (finished and Quests.db.shareDone) then
						ShareLine(L.QUESTS_SHARE_LINE:format(info.title or "?", text or ""))
					end
				end
				counts[objectiveIndex] = fulfilled
			end
			for objectiveIndex = #counts, numObjectives + 1, -1 do
				counts[objectiveIndex] = nil
			end
			local complete = ns.IsQuestReady(questID, index)
			if known then
				if complete and not entry.complete then
					completed = true
					if Quests.db.shareDone or Quests.db.sharePartial then
						ShareLine(L.QUESTS_SHARE_READY:format(info.title or "?"))
					end
				elseif done > entry.done then
					progressed = true
				end
			end
			entry.done, entry.complete, entry.seen = done, complete, generation
		end
	end
	for questID, entry in pairs(state) do
		if entry.seen ~= generation then
			state[questID] = nil
		end
	end
	initialized = true
	if completed then
		Play(Quests.db.completeSound)
	elseif progressed then
		Play(Quests.db.progressSound)
	end
	if (completed or progressed) and (Quests.db.trackerSort == "progress" or Quests.db.readyOnly) then
		Quests:QueueTrackerSort()
	end
	-- Decouple nameplate tooltip scans from the quest log scan so both do not stack in one frame.
	Quests:QueueNameplateRefresh()
end

local function QueueScan()
	if not scanPending then
		scanPending = true
		C_Timer.After(SCAN_DELAY, ns.Measured("Quests: quest log scan", ScanQuests))
	end
end

---------------------------------------------------------------------------
-- Nameplate quest icons
---------------------------------------------------------------------------
local QUEST_ICON = [[Interface\GossipFrame\AvailableQuestIcon]]
Quests.unitIconPrefix = "|T" .. QUEST_ICON .. ":0|t "
local markers = {} -- nameplate -> marker frame

local Secret = ns.Secret

-- The quest lines in the tooltip of the unit: "open" when one objective is not done (or has no count), "done" when
-- all of them are done (8/8), nil without quest lines; and the first open count, e.g. "3/8".
local function QuestScan(unit, data)
	data = data or C_TooltipInfo.GetUnit(unit)
	local status, progress
	for _, line in ipairs(data and data.lines or {}) do
		if line.type == Enum.TooltipDataLineType.QuestObjective then
			local open = true
			local text = line.leftText
			if text and not Secret(text) then
				local have, need = text:match("(%d+)%s*/%s*(%d+)")
				if have then
					open = tonumber(have) < tonumber(need)
					if open and not progress then
						progress = ("%s/%s"):format(have, need)
					end
				end
			end
			if open then
				status = "open"
			elseif status ~= "open" then
				status = "done"
			end
		end
	end
	return status, progress
end

-- Open objectives of active quests that the creature serves, by the recordings of the loot windows: the item the
-- quest asks for dropped from this creature (shipped data and the player's own windows), or the creature itself is
-- to be killed. The game's own flag and tooltip miss some of them. { { title, text, have, need }, ... } or nil.
local lootSourcesModule

local function DropObjectives(guid)
	if not next(state) then
		return
	end
	local targets = ns.QuestData and ns.QuestData.targets
	if not targets then
		return
	end
	local kind, npcID = ns.GuidParts(guid)
	if kind ~= "Creature" or not npcID then
		return
	end
	lootSourcesModule = lootSourcesModule or ns:GetModule("LootSources")
	local key
	local found
	for questID in pairs(state) do
		local list = targets[questID]
		if list then
			local objectives
			for index, target in ipairs(list) do
				local targetKind, id = target[1], target[2]
				local matched = targetKind == "m" and id == npcID
				if not matched and targetKind == "i" then
					key = key or ("npc:" .. npcID)
					matched = lootSourcesModule.DropsFrom(id, key)
				end
				if matched then
					objectives = objectives or C_QuestLog.GetQuestObjectives(questID)
					local objective = objectives and objectives[index]
					if objective and not objective.finished then
						found = found or {}
						found[#found + 1] = { questID = questID, title = C_QuestLog.GetTitleForQuestID(questID), text = objective.text,
							have = objective.numFulfilled, need = objective.numRequired }
					end
				end
			end
		end
	end
	return found
end

-- Units of an active quest. The game's own flag misses some, for example
-- creatures whose drop a quest asks for; their tooltip still lists the objective.
-- Also returns tooltip progress and matched drop objectives so nameplates do not scan twice.
local function IsQuestUnit(unit, data)
	local related = C_QuestLog.UnitIsRelatedToActiveQuest(unit)
	if related and not Secret(related) then
		-- The game keeps the flag after the objective is done: the tooltip then lists it as finished (8/8).
		local status, progress = QuestScan(unit, data)
		return status ~= "done", progress or (status == "open" and "" or nil)
	end
	if Secret(related) or UnitIsPlayer(unit) or not UnitCanAttack("player", unit) then
		return false
	end
	local status, progress = QuestScan(unit, data)
	if status == "open" then
		return true, progress or ""
	end
	if Quests.db.dropObjectives then
		local drops = DropObjectives(UnitGUID(unit))
		if drops then
			return true, nil, drops
		end
	end
	return false
end
Quests.IsQuestUnit = IsQuestUnit

local function GetMarker(nameplate)
	local marker = markers[nameplate]
	if not marker then
		marker = CreateFrame("Frame", nil, nameplate)
		marker:SetSize(16, 16)
		marker:SetPoint("LEFT", nameplate, "RIGHT", -2, 0)
		marker.Icon = marker:CreateTexture(nil, "OVERLAY")
		marker.Icon:SetAllPoints()
		marker.Icon:SetTexture(QUEST_ICON)
		marker.Text = marker:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
		marker.Text:SetPoint("LEFT", marker, "RIGHT", 1, 0)
		markers[nameplate] = marker
	end
	return marker
end

-- Vertically centred on the health bar, right of the level box if shown.
local function PlaceMarker(marker, nameplate)
	local unitFrame = nameplate.UnitFrame
	local health = unitFrame and unitFrame.HealthBarsContainer
	marker:ClearAllPoints()
	if not health then
		marker:SetPoint("LEFT", nameplate, "RIGHT", -2, 0)
		return
	end
	local level = unitFrame.PlayerLevelDiffFrame
	local offset = 3
	if level and level:IsShown() then
		offset = offset + ns.Number(level:GetWidth(), 0)
	end
	marker:SetPoint("LEFT", health, "RIGHT", offset, 0)
end

local function ObjectiveText(text)
	if type(text) == "string" and not Secret(text) then
		return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%s*%-%s+", ""):match("^%s*(.-)%s*$"))
	end
end

-- The tooltip of a unit lists the objectives the game left out (quest title and the objective line).
local function OnUnitTooltip(tooltip, data)
	if not Quests.db.dropObjectives or tooltip:IsForbidden() or tooltip ~= GameTooltip or Secret(data) or not data then
		return
	end
	local drops = DropObjectives(data.guid)
	if not drops then
		return
	end
	local shown, questID, lastQuestID = {}
	-- Reuse the native quest heading when nothing else has been appended below it.
	local lastLine = tooltip:NumLines()
	for _, line in ipairs(data.lines or {}) do
		if line.type == Enum.TooltipDataLineType.QuestTitle then
			questID = ns.Number(line.id)
			if questID then
				shown[questID] = shown[questID] or {}
			end
		elseif line.type == Enum.TooltipDataLineType.QuestObjective and questID then
			local text = ObjectiveText(line.leftText)
			if text then
				shown[questID][text] = true
			end
		end
		if (line.type == Enum.TooltipDataLineType.QuestTitle or line.type == Enum.TooltipDataLineType.QuestObjective)
			and ns.Number(line.lineIndex) == lastLine then
			lastQuestID = questID
		end
	end
	local added = false
	for _, entry in ipairs(drops) do
		local text = ObjectiveText(entry.text)
		local objectives = shown[entry.questID]
		if text and type(entry.title) == "string" and not Secret(entry.title) and (not objectives or not objectives[text]) then
			if lastQuestID ~= entry.questID then
				tooltip:AddLine(entry.title, 1, 0.82, 0)
				lastQuestID = entry.questID
			end
			tooltip:AddLine("- " .. entry.text, 1, 1, 1)
			added = true
		end
	end
	if added then
		tooltip:Show()
	end
end

local function UpdateNameplate(unit)
	local nameplate = C_NamePlate.GetNamePlateForUnit(unit)
	if not nameplate or nameplate:IsForbidden() then
		return
	end
	local isQuest, progress, drops
	if Quests.db.nameplateIcons then
		isQuest, progress, drops = IsQuestUnit(unit)
	end
	if isQuest then
		local marker = GetMarker(nameplate)
		PlaceMarker(marker, nameplate)
		if not progress and Quests.db.dropObjectives then
			drops = drops or DropObjectives(UnitGUID(unit))
			local first = drops and drops[1]
			progress = first and ns.Number(first.need, 0) > 1 and ("%d/%d"):format(ns.Number(first.have, 0), first.need) or nil
		end
		marker.Text:SetText(progress or "")
		marker:Show()
	elseif markers[nameplate] then
		markers[nameplate]:Hide()
	end
end

local nameplatesPending = false

function Quests:QueueNameplateRefresh()
	if nameplatesPending or (not self.db.nameplateIcons and not next(markers)) then
		return
	end
	nameplatesPending = true
	ns.After("Quests: refresh nameplates", 0, function()
		nameplatesPending = false
		Quests:RefreshNameplates()
	end)
end

function Quests:RefreshNameplates()
	for _, nameplate in ipairs(C_NamePlate.GetNamePlates() or {}) do
		local unit = nameplate.unitToken or (nameplate.UnitFrame and nameplate.UnitFrame.unit)
		if unit then
			UpdateNameplate(unit)
		elseif markers[nameplate] then
			markers[nameplate]:Hide()
		end
	end
end

---------------------------------------------------------------------------
-- Extra button for the usable quest item of the nearest quest
---------------------------------------------------------------------------
local ITEM_INTERVAL = 0.5
local ITEM_MAX_DIST_SQ = 150 * 150 -- yards²: show when the quest area is this close
local itemButton, itemTicker
local PLACEHOLDER_ICON = 134400

_G["BINDING_NAME_CLICK ForeverPlusQuestItemButton:LeftButton"] = L.QUESTS_ITEM_BINDING

-- Index of the quest log entry whose item should be shown, or nil.
local function PickQuestItem()
	local best, bestDist
	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local link, _, _, showWhenComplete = GetQuestLogSpecialItemInfo(index)
		local info = link and C_QuestLog.GetInfo(index)
		if info and info.questID and (showWhenComplete or not C_QuestLog.IsComplete(info.questID)) then
			local inRange = IsQuestLogSpecialItemInRange(index)
			if inRange == 1 then
				return index
			end
			local distSq = C_QuestLog.GetDistanceSqToQuest(info.questID)
			if distSq and distSq <= ITEM_MAX_DIST_SQ and (not bestDist or distSq < bestDist) then
				best, bestDist = index, distSq
			end
		end
	end
	return best
end

-- The button is a secure action button: using quest items is reserved for
-- secure code. Item and visibility can only change out of combat.
local function UpdateItemButton()
	local button = itemButton
	-- The frame needs a refresh on every update: the icon gets its size late,
	-- and the client can show the template's own frame art again.
	ns.FrameActionButton(button)
	local inCombat = InCombatLockdown()
	local index = button.questLogIndex
	if not inCombat then
		index = Quests.db.itemButton and PickQuestItem()
		button.questLogIndex = index
		local link = index and GetQuestLogSpecialItemInfo(index)
		local itemID = link and link:match("item:(%d+)")
		button:SetAttribute("item", itemID and ("item:" .. itemID) or nil)
	end
	if not index then
		if inCombat then
			return
		end
		if Quests.db.itemButton and ns:IsEditModeActive() then
			button.icon:SetTexture(PLACEHOLDER_ICON)
			button.Count:SetText("")
			button:Show()
		else
			button:Hide()
		end
		return
	end
	local _, texture, charges = GetQuestLogSpecialItemInfo(index)
	button.icon:SetTexture(texture)
	button.Count:SetText(charges and charges > 1 and charges or "")
	local start, duration, enable = GetQuestLogSpecialItemCooldown(index)
	if start then
		CooldownFrame_Set(button.cooldown, start, duration, enable)
	end
	-- Red while the target is out of range.
	if IsQuestLogSpecialItemInRange(index) == 0 then
		button.icon:SetVertexColor(1, 0.3, 0.3)
	else
		button.icon:SetVertexColor(1, 1, 1)
	end
	if not inCombat then
		button:Show()
	end
end

local function CreateItemButton()
	local button = CreateFrame("Button", "ForeverPlusQuestItemButton", UIParent, "ActionButtonTemplate, SecureActionButtonTemplate")
	button:SetSize(40, 40)
	button:RegisterForClicks("AnyUp", "AnyDown")
	button:SetAttribute("type", "item")
	button:SetScript("OnEnter", function(self)
		if self.questLogIndex then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetQuestLogSpecialItem(self.questLogIndex)
		end
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	button:Hide()
	ns.FrameActionButton(button)
	itemButton = button
	ns:RegisterEditFrame(button, "QuestItem", L.QUESTS_ITEM_BUTTON, { "CENTER", UIParent, "CENTER", 0, -180 }, UpdateItemButton)
end

function Quests:UpdateItemTicker()
	-- The button is a protected frame.
	if InCombatLockdown() then
		ns.RunOutOfCombat(function()
			Quests:UpdateItemTicker()
		end)
		return
	end
	if self.db.itemButton then
		if not itemButton then
			CreateItemButton()
		end
		itemTicker = itemTicker or ns.NewTicker("Quests: UpdateItemButton", ITEM_INTERVAL, UpdateItemButton)
		UpdateItemButton()
	else
		if itemTicker then
			itemTicker:Cancel()
			itemTicker = nil
		end
		if itemButton then
			itemButton:Hide()
		end
	end
end

---------------------------------------------------------------------------
-- Quest tracker: order, class quests first, a tab for instance quests and an
-- optional filter for the current region. ForeverPlus remembers which quests
-- the player tracks and shows the matching ones in the chosen order by
-- re-adding the watches (Blizzard's tracker lists them in watch order).
---------------------------------------------------------------------------
local SORT_DELAY = 1
local DISTANCE_INTERVAL = 10
local VERIFY_DELAY = 0.5
local SORT_MODES = { "default", "level", "zone", "distance", "name", "progress" }
local SORT_TABS = { "world", "instance" }
local INSTANCE_TAGS = { [81] = true, [62] = true, [85] = true, [88] = true, [89] = true }
local MAX_WATCHES = Constants and Constants.QuestWatchConsts and Constants.QuestWatchConsts.MAX_QUEST_WATCHES or 25
local sortPending, sortTicker
local writing = false -- our own re-adding; its watch list events are synchronous and ignored
local managing = false
local forced = {} -- tracked by the player in this zone despite the region filter
-- Whether a new watch lands at the top; found out from the result.
local addsOnTop = false
local playerClassName = UnitClass("player")

local function TextLess(a, b)
	if strcmputf8i then
		return strcmputf8i(a, b) < 0
	end
	return a:lower() < b:lower()
end

-- Names of all dungeon and raid maps; the quest log files instance quests
-- under the instance's name.
local MAX_MAP_ID = 2500
local instanceNames

local QueueSort

local questHeaders = {} -- questID -> quest log header, filled by QuestFacts
local instanceCache, instanceCacheNames, instanceCachePre = {}, nil, nil

-- Built in slices after the first request; until then quest tags and
-- QuestieDB decide alone, and the tracker sorts again once it is complete.
local function InstanceNames()
	if not instanceNames then
		instanceNames = {}
		ns.RunSliced("Quests: instance names", MAX_MAP_ID, function(mapID)
			local info = C_Map.GetMapInfo(mapID)
			if info and info.mapType == Enum.UIMapType.Dungeon and info.name then
				instanceNames[info.name] = true
			end
		end, function()
			wipe(instanceCache)
			if QueueSort then
				QueueSort()
			end
		end)
	end
	return instanceNames
end

-- Instance quest: QuestieDB (quest zone is an instance, or with the option
-- a quest leading to one), otherwise the quest log header or quest tag.
local function IsInstanceQuest(questID)
	local names = InstanceNames()
	local pre = Quests.db.instancePreQuests and true or false
	if instanceCacheNames ~= names or instanceCachePre ~= pre then
		wipe(instanceCache)
		instanceCacheNames, instanceCachePre = names, pre
	end
	local header = questHeaders[questID]
	local cached = instanceCache[questID]
	if cached and cached.header == header then
		return cached.value
	end
	local value
	local qdb = ns.QuestieDB
	if qdb.IsDungeonQuest(questID) then
		value = true
	elseif pre and qdb.LeadsToDungeon(questID) then
		value = true
	elseif header and names[header] then
		value = true
	else
		local tag = C_QuestLog.GetQuestTagInfo and C_QuestLog.GetQuestTagInfo(questID)
		value = tag and INSTANCE_TAGS[tag.tagID] and true or false
	end
	instanceCache[questID] = { header = header, value = value }
	return value
end

local function QuestFacts(sorting, countingTabs)
	local db, wanted = Quests.db, Quests.cdb.watched
	local progress = sorting and db.trackerSort == "progress"
	local ready = progress or (sorting and db.readyOnly)
	local distance = sorting and db.trackerSort == "distance"
	local instances = countingTabs or (sorting and (db.instanceTab or db.regionOnly))
	local facts, zone = {}, ""
	local currentZone = sorting and GetZoneText()
	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(index)
		if info then
			if info.isHeader then
				zone = info.title or ""
			elseif info.questID then
				local questID = info.questID
				questHeaders[questID] = zone
				local fact = {
					index = index, level = info.level or 0, title = info.title or "", zone = zone,
					here = zone == currentZone,
					class = zone == playerClassName,
				}
				facts[questID] = fact
				if not wanted or wanted[questID] then
					fact.instance = instances and IsInstanceQuest(questID) or false
					if ready then
						fact.ready = ns.IsQuestReady(questID, index)
					end
					if progress then
						local done, total = 0, 0
						for _, objective in ipairs(C_QuestLog.GetQuestObjectives(questID) or {}) do
							done = done + min(objective.numFulfilled or 0, objective.numRequired or 0)
							total = total + (objective.numRequired or 0)
						end
						fact.progress = total > 0 and done / total or 0
					end
					if distance then
						local distanceSq, onContinent = C_QuestLog.GetDistanceSqToQuest(questID)
						fact.distance = onContinent and distanceSq or math.huge
					end
				end
			end
		end
	end
	return facts
end

-- Strict orders: equal keys fall back to the quest log position.
local COMPARE = {
	default = function(a, b)
		return a.index < b.index
	end,
	level = function(a, b)
		if a.level ~= b.level then
			return a.level < b.level
		end
		return a.index < b.index
	end,
	zone = function(a, b)
		if a.here ~= b.here then
			return a.here
		end
		if a.zone ~= b.zone then
			return TextLess(a.zone, b.zone)
		end
		return a.index < b.index
	end,
	distance = function(a, b)
		if a.distance ~= b.distance then
			return a.distance < b.distance
		end
		return a.index < b.index
	end,
	name = function(a, b)
		if a.title ~= b.title then
			return TextLess(a.title, b.title)
		end
		return a.index < b.index
	end,
	progress = function(a, b)
		if a.ready ~= b.ready then
			return a.ready
		end
		if a.progress ~= b.progress then
			return a.progress > b.progress
		end
		return a.index < b.index
	end,
}

local function CurrentWatches(facts)
	local list = {}
	for watch = 1, C_QuestLog.GetNumQuestWatches() do
		local questID = C_QuestLog.GetQuestIDForQuestWatchIndex(watch)
		if questID and facts[questID] then
			list[#list + 1] = questID
		end
	end
	return list
end

local function SameOrder(a, b, reversed)
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[reversed and #b + 1 - i or i] then
			return false
		end
	end
	return true
end

local orderVerified = false

local function WriteWatches(current, sorted)
	local nextToKeep = 1
	for _, questID in ipairs(current) do
		if questID == sorted[nextToKeep] then
			nextToKeep = nextToKeep + 1
		end
	end
	local onlyRemoving = nextToKeep > #sorted
	local keepPrefix, keepSuffix = 0, 0
	if not onlyRemoving and orderVerified then
		if addsOnTop then
			while keepSuffix < #current and keepSuffix < #sorted
				and current[#current - keepSuffix] == sorted[#sorted - keepSuffix] do
				keepSuffix = keepSuffix + 1
			end
		else
			while keepPrefix < #current and keepPrefix < #sorted
				and current[keepPrefix + 1] == sorted[keepPrefix + 1] do
				keepPrefix = keepPrefix + 1
			end
		end
	end
	-- Removing the watch of the super tracked quest also ends its navigation.
	local superTracked = C_SuperTrack.GetSuperTrackedQuestID()
	writing = true
	local ok, err = pcall(function()
		if onlyRemoving then
			nextToKeep = 1
			for _, questID in ipairs(current) do
				if questID == sorted[nextToKeep] then
					nextToKeep = nextToKeep + 1
				else
					C_QuestLog.RemoveQuestWatch(questID)
				end
			end
			return
		end
		local removeStart = keepPrefix + 1
		local removeEnd = #current - keepSuffix
		for i = removeStart, removeEnd do
			C_QuestLog.RemoveQuestWatch(current[i])
		end
		local first, last, step = keepPrefix + 1, #sorted - keepSuffix, 1
		if addsOnTop then
			first, last, step = #sorted - keepSuffix, keepPrefix + 1, -1
		end
		for i = first, last, step do
			C_QuestLog.AddQuestWatch(sorted[i])
		end
	end)
	writing = false
	if not ok then
		error(err, 0)
	end
	if superTracked and superTracked ~= 0 and C_QuestLog.GetQuestWatchType(superTracked) ~= nil
		and C_SuperTrack.GetSuperTrackedQuestID() ~= superTracked then
		C_SuperTrack.SetSuperTrackedQuestID(superTracked)
	end
	return onlyRemoving
end

-- Something to manage at all; otherwise Blizzard's tracker stays untouched.
local function IsManaging()
	local db = Quests.db
	return db.trackerSort ~= "default" or db.classFirst or db.instanceTab or db.regionOnly or db.readyOnly
end

local function WantedList(facts, current)
	local cdb = Quests.cdb
	if not cdb.watched then
		cdb.watched = {}
		for _, questID in ipairs(current or CurrentWatches(facts)) do
			cdb.watched[questID] = true
		end
	end
	-- Quests no longer in the log are forgotten (only once the log is loaded).
	if next(facts) then
		for questID in pairs(cdb.watched) do
			if not facts[questID] and not C_QuestLog.IsOnQuest(questID) then
				cdb.watched[questID] = nil
			end
		end
	end
	return cdb.watched
end

local function TabCounts(facts, wanted)
	facts = facts or QuestFacts(false, true)
	local world, instance = 0, 0
	for questID in pairs(wanted or WantedList(facts)) do
		if facts[questID] then
			if facts[questID].instance then
				instance = instance + 1
			else
				world = world + 1
			end
		end
	end
	return world, instance
end

-- The selected tab, or the other one while the selected tab has no quest:
-- an empty tracker would hide its header and with it the tabs.
local function EffectiveTab(world, instance)
	local tab = Quests.cdb.trackerTab
	if tab == "instance" and instance == 0 then
		return "world"
	elseif tab ~= "instance" and world == 0 and instance > 0 then
		return "instance"
	end
	return tab == "instance" and "instance" or "world"
end

local function Passes(questID, fact, tab, everything)
	local db = Quests.db
	if db.readyOnly and not everything and not fact.ready then
		return false
	end
	if db.instanceTab then
		if (tab == "instance") ~= fact.instance then
			return false
		end
	end
	if db.regionOnly and not fact.instance and not fact.class and not forced[questID] then
		return fact.here or (C_QuestLog.IsOnMap and C_QuestLog.IsOnMap(questID)) or false
	end
	return true
end

-- Watches that should be shown, in order.
local function DesiredWatches(facts, wanted, tab)
	local compare = COMPARE[Quests.db.trackerSort] or COMPARE.default
	local classFirst = Quests.db.classFirst
	local list = {}
	for questID in pairs(wanted) do
		local fact = facts[questID]
		if fact and Passes(questID, fact, tab) then
			list[#list + 1] = questID
		end
	end
	-- Nothing ready: show everything, an empty tracker would hide its header and the buttons.
	if #list == 0 and Quests.db.readyOnly then
		for questID in pairs(wanted) do
			local fact = facts[questID]
			if fact and Passes(questID, fact, tab, true) then
				list[#list + 1] = questID
			end
		end
	end
	table.sort(list, function(a, b)
		local fa, fb = facts[a], facts[b]
		if classFirst and fa.class ~= fb.class then
			return fa.class
		end
		return compare(fa, fb)
	end)
	for i = #list, MAX_WATCHES + 1, -1 do
		list[i] = nil
	end
	return list
end

local SortTracker

-- Checks the result once; a reversed list means new watches land on top.
local function VerifyOrder(sorted)
	if InCombatLockdown() then
		return
	end
	local current = CurrentWatches(QuestFacts())
	if not SameOrder(current, sorted) and SameOrder(current, sorted, true) then
		addsOnTop = not addsOnTop
		orderVerified = false
		WriteWatches(current, sorted)
		orderVerified = true
	elseif SameOrder(current, sorted) then
		orderVerified = true
	end
end

local UpdateTabs

function SortTracker()
	sortPending = false
	if InCombatLockdown() then
		ns.RunOutOfCombat(QueueSort) -- the tracker is not touched in combat; sort afterwards
		return
	end
	if not IsManaging() then
		if UpdateTabs then
			UpdateTabs()
		end
		return
	end
	local facts = QuestFacts(true)
	local current = CurrentWatches(facts)
	local wanted = WantedList(facts, current)
	local world, instance, tab
	if Quests.db.instanceTab then
		world, instance = TabCounts(facts, wanted)
		tab = EffectiveTab(world, instance)
	end
	if UpdateTabs then
		UpdateTabs(world, instance, tab)
	end
	local desired = DesiredWatches(facts, wanted, tab)
	if SameOrder(current, desired) then
		return
	end
	if not WriteWatches(current, desired) then
		ns.After("Quests: SortTracker (timer)", VERIFY_DELAY, function()
			VerifyOrder(desired)
		end)
	end
end

function QueueSort()
	if not sortPending and IsManaging() then
		sortPending = true
		C_Timer.After(SORT_DELAY, ns.Measured("Quests: tracker sort", SortTracker))
	end
end

function Quests:QueueTrackerSort()
	QueueSort()
end

-- Player's own tracking changes are remembered; ours are ignored.
local function OnWatchListChanged(_, _, questID, added)
	if writing then
		return
	end
	if questID and IsManaging() then
		local watched = WantedList(QuestFacts())
		if added == nil then
			added = C_QuestLog.GetQuestWatchType and C_QuestLog.GetQuestWatchType(questID) ~= nil
		end
		watched[questID] = added and true or nil
		if added then
			forced[questID] = true
			-- A quest tracked from the other tab switches to that tab.
			if Quests.db.instanceTab then
				Quests.cdb.trackerTab = IsInstanceQuest(questID) and "instance" or "world"
			end
		end
	end
	QueueSort()
end

local function OnZoneChanged()
	wipe(forced)
	-- Entering or leaving a dungeon or raid picks the matching tab.
	if Quests.db.instanceTab then
		local inInstance, instanceType = IsInInstance()
		local tab = inInstance and (instanceType == "party" or instanceType == "raid") and "instance" or "world"
		if Quests.lastInstanceState ~= tab then
			Quests.lastInstanceState = tab
			Quests.cdb.trackerTab = tab
		end
	end
	QueueSort()
end

-- Switching everything off shows all tracked quests again in log order.
local function RestoreWatches()
	if InCombatLockdown() or not Quests.cdb.watched then
		return
	end
	local facts = QuestFacts()
	local list = {}
	for questID in pairs(WantedList(facts)) do
		if facts[questID] then
			list[#list + 1] = questID
		end
	end
	table.sort(list, function(a, b)
		return facts[a].index < facts[b].index
	end)
	WriteWatches(CurrentWatches(facts), list)
end

local lastDistMap, lastDistX, lastDistY
local DIST_MOVE_EPS = 0.002

local function QueueDistanceSort()
	local mapID = ns.Number(C_Map.GetBestMapForUnit("player"))
	local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	if pos then
		local x, y = pos:GetXY()
		x, y = ns.Number(x), ns.Number(y)
		if x and y and mapID == lastDistMap and lastDistX and lastDistY
			and math.abs(x - lastDistX) + math.abs(y - lastDistY) < DIST_MOVE_EPS then
			return
		end
		lastDistMap, lastDistX, lastDistY = mapID, x, y
	end
	QueueSort()
end

function Quests:UpdateTrackerSort(switched)
	local mode = self.db.trackerSort
	if sortTicker then
		sortTicker:Cancel()
		sortTicker = nil
	end
	lastDistMap, lastDistX, lastDistY = nil, nil, nil
	if mode == "distance" then
		sortTicker = ns.NewTicker("Quests: QueueSort", DISTANCE_INTERVAL, QueueDistanceSort)
	end
	local now = IsManaging()
	if now then
		-- Switched on in the settings: start from what is tracked right now.
		if switched and not managing then
			self.cdb.watched = nil
		end
		QueueSort()
	elseif managing and switched then
		ns.RunOutOfCombat(function()
			if not IsManaging() then
				RestoreWatches()
				Quests.cdb.watched = nil
			end
		end)
	end
	managing = now
	if UpdateTabs then
		UpdateTabs()
	end
end

---------------------------------------------------------------------------
-- Tabs on the tracker header: world quests | instance quests
---------------------------------------------------------------------------
local tabs, readyButton

local function UpdateReadyButton()
	if not readyButton then
		return
	end
	readyButton:SetShown(Quests.db.readyButton)
	local on = Quests.db.readyOnly
	readyButton.Icon:SetDesaturated(not on)
	readyButton.Icon:SetVertexColor((on and NORMAL_FONT_COLOR or GRAY_FONT_COLOR):GetRGB())
end

function UpdateTabs(world, instance, selected)
	if not tabs then
		return
	end
	local shown = Quests.db.instanceTab
	if shown ~= tabs.shown then
		tabs.shown = shown
		tabs.world:SetShown(shown)
		tabs.instance:SetShown(shown)
	end
	if not shown then
		return
	end
	if not world then
		world, instance = TabCounts()
	end
	selected = selected or EffectiveTab(world, instance)
	for _, key in ipairs(SORT_TABS) do
		local tab = tabs[key]
		local count = key == "world" and world or instance
		if tab.count ~= count then
			tab.count = count
			tab:SetText(("%s (%d)"):format(key == "world" and L.QUESTS_TAB_WORLD or L.QUESTS_TAB_INSTANCE, count))
			tab:SetWidth(tab:GetTextWidth() + 10)
		end
		if selected ~= tabs.selected then
			local color = key == selected and NORMAL_FONT_COLOR or GRAY_FONT_COLOR
			tab:GetFontString():SetTextColor(color:GetRGB())
			tab.Underline:SetShown(key == selected)
		end
	end
	tabs.selected = selected
end

local function CreateTab(header, key)
	local tab = CreateFrame("Button", nil, header)
	tab:SetHeight(16)
	tab:SetNormalFontObject("GameFontNormalSmall")
	tab:SetText(key)
	tab:SetHighlightAtlas("ui-questtrackerbutton-yellow-highlight", "ADD")
	tab.Underline = tab:CreateTexture(nil, "ARTWORK")
	tab.Underline:SetColorTexture(NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, 0.8)
	tab.Underline:SetHeight(1)
	tab.Underline:SetPoint("BOTTOMLEFT", 3, 0)
	tab.Underline:SetPoint("BOTTOMRIGHT", -3, 0)
	tab:SetScript("OnClick", function()
		local world, instance = TabCounts()
		if (key == "instance" and instance or world) == 0 then
			ns.Print(key == "instance" and L.QUESTS_TAB_EMPTY_INSTANCE or L.QUESTS_TAB_EMPTY_WORLD)
			return
		end
		Quests.cdb.trackerTab = key
		if InCombatLockdown() then
			UpdateTabs(world, instance)
		end
		SortTracker()
	end)
	return tab
end

local function ShowSortMenu(owner)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(L.QUESTS_SORT)
		for _, mode in ipairs(SORT_MODES) do
			ns.CreateMenuRadio(root, L["QUESTS_SORT_" .. mode], function()
				return Quests.db.trackerSort == mode
			end, function()
				ns.SetOption("Quests", "trackerSort", mode)
			end)
		end
	end)
end

local function CreateSortButton()
	-- The header of the whole tracker ("All objectives") has more room than the one of the quest list.
	local header = ObjectiveTrackerFrame and ObjectiveTrackerFrame.Header
	local minimize = header and header.MinimizeButton
	if not minimize then
		header = QuestObjectiveTracker and QuestObjectiveTracker.Header
		minimize = header and header.MinimizeButton
	end
	if not minimize then
		return
	end
	local button = CreateFrame("Button", nil, header)
	button:SetSize(16, 16)
	button:SetPoint("RIGHT", minimize, "LEFT", -2, 0)
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	if not icon:SetAtlas("ui-questtrackerbutton-filter") then
		icon:SetTexture([[Interface\ChatFrame\ChatFrameExpandArrow]])
	end
	button:SetHighlightAtlas("ui-questtrackerbutton-yellow-highlight", "ADD")
	button:SetScript("OnClick", ShowSortMenu)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip_SetTitle(GameTooltip, L.QUESTS_SORT)
		GameTooltip_AddNormalLine(GameTooltip, L["QUESTS_SORT_" .. Quests.db.trackerSort])
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)

	-- Only quests that are ready to be turned in; the same setting as in the options.
	readyButton = CreateFrame("Button", nil, header)
	readyButton:SetSize(16, 16)
	readyButton:SetPoint("RIGHT", button, "LEFT", -2, 0)
	readyButton.Icon = readyButton:CreateTexture(nil, "ARTWORK")
	readyButton.Icon:SetAllPoints()
	readyButton.Icon:SetAtlas("common-icon-checkmark")
	readyButton:SetHighlightAtlas("ui-questtrackerbutton-yellow-highlight", "ADD")
	readyButton:SetScript("OnClick", function()
		ns.SetOption("Quests", "readyOnly", not Quests.db.readyOnly)
	end)
	readyButton:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip_SetTitle(GameTooltip, L.QUESTS_READY_ONLY)
		GameTooltip_AddNormalLine(GameTooltip, Quests.db.readyOnly and L.QUESTS_READY_ON or L.QUESTS_READY_OFF)
		GameTooltip:Show()
	end)
	readyButton:SetScript("OnLeave", GameTooltip_Hide)

	tabs = { world = CreateTab(header, "world"), instance = CreateTab(header, "instance") }
	tabs.instance:SetPoint("RIGHT", readyButton, "LEFT", -4, 0)
	tabs.world:SetPoint("RIGHT", tabs.instance, "LEFT", -2, 0)
	UpdateReadyButton()
	UpdateTabs()
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Forever quests: quests added by Forever carry IDs far above the classic
-- ones (classic data ends at 9665, Forever's new quests start at 76156).
-- They get a blue accent bar on the left, a star in front of the title or
-- their own title colour, in the quest log and in the tracker. Blizzard
-- rebuilds both lists itself; text changes show with their next update (no
-- forced refresh, which would run Blizzard's list code from addon code).
---------------------------------------------------------------------------
local FOREVER_FIRST_QUEST = 10000
local FOREVER_COLOR = CreateColor(0.35, 0.8, 1)
local FOREVER_ICON = "|A:auctionhouse-icon-favorite:12:12|a "
local FOREVER_CODE = "|cff59ccff"
local FOREVER_BAR_WIDTH = 3
local accentBars = setmetatable({}, { __mode = "k" })

local function IsForeverQuest(questID)
	return type(questID) == "number" and questID >= FOREVER_FIRST_QUEST
end

local function MarkMode()
	return Quests.db.foreverMark and Quests.db.foreverMarkStyle or nil
end

-- Own texture left of the quest title, keeping the difficulty colour intact.
local function UpdateAccentBar(owner, anchor, offsetX, show)
	local bar = accentBars[owner]
	if not show then
		if bar then
			bar:Hide()
		end
		return
	end
	if not (owner and owner.CreateTexture and anchor) then
		return
	end
	if not bar then
		bar = owner:CreateTexture(nil, "ARTWORK")
		bar:SetColorTexture(FOREVER_COLOR.r, FOREVER_COLOR.g, FOREVER_COLOR.b, 0.95)
		bar:SetWidth(FOREVER_BAR_WIDTH)
		accentBars[owner] = bar
	end
	bar:ClearAllPoints()
	bar:SetPoint("TOPRIGHT", anchor, "TOPLEFT", offsetX, 1)
	bar:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMLEFT", offsetX, -1)
	bar:Show()
end

local function HideAllAccentBars()
	for _, bar in pairs(accentBars) do
		bar:Hide()
	end
end

local function MarkText(fontString)
	local text = fontString:GetText()
	if type(text) == "string" and not ns.Secret(text) and not text:find(FOREVER_ICON, 1, true) then
		fontString:SetText(FOREVER_ICON .. text)
	end
end

-- The name in the Forever blue as a colour code in the text: Blizzard's own
-- colouring (difficulty, highlight) cannot override it.
local function ColorText(fontString)
	local text = fontString:GetText()
	if type(text) == "string" and not ns.Secret(text) and text ~= "" and text:sub(1, #FOREVER_CODE) ~= FOREVER_CODE then
		fontString:SetText(FOREVER_CODE .. text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. "|r")
	end
end

local function RecolorBlock(block)
	if MarkMode() == "COLOR" and IsForeverQuest(block.poiQuestID or block.id) and block.HeaderText then
		block.HeaderText:SetTextColor(FOREVER_COLOR:GetRGB())
		ColorText(block.HeaderText)
	end
end

local hookedBlocks = {}

local function MarkTracker()
	local mode = MarkMode()
	if not (QuestObjectiveTracker and QuestObjectiveTracker.EnumerateActiveBlocks) then
		return
	end
	QuestObjectiveTracker:EnumerateActiveBlocks(function(block)
		local isForever = block.HeaderText and IsForeverQuest(block.poiQuestID or block.id)
		UpdateAccentBar(block, block.HeaderText, -4, mode == "BAR" and isForever)
		if isForever then
			if mode == "ICON" then
				MarkText(block.HeaderText)
			elseif mode == "COLOR" then
				if not hookedBlocks[block] and block.UpdateHighlight then
					hookedBlocks[block] = true
					hooksecurefunc(block, "UpdateHighlight", ns.Measured("Quests: block highlight", RecolorBlock))
				end
				RecolorBlock(block)
			end
		end
	end)
end

-- A faint WoW crest in the top right corner of the description of a Forever quest (quest log on the
-- map): a frame of its own just under the scroll area, so the text stays on top of it.
local watermark
local logoAtlas, logoSearched

-- The Forever logo as an atlas of the game, if the client has one (found by name once); else the crest.
local function FindLogoAtlas()
	if logoSearched then
		return logoAtlas
	end
	logoSearched = true
	local names = C_Texture and C_Texture.GetAtlasElements and C_Texture.GetAtlasElements()
	local best
	for _, name in ipairs(names or {}) do
		local lower = type(name) == "string" and name:lower()
		if lower and lower:find("forever", 1, true) and not lower:find("preset", 1, true) then
			-- A logo rather than an icon: "logo" in the name, else the longest atlas (largest art is not known; the first is taken).
			if lower:find("logo", 1, true) and (not best or #name < #best) then
				best = name
			end
		end
	end
	logoAtlas = best
	return logoAtlas
end

-- /fp logo: which atlases with "forever" in the name this client has.
function Quests.PrintLogoAtlases()
	local names = C_Texture and C_Texture.GetAtlasElements and C_Texture.GetAtlasElements() or {}
	local found = {}
	for _, name in ipairs(names) do
		if type(name) == "string" and name:lower():find("forever", 1, true) then
			found[#found + 1] = name
		end
	end
	ns.PrintAlways(L.QUESTS_LOGO_STATUS, #names, #found, table.concat(found, ", "), tostring(FindLogoAtlas()))
end

local function UpdateWatermark(questID)
	local details = QuestMapFrame and QuestMapFrame.DetailsFrame
	local scroll = details and details.ScrollFrame
	if not scroll then
		return
	end
	local show = Quests.db.foreverWatermark and IsForeverQuest(questID or details.questID)
	if not watermark then
		if not show then
			return
		end
		watermark = CreateFrame("Frame", nil, details)
		watermark:SetSize(96, 96)
		watermark:EnableMouse(false)
		local texture = watermark:CreateTexture(nil, "OVERLAY")
		texture:SetAllPoints()
		local atlas = FindLogoAtlas()
		if atlas and C_Texture.GetAtlasInfo(atlas) then
			-- The logo of the game, in its own colours, faint like a watermark.
			texture:SetAtlas(atlas)
			texture:SetAlpha(0.2)
		else
			texture:SetTexture(([[Interface\AddOns\%s\Media\iSquidMod\wowlogo]]):format(addonName))
			texture:SetTexCoord(0, 0.92, 0, 0.92)
			texture:SetVertexColor(0.55, 0.8, 1)
			texture:SetAlpha(0.22)
		end
	end
	-- In the corner, the same distance from the top and from the right (less text there).
	watermark:ClearAllPoints()
	watermark:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", -8, -8)
	watermark:SetFrameLevel(math.max(ns.Number(scroll:GetFrameLevel(), 1) - 1, 0))
	watermark:SetShown(show and true or false)
end

local hookedTitles = {}

local function RecolorTitle(button)
	if MarkMode() == "COLOR" and IsForeverQuest(button.questID) and button.Text then
		button.Text:SetTextColor(FOREVER_COLOR:GetRGB())
		ColorText(button.Text)
	end
end

local function MarkQuestLog()
	local mode = MarkMode()
	local pool = QuestScrollFrame and QuestScrollFrame.titleFramePool
	if not pool then
		return
	end
	for button in pool:EnumerateActive() do
		local isForever = button.Text and IsForeverQuest(button.questID)
		UpdateAccentBar(button, button.Text, -5, mode == "BAR" and isForever)
		if isForever then
			if mode == "ICON" then
				MarkText(button.Text)
			elseif mode == "COLOR" then
				if not hookedTitles[button] then
					hookedTitles[button] = true
					button:HookScript("OnLeave", RecolorTitle)
				end
				RecolorTitle(button)
			end
		end
	end
end

-- Map preview of the quest's objectives on hovering a tracker title
-- (Modules/QuestPreview.lua).
local function OnHeaderEnter(_, block)
	if Quests.db.trackerPreview and block then
		ns.QuestPreview.Show(block, block.id)
	end
end

-- Wowhead link in the right-click menus of the tracker and the quest log (Shift-click is the game's own
-- "stop tracking", so it is not used). An addon cannot open a browser: the link shows in a window to copy.
function Quests.WowheadURL(questID)
	return ns.WowheadURL("quest", questID)
end

function Quests.AddWowheadEntry(rootDescription, questID)
	questID = ns.Number(questID)
	if not (Quests.db.wowheadLink and questID and questID > 0) then
		return
	end
	rootDescription:CreateDivider()
	rootDescription:CreateButton(L.QUESTS_WOWHEAD, function()
		ns.ShowEditWindow("Wowhead", L.QUESTS_WOWHEAD, Quests.WowheadURL(questID), CLOSE, function() end, L.QUESTS_WOWHEAD_HINT)
	end)
end

function Quests.HookWowheadMenus()
	if not (Menu and Menu.ModifyMenu) then
		return
	end
	-- The tracker's menu carries no quest: it is the block under the mouse (OnBlockHeaderEnter).
	Menu.ModifyMenu("MENU_QUEST_OBJECTIVE_TRACKER", function(_, rootDescription)
		Quests.AddWowheadEntry(rootDescription, Quests.hoveredQuest)
	end)
	-- The quest log's menu belongs to the title button, which holds the quest (the waypoint menu with the same
	-- tag has none and gets no entry).
	Menu.ModifyMenu("MENU_QUEST_MAP_LOG_TITLE", function(owner, rootDescription)
		Quests.AddWowheadEntry(rootDescription, type(owner) == "table" and owner.questID)
	end)
end

local function HookPreview()
	for _, tracker in ipairs({ QuestObjectiveTracker or false, CampaignQuestObjectiveTracker or false }) do
		if tracker and tracker.OnBlockHeaderEnter then
			hooksecurefunc(tracker, "OnBlockHeaderEnter", function(_, block)
				Quests.hoveredQuest = block and block.id
			end)
		end
		if tracker and tracker.OnBlockHeaderEnter and tracker.OnBlockHeaderLeave then
			hooksecurefunc(tracker, "OnBlockHeaderEnter", ns.Measured("Quests: tracker preview", OnHeaderEnter))
			hooksecurefunc(tracker, "OnBlockHeaderLeave", ns.QuestPreview.Hide)
		end
	end
end

-- Loot sparkle on quest items (the game uses the same setting for quest givers). Graphics presets switch it
-- off; the option switches it back on and gives the earlier value back when it is turned off.
local SPARKLE = "outlineModeShowLootEffectWhenDisabled"

function Quests.ApplySparkle()
	local current = GetCVar(SPARKLE)
	if type(current) ~= "string" then return end -- unknown to this client
	local db = Quests.db
	if db.lootSparkle then
		if db.sparkleBefore == nil then db.sparkleBefore = current end
		if current ~= "1" then SetCVar(SPARKLE, "1") end
	elseif db.sparkleBefore ~= nil then
		SetCVar(SPARKLE, db.sparkleBefore)
		db.sparkleBefore = nil
	end
	Quests:ToggleEvent("CVAR_UPDATE", db.lootSparkle, function(_, _, name, value)
		if name == SPARKLE and value ~= "1" then Quests.ApplySparkle() end
	end)
end

function Quests:OnInitialize()
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, ns.Measured("Quests: drop objectives", OnUnitTooltip))
end

function Quests:OnLogin()
	Quests.HookWowheadMenus()
	Quests.ApplySparkle()
	if QuestLogQuests_Update then
		hooksecurefunc("QuestLogQuests_Update", ns.Measured("Quests: Forever marks (log)", MarkQuestLog))
	end
	if QuestMapFrame_ShowQuestDetails then
		hooksecurefunc("QuestMapFrame_ShowQuestDetails", ns.Measured("Quests: Forever watermark", UpdateWatermark))
	end
	if QuestMapFrame and QuestMapFrame.DetailsFrame then
		QuestMapFrame.DetailsFrame:HookScript("OnHide", function()
			if watermark then
				watermark:Hide()
			end
		end)
	end
	ns.OnAddOnLoaded("Blizzard_ObjectiveTracker", function()
		if QuestObjectiveTracker and QuestObjectiveTracker.Update then
			hooksecurefunc(QuestObjectiveTracker, "Update", ns.Measured("Quests: Forever marks (tracker)", MarkTracker))
		end
	end)
	-- QuestieDB quest chains for pre-quests of instance quests, built in the
	-- background a little after login.
	ns.After("Quests: OnLogin (timer)", 5, function()
		if self.db.instanceTab and self.db.instancePreQuests then
			ns.QuestieDB.BuildChains(QueueSort)
		end
	end)
	self:RegisterEvent("QUEST_LOG_UPDATE", QueueScan)
	self:RegisterEvent("NAME_PLATE_UNIT_ADDED", function(_, _, unit)
		UpdateNameplate(unit)
	end)
	self:RegisterEvent("NAME_PLATE_UNIT_REMOVED", function(_, _, unit)
		local nameplate = C_NamePlate.GetNamePlateForUnit(unit)
		if nameplate and markers[nameplate] then
			markers[nameplate]:Hide()
		end
	end)
	QueueScan()
	self:UpdateItemTicker()
	ns.OnAddOnLoaded("Blizzard_ObjectiveTracker", CreateSortButton)
	ns.OnAddOnLoaded("Blizzard_ObjectiveTracker", HookPreview)
	self:RegisterEvent("QUEST_ACCEPTED", QueueSort)
	self:RegisterEvent("QUEST_REMOVED", function(_, _, questID)
		if questID and self.cdb.watched then
			self.cdb.watched[questID] = nil
		end
		QueueSort()
	end)
	self:RegisterEvent("QUEST_WATCH_LIST_CHANGED", OnWatchListChanged)
	-- Blizzard sorts the watches by proximity on zone changes.
	self:RegisterEvent("ZONE_CHANGED_NEW_AREA", OnZoneChanged)
	self:RegisterEvent("ZONE_CHANGED", QueueSort)
	self:RegisterEvent("PLAYER_ENTERING_WORLD", OnZoneChanged)
	self:UpdateTrackerSort()
end

function Quests:OnOptionChanged(key, value)
	if key == "foreverWatermark" then
		UpdateWatermark()
	elseif key == "foreverMark" or key == "foreverMarkStyle" then
		if MarkMode() == "BAR" then
			MarkTracker()
			MarkQuestLog()
		else
			HideAllAccentBars()
		end
	elseif key == "lootSparkle" then
		Quests.ApplySparkle()
	end
	if key == "sounds" then
		-- Off silences both; on brings back the defaults if both were silent.
		if not value then
			ns.SetOption("Quests", "completeSound", "none")
			ns.SetOption("Quests", "progressSound", "none")
		elseif self.db.completeSound == "none" and self.db.progressSound == "none" then
			ns.SetOption("Quests", "completeSound", self.defaults.completeSound)
			ns.SetOption("Quests", "progressSound", self.defaults.progressSound)
		end
	elseif (key == "completeSound" or key == "progressSound") and value ~= "none" and not self.db.sounds then
		ns.SetOption("Quests", "sounds", true)
	elseif key == "trackerPreview" and not value then
		ns.QuestPreview.Hide()
	elseif key == "nameplateIcons" or key == "dropObjectives" then
		self:RefreshNameplates()
	elseif key == "itemButton" then
		self:UpdateItemTicker()
	elseif key == "readyButton" then
		UpdateReadyButton()
	elseif key == "readyOnly" then
		UpdateReadyButton()
		self:UpdateTrackerSort(true)
	elseif key == "trackerSort" or key == "classFirst" or key == "instanceTab" or key == "regionOnly" or key == "instancePreQuests" then
		if self.db.instanceTab and self.db.instancePreQuests then
			ns.QuestieDB.BuildChains(QueueSort)
		end
		self:UpdateTrackerSort(true)
	end
end

local SOUND_CHOICES = {
	{ "peon", L.QUESTS_SOUND_PEON }, { "peonReady", L.QUESTS_SOUND_PEON_READY }, { "complete", L.QUESTS_SOUND_COMPLETE },
	{ "ping", L.QUESTS_SOUND_PING }, { "select", L.QUESTS_SOUND_SELECT }, { "none", L.QUESTS_SOUND_NONE },
}

-- The sounds are offered to other modules (bags full).
ns.AlertSounds = { play = Play, choices = SOUND_CHOICES }

-- Sounds for warnings (marked enemies, rare creatures): the raid warning first, then the quest sounds.
function ns.AlertSounds.WarningChoices()
	local choices = { { "warning", L.QUESTS_SOUND_WARNING } }
	for _, entry in ipairs(SOUND_CHOICES) do
		if entry[1] ~= "none" then choices[#choices + 1] = entry end
	end
	return choices
end

function ns.AlertSounds.PlayWarning(choice)
	if choice == "warning" or not choice then
		PlaySound(SOUNDKIT.RAID_WARNING, "Master")
	else
		ns.AlertSounds.play(choice)
	end
end

Quests.options = {
	{ type = "header", name = L.QUESTS_SOUNDS },
	{ key = "sounds", type = "toggle", name = L.QUESTS_SOUNDS_ENABLE, desc = L.QUESTS_SOUNDS_ENABLE_DESC },
	{ key = "completeSound", type = "dropdown", name = L.QUESTS_COMPLETE_SOUND, desc = L.QUESTS_COMPLETE_SOUND_DESC, values = SOUND_CHOICES, parent = "sounds" },
	{ type = "button", name = L.QUESTS_TEST_COMPLETE, text = L.QUESTS_TEST, func = function()
		Play(Quests.db.completeSound)
	end },
	{ key = "progressSound", type = "dropdown", name = L.QUESTS_PROGRESS_SOUND, desc = L.QUESTS_PROGRESS_SOUND_DESC, values = SOUND_CHOICES, parent = "sounds" },
	{ type = "button", name = L.QUESTS_TEST_PROGRESS, text = L.QUESTS_TEST, func = function()
		Play(Quests.db.progressSound)
	end },
	{ type = "header", name = L.QUESTS_TRACKER },
	{ key = "trackerSort", type = "dropdown", name = L.QUESTS_SORT, desc = L.QUESTS_SORT_DESC, values = function()
		local values = {}
		for _, mode in ipairs(SORT_MODES) do
			values[#values + 1] = { mode, L["QUESTS_SORT_" .. mode] }
		end
		return values
	end },
	{ key = "classFirst", type = "toggle", name = L.QUESTS_CLASS_FIRST, desc = L.QUESTS_CLASS_FIRST_DESC },
	{ key = "instanceTab", type = "toggle", name = L.QUESTS_INSTANCE_TAB, desc = L.QUESTS_INSTANCE_TAB_DESC },
	{ key = "instancePreQuests", type = "toggle", name = L.QUESTS_INSTANCE_PREQUESTS, desc = L.QUESTS_INSTANCE_PREQUESTS_DESC, parent = "instanceTab" },
	{ key = "regionOnly", type = "toggle", name = L.QUESTS_REGION_ONLY, desc = L.QUESTS_REGION_ONLY_DESC },
	{ key = "readyOnly", type = "toggle", name = L.QUESTS_READY_ONLY, desc = L.QUESTS_READY_ONLY_DESC },
	{ key = "readyButton", type = "toggle", name = L.QUESTS_READY_BUTTON, desc = L.QUESTS_READY_BUTTON_DESC },
	{ key = "trackerPreview", type = "toggle", name = L.QUESTS_TRACKER_PREVIEW, desc = L.QUESTS_TRACKER_PREVIEW_DESC },
	{ key = "wowheadLink", type = "toggle", name = L.QUESTS_WOWHEAD_OPTION, desc = L.QUESTS_WOWHEAD_OPTION_DESC },
	{ type = "header", name = L.QUESTS_SHARE_HEADER },
	{ key = "shareDone", type = "toggle", name = L.QUESTS_SHARE_DONE, desc = L.QUESTS_SHARE_DONE_DESC, new = true },
	{ key = "sharePartial", type = "toggle", name = L.QUESTS_SHARE_PARTIAL, desc = L.QUESTS_SHARE_PARTIAL_DESC, new = true },
	{ type = "header", name = L.QUESTS_FOREVER_HEADER },
	{ key = "foreverMark", type = "toggle", name = L.QUESTS_FOREVER_MARK, desc = L.QUESTS_FOREVER_MARK_DESC },
	{ key = "foreverMarkStyle", type = "dropdown", name = L.QUESTS_FOREVER_STYLE, parent = "foreverMark", values = {
		{ "BAR", L.QUESTS_FOREVER_STYLE_BAR }, { "ICON", L.QUESTS_FOREVER_STYLE_ICON }, { "COLOR", L.QUESTS_FOREVER_STYLE_COLOR },
	} },
	{ key = "foreverWatermark", type = "toggle", name = L.QUESTS_FOREVER_WATERMARK, desc = L.QUESTS_FOREVER_WATERMARK_DESC, new = true },
	{ key = "lootSparkle", type = "toggle", name = L.QUESTS_LOOT_SPARKLE, desc = L.QUESTS_LOOT_SPARKLE_DESC },
	{ type = "header", name = L.QUESTS_WINDOW },
	{ type = "header", name = L.QUESTS_ITEM_BUTTON },
	{ key = "itemButton", type = "toggle", name = L.QUESTS_ITEM_BUTTON_OPT, desc = L.QUESTS_ITEM_BUTTON_DESC },
	{ type = "header", name = L.QUESTS_NAMEPLATES },
	{ key = "nameplateIcons", type = "toggle", name = L.QUESTS_NAMEPLATE_ICONS, desc = L.QUESTS_NAMEPLATE_ICONS_DESC },
	{ key = "dropObjectives", type = "toggle", name = L.QUESTS_DROP_OBJECTIVES, desc = L.QUESTS_DROP_OBJECTIVES_DESC, new = true },
}
