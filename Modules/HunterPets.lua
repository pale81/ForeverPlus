-- HunterPets: wild beast pet-ability radar in unit tooltips (Shift by default)
-- and stable snapshot capture for viewing stabled pets on the go (/fp stall).
local _, ns = ...
local L = ns.L

local HunterPets = ns:NewModule("HunterPets", {
	title = L.HUNTERPETS_TITLE,
	order = 4.85,
	defaults = {
		enabled = true,
		tooltipRadar = true,
		tooltipShiftOnly = true,
		recordTames = true,
		stableView = true,
		stableButton = true,
	},
	charDefaults = {
		knownAbilities = {},
		knownNames = {},
		trainingScannedAt = nil,
		stable = nil,
	},
})

local P = {}
ns.HunterPetsPrivate = P

local TAME_BEAST_SPELL_ID = 1515
local TAME_WINDOW_SECONDS = 30
local MAX_OBSERVED_BEASTS = 500
local GREEN = { 0.1, 1.0, 0.1 }
local GRAY = { 0.55, 0.55, 0.55 }
local HINT_GRAY = { 0.65, 0.65, 0.65 }

local stableOpen = false
local pendingTame = nil
local pendingSpells = {}
local requestedSpells = {}
local spellRefreshQueued = false
local beastTooltipData = nil

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function PlainString(value)
	if type(value) ~= "string" or ns.Secret(value) or value == "" then
		return nil
	end
	return value
end
P.PlainString = PlainString

local function IsSecretTable(value)
	return ns.Secret(value) or (type(value) == "table" and issecrettable and issecrettable(value)) or false
end
P.IsSecretTable = IsSecretTable

local function Timestamp()
	if type(GetServerTime) == "function" then
		local now = ns.Number(GetServerTime())
		if now and now > 0 then
			return now
		end
	end
	if type(time) == "function" then
		return ns.Number(time(), 0) or 0
	end
	return 0
end
P.Timestamp = Timestamp

local function IsHunter()
	local _, classFile = UnitClass("player")
	return not ns.Secret(classFile) and classFile == "HUNTER"
end
P.IsHunter = IsHunter
HunterPets.IsHunter = IsHunter

local function NormalizeSpellKey(name, subText)
	name = PlainString(name)
	if not name then
		return nil
	end
	local keyName = ns.LowerCommand(strtrim(name))
	local sub = PlainString(subText)
	if not sub then
		return keyName
	end
	local rank = sub:match("(%d+)")
	if rank then
		return keyName .. "|" .. rank
	end
	return keyName .. "|" .. ns.LowerCommand(strtrim(sub))
end
P.NormalizeSpellKey = NormalizeSpellKey
HunterPets.NormalizeSpellKey = NormalizeSpellKey

local function CreatureIDFromGUID(guid)
	local kind, id = ns.GuidParts(guid)
	if kind == "Creature" and id and id > 0 then
		return id
	end
	return nil
end

local function SpellLabel(spellID)
	local name = C_Spell and C_Spell.GetSpellName and PlainString(C_Spell.GetSpellName(spellID))
	local subText = C_Spell and C_Spell.GetSpellSubtext and PlainString(C_Spell.GetSpellSubtext(spellID))
	if not name then
		pendingSpells[spellID] = true
		if C_Spell and C_Spell.RequestLoadSpellData and not requestedSpells[spellID] then
			requestedSpells[spellID] = true
			C_Spell.RequestLoadSpellData(spellID)
		end
		return L.HUNTERPETS_SPELL_FALLBACK:format(spellID), nil, nil
	end
	if subText then
		return ("%s (%s)"):format(name, subText), name, subText
	end
	return name, name, nil
end
P.SpellLabel = SpellLabel

---------------------------------------------------------------------------
-- Beast ability database (bundled EG data + local tame observations)
---------------------------------------------------------------------------
local function ObservedBeasts()
	if type(ns.db) ~= "table" then
		return nil
	end
	if type(ns.db.hunterBeastSpells) ~= "table" then
		ns.db.hunterBeastSpells = {}
	end
	return ns.db.hunterBeastSpells
