-- Talents: spells by level, and a talent planner on Blizzard's talent window: plan builds, import
-- (into the plan) and export them in Blizzard's loadout string format.
local _, ns = ...
local P = {} -- shared with the Talents*.lua files after this one in ForeverPlus.toc
ns.TalentsPrivate = P
local L = ns.L

local Talents = ns:NewModule("Talents", {
	title = L.TALENTS_TITLE,
	order = 8.5,
	defaults = {
		enabled = true,
		planner = true,
		classSwitch = true,
		unspentBadge = true,
		planNext = true,
		planLevels = false,
		legacyPlanner = true,
		legacyBuilds = {}, -- Legacy plans: { { id =, name =, ranks = { [nodeID] = rank }, order = { nodeID, … } }, … }
		-- "classFile:specID" -> { { id =, name =, ranks = { [nodeID] = planned rank }, order = { nodeID, … } }, … }:
		-- the plans by name; order holds the points not learned yet, one talent per point, in the order to learn
		-- them. Before that: plans (one per key), planOrder and templates (per class), taken over by BuildList.
		builds = {},
		buildSeq = 0, -- the id of the plan added last
		trainer = {}, -- classFile -> { { name, rank, icon, level, line }, ... } from the class trainer
		petTrainer = {}, -- classFile -> { { name, rank, icon, level, known }, ... } from the pet trainer (hunters)
		trainerRead = {}, -- classFile -> { build = client build, [npcID .. ":" .. class lines] = true }: lists read
	},
	charDefaults = {
		seenSpells = {}, -- learnable spells already shown to the player
		activeBuild = {}, -- "classFile:specID" -> id of the plan this character works with
		legacyBuild = 0, -- id of the Legacy plan this character works with
	},
})

local playerClassName, playerClass = UnitClass("player")

---------------------------------------------------------------------------
-- Trainer spells from the client, the bundled trainer records and visits.
---------------------------------------------------------------------------
local function IsKnown(spellID)
	return C_SpellBook.IsSpellKnown(spellID) or (IsPlayerSpell and IsPlayerSpell(spellID))
end

local function SpellKey(name, rank)
	return (name or "") .. "|" .. (rank or "")
end

local function SpellBookLines()
	local lines = {}
	for line = 1, C_SpellBook.GetNumSpellBookSkillLines() do
		local info = C_SpellBook.GetSpellBookSkillLineInfo(line)
		if info and not info.offSpecID and not info.isGuild then
			lines[line] = info
		end
	end
	return lines
end

local function TrainerList()
	local lists = Talents.db.trainer
	lists[playerClass] = lists[playerClass] or {}
	return lists[playerClass]
end

-- Reads the whole service list of a class trainer, all filters switched on.
local function PetTrainerList()
	local lists = Talents.db.petTrainer
	lists[playerClass] = lists[playerClass] or {}
	return lists[playerClass]
end

local TRAINER_FILTERS = { "available", "unavailable", "used" }

-- Measured on their own: switching a filter rebuilds the service list of the game (and possibly its trainer window).
local ShowAllServices = ns.Measured("Talents: trainer filters on", function(saved)
	for _, filter in ipairs(TRAINER_FILTERS) do
		saved[filter] = GetTrainerServiceTypeFilter(filter)
		if not saved[filter] then
			SetTrainerServiceTypeFilter(filter, true)
		end
	end
end)

local RestoreFilters = ns.Measured("Talents: trainer filters back", function(saved)
	for _, filter in ipairs(TRAINER_FILTERS) do
		if not saved[filter] then
			SetTrainerServiceTypeFilter(filter, false)
		end
	end
end)

