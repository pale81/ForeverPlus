-- Chronicle book view (level chapters 1–10, 11–20 …, compact records page,
-- in-book bookmark tabs & options menu), rare subtle zone memories, safe killer
-- detection, and Shift-gated Chronicle tooltips with live MODIFIER_STATE_CHANGED.
(function()
	local chronicle = ns:GetModule("Chronicle")
	local readable = ns:GetModule("Readable")
	local tooltipMod = ns:GetModule("Tooltip")
	local L = ns.L
	assert(chronicle and readable and tooltipMod, "modules loaded")

	-- 1. Defaults and new = true option markers
	assert(chronicle.db.chapterBook == false, "chapterBook defaults off")
	assert(chronicle.db.zoneMemories == true, "zoneMemories defaults on")
	assert(chronicle.db.tooltipInfo == true, "tooltipInfo defaults on")
	assert(chronicle.db.tooltipShiftOnly == true, "tooltipShiftOnly defaults on")
	local newFlags = {}
	for _, opt in ipairs(chronicle.options or {}) do
		if opt.key then
			newFlags[opt.key] = opt.new == true
		end
	end
	assert(newFlags.chapterBook and newFlags.zoneMemories and newFlags.tooltipInfo and newFlags.tooltipShiftOnly,
		"all new Chronicle options marked new = true")

	-- 2. Chapter grouping (1–10, 11–20, 21–30), Records calculation & HTML pages
	local baseTime = 1700000000
	local epicLink = "|cffa335ee|Hitem:20999::::::::19:::::::|h[Starlight Blade]|h|r"
	local sampleEntries = {
		{ t = baseTime, k = "start", l = 1, z = "Elwynn Forest" },
		{ t = baseTime + 60, k = "level", l = 1, v = 2, z = "Northshire, Elwynn Forest" },
		{ t = baseTime + 120, k = "death", l = 6, z = "Goldshire, Elwynn Forest", by = "Kobold Geomancer" },
		{ t = baseTime + 180, k = "level", l = 10, v = 11, z = "Westfall" }, -- effective level 11 -> chapter 11-20
		{ t = baseTime + 240, k = "zone", l = 11, v = "Westfall", z = "Westfall" },
		{ t = baseTime + 300, k = "death", l = 14, z = "Moonbrook, Westfall", by = "Defias Pillager" },
		{ t = baseTime + 360, k = "death", l = 15, z = "Moonbrook, Westfall", by = "Defias Pillager" },
		{ t = baseTime + 420, k = "instance", l = 18, v = "The Deadmines", z = "The Deadmines" },
		{ t = baseTime + 480, k = "boss", id = 101, v = "Rhahk'Zor", l = 18, z = "The Deadmines" },
		{ t = baseTime + 540, k = "boss", id = 102, v = "Sneed", l = 18, z = "The Deadmines" },
		{ t = baseTime + 600, k = "boss", id = 103, v = "Gilnid", l = 19, z = "The Deadmines" },
		{ t = baseTime + 660, k = "boss", id = 104, v = "Mr. Smite", l = 19, z = "The Deadmines" },
		{ t = baseTime + 720, k = "boss", id = 105, v = "Captain Greenskin", l = 19, z = "The Deadmines" },
		{ t = baseTime + 780, k = "boss", id = 106, v = "Edwin VanCleef", l = 19, z = "The Deadmines" },
		{ t = baseTime + 840, k = "boss", id = 106, v = "Edwin VanCleef", l = 20, z = "The Deadmines" }, -- repeat
		{ t = baseTime + 900, k = "loot", l = 19, v = epicLink, z = "The Deadmines" },
		{ t = baseTime + 960, k = "level", l = 24, v = 25, z = "Duskwood" },
		{ t = baseTime + 1020, k = "note", v = "Memorable raid night" }, -- inherits level 25 -> chapter 21-30
	}

	local chapters = chronicle.GroupByChapters(sampleEntries)
	assert(#chapters == 3, "three level brackets grouped")
	assert(chapters[1].label == "1–10" and chapters[1].roman == "I" and #chapters[1].entries == 3, "chapter I is 1-10")
	assert(chapters[2].label == "11–20" and chapters[2].roman == "II" and #chapters[2].entries == 13, "chapter II is 11-20")
	assert(chapters[3].label == "21–30" and chapters[3].roman == "III" and #chapters[3].entries == 2, "chapter III is 21-30")

	local records = chronicle.ComputeRecords(sampleEntries, { Westfall = 7, ["Elwynn Forest"] = 3 })
	assert(records.deadliestEnemy and records.deadliestEnemy.name == "Defias Pillager" and records.deadliestEnemy.count == 2,
		"deadliest enemy counted accurately")
	assert(records.favoriteZone and records.favoriteZone.name == "Westfall" and records.favoriteZone.count == 7 and records.favoriteZone.byVisits,
		"favorite zone uses visit counts when available")
	assert(records.uniqueBosses == 6 and records.totalBossKills == 7 and records.firstBosses[1].name == "Rhahk'Zor",
		"unique first boss victories deduplicated while preserving total kills")
	assert(records.firstEpic and records.firstEpic.link == epicLink, "first epic recorded")
	assert(records.maxLevel == 25 and records.counts.deaths == 3 and records.counts.notes == 1, "totals computed")

	-- Favorite zone falls back to chronicle entry frequency for existing saves without zoneVisits
	local legacyRecords = chronicle.ComputeRecords(sampleEntries, {})
	assert(legacyRecords.favoriteZone and legacyRecords.favoriteZone.name == "The Deadmines" and not legacyRecords.favoriteZone.byVisits,
		"legacy saves without zoneVisits derive favorite zone from chronicle entries")

	-- Undefeated & empty killer fallbacks (start zone counts toward discovered zones)
	local peaceful = chronicle.ComputeRecords({ { t = baseTime, k = "start", l = 1, z = "Dun Morogh" } }, {})
	assert(peaceful.counts.zones == 1, "start zone counts in discovered zones")
	local peacefulHtml = chronicle.RecordsPage(peaceful)
	assert(peacefulHtml:find(L.CHRONICLE_RECORD_UNDEFEATED, 1, true)
		and peacefulHtml:find(L.CHRONICLE_RECORD_NO_BOSSES, 1, true), "peaceful records page shows undefeated & no bosses")

	local unknownDeathHtml = chronicle.RecordsPage(chronicle.ComputeRecords({
		{ t = baseTime, k = "death", l = 5, z = "Coldridge Valley, Dun Morogh" },
	}, {}))
	assert(unknownDeathHtml:find("Dun Morogh", 1, true), "death without killer falls back to deadliest zone")

	-- BuildChapterBook in list mode and RP diary mode
	local pages, meta = chronicle.BuildChapterBook(sampleEntries, { Westfall = 7 }, false)
	assert(meta.chapterMode and meta.recordsPage == #pages and #meta.chapters == 3, "chapter book appends records page")
	assert(pages[meta.chapters[1].startPage]:find("<h2>", 1, true)
		and pages[meta.chapters[1].startPage]:find("1–10", 1, true), "chapter I starts with heading")
	assert(pages[meta.chapters[2].startPage]:find("11–20", 1, true), "chapter II starts on its own page")
	assert(pages[meta.chapters[3].startPage]:find("21–30", 1, true), "chapter III starts on its own page")
	local recHtml = pages[meta.recordsPage]
	assert(recHtml:find("Defias Pillager", 1, true)
		and recHtml:find("Westfall", 1, true)
		and recHtml:find("Rhahk'Zor", 1, true)
		and recHtml:find(L.CHRONICLE_RECORD_BOSSES_MORE:format(1), 1, true),
		"records page renders enemy, favorite zone, first bosses and overflow")

	local rpPages, rpMeta = chronicle.BuildChapterBook(sampleEntries, { Westfall = 7 }, true)
	assert(rpMeta.recordsPage == #rpPages and #rpPages >= 4, "chapter book also builds in RP diary mode")

	-- 3. In-book ribbon tabs, GoToPage navigation, Shift tab tooltips & Hide cleanup
	local savedCdb = chronicle.cdb
	local savedOpts = {
		enabled = chronicle.db.enabled,
		chapterBook = chronicle.db.chapterBook,
		rpDiary = chronicle.db.rpDiary,
		zoneMemories = chronicle.db.zoneMemories,
		tooltipInfo = chronicle.db.tooltipInfo,
		tooltipShiftOnly = chronicle.db.tooltipShiftOnly,
	}

	local shiftHeld = false
	local tipLines = {}
	local menuBuilt = false
	local fakeTip = NewFrame("GameTooltip")
	fakeTip.AddLine = function(_, line) tipLines[#tipLines + 1] = line end
	fakeTip.AddDoubleLine = function(_, l, r) tipLines[#tipLines + 1] = l .. " " .. r end
	fakeTip.SetOwner = function() tipLines = {} end
	fakeTip.Show = function() end
	fakeTip.Hide = function() end

	WithMocks({
		{ _G, "IsShiftKeyDown", function() return shiftHeld end },
		{ _G, "GameTooltip", fakeTip },
		{ _G, "GameTooltip_SetTitle", function(_, t) tipLines[#tipLines + 1] = t end },
		{ _G, "GameTooltip_AddNormalLine", function(_, t) tipLines[#tipLines + 1] = t end },
		{ _G, "GameTooltip_AddDisabledLine", function(_, t) tipLines[#tipLines + 1] = t end },
		{ _G, "MenuUtil", { CreateContextMenu = function(_, build)
			menuBuilt = true
			local fakeRoot = {
				CreateTitle = function() end,
				CreateDivider = function() end,
				CreateCheckbox = function(self) return self end,
				CreateButton = function(self) return self end,
				SetTooltip = function() end,
			}
			build(nil, fakeRoot)
		end } },
	}, function()
		chronicle.cdb = {
			entries = sampleEntries,
			seen = { zones = { ["Elwynn Forest"] = true, Westfall = true, ["The Deadmines"] = true }, flights = {}, books = {} },
			zoneVisits = { Westfall = 7 },
			memoryState = { lastGlobal = 0, byZone = {} },
		}
		chronicle.db.enabled = true
		chronicle.db.chapterBook = true
		chronicle.db.tooltipShiftOnly = true
		chronicle.Open()

		local ribbon = _G.ForeverPlusChronicleBookRibbon
		assert(ribbon and ribbon:IsShown(), "bookmark ribbon shown on open Chronicle book")
		assert(ribbon.Tabs[1]:IsShown() and ribbon.Tabs[4]:IsShown(), "3 chapter tabs + records tab shown")
		assert(ribbon.Tabs[1].tabInfo.kind == "chapter" and ribbon.Tabs[4].tabInfo.kind == "records", "tabs typed properly")

		-- Jump to chapter I via tab click
		ribbon.Tabs[1]:GetScript("OnClick")(ribbon.Tabs[1])
		local currentView = uv(readable.DrawBook, "customView")
		assert(currentView and currentView.first == 1, "clicking chapter I tab turns to page 1")
		assert(ribbon.Tabs[1].isActive == true, "chapter I tab highlighted as active")

		-- Chapter tab tooltip obeys Shift-only detail rule and refreshes live on MODIFIER_STATE_CHANGED
		shiftHeld = false
		ribbon.Tabs[2]:GetScript("OnEnter")(ribbon.Tabs[2])
		local joinedNoShift = table.concat(tipLines, "\n")
		assert(joinedNoShift:find(L.CHRONICLE_SHIFT_MORE, 1, true)
			and not joinedNoShift:find("13", 1, true), "chapter tab hides detail breakdown without Shift")
		shiftHeld = true
		local shiftFrame = uv(chronicle.OnBookHide, "SetShiftWatch")
		local modFrame = shiftFrame and uv(shiftFrame, "shiftFrame")
		assert(modFrame and modFrame:GetScript("OnEvent"), "shift watcher frame active while tab hovered")
		modFrame:GetScript("OnEvent")(modFrame, "MODIFIER_STATE_CHANGED", "LSHIFT", 1)
		local joinedShift = table.concat(tipLines, "\n")
		assert(joinedShift:find(L.CHRONICLE_CHAPTER_TIP_DETAIL:format(13, 1, 7, 1, 2), 1, true),
			"holding Shift refreshes chapter tab tooltip with detailed breakdown")
		ribbon.Tabs[2]:GetScript("OnLeave")(ribbon.Tabs[2])

		-- Clicking View menu button builds direct Chronicle context menu
		ribbon.MenuButton:GetScript("OnClick")(ribbon.MenuButton)
		assert(menuBuilt, "book View menu opens Chronicle options directly at the book")

		-- Opening another book in Readable hides Chronicle ribbon
		readable.ShowBook({ title = "Plain lore", pages = { "Once upon a time." }, first = 1 })
		assert(not ribbon:IsShown(), "other books hide Chronicle ribbon")
		readable.Hide()

		-- Slash command /fp chronik rekorde jumps directly to records without mutating chapterBook
		chronicle.db.chapterBook = false
		SlashCmdList.FOREVERPLUS("chronik rekorde")
		local recBook = uv(readable.DrawBook, "customView")
		assert(chronicle.db.chapterBook == false and recBook and recBook.meta and recBook.meta.chapterMode
			and recBook.first <= recBook.meta.recordsPage and recBook.meta.recordsPage <= recBook.first + 1,
			"/fp chronik rekorde opens directly to records spread without mutating option")
		readable.Hide()
	end)

	-- 4. Safe killer detection (C_DeathRecap + secret guard + hostile target fallback)
	local secretVal = {}
	local recapEvents = { { sourceName = "Hogger", hideCaster = false } }
	local targetExists, targetHostile, targetDead, targetName = false, false, false, nil
	WithMocks({
		{ _G, "issecretvalue", function(v) return v == secretVal end },
		{ _G, "issecrettable", function(v) return v == secretVal end },
		{ _G, "C_DeathRecap", { GetRecapEvents = function() return recapEvents end } },
		{ _G, "UnitExists", function(u) return u == "target" and targetExists end },
		{ _G, "UnitCanAttack", function() return targetHostile end },
		{ _G, "UnitIsDead", function() return targetDead end },
		{ _G, "UnitName", function(unit) return unit == "player" and "Helaku" or targetName end },
	}, function()
		assert(chronicle.DetectKiller() == "Hogger", "reads killer from C_DeathRecap")
		recapEvents = { { sourceName = secretVal, hideCaster = false }, { sourceName = "Hidden", hideCaster = true } }
		assert(chronicle.DetectKiller() == nil, "skips secret sourceName and hideCaster safely")
		recapEvents = secretVal
		targetExists, targetHostile, targetDead, targetName = true, true, false, "Defias Cutpurse"
		assert(chronicle.DetectKiller() == "Defias Cutpurse", "falls back to live hostile target when DeathRecap is secret")
		-- Environmental and self-damage deaths do not blame an unrelated target
		recapEvents = { { event = "ENVIRONMENTAL_DAMAGE", sourceName = nil, hideCaster = false }, { sourceName = "Old Mob", hideCaster = false } }
		assert(chronicle.DetectKiller() == nil, "environmental death does not blame prior attacker or target")
		recapEvents = { { event = "SPELL_DAMAGE", sourceName = "Helaku", hideCaster = false } }
		assert(chronicle.DetectKiller() == nil, "self-damage does not record player as deadliest foe")
		recapEvents = secretVal
		targetName = secretVal
		assert(chronicle.DetectKiller() == nil, "skips secret target name safely")
	end)

	-- 5. Rare subtle zone memories (age >= 24h, priority, global 30m & zone 6h cooldowns, combat/taxi/reload blocks)
	local now = baseTime + 48 * 3600 -- 48h after sampleEntries
	local combat, onTaxi, dead, curZone = false, false, false, "Westfall"
	WithMocks({
		{ _G, "time", function() return now end },
		{ _G, "InCombatLockdown", function() return combat end },
		{ _G, "UnitAffectingCombat", function() return combat end },
		{ _G, "UnitOnTaxi", function() return onTaxi end },
		{ _G, "UnitIsDeadOrGhost", function() return dead end },
		{ _G, "GetRealZoneText", function() return curZone end },
	}, function()
		chronicle.cdb = {
			entries = {
				{ t = now - 600, k = "loot", l = 19, v = epicLink, z = "Westfall" }, -- too fresh (< 24h)
				{ t = now - 30 * 3600, k = "death", l = 15, z = "Moonbrook, Westfall", by = "Defias Pillager" },
				{ t = now - 72 * 3600, k = "zone", l = 11, v = "Westfall", z = "Westfall" },
				{ t = now - 36 * 3600, k = "loot", l = 19, v = epicLink, z = "The Deadmines" },
			},
			seen = { zones = { Westfall = true, ["The Deadmines"] = true }, flights = {}, books = {} },
			zoneVisits = { Westfall = 2 },
			memoryState = { lastGlobal = 0, byZone = {} },
		}
		chronicle.db.enabled = true
		chronicle.db.zoneMemories = true

		-- Picks death memory (age 30h) over fresh loot (10m) and lower-priority arrival (72h)
		local picked = chronicle.CheckZoneMemory("Westfall", now)
		assert(picked and picked.entry.k == "death" and picked.text:find("Defias Pillager", 1, true),
			"historical death memory chosen over fresh loot and plain arrival")
		local banner = _G.ForeverPlusChronicleMemoryBanner
		assert(banner and banner:IsShown(), "memory banner displayed")

		-- Global 30-min cooldown blocks another zone right away
		assert(chronicle.CheckZoneMemory("The Deadmines", now + 600) == nil,
			"global 30m cooldown suppresses memory in another zone")

		-- After 35 minutes, another zone triggers (epic loot), while Westfall is still on 6h per-zone cooldown
		local later = now + 35 * 60
		assert(chronicle.CheckZoneMemory("Westfall", later) == nil,
			"6h per-zone cooldown still suppresses Westfall")
		local dm = chronicle.CheckZoneMemory("The Deadmines", later)
		assert(dm and dm.entry.k == "loot" and dm.text:find("Starlight Blade", 1, true),
			"other zone triggers epic loot memory after global cooldown")

		-- After 6+ hours, Westfall can trigger again (and picks another entry when available)
		local nextDay = now + 7 * 3600
		local westfallAgain = chronicle.CheckZoneMemory("Westfall", nextDay)
		assert(westfallAgain and westfallAgain.entry.k == "zone",
			"same zone can trigger again after 6h and avoids repeating same entry back-to-back")

		-- Combat, taxi, dead and disabled option block memories
		local cleanTime = nextDay + 8 * 3600
		combat = true
		assert(chronicle.CheckZoneMemory("Westfall", cleanTime) == nil, "combat blocks zone memory")
		combat, onTaxi = false, true
		assert(chronicle.CheckZoneMemory("Westfall", cleanTime) == nil, "taxi blocks zone memory")
		onTaxi, dead = false, true
		assert(chronicle.CheckZoneMemory("Westfall", cleanTime) == nil, "dead state blocks zone memory")
		dead = false
		chronicle.db.zoneMemories = false
		chronicle:OnOptionChanged("zoneMemories")
		assert(not banner:IsShown() and chronicle.CheckZoneMemory("Westfall", cleanTime) == nil,
			"disabling zoneMemories hides banner and suppresses memories")

		-- Entering combat hides an active memory banner
		chronicle.db.zoneMemories = true
		chronicle:Apply()
		chronicle.ShowMemoryBanner("Westfall", "Test memory")
		assert(banner:IsShown(), "banner shown before combat")
		local eventFrame = uv(ns.RegisterEvent, "eventFrame")
		eventFrame:GetScript("OnEvent")(eventFrame, "PLAYER_REGEN_DISABLED")
		assert(not banner:IsShown(), "entering combat hides memory banner immediately")

		-- UTF-8 safe note truncation with pipe escaping, and singular 1-day arrival text
		local utfNote = ("ä"):rep(85) .. "|cffff0000x|r"
		local formattedNote = chronicle.FormatMemory({ t = now - 36 * 3600, k = "note", v = utfNote, z = "Westfall" }, "Westfall", now)
		assert(formattedNote and formattedNote:find(("ä"):rep(77) .. "…", 1, true)
			and not formattedNote:find("|c", 1, true), "note memory truncates UTF-8 cleanly and escapes pipes")
		local pipeNote = chronicle.FormatMemory({ t = now - 36 * 3600, k = "note", v = "A|B", z = "Westfall" }, "Westfall", now)
		assert(pipeNote and pipeNote:find("A||B", 1, true), "short note escapes pipes")
		local oneDayArrival = chronicle.FormatMemory({ t = now - 30 * 3600, k = "zone", v = "Westfall", z = "Westfall" }, "Westfall", now)
		assert(oneDayArrival == L.CHRONICLE_MEM_ARRIVAL_ONE:format("Westfall"), "1-day arrival uses singular wording")

		-- PLAYER_ENTERING_WORLD login/reload does not trigger; portal/instance loading screen (false, false) does
		local scheduled = 0
		WithMocks({
			{ ns, "NewTimer", function() scheduled = scheduled + 1 return { Cancel = function() end } end },
		}, function()
			chronicle.SetLastZone("Elwynn Forest")
			curZone = "Westfall"
			chronicle.Arrive(nil, "PLAYER_ENTERING_WORLD", true, false)
			assert(scheduled == 0, "initial login does not schedule a zone memory")
			chronicle.SetLastZone("Elwynn Forest")
			chronicle.Arrive(nil, "PLAYER_ENTERING_WORLD", false, true)
			assert(scheduled == 0, "UI reload does not schedule a zone memory")
			chronicle.SetLastZone("Elwynn Forest")
			chronicle.Store().memoryState = { lastGlobal = 0, byZone = {}, lastEntryByZone = {} }
			local visitsBefore = chronicle.Store().zoneVisits["Westfall"] or 0
			chronicle.Arrive(nil, "PLAYER_ENTERING_WORLD", false, false)
			assert(scheduled == 1 and chronicle.Store().zoneVisits["Westfall"] == visitsBefore + 1,
				"portal/instance loading screen counts visit and schedules a delayed memory")
			chronicle.SetLastZone("Elwynn Forest")
			chronicle.Arrive(nil, "ZONE_CHANGED_NEW_AREA")
			assert(scheduled == 2, "returning to a historical zone schedules a delayed memory")
		end)
	end)

	-- 6. Shift-gated Item & Unit tooltips with live MODIFIER_STATE_CHANGED refresh
	local onShift = uv(tooltipMod.OnLogin, "OnShiftChanged")
	local onItemPost = uv(chronicle.InitTooltips, "OnItemTooltip")
	local onUnitPost = uv(chronicle.InitTooltips, "OnUnitTooltip")
	assert(onShift and onItemPost and onUnitPost, "tooltip hooks accessible")

	local savedTypes = Enum.TooltipDataType
	local savedShiftInfo = tooltipMod.db.shiftInfo
	local shift = false
	local function makeTip(data, postFn)
		local frame = NewFrame("GameTooltip")
		frame.lines, frame.refreshed = {}, 0
		frame.AddLine = function(self, text) self.lines[#self.lines + 1] = text end
		frame.AddDoubleLine = function(self, l, r) self.lines[#self.lines + 1] = l .. r end
		frame.GetPrimaryTooltipData = function(self) return self.infoList[1].tooltipData end
		frame.GetUnit = function() return nil, nil end
		frame.RefreshData = function(self)
			self.lines = {}
			self.refreshed = self.refreshed + 1
			postFn(self, self:GetPrimaryTooltipData())
		end
		frame.infoList = { { tooltipData = data } }
		frame:Show()
		return frame
	end

	Enum.TooltipDataType = { Item = 0, Unit = 2 }
	local epicData = { id = 20999, type = Enum.TooltipDataType.Item, lines = {} }
	local unrelatedData = { id = 99999, type = Enum.TooltipDataType.Item, lines = {} }
	local bossUnitData = { type = Enum.TooltipDataType.Unit, lines = { { leftText = "Edwin VanCleef" } } }
	local killerUnitData = { type = Enum.TooltipDataType.Unit, lines = { { leftText = "Defias Pillager" } } }
	local gtItem = makeTip(epicData, onItemPost)
	local refItem = makeTip(epicData, onItemPost)
	local shopItem = makeTip(epicData, onItemPost)

	WithMocks({
		{ _G, "IsShiftKeyDown", function() return shift end },
		{ _G, "GameTooltip", gtItem },
		{ _G, "ItemRefTooltip", refItem },
		{ _G, "ShoppingTooltip1", shopItem },
	}, function()
		tooltipMod.db.shiftInfo = false
		chronicle.cdb = { entries = sampleEntries, seen = { zones = {}, flights = {}, books = {} }, zoneVisits = {}, memoryState = {} }
		chronicle.db.enabled = true
		chronicle.db.tooltipInfo = true
		chronicle.db.tooltipShiftOnly = true

		-- Item tooltip: hidden without Shift, shown live when Shift pressed, cleared on release
		onItemPost(gtItem, epicData)
		assert(#gtItem.lines == 0, "Chronicle item tooltip hidden without Shift by default")
		shift = true
		onShift(nil, nil, "LSHIFT")
		assert(gtItem.refreshed == 1 and table.concat(gtItem.lines, "\n"):find("The Deadmines", 1, true),
			"holding Shift refreshes GameTooltip with Chronicle epic loot info")
		assert(refItem.refreshed == 1 and table.concat(refItem.lines, "\n"):find("The Deadmines", 1, true),
			"holding Shift also refreshes ItemRefTooltip")
		onItemPost(shopItem, epicData)
		assert(#shopItem.lines == 0, "shopping tooltips omit Chronicle lines")
		shift = false
		onShift(nil, nil, "RSHIFT")
		assert(#gtItem.lines == 0 and #refItem.lines == 0, "releasing Shift clears Chronicle item lines")

		-- Unrelated item does not trigger refresh
		gtItem.infoList[1].tooltipData = unrelatedData
		refItem.infoList[1].tooltipData = unrelatedData
		local prevGt, prevRef = gtItem.refreshed, refItem.refreshed
		shift = true
		onShift(nil, nil, "LSHIFT")
		assert(gtItem.refreshed == prevGt and refItem.refreshed == prevRef, "unrelated item skips refresh")

		-- Unit tooltip: boss victory & nemesis killer gated by Shift + live refresh
		local gtUnit = makeTip(bossUnitData, onUnitPost)
		GameTooltip = gtUnit
		shift = false
		onUnitPost(gtUnit, bossUnitData)
		assert(#gtUnit.lines == 0, "Chronicle unit tooltip hidden without Shift")
		shift = true
		onShift(nil, nil, "LSHIFT")
		assert(gtUnit.refreshed == 1 and table.concat(gtUnit.lines, "\n"):find("2×", 1, true),
			"holding Shift refreshes unit tooltip with boss victory count")

		gtUnit.infoList[1].tooltipData = killerUnitData
		onShift(nil, nil, "LSHIFT")
		assert(table.concat(gtUnit.lines, "\n"):find("2×", 1, true),
			"holding Shift shows nemesis defeat count on killer unit tooltip")

		-- Disabling tooltipShiftOnly allows showing without Shift; disabling tooltipInfo hides all
		shift = false
		chronicle.db.tooltipShiftOnly = false
		gtUnit.lines = {}
		onUnitPost(gtUnit, killerUnitData)
		assert(#gtUnit.lines > 0, "disabling tooltipShiftOnly shows Chronicle lines without Shift")
		chronicle.db.tooltipInfo = false
		gtUnit.lines = {}
		onUnitPost(gtUnit, killerUnitData)
		assert(#gtUnit.lines == 0, "disabling tooltipInfo hides all Chronicle tooltip lines")
	end)

	Enum.TooltipDataType = savedTypes
	tooltipMod.db.shiftInfo = savedShiftInfo
	chronicle.cdb = savedCdb
	chronicle.db.enabled = savedOpts.enabled
	chronicle.db.chapterBook = savedOpts.chapterBook
	chronicle.db.rpDiary = savedOpts.rpDiary
	chronicle.db.zoneMemories = savedOpts.zoneMemories
	chronicle.db.tooltipInfo = savedOpts.tooltipInfo
	chronicle.db.tooltipShiftOnly = savedOpts.tooltipShiftOnly
	chronicle.HideMemoryBanner()
	chronicle.OnBookHide()
	chronicle:Apply()
	print("chronicle book, memories and Shift tooltips OK")
end)()
