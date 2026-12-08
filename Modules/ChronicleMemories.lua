-- Travel chronicle: safe death killer tracking, rare subtle zone memories on
-- returning to historical zones, and Shift-gated Chronicle tooltips.
local _, ns = ...
local L = ns.L
local Chronicle = ns:GetModule("Chronicle")
local P = ns.ChroniclePrivate
local Text = P.Text

local MEMORY_MIN_AGE = 24 * 3600        -- 24 hours: only genuinely historical entries
local MEMORY_GLOBAL_COOLDOWN = 30 * 60  -- 30 minutes between any two memories
local MEMORY_ZONE_COOLDOWN = 6 * 3600   -- 6 hours before the same zone can trigger again
local MEMORY_DELAY = 2.5                -- wait for Blizzard's ZoneTextFrame to fade
local MEMORY_FADE_IN = 0.6
local MEMORY_HOLD = 5.0
local MEMORY_FADE_OUT = 1.2
local HOSTILE_MEMORY_SECONDS = 12

Chronicle.MEMORY_MIN_AGE = MEMORY_MIN_AGE
Chronicle.MEMORY_GLOBAL_COOLDOWN = MEMORY_GLOBAL_COOLDOWN
Chronicle.MEMORY_ZONE_COOLDOWN = MEMORY_ZONE_COOLDOWN

local function IsSecretTable(value)
	return ns.Secret(value) or (type(value) == "table" and issecrettable and issecrettable(value)) or false
end

---------------------------------------------------------------------------
-- Safe killer detection (Secret-Value & restricted-combat-log safe)
---------------------------------------------------------------------------
local lastHostileName, lastHostileAt

local function ReadHostileTarget()
	if not (UnitExists and UnitCanAttack and UnitName) then
		return nil
	end
	local exists = UnitExists("target")
	if ns.Secret(exists) or not exists then
		return nil
	end
	local canAttack = UnitCanAttack("player", "target")
	if ns.Secret(canAttack) or not canAttack then
		return nil
	end
	if UnitIsDead then
		local dead = UnitIsDead("target")
		if ns.Secret(dead) or dead then
			return nil
		end
	end
	return Text(UnitName("target"))
end

local function RecordHostileTarget()
	local name = ReadHostileTarget()
	if not name then
		return
	end
	local inFight = false
	if UnitAffectingCombat then
		local c = UnitAffectingCombat("player")
		if not ns.Secret(c) and c then
			inFight = true
		end
		if not inFight then
			local tc = UnitAffectingCombat("target")
			if not ns.Secret(tc) and tc then
				inFight = true
			end
		end
	end
	if inFight then
		lastHostileName = name
		lastHostileAt = ns.Number(GetTime(), 0)
	end
end

local function OwnPlayerName()
	return UnitName and Text(UnitName("player")) or nil
end

-- Returns (killerName, resolved). When DeathRecap clearly reports environmental
-- or self damage as the lethal hit, resolved is true and killerName is nil so
-- DetectKiller does not blame an unrelated target.
local function KillerFromDeathRecap()
	if not (C_DeathRecap and type(C_DeathRecap.GetRecapEvents) == "function") then
		return nil, false
	end
	local ok, events = pcall(C_DeathRecap.GetRecapEvents)
	if not ok or type(events) ~= "table" or IsSecretTable(events) or #events == 0 then
		return nil, false
	end
	local ownName = OwnPlayerName()
	local first = events[1]
	if type(first) == "table" and not IsSecretTable(first) then
		local evType = Text(first.event)
		if evType == "ENVIRONMENTAL_DAMAGE" then
			return nil, true
		end
		local hide = first.hideCaster
		if not ns.Secret(hide) and not hide then
			local name = Text(first.sourceName)
			if name then
				if ownName and name == ownName then
					return nil, true
				end
				return name, true
			end
		end
	end
	for i = 2, #events do
		local ev = events[i]
		if type(ev) == "table" and not IsSecretTable(ev) then
			local hide = ev.hideCaster
			if not ns.Secret(hide) and not hide then
				local name = Text(ev.sourceName)
				if name and name ~= ownName then
					return name, true
				end
			end
		end
	end
	return nil, false
