-- GuidingWind: subtle, rare golden spark impulse ("Spürimpuls") pointing toward nearby
-- uncollected Library books, MapDiscoveries or rare creatures (Scout) when they appear close by.
local _, ns = ...
local GuidingWind = ns:GetModule("GuidingWind")
local P = ns.GuidingWindPrivate
local ATLAS_TEXTURE, EvaluateTrack, RIBBON_TEXTURE = P.ATLAS_TEXTURE, P.EvaluateTrack, P.RIBBON_TEXTURE
local RibbonTaper, TILE_EMBER, TILE_MOTE = P.RibbonTaper, P.TILE_EMBER, P.TILE_MOTE

local SENSE_POLL_INTERVAL = 2.5   -- seconds between nearby book/discovery checks
local SENSE_RADIUS_YARDS = 75     -- immediate vicinity threshold in yards
local SENSE_GLOBAL_COOLDOWN = 25  -- minimum seconds between any two impulses
local SENSE_TARGET_COOLDOWN = 180 -- seconds before the same target sparks again
local MAX_TRACKED_KEYS = 128

local RARE = { rare = true, rareelite = true }
local GOLD_RIBBON = { 1.00, 0.84, 0.34 }
local GOLD_CORE = { 1.00, 0.96, 0.72 }
local GOLD_SPARK = { 1.00, 0.82, 0.24 }
local GOLD_SPARK_ALT = { 1.00, 0.96, 0.66 }

local RIBBON_SEGMENTS = 10
-- { lane, heightBias, delay, duration, span, thickness, amp, freq, phase, depthLayer, alpha }
local RIBBON_SPECS = {
	{ -0.10,  0.02, 0.00, 1.04, 0.38, 8.5, 0.036, 1.85, 0.40, 1.00, 0.38 },
	{  0.11, -0.02, 0.09, 1.08, 0.34, 6.5, 0.032, 1.95, 2.30, 0.92, 0.32 },
}

-- { lane, heightBias, delay, duration, size, amp, freq, phase, depthLayer, alpha, ember, altColor }
local SPARK_SPECS = {
	{ -0.14,  0.05, 0.02, 1.02, 26, 0.044, 1.9, 0.3, 1.06, 0.82, false, false },
	{  0.12, -0.03, 0.06, 1.08, 22, 0.040, 2.0, 1.7, 1.00, 0.78, true,  true  },
	{ -0.04,  0.10, 0.10, 0.98, 24, 0.036, 2.1, 2.8, 0.96, 0.74, false, true  },
	{  0.06, -0.08, 0.14, 1.12, 20, 0.042, 1.8, 4.1, 1.02, 0.76, true,  false },
	{ -0.18, -0.02, 0.18, 1.04, 22, 0.038, 2.0, 0.9, 0.94, 0.70, true,  true  },
	{  0.17,  0.06, 0.22, 1.06, 24, 0.040, 2.2, 2.4, 0.92, 0.72, false, false },
	{ -0.08, -0.10, 0.26, 0.96, 18, 0.034, 2.3, 4.9, 0.88, 0.68, true,  true  },
	{  0.03,  0.12, 0.30, 1.02, 20, 0.036, 1.9, 1.3, 0.90, 0.66, false, true  },
	{ -0.12,  0.08, 0.34, 0.98, 18, 0.032, 2.1, 3.6, 0.86, 0.64, true,  false },
	{  0.14, -0.06, 0.38, 1.00, 20, 0.035, 2.0, 5.2, 0.84, 0.62, false, true  },
}

local senseRoot, senseRibbons, senseSparks, sensePulse, senseTicker
local lastGlobalAt = -1e9
local lastByKey = {}
local keyCount = 0
local ptX, ptY, ptScale = {}, {}, {}

local function SenseStrength()
	local raw = GuidingWind.db and ns.Number(GuidingWind.db.strength, 75) or 75
	return math.max(0.2, math.min(1.0, raw / 100)) * 0.72
end

local function SenseRootSize()
	if not senseRoot then
		return 1200, 800
	end
	local w, h = senseRoot:GetSize()
	w, h = ns.Number(w), ns.Number(h)
	if not w or w < 100 or not h or h < 100 then
		return 1200, 800
	end
	return w, h
end

local function HideRibbon(ribbon)
	for _, seg in ipairs(ribbon.segments) do
		seg:Hide()
	end
	for _, core in ipairs(ribbon.cores) do
		core:Hide()
	end
