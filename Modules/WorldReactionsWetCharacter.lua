-- WorldReactions: post-swim character wetness (subtle character-area drips,
-- circular-masked wet player portrait, fading drip audio & faster campfire drying).
local _, ns = ...
local WorldReactions = ns:GetModule("WorldReactions")
local P = ns.WorldReactionsPrivate

local Clamp, PlayFromPool, SUBMERGED_MIN, SWIM_MIN = P.Clamp, P.PlayFromPool, P.SUBMERGED_MIN, P.SWIM_MIN
local TEXTURE, TWO_PI, UV_BEADS, UV_EMBERS, UV_GLOW = P.TEXTURE, P.TWO_PI, P.UV_BEADS, P.UV_EMBERS, P.UV_GLOW
local UV_HEADS, WATER_DRIP_FALLBACK, WATER_DRIP_SOUNDS = P.UV_HEADS, P.WATER_DRIP_FALLBACK, P.WATER_DRIP_SOUNDS
local WATER_SHAKE_SOUNDS = P.WATER_SHAKE_SOUNDS
local WET_CAMPFIRE_MULT, WET_DURATION, WET_JUMP_COOLDOWN = P.WET_CAMPFIRE_MULT, P.WET_DURATION, P.WET_JUMP_COOLDOWN
local WET_JUMP_MIN_AIRTIME, WET_JUMP_SHED, WET_MOVE_MULT = P.WET_JUMP_MIN_AIRTIME, P.WET_JUMP_SHED, P.WET_MOVE_MULT
local WET_PREVIEW_DURATION = P.WET_PREVIEW_DURATION
local mPI, mabs, mmax, mmin, mrandom, msin = P.mPI, P.mabs, P.mmax, P.mmin, P.mrandom, P.msin
local wetState = P.wetState

local CHAR_DROP_COUNT = 9
local STEAM_COUNT = 4
local PORTRAIT_RUNNER_COUNT = 3
local PORTRAIT_BEAD_COUNT = 4
local CAMERA_SAMPLE_INTERVAL = 0.20

local PORTRAIT_MASK_ATLAS = "UI-HUD-UnitFrame-Player-Portrait-Mask"
local PORTRAIT_MASK_FALLBACK = [[Interface\CHARACTERFRAME\TempPortraitAlphaMask]]

local charDropPool, steamPool
local wetPortraitFrame, portraitSheen, portraitRunners, portraitBeads
local portraitSheenShown = false
local charSpawnTimer = 0
local steamSpawnTimer = 0
local cameraSampleAt = 0
local cachedZoom, cachedShoulder, cachedPitchPad, cachedMounted = nil, 0, 0, false
local cachedBox = {}
local hasCachedBox = false

---------------------------------------------------------------------------
-- Pure state machine & camera geometry (exposed for deterministic tests)
---------------------------------------------------------------------------

