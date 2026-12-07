(function()
	local hp = ns:GetModule("HunterPets")
	local tooltipMod = ns:GetModule("Tooltip")
	local lootSrc = ns:GetModule("LootSources")
	assert(hp, "HunterPets module must be registered")
	assert(ns.HunterPetsData and ns.HunterPetsData.beasts and ns.HunterPetsData.training, "HunterPetsData must load")
	assert(ns.HunterPetsData.beasts[3127], "bundled data includes Venomtail Scorpid (3127)")
	assert(ns.HunterPetsData.training[16828], "bundled data includes Claw Rank 2 (16828)")
	for _, list in pairs(ns.HunterPetsData.beasts) do
		for _, sid in ipairs(list) do
			assert(sid ~= 1263113 and sid ~= 1263099 and sid ~= 1263107, "passive family traits must be excluded")
		end
	end

	-- Defaults check: Shift-only must be enabled by default.
	assert(hp.db.enabled == true, "HunterPets enabled by default")
	assert(hp.db.tooltipRadar == true, "tooltipRadar enabled by default")
	assert(hp.db.tooltipShiftOnly == true, "tooltipShiftOnly must default to true")
	assert(hp.db.stableView == true, "stableView enabled by default")

	local onUnit = uv(hp.OnInitialize, "OnUnitTooltip")
	local onShift = uv(tooltipMod.OnLogin, "OnShiftChanged")
	local onSpellCast = uv(hp.Apply, "OnSpellCast")
	local onUnitPet = uv(hp.Apply, "OnUnitPet")
	local onStableShow = uv(hp.Apply, "OnPetStableShow")
	local onStableClosed = uv(hp.Apply, "OnPetStableClosed")
	assert(type(onUnit) == "function" and type(onShift) == "function", "tooltip hooks must exist")

	local savedState = {
		enabled = hp.db.enabled,
		tooltipRadar = hp.db.tooltipRadar,
		tooltipShiftOnly = hp.db.tooltipShiftOnly,
		recordTames = hp.db.recordTames,
		stableView = hp.db.stableView,
		stableButton = hp.db.stableButton,
		knownAbilities = hp.cdb.knownAbilities,
		knownNames = hp.cdb.knownNames,
		trainingScannedAt = hp.cdb.trainingScannedAt,
		stable = hp.cdb.stable,
		observed = ns.db.hunterBeastSpells,
		shiftInfo = tooltipMod.db.shiftInfo,
		unitLoot = lootSrc.db.unitLoot,
	}

	local classFile = "HUNTER"
	local shiftDown = false
	local trainerType = 3
	local trainerServices = {}
	local trainerTooltips = {}
	local atStableMaster = false
	local stableSlotsUnlocked = 1
	local stablePets = {}
	local stableFoods = {}
	local targetGUID = nil
	local targetIsPlayer = false
	local petSpellList = {}
	local printed = {}

	local function makeTooltip(data)
		local frame = NewFrame("GameTooltip")
		frame.entries = {}
		frame.refreshed = 0
		frame.SetOwner = function(self, owner) self.owner = owner end
		frame.GetOwner = function(self) return self.owner end
		frame.SetText = function(self, text, r, g, b)
			self.entries = { { left = text, r = r, g = g, b = b } }
		end
		frame.AddLine = function(self, text, r, g, b)
			self.entries[#self.entries + 1] = { left = text, r = r, g = g, b = b }
		end
		frame.AddDoubleLine = function(self, left, right, lr, lg, lb, rr, rg, rb)
			self.entries[#self.entries + 1] = { left = left, right = right, r = lr, g = lg, b = lb, rr = rr, rg = rg, rb = rb }
		end
		frame.GetPrimaryTooltipData = function(self)
			return self.infoList and self.infoList[1] and self.infoList[1].tooltipData or nil
		end
		frame.RefreshData = function(self)
			self.entries = {}
			self.refreshed = self.refreshed + 1
			onUnit(self, self:GetPrimaryTooltipData())
		end
		frame.infoList = { { tooltipData = data } }
		frame:Show()
		return frame
	end

	local function findEntry(tip, needle)
		for _, e in ipairs(tip.entries) do
			if type(e.left) == "string" and e.left:find(needle, 1, true) then
				return e
			end
		end
		return nil
	end

	local scorpidData = {
		type = 2,
		guid = "Creature-0-1-1-1-3127-00000001",
		lines = {},
	}
	local tamedPetData = {
		type = 2,
		guid = "Pet-0-1-1-1-3127-00000001",
		lines = {},
	}

	local mockTip = makeTooltip(scorpidData)
	local spellNames = {
		[16828] = "Klaue",
		[16829] = "Klaue",
		[24640] = "Skorpidgift",
		[23099] = "Spurt",
	}
	local spellSubtexts = {
		[16828] = "Rang 2",
		[16829] = "Rang 3",
		[24640] = "Rang 1",
		[23099] = "Rang 1",
	}

	local origCreateFrame = CreateFrame
	local function trackedCreateFrame(...)
		local f = origCreateFrame(...)
		local origCFS = f.CreateFontString
		f.CreateFontString = function(self, ...)
			local fs = origCFS(self, ...)
			fs.SetText = function(s, text) s._text = text end
			fs.GetText = function(s) return s._text end
			return fs
		end
		return f
	end

	WithMocks({
		{ _G, "CreateFrame", trackedCreateFrame },
		{ _G, "GameTooltip", mockTip },
		{ _G, "UnitClass", function() return classFile, classFile end },
		{ _G, "IsShiftKeyDown", function() return shiftDown end },
		{ _G, "Enum", {
			TooltipDataType = { Item = 0, Unit = 2 },
			TrainerType = { General = 0, Tradeskills = 2, Pet = 3 },
			SpellBookSpellBank = { Player = 0, Pet = 1 },
		} },
		{ _G, "Constants", { PetConsts = { MAX_STABLE_SLOTS = 2, NUM_PET_SLOTS_HUNTER = 3 } } },
		{ _G, "C_Spell", {
			GetSpellName = function(id) return spellNames[id] end,
			GetSpellSubtext = function(id) return spellSubtexts[id] end,
			RequestLoadSpellData = function() end,
		} },
		{ _G, "C_Trainer", { GetTrainerType = function() return trainerType end } },
		{ _G, "GetNumTrainerServices", function() return #trainerServices end },
		{ _G, "GetTrainerServiceInfo", function(i)
			local s = trainerServices[i]
			if not s then return end
			return s.name, s.serviceType, s.icon, s.reqLevel, s.subText
		end },
		{ _G, "C_TooltipInfo", { GetTrainerService = function(i) return trainerTooltips[i] end } },
		{ _G, "C_StableInfo", {
			IsAtStableMaster = function() return atStableMaster end,
			GetNumStableSlots = function() return stableSlotsUnlocked end,
			GetStablePetInfo = function(slot) return stablePets[slot] end,
			GetStablePetFoodTypes = function(slot) return stableFoods[slot] or {} end,
		} },
		{ _G, "C_SpellBook", {
			HasPetSpells = function() return #petSpellList end,
			GetSpellBookItemInfo = function(slot) return petSpellList[slot] end,
		} },
		{ _G, "UnitGUID", function(unit)
			if unit == "target" then return targetGUID end
			return nil
		end },
		{ _G, "UnitIsPlayer", function(unit)
			if unit == "target" then return targetIsPlayer end
			return false
		end },
		{ _G, "GetServerTime", function() return 1700000000 end },
		{ ns, "PrintAlways", function(msg) printed[#printed + 1] = msg end },
	}, function()
		hp.cdb.knownAbilities = {}
		hp.cdb.knownNames = {}
		hp.cdb.trainingScannedAt = nil
		hp.cdb.stable = nil
		ns.db.hunterBeastSpells = {}
		tooltipMod.db.shiftInfo = false
		lootSrc.db.unitLoot = false

		-- 1. Non-Hunter sees nothing even with Shift held.
		classFile = "WARRIOR"
		shiftDown = true
		onUnit(mockTip, scorpidData)
		assert(#mockTip.entries == 0, "non-Hunter must not see pet ability radar")
		assert(not hp.ShouldRefreshUnitTooltip(scorpidData), "non-Hunter must not trigger Shift refresh")

		-- 2. Hunter without Shift sees nothing by default (tooltipShiftOnly = true).
		classFile = "HUNTER"
		shiftDown = false
		onUnit(mockTip, scorpidData)
		assert(#mockTip.entries == 0, "beast abilities require Shift by default")

		-- 3. Pressing Shift live-refreshes via Tooltip's MODIFIER_STATE_CHANGED handler.
		shiftDown = true
		onShift(nil, nil, "LSHIFT")
		assert(mockTip.refreshed == 1, "Shift press must live-refresh wild beast tooltip")
		assert(findEntry(mockTip, ns.L.HUNTERPETS_TOOLTIP_HEADER), "header shown on Shift")
		local clawRow = findEntry(mockTip, "Klaue (Rang 2)")
		local poisonRow = findEntry(mockTip, "Skorpidgift (Rang 1)")
		assert(clawRow and clawRow.right == ns.L.HUNTERPETS_UNKNOWN and clawRow.g > 0.9 and clawRow.r < 0.2,
			"unknown ability must render in green")
		assert(poisonRow and poisonRow.right == ns.L.HUNTERPETS_UNKNOWN and poisonRow.g > 0.9,
			"second unknown ability must render in green")
		assert(findEntry(mockTip, ns.L.HUNTERPETS_SCAN_HINT), "hint shown before first Beast Training scan")

		-- 4. Releasing Shift live-refreshes and clears lines.
		shiftDown = false
		onShift(nil, nil, "RSHIFT")
		assert(mockTip.refreshed == 2 and #mockTip.entries == 0, "releasing Shift clears wild beast lines")

		-- 5. Tamed pet GUID ("Pet-...") is ignored.
		shiftDown = true
		mockTip.infoList[1].tooltipData = tamedPetData
		onUnit(mockTip, tamedPetData)
		assert(#mockTip.entries == 0, "player/other hunter tamed Pet GUID must be ignored")
		mockTip.infoList[1].tooltipData = scorpidData

		-- 6. Beast Training scan: non-pet trainer ignored, pet trainer records known abilities.
		trainerType = 0 -- General class trainer
		trainerServices = { { name = "Klaue", serviceType = "used", subText = "Rang 2" } }
		trainerTooltips = { { id = 16828 } }
		assert(not hp.ScanPetTrainer(), "non-pet trainer must be ignored")
		assert(hp.cdb.trainingScannedAt == nil, "trainingScannedAt stays nil for non-pet trainer")

		trainerType = 3 -- Enum.TrainerType.Pet
		assert(hp.ScanPetTrainer(), "pet trainer scan must succeed")
		assert(hp.cdb.knownAbilities[16828] == true, "known spellID recorded from Beast Training")
		assert(hp.cdb.trainingScannedAt == 1700000000, "trainingScannedAt saved")

		-- 7. After Beast Training scan: Claw R2 is grey (known), Scorpid Poison R1 stays green (unknown), hint gone.
		mockTip.entries = {}
		onUnit(mockTip, scorpidData)
		local knownClaw = findEntry(mockTip, "Klaue (Rang 2)")
		local unknownPoison = findEntry(mockTip, "Skorpidgift (Rang 1)")
		assert(knownClaw and knownClaw.right == ns.L.HUNTERPETS_KNOWN and knownClaw.r == knownClaw.g and knownClaw.g < 0.7,
			"known ability must render in grey")
		assert(unknownPoison and unknownPoison.right == ns.L.HUNTERPETS_UNKNOWN and unknownPoison.g > 0.9,
			"still-unknown ability stays green")
		assert(not findEntry(mockTip, ns.L.HUNTERPETS_SCAN_HINT), "scan hint disappears after Beast Training sync")

		-- 8. Disabling Shift-only shows lines without Shift.
		hp.db.tooltipShiftOnly = false
		shiftDown = false
		mockTip.entries = {}
		onUnit(mockTip, scorpidData)
		assert(findEntry(mockTip, "Klaue (Rang 2)"), "lines appear without Shift when tooltipShiftOnly is false")
		hp.db.tooltipShiftOnly = true

		-- 9. Secret GUID / secret table safely ignored without error.
		local secretData = { type = 2, guid = "SECRET_GUID", lines = {} }
		WithMocks({
			{ _G, "issecretvalue", function(v) return v == "SECRET_GUID" end },
		}, function()
			mockTip.entries = {}
			mockTip.infoList[1].tooltipData = secretData
			onUnit(mockTip, secretData)
			assert(#mockTip.entries == 0, "secret GUID must be skipped safely")
			assert(not hp.ShouldRefreshUnitTooltip(secretData), "secret GUID must not trigger refresh")
		end)
		mockTip.infoList[1].tooltipData = scorpidData

		-- 10. Local tame recording captures non-passive pet spells only.
		targetGUID = "Creature-0-1-1-1-99901-00000002"
		targetIsPlayer = false
		petSpellList = {
			{ spellID = 23099, isPassive = false },
			{ spellID = 1263107, isPassive = true },
		}
		onSpellCast(nil, "UNIT_SPELLCAST_SUCCEEDED", "player", nil, 1515)
		onUnitPet(nil, "UNIT_PET", "player")
		local observedSpells = hp.BeastSpells(99901)
		assert(observedSpells and #observedSpells == 1 and observedSpells[1] == 23099,
			"tame recorder must capture active pet spells and skip passives")

		-- 11. Stable snapshot capture at Stable Master + protection against away-from-NPC wipes.
		atStableMaster = true
		stableSlotsUnlocked = 1
		stablePets = {
			[1] = {
				slotID = 1, name = "Humar", familyName = "Katze", level = 23, icon = 132185,
				loyaltyLevel = 6, loyaltyName = "Bester Freund", experience = 1200, experienceNeeded = 2400,
				petAbilities = { 16829 },
			},
			[2] = {
				slotID = 2, name = "Lupos", familyName = "Wolf", level = 23, icon = 132203,
				loyaltyLevel = 4, loyaltyName = "Treu",
			},
		}
		stableFoods = {
			[1] = { "Fleisch", "Fisch" },
			[2] = { "Fleisch" },
		}
		onStableShow()
		assert(hp.cdb.stable and hp.cdb.stable.unlockedSlots == 1 and hp.cdb.stable.totalSlots == 3,
			"stable metadata saved on PET_STABLE_SHOW")
		assert(hp.cdb.stable.slots[1].name == "Humar" and hp.cdb.stable.slots[2].name == "Lupos",
			"active and stabled pet saved")
		assert(hp.cdb.stable.slots[3].unlocked == false and hp.cdb.stable.slots[3].name == nil,
			"locked third slot recorded cleanly")

		-- Closing stable master + empty reads must NOT wipe saved snapshot.
		onStableClosed()
		atStableMaster = false
		stablePets = {}
		assert(not hp.SaveStableSnapshot(), "must refuse snapshot away from Stable Master")
		assert(hp.cdb.stable.slots[2].name == "Lupos", "saved stabled pet preserved after leaving Stable Master")

		-- 12. /fp stall toggles compact mobile stable view and shows all 3 slots + row tooltip.
		SlashCmdList.FOREVERPLUS("stall")
		local win = _G.ForeverPlusStableView
		assert(win and win:IsShown(), "/fp stall must open ForeverPlusStableView")
		assert(#win.Rows == 3 and win.Rows[1]:IsShown() and win.Rows[2]:IsShown() and win.Rows[3]:IsShown(),
			"all 3 stable rows must be rendered")
		assert(win.Rows[1].NameText:GetText() == "Humar", "row 1 shows active pet name")
		assert(win.Rows[2].NameText:GetText() == "Lupos", "row 2 shows stabled pet name")
		assert(win.Rows[3].NameText:GetText() == ns.L.HUNTERPETS_SLOT_LOCKED, "row 3 shows locked slot label")
		assert(win.Summary:GetText():find("1", 1, true), "summary reports occupied stable slot")

		-- Hovering active pet row populates GameTooltip with abilities & diet.
		mockTip.entries = {}
		local onRowEnter = win.Rows[1]:GetScript("OnEnter")
		onRowEnter(win.Rows[1])
		assert(findEntry(mockTip, "Humar") and findEntry(mockTip, "Fleisch, Fisch") and findEntry(mockTip, "Klaue (Rang 3)"),
			"row hover tooltip displays pet name, diet and abilities")

		-- Second /fp stall closes the window.
		SlashCmdList.FOREVERPLUS("stall")
		assert(not win:IsShown(), "second /fp stall closes ForeverPlusStableView")

		-- 13. Non-Hunter with no saved stable data gets polite message on /fp stall.
		classFile = "MAGE"
		hp.cdb.stable = nil
		printed = {}
		SlashCmdList.FOREVERPLUS("stall")
		assert(not win:IsShown() and printed[1] == ns.L.HUNTERPETS_HUNTER_ONLY,
			"non-Hunter without stable data gets hunter-only chat notice")
	end)

	-- Restore saved state cleanly.
	hp.db.enabled = savedState.enabled
	hp.db.tooltipRadar = savedState.tooltipRadar
	hp.db.tooltipShiftOnly = savedState.tooltipShiftOnly
	hp.db.recordTames = savedState.recordTames
	hp.db.stableView = savedState.stableView
	hp.db.stableButton = savedState.stableButton
	hp.cdb.knownAbilities = savedState.knownAbilities
	hp.cdb.knownNames = savedState.knownNames
	hp.cdb.trainingScannedAt = savedState.trainingScannedAt
	hp.cdb.stable = savedState.stable
	ns.db.hunterBeastSpells = savedState.observed
	tooltipMod.db.shiftInfo = savedState.shiftInfo
	lootSrc.db.unitLoot = savedState.unitLoot
	hp:Apply()

	print("HunterPets radar & stable view OK")
end)()
