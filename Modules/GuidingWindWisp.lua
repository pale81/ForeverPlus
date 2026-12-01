-- Guiding Wind style "Irrwischzug" (Wisp Stream): a luminous procession of Azerothian wisps
-- awakens around the character, weaves a 3D braided double-helix of biome-attuned wind currents
-- toward the destination, trails sparkling stardust and zone foliage in its wake, and blooms into
-- a gentle runic beacon at the horizon.
local _, ns = ...
local L = ns.L
local GuidingWind = ns:GetModule("GuidingWind")
local P = ns.GuidingWindPrivate
local ATLAS_TEXTURE, BIOMES, PlayWindSound, RIBBON_TEXTURE =
	P.ATLAS_TEXTURE, P.BIOMES, P.PlayWindSound, P.RIBBON_TEXTURE
local RibbonTaper = P.RibbonTaper

local WISP_TEXTURE = [[Interface\AddOns\ForeverPlus\Media\GuidingWindWisp]]
local PI = math.pi
local TWO_PI = PI * 2

-- 2x2 atlas UV tiles in Media/GuidingWindWisp.tga (512x512) with 1px inset against bilinear bleed.
local PAD = 1 / 512
local TILE_CORE = { PAD, 0.5 - PAD, PAD, 0.5 - PAD }
local TILE_HALO = { 0.5 + PAD, 1 - PAD, PAD, 0.5 - PAD }
local TILE_SPARK = { PAD, 0.5 - PAD, 0.5 + PAD, 1 - PAD }
local TILE_BLOOM = { 0.5 + PAD, 1 - PAD, 0.5 + PAD, 1 - PAD }

local ANCHOR_X, ANCHOR_Y = 0.50, 0.41
local RIBBON_SEGMENTS = 16
local GLINT_SEGMENTS = 6
local TRAIL_SEGMENTS = 10
local SPARK_COUNT, SPARK_AUTO_COUNT = 16, 6
local LEAF_COUNT, LEAF_AUTO_COUNT = 16, 6

-- Biome-attuned Azerothian spirit palettes: { core, primary, secondary, spark }
local SPIRIT_PALETTES = {
	forest = {
		core = { 0.72, 1.00, 0.88 },
		primary = { 0.42, 0.98, 0.76 },
		secondary = { 0.74, 0.98, 1.00 },
		spark = { 0.58, 1.00, 0.72 },
	},
	autumn = {
		core = { 1.00, 0.96, 0.76 },
		primary = { 1.00, 0.82, 0.36 },
		secondary = { 1.00, 0.94, 0.74 },
		spark = { 1.00, 0.68, 0.24 },
	},
	snow = {
		core = { 0.90, 0.98, 1.00 },
		primary = { 0.58, 0.90, 1.00 },
		secondary = { 0.90, 0.98, 1.00 },
		spark = { 0.68, 0.94, 1.00 },
	},
	desert = {
		core = { 1.00, 0.95, 0.78 },
		primary = { 1.00, 0.80, 0.44 },
		secondary = { 0.98, 0.92, 0.76 },
		spark = { 0.96, 0.72, 0.32 },
	},
	volcanic = {
		core = { 1.00, 0.90, 0.62 },
		primary = { 1.00, 0.52, 0.16 },
		secondary = { 1.00, 0.82, 0.36 },
		spark = { 1.00, 0.64, 0.20 },
	},
	marsh = {
		core = { 0.80, 1.00, 0.92 },
		primary = { 0.48, 0.98, 0.76 },
		secondary = { 0.76, 0.64, 1.00 },
		spark = { 0.64, 0.96, 0.92 },
	},
	neutral = {
		core = { 0.88, 0.96, 1.00 },
		primary = { 0.62, 0.86, 1.00 },
		secondary = { 0.94, 0.98, 1.00 },
		spark = { 0.76, 0.92, 1.00 },
	},
	ghost = {
		core = { 0.84, 0.95, 1.00 },
		primary = { 0.52, 0.82, 1.00 },
		secondary = { 0.86, 0.94, 1.00 },
		spark = { 0.62, 0.88, 1.00 },
	},
}

