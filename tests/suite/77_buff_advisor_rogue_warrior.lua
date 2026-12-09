-- BuffAdvisor, DPSSim, Buffs auto-poisons, action-bar glows and Shift tooltips for Rogue & Warrior.
(function()
	local advisor = ns.BuffAdvisor
	local visuals = ns:GetModule("Visuals")
	local sim = ns:GetModule("DPSSim")
	local tooltipMod = ns:GetModule("Tooltip")
	assert(advisor and ns.WeaponPoisons and ns.WeaponStones, "BuffAdvisorMelee tables loaded")

	local old = {}
	local function MockGlobals(fields)
		for key, value in pairs(fields) do
			if old[key] == nil then old[key] = { rawget(_G, key) } end
			_G[key] = value
		end
	end
	local function RestoreGlobals()
		for key, value in pairs(old) do _G[key] = value[1] end
		wipe(old)
	end

	-- Shared mutable state for Rogue & Warrior scenarios.
	local class, tree, level = "ROGUE", 1, 60
	local stats = { 120, 260, 180, 40, 50 }
	local ap, crit, haste = 900, 25, 0
	local mhSpeed, mhLow, mhHigh, mhSub, mhLoc = 2.6, 200, 260, 7, "INVTYPE_WEAPONMAINHAND"
	local hasOff, ohSpeed, ohLow, ohHigh, ohSub, ohLoc = true, 1.4, 80, 110, 15, "INVTYPE_WEAPONOFFHAND"
	local hasShield, mainEnchant, offEnchant = false, nil, nil
	local activeStance, inCombat, inGroup, resting = nil, false, false, false
	local known, talents, bagCounts = {}, {}, {}

	local spellNames = {
		[5171] = "Slice and Dice", [6774] = "Slice and Dice",
		[399956] = "Mutilate", [1329283] = "Shank",
		[2457] = "Battle Stance", [71] = "Defensive Stance", [2458] = "Berserker Stance",
		[6673] = "Battle Shout", [25289] = "Battle Shout",
		[1160] = "Demoralizing Shout", [11556] = "Demoralizing Shout",
		[7384] = "Overpower", [11585] = "Overpower",
	}
	local itemNames = {
		[8928] = "Instant Poison VI", [20844] = "Deadly Poison V", [10922] = "Wound Poison IV",
		[12404] = "Dense Sharpening Stone", [12643] = "Dense Weightstone",
		[18262] = "Elemental Sharpening Stone", [23122] = "Consecrated Sharpening Stone",
	}
	local weightsByClass = {
		ROGUE = {
			{ AGI = 2.2, AP = 1.0, STR = 1.0, CRIT = 12, STA = 0.2 },
			{ AGI = 2.2, AP = 1.0, STR = 1.0, CRIT = 12, STA = 0.2 },
			{ AGI = 2.2, AP = 1.0, STR = 1.0, CRIT = 12, STA = 0.2 },
		},
		WARRIOR = {
			{ STR = 2.0, AP = 1.0, AGI = 1.2, CRIT = 14, STA = 0.3 },
			{ STR = 2.0, AP = 1.0, AGI = 1.2, CRIT = 14, STA = 0.3 },
			{ STA = 2.0, ARMOR = 0.15, STR = 0.9, AP = 0.4, AGI = 0.8, CRIT = 4 },
		},
	}

	local savedStatWeights = ns.StatWeights
	local savedWeaponSlot = rawget(Enum, "WeaponSlot")
	local savedEnchantType = rawget(Enum, "ItemEnchantType")
	local savedTooltipTypes = Enum.TooltipDataType
	local savedScoreSpec = ns:GetModule("Items").cdb.scoreSpec
	local savedSimContext = sim.cdb.context
	local savedVisualsRogue = visuals.db.rogueRecommendations
	local savedVisualsWarrior = visuals.db.warriorRecommendations
	local savedTipShiftInfo, savedTipBuffAdv = tooltipMod.db.shiftInfo, tooltipMod.db.buffAdvisorInfo
	local savedActionFrames = ActionBarButtonEventsFrame.frames
	local savedBuffsClassDB = ns.BuffsPrivate.classDB
	local savedBuffsClass = ns.BuffsPrivate.playerClass

	ns:GetModule("Items").cdb.scoreSpec = 0
	ns.StatWeights = function() return weightsByClass[class][tree], "Spec " .. tree, tree end
	Enum.WeaponSlot = { MainHand = 0, OffHand = 1, Ranged = 2 }
	Enum.ItemEnchantType = { Temporary = 0, Permanent = 1 }
	Enum.TooltipDataType = { Item = 0, Unit = 2 }

	local function MakeSlotEnchants(enchantID)
		return { { hasEnchant = enchantID ~= nil, enchantID = enchantID } }
	end

	local realCItem = C_Item
	local realCSpell = C_Spell
	local realCUnitAuras = C_UnitAuras
	local realCSpellBook = C_SpellBook
	MockGlobals({
		UnitClass = function() return class, class end,
		UnitLevel = function() return level end,
		UnitStat = function(_, index) return stats[index], stats[index], 0, 0 end,
		UnitAttackPower = function() return ap, 0, 0 end,
		UnitDamage = function() return mhLow, mhHigh, hasOff and ohLow or 0, hasOff and ohHigh or 0, 0, 0, 1 end,
		UnitAttackSpeed = function() return mhSpeed, hasOff and ohSpeed or nil end,
		GetCritChance = function() return crit end,
		GetMeleeHaste = function() return haste end,
		GetSpellBonusDamage = function() return 0 end,
		GetSpellCritChance = function() return 5 end,
		UnitArmor = function() return 2500, 2500 end,
		UnitPowerMax = function() return 100 end,
		InCombatLockdown = function() return inCombat end,
		IsInGroup = function() return inGroup end,
		IsInRaid = function() return false end,
		IsResting = function() return resting end,
		IsSpellKnown = function(id) return known[id] == true end,
		IsPlayerSpell = function(id) return known[id] == true end,
		GetInventoryItemID = function(_, slot)
			if slot == 16 then return 10001 end
			if slot == 17 then return (hasOff or hasShield) and 10002 or nil end
		end,
		GetWeaponEnchantInfo = function()
			return mainEnchant ~= nil, mainEnchant and 600000 or nil, nil, mainEnchant,
				offEnchant ~= nil, offEnchant and 600000 or nil, nil, offEnchant
		end,
		GetNumShapeshiftForms = function()
			return class == "WARRIOR" and 3 or 0
		end,
		GetShapeshiftFormInfo = function(i)
			local forms = { 2457, 71, 2458 }
			local id = forms[i]
			if not id then return nil end
			return 132349, activeStance == id, true, id
		end,
		C_Item = setmetatable({
			GetItemInfoInstant = function(id)
				if type(id) == "string" then return tonumber(id:match("item:(%d+)")) end
				if id == 10001 then return id, nil, nil, mhLoc, 135328, 2, mhSub end
				if id == 10002 then
					if hasShield then return id, nil, nil, "INVTYPE_SHIELD", 134955, 4, 6 end
					if hasOff then return id, nil, nil, ohLoc, 135328, 2, ohSub end
				end
			end,
			GetItemNameByID = function(id) return itemNames[id] end,
			GetItemIconByID = function() return 134400 end,
			GetItemCount = function(id) return bagCounts[id] or 0 end,
			GetWeaponEnchantInfo = function(slot)
				if slot == Enum.WeaponSlot.MainHand then return MakeSlotEnchants(mainEnchant) end
				if slot == Enum.WeaponSlot.OffHand then return MakeSlotEnchants(offEnchant) end
				return {}
			end,
		}, { __index = realCItem }),
		C_Spell = setmetatable({
			GetSpellName = function(id) return spellNames[id] end,
			GetSpellTexture = function() return 134400 end,
			GetSpellDescription = function() return "" end,
			IsSpellUsable = function() return true, false end,
		}, { __index = realCSpell }),
		C_SpellBook = setmetatable({
			IsSpellKnown = function(id) return known[id] == true end,
		}, { __index = realCSpellBook }),
		C_UnitAuras = setmetatable({
			GetUnitAuras = function() return {} end,
			GetAuraDataByIndex = function() return nil end,
			GetAuraDataBySpellName = function() return nil end,
		}, { __index = realCUnitAuras }),
		C_ClassTalents = { GetActiveConfigID = function() return 1 end },
		C_Traits = {
			GetConfigInfo = function() return { treeIDs = { 1 } } end,
			GetTreeNodes = function()
				local nodes = {}
				for id in pairs(talents) do nodes[#nodes + 1] = id end
				return nodes
			end,
			GetNodeInfo = function(_, id)
				local rank = talents[id] or 0
				return { activeRank = rank, activeEntry = { entryID = id } }
			end,
			GetEntryInfo = function(_, id) return { definitionID = id } end,
			GetDefinitionInfo = function(id) return { spellID = id } end,
		},
	})

	local function FindEntry(result, groupID, key)
		for _, g in ipairs(result.groups) do
			if g.id == groupID then
				for _, e in ipairs(g.entries) do
					if e.key == key then return e, g end
				end
				return nil, g
			end
		end
	end

	-- 1. Rogue: poison combinations respond to fight context, weapon speed, Mutilate and talents.
	known = { [6774] = true }
	talents = {}
	advisor.Invalidate()
	local soloRes = advisor.Evaluate(18, "solo", true)
	assert(soloRes and soloRes.class == "ROGUE", "BuffAdvisor evaluates Rogue")
	local soloBest = advisor.Best("poisonCombos", 18, "solo", true)
	assert(soloBest and soloBest.mhKind == "instant" and soloBest.ohKind == "instant",
		"short solo fight prefers Instant/Instant over Deadly ramp")
	local sndEntry = FindEntry(soloRes, "rogueCombat", "sliceAndDice")
	assert(sndEntry and sndEntry.dps > 0 and sndEntry.metric:find("+30%", 1, true),
		"Slice and Dice R2 reports positive DPS and +30% speed")

	local baseComboDPS = soloBest.dps
	known[1329283] = true -- Shank (triggers Venom)
	talents = { [14113] = 5, [16513] = 5, [1329328] = 1, [1329284] = 5 } -- Imp Poisons 5, Vile 5, Venom, Flash of Steel 5
	advisor.Invalidate()
	local talentedBest = advisor.Best("poisonCombos", 18, "solo", true)
	assert(talentedBest.dps > baseComboDPS * 1.4,
		"Improved Poisons + Vile Poisons + Venom significantly raise modeled poison DPS")

	-- Long group fight with Mutilate + dual daggers strongly favors Deadly on fast OH (+50% Mutilate bonus).
	mhSpeed, mhLow, mhHigh, mhSub = 1.8, 130, 175, 15
	ohSpeed, ohLow, ohHigh, ohSub = 1.4, 80, 110, 15
	known = { [6774] = true, [399956] = true }
	advisor.Invalidate()
	local mutBest = advisor.Best("poisonCombos", 90, "group", true)
	assert(mutBest and (mutBest.mhKind == "deadly" or mutBest.ohKind == "deadly"),
		"long group fight with Mutilate recommends Deadly Poison")

	-- Single weapon (no off-hand) switches to 1H poison group.
	hasOff = false
	advisor.Invalidate()
	local oneHandRes = advisor.Evaluate(30, "solo", true)
	local _, oneHandGroup = FindEntry(oneHandRes, "poisonCombos", "instant")
	assert(oneHandGroup and oneHandGroup.title == ns.L.BUFFADV_GROUP_POISONS_1H,
		"Rogue without off-hand uses single-hand poison list")
	hasOff = true

	-- 2. Rogue DPSSim: models MH/OH poisons, shows label, swaps without unsupported-enchant warning.
	local function Click(btn) btn:GetScript("OnClick")(btn) end
	local function LabelText(fs) return fs.testText or (fs.GetText and fs:GetText()) or "" end
	sim.Open()
	local panel = ForeverPlusDPSSimWindow
	mainEnchant, offEnchant = 625, 2630 -- Instant VI MH + Deadly V OH
	Click(panel.run)
	Click(panel.save)
	local snap1 = sim.cdb.baseline
	assert(snap1 and snap1.procMagic > 0 and snap1.other == "",
		"DPSSim models Rogue MH/OH poisons as procMagic without unknown enchant flag")
	local setup1 = LabelText(panel.currentSetup)
	assert(setup1:find("Instant Poison VI", 1, true) and setup1:find("Deadly Poison V", 1, true),
		"DPSSim setup label names both equipped Rogue poisons")
	offEnchant = 625 -- swap OH Deadly -> Instant
	Click(panel.run)
	assert(LabelText(panel.note) ~= ns.L.DPSSIM_UNSUPPORTED_CHANGED,
		"swapping modeled Rogue poisons does not trigger unsupported-enchant comparison block")
	Click(panel.clear)
	panel:Hide()

	-- 3. Buffs automatic Rogue poison selection & advisor cache invalidation.
	local pickPoison = uv(ns.BuffsPrivate.SetupButton, "PickPoison")
	ns.BuffsPrivate.classDB = { poisonMainChoice = "auto", poisonOffChoice = "auto" }
	bagCounts = { [8928] = 5, [20844] = 5, [10922] = 5 }
	inGroup = true
	advisor.Invalidate()
	local advisedBest = advisor.Best("poisonCombos", nil, nil, true)
	local mhRem = { key = "poisonMain", weapon = "MainHand", slot = INVSLOT_MAINHAND, items = "poisons" }
	local ohRem = { key = "poisonOff", weapon = "OffHand", slot = INVSLOT_OFFHAND, items = "poisons" }
	assert(pickPoison(mhRem) == advisedBest.mhItemID and pickPoison(ohRem) == advisedBest.ohItemID,
		"Buffs auto poison follows BuffAdvisor for both MH and OH when poisons are in bags")
	ns.BuffsPrivate.classDB.poisonMainChoice = "wound"
	assert(pickPoison(mhRem) == 10922, "manual poison choice overrides BuffAdvisor")
	ns.BuffsPrivate.classDB.poisonMainChoice = "auto"
	bagCounts = { [8928] = 5, [20844] = 0 }
	assert(pickPoison(mhRem) == 8928 and pickPoison(ohRem) == 8928,
		"Buffs auto poison falls back to available bag poison when recommended item is absent")

	-- BuffsEvaluation invalidation check for Rogue & Warrior.
	local onBuffEvent = ns.BuffsPrivate.events.scripts.OnEvent
	local savedInv, invCount = advisor.Invalidate, 0
	advisor.Invalidate = function() invCount = invCount + 1 end
	for _, testClass in ipairs({ "ROGUE", "WARRIOR" }) do
		ns.BuffsPrivate.playerClass = testClass
		invCount = 0
		onBuffEvent(ns.BuffsPrivate.events, "UNIT_AURA", "player")
		assert(invCount == 0, testClass .. " UNIT_AURA does not invalidate advisor")
		onBuffEvent(ns.BuffsPrivate.events, "PLAYER_EQUIPMENT_CHANGED", "player")
		assert(invCount == 1, testClass .. " equipment change invalidates advisor")
	end
	advisor.Invalidate = savedInv

	-- 4. Rogue action-bar highlight: glows recommended poison item & macro when missing poison.
	local btnInstant, btnDeadlyMacro = CreateFrame("Button"), CreateFrame("Button")
	btnInstant.action, btnDeadlyMacro.action = 1, 2
	ActionBarButtonEventsFrame.frames = { btnInstant, btnDeadlyMacro }
	local realCItem = C_Item
	local realCSpell = C_Spell
	local realCUnitAuras = C_UnitAuras
	local realCSpellBook = C_SpellBook
	MockGlobals({
		GetActionInfo = function(slot)
			if slot == 1 then return "item", 8928 end
			if slot == 2 then return "macro", 7 end
		end,
		GetMacroItem = function(index)
			if index == 7 then return "Deadly Poison V", "|Hitem:20844::::::::60:::::::|h[Deadly Poison V]|h" end
		end,
	})
	bagCounts = { [8928] = 5, [20844] = 5 }
	visuals.db.rogueRecommendations = true
	mainEnchant, offEnchant, resting, inCombat = nil, nil, false, false
	advisor.Invalidate()
	advisor.UpdateRogueWatch()
	assert(advisor.RogueGlows[btnInstant] and advisor.RogueGlows[btnInstant]:IsShown(),
		"unpoisoned MH glows recommended Instant Poison button")
	assert(advisor.RogueGlows[btnDeadlyMacro] and advisor.RogueGlows[btnDeadlyMacro]:IsShown(),
		"unpoisoned OH glows macro referencing recommended Deadly Poison")
	mainEnchant, offEnchant = 625, 2630
	advisor.UpdateRogueWatch()
	assert(not advisor.RogueGlows[btnInstant]:IsShown() and not advisor.RogueGlows[btnDeadlyMacro]:IsShown(),
		"poisoning both weapons clears Rogue glows")
	mainEnchant, resting = nil, true
	advisor.UpdateRogueWatch()
	assert(not advisor.RogueGlows[btnInstant]:IsShown(), "resting suppresses Rogue poison glow")
	resting, inCombat = false, true
	advisor.UpdateRogueWatch()
	assert(not advisor.RogueGlows[btnInstant]:IsShown(), "combat suppresses Rogue poison glow")
	inCombat = false
	visuals.db.rogueRecommendations = false
	advisor.UpdateRogueWatch()
	assert(not advisor.RogueGlows[btnInstant]:IsShown(), "disabling rogueRecommendations clears glow")

	-- 5. Warrior: Stances (with active-stance de-biasing), Shouts, Weapon Stones.
	class, tree, inGroup = "WARRIOR", 2, true
	mhSpeed, mhLow, mhHigh, mhSub, mhLoc = 2.6, 220, 290, 7, "INVTYPE_WEAPONMAINHAND" -- Sword
	hasOff, ohSpeed, ohLow, ohHigh, ohSub, ohLoc = true, 2.4, 150, 210, 7, "INVTYPE_WEAPONOFFHAND"
	hasShield, mainEnchant, offEnchant = false, nil, nil
	known = { [2457] = true, [71] = true, [2458] = true, [25289] = true, [11556] = true, [11585] = true }
	talents = {}
	activeStance = 2457 -- Battle Stance
	crit = 24
	advisor.Invalidate()
	local furyFromBattle = advisor.Evaluate(45, "group", true)
	local zerkFromBattle = FindEntry(furyFromBattle, "stances", "berserker")
	assert(advisor.Best("stances", 45, "group", true).key == "berserker",
		"Fury Warrior recommends Berserker Stance")
	-- Switching into Berserker (+3% crit) must produce the exact same de-biased score!
	activeStance, crit = 2458, 27
	advisor.Invalidate()
	local furyFromZerk = advisor.Evaluate(45, "group", true)
	local zerkFromZerk = FindEntry(furyFromZerk, "stances", "berserker")
	assert(math.abs(zerkFromBattle.score - zerkFromZerk.score) < 0.05,
		"Berserker Stance evaluation de-biases active +3% crit so score stays stable")

	local bShout = FindEntry(furyFromBattle, "shouts", "battleShout")
	local dShout = FindEntry(furyFromBattle, "shouts", "demoShout")
	assert(bShout and bShout.metric:find("+139 AP", 1, true), "Battle Shout R7 uses exact Forever AP (139)")
	assert(dShout and dShout.metric:find("-196", 1, true), "Demoralizing Shout R5 uses exact Forever -196 AP")

	local elemStone = FindEntry(furyFromBattle, "weaponStones", "elemental")
	local sharpStone = FindEntry(furyFromBattle, "weaponStones", "sharpening")
	local weightOnSword = FindEntry(furyFromBattle, "weaponStones", "weightstone")
	assert(elemStone and sharpStone and not weightOnSword,
		"Bladed Warrior weapons list sharpening/elemental stones and exclude weightstones")

	-- Mixed DW (slow MH Sword + fast OH Mace): OH Weightstone uses 50% OH penalty (scaled by Dual Wield Spec).
	ohSub, ohSpeed, ohLow, ohHigh = 4, 1.5, 65, 95 -- 1H Mace OH
	talents = {}
	advisor.Invalidate()
	local mixedNoDW = advisor.Evaluate(45, "group", true)
	local mhSharpMixed = FindEntry(mixedNoDW, "weaponStones", "sharpening")
	local ohWeightNoDW = FindEntry(mixedNoDW, "weaponStones", "weightstone")
	assert(mhSharpMixed and ohWeightNoDW and mhSharpMixed.dps > ohWeightNoDW.dps,
		"50% OH penalty keeps MH Sharpening Stone (8/2.6) above OH Weightstone (4/1.5)")
	talents = { [23584] = 5 } -- Dual Wield Specialization 5/5 (+25% OH -> 62.5%)
	advisor.Invalidate()
	local ohWeightWithDW = FindEntry(advisor.Evaluate(45, "group", true), "weaponStones", "weightstone")
	assert(ohWeightWithDW.dps > ohWeightNoDW.dps * 1.2,
		"Dual Wield Specialization 5/5 raises modeled OH Weightstone DPS by 25%")
	talents = {}

	-- Low-level bag items exceeding reqLevel must not be recommended.
	level, bagCounts = 30, { [12404] = 5 } -- Dense Sharpening Stone requires level 35
	advisor.Invalidate()
	local lowLvlSharp = FindEntry(advisor.Evaluate(45, "group", true), "weaponStones", "sharpening")
	assert(lowLvlSharp and lowLvlSharp.itemID ~= 12404, "bag weapon stone above player level is not recommended")
	level, bagCounts = 60, {}

	-- Blunt 2H Mace lists Weightstone and excludes Sharpening Stones.
	mhSpeed, mhLow, mhHigh, mhSub, mhLoc = 3.6, 360, 440, 5, "INVTYPE_2HWEAPON" -- 2H Mace
	hasOff = false
	advisor.Invalidate()
	local maceRes = advisor.Evaluate(45, "group", true)
	assert(FindEntry(maceRes, "weaponStones", "weightstone") and not FindEntry(maceRes, "weaponStones", "sharpening"),
		"Blunt Warrior weapons list Weightstone and exclude Sharpening Stones")

	-- Protection + Shield + Defiance 3/3 recommends Defensive Stance with +116% threat.
	tree, hasShield, mhSub, mhLoc = 3, true, 7, "INVTYPE_WEAPONMAINHAND"
	mhSpeed, mhLow, mhHigh = 2.0, 140, 180
	talents = { [12792] = 3 } -- Defiance 3/3 (+20% mult with shield -> 1.8 * 1.2 = 2.16 -> +116%)
	advisor.Invalidate()
	local protRes = advisor.Evaluate(45, "group", true)
	local defEntry = FindEntry(protRes, "stances", "defensive")
	assert(advisor.Best("stances", 45, "group", true).key == "defensive"
		and defEntry and defEntry.metric:find("+116%", 1, true),
		"Protection Warrior with Shield & Defiance 3/3 prefers Defensive Stance (+116% threat)")

	-- 6. Warrior DPSSim: weapon stone & stance recognized, no unsupported-enchant block, live stance refresh.
	tree, hasShield, activeStance, mainEnchant = 2, false, 2458, 1643 -- Dense Sharpening Stone + Berserker
	sim.Open()
	Click(panel.run)
	Click(panel.save)
	local wSnap1 = sim.cdb.baseline
	assert(wSnap1 and wSnap1.other == "" and wSnap1.stance == 2458,
		"DPSSim recognizes Warrior weapon stone & stance without unknown enchant")
	local wSetup1 = LabelText(panel.currentSetup)
	assert(wSetup1:find("Dense Sharpening Stone", 1, true) and wSetup1:find("Berserker Stance", 1, true),
		"DPSSim setup label displays Warrior stone and active stance")
	mainEnchant = 2506 -- swap to Elemental Sharpening Stone
	Click(panel.run)
	assert(LabelText(panel.note) ~= ns.L.DPSSIM_UNSUPPORTED_CHANGED,
		"swapping modeled Warrior weapon stones stays comparable")
	activeStance = 2457
	panel:GetScript("OnEvent")(panel, "UPDATE_SHAPESHIFT_FORM")
	assert(LabelText(panel.currentSetup):find("Battle Stance", 1, true),
		"UPDATE_SHAPESHIFT_FORM live-refreshes open DPS simulator window")
	Click(panel.clear)
	panel:Hide()

	-- 7. Warrior stance highlight on StanceBar.
	local btnBattle, btnDef, btnZerk = CreateFrame("Button"), CreateFrame("Button"), CreateFrame("Button")
	btnBattle.w, btnBattle.h, btnDef.w, btnDef.h, btnZerk.w, btnZerk.h = 30, 30, 30, 30, 30, 30
	ActionBarButtonEventsFrame.frames = {}
	local realCItem = C_Item
	local realCSpell = C_Spell
	local realCUnitAuras = C_UnitAuras
	local realCSpellBook = C_SpellBook
	MockGlobals({ StanceBar = { actionButtons = { btnBattle, btnDef, btnZerk } } })
	local reads = 0
	local readNodes = C_Traits.GetTreeNodes
	C_Traits.GetTreeNodes = function(treeID)
		reads = reads + 1
		return readNodes(treeID)
	end
	talents = { [12319] = 1 }
	visuals.db.warriorRecommendations = true
	activeStance, resting, inCombat = 2457, false, false -- in Battle, Fury wants Berserker
	advisor.Invalidate()
	advisor.UpdateWarriorWatch()
	assert(advisor.WarriorGlows[btnZerk] and advisor.WarriorGlows[btnZerk]:IsShown(),
		"Fury Warrior in Battle Stance highlights Berserker Stance on StanceBar")
	assert(not (advisor.WarriorGlows[btnBattle] and advisor.WarriorGlows[btnBattle]:IsShown()),
		"non-recommended stance button does not glow")
	local watch = uv(advisor.UpdateWarriorWatch, "warriorWatch")
	local handler = watch:GetScript("OnEvent")
	WithMocks({ { ns, "After", function(_, _, callback) callback() end } }, function()
		local before = reads
		handler(watch, "UNIT_STATS")
		handler(watch, "UPDATE_SHAPESHIFT_FORM")
		assert(reads == before, "stat and stance updates reuse talent ranks")
		talents[12319] = 2
		handler(watch, "TRAIT_CONFIG_UPDATED")
		assert(reads == before + 1, "a talent change refreshes cached talent ranks")
		local readNode = C_Traits.GetNodeInfo
		WithMocks({ { C_Traits, "GetNodeInfo", function() return nil end } }, function()
			handler(watch, "TRAIT_CONFIG_UPDATED")
		end)
		assert(C_Traits.GetNodeInfo == readNode)
		handler(watch, "ACTIONBAR_SLOT_CHANGED")
		assert(reads == before + 3, "recovered talent data is read even after a bar-only update")
	end)
	C_Traits.GetTreeNodes = readNodes
	activeStance = 2458
	advisor.UpdateWarriorWatch()
	assert(not advisor.WarriorGlows[btnZerk]:IsShown(), "switching into recommended stance clears glow")
	activeStance, resting = 2457, true
	advisor.UpdateWarriorWatch()
	assert(not advisor.WarriorGlows[btnZerk]:IsShown(), "resting suppresses Warrior stance glow")
	visuals.db.warriorRecommendations = false
	advisor.UpdateWarriorWatch()
	assert(not advisor.WarriorGlows[btnZerk]:IsShown(), "disabling warriorRecommendations clears glow")

	-- 8. Shift-only tooltips for Rogue poisons and Warrior weapon stones.
	local onItem = uv(tooltipMod.OnInitialize, "OnItemTooltip")
	local onShift = uv(tooltipMod.OnLogin, "OnShiftChanged")
	local savedTip, savedRef, savedShop = GameTooltip, ItemRefTooltip, ShoppingTooltip1
	local savedShift, savedSecrets = IsShiftKeyDown, issecretvalue
	local shift = false
	local function MakeItemData(id) return { id = id, type = Enum.TooltipDataType.Item, lines = {} } end
	local function MakeTip(data)
		local f = NewFrame("GameTooltip")
		f.AddLine = function(self, line) self.lines[#self.lines + 1] = line end
		f.AddDoubleLine = function(self, left, right) self:AddLine(left .. " " .. right) end
		f.GetOwner = function(self) return self.owner end
		f.GetPrimaryTooltipData = function(self) return self.infoList[1].tooltipData end
		f.RefreshData = function(self)
			self.lines = {}
			self.refreshed = self.refreshed + 1
			onItem(self, self:GetPrimaryTooltipData())
		end
		f.infoList = { { tooltipData = data } }
		f.lines, f.refreshed = {}, 0
		f:Show()
		return f
	end
	local function TipText(f) return table.concat(f.lines, "\n") end

	IsShiftKeyDown = function() return shift end
	tooltipMod.db.shiftInfo, tooltipMod.db.buffAdvisorInfo = false, true

	-- Warrior Sword hovering Elemental Sharpening Stone (compatible) vs Dense Weightstone (incompatible).
	local elemData, weightData = MakeItemData(18262), MakeItemData(12643)
	GameTooltip, ItemRefTooltip, ShoppingTooltip1 = MakeTip(elemData), MakeTip(weightData), MakeTip(elemData)
	onItem(GameTooltip, elemData)
	assert(not TipText(GameTooltip):find(ns.L.TOOLTIP_BUFFADV_STONE_HEADER, 1, true),
		"weapon stone tooltip stays clean without Shift")
	shift = true
	onShift(nil, nil, "LCTRL")
	assert(GameTooltip.refreshed == 0 and ItemRefTooltip.refreshed == 0, "non-Shift modifiers do not rebuild")
	onShift(nil, nil, "LSHIFT")
	assert(GameTooltip.refreshed == 1 and TipText(GameTooltip):find(ns.L.TOOLTIP_BUFFADV_STONE_HEADER, 1, true),
		"holding Shift live-refreshes GameTooltip with weapon stone rating")
	assert(ItemRefTooltip.refreshed == 1 and TipText(ItemRefTooltip):find(ns.L.TOOLTIP_BUFFADV_STONE_INCOMPATIBLE, 1, true),
		"holding Shift on ItemRefTooltip marks Weightstone incompatible with Sword")
	-- Compatible situational stone (Consecrated, not in bags) shows best bladed stone, never incompatible.
	local consecData = MakeItemData(23122)
	ItemRefTooltip.infoList[1].tooltipData = consecData
	onShift(nil, nil, "LSHIFT")
	assert(not TipText(ItemRefTooltip):find(ns.L.TOOLTIP_BUFFADV_STONE_INCOMPATIBLE, 1, true)
		and TipText(ItemRefTooltip):find(ns.L.TOOLTIP_BUFFADV_STONE_HEADER, 1, true),
		"compatible situational weapon stone shows recommendation instead of false incompatible warning")
	onItem(ShoppingTooltip1, elemData)
	assert(not TipText(ShoppingTooltip1):find(ns.L.TOOLTIP_BUFFADV_STONE_HEADER, 1, true),
		"comparison tooltip omits weapon stone rating")

	-- Rogue hovering Instant Poison VI (solo -> recommended for both hands).
	class, hasOff, mhSub, ohSub, inGroup = "ROGUE", true, 7, 15, false
	mhSpeed, ohSpeed, known, talents = 2.6, 1.4, { [6774] = true }, {}
	advisor.Invalidate()
	local poisonData = MakeItemData(8928)
	GameTooltip.infoList[1].tooltipData = poisonData
	shift = false
	onShift(nil, nil, "RSHIFT")
	assert(not TipText(GameTooltip):find(ns.L.TOOLTIP_BUFFADV_POISON_HEADER, 1, true),
		"releasing Shift clears poison rating")
	shift = true
	onShift(nil, nil, "LSHIFT")
	assert(TipText(GameTooltip):find(ns.L.TOOLTIP_BUFFADV_POISON_HEADER, 1, true)
		and TipText(GameTooltip):find(ns.L.TOOLTIP_BUFFADV_HAND_BOTH, 1, true),
		"holding Shift on Rogue poison shows recommended combo and target hands")

	tooltipMod.db.buffAdvisorInfo = false
	tooltipMod:OnOptionChanged("buffAdvisorInfo")
	assert(not TipText(GameTooltip):find(ns.L.TOOLTIP_BUFFADV_POISON_HEADER, 1, true),
		"disabling buffAdvisorInfo clears tooltip lines")
	tooltipMod.db.buffAdvisorInfo = true

	-- Secret item IDs and unrelated classes do not trigger rebuilds.
	issecretvalue = function(v) return v == 8928 end
	local beforeSecret = GameTooltip.refreshed
	onShift(nil, nil, "LSHIFT")
	assert(GameTooltip.refreshed == beforeSecret, "secret item ID does not trigger BuffAdvisor tooltip refresh")
	issecretvalue = savedSecrets
	class = "MAGE"
	onShift(nil, nil, "LSHIFT")
	assert(GameTooltip.refreshed == beforeSecret, "unrelated class does not trigger BuffAdvisor tooltip refresh")

	-- Restore all mocked state cleanly.
	GameTooltip, ItemRefTooltip, ShoppingTooltip1 = savedTip, savedRef, savedShop
	IsShiftKeyDown, issecretvalue = savedShift, savedSecrets
	tooltipMod.db.shiftInfo, tooltipMod.db.buffAdvisorInfo = savedTipShiftInfo, savedTipBuffAdv
	visuals.db.rogueRecommendations = savedVisualsRogue
	visuals.db.warriorRecommendations = savedVisualsWarrior
	ActionBarButtonEventsFrame.frames = savedActionFrames
	ns.BuffsPrivate.classDB = savedBuffsClassDB
	ns.BuffsPrivate.playerClass = savedBuffsClass
	ns:GetModule("Items").cdb.scoreSpec = savedScoreSpec
	sim.cdb.context = savedSimContext
	ns.StatWeights = savedStatWeights
	Enum.WeaponSlot = savedWeaponSlot
	Enum.ItemEnchantType = savedEnchantType
	Enum.TooltipDataType = savedTooltipTypes
	RestoreGlobals()
	advisor.Invalidate()
	advisor.UpdateRogueWatch()
	advisor.UpdateWarriorWatch()
	print("BuffAdvisor Rogue & Warrior OK")
end)()
