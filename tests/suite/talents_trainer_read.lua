-- Class trainer visits: every filter switch makes the game rebuild its trainer window, so a trainer is read
-- with all filters only once per client build.
(function()
	local talents = ns:GetModule("Talents")
	local scan = uv(talents.OnLogin, "ScanTrainer")
	local saved = { C_Trainer, Enum.TrainerType, GetTrainerServiceTypeFilter, SetTrainerServiceTypeFilter,
		GetNumTrainerServices, GetTrainerServiceInfo, GetTrainerServiceSkillLine, UnitGUID, GetBuildInfo, C_SpellBook }
	local savedTrainer, savedRead = talents.db.trainer.MAGE, talents.db.trainerRead.MAGE
	Enum.TrainerType = { Class = 0, Pet = 1, Tradeskills = 2 }
	local trainerType = Enum.TrainerType.Class
	C_Trainer = { GetTrainerType = function() return trainerType end }
	C_SpellBook = {
		GetNumSpellBookSkillLines = function() return 1 end,
		GetSpellBookSkillLineInfo = function() return { name = "Frost" } end,
	}
	local filters, switches = { available = true, unavailable = false, used = false }, 0
	GetTrainerServiceTypeFilter = function(filter) return filters[filter] end
	SetTrainerServiceTypeFilter = function(filter, enabled)
		switches = switches + 1
		filters[filter] = enabled
	end
	GetNumTrainerServices = function() return 1 end
	GetTrainerServiceInfo = function() return "Frostblitz", "available", 135846, 4, "Rang 1" end
	GetTrainerServiceSkillLine = function() return "Frost" end
	local npcGUID, build = "Creature-0-0-0-0-3344-0", "70001"
	UnitGUID = function(unit) return unit == "npc" and npcGUID or nil end
	GetBuildInfo = function() return "1.60.1", build, "", 120105 end
	talents.db.trainer.MAGE, talents.db.trainerRead.MAGE = {}, nil

	scan()
	assert(switches == 4 and #talents.db.trainer.MAGE == 1 and not filters.unavailable,
		"the first visit reads the trainer with all filters and restores the user's filters")
	switches = 0
	scan()
	assert(switches == 0 and #talents.db.trainer.MAGE == 1, "the same trainer in the same build is not read again")
	npcGUID = "Creature-0-0-0-0-3345-0"
	scan()
	assert(switches == 4, "another trainer is read once")
	switches, build = 0, "70002"
	scan()
	assert(switches == 4, "a new client build reads the trainer again")
	switches = 0
	C_SpellBook.GetNumSpellBookSkillLines = function() return 2 end
	C_SpellBook.GetSpellBookSkillLineInfo = function(line) return { name = line == 1 and "Frost" or "Feuer" } end
	scan()
	assert(switches == 4, "a new class line reads the trainer again")
	switches, npcGUID = 0, nil
	scan()
	scan()
	assert(switches == 8, "without a trainer GUID every visit reads the list as before")
	switches, npcGUID, trainerType = 0, "Creature-0-0-0-0-3346-0", Enum.TrainerType.Pet
	scan()
	scan()
	assert(switches == 8, "pet trainers keep reading every visit: their known spells change")

	C_Trainer, Enum.TrainerType, GetTrainerServiceTypeFilter, SetTrainerServiceTypeFilter,
		GetNumTrainerServices, GetTrainerServiceInfo, GetTrainerServiceSkillLine, UnitGUID, GetBuildInfo, C_SpellBook =
		unpack(saved, 1, 10)
	talents.db.trainer.MAGE, talents.db.trainerRead.MAGE = savedTrainer, savedRead
	talents.db.petTrainer.MAGE = nil
	print("talent trainer read once OK")
end)()