-- Braided wind streams: { delay, duration, span, thickness, alpha, turns, phase, radius, colorRole, manualOnly }
local STREAM_SPECS = {
	-- Hero 3D double-helix strands
	{ 0.04, 1.38, 0.50, 18.0, 0.74, 1.65, 0.00, 0.072, "primary",   false },
	{ 0.10, 1.42, 0.48, 16.5, 0.68, 1.65, PI,   0.072, "secondary", true  },
	-- Central gossamer slipstream anchoring the exact heading
	{ 0.00, 1.32, 0.54, 13.5, 0.66, 0.55, 1.20, 0.022, "core",      false },
	-- Outer airy silk filaments (manual summon)
	{ 0.18, 1.46, 0.42, 9.5,  0.46, 1.20, 1.75, 0.115, "secondary", true  },
	{ 0.25, 1.44, 0.40, 9.0,  0.44, 1.20, 4.90, 0.115, "primary",   true  },
}

-- Living wisps: { delay, duration, size, turns, phase, radius, wake, haloCount, colorRole, manualOnly }
local WISP_SPECS = {
	{ 0.02, 1.56, 76, 1.35, 0.00, 0.036, 0.28, 2, "core",      false }, -- Lead Spirit
	{ 0.16, 1.64, 52, 1.80, PI,   0.078, 0.24, 1, "primary",   false }, -- Primary Companion
	{ 0.28, 1.58, 44, 2.05, 1.90, 0.095, 0.22, 0, "secondary", true  }, -- Escort 1
	{ 0.40, 1.66, 40, 1.90, 4.10, 0.088, 0.22, 0, "spark",     true  }, -- Escort 2
	{ 0.52, 1.60, 36, 2.20, 5.40, 0.102, 0.20, 0, "primary",   true  }, -- Escort 3
}

local W = {} -- overlay state
local ptX, ptY, ptScale, ptDepth = {}, {}, {}, {}

local function Smooth(x)
	if x <= 0 then return 0 end
	if x >= 1 then return 1 end
	return x * x * (3 - 2 * x)
end

-- Snappy initial acceleration, long poised glide into the horizon.
local function Ease(p)
	if p <= 0 then return 0 end
	if p >= 1 then return 1 end
	return 1 - ((1 - p) ^ 1.52)
end

-- Deterministic golden-ratio spread for balanced spark and foliage swarms.
local function Spread(i, k)
	return (i * k) % 1
end

-- Evaluates the central 3D-projected guide spine at progress p in [0..1].
-- Returns normalized screen (x, y), perspective scale, and unit normal (nx, ny).
local function SpinePoint(angle, p)
	local dx, dy = -math.sin(angle), math.cos(angle)
	local forward = math.max(0, dy)
	local backward = math.max(0, -dy)
	local fBlend = forward * forward * (3 - 2 * forward)
	local e = Ease(p)

	-- 1. Wide sweeping track for sideways / diagonal / behind targets.
	local sweepTravel = 0.90 - 0.14 * backward
	local sx = ANCHOR_X + dx * (e - 0.34) * sweepTravel
	local sy = ANCHOR_Y + dy * (e - 0.34) * sweepTravel + 0.04 * math.sin(e * PI) * (1 - backward)

	if backward > 0 then
		-- Behind: sweep around the nearer turning shoulder and glide toward the foreground.
		local turn = angle >= 0 and -1 or 1
		local arc = math.sin(e * PI)
		sx = sx + turn * 0.26 * backward * arc
		sy = sy - 0.06 * backward * e
	end

	-- 2. True 3D perspective recession when blowing forward toward the horizon.
	local invDepth = 1 / (1 + 2.35 * e)
	local persp = (1 - invDepth) / (1 - (1 / 3.35))
	local startX = ANCHOR_X - dx * 0.18
	local startY = 0.24
	local endX = ANCHOR_X + dx * 0.34
	local endY = 0.65
	local px = startX + (endX - startX) * persp
	local py = startY + (endY - startY) * persp + 0.025 * math.sin(persp * PI)

	local x = sx + (px - sx) * fBlend
	local y = sy + (py - sy) * fBlend

	-- Perspective scale: bold near the player, delicate at the horizon; grows when sweeping toward viewer.
	local scale = (1 - fBlend) * (0.94 + 0.42 * backward * e) + fBlend * (0.34 + 0.96 * invDepth)
	return x, y, scale, -dy, dx