end

local function HideSense()
	sensePulse = nil
	if senseRibbons then
		for _, ribbon in ipairs(senseRibbons) do
			HideRibbon(ribbon)
		end
	end
	if senseSparks then
		for _, spark in ipairs(senseSparks) do
			spark.texture:Hide()
		end
	end
	if senseRoot then
		senseRoot:Hide()
	end
end

local function SparkTangent(lane, heightBias, amp, freq, phase, p, angle, w, h, depthLayer)
	local x, y, depthScale = EvaluateTrack(lane, heightBias, amp, freq, phase, p, angle, 0.032, depthLayer)
	local pPrev = math.max(0, p - 0.014)
	local pNext = math.min(1, p + 0.018)
	local px, py = EvaluateTrack(lane, heightBias, amp, freq, phase, pPrev, angle, 0.032, depthLayer)
	local nx, ny = EvaluateTrack(lane, heightBias, amp, freq, phase, pNext, angle, 0.032, depthLayer)
	return x, y, depthScale, math.atan2((ny - py) * h, (nx - px) * w)
end

local function UpdateSense(_, delta)
	if not sensePulse then
		HideSense()
		return
	end
	delta = math.min(ns.Number(delta, 0), 0.1)
	sensePulse.age = sensePulse.age + delta

	if sensePulse.live and sensePulse.worldBearing then
		local facing = ns.Number(GetPlayerFacing())
		if facing then
			sensePulse.angle = GuidingWind.NormalizeAngle(sensePulse.worldBearing - facing)
		end
	end

	local w, h = SenseRootSize()
	local uiScale = math.min(w / 1200, h / 800)
	local angle = sensePulse.angle
	local strength = sensePulse.strength
	local active = false

	for _, ribbon in ipairs(senseRibbons) do
		local t = sensePulse.age - ribbon.delay
		local totalDuration = ribbon.duration * (1 + ribbon.span)
		if t > 0 and t < totalDuration then
			active = true
			local pHeadRaw = t / ribbon.duration
			local pTailRaw = pHeadRaw - ribbon.span
			local pStart = math.max(0, pTailRaw)
			local pEnd = math.min(1, pHeadRaw)
			local visibleSpan = pEnd - pStart
			if visibleSpan > 0.008 then
				local lane = ribbon.lane + ribbon.laneJitter
				local heightBias = ribbon.heightBias + ribbon.heightJitter
				local phase = ribbon.phase + ribbon.phaseJitter
				for i = 0, RIBBON_SEGMENTS do
					local ps = pStart + (i / RIBBON_SEGMENTS) * visibleSpan
					local sx, sy, sScale = EvaluateTrack(lane, heightBias, ribbon.amp, ribbon.freq, phase, ps, angle, 0.02, ribbon.depthLayer)
					ptX[i], ptY[i], ptScale[i] = sx * w, sy * h, sScale
				end
				for s = 1, RIBBON_SEGMENTS do
					local line = ribbon.segments[s]
					local core = ribbon.cores[s]
					local x1, y1, x2, y2 = ptX[s - 1], ptY[s - 1], ptX[s], ptY[s]
					local dx, dy = x2 - x1, y2 - y1
					if dx * dx + dy * dy > 0.25 then
						local pMid = pStart + ((s - 0.5) / RIBBON_SEGMENTS) * visibleSpan
						local u = (pMid - pTailRaw) / ribbon.span
						local wProf, aProf = RibbonTaper(u)
						local pathEnv = math.sin(pMid * math.pi) ^ 0.85
						local segScale = (ptScale[s - 1] + ptScale[s]) * 0.5
						local thick = math.max(1.0, ribbon.thickness * (0.16 + 0.84 * wProf) * segScale * uiScale)
						local alpha = ribbon.alpha * strength * aProf * pathEnv
						local ex1, ey1 = x1 - dx * 0.16, y1 - dy * 0.16
						local ex2, ey2 = x2 + dx * 0.16, y2 + dy * 0.16
						line:SetStartPoint("BOTTOMLEFT", senseRoot, ex1, ey1)
						line:SetEndPoint("BOTTOMLEFT", senseRoot, ex2, ey2)
						line:SetThickness(thick)
						line:SetAlpha(alpha)
						line:Show()
						core:SetStartPoint("BOTTOMLEFT", senseRoot, ex1, ey1)
						core:SetEndPoint("BOTTOMLEFT", senseRoot, ex2, ey2)
						core:SetThickness(math.max(0.8, thick * 0.45))
						core:SetAlpha(alpha * 0.55)
						core:Show()
					else
						line:Hide()
						core:Hide()
					end
				end
			else
				HideRibbon(ribbon)
			end
		elseif t <= 0 then
			active = true
			HideRibbon(ribbon)
		else
			HideRibbon(ribbon)
		end
	end

	for _, spark in ipairs(senseSparks) do
		local t = sensePulse.age - spark.delay
		if t > 0 and t < spark.duration then
			active = true
			local p = t / spark.duration
			local lane = spark.lane + spark.laneJitter
			local phase = spark.phase + spark.phaseJitter
			local x, y, depthScale, rot = SparkTangent(
				lane, spark.heightBias, spark.amp, spark.freq, phase, p, angle, w, h, spark.depthLayer
			)
			local envelope = math.sin(p * math.pi)
			local twinkle = 0.72 + 0.28 * math.sin(t * 11 + phase)
			local size = spark.size * uiScale * depthScale * (0.75 + 0.25 * twinkle)
			spark.texture:SetSize(size, size)
			spark.texture:ClearAllPoints()
			spark.texture:SetPoint("CENTER", senseRoot, "BOTTOMLEFT", x * w, y * h)
			spark.texture:SetRotation(rot)
			spark.texture:SetAlpha(spark.alpha * strength * (envelope ^ 0.8) * twinkle)
			spark.texture:Show()
		elseif t <= 0 then
			active = true
			spark.texture:Hide()
		else
			spark.texture:Hide()
		end
	end

	if not active then
		HideSense()
	end