end

function Chronicle.DetectKiller()
	local recapKiller, resolved = KillerFromDeathRecap()
	if resolved then
		return recapKiller
	end
	local ownName = OwnPlayerName()
	local liveTarget = ReadHostileTarget()
	if liveTarget and liveTarget ~= ownName then
		return liveTarget
	end
	local now = ns.Number(GetTime(), 0)
	if lastHostileName and lastHostileName ~= ownName and lastHostileAt and (now - lastHostileAt) <= HOSTILE_MEMORY_SECONDS then
		return lastHostileName
	end
	return nil
end

---------------------------------------------------------------------------
-- Rare, subtle zone memories
---------------------------------------------------------------------------
local MEMORY_PRIORITY = {
	loot = 6,
	boss = 5,
	death = 4,
	level = 3,
	note = 3,
	start = 2,
	zone = 1,
	instance = 1,
}

local function EntryMatchesZone(entry, zone)
	if Chronicle.ZoneOf(entry.z) == zone then
		return true
	end
	if (entry.k == "zone" or entry.k == "instance") and Chronicle.ZoneOf(entry.v) == zone then
		return true
	end
	return false
end

local function EntryMemoryPriority(entry)
	local base = MEMORY_PRIORITY[entry.k]
	if not base then
		return nil
	end
	if entry.k == "level" then
		local lvl = ns.Number(entry.v, ns.Number(entry.l, 0))
		if lvl >= 10 and lvl % 10 == 0 then
			return base + 1
		end
	end
	if entry.k == "death" and Text(entry.by) then
		return base + 0.5
	end
	return base
end

local function TruncateNote(text)
	text = Text(text)
	if not text then
		return ""
	end
	text = text:gsub("\r?\n", " ")
	local chars, cutAt = 0, nil
	for pos in text:gmatch("()[^\128-\191][\128-\191]*") do
		chars = chars + 1
		if chars == 78 then
			cutAt = pos - 1
		elseif chars > 80 then
			text = text:sub(1, cutAt) .. "…"
			break
		end
	end
	return (text:gsub("|", "||"))
end

function Chronicle.FormatMemory(entry, zone, now)
	if type(entry) ~= "table" then
		return nil
	end
	local stamp = ns.Number(entry.t, 0)
	local when = date(L.CHRONICLE_DATE, stamp)
	local lvl = ns.Number(entry.l, 1)
	if entry.k == "loot" and Text(entry.v) then
		return L.CHRONICLE_MEM_LOOT:format(entry.v, when)
	elseif entry.k == "boss" and Text(entry.v) then
		return L.CHRONICLE_MEM_BOSS:format(entry.v, when)
	elseif entry.k == "death" then
		local killer = Text(entry.by)
		if killer then
			return L.CHRONICLE_MEM_DEATH_BY:format(killer, lvl)
		end
		return L.CHRONICLE_MEM_DEATH:format(entry.z or zone or L.CHRONICLE_SOMEWHERE, lvl)
	elseif entry.k == "level" then
		return L.CHRONICLE_MEM_LEVEL:format(ns.Number(entry.v, lvl), when)
	elseif entry.k == "start" then
		return L.CHRONICLE_MEM_START:format(lvl, when)
	elseif entry.k == "zone" or entry.k == "instance" then
		local days = math.max(1, math.floor((ns.Number(now, time()) - stamp) / 86400))
		local place = zone or entry.v or L.CHRONICLE_SOMEWHERE
		if days == 1 then
			return L.CHRONICLE_MEM_ARRIVAL_ONE:format(place)
		end
		return L.CHRONICLE_MEM_ARRIVAL:format(place, days)
	elseif entry.k == "note" and Text(entry.v) then
		return L.CHRONICLE_MEM_NOTE:format(when, TruncateNote(entry.v))
	end
	return nil
end