-- Advances post-swim wetness state. Returns wetness (0..1), drying (bool), shakeBurst (bool).
function WorldReactions.StepWetness(state, submerged, swimming, moving, falling, nearFire, now, dt, blocked)
	if blocked then
		state.submergedSince = nil
		state.swimmingSince = nil
		state.fallingSince = nil
		state.soaked = false
		state.wetness = 0
		state.lastWatch = now
		return 0, false, false
	end

	if state.graceUntil and now < state.graceUntil then
		state.submergedSince = submerged and (state.submergedSince or now) or nil
		state.swimmingSince = swimming and (state.swimmingSince or now) or nil
		state.fallingSince = nil
		state.soaked = false
		state.wetness = 0
		state.lastWatch = now
		return 0, false, false
	end

	local stepDt = dt
	if stepDt == nil then
		stepDt = state.lastWatch and Clamp(now - state.lastWatch, 0, 1.0) or 0
	end
	state.lastWatch = now

	local justBecameWet = false
	if submerged then
		state.submergedSince = state.submergedSince or now
		if now - state.submergedSince >= SUBMERGED_MIN then
			state.soaked = true
			state.wetness = 1.0
		end
	elseif state.submergedSince then
		if now - state.submergedSince >= SUBMERGED_MIN then
			state.soaked = true
			state.wetness = 1.0
			justBecameWet = true
		end
		state.submergedSince = nil
	end

	if swimming then
		state.swimmingSince = state.swimmingSince or now
		if now - state.swimmingSince >= SWIM_MIN then
			state.soaked = true
			state.wetness = 1.0
		end
	elseif state.swimmingSince then
		if now - state.swimmingSince >= SWIM_MIN then
			state.soaked = true
			state.wetness = 1.0
			justBecameWet = true
		end
		state.swimmingSince = nil
	end

	if submerged or swimming then
		-- Re-entering water while still damp immediately refreshes wetness and pauses drying.
		if (state.wetness or 0) > 0 then
			state.soaked = true
			state.wetness = 1.0
		end
		state.fallingSince = nil
		return state.wetness or 0, false, false
	end

	local current = state.wetness or 0
	if current <= 0 then
		state.soaked = false
		state.fallingSince = nil
		return 0, false, false
	end

	-- On the exact transition tick out of water, start drying cleanly at full wetness.
	if justBecameWet then
		state.fallingSince = nil
		return current, true, false
	end

	local shakeBurst = false
	if falling then
		state.fallingSince = state.fallingSince or now
	elseif state.fallingSince then
		if now - state.fallingSince >= WET_JUMP_MIN_AIRTIME
			and (not state.lastShake or now - state.lastShake >= WET_JUMP_COOLDOWN)
		then
			shakeBurst = true
			state.lastShake = now
		end
		state.fallingSince = nil
	end

	local duration = state.duration or WET_DURATION
	local rate = (1.0 / mmax(duration, 1.0))
		* (nearFire and WET_CAMPFIRE_MULT or 1.0)
		* (moving and WET_MOVE_MULT or 1.0)
	local nextWet = current - rate * mmax(stepDt, 0) - (shakeBurst and WET_JUMP_SHED or 0)
	if nextWet <= 0.001 then
		state.wetness = 0
		state.soaked = false
		state.duration = nil
		return 0, false, shakeBurst
	end
	state.wetness = nextWet
	return nextWet, true, shakeBurst
end

-- Approximates the player character's 2D screen band from camera zoom and ActionCam CVars.
-- Returns nil in first-person or at very far zoom where center drips would look detached.
function WorldReactions.ComputeCharacterDripBox(w, h, zoom, shoulder, pitchPad, mounted, out)
	local z = ns.Number(zoom)
	if not z or z <= 1.25 or z >= 26 then
		return nil
	end
	local aspect = (w and h and h > 0) and Clamp((w / h) / (16 / 9), 0.75, 1.35) or 1.0
	local zoomScale = Clamp(9.0 / mmax(z, 2.5), 0.42, 1.55)
	local sh = Clamp(ns.Number(shoulder, 0), -2.5, 2.5)
	local pad = Clamp(ns.Number(pitchPad, 0), 0, 0.5)
	local cx = Clamp(0.50 - (sh * 0.042) / aspect, 0.24, 0.76)
	local cy = Clamp(0.50 - pad * 0.16 + (mounted and 0.024 or 0), 0.28, 0.68)
	local halfW = (0.034 * zoomScale * (mounted and 1.20 or 1.0)) / aspect
	local topY = Clamp(cy + 0.078 * zoomScale, 0.16, 0.88)
	local bottomY = Clamp(cy - 0.118 * zoomScale, 0.06, topY - 0.06)

	local box = out or {}
	box.cx = cx
	box.cy = cy
	box.halfW = halfW
	box.topY = topY
	box.bottomY = bottomY
	box.zoomScale = zoomScale
	box.mountFactor = mounted and 0.55 or 1.0
	return box
end

---------------------------------------------------------------------------
-- Character-area drip & steam regions (on ForeverPlusWorldReactions overlay)
---------------------------------------------------------------------------