end

local function EnsureSenseOverlay()
	if senseRoot then
		return
	end
	local parent = WorldFrame or UIParent
	senseRoot = CreateFrame("Frame", "ForeverPlusGuidingWindSense", parent)
	senseRoot:SetAllPoints(parent)
	senseRoot:SetFrameStrata("LOW")
	senseRoot:EnableMouse(false)

	senseRibbons = {}
	for i, spec in ipairs(RIBBON_SPECS) do
		local segs, cores = {}, {}
		for s = 1, RIBBON_SEGMENTS do
			local line = senseRoot:CreateLine(nil, "ARTWORK", nil, 0)
			line:SetTexture(RIBBON_TEXTURE, "CLAMP", "CLAMP")
			line:SetBlendMode("ADD")
			line:SetVertexColor(unpack(GOLD_RIBBON))
			line:Hide()
			segs[s] = line

			local core = senseRoot:CreateLine(nil, "ARTWORK", nil, 1)
			core:SetTexture(RIBBON_TEXTURE, "CLAMP", "CLAMP")
			core:SetBlendMode("ADD")
			core:SetVertexColor(unpack(GOLD_CORE))
			core:Hide()
			cores[s] = core
		end
		senseRibbons[i] = {
			segments = segs, cores = cores,
			lane = spec[1], heightBias = spec[2], delay = spec[3], duration = spec[4],
			span = spec[5], thickness = spec[6], amp = spec[7], freq = spec[8], phase = spec[9],
			depthLayer = spec[10], alpha = spec[11],
			laneJitter = 0, heightJitter = 0, phaseJitter = 0,
		}
	end

	senseSparks = {}
	for i, spec in ipairs(SPARK_SPECS) do
		local tex = senseRoot:CreateTexture(nil, "ARTWORK", nil, 2)
		tex:SetTexture(ATLAS_TEXTURE)
		tex:SetTexCoord(unpack(spec[11] and TILE_EMBER or TILE_MOTE))
		tex:SetBlendMode("ADD")
		tex:SetVertexColor(unpack(spec[12] and GOLD_SPARK_ALT or GOLD_SPARK))
		tex:Hide()
		senseSparks[i] = {
			texture = tex,
			lane = spec[1], heightBias = spec[2], delay = spec[3], duration = spec[4],
			size = spec[5], amp = spec[6], freq = spec[7], phase = spec[8],
			depthLayer = spec[9], alpha = spec[10],
			laneJitter = 0, phaseJitter = 0,
		}
	end

	ns.SetUpdate(senseRoot, "GuidingWind: sense pulse", UpdateSense)
	senseRoot:Hide()
