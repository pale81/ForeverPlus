-- AccountTimers: account-wide profession cooldowns and instance/raid lockouts
-- shown in the minimap clock and calendar tooltips, with direct toggles on the clock and tracking menu.
local _, ns = ...
local L = ns.L

local AccountTimers = ns:NewModule("AccountTimers", {
	title = L.TIMERS_TITLE,
	order = 5.6,
	defaults = {
		professionCooldowns = true,
		showReadyCooldowns = true,
		instanceLockouts = true,
		tooltipTarget = "both", -- "both", "clock", "calendar"
		characters = {}, -- ["Name-Realm"] = { name, realm, class, level, professions, cooldowns, lockouts, updated }
	},
})

local P = {}
ns.AccountTimersPrivate = P

local MIN_DYNAMIC_COOLDOWN = 30 * 60
local MAJOR_COOLDOWN = 12 * 60 * 60
local GCD_THRESHOLD = 1.5
local DAY_SECONDS = 24 * 60 * 60

-- Forever splits expansion/tier child skill lines (1.60.1.71139); normalize to the base profession ID.
local PARENT_SKILL = {
	[2937] = 171, [2938] = 164, [2939] = 185, [2940] = 333,
	[2941] = 202, [2942] = 129, [2943] = 356, [2944] = 182,
	[2945] = 165, [2946] = 186, [2947] = 393, [2948] = 197,
	[2988] = 40,
}

-- Only standard professions returned by GetProfessions() can reliably detect unlearning via skill-slot checks.
local PRUNABLE_SKILLS = {
	[40] = true, [129] = true, [164] = true, [165] = true, [171] = true,
	[182] = true, [185] = true, [186] = true, [197] = true, [202] = true,
	[333] = true, [356] = true, [393] = true, [755] = true, [773] = true,
	[794] = true,
}

-- Long crafting cooldowns from Forever build 1.60.1.71139 (SpellCooldowns, SpellCategories, SkillLineAbility, ItemEffect).
-- Shared Alchemy transmutes (SpellCategory 310) are grouped into "cat:310" so one char shows one row.
local TRANSMUTE_META = {
	group = "cat:310", skillLine = 171, groupLabel = "TIMERS_PROF_TRANSMUTE",
}
local function Transmute(duration, alwaysReady)
	return {
		group = TRANSMUTE_META.group,
		skillLine = TRANSMUTE_META.skillLine,
		groupLabel = TRANSMUTE_META.groupLabel,
		duration = duration,
		alwaysShowReady = alwaysReady,
	}
end

local COOLDOWN_SPELLS = {
	[18560]   = { group = "spell:18560", skillLine = 197, duration = 342000, alwaysShowReady = true }, -- Mooncloth
	[17187]   = Transmute(169200, true),  -- Transmute: Arcanite
	[1317279] = Transmute(169200, true),  -- Transmute: Legionite
	[17559]   = Transmute(82800, true),   -- Transmute: Air to Fire
	[17560]   = Transmute(82800, true),   -- Transmute: Fire to Earth
	[17561]   = Transmute(82800, true),   -- Transmute: Earth to Water
	[17562]   = Transmute(82800, true),   -- Transmute: Water to Air
	[17563]   = Transmute(82800, true),   -- Transmute: Undeath to Water
	[17564]   = Transmute(82800, true),   -- Transmute: Water to Undeath
	[17565]   = Transmute(82800, true),   -- Transmute: Life to Earth
	[17566]   = Transmute(82800, true),   -- Transmute: Earth to Life
	[22430]   = Transmute(7200, false),   -- Refined Scale of Onyxia
	[25146]   = Transmute(600, false),    -- Transmute: Elemental Fire
	[1289305] = Transmute(600, false),    -- Transmute: Red Power Crystal to Blue Power Crystal
	[11479]   = { group = "spell:11479", skillLine = 171, duration = 3600, alwaysShowReady = false }, -- Iron to Gold
	[11480]   = { group = "spell:11480", skillLine = 171, duration = 3600, alwaysShowReady = false }, -- Mithril to Truesilver
	[19566]   = { group = "item:15846", itemID = 15846, skillLine = 165, minRank = 250, duration = 255600, alwaysShowReady = true }, -- Salt Shaker
	[21935]   = { group = "item:17716", itemID = 17716, skillLine = 202, minRank = 190, duration = 82800, alwaysShowReady = true }, -- Snowmaster 9000
	[1225470] = { group = "spell:1225470", duration = 82800, alwaysShowReady = true }, -- Essence of Innovation
	[1225469] = { group = "spell:1225469", duration = 82800, alwaysShowReady = true }, -- Dedicated Study
	[1302508] = { group = "spell:1302508", skillLine = 3012, duration = 3600, alwaysShowReady = false }, -- Study
}
AccountTimers.COOLDOWN_SPELLS = COOLDOWN_SPELLS

