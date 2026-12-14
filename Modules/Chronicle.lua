-- Travel chronicle: a journal that writes itself (per character) from moments of the journey: a level reached,
-- the first arrival in a zone or instance, boss victories, epic loot, a death, the first flight to a place,
-- a text read for the first time. Personal notes share the same open book (/fp chronik), newest spread first.
local _, ns = ...
local P = {} -- shared with ChronicleBook.lua and ChronicleMemories.lua
ns.ChroniclePrivate = P
local L = ns.L

local Chronicle = ns:NewModule("Chronicle", {
	title = L.CHRONICLE_TITLE,
	order = 5.361,
	defaults = {
		enabled = true,
		calendarClick = true,
		rpDiary = false,
		chapterBook = false,
		zoneMemories = true,
		tooltipInfo = true,
		tooltipShiftOnly = true,
	},
	charDefaults = {
		entries = {}, -- { t = time(), k = kind, v = value, z = place, l = level }, oldest first
		seen = { zones = {}, flights = {}, books = {} },
		zoneVisits = {},
		memoryState = { lastGlobal = 0, byZone = {}, lastEntryByZone = {} },
	},
})

Chronicle.MAX_ENTRIES = 2000 -- the oldest go first; a long life stays readable and the saved file small
-- Room on a page in lines: a day heading takes two, an entry one (longer ones wrap, the page then scrolls).
-- The first page carries the title.
local PAGE_LINES, FIRST_PAGE_LINES, HEADING_LINES = 12, 9, 2
-- A new day below entries gets some room above its heading (a line break inside the heading: a break followed by
-- text makes a line, as in the books; a block-level break is not used).
local GAP_LINES = 1
local NOTE_LETTERS = 240