end

local function StartSense(angle, options)
	options = options or {}
	EnsureSenseOverlay()
	senseRoot:SetFrameStrata(options.preview and "FULLSCREEN_DIALOG" or "LOW")

	local normAngle = GuidingWind.NormalizeAngle(angle)
	local worldBearing = options.worldBearing
	if not worldBearing and options.live then
		local facing = ns.Number(GetPlayerFacing())
		if facing then
			worldBearing = normAngle + facing
		end
	end

	for _, ribbon in ipairs(senseRibbons) do
		HideRibbon(ribbon)
		ribbon.laneJitter = (math.random() - 0.5) * 0.04
		ribbon.heightJitter = (math.random() - 0.5) * 0.04
		ribbon.phaseJitter = (math.random() - 0.5) * 0.8
	end
	for _, spark in ipairs(senseSparks) do
		spark.texture:Hide()
		spark.laneJitter = (math.random() - 0.5) * 0.06
		spark.phaseJitter = (math.random() - 0.5) * 1.0
	end

	sensePulse = {
		age = 0,
		angle = normAngle,
		worldBearing = worldBearing,
		strength = SenseStrength(),
		live = options.live and true or false,
		preview = options.preview and true or false,
		kind = options.kind or "preview",
	}
	senseRoot:Show()
	UpdateSense(senseRoot, 0)
	return true
end

local function SenseBlocked()
	if InCombatLockdown() then
		return true
	end
	local dead = UnitIsDeadOrGhost and UnitIsDeadOrGhost("player")
	if not ns.Secret(dead) and dead then
		return true
	end
	local onTaxi = UnitOnTaxi and UnitOnTaxi("player")
	if not ns.Secret(onTaxi) and onTaxi then
		return true
	end
	if WorldMapFrame and not WorldMapFrame:IsForbidden() and WorldMapFrame:IsShown() then
		return true
	end
	if GuidingWind.GetState and GuidingWind.GetState().active then
		return true
	end
	return false
end

local function CooldownReady(key, now)
	if now - lastGlobalAt < SENSE_GLOBAL_COOLDOWN then
		return false
	end
	local seenAt = lastByKey[key]
	if seenAt and now - seenAt < SENSE_TARGET_COOLDOWN then
		return false
	end
	return true
end

local function RecordTrigger(key, now)
	lastGlobalAt = now
	if not lastByKey[key] then
		if keyCount >= MAX_TRACKED_KEYS then
			for oldKey, oldTime in pairs(lastByKey) do
				if now - oldTime >= SENSE_TARGET_COOLDOWN then
					lastByKey[oldKey] = nil
					keyCount = keyCount - 1
				end
			end
		end
		keyCount = keyCount + 1
	end
	lastByKey[key] = now
end

local function Bearing(px, py, tx, ty, width, height, facing)
	local waypoint = ns:GetModule("Waypoint")
	if waypoint and waypoint.Bearing then
		return waypoint.Bearing(px, py, tx, ty, width, height, facing)
	end
	local east, south = (tx - px) * width, (ty - py) * height
	return math.sqrt(east * east + south * south), math.atan2(-east, -south) - (facing or 0)
end

-- Pure proximity selection over uncollected Library books and MapDiscoveries on mapID.
-- Returns { key, kind, distance, angle, worldBearing } for the closest eligible target within SENSE_RADIUS_YARDS.
function GuidingWind.FindNearbySenseTarget(mapID, px, py, width, height, facing, now)
	now = ns.Number(now) or ns.Number(GetTime(), 0)
	if not (mapID and px and py and width and height and width > 0 and height > 0 and facing) then
		return nil
	end
	if now - lastGlobalAt < SENSE_GLOBAL_COOLDOWN then
		return nil
	end

	local best
	local function Consider(key, kind, tx, ty)
		if not CooldownReady(key, now) then
			return
		end
		local dist, rawAngle = Bearing(px, py, tx, ty, width, height, facing)
		if dist > SENSE_RADIUS_YARDS then
			return
		end
		if not best or dist < best.distance then
			local angle = dist < 1.5 and 0 or GuidingWind.NormalizeAngle(rawAngle)
			best = {
				key = key,
				kind = kind,
				distance = dist,
				angle = angle,
				worldBearing = dist >= 1.5 and (angle + facing) or nil,
			}
		end
	end

	local library = ns:GetModule("Library")
	if library and library.UncollectedPositions then
		for _, entry in ipairs(library.UncollectedPositions(mapID)) do
			Consider("book:" .. entry.id, "book", entry.x, entry.y)
		end
	end

	local discoveries = ns.MapDiscoveries and ns.MapDiscoveries[mapID]
	local isUnfound = ns.MapSymbols and ns.MapSymbols.IsUnfoundDiscovery
	if discoveries and isUnfound then
		local faction = UnitFactionGroup and UnitFactionGroup("player")
		if ns.Secret(faction) then
			faction = nil
		end
		for _, discovery in ipairs(discoveries) do
			if isUnfound(discovery, faction) then
				local key = "discovery:" .. tostring(discovery.id)
				for _, pt in ipairs(discovery.points or {}) do
					if pt[1] and pt[2] then
						Consider(key, "discovery", pt[1] / 100, pt[2] / 100)
					end
				end
			end
		end
	end

	return best
