-- Info: played time of all characters in the clock tooltip, FPS and latency
-- inside the minimap with the CPU usage of all addons on mouseover.
local _, ns = ...
local L = ns.L

local Info = ns:NewModule("Info", {
	title = L.INFO_TITLE,
	order = 5.5,
	defaults = {
		played = true,
		performance = true,
		perfColors = true,
		levelTime = true,
		characters = {}, -- "Realm" -> { name -> { total, class, level, time } }
	},
})

local PERF_INTERVAL = 1.1 -- staggered slightly off 1.0 s tickers so periodic updates do not collide in one frame
local CPU_TOOLTIP_INTERVAL = 2
local PLAYED_TIMEOUT = 10
local CPU_LOW, CPU_HIGH = 0.5, 2 -- ms per frame on average (total line): green below 0.5, orange 0.5-2, red from 2
-- Rows of the table (60 FPS = 16.7 ms budget): green below 5 ms, orange 5-15 ms (borderline), red from 15 ms (dropped frame).
local PEAK_ORANGE, PEAK_RED = 5, 15
local SLOW_ORANGE, SLOW_RED = 3, 20
local SLOW_RATE_ORANGE, SLOW_RATE_RED = 1, 4 -- >5 ms frames per minute over the session

local playerName, playerClass, playerRealm, playerEntry

local function ClassColor(classFile)
	return C_ClassColor.GetClassColor(classFile) or NORMAL_FONT_COLOR
end

---------------------------------------------------------------------------
-- Played time
---------------------------------------------------------------------------
local mutedFrames = {}
local playedReceived = false

local function UnmuteChat()
	for frame in pairs(mutedFrames) do
		frame:RegisterEvent("TIME_PLAYED_MSG")
	end
	wipe(mutedFrames)
end

local function FindRecordedRealm(characters, name, class, realm)
	for key, entries in pairs(characters) do
		local entry = entries[name]
		if key ~= "" and key ~= realm and entry and entry.class == class then
			if realm then return nil end
			realm = key
		end
	end
	return realm
end

local function RecoverMissingRealms(characters)
	local unfiled = characters[""]
	if not unfiled then return end
	for name, entry in pairs(unfiled) do
		local knownRealm = name == playerName and entry.class == playerClass and playerRealm or nil
		local realm = FindRecordedRealm(characters, name, entry.class, knownRealm)
		if realm then
			local entries = characters[realm] or {}
			characters[realm] = entries
			local saved = entries[name]
			-- Each row is a cumulative snapshot. Keep the latest measurement and its level history.
			if not saved or (entry.total and (not saved.total or (entry.time or 0) > (saved.time or 0))) then
				entries[name] = entry
			end
			unfiled[name] = nil
		end
	end
	if not next(unfiled) then characters[""] = nil end
end

local function CharacterEntry()
	if not playerRealm then
		local realm = GetRealmName()
		if type(realm) == "string" and not ns.Secret(realm) and realm ~= "" then
			playerRealm = realm
		end
	end
	local characters = Info.db.characters
	RecoverMissingRealms(characters)
	local realm = playerRealm or FindRecordedRealm(characters, playerName, playerClass) or ""
	local entries = characters[realm] or {}
	characters[realm] = entries
	playerEntry = entries[playerName] or {}
	entries[playerName] = playerEntry
	playerEntry.class, playerEntry.level = playerClass, UnitLevel("player")
	return playerEntry
end

---------------------------------------------------------------------------
-- Time in the level that was just finished: below the level-up message in the middle of the screen.
-- The start of every level (total played time at its beginning) is kept per character; after a level-up
-- the time between the two starts is the duration of the finished level.
---------------------------------------------------------------------------
local LEVEL_WAIT = 30       -- seconds a reached level waits for the played time
local levelPending          -- { level, at } after a level-up, until the played time arrives
local levelText, levelTextAt -- the line for the toast
local levelLine

local function ShowLevelLine()
	local manager = EventToastManagerFrame
	local toast = manager and manager.currentDisplayingToast
	local isLevel = toast and toast.toastInfo and Enum and Enum.EventToastEventType
		and toast.toastInfo.eventType == Enum.EventToastEventType.LevelUp
	if levelLine and not (isLevel and levelText) then
		levelLine:Hide()
	end
	if not (isLevel and levelText and levelTextAt and GetTime() - levelTextAt < 60) then
		return false
	end
	if not levelLine then
		levelLine = manager:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	end
	levelLine:ClearAllPoints()
	levelLine:SetPoint("TOP", toast, "BOTTOM", 0, -34)
	levelLine:SetText(levelText)
	levelLine:Show()
	return true
end

-- ns.levelTimeListener (set by Moments for its level-up caption) gets the time too, also with this line switched off.
local function LevelTimeWanted()
	return Info.db.levelTime or ns.levelTimeListener ~= nil
