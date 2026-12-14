local _, ns = ...
local P, L = ns.TooltipPrivate, ns.L
local Tooltip = ns:GetModule("Tooltip")
local data = ns.WeaponBuffData
local IsSecretData = P.IsSecretData
local AURA_GETTERS = {
	GetUnitAura = true, GetUnitBuff = true, GetUnitAuraByAuraInstanceID = true, GetUnitBuffByAuraInstanceID = true,
}

local function IsPrimary(tooltip, tooltipData)
	if not Tooltip.db.weaponBuffDPS or tooltip:IsForbidden() or tooltip.IsEmbedded or InCombatLockdown()
		or type(tooltipData) ~= "table" or IsSecretData(tooltipData) or not tooltip.GetPrimaryTooltipData then return false end
	local primary = tooltip:GetPrimaryTooltipData()
	return not IsSecretData(primary) and tooltipData == primary
end

local function PlayerTooltipArgs(info)
	if type(info) ~= "table" or IsSecretData(info) or ns.Secret(info.getterName) then return end
	local args = info.getterArgs
	if type(args) ~= "table" or IsSecretData(args) or ns.Secret(args[1]) or args[1] ~= "player" then return end
	return args, info.getterName
end

function P.WeaponBuffAuraArgs(info)
	if InCombatLockdown() or (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()) then return end
	local args, getter = PlayerTooltipArgs(info)
	if not args or not AURA_GETTERS[getter] then return end
	local filter = args[3]
	if ns.Secret(filter) or (filter and (type(filter) ~= "string" or not filter:find("HELPFUL", 1, true))) then return end
	return args, getter
end

local function AddLine(tooltip, value, name)
	if value then
		tooltip:AddLine(name and L.TOOLTIP_WEAPON_BUFF_NAMED:format(name, value) or value, 0.8, 0.8, 0.8)
	end
end

local function RateText(value, format)
	return value and value >= 0.05 and format:format(value) or nil
end

local function HandSpeed(slot)
	local id = ns.Number(GetInventoryItemID("player", slot))
	if not id then return nil end
	local _, _, _, location, _, class, subclass = C_Item.GetItemInfoInstant(id)
	if ns.Secret(class) or ns.Secret(subclass) or ns.Secret(location) or class ~= Enum.ItemClass.Weapon
		or subclass == Enum.ItemWeaponSubclass.Fishingpole or location == "INVTYPE_RANGED"
		or location == "INVTYPE_RANGEDRIGHT" or location == "INVTYPE_THROWN" then return nil end
	local main, off = UnitAttackSpeed("player")
	local speed
	if slot == INVSLOT_MAINHAND then speed = ns.Number(main) else speed = ns.Number(off) end
	return speed and speed > 0 and speed or nil
end

local function WeaponProcDPS(speed, chance, cooldown, damage, crit)
	-- Once a proc fires, skip the regular autoattacks that would fall during its cooldown.
	local skipped = math.max(0, math.ceil(cooldown / speed - 1e-6) - 1)
	return damage * (1 + crit / 200) * chance / ((1 + chance * skipped) * speed)
end

local function MeleeAP()
	local base, positive, negative = UnitAttackPower("player")
	base, positive, negative = ns.Number(base), ns.Number(positive), ns.Number(negative)
	return base and positive and negative and math.max(0, base + positive + negative) or nil
end

local function OilDPS(effect, speed)
	local isFrost = effect.kind == "frostOil"
	local school = isFrost and 5 or 6
	local power, crit = ns.Number(GetSpellBonusDamage(school)), ns.Number(GetSpellCritChance(school))
	if not power or not crit then return nil end
	local damage = effect.amount + effect.second * power
	return WeaponProcDPS(speed, isFrost and 0.10 or 0.15, isFrost and 0 or 10, damage, crit)
end

local function HandEffect(tooltip, effect, slot, name)
	local speed = HandSpeed(slot)
	if not speed then return end
	local dps
	if effect.kind == "instant" then
		local ap, crit = MeleeAP(), ns.Number(GetSpellCritChance(4))
		if ap and crit then
			dps = WeaponProcDPS(speed, data.instantChance, 0, effect.amount + data.instantAP * ap, crit)
		end
	else
		dps = OilDPS(effect, speed)
	end
	AddLine(tooltip, RateText(dps, L.TOOLTIP_WEAPON_BUFF_DPS_VALUE), name)
end

local function ConsumableEffect(tooltip, effect, slot, name)
	local kind = effect.kind
	if kind == "firestone" then
		AddLine(tooltip, L.TOOLTIP_WEAPON_BUFF_FIRESTONE:format(effect.amount, effect.second), name)
	elseif kind == "spellstone" then
		AddLine(tooltip, L.TOOLTIP_WEAPON_BUFF_SPELLSTONE:format(effect.amount, effect.second), name)
	elseif kind == "deadly" then
		local ap = MeleeAP()
		if ap then
			-- One shared DoT on the target. Show its full-stack rate once, without assuming ramp-up time.
			AddLine(tooltip, RateText((effect.amount / 4 + data.deadlyTickAP * ap) * 5 / 3,
				L.TOOLTIP_WEAPON_BUFF_DEADLY), name)
		end
	elseif slot then
		HandEffect(tooltip, effect, slot, name)
	else
		HandEffect(tooltip, effect, INVSLOT_MAINHAND, L.TOOLTIP_WEAPON_BUFF_MAIN)
		HandEffect(tooltip, effect, INVSLOT_OFFHAND, L.TOOLTIP_WEAPON_BUFF_OFF)
	end