local function EnsureWetCharacterRegions()
	if charDropPool then
		return
	end
	local overlay = P.EnsureOverlay()
	charDropPool = {}
	for i = 1, CHAR_DROP_COUNT do
		local tex = overlay:CreateTexture(nil, "OVERLAY", nil, 1)
		tex:SetTexture(TEXTURE)
		tex:SetBlendMode("BLEND")
		tex:SetVertexColor(0.88, 0.96, 1.0, 1.0)
		tex:Hide()
		charDropPool[i] = {
			texture = tex,
			active = false,
			shown = false,
		}
	end

	steamPool = {}
	for i = 1, STEAM_COUNT do
		local tex = overlay:CreateTexture(nil, "ARTWORK")
		tex:SetTexture(TEXTURE)
		local uv = UV_EMBERS[4]
		tex:SetTexCoord(uv[1], uv[2], uv[3], uv[4])
		tex:SetBlendMode("ADD")
		tex:SetVertexColor(0.86, 0.94, 1.0, 1.0)
		tex:Hide()
		steamPool[i] = {
			texture = tex,
			active = false,
			shown = false,
		}
	end

	P.charDropPool = charDropPool
	P.steamPool = steamPool
end

local function HideCharWetRegions()
	if charDropPool then
		for i = 1, #charDropPool do
			local drop = charDropPool[i]
			drop.active = false
			if drop.shown then
				drop.shown = false
				drop.texture:Hide()
			end
		end
	end
	if steamPool then
		for i = 1, #steamPool do
			local wisp = steamPool[i]
			wisp.active = false
			if wisp.shown then
				wisp.shown = false
				wisp.texture:Hide()
			end
		end
	end
end

local function SpawnCharDrop(isShake)
	if not charDropPool then
		return false
	end
	local slot
	for i = 1, #charDropPool do
		if not charDropPool[i].active then
			slot = charDropPool[i]
			break
		end
	end
	if not slot then
		return false
	end
	slot.active = true
	slot.age = 0
	slot.duration = isShake and (0.48 + mrandom() * 0.24) or (0.58 + mrandom() * 0.34)
	slot.xNorm = (mrandom() * 2 - 1)
	slot.yStartFrac = 0.25 + mrandom() * 0.72
	slot.fallFrac = 0.52 + mrandom() * 0.44
	local sideSign = slot.xNorm >= 0 and 1 or -1
	slot.drift = isShake
		and (sideSign * (0.012 + mrandom() * 0.018))
		or ((mrandom() - 0.5) * 0.008)
	slot.isBead = (mrandom() < 0.32)
	slot.baseSize = slot.isBead and (5.0 + mrandom() * 2.8) or (5.5 + mrandom() * 3.0)
	slot.alpha = isShake and (0.52 + mrandom() * 0.22) or (0.38 + mrandom() * 0.26)
	slot.lastW = nil
	slot.lastH = nil
	local uv = slot.isBead and UV_BEADS[3] or UV_HEADS[2]
	slot.texture:SetTexCoord(uv[1], uv[2], uv[3], uv[4])
	return true
end

local function SpawnSteamWisp()
	if not steamPool then
		return false
	end
	local slot
	for i = 1, #steamPool do
		if not steamPool[i].active then
			slot = steamPool[i]
			break
		end
	end
	if not slot then
		return false
	end
	slot.active = true
	slot.age = 0
	slot.duration = 1.35 + mrandom() * 0.85
	slot.xNorm = (mrandom() * 2 - 1) * 0.85
	slot.yStartFrac = 0.35 + mrandom() * 0.40
	slot.rise = 0.06 + mrandom() * 0.06
	slot.swayAmp = 0.004 + mrandom() * 0.007
	slot.phase = mrandom() * TWO_PI
	slot.size = 24 + mrandom() * 18
	slot.alpha = 0.11 + mrandom() * 0.07
	slot.lastSize = nil
	return true
end

---------------------------------------------------------------------------
-- Wet player portrait overlay (circular-masked child of PlayerFrameContainer)
---------------------------------------------------------------------------

local function ShowsOwnPortrait()
	local unit = PlayerFrame and PlayerFrame.unit
	return not ns.Secret(unit) and unit == "player"
end

local function PortraitVisible()
	if not (ShowsOwnPortrait() and PlayerFrame.IsShown and PlayerFrame:IsShown()) then
		return false
	end
	if PlayerFrame.GetEffectiveAlpha and ns.Number(PlayerFrame:GetEffectiveAlpha(), 1) <= 0.05 then
		return false
	end
	return true