local SORTED_COOLDOWN_IDS = {}
for spellID in pairs(COOLDOWN_SPELLS) do
	SORTED_COOLDOWN_IDS[#SORTED_COOLDOWN_IDS + 1] = spellID
end
table.sort(SORTED_COOLDOWN_IDS)

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function Now()
	return ns.Number(type(GetServerTime) == "function" and GetServerTime() or time(), 0)
end

local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function NormalizeSkillLine(skillLine)
	skillLine = ns.Number(skillLine)
	return skillLine and (PARENT_SKILL[skillLine] or skillLine) or nil
end

local function CharacterInfo()
	local name = PlainString(UnitName("player"))
	local realm = PlainString(GetRealmName())
	if not (name and realm) then
		return nil
	end
	local _, class = UnitClass("player")
	class = PlainString(class)
	local level = ns.Number(UnitLevel("player"), 0)
	return name .. "-" .. realm, name, realm, class, level
end

local function CharactersStore()
	if type(AccountTimers.db.characters) ~= "table" then
		AccountTimers.db.characters = {}
	end
	return AccountTimers.db.characters
end

local function OwnEntry()
	local key, name, realm, class, level = CharacterInfo()
	if not key then
		return nil
	end
	local chars = CharactersStore()
	local entry = chars[key]
	if type(entry) ~= "table" then
		entry = {}
		chars[key] = entry
	end
	entry.name, entry.realm, entry.class, entry.level = name, realm, class or entry.class, level
	if type(entry.professions) ~= "table" then entry.professions = {} end
	if type(entry.cooldowns) ~= "table" then entry.cooldowns = {} end
	if type(entry.lockouts) ~= "table" then entry.lockouts = {} end
	return entry, key
end

function AccountTimers.FormatDuration(seconds)
	seconds = math.max(0, math.floor(ns.Number(seconds, 0) + 0.5))
	if seconds < 60 then
		local text = type(SecondsToTime) == "function" and SecondsToTime(math.max(1, seconds), false, false, 1)
		return (text and text ~= "") and text or ("%d s"):format(math.max(1, seconds))
	end
	local text = type(SecondsToTime) == "function" and SecondsToTime(seconds, true, false, 2, true)
	if text and text ~= "" then
		return text
	end
	return ("%d min"):format(math.ceil(seconds / 60))
end

local function FormatClockTime(hour, minute)
	if type(GetCVarBool) == "function" and not GetCVarBool("timeMgrUseMilitaryTime") and type(GameTime_GetFormattedTime) == "function" then
		local ok, formatted = pcall(GameTime_GetFormattedTime, hour, minute, true)
		if ok and type(formatted) == "string" and formatted ~= "" then
			return formatted
		end
	end
	return ("%02d:%02d"):format(hour, minute)
end

function AccountTimers.FormatReset(resetAt, remaining)
	local remText = AccountTimers.FormatDuration(remaining)
	local dt = type(date) == "function" and type(resetAt) == "number" and date("*t", resetAt)
	if type(dt) == "table" and dt.wday and dt.hour and dt.min then
		local wday = (L.TIMERS_WEEKDAYS and L.TIMERS_WEEKDAYS[dt.wday]) or ""
		local clock = FormatClockTime(dt.hour, dt.min)
		if wday ~= "" then
			return L.TIMERS_RESET_AT:format(remText, wday, clock)
		end
	end
	return remText
end

---------------------------------------------------------------------------
-- Profession cooldown scanning
---------------------------------------------------------------------------
P.tooltipDirty = true
local scanPending = false

local function ReadPlayerProfessions()
	if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then
		return nil
	end
	local profs = { GetProfessions() }
	local skills = {}
	for i = 1, 7 do
		local index = profs[i]
		if index then
			local _, _, rank, _, _, _, skillLine = GetProfessionInfo(index)
			skillLine = NormalizeSkillLine(skillLine)
			rank = ns.Number(rank, 0)
			if skillLine then
				skills[skillLine] = rank
			end
		end
	end
	return skills
end

local function IsSpellKnownSafe(spellID)
	if C_SpellBook and type(C_SpellBook.IsSpellKnown) == "function" then
		local ok, known = pcall(C_SpellBook.IsSpellKnown, spellID)
		if ok and not ns.Secret(known) and known == true then
			return true
		end
	end
	if type(IsPlayerSpell) == "function" then
		local ok, known = pcall(IsPlayerSpell, spellID)
		if ok and not ns.Secret(known) and known == true then
			return true
		end
	end
	return false
end

local function IsSafeTable(value)
	if type(value) ~= "table" or ns.Secret(value) then
		return false
	end
	return not (issecrettable and issecrettable(value))
end

local function ReadSpellCooldown(spellID)
	if not (C_Spell and type(C_Spell.GetSpellCooldown) == "function") then
		return nil
	end
	local ok, info = pcall(C_Spell.GetSpellCooldown, spellID)
	if not ok or not IsSafeTable(info) then
		return nil
	end
	local start = ns.Number(info.startTime)
	local dur = ns.Number(info.duration)
	local isOnGCD = not ns.Secret(info.isOnGCD) and info.isOnGCD == true
	if start == nil or dur == nil then
		return nil
	end
	if not isOnGCD and start > 0 and dur > GCD_THRESHOLD then
		local rem = start + dur - ns.Number(GetTime(), 0)
		if rem > 0 then
			return rem, dur
		end
	end
	return 0, 0
end

local function ReadItemCooldown(itemID)
	if C_Container and type(C_Container.GetItemCooldown) == "function" then
		local ok, start, dur = pcall(C_Container.GetItemCooldown, itemID)
		if ok then
			start, dur = ns.Number(start), ns.Number(dur)
			if start and dur then
				if start > 0 and dur > GCD_THRESHOLD then
					local rem = start + dur - ns.Number(GetTime(), 0)
					if rem > 0 then
						return rem, dur
					end
				end
				return 0, 0
			end
		end
	end
	if C_Spell and type(C_Spell.GetItemCooldown) == "function" then
		local ok, info = pcall(C_Spell.GetItemCooldown, itemID)
		if ok and IsSafeTable(info) then
			local start, dur = ns.Number(info.startTime), ns.Number(info.duration)
			if start and dur then
				if start > 0 and dur > GCD_THRESHOLD then
					local rem = start + dur - ns.Number(GetTime(), 0)
					if rem > 0 then
						return rem, dur
					end
				end
				return 0, 0
			end
		end
	end
	return nil
end

local function ResolveLabel(meta, id, fallback)
	if meta and meta.groupLabel and L[meta.groupLabel] then
		return L[meta.groupLabel]
	end
	if meta and meta.itemID and C_Item and type(C_Item.GetItemNameByID) == "function" then
		local name = PlainString(C_Item.GetItemNameByID(meta.itemID))
		if name then return name end
	end
	if id and C_Spell and type(C_Spell.GetSpellName) == "function" then
		local name = PlainString(C_Spell.GetSpellName(id))
		if name then return name end
	end
	return fallback or ("#" .. tostring(id))
end

local function RecordCooldown(cooldowns, key, fields)
	local cd = cooldowns[key]
	if type(cd) ~= "table" then
		cd = {}
		cooldowns[key] = cd
	end
	for k, v in pairs(fields) do
		cd[k] = v
	end
	return cd
end

local function SameCooldownWindow(prev, newExpiresAt)
	return type(prev) == "table" and (prev.expiresAt or 0) > 0 and math.abs(newExpiresAt - prev.expiresAt) <= 15
end

local function RecordBestActiveCooldown(entry, group, candidates, now)
	if #candidates == 0 then
		return
	end
	local prev = entry.cooldowns[group]
	local prevExpires = now + math.ceil(candidates[1].rem)
	if prev and prev.activeName and SameCooldownWindow(prev, prevExpires) then
		local matched
		for i = 1, #candidates do
			if candidates[i].id == prev.id then
				matched = candidates[i]
				break
			end
		end
		if prev.fromCast or matched then
			local rem = matched and matched.rem or candidates[1].rem
			prev.expiresAt = now + math.ceil(rem)
			prev.known = true
			return
		end
	end

	local best = candidates[1]
	if best.actualDur and best.actualDur > 0 then
		local bestDiff = math.abs(best.actualDur - best.meta.duration)
		for i = 2, #candidates do
			local c = candidates[i]
			local diff = c.actualDur and c.actualDur > 0 and math.abs(c.actualDur - c.meta.duration) or math.huge
			if diff < bestDiff or (diff == bestDiff and c.meta.duration > best.meta.duration) then
				best, bestDiff = c, diff
			end
		end
	else
		local bestFits = best.meta.duration >= (best.rem - 5)
		for i = 2, #candidates do
			local c = candidates[i]
			local fits = c.meta.duration >= (c.rem - 5)
			if fits and not bestFits then
				best, bestFits = c, true
			elseif fits and bestFits and c.meta.duration < best.meta.duration then
				best = c
			elseif not fits and not bestFits and c.meta.duration > best.meta.duration then
				best = c
			end
		end
	end

	RecordCooldown(entry.cooldowns, group, {
		kind = "spell",
		id = best.id,
		skillLine = best.skillLine,
		name = best.name,
		activeName = best.activeName,
		duration = math.max(best.meta.duration, prev and prev.duration or 0),
		expiresAt = now + math.ceil(best.rem),
		isDayCooldown = best.isDay or nil,
		alwaysShowReady = (prev and prev.alwaysShowReady) or best.meta.alwaysShowReady,
		fromCast = false,
		known = true,
	})
end

local function IsOwnTradeSkill()
	if not C_TradeSkillUI then
		return false
	end
	for _, method in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember" }) do
		local fn = C_TradeSkillUI[method]
		if type(fn) == "function" then
			local flag = fn()
			if ns.Secret(flag) or flag then
				return false
			end
		end
	end
	return true
end

local function PruneDroppedProfessions(entry)
	if not entry.professionsChecked then
		return
	end
	for key, cd in pairs(entry.cooldowns) do
		if type(cd) ~= "table" or (cd.skillLine and PRUNABLE_SKILLS[cd.skillLine] and not entry.professions[cd.skillLine]) then
			entry.cooldowns[key] = nil
		end
	end
end

function AccountTimers.ScanPlayerCooldowns(allowEmptyPrune)
	if InCombatLockdown and InCombatLockdown() then
		return
	end
	local entry = OwnEntry()
	if not entry then
		return
	end
	local now = Now()
	local skills = ReadPlayerProfessions()
	if skills and (next(skills) ~= nil or allowEmptyPrune) then
		entry.professions = skills
		entry.professionsChecked = true
		PruneDroppedProfessions(entry)
	end

	local seenActive, seenReady, activeCandidates = {}, {}, {}
	for _, spellID in ipairs(SORTED_COOLDOWN_IDS) do
		local meta = COOLDOWN_SPELLS[spellID]
		local rank = meta.skillLine and entry.professions[meta.skillLine] or nil
		local hasProf = not meta.skillLine or not PRUNABLE_SKILLS[meta.skillLine] or (not entry.professionsChecked) or rank ~= nil
		local existing = entry.cooldowns[meta.group]

		if meta.itemID then
			local bagCount = C_Item and type(C_Item.GetItemCount) == "function" and ns.Number(C_Item.GetItemCount(meta.itemID, false), 0) or 0
			local totalCount = C_Item and type(C_Item.GetItemCount) == "function" and ns.Number(C_Item.GetItemCount(meta.itemID, true), 0) or bagCount
			local eligible = totalCount > 0 and (not meta.minRank or (rank and rank >= meta.minRank))
			local rem = ReadItemCooldown(meta.itemID)
			if not rem or rem == 0 then
				local srem = ReadSpellCooldown(spellID)
				if srem and srem > 0 then rem = srem end
			end
			if rem and rem > 0 then
				seenActive[meta.group] = true
				RecordCooldown(entry.cooldowns, meta.group, {
					kind = "item",
					id = meta.itemID,
					spellID = spellID,
					skillLine = meta.skillLine,
					name = ResolveLabel(meta, spellID, existing and existing.name),
					duration = meta.duration,
					expiresAt = now + math.ceil(rem),
					alwaysShowReady = meta.alwaysShowReady,
					known = true,
				})
			elseif eligible then
				local expiresAt = (rem == 0 and bagCount > 0) and 0 or (existing and existing.expiresAt or 0)
				if expiresAt <= now then expiresAt = 0 end
				RecordCooldown(entry.cooldowns, meta.group, {
					kind = "item",
					id = meta.itemID,
					spellID = spellID,
					skillLine = meta.skillLine,
					name = ResolveLabel(meta, spellID, existing and existing.name),
					duration = meta.duration,
					expiresAt = expiresAt,
					alwaysShowReady = meta.alwaysShowReady,
					known = true,
				})
			elseif existing and (existing.expiresAt or 0) <= now then
				entry.cooldowns[meta.group] = nil
			end
		elseif hasProf then
			local known = IsSpellKnownSafe(spellID)
			local rem, actualDur = ReadSpellCooldown(spellID)
			if rem and rem > 0 and known then
				local activeName = PlainString(C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID))
				seenActive[meta.group] = true
				local list = activeCandidates[meta.group]
				if not list then
					list = {}
					activeCandidates[meta.group] = list
				end
				list[#list + 1] = {
					id = spellID,
					meta = meta,
					skillLine = meta.skillLine,
					name = ResolveLabel(meta, spellID, existing and existing.name),
					activeName = meta.groupLabel and activeName or nil,
					rem = rem,
					actualDur = actualDur,
				}
			elseif rem == 0 and known then
				seenReady[meta.group] = true
				RecordCooldown(entry.cooldowns, meta.group, {
					kind = "spell",
					id = spellID,
					skillLine = meta.skillLine,
					name = ResolveLabel(meta, spellID, existing and existing.name),
					duration = math.max(meta.duration, existing and existing.duration or 0),
					alwaysShowReady = (existing and existing.alwaysShowReady) or meta.alwaysShowReady,
					known = true,
				})
			end
		end
	end

	for group, candidates in pairs(activeCandidates) do
		RecordBestActiveCooldown(entry, group, candidates, now)
	end

	for group, _ in pairs(seenReady) do
		if not seenActive[group] and entry.cooldowns[group] then
			entry.cooldowns[group].expiresAt = 0
			entry.cooldowns[group].activeName = nil
			entry.cooldowns[group].fromCast = nil
		end
	end
	entry.updated = now
	P.tooltipDirty = true