end

local function WindfuryDPS(extraAP)
	local speed = HandSpeed(INVSLOT_MAINHAND)
	if not speed then return nil end
	local low, high, _, _, _, _, multiplier = UnitDamage("player")
	local haste, crit = ns.Number(GetMeleeHaste()), ns.Number(GetCritChance())
	low, high, multiplier = ns.Number(low), ns.Number(high), ns.Number(multiplier)
	if not low or not high or not multiplier or multiplier <= 0 or not crit or not haste or haste <= -100 then return nil end
	local sim = ns:GetModule("DPSSim")
	local armor = ns.Number(sim and sim.cdb and sim.cdb.armor, 30)
	local baseSpeed = speed * (1 + haste / 100)
	local damage = (low + high) / 2 + extraAP / 14 * baseSpeed * multiplier
	return damage * (1 + crit / 100) * (1 - armor / 100) * 0.20 / speed
end

local function SpellEffect(tooltip, spellID, activeAura)
	local windfury = data.windfuryTotem[spellID]
	if windfury then
		AddLine(tooltip, RateText(WindfuryDPS(windfury), L.TOOLTIP_WEAPON_BUFF_DPS_VALUE))
		return
	end
	local advisor = ns.BuffAdvisor
	if not advisor then return end
	local dps, hps = advisor.SealThroughput(spellID)
	if not activeAura and not dps and not hps then dps = advisor.MainHandImbueDPS(spellID) end
	AddLine(tooltip, RateText(dps, L.TOOLTIP_WEAPON_BUFF_DPS_VALUE)
		or RateText(hps, L.TOOLTIP_WEAPON_BUFF_HPS_VALUE))
end

function P.OnWeaponBuffSpell(tooltip, tooltipData)
	if not IsPrimary(tooltip, tooltipData) then return end
	local spellID = ns.Number(tooltipData.id)
	if not spellID then return end
	local effect = data.spells[spellID]
	if effect then
		ConsumableEffect(tooltip, effect)
	else
		SpellEffect(tooltip, spellID, false)
	end
end

local function EnchantName(effect)
	local name = C_Item.GetItemNameByID(effect.item)
	return type(name) == "string" and not ns.Secret(name) and name or nil
end

local function ActiveItemEffects(tooltip, slot)
	local advisor = ns.BuffAdvisor
	if slot == INVSLOT_MAINHAND and advisor then
		AddLine(tooltip, RateText(advisor.MainHandImbueDPS(), L.TOOLTIP_WEAPON_BUFF_DPS_VALUE))
	end
	local slots = Enum.WeaponSlot
	if not slots or type(C_Item.GetWeaponEnchantInfo) ~= "function" then return end
	local enchants = C_Item.GetWeaponEnchantInfo(slot == INVSLOT_MAINHAND and slots.MainHand or slots.OffHand)
	if type(enchants) ~= "table" or IsSecretData(enchants) then return end
	local permanent = Enum.ItemEnchantType and Enum.ItemEnchantType.Permanent
	for _, enchant in pairs(enchants) do
		if type(enchant) == "table" and not IsSecretData(enchant) and not ns.Secret(enchant.hasEnchant)
			and enchant.hasEnchant and not ns.Secret(enchant.enchantType)
			and (permanent == nil or enchant.enchantType ~= permanent) then
			local effect = data.enchants[ns.Number(enchant.enchantID)]
			if effect then ConsumableEffect(tooltip, effect, slot, EnchantName(effect)) end
		end
	end
end

function P.OnWeaponBuffItem(tooltip, tooltipData)
	if not IsPrimary(tooltip, tooltipData) then return end
	local effect = data.items[ns.Number(tooltipData.id)]
	if effect then
		ConsumableEffect(tooltip, effect)
		return
	end
	if tooltip ~= GameTooltip then return end
	local owner = tooltip:GetOwner()
	if IsSecretData(owner) or not owner or ns.Secret(owner.auraType) or owner.auraType ~= "TempEnchant" then return end
	local info = tooltip.GetPrimaryTooltipInfo and tooltip:GetPrimaryTooltipInfo()
	local args, getter = PlayerTooltipArgs(info)
	local slot = args and ns.Number(args[2])
	if getter == "GetInventoryItem" and (slot == INVSLOT_MAINHAND or slot == INVSLOT_OFFHAND) then
		ActiveItemEffects(tooltip, slot)
	end
end

function P.OnWeaponBuffAura(tooltip, tooltipData)
	if not IsPrimary(tooltip, tooltipData) then return end
	local info = tooltip.GetPrimaryTooltipInfo and tooltip:GetPrimaryTooltipInfo()
	local args, getter = P.WeaponBuffAuraArgs(info)
	local id = args and ns.Number(args[2])
	if not id or ns.AurasAreSecret() or not C_UnitAuras then return end
	local ok, aura
	if getter == "GetUnitAuraByAuraInstanceID" or getter == "GetUnitBuffByAuraInstanceID" then
		if type(C_UnitAuras.GetAuraDataByAuraInstanceID) == "function" then
			ok, aura = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID, "player", id)
		end
	elseif getter == "GetUnitAura" or getter == "GetUnitBuff" then
		if type(C_UnitAuras.GetAuraDataByIndex) == "function" then
			ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", id, args[3] or "HELPFUL")
		end
	end
	local spellID = ok and type(aura) == "table" and not IsSecretData(aura) and ns.Number(aura.spellId)
	if spellID then SpellEffect(tooltip, spellID, true) end
end