end

local function ResetPortraitRunner(runner, stagger)
	runner.x = 0.22 + mrandom() * 0.56
	runner.startY = 0.72 + mrandom() * 0.20
	runner.travel = 0.42 + mrandom() * 0.28
	runner.duration = 2.6 + mrandom() * 2.0
	runner.age = stagger and (mrandom() * runner.duration) or 0
	runner.slipFreq = 1.4 + mrandom() * 1.4
	runner.slipAmp = 0.30 + mrandom() * 0.18
	runner.phase = mrandom() * TWO_PI
	runner.width = 5.5 + mrandom() * 2.5
	runner.height = runner.width * 1.80
	runner.alpha = 0.62 + mrandom() * 0.24
end

local function ResetPortraitBeads()
	if not portraitBeads then
		return
	end
	local slots = {
		{ 0.24, 0.74, 7.5, 1 },
		{ 0.76, 0.70, 6.8, 2 },
		{ 0.34, 0.34, 6.0, 3 },
		{ 0.68, 0.36, 7.0, 4 },
	}
	for i = 1, #portraitBeads do
		local bead = portraitBeads[i]
		local spec = slots[i] or slots[1]
		bead.x = Clamp(spec[1] + (mrandom() - 0.5) * 0.08, 0.16, 0.84)
		bead.y = Clamp(spec[2] + (mrandom() - 0.5) * 0.08, 0.18, 0.84)
		bead.size = spec[3] + (mrandom() - 0.5) * 1.4
		bead.alpha = 0.58 + mrandom() * 0.26
		bead.evapStart = 0.15 + (i - 1) * 0.14
		local uv = UV_BEADS[spec[4]] or UV_BEADS[1]
		bead.texture:SetTexCoord(uv[1], uv[2], uv[3], uv[4])
	end
end

local function EnsureWetPortrait()
	if wetPortraitFrame then
		return wetPortraitFrame
	end
	local container = PlayerFrame and PlayerFrame.PlayerFrameContainer
	local portrait = container and container.PlayerPortrait
	if not (container and portrait) then
		return nil
	end

	local frame = CreateFrame("Frame", "ForeverPlusWetPortrait", container)
	frame:SetAllPoints(portrait)
	frame:EnableMouse(false)
	if container.GetFrameLevel then
		frame:SetFrameLevel(ns.Number(container:GetFrameLevel(), 1) + 2)
	end
	frame:Hide()

	local mask
	if frame.CreateMaskTexture then
		mask = frame:CreateMaskTexture()
		mask:SetAllPoints(frame)
		if mask.SetAtlas then
			mask:SetAtlas(PORTRAIT_MASK_ATLAS)
		elseif mask.SetTexture then
			mask:SetTexture(PORTRAIT_MASK_FALLBACK)
		end
	else
		mask = container.PlayerPortraitMask
	end

	local function ApplyMask(tex)
		if mask and tex.AddMaskTexture then
			tex:AddMaskTexture(mask)
		end
	end

	portraitSheen = frame:CreateTexture(nil, "ARTWORK", nil, 0)
	portraitSheen:SetTexture(TEXTURE)
	portraitSheen:SetTexCoord(UV_GLOW[1], UV_GLOW[2], UV_GLOW[3], UV_GLOW[4])
	portraitSheen:SetBlendMode("ADD")
	portraitSheen:SetVertexColor(0.62, 0.88, 1.0, 1.0)
	portraitSheen:SetAllPoints(frame)
	portraitSheen:Hide()
	ApplyMask(portraitSheen)
	portraitSheenShown = false

	portraitRunners = {}
	local runnerUV = UV_HEADS[2]
	for i = 1, PORTRAIT_RUNNER_COUNT do
		local tex = frame:CreateTexture(nil, "OVERLAY", nil, 1)
		tex:SetTexture(TEXTURE)
		tex:SetTexCoord(runnerUV[1], runnerUV[2], runnerUV[3], runnerUV[4])
		tex:SetBlendMode("BLEND")
		tex:SetVertexColor(0.94, 0.99, 1.0, 1.0)
		tex:Hide()
		ApplyMask(tex)
		local runner = { texture = tex, shown = false }
		ResetPortraitRunner(runner, true)
		portraitRunners[i] = runner
	end

	portraitBeads = {}
	for i = 1, PORTRAIT_BEAD_COUNT do
		local tex = frame:CreateTexture(nil, "OVERLAY", nil, 1)
		tex:SetTexture(TEXTURE)
		tex:SetBlendMode("BLEND")
		tex:SetVertexColor(0.96, 0.99, 1.0, 1.0)
		tex:Hide()
		ApplyMask(tex)
		portraitBeads[i] = { texture = tex, shown = false }
	end
	ResetPortraitBeads()

	wetPortraitFrame = frame
	P.wetPortraitFrame = frame
	P.portraitRunners = portraitRunners
	P.portraitBeads = portraitBeads
	return frame