function Chronicle.PickZoneMemory(zone, entries, now, state, ignoreCooldown)
	zone = Text(zone)
	if not zone or type(entries) ~= "table" then
		return nil
	end
	now = ns.Number(now, time())
	state = type(state) == "table" and state or {}
	if not ignoreCooldown then
		local lastGlobal = ns.Number(state.lastGlobal, 0)
		if lastGlobal > 0 and (now - lastGlobal) < MEMORY_GLOBAL_COOLDOWN then
			return nil
		end
		local byZone = type(state.byZone) == "table" and state.byZone or {}
		local lastZoneAt = ns.Number(byZone[zone], 0)
		if lastZoneAt > 0 and (now - lastZoneAt) < MEMORY_ZONE_COOLDOWN then
			return nil
		end
	end

	local byZoneEntry = type(state.lastEntryByZone) == "table" and state.lastEntryByZone or {}
	local lastStamp = ns.Number(byZoneEntry[zone], ns.Number(state.lastEntryTime, 0))
	local best, bestScore, fallback, fallbackScore
	for _, entry in ipairs(entries) do
		local stamp = ns.Number(entry.t, 0)
		local age = now - stamp
		if age >= MEMORY_MIN_AGE and EntryMatchesZone(entry, zone) then
			local prio = EntryMemoryPriority(entry)
			if prio then
				local text = Chronicle.FormatMemory(entry, zone, now)
				if text then
					local candidate = { entry = entry, text = text, zone = zone, prio = prio, stamp = stamp }
					if stamp ~= lastStamp then
						if not best or prio > bestScore then
							best, bestScore = candidate, prio
						end
					elseif not fallback or prio > fallbackScore then
						fallback, fallbackScore = candidate, prio
					end
				end
			end
		end
	end
	return best or fallback
end

---------------------------------------------------------------------------
-- Subtle whisper banner UI
---------------------------------------------------------------------------
local banner, bannerElapsed, memoryTimer

local function BuildBannerStrip(frame, layer, height, r, g, b, a)
	local halves = {}
	for i, side in ipairs({ "LEFT", "RIGHT" }) do
		local half = frame:CreateTexture(nil, layer)
		half:SetColorTexture(1, 1, 1, 1)
		half:SetHeight(height)
		half:SetPoint(side)
		half:SetPoint(i == 1 and "RIGHT" or "LEFT", frame, "CENTER")
		local clear, full = CreateColor(r, g, b, 0), CreateColor(r, g, b, a)
		half:SetGradient("HORIZONTAL", i == 1 and clear or full, i == 1 and full or clear)
		halves[i] = half
	end
	return halves
end

local function UpdateBanner(frame, delta)
	bannerElapsed = bannerElapsed + (delta or 0)
	local holdEnd = MEMORY_FADE_IN + MEMORY_HOLD
	local total = holdEnd + MEMORY_FADE_OUT
	if bannerElapsed < MEMORY_FADE_IN then
		frame:SetAlpha(bannerElapsed / MEMORY_FADE_IN)
	elseif bannerElapsed < holdEnd then
		frame:SetAlpha(1)
	elseif bannerElapsed < total then
		frame:SetAlpha(math.max(0, 1 - (bannerElapsed - holdEnd) / MEMORY_FADE_OUT))
	else
		ns.SetUpdate(frame, "Chronicle: memory fade", nil)
		frame:Hide()
	end
end