end

-- Screen-relative angle from character screen anchor (0.5, 0.44) toward a nameplate.
-- Returns angle (radians), or nil if the plate exists but is not yet positioned; false if unreadable/forbidden.
local function NameplateAngle(unit)
	local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
	if not plate or ns.Secret(plate) or (plate.IsForbidden and plate:IsForbidden()) then
		return false
	end
	local ok, cx, cy = pcall(plate.GetCenter, plate)
	if not ok then
		return false
	end
	cx, cy = ns.Number(cx), ns.Number(cy)
	if not (cx and cy) then
		return nil
	end
	local okS, pScale = pcall(plate.GetEffectiveScale, plate)
	local scale = (okS and ns.Number(pScale)) or 1
	local root = WorldFrame
	local rw = ns.Number(root and root.GetWidth and root:GetWidth(), 0)
	local rh = ns.Number(root and root.GetHeight and root:GetHeight(), 0)
	local rScale = ns.Number(root and root.GetEffectiveScale and root:GetEffectiveScale(), 1)
	if rw <= 0 or rh <= 0 then
		root = UIParent
		rw = ns.Number(root and root.GetWidth and root:GetWidth(), 0)
		rh = ns.Number(root and root.GetHeight and root:GetHeight(), 0)
		rScale = ns.Number(root and root.GetEffectiveScale and root:GetEffectiveScale(), 1)
	end
	if rw <= 0 or rh <= 0 then
		return false
	end
	local nx = (cx * scale) / (rw * rScale)
	local ny = (cy * scale) / (rh * rScale)
	local sdx, sdy = nx - 0.50, ny - 0.44
	if sdx * sdx + sdy * sdy < 0.0004 then
		return 0
	end
	return GuidingWind.NormalizeAngle(math.atan2(-sdx, sdy))
end

local function IsLivingRare(unit)
	if ns.Secret(unit) or type(unit) ~= "string" then
		return nil
	end
	local classification = UnitClassification and UnitClassification(unit)
	local dead = UnitIsDead and UnitIsDead(unit)
	local guid = UnitGUID and UnitGUID(unit)
	if ns.Secret(classification) or ns.Secret(dead) or ns.Secret(guid) then
		return nil
	end
	if not RARE[classification] or dead or type(guid) ~= "string" or guid == "" then
		return nil
	end
	return guid
end

local function TriggerRareSense(guid, now, angle)
	local key = "rare:" .. guid
	if not CooldownReady(key, now) or SenseBlocked() then
		return false
	end
	RecordTrigger(key, now)
	return StartSense(angle or 0, { live = false, kind = "rare" })
end

function GuidingWind.SenseRareUnit(unit, now)
	if not (GuidingWind.db and GuidingWind.db.enabled and GuidingWind.db.sensePulse) then
		return false
	end
	if SenseBlocked() then
		return false
	end
	local guid = IsLivingRare(unit)
	if not guid then
		return false
	end
	now = ns.Number(now) or ns.Number(GetTime(), 0)
	if not CooldownReady("rare:" .. guid, now) then
		return false
	end
	local angle = NameplateAngle(unit)
	if angle == nil then
		-- Nameplate not laid out on the frame it was added: sample once on the next frame.
		ns.NextFrame("GuidingWind: rare sense", function()
			if not (GuidingWind.db and GuidingWind.db.enabled and GuidingWind.db.sensePulse) then
				return
			end
			local liveGuid = IsLivingRare(unit)
			if liveGuid ~= guid then
				return
			end
			local resolved = NameplateAngle(unit)
			TriggerRareSense(guid, ns.Number(GetTime(), 0), type(resolved) == "number" and resolved or 0)
		end)
		return true
	end
	return TriggerRareSense(guid, now, type(angle) == "number" and angle or 0)
