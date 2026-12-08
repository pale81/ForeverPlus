-- GroupBuffs: compact overview of key class buffs for 5- and 10-player groups.
-- Evaluates available class buffs (Arcane Intellect, Power Word: Fortitude,
-- Mark of the Wild, Paladin Blessings, Divine Spirit) and caches readable auras
-- outside combat so combat secret values do not cause false missing alerts.
local _, ns = ...
local L = ns.L
local P = {} -- shared with Modules/GroupBuffsUI.lua
ns.GroupBuffsPrivate = P

local GroupBuffs = ns:NewModule("GroupBuffs", {
	title = L.GROUPBUFFS_TITLE,
	order = 8.1,
	defaults = {
		enabled = true,
		displayMode = "bar", -- "bar" (moved in Edit Mode), "frame" (icons on the members' frames only), "both"
		shiftDetails = true, -- show detailed player breakdown in tooltip only while holding Shift
		showUnavailable = false,
		hideComplete = false,
	},
})

local MAX_GROUP_SIZE = 10

local MANA_CLASSES = {
	MAGE = true,
	PRIEST = true,
	WARLOCK = true,
	PALADIN = true,
	SHAMAN = true,
	DRUID = true,
	HUNTER = true,
}

local NO_MANA_CLASSES = {
	WARRIOR = true,
	ROGUE = true,
}

-- Core group buffs in WoW Forever (1.60.x). Matching checks both spellId and
-- localized spell name so single-target ranks and group/greater versions match.
local BUFFS = {
	{
		key = "intellect",
		class = "MAGE",
		forMana = true,
		iconSpellID = 1459,
		fallbackIcon = 135932,
		labelKey = "GROUPBUFFS_INTELLECT",
		spellIDs = { 1459, 1460, 1461, 10156, 10157, 23028 },
		nameSpellIDs = { 1459, 23028 },
	},
	{
		key = "fortitude",
		class = "PRIEST",
		forMana = false,
		iconSpellID = 1243,
		fallbackIcon = 135987,
		labelKey = "GROUPBUFFS_FORTITUDE",
		spellIDs = { 1243, 1244, 1245, 2791, 10937, 10938, 21562, 21564 },
		nameSpellIDs = { 1243, 21562 },
	},
	{
		key = "wild",
		class = "DRUID",
		forMana = false,
		iconSpellID = 1126,
		fallbackIcon = 136078,
		labelKey = "GROUPBUFFS_WILD",
		spellIDs = { 1126, 5232, 6756, 5234, 8907, 9884, 9885, 21849, 21850 },
		nameSpellIDs = { 1126, 21849 },
	},
	{
		key = "blessing",
		class = "PALADIN",
		forMana = false,
		iconSpellID = 20217,
		fallbackIcon = 135995,
		labelKey = "GROUPBUFFS_BLESSING",
		spellIDs = {
			20217, 25898, -- Kings / Greater Kings
			19740, 19834, 19835, 19836, 19837, 19838, 25291, 25782, 25916, -- Might / Greater Might
			19742, 19850, 19852, 19853, 19854, 25290, 25894, 25918, -- Wisdom / Greater Wisdom
			1038, 25895, -- Salvation / Greater Salvation
			19977, 19978, 19979, 25890, -- Light / Greater Light
			20911, 20912, 20913, 20914, 25899, -- Sanctuary / Greater Sanctuary
		},
		nameSpellIDs = { 20217, 25898, 19740, 25782, 19742, 25894, 1038, 25895, 19977, 25890, 20911, 25899 },
	},
	{
		key = "spirit",
		class = "PRIEST",
		forMana = true,
		iconSpellID = 14752,
		fallbackIcon = 135898,
		labelKey = "GROUPBUFFS_SPIRIT",
		optionalIfSolePlayer = true,
		spellIDs = { 14752, 14818, 14819, 27841, 27681 },
		nameSpellIDs = { 14752, 27681 },
	},
}

local BUFF_BY_KEY = {}
local SPELL_ID_TO_BUFF = {}
for _, buff in ipairs(BUFFS) do
	BUFF_BY_KEY[buff.key] = buff
	for _, spellID in ipairs(buff.spellIDs) do
		SPELL_ID_TO_BUFF[spellID] = buff.key
	end
end

P.auraCache = {} -- cacheKey (GUID or unit) -> { buffs = { [key] = info }, byInstanceID = { [id] = key }, unit = unit, updatedAt = t }
P.snapshot = nil
P.spellNameToBuff = {}
P.spellNamesResolved = false

---------------------------------------------------------------------------
-- Secret-safe helpers
---------------------------------------------------------------------------
local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function SafeBool(value)
	if ns.Secret(value) then
		return nil
	end
	if type(value) == "boolean" then
		return value
	end
	return nil
end

local function IsSecretTable(value)
	return type(value) ~= "table" or ns.Secret(value) or (issecrettable and issecrettable(value)) or false
end

local function AurasAreSecret()
	if C_Secrets and type(C_Secrets.ShouldAurasBeSecret) == "function" then
		local ok, secret = pcall(C_Secrets.ShouldAurasBeSecret)
		if ok and SafeBool(secret) == true then
			return true
		end
	end
	return false
end

local function SpellName(spellID)
	if not (C_Spell and type(C_Spell.GetSpellName) == "function") then
		return nil
	end
	local ok, name = pcall(C_Spell.GetSpellName, spellID)
	return ok and PlainString(name) or nil
end

local function BuffLabel(buff)
	if buff.key == "blessing" then
		return L[buff.labelKey]
	end
	return SpellName(buff.iconSpellID) or L[buff.labelKey] or buff.key
end

local function BuffIcon(buff)
	if C_Spell and type(C_Spell.GetSpellTexture) == "function" then
		local ok, icon = pcall(C_Spell.GetSpellTexture, buff.iconSpellID)
		if ok and not ns.Secret(icon) and icon then
			return icon
		end
	end
	return buff.fallbackIcon
end

local function RebuildSpellNames()
	local map = {}
	local allFound = true
	for _, buff in ipairs(BUFFS) do
		for _, spellID in ipairs(buff.nameSpellIDs) do
			local name = SpellName(spellID)
			if name then
				map[name] = buff.key
			else
				allFound = false
			end
		end
	end
	P.spellNameToBuff = map
	P.spellNamesResolved = allFound
end

local function EnsureSpellNames()
	if not P.spellNamesResolved then
		RebuildSpellNames()
	end
end

local function IsPlayerSpellKnown(spellIDs)
	for _, spellID in ipairs(spellIDs) do
		if C_SpellBook and type(C_SpellBook.IsSpellKnown) == "function" then
			local ok, known = pcall(C_SpellBook.IsSpellKnown, spellID)
			if ok and SafeBool(known) == true then
				return true
			end
		end
		if type(IsPlayerSpell) == "function" then
			local ok, known = pcall(IsPlayerSpell, spellID)
			if ok and SafeBool(known) == true then
				return true
			end
		end
		if C_SpellBook and type(C_SpellBook.FindSpellBookSlotForSpell) == "function" then
			local name = SpellName(spellID)
			if name then
				local ok, slot = pcall(C_SpellBook.FindSpellBookSlotForSpell, name)
				if ok and ns.Number(slot) then
					return true
				end
			end
		end
	end
	return false
end

local function IsTrackedGroupUnit(unit)
	if type(unit) ~= "string" or ns.Secret(unit) then
		return false
	end
	if unit == "player" then
		return true
	end
	local partyIndex = unit:match("^party(%d+)$")
	if partyIndex then
		local num = tonumber(partyIndex)
		return num ~= nil and num >= 1 and num <= 4
	end
	local raidIndex = unit:match("^raid(%d+)$")
	if raidIndex then
		local num = tonumber(raidIndex)
		return num ~= nil and num >= 1 and num <= MAX_GROUP_SIZE
	end
	return false
end

local function UnitCacheKey(unit)
	if type(UnitGUID) == "function" then
		local ok, guid = pcall(UnitGUID, unit)
		local plain = ok and PlainString(guid)
		if plain then
			return plain
		end
	end
	return unit
end

local function UnitHasMana(unit, classFile)
	if classFile and MANA_CLASSES[classFile] then
		return true
	end
	if classFile and NO_MANA_CLASSES[classFile] then
		return false
	end
	if type(UnitPowerMax) == "function" then
		local ok, maxMana = pcall(UnitPowerMax, unit, 0)
		if ok then
			return ns.Number(maxMana, 0) > 0
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Group enumeration (only 5- and 10-player groups)
---------------------------------------------------------------------------
local function CollectGroupUnits()
	local inGroup = type(IsInGroup) == "function" and SafeBool(IsInGroup()) == true
	if not inGroup then
		return nil, 0, false
	end
	local inRaid = type(IsInRaid) == "function" and SafeBool(IsInRaid()) == true
	local units = {}
	if inRaid then
		local count = type(GetNumGroupMembers) == "function" and ns.Number(GetNumGroupMembers(), 0) or 0
		if count < 2 or count > MAX_GROUP_SIZE then
			return nil, count, true
		end
		for i = 1, count do
			local unit = "raid" .. i
			local exists = type(UnitExists) == "function" and SafeBool(UnitExists(unit))
			local isPlayer = type(UnitIsPlayer) ~= "function" or SafeBool(UnitIsPlayer(unit)) ~= false
			if exists == true and isPlayer then
				units[#units + 1] = unit
			end
		end
		if #units < 2 then
			return nil, #units, true
		end
		return units, #units, true
	end

	local sub = type(GetNumSubgroupMembers) == "function" and ns.Number(GetNumSubgroupMembers(), 0) or 0
	if sub < 1 or (sub + 1) > MAX_GROUP_SIZE then
		return nil, sub + 1, false
	end
	units[1] = "player"
	for i = 1, sub do
		local unit = "party" .. i
		local exists = type(UnitExists) == "function" and SafeBool(UnitExists(unit))
		local isPlayer = type(UnitIsPlayer) ~= "function" or SafeBool(UnitIsPlayer(unit)) ~= false
		if exists == true and isPlayer then
			units[#units + 1] = unit
		end
	end
	if #units < 2 then
		return nil, #units, false
	end
	return units, #units, false
end

---------------------------------------------------------------------------
-- Aura scanning & out-of-combat cache
---------------------------------------------------------------------------
local function FindCacheEntry(cacheKey, unit)
	local entry = P.auraCache[cacheKey] or (unit and P.auraCache[unit])
	if entry then
		return entry
	end
	if unit then
		for _, cached in pairs(P.auraCache) do
			if cached.unit == unit then
				return cached
			end
		end
	end
	return nil
end

local function RebuildBuffFromInstances(entry, key)
	local best
	for id, inst in pairs(entry.byInstanceID) do
		if inst.key == key then
			if not best or (inst.expiration > 0 and (best.expiration == 0 or inst.expiration > best.expiration)) then
				best = {
					instanceID = id,
					expiration = inst.expiration,
					spellID = inst.spellID,
					spellName = inst.spellName,
				}
			end
		end
	end
	entry.buffs[key] = best
end

local function RecordAuraMatch(aura, buffs, byInstanceID)
	if IsSecretTable(aura) then
		return false
	end
	local rawSpellID, rawName = aura.spellId, aura.name
	local spellID = ns.Number(rawSpellID)
	local name = PlainString(rawName)
	local secretIdentity = (rawSpellID ~= nil and ns.Secret(rawSpellID)) or (rawName ~= nil and ns.Secret(rawName))
	local key = (spellID and SPELL_ID_TO_BUFF[spellID]) or (name and P.spellNameToBuff[name])
	if key then
		local instanceID = ns.Number(aura.auraInstanceID)
		local rawExp = aura.expirationTime
		local expiration = ns.Secret(rawExp) and 0 or ns.Number(rawExp, 0)
		local existing = buffs[key]
		if not existing or (expiration > 0 and (existing.expiration == 0 or expiration > existing.expiration)) then
			buffs[key] = {
				instanceID = instanceID,
				expiration = expiration,
				spellID = spellID,
				spellName = name,
			}
		end
		if instanceID then
			byInstanceID[instanceID] = {
				key = key,
				expiration = expiration,
				spellID = spellID,
				spellName = name,
			}
		end
	end
	return not secretIdentity
end

local function ScanUnitAuras(unit)
	if not C_UnitAuras then
		return {}, {}, true
	end
	EnsureSpellNames()
	local buffs, byInstanceID = {}, {}
	local complete = true

	if type(C_UnitAuras.GetUnitAuras) == "function" then
		local auras = C_UnitAuras.GetUnitAuras(unit, "HELPFUL")
		if auras ~= nil then
			if IsSecretTable(auras) then
				return nil, nil, false
			end
			for i = 1, #auras do
				if not RecordAuraMatch(auras[i], buffs, byInstanceID) then
					complete = false
				end
			end
			return buffs, byInstanceID, complete
		end
	end

	if type(C_UnitAuras.GetAuraDataByIndex) == "function" then
		for index = 1, 60 do
			local aura = C_UnitAuras.GetAuraDataByIndex(unit, index, "HELPFUL")
			if aura == nil then
				break
			end
			if not RecordAuraMatch(aura, buffs, byInstanceID) then
				complete = false
			end
		end
		return buffs, byInstanceID, complete
	end

	if type(C_UnitAuras.GetAuraDataBySpellName) == "function" then
		for name, _ in pairs(P.spellNameToBuff) do
			local aura = C_UnitAuras.GetAuraDataBySpellName(unit, name, "HELPFUL")
			if aura ~= nil then
				if not RecordAuraMatch(aura, buffs, byInstanceID) then
					complete = false
				end
			end
		end
		return buffs, byInstanceID, complete
	end

	return buffs, byInstanceID, true
end

-- While auras are secret in combat, keep the last out-of-combat cache and drop
-- only tracked buffs whose auraInstanceID is explicitly reported as removed.
local function ForgetRemovedUnitAuras(unit, updateInfo)
	if not IsTrackedGroupUnit(unit) or not next(P.auraCache) then
		return false
	end
	local cacheKey = UnitCacheKey(unit)
	local entry = FindCacheEntry(cacheKey, unit)
	if not entry or not next(entry.byInstanceID) then
		return false
	end
	local ok, changed = pcall(function()
		if IsSecretTable(updateInfo) then
			return false
		end
		local removed = updateInfo.removedAuraInstanceIDs
		if IsSecretTable(removed) then
			return false
		end
		local hit = false
		for i = 1, #removed do
			local id = ns.Number(removed[i])
			local inst = id and entry.byInstanceID[id]
			if inst then
				local key = inst.key
				entry.byInstanceID[id] = nil
				RebuildBuffFromInstances(entry, key)
				hit = true
			end
		end
		return hit
	end)
	return ok and changed == true or false
end

local function ReadMemberInfo(unit)
	local name = type(UnitName) == "function" and PlainString(UnitName(unit)) or unit
	local className, classFile
	if type(UnitClass) == "function" then
		local ok, loc, file = pcall(UnitClass, unit)
		if ok then
			className = PlainString(loc)
			classFile = PlainString(file)
		end
	end
	local isPlayer = unit == "player"
	if not isPlayer and type(UnitIsUnit) == "function" then
		local ok, same = pcall(UnitIsUnit, unit, "player")
		if ok and SafeBool(same) == true then
			isPlayer = true
		end
	end
	local dead = type(UnitIsDeadOrGhost) == "function" and SafeBool(UnitIsDeadOrGhost(unit)) == true
	local connected = type(UnitIsConnected) ~= "function" or SafeBool(UnitIsConnected(unit)) ~= false
	return {
		unit = unit,
		cacheKey = UnitCacheKey(unit),
		name = name,
		class = classFile,
		className = className,
		isPlayer = isPlayer,
		alive = not dead,
		connected = connected,
		hasMana = UnitHasMana(unit, classFile),
	}
end

local function EvaluateGroup()
	local units, count, isRaid = CollectGroupUnits()
	if not units then
		wipe(P.auraCache)
		P.snapshot = nil
		return nil
	end

	local now = ns.Number(type(GetTime) == "function" and GetTime() or 0, 0)
	local globalSecret = AurasAreSecret()
	local anySecret = globalSecret
	local inCombat = type(InCombatLockdown) == "function" and SafeBool(InCombatLockdown()) == true or false
	local members = {}
	local activeKeys = {}
	local byUnit = {}

	for i = 1, #units do
		local member = ReadMemberInfo(units[i])
		members[i] = member
		activeKeys[member.cacheKey] = true
		byUnit[member.unit] = { member = member, missingBuffs = {} }

		if not globalSecret then
			local ok, buffs, byInstanceID, complete = pcall(ScanUnitAuras, member.unit)
			if ok and buffs then
				if complete or not FindCacheEntry(member.cacheKey, member.unit) then
					P.auraCache[member.cacheKey] = {
						buffs = buffs,
						byInstanceID = byInstanceID or {},
						unit = member.unit,
						updatedAt = now,
					}
				end
				if not complete then
					anySecret = true
				end
			else
				anySecret = true
			end
		end
	end

	if not anySecret then
		for key in pairs(P.auraCache) do
			if not activeKeys[key] then
				P.auraCache[key] = nil
			end
		end
	end

	local buffStates = {}
	local anyAvailable = false
	local allComplete = true

	for _, buff in ipairs(BUFFS) do
		local providers = {}
		for i = 1, #members do
			if members[i].class == buff.class then
				providers[#providers + 1] = members[i]
			end
		end

		local eligible, covered, missing = {}, {}, {}
		local observedOnAny = false
		for i = 1, #members do
			local member = members[i]
			local entry = FindCacheEntry(member.cacheKey, member.unit)
			local aura = entry and entry.buffs[buff.key]
			local active = aura ~= nil and (aura.expiration == 0 or aura.expiration > now)
			if active then
				observedOnAny = true
			end
			if member.connected and member.alive and (not buff.forMana or member.hasMana) then
				eligible[#eligible + 1] = member
				if active then
					covered[#covered + 1] = {
						member = member,
						remaining = aura.expiration > 0 and (aura.expiration - now) or 0,
						spellName = aura.spellName,
					}
				else
					missing[#missing + 1] = member
				end
			end
		end

		local available = #providers > 0
		if available and buff.optionalIfSolePlayer and #providers == 1 and providers[1].isPlayer and not observedOnAny then
			available = IsPlayerSpellKnown(buff.nameSpellIDs)
		end

		if available then
			anyAvailable = true
			if #missing > 0 then
				allComplete = false
				for i = 1, #missing do
					local unitState = byUnit[missing[i].unit]
					if unitState then
						unitState.missingBuffs[#unitState.missingBuffs + 1] = buff
					end
				end
			end
		end

		buffStates[#buffStates + 1] = {
			buff = buff,
			key = buff.key,
			label = BuffLabel(buff),
			icon = BuffIcon(buff),
			available = available,
			providers = providers,
			eligible = eligible,
			covered = covered,
			missing = missing,
		}
	end

	local snapshot = {
		groupSize = count,
		isRaid = isRaid,
		cached = anySecret,
		inCombat = inCombat,
		members = members,
		byUnit = byUnit,
		buffs = buffStates,
		anyAvailable = anyAvailable,
		allComplete = allComplete,
	}
	P.snapshot = snapshot
	return snapshot
end

function GroupBuffs.Evaluate()
	return EvaluateGroup()
end

function GroupBuffs.InvalidateSpellCache()
	P.spellNamesResolved = false
	RebuildSpellNames()
end

function GroupBuffs.ForgetRemovedUnitAuras(unit, updateInfo)
	return ForgetRemovedUnitAuras(unit, updateInfo)
end

-- For Modules/GroupBuffsUI.lua loaded after this file.
P.AurasAreSecret = AurasAreSecret
P.BUFFS = BUFFS
P.BUFF_BY_KEY = BUFF_BY_KEY
P.BuffIcon = BuffIcon
P.BuffLabel = BuffLabel
P.EvaluateGroup = EvaluateGroup
P.ForgetRemovedUnitAuras = ForgetRemovedUnitAuras
P.IsTrackedGroupUnit = IsTrackedGroupUnit
P.MAX_GROUP_SIZE = MAX_GROUP_SIZE
P.PlainString = PlainString
P.RebuildSpellNames = RebuildSpellNames
P.SafeBool = SafeBool