local function EnsureBanner()
	if banner then
		return banner
	end
	local frame = CreateFrame("Frame", "ForeverPlusChronicleMemoryBanner", UIParent)
	frame:SetFrameStrata("LOW")
	frame:SetSize(520, 62)
	frame:SetPoint("TOP", UIParent, "TOP", 0, -168)
	frame:EnableMouse(false)
	frame:Hide()
	BuildBannerStrip(frame, "BACKGROUND", 62, 0.06, 0.04, 0.02, 0.56)
	for _, edge in ipairs({ "TOP", "BOTTOM" }) do
		for _, half in ipairs(BuildBannerStrip(frame, "BORDER", 1, 0.86, 0.72, 0.42, 0.55)) do
			half:SetPoint(edge, 0, edge == "TOP" and -4 or 4)
		end
	end
	frame.Header = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	frame.Header:SetPoint("TOP", 0, -11)
	frame.Header:SetTextColor(0.92, 0.78, 0.46)
	frame.Header:SetShadowColor(0, 0, 0, 0.85)
	frame.Header:SetShadowOffset(1, -1)

	frame.Body = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	frame.Body:SetPoint("TOP", frame.Header, "BOTTOM", 0, -4)
	frame.Body:SetWidth(470)
	frame.Body:SetJustifyH("CENTER")
	frame.Body:SetWordWrap(true)
	frame.Body:SetTextColor(0.96, 0.91, 0.78)
	frame.Body:SetShadowColor(0, 0, 0, 0.9)
	frame.Body:SetShadowOffset(1, -1)
	banner = frame
	return frame
end

function Chronicle.HideMemoryBanner()
	if memoryTimer then
		memoryTimer:Cancel()
		memoryTimer = nil
	end
	if banner then
		ns.SetUpdate(banner, "Chronicle: memory fade", nil)
		banner:Hide()
	end
end

function Chronicle.ShowMemoryBanner(zone, text)
	if not Text(text) then
		return
	end
	local frame = EnsureBanner()
	frame.Header:SetText(L.CHRONICLE_MEM_HEADER:format(zone or L.CHRONICLE_TITLE))
	frame.Body:SetText(text)
	bannerElapsed = 0
	frame:SetAlpha(0)
	frame:Show()
	ns.SetUpdate(frame, "Chronicle: memory fade", UpdateBanner)
end

local function MemoryBlocked()
	if not (Chronicle.db and Chronicle.db.enabled and Chronicle.db.zoneMemories) then
		return true
	end
	if InCombatLockdown and InCombatLockdown() then
		return true
	end
	if UnitAffectingCombat then
		local inCombat = UnitAffectingCombat("player")
		if ns.Secret(inCombat) or inCombat then
			return true
		end
	end
	if UnitOnTaxi and UnitOnTaxi("player") then
		return true
	end
	if UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") then
		return true
	end
	return false
end

-- Synchronous check + display (used by OnZoneReturn after delay and deterministic tests).
function Chronicle.CheckZoneMemory(zone, now)
	if MemoryBlocked() then
		return nil
	end
	local store = Chronicle.Store()
	now = ns.Number(now, time())
	local picked = Chronicle.PickZoneMemory(zone, store.entries, now, store.memoryState, false)
	if not picked then
		return nil
	end
	store.memoryState.lastGlobal = now
	store.memoryState.byZone[zone] = now
	store.memoryState.lastEntryByZone[zone] = picked.stamp
	store.memoryState.lastEntryTime = picked.stamp
	Chronicle.ShowMemoryBanner(zone, picked.text)
	return picked
end

function Chronicle.OnZoneReturn(zone)
	if MemoryBlocked() then
		return
	end
	local store = Chronicle.Store()
	local preview = Chronicle.PickZoneMemory(zone, store.entries, time(), store.memoryState, false)
	if not preview then
		return
	end
	if memoryTimer then
		memoryTimer:Cancel()
		memoryTimer = nil
	end
	memoryTimer = ns.NewTimer("Chronicle: zone memory", MEMORY_DELAY, function()
		memoryTimer = nil
		if Text(GetRealZoneText()) == zone then
			Chronicle.CheckZoneMemory(zone)
		end
	end)
end

function Chronicle.PreviewMemory()
	local store = Chronicle.Store()
	local zone = Text(GetRealZoneText())
	local picked = zone and Chronicle.PickZoneMemory(zone, store.entries, time(), store.memoryState, true)
	if not picked then
		for index = #store.entries, 1, -1 do
			local entry = store.entries[index]
			local entryZone = Chronicle.ZoneOf(entry.z)
				or ((entry.k == "zone" or entry.k == "instance") and Chronicle.ZoneOf(entry.v) or nil)
			local text = Chronicle.FormatMemory(entry, entryZone, time())
			if text then
				picked = { zone = entryZone or L.CHRONICLE_TITLE, text = text }
				break
			end
		end
	end
	if picked then
		Chronicle.ShowMemoryBanner(picked.zone, picked.text)
	else
		Chronicle.ShowMemoryBanner(zone or L.CHRONICLE_TITLE, L.CHRONICLE_MEM_PREVIEW_FALLBACK)
	end
