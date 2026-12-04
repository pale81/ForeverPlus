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

	-- 2. Live detection & animation fade-in in Dun Morogh
	P.RefreshClimate(now, true)
	local state = wr.GetState()
	assert(state.coldDesired == true and state.heatDesired == false, "Dun Morogh activates cold")
	local running = P.AnimateClimate(0.5, 1280, 720, 1, 0.75)
	assert(running == true and P.coldAlpha > 0, "cold animates and fades in")

	-- Going indoors cancels cold
	indoors = true
	P.RefreshClimate(now + 1, true)
	assert(wr.GetState().coldDesired == false, "going indoors deactivates cold")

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

	-- 3. Preview works even in neutral zone (Elwynn)
	mapID = 1429
	wr.db.coldFrost = true
	wr.db.desertHeat = true
	P.StopClimate()
	wr.PreviewCold()
	assert(wr.GetState().coldDesired == true, "PreviewCold activates cold in neutral zone")
	now = now + 5
	for i = 1, #pendingAfter do
		pendingAfter[i]()
	end
	assert(wr.GetState().coldDesired == false, "PreviewCold ends after timer")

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
