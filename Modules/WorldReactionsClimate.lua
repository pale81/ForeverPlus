-- WorldReactions: outdoor climate edge reactions (slowly growing frosted screen
-- edges & Eisblumen in snowy zones, warm sandy shimmer & dust in deserts).
local _, ns = ...
local WorldReactions = ns:GetModule("WorldReactions")
local P = ns.WorldReactionsPrivate

local Clamp, TEXTURE, TWO_PI, UV_EMBERS, UV_GLOW = P.Clamp, P.TEXTURE, P.TWO_PI, P.UV_EMBERS, P.UV_GLOW
local mabs, mmax, mmin, mrandom, msin = P.mabs, P.mmax, P.mmin, P.mrandom, P.msin
local msqrt = math.sqrt

-- Eisblumen in three layers (tools/build_world_reactions_frost.py), each with its own growth
-- mask: thin crystal lines creep out first, the feather barbs fill in behind them and the milky
-- frost veil follows last, so the frost slowly develops like on a real window pane.
-- lag: share of a piece's growth before the layer starts; alphaFrom: opacity once it starts.
local FROST_LAYERS = {
	{ file = [[Interface\AddOns\ForeverPlus\Media\WorldReactionsFrostVeil]],  sublevel = 0, lag = 0.35, alphaFrom = 0.0 },
	{ file = [[Interface\AddOns\ForeverPlus\Media\WorldReactionsFrostBarbs]], sublevel = 1, lag = 0.15, alphaFrom = 0.0 },
	{ file = [[Interface\AddOns\ForeverPlus\Media\WorldReactionsFrostStems]], sublevel = 2, lag = 0.00, alphaFrom = 0.55 },
}
-- Disc with a ragged rim (tools/build_world_reactions_frost.py); centred on the corner/edge a
-- piece grows from and enlarged over time, so a frost front creeps out and uncovers the crystals.
local FROST_MASK = [[Interface\AddOns\ForeverPlus\Media\WorldReactionsFrostMask]]
local FROST_MASK_FULL_RADIUS = 0.56 -- fully opaque inside this share of the mask's half size
-- Measured on the generated texture: crystals and rime end within 65 % of the distance to the
-- farthest texture point, so the front only needs to travel that far.
local FROST_CONTENT_REACH = 0.66
local FROST_PIXEL = 1 / 1024
local UV_FROST_CORNER_A = { FROST_PIXEL, 0.5 - FROST_PIXEL, FROST_PIXEL, 0.5 - FROST_PIXEL }
local UV_FROST_CORNER_B = { 0.5 + FROST_PIXEL, 1 - FROST_PIXEL, FROST_PIXEL, 0.5 - FROST_PIXEL }
local UV_FROST_EDGE     = { FROST_PIXEL, 0.5 - FROST_PIXEL, 0.5 + FROST_PIXEL, 1 - FROST_PIXEL }
local UV_FROST_TENDRIL  = { 0.5 + FROST_PIXEL, 1 - FROST_PIXEL, 0.5 + FROST_PIXEL, 1 - FROST_PIXEL }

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
local COLD_PREVIEW_DURATION = 8.0
local COLD_GROW_DURATION = 600.0 -- real frost takes its time: full size and opacity after 10 min
local COLD_PREVIEW_GROW_DURATION = 6.0
-- Thawing is slow as well, so brief changes (passing a campfire, a doorway) barely show.
local COLD_THAW_DURATION = 90.0
local COLD_FIRE_THAW_DURATION = 30.0
local COLD_PREVIEW_THAW_DURATION = 2.5
-- Dim in combat, but fade there and back instead of jumping (that read as blinking).
local COLD_COMBAT_DIM = 0.35
local COLD_COMBAT_FADE = 3.0
local CLIMATE_POLL_INTERVAL = 1.0
local DUST_PARTICLE_COUNT = 10

