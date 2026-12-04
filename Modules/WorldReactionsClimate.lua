-- WorldReactions: outdoor climate edge reactions (cold frost in snowy zones,
-- warm sandy shimmer and drifting dust in desert/volcanic zones).
local _, ns = ...
local WorldReactions = ns:GetModule("WorldReactions")
local P = ns.WorldReactionsPrivate

local Clamp, TEXTURE, TWO_PI, UV_EMBERS, UV_GLOW = P.Clamp, P.TEXTURE, P.TWO_PI, P.UV_EMBERS, P.UV_GLOW
local mabs, mmax, mmin, mrandom, msin = P.mabs, P.mmax, P.mmin, P.mrandom, P.msin

-- Verified Forever UiMapIDs (Data/ZoneLevels.lua).
local COLD_MAPS = {
	[1416] = true, -- Alterac Mountains
	[1426] = true, -- Dun Morogh
	[1452] = true, -- Winterspring
}
local HEAT_MAPS = {
	[1418] = true, -- Badlands
	[1419] = true, -- Blasted Lands
	[1427] = true, -- Searing Gorge
	[1428] = true, -- Burning Steppes
	[1441] = true, -- Thousand Needles
	[1446] = true, -- Tanaris
	[1451] = true, -- Silithus
}

local CLIMATE_PREVIEW_DURATION = 4.2
local CLIMATE_POLL_INTERVAL = 1.0
local COLD_PARTICLE_COUNT = 10
local DUST_PARTICLE_COUNT = 10

P.coldDesired = false
P.coldAlpha = 0
P.coldClock = 0
P.coldPreviewUntil = 0

P.heatDesired = false
P.heatAlpha = 0
P.heatClock = 0
P.heatPreviewUntil = 0

local climatePollAt = 0
local cachedMapID = nil

local coldTopTex, coldBottomTex, coldParticles
local coldTopShown, coldBottomShown = false, false
local coldTopW, coldTopH, coldBotW, coldBotH = 0, 0, 0, 0

local heatGlowTex, dustParticles
local heatGlowShown = false
local heatGlowW, heatGlowH = 0, 0