-- A class trainer's whole list only changes with the client build (it also shows spells for later levels), so each
-- trainer is read once per build and set of class lines: every filter switch makes the game rebuild its trainer
-- window (about 15 ms each). Returns the record and the key of this trainer, or nothing if it can't be told apart.
local function TrainerReadKey(classLines)
	local guid = UnitGUID("npc")
	if type(guid) ~= "string" or issecretvalue(guid) then
		return
	end
	local names = {}
	for name in pairs(classLines) do
		names[#names + 1] = name
	end
	table.sort(names)
	local build = select(2, GetBuildInfo())
	local read = Talents.db.trainerRead
	if not read[playerClass] or read[playerClass].build ~= build then
		read[playerClass] = { build = build }
	end
	return read[playerClass], (select(6, strsplit("-", guid)) or guid) .. ":" .. table.concat(names, ",")
end

local function ScanTrainer()
	local trainerType = C_Trainer and C_Trainer.GetTrainerType and C_Trainer.GetTrainerType()
	if trainerType == Enum.TrainerType.Tradeskills then
		return
	end
	local isPet = trainerType == Enum.TrainerType.Pet
	local classLines = {}
	for _, info in pairs(SpellBookLines()) do
		classLines[info.name] = true
	end
	local read, readKey
	if not isPet then
		read, readKey = TrainerReadKey(classLines)
		if read and read[readKey] then
			return
		end
	end
	local saved = {}
	ShowAllServices(saved)
	local list = isPet and PetTrainerList() or TrainerList()
	local found = {}
	for index = 1, GetNumTrainerServices() do
		local name, serviceType, icon, level, rank = GetTrainerServiceInfo(index)
		local line = GetTrainerServiceSkillLine and GetTrainerServiceSkillLine(index)
		if name and serviceType ~= "header" and level and level > 0 and (isPet or not line or classLines[line]) then
			found[#found + 1] = { name = name, rank = rank ~= "" and rank or nil, icon = icon, level = level, line = line,
				known = isPet and serviceType == "used" or nil }
		end
	end
	RestoreFilters(saved)
	if #found == 0 then
		return
	end
	if read then
		read[readKey] = true
	end
	local indices = {}
	if isPet then
		wipe(list)
	end
	-- Starting-area trainers only teach the first few levels.
	for i, entry in ipairs(list) do
		indices[SpellKey(entry.name, entry.rank)] = i
	end
	for _, entry in ipairs(found) do
		local key = SpellKey(entry.name, entry.rank)
		local index = indices[key] or #list + 1
		list[index], indices[key] = entry, index
	end
end

local function SortTrainerSpells(items)
	table.sort(items, function(a, b)
		if a.level ~= b.level then
			return a.level < b.level
		elseif a.name ~= b.name then
			return a.name < b.name
		end
		return (a.rank or "") < (b.rank or "")
	end)
end

-- Only fill gaps in the client data. A native future slot already has its own
-- level, tooltip and trainer highlight, even if the current filters hide it.
local function CollectTrainerSpells(onDone)
	local bank = Enum.SpellBookSpellBank.Player
	local general = Enum.SpellBookSkillLineIndex.General
	local byID, byKey, lineByName, lineByLabel = {}, {}, {}, {}
	local slots, visibleLines, lines = {}, {}, SpellBookLines()
	for line, info in pairs(lines) do
		if not info.shouldHide then
			lineByLabel[info.name] = line
		end
		for slot = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
			slots[#slots + 1] = slot
			visibleLines[#slots] = not info.shouldHide and line or false
		end
	end

	local missing = {}
	local maxLevel = GetMaxLevelForPlayerExpansion and GetMaxLevelForPlayerExpansion() or 60
	local bundled = ns.TrainerSpells and ns.TrainerSpells[playerClass] or {}
	local bundledByID = {}
	local bundledLines = { [0] = general }
	for _, spell in ipairs(bundled) do
		local skillID = spell[3]
		bundledByID[spell[1]] = spell
		if bundledLines[skillID] == nil then
			local line = C_SpellBook.GetSkillLineIndexByID(skillID)
			if line and lines[line] and not lines[line].shouldHide then
				bundledLines[skillID] = line
			else
				local skill = C_SkillInfo.GetSkillLineInfoByID(skillID)
				bundledLines[skillID] = (skill and lineByLabel[skill.name]) or false
			end
		end
	end

	local function AddSpell(spellID, level)
		if byID[spellID] then
			return
		end
		local name = C_Spell.GetSpellName(spellID)
		if not name then
			return
		end
		byID[spellID] = true
		local rank = C_Spell.GetSpellSubtext and C_Spell.GetSpellSubtext(spellID)
		local record = bundledByID[spellID]
		if record and record[4] and (not rank or rank == "") then
			rank = L.TALENTS_SPELL_RANK:format(record[4])
		end
		local key = SpellKey(name, rank)
		if IsKnown(spellID) then
			byKey[key], missing[key] = true, nil
		elseif not byKey[key] and not missing[key] then
			missing[key] = { name = name, rank = rank ~= "" and rank or nil, level = level,
				icon = C_Spell.GetSpellTexture(spellID), spellID = spellID, lineIndex = record and bundledLines[record[3]] }
		end
	end
	local function Scan(index)
		if index <= #slots then
			local item = C_SpellBook.GetSpellBookItemInfo(slots[index], bank)
			if item and item.spellID and item.name then
				byID[item.spellID] = true
				byKey[SpellKey(item.name, item.subName)] = true
				local line = visibleLines[index]
				if line and (not lineByName[item.name] or line < lineByName[item.name]) then
					lineByName[item.name] = line
				end
			end
			return
		end
		local level = index - #slots
		if level <= maxLevel then
			for _, spellID in ipairs(C_SpellBook.GetCurrentLevelSpells(level) or {}) do
				AddSpell(spellID, level)
			end
		else
			local spell = bundled[level - maxLevel]
			AddSpell(spell[1], spell[2])
		end
	end
	local function Finish()
		for _, entry in ipairs(TrainerList()) do
			local key = SpellKey(entry.name, entry.rank)
			if not byKey[key] then
				local fromAPI = missing[key]
				missing[key] = { name = entry.name, rank = entry.rank, level = entry.level, line = entry.line,
					icon = entry.icon or (fromAPI and fromAPI.icon), spellID = fromAPI and fromAPI.spellID,
					lineIndex = fromAPI and fromAPI.lineIndex }
			end
		end

		local byLine = {}
		for key, entry in pairs(missing) do
			local line = lineByLabel[entry.line] or entry.lineIndex or lineByName[entry.name] or general
			entry.key = key
			byLine[line] = byLine[line] or {}
			tinsert(byLine[line], entry)
		end
		for _, items in pairs(byLine) do
			SortTrainerSpells(items)
		end
		onDone(byLine)
	end
	return ns.RunSliced("Talents: scan trainer spells", #slots + maxLevel + #bundled, Scan, Finish)
end

local function CollectPetTrainerSpells()
	local items = {}
	if playerClass ~= "HUNTER" then
		return items
	end
	local present = {}
	for slot = 1, C_SpellBook.HasPetSpells() or 0 do
		local item = C_SpellBook.GetSpellBookItemInfo(slot, Enum.SpellBookSpellBank.Pet)
		if item and item.name then
			present[SpellKey(item.name, item.subName)] = true
		end
	end
	for _, entry in ipairs(PetTrainerList()) do
		local key = SpellKey(entry.name, entry.rank)
		if not (entry.known or present[key]) then
			items[#items + 1] = { name = entry.name, rank = entry.rank, level = entry.level,
				icon = entry.icon, key = "pet|" .. key, pet = true }
			present[key] = true
		end
	end
	SortTrainerSpells(items)
	return items
end

---------------------------------------------------------------------------
-- Builds
---------------------------------------------------------------------------
local function TalentsFrame()
	return PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
end

-- Parses a loadout string into node purchases using Blizzard's own reader.
local function ParseBuild(frame, text)
	local stream = ExportUtil.MakeImportDataStream(text)
	local valid, version, specID = frame:ReadLoadoutHeader(stream)
	if not valid then
		return nil, L.TALENTS_ERROR_STRING
	end
	if version ~= C_Traits.GetLoadoutSerializationVersion() then
		return nil, L.TALENTS_ERROR_VERSION
	end
	local _, _, expectedSpecID = P.ViewingClass()
	if specID ~= expectedSpecID then
		return nil, L.TALENTS_ERROR_SPEC
	end
	local configID, treeID = P.ActiveConfigID(frame), P.ActiveTreeID(frame)
	local content = frame:ReadLoadoutContent(stream, treeID)
	return frame:ConvertToImportLoadoutEntryInfo(configID, treeID, content), nil, configID, treeID
end

local PLAN_BUTTON_SIZE = 26

-- The plans by name (the active one marked), the standard distributions, and what can be done with a plan.
local function ShowBuildMenu(owner)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		if Talents.db.planner then
			root:CreateTitle(L.TALENTS_BUILDS)
			for _, build in ipairs(P.BuildList()) do
				ns.CreateMenuRadio(root, ("%s (%d)"):format(build.name, ns.TalentBuilds.Points(build)), function()
					return P.ActiveBuild() == build
				end, function()
					P.ActivatePlan(build.id)
				end)
			end
			local viewClass = P.ViewingClass()
			local presets = ns.TalentPresets and ns.TalentPresets[viewClass]
			if presets and #presets > 0 then
				local sub = root:CreateButton(L.TALENTS_TEMPLATE_STANDARD)
				local target = (sub and sub.CreateButton) and sub or root
				for _, preset in ipairs(presets) do
					local name = GetLocale() == "deDE" and preset.de or preset.en
					target:CreateButton(("%s (%s)"):format(name, preset.points), function()
						P.ApplyTemplate(preset, name)
					end)
				end
			end
			root:CreateDivider()
			root:CreateButton(L.TALENTS_RECOMMEND, P.RecommendPlan)
			root:CreateButton(L.TALENTS_PLAN_NEW, P.NewPlan)
			root:CreateButton(L.TALENTS_PLAN_RENAME, P.RenamePlan)
			root:CreateButton(L.TALENTS_SAVE_TEMPLATE, P.SavePlanTemplate)
			root:CreateButton(L.TALENTS_PLAN_REMOVE, P.RemovePlan)
			root:CreateDivider()
			root:CreateButton(L.TALENTS_IMPORT_CODE, P.ImportPlan)
			if root.CreateCheckbox then
				root:CreateDivider()
				root:CreateCheckbox(L.TALENTS_PLAN_LEVELS_SHORT, function()
					return Talents.db.planLevels and true or false
				end, function()
					Talents.db.planLevels = not Talents.db.planLevels
					if P.QueuePlanUpdate then
						P.QueuePlanUpdate()
					end
					if P.QueueLegacyUpdate then
						P.QueueLegacyUpdate()
					end
				end)
				root:CreateCheckbox(L.TALENTS_PLAN_ORDER, function()
					return Talents.db.planNext and true or false
				end, function()
					Talents.db.planNext = not Talents.db.planNext
					if P.QueuePlanUpdate then
						P.QueuePlanUpdate()
					end
					if P.QueueLegacyUpdate then
						P.QueueLegacyUpdate()
					end
				end)
			end
		end
		root:CreateButton(L.TALENTS_EXPORT_PLAN, P.ExportPlan)
	end)
end

-- For the Talents*.lua files loaded after this one.
P.CollectPetTrainerSpells = CollectPetTrainerSpells
P.CollectTrainerSpells = CollectTrainerSpells
P.PLAN_BUTTON_SIZE = PLAN_BUTTON_SIZE
P.ParseBuild = ParseBuild
P.ScanTrainer = ScanTrainer
P.ShowBuildMenu = ShowBuildMenu
P.SortTrainerSpells = SortTrainerSpells
P.TalentsFrame = TalentsFrame
P.playerClass = playerClass
P.playerClassName = playerClassName
P.ViewingClass = function()
	return playerClass, playerClassName, PlayerUtil.GetCurrentSpecID()
end
P.IsPreviewing = function()
	return false
end
P.ActiveConfigID = function(frame)
	return frame and frame.GetConfigID and frame:GetConfigID()
end
P.ActiveTreeID = function(frame)
	local info = frame and frame.GetTreeInfo and frame:GetTreeInfo()
	return info and info.ID
end
