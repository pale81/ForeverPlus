-- WorldReactions: Overlay creation & animation
local _, ns = ...
local L = ns.L
local WorldReactions = ns:GetModule("WorldReactions")
local P = ns.WorldReactionsPrivate
local ARMOR_RATTLE_SOUNDS, ArmorBlocked, BEAD_COUNT = P.ARMOR_RATTLE_SOUNDS, P.ArmorBlocked, P.BEAD_COUNT
local BEAD_ZONES, CAMPFIRE_FRAME_INTERVAL, CAMPFIRE_POLL_INTERVAL = P.BEAD_ZONES, P.CAMPFIRE_FRAME_INTERVAL, P.CAMPFIRE_POLL_INTERVAL
local CAMPFIRE_PREVIEW_DURATION, CampfireSpells, Clamp = P.CAMPFIRE_PREVIEW_DURATION, P.CampfireSpells, P.Clamp
local DROP_COUNT, EMBER_COUNT, IsGroupUnit, LOGIN_GRACE = P.DROP_COUNT, P.EMBER_COUNT, P.IsGroupUnit, P.LOGIN_GRACE
local POLL_INTERVAL, PlayFromPool, RUNNER_LANES, RecordTrackedCampfire = P.POLL_INTERVAL, P.PlayFromPool, P.RUNNER_LANES, P.RecordTrackedCampfire
local RefreshCozyFireAura, RefreshIntensityCache, RefreshOverlaySize = P.RefreshCozyFireAura, P.RefreshIntensityCache, P.RefreshOverlaySize
local TEXTURE, TRAIL_CURVES, TWO_PI, UV_BEADS, UV_EMBERS = P.TEXTURE, P.TRAIL_CURVES, P.TWO_PI, P.UV_BEADS, P.UV_EMBERS
local UV_GLOW, UV_HEADS, UV_SHEET, UV_TRAILS, WATER_DRIP_DELAY = P.UV_GLOW, P.UV_HEADS, P.UV_SHEET, P.UV_TRAILS, P.WATER_DRIP_DELAY
local WATER_DRIP_SOUNDS, WATER_DURATION, WATER_SHEET_DURATION = P.WATER_DRIP_SOUNDS, P.WATER_DURATION, P.WATER_SHEET_DURATION
local WATER_SPLASH_SOUNDS, WaterBlocked, armorState = P.WATER_SPLASH_SOUNDS, P.WaterBlocked, P.armorState
local mPI, mabs, mcos, mmax, mmin, mrandom, msin = P.mPI, P.mabs, P.mcos, P.mmax, P.mmin, P.mrandom, P.msin
local trackedFires, waterState = P.trackedFires, P.waterState

---------------------------------------------------------------------------
-- Overlay creation & animation
---------------------------------------------------------------------------

