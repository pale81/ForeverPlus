-- GuidingWind: Exported pure track helper so regression tests can verify perspective and directional flow.
local _, ns = ...
local L = ns.L
local GuidingWind = ns:GetModule("GuidingWind")
local P = ns.GuidingWindPrivate
local ATLAS_TEXTURE, BIOMES, EvaluateTrack, GLINT_FIRST_SEG = P.ATLAS_TEXTURE, P.BIOMES, P.EvaluateTrack, P.GLINT_FIRST_SEG
local GLINT_LAST_SEG, MOTE_SPECS, PARTICLE_SPECS, PlayWindSound = P.GLINT_LAST_SEG, P.MOTE_SPECS, P.PARTICLE_SPECS, P.PlayWindSound
local RIBBON_SEGMENTS, RIBBON_TEXTURE, RibbonTaper = P.RIBBON_SEGMENTS, P.RIBBON_TEXTURE, P.RibbonTaper
local RootSize, STREAM_SPECS, StopGustSound, TILE_MOTE = P.RootSize, P.STREAM_SPECS, P.StopGustSound, P.TILE_MOTE
local ptScale, ptX, ptY = P.ptScale, P.ptX, P.ptY

-- Exported pure track helper so regression tests can verify perspective and directional flow.
GuidingWind.EvaluateTrack = EvaluateTrack

local function HideTextureList(list)
	if not list then return end
	for _, entry in ipairs(list) do
		if entry.texture then
			entry.texture:Hide()
		end
	end
end

local function HideStream(stream)
	for _, seg in ipairs(stream.segments) do
		seg:Hide()
	end
	for _, glint in ipairs(stream.glints) do
		glint:Hide()
	end
end

local function HideGust()
	P.gust = nil
	HideTextureList(P.particles)
	HideTextureList(P.motes)
	if P.streams then
		for _, stream in ipairs(P.streams) do
			HideStream(stream)
		end
	end
	if P.root then
		P.root:Hide()
	end
end

local function TrackTangent(lane, heightBias, amp, freq, phase, p, angle, w, h, lift, depthLayer)
	local x, y, depthScale = EvaluateTrack(lane, heightBias, amp, freq, phase, p, angle, lift or 0, depthLayer)
	local pPrev = math.max(0, p - 0.014)
	local pNext = math.min(1, p + 0.018)
	local px, py = EvaluateTrack(lane, heightBias, amp, freq, phase, pPrev, angle, lift or 0, depthLayer)
	local nx, ny = EvaluateTrack(lane, heightBias, amp, freq, phase, pNext, angle, lift or 0, depthLayer)
	local rot = math.atan2((ny - py) * h, (nx - px) * w)
	return x, y, depthScale, rot
end