end

---------------------------------------------------------------------------
-- Shift-gated Chronicle tooltips (Item & Unit)
---------------------------------------------------------------------------
local indexEntries, indexCount, indexTail
local lootIndex, bossIndex, killerIndex

local function ItemIDFromLink(link)
	link = Text(link)
	if not link then
		return nil
	end
	return tonumber(link:match("item:(%d+)"))
end

local function EnsureTooltipIndex()
	local entries = Chronicle.Store().entries
	local count = #entries
	local tail = entries[count]
	if indexEntries == entries and indexCount == count and indexTail == tail then
		return
	end
	indexEntries, indexCount, indexTail = entries, count, tail
	lootIndex, bossIndex, killerIndex = {}, {}, {}
	for _, entry in ipairs(entries) do
		if entry.k == "loot" then
			local id = ItemIDFromLink(entry.v)
			if id and not lootIndex[id] then
				lootIndex[id] = entry
			end
		elseif entry.k == "boss" then
			local name = Text(entry.v)
			if name then
				local info = bossIndex[name]
				if not info then
					bossIndex[name] = { count = 1, firstTime = ns.Number(entry.t, 0), firstPlace = entry.z }
				else
					info.count = info.count + 1
				end
			end
		elseif entry.k == "death" then
			local killer = Text(entry.by)
			if killer then
				local info = killerIndex[killer]
				if not info then
					killerIndex[killer] = { count = 1, lastTime = ns.Number(entry.t, 0) }
				else
					info.count = info.count + 1
					local stamp = ns.Number(entry.t, 0)
					if stamp > info.lastTime then
						info.lastTime = stamp
					end
				end
			end
		end
	end
end

local function TooltipEnabled()
	return Chronicle.db and Chronicle.db.enabled and Chronicle.db.tooltipInfo and true or false
end

local function TooltipShiftAllowed()
	if not Chronicle.db.tooltipShiftOnly then
		return true
	end
	return type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true
end

local function UnitNameFromTooltip(tooltip, data)
	if tooltip and type(tooltip.GetUnit) == "function" then
		local _, unit = tooltip:GetUnit()
		if type(unit) == "string" and not ns.Secret(unit) and UnitName then
			local unitName = Text(UnitName(unit))
			if unitName then
				return unitName
			end
		end
	end
	if type(data) == "table" and not IsSecretTable(data) then
		local lines = data.lines
		if type(lines) == "table" and not IsSecretTable(lines) then
			local first = lines[1]
			if type(first) == "table" and not IsSecretTable(first) then
				local text = Text(first.leftText)
				if text then
					return text
				end
			end
		end
	end
	return nil
end