local function ResetEmber(ember, stagger)
	ember.x = 0.08 + mrandom() * 0.84
	ember.y = mrandom() * 0.035
	ember.rise = 0.14 + mrandom() * 0.14
	ember.drift = (mrandom() - 0.5) * 0.065
	ember.swayAmp = 0.008 + mrandom() * 0.014
	ember.swayFreq = 2.0 + mrandom() * 2.5
	ember.phase = mrandom() * TWO_PI
	ember.duration = 2.2 + mrandom() * 2.0
	ember.age = stagger and (mrandom() * ember.duration) or 0
	ember.size = 10 + mrandom() * 14
	ember.alpha = 0.45 + mrandom() * 0.40
	ember.lastSize = nil
	local uv = UV_EMBERS[mrandom(#UV_EMBERS)]
	ember.texture:SetTexCoord(uv[1], uv[2], uv[3], uv[4])
end

local function EnsureOverlay()
	if P.overlay then
		return P.overlay
	end
	P.overlay = CreateFrame("Frame", "ForeverPlusWorldReactions", UIParent)
	P.overlay:SetAllPoints()
	P.overlay:EnableMouse(false)
	P.overlay:SetFrameStrata("BACKGROUND")
	P.overlay:SetFrameLevel(1)
	P.overlay:SetScript("OnSizeChanged", ns.Measured("WorldReactions: resize", function()
		RefreshOverlaySize()
		if P.coldDesired or (P.coldAlpha or 0) > 0.001 then
			P.EnsureAnimationRunning()
		end
	end))
	P.overlay:Hide()
	RefreshOverlaySize()

	P.glowTexture = P.overlay:CreateTexture(nil, "ARTWORK")
	P.glowTexture:SetTexture(TEXTURE)
	P.glowTexture:SetTexCoord(UV_GLOW[1], UV_GLOW[2], UV_GLOW[3], UV_GLOW[4])
	P.glowTexture:SetBlendMode("ADD")
	P.glowTexture:SetVertexColor(1.0, 0.48, 0.14, 1.0)
	P.glowTexture:SetPoint("BOTTOM", P.overlay, "BOTTOM", 0, 0)
	P.glowTexture:Hide()
	P.glowW, P.glowH, P.glowShown = 0, 0, false

	P.emberPool = {}
	for i = 1, EMBER_COUNT do
		local tex = P.overlay:CreateTexture(nil, "ARTWORK")
		tex:SetTexture(TEXTURE)
		tex:SetBlendMode("ADD")
		tex:SetVertexColor(1.0, 0.62, 0.20, 1.0)
		tex:Hide()
		local ember = { texture = tex, shown = false }
		ResetEmber(ember, true)
		P.emberPool[i] = ember
	end

	P.sheetTexture = P.overlay:CreateTexture(nil, "ARTWORK")
	P.sheetTexture:SetTexture(TEXTURE)
	P.sheetTexture:SetTexCoord(UV_SHEET[1], UV_SHEET[2], UV_SHEET[3], UV_SHEET[4])
	P.sheetTexture:SetBlendMode("BLEND")
	P.sheetTexture:SetVertexColor(0.96, 0.99, 1.0, 1.0)
	P.sheetTexture:Hide()
	P.sheetShown = false

	P.dropPool = {}
	for i = 1, DROP_COUNT do
		local trailTex = P.overlay:CreateTexture(nil, "OVERLAY")
		trailTex:SetTexture(TEXTURE)
		trailTex:SetBlendMode("BLEND")
		trailTex:SetVertexColor(0.96, 0.99, 1.0, 1.0)
		trailTex:Hide()

		local headTex = P.overlay:CreateTexture(nil, "OVERLAY", nil, 1)
		headTex:SetTexture(TEXTURE)
		headTex:SetBlendMode("BLEND")
		headTex:SetVertexColor(0.97, 0.99, 1.0, 1.0)
		headTex:Hide()

		P.dropPool[i] = {
			texture = headTex,
			trailTexture = trailTex,
			shown = false,
			trailShown = false,
		}
	end

	P.beadPool = {}
	for i = 1, BEAD_COUNT do
		local beadTex = P.overlay:CreateTexture(nil, "OVERLAY", nil, 1)
		beadTex:SetTexture(TEXTURE)
		beadTex:SetBlendMode("BLEND")
		beadTex:SetVertexColor(0.97, 0.99, 1.0, 1.0)
		beadTex:Hide()
		P.beadPool[i] = { texture = beadTex, shown = false }
	end

	return P.overlay
end

local function HideWaterTextures()
	if P.dropPool then
		for i = 1, #P.dropPool do
			local drop = P.dropPool[i]
			if drop.shown then
				drop.shown = false
				drop.texture:Hide()
			end
			if drop.trailShown then
				drop.trailShown = false
				drop.trailTexture:Hide()
			end
		end
	end
	if P.beadPool then
		for i = 1, #P.beadPool do
			local bead = P.beadPool[i]
			if bead.shown then
				bead.shown = false
				bead.texture:Hide()
			end
		end
	end
	if P.sheetTexture and P.sheetShown then
		P.sheetShown = false
		P.sheetTexture:Hide()
	end
end

local function HideCampfireTextures()
	if P.glowTexture and P.glowShown then
		P.glowShown = false
		P.glowTexture:Hide()
	end
	if P.emberPool then
		for i = 1, #P.emberPool do
			local ember = P.emberPool[i]
			if ember.shown then
				ember.shown = false
				ember.texture:Hide()
			end
		end
	end
end

local function StopOverlay()
	P.dropsActive = false
	P.dropsElapsed = 0
	P.campfireDesired = false
	P.campfireAlpha = 0
	P.campfirePreviewUntil = 0
	P.animElapsed = 0
	if P.StopWetness then
		P.StopWetness()
	end
	if P.StopClimate then
		P.StopClimate()
	end
	if P.overlay then
		P.overlay:SetScript("OnUpdate", nil)
		HideCampfireTextures()
		HideWaterTextures()
		P.overlay:Hide()
	end
end

-- Analytical strictly-monotonic stick-slip progression on u in [0, 1] plus instantaneous speed factor.
-- Because |amp| < 1, derivative 1 + amp * sin(...) is always strictly positive (droplets hesitate, never climb upward).
local function StickSlipProgress(u, freq, phase, amp)
	local k = freq * TWO_PI
	local raw = u + (amp / k) * (mcos(phase) - mcos(k * u + phase))
	local rawEnd = 1.0 + (amp / k) * (mcos(phase) - mcos(k + phase))
	local progress = Clamp(raw / rawEnd, 0, 1)
	local speed = 1.0 + amp * msin(k * u + phase)
	return progress, speed
end

-- Normalized horizontal centerline offset cx in [-1, 1] matching wet_trail() in build_world_reactions.py.
local function TrailCenterOffset(curve, v)
	local env = Clamp(v / 0.14, 0, 1)
	env = env * env * (3.0 - 2.0 * env)
	return env * (curve[1] * msin(v * curve[2] + curve[3]) + curve[4] * msin(v * curve[5] + curve[6]))
end

local function AnimateOverlay(delta)
	local w, h, uiScale = P.cachedW, P.cachedH, P.cachedUiScale
	local intensity = P.cachedIntensity
	local stillRunning = false

	-- 1. Camera-lens water runoff: receding meniscus line, running droplets with stationary wet trails & clinging beads
	if P.dropsActive then
		P.dropsElapsed = P.dropsElapsed + delta
		local combatFactor = P.dropsCombat and 0.35 or 1.0
		local anyDrop = false

		-- Brief clear water meniscus gliding down from the top of the camera lens as you break the surface.
		if P.sheetTexture then
			local sp = P.dropsElapsed / WATER_SHEET_DURATION
			if sp < 1 then
				anyDrop = true
				local ease = 1.0 - (1.0 - sp) ^ 1.55
				local sheetHeight = h * 0.56
				-- Meniscus line sits at v = 0.34 from top (66% above bottom of sheet); starts near top edge and clears bottom.
				local waterlineY = (0.98 - 1.18 * ease) * h
				local bottomY = waterlineY - sheetHeight * 0.66
				local fadeIn = msin(Clamp(sp / 0.14, 0, 1) * mPI * 0.5)
				local fadeOut = (1.0 - sp) ^ 1.25
				local sheetCombat = P.dropsCombat and 0.24 or 1.0
				P.sheetTexture:SetSize(w * 1.04, sheetHeight)
				P.sheetTexture:SetPoint("BOTTOM", P.overlay, "BOTTOM", 0, bottomY)
				P.sheetTexture:SetAlpha(0.72 * fadeIn * fadeOut * intensity * sheetCombat)
				if not P.sheetShown then
					P.sheetShown = true
					P.sheetTexture:Show()
				end
			elseif P.sheetShown then
				P.sheetShown = false
				P.sheetTexture:Hide()
			end
		end

		-- Running camera-lens droplets with pixel-locked stationary wet trails revealed behind each head.
		for i = 1, #P.dropPool do
			local drop = P.dropPool[i]
			if drop.active then
				local t = P.dropsElapsed - drop.delay
				local trailEnd = drop.duration + drop.trailLinger
				if t >= 0 and t < trailEnd then
					anyDrop = true
					local headP = Clamp(t / drop.duration, 0, 1)
					local runT = mmax(0, t - drop.cling)
					local runDur = mmax(0.25, drop.duration - drop.cling)
					local runNorm = Clamp(runT / runDur, 0, 1)
					-- Gravity acceleration combined with strictly-monotonic stick-slip hesitation.
					local accel = runNorm ^ 1.22
					local slipProg, speed = StickSlipProgress(accel, drop.slipFreq, drop.phase, drop.slipAmp)
					local fall = drop.travel * slipProg
					local headBottomY = drop.startY - fall

					-- Natural droplet proportion: slightly fuller while clinging, mildly elongated when sliding fast.
					local clingStretch = runT <= 0 and 0.88 or (0.94 + 0.14 * Clamp(speed - 0.65, 0, 1.0))
					local shrink = 1.0 - 0.16 * headP
					local headW = drop.headW * uiScale * shrink * (1.0 / (clingStretch ^ 0.35))
					local headH = drop.headH * uiScale * shrink * clingStretch

					local trailW = drop.trailW * uiScale
					local neckY = headBottomY + (headH * 0.76) / h
					local trailDist = drop.startY - neckY
					local vFrac = Clamp(trailDist / drop.trailSpan, 0, 1)
					local curve = TRAIL_CURVES[drop.trailVariant]
					local xOffsetPx = TrailCenterOffset(curve, vFrac) * (trailW * 0.5)
					local headX = Clamp(drop.x * w + xOffsetPx, headW * 0.5, w - headW * 0.5)

					-- Render running droplet head while within its run duration.
					if t < drop.duration and headBottomY * h + headH > -10 then
						local fadeIn = Clamp(headP / 0.08, 0, 1)
						local fadeOut = headP > 0.72 and Clamp((1 - headP) / 0.28, 0, 1) or 1
						drop.texture:SetSize(headW, headH)
						drop.texture:SetPoint("BOTTOM", P.overlay, "BOTTOMLEFT", headX, headBottomY * h)
						drop.texture:SetAlpha(drop.alpha * fadeIn * fadeOut * intensity * combatFactor)
						if not drop.shown then
							drop.shown = true
							drop.texture:Show()
						end
					elseif drop.shown then
						drop.shown = false
						drop.texture:Hide()
					end

					-- Reveal stationary wet trail behind the droplet head using SetTexCoord so micro-beads stay fixed on the lens.
					local trailHeightPx = trailDist * h
					if trailHeightPx >= 4 then
						local uv = UV_TRAILS[drop.trailVariant]
						local vEnd = uv[3] + Clamp(vFrac, 0.01, 1.0) * (uv[4] - uv[3])
						drop.trailTexture:SetTexCoord(uv[1], uv[2], uv[3], vEnd)
						local trailFadeIn = Clamp((trailHeightPx - 4) / 22, 0, 1)
						local trailP = t / trailEnd
						local trailEvap = trailP > 0.52 and Clamp((1 - trailP) / 0.48, 0, 1) or 1
						drop.trailTexture:SetSize(trailW, trailHeightPx)
						drop.trailTexture:SetPoint("TOP", P.overlay, "BOTTOMLEFT", drop.x * w, drop.startY * h)
						drop.trailTexture:SetAlpha(drop.alpha * 0.82 * trailFadeIn * trailEvap * intensity * combatFactor)
						if not drop.trailShown then
							drop.trailShown = true
							drop.trailTexture:Show()
						end
					elseif drop.trailShown then
						drop.trailShown = false
						drop.trailTexture:Hide()
					end
				elseif t < 0 then
					anyDrop = true
					if drop.shown then
						drop.shown = false
						drop.texture:Hide()
					end
					if drop.trailShown then
						drop.trailShown = false
						drop.trailTexture:Hide()
					end
				else
					if drop.shown then
						drop.shown = false
						drop.texture:Hide()
					end
					if drop.trailShown then
						drop.trailShown = false
						drop.trailTexture:Hide()
					end
				end
			else
				if drop.shown then
					drop.shown = false
					drop.texture:Hide()
				end
				if drop.trailShown then
					drop.trailShown = false
					drop.trailTexture:Hide()
				end
			end
		end

		-- Clinging and slowly creeping lens beads that linger and gently evaporate on the glass.
		if P.beadPool then
			for i = 1, #P.beadPool do
				local bead = P.beadPool[i]
				if bead.active then
					local t = P.dropsElapsed - bead.delay
					if t >= 0 and t < bead.duration then
						anyDrop = true
						local p = t / bead.duration
						local fadeIn = Clamp(p / 0.10, 0, 1)
						local fadeOut = p > 0.58 and Clamp((1 - p) / 0.42, 0, 1) or 1
						local slideT = mmax(0, t - bead.cling)
						local slideNorm = Clamp(slideT / mmax(0.25, bead.duration - bead.cling), 0, 1)
						local creep = bead.creep * (slideNorm * slideNorm)
						local y = bead.startY - creep
						local shrink = 1.0 - 0.18 * Clamp((p - 0.55) / 0.45, 0, 1)
						local stretch = 1.0 + (bead.creep > 0.03 and 0.14 * slideNorm or 0)
						local bw = bead.size * uiScale * shrink
						local bh = bw * stretch
						bead.texture:SetSize(bw, bh)
						bead.texture:SetPoint("CENTER", P.overlay, "BOTTOMLEFT", bead.x * w, y * h)
						bead.texture:SetAlpha(bead.alpha * fadeIn * fadeOut * intensity * combatFactor)
						if not bead.shown then
							bead.shown = true
							bead.texture:Show()
						end
					elseif t < 0 then
						anyDrop = true
						if bead.shown then
							bead.shown = false
							bead.texture:Hide()
						end
					elseif bead.shown then
						bead.shown = false
						bead.texture:Hide()
					end
				elseif bead.shown then
					bead.shown = false
					bead.texture:Hide()
				end
			end
		end

		if anyDrop and P.dropsElapsed < WATER_DURATION + 0.7 then
			stillRunning = true
		else
			P.dropsActive = false
			HideWaterTextures()
		end
	end

	-- 2. Campfire warm bottom glow & rising embers
	local target = P.campfireDesired and 1 or 0
	if target > P.campfireAlpha then
		P.campfireAlpha = mmin(target, P.campfireAlpha + delta / 0.75)
	elseif target < P.campfireAlpha then
		P.campfireAlpha = mmax(target, P.campfireAlpha - delta / 0.40)
	end

	if P.campfireAlpha > 0.002 then
		stillRunning = true
		P.campfireClock = P.campfireClock + delta
		local breath = 0.5
			+ 0.32 * msin(P.campfireClock * 0.4 * TWO_PI)
			+ 0.18 * msin(P.campfireClock * 1.1 * TWO_PI + 1.3)
		local glowAlpha = (0.16 + 0.10 * breath) * P.campfireAlpha * intensity
		if w ~= P.glowW or h ~= P.glowH then
			P.glowW, P.glowH = w, h
			P.glowTexture:SetSize(w * 0.92, h * 0.165)
		end
		P.glowTexture:SetAlpha(glowAlpha)
		if not P.glowShown then
			P.glowShown = true
			P.glowTexture:Show()
		end

		local alphaScale = P.campfireAlpha * intensity
		for i = 1, #P.emberPool do
			local ember = P.emberPool[i]
			ember.age = ember.age + delta
			if ember.age >= ember.duration then
				if P.campfireDesired then
					ResetEmber(ember, false)
				elseif ember.shown then
					ember.shown = false
					ember.texture:Hide()
				end
			end
			if ember.age < ember.duration then
				local p = ember.age / ember.duration
				local fadeIn = Clamp(p / 0.18, 0, 1)
				local fadeOut = Clamp((1 - p) / 0.36, 0, 1)
				local flicker = 0.78 + 0.22 * msin(P.campfireClock * 7.5 + ember.phase)
				local x = ember.x + ember.drift * p + msin(p * ember.swayFreq * mPI + ember.phase) * ember.swayAmp
				local y = ember.y + ember.rise * (p * (1.15 - 0.15 * p))
				local size = ember.size * uiScale * (1.0 - 0.35 * p)

				if not ember.lastSize or mabs(size - ember.lastSize) >= 0.5 then
					ember.lastSize = size
					ember.texture:SetSize(size, size)
				end
				ember.texture:SetPoint("CENTER", P.overlay, "BOTTOMLEFT", Clamp(x, 0.02, 0.98) * w, Clamp(y, 0.01, 0.32) * h)
				ember.texture:SetAlpha(ember.alpha * fadeIn * fadeOut * flicker * alphaScale)
				if not ember.shown then
					ember.shown = true
					ember.texture:Show()
				end
			end
		end
	else
		P.campfireAlpha = 0
		HideCampfireTextures()
	end

	-- 3. Post-swim character wetness (character-area drips, campfire drying steam & wet portrait)
	if P.AnimateWetness and P.AnimateWetness(delta, w, h, uiScale, intensity) then
		stillRunning = true
	end

	-- 4. Outdoor climate reactions (cold frost in snowy zones, warm shimmer & dust in deserts)
	if P.AnimateClimate and P.AnimateClimate(delta, w, h, uiScale, intensity) then
		stillRunning = true
	end

	if not stillRunning then
		P.animElapsed = 0
		P.overlay:SetScript("OnUpdate", nil)
		if not (P.IsColdStatic and P.IsColdStatic()) then
			P.overlay:Hide()
		end
	end
end

local RunAnimateOverlay = ns.Measured("WorldReactions: animate", AnimateOverlay)
local SLOW_COLD_INTERVAL = 0.25

local function IsSlowColdOnly()
	if P.dropsActive or P.campfireDesired or (P.campfireAlpha or 0) > 0.002
		or P.wetActive or P.heatDesired or (P.heatAlpha or 0) > 0.002 then
		return false
	end
	if not (P.coldDesired and not P.coldPreviewActive and (P.coldAlpha or 0) > 0.001 and P.coldAlpha < 1) then
		return false
	end
	local combatTarget = P.inCombat and 0.35 or 1
	return P.coldCombatFactor == combatTarget
end

-- Throttle steady campfire shimmer/embers to 30 FPS (and 10-minute cold frost growth to 4 FPS)
-- without running measurement overhead on idle wait frames; keep water runoff at full frame rate.
local function OnAnimateUpdate(_, elapsed)
	local delta = ns.Number(elapsed, 0)
	if P.dropsActive then
		local step = mmin(P.animElapsed + delta, 0.1)
		P.animElapsed = 0
		RunAnimateOverlay(step)
		return
	end
	P.animElapsed = P.animElapsed + delta
	local interval = IsSlowColdOnly() and SLOW_COLD_INTERVAL or CAMPFIRE_FRAME_INTERVAL
	if P.animElapsed < interval then
		return
	end
	local step = mmin(P.animElapsed, interval > 0.1 and interval or 0.1)
	P.animElapsed = 0
	RunAnimateOverlay(step)
end

local function EnsureAnimationRunning()
	local frame = EnsureOverlay()
	RefreshOverlaySize()
	RefreshIntensityCache()
	frame:Show()
	if not frame:GetScript("OnUpdate") then
		P.animElapsed = CAMPFIRE_FRAME_INTERVAL
		frame:SetScript("OnUpdate", OnAnimateUpdate)
	end
end

P.EnsureOverlay = EnsureOverlay
P.EnsureAnimationRunning = EnsureAnimationRunning
P.StickSlipProgress = StickSlipProgress

---------------------------------------------------------------------------
-- Trigger actions (live + menu preview)
---------------------------------------------------------------------------

function WorldReactions.TriggerWater(isPreview)
	EnsureOverlay()
	P.dropsCombat = (not isPreview) and P.inCombat
	P.dropsElapsed = 0
	P.dropsActive = true

	if P.sheetTexture then
		if mrandom() < 0.5 then
			P.sheetTexture:SetTexCoord(UV_SHEET[2], UV_SHEET[1], UV_SHEET[3], UV_SHEET[4])
		else
			P.sheetTexture:SetTexCoord(UV_SHEET[1], UV_SHEET[2], UV_SHEET[3], UV_SHEET[4])
		end
		if P.sheetShown then
			P.sheetShown = false
			P.sheetTexture:Hide()
		end
	end

	for i, drop in ipairs(P.dropPool) do
		local lane = RUNNER_LANES[i] or RUNNER_LANES[((i - 1) % #RUNNER_LANES) + 1]
		local edgeOnly = lane[6]
		drop.active = (not P.dropsCombat) or edgeOnly
		drop.x = Clamp(lane[1] + (mrandom() * 2 - 1) * lane[2], 0.02, 0.98)
		drop.startY = lane[3] + mrandom() * (lane[4] - lane[3])
		-- Staggered breakaway: first wave starts right behind the receding meniscus, second wave breaks free shortly after.
		drop.delay = (i % 3 == 0) and (0.22 + mrandom() * 0.28) or (0.02 + mrandom() * 0.16)
		drop.cling = 0.04 + mrandom() * 0.20
		drop.duration = 1.75 + mrandom() * 0.85
		drop.trailLinger = 0.34 + mrandom() * 0.28
		drop.travel = 0.46 + mrandom() * 0.40
		drop.trailSpan = mmax(drop.travel * (1.02 + mrandom() * 0.16), 0.42)
		local headW = 28 + mrandom() * 18
		drop.headW = headW
		drop.headH = headW * (1.88 + mrandom() * 0.26)
		drop.trailW = headW * 1.28
		drop.slipFreq = 1.5 + mrandom() * 1.5
		drop.slipAmp = 0.26 + mrandom() * 0.18
		drop.phase = mrandom() * TWO_PI
		drop.alpha = Clamp(lane[5] + (mrandom() - 0.5) * 0.12, 0.50, 0.98)
		drop.trailVariant = ((i - 1) % #UV_TRAILS) + 1

		-- Keep lighting direction consistent (upper-left skylight) across all heads, trails and beads.
		local headUV = UV_HEADS[((i - 1) % #UV_HEADS) + 1]
		drop.texture:SetTexCoord(headUV[1], headUV[2], headUV[3], headUV[4])
		if drop.shown then
			drop.shown = false
			drop.texture:Hide()
		end
		if drop.trailShown then
			drop.trailShown = false
			drop.trailTexture:Hide()
		end
	end

	if P.beadPool then
		for i, bead in ipairs(P.beadPool) do
			local zone = BEAD_ZONES[i] or BEAD_ZONES[((i - 1) % #BEAD_ZONES) + 1]
			local edgeOnly = zone[8]
			bead.active = (not P.dropsCombat) or edgeOnly
			bead.x = Clamp(zone[1] + (mrandom() * 2 - 1) * zone[2], 0.015, 0.985)
			bead.startY = zone[3] + mrandom() * (zone[4] - zone[3])
			bead.delay = mrandom() * 0.14
			bead.cling = 0.40 + mrandom() * 0.70
			bead.duration = 1.75 + mrandom() * 1.10
			-- Roughly half cling almost in place; the other half creep slowly down a short distance.
			bead.creep = (i % 2 == 0) and (0.04 + mrandom() * 0.08) or (mrandom() * 0.012)
			bead.size = zone[5] + mrandom() * (zone[6] - zone[5])
			bead.alpha = Clamp(zone[7] + (mrandom() - 0.5) * 0.14, 0.40, 0.92)
			local beadUV = UV_BEADS[((i - 1) % #UV_BEADS) + 1]
			bead.texture:SetTexCoord(beadUV[1], beadUV[2], beadUV[3], beadUV[4])
			if bead.shown then
				bead.shown = false
				bead.texture:Hide()
			end
		end
	end

	EnsureAnimationRunning()

	P.audioGen = P.audioGen + 1
	local gen = P.audioGen
	PlayFromPool("waterSplash", WATER_SPLASH_SOUNDS, nil, P.WATER_SPLASH_FALLBACK)
	ns.After("WorldReactions: water drip", WATER_DRIP_DELAY, function()
		if gen ~= P.audioGen then
			return
		end
		if not isPreview and not (WorldReactions.db and WorldReactions.db.enabled and WorldReactions.db.waterDrops) then
			return
		end
		PlayFromPool("waterDrip", WATER_DRIP_SOUNDS, nil, P.WATER_DRIP_FALLBACK)
	end)
end

function WorldReactions.SetCampfireActive(active)
	active = active and true or false
	if active == P.campfireDesired then
		return
	end
	P.campfireDesired = active
	if active then
		EnsureOverlay()
		EnsureAnimationRunning()
	end
end

function WorldReactions.PreviewCampfire()
	local now = ns.Number(GetTime(), 0)
	P.campfirePreviewUntil = now + CAMPFIRE_PREVIEW_DURATION
	WorldReactions.SetCampfireActive(true)
	ns.After("WorldReactions: campfire preview end", CAMPFIRE_PREVIEW_DURATION + 0.05, function()
		local current = ns.Number(GetTime(), 0)
		if P.campfirePreviewUntil <= current then
			P.campfirePreviewUntil = 0
			local want = WorldReactions.db and WorldReactions.db.enabled and WorldReactions.db.campfireGlow
				and WorldReactions.IsNearCampfire(current)
			WorldReactions.SetCampfireActive(want)
		end
	end)
end

function WorldReactions.PlayArmorRattle()
	return PlayFromPool("armorRattle", ARMOR_RATTLE_SOUNDS, "PUT_DOWN_SMALL_CHAIN")
end

---------------------------------------------------------------------------
-- Events & watcher
---------------------------------------------------------------------------

local function RefreshArmorDurability(now)
	if not (WorldReactions.db and WorldReactions.db.enabled and WorldReactions.db.armorRattle) then
		return
	end
	local lowest = WorldReactions.LowestArmorDurability()
	local falling = IsFalling and IsFalling() or false
	if WorldReactions.StepArmor(armorState, lowest, falling, now or ns.Number(GetTime(), 0), ArmorBlocked()) then
		WorldReactions.PlayArmorRattle()
	end
end

local function RefreshCampfireState(now)
	if not (WorldReactions.db and WorldReactions.db.enabled and WorldReactions.db.campfireGlow) then
		if P.campfirePreviewUntil <= (now or ns.Number(GetTime(), 0)) then
			WorldReactions.SetCampfireActive(false)
		end
		return
	end
	WorldReactions.SetCampfireActive(WorldReactions.IsNearCampfire(now))
end

local function OnWatch()
	local db = WorldReactions.db
	if not (db and db.enabled) then
		return
	end
	local now = ns.Number(GetTime(), 0)

	-- Landing check for worn armor only runs while armor is actually below 30%.
	if db.armorRattle and armorState.wasWorn and IsFalling then
		local falling = IsFalling()
		if falling or armorState.fallingSince then
			if WorldReactions.StepArmor(armorState, 0, falling, now, ArmorBlocked()) then
				WorldReactions.PlayArmorRattle()
			end
		end
	end

	local wantWater = db.waterDrops
	local wantWet = db.wetCharacter or db.wetPortrait
	if wantWater or wantWet or P.wetActive then
		local submerged = IsSubmerged and IsSubmerged() or false
		local swimming = IsSwimming and IsSwimming() or false
		local blocked = WaterBlocked()
		if wantWater and (submerged or swimming or waterState.submergedSince or waterState.swimmingSince) then
			if WorldReactions.StepWater(waterState, submerged, swimming, now, blocked) then
				WorldReactions.TriggerWater(false)
			end
		end
		if P.OnWatchWetness then
			local ws = P.wetState
			if wantWet or P.wetActive or ws.submergedSince or ws.swimmingSince or (ws.wetness or 0) > 0 then
				P.OnWatchWetness(now, submerged, swimming, blocked)
			end
		end
	end

	-- Cozy Fire aura is event-driven via UNIT_AURA; only poll distance when tracked fires or a preview exist.
	if db.campfireGlow and now >= P.campfirePollAt then
		local needPoll = P.campfirePreviewUntil > 0 or #trackedFires > 0
			or (ns.HasTrackedCampfires and ns.HasTrackedCampfires())
		if needPoll then
			P.campfirePollAt = now + CAMPFIRE_POLL_INTERVAL
			RefreshCampfireState(now)
		end
	end

	if P.OnWatchClimate then
		P.OnWatchClimate(now)
	end
end

local function ResetGrace()
	local now = ns.Number(GetTime(), 0)
	waterState.graceUntil = now + LOGIN_GRACE
	waterState.submergedSince = nil
	waterState.swimmingSince = nil
	P.wetState.graceUntil = now + LOGIN_GRACE
	P.wetState.submergedSince = nil
	P.wetState.swimmingSince = nil
	P.wetState.fallingSince = nil
	P.wetState.lastWatch = now
	if P.StopWetness then
		P.StopWetness()
	end
	if P.StopClimate then
		P.StopClimate()
	end
	armorState.graceUntil = now + LOGIN_GRACE
	armorState.initialized = nil
	armorState.fallingSince = nil
end

local function OnEnteringWorld()
	P.inCombat = UnitAffectingCombat and UnitAffectingCombat("player") or false
	ResetGrace()
	RefreshCozyFireAura()
	RefreshArmorDurability(ns.Number(GetTime(), 0))
	RefreshCampfireState(ns.Number(GetTime(), 0))
	if P.RefreshClimate then
		P.RefreshClimate(ns.Number(GetTime(), 0), true)
	end
end

local function OnZoneChanged()
	if P.RefreshClimate then
		P.RefreshClimate(ns.Number(GetTime(), 0), true)
	end
end

local function OnUnitAura(_, _, unit)
	if ns.Secret(unit) or unit ~= "player" then
		return
	end
	RefreshCozyFireAura()
	RefreshCampfireState(ns.Number(GetTime(), 0))
end

local function OnSpellcastSucceeded(_, _, unit, _, spellID)
	if type(spellID) ~= "number" or ns.Secret(spellID) then
		return
	end
	local duration = CampfireSpells()[spellID]
	if not duration or not IsGroupUnit(unit) then
		return
	end
	RecordTrackedCampfire(unit, duration)
	RefreshCampfireState(ns.Number(GetTime(), 0))
end

local function OnCombatStart()
	P.inCombat = true
	RefreshCampfireState(ns.Number(GetTime(), 0))
	if P.coldDesired or (P.coldAlpha or 0) > 0.001 then
		EnsureAnimationRunning()
	end
end

local function OnCombatEnd()
	P.inCombat = false
	RefreshCozyFireAura()
	RefreshCampfireState(ns.Number(GetTime(), 0))
	if P.coldDesired or (P.coldAlpha or 0) > 0.001 then
		EnsureAnimationRunning()
	end
end

local function OnDurabilityChanged()
	RefreshArmorDurability(ns.Number(GetTime(), 0))
end

function WorldReactions.GetState()
	return {
		dropsActive = P.dropsActive,
		wetActive = P.wetActive,
		wetness = P.wetState.wetness or 0,
		wetNearFire = P.wetNearFire,
		wetPortraitShown = P.wetPortraitFrame and P.wetPortraitFrame:IsShown() or false,
		campfireDesired = P.campfireDesired,
		campfireAlpha = P.campfireAlpha,
		coldDesired = P.coldDesired and true or false,
		coldAlpha = P.coldAlpha or 0,
		heatDesired = P.heatDesired and true or false,
		heatAlpha = P.heatAlpha or 0,
		hasCozyFireAura = P.hasCozyFireAura,
		inCombat = P.inCombat,
		armorWorn = armorState.wasWorn and true or false,
		watcherActive = P.watchTicker ~= nil,
		overlayShown = P.overlay and P.overlay:IsShown() or false,
	}
end

function WorldReactions:Apply()
	local db = self.db
	local on = db.enabled and true or false
	local needCampfire = on and db.campfireGlow
	local needWet = on and (db.wetCharacter or db.wetPortrait)
	local needFireTrack = needCampfire or needWet
	local needArmor = on and db.armorRattle
	local needClimate = on and (db.coldFrost or db.desertHeat)
	local needWatch = on and (db.waterDrops or needWet or needCampfire or needArmor or needClimate)
	RefreshIntensityCache()

	self:ToggleEvent("PLAYER_ENTERING_WORLD", on, OnEnteringWorld)
	self:ToggleEvent("ZONE_CHANGED_NEW_AREA", needClimate, OnZoneChanged)
	self:ToggleEvent("PLAYER_REGEN_DISABLED", on, OnCombatStart)
	self:ToggleEvent("PLAYER_REGEN_ENABLED", on, OnCombatEnd)
	self:TogglePlayerEvent("UNIT_AURA", needFireTrack, OnUnitAura)
	self:ToggleEvent("UNIT_SPELLCAST_SUCCEEDED", needFireTrack, OnSpellcastSucceeded)
	self:ToggleEvent("UPDATE_INVENTORY_DURABILITY", needArmor, OnDurabilityChanged)
	self:ToggleEvent("PLAYER_EQUIPMENT_CHANGED", needArmor, OnDurabilityChanged)

	P.campfirePollAt = 0
	if needWatch then
		if not P.watchTicker then
			P.watchTicker = ns.NewTicker("WorldReactions: watch", POLL_INTERVAL, OnWatch)
		end
	elseif P.watchTicker then
		P.watchTicker:Cancel()
		P.watchTicker = nil
	end

	if not on then
		P.audioGen = P.audioGen + 1
		StopOverlay()
		return
	end

	P.inCombat = UnitAffectingCombat and UnitAffectingCombat("player") or false
	if needFireTrack then
		RefreshCozyFireAura()
	end
	if needCampfire then
		RefreshCampfireState(ns.Number(GetTime(), 0))
	else
		P.campfirePreviewUntil = 0
		WorldReactions.SetCampfireActive(false)
	end
	if needArmor then
		RefreshArmorDurability(ns.Number(GetTime(), 0))
	else
		armorState.wasWorn = false
		armorState.fallingSince = nil
	end
	if not db.waterDrops then
		P.audioGen = P.audioGen + 1
		P.dropsActive = false
		P.dropsElapsed = 0
		waterState.submergedSince = nil
		waterState.swimmingSince = nil
		HideWaterTextures()
	end
	if P.SyncWetOptions then
		P.SyncWetOptions()
	end
	if P.RefreshClimate then
		P.RefreshClimate(ns.Number(GetTime(), 0), true)
	end
end

function WorldReactions:OnLogin()
	ResetGrace()
	self:Apply()
end

function WorldReactions:OnOptionChanged()
	self:Apply()
end

WorldReactions.options = {
	{ key = "enabled", type = "toggle", name = L.WORLD_REACTIONS_ENABLE, desc = L.WORLD_REACTIONS_ENABLE_DESC, new = true },
	{ key = "waterDrops", type = "toggle", name = L.WORLD_REACTIONS_WATER, desc = L.WORLD_REACTIONS_WATER_DESC,
		parent = "enabled", new = true },
	{ type = "button", name = L.WORLD_REACTIONS_WATER_TEST, text = L.WORLD_REACTIONS_TEST_BUTTON,
		desc = L.WORLD_REACTIONS_WATER_TEST_DESC, func = function()
			WorldReactions.TriggerWater(true)
		end },
	{ key = "wetCharacter", type = "toggle", name = L.WORLD_REACTIONS_WET_CHAR, desc = L.WORLD_REACTIONS_WET_CHAR_DESC,
		parent = "enabled", new = true },
	{ key = "wetPortrait", type = "toggle", name = L.WORLD_REACTIONS_WET_PORTRAIT, desc = L.WORLD_REACTIONS_WET_PORTRAIT_DESC,
		parent = "enabled", new = true },
	{ type = "button", name = L.WORLD_REACTIONS_WET_TEST, text = L.WORLD_REACTIONS_TEST_BUTTON,
		desc = L.WORLD_REACTIONS_WET_TEST_DESC, func = function()
			WorldReactions.TriggerWetCharacter(true)
		end },
	{ key = "campfireGlow", type = "toggle", name = L.WORLD_REACTIONS_CAMPFIRE, desc = L.WORLD_REACTIONS_CAMPFIRE_DESC,
		parent = "enabled", new = true },
	{ type = "button", name = L.WORLD_REACTIONS_CAMPFIRE_TEST, text = L.WORLD_REACTIONS_TEST_BUTTON,
		desc = L.WORLD_REACTIONS_CAMPFIRE_TEST_DESC, func = function()
			WorldReactions.PreviewCampfire()
		end },
	{ key = "armorRattle", type = "toggle", name = L.WORLD_REACTIONS_ARMOR, desc = L.WORLD_REACTIONS_ARMOR_DESC,
		parent = "enabled", new = true },
	{ type = "button", name = L.WORLD_REACTIONS_ARMOR_TEST, text = L.WORLD_REACTIONS_TEST_BUTTON,
		desc = L.WORLD_REACTIONS_ARMOR_TEST_DESC, func = function()
			WorldReactions.PlayArmorRattle()
		end },
	{ key = "coldFrost", type = "toggle", name = L.WORLD_REACTIONS_COLD, desc = L.WORLD_REACTIONS_COLD_DESC,
		parent = "enabled", new = true },
	{ type = "button", name = L.WORLD_REACTIONS_COLD_TEST, text = L.WORLD_REACTIONS_TEST_BUTTON,
		desc = L.WORLD_REACTIONS_COLD_TEST_DESC, func = function()
			WorldReactions.PreviewCold()
		end },
	{ key = "desertHeat", type = "toggle", name = L.WORLD_REACTIONS_HEAT, desc = L.WORLD_REACTIONS_HEAT_DESC,
		parent = "enabled", new = true },
	{ type = "button", name = L.WORLD_REACTIONS_HEAT_TEST, text = L.WORLD_REACTIONS_TEST_BUTTON,
		desc = L.WORLD_REACTIONS_HEAT_TEST_DESC, func = function()
			WorldReactions.PreviewHeat()
		end },
	{ key = "intensity", type = "slider", name = L.WORLD_REACTIONS_INTENSITY, desc = L.WORLD_REACTIONS_INTENSITY_DESC,
		min = 30, max = 100, step = 5, format = function(v) return ("%d %%"):format(v) end,
		parent = "enabled", new = true },
}
