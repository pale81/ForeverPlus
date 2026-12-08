-- Tooltip: with Shift held, a buff or debuff tooltip names who cast it.
local _, ns = ...
local P, L = ns.TooltipPrivate, ns.L
local Tooltip = ns:GetModule("Tooltip")
local IsSecretData, Secret = P.IsSecretData, ns.Secret

-- C_TooltipInfo getters of aura tooltips and the C_UnitAuras call for the same aura.
local BY_INSTANCE = {
	GetUnitAuraByAuraInstanceID = true, GetUnitBuffByAuraInstanceID = true, GetUnitDebuffByAuraInstanceID = true,
}
local BY_INDEX = {
	GetUnitAura = "GetAuraDataByIndex", GetUnitBuff = "GetBuffDataByIndex", GetUnitDebuff = "GetDebuffDataByIndex",
}

-- Getter, unit, index or instance ID and filter of an aura tooltip, if none of them is secret.
local function AuraArgs(info)
	if type(info) ~= "table" or IsSecretData(info) then return end
	local getter, args = info.getterName, info.getterArgs
	if Secret(getter) or not (BY_INSTANCE[getter] or BY_INDEX[getter]) or type(args) ~= "table" or IsSecretData(args) then
		return
	end
	local unit, id, filter = args[1], args[2], args[3]
	if Secret(unit) or Secret(id) or Secret(filter) or type(unit) ~= "string" or type(id) ~= "number" then return end
	return getter, unit, id, filter
end

local function AuraData(getter, unit, id, filter)
	if type(C_UnitAuras) ~= "table" then return end
	local ok, aura
	if BY_INSTANCE[getter] then
		if type(C_UnitAuras.GetAuraDataByAuraInstanceID) ~= "function" then return end
		ok, aura = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID, unit, id)
	else
		local get = C_UnitAuras[BY_INDEX[getter]]
		if type(get) ~= "function" then return end
		ok, aura = pcall(get, unit, id, filter)
	end
	if ok and not IsSecretData(aura) and type(aura) == "table" then return aura end
end

-- The caster's name, class-coloured for players, or nil while it is restricted.
local function SourceName(unit)
	if C_Secrets and C_Secrets.ShouldUnitIdentityBeSecret and C_Secrets.ShouldUnitIdentityBeSecret(unit) then return end
	local name = UnitName(unit)
	if Secret(name) or type(name) ~= "string" or name == "" then return end
	local r, g, b = P.PlayerClassColor(unit)
	if r then
		return ("|cff%02x%02x%02x%s|r"):format(r * 255, g * 255, b * 255, name)
	end
	return name
end

-- Readable aura data behind the tooltip; false while the tooltip shows no aura.
local function TooltipAura(tooltip)
	if not Tooltip.db.auraSource or tooltip:IsForbidden() or not tooltip.GetPrimaryTooltipInfo then return false end
	local getter, unit, id, filter = AuraArgs(tooltip:GetPrimaryTooltipInfo())
	return getter and AuraData(getter, unit, id, filter) or false
end

-- Shift rebuilds the tooltip only when it can show the caster line.
function P.HasAuraSource(tooltip)
	return TooltipAura(tooltip) and true or false
end

function P.IsAuraSourceInfo(info)
	return Tooltip.db.auraSource and AuraArgs(info) ~= nil
end

function P.OnAuraSource(tooltip, tooltipData)
	if not IsShiftKeyDown() or tooltip.IsEmbedded or IsSecretData(tooltipData) or type(tooltipData) ~= "table"
		or not tooltip.GetPrimaryTooltipData then return end
	local primary = tooltip:GetPrimaryTooltipData()
	if IsSecretData(primary) or primary ~= tooltipData then return end
	local aura = TooltipAura(tooltip)
	if not aura then return end
	local source = aura.sourceUnit
	if Secret(source) then return end
	local name = type(source) == "string" and SourceName(source)
	if source and not name then return end -- known caster whose name is restricted right now
	tooltip:AddLine(L.TOOLTIP_AURA_SOURCE_LINE:format(name or L.TOOLTIP_AURA_SOURCE_UNKNOWN), 0.8, 0.8, 0.8)
end
