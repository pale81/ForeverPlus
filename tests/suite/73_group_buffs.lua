-- GroupBuffs: 5/10-player group buff overview, combat secret-value aura cache,
-- Shift-gated tooltips with live MODIFIER_STATE_CHANGED updates, movable bar
-- (starts locked via ns:RegisterDisplay) and group-frame docking/member icons.
(function()
	local mod = ns:GetModule("GroupBuffs")
	local L = ns.L
	assert(mod, "GroupBuffs module loaded")
	assert(mod.db.enabled == true and mod.db.displayMode == "bar" and mod.db.shiftDetails == true
		and mod.db.showUnavailable == false and mod.db.hideComplete == false, "GroupBuffs defaults")

	local newCount = 0
	for _, opt in ipairs(mod.options or {}) do
		if opt.key and opt.new == true then
			newCount = newCount + 1
		end
	end
	assert(newCount == 5, "all GroupBuffs options marked new = true")

	local inSettings = false
	for _, page in ipairs(ns.SettingsPages or {}) do
		for _, entry in ipairs(page) do
			if entry[1] == "GroupBuffs" then
				inSettings = true
			end
		end
	end
	assert(inSettings, "GroupBuffs listed in SettingsPages")

	local saved = {
		isInGroup = rawget(_G, "IsInGroup"),
		isInRaid = rawget(_G, "IsInRaid"),
		getNumGroup = rawget(_G, "GetNumGroupMembers"),
		getNumSub = rawget(_G, "GetNumSubgroupMembers"),
		unitExists = rawget(_G, "UnitExists"),
		unitIsPlayer = rawget(_G, "UnitIsPlayer"),
		unitIsUnit = rawget(_G, "UnitIsUnit"),
		unitName = rawget(_G, "UnitName"),
		unitClass = rawget(_G, "UnitClass"),
		unitGUID = rawget(_G, "UnitGUID"),
		unitDead = rawget(_G, "UnitIsDeadOrGhost"),
		unitConn = rawget(_G, "UnitIsConnected"),
		unitPowerMax = rawget(_G, "UnitPowerMax"),
		unitAuras = C_UnitAuras,
		secrets = C_Secrets,
		spellName = C_Spell.GetSpellName,
		spellTex = C_Spell.GetSpellTexture,
		spellKnown = C_SpellBook.IsSpellKnown,
		findSlot = C_SpellBook.FindSpellBookSlotForSpell,
		isPlayerSpell = rawget(_G, "IsPlayerSpell"),
		inCombat = InCombatLockdown,
		getTime = GetTime,
		isShift = rawget(_G, "IsShiftKeyDown"),
		issecret = issecretvalue,
		partyFrame = rawget(_G, "PartyFrame"),
		compactParty = rawget(_G, "CompactPartyFrame"),
		compactRaid = rawget(_G, "CompactRaidFrameContainer"),
		after = ns.After,
		runOOC = ns.RunOutOfCombat,
		gtSetOwner = GameTooltip.SetOwner,
		gtAddLine = GameTooltip.AddLine,
		gtAddDouble = GameTooltip.AddDoubleLine,
		gtShow = GameTooltip.Show,
		gtHide = GameTooltip.Hide,
		gtGetOwner = GameTooltip.GetOwner,
		gtIsOwned = GameTooltip.IsOwned,
		enabled = mod.db.enabled,
		displayMode = mod.db.displayMode,
		shiftDetails = mod.db.shiftDetails,
		showUnavailable = mod.db.showUnavailable,
		hideComplete = mod.db.hideComplete,
	}

	local inGroup, inRaid, groupCount, subCount = false, false, 0, 0
	local combat, aurasSecret, shiftDown, now = false, false, false, 1000
	local unitData = {}
	local unitAuras = {}
	local knownSpells = { [14752] = true, [27681] = true }
	local secretTokens = {}
	local oocQueue = {}

	local SPELL_NAMES = {
		[1459] = "Arcane Intellect",
		[23028] = "Arcane Brilliance",
		[1243] = "Power Word: Fortitude",
		[21562] = "Prayer of Fortitude",
		[1126] = "Mark of the Wild",
		[21849] = "Gift of the Wild",
		[20217] = "Blessing of Kings",
		[25898] = "Greater Blessing of Kings",
		[19740] = "Blessing of Might",
		[25782] = "Greater Blessing of Might",
		[19742] = "Blessing of Wisdom",
		[25894] = "Greater Blessing of Wisdom",
		[14752] = "Divine Spirit",
		[27681] = "Prayer of Spirit",
	}

	ns.After = function(_, _, fn) fn() end
	ns.RunOutOfCombat = function(fn)
		if combat then
			oocQueue[#oocQueue + 1] = fn
		else
			fn()
		end
	end

	IsInGroup = function() return inGroup end
	IsInRaid = function() return inRaid end
	GetNumGroupMembers = function() return groupCount end
	GetNumSubgroupMembers = function() return subCount end
	UnitExists = function(u) return unitData[u] ~= nil end
	UnitIsPlayer = function(u) return unitData[u] ~= nil end
	UnitIsUnit = function(a, b) return a == b end
	UnitName = function(u) return unitData[u] and unitData[u].name end
	UnitClass = function(u)
		local d = unitData[u]
		if d then return d.class, d.class end
	end
	UnitGUID = function(u) return unitData[u] and unitData[u].guid end
	UnitIsDeadOrGhost = function(u) return unitData[u] and unitData[u].dead == true or false end
	UnitIsConnected = function(u) return not (unitData[u] and unitData[u].offline == true) end
	UnitPowerMax = function(u) return unitData[u] and unitData[u].mana or 0 end
	InCombatLockdown = function() return combat end
	GetTime = function() return now end
	IsShiftKeyDown = function() return shiftDown end
	issecretvalue = function(v) return v ~= nil and secretTokens[v] == true end
	C_Secrets = { ShouldAurasBeSecret = function() return aurasSecret end }
	C_Spell.GetSpellName = function(id) return SPELL_NAMES[id] end
	C_Spell.GetSpellTexture = function(id) return 100000 + (id or 0) end
	C_SpellBook.IsSpellKnown = function(id) return knownSpells[id] == true end
	C_SpellBook.FindSpellBookSlotForSpell = function() return nil end
	IsPlayerSpell = function(id) return knownSpells[id] == true end
	C_UnitAuras = {
		GetUnitAuras = function(unit)
			return unitAuras[unit] or {}
		end,
	}

	-- Capture GameTooltip lines cleanly.
	local tipOwner, tipShown, tipLines = nil, false, {}
	GameTooltip.SetOwner = function(_, owner)
		tipOwner, tipShown, tipLines = owner, true, {}
	end
	GameTooltip.AddLine = function(_, text)
		tipLines[#tipLines + 1] = tostring(text or "")
	end
	GameTooltip.AddDoubleLine = function(_, left, right)
		tipLines[#tipLines + 1] = tostring(left or "") .. " | " .. tostring(right or "")
	end
	GameTooltip.Show = function() tipShown = true end
	GameTooltip.Hide = function() tipShown = false tipOwner = nil end
	GameTooltip.GetOwner = function() return tipOwner end
	GameTooltip.IsOwned = function(_, owner) return tipShown and tipOwner == owner end

	local function TipContains(needle)
		for i = 1, #tipLines do
			if tipLines[i]:find(needle, 1, true) then
				return true
			end
		end
		return false
	end

	mod.InvalidateSpellCache()

	-- 1. Solo and >10-player raid stay hidden.
	inGroup, inRaid, groupCount, subCount = false, false, 0, 0
	mod.Refresh()
	assert(ns.GroupBuffsPrivate.snapshot == nil, "solo produces no snapshot")
	assert(not (mod.GetBar() and mod.GetBar():IsShown()), "bar hidden when solo")

	inGroup, inRaid, groupCount = true, true, 12
	unitData = {}
	for i = 1, 12 do
		unitData["raid" .. i] = { name = "R" .. i, class = "MAGE", guid = "G-R" .. i }
	end
	mod.Refresh()
	assert(ns.GroupBuffsPrivate.snapshot == nil, "12-player raid is ignored")
	assert(not (mod.GetBar() and mod.GetBar():IsShown()), "bar hidden in >10 raid")

	-- 2. 5-player party: Mage, Priest, Druid, Paladin, Warrior.
	inGroup, inRaid, groupCount, subCount = true, false, 5, 4
	unitData = {
		player = { name = "Arkanus", class = "MAGE", guid = "G-1" },
		party1 = { name = "Lumen", class = "PRIEST", guid = "G-2" },
		party2 = { name = "Borke", class = "DRUID", guid = "G-3" },
		party3 = { name = "Valen", class = "PALADIN", guid = "G-4" },
		party4 = { name = "Eisen", class = "WARRIOR", guid = "G-5" },
	}
	unitAuras = {
		player = {
			{ name = "Arcane Brilliance", spellId = 23028, auraInstanceID = 101, expirationTime = now + 1800 },
			{ name = "Power Word: Fortitude", spellId = 1243, auraInstanceID = 102, expirationTime = now + 1200 },
			{ name = "Mark of the Wild", spellId = 1126, auraInstanceID = 103, expirationTime = now + 1200 },
			{ name = "Greater Blessing of Kings", spellId = 25898, auraInstanceID = 104, expirationTime = now + 900 },
			{ name = "Prayer of Spirit", spellId = 27681, auraInstanceID = 105, expirationTime = now + 1500 },
		},
		party1 = {
			{ name = "Arcane Intellect", spellId = 1459, auraInstanceID = 201, expirationTime = now + 1500 },
			{ name = "Prayer of Fortitude", spellId = 21562, auraInstanceID = 202, expirationTime = now + 1800 },
			{ name = "Gift of the Wild", spellId = 21849, auraInstanceID = 203, expirationTime = now + 1800 },
			{ name = "Blessing of Wisdom", spellId = 19742, auraInstanceID = 204, expirationTime = now + 300 },
		},
		party2 = {
			{ name = "Power Word: Fortitude", spellId = 1243, auraInstanceID = 301, expirationTime = now + 1200 },
			{ name = "Mark of the Wild", spellId = 1126, auraInstanceID = 302, expirationTime = now + 1200 },
		},
		party3 = {
			{ name = "Arcane Intellect", spellId = 1459, auraInstanceID = 401, expirationTime = now + 1200 },
			{ name = "Power Word: Fortitude", spellId = 1243, auraInstanceID = 402, expirationTime = now + 1200 },
			{ name = "Mark of the Wild", spellId = 1126, auraInstanceID = 403, expirationTime = now + 1200 },
			{ name = "Blessing of Might", spellId = 19740, auraInstanceID = 404, expirationTime = now + 600 },
		},
		party4 = {
			{ name = "Power Word: Fortitude", spellId = 1243, auraInstanceID = 501, expirationTime = now + 1200 },
			{ name = "Mark of the Wild", spellId = 1126, auraInstanceID = 502, expirationTime = now + 1200 },
			{ name = "Blessing of Might", spellId = 19740, auraInstanceID = 503, expirationTime = now + 600 },
		},
	}

	mod.Refresh()
	local snap = ns.GroupBuffsPrivate.snapshot
	assert(snap and snap.groupSize == 5 and snap.cached == false, "5-player snapshot built")
	local byKey = {}
	for _, st in ipairs(snap.buffs) do byKey[st.key] = st end
	assert(byKey.intellect.available and #byKey.intellect.eligible == 4 and #byKey.intellect.covered == 3 and #byKey.intellect.missing == 1,
		"AI applies only to 4 mana classes; Druid Borke misses it")
	assert(byKey.intellect.missing[1].name == "Borke", "Druid reported missing AI")
	assert(byKey.fortitude.available and #byKey.fortitude.eligible == 5 and #byKey.fortitude.missing == 0, "Fortitude full 5/5")
	assert(byKey.wild.available and #byKey.wild.eligible == 5 and #byKey.wild.missing == 0, "MotW full 5/5")
	assert(byKey.blessing.available and #byKey.blessing.eligible == 5 and #byKey.blessing.covered == 4 and #byKey.blessing.missing == 1,
		"Blessing missing on Borke (4/5)")
	assert(byKey.spirit.available and #byKey.spirit.eligible == 4 and #byKey.spirit.covered == 1 and #byKey.spirit.missing == 3,
		"Divine Spirit applies to 4 mana classes (1/4)")

	local bar = mod.GetBar()
	assert(bar and bar:IsShown(), "movable bar shown in 5-player party")
	local editEntry = ns.editFrames and ns.editFrames.GroupBuffs
	assert(editEntry and editEntry.frame == bar and bar.fpEditFrame, "bar is moved in Edit Mode")
	do
		-- In front of Blizzard's group frames (the raid container is HIGH).
		local createBar = uv(uv(mod.OnLogin, "EnsureMovableBar"), "CreateBarFrame")
		local savedCreate, savedEntry = CreateFrame, ns.editFrames.GroupBuffs
		CreateFrame = function(kind, name, ...)
			local f = savedCreate(kind, name, ...)
			f.SetFrameStrata = function(self, v) self.strataSet = v end
			f.SetFrameLevel = function(self, v) self.levelSet = v end
			return f
		end
		local probe = createBar("ForeverPlusGroupBuffsProbe")
		CreateFrame, ns.editFrames.GroupBuffs = savedCreate, savedEntry
		_G.ForeverPlusGroupBuffsProbe = nil
		assert(probe.strataSet == "HIGH" and (probe.levelSet or 0) >= 50, "bar sits in front of the group frames")
	end

	-- 2b. Only Edit Mode places the bar: refreshes leave it alone (they used to
	-- yank a dragged bar back); Edit Mode previews all buffs outside a group.
	do
		local placed = 0
		local savedClear = bar.ClearAllPoints
		bar.ClearAllPoints = function() placed = placed + 1 end
		mod.Refresh()
		assert(placed == 0 and bar:IsShown(), "refresh keeps the bar's place")
		bar.ClearAllPoints = savedClear

		local savedEdit, savedInGroup, savedCount = ns.IsEditModeActive, inGroup, groupCount
		inGroup, groupCount = false, 0
		mod.Refresh()
		assert(not bar:IsShown(), "no bar outside a group")
		ns.IsEditModeActive = function() return true end
		editEntry.onEditMode(true)
		local shown = 0
		for _, slot in ipairs(bar.Slots) do
			if slot:IsShown() then
				shown = shown + 1
			end
		end
		assert(bar:IsShown() and shown == #ns.GroupBuffsPrivate.BUFFS, "Edit Mode previews every buff outside a group")
		mod.db.enabled = false
		mod.Refresh()
		assert(not bar:IsShown(), "no preview while the overview is off")
		mod.db.enabled = true
		ns.IsEditModeActive = function() return false end
		editEntry.onEditMode(false)
		assert(not bar:IsShown(), "preview ends with Edit Mode")
		inGroup, groupCount, ns.IsEditModeActive = savedInGroup, savedCount, savedEdit
		mod.Refresh()
		assert(bar:IsShown(), "party bar back after Edit Mode")
	end

	-- 2c. A saved Mover position of the old movable bar becomes the Edit Mode position.
	do
		local createBar = uv(uv(mod.OnLogin, "EnsureMovableBar"), "CreateBarFrame")
		local migrate = uv(createBar, "MigrateDisplayPosition")
		local frames = ns.db.frames
		local savedNew = frames["FP:GroupBuffs"]
		frames["FP:GroupBuffs"] = nil
		frames["M:GroupBuffsBar"] = { point = "TOPRIGHT", x = -40, y = -300 }
		local fake = NewFrame("Frame")
		fake.GetLeft = function() return 1234 end
		fake.GetTop = function() return 765 end
		migrate(fake)
		assert(frames["M:GroupBuffsBar"] == nil and frames["FP:GroupBuffs"].x == 1234 and frames["FP:GroupBuffs"].y == 765,
			"old display point migrated to the Edit Mode position")
		frames["M:GroupBuffsBar"] = { point = "TOPLEFT", x = 5, y = 5 }
		migrate(fake)
		assert(frames["M:GroupBuffsBar"] == nil and frames["FP:GroupBuffs"].x == 1234, "existing Edit Mode position wins")
		frames["FP:GroupBuffs"] = savedNew
	end

	-- 2d. The Edit Mode selection stays above a HIGH frame (it used to sit at MEDIUM below it).
	do
		local createSelection = uv(uv(ns.RegisterEditFrame, "SetEditMode"), "CreateSelection")
		local savedCreate = CreateFrame
		local selStrata
		CreateFrame = function(...)
			local f = savedCreate(...)
			f.SetFrameStrata = function(_, v) selStrata = v end
			return f
		end
		local high = NewFrame("Frame")
		high.GetFrameStrata = function() return "HIGH" end
		createSelection({ frame = high, label = "x", db = {} })
		assert(selStrata == "HIGH", "selection follows a HIGH frame")
		local low = NewFrame("Frame")
		low.GetFrameStrata = function() return "LOW" end
		createSelection({ frame = low, label = "x", db = {} })
		assert(selStrata == "MEDIUM", "selection stays MEDIUM for lower frames")
		CreateFrame = savedCreate
	end

	-- 3. Dead / offline members are skipped from eligible missing counts.
	unitData.party2.dead = true
	mod.Refresh()
	snap = ns.GroupBuffsPrivate.snapshot
	for _, st in ipairs(snap.buffs) do byKey[st.key] = st end
	assert(#byKey.intellect.eligible == 3 and #byKey.intellect.missing == 0, "dead player excluded from missing AI")
	unitData.party2.dead = false
	mod.Refresh()

	-- 4. Shift-gated tooltip + live MODIFIER_STATE_CHANGED update.
	local slot1 = bar.Slots[1]
	assert(slot1 and slot1:IsShown() and slot1.buffKey == "intellect", "first slot is intellect")
	local eventFrame = uv(mod.OnLogin, "UpdateEventWatch")
	eventFrame = uv(eventFrame, "eventFrame")
	assert(eventFrame, "event frame exists")

	shiftDown = false
	slot1:GetScript("OnEnter")(slot1)
	assert(tipShown, "tooltip opens on slot hover")
	assert(TipContains(L.GROUPBUFFS_SHIFT_HINT), "without Shift shows Shift hint")
	assert(not TipContains("Borke"), "without Shift hides player breakdown")

	shiftDown = true
	eventFrame:GetScript("OnEvent")(eventFrame, "MODIFIER_STATE_CHANGED", "LSHIFT", 1)
	assert(TipContains("Borke") and TipContains("Arkanus"), "holding Shift live-expands player breakdown")
	assert(not TipContains(L.GROUPBUFFS_SHIFT_HINT), "holding Shift hides Shift hint")

	shiftDown = false
	eventFrame:GetScript("OnEvent")(eventFrame, "MODIFIER_STATE_CHANGED", "LSHIFT", 0)
	assert(TipContains(L.GROUPBUFFS_SHIFT_HINT) and not TipContains("Borke"), "releasing Shift collapses breakdown live")
	slot1:GetScript("OnLeave")(slot1)

	-- 5. Combat Secret Values & Out-of-Combat Aura Cache (including secret UnitGUID & multi-blessing).
	-- Give player a second blessing so removing one instance in combat keeps blessing active.
	unitAuras.player[#unitAuras.player + 1] = {
		name = "Blessing of Wisdom", spellId = 19742, auraInstanceID = 106, expirationTime = now + 600,
	}
	mod.Refresh()

	combat, aurasSecret = true, true
	unitAuras = {} -- live aura API returns nothing / is restricted in combat
	-- Even if UnitGUID becomes secret in combat, pre-combat cache must still be found via unit token.
	local secretGUID = {}
	secretTokens[secretGUID] = true
	local oldUnitGUID = UnitGUID
	UnitGUID = function() return secretGUID end

	mod.Refresh()
	snap = ns.GroupBuffsPrivate.snapshot
	for _, st in ipairs(snap.buffs) do byKey[st.key] = st end
	assert(snap.cached == true, "marks snapshot cached in combat")
	assert(#byKey.fortitude.covered == 5 and #byKey.intellect.covered == 3,
		"preserves out-of-combat aura cache during combat even when UnitGUID is secret")

	-- Secret updateInfo must not crash or wipe cache.
	local secretObj = {}
	secretTokens[secretObj] = true
	eventFrame:GetScript("OnEvent")(eventFrame, "UNIT_AURA", "player", secretObj)
	snap = ns.GroupBuffsPrivate.snapshot
	for _, st in ipairs(snap.buffs) do byKey[st.key] = st end
	assert(#byKey.fortitude.covered == 5, "secret UNIT_AURA payload keeps cache intact")

	-- Removing one of two blessings on player keeps blessing active via the remaining instance.
	eventFrame:GetScript("OnEvent")(eventFrame, "UNIT_AURA", "player", { removedAuraInstanceIDs = { 104 } })
	snap = ns.GroupBuffsPrivate.snapshot
	for _, st in ipairs(snap.buffs) do byKey[st.key] = st end
	assert(#byKey.blessing.covered == 4, "removing 1 of 2 blessings keeps blessing covered in combat")

	-- Explicit removedAuraInstanceID drops only that buff from the combat cache.
	eventFrame:GetScript("OnEvent")(eventFrame, "UNIT_AURA", "player", { removedAuraInstanceIDs = { 102 } })
	snap = ns.GroupBuffsPrivate.snapshot
	for _, st in ipairs(snap.buffs) do byKey[st.key] = st end
	assert(#byKey.fortitude.covered == 4 and #byKey.fortitude.missing == 1 and byKey.fortitude.missing[1].name == "Arkanus",
		"removed auraInstanceID updates combat cache for that buff only")
	UnitGUID = oldUnitGUID

	-- Bar tooltip shows cached-in-combat note.
	bar:GetScript("OnEnter")(bar)
	assert(TipContains(L.GROUPBUFFS_CACHED_NOTE), "tooltip shows cached-in-combat notice")
	bar:GetScript("OnLeave")(bar)

	-- Expiring cached buff times out automatically once now passes expirationTime.
	now = now + 350 -- party1 Blessing of Wisdom (300s) expires
	mod.Refresh()
	snap = ns.GroupBuffsPrivate.snapshot
	for _, st in ipairs(snap.buffs) do byKey[st.key] = st end
	assert(#byKey.blessing.covered == 3 and #byKey.blessing.missing == 2, "expired cached buff counted as missing")

	-- Leaving combat restores live aura scanning.
	combat, aurasSecret = false, false
	unitAuras = {
		player = { { spellId = 1243, auraInstanceID = 901, expirationTime = now + 1800 } },
	}
	eventFrame:GetScript("OnEvent")(eventFrame, "PLAYER_REGEN_ENABLED")
	snap = ns.GroupBuffsPrivate.snapshot
	for _, st in ipairs(snap.buffs) do byKey[st.key] = st end
	assert(snap.cached == false and #byKey.fortitude.covered == 1, "post-combat rescan reads fresh live auras")

	-- 6. Sole Priest player without Divine Spirit known hides spirit.
	unitData = {
		player = { name = "Shadowp", class = "PRIEST", guid = "G-SP" },
		party1 = { name = "Tanky", class = "WARRIOR", guid = "G-TK" },
	}
	subCount, groupCount = 1, 2
	knownSpells = { [14752] = false, [27681] = false }
	unitAuras = {}
	mod.Refresh()
	snap = ns.GroupBuffsPrivate.snapshot
	for _, st in ipairs(snap.buffs) do byKey[st.key] = st end
	assert(byKey.fortitude.available == true and byKey.spirit.available == false, "sole Priest without Spirit hides Spirit")

	-- 7. 10-player raid + group-frame docking & per-member overlays (with combat deferral).
	inGroup, inRaid, groupCount = true, true, 10
	unitData = {}
	unitAuras = {}
	for i = 1, 10 do
		unitData["raid" .. i] = { name = "Member" .. i, class = i == 1 and "MAGE" or "PRIEST", guid = "G-R10-" .. i }
	end
	knownSpells = { [14752] = true, [27681] = true }

	local fakeRaidContainer = NewFrame("Frame", "CompactRaidFrameContainer")
	fakeRaidContainer:Show()
	local fakeRaidMember = NewFrame("Button", "CompactRaidGroup1Member1")
	fakeRaidMember.unit = "raid1"
	fakeRaidMember:Show()
	CompactRaidFrameContainer = fakeRaidContainer

	mod.db.displayMode = "frame"
	combat = true
	oocQueue = {}
	mod:OnOptionChanged("displayMode")
	assert(mod.GetBar() == bar and not bar:IsShown(),
		"frame mode shows no second bar beside the member icons")
	assert(mod.GetMemberOverlay(fakeRaidMember) == nil and #oocQueue == 1,
		"member overlay creation deferred out of combat")

	combat = false
	local q = oocQueue
	oocQueue = {}
	for _, fn in ipairs(q) do fn() end
	local overlay = mod.GetMemberOverlay(fakeRaidMember)
	assert(overlay and overlay:IsShown(), "member overlay created after combat and shown for missing buffs")
	assert(rawget(fakeRaidMember, "fpOverlay") == nil, "never writes fields onto Blizzard unit frame")

	-- 8. hideComplete hides bar when all available buffs are covered.
	mod.db.displayMode = "bar"
	mod.db.hideComplete = true
	for i = 1, 10 do
		unitAuras["raid" .. i] = {
			{ spellId = 23028, auraInstanceID = 1000 + i, expirationTime = now + 1800 },
			{ spellId = 21562, auraInstanceID = 2000 + i, expirationTime = now + 1800 },
			{ spellId = 27681, auraInstanceID = 3000 + i, expirationTime = now + 1800 },
		}
	end
	mod:OnOptionChanged("hideComplete")
	assert(not bar:IsShown(), "hideComplete hides bar when all available buffs are active")
	assert(not overlay:IsShown(), "bar mode hides member frame overlays")

	-- 9. Disabling module cleans up everything.
	mod.db.enabled = false
	mod:OnOptionChanged("enabled")
	assert(not bar:IsShown() and ns.GroupBuffsPrivate.snapshot == nil, "disabling clears state and hides bar")

	-- Restore all mocked globals & state cleanly.
	IsInGroup, IsInRaid = saved.isInGroup, saved.isInRaid
	GetNumGroupMembers, GetNumSubgroupMembers = saved.getNumGroup, saved.getNumSub
	UnitExists, UnitIsPlayer, UnitIsUnit = saved.unitExists, saved.unitIsPlayer, saved.unitIsUnit
	UnitName, UnitClass, UnitGUID = saved.unitName, saved.unitClass, saved.unitGUID
	UnitIsDeadOrGhost, UnitIsConnected, UnitPowerMax = saved.unitDead, saved.unitConn, saved.unitPowerMax
	C_UnitAuras, C_Secrets = saved.unitAuras, saved.secrets
	C_Spell.GetSpellName, C_Spell.GetSpellTexture = saved.spellName, saved.spellTex
	C_SpellBook.IsSpellKnown, C_SpellBook.FindSpellBookSlotForSpell = saved.spellKnown, saved.findSlot
	IsPlayerSpell = saved.isPlayerSpell
	InCombatLockdown, GetTime, IsShiftKeyDown = saved.inCombat, saved.getTime, saved.isShift
	issecretvalue = saved.issecret
	PartyFrame, CompactPartyFrame, CompactRaidFrameContainer = saved.partyFrame, saved.compactParty, saved.compactRaid
	_G["CompactRaidGroup1Member1"] = nil
	ns.After, ns.RunOutOfCombat = saved.after, saved.runOOC
	GameTooltip.SetOwner, GameTooltip.AddLine, GameTooltip.AddDoubleLine = saved.gtSetOwner, saved.gtAddLine, saved.gtAddDouble
	GameTooltip.Show, GameTooltip.Hide = saved.gtShow, saved.gtHide
	GameTooltip.GetOwner, GameTooltip.IsOwned = saved.gtGetOwner, saved.gtIsOwned
	mod.db.enabled, mod.db.displayMode = saved.enabled, saved.displayMode
	mod.db.shiftDetails, mod.db.showUnavailable, mod.db.hideComplete = saved.shiftDetails, saved.showUnavailable, saved.hideComplete
	mod.InvalidateSpellCache()
	mod.Refresh()

	print("GroupBuffs OK")
end)()