-- Staggered frosted-glass & Eisblumen layers: corners creep in first, then mid-edge
-- rime, and finally delicate tendril sprays after prolonged exposure in the snow.
-- Each texture keeps its full size; only its growth mask expands.
local COLD_FROST_SPECS = {
	-- 4 corners (1:1 aspect anchored to each screen corner so crystals never stretch on ultrawide)
	{ point = "TOPLEFT",     uv = UV_FROST_CORNER_A, flipX = false, flipY = false, xOff = 0,     startAt = 0.00, fullAt = 0.58, sizeH = 0.36, aspect = 1.00, alpha = 0.68 },
	{ point = "TOPRIGHT",    uv = UV_FROST_CORNER_B, flipX = true,  flipY = false, xOff = 0,     startAt = 0.05, fullAt = 0.64, sizeH = 0.35, aspect = 1.00, alpha = 0.66 },
	{ point = "BOTTOMLEFT",  uv = UV_FROST_CORNER_B, flipX = false, flipY = true,  xOff = 0,     startAt = 0.08, fullAt = 0.68, sizeH = 0.34, aspect = 1.00, alpha = 0.64 },
	{ point = "BOTTOMRIGHT", uv = UV_FROST_CORNER_A, flipX = true,  flipY = true,  xOff = 0,     startAt = 0.03, fullAt = 0.62, sizeH = 0.35, aspect = 1.00, alpha = 0.66 },
	-- 2 mid-edge frosted rims & ice-fern sprigs
	{ point = "TOP",         uv = UV_FROST_EDGE,     flipX = false, flipY = false, xOff = -0.14, startAt = 0.24, fullAt = 0.82, sizeH = 0.20, aspect = 1.75, alpha = 0.52 },
	{ point = "BOTTOM",      uv = UV_FROST_EDGE,     flipX = true,  flipY = true,  xOff = 0.14,  startAt = 0.30, fullAt = 0.88, sizeH = 0.19, aspect = 1.75, alpha = 0.48 },
	-- 2 late-stage delicate Eisblumen tendril sprays
	{ point = "TOP",         uv = UV_FROST_TENDRIL,  flipX = false, flipY = false, xOff = 0.18,  startAt = 0.50, fullAt = 1.00, sizeH = 0.24, aspect = 1.15, alpha = 0.56 },
	{ point = "BOTTOM",      uv = UV_FROST_TENDRIL,  flipX = true,  flipY = true,  xOff = -0.18, startAt = 0.56, fullAt = 1.00, sizeH = 0.22, aspect = 1.15, alpha = 0.52 },
}

P.coldDesired = false
P.coldAlpha = 0
P.coldCombatFactor = 1
P.coldPreviewUntil = 0
P.coldPreviewActive = false
P.coldPreviewThaw = false

P.heatDesired = false
P.heatAlpha = 0
P.heatClock = 0
P.heatPreviewUntil = 0

local climatePollAt = 0
local cachedMapID = nil

local coldFrostRegions
local coldLastAlpha, coldLastCombat, coldLastIntensity, coldLastW, coldLastH

