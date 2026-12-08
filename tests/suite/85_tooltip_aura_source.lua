-- Shift on a buff or debuff tooltip names its caster.
(function()
	local module, private = ns:GetModule("Tooltip"), ns.TooltipPrivate
	local L = ns.L
	local types = Enum.TooltipDataType
	local auras = { [7] = { sourceUnit = "party1" } }
	local data = { type = types.UnitAura, lines = {} }
	local globals = {
		GameTooltip = NewFrame("GameTooltip"),
		IsShiftKeyDown = function() return true end,
		issecretvalue = function(value) return value == "secret" end,
		C_Secrets = { ShouldUnitIdentityBeSecret = function(unit) return unit == "hidden" end },
		UnitName = function(unit) return ({ party1 = "Helaku", boss1 = "Ragnaros", hidden = "Geheim" })[unit] end,
		UnitIsPlayer = function(unit) return unit == "party1" end,
		UnitClass = function() return "Priester", "PRIEST" end,
		C_ClassColor = { GetClassColor = function() return { GetRGB = function() return 1, 1, 1 end } end },
		C_UnitAuras = {
			GetAuraDataByAuraInstanceID = function(unit, id) assert(unit == "target") return auras[id] end,
			GetBuffDataByIndex = function(unit, index, filter)
				assert(unit == "player" and filter == "HELPFUL") return auras[index]
			end,
		},
	}
	local mocks = {
		{ module.db, "auraSource", true },
		{ module.db, "classColors", true },
		{ C_TooltipInfo, "GetUnitBuff", function() return data end },
	}
	for name, value in pairs(globals) do mocks[#mocks + 1] = { _G, name, value } end
	WithMocks(mocks, function()
		local tip = GameTooltip
		local info = { getterName = "GetUnitBuffByAuraInstanceID", getterArgs = { "target", 7 }, tooltipData = data }
		tip.GetPrimaryTooltipInfo = function() return info end
		tip.GetPrimaryTooltipData = function() return data end
		tip.IsEmbedded = false
		local lines = {}
		tip.AddLine = function(_, text) lines[#lines + 1] = text end
		local function Show()
			wipe(lines)
			private.OnAuraSource(tip, data)
			return lines[1]
		end

		assert(Show() == L.TOOLTIP_AURA_SOURCE_LINE:format("|cffffffffHelaku|r"), "player caster in class colour")
		module.db.classColors = false
		assert(Show() == L.TOOLTIP_AURA_SOURCE_LINE:format("Helaku"), "without class colours the plain name")
		auras[7].sourceUnit = "boss1"
		assert(Show() == L.TOOLTIP_AURA_SOURCE_LINE:format("Ragnaros"), "NPC caster")
		auras[7].sourceUnit = nil
		assert(Show() == L.TOOLTIP_AURA_SOURCE_LINE:format(L.TOOLTIP_AURA_SOURCE_UNKNOWN), "aura without caster")
		auras[7].sourceUnit = "hidden"
		assert(Show() == nil, "a restricted caster identity adds nothing")
		auras[7].sourceUnit = "secret"
		assert(Show() == nil, "a secret caster adds nothing")

		auras[2] = { sourceUnit = "boss1" }
		info.getterName, info.getterArgs = "GetUnitBuff", { "player", 2, "HELPFUL" }
		assert(Show() == L.TOOLTIP_AURA_SOURCE_LINE:format("Ragnaros"), "index getters use the matching aura call")
		info.getterArgs = { "player", "secret", "HELPFUL" }
		assert(Show() == nil, "secret getter arguments are not passed on")
		info.getterArgs = { "player", 2, "HELPFUL" }

		IsShiftKeyDown = function() return false end
		assert(Show() == nil, "nothing without Shift")
		IsShiftKeyDown = function() return true end
		module.db.auraSource = false
		assert(Show() == nil, "option off")
		assert(not private.HasAuraSource(tip), "option off: Shift does not rebuild")
		module.db.auraSource = true
		assert(private.HasAuraSource(tip), "Shift rebuilds an aura tooltip with a readable aura")

		-- Shift rebuilds the open aura tooltip when the live getter is readable.
		local refreshed = 0
		tip.RefreshData = function() refreshed = refreshed + 1 end
		tip.infoList = { info }
		local onShift = uv(module.OnLogin, "OnShiftChanged")
		onShift(nil, nil, "LSHIFT")
		assert(refreshed == 1, "Shift rebuilds the aura tooltip")
		auras[2] = nil
		onShift(nil, nil, "LSHIFT")
		assert(refreshed == 1, "a vanished aura is not rebuilt for the caster line")
	end)
	print("Tooltip aura source OK")
end)()
