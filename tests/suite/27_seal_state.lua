-- Visuals: the aura scan compares the seal's expiration with the one the paladin highlights last used;
-- the same seal again redraws nothing.
(function()
	local P = ns.VisualsPrivate
	local vis = ns:GetModule("Visuals")
	local updateAuras = uv(uv(vis.OnOptionChanged, "UpdateAuraWatch"), "UpdateActiveAuras")
	local saved = {
		auras = C_UnitAuras, secrets = C_Secrets, enabled = P.paladinEnabled, names = P.paladinSealNames,
		highlights = P.UpdatePaladinHighlights, active = P.activeAuras, readable = P.auraReadable,
	}
	local auras = { { name = "Seal of Righteousness", auraInstanceID = 31, expirationTime = 500 } }
	C_UnitAuras = { GetUnitAuras = function() return auras end }
	C_Secrets = { ShouldAurasBeSecret = function() return false end }
	P.paladinEnabled, P.paladinSealNames = true, { ["Seal of Righteousness"] = true }
	local redraws = 0
	P.UpdatePaladinHighlights = function() redraws = redraws + 1 end
	updateAuras()
	local first = redraws
	updateAuras()
	assert(redraws == first, "the same seal again does not redraw the paladin highlights")
	auras[1].expirationTime = 530
	updateAuras()
	assert(redraws == first + 1, "a renewed seal redraws them")

	C_UnitAuras, C_Secrets = saved.auras, saved.secrets
	P.paladinEnabled, P.paladinSealNames, P.UpdatePaladinHighlights = saved.enabled, saved.names, saved.highlights
	P.activeAuras, P.auraReadable = saved.active, saved.readable
	print("seal state shared by the paladin and aura parts OK")
end)()
