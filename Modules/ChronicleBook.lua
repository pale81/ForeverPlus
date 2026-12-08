-- Travel chronicle: optional chapter book view (level chapters 1–10, 11–20 …),
-- compact records page (deadliest enemy, favorite zone, first boss victories)
-- and in-book bookmark navigation + options menu on Readable's open book.
local _, ns = ...
local L = ns.L
local Chronicle = ns:GetModule("Chronicle")
local P = ns.ChroniclePrivate
local Escape, FIRST_PAGE_LINES, HEADING_LINES, PAGE_LINES, Text =
	P.Escape, P.FIRST_PAGE_LINES, P.HEADING_LINES, P.PAGE_LINES, P.Text

local CHAPTER_SPAN = 10
local MAX_RECORD_BOSSES = 5
local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X" }

local TAB_BG = { 0.89, 0.82, 0.67, 0.96 }
local TAB_ACTIVE_BG = { 0.96, 0.91, 0.78, 1 }
local TAB_HOVER_BG = { 0.94, 0.87, 0.72, 1 }
local TAB_BORDER = { 0.45, 0.28, 0.12, 0.9 }
local TAB_INK = { 0.30, 0.17, 0.06 }
local TAB_ACTIVE_INK = { 0.47, 0.17, 0.05 }

local function EntryLevel(entry, fallback)
	if entry.k == "level" then
		local reached = ns.Number(entry.v)
		if reached and reached > 0 then
			return reached
		end
	end
	local lvl = ns.Number(entry.l)
	if lvl and lvl > 0 then
		return lvl
	end
	return fallback or 1
end

local function RomanNumeral(index)
	return ROMAN[index] or tostring(index)
end

local function ShiftDetailsAllowed()
	if not Chronicle.db.tooltipShiftOnly then
		return true
	end
	return type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true
end