end

-- Computes a point on a 3D double-helix braided around the spine.
-- Returns normalized (x, y), combined perspective scale, and helix front/back depth (0.6..1.0).
local function HelixPoint(angle, p, turns, phase, radius)
	local x, y, scale, nx, ny = SpinePoint(angle, p)
	local e = Ease(p)
	local env = Smooth(p / 0.15) * (1 - 0.56 * e)
	local theta = e * turns * TWO_PI + phase
	local r = radius * env * (0.55 + 0.45 * scale)
	local across = math.cos(theta) * r
	local vertical = math.sin(theta) * r * 0.34
	local zDepth = 0.78 + 0.22 * math.sin(theta)
	return x + nx * across, y + ny * across + vertical, scale * (0.84 + 0.16 * zDepth), zDepth
end

-- Exported pure helpers for regression tests.
GuidingWind.WispSpinePoint = SpinePoint
GuidingWind.WispHelixPoint = HelixPoint

local function HideList(list)
	for _, item in ipairs(list) do
		item:Hide()
	end
end

local function HideAll()
	W.gust = nil
	if not W.root then
		return
	end
	for _, stream in ipairs(W.streams) do
		HideList(stream.segments)
		HideList(stream.glints)
	end
	for _, wisp in ipairs(W.wisps) do
		wisp.core:Hide()
		if wisp.haloOuter then wisp.haloOuter:Hide() end
		if wisp.haloInner then wisp.haloInner:Hide() end
		HideList(wisp.trail)
	end
	for _, spark in ipairs(W.sparks) do
		spark.texture:Hide()
	end
	for _, leaf in ipairs(W.leaves) do
		leaf.texture:Hide()
	end
	W.awakeBloom:Hide()
	W.awakeHalo:Hide()
	W.beaconBloom:Hide()
	W.beaconHalo:Hide()
	W.beaconCore:Hide()
	W.root:Hide()
end

local function SetLine(line, x1, y1, x2, y2, thickness, alpha)
	if alpha < 0.006 or (x2 - x1) ^ 2 + (y2 - y1) ^ 2 < 0.25 then
		line:Hide()
		return
	end
	local ex, ey = (x2 - x1) * 0.18, (y2 - y1) * 0.18
	line:SetStartPoint("BOTTOMLEFT", W.root, x1 - ex, y1 - ey)
	line:SetEndPoint("BOTTOMLEFT", W.root, x2 + ex, y2 + ey)
	line:SetThickness(math.max(1.0, thickness))
	line:SetAlpha(alpha)
	line:Show()
end

local function DrawAwakening(gust, w, h, uiScale, strength)
	local dur = gust.manual and 0.68 or 0.48
	if gust.age >= dur then
		W.awakeBloom:Hide()
		W.awakeHalo:Hide()
		return false
	end
	local q = gust.age / dur
	local env = Smooth(q / 0.22) * Smooth((1 - q) / 0.58)
	local base = (gust.manual and 1.0 or 0.55) * strength * env
	local ax, ay = ANCHOR_X * w, ANCHOR_Y * h

	local bloomSize = (110 + 135 * Ease(q)) * uiScale
	W.awakeBloom:SetSize(bloomSize, bloomSize)
	W.awakeBloom:SetPoint("CENTER", W.root, "BOTTOMLEFT", ax, ay)
	W.awakeBloom:SetAlpha(0.42 * base)
	W.awakeBloom:Show()

	local haloSize = (72 + 125 * Ease(q)) * uiScale
	W.awakeHalo:SetSize(haloSize, haloSize)
	W.awakeHalo:SetPoint("CENTER", W.root, "BOTTOMLEFT", ax, ay)
	W.awakeHalo:SetRotation(gust.age * 1.45)
	W.awakeHalo:SetAlpha(0.50 * base)
	W.awakeHalo:Show()
	return true
end