end

function AccountTimers.ScanTradeSkill()
	if InCombatLockdown and InCombatLockdown() then
		return
	end
	if not (C_TradeSkillUI and type(C_TradeSkillUI.GetAllRecipeIDs) == "function"
		and type(C_TradeSkillUI.GetRecipeInfo) == "function"
		and type(C_TradeSkillUI.GetRecipeCooldown) == "function") then
		return
	end
	if not IsOwnTradeSkill() then
		return
	end
	local entry = OwnEntry()
	if not entry then
		return
	end
	local profInfo = type(C_TradeSkillUI.GetBaseProfessionInfo) == "function" and C_TradeSkillUI.GetBaseProfessionInfo()
	local openSkill = IsSafeTable(profInfo)
		and NormalizeSkillLine(profInfo.parentProfessionID or profInfo.professionID) or nil
	local ids = C_TradeSkillUI.GetAllRecipeIDs()
	if not IsSafeTable(ids) then
		return
	end
	local now = Now()
	local seenActive, seenKnown, activeCandidates = {}, {}, {}
	for _, recipeID in ipairs(ids) do
		local id = ns.Number(recipeID)
		local info = id and C_TradeSkillUI.GetRecipeInfo(id)
		if IsSafeTable(info)
			and not ns.Secret(info.learned) and info.learned == true
			and not ns.Secret(info.isRecraft) and info.isRecraft ~= true
			and not ns.Secret(info.isGatheringRecipe) and info.isGatheringRecipe ~= true then
			local cd, isDay = C_TradeSkillUI.GetRecipeCooldown(id)
			cd = ns.Number(cd)
			isDay = not ns.Secret(isDay) and isDay == true
			local meta = COOLDOWN_SPELLS[id]
			if meta then
				local group = meta.group
				seenKnown[group] = true
				local prev = entry.cooldowns[group]
				local recipeName = PlainString(info.name)
				if cd and cd > 0 then
					seenActive[group] = true
					local list = activeCandidates[group]
					if not list then
						list = {}
						activeCandidates[group] = list
					end
					list[#list + 1] = {
						id = id,
						meta = meta,
						skillLine = meta.skillLine or openSkill,
						name = ResolveLabel(meta, id, recipeName),
						activeName = meta.groupLabel and recipeName or nil,
						rem = cd,
						isDay = isDay,
					}
				else
					RecordCooldown(entry.cooldowns, group, {
						kind = "spell",
						id = id,
						skillLine = meta.skillLine or openSkill,
						name = ResolveLabel(meta, id, recipeName),
						duration = math.max(meta.duration, prev and prev.duration or 0),
						alwaysShowReady = (prev and prev.alwaysShowReady) or meta.alwaysShowReady,
						known = true,
					})
				end
			elseif isDay or (cd and cd >= MIN_DYNAMIC_COOLDOWN) then
				local group = "recipe:" .. id
				seenKnown[group] = true
				local recipeName = PlainString(info.name)
				local existing = entry.cooldowns[group]
				local dur = cd and cd > 0 and cd or (existing and existing.duration) or DAY_SECONDS
				if cd and cd > 0 then
					seenActive[group] = true
				end
				RecordCooldown(entry.cooldowns, group, {
					kind = "recipe",
					id = id,
					skillLine = openSkill,
					name = recipeName or (existing and existing.name) or ("#" .. id),
					duration = dur,
					expiresAt = (cd and cd > 0) and (now + math.ceil(cd)) or 0,
					isDayCooldown = isDay,
					alwaysShowReady = (existing and existing.alwaysShowReady) or isDay or dur >= MAJOR_COOLDOWN,
					known = true,
				})
			end
		end
	end
	for group, candidates in pairs(activeCandidates) do
		RecordBestActiveCooldown(entry, group, candidates, now)
	end
	for group in pairs(seenKnown) do
		if not seenActive[group] and entry.cooldowns[group] then
			entry.cooldowns[group].expiresAt = 0
			entry.cooldowns[group].activeName = nil
			entry.cooldowns[group].fromCast = nil
		end
	end
	entry.updated = now
	P.tooltipDirty = true
