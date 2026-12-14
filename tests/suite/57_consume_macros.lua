-- Consumable macros: food/drink selection (including zone-bound and zone-buff food
-- such as Westfall Stew), combat switching to health/mana potions & healthstones/mana gems,
-- special items (Troll's Blood, Mageblood, Soulstone, bandages, runes), combat lockdown guard,
-- ignore list, secret values and direct MacroFrame button.
(function()
	local Mod = ns:GetModule("ConsumeMacros")
	assert(Mod, "ConsumeMacros module loaded")
	assert(Mod.db.enabled == false, "ConsumeMacros defaults to disabled so macro slots are not touched unasked")
	assert(Mod.db.preferZone == true, "preferZone defaults to true")
	assert(Mod.db.preferConjured == true, "preferConjured defaults to true")
	assert(Mod.db.preferHealthstone == true, "preferHealthstone defaults to true")
	assert(Mod.db.suggestSpecialBuffs == true, "suggestSpecialBuffs defaults to true")
	assert(Mod.db.useModifiers == true, "useModifiers defaults to true")

	-- Every toggle option must carry new = true.
	local toggleCount = 0
	for _, opt in ipairs(Mod.options) do
		if opt.type == "toggle" then
			toggleCount = toggleCount + 1
			assert(opt.new == true, "option " .. tostring(opt.key) .. " must be marked new = true")
		end
	end
	assert(toggleCount == 6, "expected six ConsumeMacros toggle options")

	local savedContainer = C_Container
	local savedItem = C_Item
	local savedTooltip = C_TooltipInfo
	local savedAuras = C_UnitAuras
	local savedGetNumMacros = GetNumMacros
	local savedGetMacroInfo = GetMacroInfo
	local savedCreateMacro = CreateMacro
	local savedEditMacro = EditMacro
	local savedPickupMacro = PickupMacro
	local savedConstants = Constants
	local savedCombat = InCombatLockdown
	local savedUnitLevel = UnitLevel
	local savedUnitHealthMax = UnitHealthMax
	local savedUnitPowerMax = UnitPowerMax
	local savedRealZone = GetRealZoneText
	local savedZone = GetZoneText
	local savedSubZone = GetSubZoneText
	local savedInstInfo = GetInstanceInfo
	local savedMacroFrame = MacroFrame
	local savedMacroDelete = MacroDeleteButton
	local savedMacroNew = MacroNewButton
	local savedMacroText = MacroFrameText
	local savedSecret = issecretvalue

	local playerLevel = 60
	local maxHealth = 4000
	local maxMana = 5000
	local curZone, curSubZone, curInstType = "Westfall", "Sentinel Hill", "none"
	local inCombat = false
	local activeAuras = {}
	local bags = {}
	local itemDefs = {}
	local charMacros = {}
	local createCalls, editCalls = 0, 0
	local secretValues = {}

	local function AddItem(def)
		itemDefs[def.id] = def
		bags[#bags + 1] = { itemID = def.id, stackCount = def.count or 1 }
	end

	local function ResetBags()
		bags = {}
		itemDefs = {}
	end

	Constants = { MacroConsts = { MAX_ACCOUNT_MACROS = 120, MAX_CHARACTER_MACROS = 30 } }
	UnitLevel = function() return playerLevel end
	UnitHealthMax = function() return maxHealth end
	UnitPowerMax = function() return maxMana end
	GetRealZoneText = function() return curZone end
	GetZoneText = function() return curZone end
	GetSubZoneText = function() return curSubZone end
	GetInstanceInfo = function() return "", curInstType end
	InCombatLockdown = function() return inCombat end
	issecretvalue = function(v) return secretValues[v] == true end

	C_Container = {
		GetContainerNumSlots = function(bag)
			return bag == 0 and #bags or 0
		end,
		GetContainerItemInfo = function(bag, slot)
			if bag ~= 0 then return nil end
			return bags[slot]
		end,
	}
	C_Item = {
		GetItemInfo = function(id)
			local d = itemDefs[id]
			if not d then return nil end
			return d.name, "item:" .. id, 1, d.ilvl or 20, d.reqLevel or 1,
				"Consumable", "Food & Drink", 20, "", 134400, 0,
				d.classID ~= nil and d.classID or 0, d.subclassID ~= nil and d.subclassID or 5
		end,
		GetItemSpell = function(id)
			local d = itemDefs[id]
			if d and d.spellID then
				return d.spellName or d.name, d.spellID
			end
		end,
	}
	C_TooltipInfo = {
		GetBagItem = function(bag, slot)
			if bag ~= 0 then return nil end
			local entry = bags[slot]
			local d = entry and itemDefs[entry.itemID]
			return d and { lines = d.lines } or nil
		end,
	}
	C_UnitAuras = {
		GetAuraDataByIndex = function(_, index)
			return activeAuras[index]
		end,
		GetPlayerAuraBySpellID = function(sid)
			for _, a in ipairs(activeAuras) do
				if a.spellId == sid then return a end
			end
		end,
	}
	GetNumMacros = function()
		return 0, #charMacros
	end
	GetMacroInfo = function(index)
		local m = charMacros[index - 120]
		if m then return m.name, m.icon, m.body end
	end
	CreateMacro = function(name, icon, body, perChar)
		assert(perChar == true, "macros must be character-specific")
		createCalls = createCalls + 1
		charMacros[#charMacros + 1] = { name = name, icon = icon, body = body }
		return 120 + #charMacros
	end
	EditMacro = function(index, name, icon, body)
		editCalls = editCalls + 1
		local m = charMacros[index - 120]
		assert(m, "EditMacro target must exist")
		if name then m.name = name end
		if icon then m.icon = icon end
		if body then m.body = body end
		return index
	end
	local pickedUp
	PickupMacro = function(index) pickedUp = index end

	-- 1. Zone buff food (Westfall Stew) beats stronger plain bread in Westfall when Well Fed is missing,
	--    yields to stronger bread once Well Fed is active, and loses zone priority outside Westfall.
	ResetBags()
	AddItem({
		id = 733, name = "Westfall-Eintopf", reqLevel = 5, subclassID = 5,
		lines = {
			{ leftText = "Westfall-Eintopf" },
			{ leftText = "Benutzen: Stellt im Verlauf von 21 Sek. 234 Punkt(e) Gesundheit wieder her. Ihr müsst beim Essen sitzen bleiben. Wenn Ihr mindestens 10 Sek. mit Essen verbringt, werdet Ihr satt und erhaltet 15 Min. lang 15% Bewegungsgeschwindigkeit, während Ihr Euch in Westfall befindet. Außerdem wird die durch Siege erhaltene Erfahrung um 5% erhöht." },
		},
	})
	AddItem({
		id = 8952, name = "Geröstete Wachtel", reqLevel = 45, subclassID = 5,
		lines = {
			{ leftText = "Geröstete Wachtel" },
			{ leftText = "Benutzen: Stellt im Verlauf von 30 Sek. 2.148 Gesundheit wieder her. Ihr müsst beim Essen sitzen bleiben." },
		},
	})
	AddItem({
		id = 13446, name = "Erheblicher Heiltrank", reqLevel = 45, subclassID = 1,
		lines = {
			{ leftText = "Erheblicher Heiltrank" },
			{ leftText = "Benutzen: Stellt 1.050 bis 1.750 Gesundheit wieder her." },
		},
	})
	AddItem({
		id = 8766, name = "Morgentauwasser", reqLevel = 45, subclassID = 5,
		lines = {
			{ leftText = "Morgentauwasser" },
			{ leftText = "Benutzen: Stellt im Verlauf von 30 Sek. 2.934 Mana wieder her. Ihr müsst beim Trinken sitzen bleiben." },
		},
	})
	AddItem({
		id = 13444, name = "Erheblicher Manatrank", reqLevel = 45, subclassID = 1,
		lines = {
			{ leftText = "Erheblicher Manatrank" },
			{ leftText = "Benutzen: Stellt 1.350 bis 2.250 Mana wieder her." },
		},
	})

	curZone = "Westfall"
	activeAuras = {}
	Mod.db.enabled = true
	Mod.UpdateNow(false)
	assert(createCalls == 2, "created 2 character macros")
	assert(#charMacros == 2, "two character macros stored")
	assert(charMacros[1].icon == 134400, "HP macro uses question mark icon")
	assert(charMacros[1].body:find("item:733", 1, true), "Westfall Stew selected in Westfall without Well Fed: " .. charMacros[1].body)
	assert(charMacros[1].body:find("[combat] item:13446", 1, true), "Major Healing Potion selected in combat")
	assert(charMacros[2].body:find("item:8766", 1, true), "Morning Glory Dew selected for drink")
	assert(charMacros[2].body:find("[combat] item:13444", 1, true), "Major Mana Potion selected in combat")
	assert(#charMacros[1].body <= 255 and #charMacros[2].body <= 255, "macro bodies stay within 255 chars")

	-- Idempotent update does not call EditMacro again when nothing changed.
	local prevEdits = editCalls
	Mod.UpdateNow(false)
	assert(editCalls == prevEdits, "unchanged macro body skips EditMacro")

	-- Once Well Fed is active in Westfall, higher HP food takes over.
	activeAuras = { { spellId = 19705, name = "Satt" } }
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("item:8952", 1, true), "Stronger bread wins in Westfall once Well Fed is active: " .. charMacros[1].body)

	-- Leaving Westfall without Well Fed also picks the stronger normal food.
	activeAuras = {}
	curZone = "Sturmwind"
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("item:8952", 1, true), "Stronger bread wins outside Westfall")

	-- 2. Zone-restricted items (Alterac Valley / Battleground) are excluded outside and preferred inside.
	ResetBags()
	AddItem({
		id = 19307, name = "Alterac-Manna-Keks", reqLevel = 51, subclassID = 5,
		lines = {
			{ leftText = "Alterac-Manna-Keks" },
			{ leftText = "Nur auf Schlachtfeldern benutzbar." },
			{ leftText = "Benutzen: Stellt im Verlauf von 30 Sek. 2.148 Gesundheit und 4.410 Mana wieder her. Ihr müsst beim Essen sitzen bleiben." },
		},
	})
	AddItem({
		id = 1708, name = "Süßer Nektar", reqLevel = 25, subclassID = 5,
		lines = {
			{ leftText = "Süßer Nektar" },
			{ leftText = "Benutzen: Stellt im Verlauf von 27 Sek. 1.344 Mana wieder her. Ihr müsst beim Trinken sitzen bleiben." },
		},
	})
	curZone = "Eisenschmiede"
	curInstType = "none"
	Mod.UpdateNow(false)
	assert(not charMacros[2].body:find("item:19307", 1, true), "BG food excluded outside battlegrounds")
	assert(charMacros[2].body:find("item:1708", 1, true), "normal drink used outside battlegrounds")

	curInstType = "pvp"
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("item:19307", 1, true), "combo BG biscuit used for HP in battleground")
	assert(charMacros[2].body:find("item:19307", 1, true), "combo BG biscuit used for MP in battleground")
	curInstType = "none"

	-- 3. Special items: Troll's Blood, Soulstone, Healthstone, Bandage, Mageblood, Mana Gem, Dark Rune.
	ResetBags()
	AddItem({
		id = 8952, name = "Roasted Quail", reqLevel = 45, subclassID = 5,
		lines = {
			{ leftText = "Roasted Quail" },
			{ leftText = "Use: Restores 2,148 health over 30 sec. Must remain seated while eating." },
		},
	})
	AddItem({
		id = 13446, name = "Major Healing Potion", reqLevel = 45, subclassID = 1,
		lines = {
			{ leftText = "Major Healing Potion" },
			{ leftText = "Use: Restores 1,050 to 1,750 health." },
		},
	})
	AddItem({
		id = 9421, name = "Major Healthstone", reqLevel = 55, subclassID = 8,
		lines = {
			{ leftText = "Major Healthstone" },
			{ leftText = "Conjured Item" },
			{ leftText = "Use: Instantly restores 1200 health." },
		},
	})
	AddItem({
		id = 16896, name = "Major Soulstone", reqLevel = 60, subclassID = 8,
		lines = {
			{ leftText = "Major Soulstone" },
			{ leftText = "Use: Store the target's soul, allowing them to resurrect upon death." },
		},
	})
	AddItem({
		id = 999001, name = "Forever Troll's Blood Tonic", reqLevel = 40, subclassID = 2, spellID = 99911,
		lines = {
			{ leftText = "Forever Troll's Blood Tonic" },
			{ leftText = "Use: Regenerate 18 health every 5 sec for 1 hour." },
		},
	})
	AddItem({
		id = 14530, name = "Heavy Runecloth Bandage", reqLevel = 1, subclassID = 7,
		lines = {
			{ leftText = "Heavy Runecloth Bandage" },
			{ leftText = "Use: Heals 2000 damage over 8 sec." },
		},
	})
	AddItem({
		id = 8008, name = "Mana Ruby", reqLevel = 58, subclassID = 8,
		lines = {
			{ leftText = "Mana Ruby" },
			{ leftText = "Conjured Item" },
			{ leftText = "Use: Restores 1,000 to 1,200 mana." },
		},
	})
	AddItem({
		id = 20520, name = "Dark Rune", reqLevel = 45, subclassID = 8,
		lines = {
			{ leftText = "Dark Rune" },
			{ leftText = "Use: Restores 900 to 1500 mana at the cost of 600 to 1000 health." },
		},
	})
	AddItem({
		id = 20007, name = "Mageblood Potion", reqLevel = 40, subclassID = 2, spellID = 24363,
		lines = {
			{ leftText = "Mageblood Potion" },
			{ leftText = "Use: Regenerate 12 mana per 5 sec for 1 hour." },
		},
	})
	AddItem({
		id = 8766, name = "Morning Glory Dew", reqLevel = 45, subclassID = 5,
		lines = {
			{ leftText = "Morning Glory Dew" },
			{ leftText = "Use: Restores 2,934 mana over 30 sec. Must remain seated while drinking." },
		},
	})

	activeAuras = {}
	Mod.db.suggestSpecialBuffs = true
	Mod.db.preferHealthstone = true
	Mod.UpdateNow(false)

	-- HP macro: Healthstone in combat, bandage on Shift and Major Healing Potion on Alt, Soulstone suggested out of combat,
	-- Roasted Quail still reachable via shift+nocombat, Troll's Blood on Alt (and NOT mistaken for combat heal!).
	assert(charMacros[1].body:find("[combat] item:9421", 1, true), "Healthstone primary in combat: " .. charMacros[1].body)
	local shiftBandagePrefix = "[mod:shift,combat,@target,help,nodead][mod:shift,combat,@player]"
	local shiftBandage = assert(charMacros[1].body:find(shiftBandagePrefix .. " item:14530", 1, true),
		"Shift in combat bandages a living friend or self")
	local altPotion = assert(charMacros[1].body:find("[mod:alt,combat] item:13446", 1, true),
		"Healing potion secondary on Alt in combat")
	assert(shiftBandage < altPotion, "Shift takes priority over Alt in combat")
	assert(#charMacros[1].body <= 255, "Combat shortcuts and out-of-combat suggestions fit the macro limit")
	assert(charMacros[1].body:find("[@target,help,nodead][@player] item:16896", 1, true), "Soulstone uses friendly/self target syntax")
	assert(charMacros[1].body:find("[mod:shift,nocombat] item:8952", 1, true), "Food remains reachable on shift+nocombat when buff suggested")
	assert(charMacros[1].body:find("[mod:alt,nocombat] item:999001", 1, true), "Dynamic Troll's Blood elixir placed on Alt outside combat only")

	-- Without food, the bandage serves as the rest default and the combat Shift action.
	-- Sharing the clause leaves room for the Soulstone shortcut outside combat.
	;(function()
		local allBags = bags
		bags = {}
		local keep = { [9421] = true, [13446] = true, [14530] = true, [16896] = true }
		for _, bagItem in ipairs(allBags) do
			if keep[bagItem.itemID] then bags[#bags + 1] = bagItem end
		end
		Mod.db.suggestSpecialBuffs = false
		Mod.UpdateNow(false)
		local expected = "#showtooltip\n/use "
			.. "[mod:alt,nocombat,@target,help,nodead][mod:alt,nocombat,@player] item:16896; "
			.. "[mod:shift,nocombat] item:9421; [mod:alt,nomod:shift,combat] item:13446; "
			.. "[nomod:shift,combat] item:9421; [@target,help,nodead][@player] item:14530"
		assert(#expected <= 255 and charMacros[1].body == expected,
			"Full food macro preserves both combat healing shortcuts and Alt Soulstone: " .. charMacros[1].body)
		for index, bagItem in ipairs(bags) do
			if bagItem.itemID == 13446 then
				table.remove(bags, index)
				break
			end
		end
		Mod.UpdateNow(false)
		assert(#charMacros[1].body <= 255 and charMacros[1].body:find(" item:16896;", 1, true),
			"Alt Soulstone also fits with only one instant heal")
		bags = allBags
		Mod.db.suggestSpecialBuffs = true
	end)()

	-- Once Soulstone buff is active, missing Troll's Blood becomes the suggested out-of-combat buff.
	activeAuras = { { spellId = 20765, name = "Soulstone Resurrection" } }
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("; item:999001", 1, true), "Missing Troll's Blood suggested once Soulstone is up: " .. charMacros[1].body)
	assert(not charMacros[1].body:find("[combat] item:999001", 1, true), "Troll's Blood is never placed as combat heal")

	-- Once both Soulstone and Troll's Blood buffs are active, food returns to main out-of-combat slot.
	activeAuras = {
		{ spellId = 20765, name = "Soulstone Resurrection" },
		{ spellId = 99911, name = "Forever Troll's Blood Tonic" },
	}
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("; item:8952", 1, true), "Food returns as main out-of-combat action when buffs are up: " .. charMacros[1].body)

	-- Disabling the healthstone preference flips the primary and Alt combat slots.
	Mod.db.preferHealthstone = false
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("[combat] item:13446", 1, true), "Potion primary when preferHealthstone=false")
	assert(charMacros[1].body:find("[mod:alt,combat] item:9421", 1, true), "Healthstone on Alt in combat when preferHealthstone=false")
	Mod.db.preferHealthstone = true

	-- MP macro: Mana Ruby primary in combat, Dark Rune on shift+combat (never treated as HP heal!),
	-- Mageblood suggested out of combat until active, then Morning Glory Dew.
	assert(charMacros[2].body:find("[combat] item:8008", 1, true), "Mana Ruby primary in combat: " .. charMacros[2].body)
	assert(charMacros[2].body:find("[mod:shift,combat] item:20520", 1, true), "Dark Rune secondary on shift+combat")
	assert(charMacros[2].body:find("; item:20007", 1, true), "Missing Mageblood suggested out of combat")
	activeAuras[#activeAuras + 1] = { spellId = 24363, name = "Mageblood Potion" }
	Mod.UpdateNow(false)
	assert(charMacros[2].body:find("; item:8766", 1, true), "Drink returns when Mageblood buff is active")

	-- 4. Red requirement lines, level gate, percentage food and ignore list.
	ResetBags()
	playerLevel = 20
	AddItem({
		id = 9991, name = "Too High Food", reqLevel = 55, subclassID = 5,
		lines = {
			{ leftText = "Too High Food" },
			{ leftText = "Use: Restores 3000 health over 30 sec. Must remain seated while eating." },
		},
	})
	AddItem({
		id = 9992, name = "Red Req Food", reqLevel = 10, subclassID = 5,
		lines = {
			{ leftText = "Red Req Food" },
			{ leftText = "Requires Honored", leftColor = { r = 1, g = 0.1, b = 0.1 } },
			{ leftText = "Use: Restores 2000 health over 30 sec. Must remain seated while eating." },
		},
	})
	AddItem({
		id = 9993, name = "Percent Feast", reqLevel = 1, subclassID = 5,
		lines = {
			{ leftText = "Percent Feast" },
			{ leftText = "Use: Restores 4% health per sec for 25 sec. Must remain seated while eating." },
		},
	})
	AddItem({
		id = 9994, name = "Plain Bread", reqLevel = 5, subclassID = 5,
		lines = {
			{ leftText = "Plain Bread" },
			{ leftText = "Use: Restores 243 health over 18 sec. Must remain seated while eating." },
		},
	})
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("item:9993", 1, true), "Percent food beats plain bread while high-level/red items are excluded: " .. charMacros[1].body)

	Mod.cdb.ignored[9993] = true
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("item:9994", 1, true), "Ignored item is skipped in favour of next best food")
	wipe(Mod.cdb.ignored)
	playerLevel = 60

	-- 5. Combat lockdown queues update via ns.RunOutOfCombat without calling EditMacro in combat.
	inCombat = true
	local editsBeforeCombat = editCalls
	AddItem({
		id = 9995, name = "Combat New Potion", reqLevel = 1, subclassID = 1,
		lines = {
			{ leftText = "Combat New Potion" },
			{ leftText = "Use: Restores 1500 health." },
		},
	})
	Mod.UpdateNow(false)
	assert(editCalls == editsBeforeCombat, "EditMacro must not run during combat lockdown")
	inCombat = false
	for _, fn in ipairs(ns.CorePrivate.regenQueue) do fn() end
	ns.CorePrivate.regenQueue = {}
	assert(charMacros[1].body:find("[combat] item:9995", 1, true), "Queued update applies once combat ends")

	-- 6. Secret values do not error.
	local secretStr = {}
	secretValues[secretStr] = true
	GetRealZoneText = function() return secretStr end
	UnitHealthMax = function() return secretStr end
	activeAuras = { { spellId = secretStr, name = secretStr } }
	local ok = pcall(Mod.UpdateNow, false)
	assert(ok, "Secret values must be handled cleanly without throwing")

	-- 7. German "Punkt(e)" / "Punkte" / shared-amount / color-coded tooltips (real deDE client wording).
	GetRealZoneText = function() return curZone end
	UnitHealthMax = function() return maxHealth end
	ResetBags()
	curZone = "Westfall"
	curInstType = "none"
	activeAuras = {}
	AddItem({
		id = 4542, name = "Feuchtes Maisbrot", reqLevel = 5, subclassID = 5,
		lines = {
			{ leftText = "Feuchtes Maisbrot" },
			{ leftText = "|cff00ff00Benutzen: Stellt im Verlauf von 21 Sek. 243 Punkt(e) Gesundheit wieder her. Ihr müsst beim Essen sitzen bleiben.|r" },
		},
	})
	AddItem({
		id = 858, name = "Geringer Heiltrank", reqLevel = 3, subclassID = 1,
		lines = {
			{ leftText = "Geringer Heiltrank" },
			{ leftText = "Benutzen: Stellt 140 bis 180 Punkt(e) Gesundheit wieder her." },
		},
	})
	AddItem({
		id = 1251, name = "Leinenverband", reqLevel = 1, subclassID = 7,
		lines = {
			{ leftText = "Leinenverband" },
			{ leftText = "Benutzen: Heilt 6 Sek. lang 66 Punkt(e) Schaden." },
		},
	})
	AddItem({
		id = 999002, name = "Verjüngungstrank-Test", reqLevel = 10, subclassID = 1,
		lines = {
			{ leftText = "Verjüngungstrank-Test" },
			{ leftText = "Benutzen: Stellt 450 Punkt(e) Mana und Gesundheit wieder her." },
		},
	})
	AddItem({
		id = 1205, name = "Melonensaft", reqLevel = 15, subclassID = 5,
		lines = {
			{ leftText = "Melonensaft" },
			{ leftText = "Benutzen: Stellt im Verlauf von 21 Sek. insgesamt 435 Mana wieder her. Ihr müsst beim Trinken sitzen bleiben." },
		},
	})
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("item:4542", 1, true), "German Punkt(e) food recognized: " .. charMacros[1].body)
	assert(charMacros[1].body:find("[combat] item:999002", 1, true), "Shared Mana+Health Punkt(e) potion recognized for HP combat: " .. charMacros[1].body)
	local shiftLinen = "[mod:shift,@target,help,nodead][mod:shift,@player] item:1251"
	assert(charMacros[1].body:find(shiftLinen, 1, true),
		"Shift always selects the bandage when it also occupies the out-of-combat Shift slot: " .. charMacros[1].body)
	assert(charMacros[2].body:find("[combat] item:999002", 1, true), "Shared Mana+Health Punkt(e) potion recognized for MP combat: " .. charMacros[2].body)
	assert(charMacros[2].body:find("item:1205", 1, true), "German insgesamt Mana drink recognized: " .. charMacros[2].body)

	-- 7b. Forever non-recipe potion with red disclaimer line, en-dash potion with cooldown text,
	--     and useModifiers = false (safe for Shift/Alt keybinds).
	ResetBags()
	AddItem({
		id = 4542, name = "Feuchtes Maisbrot", reqLevel = 5, subclassID = 5,
		lines = {
			{ leftText = "Feuchtes Maisbrot" },
			{ leftText = "Benutzen: Stellt im Verlauf von 21 Sek. 243 Punkt(e) Gesundheit wieder her. Ihr müsst beim Essen sitzen bleiben." },
		},
	})
	AddItem({
		id = 287967, name = "Geringer Heiltrank", reqLevel = 3, subclassID = 1,
		lines = {
			{ leftText = "Geringer Heiltrank" },
			{ leftText = "Benutzen: Stellt 140 bis 180 Punkt(e) Gesundheit wieder her. (2 Min. Abklingzeit)" },
			{ leftText = "Dieser Trank kann nicht für Berufsrezepte verwendet oder für Quests eingereicht werden.",
				leftColor = { r = 1, g = 0.1, b = 0.1 } },
		},
	})
	AddItem({
		id = 999003, name = "Forever-Heiltrank", reqLevel = 12, subclassID = 2,
		lines = {
			{ leftText = "Forever-Heiltrank" },
			{ leftText = "Benutzen: Stellt 280\226\128\147360 Punkt(e) Gesundheit wieder her. (2 Min. Abklingzeit)" },
		},
	})
	AddItem({
		id = 1251, name = "Leinenverband", reqLevel = 1, subclassID = 7,
		lines = {
			{ leftText = "Leinenverband" },
			{ leftText = "Benutzen: Heilt 6 Sek. lang 66 Punkt(e) Schaden." },
		},
	})
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("[combat] item:999003", 1, true),
		"En-dash potion with cooldown text not misclassified as elixir: " .. charMacros[1].body)

	-- Remove 999003 so 287967 (with red non-recipe notice) must be picked for combat.
	ResetBags()
	AddItem({
		id = 4542, name = "Feuchtes Maisbrot", reqLevel = 5, subclassID = 5,
		lines = {
			{ leftText = "Feuchtes Maisbrot" },
			{ leftText = "Benutzen: Stellt im Verlauf von 21 Sek. 243 Punkt(e) Gesundheit wieder her. Ihr müsst beim Essen sitzen bleiben." },
		},
	})
	AddItem({
		id = 287967, name = "Geringer Heiltrank", reqLevel = 3, subclassID = 1,
		lines = {
			{ leftText = "Geringer Heiltrank" },
			{ leftText = "Benutzen: Stellt 140 bis 180 Punkt(e) Gesundheit wieder her. (2 Min. Abklingzeit)" },
			{ leftText = "Dieser Trank kann nicht für Berufsrezepte verwendet oder für Quests eingereicht werden.",
				leftColor = { r = 1, g = 0.1, b = 0.1 } },
		},
	})
	AddItem({
		id = 1251, name = "Leinenverband", reqLevel = 1, subclassID = 7,
		lines = {
			{ leftText = "Leinenverband" },
			{ leftText = "Benutzen: Heilt 6 Sek. lang 66 Punkt(e) Schaden." },
		},
	})
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("[combat] item:287967", 1, true),
		"Forever non-recipe healing potion not blocked by red disclaimer: " .. charMacros[1].body)

	Mod.db.useModifiers = false
	Mod.UpdateNow(false)
	assert(charMacros[1].body == "#showtooltip\n/use [combat] item:287967; item:4542",
		"useModifiers=false builds clean combat/nocombat macro: " .. charMacros[1].body)

	Mod.db.useModifiers = true

	-- Tooltip analysis is cached: repeated scans in the same context read no tooltip,
	-- a context change (zone) or a manual update rereads them.
	;(function()
		local realGetBagItem = C_TooltipInfo.GetBagItem
		local tooltipReads = 0
		C_TooltipInfo.GetBagItem = function(...)
			tooltipReads = tooltipReads + 1
			return realGetBagItem(...)
		end
		Mod.UpdateNow(false)
		tooltipReads = 0
		Mod.UpdateNow(false)
		assert(tooltipReads == 0, "unchanged context reuses cached tooltip analysis: " .. tooltipReads)
		assert(charMacros[1].body:find("[combat] item:287967", 1, true), "cached analysis keeps selection")
		bags[2].stackCount = 7
		Mod.UpdateNow(false)
		assert(tooltipReads == 0, "stack count change reuses cached analysis")
		assert(Mod.ScanBags()[2].count == 7 or Mod.ScanBags()[1].count == 7, "cached item carries current count")
		-- Subzones and maximum health change often (riding, buffs): the tooltips stay cached,
		-- but values given in percent follow the new maximum.
		AddItem({
			id = 990001, name = "Prozentbrot", subclassID = 5,
			lines = {
				{ leftText = "Prozentbrot" },
				{ leftText = "Benutzen: Stellt im Verlauf von 20 Sek. 20% Eurer Gesundheit wieder her. Ihr müsst beim Essen sitzen bleiben." },
			},
		})
		local function FoodOf(id)
			for _, item in ipairs(Mod.ScanBags()) do
				if item.itemID == id then
					return item.food
				end
			end
		end
		Mod.UpdateNow(false)
		local foodBefore = FoodOf(990001)
		tooltipReads = 0
		local savedSubZone2, savedMaxHealth2 = curSubZone, maxHealth
		curSubZone = "Kloster von Nordhain"
		maxHealth = maxHealth + 1000
		Mod.UpdateNow(false)
		local foodAfter = FoodOf(990001)
		assert(tooltipReads == 0, "subzone and max health changes reuse the tooltips: " .. tooltipReads)
		assert(foodBefore and foodAfter == foodBefore + 200,
			"percent food follows the new max health: " .. tostring(foodBefore) .. " -> " .. tostring(foodAfter))
		curSubZone, maxHealth = savedSubZone2, savedMaxHealth2
		tooltipReads = 0
		playerLevel = playerLevel + 1
		Mod.UpdateNow(false)
		assert(tooltipReads == #bags, "level change rereads every tooltip: " .. tooltipReads)
		playerLevel = playerLevel - 1
		Mod.UpdateNow(false)
		tooltipReads = 0
		curZone = "Dämmerwald"
		Mod.UpdateNow(false)
		assert(tooltipReads == #bags, "zone change rereads every tooltip: " .. tooltipReads)
		tooltipReads = 0
		Mod.UpdateNow(true)
		assert(tooltipReads == #bags, "manual update rereads every tooltip: " .. tooltipReads)
		tooltipReads = 0
		Mod:SKILL_LINES_CHANGED()
		Mod.UpdateNow(false)
		assert(tooltipReads == #bags, "skill change rereads every tooltip: " .. tooltipReads)
		C_TooltipInfo.GetBagItem = realGetBagItem
	end)()

	-- Losing the last healing potion in combat leaves the macro protected until combat ends.
	table.remove(bags, #bags) -- Remove the percentage food added by the cache test.
	Mod.db.useModifiers = false
	Mod.UpdateNow(false)
	inCombat = true
	table.remove(bags, 2)
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("[combat] item:287967", 1, true), "Last potion remains configured during combat lockdown")
	inCombat = false
	for _, fn in ipairs(ns.CorePrivate.regenQueue) do fn() end
	ns.CorePrivate.regenQueue = {}
	assert(charMacros[1].body == "#showtooltip\n/use [combat,@player] item:1251; item:4542",
		"Bandage self-heal takes over after combat even without modifiers: " .. charMacros[1].body)

	Mod.db.useModifiers = true
	Mod.UpdateNow(false)
	assert(charMacros[1].body == "#showtooltip\n/use " .. shiftLinen .. "; [combat,@player] item:1251; item:4542",
		"Shift keeps friendly targeting while automatic bandage targets self and food works out of combat")
	AddItem({ id = 11951, name = "Whipper Root Tuber", subclassID = 8, lines = {
		{ leftText = "Use: Restores 700 to 900 health." },
	} })
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("[combat] item:11951", 1, true), "Non-potion combat heals also take priority over the automatic bandage")
	AddItem({ id = 5512, name = "Minor Healthstone", subclassID = 8, lines = {
		{ leftText = "Use: Instantly restores 100 health." },
	} })
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("[combat] item:5512", 1, true), "Healthstone preference applies even to a stronger non-potion heal")
	table.remove(bags, 2)
	Mod.UpdateNow(false)
	assert(charMacros[1].body:find("[mod:shift,combat] item:11951", 1, true), "Without a bandage the second combat heal stays on Shift")

	-- Forever "nutritious" food whose Well Fed buff is fishing skill (Stoppelfühlerwels, item 4593)
	-- is never the rest food while other food is there, even with more health; alone it is a last resort.
	;(function()
		ResetBags()
		AddItem({
			id = 4593, name = "Stoppelfühlerwels", reqLevel = 15, subclassID = 5,
			lines = {
				{ leftText = "Stoppelfühlerwels" },
				{ leftText = "Benutzen: Stellt im Verlauf von 24 Sek. 531 Punkt(e) Gesundheit wieder her. Ihr müsst beim Essen sitzen bleiben. Wenn Ihr mindestens 10 Sek. mit Essen verbringt, werdet Ihr satt und erhaltet 15 Min. lang 8 Angelfertigkeit. Außerdem wird die durch Siege erhaltene Erfahrung um 5% erhöht." },
			},
		})
		AddItem({
			id = 2687, name = "Getrocknete Schweinerippchen", reqLevel = 5, subclassID = 5,
			lines = {
				{ leftText = "Getrocknete Schweinerippchen" },
				{ leftText = "Benutzen: Stellt im Verlauf von 21 Sek. 243 Punkt(e) Gesundheit wieder her. Ihr müsst beim Essen sitzen bleiben." },
			},
		})
		curZone = "Brachland"
		Mod.UpdateNow(false)
		local body = charMacros[1].body
		assert(body:find("item:2687", 1, true) and not body:find("item:4593", 1, true),
			"fishing-skill food is not suggested while other food is in the bags: " .. body)
		ResetBags()
		AddItem({
			id = 4593, name = "Stoppelfühlerwels", reqLevel = 15, subclassID = 5,
			lines = {
				{ leftText = "Stoppelfühlerwels" },
				{ leftText = "Benutzen: Stellt im Verlauf von 24 Sek. 531 Punkt(e) Gesundheit wieder her. Ihr müsst beim Essen sitzen bleiben. Wenn Ihr mindestens 10 Sek. mit Essen verbringt, werdet Ihr satt und erhaltet 15 Min. lang 8 Angelfertigkeit. Außerdem wird die durch Siege erhaltene Erfahrung um 5% erhöht." },
			},
		})
		Mod.UpdateNow(false)
		assert(charMacros[1].body:find("item:4593", 1, true), "fishing-skill food remains the last resort: " .. charMacros[1].body)
		Mod.ClearAnalysisCache()
	end)()

	-- Drive the real event path with a frame queue and simulated tooltip costs.
	;(function()
		local savedTimer, savedNext, savedClock = ns.NewTimer, ns.NextFrame, debugprofilestop
		local savedSlots, savedTip = C_Container.GetContainerItemInfo, C_TooltipInfo.GetBagItem
		local timer, frames, now, reads = nil, {}, 0, 0
		ns.NewTimer = function(_, _, fn)
			timer = { fn = fn, Cancel = function(self) self.cancelled = true end }
			return timer
		end
		ns.NextFrame = function(_, fn) frames[#frames + 1] = fn end
		debugprofilestop = function() return now end
		C_Container.GetContainerItemInfo = function(...)
			reads, now = reads + 1, now + 0.05
			return savedSlots(...)
		end
		C_TooltipInfo.GetBagItem = function(...)
			now = now + 0.35
			return savedTip(...)
		end
		local function RunTimer()
			local current = timer
			timer = nil
			if current and not current.cancelled then current.fn() end
		end
		local function RunFrame()
			local current = frames
			frames = {}
			for _, fn in ipairs(current) do fn() end
		end
		local function DrainFrames()
			for _ = 1, 30 do
				if #frames == 0 then return end
				local start = now
				RunFrame()
				assert(now - start <= 1.21, "bag work yields after 0.8 ms plus at most one slot")
			end
			assert(#frames == 0, "the automatic scan finished")
		end

		ResetBags()
		for id = 990010, 990024 do
			AddItem({ id = id, name = "Food " .. id,
				lines = { { leftText = "Use: Restores 100 health over 20 sec. Must remain seated while eating." } } })
		end
		Mod.ClearAnalysisCache()
		Mod:BAG_UPDATE_DELAYED()
		local firstTimer = timer
		Mod:GET_ITEM_INFO_RECEIVED("GET_ITEM_INFO_RECEIVED", 1234567, true)
		assert(timer == firstTimer and not timer.cancelled, "unrelated item loads leave the pending scan alone")
		RunTimer()
		local edits = editCalls
		RunFrame()
		assert(reads > 0 and reads < #bags and editCalls == edits, "a cold scan spans frames and waits before editing")
		ResetBags()
		bags[1] = { itemID = 5232, stackCount = 1 }
		Mod:BAG_UPDATE("BAG_UPDATE", 0)
		DrainFrames()
		assert(editCalls == edits, "a bag change cancels the partial scan before BAG_UPDATE_DELAYED")
		Mod:BAG_UPDATE_DELAYED()
		RunTimer()
		DrainFrames()
		Mod:GET_ITEM_INFO_RECEIVED("GET_ITEM_INFO_RECEIVED", 5232, false)
		assert(not timer, "a failed request does not schedule another scan")
		itemDefs[5232] = { id = 5232, name = "Minor Soulstone", lines = { { leftText = "Minor Soulstone" } } }
		Mod:GET_ITEM_INFO_RECEIVED("GET_ITEM_INFO_RECEIVED", 5232, true)
		assert(timer, "arriving data for a bag item schedules a fresh scan")
		RunTimer()
		DrainFrames()
		assert(charMacros[1].body:find("item:5232", 1, true), "the loaded soulstone is selected")
		reads = 0
		activeAuras = { { spellId = 20765, name = "Soulstone Resurrection" } }
		Mod:UNIT_AURA("UNIT_AURA", "player")
		RunTimer()
		assert(reads == 0 and not charMacros[1].body:find("item:5232", 1, true),
			"aura changes rerank available items without scanning the bags")
		activeAuras = {}

		Mod:BAG_UPDATE_DELAYED()
		RunTimer()
		edits = editCalls
		inCombat = true
		RunFrame()
		assert(editCalls == edits and reads == 0 and #frames == 0, "combat stops the pending scan before any reads or writes")
		inCombat = false
		for _, fn in ipairs(ns.CorePrivate.regenQueue) do fn() end
		ns.CorePrivate.regenQueue = {}
		assert(timer, "combat end reschedules the automatic scan")
		RunTimer()
		DrainFrames()
		assert(charMacros[1].body:find("item:5232", 1, true), "the scan updates the macros after combat")

		-- An explicit ignore change must take precedence over an already queued automatic update.
		Mod:UNIT_AURA("UNIT_AURA", "player")
		inCombat = true
		RunTimer()
		Mod.cdb.ignored[5232] = true
		Mod.UpdateNow(false)
		inCombat = false
		for _, fn in ipairs(ns.CorePrivate.regenQueue) do fn() end
		ns.CorePrivate.regenQueue = {}
		assert(not charMacros[1].body:find("item:5232", 1, true), "queued automatic work respects the new ignore list")
		Mod.cdb.ignored[5232] = nil

		Mod:BAG_UPDATE_DELAYED()
		RunTimer()
		reads = 0
		Mod.db.enabled = false
		Mod:OnOptionChanged("enabled", false)
		RunFrame()
		assert(reads == 0, "disabling the feature cancels a pending scan")
		Mod.db.enabled = true
		C_Container.GetContainerItemInfo, C_TooltipInfo.GetBagItem = savedSlots, savedTip
		ns.NewTimer, ns.NextFrame, debugprofilestop = savedTimer, savedNext, savedClock
	end)()

	-- Diagnose helper runs cleanly without error.
	assert(pcall(Mod.Diagnose), "Diagnose prints cleanly")

	-- 8. Direct MacroFrame button builds cleanly.
	MacroFrame = CreateFrame("Frame", "TestMacroFrame", UIParent)
	MacroDeleteButton = CreateFrame("Button", "TestMacroDelete", MacroFrame)
	MacroNewButton = CreateFrame("Button", "TestMacroNew", MacroFrame)
	MacroFrameText = CreateFrame("EditBox", "TestMacroText", MacroFrame)
	Mod.SetupMacroFrameButton()
	assert(_G.ForeverPlusConsumeMacrosButton, "Supply button created directly inside MacroFrame")
	assert(pickedUp == nil, "no macro picked up until clicked")

	-- 9. Secret auras never raise Lua errors in ReadActiveBuffs or HasItemBuff.
	do
		local savedSecrets = rawget(_G, "C_Secrets")
		local savedGetByIdx, savedGetBySpell = C_UnitAuras.GetAuraDataByIndex, C_UnitAuras.GetPlayerAuraBySpellID
		local auraCalls = 0
		C_UnitAuras.GetAuraDataByIndex = function()
			auraCalls = auraCalls + 1
			error("GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'ForeverPlus'")
		end
		C_UnitAuras.GetPlayerAuraBySpellID = function()
			auraCalls = auraCalls + 1
			error("GetPlayerAuraBySpellID(): Auras cannot be accessed when secret while tainted by 'ForeverPlus'")
		end
		C_Secrets = { ShouldAurasBeSecret = function() return true end }
		local okSecret = pcall(Mod.UpdateNow, false)
		assert(okSecret and auraCalls == 0,
			"ConsumeMacros skips C_UnitAuras completely while C_Secrets.ShouldAurasBeSecret() is true")
		C_Secrets = { ShouldAurasBeSecret = function() return false end }
		local okRace, buffsRace = pcall(ns.ConsumeMacrosPrivate.ReadActiveBuffs)
		assert(okRace and buffsRace and buffsRace.secret == true,
			"ReadActiveBuffs catches secret-aura errors even if ShouldAurasBeSecret returned false")
		C_Secrets = savedSecrets
		C_UnitAuras.GetAuraDataByIndex, C_UnitAuras.GetPlayerAuraBySpellID = savedGetByIdx, savedGetBySpell
	end

	-- Restore harness globals and module defaults.
	Mod.db.enabled = false
	Mod.OnOptionChanged(Mod, "enabled", false)
	C_Container = savedContainer
	C_Item = savedItem
	C_TooltipInfo = savedTooltip
	C_UnitAuras = savedAuras
	GetNumMacros = savedGetNumMacros
	GetMacroInfo = savedGetMacroInfo
	CreateMacro = savedCreateMacro
	EditMacro = savedEditMacro
	PickupMacro = savedPickupMacro
	Constants = savedConstants
	InCombatLockdown = savedCombat
	UnitLevel = savedUnitLevel
	UnitHealthMax = savedUnitHealthMax
	UnitPowerMax = savedUnitPowerMax
	GetRealZoneText = savedRealZone
	GetZoneText = savedZone
	GetSubZoneText = savedSubZone
	GetInstanceInfo = savedInstInfo
	MacroFrame = savedMacroFrame
	MacroDeleteButton = savedMacroDelete
	MacroNewButton = savedMacroNew
	MacroFrameText = savedMacroText
	issecretvalue = savedSecret

	print("consume macros OK")
end)()