local function DrawStream(stream, gust, w, h, uiScale, strength)
	if stream.manualOnly and not gust.manual then
		HideList(stream.segments)
		HideList(stream.glints)
		return false
	end
	local t = gust.age - stream.delay
	if t <= 0 then
		return true
	end
	if t >= stream.duration * (1 + stream.span) then
		HideList(stream.segments)
		HideList(stream.glints)
		return false
	end
	local pHead = t / stream.duration
	local pTail = pHead - stream.span
	local pStart, pEnd = math.max(0, pTail), math.min(1, pHead)
	local visible = pEnd - pStart
	if visible <= 0.008 then
		HideList(stream.segments)
		HideList(stream.glints)
		return true
	end
	local phase = stream.phase + stream.phaseJitter
	for i = 0, RIBBON_SEGMENTS do
		local ps = pStart + (i / RIBBON_SEGMENTS) * visible
		local x, y, scale, zDepth = HelixPoint(gust.angle, ps, stream.turns, phase, stream.radius)
		ptX[i], ptY[i], ptScale[i], ptDepth[i] = x * w, y * h, scale, zDepth
	end
	local firstGlint = RIBBON_SEGMENTS - #stream.glints + 1
	for s = 1, RIBBON_SEGMENTS do
		local line = stream.segments[s]
		local glint = s >= firstGlint and stream.glints[s - firstGlint + 1] or nil
		local x1, y1, x2, y2 = ptX[s - 1], ptY[s - 1], ptX[s], ptY[s]
		local pMid = pStart + ((s - 0.5) / RIBBON_SEGMENTS) * visible
		local width, fade = RibbonTaper((pMid - pTail) / stream.span)
		local env = math.sin(pMid * PI) ^ 0.65
		local scale = (ptScale[s - 1] + ptScale[s]) * 0.5
		local zDepth = (ptDepth[s - 1] + ptDepth[s]) * 0.5
		local thick = stream.thickness * (0.16 + 0.84 * width) * scale * uiScale
		local alpha = stream.alpha * strength * fade * env * zDepth
		SetLine(line, x1, y1, x2, y2, thick, alpha)
		if glint then
			SetLine(glint, x1, y1, x2, y2, thick * 0.44, alpha * 0.55)
		end
	end
	return true
end

local function DrawWisp(wisp, gust, w, h, uiScale, strength)
	if wisp.manualOnly and not gust.manual then
		wisp.core:Hide()
		if wisp.haloOuter then wisp.haloOuter:Hide() end
		if wisp.haloInner then wisp.haloInner:Hide() end
		HideList(wisp.trail)
		return false
	end
	local t = gust.age - wisp.delay
	if t <= 0 then
		return true
	end
	local p = t / wisp.duration
	if p >= 1 + wisp.wake then
		wisp.core:Hide()
		if wisp.haloOuter then wisp.haloOuter:Hide() end
		if wisp.haloInner then wisp.haloInner:Hide() end
		HideList(wisp.trail)
		return false
	end

	local phase = wisp.phase + wisp.phaseJitter
	-- Continuous helical comet-ribbon tail tracing the wisp's exact recent 3D path.
	local past, head = math.max(0, p - wisp.wake), math.min(1, p)
	local span = head - past
	if span > 0.005 then
		for i = 0, TRAIL_SEGMENTS do
			local ps = past + (i / TRAIL_SEGMENTS) * span
			local x, y, scale, zDepth = HelixPoint(gust.angle, ps, wisp.turns, phase, wisp.radius)
			ptX[i], ptY[i], ptScale[i], ptDepth[i] = x * w, y * h, scale, zDepth
		end
		for s = 1, TRAIL_SEGMENTS do
			local frac = (s - 0.5) / TRAIL_SEGMENTS -- 0 = tail tip, 1 = right behind wisp
			local pMid = past + frac * span
			local fade = Smooth(pMid / 0.10) * Smooth((1 - pMid) / 0.18) * (frac ^ 1.35)
			local scale = (ptScale[s - 1] + ptScale[s]) * 0.5
			local zDepth = (ptDepth[s - 1] + ptDepth[s]) * 0.5
			local thick = wisp.size * (0.06 + 0.24 * (frac ^ 0.75)) * scale * uiScale
			local alpha = 0.72 * strength * fade * zDepth
			SetLine(wisp.trail[s], ptX[s - 1], ptY[s - 1], ptX[s], ptY[s], thick, alpha)
		end
	else
		HideList(wisp.trail)
	end

	if p >= 1 then
		wisp.core:Hide()
		if wisp.haloOuter then wisp.haloOuter:Hide() end
		if wisp.haloInner then wisp.haloInner:Hide() end
		return true
	end

	local x, y, scale, zDepth = HelixPoint(gust.angle, p, wisp.turns, phase, wisp.radius)
	local px, py = x * w, y * h
	local pulse = 0.88 + 0.12 * math.sin(gust.age * 9.5 + phase)
	local env = Smooth(p / 0.11) * Smooth((1 - p) / 0.20)
	local coreSize = wisp.size * scale * uiScale * pulse
	local alpha = math.min(1, strength * env * (0.78 + 0.22 * zDepth))

	wisp.core:SetSize(coreSize, coreSize)
	wisp.core:SetPoint("CENTER", W.root, "BOTTOMLEFT", px, py)
	wisp.core:SetRotation(gust.age * 1.1 + phase)
	wisp.core:SetAlpha(alpha)
	wisp.core:Show()

	if wisp.haloOuter then
		local hSize = coreSize * 1.52
		wisp.haloOuter:SetSize(hSize, hSize)
		wisp.haloOuter:SetPoint("CENTER", W.root, "BOTTOMLEFT", px, py)
		wisp.haloOuter:SetRotation(gust.age * 1.85 + phase)
		wisp.haloOuter:SetAlpha(alpha * 0.62)
		wisp.haloOuter:Show()
	end
	if wisp.haloInner then
		local iSize = coreSize * 1.16
		wisp.haloInner:SetSize(iSize, iSize)
		wisp.haloInner:SetPoint("CENTER", W.root, "BOTTOMLEFT", px, py)
		wisp.haloInner:SetRotation(-gust.age * 2.55 + phase)
		wisp.haloInner:SetAlpha(alpha * 0.50)
		wisp.haloInner:Show()
	end
	return true
