-- BuffAdvisor, gear-sensitive Paladin/Shaman rankings, glow geometry and recommendations.
local function RunBuffAdvisorTests()
	local advisor = ns.BuffAdvisor
	local visuals = ns:GetModule("Visuals")
	local sim = ns:GetModule("DPSSim")
	assert(advisor, "BuffAdvisor module loaded")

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

	-- 1. Paladin: Blessings (Might vs. Kings scaling & active Kings de-biasing),
	-- Seals (slow 2H -> Command, fast 1H + SP -> Righteousness, Prot+Shield -> Fury),
	-- Auras (Solo Ret -> Retribution Aura, Group DD -> Devotion / 0 hit DPS).
	local class, tree = "PALADIN", 3
	local stats = { 50, 30, 45, 35, 30 } -- STR, AGI, STA, INT, SPI
	local speed, low, high, equipLoc, hasShield = 3.6, 380, 440, "INVTYPE_2HWEAPON", false
	local holySP, fireSP, frostSP, natureSP = 40, 0, 0, 0
	local crit, spellCrit, haste, maxMana = 18, 12, 0, 3200
	local activeAuras, mainEnchant, inCombat, inGroup = {}, nil, false, false
	local known = {
		[25291] = true, [20217] = true, [25290] = true, -- BoM R7, BoK, BoW R6
		[10301] = true, [10293] = true, [19746] = true, -- Ret R5, Devo R7, Conc
		[20920] = true, [20293] = true, [1311656] = true, [20357] = true, [20349] = true,
	}
	local spellNames = {
		[25291] = "Blessing of Might", [19740] = "Blessing of Might", [25782] = "Greater Blessing of Might",
		[20217] = "Blessing of Kings", [25898] = "Greater Blessing of Kings",
		[25290] = "Blessing of Wisdom", [19742] = "Blessing of Wisdom", [25894] = "Greater Blessing of Wisdom",
		[10301] = "Retribution Aura", [7294] = "Retribution Aura",
		[10293] = "Devotion Aura", [465] = "Devotion Aura",
		[19746] = "Concentration Aura",
		[20920] = "Seal of Command", [20375] = "Seal of Command",
		[20293] = "Seal of Righteousness", [20154] = "Seal of Righteousness", [21084] = "Seal of Righteousness",
		[1311656] = "Seal of Fury", [1311649] = "Seal of Fury",
		[20357] = "Seal of Wisdom", [20166] = "Seal of Wisdom",
		[20349] = "Seal of Light", [20165] = "Seal of Light",
		[16316] = "Rockbiter Weapon", [8017] = "Rockbiter Weapon",
		[16342] = "Flametongue Weapon", [8024] = "Flametongue Weapon",
		[16356] = "Frostbrand Weapon", [8033] = "Frostbrand Weapon",
		[16362] = "Windfury Weapon", [8232] = "Windfury Weapon",
		[10432] = "Lightning Shield", [324] = "Lightning Shield",
		[408510] = "Water Shield",
		[25361] = "Strength of Earth Totem", [10408] = "Stoneskin Totem",
		[25359] = "Grace of Air Totem", [10614] = "Windfury Totem",
		[10497] = "Mana Spring Totem", [10463] = "Healing Stream Totem",
	}
	local spellDescs = {
		-- German-style tooltips with leading range/duration/target numbers must never corrupt DB2 values.
		[25291] = "Belegt 1 befreundetes Ziel 10 Min. lang mit einem Segen, der die AP um 133 erhöht.",
		[25290] = "Belegt 1 befreundetes Ziel 10 Min. lang mit 40 Mana alle 5 Sek.",
		[10293] = "Gewährt Gruppenmitgliedern innerhalb von 30 Metern 735 zusätzliche Rüstung.",
		[10301] = "Fügt jedem Gegner innerhalb von 30 Metern 20 Heiligschaden zu.",
		[1311656] = "Füllt Euch 30 Sek. lang mit Zorn und verursacht 9 Heiligschaden.",
		[16316] = "Erhöht die Nahkampfangriffskraft 60 Min. lang um 554.",
		[16342] = "Jeder Treffer verursacht zusätzlichen Feuerschaden. Hält 60 Min. lang an.",
		[16356] = "Verlangsamt um 25% und verursacht 158 Frostschaden.",
		[16362] = "Eine Chance von 20% auf 2 zusätzliche Angriffe mit 333 AP.",
	}
	local oldStatWeights = ns.StatWeights
	local weightsByClass = {
		PALADIN = {
			{ HEAL = 1, SP = 0.85, INT = 0.85, SPI = 0.55, MP5 = 0.5, STA = 0.3, ARMOR = 0.005 },
			{ STA = 1.5, STR = 0.8, AP = 0.35, AGI = 0.8, INT = 0.5, SP = 0.8, ARMOR = 0.1 },
			{ STR = 2, AGI = 2.5, INT = 2.9, SP = 3.8, HOLY = 3.8, AP = 0.8, STA = 0.3, ARMOR = 0.01 },
		},
		SHAMAN = {
			{ SP = 1, NATURE = 0.9, INT = 0.35, MP5 = 0.35, AP = 0 },
			{ STR = 2.2, AGI = 1.4, INT = 1.15, AP = 1, SP = 0.65, MP5 = 0.1 },
			{ HEAL = 1, SP = 0.85, INT = 0.62, MP5 = 0.45, AP = 0 },
		},
	}
	ns.StatWeights = function() return weightsByClass[class][tree], "Spec " .. tree, tree end
	local fakeSlots = { MainHand = 0, OffHand = 1, Ranged = 2 }
	local oldWeaponSlot = rawget(Enum, "WeaponSlot")
	Enum.WeaponSlot = fakeSlots
	MockGlobals({
		UnitClass = function() return class, class end,
		UnitLevel = function() return 60 end,
		UnitStat = function(_, index) return stats[index], stats[index], 0, 0 end,
		UnitAttackPower = function() return 600, 0, 0 end,
		UnitDamage = function() return low, high, 0, 0, 0, 0, 1 end,
		UnitAttackSpeed = function() return speed end,
		GetCritChance = function() return crit end,
		GetMeleeHaste = function() return haste end,
		GetSpellBonusDamage = function(school)
			return ({ [2] = holySP, [3] = fireSP, [4] = natureSP, [5] = frostSP })[school] or 0
		end,
		GetSpellCritChance = function() return spellCrit end,
		UnitArmor = function() return 3000, 3000 end,
		UnitPowerMax = function() return maxMana end,
		InCombatLockdown = function() return inCombat end,
		IsInGroup = function() return inGroup end,
		GetInventoryItemID = function(_, slot)
			if slot == INVSLOT_MAINHAND then return 1001 end
			if slot == INVSLOT_OFFHAND and hasShield then return 1002 end
		end,
		GetInventoryItemLink = function(_, slot)
			if slot == INVSLOT_MAINHAND then return "|Hitem:1001:0|h[Test weapon]|h" end
		end,
		C_Item = {
			GetItemInfoInstant = function(id)
				if id == 1002 then return id, nil, nil, "INVTYPE_SHIELD", nil, Enum.ItemClass.Armor, Enum.ItemArmorSubclass.Shield end
				return id, nil, nil, equipLoc, nil, Enum.ItemClass.Weapon, 1
			end,
			GetItemNameByID = function() return "Test weapon" end,
			GetWeaponEnchantInfo = function()
				return { { hasEnchant = mainEnchant ~= nil, enchantID = mainEnchant } }
			end,
		},
		C_Spell = {
			GetSpellName = function(id) return spellNames[id] end,
			GetSpellTexture = function(id) return 130000 + (id % 1000) end,
			GetSpellDescription = function(id) return spellDescs[id] end,
		},
		C_SpellBook = {
			IsSpellKnown = function(id) return known[id] == true end,
			FindSpellBookSlotForSpell = function() return nil end,
		},
		IsPlayerSpell = function(id) return known[id] == true end,
		C_ClassTalents = { GetActiveConfigID = function() return nil end },
		C_UnitAuras = { GetUnitAuras = function() return activeAuras end },
		C_Secrets = { ShouldAurasBeSecret = function() return false end },
		C_EventUtils = { IsEventValid = function() return true end },
		C_Texture = {
			GetAtlasInfo = function(name)
				if name == "rotationhelper-procloopblue-flipbook" or name == "ui-hud-actionbar-iconframe-border" then
					return { width = 46, height = 45 }
				end
			end,
		},
	})

	-- Low-gear Retribution Paladin: Blessing of Might (+133 AP = 106.4 EP) beats Kings (~30 EP).
	advisor.Invalidate()
	local bestBlessing = advisor.Best("blessings", 30, "solo", true)
	assert(bestBlessing and bestBlessing.key == "might", "low-gear Retribution prefers Blessing of Might")

	-- High-gear Retribution Paladin: Kings (+10% of high stats) overtakes Blessing of Might.
	stats = { 280, 160, 260, 190, 80 }
	advisor.Invalidate()
	bestBlessing = advisor.Best("blessings", 30, "solo", true)
	assert(bestBlessing and bestBlessing.key == "kings", "high-gear Retribution prefers Blessing of Kings")
	local kingsScoreUnbuffed = bestBlessing.score

	-- Active Blessing of Kings is removed from the base before scoring (no 10% self-inflation).
	stats = { 308, 176, 286, 209, 88 }
	activeAuras = { { spellId = 20217, name = "Blessing of Kings", auraInstanceID = 1 } }
	advisor.Invalidate()
	bestBlessing = advisor.Best("blessings", 30, "solo", true)
	assert(bestBlessing and bestBlessing.key == "kings" and math.abs(bestBlessing.score - kingsScoreUnbuffed) < 0.05,
		"active Blessing of Kings is cleanly removed from baseline stats")
	activeAuras = {}

	-- Slow 2H weapon: Seal of Command beats Seal of Righteousness.
	local bestSeal = advisor.Best("seals", 30, "solo", true)
	assert(bestSeal and bestSeal.key == "sealCommand", "slow 2H Retribution prefers Seal of Command")

	-- Fast 1H weapon + Spell Power: Seal of Righteousness beats Seal of Command.
	speed, low, high, equipLoc, holySP = 1.5, 55, 75, "INVTYPE_WEAPON", 220
	advisor.Invalidate()
	bestSeal = advisor.Best("seals", 30, "solo", true)
	assert(bestSeal and bestSeal.key == "sealRighteousness", "fast 1H with spell power prefers Seal of Righteousness")

	-- Protection Paladin with shield prefers Seal of Fury and Devotion Aura.
	tree, hasShield = 2, true
	advisor.Invalidate()
	assert(advisor.Best("seals", 30, "group", true).key == "sealFury", "Protection with shield prefers Seal of Fury")
	assert(advisor.Best("auras", 30, "group", true).key == "devotion", "Protection prefers Devotion Aura")

	-- Holy seal values follow the client's triggered spells (20351: 90 mana, 20340: 94 healing).
	tree = 1
	advisor.Invalidate()
	local holySeals = {}
	for _, group in ipairs(advisor.Evaluate(30, "group", true).groups) do
		if group.id == "seals" then
			for _, entry in ipairs(group.entries) do holySeals[entry.key] = entry.score end
		end
	end
	assert(holySeals.sealWisdom == 1090 and holySeals.sealLight == 594, "Holy seal values match the client spells")

	-- Solo Retribution prefers Retribution Aura; Group DD drops Retribution Aura to 0 hit DPS.
	tree, hasShield = 3, false
	advisor.Invalidate()
	local soloAura = advisor.Best("auras", 30, "solo", true)
	assert(soloAura and soloAura.key == "retribution" and soloAura.dps > 0, "solo Retribution prefers Retribution Aura")
	advisor.Invalidate()
	local groupRes = advisor.Evaluate(30, "group", true)
	local groupAura = advisor.Best("auras", 30, "group", true)
	assert(groupRes and groupAura and groupAura.key == "devotion", "group DD drops Retribution Aura below Devotion")

	-- Combat returns the cached evaluation safely without failing.
	inCombat = true
	local cached, tag = advisor.Evaluate(30, "group", true)
	assert(cached == groupRes and tag == "cached", "in-combat evaluation returns last safe cache")
	inCombat = false

	-- 2. Shaman: simultaneous imbue comparison without recasting + Rockbiter de-biasing + Totems + Shields.
	class, tree = "SHAMAN", 2
	known = {
		[16316] = true, [16342] = true, [16356] = true, [16362] = true,
		[10432] = true, [408510] = true,
		[25361] = true, [10408] = true, [25359] = true, [10614] = true, [10497] = true, [10463] = true,
	}
	-- Slow heavy 2H weapon: Windfury wins, even when Rockbiter is currently applied on the weapon.
	speed, low, high, equipLoc, fireSP, frostSP = 3.5, 420, 480, "INVTYPE_2HWEAPON", 20, 20
	mainEnchant = nil
	advisor.Invalidate()
	local wfUnbuffed = advisor.Best("imbues", 30, "solo", true)
	assert(wfUnbuffed and wfUnbuffed.key == "wind", "slow high-damage 2H Shaman prefers Windfury Weapon")
	-- Apply Rockbiter R7 (+554 AP -> +554/14 * 3.5 = +138.5 avg weapon damage) and verify Windfury DPS stays identical.
	mainEnchant, low, high = 1664, 420 + 138.5, 480 + 138.5
	advisor.Invalidate()
	local wfWithRock = advisor.Best("imbues", 30, "solo", true)
	assert(wfWithRock and wfWithRock.key == "wind" and math.abs(wfWithRock.dps - wfUnbuffed.dps) < 0.05,
		"active Rockbiter is cleanly subtracted before comparing imbues")

	do
		local tooltip = ns:GetModule("Tooltip")
		local onSpell = upvalue(tooltip.OnInitialize, "OnWeaponBuffSpell")
		local onItem = upvalue(tooltip.OnInitialize, "OnWeaponBuffItem")
		local enabled, armor = tooltip.db.weaponBuffDPS, sim.cdb.armor
		assert(enabled, "weapon buff tooltip defaults to enabled")
		sim.cdb.armor = 30

		local tooltipData, owner, info
		local lines = {}
		local savedTooltip = GameTooltip
		GameTooltip = {
			IsForbidden = function() return false end,
			GetOwner = function() return owner end,
			GetPrimaryTooltipData = function() return tooltipData end,
			GetPrimaryTooltipInfo = function() return info end,
			AddLine = function(_, line) lines[#lines + 1] = line end,
		}
		local function ExpectedLine(dps)
			return ns.L.TOOLTIP_WEAPON_BUFF_DPS_VALUE:format(dps)
		end

		tooltipData = { id = 16362 } -- Windfury rank 4, compared without active Rockbiter's AP
		onSpell(GameTooltip, tooltipData)
		assert(lines[1] == ExpectedLine(wfUnbuffed.dps), "spell tooltip matches the advisor estimate")
		tooltipData = { id = 8232 }
		onSpell(GameTooltip, tooltipData)
		assert(lines[2] and lines[2] ~= lines[1], "spell tooltip uses its explicit rank")
		local fireDPS = (99.92 / 4 + 0.10 * fireSP / speed) * (1 + spellCrit / 200)
		assert(math.abs(advisor.MainHandImbueDPS(16342) - fireDPS) < 0.001, "Flametongue uses weapon speed and spell power")
		onSpell(GameTooltip, { id = 16362 })
		assert(#lines == 2, "appended spell data is ignored")

		tooltipData = { id = 1001 }
		info = { getterName = "GetInventoryItem", getterArgs = { "player", INVSLOT_MAINHAND } }
		onItem(GameTooltip, tooltipData)
		assert(#lines == 2, "ordinary equipped item tooltips do not show the buff estimate")
		owner = { auraType = "TempEnchant" }
		onItem(GameTooltip, tooltipData)
		local rockDPS = 554 / 14 * 1.18 * 0.70
		assert(lines[3] == ExpectedLine(rockDPS), "native buff tooltip uses the active enchant")
		mainEnchant = 7566
		onItem(GameTooltip, tooltipData)
		local frostDPS = (158 + 0.10 * frostSP) * (1 + 0.12 / 2) * 9 / 60
		assert(lines[4] == ExpectedLine(frostDPS), "enchant alias uses the rank and invalidates the previous result")

		tooltip.db.weaponBuffDPS = false
		onItem(GameTooltip, tooltipData)
		assert(#lines == 4, "the tooltip option disables the estimate")
		tooltip.db.weaponBuffDPS = true
		inCombat = true
		onItem(GameTooltip, tooltipData)
		inCombat = false
		info.getterArgs[2] = INVSLOT_OFFHAND
		onItem(GameTooltip, tooltipData)
		info.getterArgs[2], mainEnchant = INVSLOT_MAINHAND, 9999
		onItem(GameTooltip, tooltipData)
		assert(#lines == 4, "combat, the off hand, and unknown enchants do not reuse a cached estimate")

		GameTooltip, tooltip.db.weaponBuffDPS, sim.cdb.armor, mainEnchant = savedTooltip, enabled, armor, 1664
		advisor.Invalidate()
	end

	-- Windfury Totem can trigger alongside an active weapon imbue.
	local airBest = advisor.Best("airTotems", 30, "group", true)
	assert(airBest and airBest.key == "windfuryTotem" and airBest.dps > 0, "Windfury Totem stacks with Rockbiter")

	do
		local tooltip = ns:GetModule("Tooltip")
		local onSpell = upvalue(tooltip.OnInitialize, "OnWeaponBuffSpell")
		local onItem = upvalue(tooltip.OnInitialize, "OnWeaponBuffItem")
		local onAura = upvalue(tooltip.OnInitialize, "OnWeaponBuffAura")
		local tooltipData, info, auraSpell
		local lines = {}
		local tooltipFrame = {
			IsForbidden = function() return false end,
			GetOwner = function() return { auraType = "TempEnchant" } end,
			GetPrimaryTooltipData = function() return tooltipData end,
			GetPrimaryTooltipInfo = function() return info end,
			AddLine = function(_, line) lines[#lines + 1] = line end,
		}
		local savedTooltip, savedItem, savedSpeed = GameTooltip, GetInventoryItemID, UnitAttackSpeed
		local savedEnchant, savedItemName, savedArmor = C_Item.GetWeaponEnchantInfo, C_Item.GetItemNameByID, sim.cdb.armor
		GameTooltip, sim.cdb.armor = tooltipFrame, 30
		C_UnitAuras.GetAuraDataByAuraInstanceID = function(unit, id)
			assert(unit == "player" and id == 7000, "read the player's aura instance")
			return { spellId = auraSpell }
		end
		local L = ns.L
		class, auraSpell = "PALADIN", 20349
		tooltipData, info = { id = 7000 }, { getterName = "GetUnitAuraByAuraInstanceID", getterArgs = { "player", 7000 } }
		onAura(tooltipFrame, tooltipData)
		assert(lines[1] == L.TOOLTIP_WEAPON_BUFF_HPS_VALUE:format(23.5), "max rank Seal of Light HPS on active aura")
		tooltipData = { id = 20347 }
		onSpell(tooltipFrame, tooltipData)
		assert(lines[2] == L.TOOLTIP_WEAPON_BUFF_HPS_VALUE:format(53 / 4), "Seal of Light spell tooltip uses the shown rank")
		tooltipData = { id = 20154 }
		onSpell(tooltipFrame, tooltipData)
		assert(lines[3] and lines[3]:find("DPS", 1, true), "damage seal on spell tooltip")
		tooltipData, auraSpell, class = { id = 7000 }, 10612, "WARRIOR"
		onAura(tooltipFrame, tooltipData)
		assert(lines[4] == L.TOOLTIP_WEAPON_BUFF_DPS_VALUE:format(airBest.dps), "Windfury aura shows a non-Shaman the estimate")
		info.getterArgs[1] = "party1"
		onAura(tooltipFrame, tooltipData)
		assert(#lines == 4, "someone else's aura does not use the player's weapon")
		info.getterArgs[1] = "player"
		C_Secrets.ShouldAurasBeSecret = function() return true end
		onAura(tooltipFrame, tooltipData)
		assert(#lines == 4, "aura restrictions prevent estimating from protected tooltips")
		C_Secrets.ShouldAurasBeSecret = function() return false end

		class = "ROGUE"
		GetInventoryItemID = function(_, slot) if slot == INVSLOT_MAINHAND or slot == INVSLOT_OFFHAND then return 1001 end end
		UnitAttackSpeed = function() return 2.8, 1.4 end
		C_Item.GetItemNameByID = function(id) return ({ [8928] = "Instant Poison VI", [3824] = "Shadow Oil" })[id] end
		C_Item.GetWeaponEnchantInfo = function(slot)
			if slot == fakeSlots.OffHand then return {
				{ hasEnchant = true, enchantID = 25 }, { hasEnchant = true, enchantID = 625 },
			} end
			return {}
		end
		info = { getterName = "GetInventoryItem", getterArgs = { "player", INVSLOT_OFFHAND } }
		tooltipData = { id = 1001 }
		onItem(tooltipFrame, tooltipData)
		local poisonDamage = (106 + 0.01205 * 600) * 1.06 * 0.20
		assert(lines[6] == L.TOOLTIP_WEAPON_BUFF_NAMED:format("Instant Poison VI",
			L.TOOLTIP_WEAPON_BUFF_DPS_VALUE:format(poisonDamage / 1.4)), "both applied effects appear on the off hand")
		local oilDamage = 67.5 + 0.56 * 0
		local oilDPS = oilDamage * 1.06 * 0.15 / ((1 + 0.15 * 7) * 1.4)
		assert(lines[5] == L.TOOLTIP_WEAPON_BUFF_NAMED:format("Shadow Oil",
			L.TOOLTIP_WEAPON_BUFF_DPS_VALUE:format(oilDPS)), "Shadow Oil accounts for its measured cooldown")

		tooltipData = { id = 8928 }
		onItem(tooltipFrame, tooltipData)
		assert(lines[7] == L.TOOLTIP_WEAPON_BUFF_NAMED:format(L.TOOLTIP_WEAPON_BUFF_MAIN,
			L.TOOLTIP_WEAPON_BUFF_DPS_VALUE:format(poisonDamage / 2.8)), "unapplied poison uses the actual main-hand speed")
		assert(lines[8] == L.TOOLTIP_WEAPON_BUFF_NAMED:format(L.TOOLTIP_WEAPON_BUFF_OFF,
			L.TOOLTIP_WEAPON_BUFF_DPS_VALUE:format(poisonDamage / 1.4)), "unapplied poison also shows the off-hand estimate")
		tooltipData = { id = 20844 }
		onItem(tooltipFrame, tooltipData)
		assert(lines[9] == L.TOOLTIP_WEAPON_BUFF_DEADLY:format((31 + 0.0089 * 4 / 3 * 600) * 5 / 3) and #lines == 9,
			"Deadly Poison uses max stacks as a single shared rate")
		tooltipData = { id = 17953 }
		onSpell(tooltipFrame, tooltipData)
		assert(lines[10] == L.TOOLTIP_WEAPON_BUFF_FIRESTONE:format(21, 2), "Firestone spell shows actual stats")
		tooltipData = { id = 13603 }
		onItem(tooltipFrame, tooltipData)
		assert(lines[11] == L.TOOLTIP_WEAPON_BUFF_SPELLSTONE:format(21, 2), "Spellstone item shows actual stats")

		GameTooltip, GetInventoryItemID, UnitAttackSpeed = savedTooltip, savedItem, savedSpeed
		C_Item.GetWeaponEnchantInfo, C_Item.GetItemNameByID, sim.cdb.armor = savedEnchant, savedItemName, savedArmor
		C_UnitAuras.GetAuraDataByAuraInstanceID = nil
		class = "SHAMAN"
		advisor.Invalidate()
	end

	-- Fast weapon + high Fire SP: Flametongue wins over Rockbiter & Windfury.
	mainEnchant, speed, low, high, equipLoc, fireSP = nil, 1.5, 50, 70, "INVTYPE_WEAPON", 450
	advisor.Invalidate()
	local ftBest = advisor.Best("imbues", 30, "solo", true)
	assert(ftBest and ftBest.key == "fire", "fast weapon with high fire spell power prefers Flametongue")

	-- Shields: Restoration with high mana prefers Water Shield; solo Enhancement with low mana prefers Lightning Shield.
	tree, maxMana = 3, 6000
	advisor.Invalidate()
	assert(advisor.Best("shields", 30, "group", true).key == "waterShield", "Restoration prefers Water Shield")
	tree, maxMana = 2, 1800
	advisor.Invalidate()
	assert(advisor.Best("shields", 30, "solo", true).key == "lightningShield", "solo Enhancement prefers Lightning Shield")

	-- 3. Glow geometry & FlipBook lifecycle (never leaves the raw 6x5 spritesheet visible).
	local glowStore = {}
	local playCount, stopCount = 0, 0
	local savedCreateFrame = CreateFrame
	CreateFrame = function(kind, name, ...)
		local f = savedCreateFrame(kind, name, ...)
		local origTex = f.CreateTexture
		f.CreateTexture = function(self, ...)
			local tex = origTex(self, ...)
			local origAG = tex.CreateAnimationGroup
			tex.CreateAnimationGroup = function(t, ...)
				local ag = origAG(t, ...)
				ag.playing = false
				ag.IsPlaying = function(s) return s.playing end
				ag.Play = function(s) s.playing = true playCount = playCount + 1 end
				ag.Stop = function(s) s.playing = false stopCount = stopCount + 1 end
				return ag
			end
			return tex
		end
		return f
	end
	local actionBtn = CreateFrame("Button")
	actionBtn.w, actionBtn.h = 45, 45
	local glow = ns.ShowRecommendationGlow(glowStore, actionBtn)
	CreateFrame = savedCreateFrame
	assert(glow:IsShown() and rawget(glow, "flipbook") and rawget(glow, "edge") and not rawget(glow, "border"),
		"glow uses native flipbook and edge highlight instead of thin pixel border")
	assert(glow.flipbook:GetAlpha() == 0, "flipbook base alpha stays 0 so stopped state never shows the 6x5 grid")
	assert(glow.flipAnim:IsPlaying() and glow.pulse:IsPlaying() and playCount >= 2,
		"first ShowRecommendationGlow immediately starts FlipBook and pulse animations")
	-- Simulate parent hide stopping animations, then OnShow restarting them.
	glow:GetScript("OnHide")(glow)
	assert(not glow.flipAnim:IsPlaying() and stopCount >= 2, "OnHide stops animations cleanly")
	glow:GetScript("OnShow")(glow)
	assert(glow.flipAnim:IsPlaying() and glow.pulse:IsPlaying(), "OnShow restarts FlipBook after parent show")
	local stanceBtn = CreateFrame("Button")
	stanceBtn.w, stanceBtn.h = 30, 30
	local stanceGlow = ns.ShowRecommendationGlow(glowStore, stanceBtn)
	assert(stanceGlow:IsShown(), "glow works on smaller StanceBar buttons")
	ns.HideRecommendationGlow(glow)
	assert(not glow:IsShown(), "HideRecommendationGlow hides the frame")

	-- Shaman weapon-imbue action bar highlight: lights Flametongue (best), hides once imbue is applied.
	local savedButtons = ActionBarButtonEventsFrame.frames
	local savedGetAction, savedShamanOpt = GetActionInfo, visuals.db.shamanRecommendations
	local btnFire, btnWind = CreateFrame("Button"), CreateFrame("Button")
	btnFire.action, btnWind.action = 1, 2
	ActionBarButtonEventsFrame.frames = { btnFire, btnWind }
	GetActionInfo = function(slot) return "spell", slot == 1 and 16342 or 16362 end
	visuals.db.shamanRecommendations = true
	local resting = true
	MockGlobals({ IsResting = function() return resting end })
	mainEnchant = nil
	advisor.UpdateShamanWatch()
	assert(not advisor.ShamanGlows[btnFire], "Shaman weapon imbue does not glow when logging in at rest")
	local watch = uv(advisor.UpdateShamanWatch, "shamanWatch")
	local savedRegisterEvent = watch.RegisterEvent
	local listensForResting
	watch.RegisterEvent = function(_, event)
		if event == "PLAYER_UPDATE_RESTING" then listensForResting = true end
	end
	advisor.UpdateShamanWatch()
	watch.RegisterEvent = savedRegisterEvent
	assert(listensForResting, "Shaman weapon imbue listens for rest area changes")
	local onShamanEvent = watch:GetScript("OnEvent")
	resting = false
	onShamanEvent(watch, "PLAYER_UPDATE_RESTING")
	assert(advisor.ShamanGlows[btnFire] and advisor.ShamanGlows[btnFire]:IsShown(),
		"leaving a rest area highlights the dynamically strongest weapon imbue")
	assert(not (advisor.ShamanGlows[btnWind] and advisor.ShamanGlows[btnWind]:IsShown()),
		"non-optimal weapon imbue does not glow")
	resting = true
	onShamanEvent(watch, "PLAYER_UPDATE_RESTING")
	assert(not advisor.ShamanGlows[btnFire]:IsShown(), "entering a rest area clears the Shaman highlight")
	mainEnchant = 1666 -- Flametongue active
	resting = false
	onShamanEvent(watch, "PLAYER_UPDATE_RESTING")
	assert(not advisor.ShamanGlows[btnFire]:IsShown(), "leaving a rest area with an active imbue keeps the highlight hidden")
	mainEnchant = nil
	advisor.UpdateShamanWatch()
	assert(advisor.ShamanGlows[btnFire]:IsShown(), "the Shaman highlight can show again outside a rest area")
	visuals.db.shamanRecommendations = false
	advisor.UpdateShamanWatch()
	assert(not advisor.ShamanGlows[btnFire]:IsShown(), "disabling shamanRecommendations clears highlights")

	-- Paladin: readable aura without numeric auraInstanceID must not disable recommendations.
	class, tree = "PALADIN", 3
	stats = { 280, 160, 260, 190, 80 }
	known = { [25291] = true, [20217] = true, [10301] = true, [10293] = true }
	local btnMight, btnKings, btnRetAura = CreateFrame("Button"), CreateFrame("Button"), CreateFrame("Button")
	btnMight.action, btnKings.action = 1, 2
	btnRetAura.w, btnRetAura.h = 30, 30
	ActionBarButtonEventsFrame.frames = { btnMight, btnKings }
	MockGlobals({
		StanceBar = { actionButtons = { btnRetAura } },
		GetNumShapeshiftForms = function() return 1 end,
		GetShapeshiftFormInfo = function() return 1, false, true, 10301 end,
	})
	GetActionInfo = function(slot) return "spell", slot == 1 and 25291 or 20217 end
	activeAuras = { { name = "Unrelated Buff" } } -- missing auraInstanceID
	local savedPalOpt = visuals.db.paladinRecommendations
	visuals.db.paladinRecommendations = true
	visuals:OnOptionChanged("paladinRecommendations")
	local palGlows = uv(ns.VisualsPrivate.UpdatePaladinHighlights, "recommendationGlows")
	assert(palGlows[btnKings] and palGlows[btnKings]:IsShown() and not (palGlows[btnMight] and palGlows[btnMight]:IsShown()),
		"high-gear Retribution Paladin highlights Kings even when an unrelated aura lacks auraInstanceID")
	assert(palGlows[btnRetAura] and palGlows[btnRetAura]:IsShown(),
		"StanceBar aura button lights up alongside the recommended blessing")
	-- A stat event in combat must not replace the ranking with the talent-tree default (Might) until the next refresh.
	known[19740] = true -- in the game the spellbook finds Might by name, so the default would pick it
	inCombat = true
	ns.VisualsPrivate.refreshPaladinSpells = true
	ns.VisualsPrivate.UpdatePaladinHighlights(true)
	inCombat = false
	ns.VisualsPrivate.UpdatePaladinHighlights()
	assert(palGlows[btnKings]:IsShown() and not (palGlows[btnMight] and palGlows[btnMight]:IsShown()),
		"after a stat change in combat the glow still follows the ranking (Kings), not the default (Might)")
	visuals.db.paladinRecommendations = savedPalOpt
	visuals:OnOptionChanged("paladinRecommendations")

	-- /fp dps window integrates BuffAdvisor rankings, context toggle, refresh icon and live equipment updates.
	local savedContext = sim.cdb.context
	sim.cdb.context = "auto"
	sim.Open()
	local panel = ForeverPlusDPSSimWindow
	assert(panel and panel.advisorTitle and panel.context and panel.refresh and #panel.advisorRows > 0,
		"DPSSim window renders BuffAdvisor rows, context button and refresh button")
	panel.context:GetScript("OnClick")(panel.context)
	assert(sim.cdb.context == "solo", "context button cycles auto -> solo")
	-- Verify DB2 values were NOT corrupted by German tooltip range/duration numbers (1 target / 30m / 30s).
	local evalPala = advisor.Evaluate(30, "solo", true)
	local mightEntry, devoEntry, retEntry
	for _, g in ipairs(evalPala.groups) do
		for _, e in ipairs(g.entries) do
			if e.key == "might" then mightEntry = e end
			if e.key == "devotion" then devoEntry = e end
			if e.key == "retribution" then retEntry = e end
		end
	end
	assert(mightEntry and mightEntry.metric:find("+133 AP", 1, true), "Might uses exact Forever AP (133), never tooltip '1'")
	assert(devoEntry and devoEntry.metric:find("+735", 1, true), "Devotion uses exact Forever armor (735), never '30' yards")
	assert(retEntry and math.abs(retEntry.dps - 9.0) < 0.05, "Retribution uses exact damage (20 * 0.45 = 9.0), never '30' yards")
	-- Live update on PLAYER_EQUIPMENT_CHANGED recalculates automatically while the window is open.
	stats = { 50, 30, 45, 35, 30 }
	panel:GetScript("OnEvent")(panel, "PLAYER_EQUIPMENT_CHANGED")
	assert(advisor.Best("blessings", 30, "solo", true).key == "might",
		"equipment change event live-refreshes advisor while window is open")
	panel.refresh:GetScript("OnClick")(panel.refresh)
	sim.cdb.context = savedContext

	-- 4. BuffAdvisor respects manual scoreSpec (weightTree) over active talent tree,
	-- and Buffs automatic choice follows BuffAdvisor for Paladin blessings/auras and Shaman imbues/shields.
	local buffsMod = ns:GetModule("Buffs")
	local itemsMod = ns:GetModule("Items")
	local buffsUpdate = uv(buffsMod.OnLogin, "Update")
	local buffsEvaluate = uv(uv(buffsUpdate, "EvaluateOwn"), "Evaluate")
	local savedBuffsClassDB = ns.BuffsPrivate.classDB
	local savedScoreSpec = itemsMod.cdb.scoreSpec
	local savedTalentTreeOf = ns.TalentTreeOf
	local savedFindAura = uv(buffsEvaluate, "FindAura")
	local savedWeaponEnchant = uv(buffsEvaluate, "WeaponEnchantTime")
	local savedHasWeapon = uv(buffsEvaluate, "HasWeapon")
	local savedIsUsable = C_Spell.IsSpellUsable
	local savedGetAuraByName = C_UnitAuras.GetAuraDataBySpellName
	local savedUnitGroupRoles = rawget(_G, "UnitGroupRolesAssigned")

	local buffChoices = {}
	ns.BuffsPrivate.classDB = buffChoices
	setuv(buffsEvaluate, "FindAura", function() return nil end)
	setuv(buffsEvaluate, "WeaponEnchantTime", function() return nil end)
	setuv(buffsEvaluate, "HasWeapon", function() return true end)
	C_Spell.IsSpellUsable = function() return true, false end
	local singleAuras = {}
	C_UnitAuras.GetAuraDataBySpellName = function(_, name) return singleAuras[name] end
	UnitGroupRolesAssigned = function() return "NONE" end

	local blessingRem = { key = "blessing", blessings = true, cast = { 19740, 19742, 20217, 1038, 19977, 20911 } }
	local auraRem = { key = "aura", auras = { 465, 7294, 19746 }, cast = { 465, 7294, 19746 }, advisorGroup = "auras" }
	local weaponRem = { key = "weapon", weapon = "MainHand", cast = { 8232, 8024, 8017, 8033 }, advisorGroup = "imbues" }
	local shieldRem = { key = "shield", auras = { 324, 408510 }, cast = { 324, 408510 }, advisorGroup = "shields" }

	-- Regression: Protection scoreSpec (weightTree = 2) with Retribution talents (activeTree = 3),
	-- solo and without Righteous Fury -> advisor uses Prot hitRate (3.25 DPS) and Buffs offers Kings, never Might.
	class, tree = "PALADIN", 2
	itemsMod.cdb.scoreSpec = 2
	ns.TalentTreeOf = function() return "Retribution", nil, 3 end
	stats = { 65, 40, 75, 45, 35 }
	known = { [19740] = true, [19834] = true, [19742] = true, [20217] = true, [643] = true, [465] = true, [7294] = true, [19746] = true }
	spellNames[19834] = "Blessing of Might"
	spellNames[643] = "Devotion Aura"
	advisor.Invalidate()
	local protOverride = advisor.Evaluate(30, "solo", true)
	local protRetAura
	for _, g in ipairs(protOverride.groups) do
		for _, e in ipairs(g.entries) do
			if e.key == "retribution" then protRetAura = e end
		end
	end
	assert(protRetAura and math.abs(protRetAura.dps - 3.25) < 0.05,
		"BuffAdvisor uses weightTree (Protection 0.65 hitRate) over active talent tree")
	assert(select(4, buffsEvaluate(blessingRem, 60)) == 20217,
		"Buffs offers Kings (not Might) when Protection scoreSpec is set without Righteous Fury")
	assert(select(4, buffsEvaluate(auraRem, 60)) == 465,
		"Buffs offers Devotion Aura for Protection matching BuffAdvisor")

	-- Non-tank Retribution Paladin: automatic blessing follows BuffAdvisor (low gear -> Might, high gear -> Kings).
	itemsMod.cdb.scoreSpec = 0
	tree = 3
	stats = { 50, 30, 45, 35, 30 }
	known = { [25291] = true, [19740] = true, [19742] = true, [20217] = true, [10301] = true, [7294] = true, [465] = true }
	advisor.Invalidate()
	assert(select(4, buffsEvaluate(blessingRem, 60)) == 19740,
		"low-gear Retribution automatic blessing follows BuffAdvisor -> Might")
	assert(select(4, buffsEvaluate(auraRem, 60)) == 7294,
		"solo Retribution automatic aura follows BuffAdvisor -> Retribution Aura")
	stats = { 280, 160, 260, 190, 80 }
	advisor.Invalidate()
	assert(select(4, buffsEvaluate(blessingRem, 60)) == 20217,
		"high-gear Retribution automatic blessing follows BuffAdvisor -> Kings (not PickSpell Might)")
	singleAuras["Blessing of Kings"] = { expirationTime = GetTime() + 600, sourceUnit = "party1" }
	assert(select(4, buffsEvaluate(blessingRem, 60)) == 19742,
		"another Paladin's Kings is not overwritten; next free blessing (Wisdom) is chosen")
	singleAuras["Blessing of Kings"] = nil
	buffChoices.blessingChoice = 19740
	assert(select(4, buffsEvaluate(blessingRem, 60)) == 19740, "manual blessing choice overrides BuffAdvisor")
	buffChoices.blessingChoice = 0
	-- Secret/unreadable stats: Buffs falls back to BLESSING_ORDER.PALADIN (Kings), not hardcoded Might.
	local savedUnitStat = UnitStat
	UnitStat = function() return nil, nil, nil, nil end
	advisor.Invalidate()
	assert(select(4, buffsEvaluate(blessingRem, 60)) == 20217,
		"unreadable stats fall back to Paladin blessing order (Kings), never forced Might")
	UnitStat = savedUnitStat

	-- Shaman automatic weapon imbue & elemental shield in Buffs follow BuffAdvisor.
	class, tree = "SHAMAN", 2
	known = {
		[16316] = true, [8017] = true, [16342] = true, [8024] = true,
		[16356] = true, [8033] = true, [16362] = true, [8232] = true,
		[10432] = true, [324] = true, [408510] = true,
	}
	mainEnchant, speed, low, high, equipLoc, fireSP, maxMana = nil, 1.5, 50, 70, "INVTYPE_WEAPON", 450, 1800
	advisor.Invalidate()
	assert(select(4, buffsEvaluate(weaponRem, 60)) == 8024,
		"Buffs Shaman weapon imbue picks Flametongue when BuffAdvisor ranks it first")
	assert(select(4, buffsEvaluate(shieldRem, 60)) == 324,
		"Buffs solo Enhancement Shaman picks Lightning Shield")
	speed, low, high, equipLoc, fireSP = 3.5, 420, 480, "INVTYPE_2HWEAPON", 20
	advisor.Invalidate()
	assert(select(4, buffsEvaluate(weaponRem, 60)) == 8232,
		"Buffs Shaman weapon imbue switches to Windfury on slow heavy 2H")
	tree, maxMana = 3, 6000
	advisor.Invalidate()
	assert(select(4, buffsEvaluate(shieldRem, 60)) == 408510,
		"Buffs Restoration Shaman picks Water Shield matching BuffAdvisor")

	-- Changing scoreSpec triggers BuffAdvisor settings listeners.
	local notified = 0
	advisor.OnSettingsChanged(function() notified = notified + 1 end)
	itemsMod:OnOptionChanged("scoreSpec")
	assert(notified >= 1, "changing Items scoreSpec notifies BuffAdvisor listeners")

	UnitGroupRolesAssigned = savedUnitGroupRoles
	C_UnitAuras.GetAuraDataBySpellName = savedGetAuraByName
	C_Spell.IsSpellUsable = savedIsUsable
	setuv(buffsEvaluate, "FindAura", savedFindAura)
	setuv(buffsEvaluate, "WeaponEnchantTime", savedWeaponEnchant)
	setuv(buffsEvaluate, "HasWeapon", savedHasWeapon)
	ns.TalentTreeOf = savedTalentTreeOf
	itemsMod.cdb.scoreSpec = savedScoreSpec
	ns.BuffsPrivate.classDB = savedBuffsClassDB

	visuals.db.shamanRecommendations = savedShamanOpt
	ActionBarButtonEventsFrame.frames, GetActionInfo = savedButtons, savedGetAction
	ns.StatWeights = oldStatWeights
	Enum.WeaponSlot = oldWeaponSlot
	advisor.Invalidate()
	RestoreGlobals()
	print("buff advisor, gear rankings and recommendation glow OK")
end
RunBuffAdvisorTests()
