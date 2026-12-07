-- GoldLedger: account-wide character gold (realm/faction, class color), session
-- ledger by category with gold/hour, Shift-gated tooltips with live MODIFIER_STATE_CHANGED
-- refresh, compact movable minimap display (starts locked), and /fp gold.
(function()
	local mod = ns:GetModule("GoldLedger")
	local P = ns.GoldLedgerPrivate
	assert(mod and P, "GoldLedger module and private table loaded")

	-- 1. Defaults, new = true flags, SettingsPages placement and SLASH_HELP
	assert(mod.db.bagTooltip == true and mod.db.minimapDisplay == true
		and mod.db.shiftDetails == true and mod.db.showAllRealms == true
		and mod.db.showSession == true, "GoldLedger defaults")
	local toggleCount = 0
	for _, opt in ipairs(mod.options or {}) do
		if opt.type == "toggle" then
			assert(opt.new == true, "GoldLedger option marked new: " .. tostring(opt.key))
			toggleCount = toggleCount + 1
		end
	end
	assert(toggleCount == 5, "all 5 GoldLedger toggle options marked new = true")

	local foundOnInfoPage = false
	for _, page in ipairs(ns.SettingsPages or {}) do
		if page.title == ns.L.PAGE_INFO then
			for _, entry in ipairs(page) do
				if entry[1] == "GoldLedger" then
					foundOnInfoPage = true
				end
			end
		end
	end
	assert(foundOnInfoPage, "GoldLedger appears on PAGE_INFO")
	assert(ns.L.SLASH_HELP:find("/fp gold", 1, true), "SLASH_HELP documents /fp gold")

	-- Save globals and module state
	local listeners = uv(ns.RegisterEvent, "listeners")
	local function Send(event, ...)
		local fn = listeners[event] and listeners[event][mod]
		assert(fn, "GoldLedger registered event " .. tostring(event))
		fn(mod, event, ...)
	end

	local saved = {
		chars = mod.db.characters,
		bagTooltip = mod.db.bagTooltip,
		minimapDisplay = mod.db.minimapDisplay,
		shiftDetails = mod.db.shiftDetails,
		showAllRealms = mod.db.showAllRealms,
		showSession = mod.db.showSession,
		session = P.session,
		getMoney = rawget(_G, "GetMoney"),
		getMoneyString = rawget(_G, "GetMoneyString"),
		getTime = GetTime,
		getServerTime = rawget(_G, "GetServerTime"),
		unitName = UnitName,
		realmName = GetRealmName,
		unitClass = UnitClass,
		unitFaction = UnitFactionGroup,
		unitLevel = UnitLevel,
		unitOnTaxi = rawget(_G, "UnitOnTaxi"),
		isShift = rawget(_G, "IsShiftKeyDown"),
		isSecret = issecretvalue,
		classColor = C_ClassColor.GetClassColor,
		parseLootMoney = ns.ParseLootMoney,
		printAlways = ns.PrintAlways,
		tipSetOwner = GameTooltip.SetOwner,
		tipGetOwner = GameTooltip.GetOwner,
		tipIsOwned = GameTooltip.IsOwned,
		tipSetText = GameTooltip.SetText,
		tipAddLine = GameTooltip.AddLine,
		tipAddDouble = GameTooltip.AddDoubleLine,
		tipShow = GameTooltip.Show,
		tipHide = GameTooltip.Hide,
		tipIsShown = GameTooltip.IsShown,
		tipClearLines = GameTooltip.ClearLines,
		tipSetTitle = rawget(_G, "GameTooltip_SetTitle"),
		tipAddBlank = rawget(_G, "GameTooltip_AddBlankLineToTooltip"),
		tipAddHighlight = rawget(_G, "GameTooltip_AddHighlightLine"),
		tipAddInstr = rawget(_G, "GameTooltip_AddInstructionLine"),
	}

	local nowMono, nowServer = 1000, 1700000000
	local money = 123456 -- 12g 34s 56c
	local pName, pRealm, pClass, pFaction, pLevel = "Helaku", "Forever", "MAGE", "Alliance", 60
	local onTaxi, shiftDown = false, false
	local secretVal = nil

	GetMoney = function() return money end
	GetMoneyString = function(copper)
		copper = math.floor(copper or 0)
		local g = math.floor(copper / 10000)
		local s = math.floor((copper % 10000) / 100)
		local c = copper % 100
		if g > 0 then return ("%dg %ds %dc"):format(g, s, c) end
		if s > 0 then return ("%ds %dc"):format(s, c) end
		return ("%dc"):format(c)
	end
	GetTime = function() return nowMono end
	GetServerTime = function() return nowServer end
	UnitName = function() return pName end
	GetRealmName = function() return pRealm end
	UnitClass = function() return pClass, pClass, 8 end
	UnitFactionGroup = function() return pFaction end
	UnitLevel = function() return pLevel end
	UnitOnTaxi = function() return onTaxi end
	IsShiftKeyDown = function() return shiftDown end
	issecretvalue = function(v) return secretVal ~= nil and v == secretVal end
	C_ClassColor.GetClassColor = function(token)
		local map = {
			MAGE = { 0.25, 0.78, 0.92, "ff3fc7eb" },
			WARRIOR = { 0.78, 0.61, 0.43, "ffc79c6e" },
			SHAMAN = { 0.0, 0.44, 0.87, "ff0070dd" },
		}
		local c = map[token] or { 1, 1, 1, "ffffffff" }
		return {
			r = c[1], g = c[2], b = c[3],
			GetRGB = function() return c[1], c[2], c[3] end,
			WrapTextInColorCode = function(_, text) return "|c" .. c[4] .. text .. "|r" end,
		}
	end
	ns.ParseLootMoney = function(text)
		return tonumber(type(text) == "string" and text:match("LOOT:(%d+)") or nil)
	end

	local printed = {}
	ns.PrintAlways = function(msg, ...)
		if select("#", ...) > 0 then msg = msg:format(...) end
		printed[#printed + 1] = msg
	end

	-- Mock GameTooltip with line tracking
	local tipLines, tipOwner, tipShown = {}, nil, false
	GameTooltip.SetOwner = function(_, owner)
		tipOwner = owner
		tipLines = {}
		tipShown = false
	end
	GameTooltip.GetOwner = function() return tipOwner end
	GameTooltip.IsOwned = function(_, owner) return tipOwner == owner end
	GameTooltip.ClearLines = function() tipLines = {} end
	GameTooltip.SetText = function(_, text) tipLines = { { left = text } } end
	GameTooltip.AddLine = function(_, text, r, g, b) tipLines[#tipLines + 1] = { left = text, lr = r, lg = g, lb = b } end
	GameTooltip.AddDoubleLine = function(_, left, right, lr, lg, lb, rr, rg, rb)
		tipLines[#tipLines + 1] = { left = left, right = right, lr = lr, lg = lg, lb = lb, rr = rr, rg = rg, rb = rb }
	end
	GameTooltip.Show = function() tipShown = true end
	GameTooltip.Hide = function() tipShown = false; tipOwner = nil end
	GameTooltip.IsShown = function() return tipShown end
	GameTooltip_SetTitle = function(tip, text) tip:AddLine(text, 1, 1, 1) end
	GameTooltip_AddBlankLineToTooltip = function(tip) tip:AddLine(" ") end
	GameTooltip_AddHighlightLine = function(tip, text) tip:AddLine(text, 1, 1, 1) end
	GameTooltip_AddInstructionLine = function(tip, text) tip:AddLine(text, 0.2, 1, 0.2) end

	local function TipText()
		local out = {}
		for _, line in ipairs(tipLines) do
			out[#out + 1] = line.right and (line.left .. " " .. line.right) or (line.left or "")
		end
		return table.concat(out, "\n")
	end

	-- 2. Pure character storage, grouping by realm/faction, class colors & removal
	mod.db.characters = {
		["BadEntry"] = "corrupt",
		["Helaku-Forever"] = { name = "Helaku", realm = "Forever", faction = "Alliance", class = "MAGE", level = 60, copper = 123456, updated = 1 },
		["Brannor-Forever"] = { name = "Brannor", realm = "Forever", faction = "Alliance", class = "WARRIOR", level = 45, copper = 250000, updated = 1 },
		["Bankalt-Forever"] = { name = "Bankalt", realm = "Forever", faction = "Alliance", class = 12345, level = 1, copper = 0, updated = 1 },
		["Thrallik-Forever"] = { name = "Thrallik", realm = "Forever", faction = "Horde", class = "SHAMAN", level = 52, copper = 80000, updated = 1 },
		["Brannor-Azeroth"] = { name = "Brannor", realm = "Azeroth", faction = "Alliance", class = "WARRIOR", level = 60, copper = 500000, updated = 1 },
	}
	mod.NormalizeCharacters(mod.db.characters)
	assert(mod.db.characters["BadEntry"] == nil, "NormalizeCharacters drops invalid entries")
	assert(mod.db.characters["Bankalt-Forever"].class == nil, "NormalizeCharacters drops non-string class")
	mod.RecordCharacter(mod.db.characters, { key = "Helaku-Forever", name = "Helaku", realm = "Forever", faction = nil, class = nil, level = 60 }, 123456, 2)
	assert(mod.db.characters["Helaku-Forever"].faction == "Alliance" and mod.db.characters["Helaku-Forever"].class == "MAGE",
		"RecordCharacter preserves existing faction and class when temporarily nil")

	local allData = mod.CollectAccountData(mod.db.characters, "Helaku-Forever", "Forever", "Alliance", true)
	assert(allData.total == 123456 + 250000 + 0 + 80000 + 500000, "account total sums all realms/factions")
	assert(allData.charCount == 5 and allData.multiRealm and allData.multiFaction, "multi-realm and multi-faction detected")
	assert(#allData.groups == 3, "grouped into Forever/Alliance, Forever/Horde, Azeroth/Alliance")
	assert(allData.groups[1].realm == "Forever" and allData.groups[1].faction == "Alliance", "current realm/faction group comes first")
	assert(allData.groups[1].subtotal == 373456, "group 1 subtotal accurate")
	assert(allData.groups[1].chars[1].name == "Brannor" and allData.groups[1].chars[2].name == "Helaku"
		and allData.groups[1].chars[3].name == "Bankalt" and allData.groups[1].chars[3].copper == 0,
		"characters sorted by copper descending, 0c kept")
	assert(allData.groups[2].realm == "Forever" and allData.groups[2].faction == "Horde", "same realm other faction comes second")
	assert(allData.groups[3].realm == "Azeroth", "other realm comes third")

	local localOnly = mod.CollectAccountData(mod.db.characters, "Helaku-Forever", "Forever", "Alliance", false)
	assert(localOnly.total == 373456 and localOnly.charCount == 3 and #localOnly.groups == 1,
		"showAllRealms=false restricts to current realm and faction")

	-- Character removal edge cases
	local ok, err, matches = mod.RemoveCharacter(mod.db.characters, "Helaku", "Helaku-Forever")
	assert(not ok and err == "current", "blocks removing currently logged-in character")
	ok, err, matches = mod.RemoveCharacter(mod.db.characters, "Brannor", "Helaku-Forever")
	assert(not ok and err == "ambiguous" and #matches == 2, "detects ambiguous name across realms")
	ok, err = mod.RemoveCharacter(mod.db.characters, "Brannor-Azeroth", "Helaku-Forever")
	assert(ok and err == "Brannor-Azeroth" and mod.db.characters["Brannor-Azeroth"] == nil, "exact Name-Realm removes alt")
	ok, err = mod.RemoveCharacter(mod.db.characters, "Nobody", "Helaku-Forever")
	assert(not ok and err == "not_found", "unknown name returns not_found")

	-- 3. Session ledger: all 6 categories + other, bidirectional ordering, gold/hour, secret safety
	mod.ResetSession()
	local sum0 = mod.SessionSummary(P.session, nowMono)
	assert(sum0.earned == 0 and sum0.spent == 0 and sum0.net == 0 and sum0.rate == nil, "fresh session starts at 0 without warmup rate")
	assert(mod.FormatRate(sum0.rate) == ns.L.GOLD_RATE_WARMUP, "warmup rate label under 60s")

	-- 3a. Loot: CHAT_MSG_MONEY before PLAYER_MONEY
	nowMono = 1010
	Send("CHAT_MSG_MONEY", "LOOT:1500")
	money = money + 1500
	Send("PLAYER_MONEY")
	assert(P.session.categories.loot.earned == 1500, "loot credited when CHAT_MSG_MONEY precedes PLAYER_MONEY")

	-- 3b. Loot: PLAYER_MONEY arrives slightly BEFORE CHAT_MSG_MONEY -> reclassified from other to loot without double counting
	nowMono = 1020
	money = money + 800
	Send("PLAYER_MONEY")
	assert(P.session.categories.other.earned == 800, "initial unattributed delta goes to other")
	nowMono = 1020.2
	Send("CHAT_MSG_MONEY", "LOOT:800")
	assert(P.session.categories.other.earned == 0 and P.session.categories.loot.earned == 2300,
		"late CHAT_MSG_MONEY reclassifies other to loot cleanly without double counting")

	-- 3c. Quests: QUEST_TURNED_IN before PLAYER_MONEY + negative quest cost while quest open
	nowMono = 1030
	Send("QUEST_TURNED_IN", 42, 1000, 5000)
	money = money + 5000
	Send("PLAYER_MONEY")
	assert(P.session.categories.quest.earned == 5000, "quest reward credited to quest")
	nowMono = 1035
	Send("QUEST_COMPLETE")
	money = money - 1000
	Send("PLAYER_MONEY")
	Send("QUEST_FINISHED")
	assert(P.session.categories.quest.spent == 1000, "quest money turn-in credited to quest spent")

	-- 3d. Auction House / Mail: earn & spend
	nowMono = 1040
	Send("MAIL_SHOW")
	money = money + 25000
	Send("PLAYER_MONEY")
	Send("MAIL_CLOSED")
	nowMono = 1045
	Send("AUCTION_HOUSE_SHOW")
	money = money - 4000
	Send("PLAYER_MONEY")
	Send("AUCTION_HOUSE_CLOSED")
	assert(P.session.categories.auctionMail.earned == 25000 and P.session.categories.auctionMail.spent == 4000,
		"mail income and AH spend credited to auctionMail")

	-- 3e. Merchant / Repair: earn & spend
	nowMono = 1050
	Send("MERCHANT_SHOW")
	money = money + 3200
	Send("PLAYER_MONEY")
	money = money - 1200
	Send("PLAYER_MONEY")
	Send("MERCHANT_CLOSED")
	assert(P.session.categories.merchantRepair.earned == 3200 and P.session.categories.merchantRepair.spent == 1200,
		"merchant sale and repair credited to merchantRepair")

	-- 3f. Flights: TAXIMAP_CLOSED fires before PLAYER_MONEY (grace window / UnitOnTaxi)
	nowMono = 1060
	Send("TAXIMAP_OPENED")
	Send("TAXIMAP_CLOSED")
	nowMono = 1060.5
	onTaxi = true
	money = money - 650
	Send("PLAYER_MONEY")
	onTaxi = false
	assert(P.session.categories.flight.spent == 650, "flight cost credited to flight even after TAXIMAP_CLOSED")

	-- 3g. Trainer: TRAINER_SHOW/CLOSED
	nowMono = 1070
	Send("TRAINER_SHOW")
	money = money - 9000
	Send("PLAYER_MONEY")
	Send("TRAINER_CLOSED")
	assert(P.session.categories.trainer.spent == 9000, "trainer cost credited to trainer")

	-- 3h. Other fallback (trade etc.)
	nowMono = 1090
	money = money + 1000
	Send("PLAYER_MONEY")
	assert(P.session.categories.other.earned == 1000, "unattributed trade credited to other")

	-- Ledger invariant: sum of categories == session totals, and Gold/hour after 30 minutes
	nowMono = 2800 -- 1800 s = 0.5 h elapsed
	local sum = mod.SessionSummary(P.session, nowMono)
	local catEarned, catSpent = 0, 0
	for _, row in ipairs(sum.rows) do
		catEarned = catEarned + row.earned
		catSpent = catSpent + row.spent
	end
	assert(catEarned == sum.earned and catSpent == sum.spent and #sum.rows == 7,
		"all 7 categories balanced against session totals")
	assert(sum.earned == 36500 and sum.spent == 15850 and sum.net == 20650, "exact session earned/spent/net")
	assert(math.abs(sum.rate - (20650 * 2)) < 0.01, "gold per hour computed accurately after warmup")
	assert(mod.db.characters["Helaku-Forever"].copper == money, "current character gold synced on PLAYER_MONEY")

	-- Secret value guard: secret GetMoney() must not throw or corrupt state
	local beforeMoney = mod.db.characters["Helaku-Forever"].copper
	local beforeEarned = P.session.earned
	secretVal = 999999
	money = secretVal
	Send("PLAYER_MONEY")
	assert(mod.db.characters["Helaku-Forever"].copper == beforeMoney and P.session.earned == beforeEarned,
		"secret GetMoney ignored safely")
	secretVal = nil
	money = beforeMoney

	-- 4. Shift-gated tooltips + live MODIFIER_STATE_CHANGED refresh
	-- 4a. Bag money area (ItemsMerchant moneyPickup = true)
	local fakeArea = NewFrame("Button")
	mod.db.bagTooltip, mod.db.shiftDetails = true, true
	shiftDown = false
	ns.ShowBagMoneyAreaTooltip(fakeArea)
	local bagNoShift = TipText()
	assert(tipShown and not bagNoShift:find(ns.L.GOLD_ACCOUNT_HEADER, 1, true)
		and not bagNoShift:find(ns.L.GOLD_CAT_LOOT, 1, true),
		"bag money tooltip shows NO extra gold ledger details without Shift by default")

	shiftDown = true
	Send("MODIFIER_STATE_CHANGED", "LCTRL", 1)
	assert(not TipText():find(ns.L.GOLD_ACCOUNT_HEADER, 1, true), "non-Shift modifier does not expand bag tooltip")
	Send("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
	local bagWithShift = TipText()
	assert(bagWithShift:find(ns.L.GOLD_ACCOUNT_HEADER, 1, true)
		and bagWithShift:find("Brannor", 1, true)
		and bagWithShift:find("Thrallik", 1, true)
		and bagWithShift:find(ns.L.GOLD_CAT_LOOT, 1, true)
		and bagWithShift:find(ns.L.GOLD_CAT_QUEST, 1, true)
		and bagWithShift:find(ns.L.GOLD_CAT_AUCTION_MAIL, 1, true)
		and bagWithShift:find(ns.L.GOLD_CAT_MERCHANT_REPAIR, 1, true)
		and bagWithShift:find(ns.L.GOLD_CAT_FLIGHT, 1, true)
		and bagWithShift:find(ns.L.GOLD_CAT_TRAINER, 1, true)
		and bagWithShift:find(ns.L.GOLD_PER_HOUR, 1, true),
		"pressing Shift live-expands bag money tooltip with account gold and all session categories")

	shiftDown = false
	Send("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
	assert(not TipText():find(ns.L.GOLD_ACCOUNT_HEADER, 1, true),
		"releasing Shift live-collapses bag money tooltip back to base lines")

	-- Turning off shiftDetails shows details immediately without Shift
	mod.db.shiftDetails = false
	mod:OnOptionChanged("shiftDetails")
	assert(TipText():find(ns.L.GOLD_ACCOUNT_HEADER, 1, true),
		"disabling shiftDetails shows details without Shift")
	mod.db.shiftDetails = true
	ns.GoldLedgerOnBagMoneyLeave(fakeArea)

	-- 4b. Bag money button (Blizzard MoneyFrame when Items.db.moneyPickup = false)
	local mockBag = NewFrame("Frame")
	local btnOver = true
	local goldBtn = NewFrame("Button")
	goldBtn.IsMouseOver = function() return btnOver end
	mockBag.MoneyFrame = {
		GoldButton = goldBtn,
		SilverButton = NewFrame("Button"),
		CopperButton = NewFrame("Button"),
		showTooltip = false,
	}
	local savedContainers = ContainerFrameContainer.ContainerFrames
	ContainerFrameContainer.ContainerFrames = { mockBag }
	mod.HookAllBagMoneyFrames()
	ContainerFrameContainer.ContainerFrames = savedContainers

	tipShown, tipOwner, tipLines = false, nil, {}
	shiftDown = false
	goldBtn.scripts.OnEnter(goldBtn)
	assert(not tipShown, "bag money button stays quiet without Shift when shiftDetails is on")
	shiftDown = true
	Send("MODIFIER_STATE_CHANGED", "RSHIFT", 1)
	assert(tipShown and TipText():find(ns.L.GOLD_ACCOUNT_HEADER, 1, true),
		"holding RSHIFT on bag money button live-opens GoldLedger tooltip")
	-- Live PLAYER_MONEY while Shift held must not duplicate lines
	local linesBeforeMoney = #tipLines
	money = money + 100
	Send("PLAYER_MONEY")
	assert(#tipLines == linesBeforeMoney, "PLAYER_MONEY refresh does not duplicate bag button tooltip lines")
	-- Mouse moving off without OnLeave prevents phantom reopen on Shift
	btnOver = false
	Send("MODIFIER_STATE_CHANGED", "RSHIFT", 1)
	assert(not tipShown, "mouse leaving bag button without OnLeave clears tooltip instead of phantom reopen")
	btnOver = true
	-- Truncated Blizzard tooltip (showTooltip=true -> CopperButton owner) closes cleanly on OnLeave even if showTooltip turns false
	mockBag.MoneyFrame.showTooltip = true
	mockBag.MoneyFrame.staticMoney = money
	shiftDown = true
	goldBtn.scripts.OnEnter(goldBtn)
	assert(tipShown and tipOwner == mockBag.MoneyFrame.CopperButton, "truncated bag money button uses CopperButton owner")
	mockBag.MoneyFrame.showTooltip = false
	goldBtn.scripts.OnLeave(goldBtn)
	assert(not tipShown, "OnLeave hides CopperButton-owned tooltip even after showTooltip turned false")

	-- 4c. Compact minimap gold display: registered via ns:RegisterDisplay, starts locked, Shift-gated tooltip
	local displayFrame = uv(mod.UpdateFont, "displayFrame")
	assert(displayFrame and displayFrame:IsShown(), "compact minimap gold display created and shown")
	assert(not ns.db.unlocked["M:GoldLedger"], "compact minimap gold display starts locked")
	shiftDown = false
	displayFrame.scripts.OnEnter(displayFrame)
	local dispNoShift = TipText()
	assert(tipShown and dispNoShift:find(ns.L.GOLD_SHIFT_HINT, 1, true)
		and not dispNoShift:find("Brannor", 1, true)
		and not dispNoShift:find(ns.L.GOLD_PER_HOUR, 1, true)
		and not dispNoShift:find(ns.L.GOLD_CAT_LOOT, 1, true),
		"minimap gold display tooltip omits extra details until Shift is held")
	shiftDown = true
	Send("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
	local dispWithShift = TipText()
	assert(dispWithShift:find(ns.L.GOLD_ACCOUNT_HEADER, 1, true)
		and dispWithShift:find("Brannor", 1, true)
		and dispWithShift:find(ns.L.GOLD_PER_HOUR, 1, true),
		"pressing Shift live-expands minimap gold display tooltip")
	shiftDown = false
	Send("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
	local dispAfterRelease = TipText()
	assert(not dispAfterRelease:find("Brannor", 1, true) and not dispAfterRelease:find(ns.L.GOLD_PER_HOUR, 1, true),
		"releasing Shift collapses minimap gold display tooltip")
	displayFrame.scripts.OnLeave(displayFrame)

	mod.db.minimapDisplay = false
	mod:OnOptionChanged("minimapDisplay")
	assert(not displayFrame:IsShown(), "disabling minimapDisplay hides display")
	mod.db.minimapDisplay = true
	mod:OnOptionChanged("minimapDisplay")
	assert(displayFrame:IsShown(), "re-enabling minimapDisplay shows display")

	-- 5. /fp gold slash commands
	printed = {}
	SlashCmdList.FOREVERPLUS("gold")
	local reportText = table.concat(printed, "\n")
	assert(reportText:find("Helaku", 1, true) and reportText:find("Thrallik", 1, true)
		and reportText:find(ns.L.GOLD_CAT_LOOT, 1, true)
		and reportText:find(ns.L.GOLD_CAT_TRAINER, 1, true),
		"/fp gold prints account gold and session breakdown")

	printed = {}
	SlashCmdList.FOREVERPLUS("gold reset")
	assert(P.session.earned == 0 and P.session.spent == 0
		and printed[1] == ns.L.GOLD_SESSION_RESET_DONE, "/fp gold reset clears session")

	printed = {}
	SlashCmdList.FOREVERPLUS("gold entfernen Thrallik")
	assert(mod.db.characters["Thrallik-Forever"] == nil
		and printed[1]:find("Thrallik-Forever", 1, true), "/fp gold entfernen deletes saved alt")

	printed = {}
	SlashCmdList.FOREVERPLUS("gold hilfe")
	assert(printed[1] == ns.L.GOLD_SLASH_HELP, "/fp gold hilfe prints help")

	-- Restore all globals and state
	mod.db.characters = saved.chars
	mod.db.bagTooltip = saved.bagTooltip
	mod.db.minimapDisplay = saved.minimapDisplay
	mod.db.shiftDetails = saved.shiftDetails
	mod.db.showAllRealms = saved.showAllRealms
	mod.db.showSession = saved.showSession
	P.session = saved.session
	GetMoney, GetMoneyString = saved.getMoney, saved.getMoneyString
	GetTime, GetServerTime = saved.getTime, saved.getServerTime
	UnitName, GetRealmName, UnitClass = saved.unitName, saved.realmName, saved.unitClass
	UnitFactionGroup, UnitLevel, UnitOnTaxi = saved.unitFaction, saved.unitLevel, saved.unitOnTaxi
	IsShiftKeyDown, issecretvalue = saved.isShift, saved.isSecret
	C_ClassColor.GetClassColor = saved.classColor
	ns.ParseLootMoney = saved.parseLootMoney
	ns.PrintAlways = saved.printAlways
	GameTooltip.SetOwner, GameTooltip.GetOwner, GameTooltip.IsOwned = saved.tipSetOwner, saved.tipGetOwner, saved.tipIsOwned
	GameTooltip.SetText, GameTooltip.AddLine, GameTooltip.AddDoubleLine = saved.tipSetText, saved.tipAddLine, saved.tipAddDouble
	GameTooltip.Show, GameTooltip.Hide, GameTooltip.IsShown = saved.tipShow, saved.tipHide, saved.tipIsShown
	GameTooltip.ClearLines = saved.tipClearLines
	GameTooltip_SetTitle, GameTooltip_AddBlankLineToTooltip = saved.tipSetTitle, saved.tipAddBlank
	GameTooltip_AddHighlightLine, GameTooltip_AddInstructionLine = saved.tipAddHighlight, saved.tipAddInstr
	print("GoldLedger OK")
end)()