end

local function DrawSpark(spark, gust, w, h, uiScale, strength)
	if spark.manualOnly and not gust.manual then
		spark.texture:Hide()
		return false
	end
	local t = gust.age - spark.delay
	if t <= 0 then
		return true
	end
	if t >= spark.duration then
		spark.texture:Hide()
		return false
	end
	local p = t / spark.duration
	local phase = spark.phase + spark.phaseJitter
	local x, y, scale = HelixPoint(gust.angle, p, spark.turns, phase, spark.radius)
	local xPrev, yPrev = HelixPoint(gust.angle, math.max(0, p - 0.015), spark.turns, phase, spark.radius)
	local driftY = 0.028 * (p * p)
	local size = spark.size * scale * uiScale
	local twinkle = 0.72 + 0.28 * math.sin(t * 14 + phase)
	local alpha = 0.78 * strength * Smooth(p / 0.14) * Smooth((1 - p) / 0.34) * twinkle

	spark.texture:SetSize(size * 1.45, size * 0.78)
	spark.texture:SetPoint("CENTER", W.root, "BOTTOMLEFT", x * w, (y + driftY) * h)
	spark.texture:SetRotation(math.atan2((y - yPrev) * h, (x - xPrev) * w))
	spark.texture:SetAlpha(alpha)
	spark.texture:Show()
	return true
end

local function DrawLeaf(leaf, gust, w, h, uiScale, strength)
	if not gust.showParticles or (leaf.manualOnly and not gust.manual) then
		leaf.texture:Hide()
		return false
	end
	local t = gust.age - leaf.delay
	if t <= 0 then
		return true
	end
	if t >= leaf.duration then
		leaf.texture:Hide()
		return false
	end
	local biome = gust.biome
	local p = t / leaf.duration
	local phase = leaf.phase + leaf.phaseJitter
	local x, y, scale = HelixPoint(gust.angle, p, leaf.turns, phase, leaf.radius)
	y = y + (biome.lift or 0) * Ease(p)
	local pulse = biome.pulse and (0.65 + 0.35 * math.sin(t * 7 + phase)) or 1
	local alpha = biome.alpha * strength * Smooth(p / 0.14) * Smooth((1 - p) / 0.30) * pulse
	local size = leaf.size * biome.size * uiScale * scale
	local tumble = biome.tumble or 0
	local height = tumble > 0 and size * (0.45 + 0.55 * math.abs(math.cos(t * tumble + phase))) or size
	local rot
	if biome.alignFlow then
		local xp, yp = HelixPoint(gust.angle, math.max(0, p - 0.014), leaf.turns, phase, leaf.radius)
		rot = math.atan2((y - yp) * h, (x - xp) * w)
	else
		rot = leaf.startRot + t * biome.spin * leaf.spinDir
	end
	leaf.texture:SetSize(size, height)
	leaf.texture:SetPoint("CENTER", W.root, "BOTTOMLEFT", x * w, y * h)
	leaf.texture:SetRotation(rot)
	leaf.texture:SetAlpha(alpha)
	leaf.texture:Show()
	return true