end

local function OnSpellCastSucceeded(_, _, unit, _, spellID)
	if unit ~= "player" or type(spellID) ~= "number" or ns.Secret(spellID) then
		return
	end
	local meta = COOLDOWN_SPELLS[spellID]
	local entry = OwnEntry()
	local dynamicKey = "recipe:" .. spellID
	local dyn = entry and entry.cooldowns[dynamicKey]
	if not (meta or dyn) then
		return
	end
	local now = Now()
	if meta and entry then
		local activeName = PlainString(C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID))
		local prev = entry.cooldowns[meta.group]
		RecordCooldown(entry.cooldowns, meta.group, {
			kind = meta.itemID and "item" or "spell",
			id = meta.itemID or spellID,
			spellID = spellID,
			skillLine = meta.skillLine,
			name = ResolveLabel(meta, spellID, prev and prev.name),
			activeName = meta.groupLabel and activeName or nil,
			duration = meta.duration,
			expiresAt = now + meta.duration,
			alwaysShowReady = (prev and prev.alwaysShowReady) or meta.alwaysShowReady,
			fromCast = true,
			known = true,
		})
		P.tooltipDirty = true
	elseif dyn then
		dyn.expiresAt = now + (dyn.duration or DAY_SECONDS)
		P.tooltipDirty = true
	end
	if not scanPending then
		scanPending = true
		ns.After("AccountTimers: cooldown update", 0.2, function()
			scanPending = false
			AccountTimers.ScanPlayerCooldowns()
		end)
	end
