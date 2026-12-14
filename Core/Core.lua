-- ForeverPlus core: namespace, event dispatch, saved variables and module registry.
local addonName, ns = ...
local P = {} -- shared with the Core*.lua files after this one in ForeverPlus.toc
ns.CorePrivate = P

ns.name = addonName
ns.version = C_AddOns.GetAddOnMetadata(addonName, "Version") or "?"
ns.modules = {}
ns.L = ns.L or {}

-- Hidden parent for Blizzard regions we want gone without touching their code paths.
ns.hider = CreateFrame("Frame")
ns.hider:Hide()


---------------------------------------------------------------------------
-- Utilities
---------------------------------------------------------------------------
-- Output of commands the player typed; never muted.
function ns.PrintAlways(msg, ...)
	if select("#", ...) > 0 then
		msg = msg:format(...)
	end
	DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffForeverPlus|r: " .. msg)
end

-- Every other message; "mute all messages" on the main settings page silences it.
function ns.Print(msg, ...)
	if ns.db and ns.db.quiet then
		return
	end
	ns.PrintAlways(msg, ...)
end

-- Returns font flags with an outline added (nil if an outline is already present).
function ns.OutlineFlags(flags)
	flags = flags or ""
	if flags:find("OUTLINE") then
		return nil
	end
	return flags == "" and "OUTLINE" or (flags .. ", OUTLINE")
end

-- Gives a font object or font string an outline unless it already has one.
function ns.ApplyOutline(object)
	local file, size, flags = object:GetFont()
	if not file then
		return
	end
	local newFlags = ns.OutlineFlags(flags)
	if newFlags then
		object:SetFont(file, size, newFlags)
	end
end

local function CopyDefaults(src, dst)
	for k, v in pairs(src) do
		if type(v) == "table" then
			if type(dst[k]) ~= "table" then
				dst[k] = {}
			end
			CopyDefaults(v, dst[k])
		elseif dst[k] == nil then
			dst[k] = v
		end
	end
	return dst
end
ns.CopyDefaults = CopyDefaults