end

local function DrawBeacon(gust, w, h, uiScale, strength)
	local t = gust.age - 1.12
	local tx, ty = SpinePoint(gust.angle, 1.0)
	if t <= 0 or t >= 1.18 or tx < 0.05 or tx > 0.95 or ty < 0.05 or ty > 0.95 then
		W.beaconBloom:Hide()
		W.beaconHalo:Hide()
		W.beaconCore:Hide()
		return t <= 0
	end
	local q = t / 1.18
	local env = Smooth(q / 0.22) * Smooth((1 - q) / 0.55)
	local base = (gust.manual and 1.0 or 0.65) * strength * env
	local bx, by = tx * w, ty * h

	local bloomSize = (130 + 110 * Ease(q)) * uiScale
	W.beaconBloom:SetSize(bloomSize, bloomSize)
	W.beaconBloom:SetPoint("CENTER", W.root, "BOTTOMLEFT", bx, by)
	W.beaconBloom:SetAlpha(0.46 * base)
	W.beaconBloom:Show()

	local haloSize = (58 + 108 * Ease(q)) * uiScale
	W.beaconHalo:SetSize(haloSize, haloSize)
	W.beaconHalo:SetPoint("CENTER", W.root, "BOTTOMLEFT", bx, by)
	W.beaconHalo:SetRotation(-t * 1.25)
	W.beaconHalo:SetAlpha(0.62 * base)
	W.beaconHalo:Show()

	local coreSize = (46 + 18 * math.sin(q * PI)) * uiScale
	W.beaconCore:SetSize(coreSize, coreSize)
	W.beaconCore:SetPoint("CENTER", W.root, "BOTTOMLEFT", bx, by)
	W.beaconCore:SetAlpha(0.76 * base)
	W.beaconCore:Show()
	return true
end

local function OverlaySize()
	if not W.root then
		return 1200, 800
	end
	local w, h = W.root:GetSize()
	w, h = ns.Number(w), ns.Number(h)
	if not w or w < 100 or not h or h < 100 then
		return 1200, 800
	end
	return w, h
end

local function Update(_, delta)
	local gust = W.gust
	if not gust then
		HideAll()
		return
	end
	gust.age = gust.age + math.min(ns.Number(delta, 0), 0.1)
	if gust.live and gust.worldBearing then
		local facing = ns.Number(GetPlayerFacing())
		if facing then
			gust.angle = GuidingWind.NormalizeAngle(gust.worldBearing - facing)
		end
	end
	local db = GuidingWind.db
	local dbStrength = math.max(0.3, math.min(1.0, ns.Number(db and db.strength, 75) / 100))
	gust.showParticles = db and db.biomeParticles and true or false
	local strength = dbStrength * (gust.manual and 1.0 or 0.78)
	local w, h = OverlaySize()
	local uiScale = math.min(w / 1200, h / 800)

	local active = false
	active = DrawAwakening(gust, w, h, uiScale, strength) or active
	for _, stream in ipairs(W.streams) do
		active = DrawStream(stream, gust, w, h, uiScale, strength) or active
	end
	for _, wisp in ipairs(W.wisps) do
		active = DrawWisp(wisp, gust, w, h, uiScale, strength) or active
	end
	for _, spark in ipairs(W.sparks) do
		active = DrawSpark(spark, gust, w, h, uiScale, strength) or active
	end
	for _, leaf in ipairs(W.leaves) do
		active = DrawLeaf(leaf, gust, w, h, uiScale, strength) or active
	end
	active = DrawBeacon(gust, w, h, uiScale, strength) or active

	if not active then
		HideAll()
	end