local function UpdateGust(_, delta)
	if not P.gust then
		HideGust()
		return
	end
	delta = math.min(ns.Number(delta, 0), 0.1)
	P.gust.age = P.gust.age + delta

	if P.gust.live and P.gust.worldBearing then
		local currentFacing = ns.Number(GetPlayerFacing())
		if currentFacing then
			P.gust.angle = GuidingWind.NormalizeAngle(P.gust.worldBearing - currentFacing)
		end
	end

	local w, h = RootSize()
	local uiScale = math.min(w / 1200, h / 800)
	local angle = P.gust.angle
	local strength = P.gust.strength * (P.gust.manual and 1.0 or 0.78)
	local biome = P.gust.biome
	local active = false

	-- 1. Continuous curved Ghost-of-Tsushima silk wind ribbons (connected SimpleLine polylines).
	for _, stream in ipairs(P.streams) do
		if stream.manualOnly and not P.gust.manual then
			HideStream(stream)
		else
			local t = P.gust.age - stream.delay
			local totalDuration = stream.duration * (1 + stream.span)
			if t > 0 and t < totalDuration then
				active = true
				local pHeadRaw = t / stream.duration
				local pTailRaw = pHeadRaw - stream.span
				local pStart = math.max(0, pTailRaw)
				local pEnd = math.min(1, pHeadRaw)
				local visibleSpan = pEnd - pStart

				if visibleSpan > 0.008 then
					local lane = stream.lane + stream.laneJitter
					local heightBias = stream.heightBias + stream.heightJitter
					local phase = stream.phase + stream.phaseJitter

					-- Sample N+1 curve points once so adjacent line segments meet with zero gaps.
					for i = 0, RIBBON_SEGMENTS do
						local frac = i / RIBBON_SEGMENTS
						local ps = pStart + frac * visibleSpan
						local sx, sy, sScale = EvaluateTrack(
							lane, heightBias, stream.amp, stream.freq, phase, ps, angle, 0, stream.depthLayer
						)
						ptX[i] = sx * w
						ptY[i] = sy * h
						ptScale[i] = sScale
					end

					for s = 1, RIBBON_SEGMENTS do
						local line = stream.segments[s]
						local x1, y1 = ptX[s - 1], ptY[s - 1]
						local x2, y2 = ptX[s], ptY[s]
						local dx = x2 - x1
						local dy = y2 - y1
						if dx * dx + dy * dy > 0.25 then
							local midFrac = (s - 0.5) / RIBBON_SEGMENTS
							local pMid = pStart + midFrac * visibleSpan
							-- u in [0..1] along the full logical ribbon (0 = tail, 1 = leading tip).
							local u = (pMid - pTailRaw) / stream.span
							local wProf, aProf = RibbonTaper(u)
							local pathEnv = math.sin(pMid * math.pi) ^ 0.72
							local segScale = (ptScale[s - 1] + ptScale[s]) * 0.5
							local thick = math.max(1.2, stream.thickness * (0.14 + 0.86 * wProf) * segScale * uiScale)
							local alpha = stream.alpha * strength * aProf * pathEnv
							-- Extend each feathered segment by 18% along its tangent so joins cross-fade seamlessly.
							local ex1 = x1 - dx * 0.18
							local ey1 = y1 - dy * 0.18
							local ex2 = x2 + dx * 0.18
							local ey2 = y2 + dy * 0.18

							line:SetStartPoint("BOTTOMLEFT", P.root, ex1, ey1)
							line:SetEndPoint("BOTTOMLEFT", P.root, ex2, ey2)
							line:SetThickness(thick)
							line:SetAlpha(alpha)
							line:Show()

							if s >= GLINT_FIRST_SEG and s <= GLINT_LAST_SEG then
								local glint = stream.glints[s - GLINT_FIRST_SEG + 1]
								glint:SetStartPoint("BOTTOMLEFT", P.root, ex1, ey1)
								glint:SetEndPoint("BOTTOMLEFT", P.root, ex2, ey2)
								glint:SetThickness(math.max(1.0, thick * 0.52))
								glint:SetAlpha(alpha * 0.34)
								glint:Show()
							end
						else
							line:Hide()
							if s >= GLINT_FIRST_SEG and s <= GLINT_LAST_SEG then
								stream.glints[s - GLINT_FIRST_SEG + 1]:Hide()
							end
						end
					end
				else
					HideStream(stream)
				end
			elseif t <= 0 then
				active = true
				HideStream(stream)
			else
				HideStream(stream)
			end
		end
	end

	-- 2. Wind-carried biome particles (leaves, grass blades, petals, snow, dust, embers, spores)
	--    plus slender directional wind-glint needles.
	if P.gust.showParticles then
		local tumbleSpeed = biome.tumble or 0
		for _, particle in ipairs(P.particles) do
			if particle.manualOnly and not P.gust.manual then
				particle.texture:Hide()
			else
				local t = P.gust.age - particle.delay
				if t > 0 and t < particle.duration then
					active = true
					local p = t / particle.duration
					local lane = particle.lane + particle.laneJitter
					local heightBias = particle.heightBias + particle.heightJitter
					local phase = particle.phase + particle.phaseJitter
					local x, y, depthScale, rot = TrackTangent(
						lane, heightBias, particle.amp, particle.freq, phase, p, angle, w, h, biome.lift, particle.depthLayer
					)
					local envelope = math.sin(p * math.pi)
					local pulse = biome.pulse and (0.65 + 0.35 * math.sin(t * 7 + phase)) or 1
					local alpha = biome.alpha * strength * (envelope ^ 0.78) * pulse
					local size = particle.size * biome.size * uiScale * depthScale
					local height = tumbleSpeed > 0
						and size * (0.48 + 0.52 * math.abs(math.cos(t * tumbleSpeed + phase)))
						or size
					local spinAngle = biome.alignFlow and rot
						or (particle.startRot + t * biome.spin * particle.spinDir)

					particle.texture:SetSize(size, height)
					particle.texture:ClearAllPoints()
					particle.texture:SetPoint("CENTER", P.root, "BOTTOMLEFT", x * w, y * h)
					particle.texture:SetRotation(spinAngle)
					particle.texture:SetAlpha(alpha)
					particle.texture:Show()
				elseif t <= 0 then
					active = true
					particle.texture:Hide()
				else
					particle.texture:Hide()
				end
			end
		end

		for _, mote in ipairs(P.motes) do
			if mote.manualOnly and not P.gust.manual then
				mote.texture:Hide()
			else
				local t = P.gust.age - mote.delay
				if t > 0 and t < mote.duration then
					active = true
					local p = t / mote.duration
					local lane = mote.lane + mote.laneJitter
					local phase = mote.phase + mote.phaseJitter
					local x, y, depthScale, rot = TrackTangent(
						lane, mote.heightBias, mote.amp, mote.freq, phase, p, angle, w, h, biome.lift * 0.4, mote.depthLayer
					)
					local envelope = math.sin(p * math.pi)
					local size = mote.size * uiScale * depthScale
					-- Square texture frame keeps SetRotation(rot) crisp and unclipped at every angle.
					mote.texture:SetSize(size, size)
					mote.texture:ClearAllPoints()
					mote.texture:SetPoint("CENTER", P.root, "BOTTOMLEFT", x * w, y * h)
					mote.texture:SetRotation(rot)
					mote.texture:SetAlpha(mote.alpha * strength * (envelope ^ 0.85))
					mote.texture:Show()
				elseif t <= 0 then
					active = true
					mote.texture:Hide()
				else
					mote.texture:Hide()
				end
			end
		end
	end

	if not active then
		HideGust()
	end
