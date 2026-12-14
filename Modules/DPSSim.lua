-- Expected steady-state melee autoattack DPS. Sample only when asked, outside combat.
local _, ns = ...
local L = ns.L

local Sim = ns:NewModule("DPSSim", {
	title = L.DPSSIM_TITLE,
	order = 5.55,
	defaults = { enabled = true },
	charDefaults = { armor = 30, context = "auto" },
})

-- SpellItemEnchantment and SpellEffect (Forever build 1.60.1.70938).
-- Enchant IDs are distinct from the cast spell IDs and survive a reload.
local imbues = {}
local function AddImbues(kind, ids, spells)
	for rank, id in ipairs(ids) do
		imbues[id] = { kind = kind, spellID = spells[rank], rank = rank }
	end
end

AddImbues("rock", { 29, 6, 1, 503, 1663, 683, 1664 }, { 8017, 8018, 8019, 10399, 16314, 16315, 16316 })
AddImbues("fire", { 5, 4, 3, 523, 1665, 1666 }, { 8024, 8027, 8030, 16339, 16341, 16342 })
AddImbues("frost", { 2, 12, 524, 1667, 1668 }, { 8033, 8038, 10456, 16355, 16356 })
AddImbues("wind", { 283, 284, 525, 1669 }, { 8232, 8235, 10486, 16362 })
imbues[7566], imbues[7568], imbues[7569] = imbues[1668], imbues[1664], imbues[1669]
ns.WeaponImbues = imbues -- enchant ID -> { kind, spellID }; also read by the active-buff greying

local FROST_PPM = 9 -- approximation: the server's enchant proc frequency is not exposed
local WIND_COOLDOWN = 1.5 -- SpellAuraOptions.ProcCategoryRecovery for 439431
local FIRE_COEFFICIENT, FROST_COEFFICIENT = 0.10, 0.10
local ARMOR_PRESETS = { [0] = 15, [15] = 30, [30] = 45, [45] = 0 }
local CONTEXT_PRESETS = { auto = "solo", solo = "group", group = "auto" }
local ELEMENTAL_WEAPONS = 16266
local MODEL = 1
local BASE_HEIGHT = 303
local ADVISOR_TOP = -302
local ADVISOR_ROW_HEIGHT = 19
local MAX_ADVISOR_ROWS = 22

local window, current, status

local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function SortedKey(values)
	table.sort(values)
	return table.concat(values, ";")
end