end

local function HideWetPortrait()
	if portraitSheen and portraitSheenShown then
		portraitSheenShown = false
		portraitSheen:Hide()
	end
	if portraitRunners then
		for i = 1, #portraitRunners do
			local runner = portraitRunners[i]
			if runner.shown then
				runner.shown = false
				runner.texture:Hide()
			end
		end
	end
	if portraitBeads then
		for i = 1, #portraitBeads do
			local bead = portraitBeads[i]
			if bead.shown then
				bead.shown = false
				bead.texture:Hide()
			end
		end
	end
	if wetPortraitFrame and wetPortraitFrame:IsShown() then
		wetPortraitFrame:Hide()
	end
end

---------------------------------------------------------------------------
-- Camera sampling, animation & watcher integration
---------------------------------------------------------------------------

local function RefreshCameraSample(now, force)
	if not force and now < cameraSampleAt then
		return
	end
	cameraSampleAt = now + CAMERA_SAMPLE_INTERVAL
	cachedZoom = GetCameraZoom and ns.Number(GetCameraZoom()) or nil
	cachedShoulder = GetCVar and ns.Number(GetCVar("test_cameraOverShoulder"), 0) or 0
	cachedPitchPad = GetCVar and ns.Number(GetCVar("test_cameraDynamicPitchBaseFovPad"), 0) or 0
	cachedMounted = IsMounted and IsMounted() and true or false
end

local function AnimatePortrait(delta, wetness, intensity)
	local db = WorldReactions.db
	local wantPortrait = P.wetPreview or (db and db.enabled and db.wetPortrait)
	if not wantPortrait or wetness <= 0.002 or not PortraitVisible() then
		HideWetPortrait()
		return false
	end

	local frame = EnsureWetPortrait()
	if not frame then
		return false
	end
	local pw, ph = frame:GetSize()
	pw, ph = ns.Number(pw), ns.Number(ph)
	if not pw or pw < 20 or not ph or ph < 20 then
		pw, ph = 60, 60
	end
	local scale = mmin(pw, ph) / 60

	if not frame:IsShown() then
		frame:Show()
	end

	-- Soft cool wet-glass sheen inside the circular portrait mask.
	portraitSheen:SetAlpha(0.22 * (wetness ^ 0.8) * intensity)
	if not portraitSheenShown then
		portraitSheenShown = true
		portraitSheen:Show()
	end

	-- Slowly sliding micro-droplets on the portrait.
	local stickSlip = P.StickSlipProgress
	for i = 1, #portraitRunners do
		local runner = portraitRunners[i]
		runner.age = runner.age + delta
		if runner.age >= runner.duration then
			if wetness > 0.16 then
				ResetPortraitRunner(runner, false)
			elseif runner.shown then
				runner.shown = false
				runner.texture:Hide()
			end
		end
		if runner.age < runner.duration then
			local u = Clamp(runner.age / runner.duration, 0, 1)
			local prog = stickSlip and stickSlip(u, runner.slipFreq, runner.phase, runner.slipAmp) or u
			local y = runner.startY - runner.travel * prog
			local fadeIn = Clamp(u / 0.14, 0, 1)
			local fadeOut = u > 0.65 and Clamp((1 - u) / 0.35, 0, 1) or 1
			runner.texture:SetSize(runner.width * scale, runner.height * scale)
			runner.texture:SetPoint("CENTER", frame, "BOTTOMLEFT", runner.x * pw, y * ph)
			runner.texture:SetAlpha(runner.alpha * fadeIn * fadeOut * (wetness ^ 0.6) * intensity)
			if not runner.shown then
				runner.shown = true
				runner.texture:Show()
			end
		end
	end

	-- Clinging micro-beads that gradually shrink and evaporate as wetness falls.
	for i = 1, #portraitBeads do
		local bead = portraitBeads[i]
		local life = Clamp((wetness - bead.evapStart) / (1.0 - bead.evapStart), 0, 1)
		if life > 0.02 then
			local sz = bead.size * scale * (0.62 + 0.38 * life)
			bead.texture:SetSize(sz, sz)
			bead.texture:SetPoint("CENTER", frame, "BOTTOMLEFT", bead.x * pw, bead.y * ph)
			bead.texture:SetAlpha(bead.alpha * life * intensity)
			if not bead.shown then
				bead.shown = true
				bead.texture:Show()
			end
		elseif bead.shown then
			bead.shown = false
			bead.texture:Hide()
		end
	end

	return true