local heatGlowTex, dustParticles
local heatGlowShown = false
local heatGlowW, heatGlowH = 0, 0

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
	if coldFrostRegions then
		return
	end
	local overlay = P.EnsureOverlay()
	coldFrostRegions = {}
	for i = 1, #COLD_FROST_SPECS do
		local spec = COLD_FROST_SPECS[i]
		local uv = spec.uv
		local u1, u2 = uv[1], uv[2]
		local v1, v2 = uv[3], uv[4]
		if spec.flipX then u1, u2 = u2, u1 end
		if spec.flipY then v1, v2 = v2, v1 end
		local layers = {}
		for j = 1, #FROST_LAYERS do
			local def = FROST_LAYERS[j]
			local tex = overlay:CreateTexture(nil, "ARTWORK", nil, def.sublevel)
			tex:SetTexture(def.file)
			tex:SetTexCoord(u1, u2, v1, v2)
			tex:SetBlendMode("BLEND")
			tex:SetVertexColor(1.0, 1.0, 1.0, 1.0)
			tex:SetPoint(spec.point, overlay, spec.point, 0, 0)
			local mask = overlay:CreateMaskTexture()
			mask:SetTexture(FROST_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
			mask:SetPoint("CENTER", tex, spec.point, 0, 0)
			mask:SetSize(1, 1)
			tex:AddMaskTexture(mask)
			tex:Hide()
			layers[j] = { def = def, texture = tex, mask = mask, shown = false, lastMask = 1, lastAlpha = nil }
		end
		coldFrostRegions[i] = {
			layers = layers,
			spec = spec,
			lastW = 0,
			lastH = 0,
			lastOffX = nil,
		}
	end
	P.coldFrostRegions = coldFrostRegions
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

local function HideRegion(region)
	for j = 1, #region.layers do
		local layer = region.layers[j]
		if layer.shown then
			layer.shown = false
			layer.lastAlpha = nil
			layer.texture:Hide()
		end
	end
end

local function ClearColdRenderCache()
	coldLastAlpha, coldLastCombat, coldLastIntensity, coldLastW, coldLastH = nil, nil, nil, nil, nil
end

local function HideColdTextures()
	ClearColdRenderCache()
	if not coldFrostRegions then
		return
	end
	for i = 1, #coldFrostRegions do
		HideRegion(coldFrostRegions[i])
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
		if active and P.coldAlpha > 0.001 and coldLastIntensity ~= P.cachedIntensity then
			P.EnsureAnimationRunning()
		end
		return
	end
	P.coldDesired = active
	if active then
		EnsureColdRegions()
		P.EnsureAnimationRunning()
	elseif P.coldAlpha > 0.001 then
		P.EnsureAnimationRunning()
	end
end

function P.IsColdStatic()
	return P.coldDesired and P.coldAlpha > 0.001 and coldFrostRegions ~= nil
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

	if not wantColdPreview then
		P.coldPreviewActive = false
	end
	SetColdActive(wantColdPreview or (needCold and climate == "cold"))
	SetHeatActive(wantHeatPreview or (needHeat and climate == "heat"))
end

function WorldReactions.PreviewCold()
	local now = ns.Number(GetTime(), 0)
	P.coldPreviewUntil = now + COLD_PREVIEW_DURATION
	P.coldPreviewActive = true
	P.coldAlpha = 0
	EnsureColdRegions()
	P.coldDesired = true
	P.EnsureAnimationRunning()
	ns.After("WorldReactions: cold preview end", COLD_PREVIEW_DURATION + 0.05, function()
		local current = ns.Number(GetTime(), 0)
		if P.coldPreviewUntil <= current then
			P.coldPreviewUntil = 0
			P.coldPreviewActive = false
			P.coldPreviewThaw = true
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

	-- Frosted screen edges & slowly growing Eisblumen in snowy zones
	local coldTarget = P.coldDesired and 1 or 0
	if coldTarget > P.coldAlpha then
		P.coldPreviewThaw = false
		local growDuration = P.coldPreviewActive and COLD_PREVIEW_GROW_DURATION or COLD_GROW_DURATION
		P.coldAlpha = mmin(coldTarget, P.coldAlpha + delta / growDuration)
	elseif coldTarget < P.coldAlpha then
		local nearFire = P.campfireDesired or P.hasCozyFireAura
		local thawDuration = nearFire and COLD_FIRE_THAW_DURATION or COLD_THAW_DURATION
		if P.coldPreviewThaw then
			thawDuration = COLD_PREVIEW_THAW_DURATION
		end
		P.coldAlpha = mmax(coldTarget, P.coldAlpha - delta / thawDuration)
	end
	local combatTarget = P.inCombat and COLD_COMBAT_DIM or 1
	if P.coldCombatFactor < combatTarget then
		P.coldCombatFactor = mmin(combatTarget, P.coldCombatFactor + delta / COLD_COMBAT_FADE)
	elseif P.coldCombatFactor > combatTarget then
		P.coldCombatFactor = mmax(combatTarget, P.coldCombatFactor - delta / COLD_COMBAT_FADE)
	end

	-- While cold is changing keep animating; once settled at full frost stop OnUpdate
	-- while keeping the static frost textures visible.
	local coldChanging = P.coldAlpha ~= coldTarget or P.coldCombatFactor ~= combatTarget
	if (P.coldDesired or P.coldAlpha > 0.001) and coldFrostRegions then
		if coldChanging then
			running = true
		end
		if coldLastAlpha ~= P.coldAlpha or coldLastCombat ~= P.coldCombatFactor
			or coldLastIntensity ~= intensity or coldLastW ~= w or coldLastH ~= h then
			coldLastAlpha, coldLastCombat, coldLastIntensity, coldLastW, coldLastH =
				P.coldAlpha, P.coldCombatFactor, intensity, w, h
			local overallScale = intensity * P.coldCombatFactor
			for i = 1, #coldFrostRegions do
				local region = coldFrostRegions[i]
				local spec = region.spec
				local span = spec.fullAt - spec.startAt
				local growth = span > 0 and Clamp((P.coldAlpha - spec.startAt) / span, 0, 1) or 0
				local targetH = h * spec.sizeH
				local targetW = targetH * spec.aspect
				if growth > 0.002 then
					local sized = mabs(targetW - region.lastW) >= 0.5 or mabs(targetH - region.lastH) >= 0.5
					if sized then
						region.lastW = targetW
						region.lastH = targetH
					end
					local moved = false
					if spec.xOff ~= 0 then
						local offX = w * spec.xOff
						if not region.lastOffX or mabs(offX - region.lastOffX) >= 0.5 then
							region.lastOffX = offX
							moved = true
						end
					end
					-- Farthest texture point from the growth origin (corner, or middle of the edge)
					local reachX = targetW
					if spec.point == "TOP" or spec.point == "BOTTOM" then
						reachX = targetW * 0.5
					end
					local fullMask = 2 * msqrt(reachX * reachX + targetH * targetH) * FROST_CONTENT_REACH
						/ FROST_MASK_FULL_RADIUS
					for j = 1, #region.layers do
						local layer = region.layers[j]
						local def = layer.def
						local tex = layer.texture
						if sized then
							tex:SetSize(targetW, targetH)
						end
						if moved then
							tex:SetPoint(spec.point, P.overlay, spec.point, region.lastOffX, 0)
						end
						local lg = Clamp((growth - def.lag) / (1 - def.lag), 0, 1)
						if lg > 0.002 then
							-- The front creeps out at an even pace; opacity builds up slowly behind it.
							local maskSize = mmax(1, fullMask * lg)
							if mabs(maskSize - layer.lastMask) >= 0.5 then
								layer.lastMask = maskSize
								layer.mask:SetSize(maskSize, maskSize)
							end
							local start = Clamp(lg / 0.04, 0, 1)
							local build = lg * lg * (3 - 2 * lg)
							local opacity = (def.alphaFrom + (1 - def.alphaFrom) * build) * start * start * (3 - 2 * start)
							local alpha = spec.alpha * opacity * overallScale
							if not layer.lastAlpha or mabs(alpha - layer.lastAlpha) >= 0.001 then
								layer.lastAlpha = alpha
								tex:SetAlpha(alpha)
							end
							if not layer.shown then
								layer.shown = true
								tex:Show()
							end
						elseif layer.shown then
							layer.shown = false
							layer.lastAlpha = nil
							tex:Hide()
						end
					end
				else
					HideRegion(region)
				end
			end
		end
	else
		P.coldAlpha = 0
		P.coldPreviewThaw = false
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
	P.coldPreviewActive = false
	P.coldPreviewThaw = false
	P.coldCombatFactor = 1
	P.heatDesired = false
	P.heatAlpha = 0
	P.heatPreviewUntil = 0
	climatePollAt = 0
	HideColdTextures()
	HideHeatTextures()
end