end

local function LevelTimeKnown(level, seconds)
	if ns.levelTimeListener then
		ns.levelTimeListener(level, seconds)
	end
	if not Info.db.levelTime then
		return
	end
	levelText = L.INFO_LEVEL_TIME:format(level - 1, SecondsToTime(seconds, true, false, 3))
	levelTextAt = GetTime()
	if not ShowLevelLine() then
		-- The message may come a little later (or not exist in this client): the line goes to the chat then.
		ns.After("Info: LevelTimeKnown (timer)", 8, function()
			if levelText and levelTextAt and GetTime() - levelTextAt >= 8 and not (levelLine and levelLine:IsShown()) then
				ns.Print(levelText)
			end
		end)
	end
end

function Info:TIME_PLAYED_MSG(_, total, levelTime)
	local entry = CharacterEntry()
	entry.total, entry.time = total, time()
	playedReceived = true
	if type(total) == "number" and type(levelTime) == "number" then
		local start = total - levelTime
		if levelPending and GetTime() - levelPending.at < LEVEL_WAIT then
			local reached = levelPending.level
			if LevelTimeWanted() and entry.levelStart and entry.levelStartLevel == reached - 1 and start > entry.levelStart then
				LevelTimeKnown(reached, start - entry.levelStart)
			end
		end
		levelPending = nil
		entry.levelStart, entry.levelStartLevel = start, UnitLevel("player")
	end
	-- The chat frames receive the event before this handler; unmute afterwards.
	ns.After("Info: UnmuteChat", 0, UnmuteChat)
end

-- Asks the server once per session without the chat message.
local function RequestPlayedSilently()
	for _, name in ipairs(CHAT_FRAMES) do
		local frame = _G[name]
		if frame and frame:IsEventRegistered("TIME_PLAYED_MSG") then
			frame:UnregisterEvent("TIME_PLAYED_MSG")
			mutedFrames[frame] = true
		end
	end
	RequestTimePlayed()
	ns.After("Info: RequestPlayedSilently (timer)", PLAYED_TIMEOUT, function()
		UnmuteChat()
		-- The server sometimes ignores the first request right after login.
		if not playedReceived and not Info.retried then
			Info.retried = true
			RequestPlayedSilently()
		end
	end)
end

local function CurrentTotal(entry, isPlayer)
	if isPlayer and entry.total and entry.time then
		return entry.total + (time() - entry.time)
	end
	return entry.total
end

