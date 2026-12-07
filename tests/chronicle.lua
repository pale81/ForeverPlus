-- Travel chronicle: automatic events, personal notes, pages and the open book.
local root, ns, uv = ...
local chronicle = ns:GetModule("Chronicle")
local readable = ns:GetModule("Readable")
local L = ns.L

local savedTaxi, onTaxi = UnitOnTaxi, false
UnitOnTaxi = function() return onTaxi end
local saved = { GetRealZoneText, GetSubZoneText, UnitLevel, IsInInstance, time, LOOT_ITEM_SELF, LOOT_ITEM_SELF_MULTIPLE,
	LOOT_ITEM_PUSHED_SELF, LOOT_ITEM_PUSHED_SELF_MULTIPLE, C_Item.GetItemQualityByID, TaxiNodeName, ItemTextGetPage,
	ItemTextGetItem, issecretvalue, UnitName, readable.ShowBook }
local savedCdb, savedEnabled = chronicle.cdb, chronicle.db.enabled
local zone, sub, level, instance, now = "Elwynn Forest", "", 5, false, 1700000000
local secret = {}
GetRealZoneText = function() return zone end
GetSubZoneText = function() return sub end
UnitLevel = function() return level end
IsInInstance = function() return instance end
time = function() return now end
issecretvalue = function(value) return value == secret end
UnitName = function() return "Helaku" end