end

local function TableCount(tbl)
	local count = 0
	for _ in pairs(tbl) do
		count = count + 1
	end
	return count
end

function HunterPets.BeastSpells(creatureID)
	creatureID = ns.Number(creatureID)
	if not creatureID or creatureID <= 0 then
		return nil
	end
	local bundled = ns.HunterPetsData and ns.HunterPetsData.beasts and ns.HunterPetsData.beasts[creatureID]
	local observed = ns.db and ns.db.hunterBeastSpells and ns.db.hunterBeastSpells[creatureID]
	if not bundled and not observed then
		return nil
	end
	local seen, out = {}, {}
	if type(bundled) == "table" then
		for _, spellID in ipairs(bundled) do
			spellID = ns.Number(spellID)
			if spellID and spellID > 0 and not seen[spellID] then
				seen[spellID] = true
				out[#out + 1] = spellID
			end
		end
	end
	if type(observed) == "table" then
		for _, spellID in ipairs(observed) do
			spellID = ns.Number(spellID)
			if spellID and spellID > 0 and not seen[spellID] then
				seen[spellID] = true
				out[#out + 1] = spellID
			end
		end
	end
	if #out == 0 then
		return nil
	end
	table.sort(out)
	return out
end

function HunterPets.IsAbilityKnown(spellID, name, subText)
	local cdb = HunterPets.cdb
	if type(cdb) ~= "table" then
		return false
	end
	spellID = ns.Number(spellID)
	if spellID and type(cdb.knownAbilities) == "table" and cdb.knownAbilities[spellID] then
		return true
	end
	if type(cdb.knownNames) == "table" then
		local key = NormalizeSpellKey(name, subText)
		if key and cdb.knownNames[key] then
			return true
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Beast Training scanner (Blizzard_TrainerUI with Enum.TrainerType.Pet)
---------------------------------------------------------------------------
local function IsPetTrainerWindow()
	if not (C_Trainer and C_Trainer.GetTrainerType and Enum and Enum.TrainerType) then
		return false
	end
	local trainerType = C_Trainer.GetTrainerType()
	return not ns.Secret(trainerType) and trainerType == Enum.TrainerType.Pet
end

local function ScanPetTrainer()
	if not (HunterPets.db and HunterPets.db.enabled) or not IsHunter() or not IsPetTrainerWindow() then
		return false
	end
	if type(GetNumTrainerServices) ~= "function" or type(GetTrainerServiceInfo) ~= "function" then
		return false
	end
	local count = ns.Number(GetNumTrainerServices(), 0) or 0
	local cdb = HunterPets.cdb
	cdb.knownAbilities = type(cdb.knownAbilities) == "table" and cdb.knownAbilities or {}
	cdb.knownNames = type(cdb.knownNames) == "table" and cdb.knownNames or {}
	local found = 0
	for index = 1, count do
		local name, serviceType, _, _, subText = GetTrainerServiceInfo(index)
		if not ns.Secret(serviceType) and serviceType ~= "header" then
			local key = NormalizeSpellKey(name, subText)
			if key then
				cdb.knownNames[key] = true
				found = found + 1
			end
			if C_TooltipInfo and C_TooltipInfo.GetTrainerService then
				local tipData = C_TooltipInfo.GetTrainerService(index)
				local spellID = type(tipData) == "table" and not IsSecretTable(tipData) and ns.Number(tipData.id)
				if spellID and spellID > 0 then
					cdb.knownAbilities[spellID] = true
					found = found + 1
				end
			end
		end
	end
	if found > 0 or count == 0 then
		cdb.trainingScannedAt = Timestamp()
	end
	return found > 0
end
P.ScanPetTrainer = ScanPetTrainer
HunterPets.ScanPetTrainer = ScanPetTrainer

---------------------------------------------------------------------------
-- Local tame recorder (merges newly tamed beasts with bundled EG data)
---------------------------------------------------------------------------
local function RecordBeastSpells(creatureID, spellIDs)
	creatureID = ns.Number(creatureID)
	if not creatureID or creatureID <= 0 or type(spellIDs) ~= "table" or #spellIDs == 0 then
		return false
	end
	local store = ObservedBeasts()
	if not store then
		return false
	end
	if not store[creatureID] and TableCount(store) >= MAX_OBSERVED_BEASTS then
		return false
	end
	local seen, merged = {}, {}
	for _, existing in ipairs(store[creatureID] or {}) do
		existing = ns.Number(existing)
		if existing and existing > 0 and not seen[existing] then
			seen[existing] = true
			merged[#merged + 1] = existing
		end
	end
	local added = false
	for _, sid in ipairs(spellIDs) do
		sid = ns.Number(sid)
		if sid and sid > 0 and not seen[sid] then
			seen[sid] = true
			merged[#merged + 1] = sid
			added = true
		end
	end
	if added then
		table.sort(merged)
		store[creatureID] = merged
	end
	return added
end

local function ScanActivePetSpells()
	if not (C_SpellBook and C_SpellBook.HasPetSpells and C_SpellBook.GetSpellBookItemInfo) then
		return nil
	end
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet
	if bank == nil then
		return nil
	end
	local numPetSpells = ns.Number(C_SpellBook.HasPetSpells(), 0) or 0
	if numPetSpells <= 0 then
		return nil
	end
	local spells, seen = {}, {}
	for slot = 1, numPetSpells do
		local info = C_SpellBook.GetSpellBookItemInfo(slot, bank)
		if type(info) == "table" and not IsSecretTable(info) then
			local isPassive = not ns.Secret(info.isPassive) and info.isPassive == true
			local spellID = ns.Number(info.spellID) or ns.Number(info.actionID)
			if not isPassive and spellID and spellID > 0 and not seen[spellID] then
				seen[spellID] = true
				spells[#spells + 1] = spellID
			end
		end
	end
	return #spells > 0 and spells or nil
end

local function OnSpellCast(_, _, unit, _, spellID)
	if unit ~= "player" or not HunterPets.db.recordTames or not IsHunter() then
		return
	end
	if ns.Number(spellID) ~= TAME_BEAST_SPELL_ID then
		return
	end
	local isPlayer = UnitIsPlayer("target")
	if ns.Secret(isPlayer) or isPlayer then
		return
	end
	local cid = CreatureIDFromGUID(UnitGUID("target"))
	if cid then
		pendingTame = { id = cid, at = ns.Number(GetTime(), 0) or 0 }
	end
end

local function OnUnitPet(_, _, unit)
	if unit ~= "player" or not pendingTame or not HunterPets.db.recordTames or not IsHunter() then
		return
	end
	local tame = pendingTame
	pendingTame = nil
	local now = ns.Number(GetTime(), 0) or 0
	if now - tame.at > TAME_WINDOW_SECONDS then
		return
	end
	ns.After("HunterPets: tame spells", 1.0, function()
		if not (HunterPets.db and HunterPets.db.enabled and HunterPets.db.recordTames) then
			return
		end
		local spells = ScanActivePetSpells()
		if spells then
			RecordBeastSpells(tame.id, spells)
		end
	end)
end

ns.AddDataSection(function()
	local store = ns.db and ns.db.hunterBeastSpells
	if type(store) ~= "table" or not next(store) then
		return nil
	end
	local ids = {}
	for cid in pairs(store) do
		ids[#ids + 1] = cid
	end
	table.sort(ids)
	local lines = { ns.ExportTag("hunter_pets") }
	for _, cid in ipairs(ids) do
		local parts = {}
		for _, sid in ipairs(store[cid] or {}) do
			parts[#parts + 1] = tostring(sid)
		end
		if #parts > 0 then
			lines[#lines + 1] = ("[%d] = { %s },"):format(cid, table.concat(parts, ", "))
		end
	end
	return #lines > 1 and table.concat(lines, "\n") or nil
end, function()
	if ns.db then
		ns.db.hunterBeastSpells = {}
	end
end)

---------------------------------------------------------------------------
-- Wild beast tooltip radar (Shift-gated by default + live refresh)
---------------------------------------------------------------------------
local function BeastTooltipCreatureID(data)
	if type(data) ~= "table" or IsSecretTable(data) then
		return nil
	end
	local cid = CreatureIDFromGUID(data.guid)
	if not cid then
		return nil
	end
	local spells = HunterPets.BeastSpells(cid)
	return spells and cid or nil, spells
end

function HunterPets.ShouldRefreshUnitTooltip(data)
	if not (HunterPets.db and HunterPets.db.enabled and HunterPets.db.tooltipRadar) or not IsHunter() then
		return false
	end
	if type(data) ~= "table" or IsSecretTable(data) then
		return false
	end
	if data == beastTooltipData then
		return true
	end
	return BeastTooltipCreatureID(data) ~= nil
end

local function OnUnitTooltip(tooltip, data)
	if not (HunterPets.db and HunterPets.db.enabled and HunterPets.db.tooltipRadar) then
		return
	end
	if not IsHunter() or tooltip ~= GameTooltip or tooltip:IsForbidden() then
		return
	end
	if HunterPets.db.tooltipShiftOnly and not IsShiftKeyDown() then
		return
	end
	if type(data) ~= "table" or IsSecretTable(data) then
		return
	end
	local primary = tooltip.GetPrimaryTooltipData and tooltip:GetPrimaryTooltipData()
	if IsSecretTable(primary) or primary ~= data then
		return
	end
	local cid, spells = BeastTooltipCreatureID(data)
	if not cid or not spells then
		return
	end
	beastTooltipData = data
	wipe(pendingSpells)
	ns.AddTooltipSeparator(tooltip)
	tooltip:AddLine(L.HUNTERPETS_TOOLTIP_HEADER, 1, 0.82, 0)
	for _, spellID in ipairs(spells) do
		local label, name, subText = SpellLabel(spellID)
		local known = HunterPets.IsAbilityKnown(spellID, name, subText)
		local color = known and GRAY or GREEN
		local status = known and L.HUNTERPETS_KNOWN or L.HUNTERPETS_UNKNOWN
		tooltip:AddDoubleLine(label, status, color[1], color[2], color[3], color[1], color[2], color[3])
	end
	if not (HunterPets.cdb and HunterPets.cdb.trainingScannedAt) then
		tooltip:AddLine(L.HUNTERPETS_SCAN_HINT, HINT_GRAY[1], HINT_GRAY[2], HINT_GRAY[3], true)
	end
end

local function RefreshLoadedSpells()
	spellRefreshQueued = false
	local tooltip = GameTooltip
	if not (HunterPets.db and HunterPets.db.enabled and HunterPets.db.tooltipRadar) then
		return
	end
	if (HunterPets.db.tooltipShiftOnly and not IsShiftKeyDown()) or not tooltip:IsShown() or tooltip:IsForbidden() then
		return
	end
	local data = tooltip.GetPrimaryTooltipData and tooltip:GetPrimaryTooltipData()
	if not IsSecretTable(data) and data == beastTooltipData and BeastTooltipCreatureID(data) then
		ns.RefreshGameTooltip()
	end
end

local function OnSpellData(_, _, spellID, success)
	spellID = ns.Number(spellID)
	if not spellID or not pendingSpells[spellID] then
		return
	end
	pendingSpells[spellID] = nil
	if success and not spellRefreshQueued then
		spellRefreshQueued = true
		ns.After("HunterPets: refresh loaded spells", 0, RefreshLoadedSpells)
	end
end

---------------------------------------------------------------------------
-- Stable snapshot capture (C_StableInfo at Stable Master)
---------------------------------------------------------------------------
local function CopyPlainNumbers(list)
	if type(list) ~= "table" or IsSecretTable(list) then
		return nil
	end
	local out = {}
	for _, value in ipairs(list) do
		local n = ns.Number(value)
		if n and n > 0 then
			out[#out + 1] = n
		end
	end
	return #out > 0 and out or nil
end

local function CopyPlainStrings(list)
	if type(list) ~= "table" or IsSecretTable(list) then
		return nil
	end
	local out = {}
	for _, value in ipairs(list) do
		local text = PlainString(value)
		if text then
			out[#out + 1] = text
		end
	end
	return #out > 0 and out or nil
end

local function IsAtStableMaster()
	if stableOpen then
		return true
	end
	if C_StableInfo and type(C_StableInfo.IsAtStableMaster) == "function" then
		local atMaster = C_StableInfo.IsAtStableMaster()
		return not ns.Secret(atMaster) and atMaster == true
	end
	return false
end

local function SaveStableSnapshot()
	if not (HunterPets.db and HunterPets.db.enabled and HunterPets.db.stableView) or not IsHunter() then
		return false
	end
	if not IsAtStableMaster() or not (C_StableInfo and type(C_StableInfo.GetStablePetInfo) == "function") then
		return false
	end
	local petConsts = Constants and Constants.PetConsts
	local maxStableSlots = ns.Number(petConsts and petConsts.MAX_STABLE_SLOTS, 2) or 2
	local totalSlots = ns.Number(petConsts and petConsts.NUM_PET_SLOTS_HUNTER, maxStableSlots + 1) or (maxStableSlots + 1)
	local unlockedSlots = C_StableInfo.GetNumStableSlots and ns.Number(C_StableInfo.GetNumStableSlots(), 0) or 0
	if unlockedSlots < 0 then
		unlockedSlots = 0
	end
	local slots = {}
	for slot = 1, totalSlots do
		local unlocked = slot == 1 or (slot - 1) <= unlockedSlots
		local info = C_StableInfo.GetStablePetInfo(slot)
		local entry = { slotID = slot, unlocked = unlocked }
		if type(info) == "table" and not IsSecretTable(info) then
			local name = PlainString(info.name)
			local familyName = PlainString(info.familyName)
			if name or familyName then
				entry.name = name or familyName
				entry.familyName = familyName
				entry.level = ns.Number(info.level)
				local icon = info.icon
				if not ns.Secret(icon) and (type(icon) == "number" or type(icon) == "string") then
					entry.icon = icon
				end
				entry.loyaltyLevel = ns.Number(info.loyaltyLevel)
				entry.loyaltyName = PlainString(info.loyaltyName)
				entry.happinessLevel = ns.Number(info.happinessLevel)
				entry.experience = ns.Number(info.experience)
				entry.experienceNeeded = ns.Number(info.experienceNeeded)
				entry.creatureID = ns.Number(info.creatureID)
				entry.petNumber = ns.Number(info.petNumber)
				entry.petAbilities = CopyPlainNumbers(info.petAbilities)
				if C_StableInfo.GetStablePetFoodTypes then
					entry.foodTypes = CopyPlainStrings(C_StableInfo.GetStablePetFoodTypes(slot))
				end
			end
		end
		slots[slot] = entry
	end
	HunterPets.cdb.stable = {
		updated = Timestamp(),
		unlockedSlots = unlockedSlots,
		maxSlots = maxStableSlots,
		totalSlots = totalSlots,
		slots = slots,
	}
	if P.RefreshStableWindow then
		P.RefreshStableWindow()
	end
	return true
end
P.SaveStableSnapshot = SaveStableSnapshot
HunterPets.SaveStableSnapshot = SaveStableSnapshot

local function OnPetStableShow()
	stableOpen = true
	SaveStableSnapshot()
end

local function OnPetStableClosed()
	stableOpen = false
end

---------------------------------------------------------------------------
-- Lifecycle & commands
---------------------------------------------------------------------------
function HunterPets:Apply()
	local active = self.db.enabled and IsHunter()
	local watchRadar = active and self.db.tooltipRadar
	local watchTames = active and self.db.recordTames
	local watchStable = active and self.db.stableView

	self:ToggleEvent("TRAINER_SHOW", watchRadar, ScanPetTrainer)
	self:ToggleEvent("TRAINER_UPDATE", watchRadar, ScanPetTrainer)
	self:ToggleEvent("SPELL_DATA_LOAD_RESULT", watchRadar, OnSpellData)
	self:TogglePlayerEvent("UNIT_SPELLCAST_START", watchTames, OnSpellCast)
	self:TogglePlayerEvent("UNIT_SPELLCAST_SUCCEEDED", watchTames, OnSpellCast)
	self:ToggleEvent("UNIT_PET", watchTames, OnUnitPet)
	self:ToggleEvent("PET_STABLE_SHOW", watchStable, OnPetStableShow)
	self:ToggleEvent("PET_STABLE_UPDATE", watchStable, SaveStableSnapshot)
	self:ToggleEvent("PET_STABLE_CLOSED", watchStable, OnPetStableClosed)
	if not watchStable then
		stableOpen = false
		if P.HideStableWindow then
			P.HideStableWindow()
		end
	end
	if P.UpdateStableButton then
		P.UpdateStableButton()
	end
end

function HunterPets:OnInitialize()
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, ns.Measured("HunterPets: unit tooltip", OnUnitTooltip))
	if GameTooltip and GameTooltip.HookScript then
		GameTooltip:HookScript("OnTooltipCleared", ns.Measured("HunterPets: tooltip cleared", function()
			beastTooltipData = nil
		end))
	end
end

function HunterPets:OnLogin()
	self:Apply()
	if P.InstallStableButton then
		P.InstallStableButton()
	end
end

function HunterPets:OnOptionChanged(key)
	self:Apply()
	if key == "enabled" or key == "tooltipRadar" or key == "tooltipShiftOnly" then
		if ns.RefreshGameTooltip then
			ns.RefreshGameTooltip()
		end
	end
end

function HunterPets.Command()
	if not (HunterPets.db and HunterPets.db.enabled and HunterPets.db.stableView) then
		ns.PrintAlways(L.HUNTERPETS_STABLE_DISABLED)
		return
	end
	if not IsHunter() and not (HunterPets.cdb and HunterPets.cdb.stable) then
		ns.PrintAlways(L.HUNTERPETS_HUNTER_ONLY)
		return
	end
	if P.ToggleStableWindow then
		P.ToggleStableWindow()
	end
end

HunterPets.options = {
	{ key = "enabled", type = "toggle", name = L.HUNTERPETS_ENABLE, desc = L.HUNTERPETS_ENABLE_DESC, new = true },
	{ key = "tooltipRadar", type = "toggle", name = L.HUNTERPETS_TOOLTIP_OPT, desc = L.HUNTERPETS_TOOLTIP_OPT_DESC, parent = "enabled", new = true },
	{ key = "tooltipShiftOnly", type = "toggle", name = L.HUNTERPETS_SHIFT_OPT, desc = L.HUNTERPETS_SHIFT_OPT_DESC, parent = "tooltipRadar", new = true },
	{ key = "recordTames", type = "toggle", name = L.HUNTERPETS_RECORD_OPT, desc = L.HUNTERPETS_RECORD_OPT_DESC, parent = "tooltipRadar", new = true },
	{ key = "stableView", type = "toggle", name = L.HUNTERPETS_STABLE_OPT, desc = L.HUNTERPETS_STABLE_OPT_DESC, parent = "enabled", new = true },
	{ key = "stableButton", type = "toggle", name = L.HUNTERPETS_STABLE_BTN_OPT, desc = L.HUNTERPETS_STABLE_BTN_OPT_DESC, parent = "stableView", new = true },
	{ type = "button", name = L.HUNTERPETS_STABLE_TITLE, text = L.HUNTERPETS_STABLE_OPEN, func = function() HunterPets.Command() end },
}