local function OnItemTooltip(tooltip, data)
	if not TooltipEnabled() or not TooltipShiftAllowed() then
		return
	end
	if (tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip) or tooltip:IsForbidden() then
		return
	end
	if ns.IsShoppingTooltip and ns.IsShoppingTooltip(tooltip) then
		return
	end
	if type(data) ~= "table" or IsSecretTable(data) then
		return
	end
	local primary = tooltip.GetPrimaryTooltipData and tooltip:GetPrimaryTooltipData()
	if IsSecretTable(primary) or (primary and primary ~= data) then
		return
	end
	local itemID = ns.Number(data.id)
	if not itemID then
		return
	end
	EnsureTooltipIndex()
	local entry = lootIndex[itemID]
	if not entry then
		return
	end
	ns.AddTooltipSeparator(tooltip)
	tooltip:AddLine(L.CHRONICLE_TITLE, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
	tooltip:AddLine(L.CHRONICLE_TOOLTIP_LOOT:format(
		date(L.CHRONICLE_DATE, ns.Number(entry.t, 0)),
		entry.z or L.CHRONICLE_SOMEWHERE,
		ns.Number(entry.l, 1)), 0.96, 0.91, 0.78, true)
end

local function OnUnitTooltip(tooltip, data)
	if not TooltipEnabled() or not TooltipShiftAllowed() then
		return
	end
	if tooltip ~= GameTooltip or tooltip:IsForbidden() then
		return
	end
	if type(data) ~= "table" or IsSecretTable(data) then
		return
	end
	local primary = tooltip.GetPrimaryTooltipData and tooltip:GetPrimaryTooltipData()
	if IsSecretTable(primary) or (primary and primary ~= data) then
		return
	end
	local name = UnitNameFromTooltip(tooltip, data)
	if not name then
		return
	end
	EnsureTooltipIndex()
	local boss = bossIndex[name]
	local killer = killerIndex[name]
	if not boss and not killer then
		return
	end
	ns.AddTooltipSeparator(tooltip)
	tooltip:AddLine(L.CHRONICLE_TITLE, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
	if boss then
		tooltip:AddLine(L.CHRONICLE_TOOLTIP_BOSS:format(
			date(L.CHRONICLE_DATE, boss.firstTime), boss.count), 0.96, 0.91, 0.78, true)
	end
	if killer then
		tooltip:AddLine(L.CHRONICLE_TOOLTIP_KILLER:format(
			killer.count, date(L.CHRONICLE_DATE, killer.lastTime)), 1, 0.45, 0.45, true)
	end
end

function Chronicle.IsChronicleItemTooltip(tooltip)
	if not TooltipEnabled() or not Chronicle.db.tooltipShiftOnly then
		return false
	end
	if not (tooltip and tooltip:IsShown() and not tooltip:IsForbidden()) then
		return false
	end
	local data = tooltip.GetPrimaryTooltipData and tooltip:GetPrimaryTooltipData()
	if type(data) ~= "table" or IsSecretTable(data) then
		return false
	end
	if ns.Number(data.type) ~= Enum.TooltipDataType.Item then
		return false
	end
	local itemID = ns.Number(data.id)
	if not itemID then
		return false
	end
	EnsureTooltipIndex()
	return lootIndex[itemID] ~= nil
end

function Chronicle.ShouldRefreshUnitTooltip(data)
	if not TooltipEnabled() or not Chronicle.db.tooltipShiftOnly then
		return false
	end
	if type(data) ~= "table" or IsSecretTable(data) then
		return false
	end
	local name = UnitNameFromTooltip(GameTooltip, data)
	if not name then
		return false
	end
	EnsureTooltipIndex()
	return bossIndex[name] ~= nil or killerIndex[name] ~= nil
end

function Chronicle.RefreshTooltips()
	if ns.RefreshGameTooltip then
		ns.RefreshGameTooltip()
	end
	if ns.RefreshTooltipFrame and ItemRefTooltip then
		ns.RefreshTooltipFrame(ItemRefTooltip)
	end
end

local tooltipsInitialized = false

function Chronicle.InitTooltips()
	if tooltipsInitialized then
		return
	end
	tooltipsInitialized = true
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, ns.Measured("Chronicle: item tooltip", OnItemTooltip))
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, ns.Measured("Chronicle: unit tooltip", OnUnitTooltip))
	end
end

function Chronicle.ApplyMemories(enabled)
	local on = enabled == true
	Chronicle:ToggleEvent("PLAYER_TARGET_CHANGED", on, RecordHostileTarget)
	Chronicle:ToggleEvent("PLAYER_REGEN_DISABLED", on, function()
		RecordHostileTarget()
		Chronicle.HideMemoryBanner()
	end)
	Chronicle:ToggleEvent("UNIT_COMBAT", on, function(_, _, unit)
		if not ns.Secret(unit) and unit == "player" then
			RecordHostileTarget()
		end
	end)
	if not (on and Chronicle.db.zoneMemories) then
		Chronicle.HideMemoryBanner()
	end
end
