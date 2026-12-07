-- Teleports: cooldown per entry in the teleport menu, formatted without UI, counting down while the menu is open,
-- nothing shown while the game keeps the cooldown secret.
(function()
	local tp = ns:GetModule("Teleports")
	local L = ns.L
	assert(tp.db.cooldowns == true, "cooldowns shown by default")
	local option
	for _, opt in ipairs(tp.options) do
		if opt.key == "cooldowns" then option = opt end
	end
	assert(option and option.new == true and option.parent == "menu", "cooldown option marked new, below the menu")

	-- Remaining seconds: global cooldown and ready count as 0, secret values as unknown.
	local SECRET = {}
	WithMocks({ issecretvalue = function(value) return value == SECRET end }, function()
		assert(tp.Remaining(0, 0, 500) == 0, "no cooldown")
		assert(tp.Remaining(100, 3600, 1000) == 2700, "hearthstone used 900 s ago")
		assert(tp.Remaining(999, 1.5, 1000) == 0, "global cooldown ignored")
		assert(tp.Remaining(100, 600, 1000) == 0, "expired cooldown")
		assert(tp.Remaining(nil, nil, 1000) == 0, "no answer from the game")
		assert(tp.Remaining(SECRET, 3600, 1000) == nil and tp.Remaining(100, SECRET, 1000) == nil, "secret: unknown")
	end)

	-- Text: nothing when ready or unknown, seconds below a minute, minutes rounded up, hours with minutes.
	local Text = tp.CooldownText
	assert(Text(0) == nil and Text(nil) == nil and Text(-3) == nil, "ready or unknown: no text")
	assert(Text(0.2) == L.TELEPORTS_CD_SECONDS:format(1), "last fraction of a second")
	assert(Text(30.2) == L.TELEPORTS_CD_SECONDS:format(31), "seconds round up")
	assert(Text(59.5) == L.TELEPORTS_CD_MINUTES:format(1), "60 s reads as one minute")
	assert(Text(61) == L.TELEPORTS_CD_MINUTES:format(2), "minutes round up")
	assert(Text(3540) == L.TELEPORTS_CD_MINUTES:format(59), "59 minutes")
	assert(Text(3541) == L.TELEPORTS_CD_HOURS:format(1), "full hour without minutes")
	assert(Text(3601) == L.TELEPORTS_CD_HOURS_MINUTES:format(1, 1), "hours and minutes")
	assert(Text(30 * 60 * 60) == L.TELEPORTS_CD_HOURS:format(30), "long cooldowns stay in hours")

	-- Menu: hearthstone row shows bind location and cooldown, counts down while open, stops when closed.
	local now, hearthStart, secret = 1000, 900, false
	local texts, ticker, tick = {}, nil, nil
	-- The harness caches unknown methods as callable mocks (rows made by earlier tests already have one for SetText):
	-- record SetText on new font strings and string calls on cached ones.
	local originalIndex = frameMeta.__index
	local function Index(t, k)
		if k == "SetText" then
			return function(self, value) texts[self] = value end
		end
		return originalIndex(t, k)
	end
	local function Call(_, owner, value)
		if getmetatable(owner) == frameMeta and type(value) == "string" then
			texts[owner] = value
		end
	end
	local function HearthText()
		local bound = L.TELEPORTS_BOUND:format("Orgrimmar")
		for _, value in pairs(texts) do
			if type(value) == "string" and value:sub(1, #bound) == bound then
				return value
			end
		end
	end
	local function Has(wanted)
		for _, value in pairs(texts) do
			if value == wanted then return true end
		end
		return false
	end
	WithMocks({
		GetTime = function() return now end,
		issecretvalue = function(value) return secret and value == hearthStart end,
		IsPlayerSpell = function(id) return id == 556 end,
		InCombatLockdown = function() return false end,
		GetBindLocation = function() return "Orgrimmar" end,
	}, function()
		WithMocks({
			{ frameMeta, "__index", Index },
			{ frameMeta, "__call", Call },
			{ ns, "NewTicker", function(name, delay, fn)
				assert(name == "Teleports: cooldowns" and delay == 1, "measured one-second ticker")
				tick = fn
				ticker = { Cancel = function(self) self.cancelled = true end }
				return ticker
			end },
			{ C_Item, "GetItemCount", function(id) return id == 6948 and 1 or 0 end },
			{ C_Item, "GetItemNameByID", function(id) return "Item" .. id end },
			{ C_Item, "GetItemIconByID", function() return 1 end },
			{ C_Container, "GetItemCooldown", function(id)
				if id == 6948 then return hearthStart, 3600, 1 end
				return 0, 0, 1
			end },
			{ C_Spell, "GetSpellName", function(id) return "Spell" .. id end },
			{ C_Spell, "GetSpellTexture", function() return 2 end },
			{ C_Spell, "GetSpellCooldown", function() return { startTime = 990, duration = 900 } end },
		}, function()
			local menu = _G.ForeverPlusTeleportMenu
			if menu and menu:IsShown() then
				menu:Hide()
			end
			tp:ShowMenu()
			menu = _G.ForeverPlusTeleportMenu
			assert(menu:IsShown(), "menu open")
			local red = function(text) return "|cffff4040" .. text .. "|r" end
			local bound = L.TELEPORTS_BOUND:format("Orgrimmar")
			assert(HearthText() == bound .. "  " .. red(L.TELEPORTS_CD_MINUTES:format(59)),
				"hearthstone keeps its bind location next to the cooldown")
			assert(Has(red(L.TELEPORTS_CD_MINUTES:format(15))), "Astral Recall with its cooldown")

			menu:GetScript("OnShow")(menu)
			assert(tick and not ticker.cancelled, "ticker runs while the menu is open")
			now = 3400
			tick()
			assert(HearthText() == bound .. "  " .. red(L.TELEPORTS_CD_MINUTES:format(19)), "countdown without reopening")
			now = 4600
			tick()
			assert(HearthText() == bound and Has(""), "ready: no cooldown text")

			now, hearthStart, secret = 4700, 4650, true
			tick()
			assert(HearthText() == bound, "secret cooldown: nothing shown, no error")
			secret = false

			tp.db.cooldowns = false
			tick()
			assert(HearthText() == bound and not Has(red(L.TELEPORTS_CD_MINUTES:format(60))), "option off: no cooldowns")
			tp.db.cooldowns = true

			local current = ticker
			menu:Hide()
			menu:GetScript("OnHide")(menu)
			assert(current.cancelled, "ticker stops when the menu closes")
			menu:GetScript("OnShow")(menu)
			assert(ticker ~= current and not ticker.cancelled, "reopening starts a new ticker")
			menu:GetScript("OnHide")(menu)
			assert(ticker.cancelled, "and stops it again")
		end)
	end)
	print("teleport cooldowns OK")
end)()