end

local function OnNameplateAdded(_, _, unit)
	GuidingWind.SenseRareUnit(unit)
end

function GuidingWind.CheckNearbySense(now)
	if not (GuidingWind.db and GuidingWind.db.enabled and GuidingWind.db.sensePulse) then
		return false
	end
	if SenseBlocked() then
		return false
	end
	now = ns.Number(now) or ns.Number(GetTime(), 0)
	if now - lastGlobalAt < SENSE_GLOBAL_COOLDOWN then
		return false
	end
	local mapID = C_Map and C_Map.GetBestMapForUnit and ns.Number(C_Map.GetBestMapForUnit("player"))
	if not mapID then
		return false
	end
	local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(mapID, "player")
	if not pos or ns.Secret(pos) then
		return false
	end
	local px, py = pos:GetXY()
	px, py = ns.Number(px), ns.Number(py)
	if not (px and py) or (px == 0 and py == 0) then
		return false
	end
	if not C_Map.GetMapWorldSize then
		return false
	end
	local width, height = C_Map.GetMapWorldSize(mapID)
	width, height = ns.Number(width, 0), ns.Number(height, 0)
	local facing = ns.Number(GetPlayerFacing())
	if width <= 0 or height <= 0 or not facing then
		return false
	end
	local target = GuidingWind.FindNearbySenseTarget(mapID, px, py, width, height, facing, now)
	if not target then
		return false
	end
	RecordTrigger(target.key, now)
	return StartSense(target.angle, {
		live = target.worldBearing ~= nil,
		worldBearing = target.worldBearing,
		kind = target.kind,
	})
end

local ScheduleSense

local function OnSenseTick()
	senseTicker = nil
	if not (GuidingWind.db and GuidingWind.db.enabled and GuidingWind.db.sensePulse) then
		return
	end
	if InCombatLockdown() then
		return
	end
	GuidingWind.CheckNearbySense()
	ScheduleSense()
end

function GuidingWind.PreviewSense(angle)
	return StartSense(angle or 0, { live = false, preview = true, kind = "preview" })
end

function GuidingWind.ResetSenseCooldowns()
	lastGlobalAt = -1e9
	wipe(lastByKey)
	keyCount = 0
end

function GuidingWind.GetSenseState()
	return {
		active = sensePulse ~= nil,
		angle = sensePulse and sensePulse.angle or nil,
		kind = sensePulse and sensePulse.kind or nil,
		watcherActive = senseTicker ~= nil,
		rootShown = senseRoot and senseRoot:IsShown() or false,
	}
end

local function CancelSenseTicker()
	if senseTicker then
		senseTicker:Cancel()
		senseTicker = nil
	end
end

ScheduleSense = function()
	CancelSenseTicker()
	if not (GuidingWind.db and GuidingWind.db.enabled and GuidingWind.db.sensePulse) then
		return
	end
	if InCombatLockdown() then
		return
	end
	local pending
	pending = ns.NewTimer("GuidingWind: sense", SENSE_POLL_INTERVAL, function()
		if senseTicker == pending then
			OnSenseTick()
		end
	end)
	senseTicker = pending
end

local function SyncSense(inCombat)
	local on = GuidingWind.db and GuidingWind.db.enabled and GuidingWind.db.sensePulse and true or false
	local combat = inCombat
	if combat == nil then
		combat = InCombatLockdown()
	end
	GuidingWind:ToggleEvent("NAME_PLATE_UNIT_ADDED", on, OnNameplateAdded)
	if on and not combat then
		if not senseTicker then
			ScheduleSense()
		end
	else
		CancelSenseTicker()
		if not on and sensePulse and not sensePulse.preview then
			HideSense()
		end
	end
end

local function UpdateSenseStrength()
	if sensePulse then
		sensePulse.strength = SenseStrength()
	end
end

P.SyncSense = SyncSense
P.UpdateSenseStrength = UpdateSenseStrength