end

local function EnsureOverlay()
	if P.root then
		return
	end
	-- Parent to WorldFrame so Guiding Wind stays visible while Wanderlust hides UIParent.
	local parent = WorldFrame or UIParent
	P.root = CreateFrame("Frame", "ForeverPlusGuidingWind", parent)
	P.root:SetAllPoints(parent)
	P.root:SetFrameStrata("LOW")
	P.root:EnableMouse(false)

	P.streams = {}
	for i, spec in ipairs(STREAM_SPECS) do
		local segs = {}
		for s = 1, RIBBON_SEGMENTS do
			local line = P.root:CreateLine(nil, "ARTWORK", nil, 0)
			line:SetTexture(RIBBON_TEXTURE, "CLAMP", "CLAMP")
			line:SetBlendMode("BLEND")
			line:Hide()
			segs[s] = line
		end
		local glints = {}
		for g = 1, (GLINT_LAST_SEG - GLINT_FIRST_SEG + 1) do
			local line = P.root:CreateLine(nil, "ARTWORK", nil, 1)
			line:SetTexture(RIBBON_TEXTURE, "CLAMP", "CLAMP")
			line:SetBlendMode("ADD")
			line:Hide()
			glints[g] = line
		end
		P.streams[i] = {
			segments = segs,
			glints = glints,
			lane = spec[1], heightBias = spec[2], delay = spec[3], duration = spec[4],
			span = spec[5], thickness = spec[6], amp = spec[7], freq = spec[8], phase = spec[9],
			depthLayer = spec[10], alpha = spec[11], manualOnly = spec[12],
			laneJitter = 0, heightJitter = 0, phaseJitter = 0,
		}
	end

	P.particles = {}
	for i, spec in ipairs(PARTICLE_SPECS) do
		local tex = P.root:CreateTexture(nil, "ARTWORK", nil, 2)
		tex:SetTexture(ATLAS_TEXTURE)
		tex:Hide()
		P.particles[i] = {
			texture = tex,
			lane = spec[1], heightBias = spec[2], delay = spec[3], duration = spec[4],
			size = spec[5], amp = spec[6], freq = spec[7], phase = spec[8],
			spinDir = spec[9], altColor = spec[10], secondary = spec[11],
			depthLayer = spec[12], manualOnly = spec[13],
			startRot = 0, laneJitter = 0, heightJitter = 0, phaseJitter = 0,
		}
	end

	P.motes = {}
	for i, spec in ipairs(MOTE_SPECS) do
		local tex = P.root:CreateTexture(nil, "ARTWORK", nil, 1)
		tex:SetTexture(ATLAS_TEXTURE)
		tex:SetTexCoord(unpack(TILE_MOTE))
		tex:SetBlendMode("ADD")
		tex:Hide()
		P.motes[i] = {
			texture = tex,
			lane = spec[1], heightBias = spec[2], delay = spec[3], duration = spec[4],
			size = spec[5], amp = spec[6], freq = spec[7], phase = spec[8],
			depthLayer = spec[9], alpha = spec[10], manualOnly = spec[11],
			laneJitter = 0, phaseJitter = 0,
		}
	end

	ns.SetUpdate(P.root, "GuidingWind: gust", UpdateGust)
	P.root:Hide()