end

function P.AnimateWetness(delta, w, h, uiScale, intensity)
	local wetness = wetState.wetness or 0
	if not P.wetActive or wetness <= 0.001 then
		P.wetActive = false
		P.wetPreview = false
		HideCharWetRegions()
		HideWetPortrait()
		return false
	end

	local now = ns.Number(GetTime(), 0)
	local db = WorldReactions.db
	local wantChar = P.wetPreview or (db and db.enabled and db.wetCharacter)
	local wantPortrait = P.wetPreview or (db and db.enabled and db.wetPortrait)
	if not wantChar and not wantPortrait then
		P.wetActive = false
		P.wetPreview = false
		HideCharWetRegions()
		HideWetPortrait()
		return false
	end

	-- Decay preview wetness directly in the animation loop so preview works even if the watcher pauses.
	if P.wetPreview then
		local nearFire = WorldReactions.IsNearCampfire(now)
		P.wetNearFire = nearFire
		local rate = (1.0 / WET_PREVIEW_DURATION) * (nearFire and WET_CAMPFIRE_MULT or 1.0)
		wetness = wetness - rate * delta
		if wetness <= 0.001 then
			wetState.wetness = 0
			P.wetActive = false
			P.wetPreview = false
			HideCharWetRegions()
			HideWetPortrait()
			return false
		end
		wetState.wetness = wetness
	end

	local anyVisible = false

	-- 1. Character-area drips & campfire drying steam (suppressed in combat, first-person, and far zoom).
	if wantChar and not P.inCombat then
		RefreshCameraSample(now, false)
		local box = WorldReactions.ComputeCharacterDripBox(w, h, cachedZoom, cachedShoulder, cachedPitchPad, cachedMounted, cachedBox)
		hasCachedBox = box ~= nil
		if box then
			EnsureWetCharacterRegions()
			local wetAlpha = Clamp(wetness ^ 0.65, 0, 1) * intensity * box.mountFactor
			local spanY = box.topY - box.bottomY

			charSpawnTimer = charSpawnTimer - delta
			if charSpawnTimer <= 0 then
				SpawnCharDrop(false)
				local moveScale = P.wetMoving and 0.65 or 1.0
				charSpawnTimer = ((0.20 + mrandom() * 0.26) / mmax(wetness, 0.20)) * moveScale
			end

			for i = 1, #charDropPool do
				local drop = charDropPool[i]
				if drop.active then
					drop.age = drop.age + delta
					if drop.age >= drop.duration then
						drop.active = false
						if drop.shown then
							drop.shown = false
							drop.texture:Hide()
						end
					else
						anyVisible = true
						local p = drop.age / drop.duration
						local startY = box.bottomY + spanY * drop.yStartFrac
						local fallSpan = spanY * drop.fallFrac
						local y = startY - fallSpan * (p * p)
						local x = Clamp(box.cx + drop.xNorm * box.halfW + drop.drift * p, 0.05, 0.95)
						local fadeIn = Clamp(p / 0.14, 0, 1)
						local fadeOut = p > 0.66 and Clamp((1 - p) / 0.34, 0, 1) or 1
						local sizeScale = uiScale * Clamp(box.zoomScale, 0.60, 1.30)
						local dw = drop.baseSize * sizeScale
						local dh = drop.isBead and dw or (dw * (1.40 + 0.60 * p))
						if not drop.lastW or mabs(dw - drop.lastW) >= 0.4 or mabs(dh - drop.lastH) >= 0.4 then
							drop.lastW, drop.lastH = dw, dh
							drop.texture:SetSize(dw, dh)
						end
						drop.texture:SetPoint("CENTER", P.overlay, "BOTTOMLEFT", x * w, Clamp(y, 0.02, 0.98) * h)
						drop.texture:SetAlpha(drop.alpha * fadeIn * fadeOut * wetAlpha)
						if not drop.shown then
							drop.shown = true
							drop.texture:Show()
						end
					end
				end
			end

			-- Subtle rising drying steam wisps when standing near a campfire while wet.
			if P.wetNearFire and wetness > 0.06 then
				steamSpawnTimer = steamSpawnTimer - delta
				if steamSpawnTimer <= 0 then
					SpawnSteamWisp()
					steamSpawnTimer = 0.42 + mrandom() * 0.38
				end
			end
			for i = 1, #steamPool do
				local wisp = steamPool[i]
				if wisp.active then
					wisp.age = wisp.age + delta
					if wisp.age >= wisp.duration or not P.wetNearFire then
						wisp.active = false
						if wisp.shown then
							wisp.shown = false
							wisp.texture:Hide()
						end
					else
						anyVisible = true
						local p = wisp.age / wisp.duration
						local y = box.bottomY + spanY * wisp.yStartFrac + wisp.rise * box.zoomScale * p
						local x = box.cx + wisp.xNorm * box.halfW + msin(p * mPI * 2 + wisp.phase) * wisp.swayAmp
						local fadeIn = Clamp(p / 0.25, 0, 1)
						local fadeOut = Clamp((1 - p) / 0.55, 0, 1)
						local sz = wisp.size * uiScale * (0.85 + 0.55 * p) * Clamp(box.zoomScale, 0.65, 1.25)
						if not wisp.lastSize or mabs(sz - wisp.lastSize) >= 0.5 then
							wisp.lastSize = sz
							wisp.texture:SetSize(sz, sz)
						end
						wisp.texture:SetPoint("CENTER", P.overlay, "BOTTOMLEFT", Clamp(x, 0.05, 0.95) * w, Clamp(y, 0.04, 0.96) * h)
						wisp.texture:SetAlpha(wisp.alpha * fadeIn * fadeOut * Clamp(wetness, 0.2, 1.0) * intensity)
						if not wisp.shown then
							wisp.shown = true
							wisp.texture:Show()
						end
					end
				end
			end
		else
			HideCharWetRegions()
		end
	else
		hasCachedBox = false
		HideCharWetRegions()
	end

	-- 2. Wet player portrait.
	if AnimatePortrait(delta, wetness, intensity) then
		anyVisible = true
	end

	-- 3. Subtle fading drip audio outside combat.
	if wetness > 0.12 and not P.inCombat and P.wetNextDripAt > 0 and now >= P.wetNextDripAt then
		PlayFromPool("wetDrip", WATER_DRIP_SOUNDS, nil, WATER_DRIP_FALLBACK)
		P.wetLastDripAt = now
		P.wetNextDripAt = now + 2.3 + (1.0 - wetness) * 2.5 + mrandom() * 0.9
	end

	return anyVisible or P.wetActive
