(function()
	-- WorldReactions post-swim wetness: state machine, camera box, character drips,
	-- circular-masked wet player portrait, drip audio, campfire drying & steam.
	local wr = ns:GetModule("WorldReactions")
	assert(wr and wr.StepWetness and wr.ComputeCharacterDripBox and wr.TriggerWetCharacter and wr.ClearWetness,
		"WorldReactions wet-character API exposed")

	-- 1. Pure wetness state machine (StepWetness)
	local s = { graceUntil = 5 }
	local w, dry, shake = wr.StepWetness(s, true, true, false, false, false, 1.0, 0.15, false)
	assert(w == 0 and not dry and not shake, "wetness suppressed during login grace")
	w, dry = wr.StepWetness(s, false, false, false, false, false, 4.0, 0.15, false)
	assert(w == 0 and not dry, "emerging during login grace stays dry")

	-- Brief toe dip (< 0.35s submerged / < 0.50s swim) does not soak character
	wr.StepWetness(s, false, true, false, false, false, 10.0, 0.15, false)
	w, dry = wr.StepWetness(s, false, false, false, false, false, 10.3, 0.3, false)
	assert(w == 0 and not dry, "brief water dip below swim threshold does not soak character")

	-- Proper swim (>= 0.50s) soaks character to 1.0, pauses drying in water, starts drying on exit
	wr.StepWetness(s, false, true, false, false, false, 20.0, 0.15, false)
	w, dry = wr.StepWetness(s, false, true, false, false, false, 20.6, 0.6, false)
	assert(w == 1.0 and not dry, "swimming >= 0.5s soaks to 1.0 while pausing drying in water")
	w, dry = wr.StepWetness(s, false, false, false, false, false, 20.75, 0.15, false)
	assert(w > 0.98 and dry, "exiting water starts drying cleanly")

	-- Normal drying rate (~18s total) vs campfire boost (3.5x) vs moving (1.25x)
	local sNorm = { wetness = 1.0, soaked = true, lastWatch = 30.0 }
	local sFire = { wetness = 1.0, soaked = true, lastWatch = 30.0 }
	local sMove = { wetness = 1.0, soaked = true, lastWatch = 30.0 }
	local wNorm = wr.StepWetness(sNorm, false, false, false, false, false, 33.0, 3.0, false)
	local wFire = wr.StepWetness(sFire, false, false, false, false, true, 33.0, 3.0, false)
	local wMove = wr.StepWetness(sMove, false, false, true, false, false, 33.0, 3.0, false)
	assert(wNorm < 1.0 and wMove < wNorm and wFire < wMove,
		"campfire dries much faster than moving, which dries slightly faster than standing")
	local wDone, dryDone = wr.StepWetness(sFire, false, false, false, false, true, 36.0, 3.0, false)
	assert(wDone == 0 and not dryDone, "campfire dries soaked character completely within ~6s")

	-- Jump landing triggers shake-off burst with cooldown
	local sJump = { wetness = 0.8, soaked = true, lastWatch = 40.0 }
	wr.StepWetness(sJump, false, false, false, true, false, 40.2, 0.2, false)
	local wAfterJump, _, burst1 = wr.StepWetness(sJump, false, false, false, false, false, 40.5, 0.3, false)
	assert(burst1 and wAfterJump < 0.74, "landing from jump sheds water burst and lowers wetness")
	wr.StepWetness(sJump, false, false, false, true, false, 41.0, 0.2, false)
	local _, _, burst2 = wr.StepWetness(sJump, false, false, false, false, false, 41.3, 0.3, false)
	assert(not burst2, "second jump within cooldown does not spam shake burst")

	-- Re-entering water refreshes wetness to 1.0; blocked state clears immediately
	local wRe, dryRe = wr.StepWetness(sJump, false, true, false, false, false, 42.0, 0.15, false)
	assert(wRe == 1.0 and not dryRe, "re-entering water refreshes wetness to 1.0 and pauses drying")
	local wBlk, dryBlk = wr.StepWetness(sJump, false, false, false, false, false, 42.2, 0.15, true)
	assert(wBlk == 0 and not dryBlk, "blocked state (dead/taxi/flying) clears wetness immediately")

	-- 2. Camera character drip box geometry
	assert(wr.ComputeCharacterDripBox(1920, 1080, 0.5, 0, 0, false) == nil,
		"first-person zoom hides character drip box")
	assert(wr.ComputeCharacterDripBox(1920, 1080, 30, 0, 0, false) == nil,
		"very far zoom hides character drip box")
	local boxNear = wr.ComputeCharacterDripBox(1920, 1080, 5, 0, 0, false)
	local boxFar = wr.ComputeCharacterDripBox(1920, 1080, 16, 0, 0, false)
	assert(boxNear and boxFar and boxNear.zoomScale > boxFar.zoomScale and boxNear.halfW > boxFar.halfW,
		"closer camera zoom yields larger character drip box")
	local boxShoulder = wr.ComputeCharacterDripBox(1920, 1080, 9, 1.5, 0.3, false)
	assert(boxShoulder.cx < 0.50 and boxShoulder.cy < 0.50,
		"positive over-shoulder and dynamic-pitch CVars offset drip box left and slightly downward")
	local boxMount = wr.ComputeCharacterDripBox(1920, 1080, 9, 0, 0, true)
	assert(boxMount.mountFactor < 1.0 and boxMount.cy > 0.50,
		"mounted state attenuates drip opacity and raises box slightly")

	-- 3. Overlay, portrait mask, audio, combat hide, option independence & Secret Value guard
	local savedPlayFile, savedGetTime, savedZoom, savedGetCVar = PlaySoundFile, GetTime, GetCameraZoom, GetCVar
	local savedCombat, savedSpeed, savedFalling, savedMounted = UnitAffectingCombat, GetUnitSpeed, IsFalling, IsMounted
	local savedSubmerged, savedSwimming, savedSecret, savedUnitAuras = IsSubmerged, IsSwimming, issecretvalue, C_UnitAuras
	local savedPortrait = PlayerFrame.PlayerFrameContainer.PlayerPortrait
	local savedUnit = PlayerFrame.unit

	local nowTime = 200
	local playedFiles = {}
	local combatFlag = false
	local zoomVal = 9
	local subFlag, swimFlag = false, false
	local secretVal = nil
	local maskedCount = 0

	GetTime = function() return nowTime end
	PlaySoundFile = function(id) playedFiles[#playedFiles + 1] = id return true, #playedFiles end
	GetCameraZoom = function() return zoomVal end
	GetCVar = function() return "0" end
	UnitAffectingCombat = function() return combatFlag end
	GetUnitSpeed = function() return 0 end
	IsFalling = function() return false end
	IsMounted = function() return false end
	IsSubmerged = function() return subFlag end
	IsSwimming = function() return swimFlag end
	issecretvalue = function(v) return secretVal ~= nil and v == secretVal end
	C_UnitAuras = { GetPlayerAuraBySpellID = function() return nil end }

	local container = PlayerFrame.PlayerFrameContainer
	local mockPortrait = container:CreateTexture()
	mockPortrait:SetSize(60, 60)
	container.PlayerPortrait = mockPortrait
	PlayerFrame.unit = "player"
	PlayerFrame:Show()

	-- Intercept CreateMaskTexture & AddMaskTexture via frameMeta.__index to verify circular portrait masking
	local savedFrameIndex = frameMeta.__index
	frameMeta.__index = function(t, k)
		if k == "CreateMaskTexture" then
			return function(self)
				local m = self:CreateTexture()
				m.SetAtlas = function(_, atlas) m.atlas = atlas end
				return m
			end
		elseif k == "AddMaskTexture" then
			return function(_, m)
				if m then maskedCount = maskedCount + 1 end
			end
		end
		return savedFrameIndex(t, k)
	end

	-- Preview triggers character drips, masked wet portrait, and dry local outdoor drip audio
	wr.TriggerWetCharacter(true)
	local ov = _G.ForeverPlusWorldReactions
	assert(ov and ov:IsShown() and wr.GetState().wetActive, "wet character preview activates overlay")
	assert(#playedFiles == 1 and type(playedFiles[1]) == "string" and playedFiles[1]:find("WetDrip%d%d%.mp3$"),
		"preview plays dry local outdoor drip MP3 instead of cave drip emitter: " .. tostring(playedFiles[1]))
	for _, entry in ipairs(ns.WorldReactionsPrivate.WATER_DRIP_SOUNDS or {}) do
		assert(type(entry) == "string" and entry:find("WetDrip%d%d%.mp3$"),
			"all drip sounds use dry local outdoor MP3s without cave reverb")
	end
	for _, entry in ipairs(ns.WorldReactionsPrivate.WATER_SHAKE_SOUNDS or {}) do
		assert(type(entry) == "string" and entry:find("WetShake%d%d%.mp3$"),
			"all shake-off sounds use dry local outdoor MP3s")
	end

	-- Fallback pool plays native water laps if local MP3 playback fails
	local fallbackPlayed = {}
	local origPlay = PlaySoundFile
	PlaySoundFile = function(id)
		if type(id) == "string" then return false end
		fallbackPlayed[#fallbackPlayed + 1] = id
		return true
	end
	assert(ns.WorldReactionsPrivate.PlayFromPool("wetDrip", ns.WorldReactionsPrivate.WATER_DRIP_SOUNDS, nil, ns.WorldReactionsPrivate.WATER_DRIP_FALLBACK),
		"PlayFromPool falls back cleanly to native water laps when local MP3 fails")
	assert(#fallbackPlayed == 1 and type(fallbackPlayed[1]) == "number", "fallback played native FileDataID")
	PlaySoundFile = origPlay

	-- Advance one throttled animation frame (no ClearAllPoints allowed during animation!)
	local clearCalls = 0
	for _, d in ipairs(ns.WorldReactionsPrivate.charDropPool or {}) do
		d.texture.ClearAllPoints = function() clearCalls = clearCalls + 1 end
	end
	nowTime = nowTime + 0.05
	ov:GetScript("OnUpdate")(ov, 0.05)

	local wetPortrait = _G.ForeverPlusWetPortrait
	assert(wetPortrait and wetPortrait:IsShown() and wr.GetState().wetPortraitShown,
		"wet player portrait frame created and shown during wetness")
	assert(maskedCount > 0, "wet portrait textures are masked to the circular portrait mask")
	assert(clearCalls == 0, "character drip animation never calls ClearAllPoints")

	local anyCharDropShown = false
	for _, d in ipairs(ns.WorldReactionsPrivate.charDropPool or {}) do
		if d.texture:IsShown() then anyCharDropShown = true end
	end
	assert(anyCharDropShown, "at least one character-area droplet is visible in third-person view")

	-- Entering combat hides character-area drips while keeping portrait intact
	ns.WorldReactionsPrivate.inCombat = true
	nowTime = nowTime + 0.05
	ov:GetScript("OnUpdate")(ov, 0.05)
	local anyCharDropInCombat = false
	for _, d in ipairs(ns.WorldReactionsPrivate.charDropPool or {}) do
		if d.texture:IsShown() then anyCharDropInCombat = true end
	end
	assert(not anyCharDropInCombat, "character-area drips hide immediately in combat")
	assert(wetPortrait:IsShown(), "wet player portrait remains cleanly visible during combat")
	ns.WorldReactionsPrivate.inCombat = false

	-- Secret PlayerFrame.unit must not error and safely hides wet portrait
	secretVal = "SECRET_UNIT"
	PlayerFrame.unit = secretVal
	nowTime = nowTime + 0.05
	ov:GetScript("OnUpdate")(ov, 0.05)
	assert(not wetPortrait:IsShown(), "secret PlayerFrame.unit hides wet portrait safely without error")
	secretVal = nil
	PlayerFrame.unit = "player"

	-- Preview expires cleanly and stops overlay
	for _ = 1, 140 do
		nowTime = nowTime + 0.08
		if ov:GetScript("OnUpdate") then
			ov:GetScript("OnUpdate")(ov, 0.08)
		end
	end
	assert(not wr.GetState().wetActive and not wetPortrait:IsShown(),
		"wet character preview dries out and hides portrait cleanly")

	-- Independence from waterDrops=false and separate toggling of wetCharacter / wetPortrait
	local savedNewTicker = ns.NewTicker
	local savedRunTickers = rawget(_G, "RUN_TICKERS")
	_G.RUN_TICKERS = nil
	local watchFn
	ns.NewTicker = function(name, interval, fn)
		if name == "WorldReactions: watch" then watchFn = fn end
		return savedNewTicker(name, interval, fn)
	end
	ns.SetOption("WorldReactions", "enabled", false)
	ns.SetOption("WorldReactions", "waterDrops", false)
	ns.SetOption("WorldReactions", "wetCharacter", true)
	ns.SetOption("WorldReactions", "wetPortrait", true)
	ns.SetOption("WorldReactions", "enabled", true)
	ns.NewTicker = savedNewTicker
	_G.RUN_TICKERS = savedRunTickers
	ns.WorldReactionsPrivate.wetState.graceUntil = 0
	ns.WorldReactionsPrivate.wetState.lastWatch = nowTime

	assert(watchFn, "WorldReactions watcher active when waterDrops is false but wetCharacter/wetPortrait are on")
	swimFlag = true
	nowTime = nowTime + 0.15
	watchFn()
	nowTime = nowTime + 0.60
	watchFn()
	swimFlag = false
	nowTime = nowTime + 0.15
	watchFn()
	local stAfterSwim = wr.GetState()
	assert(stAfterSwim.wetActive and not stAfterSwim.dropsActive,
		("wet character activates after swimming even when waterDrops is disabled (wet=%s drops=%s w=%s blk=%s)"):format(
			tostring(stAfterSwim.wetActive), tostring(stAfterSwim.dropsActive),
			tostring(stAfterSwim.wetness), tostring(ns.WorldReactionsPrivate.WaterBlocked())))

	-- Fading drip audio triggers after >= 3.3s outside combat
	local dripsBefore = #playedFiles
	nowTime = nowTime + 3.5
	ov:GetScript("OnUpdate")(ov, 0.05)
	assert(#playedFiles > dripsBefore, "fading drip audio plays while drying outside combat")

	-- Campfire drying activates gentle rising steam wisps in character area
	ns.WorldReactionsPrivate.hasCozyFireAura = true
	nowTime = nowTime + 0.15
	watchFn()
	assert(wr.GetState().wetNearFire, "wetness detects nearby campfire for faster drying")
	for _ = 1, 6 do
		nowTime = nowTime + 0.08
		ov:GetScript("OnUpdate")(ov, 0.08)
	end
	local anySteamShown = false
	for _, wisp in ipairs(ns.WorldReactionsPrivate.steamPool or {}) do
		if wisp.texture:IsShown() then anySteamShown = true end
	end
	assert(anySteamShown, "gentle steam wisps appear while drying near a campfire")
	ns.WorldReactionsPrivate.hasCozyFireAura = false

	-- Turning off wetCharacter hides center drips while wetPortrait remains active
	nowTime = nowTime + 0.05
	ov:GetScript("OnUpdate")(ov, 0.05)
	ns.SetOption("WorldReactions", "wetCharacter", false)
	local anyCenterAfterOff = false
	for _, d in ipairs(ns.WorldReactionsPrivate.charDropPool or {}) do
		if d.texture:IsShown() then anyCenterAfterOff = true end
	end
	assert(not anyCenterAfterOff and wr.GetState().wetActive and wetPortrait:IsShown(),
		"disabling wetCharacter hides center drips while wetPortrait keeps running")

	-- Turning off wetPortrait as well stops wetness completely
	ns.SetOption("WorldReactions", "wetPortrait", false)
	assert(not wr.GetState().wetActive and not wetPortrait:IsShown(),
		"disabling both wet options stops wetness and hides portrait")

	-- Restore all options and mocks
	ns.SetOption("WorldReactions", "waterDrops", true)
	ns.SetOption("WorldReactions", "wetCharacter", true)
	ns.SetOption("WorldReactions", "wetPortrait", true)
	wr.ClearWetness()
	frameMeta.__index = savedFrameIndex
	container.PlayerPortrait = savedPortrait
	PlayerFrame.unit = savedUnit
	PlaySoundFile, GetTime, GetCameraZoom, GetCVar = savedPlayFile, savedGetTime, savedZoom, savedGetCVar
	UnitAffectingCombat, GetUnitSpeed, IsFalling, IsMounted = savedCombat, savedSpeed, savedFalling, savedMounted
	IsSubmerged, IsSwimming, issecretvalue, C_UnitAuras = savedSubmerged, savedSwimming, savedSecret, savedUnitAuras

	print("world reactions wet character OK")
end)()

;(function()
	-- WorldReactions surfacing splash audio: attenuated local MP3s with native FileDataID fallback.
	local wr = ns:GetModule("WorldReactions")
	local p = ns.WorldReactionsPrivate
	assert(p and p.WATER_SPLASH_SOUNDS and p.WATER_SPLASH_FALLBACK,
		"WorldReactions exposes local water splash pool and native fallback pool")
	assert(#p.WATER_SPLASH_SOUNDS == #p.WATER_SPLASH_FALLBACK and #p.WATER_SPLASH_SOUNDS == 10,
		"local water splash pool matches all 10 native FileDataIDs")
	for i, path in ipairs(p.WATER_SPLASH_SOUNDS) do
		local id = p.WATER_SPLASH_FALLBACK[i]
		assert(type(id) == "number" and type(path) == "string"
			and path:find("LocalWaterSplash\\" .. id .. "%.mp3$"),
			"water splash entry maps to matching local attenuated MP3: " .. tostring(path))
	end

	local savedPlayFile, savedAfter = PlaySoundFile, ns.After
	local calls = {}
	ns.After = function() end

	-- Primary path plays local attenuated splash MP3 on SFX channel.
	PlaySoundFile = function(file, channel)
		calls[#calls + 1] = { file = file, channel = channel }
		return true, #calls
	end
	wr.TriggerWater(true)
	assert(#calls == 1 and type(calls[1].file) == "string"
		and calls[1].file:find("LocalWaterSplash\\%d+%.mp3$") and calls[1].channel == "SFX",
		"TriggerWater plays attenuated local splash MP3 on SFX channel")

	-- Missing local MP3 falls back cleanly to native FileDataID on SFX channel.
	calls = {}
	PlaySoundFile = function(file, channel)
		calls[#calls + 1] = { file = file, channel = channel }
		if type(file) == "string" then return false end
		return true, #calls
	end
	wr.TriggerWater(true)
	assert(#calls == 2 and type(calls[1].file) == "string"
		and type(calls[2].file) == "number" and calls[2].channel == "SFX",
		"TriggerWater falls back to native splash FileDataID when local MP3 is absent")

	local ov = _G.ForeverPlusWorldReactions
	if ov then
		for _ = 1, 35 do
			local fn = ov:GetScript("OnUpdate")
			if fn then fn(ov, 0.1) end
		end
	end
	PlaySoundFile, ns.After = savedPlayFile, savedAfter
	print("world reactions local water splash OK")
end)()
