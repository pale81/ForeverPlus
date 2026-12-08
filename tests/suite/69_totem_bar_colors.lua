(function()
	local visuals = ns:GetModule("Visuals")
	local db = visuals.db

	-- Option defaults and metadata
	assert(visuals.defaults.totemBarColors == true, "totemBarColors defaults on")
	local foundOption
	for _, opt in ipairs(visuals.options) do
		if opt.key == "totemBarColors" then
			foundOption = opt
			break
		end
	end
	assert(foundOption and foundOption.new == true, "totemBarColors option exists with new = true")

	local savedClass = UnitClass
	local savedSecret = issecretvalue
	local savedSecretsAPI = rawget(_G, "C_Secrets")
	local savedActionBar = rawget(_G, "C_ActionBar")
	local savedIsSpellUsable = C_Spell.IsSpellUsable
	local savedIsSpellInRange = C_Spell.IsSpellInRange
	local savedGetSpellDesc = C_Spell.GetSpellDescription
	local savedGetPowerCost = C_Spell.GetSpellPowerCost
	local savedIsSpellKnown = C_SpellBook and C_SpellBook.IsSpellKnown
	local savedGetActionInfo = GetActionInfo
	local savedHook = hooksecurefunc
	local savedUnitPosition = rawget(_G, "UnitPosition")
	local savedCheckInteract = rawget(_G, "CheckInteractDistance")
	local savedUnitExists = rawget(_G, "UnitExists")
	local savedUnitCanAttack = rawget(_G, "UnitCanAttack")
	local savedUnitIsDead = rawget(_G, "UnitIsDead")
	local savedUnitPower = UnitPower
	local savedGetTotemInfo = rawget(_G, "GetTotemInfo")
	local savedGetTime = GetTime
	local savedInCombat = InCombatLockdown
	local savedNewTicker = ns.NewTicker
	local savedMapPos = C_Map and C_Map.GetPlayerMapPosition
	local savedGetUnitAuras = C_UnitAuras and C_UnitAuras.GetUnitAuras
	local savedSummon = MultiCastSummonSpellButton
	local savedBarFrame = rawget(_G, "MultiCastActionBarFrame")
	local savedRangeFrame = rawget(_G, "ActionBarButtonRangeCheckFrame")
	local savedBarUpdate = rawget(_G, "MultiCastActionBarFrame_Update")
	local savedPageChange = rawget(_G, "ChangeMultiCastActionPage")
	local savedSummonUpdate = rawget(_G, "MultiCastSummonSpellButton_Update")
	local savedPages = rawget(_G, "NUM_MULTI_CAST_PAGES")
	local savedPerPage = rawget(_G, "NUM_MULTI_CAST_BUTTONS_PER_PAGE")
	local savedButtons = {}
	for i = 1, 12 do
		savedButtons[i] = rawget(_G, "MultiCastActionButton" .. i)
	end
	local savedDb = {
		totemBarColors = db.totemBarColors,
		actionColors = db.actionColors,
		colorRange = db.colorRange,
		colorMana = db.colorMana,
		colorUnusable = db.colorUnusable,
	}

	local secret = {}
	issecretvalue = function(v) return v == secret end
	C_Secrets = { ShouldAurasBeSecret = function() return false end }

	hooksecurefunc = function(tbl, name, fn)
		if type(tbl) == "string" then
			name, fn, tbl = tbl, name, _G
		end
		local orig = tbl[name]
		tbl[name] = function(...)
			if orig then orig(...) end
			fn(...)
		end
	end

	local now = 1000
	local inCombat = false
	local playerX, playerY, playerMap = 100, 100, 1
	local playerMana = 500
	local targetHostile = false
	local targetIn10 = false
	local rangeChecks = {}
	local rangeStates = {}
	local usableStates = {}
	local spellUsable = {}
	local spellRange = {}
	local spellDescs = {}
	local spellCosts = {
		[8075] = 60, -- Strength of Earth
		[3599] = 50, -- Searing Totem
		[2484] = 40, -- Earthbind Totem
		[5394] = 40, -- Healing Stream
	}
	local slotSpells = {
		[133] = 3599, -- Fire slot 1: Searing Totem (20 yd offensive)
		[134] = 8075, -- Earth slot 2: Strength of Earth (20 yd buff)
		[137] = 2484, -- Earth slot 2 on page 2: Earthbind Totem (10 yd offensive)
		[138] = 5394, -- Water slot 3 on page 2: Healing Stream (20 yd buff)
	}
	local activeTotems = {} -- totemSlot -> { have, name, start, duration, icon }
	local playerAuras = {}
	local activeTicker

	GetTime = function() return now end
	InCombatLockdown = function() return inCombat end
	UnitPosition = function()
		if not playerX then return nil end
		return playerY, playerX, 0, playerMap
	end
	CheckInteractDistance = function(_, dist)
		if dist == 3 then return targetIn10 end
		return false
	end
	UnitExists = function(u) return u == "target" and targetHostile end
	UnitCanAttack = function(_, u) return u == "target" and targetHostile end
	UnitIsDead = function() return false end
	UnitPower = function() return playerMana end
	GetTotemInfo = function(slot)
		local t = activeTotems[slot]
		if t then
			return t[1], t[2], t[3], t[4], t[5]
		end
		return false, "", 0, 0, nil
	end
	ns.NewTicker = function(_, _, fn)
		local handle = {
			fn = fn,
			cancelled = false,
			Cancel = function(self) self.cancelled = true end,
		}
		activeTicker = handle
		return handle
	end
	if C_UnitAuras then
		C_UnitAuras.GetUnitAuras = function() return playerAuras end
	end

	C_ActionBar = setmetatable({
		EnableActionRangeCheck = function(slot, enable)
			rangeChecks[slot] = enable
		end,
		IsActionInRange = function(slot)
			return rangeStates[slot]
		end,
		IsUsableAction = function(slot)
			local state = usableStates[slot]
			if state then
				return state[1], state[2]
			end
			return true, false
		end,
	}, { __index = savedActionBar })
	C_Spell.IsSpellUsable = function(spellID)
		local state = spellUsable[spellID]
		if state then
			return state[1], state[2]
		end
		return true, false
	end
	C_Spell.IsSpellInRange = function(spellID)
		return spellRange[spellID]
	end
	C_Spell.GetSpellDescription = function(spellID)
		return spellDescs[spellID]
	end
	C_Spell.GetSpellPowerCost = function(spellID)
		local cost = spellCosts[spellID]
		if cost then
			return { { type = Enum.PowerType.Mana, cost = cost, minCost = cost } }
		end
		return {}
	end
	if C_SpellBook then
		C_SpellBook.IsSpellKnown = function(spellID)
			return spellID == 8045 -- Earth Shock Rank 3
		end
	end
	GetActionInfo = function(slot)
		local id = slotSpells[slot]
		if id then
			return "spell", id
		end
	end

	NUM_MULTI_CAST_PAGES = 2
	NUM_MULTI_CAST_BUTTONS_PER_PAGE = 2

	local function MakeTotemButton(slot, totemSlot, visible)
		local btn = NewFrame("CheckButton")
		btn.action = slot
		btn.icon = NewFrame("Texture")
		btn.icon.SetDesaturated = function(self, d) self.desaturated = d end
		btn.UpdateUsable = function() end
		btn.slotButton = { GetID = function() return totemSlot end }
		btn:SetShown(visible)
		return btn
	end

	local barFrame = NewFrame("Frame")
	barFrame:Show()
	MultiCastActionBarFrame = barFrame
	local b1 = MakeTotemButton(133, 1, true)  -- Fire: Searing Totem (20 yd)
	local b2 = MakeTotemButton(134, 2, true)  -- Earth: Strength of Earth (20 yd buff)
	local b3 = MakeTotemButton(137, 2, false) -- Page 2 Earth: Earthbind Totem (10 yd)
	local b4 = MakeTotemButton(138, 3, false) -- Page 2 Water: Healing Stream (20 yd buff)
	rawset(_G, "MultiCastActionButton1", b1)
	rawset(_G, "MultiCastActionButton2", b2)
	rawset(_G, "MultiCastActionButton3", b3)
	rawset(_G, "MultiCastActionButton4", b4)
	for i = 5, 12 do
		rawset(_G, "MultiCastActionButton" .. i, nil)
	end

	local summon = NewFrame("CheckButton")
	summon.icon = NewFrame("Texture")
	summon.spellId = 66842
	MultiCastSummonSpellButton = summon

	MultiCastActionBarFrame_Update = function() end
	ChangeMultiCastActionPage = function(page)
		local showPage1 = page == 1
		b1:SetShown(showPage1)
		b2:SetShown(showPage1)
		b3:SetShown(not showPage1)
		b4:SetShown(not showPage1)
		summon.spellId = showPage1 and 66842 or 66843
	end
	MultiCastSummonSpellButton_Update = function() end

	-- Non-shaman stays inactive
	UnitClass = function() return "Warrior", "WARRIOR" end
	db.totemBarColors = true
	db.actionColors, db.colorRange, db.colorMana, db.colorUnusable = true, true, true, true
	visuals:OnOptionChanged("totemBarColors")
	assert(rangeChecks[133] == nil and rangeChecks[134] == nil, "non-shaman does not enable totem range checks")

	-- Shaman enables watcher, hooks, and range check only for visible page 1 buttons
	UnitClass = function() return "Shaman", "SHAMAN" end
	usableStates[133] = { false, true }  -- OOM
	usableStates[134] = { false, false } -- Unusable
	spellUsable[66842] = { false, true } -- Call of the Elements OOM
	visuals:OnOptionChanged("totemBarColors")

	local watch = assert(uv(ns.VisualsPrivate.UpdateTotemBarWatch, "watch"), "totem bar watcher created for shaman")
	local onEvent = watch:GetScript("OnEvent")

	assert(rangeChecks[133] == true and rangeChecks[134] == true, "visible totem buttons enable range check")
	assert(rangeChecks[137] == nil and rangeChecks[138] == nil, "hidden page totem buttons do not enable range check")
	assert(b1.icon.vertexColor[1] == 0.5 and b1.icon.vertexColor[3] == 1, "OOM totem button turns blue")
	assert(b2.icon.vertexColor[1] == 0.4 and b2.icon.vertexColor[3] == 0.4, "unusable totem button turns grey")
	assert(summon.icon.vertexColor[1] == 0.5 and summon.icon.vertexColor[3] == 1, "OOM Call of the Elements turns blue")
	assert(activeTicker == nil, "no range polling ticker while idle without totems or hostile target")

	-- Combined mana cost on Call of the Elements (Searing 50 + Strength of Earth 60 = 110 mana)
	usableStates[133] = { true, false }
	usableStates[134] = { true, false }
	spellUsable[66842] = { true, false }
	playerMana = 80 -- enough for each single totem, but below combined 110!
	onEvent(watch, "UNIT_POWER_UPDATE", "player", "MANA")
	assert(summon.icon.vertexColor[1] == 0.5 and summon.icon.vertexColor[3] == 1,
		"Call of the Elements turns blue when mana is below combined cost of visible totems")
	playerMana = 120
	onEvent(watch, "UNIT_POWER_UPDATE", "player", "MANA")
	assert(summon.icon.vertexColor[1] == 1 and summon.icon.vertexColor[2] == 1 and summon.icon.vertexColor[3] == 1,
		"Call of the Elements returns to white when mana covers combined cost")

	-- ACTION_USABLE_CHANGED updates matching totem button
	onEvent(watch, "ACTION_USABLE_CHANGED", { { slot = 133, usable = true, noMana = false }, { slot = 134, usable = true, noMana = false } })
	assert(b1.icon.vertexColor[1] == 1 and b2.icon.vertexColor[1] == 1, "usable totem buttons are white")

	-- 1) Hostile target range for offensive totems (Searing Totem 20 yd via Earth Shock probe)
	targetHostile = true
	spellRange[8045] = false -- target > 20 yd
	onEvent(watch, "PLAYER_TARGET_CHANGED")
	assert(activeTicker and not activeTicker.cancelled, "range ticker starts when targeting hostile mob")
	assert(b1.icon.vertexColor[1] == 0.8 and b1.icon.vertexColor[2] == 0.1,
		"Searing Totem turns red when hostile target is out of 20 yd shock range")
	assert(b2.icon.vertexColor[1] == 1 and b2.icon.vertexColor[2] == 1,
		"Strength of Earth buff totem does not turn red for distant hostile target")
	spellRange[8045] = true -- target moves within 20 yd
	activeTicker.fn()
	assert(b1.icon.vertexColor[1] == 1 and b1.icon.vertexColor[2] == 1,
		"Searing Totem returns to white once target enters 20 yd")

	-- Clearing target stops ticker when no totems are placed
	targetHostile = false
	onEvent(watch, "PLAYER_TARGET_CHANGED")
	assert(activeTicker.cancelled, "range ticker stops when target cleared and no totems active")

	-- 2) Placed totem distance in open world (UnitPosition yards)
	playerX, playerY, playerMap = 100, 100, 1
	activeTotems[2] = { true, "Strength of Earth Totem", now, 120, 136023 }
	onEvent(watch, "PLAYER_TOTEM_UPDATE", 2)
	assert(b2.icon.vertexColor[1] == 1, "placed totem is white while standing near it")
	assert(activeTicker and not activeTicker.cancelled, "range ticker starts when totem is placed")

	-- Walk 25 yards away (> 20 yd radius)
	playerX = 125
	activeTicker.fn()
	assert(b2.icon.vertexColor[1] == 0.8 and b2.icon.vertexColor[2] == 0.1,
		"placed Strength of Earth totem turns red when player walks > 20 yd away")

	-- Walk back within 15 yards
	playerX = 115
	activeTicker.fn()
	assert(b2.icon.vertexColor[1] == 1 and b2.icon.vertexColor[2] == 1,
		"placed totem returns to white when player walks back into range")

	-- Totemic Recall clears placed totems and stops ticker
	playerX = 130
	activeTicker.fn()
	assert(b2.icon.vertexColor[1] == 0.8, "red again at 30 yd")
	activeTotems[2] = nil
	onEvent(watch, "UNIT_SPELLCAST_SUCCEEDED", "player", "cast1", 36936)
	assert(b2.icon.vertexColor[1] == 1 and activeTicker.cancelled,
		"Totemic Recall clears placed totem range state and stops ticker")

	-- 3) Dungeon/instance fallback: UnitPosition and C_Map.GetPlayerMapPosition return nil -> buff-totem aura icon check
	playerX, playerY, playerMap = nil, nil, nil
	if C_Map then C_Map.GetPlayerMapPosition = function() return nil end end
	playerAuras = { { icon = 136023 } }
	activeTotems[2] = { true, "Strength of Earth Totem", now, 120, 136023 }
	onEvent(watch, "PLAYER_TOTEM_UPDATE", 2)
	activeTicker.fn() -- observes aura icon while in range
	assert(b2.icon.vertexColor[1] == 1, "buff totem in instance is white while player has its aura")
	now = now + 2.0 -- past grace period
	playerAuras = {} -- walked out of range in dungeon, aura dropped
	activeTicker.fn()
	assert(b2.icon.vertexColor[1] == 0.8 and b2.icon.vertexColor[2] == 0.1,
		"buff totem in instance turns red when its buff aura disappears")
	playerAuras = { { icon = 136023 } }
	activeTicker.fn()
	assert(b2.icon.vertexColor[1] == 1, "buff totem in instance returns to white when aura returns")
	activeTotems[2] = nil
	onEvent(watch, "PLAYER_TOTEM_UPDATE", 2)
	if C_Map then C_Map.GetPlayerMapPosition = savedMapPos end
	playerX, playerY, playerMap = 100, 100, 1

	-- 4) Page 2: 10 yd offensive totem (Earthbind Totem) with CheckInteractDistance + combat safety
	ChangeMultiCastActionPage(2)
	assert(rangeChecks[133] == false and rangeChecks[134] == false, "page switch disables hidden page 1 range checks")
	assert(rangeChecks[137] == true and rangeChecks[138] == true, "page switch enables visible page 2 range checks")
	targetHostile = true
	spellRange[8045] = true -- within 20 yd
	targetIn10 = false      -- but > 10 yd
	inCombat = false
	onEvent(watch, "PLAYER_TARGET_CHANGED")
	assert(b3.icon.vertexColor[1] == 0.8 and b3.icon.vertexColor[2] == 0.1,
		"Earthbind Totem turns red outside combat when target is 10-20 yd away")
	targetIn10 = true
	activeTicker.fn()
	assert(b3.icon.vertexColor[1] == 1, "Earthbind Totem turns white within 10 yd")

	-- In combat, CheckInteractDistance is skipped so Earthbind does not falsely turn red at melee
	inCombat = true
	targetIn10 = false -- Blizzard returns false in combat
	activeTicker.fn()
	assert(b3.icon.vertexColor[1] == 1, "Earthbind Totem stays white in combat when target is within 20 yd")
	spellRange[8045] = false -- target > 20 yd in combat
	activeTicker.fn()
	assert(b3.icon.vertexColor[1] == 0.8, "Earthbind Totem still turns red in combat when target is > 20 yd")
	inCombat = false
	targetHostile = false
	onEvent(watch, "PLAYER_TARGET_CHANGED")

	-- 5) Secret values do not crash and preserve last readable color
	usableStates[137] = { false, true }
	onEvent(watch, "SPELL_UPDATE_USABLE")
	assert(b3.icon.vertexColor[1] == 0.5 and b3.icon.vertexColor[3] == 1, "page 2 OOM totem is blue")
	onEvent(watch, "ACTION_USABLE_CHANGED", secret)
	onEvent(watch, "ACTION_USABLE_CHANGED", { { slot = secret, usable = true, noMana = false } })
	onEvent(watch, "ACTION_RANGE_CHECK_UPDATE", secret, false, true)
	onEvent(watch, "ACTION_RANGE_CHECK_UPDATE", 137, secret, true)
	usableStates[137] = { secret, false }
	onEvent(watch, "SPELL_UPDATE_USABLE")
	assert(b3.icon.vertexColor[1] == 0.5 and b3.icon.vertexColor[3] == 1, "secret usability keeps last readable totem color")

	-- 6) Disabling totemBarColors respects Blizzard-owned ActionBarButtonRangeCheckFrame slots and restores white
	ActionBarButtonRangeCheckFrame = { actions = { [137] = { [b3] = b3 } } }
	db.totemBarColors = false
	visuals:OnOptionChanged("totemBarColors")
	assert(rangeChecks[137] == true, "does not disable range check owned by Blizzard ActionBarButtonRangeCheckFrame")
	assert(rangeChecks[138] == false, "disables range check not owned by Blizzard")
	assert(b3.icon.vertexColor[1] == 1 and b3.icon.vertexColor[2] == 1 and b3.icon.vertexColor[3] == 1,
		"disabling totemBarColors restores totem button to white")
	assert(summon.icon.vertexColor[1] == 1 and summon.icon.vertexColor[2] == 1 and summon.icon.vertexColor[3] == 1,
		"disabling totemBarColors restores summon button to white")

	-- Restore all globals and DB state
	UnitClass = savedClass
	issecretvalue = savedSecret
	rawset(_G, "C_Secrets", savedSecretsAPI)
	rawset(_G, "C_ActionBar", savedActionBar)
	C_Spell.IsSpellUsable = savedIsSpellUsable
	C_Spell.IsSpellInRange = savedIsSpellInRange
	C_Spell.GetSpellDescription = savedGetSpellDesc
	C_Spell.GetSpellPowerCost = savedGetPowerCost
	if C_SpellBook then C_SpellBook.IsSpellKnown = savedIsSpellKnown end
	GetActionInfo = savedGetActionInfo
	hooksecurefunc = savedHook
	rawset(_G, "UnitPosition", savedUnitPosition)
	rawset(_G, "CheckInteractDistance", savedCheckInteract)
	rawset(_G, "UnitExists", savedUnitExists)
	rawset(_G, "UnitCanAttack", savedUnitCanAttack)
	rawset(_G, "UnitIsDead", savedUnitIsDead)
	UnitPower = savedUnitPower
	rawset(_G, "GetTotemInfo", savedGetTotemInfo)
	GetTime = savedGetTime
	InCombatLockdown = savedInCombat
	ns.NewTicker = savedNewTicker
	if C_Map then C_Map.GetPlayerMapPosition = savedMapPos end
	if C_UnitAuras then C_UnitAuras.GetUnitAuras = savedGetUnitAuras end
	MultiCastSummonSpellButton = savedSummon
	rawset(_G, "MultiCastActionBarFrame", savedBarFrame)
	rawset(_G, "ActionBarButtonRangeCheckFrame", savedRangeFrame)
	rawset(_G, "MultiCastActionBarFrame_Update", savedBarUpdate)
	rawset(_G, "ChangeMultiCastActionPage", savedPageChange)
	rawset(_G, "MultiCastSummonSpellButton_Update", savedSummonUpdate)
	rawset(_G, "NUM_MULTI_CAST_PAGES", savedPages)
	rawset(_G, "NUM_MULTI_CAST_BUTTONS_PER_PAGE", savedPerPage)
	for i = 1, 12 do
		rawset(_G, "MultiCastActionButton" .. i, savedButtons[i])
	end
	for k, v in pairs(savedDb) do
		db[k] = v
	end
	visuals:OnOptionChanged("totemBarColors")
	print("totem bar state colors OK")
end)()