end

local function StartGust(angle, options)
	options = options or {}
	local style = P.ActiveStyle()
	P.HideStyles(style)
	if style.start then
		HideGust()
		return style.start(angle, options)
	end
	EnsureOverlay()
	P.root:SetFrameStrata(options.preview and "FULLSCREEN_DIALOG" or "LOW")

	local normAngle = GuidingWind.NormalizeAngle(angle)
	local biomeKey = options.biome or GuidingWind.CurrentBiome()
	local biome = BIOMES[biomeKey] or BIOMES.neutral
	local strength = math.max(0.2, math.min(1.0, (GuidingWind.db.strength or 75) / 100))
	local showParticles = GuidingWind.db.biomeParticles and true or false

	local worldBearing
	if options.live then
		local facing = ns.Number(GetPlayerFacing())
		if facing then
			worldBearing = normAngle + facing
		end
	end

	for _, stream in ipairs(P.streams) do
		for _, line in ipairs(stream.segments) do
			line:SetVertexColor(unpack(biome.wind))
			line:SetAlpha(0)
			line:Hide()
		end
		for _, glint in ipairs(stream.glints) do
			glint:SetVertexColor(unpack(biome.glint))
			glint:SetAlpha(0)
			glint:Hide()
		end
		stream.laneJitter = (math.random() - 0.5) * 0.06
		stream.heightJitter = (math.random() - 0.5) * 0.05
		stream.phaseJitter = (math.random() - 0.5) * 0.9
	end

	for _, particle in ipairs(P.particles) do
		local tile = (particle.secondary and biome.secondaryTile) or biome.tile
		particle.texture:SetTexCoord(unpack(tile))
		particle.texture:SetBlendMode(biome.blend)
		local color = particle.altColor and biome.particleAlt or biome.particle
		particle.texture:SetVertexColor(unpack(color))
		particle.texture:SetAlpha(0)
		particle.texture:Hide()
		particle.startRot = math.random() * math.pi * 2
		particle.laneJitter = (math.random() - 0.5) * 0.08
		particle.heightJitter = (math.random() - 0.5) * 0.06
		particle.phaseJitter = (math.random() - 0.5) * 1.1
	end

	for _, mote in ipairs(P.motes) do
		mote.texture:SetVertexColor(unpack(biome.glint))
		mote.texture:SetAlpha(0)
		mote.texture:Hide()
		mote.laneJitter = (math.random() - 0.5) * 0.07
		mote.phaseJitter = (math.random() - 0.5) * 0.9
	end

	P.gust = {
		age = 0,
		angle = normAngle,
		worldBearing = worldBearing,
		biome = biome,
		biomeKey = biomeKey,
		strength = strength,
		showParticles = showParticles,
		manual = options.manual and true or false,
		live = options.live and true or false,
	}

	P.root:Show()
	UpdateGust(P.root, 0)
	if options.manual then
		PlayWindSound()
	end
	return true