end

function P.StopWetness()
	P.wetActive = false
	P.wetPreview = false
	P.wetNearFire = false
	P.wetNextDripAt = 0
	wetState.wetness = 0
	wetState.soaked = false
	wetState.duration = nil
	wetState.submergedSince = nil
	wetState.swimmingSince = nil
	wetState.fallingSince = nil
	charSpawnTimer = 0
	steamSpawnTimer = 0
	hasCachedBox = false
	HideCharWetRegions()
	HideWetPortrait()
end

function P.OnWatchWetness(now, submerged, swimming, blocked)
	local db = WorldReactions.db
	local wantAny = db and db.enabled and (db.wetCharacter or db.wetPortrait)
	if not wantAny then
		if not P.wetPreview and P.wetActive then
			P.StopWetness()
		end
		return
	end
	if P.wetPreview then
		return
	end

	local isWet = (wetState.wetness or 0) > 0
	if not isWet and not submerged and not swimming and not wetState.submergedSince and not wetState.swimmingSince then
		return
	end

	local moving, falling, nearFire = false, false, false
	if isWet and not submerged and not swimming then
		local speed = GetUnitSpeed and ns.Number(GetUnitSpeed("player"), 0) or 0
		moving = speed > 0.5
		falling = IsFalling and IsFalling() or false
		nearFire = WorldReactions.IsNearCampfire(now)
	end
	P.wetMoving = moving
	P.wetNearFire = nearFire

	local wasActive = P.wetActive
	local wetness, drying, shakeBurst = WorldReactions.StepWetness(
		wetState, submerged, swimming, moving, falling, nearFire, now, nil, blocked
	)

	if drying and wetness > 0.001 then
		P.wetActive = true
		if not wasActive then
			charSpawnTimer = 0.05
			steamSpawnTimer = 0.15
			P.wetNextDripAt = now + 2.3 + mrandom() * 0.9
			RefreshCameraSample(now, true)
			ResetPortraitBeads()
		end
		if shakeBurst and db.wetCharacter and not P.inCombat and hasCachedBox then
			EnsureWetCharacterRegions()
			SpawnCharDrop(true)
			SpawnCharDrop(true)
			if wetness > 0.45 then
				SpawnCharDrop(true)
			end
			if not P.inCombat and (now - (P.wetLastDripAt or 0) >= 1.5) then
				PlayFromPool("wetShake", WATER_SHAKE_SOUNDS, nil, WATER_DRIP_FALLBACK)
				P.wetLastDripAt = now
			end
		end
		P.EnsureAnimationRunning()
	elseif P.wetActive then
		P.wetActive = false
		P.wetNextDripAt = 0
		HideCharWetRegions()
		HideWetPortrait()
	end