local function Text(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

-- The saved tables of this character; fields of older saves are added.
function Chronicle.Store()
	local cdb = Chronicle.cdb
	cdb.entries = type(cdb.entries) == "table" and cdb.entries or {}
	cdb.seen = type(cdb.seen) == "table" and cdb.seen or {}
	for _, key in ipairs({ "zones", "flights", "books" }) do
		cdb.seen[key] = type(cdb.seen[key]) == "table" and cdb.seen[key] or {}
	end
	cdb.zoneVisits = type(cdb.zoneVisits) == "table" and cdb.zoneVisits or {}
	cdb.memoryState = type(cdb.memoryState) == "table" and cdb.memoryState or {}
	cdb.memoryState.lastGlobal = ns.Number(cdb.memoryState.lastGlobal, 0)
	cdb.memoryState.byZone = type(cdb.memoryState.byZone) == "table" and cdb.memoryState.byZone or {}
	cdb.memoryState.lastEntryByZone = type(cdb.memoryState.lastEntryByZone) == "table" and cdb.memoryState.lastEntryByZone or {}
	return cdb
end

-- Zone name extracted from "Subzone, Zone" or "Zone".
function Chronicle.ZoneOf(place)
	place = Text(place)
	if not place then
		return nil
	end
	return place:match(",%s+([^,]+)$") or place
end

-- Where the player is: "Subzone, Zone" or the zone alone.
function Chronicle.Place()
	local zone = Text(GetRealZoneText())
	local sub = Text(GetSubZoneText())
	if zone and sub and sub ~= zone then
		return sub .. ", " .. zone
	end
	return zone or sub
end

-- Adds an entry (kind, value) at the current time, place and level.
function Chronicle.Add(kind, value, place, stamp)
	local entries = Chronicle.Store().entries
	entries[#entries + 1] = {
		t = stamp or time(),
		k = kind,
		v = value,
		z = place or Chronicle.Place(),
		l = ns.Number(UnitLevel("player")),
	}
	while #entries > Chronicle.MAX_ENTRIES do
		table.remove(entries, 1)
	end
	return entries[#entries]
end

-- Adds an entry only the first time `key` is seen in the list `list` (zones, flights, books).
function Chronicle.AddFirst(list, key, kind, value, place)
	local seen = Chronicle.Store().seen[list]
	if key == nil or seen[key] then
		return nil
	end
	seen[key] = true
	return Chronicle.Add(kind, value, place)
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------
local LINES = {
	start = "START",
	level = "LEVEL",
	zone = "ZONE",
	instance = "INSTANCE",
	boss = "BOSS",
	note = "NOTE_LINE",
	loot = "LOOT",
	death = "DEATH",
	flight = "FLIGHT",
	book = "BOOK",
}

-- The location referred to by each sentence is also available to the next sentence in its paragraph.
local REPORT_PLACE = { start = "z", level = "z", boss = "z", death = "z", zone = "v", instance = "v" }
local REPORT_PARAGRAPH_SENTENCES, REPORT_LINE_LETTERS = 3, 39
local REPORT_GROUP_MAX = 5
local REPORT_PLURAL = { flight = true, zone = true, instance = true, book = true,
	loot = true, boss = true, level = true, death = true }
local REPORT_CONTINUATION = { flight = true, zone = true, instance = true, book = true, loot = true }
local REPORT_LOCAL = { boss = true, level = true, death = true }

local function Escape(text)
	return (tostring(text):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function Letters(text)
	local _, count = text:gsub("[^\128-\191]", "") -- count UTF-8 characters without splitting them
	return count
end

local function Day(stamp)
	return date("%Y-%m-%d", stamp)
end

local function EntryText(entry, prefix, place)
	local key = LINES[entry.k]
	if not key then
		return nil
	end
	local pattern = L[prefix .. key]
	if entry.k == "start" then
		return pattern:format(entry.l or 1, place)
	elseif entry.k == "level" then
		return pattern:format(entry.v or entry.l or 1, place)
	elseif entry.k == "death" then
		return pattern:format(place)
	elseif entry.k == "boss" then
		return pattern:format(entry.v or "?", place)
	end
	return pattern:format(entry.v or "?")
end

-- One entry as a line: "14:32 · Reached level 12 in Westfall."
function Chronicle.Line(entry)
	local text = EntryText(entry, "CHRONICLE_", entry.z or L.CHRONICLE_SOMEWHERE)
	return text and date(L.CHRONICLE_TIME, entry.t or 0) .. " · " .. text
end

local function ReportPlace(entry, previousPlace)
	local place = L.CHRONICLE_RP_SOMEWHERE
	if entry.z then
		place = entry.z == previousPlace and L.CHRONICLE_RP_THERE or L.CHRONICLE_RP_PLACE:format(entry.z)
	end
	return place
end

local function Destination(value)
	-- TaxiNodeName can include its zone after a comma. Keep both names without interrupting the sentence.
	local name, region = (value or "?"):match("^([^,]+),%s+(.+)$")
	return name and name .. " (" .. region .. ")" or value or "?"
end

local function JoinReportList(values)
	if #values == 1 then return tostring(values[1]) end
	return L.CHRONICLE_RP_AND:format(table.concat(values, ", ", 1, #values - 1), values[#values])
end

local function ReportSentence(group, previousPlace, occurrences, followingJourney)
	local entry = group[1]
	local kind, place = entry.k, ReportPlace(entry, previousPlace)
	local key = "CHRONICLE_RP_" .. LINES[kind]
	local continued = occurrences > 0
	if #group == 1 then
		if kind == "flight" then
			local ending = continued and (occurrences % 2 == 1 and "_LATER" or "_ONWARD") or ""
			return L[key .. ending]:format(Destination(entry.v))
		elseif kind == "book" and followingJourney and not continued then
			return L.CHRONICLE_RP_BOOK_ON_THE_WAY:format(entry.v or "?")
		elseif continued and REPORT_CONTINUATION[kind] then
			return L[key .. "_LATER"]:format(entry.v or "?")
		end
		return EntryText(entry, "CHRONICLE_RP_", place)
	end
	if kind == "death" then return L.CHRONICLE_RP_DEATHS:format(place, #group) end
	local values = {}
	for index, event in ipairs(group) do
		if kind == "flight" then
			values[index] = Destination(event.v)
		elseif kind == "level" then
			values[index] = event.v or event.l or 1
		elseif kind == "book" then
			values[index] = L.CHRONICLE_RP_QUOTE:format(event.v or "?")
		else
			values[index] = event.v or "?"
		end
	end
	if kind == "flight" then
		local last = table.remove(values)
		return L[key .. (continued and "_ROUTE_LATER" or "_ROUTE")]:format(JoinReportList(values), last)
	end
	return L[key .. "_GROUP"]:format(JoinReportList(values), place)
end

-- Both styles share the day headings, page budgets and handling of text that wraps beyond a page.
-- Optional opts: { firstPageLines = number, headerHtml = string, headerLines = number } for chapters.
function Chronicle.Pages(entries, report, opts)
	local pages, body, used, day, hasEntries = {}, {}, 0, nil, false
	local firstRoom = opts and opts.firstPageLines or FIRST_PAGE_LINES
	if opts and opts.headerHtml then
		body[#body + 1] = opts.headerHtml
		used = opts.headerLines or HEADING_LINES
	end
	local function Room()
		return #pages == 0 and firstRoom or PAGE_LINES
	end
	local function Finish()
		if #body > 0 then
			pages[#pages + 1] = "<html><body>" .. table.concat(body) .. "</body></html>"
		end
		body, used, hasEntries = {}, 0, false
	end
	local function HeadingLines()
		return HEADING_LINES + (used > 0 and GAP_LINES or 0)
	end
	local function Heading(t)
		body[#body + 1] = "<h3>" .. (used > 0 and "<br/>" or "") .. Escape(date(L.CHRONICLE_DATE, t)) .. "</h3>"
		used = used + HeadingLines()
	end
	local function Paragraph(stamp, html, lines)
		local entryDay = Day(stamp)
		local newDay = entryDay ~= day
		if hasEntries and used + (newDay and HeadingLines() or 0) + lines > Room() then
			Finish()
		end
		if newDay or used == 0 then
			Heading(stamp)
		end
		day = entryDay
		body[#body + 1] = "<p>" .. html .. "</p>"
		used = used + lines
		hasEntries = true
	end
	local sentences, batch, seen = {}, {}, {}
	local reportStamp, reportDay, previousPlace, previousKind
	local function FlushReport()
		if #sentences == 0 then return end
		local text = table.concat(sentences, " ")
		-- Link and colour markup do not take up page space.
		local visible = text:gsub("|H[^|]+|h(.-)|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
		Paragraph(reportStamp, Escape(text), math.max(1, math.ceil(Letters(visible) / REPORT_LINE_LETTERS)))
		sentences, previousPlace = {}, nil
	end
	local function FlushBatch()
		if #batch == 0 then return end
		if #sentences == REPORT_PARAGRAPH_SENTENCES then FlushReport() end
		local entry = batch[1]
		local kind = entry.k
		if #sentences == 0 then reportStamp = entry.t or 0 end
		local travel = previousKind == "flight" or previousKind == "zone" or previousKind == "instance"
		local occurrences = seen[kind] or 0
		sentences[#sentences + 1] = ReportSentence(batch, previousPlace, occurrences, travel)
		previousPlace, previousKind = batch[#batch][REPORT_PLACE[kind]], kind
		seen[kind] = occurrences + 1
		batch = {}
	end
	for _, entry in ipairs(entries) do
		local stamp = entry.t or 0
		if report and entry.k ~= "note" then
			if LINES[entry.k] then
				local entryDay = Day(stamp)
				if entryDay ~= reportDay then
					FlushBatch()
					FlushReport()
					reportDay, seen, previousKind = entryDay, {}, nil
				end
				local first = batch[1]
				if first and (#batch == REPORT_GROUP_MAX or first.k ~= entry.k or not REPORT_PLURAL[entry.k]
					or (REPORT_LOCAL[entry.k] and first.z ~= entry.z)) then
					FlushBatch()
				end
				batch[#batch + 1] = entry
			end
		else
			local line = report and L.CHRONICLE_NOTE_LINE:format(entry.v or "?") or Chronicle.Line(entry)
			if line then
				FlushBatch()
				FlushReport()
				previousKind = nil
				local html, lines = Escape(line), 1
				if entry.k == "note" then
					local breaks
					html, breaks = html:gsub("|", "||"):gsub("\n", "<br/>")
					lines = lines + breaks
				end
				Paragraph(stamp, html, lines)
			end
		end
	end
	FlushBatch()
	FlushReport()
	Finish()
	return pages
end

-- The left page of the last spread (pages 1–2, 3–4, …).
function Chronicle.LastSpread(count)
	if count <= 1 then
		return 1
	end
	return count % 2 == 1 and count or count - 1
end

---------------------------------------------------------------------------
-- Today's note
---------------------------------------------------------------------------
local BOOK_KEY = "chronicle"

local function FindNote(entries, day)
	for index = #entries, 1, -1 do
		local entry = entries[index]
		if entry.k == "note" and Day(entry.t or 0) == day then
			return entry, index
		end
	end
end

local function SaveNote(value, day)
	if not Chronicle.db.enabled then
		return false
	end
	local now = time()
	if Day(now) ~= day then
		return false, L.CHRONICLE_NOTE_DAY_CHANGED
	end
	local text = strtrim(value:gsub("\r\n?", "\n"):gsub("[%z\001-\008\011-\031\127]", ""):gsub("\t", " "))
	if Letters(text) > NOTE_LETTERS then
		return false, L.CHRONICLE_NOTE_TOO_LONG:format(NOTE_LETTERS)
	end
	local entries = Chronicle.Store().entries
	local note, index = FindNote(entries, day)
	if text == "" then
		if index then table.remove(entries, index) end
	elseif note then
		note.v = text
	else
		Chronicle.Add("note", text, nil, now)
	end
	return true
end

local editor

local function CloseNoteEditor()
	if editor then
		editor:Hide()
		editor.Box:ClearFocus()
		editor.Box:SetText("")
	end
end

local function CreateNoteEditor(parent)
	local panel = CreateFrame("Frame", "ForeverPlusChronicleNoteEditor", parent, "DefaultPanelTemplate")
	panel:Hide()
	panel:SetSize(370, 199)
	panel:SetPoint("CENTER")
	panel:SetFrameStrata("DIALOG")
	panel:EnableMouse(true)
	local input = CreateFrame("ScrollFrame", nil, panel, "ForeverPlusChronicleNoteInputTemplate")
	input:SetPoint("TOPLEFT", 22, -43)
	local box = input.EditBox
	panel.Box = box
	box:SetMaxLetters(NOTE_LETTERS)
	local close = ns.Measured("Chronicle: cancel note", CloseNoteEditor)
	box:SetScript("OnEscapePressed", close)
	local status = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	status:SetPoint("TOPLEFT", 22, -138)
	status:SetPoint("TOPRIGHT", -22, -138)
	status:SetJustifyH("LEFT")
	panel.Status = status

	local save = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	save:SetSize(116, 23)
	save:SetPoint("BOTTOMRIGHT", -16, 12)
	save:SetText(SAVE)
	save:SetScript("OnClick", ns.Measured("Chronicle: save note", function()
		local saved, message = SaveNote(box:GetText(), panel.day)
		if saved then
			Chronicle.Open()
		elseif message then
			status:SetText(message)
		end
	end))
	local cancel = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	cancel:SetSize(116, 23)
	cancel:SetPoint("RIGHT", save, "LEFT", -8, 0)
	cancel:SetText(CANCEL)
	cancel:SetScript("OnClick", close)
	return panel
end

local function EditNote(parent)
	if not Chronicle.db.enabled then return end
	editor = editor or CreateNoteEditor(parent)
	if editor:IsShown() then
		editor.Box:SetFocus()
		return
	end
	local now = time()
	editor.day = Day(now)
	local note = FindNote(Chronicle.Store().entries, editor.day)
	editor:SetTitle(L.CHRONICLE_NOTE_TITLE:format(date(L.CHRONICLE_DATE, now)))
	editor.Status:SetText(note and L.CHRONICLE_NOTE_CLEAR or "")
	editor.Box:SetText(note and note.v or "")
	editor:Show()
	editor.Box:SetFocus()
end

local function ReportEnabled()
	return Chronicle.db.rpDiary == true
end

function Chronicle.Open(keepOpen, forceChapterBook, targetPage)
	local readable = ns:GetModule("Readable")
	local store = Chronicle.Store()
	local report = ReportEnabled()
	local chapterMode = (forceChapterBook or Chronicle.db.chapterBook == true) and Chronicle.BuildChapterBook ~= nil
	local pages, meta
	if chapterMode then
		pages, meta = Chronicle.BuildChapterBook(store.entries, store.zoneVisits, report)
	else
		pages = Chronicle.Pages(store.entries, report)
		meta = { chapterMode = false }
	end
	if #pages == 0 then
		if not Chronicle.db.enabled and not readable.IsBookShown(BOOK_KEY) then
			ns.PrintAlways(L.CHRONICLE_EMPTY)
			return
		end
		pages[1] = "<html><body><p>" .. Escape(L.CHRONICLE_EMPTY) .. "</p></body></html>"
	end
	local first = Chronicle.LastSpread(#pages)
	if targetPage == "records" and meta and meta.recordsPage then
		first = meta.recordsPage % 2 == 1 and meta.recordsPage or meta.recordsPage - 1
	elseif type(targetPage) == "number" then
		local clamped = math.max(1, math.min(#pages, math.floor(targetPage)))
		first = clamped % 2 == 1 and clamped or clamped - 1
	end
	if keepOpen then
		readable.RefreshBook(BOOK_KEY, pages, first, report, meta)
		return
	end
	local name = Text(UnitName("player")) or ""
	readable.ShowBook({
		key = BOOK_KEY,
		title = L.CHRONICLE_BOOK_TITLE:format(name),
		pages = pages,
		first = first,
		report = report,
		meta = meta,
		action = Chronicle.db.enabled and { text = L.CHRONICLE_NOTE_BUTTON, run = EditNote } or nil,
		option = { text = L.CHRONICLE_RP_OPTION, alternateText = L.CHRONICLE_RP_LIST, toggle = function()
			ns.SetOption("Chronicle", "rpDiary", not ReportEnabled())
		end },
		onDraw = Chronicle.OnBookDraw,
		onHide = function()
			CloseNoteEditor()
			if Chronicle.OnBookHide then
				Chronicle.OnBookHide()
			end
		end,
	})
end

function Chronicle.OpenRecords()
	Chronicle.Open(false, true, "records")
end

function Chronicle.Command(msg)
	local arg = type(msg) == "string" and strtrim(msg:match("^%S+%s*(.*)$") or "") or ""
	if arg == "rekorde" or arg == "records" then
		Chronicle.OpenRecords()
	elseif arg == "erinnerung" or arg == "memory" then
		if Chronicle.PreviewMemory then
			Chronicle.PreviewMemory()
		end
	else
		Chronicle.Open()
	end
end

function Chronicle.Toggle()
	local readable = ns:GetModule("Readable")
	if readable.IsBookShown(BOOK_KEY) then
		readable.Hide()
		return
	end
	Chronicle.Open()
end

---------------------------------------------------------------------------
-- Moments of the journey
---------------------------------------------------------------------------
local lastZone

function Chronicle.SetLastZone(zoneName)
	lastZone = Text(zoneName)
end

-- The zone (or instance) the player is in; a first arrival is written down. The very first call of a character
-- opens the chronicle instead (the zone counts as seen).
function Chronicle.Arrive(_, event, isInitialLogin, isReloadingUi)
	local zone = Text(GetRealZoneText())
	-- On a flight the zones below are only flown over: the zone counts after the landing.
	if not zone or UnitOnTaxi("player") then
		return
	end
	local store = Chronicle.Store()
	local loginFlag = not ns.Secret(isInitialLogin) and isInitialLogin == true
	local reloadFlag = not ns.Secret(isReloadingUi) and isReloadingUi == true
	local isLoginOrReload = event == "PLAYER_ENTERING_WORLD" and (loginFlag or reloadFlag)
	local previousZone = lastZone
	lastZone = zone
	if #store.entries == 0 or (store.entries[1].k == "note" and not next(store.seen.zones)) then
		store.seen.zones[zone] = true
		store.zoneVisits[zone] = (store.zoneVisits[zone] or 0) + 1
		Chronicle.Add("start", nil, zone)
		return
	end
	local inInstance = IsInInstance()
	local firstArrival = Chronicle.AddFirst("zones", zone, inInstance and "instance" or "zone", zone, zone)
	if previousZone ~= zone then
		if isLoginOrReload then
			if not store.zoneVisits[zone] then
				store.zoneVisits[zone] = 1
			end
		else
			store.zoneVisits[zone] = (store.zoneVisits[zone] or 0) + 1
			if not firstArrival and previousZone ~= nil and Chronicle.OnZoneReturn then
				Chronicle.OnZoneReturn(zone)
			end
		end
	end
end

-- PLAYER_CONTROL_GAINED: after a landing the zone of arrival; the game may still report "on taxi" for a moment.
local LANDING_TRIES, LANDING_STEP = 10, 0.5
function Chronicle.Landed(tries)
	if not Chronicle.db.enabled then return end
	tries = tries or 0
	if UnitOnTaxi("player") then
		if tries < LANDING_TRIES then
			ns.After("Chronicle: landing", LANDING_STEP, function()
				Chronicle.Landed(tries + 1)
			end)
		end
		return
	end
	Chronicle.Arrive()
end

function Chronicle.LevelUp(_, _, level)
	level = ns.Number(level)
	if level then
		Chronicle.Add("level", level)
	end
end

-- Both events report the same encounter ID. Keep the short duplicate window across reloads
-- using the victory entry itself, so there is no separate history to grow or migrate.
local BOSS_DUPLICATE_SECONDS = 10
function Chronicle.BossKilled(id, name)
	id, name = ns.Number(id), Text(name)
	if not id or not name then return end
	local entries, now = Chronicle.Store().entries, time()
	for index = #entries, 1, -1 do
		local entry = entries[index]
		local age = now - (entry.t or 0)
		if age > BOSS_DUPLICATE_SECONDS then break end
		if age >= 0 and entry.k == "boss" and entry.id == id then return end
	end
	Chronicle.Add("boss", name, nil, now).id = id
end

local lootPatterns = {} -- format of the game -> compiled pattern
-- The item link of the player's own loot in a loot message, or nil.
function Chronicle.OwnLootLink(text)
	if not Text(text) then
		return nil
	end
	for _, format in ipairs({ LOOT_ITEM_SELF_MULTIPLE, LOOT_ITEM_SELF, LOOT_ITEM_PUSHED_SELF_MULTIPLE, LOOT_ITEM_PUSHED_SELF }) do
		if Text(format) then
			local compiled = lootPatterns[format] or ns.FormatToPattern(format, true)
			lootPatterns[format] = compiled
			local captures = { text:match(compiled.pattern) }
			for index, value in ipairs(captures) do
				if compiled.order[index] == 1 and value:find("|Hitem:", 1, true) then
					return value
				end
			end
		end
	end
	return nil
end

function Chronicle.Loot(_, _, text)
	local link = Chronicle.OwnLootLink(text)
	local quality = link and ns.Number(C_Item.GetItemQualityByID(link))
	if quality and quality >= Enum.ItemQuality.Epic then
		Chronicle.Add("loot", link)
	end
end

function Chronicle.Died()
	local killer = Chronicle.DetectKiller and Chronicle.DetectKiller() or nil
	local entry = Chronicle.Add("death")
	if killer then
		entry.by = killer
	end
end

-- TakeTaxiNode: the first flight of this character to a flight point.
function Chronicle.TakeTaxi(index)
	local destination = Text(TaxiNodeName(index))
	if destination then
		Chronicle.AddFirst("flights", destination, "flight", destination)
	end
end

-- ITEM_TEXT_READY: the first page of a book, letter or plaque read for the first time.
function Chronicle.Read()
	if ns.Number(ItemTextGetPage()) ~= 1 then
		return
	end
	local title = Text(ItemTextGetItem())
	if title then
		Chronicle.AddFirst("books", title, "book", title)
	end
end

---------------------------------------------------------------------------
-- Calendar right-click
---------------------------------------------------------------------------
local calendarButton, calendarHooked, calendarHovered

local AppendCalendarTooltip = ns.Measured("Chronicle: calendar tooltip", function(self)
	if calendarButton and calendarButton:IsShown() and GameTooltip:IsOwned(self) then
		GameTooltip:AddLine(L.CHRONICLE_CALENDAR_HINT)
		GameTooltip:Show()
	end
end)

local function UpdateCalendarButton()
	local target = GameTimeFrame
	local enabled = Chronicle.db.enabled and Chronicle.db.calendarClick
	if enabled and type(target) == "table" and type(target.HookScript) == "function" and not calendarButton then
		-- GameTimeFrame handles any mouse button in OnClick. Give right clicks their own hit area
		-- without altering Blizzard's scripts or mouse registration.
		calendarButton = CreateFrame("Button", "ForeverPlusChronicleCalendarButton", target)
		calendarButton:SetAllPoints()
		calendarButton:SetFrameLevel(ns.Number(target:GetFrameLevel(), 0) + 1)
		calendarButton:RegisterForClicks("RightButtonUp")
		calendarButton:SetPassThroughButtons("LeftButton", "MiddleButton", "Button4", "Button5")
		calendarButton:SetMouseClickEnabled(true)
		calendarButton:SetMouseMotionEnabled(false)
		calendarButton:SetScript("OnClick", ns.Measured("Chronicle: calendar click", function()
			GameTooltip:Hide()
			Chronicle.Toggle()
		end))
		if not calendarHooked then
			calendarHooked = true
			target:HookScript("OnEnter", ns.Measured("Chronicle: calendar enter", function()
				calendarHovered = true
			end))
			target:HookScript("OnLeave", ns.Measured("Chronicle: calendar leave", function()
				calendarHovered = false
			end))
			target:HookScript("OnHide", ns.Measured("Chronicle: calendar hide", function()
				calendarHovered = false
			end))
			local updateCalendar = ns.Measured("Chronicle: calendar tooltip", AppendCalendarTooltip)
			target:HookScript("OnUpdate", function(self)
				if calendarHovered then
					updateCalendar(self)
				end
			end)
		end
	end
	if calendarButton then
		calendarButton:SetShown(enabled)
	end
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
local taxiHooked = false

function Chronicle:Apply()
	local on = self.db.enabled
	self:ToggleEvent("PLAYER_ENTERING_WORLD", on, Chronicle.Arrive)
	self:ToggleEvent("ZONE_CHANGED_NEW_AREA", on, Chronicle.Arrive)
	self:ToggleEvent("PLAYER_CONTROL_GAINED", on, function()
		Chronicle.Landed()
	end)
	self:ToggleEvent("PLAYER_LEVEL_UP", on, Chronicle.LevelUp)
	-- success: 1 when the boss died (0 after a wipe); BOSS_KILL comes as well, the boss counts once.
	self:ToggleEvent("ENCOUNTER_END", on, function(_, _, id, name, _, _, success)
		if not ns.Secret(success) and success == 1 then
			Chronicle.BossKilled(id, name)
		end
	end)
	self:ToggleEvent("BOSS_KILL", on, function(_, _, id, name)
		Chronicle.BossKilled(id, name)
	end)
	self:ToggleEvent("CHAT_MSG_LOOT", on, Chronicle.Loot)
	self:ToggleEvent("PLAYER_DEAD", on, Chronicle.Died)
	self:ToggleEvent("ITEM_TEXT_READY", on, Chronicle.Read)
	if on and not taxiHooked then
		taxiHooked = true
		hooksecurefunc("TakeTaxiNode", ns.Measured("Chronicle: flight", function(index)
			if Chronicle.db.enabled then
				Chronicle.TakeTaxi(index)
			end
		end))
	end
	UpdateCalendarButton()
	if Chronicle.ApplyMemories then
		Chronicle.ApplyMemories(on)
	end
	if on then
		Chronicle.Arrive(nil, "PLAYER_ENTERING_WORLD", true, true)
	end
end

function Chronicle:OnInitialize()
	if Chronicle.InitTooltips then
		Chronicle.InitTooltips()
	end
end

function Chronicle:OnLogin()
	self:Apply()
	ns.OnAddOnLoaded("Blizzard_Minimap", UpdateCalendarButton)
end

function Chronicle:OnOptionChanged(key)
	local readable = ns:GetModule("Readable")
	if key == "rpDiary" or key == "chapterBook" then
		if readable.IsBookShown(BOOK_KEY) then
			Chronicle.Open(true)
		end
		return
	end
	if key == "zoneMemories" then
		if Chronicle.ApplyMemories then
			Chronicle.ApplyMemories(self.db.enabled)
		end
		return
	end
	if key == "tooltipInfo" or key == "tooltipShiftOnly" then
		if Chronicle.RefreshTooltips then
			Chronicle.RefreshTooltips()
		end
		return
	end
	self:Apply()
	if key == "enabled" and readable.IsBookShown(BOOK_KEY) then
		Chronicle.Open()
	end
end

Chronicle.options = {
	{ key = "enabled", type = "toggle", name = L.CHRONICLE_ENABLE, desc = L.CHRONICLE_ENABLE_DESC, new = true },
	{ key = "calendarClick", type = "toggle", name = L.CHRONICLE_CALENDAR, desc = L.CHRONICLE_CALENDAR_DESC, parent = "enabled", new = true },
	{ key = "chapterBook", type = "toggle", name = L.CHRONICLE_CHAPTER_BOOK, desc = L.CHRONICLE_CHAPTER_BOOK_DESC, parent = "enabled", new = true },
	{ key = "rpDiary", type = "toggle", name = L.CHRONICLE_RP_OPTION, desc = L.CHRONICLE_RP_DESC },
	{ key = "zoneMemories", type = "toggle", name = L.CHRONICLE_MEMORIES, desc = L.CHRONICLE_MEMORIES_DESC, parent = "enabled", new = true },
	{ key = "tooltipInfo", type = "toggle", name = L.CHRONICLE_TOOLTIP_INFO, desc = L.CHRONICLE_TOOLTIP_INFO_DESC, parent = "enabled", new = true },
	{ key = "tooltipShiftOnly", type = "toggle", name = L.CHRONICLE_TOOLTIP_SHIFT, desc = L.CHRONICLE_TOOLTIP_SHIFT_DESC, parent = "tooltipInfo", new = true },
	{ type = "button", name = L.CHRONICLE_OPEN, text = L.CHRONICLE_OPEN_BUTTON, func = function()
		Chronicle.Open()
	end },
}

P.BOOK_KEY = BOOK_KEY
P.Day = Day
P.Escape = Escape
P.FIRST_PAGE_LINES = FIRST_PAGE_LINES
P.HEADING_LINES = HEADING_LINES
P.PAGE_LINES = PAGE_LINES
P.Text = Text
