-- WorldReactionsClimate: cold frost in snowy zones, desert heat & dust,
-- indoors/campfire/water suppression, previews, animation fade and option toggles.
(function()
	local wr = ns:GetModule("WorldReactions")
	local P = ns.WorldReactionsPrivate
	assert(wr and P, "WorldReactions loaded")
	assert(wr.db.coldFrost == true and wr.db.desertHeat == true, "climate options default to true")

	-- 1. Pure DetectClimate logic
	assert(wr.DetectClimate(1426, false, false, false, false) == "cold", "Dun Morogh outdoors -> cold")
	assert(wr.DetectClimate(1452, false, false, false, false) == "cold", "Winterspring outdoors -> cold")
	assert(wr.DetectClimate(1416, false, false, false, false) == "cold", "Alterac outdoors -> cold")
	assert(wr.DetectClimate(1426, true, false, false, false) == nil, "snowy indoors -> nil")
	assert(wr.DetectClimate(1426, false, true, false, false) == nil, "snowy near campfire -> nil")
	assert(wr.DetectClimate(1426, false, false, false, true) == nil, "snowy blocked -> nil")

	assert(wr.DetectClimate(1446, false, false, false, false) == "heat", "Tanaris outdoors -> heat")
	assert(wr.DetectClimate(1451, false, false, false, false) == "heat", "Silithus outdoors -> heat")
	assert(wr.DetectClimate(1427, false, false, false, false) == "heat", "Searing Gorge outdoors -> heat")
	assert(wr.DetectClimate(1446, true, false, false, false) == nil, "desert indoors -> nil")
	assert(wr.DetectClimate(1446, false, false, true, false) == nil, "desert in water -> nil")
	assert(wr.DetectClimate(1429, false, false, false, false) == nil, "Elwynn Forest -> nil")

	local saved = {
		getBestMap = C_Map and C_Map.GetBestMapForUnit,
		isIndoors = IsIndoors,
		isSwimming = IsSwimming,
		isSubmerged = IsSubmerged,
		isDead = UnitIsDeadOrGhost,
		onTaxi = UnitOnTaxi,
		getTime = GetTime,
		after = C_Timer.After,
		enabled = wr.db.enabled,
		coldFrost = wr.db.coldFrost,
		desertHeat = wr.db.desertHeat,
		campfireDesired = P.campfireDesired,
		hasCozy = P.hasCozyFireAura,
	}

	local mapID, indoors, swimming, now = 1426, false, false, 1000
	local pendingAfter = {}
	C_Map = C_Map or {}
	C_Map.GetBestMapForUnit = function() return mapID end
	IsIndoors = function() return indoors end
	IsSwimming = function() return swimming end
	IsSubmerged = function() return false end
	UnitIsDeadOrGhost = function() return false end
	UnitOnTaxi = function() return false end
	GetTime = function() return now end
	C_Timer.After = function(_, fn)
		pendingAfter[#pendingAfter + 1] = fn
	end

	wr.db.enabled = true
	wr.db.coldFrost = true
	wr.db.desertHeat = true
	P.campfireDesired = false
	P.hasCozyFireAura = false
	P.StopClimate()

	-- 2. Live detection & slow Eisblumen growth in Dun Morogh
	P.RefreshClimate(now, true)
	local state = wr.GetState()
	assert(state.coldDesired == true and state.heatDesired == false, "Dun Morogh activates cold")
	-- In game the overlay animates at 30 FPS: each frame adds only 1/30/600 to coldAlpha,
	-- far below the hide threshold. Growth must still accumulate and keep the animation alive.
	for _ = 1, 30 do
		assert(P.AnimateClimate(1 / 30, 1280, 720, 1, 0.75) == true, "cold keeps animating at 30 FPS from zero")
	end
	assert(P.coldAlpha > 0.0015, "cold grows at real frame rates (1 s of 30 FPS frames)")
	local running = P.AnimateClimate(0.5, 1280, 720, 1, 0.75)
	assert(running == true and P.coldAlpha > 0 and P.coldAlpha < 0.01, "cold grows very slowly at first")

	-- After 15s only thin crystal lines creep out of the first corner; feathers, veil and
	-- late-stage tendrils are not there yet
	P.AnimateClimate(15.0, 1280, 720, 1, 0.75)
	local regions = P.coldFrostRegions
	assert(regions and #regions == 8, "8 staggered frost/Eisblumen regions created")
	local VEIL, BARBS, STEMS = 1, 2, 3
	local corner = regions[1]
	assert(#corner.layers == 3, "Eisblumen drawn as veil, barbs and stem layers")
	assert(corner.layers[STEMS].shown == true, "thin crystal lines appear first")
	assert(corner.layers[BARBS].shown == false and corner.layers[VEIL].shown == false,
		"feather barbs and frost veil only follow later")
	assert(regions[8].layers[STEMS].shown == false, "late-stage Eisblumen tendrils stay hidden early")
	-- Crystals keep their full size; a growth mask centred on the corner creeps outward instead
	assert(corner.layers[STEMS].mask ~= nil, "corner Eisblumen use a growth mask")
	assert(math.abs(corner.lastH - 720 * 0.36) < 0.01 and math.abs(corner.lastW - corner.lastH) < 0.01,
		"corner Eisblumen keep their full size while growing (no zoom)")
	local cornerFullMask = 2 * math.sqrt(2) * corner.lastH * 0.66 / 0.56
	local earlyMask = corner.layers[STEMS].lastMask
	assert(earlyMask > 1 and earlyMask < cornerFullMask * 0.1, "frost front has only crept a little way early")
	assert(corner.layers[STEMS].texture.alpha < 0.68 * 0.75 * 0.7, "early lines are still faint")

	-- After 4 min the feathers fill in behind the lines; the frost is not complete yet
	P.AnimateClimate(225.0, 1280, 720, 1, 0.75)
	assert(corner.layers[BARBS].shown == true, "feather barbs fill in behind the lines")
	assert(corner.layers[BARBS].lastMask < corner.layers[STEMS].lastMask, "barbs trail behind the crystal lines")
	assert(P.coldAlpha < 0.5, "Eisblumen are still growing after 4 min")

	-- Prolonged exposure (10 min) grows all Eisblumen layers to full size and opacity
	P.AnimateClimate(360.0, 1280, 720, 1, 0.75)
	assert(P.coldAlpha >= 0.99, "cold reaches full frost after 10 min in the snow")
	assert(regions[8].layers[VEIL].shown == true, "late-stage Eisblumen tendrils appear after long exposure")
	for j = 1, 3 do
		assert(math.abs(corner.layers[j].lastMask - cornerFullMask) < 1, "every layer uncovers the whole corner")
	end
	assert(math.abs(corner.layers[STEMS].texture.alpha - 0.68 * 0.75) < 0.001, "full opacity after 10 min")
	local edgeH = 720 * 0.20
	local edgeReach = math.sqrt((edgeH * 1.75 * 0.5) ^ 2 + edgeH ^ 2) * 0.66
	assert(math.abs(regions[5].layers[STEMS].lastMask - 2 * edgeReach / 0.56) < 1, "edge frost front grows from the middle of the edge")

	-- Steady brightness: no pulsing while nothing changes
	local steadyAlpha = corner.layers[STEMS].texture.alpha
	P.AnimateClimate(3.7, 1280, 720, 1, 0.75)
	assert(corner.layers[STEMS].texture.alpha == steadyAlpha, "full frost keeps a steady brightness")

	-- Combat dims the frost gradually, not in one jump
	P.inCombat = true
	P.AnimateClimate(0.5, 1280, 720, 1, 0.75)
	local dimmed = corner.layers[STEMS].texture.alpha
	assert(dimmed < steadyAlpha and dimmed > steadyAlpha * 0.8, "combat starts dimming gently")
	P.AnimateClimate(5.0, 1280, 720, 1, 0.75)
	assert(math.abs(corner.layers[STEMS].texture.alpha - steadyAlpha * 0.35) < 0.001, "combat dims to 35 % after a fade")
	P.inCombat = false
	P.AnimateClimate(5.0, 1280, 720, 1, 0.75)
	assert(math.abs(corner.layers[STEMS].texture.alpha - steadyAlpha) < 0.001, "brightness returns gradually after combat")

	-- Going indoors cancels cold and thaws slowly; campfire thaws faster than indoors
	indoors = true
	P.RefreshClimate(now + 1, true)
	assert(wr.GetState().coldDesired == false, "going indoors deactivates cold")
	local beforeNormalThaw = P.coldAlpha
	P.AnimateClimate(1.0, 1280, 720, 1, 0.75)
	local normalDrop = beforeNormalThaw - P.coldAlpha
	assert(normalDrop > 0.005 and normalDrop < 0.02, "cold thaws slowly indoors, a short visit barely shows")

	P.hasCozyFireAura = true
	local beforeFireThaw = P.coldAlpha
	P.AnimateClimate(1.0, 1280, 720, 1, 0.75)
	local fireDrop = beforeFireThaw - P.coldAlpha
	assert(fireDrop > normalDrop * 2, "campfire thaws frost much faster than normal")
	P.hasCozyFireAura = false

	-- Entering Tanaris outdoors activates heat
	indoors = false
	mapID = 1446
	P.RefreshClimate(now + 2, true)
	state = wr.GetState()
	assert(state.heatDesired == true and state.coldDesired == false, "Tanaris activates heat")
	running = P.AnimateClimate(0.5, 1280, 720, 1, 0.75)
	assert(running == true and P.heatAlpha > 0, "heat animates and fades in")

	-- Disabling desertHeat turns off heat cleanly
	wr.db.desertHeat = false
	wr:Apply()
	assert(wr.GetState().heatDesired == false, "disabling desertHeat clears desired state")

	-- 3. Preview works even in neutral zone (Elwynn) and runs in accelerated time-lapse
	mapID = 1429
	wr.db.coldFrost = true
	wr.db.desertHeat = true
	P.StopClimate()
	wr.PreviewCold()
	assert(wr.GetState().coldDesired == true and P.coldPreviewActive == true, "PreviewCold activates cold timelapse in neutral zone")
	P.AnimateClimate(3.5, 1280, 720, 1, 0.75)
	assert(P.coldAlpha > 0.5, "PreviewCold grows rapidly in timelapse")
	now = now + 9
	for i = 1, #pendingAfter do
		pendingAfter[i]()
	end
	assert(wr.GetState().coldDesired == false and P.coldPreviewActive == false, "PreviewCold ends after timer")
	P.AnimateClimate(1.0, 1280, 720, 1, 0.75)
	P.AnimateClimate(1.6, 1280, 720, 1, 0.75)
	assert(P.coldAlpha == 0, "preview frost thaws quickly instead of lingering")

	-- Check new = true flags on climate options
	local foundCold, foundHeat = false, false
	for _, opt in ipairs(wr.options or {}) do
		if opt.key == "coldFrost" then foundCold = opt.new == true end
		if opt.key == "desertHeat" then foundHeat = opt.new == true end
	end
	assert(foundCold and foundHeat, "coldFrost and desertHeat options marked new = true")

	-- Restore
	P.StopClimate()
	C_Map.GetBestMapForUnit = saved.getBestMap
	IsIndoors = saved.isIndoors
	IsSwimming = saved.isSwimming
	IsSubmerged = saved.isSubmerged
	UnitIsDeadOrGhost = saved.isDead
	UnitOnTaxi = saved.onTaxi
	GetTime = saved.getTime
	C_Timer.After = saved.after
	wr.db.enabled = saved.enabled
	wr.db.coldFrost = saved.coldFrost
	wr.db.desertHeat = saved.desertHeat
	P.campfireDesired = saved.campfireDesired
	P.hasCozyFireAura = saved.hasCozy
	wr:Apply()
	print("WorldReactionsClimate OK")
end)()
