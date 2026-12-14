-- AccountTimers & MinimapMailInventory: profession cooldowns (catalog + shared transmutes +
-- item cooldowns + dynamic tradeskill scan), instance/world-boss lockouts, clock/calendar tooltips,
-- direct toggles, mailbox inventory in BankView "Owned", and <3 day login expiry warnings.
(function()
	local timers = ns:GetModule("AccountTimers")
	local bankView = ns:GetModule("BankView")
	local minimap = ns:GetModule("Minimap")
	local mailInv = ns.MinimapPrivate and ns.MinimapPrivate.MailInventory
	assert(timers and bankView and minimap and mailInv, "modules and MailInventory loaded")

	-- 1. Options, defaults, new = true flags and SettingsPages placement
	assert(timers.db.professionCooldowns == true and timers.db.showReadyCooldowns == true
		and timers.db.instanceLockouts == true and timers.db.tooltipTarget == "both",
		"AccountTimers defaults")
	assert(bankView.db.ownedMail == true and minimap.db.mailExpiryWarning == true,
		"Mail inventory and expiry warning default to true")

	local foundTimersOnInfoPage = false
	for _, page in ipairs(ns.SettingsPages) do
		if page.title == ns.L.PAGE_INFO then
			for _, entry in ipairs(page) do
				if entry[1] == "AccountTimers" then
					foundTimersOnInfoPage = true
				end
			end
		end
	end
	assert(foundTimersOnInfoPage, "AccountTimers appears on PAGE_INFO")

	for _, opt in ipairs(timers.options) do
		assert(opt.new == true, "AccountTimers option marked new: " .. tostring(opt.key))
	end
	local foundOwnedMailOpt, foundExpiryOpt
	for _, opt in ipairs(bankView.options) do
		if opt.key == "ownedMail" then foundOwnedMailOpt = opt end
	end
	for _, opt in ipairs(minimap.options) do
		if opt.key == "mailExpiryWarning" then foundExpiryOpt = opt end
	end
	assert(foundOwnedMailOpt and foundOwnedMailOpt.new == true and foundOwnedMailOpt.parent == "ownedCount",
		"ownedMail option marked new under ownedCount")
	assert(foundExpiryOpt and foundExpiryOpt.new == true, "mailExpiryWarning option marked new")

	-- Save globals we override during tests
	local uv = function(fn, name)
		for i = 1, 200 do
			local n, v = debug.getupvalue(fn, i)
			if not n then return nil end
			if n == name then return v end
		end
	end
	local listeners = uv(ns.RegisterEvent, "listeners")
	local playerListeners = uv(ns.RegisterPlayerEvent, "playerListeners")
	local function Send(event, ...)
		for owner, fn in pairs(listeners[event] or {}) do
			fn(owner, event, ...)
		end
		for owner, fn in pairs(playerListeners[event] or {}) do
			fn(owner, event, ...)
		end
	end

	local saved = {
		chars = timers.db.characters,
		inventories = ns.db.inventories,
		serverTime = rawget(_G, "GetServerTime"),
		getTime = GetTime,
		unitName = UnitName,
		realmName = GetRealmName,
		unitClass = UnitClass,
		unitLevel = UnitLevel,
		getProfessions = GetProfessions,
		getProfessionInfo = GetProfessionInfo,
		isSpellKnown = C_SpellBook.IsSpellKnown,
		isPlayerSpell = rawget(_G, "IsPlayerSpell"),
		getSpellCooldown = C_Spell.GetSpellCooldown,
		getSpellName = C_Spell.GetSpellName,
		getItemCount = C_Item.GetItemCount,
		getItemNameByID = C_Item.GetItemNameByID,
		getItemCooldown = C_Container.GetItemCooldown,
		tradeSkill = C_TradeSkillUI,
		numSavedInst = rawget(_G, "GetNumSavedInstances"),
		savedInstInfo = rawget(_G, "GetSavedInstanceInfo"),
		numSavedWB = rawget(_G, "GetNumSavedWorldBosses"),
		savedWBInfo = rawget(_G, "GetSavedWorldBossInfo"),
		reqRaidInfo = rawget(_G, "RequestRaidInfo"),
		inCombat = InCombatLockdown,
		isSecret = issecretvalue,
		isSecretTable = rawget(_G, "issecrettable"),
		hookSecure = hooksecurefunc,
		clockBtn = rawget(_G, "TimeManagerClockButton"),
		clockUpdateTip = rawget(_G, "TimeManagerClockButton_UpdateTooltip"),
		calBtn = rawget(_G, "GameTimeFrame"),
		menuUtil = rawget(_G, "MenuUtil"),
		inboxNum = rawget(_G, "GetInboxNumItems"),
		inboxHeader = rawget(_G, "GetInboxHeaderInfo"),
		inboxItem = rawget(_G, "GetInboxItem"),
		inboxLink = rawget(_G, "GetInboxItemLink"),
		inboxHasItem = rawget(_G, "HasInboxItem"),
		inboxCanDelete = rawget(_G, "InboxItemCanDelete"),
		mailFrameUpdate = rawget(_G, "MinimapMailFrameUpdate"),
		tipOwner = GameTooltip.GetOwner,
		tipIsOwned = GameTooltip.IsOwned,
		tipShown = GameTooltip.IsShown,
		tipNumLines = GameTooltip.NumLines,
		tipAddLine = GameTooltip.AddLine,
		tipAddDouble = GameTooltip.AddDoubleLine,
		tipShow = GameTooltip.Show,
		nsPrint = ns.Print,
		secondsToTime = SecondsToTime,
	}

	local nowServer = 1700000000
	local nowUptime = 1000
	local playerName, playerRealm, playerClass, playerLevel = "Helaku", "Forever", "MAGE", 60
	local combat = false
	local secretSet, secretTables = {}, {}
	local profList, profData = {}, {}
	local knownSpells, spellCooldowns, spellNames = {}, {}, {}
	local itemBags, itemTotal, itemCooldowns, itemNames = {}, {}, {}, {}
	local tsRecipes, tsCooldowns, tsLinked, tsGuild = {}, {}, false, false

	timers.db.characters = {}
	ns.db.inventories = {}
	GetServerTime = function() return nowServer end
	GetTime = function() return nowUptime end
	UnitName = function() return playerName end
	GetRealmName = function() return playerRealm end
	UnitClass = function() return playerClass, playerClass end
	UnitLevel = function() return playerLevel end
	InCombatLockdown = function() return combat end
	issecretvalue = function(v) return secretSet[v] == true end
	issecrettable = function(t) return secretTables[t] == true end
	GetProfessions = function() return unpack(profList, 1, 7) end
	GetProfessionInfo = function(idx)
		local p = profData[idx]
		if not p then return nil end
		return p.name, 1, p.rank, 300, 0, 0, p.skillLine
	end
	C_SpellBook.IsSpellKnown = function(id) return knownSpells[id] == true end
	IsPlayerSpell = function(id) return knownSpells[id] == true end
	C_Spell.GetSpellName = function(id) return spellNames[id] or ("Spell" .. tostring(id)) end
	C_Spell.GetSpellCooldown = function(id) return spellCooldowns[id] end
	C_Item.GetItemCount = function(id, includeBank)
		return includeBank and (itemTotal[id] or 0) or (itemBags[id] or 0)
	end
	C_Item.GetItemNameByID = function(id) return itemNames[id] end
	C_Container.GetItemCooldown = function(id)
		local cd = itemCooldowns[id]
		if cd then return cd[1], cd[2], 1 end
		return 0, 0, 1
	end
	C_TradeSkillUI = {
		GetBaseProfessionInfo = function() return { professionID = 171, parentProfessionID = 171 } end,
		IsTradeSkillLinked = function() return tsLinked end,
		IsTradeSkillGuild = function() return tsGuild end,
		GetAllRecipeIDs = function()
			local ids = {}
			for id in pairs(tsRecipes) do ids[#ids + 1] = id end
			table.sort(ids)
			return ids
		end,
		GetRecipeInfo = function(id) return tsRecipes[id] end,
		GetRecipeCooldown = function(id)
			local cd = tsCooldowns[id]
			if cd then return cd[1], cd[2] end
			return nil, false
		end,
	}

	-- 2. Profession cooldown scanning, shared transmute grouping, dynamic recipes & item CDs
	profList = { 1, 2 }
	profData = {
		[1] = { name = "Alchemy", rank = 300, skillLine = 171 },
		[2] = { name = "Tailoring", rank = 300, skillLine = 197 },
	}
	spellNames[18560] = "Mooncloth"
	spellNames[17187] = "Transmute: Arcanite"
	spellNames[17559] = "Transmute: Air to Fire"
	spellNames[1317279] = "Transmute: Legionite"
	spellNames[1302508] = "Study"
	spellCooldowns[18560] = { startTime = nowUptime - 1000, duration = 11000, isOnGCD = false } -- 10000s left
	spellCooldowns[1302508] = { startTime = nowUptime, duration = 3600, isOnGCD = false }
	knownSpells[18560] = true
	knownSpells[17187] = true
	knownSpells[17559] = true
	knownSpells[1317279] = false
	knownSpells[1302508] = true
	tsRecipes[18560] = { recipeID = 18560, name = "Mooncloth", learned = true }
	tsCooldowns[18560] = { 10000, false }
	tsRecipes[17187] = { recipeID = 17187, name = "Transmute: Arcanite", learned = true }
	tsRecipes[17559] = { recipeID = 17559, name = "Transmute: Air to Fire", learned = true }
	tsRecipes[999001] = { recipeID = 999001, name = "Daily Discovery", learned = true }
	tsCooldowns[999001] = { 5000, true }

	timers.ScanPlayerCooldowns()
	timers.ScanTradeSkill()

	local charA = timers.db.characters["Helaku-Forever"]
	assert(charA and charA.cooldowns["spell:18560"].expiresAt == nowServer + 10000,
		"Mooncloth active cooldown saved with GetServerTime")
	assert(charA.cooldowns["spell:1302508"] and charA.cooldowns["spell:1302508"].expiresAt == nowServer + 3600,
		"Comprehension Study (3012) recorded outside GetProfessions slots")
	assert(charA.cooldowns["cat:310"] and charA.cooldowns["cat:310"].expiresAt == 0 and charA.cooldowns["cat:310"].alwaysShowReady,
		"Alchemy transmutes grouped into cat:310 and ready")
	assert(charA.cooldowns["recipe:999001"] and charA.cooldowns["recipe:999001"].expiresAt == nowServer + 5000,
		"dynamic TradeSkill day cooldown discovered")

	-- Casting Transmute: Air to Fire (23h) preserves activeName across category-wide rescans
	Send("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 17559)
	assert(charA.cooldowns["cat:310"].expiresAt == nowServer + 82800
		and charA.cooldowns["cat:310"].activeName == "Transmute: Air to Fire",
		"casting Air to Fire updates cat:310 with spell name and 23h duration")
	spellCooldowns[17187] = { startTime = nowUptime, duration = 82800, isOnGCD = false }
	spellCooldowns[17559] = { startTime = nowUptime, duration = 82800, isOnGCD = false }
	spellCooldowns[1317279] = { startTime = nowUptime, duration = 82800, isOnGCD = false }
	tsCooldowns[17187] = { 82800, false }
	tsCooldowns[17559] = { 82800, false }
	timers.ScanPlayerCooldowns()
	timers.ScanTradeSkill()
	assert(charA.cooldowns["cat:310"].activeName == "Transmute: Air to Fire",
		"rescanning shared category-310 transmutes preserves Air to Fire over Arcanite")

	-- Casting Legionite (47h) keeps Legionite over equally long Arcanite
	knownSpells[1317279] = true
	tsRecipes[1317279] = { recipeID = 1317279, name = "Transmute: Legionite", learned = true }
	Send("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 1317279)
	spellCooldowns[17187] = { startTime = nowUptime, duration = 169200, isOnGCD = false }
	spellCooldowns[17559] = { startTime = nowUptime, duration = 169200, isOnGCD = false }
	spellCooldowns[1317279] = { startTime = nowUptime, duration = 169200, isOnGCD = false }
	tsCooldowns[17187] = { 169200, false }
	tsCooldowns[17559] = { 169200, false }
	tsCooldowns[1317279] = { 169200, false }
	timers.ScanPlayerCooldowns()
	timers.ScanTradeSkill()
	assert(charA.cooldowns["cat:310"].expiresAt == nowServer + 169200
		and charA.cooldowns["cat:310"].activeName == "Transmute: Legionite",
		"shared-duration Legionite cast stays preserved across rescans")
	tsCooldowns[17187], tsCooldowns[17559], tsCooldowns[1317279] = nil, nil, nil
	spellCooldowns[17187], spellCooldowns[17559], spellCooldowns[1317279] = nil, nil, nil

	-- Linked / secret TradeSkill guards: linked tradeskill, secret isRecraft & issecrettable are ignored
	local secretTag = "SECRET_CD"
	secretSet[secretTag] = true
	tsLinked = true
	tsRecipes[999002] = { recipeID = 999002, name = "Linked Recipe", learned = true }
	tsCooldowns[999002] = { 5000, true }
	timers.ScanTradeSkill()
	assert(charA.cooldowns["recipe:999002"] == nil, "linked tradeskill does not record recipes")
	tsLinked = false
	tsRecipes[999002].isRecraft = secretTag
	timers.ScanTradeSkill()
	assert(charA.cooldowns["recipe:999002"] == nil, "secret isRecraft skips recipe")
	tsRecipes[999002] = nil
	tsCooldowns[999002] = nil

	-- Secret value & issecrettable guard: secret startTime/table does not overwrite existing Mooncloth cooldown
	spellCooldowns[18560] = { startTime = secretTag, duration = 11000, isOnGCD = false }
	timers.ScanPlayerCooldowns()
	local secretTbl = { startTime = 0, duration = 0, isOnGCD = false }
	secretTables[secretTbl] = true
	spellCooldowns[18560] = secretTbl
	timers.ScanPlayerCooldowns()
	assert(charA.cooldowns["spell:18560"].expiresAt == nowServer + 10000,
		"secret spell cooldown and secret table preserve existing timer")

	-- Combat guard: no changes during combat lockdown
	combat = true
	spellCooldowns[18560] = { startTime = 0, duration = 0, isOnGCD = false }
	timers.ScanPlayerCooldowns()
	assert(charA.cooldowns["spell:18560"].expiresAt == nowServer + 10000,
		"combat lockdown skips cooldown scan")
	combat = false

	-- Dropping Tailoring prunes Mooncloth while keeping Alchemy cat:310 and non-prunable Study (3012)
	profList = { 1 }
	timers.ScanPlayerCooldowns()
	assert(charA.cooldowns["spell:18560"] == nil and charA.cooldowns["cat:310"] ~= nil
		and charA.cooldowns["spell:1302508"] ~= nil,
		"unlearned profession cooldowns are pruned while 3012 Study remains")

	-- Empty GetProfessions() without SKILL_LINES_CHANGED must not wipe saved cooldowns
	local savedProfList = profList
	profList = {}
	timers.ScanPlayerCooldowns()
	assert(charA.cooldowns["cat:310"] ~= nil,
		"empty GetProfessions on login scan preserves saved cooldowns")
	profList = savedProfList

	-- Character B: Salt Shaker (Leatherworking 260) & Snowmaster (Engineering 180 < 190 -> excluded)
	playerName, playerClass = "Gerber", "ROGUE"
	profList = { 1, 2 }
	profData = {
		[1] = { name = "Leatherworking", rank = 260, skillLine = 165 },
		[2] = { name = "Engineering", rank = 180, skillLine = 202 },
	}
	itemNames[15846], itemNames[17716] = "Salt Shaker", "Snowmaster 9000"
	itemBags[15846], itemTotal[15846] = 1, 1
	itemBags[17716], itemTotal[17716] = 1, 1
	itemCooldowns[15846] = { nowUptime, 255600 }
	timers.ScanPlayerCooldowns()
	local charB = timers.db.characters["Gerber-Forever"]
	assert(charB.cooldowns["item:15846"] and charB.cooldowns["item:15846"].expiresAt == nowServer + 255600,
		"Salt Shaker active item cooldown recorded")
	assert(charB.cooldowns["item:17716"] == nil, "Snowmaster excluded below Engineering 190")

	-- Salt Shaker moved to bank: GetItemCooldown returns 0 while only in bank -> active CD preserved!
	itemBags[15846], itemTotal[15846] = 0, 1
	itemCooldowns[15846] = { 0, 0 }
	timers.ScanPlayerCooldowns()
	assert(charB.cooldowns["item:15846"].expiresAt == nowServer + 255600,
		"banked Salt Shaker preserves active cooldown")

	-- Returned to bags off cooldown -> clears back to Ready
	itemBags[15846], itemTotal[15846] = 1, 1
	timers.ScanPlayerCooldowns()
	assert(charB.cooldowns["item:15846"].expiresAt == 0,
		"bagged off-cooldown Salt Shaker flips to ready")

	-- 3. Instance, raid & world boss lockouts
	local savedInstances = {
		{ "Molten Core", 111, 200000, 9, true, false, 0, true, 40, "40 Player", 10, 6 },
		{ "Expired Raid", 222, 0, 9, false, false, 0, true, 40, "40 Player", 8, 8 },
		{ "Onyxia's Lair", 333, 5000, 9, false, true, 0, true, 40, "40 Player", 1, 0 },
		{ "Stratholme", 555, 18000, 1, true, false, 0, false, 5, "5 Player", 0, 0 },
	}
	local savedWorldBosses = {
		{ "Azuregos", 444, 90000 },
	}
	GetNumSavedInstances = function() return #savedInstances end
	GetSavedInstanceInfo = function(i) return unpack(savedInstances[i], 1, 12) end
	GetNumSavedWorldBosses = function() return #savedWorldBosses end
	GetSavedWorldBossInfo = function(i) return unpack(savedWorldBosses[i], 1, 3) end
	Send("UPDATE_INSTANCE_INFO")

	assert(#charB.lockouts == 4, "only active/extended lockouts and world bosses recorded")
	assert(charB.lockouts[1].encountersTotal == 10 and charB.lockouts[1].encountersCompleted == 6,
		"encounter progress stored in correct order (completed 6/10)")

	-- Expired lockouts are filtered out on CollectTooltipData
	local _, lockCharsLater = timers.CollectTooltipData(timers.db.characters, "Gerber-Forever", nowServer + 6000, timers.db)
	assert(#lockCharsLater == 1 and #lockCharsLater[1].rows == 3,
		"expired Onyxia lockout pruned in tooltip data")

	-- 4. Clock & Calendar tooltips + direct toggles
	hooksecurefunc = function(tblOrName, methodOrFn, maybeFn)
		if type(tblOrName) == "string" then
			local orig = _G[tblOrName]
			_G[tblOrName] = function(...)
				local res = orig(...)
				methodOrFn(...)
				return res
			end
		else
			local orig = tblOrName[methodOrFn]
			tblOrName[methodOrFn] = function(...)
				local res = orig(...)
				maybeFn(...)
				return res
			end
		end
	end
	local clockBtn = NewFrame("Button")
	local calBtn = NewFrame("Button")
	TimeManagerClockButton = clockBtn
	GameTimeFrame = calBtn
	local tipLines, tipOwner = {}, nil
	GameTooltip.IsOwned = function(_, o) return tipOwner == o end
	GameTooltip.GetOwner = function() return tipOwner end
	GameTooltip.IsShown = function() return tipOwner ~= nil end
	GameTooltip.NumLines = function() return #tipLines end
	GameTooltip.AddLine = function(_, l) tipLines[#tipLines + 1] = tostring(l) end
	GameTooltip.AddDoubleLine = function(_, l, r) tipLines[#tipLines + 1] = tostring(l) .. "|" .. tostring(r) end
	GameTooltip.Show = function() end
	TimeManagerClockButton_UpdateTooltip = function() tipLines = { "Time" } end
	timers.SetupClock()
	timers.SetupCalendar()

	local function Joined() return table.concat(tipLines, "\n") end
	tipOwner = clockBtn
	TimeManagerClockButton_UpdateTooltip()
	assert(Joined():find(ns.L.TIMERS_PROF_HEADER, 1, true) and Joined():find(ns.L.TIMERS_LOCKOUTS_HEADER, 1, true)
		and Joined():find("Molten Core", 1, true) and Joined():find("Stratholme", 1, true)
		and not Joined():find("(5)", 1, true) and Joined():find(ns.L.TIMERS_CLOCK_HINT, 1, true),
		"clock tooltip shows profession CDs, 5-man without (5), raids and hint, got: " .. Joined())

	-- OnEnter immediately rebuilds clock tooltip even if an earlier hook already populated lines
	tipLines = { "Preexisting Info Line" }
	clockBtn:GetScript("OnEnter")(clockBtn)
	assert(Joined():find(ns.L.TIMERS_PROF_HEADER, 1, true),
		"clock OnEnter immediately appends timer lines even when tooltip already non-empty")

	-- Alarm firing suppresses clock timers
	clockBtn.alarmFiring = true
	TimeManagerClockButton_UpdateTooltip()
	assert(not Joined():find(ns.L.TIMERS_PROF_HEADER, 1, true), "alarm firing suppresses clock timer lines")
	clockBtn.alarmFiring = nil

	-- Switch to calendar only -> clock drops timers, calendar shows them
	ns.SetOption("AccountTimers", "tooltipTarget", "calendar")
	tipLines = {}
	TimeManagerClockButton_UpdateTooltip()
	assert(not Joined():find(ns.L.TIMERS_PROF_HEADER, 1, true) and Joined():find(ns.L.TIMERS_CLOCK_HINT, 1, true),
		"calendar-only target hides timers from clock tooltip while keeping hint")

	tipOwner = calBtn
	tipLines = {}
	calBtn:GetScript("OnEnter")(calBtn)
	calBtn:GetScript("OnUpdate")(calBtn)
	assert(Joined():find(ns.L.TIMERS_PROF_HEADER, 1, true) and Joined():find("Molten Core", 1, true),
		"calendar tooltip renders profession CDs and lockouts")

	-- Multi-realm display name disambiguates foreign realm characters
	timers.db.characters["Other-OtherRealm"] = {
		name = "Other", realm = "OtherRealm", class = "PRIEST",
		cooldowns = { ["spell:18560"] = { name = "Mooncloth", expiresAt = nowServer + 4000, alwaysShowReady = true, known = true } },
		lockouts = {},
	}
	local multiCD = timers.CollectTooltipData(timers.db.characters, "Gerber-Forever", nowServer, timers.db)
	local foundOtherRealm = false
	for _, c in ipairs(multiCD) do
		if c.displayName == "Other-OtherRealm" then foundOtherRealm = true end
	end
	assert(foundOtherRealm, "multi-realm display name appends realm suffix")
	timers.db.characters["Other-OtherRealm"] = nil

	-- Direct clock right-click menu toggles option
	local builtMenu
	MenuUtil = {
		CreateContextMenu = function(_, builder)
			local function MakeNode()
				local n = { children = {} }
				function n:CreateTitle() return MakeNode() end
				function n:CreateDivider() end
				function n:CreateCheckbox(text, isOn, toggle)
					local c = { text = text, isOn = isOn, toggle = toggle }
					function c:SetEnabled(val) c.enabled = val end
					n.children[#n.children + 1] = c
					return c
				end
				function n:CreateButton(text, fn)
					local b = MakeNode()
					b.text = text
					b.onClick = fn
					n.children[#n.children + 1] = b
					return b
				end
				function n:CreateRadio(text, isSel, setSel, data)
					local r = { text = text, isSel = isSel, setSel = setSel, data = data }
					n.children[#n.children + 1] = r
					return r
				end
				return n
			end
			builtMenu = MakeNode()
			builder(clockBtn, builtMenu)
		end,
	}
	_G.ForeverPlusClockMenuButton:GetScript("OnClick")(_G.ForeverPlusClockMenuButton)
	assert(builtMenu and #builtMenu.children >= 4, "clock right-click context menu created")
	local profCheck, readyCheck
	for _, child in ipairs(builtMenu.children) do
		if child.text == ns.L.TIMERS_PROF_OPT then profCheck = child end
		if child.text == ns.L.TIMERS_READY_OPT then readyCheck = child end
	end
	assert(profCheck and readyCheck and type(readyCheck.enabled) == "function",
		"sorted clock menu exposes checkboxes and dynamic SetEnabled callback")
	assert(readyCheck.enabled() == true, "readyCheck initially enabled when professionCooldowns is on")
	profCheck.toggle()
	assert(timers.db.professionCooldowns == false and readyCheck.enabled() == false,
		"clock menu toggles professionCooldowns off and dynamically disables readyCheck")
	profCheck.toggle()
	assert(timers.db.professionCooldowns == true and readyCheck.enabled() == true,
		"clock menu toggles professionCooldowns back on and re-enables readyCheck")

	-- 5. Mailbox inventory scan, BankView "Owned" count & <3 day login warning
	playerName, playerClass = "Bote", "PALADIN"
	local inbox = {
		{
			daysLeft = 2.5, canDelete = true, money = 0, cod = 0,
			atts = { { id = 2589, count = 10 }, { id = 12360, count = 2 } },
		},
		{
			daysLeft = 28.0, canDelete = false, money = 1000, cod = 0,
			atts = {
				{ id = 999, count = 50, isCurrency = true },
				{ id = 998, count = 25, isCurrency = secretTag },
				{ id = 4306, count = 5 },
			},
		},
		{
			daysLeft = 1.5, canDelete = false, money = 0, cod = 5000,
			atts = { { id = 774, count = 3 } },
		},
	}
	GetInboxNumItems = function() return #inbox, #inbox end
	GetInboxHeaderInfo = function(idx)
		local m = inbox[idx]
		return nil, nil, "Sender", "Subj", m.money, m.cod, m.daysLeft, #m.atts
	end
	InboxItemCanDelete = function(idx) return inbox[idx].canDelete end
	HasInboxItem = function(idx, att) return inbox[idx].atts[att] ~= nil end
	GetInboxItem = function(idx, att)
		local a = inbox[idx].atts[att]
		if not a then return nil end
		return "Item", a.id, 1, a.count, 1, true, a.isCurrency
	end

	-- Closed mailbox ignores MAIL_INBOX_UPDATE
	Send("MAIL_INBOX_UPDATE")
	assert(ns.db.inventories["Bote-Forever"] == nil, "closed mailbox does not scan inbox")

	Send("MAIL_SHOW")
	Send("MAIL_INBOX_UPDATE")
	local boteInv = ns.db.inventories["Bote-Forever"]
	assert(boteInv and boteInv.mail[2589] == 10 and boteInv.mail[12360] == 2 and boteInv.mail[4306] == 5,
		"non-COD mailbox items recorded")
	assert(boteInv.mail[999] == nil and boteInv.mail[998] == nil and boteInv.mail[774] == nil,
		"currency, secret currency and COD mail items excluded from owned mail counts")
	assert(#boteInv.mailMails == 3, "expiration records saved for all 3 mails")

	-- BankView.Owned integrates bags + bank + non-expired mail
	boteInv.bags = { [2589] = 3 }
	boteInv.bank = { [2589] = 2 }
	ns.db.inventories["Alt-Forever"] = {
		name = "Alt", class = "WARRIOR",
		bags = { [2589] = 4 }, bank = {},
		mailMails = {
			{ expiresAt = nowServer - 10, items = { [2589] = 99 } }, -- already expired -> excluded
			{ expiresAt = nowServer + 5 * 86400, items = { [2589] = 6 } }, -- 5 days left -> valid
		},
	}
	local totalOwned, ownedRows = bankView.Owned(ns.db.inventories, 2589, "Bote-Forever", true, nowServer)
	assert(totalOwned == 3 + 2 + 10 + 4 + 6, "Owned counts bags + bank + non-expired mail across chars: " .. tostring(totalOwned))
	assert(ownedRows[1].key == "Bote-Forever" and ownedRows[1].mail == 10
		and ownedRows[2].key == "Alt-Forever" and ownedRows[2].mail == 6,
		"expired mail excluded from Alt count")
	local totalNoMail = bankView.Owned(ns.db.inventories, 2589, "Bote-Forever", false, nowServer)
	assert(totalNoMail == 3 + 2 + 4, "disabling includeMail excludes mailbox items")

	-- BankView item tooltip section formats bags + bank + mail cleanly
	local ownedSectionFn
	for _, sec in ipairs(ns.itemSections) do
		if sec.order == 12 then ownedSectionFn = sec.fn end
	end
	assert(type(ownedSectionFn) == "function", "BankView AddItemSection(12) found")
	local secLines = ownedSectionFn({ id = 2589 })
	assert(secLines and secLines[1].left == ns.L.BANKVIEW_OWNED_LINE and secLines[1].right == "25",
		"Owned tooltip section sums bags, bank and mail")
	local expectedBote = ns.L.BANKVIEW_OWNED_BOTH:format(3, 2) .. " + " .. ns.L.BANKVIEW_OWNED_MAIL:format(10)
	assert(secLines[2].right == expectedBote, "Owned tooltip row formats bags + bank + mail: " .. tostring(secLines[2].right))

	-- Login expiry warning (< 3 days) & Minimap envelope tooltip supplement
	local warnings = {}
	ns.Print = function(fmt, ...)
		warnings[#warnings + 1] = select("#", ...) > 0 and fmt:format(...) or fmt
	end
	local warned, warnRows = mailInv.WarnExpiring()
	assert(warned and #warnRows == 1 and warnRows[1].key == "Bote-Forever" and warnRows[1].count == 2,
		"only Bote's 2 mails <3 days trigger warning (Alt's 5d & expired ignored)")
	assert(#warnings == 1 and warnings[1]:find("Bote", 1, true), "single-character chat warning printed")

	-- Minimap envelope tooltip adds expiring mail line for current character
	local addTooltipExpiry = uv(uv(ns.MinimapPrivate.ApplyMailInventory, "InstallHooks"), "AddTooltipExpiry")
	assert(type(addTooltipExpiry) == "function", "AddTooltipExpiry hook found")
	tipOwner = clockBtn
	tipLines = {}
	addTooltipExpiry()
	assert(Joined():find(ns.L.MINIMAP_MAIL_EXPIRY_TOOLTIP, 1, true),
		"minimap envelope tooltip appends <3d expiry summary")

	-- Multi-character login warning prints header + per-char lines sorted by shortest remaining
	ns.db.inventories["Second-Forever"] = {
		name = "Second", class = "WARLOCK",
		mailMails = { { expiresAt = nowServer + 10000 } },
	}
	warnings = {}
	warned, warnRows = mailInv.WarnExpiring()
	assert(warned and #warnRows == 2 and warnRows[1].key == "Second-Forever" and #warnings == 3
		and warnings[1] == ns.L.MINIMAP_MAIL_EXPIRY_HEADER,
		"multi-character warning prints header + sorted character lines")
	ns.db.inventories["Second-Forever"] = nil

	-- Advance server time by 3 days: Bote's 1.5d/2.5d mails expired, Alt's 5d mail now has 2d (<3d)!
	nowServer = nowServer + 3 * 86400
	warnings = {}
	warned, warnRows = mailInv.WarnExpiring()
	assert(warned and #warnRows == 1 and warnRows[1].key == "Alt-Forever",
		"elapsed time shifts Alt's 5d mail under 3 days threshold")

	-- Emptying mailbox clears mail items and records
	inbox = {}
	Send("MAIL_INBOX_UPDATE")
	Send("MAIL_CLOSED")
	assert(next(boteInv.mail) == nil and #boteInv.mailMails == 0, "empty inbox clears mail inventory")

	minimap.db.mailExpiryWarning = false
	assert(not mailInv.WarnExpiring(), "disabling mailExpiryWarning suppresses login warning")

	-- Restore all mocked globals
	minimap.db.mailExpiryWarning = true
	bankView.db.ownedMail = true
	timers.db.professionCooldowns = true
	timers.db.instanceLockouts = true
	timers.db.tooltipTarget = "both"
	timers.db.characters = saved.chars
	ns.db.inventories = saved.inventories
	GetServerTime = saved.serverTime
	GetTime = saved.getTime
	UnitName = saved.unitName
	GetRealmName = saved.realmName
	UnitClass = saved.unitClass
	UnitLevel = saved.unitLevel
	GetProfessions = saved.getProfessions
	GetProfessionInfo = saved.getProfessionInfo
	C_SpellBook.IsSpellKnown = saved.isSpellKnown
	IsPlayerSpell = saved.isPlayerSpell
	C_Spell.GetSpellCooldown = saved.getSpellCooldown
	C_Spell.GetSpellName = saved.getSpellName
	C_Item.GetItemCount = saved.getItemCount
	C_Item.GetItemNameByID = saved.getItemNameByID
	C_Container.GetItemCooldown = saved.getItemCooldown
	C_TradeSkillUI = saved.tradeSkill
	GetNumSavedInstances = saved.numSavedInst
	GetSavedInstanceInfo = saved.savedInstInfo
	GetNumSavedWorldBosses = saved.numSavedWB
	GetSavedWorldBossInfo = saved.savedWBInfo
	RequestRaidInfo = saved.reqRaidInfo
	InCombatLockdown = saved.inCombat
	issecretvalue = saved.isSecret
	issecrettable = saved.isSecretTable
	hooksecurefunc = saved.hookSecure
	TimeManagerClockButton = saved.clockBtn
	TimeManagerClockButton_UpdateTooltip = saved.clockUpdateTip
	GameTimeFrame = saved.calBtn
	MenuUtil = saved.menuUtil
	GetInboxNumItems = saved.inboxNum
	GetInboxHeaderInfo = saved.inboxHeader
	GetInboxItem = saved.inboxItem
	GetInboxItemLink = saved.inboxLink
	HasInboxItem = saved.inboxHasItem
	InboxItemCanDelete = saved.inboxCanDelete
	MinimapMailFrameUpdate = saved.mailFrameUpdate
	GameTooltip.GetOwner = saved.tipOwner
	GameTooltip.IsOwned = saved.tipIsOwned
	GameTooltip.IsShown = saved.tipShown
	GameTooltip.NumLines = saved.tipNumLines
	GameTooltip.AddLine = saved.tipAddLine
	GameTooltip.AddDoubleLine = saved.tipAddDouble
	GameTooltip.Show = saved.tipShow
	ns.Print = saved.nsPrint
	SecondsToTime = saved.secondsToTime
	print("AccountTimers and MailInventory OK")
end)()
