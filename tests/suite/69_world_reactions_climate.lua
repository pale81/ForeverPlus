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
	-- In game the overlay animates at 30 FPS: each frame adds only 1/30/120 to coldAlpha,
	-- far below the hide threshold. Growth must still accumulate and keep the animation alive.
	for _ = 1, 30 do
		assert(P.AnimateClimate(1 / 30, 1280, 720, 1, 0.75) == true, "cold keeps animating at 30 FPS from zero")
	end
	assert(P.coldAlpha > 0.008, "cold grows at real frame rates (1 s of 30 FPS frames)")
	local running = P.AnimateClimate(0.5, 1280, 720, 1, 0.75)
	assert(running == true and P.coldAlpha > 0 and P.coldAlpha < 0.05, "cold grows very slowly at first")

	-- After 15s only early corner Eisblumen are visible; late-stage tendrils stay hidden
	P.AnimateClimate(15.0, 1280, 720, 1, 0.75)
	local regions = P.coldFrostRegions
	assert(regions and #regions == 8, "8 staggered frost/Eisblumen regions created")
	assert(regions[1].shown == true, "primary corner Eisblumen visible early")
	assert(regions[8].shown == false, "late-stage Eisblumen tendrils stay hidden early")
	-- Crystals keep their full size; a growth mask centred on the corner creeps outward instead
	local corner = regions[1]
	assert(corner.mask ~= nil, "corner Eisblumen use a growth mask")
	assert(math.abs(corner.lastH - 720 * 0.36) < 0.01 and math.abs(corner.lastW - corner.lastH) < 0.01,
		"corner Eisblumen keep their full size while growing (no zoom)")
	local cornerFullMask = 2 * math.sqrt(2) * corner.lastH * 0.66 / 0.56
	local earlyMask = corner.lastMask
	assert(earlyMask > 1 and earlyMask < cornerFullMask * 0.6, "frost front has only crept part of the way early")

	-- Prolonged exposure (~2 min) grows all Eisblumen layers
	P.AnimateClimate(110.0, 1280, 720, 1, 0.75)
	assert(P.coldAlpha >= 0.99, "cold reaches full frost after prolonged snow exposure")
	assert(regions[8].shown == true, "late-stage Eisblumen tendrils appear after long exposure")
	assert(math.abs(corner.lastMask - cornerFullMask) < 1, "frost front uncovers the whole corner after long exposure")
	local edgeH = 720 * 0.20
	local edgeReach = math.sqrt((edgeH * 1.75 * 0.5) ^ 2 + edgeH ^ 2) * 0.66
	assert(math.abs(regions[5].lastMask - 2 * edgeReach / 0.56) < 1, "edge frost front grows from the middle of the edge")

	-- Going indoors cancels cold and thaws smoothly; campfire thaws faster than indoors
	indoors = true
	P.RefreshClimate(now + 1, true)
	assert(wr.GetState().coldDesired == false, "going indoors deactivates cold")
	local beforeNormalThaw = P.coldAlpha
	P.AnimateClimate(1.0, 1280, 720, 1, 0.75)
	local normalDrop = beforeNormalThaw - P.coldAlpha
	assert(normalDrop > 0.05 and P.coldAlpha > 0, "cold thaws gradually indoors")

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
	P.AnimateClimate(2.0, 1280, 720, 1, 0.75)
	assert(P.coldAlpha > 0.5, "PreviewCold grows rapidly in timelapse")
	now = now + 7
	for i = 1, #pendingAfter do
		pendingAfter[i]()
	end
	assert(wr.GetState().coldDesired == false and P.coldPreviewActive == false, "PreviewCold ends after timer")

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