end

local function CancelAutoTimer()
	if P.autoTimer then
		P.autoTimer:Cancel()
		P.autoTimer = nil
	end
end

local function IsBlockedForAuto()
	if InCombatLockdown() then
		return true
	end
	local onTaxi = UnitOnTaxi and UnitOnTaxi("player")
	if not ns.Secret(onTaxi) and onTaxi then
		return true
	end
	if WorldMapFrame and not WorldMapFrame:IsForbidden() and WorldMapFrame:IsShown() then
		return true
	end
	return false
end

local function InInstanceWithoutDirection()
	local inInstance = IsInInstance and IsInInstance()
	if not ns.Secret(inInstance) and inInstance then
		return ns.Number(GetPlayerFacing()) == nil
	end
	return false
end

local ScheduleAutoGust

local function AutoGustTick()
	P.autoTimer = nil
	if not (GuidingWind.db.enabled and GuidingWind.db.autoGusts) then
		return
	end
	local waypoint = ns:GetModule("Waypoint")
	if not (waypoint and waypoint.HasGuidanceTarget and waypoint.HasGuidanceTarget()) then
		return
	end
	if not IsBlockedForAuto() and not InInstanceWithoutDirection() then
		GuidingWind.Summon(false)
	end
	ScheduleAutoGust()
end

ScheduleAutoGust = function()
	CancelAutoTimer()
	if not (GuidingWind.db and GuidingWind.db.enabled and GuidingWind.db.autoGusts) then
		return
	end
	if InCombatLockdown() then
		return
	end
	local waypoint = ns:GetModule("Waypoint")
	if not (waypoint and waypoint.HasGuidanceTarget and waypoint.HasGuidanceTarget()) then
		return
	end
	local seconds = math.max(5, math.min(60, ns.Number(GuidingWind.db.interval, 14)))
	local pending
	pending = ns.NewTimer("GuidingWind: auto gust", seconds, function()
		if P.autoTimer == pending then
			AutoGustTick()
		end
	end)
	P.autoTimer = pending
end

-- Summons a directional gust toward the active waypoint or corpse.
-- manual=true plays sound (when enabled) and prints clear status messages on failure.
function GuidingWind.Summon(manual)
	if not GuidingWind.db.enabled then
		if manual then
			ns.PrintAlways(L.WIND_DISABLED)
		end
		return false, "disabled"
	end
	local waypoint = ns:GetModule("Waypoint")
	if not (waypoint and waypoint.Guidance) then
		return false, "none"
	end
	local distance, goal, angle, kind, reason = waypoint.Guidance()
	if reason == "none" or not goal then
		if manual then
			ns.PrintAlways(L.WIND_NO_WAYPOINT)
		end
		return false, "none"
	end
	if reason == "no_facing" or InInstanceWithoutDirection() then
		if manual then
			ns.PrintAlways(L.WIND_NO_DIRECTION)
		end
		return false, "no_facing"
	end
	if reason == "elsewhere" then
		if manual then
			local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(goal.mapID)
			local zoneName = type(info) == "table" and not ns.Secret(info.name) and info.name or "?"
			ns.PrintAlways(L.WIND_ELSEWHERE, zoneName)
		end
		return false, "elsewhere"
	end
	if not distance or not angle then
		if manual then
			ns.PrintAlways(L.WIND_NO_DIRECTION)
		end
		return false, reason or "unknown"
	end
	if kind == "waypoint" and waypoint.CheckArrival and waypoint.CheckArrival() then
		return false, "arrived"
	end
	StartGust(angle, { manual = manual, live = true })
	if manual then
		ScheduleAutoGust()
	end
	return true, kind