chronicle.cdb = {} -- an older save without the fields
chronicle.db.enabled = true
local entries = chronicle.Store().entries
local function Last() return entries[#entries] end

local function Reload(store, options)
	local reloaded
	local freshNS = setmetatable({
		NewModule = function(_, _, spec)
			reloaded = spec
			reloaded.cdb, reloaded.db = store, options or { enabled = true }
			return reloaded
		end,
	}, { __index = ns })
	assert(loadfile(root .. "/Modules/Chronicle.lua"))("ForeverPlus", freshNS)
	return reloaded
end

-- Start, arrivals: the first call opens the chronicle, each zone and instance once.
chronicle.Arrive()
assert(#entries == 1 and Last().k == "start" and Last().z == "Elwynn Forest" and Last().l == 5, "the first call opens the chronicle")
chronicle.Arrive()
assert(#entries == 1, "the start zone counts as seen")
zone = "Westfall"
chronicle.Arrive()
assert(#entries == 2 and Last().k == "zone" and Last().v == "Westfall", "first arrival in a zone")
zone = "Elwynn Forest"
chronicle.Arrive()
zone = "Westfall"
chronicle.Arrive()
assert(#entries == 2, "known zones are not written again")
zone, instance = "The Deadmines", true
chronicle.Arrive()
assert(#entries == 3 and Last().k == "instance", "an instance is entered")
-- Zones flown over do not count; after the landing (the game may still say "on taxi") the zone of arrival does.
zone, instance, onTaxi = "Loch Modan", false, true
chronicle.Arrive()
assert(#entries == 3, "a zone flown over is no arrival")
local landed = 0
local savedAfter = ns.After
ns.After = function(_, _, fn) landed = landed + 1 if landed == 2 then onTaxi = false end fn() end
chronicle.Landed()
ns.After = savedAfter
assert(#entries == 4 and Last().v == "Loch Modan", "the zone of arrival after the landing")
onTaxi = true
ns.After = function() landed = landed + 1 end
landed = 0
chronicle.Landed(9)
assert(landed == 1, "landing checks stop after a few tries")
ns.After = savedAfter
onTaxi = false
table.remove(entries)
chronicle.Store().seen.zones["Loch Modan"] = nil
zone = secret
chronicle.Arrive()
zone = nil
chronicle.Arrive()
assert(#entries == 3, "no zone or a protected one: nothing")
zone, instance = "The Deadmines", true

-- Events through the dispatcher: level and boss victories (both signals, wipes and protected values).
local eventFrame = uv(ns.RegisterEvent, "eventFrame")
local function Fire(event, ...)
	eventFrame:GetScript("OnEvent")(eventFrame, event, ...)
end
chronicle:Apply()
local count = #entries
Fire("PLAYER_LEVEL_UP", 18)
assert(#entries == count + 1 and Last().k == "level" and Last().v == 18, "level reached")
Fire("ENCOUNTER_END", 7, "Edwin VanCleef", 1, 5, 0)
assert(#entries == count + 1, "a wipe is no victory")
Fire("ENCOUNTER_END", 7, "Edwin VanCleef", 1, 5, secret)
Fire("ENCOUNTER_END", 7, secret, 1, 5, 1)
Fire("BOSS_KILL", secret, "Edwin VanCleef")
assert(#entries == count + 1, "protected values are skipped")
local legacyBosses = { [7] = true }
chronicle.Store().seen.bosses = legacyBosses
Fire("ENCOUNTER_END", 7, "Edwin VanCleef", 1, 5, 1)
now = now + 2
Fire("BOSS_KILL", 7, "Edwin VanCleef")
assert(#entries == count + 2 and Last().k == "boss" and Last().z == "The Deadmines", "a boss counts once for both events")
Reload(chronicle.cdb).BossKilled(7, "Edwin VanCleef")
assert(#entries == count + 2, "duplicate detection survives a reload")
now = now + 86400
Fire("BOSS_KILL", 7, "Edwin VanCleef")
Fire("ENCOUNTER_END", 7, "Edwin VanCleef", 1, 5, 1)
assert(#entries == count + 3 and Last().t == now and Last().id == 7, "the same boss counts again the next day, in either event order")
assert(chronicle.Store().seen.bosses == legacyBosses and legacyBosses[7] == true, "legacy boss history is preserved")
Fire("BOSS_KILL", 8, "Another boss")
assert(#entries == count + 4 and Last().id == 8, "another boss counts within the duplicate window")
now = now + 11
Fire("BOSS_KILL", 7, "Edwin VanCleef")
assert(#entries == count + 5 and Last().id == 7, "another victory counts after the duplicate window")

-- Epic loot of the player only.
LOOT_ITEM_SELF, LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %s.", "You receive loot: %sx%d."
LOOT_ITEM_PUSHED_SELF, LOOT_ITEM_PUSHED_SELF_MULTIPLE = "You receive item: %s.", "You receive item: %sx%d."
local epic = "|cffa335ee|Hitem:2000::::::::18:::::::|h[Archlich's Staff]|h|r"
local rare = "|cff0070dd|Hitem:1000::::::::18:::::::|h[Cruel Barb]|h|r"
C_Item.GetItemQualityByID = function(link) return link == epic and 4 or 3 end
count = #entries
assert(chronicle.OwnLootLink("You receive loot: " .. epic .. ".") == epic, "own loot link")
assert(chronicle.OwnLootLink("You receive loot: " .. epic .. "x2.") == epic, "own loot of several")
assert(chronicle.OwnLootLink("Mugrim receives loot: " .. epic .. ".") == nil, "loot of others")
assert(chronicle.OwnLootLink(secret) == nil, "protected message")
Fire("CHAT_MSG_LOOT", "You receive loot: " .. rare .. ".")
assert(#entries == count, "rare loot is not written")
Fire("CHAT_MSG_LOOT", "You receive item: " .. epic .. ".")
assert(#entries == count + 1 and Last().k == "loot" and Last().v == epic, "epic loot is written")

-- Death with the subzone, first flights, first texts read.
zone, sub, instance = "Westfall", "Moonbrook", false
Fire("PLAYER_DEAD")
assert(Last().k == "death" and Last().z == "Moonbrook, Westfall", "death with its place")
count = #entries
TaxiNodeName = function(index) return index == 1 and "Sentinel Hill, Westfall" or secret end
chronicle.TakeTaxi(1)
chronicle.TakeTaxi(1)
chronicle.TakeTaxi(2)
assert(#entries == count + 1 and Last().k == "flight", "first flight to a place, once")
local page = 1
ItemTextGetPage = function() return page end
ItemTextGetItem = function() return "The <Green> Hills" end
Fire("ITEM_TEXT_READY")
page = 2
Fire("ITEM_TEXT_READY")
page = 1
Fire("ITEM_TEXT_READY")
assert(#entries == count + 2 and Last().k == "book", "a text read for the first time, once")

-- Off: nothing is written.
chronicle.db.enabled = false
chronicle:Apply()
count = #entries
Fire("PLAYER_LEVEL_UP", 19)
Fire("PLAYER_DEAD")
Fire("BOSS_KILL", 7, "Edwin VanCleef")
assert(#entries == count, "off: nothing written")
chronicle.db.enabled = true
chronicle:Apply()

-- Lines: time, then the text; places and values in the line.
local line = chronicle.Line({ t = now, k = "level", v = 12, z = "Westfall" })
assert(line == date(L.CHRONICLE_TIME, now) .. " · " .. L.CHRONICLE_LEVEL:format(12, "Westfall"), "level line: " .. line)
assert(chronicle.Line({ t = now, k = "death" }):find(L.CHRONICLE_SOMEWHERE, 1, true), "a death without a place")
assert(chronicle.Line({ t = now, k = "unknown" }) == nil, "unknown kinds are skipped")

-- Pages: day headings, room per page (the first carries the title), a day going on gets its heading again.
local many = {}
for index = 1, 30 do
	many[index] = { t = now + index * 60, k = "level", v = index, z = "Westfall" }
end
many[#many + 1] = { t = now + 2 * 86400, k = "book", v = "A <b> & c" }
local pages = chronicle.Pages(many)
local function Count(text, pattern)
	return select(2, text:gsub(pattern, ""))
end
assert(Count(pages[1], "<p>") == 7 and Count(pages[1], "<h3>") == 1, "first page: heading and 7 entries (" .. pages[1] .. ")")
assert(Count(pages[2], "<p>") == 10 and Count(pages[2], "<h3>") == 1, "later page: the day's heading again and 10 entries")
local total = 0
for _, text in ipairs(pages) do
	assert(text:find("^<html><body>") and text:find("</body></html>$"), "each page is HTML")
	total = total + Count(text, "<p>")
end
assert(total == 31, "every entry is on a page")
assert(pages[#pages]:find("A &lt;b&gt; &amp; c", 1, true), "text is escaped")
assert(#chronicle.Pages({}) == 0, "no entries: no pages")
-- A new day below entries has room above its heading; a heading at the top of a page has none.
local days = chronicle.Pages({
	{ t = now, k = "level", v = 1, z = "A" },
	{ t = now + 86400, k = "level", v = 2, z = "B" },
})
assert(#days == 1 and Count(days[1], "<h3><br/>") == 1 and days[1]:find("^<html><body><h3>%d"), "room above a new day only")
local full = {}
for index = 1, 5 do
	full[index] = { t = now + index * 60, k = "level", v = index, z = "A" }
end
full[6] = { t = now + 86400, k = "level", v = 6, z = "B" } -- 2 + 5 + room 1 + heading 2 + entry 1 = 11 > 9
local split = chronicle.Pages(full)
assert(#split == 2 and Count(split[1], "<p>") == 5 and split[2]:find("^<html><body><h3>%d"), "the room counts on the page")
assert(chronicle.LastSpread(1) == 1 and chronicle.LastSpread(2) == 1 and chronicle.LastSpread(3) == 3
	and chronicle.LastSpread(4) == 3, "the last spread opens")

-- First-person prose combines events without crossing a day, page or personal note.
;(function()
	local stamp = saved[5]({ year = 2025, month = 3, day = 5, hour = 12 })
	local nextDay = stamp + 86400
	local story = {
		{ t = stamp, k = "start", l = 5, z = "Elwynn" },
		{ t = stamp, k = "zone", v = "Westfall" },
		{ t = stamp, k = "level", v = 12, z = "Westfall" },
		{ t = stamp, k = "note", v = "Grüße & <Freunde>\nWeiter |cffff0000nach Westen|r" },
		{ t = stamp, k = "instance", v = "Deadmines" },
		{ t = stamp, k = "boss", v = "Edwin VanCleef", z = "Deadmines" },
		{ t = stamp, k = "loot", v = epic, z = "Deadmines" },
		{ t = stamp, k = "death" },
		{ t = nextDay, k = "flight", v = "Sentinel Hill" },
		{ t = nextDay, k = "unknown", v = "Unexpected event" },
		{ t = nextDay, k = "book", v = "The Green Hills" },
	}
	local list = table.concat(chronicle.Pages(story))
	local book = chronicle.Pages(story, true)
	local prose = table.concat(book)
	local beginning = L.CHRONICLE_RP_START:format(5, L.CHRONICLE_RP_PLACE:format("Elwynn"))
		.. " " .. L.CHRONICLE_RP_ZONE:format("Westfall") .. " " .. L.CHRONICLE_RP_LEVEL:format(12, L.CHRONICLE_RP_THERE)
	local note = L.CHRONICLE_NOTE_LINE:format("Grüße &amp; &lt;Freunde&gt;<br/>Weiter ||cffff0000nach Westen||r")
	local dungeon = L.CHRONICLE_RP_INSTANCE:format("Deadmines")
		.. " " .. L.CHRONICLE_RP_BOSS:format("Edwin VanCleef", L.CHRONICLE_RP_THERE) .. " " .. L.CHRONICLE_RP_LOOT:format(epic)
	local followingDay = L.CHRONICLE_RP_FLIGHT:format("Sentinel Hill")
		.. " " .. L.CHRONICLE_RP_BOOK_ON_THE_WAY:format("The Green Hills")
	local position = prose:find("<p>" .. beginning .. "</p>", 1, true)
	local interlude = prose:find("<p>" .. note .. "</p>", 1, true)
	local continued = prose:find("<p>" .. dungeon .. "</p>", 1, true)
	local lost = prose:find("<p>" .. L.CHRONICLE_RP_DEATH:format(L.CHRONICLE_RP_SOMEWHERE) .. "</p>", 1, true)
	local nextReport = prose:find("<p>" .. followingDay .. "</p>", 1, true)
	assert(position and interlude and continued and lost and nextReport
		and position < interlude and interlude < continued and continued < lost and lost < nextReport, "prose follows events and notes in order")
	assert(list:find(date(L.CHRONICLE_TIME, stamp) .. " · ", 1, true)
		and not prose:find(date(L.CHRONICLE_TIME, stamp) .. " · ", 1, true), "only the list shows individual times")
	assert(not prose:find("Unexpected event", 1, true) and #book > 1, "long reports paginate and unknown events are skipped")
	assert(book[2]:find("<h3>" .. date(L.CHRONICLE_DATE, stamp) .. "</h3>", 1, true)
		and prose:find(date(L.CHRONICLE_DATE, nextDay), 1, true), "a report repeats the date on a continuation page")
	assert(chronicle.Pages({ story[4] }, true)[1]:find("<p>" .. note .. "</p>", 1, true), "notes can stand alone as a day's report")
	assert(#chronicle.Pages({}, true) == 0 and table.concat(chronicle.Pages(story, false)) == list, "rendering is reversible")

	-- The reported sequence of three flights with a reading in between.
	local route = {
		{ t = stamp, k = "flight", v = "Auberdine, Dunkelküste" },
		{ t = stamp, k = "book", v = "Lorgalis-Manuskript" },
		{ t = stamp, k = "flight", v = "Seenhain, Rotkammgebirge" },
		{ t = stamp, k = "flight", v = "Dunkelhain, Dämmerwald" },
	}
	local account = L.CHRONICLE_RP_FLIGHT:format("Auberdine (Dunkelküste)") .. " "
		.. L.CHRONICLE_RP_BOOK_ON_THE_WAY:format("Lorgalis-Manuskript") .. " "
		.. L.CHRONICLE_RP_FLIGHT_ROUTE_LATER:format("Seenhain (Rotkammgebirge)", "Dunkelhain (Dämmerwald)")
	assert(chronicle.Pages(route, true)[1]:find("<p>" .. account .. "</p>", 1, true),
		"the manuscript remains between the outbound flight and the rest of the itinerary")
	assert(Count(table.concat(chronicle.Pages(route)), "<p>") == 4, "the event list still contains each flight separately")
	local stretch = {}
	for index = 1, 5 do
		stretch[index] = { t = stamp, k = "flight", v = "Port " .. index }
	end
	local stops = "Port 1, Port 2, " .. L.CHRONICLE_RP_AND:format("Port 3", "Port 4")
	local itinerary = L.CHRONICLE_RP_FLIGHT_ROUTE:format(stops, "Port 5")
	assert(chronicle.Pages(stretch, true)[1]:find("<p>" .. itinerary .. "</p>", 1, true), "five flights become one sentence")

	local repeating = {
		{ t = stamp, k = "death", z = "Westfall" },
		{ t = stamp, k = "death", z = "Westfall" },
		{ t = stamp, k = "death", z = "Duskwood" },
		{ t = stamp, k = "loot", v = epic },
		{ t = stamp, k = "loot", v = rare },
	}
	local repeatText = table.concat(chronicle.Pages(repeating, true))
	assert(repeatText:find(L.CHRONICLE_RP_DEATHS:format(L.CHRONICLE_RP_PLACE:format("Westfall"), 2), 1, true)
		and repeatText:find(L.CHRONICLE_RP_DEATH:format(L.CHRONICLE_RP_PLACE:format("Duskwood")), 1, true)
		and repeatText:find(L.CHRONICLE_RP_LOOT_GROUP:format(L.CHRONICLE_RP_AND:format(epic, rare)), 1, true),
		"losses are counted per place and loot keeps its links within a shared sentence")
end)()

-- The oldest entries go when the chronicle is full.
local savedMax = chronicle.MAX_ENTRIES
chronicle.MAX_ENTRIES = 3
for index = 1, 5 do
	chronicle.Add("level", 30 + index)
end
assert(#entries == 3 and entries[1].v == 33 and Last().v == 35, "only the newest entries stay")
chronicle.MAX_ENTRIES = savedMax

-- Open: the book with the title, the last spread; /fp chronik routes here.
local shown
readable.ShowBook = function(book) shown = book end
SlashCmdList.FOREVERPLUS("chronik")
assert(shown and shown.title == L.CHRONICLE_BOOK_TITLE:format("Helaku") and #shown.pages >= 1
	and shown.first == chronicle.LastSpread(#shown.pages), "the chronicle opens as a book")
shown = nil
SlashCmdList.FOREVERPLUS("chronicle")
assert(shown, "/fp chronicle")
readable.ShowBook = saved[16]

-- Own pages in the reader: turning by spreads, closing.
readable.ShowBook({ title = "T", pages = { "<html><body><p>1</p></body></html>", "2", "3" }, first = 1 })
local view = _G.ForeverPlusReadable
assert(view and view:IsShown() and readable.IsBookShown(), "the book is shown")
assert(readable.CanTurn(true) and not readable.CanTurn(false), "first spread: only forward")
readable.Turn(true)
assert(not readable.CanTurn(true) and readable.CanTurn(false), "last spread: only back")
readable.Turn(false)
assert(readable.CanTurn(true), "back on the first spread")
readable.Close()
assert(not view:IsShown() and not readable.IsBookShown() and not readable.CanTurn(true), "closed: no own pages left")
readable.ShowBook({ title = "T", pages = { "1", "2", "3" }, first = 3 })
view:Hide() -- Esc (special frame); the harness does not run OnHide itself
view:GetScript("OnHide")(view)
assert(not readable.IsBookShown() and not readable.CanTurn(false), "hidden by Esc: the own pages are gone")

-- A pending text resize must not restore a page after saving or deleting a note redraws the book.
;(function()
	local previousAfter = ns.After
	local resize = {}
	ns.After = function(label, _, fn)
		if label == "Readable: SetPageText (timer)" then resize[#resize + 1] = fn end
	end
	local text = view.Pages[1].Text
	local setText, getHeight = rawget(text, "SetText"), rawget(text, "GetContentHeight")
	text.SetText = function(self, html) self.displayedText = html end
	text.GetContentHeight = function() return 1000 end
	readable.ShowBook({ title = "Old", pages = { "Previous text" }, first = 1 })
	readable.ShowBook({ title = "New", pages = { "Current text" }, first = 1 })
	assert(#resize == 2, "each draw queues a text resize")
	resize[1]()
	assert(text.displayedText == readable.AsHTML("Current text"), "a resize from the old page cannot restore its text")
	resize[2]()
	assert(text.displayedText == readable.AsHTML("Current text"), "the current resize keeps the current text")
	text.SetText, text.GetContentHeight, text.displayedText = setText, getHeight, nil
	ns.After = previousAfter
	readable.Hide()
end)()

-- Personal notes through the book's controls, with the native input template mocked.
;(function()
	local previousStore, previousTime, previousCreate, previousZone = chronicle.cdb, now, CreateFrame, zone
	local notesStore = {}
	chronicle.cdb = notesStore
	local save, cancel
	local function TrackText(widget)
		widget.SetText = function(self, value) self.text = value end
	end
	CreateFrame = function(kind, name, parent, template)
		local frame = previousCreate(kind, name, parent, template)
		if name == "ForeverPlusChronicleNoteEditor" then
			assert(parent == view and template == "DefaultPanelTemplate", "the editor is a native panel in the book")
			local createLabel = frame.CreateFontString
			frame.CreateFontString = function(self, ...)
				local label = createLabel(self, ...)
				TrackText(label)
				return label
			end
			frame.SetTitle = function(self, title) self.title = title end
		elseif template == "ForeverPlusChronicleNoteInputTemplate" then
			frame.EditBox = previousCreate("EditBox")
			local box = frame.EditBox
			TrackText(box)
			box.GetText = function(self) return self.text end
			box.SetMaxLetters = function(self, value) self.maxLetters = value end
			box.SetFocus = function(self) self.focused = true end
			box.ClearFocus = function(self) self.focused = false end
		elseif kind == "Button" and parent and parent == rawget(_G, "ForeverPlusChronicleNoteEditor") then
			if save then cancel = frame else save = frame end
		end
		return frame
	end

	local function Click(button) button:GetScript("OnClick")(button) end
	local action, bookOption = view.BookAction, view.BookOption
	TrackText(action.Text)
	TrackText(bookOption.Text)
	local function TrackAnchor(button)
		button.SetPoint = function(self, _, _, _, x, y) self.footerX, self.footerY = x, y end
	end
	TrackAnchor(action)
	TrackAnchor(bookOption)
	local body = view.Pages[1].Text
	local setFont, setSpacing, setColor = rawget(body, "SetFontObject"), rawget(body, "SetSpacing"), rawget(body, "SetTextColor")
	body.SetFontObject = function(self, tag, font) if tag == "P" then self.bodyFont = font end end
	body.SetSpacing = function(self, tag, value) if tag == "P" then self.bodySpacing = value end end
	body.SetTextColor = function(self, tag, r) if tag == "P" then self.bodyRed = r end end
	local fontObject, plainFont = ns.FontObject, ns.PlainFont
	local function Font(size)
		return { GetFont = function() return "Fonts\\FRIZQT__.TTF", size, "" end }
	end
	local listFont, reportFont = Font(15), Font(20)
	ns.FontObject = function(size, flags)
		if size == 20 and flags == "" then return reportFont end
		return fontObject(size, flags)
	end
	ns.PlainFont = function(name)
		return name == "QuestFont_Large" and listFont or plainFont(name)
	end
	chronicle.Open()
	local entries = notesStore.entries
	assert(#entries == 0 and readable.IsBookShown("chronicle") and view.BookAction:IsShown(), "an empty chronicle can open a note")
	assert(chronicle.db.rpDiary == false and bookOption:IsShown(), "the in-book RP option is available and defaults off")
	assert(action.Text.text == L.CHRONICLE_NOTE_BUTTON and bookOption.Text.text == L.CHRONICLE_RP_OPTION
		and action.footerX < -200 and bookOption.footerX > 200 and action.footerY == bookOption.footerY,
		"ink actions appear on separate pages, off the fold")
	assert(body.bodyFont == listFont and body.bodySpacing == 3, "the event list keeps its original text style")
	Click(view.BookAction)
	local editor = _G.ForeverPlusChronicleNoteEditor
	local box = editor.Box
	assert(editor:IsShown() and box.focused and box.maxLetters == 240
		and editor.title == L.CHRONICLE_NOTE_TITLE:format(date(L.CHRONICLE_DATE, now)), "the editor opens for today")
	box:SetText(" \r\n\t ")
	Click(save)
	assert(#entries == 0 and not editor:IsShown() and not box.focused, "a blank note creates no entry")
	Click(view.BookAction)
	chronicle.db.enabled = false
	chronicle:OnOptionChanged("enabled")
	assert(readable.IsBookShown("chronicle") and not view.BookAction:IsShown()
		and not editor:IsShown() and not box.focused and #entries == 0,
		"disabling an empty chronicle also closes its editor")
	chronicle.db.enabled = true
	zone = nil -- the first arrival has not reported a zone yet
	chronicle:OnOptionChanged("enabled")
	zone = previousZone

	Click(view.BookAction)
	box:SetText("  Grüße <A> & |cffff0000B|r\r\nZweite Zeile  ")
	Click(save)
	local note = entries[1]
	assert(#entries == 1 and note.k == "note" and note.t == now
		and note.v == "Grüße <A> & |cffff0000B|r\nZweite Zeile", "a note works on a day without events")
	local html = chronicle.Pages(entries)[1]
	assert(html:find(date(L.CHRONICLE_DATE, now), 1, true)
		and html:find("Grüße &lt;A&gt; &amp; ||cffff0000B||r<br/>Zweite Zeile", 1, true), "notes preserve Unicode and breaks as literal book text")
	chronicle.Arrive()
	assert(entries[2].k == "start", "a note before the first arrival keeps the introductory event")

	now = now + 86400
	chronicle.Add("level", 20)
	now = now + 60
	Click(view.BookAction)
	assert(box:GetText() == "", "the next day starts with an empty note")
	box:SetText("Zwischen den Ereignissen")
	Click(save)
	local today = entries[4]
	now = now + 60
	chronicle.Add("level", 21)
	local reload = Reload(notesStore)
	reload.Open()
	assert(table.concat(reload.Pages(reload.Store().entries)):find(today.v, 1, true), "a fresh module renders the saved note")
	chronicle.Open()
	Click(view.BookAction)
	assert(box:GetText() == today.v and #entries == 5, "reopening the editor loads the saved note")
	box:SetText("Überarbeitete Notiz")
	Click(bookOption)
	local currentBook = uv(readable.DrawBook, "customView")
	assert(chronicle.db.rpDiary and bookOption.Text.text == L.CHRONICLE_RP_LIST
		and table.concat(currentBook.pages) == table.concat(chronicle.Pages(entries, true)), "the book label switches to the report")
	assert(body.bodyFont == reportFont and body.bodySpacing == 6 and body.bodyRed < 0.2, "prose uses larger plain type and dark ink")
	assert(editor:IsShown() and box.focused and box:GetText() == "Überarbeitete Notiz" and #entries == 5,
		"switching the view preserves the note draft without recording an event")
	ns.SetOption("Chronicle", "rpDiary", false)
	assert(bookOption.Text.text == L.CHRONICLE_RP_OPTION and body.bodyFont == listFont
		and table.concat(currentBook.pages) == table.concat(chronicle.Pages(entries)),
		"switching the setting restores the chronicle layout")
	Click(save)
	local all = table.concat(chronicle.Pages(entries))
	local before = all:find(L.CHRONICLE_LEVEL:format(20, chronicle.Place()), 1, true)
	local edited = all:find("Überarbeitete Notiz", 1, true)
	local after = all:find(L.CHRONICLE_LEVEL:format(21, chronicle.Place()), 1, true)
	assert(#entries == 5 and entries[4] == today and today.t == now - 60
		and before < edited and edited < after, "editing preserves the time and position between events")

	Click(view.BookAction)
	local long = ("ä"):rep(240)
	box:SetText(long .. "é")
	Click(save)
	assert(editor:IsShown() and today.v == "Überarbeitete Notiz"
		and editor.Status.text == L.CHRONICLE_NOTE_TOO_LONG:format(240), "an overlong value is rejected without replacing the saved note")
	box:SetText(long)
	Click(save)
	assert(today.v == long and not editor:IsShown(), "240 multibyte characters are saved intact")
	Click(view.BookAction)
	box:SetText("Entwurf")
	Click(cancel)
	assert(today.v == long and not editor:IsShown() and not box.focused, "cancel discards only the draft")
	Click(view.BookAction)
	box:SetText("Entwurf")
	box:GetScript("OnEscapePressed")(box)
	assert(today.v == long and not editor:IsShown() and readable.IsBookShown("chronicle"), "Esc in the editor cancels only the note")

	Click(view.BookAction)
	chronicle.db.enabled = false
	chronicle:OnOptionChanged("enabled")
	assert(readable.IsBookShown("chronicle") and not view.BookAction:IsShown() and not editor:IsShown()
		and not box.focused and today.v == long, "disabling the chronicle closes the editor and leaves the book readable")
	Click(bookOption)
	assert(chronicle.db.rpDiary and bookOption.Text.text == L.CHRONICLE_RP_LIST and not view.BookAction:IsShown(),
		"RP is available while recording is off")
	local reopened = Reload(notesStore, { enabled = false, rpDiary = chronicle.db.rpDiary })
	reopened.Open()
	assert(bookOption.Text.text == L.CHRONICLE_RP_LIST
		and table.concat(uv(readable.DrawBook, "customView").pages) == table.concat(chronicle.Pages(entries, true)),
		"the persisted view is used when a fresh module opens the book")
	ns.SetOption("Chronicle", "rpDiary", false)
	chronicle.db.enabled = true
	chronicle:OnOptionChanged("enabled")
	Click(view.BookAction)
	box:SetText("")
	Click(save)
	assert(#entries == 4 and entries[4].k == "level" and entries[1] == note, "saving empty removes only today's note")

	Click(view.BookAction)
	box:SetText("Über Mitternacht")
	now = now + 86400
	Click(save)
	assert(#entries == 4 and editor:IsShown() and box:GetText() == "Über Mitternacht"
		and editor.Status.text == L.CHRONICLE_NOTE_DAY_CHANGED, "a stale editor does not overwrite another day's note")
	view:Hide()
	view:GetScript("OnHide")(view)
	assert(not editor:IsShown() and not box.focused and box:GetText() == "", "closing the book clears the note draft")

	local otherStore = {}
	chronicle.cdb, now = otherStore, note.t
	chronicle.Open()
	Click(view.BookAction)
	assert(box:GetText() == "", "another character cannot see the first character's note")
	box:SetText("Ein anderer Charakter")
	Click(save)
	assert(otherStore.entries[1].v == "Ein anderer Charakter" and entries[1] == note, "chars save to separate tables")
	local limit = chronicle.MAX_ENTRIES
	chronicle.MAX_ENTRIES = 1
	chronicle.Add("death")
	assert(#otherStore.entries == 1 and otherStore.entries[1].k == "death", "notes count towards the existing entry limit")
	chronicle.MAX_ENTRIES = limit

	readable.ShowBook({ title = "Other book", pages = { "Page" }, first = 1 })
	assert(not view.BookAction:IsShown() and not view.BookOption:IsShown() and not editor:IsShown(), "other books do not get the chronicle controls")
	readable.Hide()
	body.SetFontObject, body.SetSpacing, body.SetTextColor = setFont, setSpacing, setColor
	ns.FontObject, ns.PlainFont = fontObject, plainFont
	chronicle.cdb, now, CreateFrame = previousStore, previousTime, previousCreate
end)()

-- Calendar right-click: own overlay button, toggles the chronicle, appends tooltip hint only while hovered.
;(function()
	local savedCalendar = rawget(_G, "GameTimeFrame")
	local savedCalendarClick = chronicle.db.calendarClick
	local savedTooltip = {
		IsOwned = rawget(GameTooltip, "IsOwned"),
		AddLine = rawget(GameTooltip, "AddLine"),
		Show = rawget(GameTooltip, "Show"),
		Hide = rawget(GameTooltip, "Hide"),
	}
	local savedCreateFrame = CreateFrame
	local calls = {}
	CreateFrame = function(kind, name, parent, template)
		local frame = savedCreateFrame(kind, name, parent, template)
		if name == "ForeverPlusChronicleCalendarButton" then
			frame.RegisterForClicks = function(_, ...) calls.clicks = { ... } end
			frame.SetPassThroughButtons = function(_, ...) calls.passThrough = { ... } end
			frame.SetMouseClickEnabled = function(_, value) calls.mouseClick = value end
			frame.SetMouseMotionEnabled = function(_, value) calls.mouseMotion = value end
		end
		return frame
	end

	local calendar = savedCreateFrame("Button", "GameTimeFrame", MinimapCluster)
	local owned, lines, tipShown, tipHidden = false, {}, 0, 0
	GameTooltip.IsOwned = function(_, owner) return owned and owner == calendar end
	GameTooltip.AddLine = function(_, text) lines[#lines + 1] = text end
	GameTooltip.Show = function() tipShown = tipShown + 1 end
	GameTooltip.Hide = function() tipHidden = tipHidden + 1 end

	assert(chronicle.db.calendarClick == true, "calendar right-click defaults on")
	chronicle.db.enabled = true
	chronicle:Apply()
	local overlay = _G.ForeverPlusChronicleCalendarButton
	assert(overlay and overlay:IsShown(), "calendar right-click overlay created and shown")
	assert(calls.clicks and calls.clicks[1] == "RightButtonUp" and #calls.clicks == 1, "overlay handles only right clicks")
	assert(calls.passThrough and calls.passThrough[1] == "LeftButton", "left click passes through to calendar")
	assert(calls.mouseClick == true and calls.mouseMotion == false, "hover stays on calendar button")

	-- Right-click opens, second right-click closes.
	overlay:GetScript("OnClick")(overlay, "RightButton")
	assert(tipHidden == 1 and readable.IsBookShown() and view:IsShown(), "calendar right-click opens chronicle")
	overlay:GetScript("OnClick")(overlay, "RightButton")
	assert(tipHidden == 2 and not readable.IsBookShown() and not view:IsShown(), "second calendar right-click closes chronicle")

	-- Tooltip hint: only while hovered and owned by GameTimeFrame.
	owned = true
	calendar:GetScript("OnUpdate")(calendar, 0.016)
	assert(#lines == 0, "no tooltip hint before OnEnter")
	calendar:GetScript("OnEnter")(calendar)
	calendar:GetScript("OnUpdate")(calendar, 0.016)
	assert(#lines == 1 and lines[1] == L.CHRONICLE_CALENDAR_HINT and tipShown == 1, "tooltip hint appended while hovered")
	lines, owned = {}, false
	calendar:GetScript("OnUpdate")(calendar, 0.016)
	assert(#lines == 0, "no tooltip hint when tooltip has another owner")
	owned = true
	calendar:GetScript("OnLeave")(calendar)
	calendar:GetScript("OnUpdate")(calendar, 0.016)
	assert(#lines == 0, "no tooltip hint after OnLeave")
	calendar:GetScript("OnEnter")(calendar)
	calendar:GetScript("OnHide")(calendar)
	calendar:GetScript("OnUpdate")(calendar, 0.016)
	assert(#lines == 0, "no tooltip hint after OnHide")

	-- Disabling calendarClick or chronicle hides overlay and suppresses tooltip hint.
	chronicle.db.calendarClick = false
	chronicle:OnOptionChanged("calendarClick")
	assert(not overlay:IsShown(), "disabling calendarClick hides overlay")
	calendar:GetScript("OnEnter")(calendar)
	calendar:GetScript("OnUpdate")(calendar, 0.016)
	assert(#lines == 0, "disabled calendarClick adds no tooltip hint")
	calendar:GetScript("OnLeave")(calendar)

	chronicle.db.calendarClick = true
	chronicle.db.enabled = false
	chronicle:OnOptionChanged("enabled")
	assert(not overlay:IsShown(), "disabling chronicle hides overlay")
	chronicle.db.enabled = true
	chronicle:OnOptionChanged("enabled")
	assert(overlay:IsShown(), "re-enabling chronicle shows overlay again")

	CreateFrame = savedCreateFrame
	GameTooltip.IsOwned, GameTooltip.AddLine, GameTooltip.Show, GameTooltip.Hide =
		savedTooltip.IsOwned, savedTooltip.AddLine, savedTooltip.Show, savedTooltip.Hide
	_G.GameTimeFrame = savedCalendar
	chronicle.db.calendarClick = savedCalendarClick
end)()

chronicle.cdb, chronicle.db.enabled = savedCdb, savedEnabled
GetRealZoneText, GetSubZoneText, UnitLevel, IsInInstance, time, LOOT_ITEM_SELF, LOOT_ITEM_SELF_MULTIPLE,
	LOOT_ITEM_PUSHED_SELF, LOOT_ITEM_PUSHED_SELF_MULTIPLE, C_Item.GetItemQualityByID, TaxiNodeName, ItemTextGetPage,
	ItemTextGetItem, issecretvalue, UnitName = unpack(saved, 1, 15)
UnitOnTaxi = savedTaxi
chronicle:Apply()
print("travel chronicle OK")
