-- BuffAdvisor, DPSSim, Buffs auto-aspect, highlights and Shift oil tooltips for Hunter & Druid.
(function()
	local advisor = ns.BuffAdvisor
	local visuals = ns:GetModule("Visuals")
	local sim = ns:GetModule("DPSSim")
	local tooltipMod = ns:GetModule("Tooltip")
	assert(advisor and ns.WeaponOils and ns.WeaponOilItems, "BuffAdvisorWild tables loaded")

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

	local class, tree, preset, level = "HUNTER", 2, 2, 60
	local stats = { 80, 280, 190, 140, 110 }
	local ap, rap, crit, rCrit, haste, rHaste = 650, 950, 22, 26, 0, 0
	local mhSpeed, mhLow, mhHigh, mhSub, mhLoc = 3.2, 240, 320, 6, "INVTYPE_2HWEAPON"
	local hasRanged, rSpeed, rLow, rHigh = true, 2.8, 220, 300
	local mainEnchant, activeForm, inCombat, inGroup, resting = nil, nil, false, true, false
	local activeAuras, known, talents, bagCounts = {}, {}, {}, {}

	local spellNames = {
		[13165] = "Aspect of the Hawk", [25296] = "Aspect of the Hawk",
		[13161] = "Aspect of the Beast", [1299447] = "Aspect of the Beast",
		[13163] = "Aspect of the Monkey", [20043] = "Aspect of the Wild", [20190] = "Aspect of the Wild",
		[19506] = "Trueshot Aura", [20906] = "Trueshot Aura", [1299346] = "Trueshot Aura",
		[14325] = "Hunter's Mark",
		[5487] = "Bear Form", [9634] = "Dire Bear Form", [768] = "Cat Form", [24858] = "Moonkin Form",
		[1126] = "Mark of the Wild", [9885] = "Mark of the Wild", [21850] = "Gift of the Wild",
		[9910] = "Thorns", [16864] = "Omen of Clarity",
	}
	local itemNames = {
		[20001] = "Ashjre'thul, Crossbow of Smiting",
		[20002] = "Lok'delar, Stave of the Ancient Keepers",
		[20749] = "Brilliant Wizard Oil",
		[20748] = "Brilliant Mana Oil",
		[23123] = "Blessed Wizard Oil",
	}
	local weightsBySpec = {
		HUNTER = {
			{ AGI = 2.0, INT = 1.2, RAP = 0.6, AP = 0.2, CRIT = 25, ARMOR = 0.01 },
			{ AGI = 2.0, INT = 1.15, RAP = 0.6, AP = 0.2, CRIT = 24, ARMOR = 0.01 },
			{ AGI = 2.0, INT = 1.35, RAP = 0.4, AP = 0.3, CRIT = 22, ARMOR = 0.01 },
		},
		DRUID = {
			{ SP = 1.0, SCRIT = 9.5, MP5 = 0.2, INT = 0.3, SPI = 0.1, STA = 0.25, ARMOR = 0.005 }, -- Balance
			{ AGI = 2.0, STR = 1.8, STA = 0.45, AP = 0.72, CRIT = 22, ARMOR = 0.02 },               -- Feral Cat
			{ HEAL = 1.0, SP = 0.85, INT = 0.7, SPI = 0.6, MP5 = 1.2, SCRIT = 5, ARMOR = 0.005 },   -- Resto (MP5 heavy)
			{ AGI = 1.3, STA = 1.8, STR = 0.9, AP = 0.45, ARMOR = 0.16, DODGE = 9 },                -- Feral Bear
		},
	}

	local savedStatWeights = ns.StatWeights
	local savedWeaponSlot = rawget(Enum, "WeaponSlot")
	local savedEnchantType = rawget(Enum, "ItemEnchantType")
	local savedTooltipTypes = Enum.TooltipDataType
	local savedScoreSpec = ns:GetModule("Items").cdb.scoreSpec
	local savedVisualsHunter = visuals.db.hunterRecommendations
	local savedVisualsDruid = visuals.db.druidRecommendations
	local savedTipShiftInfo, savedTipBuffAdv = tooltipMod.db.shiftInfo, tooltipMod.db.buffAdvisorInfo
	local savedActionFrames = ActionBarButtonEventsFrame.frames
	local savedBuffsClassDB = ns.BuffsPrivate.classDB
	local savedBuffsClass = ns.BuffsPrivate.playerClass

	ns:GetModule("Items").cdb.scoreSpec = 0
	ns.StatWeights = function() return weightsBySpec[class][preset], "Spec " .. preset, tree, preset end
	Enum.WeaponSlot = { MainHand = 0, OffHand = 1, Ranged = 2 }
	Enum.ItemEnchantType = { Temporary = 0, Permanent = 1 }
	Enum.TooltipDataType = { Item = 0, Unit = 2 }

	local realCItem, realCSpell, realCSpellBook, realCUnitAuras = C_Item, C_Spell, C_SpellBook, C_UnitAuras
	MockGlobals({
		UnitClass = function() return class, class end,
		UnitLevel = function() return level end,
		UnitStat = function(_, index) return stats[index], stats[index], 0, 0 end,
		UnitAttackPower = function() return ap, 0, 0 end,
		UnitRangedAttackPower = function() return rap, 0, 0 end,
		UnitDamage = function() return mhLow, mhHigh, 0, 0, 0, 0, 1 end,
		UnitAttackSpeed = function() return mhSpeed, nil end,
		UnitRangedDamage = function() return rSpeed, rLow, rHigh, 0, 0, 1 end,
		GetCritChance = function() return crit end,
		GetRangedCritChance = function() return rCrit end,
		GetMeleeHaste = function() return haste end,
		GetRangedHaste = function() return rHaste end,
		GetSpellBonusDamage = function() return 0 end,
		GetSpellCritChance = function() return 10 end,
		UnitArmor = function() return 2400, 2400 end,
		UnitPowerMax = function() return 4500 end,
		InCombatLockdown = function() return inCombat end,
		IsInGroup = function() return inGroup end,
		IsInRaid = function() return false end,
		IsResting = function() return resting end,
		IsSpellKnown = function(id) return known[id] == true end,
		IsPlayerSpell = function(id) return known[id] == true end,
		GetInventoryItemID = function(_, slot)
			if slot == INVSLOT_MAINHAND then return 20002 end
			if slot == INVSLOT_RANGED then return hasRanged and 20001 or nil end
		end,
		GetNumShapeshiftForms = function()
			return class == "DRUID" and 3 or 0
		end,
		GetShapeshiftFormInfo = function(i)
			local forms = { 9634, 768, 24858 }
			local id = forms[i]
			if not id then return nil end
			return 132276, activeForm == id, true, id
		end,
		C_Item = setmetatable({
			GetItemInfoInstant = function(id)
				if id == 20001 then return id, nil, nil, "INVTYPE_RANGEDRIGHT", 135533, 2, 18 end -- Crossbow
				if id == 20002 then return id, nil, nil, mhLoc, 135145, 2, mhSub end
			end,
			GetItemNameByID = function(id) return itemNames[id] end,
			GetItemIconByID = function() return 134400 end,
			GetItemCount = function(id) return bagCounts[id] or 0 end,
			GetWeaponEnchantInfo = function(slot)
				if slot == Enum.WeaponSlot.MainHand then
					return { { hasEnchant = mainEnchant ~= nil, enchantID = mainEnchant } }
				end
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
			GetUnitAuras = function()
				local list = {}
				for id in pairs(activeAuras) do
					list[#list + 1] = { spellId = id, name = spellNames[id] or "" }
				end
				return list
			end,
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
			GetNodeInfo = function(_, id) return { activeRank = talents[id] or 0, activeEntry = { entryID = id } } end,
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
	local function Click(btn) btn:GetScript("OnClick")(btn) end
	local function LabelText(fs) return fs.testText or (fs.GetText and fs:GetText()) or "" end

	-- 1. Hunter: Ranged Hawk vs Melee Beast, active Hawk de-biasing, Deadly Aspects, Push 114597 values.
	known = { [13165] = true, [25296] = true, [13161] = true, [1299447] = true, [13163] = true, [20190] = true, [20906] = true, [14325] = true }
	talents = {}
	activeAuras = {}
	advisor.Invalidate()
	local rRes = advisor.Evaluate(30, "group", true)
	assert(rRes and rRes.class == "HUNTER", "BuffAdvisor evaluates Hunter")
	local hawkNoAura = FindEntry(rRes, "aspects", "hawk")
	assert(advisor.Best("aspects", 30, "group", true).key == "hawk", "Ranged MM Hunter recommends Aspect of the Hawk")
	-- Active Hawk (+120 RAP -> +120/14 * 2.8 = +24 avg damage) de-biases to identical DPS!
	activeAuras = { [25296] = true }
	rLow, rHigh = 244, 324
	advisor.Invalidate()
	local hawkWithAura = FindEntry(advisor.Evaluate(30, "group", true), "aspects", "hawk")
	assert(math.abs(hawkNoAura.dps - hawkWithAura.dps) < 0.05, "Active Aspect of the Hawk de-biases cleanly")
	rLow, rHigh, activeAuras = 220, 300, {}

	-- Deadly Aspects 5/5 adds Quick Shots haste DPS.
	talents = { [19552] = 5 }
	advisor.Invalidate()
	local hawkDeadly = FindEntry(advisor.Evaluate(30, "group", true), "aspects", "hawk")
	assert(hawkDeadly.dps > hawkNoAura.dps * 1.5, "Deadly Aspects 5/5 raises Aspect of the Hawk DPS via Quick Shots")

	-- Live Push 114597 values: Trueshot R5 = +90 RAP, Hunter's Mark R4 = +90 RAP.
	local trueshot = FindEntry(rRes, "hunterBuffs", "trueshot")
	local mark = FindEntry(rRes, "hunterBuffs", "huntersMark")
	assert(trueshot and trueshot.metric:find("+90 RAP", 1, true), "Trueshot Aura R5 uses live Push 114597 (+90 RAP)")
	assert(mark and mark.metric:find("+90 RAP", 1, true), "Hunter's Mark R4 uses live Push 114597 (+90 RAP)")

	-- Melee Survival Hunter (Predator's Edge 5/5) prefers Aspect of the Beast.
	tree, preset = 3, 3
	talents = { [1310627] = 5, [19552] = 5 }
	advisor.Invalidate()
	assert(advisor.Best("aspects", 30, "group", true).key == "beast",
		"Melee Survival Hunter (Predator's Edge) prefers Aspect of the Beast")

	-- Low-level Hunter with only Aspect of the Monkey + Improved Monkey 3/3 -> +11% dodge.
	tree, preset, known, talents = 1, 1, { [13163] = true }, { [19549] = 3 }
	advisor.Invalidate()
	local monkeyBest = advisor.Best("aspects", 30, "solo", true)
	assert(monkeyBest and monkeyBest.key == "monkey" and monkeyBest.metric:find("+11%", 1, true),
		"Low-level Hunter recommends Aspect of the Monkey with Improved Monkey bonus")

	-- 2. Hunter DPSSim (Ranged Auto Shot + Quick Shots vs Melee Beast + Quick Strikes) & Buffs auto-aspect.
	tree, preset = 2, 2
	known = { [13165] = true, [25296] = true, [13161] = true, [1299447] = true, [20906] = true }
	talents = { [19552] = 5 }
	activeAuras = { [25296] = true }
	sim.Open()
	local panel = ForeverPlusDPSSimWindow
	Click(panel.run)
	Click(panel.save)
	local rSnap = sim.cdb.baseline
	assert(rSnap and rSnap.ranged and rSnap.procPhysical > 0 and rSnap.other == "",
		"DPSSim models Hunter Ranged Auto Shot with Deadly Aspects Quick Shots proc")
	assert(LabelText(panel.currentSetup):find(ns.L.DPSSIM_RANGED_AUTO, 1, true)
		and LabelText(panel.currentSetup):find("Aspect of the Hawk", 1, true),
		"DPSSim setup label displays Ranged Auto Shot and active Aspect")
	activeAuras = { [1299447] = true } -- Aspect of the Beast -> melee sim + Quick Strikes
	Click(panel.run)
	Click(panel.save)
	local mSnap = sim.cdb.baseline
	assert(mSnap and not mSnap.ranged and mSnap.procPhysical > 0,
		"DPSSim switches to Melee + Quick Strikes when Aspect of the Beast is active")
	Click(panel.clear)
	panel:Hide()

	-- Buffs auto-aspect follows BuffAdvisor (Hawk for Ranged, Beast for Melee Survival).
	local pickSpell = ns.BuffsPrivate.PickSpell
	ns.BuffsPrivate.classDB = {}
	local aspectRem = { key = "aspect", auras = { 13165, 13163, 13161 }, cast = { 13165, 13163, 13161 }, advisorGroup = "aspects" }
	advisor.Invalidate()
	assert(pickSpell(aspectRem) == 13165, "Buffs auto aspect picks Hawk for ranged Hunter")
	tree, preset, talents = 3, 3, { [1310627] = 5, [19552] = 5 }
	advisor.Invalidate()
	assert(pickSpell(aspectRem) == 13161, "Buffs auto aspect picks Beast for melee Survival Hunter")

	-- 3. Hunter action-bar glow highlight.
	tree, preset, talents, activeAuras = 2, 2, { [19552] = 5 }, {}
	local btnHawk, btnTrueshot = CreateFrame("Button"), CreateFrame("Button")
	btnHawk.action, btnTrueshot.action = 1, 2
	ActionBarButtonEventsFrame.frames = { btnHawk, btnTrueshot }
	MockGlobals({ GetActionInfo = function(slot) return "spell", slot == 1 and 25296 or 20906 end })
	visuals.db.hunterRecommendations = true
	resting, inCombat = false, false
	advisor.UpdateHunterWatch()
	assert(advisor.HunterGlows[btnHawk] and advisor.HunterGlows[btnHawk]:IsShown()
		and advisor.HunterGlows[btnTrueshot] and advisor.HunterGlows[btnTrueshot]:IsShown(),
		"Hunter missing Aspect & Trueshot highlights both on action bars")
	activeAuras = { [5118] = true, [20906] = true } -- Aspect of the Cheetah suppresses Hawk glow while traveling
	advisor.UpdateHunterWatch()
	assert(not advisor.HunterGlows[btnHawk]:IsShown(), "Aspect of the Cheetah suppresses Hunter Aspect glow")
	activeAuras = { [25296] = true, [20906] = true }
	advisor.UpdateHunterWatch()
	assert(not advisor.HunterGlows[btnHawk]:IsShown() and not advisor.HunterGlows[btnTrueshot]:IsShown(),
		"Activating Aspect & Trueshot clears Hunter glows")
	visuals.db.hunterRecommendations = false
	advisor.UpdateHunterWatch()

	-- 4. Druid: Balance, Restoration, Feral Bear, Feral Cat + Forever MotW/Thorns/Oils.
	class, tree, preset = "DRUID", 1, 1 -- Balance
	mhSub, mhLoc = 10, "INVTYPE_2HWEAPON" -- Staff
	hasRanged, activeAuras, activeForm = false, {}, nil
	known = { [9634] = true, [768] = true, [24858] = true, [9885] = true, [21850] = true, [9910] = true, [16864] = true }
	talents = { [17050] = 5 } -- Improved Mark of the Wild 5/5 (+35% -> 16 * 1.35 = 22 stats)
	advisor.Invalidate()
	local balRes = advisor.Evaluate(30, "group", true)
	assert(balRes and balRes.class == "DRUID", "BuffAdvisor evaluates Druid")
	assert(advisor.Best("druidForms", 30, "group", true).key == "moonkin", "Balance Druid recommends Moonkin Form")
	local motwBal = FindEntry(balRes, "druidBuffs", "motw")
	local omenBal = FindEntry(balRes, "druidBuffs", "omen")
	assert(motwBal and motwBal.metric:find("+22", 1, true), "Improved MotW 5/5 scales Forever 16 all stats to +22")
	assert(omenBal and omenBal.metric == ns.L.BUFFADV_OMEN_MOONKIN_NOTE, "Omen of Clarity notes +100% Moonkin proc rate")
	assert(advisor.Best("weaponOils", 30, "group", true).key == "wizardOil",
		"Balance Druid prefers Brilliant Wizard Oil over Mana Oil")

	-- Balance Druid before learning Moonkin Form (lvl <40 / unspent default spec) must NOT be told to shift to Cat/Bear!
	known[24858] = nil
	advisor.Invalidate()
	assert(not select(2, FindEntry(advisor.Evaluate(30, "group", true), "druidForms", "cat")),
		"Balance Druid without Moonkin Form omits combat forms instead of recommending Cat/Bear")
	known[24858] = true

	-- Restoration: omits combat forms, high-MP5 weights prefer Brilliant Mana Oil (+15 MP5, +30 Heal).
	tree, preset = 3, 3
	advisor.Invalidate()
	local restoRes = advisor.Evaluate(30, "group", true)
	assert(not select(2, FindEntry(restoRes, "druidForms", "moonkin")), "Restoration Druid omits combat forms group")
	assert(advisor.Best("weaponOils", 30, "group", true).key == "manaOil",
		"Restoration Druid with high MP5 weight prefers Brilliant Mana Oil")

	-- Feral Bear: Dire Bear Form #1, Thorns + Improved Thorns 3/3 reflect DPS, no weaponOils group.
	tree, preset, talents = 2, 4, { [17007] = 1, [16836] = 3 }
	advisor.Invalidate()
	local bearRes = advisor.Evaluate(30, "group", true)
	local bearForm = FindEntry(bearRes, "druidForms", "bear")
	local bearThorns = FindEntry(bearRes, "druidBuffs", "thorns")
	assert(advisor.Best("druidForms", 30, "group", true).key == "bear"
		and bearForm and bearForm.metric:find("+360%", 1, true) and bearForm.metric:find("+3%", 1, true),
		"Feral Bear recommends Dire Bear Form (+360% armor & LotP +3% crit)")
	assert(bearThorns and math.abs(bearThorns.dps - 20.475) < 0.05,
		"Bear Tank Thorns R6 + Improved Thorns 3/3 computes exact reflect DPS (18 * 1.75 * 0.65)")
	assert(not select(2, FindEntry(bearRes, "weaponOils", "wizardOil")), "Feral Bear omits caster weapon oils")

	-- Feral Cat: Cat Form #1, group Thorns = 0 DPS.
	tree, preset = 2, 2
	advisor.Invalidate()
	local catRes = advisor.Evaluate(30, "group", true)
	local catThorns = FindEntry(catRes, "druidBuffs", "thorns")
	assert(advisor.Best("druidForms", 30, "group", true).key == "cat"
		and catThorns and catThorns.metric == ns.L.BUFFADV_SITUATIONAL_NO_HITS,
		"Feral Cat recommends Cat Form and marks group Thorns situational")

	-- 5. Druid DPSSim (Oil + Form recognized) & Druid Stance/Action-Bar Glow.
	mainEnchant, activeForm = 2628, 768 -- Brilliant Wizard Oil + Cat Form
	sim.Open()
	Click(panel.run)
	Click(panel.save)
	local dSnap = sim.cdb.baseline
	assert(dSnap and dSnap.other == "" and dSnap.stance == 768,
		"DPSSim recognizes Druid Weapon Oil and Cat Form without unsupported enchant flag")
	assert(LabelText(panel.currentSetup):find("Brilliant Wizard Oil", 1, true)
		and LabelText(panel.currentSetup):find("Cat Form", 1, true),
		"DPSSim setup label names Druid Weapon Oil and Form")
	Click(panel.clear)
	panel:Hide()

	tree, preset, activeForm, activeAuras = 1, 1, nil, {}
	local btnMotW, btnBear, btnCat, btnMoonkin = CreateFrame("Button"), CreateFrame("Button"), CreateFrame("Button"), CreateFrame("Button")
	btnMotW.action = 1
	ActionBarButtonEventsFrame.frames = { btnMotW }
	MockGlobals({
		GetActionInfo = function() return "spell", 9885 end,
		StanceBar = { actionButtons = { btnBear, btnCat, btnMoonkin } },
	})
	visuals.db.druidRecommendations = true
	advisor.UpdateDruidWatch()
	assert(advisor.DruidGlows[btnMotW] and advisor.DruidGlows[btnMotW]:IsShown()
		and advisor.DruidGlows[btnMoonkin] and advisor.DruidGlows[btnMoonkin]:IsShown(),
		"Balance Druid missing MotW & Moonkin Form highlights both")
	activeForm, activeAuras = 24858, { [9885] = true, [16864] = true }
	advisor.UpdateDruidWatch()
	assert(not advisor.DruidGlows[btnMotW]:IsShown() and not advisor.DruidGlows[btnMoonkin]:IsShown(),
		"Shapeshifting & buffing clears Druid glows")
	visuals.db.druidRecommendations = false
	advisor.UpdateDruidWatch()

	-- 6. Shift-only tooltips for Weapon Oils (Druid Balance).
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
	local wizData, blessData = MakeItemData(20749), MakeItemData(23123)
	GameTooltip, ItemRefTooltip, ShoppingTooltip1 = MakeTip(wizData), MakeTip(blessData), MakeTip(wizData)
	onItem(GameTooltip, wizData)
	assert(not TipText(GameTooltip):find(ns.L.TOOLTIP_BUFFADV_OIL_HEADER, 1, true),
		"weapon oil tooltip stays clean without Shift")
	shift = true
	onShift(nil, nil, "LSHIFT")
	assert(GameTooltip.refreshed == 1 and TipText(GameTooltip):find(ns.L.TOOLTIP_BUFFADV_OIL_HEADER, 1, true)
		and TipText(GameTooltip):find(ns.L.TOOLTIP_BUFFADV_BEST_TAG, 1, true),
		"holding Shift shows recommended Brilliant Wizard Oil for Balance Druid")
	assert(ItemRefTooltip.refreshed == 1 and TipText(ItemRefTooltip):find("Brilliant Wizard Oil", 1, true),
		"holding Shift on Blessed Wizard Oil (not in bags) shows top recommendation")
	onItem(ShoppingTooltip1, wizData)
	assert(not TipText(ShoppingTooltip1):find(ns.L.TOOLTIP_BUFFADV_OIL_HEADER, 1, true),
		"comparison tooltip omits weapon oil rating")
	shift = false
	onShift(nil, nil, "RSHIFT")
	assert(not TipText(GameTooltip):find(ns.L.TOOLTIP_BUFFADV_OIL_HEADER, 1, true),
		"releasing Shift clears weapon oil rating")

	-- Restore all mocked state cleanly.
	GameTooltip, ItemRefTooltip, ShoppingTooltip1 = savedTip, savedRef, savedShop
	IsShiftKeyDown, issecretvalue = savedShift, savedSecrets
	tooltipMod.db.shiftInfo, tooltipMod.db.buffAdvisorInfo = savedTipShiftInfo, savedTipBuffAdv
	visuals.db.hunterRecommendations = savedVisualsHunter
	visuals.db.druidRecommendations = savedVisualsDruid
	ActionBarButtonEventsFrame.frames = savedActionFrames
	ns.BuffsPrivate.classDB = savedBuffsClassDB
	ns.BuffsPrivate.playerClass = savedBuffsClass
	ns:GetModule("Items").cdb.scoreSpec = savedScoreSpec
	ns.StatWeights = savedStatWeights
	Enum.WeaponSlot = savedWeaponSlot
	Enum.ItemEnchantType = savedEnchantType
	Enum.TooltipDataType = savedTooltipTypes
	RestoreGlobals()
	advisor.Invalidate()
	advisor.UpdateHunterWatch()
	advisor.UpdateDruidWatch()
	print("BuffAdvisor Hunter & Druid OK")
end)()