end

function WorldReactions.TriggerWetCharacter(isPreview)
	local now = ns.Number(GetTime(), 0)
	P.EnsureOverlay()
	wetState.wetness = 1.0
	wetState.soaked = true
	wetState.lastWatch = now
	wetState.duration = isPreview and WET_PREVIEW_DURATION or WET_DURATION
	P.wetActive = true
	P.wetPreview = isPreview and true or false
	P.wetNearFire = WorldReactions.IsNearCampfire(now)
	charSpawnTimer = 0
	steamSpawnTimer = 0.10
	RefreshCameraSample(now, true)
	ResetPortraitBeads()
	if isPreview then
		PlayFromPool("wetDrip", WATER_DRIP_SOUNDS, nil, WATER_DRIP_FALLBACK)
		P.wetLastDripAt = now
		P.wetNextDripAt = now + 2.3
	else
		P.wetNextDripAt = now + 2.3 + mrandom() * 0.9
	end
	if P.wetPreview or (WorldReactions.db and WorldReactions.db.enabled and WorldReactions.db.wetCharacter) then
		EnsureWetCharacterRegions()
		SpawnCharDrop(false)
		SpawnCharDrop(false)
	end
	P.EnsureAnimationRunning()
end

function P.SyncWetOptions()
	local db = WorldReactions.db
	if not (db and db.enabled) then
		P.StopWetness()
		return
	end
	if not P.wetPreview then
		if not db.wetCharacter then
			HideCharWetRegions()
		end
		if not db.wetPortrait then
			HideWetPortrait()
		end
		if not (db.wetCharacter or db.wetPortrait) then
			P.StopWetness()
		end
	end
end

function WorldReactions.ClearWetness()
	P.StopWetness()
end