end

local function NewLine(sublevel, blend)
	local line = W.root:CreateLine(nil, "ARTWORK", nil, sublevel)
	line:SetTexture(RIBBON_TEXTURE, "CLAMP", "CLAMP")
	line:SetBlendMode(blend)
	line:Hide()
	return line
end

local function NewWispTex(tile, layer, sublevel, blend)
	local tex = W.root:CreateTexture(nil, layer, nil, sublevel)
	tex:SetTexture(WISP_TEXTURE)
	tex:SetTexCoord(unpack(tile))
	tex:SetBlendMode(blend)
	tex:Hide()
	return tex
end

local function EnsureOverlay()
	if W.root then
		return
	end
	local parent = WorldFrame or UIParent
	W.root = CreateFrame("Frame", "ForeverPlusGuidingWindWisp", parent)
	W.root:SetAllPoints(parent)
	W.root:SetFrameStrata("LOW")
	W.root:EnableMouse(false)

	W.awakeBloom = NewWispTex(TILE_BLOOM, "BACKGROUND", 0, "ADD")
	W.awakeHalo = NewWispTex(TILE_HALO, "BACKGROUND", 1, "ADD")

	W.streams = {}
	for i, spec in ipairs(STREAM_SPECS) do
		local segments, glints = {}, {}
		for s = 1, RIBBON_SEGMENTS do
			segments[s] = NewLine(0, "BLEND")
		end
		for g = 1, GLINT_SEGMENTS do
			glints[g] = NewLine(1, "ADD")
		end
		W.streams[i] = {
			segments = segments, glints = glints,
			delay = spec[1], duration = spec[2], span = spec[3], thickness = spec[4],
			alpha = spec[5], turns = spec[6], phase = spec[7], radius = spec[8],
			colorRole = spec[9], manualOnly = spec[10], phaseJitter = 0,
		}
	end

	W.wisps = {}
	for i, spec in ipairs(WISP_SPECS) do
		local trail = {}
		for s = 1, TRAIL_SEGMENTS do
			trail[s] = NewLine(2, "ADD")
		end
		W.wisps[i] = {
			core = NewWispTex(TILE_CORE, "ARTWORK", 5, "ADD"),
			haloOuter = spec[8] >= 1 and NewWispTex(TILE_HALO, "ARTWORK", 4, "ADD") or nil,
			haloInner = spec[8] >= 2 and NewWispTex(TILE_HALO, "ARTWORK", 4, "ADD") or nil,
			trail = trail,
			delay = spec[1], duration = spec[2], size = spec[3], turns = spec[4],
			phase = spec[5], radius = spec[6], wake = spec[7], colorRole = spec[9],
			manualOnly = spec[10], phaseJitter = 0,
		}
	end

	W.sparks = {}
	for i = 1, SPARK_COUNT do
		W.sparks[i] = {
			texture = NewWispTex(TILE_SPARK, "ARTWORK", 3, "ADD"),
			delay = 0.08 + Spread(i, 0.381966) * 0.72,
			duration = 0.95 + Spread(i, 0.618034) * 0.45,
			size = 18 + Spread(i, 0.754878) * 16,
			turns = 1.45 + Spread(i, 0.569840) * 0.90,
			phase = i * 2.15,
			radius = 0.05 + Spread(i, 0.245122) * 0.09,
			manualOnly = i > SPARK_AUTO_COUNT,
			phaseJitter = 0,
		}
	end

	W.leaves = {}
	for i = 1, LEAF_COUNT do
		local tex = W.root:CreateTexture(nil, "ARTWORK", nil, 3)
		tex:SetTexture(ATLAS_TEXTURE)
		tex:Hide()
		W.leaves[i] = {
			texture = tex,
			delay = 0.08 + Spread(i, 0.414214) * 0.66,
			duration = 1.32 + Spread(i, 0.732051) * 0.42,
			size = 24 + Spread(i, 0.524890) * 14,
			turns = 1.15 + Spread(i, 0.618034) * 0.65,
			phase = i * 1.95,
			radius = 0.06 + Spread(i, 0.381966) * 0.08,
			spinDir = i % 2 == 0 and 1 or -1,
			secondary = i % 3 == 0,
			altColor = i % 2 == 0,
			manualOnly = i > LEAF_AUTO_COUNT,
			startRot = 0, phaseJitter = 0,
		}
	end

	W.beaconBloom = NewWispTex(TILE_BLOOM, "OVERLAY", 0, "ADD")
	W.beaconHalo = NewWispTex(TILE_HALO, "OVERLAY", 1, "ADD")
	W.beaconCore = NewWispTex(TILE_CORE, "OVERLAY", 2, "ADD")

	ns.SetUpdate(W.root, "GuidingWind: wisp stream", Update)
	W.root:Hide()