-- Runs fn now or as soon as combat lockdown ends.
P.regenQueue = {}
function ns.RunOutOfCombat(fn)
	if InCombatLockdown() then
		P.regenQueue[#P.regenQueue + 1] = fn
	else
		fn()
	end
end

-- Calls fn(…) once the given Blizzard addon is loaded (immediately if already).
function ns.OnAddOnLoaded(name, fn)
	EventUtil.ContinueOnAddOnLoaded(name, ns.Measured("OnAddOnLoaded: " .. tostring(name), fn))
end

-- A plain number, or the fallback when the client hands out a protected value.
function ns.Number(value, fallback)
	if type(value) ~= "number" or (issecretvalue and issecretvalue(value)) then
		return fallback
	end
	return value
end

-- Whether the client hands out a protected value (no comparing, no arithmetic, no patterns on it).
function ns.Secret(value)
	return issecretvalue and issecretvalue(value) or false
end

-- Whether aura queries are currently restricted by the client's secret-value rules.
function ns.AurasAreSecret()
	if not (C_Secrets and type(C_Secrets.ShouldAurasBeSecret) == "function") then
		return false
	end
	local ok, secret = pcall(C_Secrets.ShouldAurasBeSecret)
	return not ok or ns.Secret(secret) or secret == true
end

-- The page of a quest, an item, an NPC … on Wowhead (its WoW Forever part) in the language of the client.
function ns.WowheadURL(kind, id)
	local locale = ({ deDE = "de/", frFR = "fr/", esES = "es/", esMX = "mx/", ptBR = "pt/", ruRU = "ru/", koKR = "ko/",
		zhCN = "cn/", zhTW = "tw/", itIT = "it/" })[GetLocale()] or ""
	return ("https://www.wowhead.com/forever/%s%s=%d"):format(locale, kind, id)
end

-- The parts of a creature or object GUID: kind ("Creature", "GameObject", "Vehicle", ...) and the numeric id.
function ns.GuidParts(guid)
	if type(guid) ~= "string" or ns.Secret(guid) then
		return
	end
	local kind, _, _, _, _, id = strsplit("-", guid)
	return kind, tonumber(id)
end

-- Chat filters: Blizzard moved the functions into ChatFrameUtil.
local chatFilterWrappers = {}

function ns.AddChatFilter(event, filter)
	local wrapped = chatFilterWrappers[filter]
	if not wrapped then
		wrapped = ns.MeasuredReturn("ChatFilter: " .. tostring(event), filter)
		chatFilterWrappers[filter] = wrapped
	end
	local add = ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter or ChatFrame_AddMessageEventFilter
	add(event, wrapped)
end

function ns.RemoveChatFilter(event, filter)
	local wrapped = chatFilterWrappers[filter] or filter
	local remove = ChatFrameUtil and ChatFrameUtil.RemoveMessageEventFilter or ChatFrame_RemoveMessageEventFilter
	remove(event, wrapped)
end

-- A typed command in lower case; string.lower leaves the German capitals with umlaut as they are.
function ns.LowerCommand(text)
	return (text:lower():gsub("Ä", "ä"):gsub("Ö", "ö"):gsub("Ü", "ü"))
end

-- What modules record for later updates (rides, book finds, innkeepers, loot):
-- ns.AddDataSection(text, clear) with text() returning the lines to export or
-- nil, and clear() removing the recording. /fp daten export and löschen use them.
ns.dataSections = {}

-- The first line of every exported section: a tag that does not depend on the
-- game language, so tools/contrib.py can tell the sections apart.
function ns.ExportTag(id)
	return "-- @fp " .. id
end

function ns.AddDataSection(text, clear)
	ns.dataSections[#ns.dataSections + 1] = { text = text, clear = clear }
end

-- Modules register item tooltip sections in display order. A section is
-- fn(data, tooltip) returning lines { left =, right =, lc = {r, g, b},
-- rc = {r, g, b}, wrap = true, indent = pixels } or nil. Consecutive sections
-- with the same group share a block without a blank line between them.
ns.itemSections = {}

function ns.AddItemSection(order, fn, group)
	local sections = ns.itemSections
	sections[#sections + 1] = { order = order, fn = fn, group = group }
	table.sort(sections, function(a, b)
		return a.order < b.order
	end)
end

-- Entries of ForeverPlus in the world map's filter menu: modules register
-- fn(root) adding their checkboxes (Modules/WorldMap.lua builds the section).
ns.mapFilterEntries = {}

function ns.AddMapFilterEntry(fn)
	ns.mapFilterEntries[#ns.mapFilterEntries + 1] = fn
end

-- German umlauts fold onto their base letters (DIN 5007-1) so menu entries sort naturally
-- in both German and English clients.
local MENU_UMLAUT_FOLD = {
	["\195\132"] = "a", ["\195\164"] = "a", -- Ä, ä
	["\195\150"] = "o", ["\195\182"] = "o", -- Ö, ö
	["\195\156"] = "u", ["\195\188"] = "u", -- Ü, ü
	["\195\159"] = "ss", -- ß
}

local function MenuSortKey(text)
	if type(text) ~= "string" then
		return ""
	end
	local clean = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	clean = clean:gsub("\195[\132\150\156\159\164\182\188]", MENU_UMLAUT_FOLD)
	return clean:lower()
end

local MENU_CREATORS = {
	CreateCheckbox = "checkbox",
	CreateButton = "button",
	CreateRadio = "radio",
	CreateColorSwatch = "colorSwatch",
	CreateTitle = "title",
	CreateDivider = "divider",
}

local function NewMenuRecorder(method, kind, args, n, index)
	local node = {
		_method = method,
		_kind = kind,
		_text = type(args and args[1]) == "string" and args[1] or "",
		_args = args,
		_n = n or 0,
		_index = index or 0,
		_children = {},
		_ops = {},
	}
	return setmetatable(node, {
		__index = function(_, key)
			local childKind = MENU_CREATORS[key]
			if childKind then
				return function(self, ...)
					local child = NewMenuRecorder(key, childKind, { ... }, select("#", ...), #self._children + 1)
					self._children[#self._children + 1] = child
					return child
				end
			end
			return function(self, ...)
				self._ops[#self._ops + 1] = { method = key, args = { ... }, n = select("#", ...) }
			end
		end,
	})
end

-- Plain lists of checkboxes and buttons are grouped by visual shape (direct checkboxes,
-- checkboxes with submenu, pure submenus, direct actions) with dividers between groups,
-- alphabetical inside each group. Structured submenus (radios, titles, colour swatches) keep their order.
local function CanSortMenuChildren(children)
	for i = 1, #children do
		local kind = children[i]._kind
		if kind ~= "checkbox" and kind ~= "button" then
			return false
		end
	end
	return true
end

local function MenuEntryGroup(child)
	local hasSubmenu = #child._children > 0
	if child._kind == "checkbox" then
		return hasSubmenu and 2 or 1
	end
	return hasSubmenu and 3 or 4
end

local ReplayMenuChildren

local function ReplayMenuNode(parent, child)
	local creator = parent and parent[child._method]
	if type(creator) ~= "function" then
		return
	end
	local elem = creator(parent, unpack(child._args, 1, child._n))
	if not elem then
		return
	end
	for i = 1, #child._ops do
		local op = child._ops[i]
		if type(elem[op.method]) == "function" then
			elem[op.method](elem, unpack(op.args, 1, op.n))
		end
	end
	if #child._children > 0 then
		ReplayMenuChildren(elem, child._children)
	end
end

ReplayMenuChildren = function(parent, children)
	if #children == 0 then
		return
	end
	if not CanSortMenuChildren(children) then
		for i = 1, #children do
			ReplayMenuNode(parent, children[i])
		end
		return
	end
	local ordered = {}
	for i = 1, #children do
		local child = children[i]
		child._group = MenuEntryGroup(child)
		child._sortKey = MenuSortKey(child._text)
		ordered[i] = child
	end
	table.sort(ordered, function(a, b)
		if a._group ~= b._group then
			return a._group < b._group
		end
		if a._sortKey ~= b._sortKey then
			return a._sortKey < b._sortKey
		end
		if a._text ~= b._text then
			return a._text < b._text
		end
		return a._index < b._index
	end)
	local lastGroup
	for i = 1, #ordered do
		local child = ordered[i]
		if lastGroup and child._group ~= lastGroup and type(parent.CreateDivider) == "function" then
			parent:CreateDivider()
		end
		lastGroup = child._group
		ReplayMenuNode(parent, child)
	end
end

-- Records menu entries built by one function or a list of functions, then writes them into
-- parent grouped by kind (toggles, toggle submenus, submenus, actions) and sorted alphabetically.
function ns.AddSortedMenuEntries(parent, builders)
	local recorder = NewMenuRecorder()
	if type(builders) == "function" then
		builders(recorder)
	elseif type(builders) == "table" then
		for _, fn in ipairs(builders) do
			fn(recorder)
		end
	end
	ReplayMenuChildren(parent, recorder._children)
end

-- A checkbox in a menu that switches an option of a module; the setting
-- variable is the one of the settings page ("ForeverPlus_<module>_<key>").
-- Sets an option from our own menus and buttons. Settings.SetValue would run the game's evaluation of all settings in
-- our (tainted) path; it reaches protected functions of the game's own settings (ADDON_ACTION_FORBIDDEN:
-- IsUserOAuthed()). The option is written to the module's table, which the settings page reads when it is drawn.
local optionListeners = {}

function ns.RegisterOptionListener(fn)
	optionListeners[#optionListeners + 1] = fn
end

function ns.NotifyOptionChanged(moduleName, key, value)
	for _, fn in ipairs(optionListeners) do
		fn(moduleName, key, value)
	end
end

local function ApplyOption(module, moduleName, key, value)
	module.db[key] = value
	if module.OnOptionChanged then
		module:OnOptionChanged(key, value)
	end
	ns.NotifyOptionChanged(moduleName, key, value)
end

function ns.SetOption(moduleName, key, value)
	local module = ns:GetModule(moduleName)
	if not (module and module.db) then
		return
	end
	P.MeasureCall("Option: " .. tostring(moduleName) .. "." .. tostring(key), ApplyOption, module, moduleName, key, value)
end

function ns.CreateOptionCheckbox(parent, text, moduleName, key, tooltip)
	local function IsOn()
		local module = ns:GetModule(moduleName)
		return module and module.db[key] and true or false
	end
	local checkbox = parent:CreateCheckbox(text, IsOn, function()
		ns.SetOption(moduleName, key, not IsOn())
	end)
	if tooltip and checkbox.SetTooltip then
		checkbox:SetTooltip(function(tip)
			GameTooltip_SetTitle(tip, text)
			GameTooltip_AddNormalLine(tip, tooltip)
		end)
	end
	return checkbox
end

-- A choice in a menu that keeps the menu open after picking it, so another choice is one click away
-- (Blizzard's radio buttons close every menu by default).
function ns.CreateMenuRadio(parent, text, isSelected, setSelected, data)
	local onSelect = type(setSelected) == "function" and ns.Measured("Menu: " .. tostring(text), setSelected) or setSelected
	local radio = parent:CreateRadio(text, isSelected, onSelect, data)
	if radio and radio.SetResponse then
		radio:SetResponse(MenuResponse.Refresh)
	end
	return radio
end

-- A submenu with the sizes (percent) of a module's symbols as radio buttons; the setting is
-- "ForeverPlus_<module>_<key>" like on the settings page.
local SIZE_STEPS = { 50, 75, 100, 125, 150, 200 }

function ns.CreateSizeMenu(parent, text, moduleName, key)
	local menu = parent:CreateButton(text)
	if not menu or not menu.CreateRadio then
		return menu
	end
	for _, percent in ipairs(SIZE_STEPS) do
		ns.CreateMenuRadio(menu, ("%d %%"):format(percent), function()
			local module = ns:GetModule(moduleName)
			return math.abs((module and module.db[key] or 100) - percent) < 12
		end, function()
			ns.SetOption(moduleName, key, percent)
		end)
	end
	return menu
end

-- Quest with objectives that are all fulfilled. The API also reports quests
-- without objectives (breadcrumbs, "talk to …") as complete; they are not.
function ns.IsQuestReady(questID, logIndex)
	if not (C_QuestLog.ReadyForTurnIn or C_QuestLog.IsComplete)(questID) or C_QuestLog.IsFailed(questID) then
		return false
	end
	logIndex = logIndex or C_QuestLog.GetLogIndexForQuestID(questID)
	return logIndex and GetNumQuestLeaderBoards(logIndex) > 0 or false
end

---------------------------------------------------------------------------
-- Lua pattern from one of Blizzard's format strings ("%s", "%d", "%1$s"):
-- each placeholder becomes a capture; order[i] is the format argument of
-- capture i.
---------------------------------------------------------------------------
function ns.FormatToPattern(format, anchored)
	local order, count = {}, 0
	local marked = format:gsub("%%(%d*)%$?([sd])", function(index, kind)
		count = count + 1
		order[count] = tonumber(index) or count
		return kind == "d" and "\001" or "\002"
	end)
	marked = marked:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
	marked = marked:gsub("\001", "(%%d+)"):gsub("\002", "(.-)")
	if anchored then
		marked = "^" .. marked .. "$"
	end
	return { pattern = marked, order = order }
end

---------------------------------------------------------------------------
-- Event dispatcher: one frame, events only registered while someone listens.
---------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local listeners = {}

function ns:RegisterEvent(event, owner, fn)
	-- Events that this client does not know are skipped instead of erroring.
	if C_EventUtils and C_EventUtils.IsEventValid and not C_EventUtils.IsEventValid(event) then
		return
	end
	local set = listeners[event]
	if not set then
		set = {}
		listeners[event] = set
		eventFrame:RegisterEvent(event)
	elseif set[owner] == nil then
		-- A new listener goes into a copy: the event may be running through the old table right now, and a new
		-- key during a traversal is undefined in Lua.
		local copy = {}
		for key, value in pairs(set) do
			copy[key] = value
		end
		set = copy
		listeners[event] = set
	end
	set[owner] = fn
end

function ns:UnregisterEvent(event, owner)
	local set = listeners[event]
	if not set then
		return
	end
	set[owner] = nil
	if next(set) == nil then
		listeners[event] = nil
		eventFrame:UnregisterEvent(event)
	end
end

---------------------------------------------------------------------------
-- Timing: detailed call statistics are opt-in. The CPU display also keeps
-- the longest instrumented call of each frame for its session peak.
---------------------------------------------------------------------------
ns.timings = {} -- name -> { max =, count =, slow = (calls over SLOW_MS) }
ns.measuring = false

-- Use the same threshold for individual calls and the game's addon frame times.
ns.SLOW_MS = 5
ns.spikes = { samples = 0, count = 0, worst = 0 }
local frameTop, frameTopTime, frameTopAt
local lastTop, lastTopTime, lastTopAt
local frameCalls, frameCounts, frameMax, frameHasCalls = {}, {}, {}, false
local lastCalls, lastCounts, lastMax, lastHasCalls = {}, {}, {}, false
local previousFrameAt, previousFrameMem
local SESSION_CALL_MIN = 0.15
local measureStartedAt
local measureDepth, measureChild = 0, {}

local function PushMeasure()
	measureDepth = measureDepth + 1
	measureChild[measureDepth] = 0
	return debugprofilestop()
end

local function PopMeasure(start)
	local total = debugprofilestop() - start
	local depth = measureDepth
	if depth <= 0 then
		return total
	end
	local selfElapsed = total - (measureChild[depth] or 0)
	if selfElapsed < 0 then
		selfElapsed = 0
	end
	measureDepth = depth - 1
	if measureDepth > 0 then
		measureChild[measureDepth] = (measureChild[measureDepth] or 0) + total
	end
	return selfElapsed
end

local function ActiveMeasurement()
	return ns.measuring and GetTime() > measureStartedAt and ns.spikes
end

-- Work done once while loading (OnInitialize, OnLogin, the settings pages): kept apart from the timings of play, so
-- the list of the longest calls shows what costs while playing.
ns.loadTimings = {} -- name -> ms

function ns.RecordLoad(name, elapsed)
	ns.loadTimings[name] = elapsed
end

-- A slow call during which the Lua memory went down: the garbage collector ran inside it, and its time (for all
-- addons) counts to this call. Such calls carry " (GC)" in their name.
local function SpikeName(name, elapsed, memoryBefore)
	if memoryBefore and elapsed > ns.SLOW_MS and collectgarbage("count") < memoryBefore then
		return name .. " (GC)"
	end
	return name
end

local function RecordFrameCall(name, elapsed)
	local now = GetTime()
	if now ~= frameTopAt then
		lastTop, lastTopTime, lastTopAt = frameTop, frameTopTime, frameTopAt
		frameTop, frameTopTime, frameTopAt = nil, 0, now
		lastCalls, frameCalls = frameCalls, lastCalls
		lastCounts, frameCounts = frameCounts, lastCounts
		lastMax, frameMax = frameMax, lastMax
		lastHasCalls, frameHasCalls = frameHasCalls, lastHasCalls
		if frameHasCalls then
			wipe(frameCalls)
			wipe(frameCounts)
			wipe(frameMax)
			frameHasCalls = false
		end
	end
	if elapsed > frameTopTime then
		frameTop, frameTopTime = name, elapsed
	end
	frameCalls[name] = (frameCalls[name] or 0) + elapsed
	frameCounts[name] = (frameCounts[name] or 0) + 1
	if elapsed > (frameMax[name] or 0) then
		frameMax[name] = elapsed
	end
	frameHasCalls = true
end

-- Calls under SESSION_CALL_MIN count together under one name: a slow frame made of many short calls is not
-- reported as unattributed.
local function RecordSessionCall(name, elapsed)
	RecordFrameCall(elapsed >= SESSION_CALL_MIN and name or ns.L.INFO_SPIKES_SMALL_CALLS, elapsed)
end

function ns.RecordTiming(name, elapsed)
	if ns.measuring or (P.sessionSampler and elapsed >= SESSION_CALL_MIN) then
		RecordFrameCall(name, elapsed)
	end
	local entry = ns.timings[name]
	if not entry then
		entry = { max = 0, count = 0, slow = 0 }
		ns.timings[name] = entry
	end
	entry.count = entry.count + 1
	if elapsed > entry.max then
		entry.max = elapsed
	end
	if elapsed > ns.SLOW_MS then
		entry.slow = entry.slow + 1
	end
end

-- Share the frame boundary between the session display and explicit measurements.
local spikeFrame = CreateFrame("Frame")
spikeFrame:Hide()
spikeFrame:SetScript("OnUpdate", function()
	-- Guard against an uncaught error in an earlier frame leaving nested timing depth > 0.
	measureDepth = 0
	local now = GetTime()
	local name, elapsed, calls, counts, maxes
	-- Events may already have run in the current tick when OnUpdate samples the previous one.
	if previousFrameAt then
		if frameTopAt == previousFrameAt then
			name, elapsed = frameTop, frameTopTime
			if frameHasCalls then
				calls, counts, maxes = frameCalls, frameCounts, frameMax
			end
		elseif lastTopAt == previousFrameAt then
			name, elapsed = lastTop, lastTopTime
			if lastHasCalls then
				calls, counts, maxes = lastCalls, lastCounts, lastMax
			end
		end
	end
	local total
	local currentMem = collectgarbage("count")
	local frameGC = previousFrameMem ~= nil and currentMem < previousFrameMem
	if P.sessionSampler then
		local start = debugprofilestop()
		total = P.sessionSampler(now, name, elapsed, previousFrameAt, calls, counts, maxes, frameGC)
		local duration = debugprofilestop() - start
		if duration >= SESSION_CALL_MIN then
			RecordFrameCall(SpikeName("Info: CPU sampler", duration, currentMem), duration)
		end
	end
	local profiler = C_AddOnProfiler
	-- LastTime reports the previous frame. Start with the first complete frame after the click or command.
	if ns.measuring and previousFrameAt and previousFrameAt > measureStartedAt and profiler and profiler.IsEnabled() then
		total = total or profiler.GetAddOnMetric(addonName, Enum.AddOnProfilerMetric.LastTime)
		if type(total) == "number" then
			local spikes = ns.spikes
			spikes.samples = spikes.samples + 1
			if total > ns.SLOW_MS then
				spikes.count = spikes.count + 1
			end
			if total > spikes.worst then
				spikes.worst, spikes.name = total, name
			end
		end
	end
	previousFrameAt, previousFrameMem = now, currentMem
end)

function ns.SetSessionProfiler(sample)
	P.sessionSampler = sample
	if not (sample or ns.measuring) then
		previousFrameAt, previousFrameMem = nil, nil
	end
	spikeFrame:SetShown(ns.measuring or sample ~= nil)
end

-- Switches detailed measurement on (earlier values are cleared) or off.
function ns.SetMeasuring(on)
	ns.measuring = on and true or false
	if on then
		wipe(ns.timings)
		ns.spikes = { samples = 0, count = 0, worst = 0 }
		measureStartedAt = GetTime()
		if not P.sessionSampler then
			frameTop, frameTopTime, frameTopAt = nil, nil, nil
			lastTop, lastTopTime, lastTopAt = nil, nil, nil
			if frameHasCalls then
				wipe(frameCalls)
				wipe(frameCounts)
				wipe(frameMax)
				frameHasCalls = false
			end
			if lastHasCalls then
				wipe(lastCalls)
				wipe(lastCounts)
				wipe(lastMax)
				lastHasCalls = false
			end
		end
	end
	spikeFrame:SetShown(ns.measuring or P.sessionSampler ~= nil)
end

function ns.FormatMeasuredFrames(stats)
	if stats.samples == 0 then
		return ns.L.TIMINGS_FRAMES_UNAVAILABLE
	end
	return ns.L.TIMINGS_FRAMES:format(stats.worst, stats.count, stats.samples, ns.SLOW_MS)
end

local function OwnerName(owner)
	return type(owner) == "table" and owner.name or tostring(owner)
end

local eventLabels = {}

local function EventLabel(owner, event)
	local byEvent = eventLabels[owner]
	if not byEvent then
		byEvent = {}
		eventLabels[owner] = byEvent
	end
	local label = byEvent[event]
	if not label then
		label = OwnerName(owner) .. ": " .. event
		byEvent[event] = label
	end
	return label
end

-- An error in one listener goes to the error handler; the others still run.
-- The game's stack ends at the xpcall below, so the message names the listener and the event.
local runningOwner, runningEvent

local function ErrorHandler(message)
	if runningOwner and type(message) == "string" then
		message = message .. " (ForeverPlus listener " .. OwnerName(runningOwner) .. ": " .. runningEvent .. ")"
	end
	return geterrorhandler()(message)
end

local function DispatchEvent(set, event, ...)
	if not set then
		return
	end
	-- An event can fire inside another listener: restore the outer one afterwards.
	local outerOwner, outerEvent = runningOwner, runningEvent
	runningEvent = event
	if ns.measuring then
		for owner, fn in pairs(set) do
			local measurement = ActiveMeasurement()
			local memory = collectgarbage("count")
			local start = PushMeasure()
			runningOwner = owner
			xpcall(fn, ErrorHandler, owner, event, ...)
			local elapsed = PopMeasure(start)
			if measurement and measurement == ns.spikes and ns.measuring then
				ns.RecordTiming(SpikeName(EventLabel(owner, event), elapsed, memory), elapsed)
			else
				RecordSessionCall(SpikeName(EventLabel(owner, event), elapsed, memory), elapsed)
			end
		end
	elseif P.sessionSampler then
		for owner, fn in pairs(set) do
			local start = PushMeasure()
			runningOwner = owner
			xpcall(fn, ErrorHandler, owner, event, ...)
			local elapsed = PopMeasure(start)
			RecordSessionCall(EventLabel(owner, event), elapsed)
		end
	else
		for owner, fn in pairs(set) do
			runningOwner = owner
			xpcall(fn, ErrorHandler, owner, event, ...)
		end
	end
	runningOwner, runningEvent = outerOwner, outerEvent
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
	DispatchEvent(listeners[event], event, ...)
end)

local function MeasureCall(label, fn, ...)
	if ns.measuring then
		local measurement = ActiveMeasurement()
		local memory = collectgarbage("count")
		local start = PushMeasure()
		fn(...)
		local elapsed = PopMeasure(start)
		if measurement and measurement == ns.spikes and ns.measuring then
			ns.RecordTiming(SpikeName(label, elapsed, memory), elapsed)
		else
			RecordSessionCall(SpikeName(label, elapsed, memory), elapsed)
		end
		return
	end
	if not P.sessionSampler then
		fn(...)
		return
	end
	local start = PushMeasure()
	fn(...)
	RecordSessionCall(label, PopMeasure(start))
end

-- Sets an OnUpdate script that shows up in the measurement.
function ns.SetUpdate(frame, name, fn)
	frame:SetScript("OnUpdate", fn and ns.Measured(name, fn) or nil)
end

-- Wraps a hook or callback. Return values are dropped (hooks ignore them).
function ns.Measured(name, fn)
	return function(...)
		if ns.measuring then
			local measurement = ActiveMeasurement()
			local memory = collectgarbage("count")
			local start = PushMeasure()
			fn(...)
			local elapsed = PopMeasure(start)
			if measurement and measurement == ns.spikes and ns.measuring then
				ns.RecordTiming(SpikeName(name, elapsed, memory), elapsed)
			else
				RecordSessionCall(SpikeName(name, elapsed, memory), elapsed)
			end
			return
		end
		if not P.sessionSampler then
			fn(...)
			return
		end
		local start = PushMeasure()
		fn(...)
		RecordSessionCall(name, PopMeasure(start))
	end
end

local function FinishMeasured(name, start, memBefore, measurement, ...)
	local elapsed = PopMeasure(start)
	if measurement and measurement == ns.spikes and ns.measuring then
		ns.RecordTiming(SpikeName(name, elapsed, memBefore), elapsed)
	else
		RecordSessionCall(SpikeName(name, elapsed, memBefore), elapsed)
	end
	return ...
end

-- Wraps a callback while preserving all return values (e.g. chat filters).
function ns.MeasuredReturn(name, fn)
	return function(...)
		if ns.measuring then
			local measurement = ActiveMeasurement()
			local memBefore = collectgarbage("count")
			local start = PushMeasure()
			return FinishMeasured(name, start, memBefore, measurement, fn(...))
		end
		if not P.sessionSampler then
			return fn(...)
		end
		local start = PushMeasure()
		return FinishMeasured(name, start, nil, nil, fn(...))
	end
end

-- Timers that show up in the measurement: like C_Timer.After, NewTimer and NewTicker, with the name first.
function ns.After(name, delay, fn)
	C_Timer.After(delay, ns.Measured(name, fn))
end

function ns.NewTimer(name, delay, fn)
	return C_Timer.NewTimer(delay, ns.Measured(name, fn))
end

function ns.NewTicker(name, delay, fn, iterations)
	return C_Timer.NewTicker(delay, ns.Measured(name, fn), iterations)
end

-- Runs fn in a later rendered frame than the current one, measured under name. GetTime() changes only once per
-- frame; C_Timer.After(0) called from a timer can still run in the current frame.
local nextFrameItems = {}
local nextFrameDriver = CreateFrame("Frame")
nextFrameDriver:Hide()
ns.SetUpdate(nextFrameDriver, "Core: next frame", function(self)
	local now = GetTime()
	local items = nextFrameItems
	nextFrameItems = {}
	for i = 1, #items do
		local item = items[i]
		if item.at == now then
			nextFrameItems[#nextFrameItems + 1] = item
		else
			item.fn()
		end
	end
	if not nextFrameItems[1] then
		self:Hide()
	end
end)

function ns.NextFrame(name, fn)
	nextFrameItems[#nextFrameItems + 1] = { at = GetTime(), fn = ns.Measured(name, fn) }
	nextFrameDriver:Show()
end

-- Calls fn(i) for i = 1..count, yielding after an entry if the frame budget is spent.
-- Calls onDone when finished and returns the ticker so callers can cancel stale scans.
local SLICE_BUDGET = 0.25

function ns.RunSliced(name, count, fn, onDone, budget)
	budget = budget or SLICE_BUDGET
	local index = 1
	return C_Timer.NewTicker(0, function(ticker)
		local start = debugprofilestop()
		-- A slow frame rate gets less of the work per frame.
		local frameBudget = ns.Number(GetFramerate(), 60) < 40 and budget / 2 or budget
		while index <= count do
			local current = index
			index = index + 1 -- before the call: an error must not repeat the same entry every frame
			fn(current)
			if debugprofilestop() - start >= frameBudget then
				ns.RecordTiming(name, debugprofilestop() - start)
				return
			end
		end
		ticker:Cancel()
		ns.RecordTiming(name, debugprofilestop() - start)
		if onDone then
			local measurement = ActiveMeasurement()
			local doneStart = debugprofilestop()
			onDone()
			local doneElapsed = debugprofilestop() - doneStart
			if measurement and measurement == ns.spikes and ns.measuring then
				ns.RecordTiming(name .. " (done)", doneElapsed)
			elseif P.sessionSampler then
				RecordSessionCall(name .. " (done)", doneElapsed)
			end
		end
	end)
end

-- Measures for `seconds` from now on (earlier values are cleared), then
-- prints the result and calls onDone.
function ns.StartTimedMeasure(seconds, onDone)
	if ns.measureTimer then
		return
	end
	ns.SetMeasuring(true)
	ns.measureUntil = GetTime() + seconds
	ns.measureTimer = ns.NewTimer("Info: measurement results", seconds, function()
		ns.SetMeasuring(false)
		ns.measureTimer, ns.measureUntil = nil, nil
		ns.PrintTimings()
		if onDone then
			onDone()
		end
	end)
	ns.PrintAlways(ns.L.TIMINGS_ON_TIMED, seconds)
end

-- The longest entries, longest first.
function ns.TopTimings(count)
	local list = {}
	for name, entry in pairs(ns.timings) do
		list[#list + 1] = { name = name, entry = entry }
	end
	table.sort(list, function(a, b)
		return a.entry.max > b.entry.max
	end)
	for i = #list, count + 1, -1 do
		list[i] = nil
	end
	return list
end

local TIMING_COLORS = { green = "|cff00ff00", orange = "|cffff8800", red = "|cffff0000" }

function ns.PrintTimings()
	local list = ns.TopTimings(12)
	ns.PrintAlways(ns.L.TIMINGS_HEADER)
	ns.PrintAlways(ns.FormatMeasuredFrames(ns.spikes))
	if #list == 0 then
		ns.PrintAlways(ns.L.TIMINGS_EMPTY)
	end
	for i = 1, #list do
		local item = list[i]
		-- Same limits as the rows of the performance display (Info.PeakLevel).
		local max = item.entry.max
		local color = TIMING_COLORS[ns:GetModule("Info").PeakLevel(max)]
		ns.PrintAlways(color .. ns.L.TIMINGS_LINE .. "|r", item.name, max, item.entry.slow, item.entry.count)
	end
	local total, longest, longestName = 0, 0, nil
	for name, elapsed in pairs(ns.loadTimings) do
		total = total + elapsed
		if elapsed > longest then
			longest, longestName = elapsed, name
		end
	end
	if longestName then
		ns.PrintAlways(ns.L.TIMINGS_LOAD, total, longestName, longest)
	end
	local spikes = ns.spikes
	if spikes.count > 0 and spikes.name then
		ns.PrintAlways(ns.L.TIMINGS_SPIKES, spikes.name)
	end
end

-- For the Core*.lua files loaded after this one.
P.ActiveMeasurement = ActiveMeasurement
P.CopyDefaults = CopyDefaults
P.DispatchEvent = DispatchEvent
P.ErrorHandler = ErrorHandler
P.MeasureCall = MeasureCall
P.RecordFrameCall = RecordFrameCall
P.RecordSessionCall = RecordSessionCall
P.addonName = addonName
