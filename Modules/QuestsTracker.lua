-- Quests: Quest tracker: order, class quests first, a tab for instance quests and an
local _, ns = ...
local Quests = ns:GetModule("Quests")
local P = ns.QuestsPrivate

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
			if P.QueueSort then
				P.QueueSort()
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


-- The parts of a sort, each in the measurement (`/fp messen`), to find a slow one; they pass fn and its results on.
local function PassOn(fn, ...)
	return fn(...)
end
local MeasuredFacts = ns.MeasuredReturn("Quests: tracker sort (facts)", PassOn)
local MeasuredTabs = ns.MeasuredReturn("Quests: tracker sort (tabs)", PassOn)
local MeasuredWrite = ns.MeasuredReturn("Quests: tracker sort (write)", PassOn)

-- On the open world map Blizzard rebuilds the whole quest log for every single watch change
-- (QuestMapFrame_UpdateAll on QUEST_WATCH_LIST_CHANGED), 10-20 ms for a re-sort: automatic sorts wait
-- until the map closes. The player's own tracking and a tab click (`immediate`) sort at once.
local playerSort, sortAfterMap, mapHooked = false, false, false

local function SortAfterMap()
	if sortAfterMap then
		sortAfterMap = false
		P.QueueSort()
	end
end

local function WaitForMap(immediate)
	if immediate or not (WorldMapFrame and WorldMapFrame:IsShown()) then
		return false
	end
	sortAfterMap = true
	if not mapHooked then
		mapHooked = true
		WorldMapFrame:HookScript("OnHide", ns.Measured("Quests: tracker sort after map", SortAfterMap))
	end
	return true
end

function P.SortTracker(immediate)
	sortPending = false
	if InCombatLockdown() then
		ns.RunOutOfCombat(P.QueueSort) -- the tracker is not touched in combat; sort afterwards
		return
	end
	immediate = immediate == true or playerSort
	playerSort = false
	if not IsManaging() then
		if P.UpdateTabs then
			P.UpdateTabs()
		end
		return
	end
	local facts = MeasuredFacts(QuestFacts, true)
	local current = CurrentWatches(facts)
	local wanted = WantedList(facts, current)
	local world, instance, tab
	if Quests.db.instanceTab then
		world, instance = TabCounts(facts, wanted)
		tab = EffectiveTab(world, instance)
	end
	if P.UpdateTabs then
		MeasuredTabs(P.UpdateTabs, world, instance, tab)
	end
	local desired = DesiredWatches(facts, wanted, tab)
	if SameOrder(current, desired) or WaitForMap(immediate) then
		return
	end
	if not MeasuredWrite(WriteWatches, current, desired) then
		ns.After("Quests: SortTracker (timer)", VERIFY_DELAY, function()
			VerifyOrder(desired)
		end)
	end
end

function P.QueueSort()
	if not sortPending and IsManaging() then
		sortPending = true
		C_Timer.After(SORT_DELAY, ns.Measured("Quests: tracker sort", P.SortTracker))
	end
end

function Quests:QueueTrackerSort()
	P.QueueSort()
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
		playerSort = true
	end
	P.QueueSort()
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
	P.QueueSort()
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
	P.QueueSort()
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
		P.QueueSort()
	elseif managing and switched then
		ns.RunOutOfCombat(function()
			if not IsManaging() then
				RestoreWatches()
				Quests.cdb.watched = nil
			end
		end)
	end
	managing = now
	if P.UpdateTabs then
		P.UpdateTabs()
	end
end

-- For the Quests*.lua files loaded after this one.
P.EffectiveTab = EffectiveTab
P.OnWatchListChanged = OnWatchListChanged
P.OnZoneChanged = OnZoneChanged
P.SORT_MODES = SORT_MODES
P.SORT_TABS = SORT_TABS
P.TabCounts = TabCounts