end

-- Plays a preview gust (defaults to straight ahead) in the current zone's biome.
-- Works even while Guiding Wind is disabled so preview buttons stay responsive without starting auto-gusts.
function GuidingWind.Preview(angle, biomeKey)
	return StartGust(angle or 0, { manual = true, live = false, preview = true, biome = biomeKey })
end

local DIRECTION_ARGS = {
	vorne = 0, vorn = 0, geradeaus = 0, front = 0, ahead = 0, forward = 0,
	links = math.pi * 0.5, left = math.pi * 0.5,
	rechts = -math.pi * 0.5, right = -math.pi * 0.5,
	hinten = math.pi, back = math.pi, behind = math.pi,
}

-- /fp wind [test [vorne|links|rechts|hinten|<grad>]]
function GuidingWind.Command(msg)
	local rest = strtrim((msg or ""):gsub("^%S+%s*", ""))
	if rest == "" then
		GuidingWind.Summon(true)
		return
	end
	local sub, arg = rest:match("^(%S+)%s*(.*)$")
	if sub == "test" or sub == "vorschau" or sub == "preview"
		or sub == "spuer" or sub == "spür" or sub == "sense" then
		local angle = 0
		if arg and arg ~= "" then
			local named = DIRECTION_ARGS[arg]
			if named ~= nil then
				angle = named
			else
				local degrees = tonumber(arg)
				if degrees then
					angle = math.rad(degrees)
				end
			end
		end
		if sub == "spuer" or sub == "spür" or sub == "sense" then
			if GuidingWind.PreviewSense then
				GuidingWind.PreviewSense(angle)
			end
		else
			GuidingWind.Preview(angle)
		end
		return
	end
	ns.PrintAlways(L.WIND_USAGE)
end

-- Called by Waypoint.Refresh when waypoints or corpse targets change.
function GuidingWind.OnWaypointChanged()
	if not (GuidingWind.db and GuidingWind.db.enabled) then
		CancelAutoTimer()
		return
	end
	local waypoint = ns:GetModule("Waypoint")
	if waypoint and waypoint.HasGuidanceTarget and waypoint.HasGuidanceTarget() then
		ScheduleAutoGust()
	else
		CancelAutoTimer()
	end
end

function GuidingWind.GetState()
	local style = P.ActiveStyle()
	if style.state then
		local gust, shown = style.state()
		return {
			active = gust ~= nil,
			angle = gust and gust.angle or nil,
			biome = gust and gust.biomeKey or nil,
			manual = gust and gust.manual or false,
			timerActive = P.autoTimer ~= nil,
			rootShown = shown and true or false,
		}
	end
	return {
		active = P.gust ~= nil,
		angle = P.gust and P.gust.angle or nil,
		biome = P.gust and P.gust.biomeKey or nil,
		manual = P.gust and P.gust.manual or false,
		timerActive = P.autoTimer ~= nil,
		rootShown = P.root and P.root:IsShown() or false,
	}
end

local function OnCombatStart()
	CancelAutoTimer()
	if P.SyncSense then
		P.SyncSense(true)
	end
end

local function OnCombatEnd()
	ScheduleAutoGust()
	if P.SyncSense then
		P.SyncSense(false)
	end
end