end

local pendingSkillPrune = false
local function QueueCooldownScan(_, event)
	if event == "SKILL_LINES_CHANGED" then
		pendingSkillPrune = true
	end
	if scanPending or (InCombatLockdown and InCombatLockdown()) then
		return
	end
	local entry = OwnEntry()
	if not entry or (entry.professionsChecked and not next(entry.professions) and not next(entry.cooldowns) and not pendingSkillPrune) then
		return
	end
	scanPending = true
	ns.After("AccountTimers: cooldown scan", 0.25, function()
		scanPending = false
		local allowEmptyPrune = pendingSkillPrune
		pendingSkillPrune = false
		AccountTimers.ScanPlayerCooldowns(allowEmptyPrune)
	end)
end

---------------------------------------------------------------------------
-- Instance & world boss lockouts
---------------------------------------------------------------------------
function AccountTimers.ScanLockouts(fromEvent)
	local entry = OwnEntry()
	if not entry then
		return
	end
	local now = Now()
	local list = {}
	if type(GetNumSavedInstances) == "function" and type(GetSavedInstanceInfo) == "function" then
		local count = ns.Number(GetNumSavedInstances(), 0)
		for i = 1, count do
			local name, instanceID, reset, difficulty, locked, extended, _, isRaid, maxPlayers,
				difficultyName, encountersTotal, encountersCompleted = GetSavedInstanceInfo(i)
			name = PlainString(name)
			reset = ns.Number(reset, 0)
			locked = not ns.Secret(locked) and locked == true
			extended = not ns.Secret(extended) and extended == true
			if name and (locked or extended) and reset > 0 then
				list[#list + 1] = {
					name = name,
					instanceID = ns.Number(instanceID, 0),
					resetAt = now + reset,
					difficulty = ns.Number(difficulty, 0),
					difficultyName = PlainString(difficultyName),
					isRaid = not ns.Secret(isRaid) and isRaid == true,
					maxPlayers = ns.Number(maxPlayers, 0),
					encountersTotal = ns.Number(encountersTotal, 0),
					encountersCompleted = ns.Number(encountersCompleted, 0),
					extended = extended,
					worldBoss = false,
				}
			end
		end
	end
	if type(GetNumSavedWorldBosses) == "function" and type(GetSavedWorldBossInfo) == "function" then
		local count = ns.Number(GetNumSavedWorldBosses(), 0)
		for i = 1, count do
			local name, instanceID, reset = GetSavedWorldBossInfo(i)
			name = PlainString(name)
			reset = ns.Number(reset, 0)
			if name and reset > 0 then
				list[#list + 1] = {
					name = name,
					instanceID = ns.Number(instanceID, 0),
					resetAt = now + reset,
					isRaid = true,
					worldBoss = true,
				}
			end
		end
	end
	if fromEvent or #list > 0 then
		entry.lockouts = list
		entry.updated = now
		P.tooltipDirty = true
	end
end

local function RequestLockouts()
	if type(RequestRaidInfo) == "function" then
		RequestRaidInfo()
	end
end

P.DAY_SECONDS = DAY_SECONDS
P.Now = Now
P.CharacterInfo = CharacterInfo
P.QueueCooldownScan = QueueCooldownScan
P.OnSpellCastSucceeded = OnSpellCastSucceeded
P.RequestLockouts = RequestLockouts