---------------------------------------------------------------------------
-- Level chapters (1–10, 11–20, …)
---------------------------------------------------------------------------
function Chronicle.GroupByChapters(entries)
	local byBracket, order = {}, {}
	local lastLevel = 1
	for _, entry in ipairs(entries or {}) do
		local lvl = EntryLevel(entry, lastLevel)
		lastLevel = lvl
		local bracket = math.floor((math.max(1, lvl) - 1) / CHAPTER_SPAN)
		local group = byBracket[bracket]
		if not group then
			local low = bracket * CHAPTER_SPAN + 1
			group = {
				bracket = bracket,
				low = low,
				high = low + CHAPTER_SPAN - 1,
				entries = {},
				counts = { level = 0, zone = 0, instance = 0, boss = 0, loot = 0, death = 0, flight = 0, book = 0, note = 0 },
			}
			byBracket[bracket] = group
			order[#order + 1] = group
		end
		group.entries[#group.entries + 1] = entry
		if group.counts[entry.k] ~= nil then
			group.counts[entry.k] = group.counts[entry.k] + 1
		end
	end
	table.sort(order, function(a, b)
		return a.bracket < b.bracket
	end)
	for index, group in ipairs(order) do
		group.index = index
		group.roman = RomanNumeral(index)
		group.label = ("%d–%d"):format(group.low, group.high)
		group.title = L.CHRONICLE_CHAPTER_HEADER:format(group.roman, group.low, group.high)
	end
	return order
end

---------------------------------------------------------------------------
-- Compact records summary
---------------------------------------------------------------------------
local function PickTopByCount(counts, latestStamp)
	local bestName, bestCount, bestStamp
	for name, count in pairs(counts) do
		local stamp = latestStamp and latestStamp[name] or 0
		if count > 0 and (not bestName or count > bestCount
			or (count == bestCount and stamp > bestStamp)
			or (count == bestCount and stamp == bestStamp and name < bestName)) then
			bestName, bestCount, bestStamp = name, count, stamp
		end
	end
	if bestName then
		return { name = bestName, count = bestCount }
	end
end

function Chronicle.ComputeRecords(entries, zoneVisits)
	local killerCounts, killerLast = {}, {}
	local deathZones, deathZoneLast = {}, {}
	local entryZones, entryZoneLast = {}, {}
	local seenZones, seenInstances, seenBosses = {}, {}, {}
	local firstBosses, firstEpic = {}, nil
	local maxLevel, totalBossKills = 0, 0
	local counts = { total = 0, zones = 0, instances = 0, deaths = 0, loot = 0, flights = 0, books = 0, notes = 0 }

	for _, entry in ipairs(entries or {}) do
		counts.total = counts.total + 1
		local stamp = ns.Number(entry.t, 0)
		local lvl = EntryLevel(entry, maxLevel > 0 and maxLevel or 1)
		if lvl > maxLevel then
			maxLevel = lvl
		end
		local zone = Chronicle.ZoneOf(entry.z)
		if not zone and (entry.k == "zone" or entry.k == "instance") then
			zone = Chronicle.ZoneOf(entry.v)
		end
		if zone then
			entryZones[zone] = (entryZones[zone] or 0) + 1
			if stamp >= (entryZoneLast[zone] or 0) then
				entryZoneLast[zone] = stamp
			end
		end

		if entry.k == "zone" or entry.k == "start" then
			local key = (entry.k == "zone" and Text(entry.v)) or zone
			if key and not seenZones[key] then
				seenZones[key] = true
				counts.zones = counts.zones + 1
			end
		elseif entry.k == "instance" then
			local key = Text(entry.v) or zone
			if key and not seenInstances[key] then
				seenInstances[key] = true
				counts.instances = counts.instances + 1
			end
		elseif entry.k == "boss" then
			totalBossKills = totalBossKills + 1
			local bossName = Text(entry.v)
			local bossKey = ns.Number(entry.id) or bossName
			if bossName and bossKey and not seenBosses[bossKey] then
				seenBosses[bossKey] = true
				firstBosses[#firstBosses + 1] = {
					name = bossName,
					place = Chronicle.ZoneOf(entry.z),
					level = ns.Number(entry.l),
					t = stamp,
				}
			end
		elseif entry.k == "loot" then
			counts.loot = counts.loot + 1
			if not firstEpic and Text(entry.v) then
				firstEpic = {
					link = entry.v,
					place = Chronicle.ZoneOf(entry.z),
					level = ns.Number(entry.l),
					t = stamp,
				}
			end
		elseif entry.k == "death" then
			counts.deaths = counts.deaths + 1
			local killer = Text(entry.by)
			if killer then
				killerCounts[killer] = (killerCounts[killer] or 0) + 1
				if stamp >= (killerLast[killer] or 0) then
					killerLast[killer] = stamp
				end
			end
			if zone then
				deathZones[zone] = (deathZones[zone] or 0) + 1
				if stamp >= (deathZoneLast[zone] or 0) then
					deathZoneLast[zone] = stamp
				end
			end
		elseif entry.k == "flight" then
			counts.flights = counts.flights + 1
		elseif entry.k == "book" then
			counts.books = counts.books + 1
		elseif entry.k == "note" then
			counts.notes = counts.notes + 1
		end
	end

	-- Favorite zone: prefer recorded zone visits when present, fall back to chronicle entry frequency.
	local favoriteZone
	local visitCounts = {}
	if type(zoneVisits) == "table" then
		for z, n in pairs(zoneVisits) do
			local count = ns.Number(n)
			if Text(z) and count and count > 0 then
				visitCounts[z] = count
			end
		end
	end
	local topVisit = PickTopByCount(visitCounts, entryZoneLast)
	if topVisit then
		favoriteZone = { name = topVisit.name, count = topVisit.count, byVisits = true }
	else
		local topEntryZone = PickTopByCount(entryZones, entryZoneLast)
		if topEntryZone then
			favoriteZone = { name = topEntryZone.name, count = topEntryZone.count, byVisits = false }
		end
	end

	local deadliestEnemy = PickTopByCount(killerCounts, killerLast)
	local deadliestZone = PickTopByCount(deathZones, deathZoneLast)

	return {
		deadliestEnemy = deadliestEnemy,
		deadliestZone = deadliestZone,
		favoriteZone = favoriteZone,
		firstBosses = firstBosses,
		totalBossKills = totalBossKills,
		uniqueBosses = #firstBosses,
		firstEpic = firstEpic,
		maxLevel = maxLevel,
		counts = counts,
	}
end

function Chronicle.RecordsPage(records)
	local body = { "<h2>" .. Escape(L.CHRONICLE_RECORDS_TITLE) .. "</h2>" }

	-- Deadliest enemy
	local enemyText
	if records.deadliestEnemy then
		enemyText = L.CHRONICLE_RECORD_ENEMY_VALUE:format(records.deadliestEnemy.name, records.deadliestEnemy.count)
	elseif records.counts.deaths > 0 then
		if records.deadliestZone then
			enemyText = L.CHRONICLE_RECORD_ENEMY_PLACE:format(records.counts.deaths, records.deadliestZone.name)
		else
			enemyText = L.CHRONICLE_RECORD_ENEMY_UNKNOWN:format(records.counts.deaths)
		end
	else
		enemyText = L.CHRONICLE_RECORD_UNDEFEATED
	end
	body[#body + 1] = "<p>" .. Escape(L.CHRONICLE_RECORD_ENEMY:format(enemyText)) .. "</p>"

	-- Favorite zone
	local favText = L.CHRONICLE_RECORD_NONE
	if records.favoriteZone then
		local fmt = records.favoriteZone.byVisits and L.CHRONICLE_RECORD_FAV_VISITS or L.CHRONICLE_RECORD_FAV_ENTRIES
		favText = fmt:format(records.favoriteZone.name, records.favoriteZone.count)
	end
	body[#body + 1] = "<p>" .. Escape(L.CHRONICLE_RECORD_FAV_ZONE:format(favText)) .. "</p>"

	-- First epic find
	if records.firstEpic then
		local epicPlace = records.firstEpic.place or L.CHRONICLE_SOMEWHERE
		body[#body + 1] = "<p>" .. Escape(L.CHRONICLE_RECORD_FIRST_EPIC:format(records.firstEpic.link, epicPlace)) .. "</p>"
	end

	-- First boss victories
	body[#body + 1] = "<h3><br/>" .. Escape(L.CHRONICLE_RECORD_BOSSES_HEAD:format(records.uniqueBosses)) .. "</h3>"
	if #records.firstBosses == 0 then
		body[#body + 1] = "<p>" .. Escape(L.CHRONICLE_RECORD_NO_BOSSES) .. "</p>"
	else
		local shown = math.min(MAX_RECORD_BOSSES, #records.firstBosses)
		for i = 1, shown do
			local boss = records.firstBosses[i]
			local detail = boss.place or L.CHRONICLE_SOMEWHERE
			local line = boss.level
				and L.CHRONICLE_RECORD_BOSS_LEVEL:format(boss.name, detail, boss.level)
				or L.CHRONICLE_RECORD_BOSS_LINE:format(boss.name, detail)
			body[#body + 1] = "<p>" .. Escape(line) .. "</p>"
		end
		if #records.firstBosses > shown then
			body[#body + 1] = "<p>" .. Escape(L.CHRONICLE_RECORD_BOSSES_MORE:format(#records.firstBosses - shown)) .. "</p>"
		end
	end

	-- Compact journey totals
	local c = records.counts
	body[#body + 1] = "<h3><br/>" .. Escape(L.CHRONICLE_RECORD_SUMMARY_HEAD) .. "</h3>"
	body[#body + 1] = "<p>" .. Escape(L.CHRONICLE_RECORD_SUMMARY_A:format(records.maxLevel, c.zones, c.instances, c.loot)) .. "</p>"
	body[#body + 1] = "<p>" .. Escape(L.CHRONICLE_RECORD_SUMMARY_B:format(c.deaths, c.flights, c.books, c.notes)) .. "</p>"

	return "<html><body>" .. table.concat(body) .. "</body></html>"
end

function Chronicle.BuildChapterBook(entries, zoneVisits, report)
	local chapters = Chronicle.GroupByChapters(entries)
	local records = Chronicle.ComputeRecords(entries, zoneVisits)
	local pages = {}

	for _, chapter in ipairs(chapters) do
		chapter.startPage = #pages + 1
		local opts = {
			firstPageLines = #pages == 0 and FIRST_PAGE_LINES or PAGE_LINES,
			headerHtml = "<h2>" .. Escape(chapter.title) .. "</h2>",
			headerLines = HEADING_LINES,
		}
		local chapterPages = Chronicle.Pages(chapter.entries, report, opts)
		for _, html in ipairs(chapterPages) do
			pages[#pages + 1] = html
		end
		chapter.endPage = #pages
	end

	local recordsPage
	if #pages > 0 then
		pages[#pages + 1] = Chronicle.RecordsPage(records)
		recordsPage = #pages
	end

	return pages, {
		chapterMode = true,
		chapters = chapters,
		records = records,
		recordsPage = recordsPage,
	}
end

---------------------------------------------------------------------------
-- In-book bookmark bar & direct Chronicle options menu
---------------------------------------------------------------------------
local ribbonBar, hoveredTab, shiftFrame

local function StyleTab(button, active, hover)
	local bg = active and TAB_ACTIVE_BG or (hover and TAB_HOVER_BG or TAB_BG)
	button.Bg:SetColorTexture(bg[1], bg[2], bg[3], bg[4])
	local ink = active and TAB_ACTIVE_INK or TAB_INK
	button.Label:SetTextColor(ink[1], ink[2], ink[3])
	button:SetHeight(active and 25 or 22)
end

local function ShowBookmarkTooltip(button)
	if not (GameTooltip and button and button.tabInfo) or (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) then
		return
	end
	local info = button.tabInfo
	GameTooltip:SetOwner(button, "ANCHOR_TOP")
	if info.kind == "records" then
		GameTooltip_SetTitle(GameTooltip, L.CHRONICLE_RECORDS_TITLE)
		GameTooltip_AddNormalLine(GameTooltip, L.CHRONICLE_TAB_PAGE:format(info.startPage))
		if ShiftDetailsAllowed() and info.records then
			local r = info.records
			local c = r.counts
			GameTooltip:AddLine(L.CHRONICLE_RECORD_SUMMARY_A:format(r.maxLevel, c.zones, c.instances, c.loot), 1, 1, 1, true)
			GameTooltip:AddLine(L.CHRONICLE_RECORD_SUMMARY_B:format(c.deaths, c.flights, c.books, c.notes), 0.85, 0.85, 0.85, true)
		elseif Chronicle.db.tooltipShiftOnly then
			GameTooltip_AddDisabledLine(GameTooltip, L.CHRONICLE_SHIFT_MORE)
		end
	elseif info.kind == "chapter" then
		local ch = info.chapter
		GameTooltip_SetTitle(GameTooltip, ch.title)
		local range = ch.startPage == ch.endPage
			and L.CHRONICLE_TAB_PAGE:format(ch.startPage)
			or L.CHRONICLE_TAB_PAGES:format(ch.startPage, ch.endPage)
		GameTooltip_AddNormalLine(GameTooltip, range)
		if ShiftDetailsAllowed() then
			local c = ch.counts
			GameTooltip:AddLine(L.CHRONICLE_CHAPTER_TIP_DETAIL:format(
				#ch.entries, c.level, c.boss, c.loot, c.death), 1, 1, 1, true)
		elseif Chronicle.db.tooltipShiftOnly then
			GameTooltip_AddDisabledLine(GameTooltip, L.CHRONICLE_SHIFT_MORE)
		end
	elseif info.kind == "menu" then
		GameTooltip_SetTitle(GameTooltip, L.CHRONICLE_BOOK_MENU)
		GameTooltip_AddNormalLine(GameTooltip, L.CHRONICLE_BOOK_MENU_DESC)
	end
	GameTooltip:Show()
end

local function SetShiftWatch(active)
	if not shiftFrame then
		shiftFrame = CreateFrame("Frame")
		shiftFrame:SetScript("OnEvent", ns.Measured("Chronicle: tab shift tooltip", function(_, _, key)
			if (key == "LSHIFT" or key == "RSHIFT") and hoveredTab and hoveredTab:IsShown() then
				ShowBookmarkTooltip(hoveredTab)
			end
		end))
	end
	if active then
		shiftFrame:RegisterEvent("MODIFIER_STATE_CHANGED")
	else
		shiftFrame:UnregisterEvent("MODIFIER_STATE_CHANGED")
	end
end

local function HideTooltipSafe()
	if GameTooltip and not (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) then
		GameTooltip:Hide()
	end
end

local function OpenBookMenu(anchor)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	HideTooltipSafe()
	MenuUtil.CreateContextMenu(anchor, function(_, root)
		root:CreateTitle(L.CHRONICLE_TITLE)
		ns.AddSortedMenuEntries(root, function(menu)
			ns.CreateOptionCheckbox(menu, L.CHRONICLE_CHAPTER_BOOK, "Chronicle", "chapterBook", L.CHRONICLE_CHAPTER_BOOK_DESC)
			ns.CreateOptionCheckbox(menu, L.CHRONICLE_RP_OPTION, "Chronicle", "rpDiary", L.CHRONICLE_RP_DESC)
			ns.CreateOptionCheckbox(menu, L.CHRONICLE_MEMORIES, "Chronicle", "zoneMemories", L.CHRONICLE_MEMORIES_DESC)
			ns.CreateOptionCheckbox(menu, L.CHRONICLE_CALENDAR, "Chronicle", "calendarClick", L.CHRONICLE_CALENDAR_DESC)
			local tip = ns.CreateOptionCheckbox(menu, L.CHRONICLE_TOOLTIP_INFO, "Chronicle", "tooltipInfo", L.CHRONICLE_TOOLTIP_INFO_DESC)
			ns.CreateOptionCheckbox(tip, L.CHRONICLE_TOOLTIP_SHIFT, "Chronicle", "tooltipShiftOnly", L.CHRONICLE_TOOLTIP_SHIFT_DESC)
		end)
	end)
end

local function CreateTab(parent)
	local button = CreateFrame("Button", nil, parent)
	button:SetHeight(22)
	button.Border = button:CreateTexture(nil, "BACKGROUND")
	button.Border:SetAllPoints()
	button.Border:SetColorTexture(TAB_BORDER[1], TAB_BORDER[2], TAB_BORDER[3], TAB_BORDER[4])
	button.Bg = button:CreateTexture(nil, "ARTWORK")
	button.Bg:SetPoint("TOPLEFT", 1, -1)
	button.Bg:SetPoint("BOTTOMRIGHT", -1, 0)
	button.Label = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	button.Label:SetPoint("CENTER", 0, 0)
	button.Label:SetShadowColor(0, 0, 0, 0)
	local font = ns.FontObject and ns.FontObject(12, "") or ns.PlainFont and ns.PlainFont("GameFontNormalSmall")
	if font then
		button.Label:SetFontObject(font)
	end
	button:SetScript("OnEnter", ns.Measured("Chronicle: bookmark enter", function(self)
		hoveredTab = self
		StyleTab(self, self.isActive, true)
		SetShiftWatch(true)
		ShowBookmarkTooltip(self)
	end))
	button:SetScript("OnLeave", ns.Measured("Chronicle: bookmark leave", function(self)
		if hoveredTab == self then
			hoveredTab = nil
			SetShiftWatch(false)
		end
		StyleTab(self, self.isActive, false)
		HideTooltipSafe()
	end))
	button:SetScript("OnClick", ns.Measured("Chronicle: bookmark click", function(self)
		local info = self.tabInfo
		if not info then return end
		if info.kind == "menu" then
			OpenBookMenu(self)
		elseif info.startPage then
			ns:GetModule("Readable").GoToPage(info.startPage)
		end
	end))
	return button
end

local function EnsureRibbonBar(parent)
	if ribbonBar then
		if ribbonBar:GetParent() ~= parent then
			ribbonBar:SetParent(parent)
		end
		return ribbonBar
	end
	local bar = CreateFrame("Frame", "ForeverPlusChronicleBookRibbon", parent)
	bar:SetHeight(26)
	bar:SetPoint("BOTTOMLEFT", parent, "TOPLEFT", 58, -6)
	bar:SetPoint("BOTTOMRIGHT", parent, "TOPRIGHT", -58, -6)
	bar.Tabs = {}
	bar.MenuButton = CreateTab(bar)
	bar.MenuButton:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
	bar.MenuButton.tabInfo = { kind = "menu" }
	bar.MenuButton.Label:SetText(L.CHRONICLE_BOOK_MENU)
	bar.MenuButton:SetWidth(math.max(76, ns.Number(bar.MenuButton.Label:GetStringWidth(), 60) + 18))
	StyleTab(bar.MenuButton, false, false)
	ribbonBar = bar
	return bar
end

function Chronicle.OnBookDraw(view, book)
	if not (view and book) then
		return
	end
	local bar = EnsureRibbonBar(view)
	bar:SetFrameLevel(ns.Number(view:GetFrameLevel(), 1) + 2)
	bar:Show()
	StyleTab(bar.MenuButton, false, hoveredTab == bar.MenuButton)

	local meta = book.meta
	local items = {}
	if meta and meta.chapterMode then
		for _, chapter in ipairs(meta.chapters or {}) do
			items[#items + 1] = {
				kind = "chapter",
				text = chapter.label,
				startPage = chapter.startPage,
				endPage = chapter.endPage,
				chapter = chapter,
			}
		end
		if meta.recordsPage then
			items[#items + 1] = {
				kind = "records",
				text = L.CHRONICLE_RECORDS_TAB,
				startPage = meta.recordsPage,
				endPage = meta.recordsPage,
				records = meta.records,
			}
		end
	end

	local leftPage = ns.Number(book.first, 1)
	local rightPage = leftPage + 1
	local offsetX = 0
	for index, info in ipairs(items) do
		local tab = bar.Tabs[index]
		if not tab then
			tab = CreateTab(bar)
			bar.Tabs[index] = tab
		end
		tab.tabInfo = info
		tab.Label:SetText(info.text)
		local width = math.max(54, ns.Number(tab.Label:GetStringWidth(), 44) + 16)
		tab:SetWidth(width)
		tab:ClearAllPoints()
		tab:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", offsetX, 0)
		offsetX = offsetX + width + 4
		local active = (info.startPage <= rightPage and info.endPage >= leftPage)
		tab.isActive = active
		StyleTab(tab, active, hoveredTab == tab)
		tab:Show()
	end
	for index = #items + 1, #bar.Tabs do
		bar.Tabs[index]:Hide()
	end
end

function Chronicle.OnBookHide()
	hoveredTab = nil
	SetShiftWatch(false)
	if ribbonBar then
		ribbonBar:Hide()
	end
end