end

local function PaletteFor(biomeKey)
	local ghost = UnitIsGhost and UnitIsGhost("player")
	if not ns.Secret(ghost) and ghost then
		return SPIRIT_PALETTES.ghost
	end
	return SPIRIT_PALETTES[biomeKey] or SPIRIT_PALETTES.neutral
end

local function Start(angle, options)
	HideAll()
	EnsureOverlay()
	W.root:SetFrameStrata(options.preview and "FULLSCREEN_DIALOG" or "LOW")
	local normAngle = GuidingWind.NormalizeAngle(angle)
	local biomeKey = options.biome or GuidingWind.CurrentBiome()
	local biome = BIOMES[biomeKey] or BIOMES.neutral
	local palette = PaletteFor(biomeKey)
	local db = GuidingWind.db

	local worldBearing
	if options.live then
		local facing = ns.Number(GetPlayerFacing())
		if facing then
			worldBearing = normAngle + facing
		end
	end

	W.awakeBloom:SetVertexColor(unpack(palette.primary))
	W.awakeHalo:SetVertexColor(unpack(palette.secondary))
	W.beaconBloom:SetVertexColor(unpack(palette.primary))
	W.beaconHalo:SetVertexColor(unpack(palette.secondary))
	W.beaconCore:SetVertexColor(unpack(palette.core))

	for _, stream in ipairs(W.streams) do
		local col = palette[stream.colorRole] or palette.primary
		for _, line in ipairs(stream.segments) do
			line:SetVertexColor(unpack(col))
		end
		for _, glint in ipairs(stream.glints) do
			glint:SetVertexColor(unpack(palette.core))
		end
		stream.phaseJitter = (math.random() - 0.5) * 0.5
	end

	for _, wisp in ipairs(W.wisps) do
		local col = palette[wisp.colorRole] or palette.core
		wisp.core:SetVertexColor(unpack(col))
		if wisp.haloOuter then
			wisp.haloOuter:SetVertexColor(unpack(palette.primary))
		end
		if wisp.haloInner then
			wisp.haloInner:SetVertexColor(unpack(palette.secondary))
		end
		for _, line in ipairs(wisp.trail) do
			line:SetVertexColor(unpack(col))
		end
		wisp.phaseJitter = (math.random() - 0.5) * 0.45
	end

	for _, spark in ipairs(W.sparks) do
		spark.texture:SetVertexColor(unpack(palette.spark))
		spark.phaseJitter = (math.random() - 0.5) * 0.9
	end

	for _, leaf in ipairs(W.leaves) do
		local tile = (leaf.secondary and biome.secondaryTile) or biome.tile
		leaf.texture:SetTexCoord(unpack(tile))
		leaf.texture:SetBlendMode(biome.blend)
		leaf.texture:SetVertexColor(unpack(leaf.altColor and biome.particleAlt or biome.particle))
		leaf.startRot = math.random() * TWO_PI
		leaf.phaseJitter = (math.random() - 0.5) * 0.8
	end

	W.gust = {
		age = 0,
		angle = normAngle,
		worldBearing = worldBearing,
		biome = biome,
		biomeKey = biomeKey,
		showParticles = db and db.biomeParticles and true or false,
		manual = options.manual and true or false,
		live = options.live and true or false,
	}
	W.root:Show()
	Update(W.root, 0)
	if options.manual then
		PlayWindSound()
	end
	return true
end

GuidingWind.RegisterStyle({
	key = "wispStream",
	name = L.WIND_STYLE_WISP,
	start = Start,
	hide = HideAll,
	state = function()
		return W.gust, W.root and W.root:IsShown()
	end,
})