function GuidingWind:Apply()
	local enabled = self.db.enabled
	self:ToggleEvent("PLAYER_ENTERING_WORLD", enabled, self.OnWaypointChanged)
	self:ToggleEvent("USER_WAYPOINT_UPDATED", enabled, self.OnWaypointChanged)
	self:ToggleEvent("ZONE_CHANGED_NEW_AREA", enabled, self.OnWaypointChanged)
	self:ToggleEvent("PLAYER_ALIVE", enabled, self.OnWaypointChanged)
	self:ToggleEvent("PLAYER_UNGHOST", enabled, self.OnWaypointChanged)
	self:ToggleEvent("PLAYER_REGEN_DISABLED", enabled, OnCombatStart)
	self:ToggleEvent("PLAYER_REGEN_ENABLED", enabled, OnCombatEnd)
	if enabled then
		ScheduleAutoGust()
	else
		CancelAutoTimer()
		StopGustSound()
		HideGust()
		P.HideStyles()
	end
	if P.SyncSense then
		P.SyncSense()
	end
	local waypoint = ns:GetModule("Waypoint")
	if waypoint and waypoint.Refresh then
		waypoint.Refresh()
	end
end

function GuidingWind:OnLogin()
	self:Apply()
end

function GuidingWind:OnOptionChanged(key)
	if key == "sound" then
		if not self.db.sound then
			StopGustSound()
		end
		return
	end
	if key == "strength" or key == "biomeParticles" then
		if P.gust then
			P.gust.strength = math.max(0.2, math.min(1.0, (self.db.strength or 75) / 100))
			P.gust.showParticles = self.db.biomeParticles and true or false
			if not P.gust.showParticles then
				HideTextureList(P.particles)
				HideTextureList(P.motes)
			end
		end
		if P.UpdateSenseStrength then
			P.UpdateSenseStrength()
		end
		return
	end
	if key == "sensePulse" then
		if P.SyncSense then
			P.SyncSense()
		end
		return
	end
	if key == "style" then
		HideGust()
		P.HideStyles()
		return
	end
	if key == "autoGusts" or key == "interval" then
		ScheduleAutoGust()
		return
	end
	self:Apply()
end

BINDING_NAME_FOREVERPLUS_GUIDINGWIND = L.WIND_BINDING

ForeverPlus_SummonGuidingWind = ns.Measured("GuidingWind: binding", function()
	GuidingWind.Summon(true)
end)

GuidingWind.options = {
	{ key = "enabled", type = "toggle", name = L.WIND_ENABLE, desc = L.WIND_ENABLE_DESC, new = true },
	{ key = "autoGusts", type = "toggle", name = L.WIND_AUTO, desc = L.WIND_AUTO_DESC, parent = "enabled", new = true },
	{ key = "interval", type = "slider", name = L.WIND_INTERVAL, desc = L.WIND_INTERVAL_DESC,
		min = 5, max = 60, step = 1, format = function(v) return L.WIND_INTERVAL_FMT:format(v) end,
		parent = "autoGusts", new = true },
	{ key = "sensePulse", type = "toggle", name = L.WIND_SENSE, desc = L.WIND_SENSE_DESC, parent = "enabled", new = true },
	{ key = "biomeParticles", type = "toggle", name = L.WIND_BIOME, desc = L.WIND_BIOME_DESC, parent = "enabled", new = true },
	{ key = "sound", type = "toggle", name = L.WIND_SOUND, desc = L.WIND_SOUND_DESC, parent = "enabled", new = true },
	{ key = "strength", type = "slider", name = L.WIND_STRENGTH, desc = L.WIND_STRENGTH_DESC,
		min = 30, max = 100, step = 5, format = function(v) return ("%d %%"):format(v) end,
		parent = "enabled", new = true },
	{ key = "style", type = "dropdown", name = L.WIND_STYLE, desc = L.WIND_STYLE_DESC, parent = "enabled", new = true,
		values = function()
			local values = {}
			for _, style in ipairs(GuidingWind.Styles()) do
				values[#values + 1] = { style.key, style.name }
			end
			return values
		end },
	{ type = "button", id = "preview", name = L.WIND_PREVIEW, text = L.WIND_PREVIEW_BUTTON, desc = L.WIND_PREVIEW_DESC,
		func = function() GuidingWind.Preview(0) end },
}