local function ResetFrostMote(mote, stagger)
	-- Keep frost motes near the outer edges and top corners so center view stays clear.
	local side = mrandom() < 0.5
	mote.x = side and (0.02 + mrandom() * 0.22) or (0.76 + mrandom() * 0.22)
	mote.y = 0.68 + mrandom() * 0.30
	mote.fall = 0.14 + mrandom() * 0.14
	mote.drift = (side and 1 or -1) * (0.015 + mrandom() * 0.03)
	mote.swayAmp = 0.008 + mrandom() * 0.014
	mote.swayFreq = 1.4 + mrandom() * 1.8
	mote.phase = mrandom() * TWO_PI
	mote.duration = 2.8 + mrandom() * 2.2
	mote.age = stagger and (mrandom() * mote.duration) or 0
	mote.size = 8 + mrandom() * 10
	mote.alpha = 0.32 + mrandom() * 0.30
	mote.lastSize = nil
	local uv = UV_EMBERS[mrandom(#UV_EMBERS)]
	mote.texture:SetTexCoord(uv[1], uv[2], uv[3], uv[4])
end

local function ResetDustMote(mote, stagger)
	mote.x = mrandom() * 0.85
	mote.y = 0.04 + mrandom() * 0.26
	mote.speedX = 0.06 + mrandom() * 0.09
	mote.rise = 0.02 + mrandom() * 0.04
	mote.swayAmp = 0.006 + mrandom() * 0.010
	mote.swayFreq = 1.2 + mrandom() * 1.6
	mote.phase = mrandom() * TWO_PI
	mote.duration = 2.6 + mrandom() * 2.2
	mote.age = stagger and (mrandom() * mote.duration) or 0
	mote.size = 7 + mrandom() * 10
	mote.alpha = 0.28 + mrandom() * 0.28
	mote.lastSize = nil
	local uv = UV_EMBERS[mrandom(#UV_EMBERS)]
	mote.texture:SetTexCoord(uv[1], uv[2], uv[3], uv[4])
end

local function EnsureColdRegions()
	if coldTopTex then
		return
	end
	local overlay = P.EnsureOverlay()
	-- Top icy vignette (flipped vertically so bright edge hugs the top border)
	coldTopTex = overlay:CreateTexture(nil, "ARTWORK")
	coldTopTex:SetTexture(TEXTURE)
	coldTopTex:SetTexCoord(UV_GLOW[1], UV_GLOW[2], UV_GLOW[4], UV_GLOW[3])
	coldTopTex:SetBlendMode("ADD")
	coldTopTex:SetVertexColor(0.58, 0.84, 1.0, 1.0)
	coldTopTex:SetPoint("TOP", overlay, "TOP", 0, 0)
	coldTopTex:Hide()

	coldBottomTex = overlay:CreateTexture(nil, "ARTWORK")
	coldBottomTex:SetTexture(TEXTURE)
	coldBottomTex:SetTexCoord(UV_GLOW[1], UV_GLOW[2], UV_GLOW[3], UV_GLOW[4])
	coldBottomTex:SetBlendMode("ADD")
	coldBottomTex:SetVertexColor(0.52, 0.80, 1.0, 1.0)
	coldBottomTex:SetPoint("BOTTOM", overlay, "BOTTOM", 0, 0)
	coldBottomTex:Hide()

	coldParticles = {}
	for i = 1, COLD_PARTICLE_COUNT do
		local tex = overlay:CreateTexture(nil, "ARTWORK")
		tex:SetTexture(TEXTURE)
		tex:SetBlendMode("ADD")
		tex:SetVertexColor(0.76, 0.92, 1.0, 1.0)
		tex:Hide()
		local mote = { texture = tex, shown = false }
		ResetFrostMote(mote, true)
		coldParticles[i] = mote
	end
end

local function EnsureHeatRegions()
	if heatGlowTex then
		return
	end
	local overlay = P.EnsureOverlay()
	heatGlowTex = overlay:CreateTexture(nil, "ARTWORK")
	heatGlowTex:SetTexture(TEXTURE)
	heatGlowTex:SetTexCoord(UV_GLOW[1], UV_GLOW[2], UV_GLOW[3], UV_GLOW[4])
	heatGlowTex:SetBlendMode("ADD")
	heatGlowTex:SetVertexColor(1.0, 0.68, 0.24, 1.0)
	heatGlowTex:SetPoint("BOTTOM", overlay, "BOTTOM", 0, 0)
	heatGlowTex:Hide()

	dustParticles = {}
	for i = 1, DUST_PARTICLE_COUNT do
		local tex = overlay:CreateTexture(nil, "ARTWORK")
		tex:SetTexture(TEXTURE)
		tex:SetBlendMode("ADD")
		tex:SetVertexColor(0.96, 0.78, 0.44, 1.0)
		tex:Hide()
		local mote = { texture = tex, shown = false }
		ResetDustMote(mote, true)
		dustParticles[i] = mote
	end
end

local function HideColdTextures()
	if coldTopTex and coldTopShown then
		coldTopShown = false
		coldTopTex:Hide()
	end
	if coldBottomTex and coldBottomShown then
		coldBottomShown = false
		coldBottomTex:Hide()
	end
	if coldParticles then
		for i = 1, #coldParticles do
			local mote = coldParticles[i]
			if mote.shown then
				mote.shown = false
				mote.texture:Hide()
			end
		end
	end
end

local function HideHeatTextures()
	if heatGlowTex and heatGlowShown then
		heatGlowShown = false
		heatGlowTex:Hide()
	end
	if dustParticles then
		for i = 1, #dustParticles do
			local mote = dustParticles[i]
			if mote.shown then
				mote.shown = false
				mote.texture:Hide()
			end
		end
	end
end

-- Pure climate classification for deterministic tests.
-- Returns "cold", "heat", or nil.
function WorldReactions.DetectClimate(mapID, indoors, nearFire, inWater, blocked)
	if blocked or indoors or not mapID then
		return nil
	end
	if COLD_MAPS[mapID] then
		if nearFire then
			return nil
		end
		return "cold"
	end
	if HEAT_MAPS[mapID] then
		if inWater then
			return nil
		end
		return "heat"
	end
	return nil
end

local function ClimateBlocked()
	if UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") then
		return true
	end
	if UnitOnTaxi and UnitOnTaxi("player") then
		return true
	end
	return false
end

local function ReadPlayerMap(force)
	if force or cachedMapID == nil then
		local id = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
		cachedMapID = ns.Number(id)
	end
	return cachedMapID
end

local function SetColdActive(active)
	active = active and true or false
	if active == P.coldDesired then
		return
	end
	P.coldDesired = active
	if active then
		EnsureColdRegions()
		P.EnsureAnimationRunning()
	end
end

local function SetHeatActive(active)
	active = active and true or false
	if active == P.heatDesired then
		return
	end
	P.heatDesired = active
	if active then
		EnsureHeatRegions()
		P.EnsureAnimationRunning()
	end
end

function P.RefreshClimate(now, forceMap)
	local db = WorldReactions.db
	local enabled = db and db.enabled
	now = now or ns.Number(GetTime(), 0)
	local wantColdPreview = P.coldPreviewUntil > now
	local wantHeatPreview = P.heatPreviewUntil > now

	if not enabled and not wantColdPreview and not wantHeatPreview then
		SetColdActive(false)
		SetHeatActive(false)
		return
	end

	local needCold = enabled and db.coldFrost
	local needHeat = enabled and db.desertHeat
	local climate
	if needCold or needHeat then
		local mapID = ReadPlayerMap(forceMap)
		local indoors = IsIndoors and IsIndoors() or false
		local nearFire = P.campfireDesired or P.hasCozyFireAura
		local inWater = (IsSwimming and IsSwimming()) or (IsSubmerged and IsSubmerged()) or false
		climate = WorldReactions.DetectClimate(mapID, indoors, nearFire, inWater, ClimateBlocked())
	end

	SetColdActive(wantColdPreview or (needCold and climate == "cold"))
	SetHeatActive(wantHeatPreview or (needHeat and climate == "heat"))
end

function WorldReactions.PreviewCold()
	local now = ns.Number(GetTime(), 0)
	P.coldPreviewUntil = now + CLIMATE_PREVIEW_DURATION
	SetColdActive(true)
	ns.After("WorldReactions: cold preview end", CLIMATE_PREVIEW_DURATION + 0.05, function()
		local current = ns.Number(GetTime(), 0)
		if P.coldPreviewUntil <= current then
			P.coldPreviewUntil = 0
			P.RefreshClimate(current, true)
		end
	end)
end

function WorldReactions.PreviewHeat()
	local now = ns.Number(GetTime(), 0)
	P.heatPreviewUntil = now + CLIMATE_PREVIEW_DURATION
	SetHeatActive(true)
	ns.After("WorldReactions: heat preview end", CLIMATE_PREVIEW_DURATION + 0.05, function()
		local current = ns.Number(GetTime(), 0)
		if P.heatPreviewUntil <= current then
			P.heatPreviewUntil = 0
			P.RefreshClimate(current, true)
		end
	end)
end

function P.OnWatchClimate(now)
	local db = WorldReactions.db
	if not (db and db.enabled and (db.coldFrost or db.desertHeat))
		and P.coldPreviewUntil <= 0 and P.heatPreviewUntil <= 0 then
		return
	end
	if not (cachedMapID and (COLD_MAPS[cachedMapID] or HEAT_MAPS[cachedMapID]))
		and P.coldPreviewUntil <= 0 and P.heatPreviewUntil <= 0 then
		return
	end
	if now < climatePollAt then
		return
	end
	climatePollAt = now + CLIMATE_POLL_INTERVAL
	-- Never query C_Map.GetBestMapForUnit on the watcher tick; zone changes update cachedMapID via events.
	P.RefreshClimate(now, false)
end

function P.AnimateClimate(delta, w, h, uiScale, intensity)
	local running = false
	local combatFactor = P.inCombat and 0.35 or 1.0

	-- Cold frost edge vignette & drifting ice crystals
	local coldTarget = P.coldDesired and 1 or 0
	if coldTarget > P.coldAlpha then
		P.coldAlpha = mmin(coldTarget, P.coldAlpha + delta / 1.40)
	elseif coldTarget < P.coldAlpha then
		P.coldAlpha = mmax(coldTarget, P.coldAlpha - delta / 0.80)
	end

	if P.coldAlpha > 0.002 and coldTopTex then
		running = true
		P.coldClock = P.coldClock + delta
		local breath = 0.5 + 0.5 * msin(P.coldClock * 0.28 * TWO_PI)
		local edgeAlpha = (0.12 + 0.06 * breath) * P.coldAlpha * intensity * combatFactor
		if w ~= coldTopW or h ~= coldTopH then
			coldTopW, coldTopH = w, h
			coldTopTex:SetSize(w * 1.04, h * 0.14)
		end
		coldTopTex:SetAlpha(edgeAlpha)
		if not coldTopShown then
			coldTopShown = true
			coldTopTex:Show()
		end
		if w ~= coldBotW or h ~= coldBotH then
			coldBotW, coldBotH = w, h
			coldBottomTex:SetSize(w * 0.96, h * 0.11)
		end
		coldBottomTex:SetAlpha(edgeAlpha * 0.72)
		if not coldBottomShown then
			coldBottomShown = true
			coldBottomTex:Show()
		end

		local particleScale = P.coldAlpha * intensity * combatFactor
		for i = 1, #coldParticles do
			local mote = coldParticles[i]
			mote.age = mote.age + delta
			if mote.age >= mote.duration then
				if P.coldDesired then
					ResetFrostMote(mote, false)
				elseif mote.shown then
					mote.shown = false
					mote.texture:Hide()
				end
			end
			if mote.age < mote.duration then
				local p = mote.age / mote.duration
				local fadeIn = Clamp(p / 0.22, 0, 1)
				local fadeOut = Clamp((1 - p) / 0.35, 0, 1)
				local x = mote.x + mote.drift * p + msin(p * mote.swayFreq * TWO_PI + mote.phase) * mote.swayAmp
				local y = mote.y - mote.fall * p
				local size = mote.size * uiScale
				if not mote.lastSize or mabs(size - mote.lastSize) >= 0.5 then
					mote.lastSize = size
					mote.texture:SetSize(size, size)
				end
				mote.texture:SetPoint("CENTER", P.overlay, "BOTTOMLEFT", Clamp(x, 0.01, 0.99) * w, Clamp(y, 0.05, 0.99) * h)
				mote.texture:SetAlpha(mote.alpha * fadeIn * fadeOut * particleScale)
				if not mote.shown then
					mote.shown = true
					mote.texture:Show()
				end
			end
		end
	else
		P.coldAlpha = 0
		HideColdTextures()
	end

	-- Desert / volcanic heat shimmer & drifting dust motes
	local heatTarget = P.heatDesired and 1 or 0
	if heatTarget > P.heatAlpha then
		P.heatAlpha = mmin(heatTarget, P.heatAlpha + delta / 1.40)
	elseif heatTarget < P.heatAlpha then
		P.heatAlpha = mmax(heatTarget, P.heatAlpha - delta / 0.80)
	end

	if P.heatAlpha > 0.002 and heatGlowTex then
		running = true
		P.heatClock = P.heatClock + delta
		local wave = 0.5
			+ 0.30 * msin(P.heatClock * 0.45 * TWO_PI)
			+ 0.20 * msin(P.heatClock * 0.95 * TWO_PI + 1.1)
		local glowAlpha = (0.11 + 0.07 * wave) * P.heatAlpha * intensity * combatFactor
		if w ~= heatGlowW or h ~= heatGlowH then
			heatGlowW, heatGlowH = w, h
			heatGlowTex:SetSize(w * 1.04, h * 0.145)
		end
		heatGlowTex:SetAlpha(glowAlpha)
		if not heatGlowShown then
			heatGlowShown = true
			heatGlowTex:Show()
		end

		local particleScale = P.heatAlpha * intensity * combatFactor
		for i = 1, #dustParticles do
			local mote = dustParticles[i]
			mote.age = mote.age + delta
			if mote.age >= mote.duration then
				if P.heatDesired then
					ResetDustMote(mote, false)
				elseif mote.shown then
					mote.shown = false
					mote.texture:Hide()
				end
			end
			if mote.age < mote.duration then
				local p = mote.age / mote.duration
				local fadeIn = Clamp(p / 0.20, 0, 1)
				local fadeOut = Clamp((1 - p) / 0.35, 0, 1)
				local x = mote.x + mote.speedX * p
				local y = mote.y + mote.rise * p + msin(p * mote.swayFreq * TWO_PI + mote.phase) * mote.swayAmp
				local size = mote.size * uiScale
				if not mote.lastSize or mabs(size - mote.lastSize) >= 0.5 then
					mote.lastSize = size
					mote.texture:SetSize(size, size)
				end
				mote.texture:SetPoint("CENTER", P.overlay, "BOTTOMLEFT", Clamp(x, 0.01, 0.99) * w, Clamp(y, 0.02, 0.40) * h)
				mote.texture:SetAlpha(mote.alpha * fadeIn * fadeOut * particleScale)
				if not mote.shown then
					mote.shown = true
					mote.texture:Show()
				end
			end
		end
	else
		P.heatAlpha = 0
		HideHeatTextures()
	end

	return running
end

function P.StopClimate()
	P.coldDesired = false
	P.coldAlpha = 0
	P.coldPreviewUntil = 0
	P.heatDesired = false
	P.heatAlpha = 0
	P.heatPreviewUntil = 0
	climatePollAt = 0
	HideColdTextures()
	HideHeatTextures()
end