local function AddPlayedLines()
	if not Info.db.played or GameTooltip:GetOwner() ~= TimeManagerClockButton then
		return
	end
	local realms = {}
	for realm in pairs(Info.db.characters) do
		realms[#realms + 1] = realm
	end
	table.sort(realms)

	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip_AddNormalLine(GameTooltip, L.INFO_PLAYED)
	local sum = 0
	for _, realm in ipairs(realms) do
		local list = {}
		for name, entry in pairs(Info.db.characters[realm]) do
			local total = CurrentTotal(entry, entry == playerEntry)
			if total then
				list[#list + 1] = { name = name, entry = entry, total = total }
				sum = sum + total
			end
		end
		table.sort(list, function(a, b)
			return a.total > b.total
		end)
		if realm ~= "" and #realms > 1 and #list > 0 then
			GameTooltip:AddLine(realm, 0.6, 0.6, 0.6)
		end
		for _, char in ipairs(list) do
			local label = ("%s |cff999999%d|r"):format(ClassColor(char.entry.class):WrapTextInColorCode(char.name), char.entry.level or 0)
			GameTooltip:AddDoubleLine(label, SecondsToTime(char.total, true, false, 3), 1, 1, 1, 1, 1, 1)
		end
	end
	GameTooltip:AddDoubleLine(L.INFO_PLAYED_TOTAL, SecondsToTime(sum, true, false, 3),
		NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
	GameTooltip:Show()
end

---------------------------------------------------------------------------
-- FPS / latency inside the minimap, addon CPU usage on mouseover
---------------------------------------------------------------------------
local perfFrame, perfTicker
local lastCpuTooltipUpdate = 0
local profilerSampler
local sampledAddons = {}
local tooltipRows = {}
local sessionMetrics = {}
local resetAt, sessionStart
local MAX_SPIKE_MOMENTS = 100
local MAX_MOMENT_CALLS = 5
local TOOLTIP_SPIKE_MOMENTS = 5
local spikeMoments = {}
local totalSpikeMoments = 0

local function ResetMetrics(entry)
	entry.peak, entry.slow = 0, 0
	entry.peakAt, entry.peakCall, entry.peakCallTime = nil, nil, nil
	entry.slowAt, entry.slowFrame, entry.slowCall, entry.slowCallTime = nil, nil, nil, nil
	entry.recentIndex, entry.recentCount, entry.recentTotal = 1, 0, 0
end

local function ResetSession()
	for _, entry in pairs(sessionMetrics) do
		ResetMetrics(entry)
	end
	wipe(spikeMoments)
	totalSpikeMoments = 0
	resetAt = GetTime()
	sessionStart = nil
end

local function HigherCallTotal(a, b)
	if a.total == b.total then
		if a.max == b.max then
			return a.name < b.name
		end
		return a.max > b.max
	end
	return a.total > b.total
end

local function SnapshotFrameCalls(frameCalls, frameCounts, frameMax, fallbackName, fallbackTime)
	local list = {}
	if frameCalls then
		for name, total in pairs(frameCalls) do
			list[#list + 1] = {
				name = name,
				total = total,
				count = frameCounts and frameCounts[name] or 1,
				max = frameMax and frameMax[name] or total,
			}
		end
	end
	if #list == 0 and fallbackName then
		list[1] = { name = fallbackName, total = fallbackTime or 0, count = 1, max = fallbackTime or 0 }
	end
	if #list == 0 then
		return nil
	end
	table.sort(list, HigherCallTotal)
	for i = #list, MAX_MOMENT_CALLS + 1, -1 do
		list[i] = nil
	end
	return list
end

local function FormatCallList(calls, limit)
	if not calls or #calls == 0 then
		return nil
	end
	local count = limit and math.min(limit, #calls) or #calls
	local parts = {}
	for i = 1, count do
		local item = calls[i]
		if item.count > 1 then
			parts[i] = ("%s (%.1f ms, %d×)"):format(item.name, item.total, item.count)
		else
			parts[i] = ("%s (%.1f ms)"):format(item.name, item.total)
		end
	end
	return table.concat(parts, ", ")
end

local function RecordSpikeMoment(now, entry, elapsed, frameCalls, frameCounts, frameMax, peakCall, peakCallTime, frameGC)
	local clock
	if type(date) == "function" then
		clock = date("%H:%M:%S")
	end
	spikeMoments[#spikeMoments + 1] = {
		at = now,
		clock = clock,
		addon = entry.name,
		title = entry.title,
		own = entry.own,
		ms = elapsed,
		combat = InCombatLockdown() and true or false,
		gc = entry.own and frameGC or false,
		calls = entry.own and SnapshotFrameCalls(frameCalls, frameCounts, frameMax, peakCall, peakCallTime) or nil,
	}
	if #spikeMoments > MAX_SPIKE_MOMENTS then
		table.remove(spikeMoments, 1)
	end
	totalSpikeMoments = totalSpikeMoments + 1
end

local function TrackAddon(name, title)
	if name and not sessionMetrics[name] and not name:find("^Blizzard_") then
		local label = title or name
		local entry = { name = name, title = (label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")),
			own = name == ns.name, recent = {} }
		ResetMetrics(entry)
		sessionMetrics[name] = entry
		sampledAddons[#sampledAddons + 1] = entry
		tooltipRows[#tooltipRows + 1] = entry
	end
end

local LOGIN_GRACE, ZONE_GRACE = 60, 20 -- seconds
local ignoreUntil -- starts with the first PLAYER_ENTERING_WORLD, not when the file loads
local loadingScreen = false
local screenGrace = LOGIN_GRACE

local function OnProfilerEvent(_, event, arg1, arg2)
	if event == "ADDON_LOADED" then
		TrackAddon(C_AddOns.GetAddOnInfo(arg1))
	elseif event == "LOADING_SCREEN_ENABLED" then
		loadingScreen = true
		screenGrace = ignoreUntil and ZONE_GRACE or LOGIN_GRACE
	elseif event == "LOADING_SCREEN_DISABLED" then
		loadingScreen = false
		if ignoreUntil then
			ignoreUntil = math.max(ignoreUntil, GetTime() + screenGrace)
		end
		screenGrace = ZONE_GRACE
	elseif event == "PLAYER_ENTERING_WORLD" then
		local grace = (not ignoreUntil or arg1 or arg2) and LOGIN_GRACE or ZONE_GRACE
		ignoreUntil = math.max(ignoreUntil or 0, GetTime() + grace)
		if loadingScreen then
			screenGrace = math.max(screenGrace, grace)
		end
	end
end

local function SampleAddonMetrics(now, peakCall, peakCallTime, previousFrameAt, frameCalls, frameCounts, frameMax, frameGC)
	if resetAt and (not previousFrameAt or previousFrameAt <= resetAt) then
		return
	end
	if loadingScreen or not ignoreUntil or now < ignoreUntil
		or not (C_AddOnProfiler and C_AddOnProfiler.IsEnabled()) then
		return
	end
	sessionStart = sessionStart or now
	local lastTime = Enum.AddOnProfilerMetric.LastTime
	local readMetric = C_AddOnProfiler.GetAddOnMetric
	local ownEntry = sessionMetrics[ns.name]
	local ownElapsed = ownEntry and (readMetric(ownEntry.name, lastTime) or 0) or nil
	-- Skip querying every foreign addon on frames where no foreign addon spent meaningful time.
	local readOverall = C_AddOnProfiler.GetOverallMetric
	local skipForeign = false
	if readOverall and ownElapsed then
		local overall = readOverall(lastTime)
		if type(overall) == "number" and overall - ownElapsed < 0.05 then
			skipForeign = true
		end
	end
	for _, entry in ipairs(sampledAddons) do
		local own = entry.own
		local elapsed
		if own then
			elapsed = ownElapsed or 0
		elseif skipForeign then
			if entry.recentTotal == 0 and entry.recentCount == 60 then
				elapsed = nil
			else
				elapsed = 0
			end
		else
			elapsed = readMetric(entry.name, lastTime) or 0
		end
		if elapsed then
			local index = entry.recentIndex
			if entry.recentCount == 60 then
				entry.recentTotal = entry.recentTotal - entry.recent[index]
			else
				entry.recentCount = entry.recentCount + 1
			end
			entry.recent[index] = elapsed
			entry.recentTotal = entry.recentTotal + elapsed
			entry.recentIndex = index % 60 + 1
			if elapsed > entry.peak then
				entry.peak = elapsed
				entry.peakAt = now
				if own then
					if peakCall and peakCallTime and peakCallTime >= ns.SLOW_MS then
						entry.peakCall, entry.peakCallTime = peakCall, peakCallTime
					else
						entry.peakCall, entry.peakCallTime = nil, nil
					end
				end
			end
			if elapsed > ns.SLOW_MS then
				entry.slow = entry.slow + 1
				if own and peakCall and peakCallTime and peakCallTime >= ns.SLOW_MS then
					entry.slowAt, entry.slowFrame = now, elapsed
					entry.slowCall, entry.slowCallTime = peakCall, peakCallTime
				end
				RecordSpikeMoment(now, entry, elapsed, frameCalls, frameCounts, frameMax, peakCall, peakCallTime, frameGC)
			end
		end
	end
	return ownElapsed
end

local function SetupProfilerSampler(enabled)
	if not profilerSampler then
		profilerSampler = CreateFrame("Frame")
		profilerSampler:RegisterEvent("ADDON_LOADED")
		profilerSampler:RegisterEvent("PLAYER_ENTERING_WORLD")
		profilerSampler:RegisterEvent("LOADING_SCREEN_ENABLED")
		profilerSampler:RegisterEvent("LOADING_SCREEN_DISABLED")
		profilerSampler:SetScript("OnEvent", ns.Measured("Info: profiler event", OnProfilerEvent))
		for i = 1, C_AddOns.GetNumAddOns() do
			if C_AddOns.IsAddOnLoaded(i) then
				TrackAddon(C_AddOns.GetAddOnInfo(i))
			end
		end
	end
	ns.SetSessionProfiler(enabled and SampleAddonMetrics or nil)
end

local function CpuColor(ms)
	if ms < CPU_LOW then
		return GREEN_FONT_COLOR
	elseif ms < CPU_HIGH then
		return ORANGE_FONT_COLOR
	end
	return RED_FONT_COLOR
end

-- "green", "orange" or "red" for a peak/count (also used for 30 s measurements).
function Info.PeakLevel(peak, slow)
	slow = slow or 0
	if peak >= PEAK_RED or slow >= SLOW_RED then
		return "red"
	elseif peak >= PEAK_ORANGE or slow >= SLOW_ORANGE then
		return "orange"
	end
	return "green"
end

-- Rate of >5 ms frames over the active session (minimum window 1 min, so a fresh burst still flags at once).
function Info.SlowRateLevel(slow, seconds)
	slow = slow or 0
	if slow <= 0 then
		return "green"
	end
	local perMinute = slow / math.max(1, (seconds or 0) / 60)
	if perMinute >= SLOW_RATE_RED then
		return "red"
	elseif perMinute >= SLOW_RATE_ORANGE then
		return "orange"
	end
	return "green"
end

local function LevelColor(level)
	if level == "red" then
		return RED_FONT_COLOR
	elseif level == "orange" then
		return ORANGE_FONT_COLOR
	end
	return GREEN_FONT_COLOR
end

local function PeakColor(peak, slow)
	return LevelColor(Info.PeakLevel(peak, slow))
end

local function SlowRateColor(slow, now)
	local seconds = sessionStart and math.max(0, now - sessionStart) or 0
	return LevelColor(Info.SlowRateLevel(slow, seconds))
end

local function HigherPeak(a, b)
	if a.peak == b.peak then
		return a.title < b.title
	end
	return a.peak > b.peak
end

-- ForeverPlus self measurement (30 s), started from the display.
local MEASURE_SECONDS = 30
local MEASURE_LINES = 5

local function AddMeasureLines()
	if ns.measureUntil then
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip_AddNormalLine(GameTooltip, L.INFO_MEASURE_RUNNING:format(math.max(0, ns.measureUntil - GetTime())))
		return
	end
	local result = Info.lastMeasure
	if not result then
		return
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip_AddNormalLine(GameTooltip, L.INFO_MEASURE_RESULT)
	local stats = result.frames
	local frameColor = PeakColor(stats.worst, stats.count)
	GameTooltip:AddLine(ns.FormatMeasuredFrames(stats), frameColor.r, frameColor.g, frameColor.b, true)
	if stats.count > 0 and stats.name then
		GameTooltip:AddLine(L.TIMINGS_SPIKES:format(stats.name), 0.62, 0.62, 0.62, true)
	end
	local list = result.calls
	if #list == 0 then
		GameTooltip_AddHighlightLine(GameTooltip, L.TIMINGS_EMPTY)
	else
		GameTooltip:AddLine(L.INFO_MEASURE_CALLS, 0.62, 0.62, 0.62, true)
	end
	for _, item in ipairs(list) do
		local color = PeakColor(item.entry.max)
		GameTooltip:AddDoubleLine(item.name, ("%.1f ms (%d)"):format(item.entry.max, item.entry.count), 1, 1, 1, color.r, color.g, color.b)
	end
end

local function StartMeasure()
	if ns.measureUntil then
		return
	end
	ns.StartTimedMeasure(MEASURE_SECONDS, function()
		Info.lastMeasure = { calls = ns.TopTimings(MEASURE_LINES), frames = ns.spikes }
	end)
end

local function MomentStamp(moment, now)
	if moment.clock and moment.clock ~= "" then
		return moment.clock
	end
	local age = SecondsToTime(math.max(0, now - moment.at))
	return age ~= "" and age or "<1 s"
end

local function UnattributedLabel(moment)
	return moment.gc and L.INFO_SPIKES_UNATTRIBUTED_GC or L.INFO_SPIKES_UNATTRIBUTED
end

local function AddSpikeMomentLines(now)
	if #spikeMoments == 0 then
		return
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	if totalSpikeMoments > #spikeMoments then
		GameTooltip_AddNormalLine(GameTooltip, L.INFO_SPIKES_HEADER_CAPPED:format(ns.SLOW_MS, #spikeMoments, totalSpikeMoments))
	else
		GameTooltip_AddNormalLine(GameTooltip, L.INFO_SPIKES_HEADER:format(ns.SLOW_MS, totalSpikeMoments))
	end
	local sawExternal = false
	local first = math.max(1, #spikeMoments - TOOLTIP_SPIKE_MOMENTS + 1)
	for i = #spikeMoments, first, -1 do
		local moment = spikeMoments[i]
		local label = ("%s |cff999999%s|r"):format(moment.title, MomentStamp(moment, now))
		local own = moment.own
		GameTooltip:AddDoubleLine(label, ("%.1f ms"):format(moment.ms),
			own and NORMAL_FONT_COLOR.r or 1, own and NORMAL_FONT_COLOR.g or 1, own and NORMAL_FONT_COLOR.b or 1,
			RED_FONT_COLOR.r, RED_FONT_COLOR.g, RED_FONT_COLOR.b)
		if own then
			local detail = FormatCallList(moment.calls, 2)
			if not detail then
				detail = UnattributedLabel(moment)
			elseif moment.calls[1].total < ns.SLOW_MS then
				detail = L.INFO_SPIKES_SHORT_CALLS:format(ns.SLOW_MS) .. " (" .. detail .. ")"
			end
			GameTooltip:AddLine("  " .. detail, 0.62, 0.62, 0.62, true)
		else
			sawExternal = true
		end
	end
	if sawExternal then
		GameTooltip:AddLine(L.INFO_SPIKES_EXTERNAL_NOTE, 0.62, 0.62, 0.62, true)
	end
	if #spikeMoments > TOOLTIP_SPIKE_MOMENTS then
		GameTooltip:AddLine(L.INFO_SPIKES_MORE:format(#spikeMoments - TOOLTIP_SPIKE_MOMENTS), 0.62, 0.62, 0.62, true)
	end
end

local function ShowCpuTooltip(owner)
	local now = GetTime()
	lastCpuTooltipUpdate = now
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
	GameTooltip_SetTitle(GameTooltip, L.INFO_CPU_TITLE)
	if not (C_AddOnProfiler and C_AddOnProfiler.IsEnabled()) then
		GameTooltip_AddNormalLine(GameTooltip, L.INFO_CPU_DISABLED)
		AddMeasureLines()
		GameTooltip:Show()
		return
	end
	table.sort(tooltipRows, HigherPeak)
	-- Sections: explanation, table (names white, values coloured), total, >5 ms moments, measurement, hints.
	GameTooltip:AddLine(L.INFO_CPU_COLUMNS, 0.62, 0.62, 0.62, true)
	if loadingScreen or not ignoreUntil then
		GameTooltip_AddInstructionLine(GameTooltip, L.INFO_CPU_WAIT_WORLD)
	elseif now < ignoreUntil then
		GameTooltip_AddInstructionLine(GameTooltip, L.INFO_CPU_WARMUP:format(math.ceil(ignoreUntil - now)))
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip:AddDoubleLine(L.INFO_CPU_HEADER_ADDON, L.INFO_CPU_HEADER_VALUES, 0.62, 0.62, 0.62, 0.62, 0.62, 0.62)
	local total = 0
	for _, addon in ipairs(tooltipRows) do
		local ms = addon.recentCount > 0 and max(0, addon.recentTotal / addon.recentCount) or 0
		total = total + ms
		local own = addon.own
		local values = L.INFO_CPU_LINE:format(
			CpuColor(ms):WrapTextInColorCode(("%.2f"):format(ms)),
			PeakColor(addon.peak, 0):WrapTextInColorCode(("%.1f"):format(addon.peak)),
			SlowRateColor(addon.slow, now):WrapTextInColorCode(("%d×"):format(addon.slow)))
		GameTooltip:AddDoubleLine(addon.title, values,
			own and NORMAL_FONT_COLOR.r or 1, own and NORMAL_FONT_COLOR.g or 1, own and NORMAL_FONT_COLOR.b or 1,
			1, 1, 1)
	end
	local own = sessionMetrics[ns.name]
	if own and own.peakAt then
		GameTooltip:AddLine(L.INFO_CPU_PEAK_AGE:format(SecondsToTime(now - own.peakAt)), 0.62, 0.62, 0.62, true)
		if own.peak >= ns.SLOW_MS then
			local line = own.peakCall and L.INFO_CPU_PEAK_CALL:format(own.peakCall, own.peakCallTime)
				or L.INFO_CPU_PEAK_UNATTRIBUTED
			GameTooltip:AddLine(line, 0.62, 0.62, 0.62, true)
			if own.slowAt and own.slowAt ~= own.peakAt then
				GameTooltip:AddLine(L.INFO_CPU_LAST_SLOW_CALL:format(own.slowFrame, own.slowCall, own.slowCallTime),
					0.62, 0.62, 0.62, true)
			end
		end
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	local color = CpuColor(total)
	GameTooltip:AddDoubleLine(L.INFO_CPU_TOTAL, ("%.2f ms"):format(total),
		NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, color.r, color.g, color.b)
	AddSpikeMomentLines(now)
	AddMeasureLines()
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip_AddInstructionLine(GameTooltip, L.DISPLAY_HINT)
	GameTooltip_AddInstructionLine(GameTooltip, L.INFO_MEASURE_HINT)
	GameTooltip:Show()
end

-- FPS and latency in the colour of the class while they are good; orange when they get poor, red when bad.
local FPS_POOR, FPS_BAD = 30, 15
local MS_POOR, MS_BAD = 150, 300

local function ValueColor(value, poor, bad, lowIsBad)
	if not Info.db.perfColors then
		return ClassColor(playerClass)
	end
	local isBad, isPoor
	if lowIsBad then
		isBad, isPoor = value < bad, value < poor
	else
		isBad, isPoor = value > bad, value > poor
	end
	if isBad then
		return RED_FONT_COLOR
	elseif isPoor then
		return ORANGE_FONT_COLOR
	end
	return ClassColor(playerClass)
end

local RefreshCpuTooltip = ns.Measured("Info: CPU tooltip", ShowCpuTooltip)
local lastFPS, lastMS, lastColorSetting, lastPerfW, lastPerfH

local function HigherTriggerCount(a, b)
	if a.count == b.count then
		if a.maxFrame == b.maxFrame then
			return a.name < b.name
		end
		return a.maxFrame > b.maxFrame
	end
	return a.count > b.count
end

function Info.SpikesText(nilIfEmpty)
	if #spikeMoments == 0 then
		if nilIfEmpty then
			return nil
		end
		return L.INFO_SPIKES_EMPTY:format(ns.SLOW_MS)
	end
	local now = GetTime()
	local out = {}
	if totalSpikeMoments > #spikeMoments then
		out[#out + 1] = L.INFO_SPIKES_SUMMARY_CAPPED:format(ns.SLOW_MS, totalSpikeMoments, #spikeMoments)
	else
		out[#out + 1] = L.INFO_SPIKES_SUMMARY:format(ns.SLOW_MS, totalSpikeMoments)
	end

	local ownByCall, ownTriggers = {}, {}
	local extByAddon, extAddons = {}, {}
	for _, moment in ipairs(spikeMoments) do
		if moment.own then
			local main = moment.calls and moment.calls[1]
			local fallbackName
			if not main then
				fallbackName = UnattributedLabel(moment)
			elseif main.total < ns.SLOW_MS then
				fallbackName = L.INFO_SPIKES_SHORT_CALLS:format(ns.SLOW_MS)
				main = nil
			end
			local key = main and main.name or ("\0" .. fallbackName)
			local item = ownByCall[key]
			if not item then
				item = {
					name = main and main.name or fallbackName,
					unattributed = not main,
					count = 0,
					maxCall = 0,
					maxFrame = 0,
				}
				ownByCall[key] = item
				ownTriggers[#ownTriggers + 1] = item
			end
			item.count = item.count + 1
			if main and main.total > item.maxCall then
				item.maxCall = main.total
			end
			if moment.ms > item.maxFrame then
				item.maxFrame = moment.ms
			end
		else
			local item = extByAddon[moment.addon]
			if not item then
				item = { name = moment.title, count = 0, maxFrame = 0 }
				extByAddon[moment.addon] = item
				extAddons[#extAddons + 1] = item
			end
			item.count = item.count + 1
			if moment.ms > item.maxFrame then
				item.maxFrame = moment.ms
			end
		end
	end

	if #ownTriggers > 0 then
		table.sort(ownTriggers, HigherTriggerCount)
		out[#out + 1] = ""
		out[#out + 1] = L.INFO_SPIKES_SECTION_OWN
		for _, item in ipairs(ownTriggers) do
			if item.unattributed then
				out[#out + 1] = L.INFO_SPIKES_TRIGGER_UNATTRIBUTED:format(item.name, item.count, item.maxFrame)
			else
				out[#out + 1] = L.INFO_SPIKES_TRIGGER_LINE:format(item.name, item.count, item.maxCall, item.maxFrame)
			end
		end
	end

	if #extAddons > 0 then
		table.sort(extAddons, HigherTriggerCount)
		out[#out + 1] = ""
		out[#out + 1] = L.INFO_SPIKES_SECTION_OTHER
		for _, item in ipairs(extAddons) do
			out[#out + 1] = L.INFO_SPIKES_ADDON_LINE:format(item.name, item.count, item.maxFrame)
		end
		out[#out + 1] = L.INFO_SPIKES_EXTERNAL_NOTE
	end

	out[#out + 1] = ""
	out[#out + 1] = L.INFO_SPIKES_SECTION_MOMENTS
	for i = #spikeMoments, 1, -1 do
		local moment = spikeMoments[i]
		local parts = { MomentStamp(moment, now), moment.title, ("%.1f ms"):format(moment.ms) }
		if moment.combat then
			parts[#parts + 1] = L.INFO_SPIKES_COMBAT
		end
		if moment.own then
			parts[#parts + 1] = FormatCallList(moment.calls) or UnattributedLabel(moment)
			if moment.gc and moment.calls then
				-- The collector's time counts to whichever call ran into it.
				parts[#parts + 1] = L.INFO_SPIKES_GC
			end
		end
		out[#out + 1] = table.concat(parts, " | ")
	end
	return table.concat(out, "\n")
end

function Info.ShowSpikes()
	ns.ShowEditWindow("Spikes", L.INFO_SPIKES_TITLE:format(ns.SLOW_MS), Info.SpikesText(), CLOSE, nil, L.INFO_SPIKES_HINT, {
		{ text = L.INFO_SPIKES_RESET, onClick = function()
			ResetSession()
			if perfFrame and GameTooltip:GetOwner() == perfFrame then
				RefreshCpuTooltip(perfFrame)
			end
			Info.ShowSpikes()
		end },
	})
end

local function UpdatePerformance()
	local _, _, latencyHome, latencyWorld = GetNetStats()
	local label = NORMAL_FONT_COLOR
	local fps = math.floor(ns.Number(GetFramerate(), 0))
	local ms = math.floor(max(ns.Number(latencyHome, 0), ns.Number(latencyWorld, 0)))
	if fps ~= lastFPS or ms ~= lastMS or Info.db.perfColors ~= lastColorSetting then
		lastFPS, lastMS, lastColorSetting = fps, ms, Info.db.perfColors
		perfFrame.Text:SetFormattedText("%s %s   %s %s",
			label:WrapTextInColorCode("FPS"), ValueColor(fps, FPS_POOR, FPS_BAD, true):WrapTextInColorCode(("%d"):format(fps)),
			label:WrapTextInColorCode("MS"), ValueColor(ms, MS_POOR, MS_BAD, false):WrapTextInColorCode(("%d"):format(ms)))
		local width = math.floor(perfFrame.Text:GetStringWidth() + 6.5)
		local height = math.floor(perfFrame.Text:GetStringHeight() + 4.5)
		if not lastPerfW or math.abs(width - lastPerfW) > 2 or height ~= lastPerfH then
			lastPerfW, lastPerfH = width, height
			perfFrame:SetSize(width, height)
		end
	end
	if GameTooltip:GetOwner() == perfFrame and GetTime() - lastCpuTooltipUpdate >= CPU_TOOLTIP_INTERVAL then
		RefreshCpuTooltip(perfFrame)
	end
end

local function CreatePerfFrame()
	local frame = CreateFrame("Frame", nil, Minimap)
	frame:SetSize(120, 16)
	frame:SetFrameLevel(Minimap:GetFrameLevel() + 5)
	frame.Text = frame:CreateFontString(nil, "OVERLAY")
	frame.Text:SetPoint("CENTER")
	frame:SetScript("OnEnter", RefreshCpuTooltip)
	frame:SetScript("OnLeave", GameTooltip_Hide)
	frame:SetScript("OnMouseUp", ns.Measured("Info: performance click", function(self, button)
		if button == "MiddleButton" then
			StartMeasure()
		elseif button == "LeftButton" and IsShiftKeyDown() then
			ResetSession()
			if GameTooltip:GetOwner() == self then
				RefreshCpuTooltip(self)
			end
		elseif button == "LeftButton" then
			Info.ShowSpikes()
		end
	end))
	ns:RegisterDisplay(frame, "Performance", function(self)
		self:SetPoint("BOTTOM", Minimap, "BOTTOM", 0, 14)
	end, Minimap)
	return frame
end

function Info:UpdateFont()
	if perfFrame then
		perfFrame.Text:SetFont(ns.GetFontFace(), 12, "OUTLINE")
		lastFPS, lastPerfW, lastPerfH = nil, nil, nil -- measure the new font on the next update
	end
end

function Info:UpdatePerformance()
	-- Track world entry even if the display is only enabled later.
	SetupProfilerSampler(self.db.performance)
	if self.db.performance then
		perfFrame = perfFrame or CreatePerfFrame()
		self:UpdateFont()
		perfFrame:Show()
		perfTicker = perfTicker or ns.NewTicker("Info: UpdatePerformance", PERF_INTERVAL, UpdatePerformance)
		UpdatePerformance()
	elseif perfFrame then
		perfFrame:Hide()
		if perfTicker then
			perfTicker:Cancel()
			perfTicker = nil
		end
	end
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
function Info:OnLogin()
	playerName = UnitName("player")
	local _, class = UnitClass("player")
	playerClass = class
	CharacterEntry()
	self:RegisterEvent("TIME_PLAYED_MSG")
	self:RegisterEvent("PLAYER_LEVEL_UP", function(_, _, level)
		CharacterEntry().level = level
		if LevelTimeWanted() and type(level) == "number" then
			levelPending = { level = level, at = GetTime() }
			levelText = nil
			-- A moment later, so the server has counted the new level.
			ns.After("Info: RequestPlayedSilently", 1, RequestPlayedSilently)
		end
	end)
	if EventToastManagerFrame and EventToastManagerFrame.DisplayToast then
		hooksecurefunc(EventToastManagerFrame, "DisplayToast", ns.Measured("Info: level time", ShowLevelLine))
	end
	ns.After("Info: RequestPlayedSilently", 3, RequestPlayedSilently)
	ns.OnAddOnLoaded("Blizzard_TimeManager", function()
		if TimeManagerClockButton_UpdateTooltip then
			hooksecurefunc("TimeManagerClockButton_UpdateTooltip", ns.Measured("Info: played time", AddPlayedLines))
			-- Blizzard fills the tooltip only on its next once-per-second update;
			-- build it right away so the list is there immediately.
			TimeManagerClockButton:HookScript("OnEnter", ns.Measured("Info: clock tooltip", function()
				TimeManagerClockButton_UpdateTooltip()
			end))
		end
	end)
	self:UpdatePerformance()
end

function Info:OnOptionChanged(key)
	if key == "performance" then
		self:UpdatePerformance()
	end
end

Info.options = {
	{ key = "played", type = "toggle", name = L.INFO_PLAYED_OPT, desc = L.INFO_PLAYED_DESC },
	{ key = "performance", type = "toggle", name = L.INFO_PERF, desc = L.INFO_PERF_DESC },
	{ key = "perfColors", type = "toggle", name = L.INFO_PERF_COLORS, desc = L.INFO_PERF_COLORS_DESC, parent = "performance", new = true },
	{ key = "levelTime", type = "toggle", name = L.INFO_LEVEL_TIME_OPT, desc = L.INFO_LEVEL_TIME_DESC, new = true },
}