local function EquipmentKey()
	local parts = {}
	for slot = 1, INVSLOT_RANGED do
		local id = GetInventoryItemID("player", slot)
		if ns.Secret(id) then return end
		if id then
			local link = PlainString(GetInventoryItemLink("player", slot))
			local item = link and link:match("|H(item:[^|]+)|h")
			if not item then return end
			parts[#parts + 1] = slot .. ":" .. item
		end
	end
	return table.concat(parts, ";")
end

local function BuffKey()
	if ns.AurasAreSecret() or not (C_UnitAuras and type(C_UnitAuras.GetUnitAuras) == "function") then return end
	local ok, auras = pcall(C_UnitAuras.GetUnitAuras, "player", "HELPFUL")
	if not ok or type(auras) ~= "table" or ns.Secret(auras) then return end
	local parts = {}
	for _, aura in ipairs(auras) do
		if ns.Secret(aura) then return end
		local id, stacks = ns.Number(aura.spellId), ns.Number(aura.applications)
		if not id or not stacks then return end
		parts[#parts + 1] = ("%d:%d"):format(id, stacks)
	end
	return SortedKey(parts)
end

local function ElementalWeaponsRank()
	local configID = ns.Number(C_ClassTalents.GetActiveConfigID())
	local config = configID and C_Traits.GetConfigInfo(configID)
	for _, treeID in ipairs(config and config.treeIDs or {}) do
		for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
			local node = C_Traits.GetNodeInfo(configID, nodeID)
			local active = node and node.activeEntry
			local rank = node and ns.Number(node.activeRank, 0) or 0
			if active and rank > 0 then
				local entry = C_Traits.GetEntryInfo(configID, active.entryID)
				local definition = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
				if definition and definition.spellID == ELEMENTAL_WEAPONS then
					return math.min(3, rank)
				end
			end
		end
	end
	return 0
end

local WIND_TALENT_BONUS = { 0.13, 0.27, 0.40 }

-- Current rank/level values come from the client spell text. The damage range,
-- Frostbrand's damage and Windfury's chance / attacks / AP are its first numbers.
local function ImbueValues(spellID)
	local description = PlainString(C_Spell.GetSpellDescription(spellID))
	local values = {}
	if description and not description:find("$", 1, true) then
		for value in description:gmatch("%d+") do
			values[#values + 1] = tonumber(value)
			if #values == 3 then break end
		end
	end
	return unpack(values)
end

local function ProcDPS(imbue, damage, interval, damageMultiplier, crit)
	if imbue.kind == "rock" then
		return 0, 0 -- attack power is already reflected in UnitDamage
	end
	local haste = ns.Number(GetMeleeHaste())
	if not haste or haste <= -100 then return end
	local baseSpeed = interval * (1 + haste / 100)
	local rank = ElementalWeaponsRank()
	local first, second, third = ImbueValues(imbue.spellID)
	if imbue.kind == "wind" then
		if not third or first > 100 or second < 1 or second > 5 then return end
		local chance = first / 100
		-- A proc skips the regular swings that would arrive during its cooldown.
		local skipped = math.max(0, math.ceil(WIND_COOLDOWN / interval - 1e-6) - 1)
		local activations = chance / ((1 + chance * skipped) * interval)
		local extraAP = third * (1 + (WIND_TALENT_BONUS[rank] or 0))
		local perAttack = damage + extraAP / 14 * baseSpeed * damageMultiplier
		return activations * second * perAttack * (1 + crit), 0
	end
	local school = imbue.kind == "fire" and 3 or 5
	local spellPower = ns.Number(GetSpellBonusDamage(school))
	local spellCrit = ns.Number(GetSpellCritChance(school))
	if not first or not spellPower or not spellCrit then return end
	local perHit, chance
	if imbue.kind == "fire" then
		if not second or second < first then return end
		-- The upper tooltip endpoint uses a 4.0 s weapon. Scale by unhasted weapon speed.
		perHit, chance = second * baseSpeed / 4 + FIRE_COEFFICIENT * spellPower, 1
	else
		perHit = first + FROST_COEFFICIENT * spellPower
		chance = math.min(1, FROST_PPM * baseSpeed / 60)
	end
	local bonus = math.max(0, perHit) * (1 + 0.05 * rank) * (1 + math.min(100, math.max(0, spellCrit)) / 200)
	return 0, bonus * chance / interval
end

-- Extra damage one main-hand hit brings through imbue `id` with a weapon of this speed and DPS:
-- Windfury's expected extra attacks or Flametongue's fire. Nil for other imbues or unreadable values.
-- Read by the item rating for the hits of Stormstrike.
function ns.ImbueHitDamage(id, speed, weaponDPS, attackPower)
	local imbue = imbues[id]
	if not imbue or (imbue.kind ~= "wind" and imbue.kind ~= "fire") then return end
	local rank = ElementalWeaponsRank()
	local first, second, third = ImbueValues(imbue.spellID)
	if imbue.kind == "wind" then
		if not third or first > 100 or second < 1 or second > 5 then return end
		local extraAP = third * (1 + (WIND_TALENT_BONUS[rank] or 0))
		return first / 100 * second * (weaponDPS + (attackPower + extraAP) / 14) * speed
	end
	if not first or not second or second < first then return end
	local spellPower = ns.Number(GetSpellBonusDamage(3)) or 0
	return (second * speed / 4 + FIRE_COEFFICIENT * spellPower) * (1 + 0.05 * rank)
end

local function ReadEnchants(slot, isMain, snapshot, other)
	local list = C_Item.GetWeaponEnchantInfo(slot)
	if type(list) ~= "table" or ns.Secret(list) then return false end
	local isOff = slot == (Enum and Enum.WeaponSlot and Enum.WeaponSlot.OffHand)
	local poisons, stones, oils = ns.WeaponPoisons, ns.WeaponStones, ns.WeaponOils
	for _, enchant in pairs(list) do
		if ns.Secret(enchant) or ns.Secret(enchant.hasEnchant) then return false end
		if enchant.hasEnchant then
			local id = ns.Number(enchant.enchantID)
			if not id then return false end
			if isMain and imbues[id] and not snapshot.imbue then
				snapshot.imbue = id
			elseif poisons and poisons[id] and (isMain or isOff) then
				if isMain then snapshot.mhPoison = id else snapshot.ohPoison = id end
			elseif stones and stones[id] and (isMain or isOff) then
				if isMain then snapshot.mhStone = id else snapshot.ohStone = id end
			elseif isMain and oils and oils[id] then
				snapshot.mhOil = id
			else
				other[#other + 1] = ("%d:%d"):format(slot, id)
			end
		end
	end
	return true
end

local function ActiveStanceOrForm()
	local _, class = UnitClass("player")
	if class ~= "WARRIOR" and class ~= "DRUID" then return nil end
	if type(GetNumShapeshiftForms) == "function" and type(GetShapeshiftFormInfo) == "function" then
		for index = 1, ns.Number(GetNumShapeshiftForms(), 0) do
			local _, active, _, spellID = GetShapeshiftFormInfo(index)
			if not ns.Secret(active) and active then
				return ns.Number(spellID)
			end
		end
	end
end

local HUNTER_HAWK_IDS = { [13165] = true, [14318] = true, [14319] = true, [14320] = true, [14321] = true, [14322] = true, [25296] = true }
local HUNTER_BEAST_IDS = { [13161] = true, [1299445] = true, [1299446] = true, [1299447] = true }
local RANGED_SUBCLASSES = { [2] = true, [3] = true, [18] = true }

local function ActiveHunterAspect()
	if select(2, UnitClass("player")) ~= "HUNTER" then return nil end
	if C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret() then return nil end
	if not (C_UnitAuras and type(C_UnitAuras.GetUnitAuras) == "function") then return nil end
	local ok, auras = pcall(C_UnitAuras.GetUnitAuras, "player", "HELPFUL")
	if not ok or type(auras) ~= "table" or ns.Secret(auras) then return nil end
	for _, aura in ipairs(auras) do
		if type(aura) == "table" and not ns.Secret(aura) then
			local id = ns.Number(aura.spellId)
			if id and (HUNTER_HAWK_IDS[id] or HUNTER_BEAST_IDS[id] or id == 13163 or id == 20043 or id == 20190) then
				return id
			end
		end
	end
end

local function SimulateHunterRanged(aspectID)
	local rangedID = INVSLOT_RANGED and ns.Number(GetInventoryItemID("player", INVSLOT_RANGED))
	if not rangedID or type(UnitRangedDamage) ~= "function" then return nil end
	local _, _, _, _, _, itemClass, subClass = C_Item.GetItemInfoInstant(rangedID)
	if ns.Secret(itemClass) or ns.Secret(subClass) or itemClass ~= Enum.ItemClass.Weapon or not RANGED_SUBCLASSES[subClass] then
		return nil
	end
	local speed, low, high = UnitRangedDamage("player")
	local crit
	if type(GetRangedCritChance) == "function" then
		crit = ns.Number(GetRangedCritChance())
	else
		crit = ns.Number(GetCritChance())
	end
	speed, low, high = ns.Number(speed), ns.Number(low), ns.Number(high)
	if not speed or speed <= 0 or not low or not high or not crit then return nil end
	crit = math.min(100, math.max(0, crit)) / 100
	local white = ((low + high) / 2) / speed
	local phys = white * (1 + crit)
	local procPhys = 0
	if aspectID and HUNTER_HAWK_IDS[aspectID] and ns.BuffAdvisor and ns.BuffAdvisor.DeadlyAspectsHasteBonus then
		local talents = ns.BuffAdvisor.Helpers and ns.BuffAdvisor.Helpers.ReadTalentRanks() or {}
		procPhys = phys * ns.BuffAdvisor.DeadlyAspectsHasteBonus(speed, talents)
	end
	local snapshot = {
		model = MODEL, physical = phys, procPhysical = procPhys, procMagic = 0, ranged = true,
		equipment = EquipmentKey(), buffs = BuffKey(), level = ns.Number(UnitLevel("player")),
		weapon = PlainString(C_Item.GetItemNameByID(rangedID)) or ("#%d"):format(rangedID),
		stance = aspectID,
	}
	local other = {}
	if not ReadEnchants(Enum.WeaponSlot.Ranged, false, snapshot, other) then return nil, L.DPSSIM_UNAVAILABLE end
	snapshot.other = SortedKey(other)
	return snapshot
end

local function Simulate()
	if InCombatLockdown() then return nil, L.DPSSIM_COMBAT end
	local _, playerClass = UnitClass("player")
	local aspectID = playerClass == "HUNTER" and ActiveHunterAspect() or nil
	if playerClass == "HUNTER" and not (aspectID and HUNTER_BEAST_IDS[aspectID]) then
		local rSnap, rErr = SimulateHunterRanged(aspectID)
		if rSnap or rErr then return rSnap, rErr end
	end
	local item = ns.Number(GetInventoryItemID("player", INVSLOT_MAINHAND))
	if not item then return nil, L.DPSSIM_WEAPON_REQUIRED end
	local _, _, _, equipLoc, _, class, subclass = C_Item.GetItemInfoInstant(item)
	if ns.Secret(class) or ns.Secret(subclass) or ns.Secret(equipLoc) or not class then return nil, L.DPSSIM_UNAVAILABLE end
	if class ~= Enum.ItemClass.Weapon or subclass == Enum.ItemWeaponSubclass.Fishingpole
		or equipLoc == "INVTYPE_RANGED" or equipLoc == "INVTYPE_RANGEDRIGHT" or equipLoc == "INVTYPE_THROWN" then
		return nil, L.DPSSIM_WEAPON_REQUIRED
	end

	local low, high, offLow, offHigh, _, _, multiplier = UnitDamage("player")
	local speed, offSpeed = UnitAttackSpeed("player")
	local crit = ns.Number(GetCritChance())
	low, high, speed, multiplier = ns.Number(low), ns.Number(high), ns.Number(speed), ns.Number(multiplier)
	if not low or not high or not speed or speed <= 0 or not crit or not multiplier or multiplier <= 0
		or ns.Secret(offSpeed) then
		return nil, L.DPSSIM_UNAVAILABLE
	end
	crit = math.min(100, math.max(0, crit)) / 100
	local damage = (low + high) / 2
	local white = damage / speed
	if offSpeed and offSpeed > 0 then
		offLow, offHigh = ns.Number(offLow), ns.Number(offHigh)
		if not offLow or not offHigh then return nil, L.DPSSIM_UNAVAILABLE end
		white = white + (offLow + offHigh) / (2 * offSpeed)
	end
	local phys = white * (1 + crit)
	local procPhys = 0
	if aspectID and HUNTER_BEAST_IDS[aspectID] and ns.BuffAdvisor and ns.BuffAdvisor.DeadlyAspectsHasteBonus then
		local talents = ns.BuffAdvisor.Helpers and ns.BuffAdvisor.Helpers.ReadTalentRanks() or {}
		procPhys = phys * ns.BuffAdvisor.DeadlyAspectsHasteBonus(speed, talents)
	end
	local snapshot = {
		model = MODEL, physical = phys, procPhysical = procPhys, procMagic = 0,
		equipment = EquipmentKey(), buffs = BuffKey(), level = ns.Number(UnitLevel("player")),
		weapon = PlainString(C_Item.GetItemNameByID(item)) or ("#%d"):format(item),
		stance = aspectID or ActiveStanceOrForm(),
	}
	local other = {}
	local ranged = GetInventoryItemID("player", INVSLOT_RANGED)
	if not ReadEnchants(Enum.WeaponSlot.MainHand, true, snapshot, other)
		or (offSpeed and offSpeed > 0 and not ReadEnchants(Enum.WeaponSlot.OffHand, false, snapshot, other))
		or ns.Secret(ranged) or (ranged and not ReadEnchants(Enum.WeaponSlot.Ranged, false, snapshot, other)) then
		return nil, L.DPSSIM_UNAVAILABLE
	end
	snapshot.other = SortedKey(other)
	if snapshot.imbue then
		snapshot.procPhysical, snapshot.procMagic = ProcDPS(imbues[snapshot.imbue], damage, speed, multiplier, crit)
		if not snapshot.procPhysical then return nil, L.DPSSIM_SPELL_UNAVAILABLE end
	elseif (snapshot.mhPoison or snapshot.ohPoison) and ns.BuffAdvisor and ns.BuffAdvisor.PoisonProcDPS then
		local apBase, apPos, apNeg = UnitAttackPower("player")
		local ap = math.max(0, ns.Number(apBase, 0) + ns.Number(apPos, 0) + ns.Number(apNeg, 0))
		local natureCrit = math.min(100, math.max(0, ns.Number(GetSpellCritChance(4), 5))) / 100
		local talents = ns.BuffAdvisor.Helpers and ns.BuffAdvisor.Helpers.ReadTalentRanks() or {}
		local mode = CONTEXT_PRESETS[Sim.cdb.context] and Sim.cdb.context or "auto"
		if mode == "auto" then
			local ok, inGroup = pcall(IsInGroup)
			mode = (ok and not ns.Secret(inGroup) and inGroup) and "group" or "solo"
		end
		local poisons = ns.WeaponPoisons or {}
		snapshot.procMagic = ns.BuffAdvisor.PoisonProcDPS(
			poisons[snapshot.mhPoison], poisons[snapshot.ohPoison],
			speed, offSpeed, ap, natureCrit, talents, mode, false
		)
	end
	return snapshot
end

local function Numbers(s, armor)
	local factor = 1 - armor / 100
	local proc = s.procPhysical * factor + s.procMagic
	return s.physical * factor + proc, proc
end

local function Baseline()
	local saved = Sim.cdb.baseline
	if type(saved) == "table" and saved.model == MODEL then return saved end
end

local function EnchantName(entry)
	if not entry then return nil end
	local name = entry.itemID and C_Item and C_Item.GetItemNameByID and PlainString(C_Item.GetItemNameByID(entry.itemID))
	if not name and entry.castSpellID then
		name = PlainString(C_Spell.GetSpellName(entry.castSpellID))
	end
	return name or (entry.kind and L["BUFFADV_STONE_" .. entry.kind])
		or (entry.kind and L["BUFFADV_OIL_" .. entry.kind])
		or (entry.kind and L["BUFFS_POISON_" .. entry.kind])
end

local function SetupLabel(snapshot)
	local imbue = imbues[snapshot.imbue]
	local text = snapshot.ranged and L.DPSSIM_RANGED_AUTO or L.DPSSIM_NO_IMBUE
	if imbue then
		local name = PlainString(C_Spell.GetSpellName(imbue.spellID)) or L.DPSSIM_UNKNOWN_IMBUE
		text = L.DPSSIM_IMBUE_RANK:format(name, imbue.rank)
		if imbue.kind == "frost" then text = text .. " " .. L.DPSSIM_FROST_APPROX end
	elseif snapshot.mhPoison or snapshot.ohPoison then
		local poisons = ns.WeaponPoisons or {}
		local mh = EnchantName(poisons[snapshot.mhPoison])
		local oh = EnchantName(poisons[snapshot.ohPoison])
		text = (mh and oh) and (mh .. " / " .. oh) or (mh or oh or L.DPSSIM_UNKNOWN_IMBUE)
	elseif snapshot.mhStone or snapshot.ohStone then
		local stones = ns.WeaponStones or {}
		local mh = EnchantName(stones[snapshot.mhStone])
		local oh = EnchantName(stones[snapshot.ohStone])
		text = (mh and oh and mh ~= oh) and (mh .. " / " .. oh) or (mh or oh or L.DPSSIM_UNKNOWN_IMBUE)
	elseif snapshot.mhOil then
		local oils = ns.WeaponOils or {}
		text = EnchantName(oils[snapshot.mhOil]) or L.DPSSIM_UNKNOWN_IMBUE
	end
	if snapshot.stance then
		local stanceName = PlainString(C_Spell.GetSpellName(snapshot.stance))
		if stanceName then text = text .. " · " .. stanceName end
	end
	if snapshot.other ~= "" then text = text .. " · " .. L.DPSSIM_OTHER_ENCHANT end
	return snapshot.weapon .. " · " .. text
end

local function ContextLabel(mode, resolved)
	if mode == "solo" then return L.BUFFADV_CONTEXT_SOLO end
	if mode == "group" then return L.BUFFADV_CONTEXT_GROUP end
	return L.BUFFADV_CONTEXT_AUTO:format(resolved == "group" and L.BUFFADV_MODE_GROUP or L.BUFFADV_MODE_SOLO)
end

local function AdvisorRow(frame, index)
	local row = frame.advisorRows[index]
	if row then return row end
	row = CreateFrame("Frame", nil, frame)
	row:SetHeight(ADVISOR_ROW_HEIGHT)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(15, 15)
	row.icon:SetPoint("LEFT", 0, 0)
	row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
	row.name:SetJustifyH("LEFT")
	row.value = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	row.value:SetPoint("RIGHT", 0, 0)
	row.value:SetJustifyH("RIGHT")
	row.name:SetPoint("RIGHT", row.value, "LEFT", -8, 0)
	frame.advisorRows[index] = row
	return row
end

local function RefreshAdvisor()
	if not (window and window.advisorTitle) then return end
	local advisor = ns.BuffAdvisor
	local mode = CONTEXT_PRESETS[Sim.cdb.context] and Sim.cdb.context or "auto"
	local result, err
	if advisor then result, err = advisor.Evaluate(Sim.cdb.armor, mode, true) end
	local resolved = result and result.context or (mode == "group" and "group" or "solo")
	window.context:SetText(ContextLabel(mode, resolved))

	for _, row in ipairs(window.advisorRows) do
		row:Hide()
	end
	if not result or #result.groups == 0 then
		window.advisorTitle:SetText(L.BUFFADV_SECTION_TITLE)
		window.advisorNote:SetText(err == "combat" and L.DPSSIM_COMBAT or L.BUFFADV_UNSUPPORTED)
		window.advisorNote:Show()
		window:SetHeight(BASE_HEIGHT + 58)
		return
	end
	local specLabel = result.specName and (" · " .. result.specName) or ""
	window.advisorTitle:SetText(L.BUFFADV_SECTION_TITLE .. specLabel)
	window.advisorNote:Hide()
	local rowIndex, y = 0, ADVISOR_TOP - 32
	for _, group in ipairs(result.groups) do
		if rowIndex >= MAX_ADVISOR_ROWS then break end
		rowIndex = rowIndex + 1
		local header = AdvisorRow(window, rowIndex)
		header:ClearAllPoints()
		header:SetPoint("TOPLEFT", 16, y)
		header:SetPoint("RIGHT", -16, 0)
		header.icon:Hide()
		header.name:ClearAllPoints()
		header.name:SetPoint("LEFT", 0, 0)
		header.name:SetPoint("RIGHT", 0, 0)
		header.name:SetText(group.title)
		header.name:SetTextColor(1, 0.82, 0.25)
		header.value:SetText("")
		header:Show()
		y = y - ADVISOR_ROW_HEIGHT
		for rank, entry in ipairs(group.entries) do
			if rowIndex >= MAX_ADVISOR_ROWS then break end
			rowIndex = rowIndex + 1
			local row = AdvisorRow(window, rowIndex)
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 20, y)
			row:SetPoint("RIGHT", -16, 0)
			row.icon:SetShown(entry.icon ~= nil)
			if entry.icon then row.icon:SetTexture(entry.icon) end
			row.name:ClearAllPoints()
			row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
			row.name:SetPoint("RIGHT", row.value, "LEFT", -8, 0)
			local activeTag = entry.active and (" " .. L.BUFFADV_ACTIVE_TAG) or ""
			row.name:SetText(("%d. %s%s"):format(rank, entry.name, activeTag))
			if rank == 1 then
				row.name:SetTextColor(0.45, 0.95, 0.55)
				row.value:SetTextColor(0.45, 0.95, 0.55)
			else
				row.name:SetTextColor(0.86, 0.86, 0.86)
				row.value:SetTextColor(0.75, 0.78, 0.84)
			end
			row.value:SetText(entry.metric or "")
			row:Show()
			y = y - ADVISOR_ROW_HEIGHT
		end
		y = y - 4
	end
	window:SetHeight(math.min(640, math.max(BASE_HEIGHT + 58, -y + 14)))
end

local function Refresh()
	local armor, baseline = Sim.cdb.armor, Baseline()
	window.armor:SetText(L.DPSSIM_ARMOR:format(armor))
	window.save:SetEnabled(current ~= nil)
	window.clear:SetEnabled(baseline ~= nil)
	local total, proc, reference
	if current then total, proc = Numbers(current, armor) end
	if baseline then reference = Numbers(baseline, armor) end
	local title = total and L.DPSSIM_RESULT:format(total, proc) or L.DPSSIM_CURRENT
	window.current:SetText(title)
	window.currentSetup:SetText(current and SetupLabel(current) or status)
	window.baseline:SetText(reference and L.DPSSIM_BASELINE:format(reference) or L.DPSSIM_NO_BASELINE)
	window.baselineSetup:SetText(baseline and SetupLabel(baseline) or "")
	local delta, note
	if current and baseline then
		if current.other ~= baseline.other then
			note = L.DPSSIM_UNSUPPORTED_CHANGED
		else
			local diff = total - reference
			if math.abs(diff) < 0.005 then diff = 0 end
			delta = (reference > 0 and L.DPSSIM_DELTA_PCT or L.DPSSIM_DELTA):format(diff, reference > 0 and diff / reference * 100 or 0)
			if not current.equipment or not current.buffs or not baseline.equipment or not baseline.buffs then
				note = L.DPSSIM_CONTEXT_UNKNOWN
			elseif current.equipment ~= baseline.equipment or current.buffs ~= baseline.buffs or current.level ~= baseline.level then
				note = L.DPSSIM_CONTEXT_CHANGED
			end
			window.delta:SetTextColor(diff < 0 and 1 or 0.55, diff < 0 and 0.52 or 0.95, 0.55)
		end
	end
	window.delta:SetText(delta or "")
	window.note:SetText(note or "")
	RefreshAdvisor()
end

local function UpdateSample()
	current, status = Simulate()
	Refresh()
end

local LIVE_EVENTS = {
	"PLAYER_EQUIPMENT_CHANGED", "SPELLS_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED",
	"PLAYER_SPECIALIZATION_CHANGED", "TRAIT_CONFIG_UPDATED", "TRAIT_TREE_CURRENCY_INFO_UPDATED",
	"SPELL_POWER_CHANGED", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED",
	"UPDATE_SHAPESHIFT_FORM", "BAG_UPDATE_DELAYED",
}
local LIVE_UNIT_EVENTS = { "UNIT_INVENTORY_CHANGED", "UNIT_AURA", "UNIT_STATS", "UNIT_ATTACK_POWER", "UNIT_RANGED_ATTACK_POWER" }
local livePending = false

local function QueueLiveRefresh()
	if livePending or not (window and window:IsShown()) or InCombatLockdown() then
		return
	end
	livePending = true
	ns.After("DPSSim: live refresh", 0.08, function()
		livePending = false
		if window and window:IsShown() and not InCombatLockdown() then
			if ns.BuffAdvisor then ns.BuffAdvisor.Invalidate() end
			UpdateSample()
		end
	end)
end

local function SetLiveWatch(frame, active)
	if active then
		for _, event in ipairs(LIVE_EVENTS) do
			if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then
				frame:RegisterEvent(event)
			end
		end
		for _, event in ipairs(LIVE_UNIT_EVENTS) do
			if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then
				frame:RegisterUnitEvent(event, "player")
			end
		end
	else
		frame:UnregisterAllEvents()
	end
end

local function MakeLabel(frame, font, y)
	local label = frame:CreateFontString(nil, "ARTWORK", font)
	label:SetPoint("TOPLEFT", 16, y)
	label:SetPoint("RIGHT", -16, 0)
	label:SetJustifyH("LEFT")
	return label
end

local function MakeButton(frame, text, width, x, y, fn)
	local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	button:SetSize(width, 24)
	button:SetPoint("TOPLEFT", x, y)
	button:SetText(text)
	button:SetScript("OnClick", ns.Measured("DPSSim: " .. text, fn))
	return button
end

local function CreateWindow()
	local frame = ns.CreatePanel("ForeverPlusDPSSimWindow", { close = true })
	frame:SetPoint("CENTER")
	frame:SetSize(532, 303)
	frame.Title:SetText(L.DPSSIM_TITLE)
	MakeLabel(frame, "GameFontHighlightSmall", -32):SetText(L.DPSSIM_INSTRUCTIONS)
	frame.run = MakeButton(frame, L.DPSSIM_RUN, 120, 16, -67, UpdateSample)
	frame.save = MakeButton(frame, L.DPSSIM_SAVE, 150, 144, -67, function()
		if current then
			Sim.cdb.baseline = current
			Refresh()
		end
	end)
	frame.clear = MakeButton(frame, L.DPSSIM_CLEAR, 150, 302, -67, function()
		Sim.cdb.baseline = nil
		Refresh()
	end)
	frame.current = MakeLabel(frame, "GameFontNormal", -104)
	frame.currentSetup = MakeLabel(frame, "GameFontHighlightSmall", -123)
	frame.baseline = MakeLabel(frame, "GameFontNormal", -151)
	frame.baselineSetup = MakeLabel(frame, "GameFontHighlightSmall", -170)
	frame.delta = MakeLabel(frame, "GameFontNormalLarge", -198)
	frame.note = MakeLabel(frame, "GameFontHighlightSmall", -218)
	frame.armor = MakeButton(frame, "", 150, 16, -266, function()
		Sim.cdb.armor = ARMOR_PRESETS[Sim.cdb.armor]
		if ns.BuffAdvisor then ns.BuffAdvisor.NotifySettingsChanged("DPSSim") end
		Refresh()
	end)
	local assumptions = MakeLabel(frame, "GameFontHighlightSmall", -251)
	assumptions:ClearAllPoints()
	assumptions:SetPoint("TOPLEFT", 176, -251)
	assumptions:SetPoint("RIGHT", -16, 0)
	assumptions:SetText(L.DPSSIM_ASSUMPTIONS)

	local divider = frame:CreateTexture(nil, "ARTWORK")
	divider:SetColorTexture(1, 0.82, 0, 0.35)
	divider:SetHeight(1)
	divider:SetPoint("TOPLEFT", 16, ADVISOR_TOP + 6)
	divider:SetPoint("TOPRIGHT", -16, ADVISOR_TOP + 6)
	frame.advisorTitle = MakeLabel(frame, "GameFontNormal", ADVISOR_TOP - 4)
	frame.advisorTitle:SetPoint("RIGHT", -224, 0)
	frame.context = MakeButton(frame, "", 166, 322, ADVISOR_TOP - 1, function()
		Sim.cdb.context = CONTEXT_PRESETS[Sim.cdb.context] or "solo"
		if ns.BuffAdvisor then ns.BuffAdvisor.NotifySettingsChanged("DPSSim") end
		Refresh()
	end)
	local refreshBtn = CreateFrame("Button", nil, frame)
	refreshBtn:SetSize(22, 22)
	refreshBtn:SetPoint("LEFT", frame.context, "RIGHT", 6, 0)
	refreshBtn.icon = refreshBtn:CreateTexture(nil, "ARTWORK")
	refreshBtn.icon:SetSize(18, 18)
	refreshBtn.icon:SetPoint("CENTER")
	if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("uitools-icon-refresh") then
		refreshBtn.icon:SetAtlas("uitools-icon-refresh")
	else
		refreshBtn.icon:SetTexture([[Interface\Buttons\UI-RefreshButton]])
	end
	refreshBtn.icon:SetVertexColor(0.82, 0.82, 0.82)
	refreshBtn:SetScript("OnEnter", function(self)
		self.icon:SetVertexColor(1, 1, 1)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(L.BUFFADV_REFRESH)
		GameTooltip:Show()
	end)
	refreshBtn:SetScript("OnLeave", function(self)
		self.icon:SetVertexColor(0.82, 0.82, 0.82)
		GameTooltip_Hide()
	end)
	refreshBtn:SetScript("OnClick", ns.Measured("DPSSim: refresh advisor", function()
		if ns.BuffAdvisor then ns.BuffAdvisor.Invalidate() end
		UpdateSample()
	end))
	frame.refresh = refreshBtn
	frame.advisorNote = MakeLabel(frame, "GameFontHighlightSmall", ADVISOR_TOP - 34)
	frame.advisorRows = {}
	frame:SetScript("OnEvent", ns.Measured("DPSSim: live event", QueueLiveRefresh))
	frame:HookScript("OnShow", ns.Measured("DPSSim: live watch on", function(self)
		SetLiveWatch(self, true)
	end))
	frame:HookScript("OnHide", ns.Measured("DPSSim: live watch off", function(self)
		SetLiveWatch(self, false)
	end))
	if ns.BuffAdvisor and ns.BuffAdvisor.OnSettingsChanged then
		ns.BuffAdvisor.OnSettingsChanged(function(source)
			if source ~= "DPSSim" then
				QueueLiveRefresh()
			end
		end)
	end
	return frame
end

Sim.Open = ns.Measured("DPSSim: Open", function()
	if not Sim.db.enabled then
		ns.PrintAlways(L.DPSSIM_DISABLED)
		return
	end
	window = window or CreateWindow()
	if not ARMOR_PRESETS[Sim.cdb.armor] then Sim.cdb.armor = 30 end
	if not CONTEXT_PRESETS[Sim.cdb.context] then Sim.cdb.context = "auto" end
	UpdateSample()
	window:Show()
end)

function Sim:OnOptionChanged()
	if window and not self.db.enabled then window:Hide() end
end

Sim.options = {
	{ key = "enabled", type = "toggle", name = L.DPSSIM_TITLE, desc = L.DPSSIM_OPTION },
	{ type = "button", name = L.DPSSIM_TITLE, text = L.DPSSIM_OPEN, func = Sim.Open },
}
