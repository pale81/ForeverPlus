-- Guiding Wind style "Seidensturm": the wind lifts leaves around the character's feet, gathers them
-- with silk ribbons into one river that converges on the target direction (the horizon for targets
-- ahead), rolls pale sheen waves through the ground like grass bending in the wind, briefly darkens
-- the screen edges and lights the point the wind is heading for.
local _, ns = ...
local L = ns.L
local GuidingWind = ns:GetModule("GuidingWind")
local P = ns.GuidingWindPrivate
local ATLAS_TEXTURE, BIOMES, PlayWindSound, RIBBON_TEXTURE = P.ATLAS_TEXTURE, P.BIOMES, P.PlayWindSound, P.RIBBON_TEXTURE
local RibbonTaper, RootSize, TILE_MOTE = P.RibbonTaper, P.RootSize, P.TILE_MOTE

local SHEEN_TEXTURE = [[Interface\AddOns\ForeverPlus\Media\GuidingWindSilkSheen]]
local VIGNETTE_TEXTURE = [[Interface\AddOns\ForeverPlus\Media\GuidingWindSilkVignette]]
local GLOW_TEXTURE = [[Interface\AddOns\ForeverPlus\Media\GuidingWindSilkGlow]]

-- Where the character stands on screen (normalized, origin bottom left).
local ANCHOR_X, ANCHOR_Y = 0.5, 0.40

-- Silk ribbons: { lane, delay, duration, span, thickness, alpha, phase, segments, manualOnly, veil }
-- Two wide, faint veils carry the air mass, then broad hero ribbons and fast thin speed lines.
local RIBBON_SPECS = {
	{ -0.30, 0.00, 1.25, 0.55, 110, 0.20, 1.0, 14, false, true },
	{  0.35, 0.12, 1.30, 0.55, 95, 0.18, 2.8, 14, true, true },
	{ -0.55, 0.10, 1.30, 0.42, 26, 0.72, 0.3, 18, false },
	{  0.50, 0.18, 1.36, 0.40, 23, 0.68, 2.1, 18, false },
	{ -0.10, 0.26, 1.28, 0.38, 19, 0.60, 3.9, 18, false },
	{  0.85, 0.34, 1.40, 0.36, 15, 0.52, 5.0, 18, true },
	{ -0.90, 0.40, 1.34, 0.36, 14, 0.50, 1.2, 18, true },
	{ -0.35, 0.22, 0.92, 0.24, 4.5, 0.62, 0.8, 8, false },
	{  0.30, 0.30, 0.96, 0.22, 4.0, 0.58, 2.6, 8, false },
	{  0.05, 0.38, 0.90, 0.24, 3.5, 0.55, 4.4, 8, false },
	{ -0.70, 0.46, 0.98, 0.22, 3.5, 0.50, 1.9, 8, true },
	{  0.68, 0.52, 0.94, 0.22, 3.5, 0.50, 5.6, 8, true },
	{ -0.20, 0.60, 0.92, 0.20, 3.0, 0.46, 3.1, 8, true },
	{  0.40, 0.68, 0.96, 0.20, 3.0, 0.44, 0.4, 8, true },
}
local GLINT_SEGMENTS = 6

-- Sheen waves rolling through the ground: { delay, duration, thickness, manualOnly }
local WAVE_SPECS = {
	{ 0.04, 1.40, 90, false },
	{ 0.34, 1.40, 80, false },
	{ 0.64, 1.40, 70, false },
	{ 0.94, 1.40, 60, true },
}
local WAVE_SEGMENTS = 10

local LEAF_COUNT, LEAF_AUTO_COUNT = 34, 18
local MOTE_COUNT, MOTE_AUTO_COUNT = 12, 6

local function Smooth(x)
	if x <= 0 then return 0 end
	if x >= 1 then return 1 end
	return x * x * (3 - 2 * x)
end

-- Fast surge, long glide into the distance.
local function Ease(p)
	if p <= 0 then return 0 end
	if p >= 1 then return 1 end
	return 1 - (1 - p) ^ 1.5
end

-- Perspective size from the screen height: big close to the camera, small at the horizon.
local function DepthScale(y)
	return math.max(0.35, math.min(2.2, 2.0 - 2.4 * y))
end

-- Point the wind converges on (normalized screen, origin bottom left). angle: 0 ahead, +pi/2 left,
-- -pi/2 right, pi behind. Ahead it is the horizon, to the side beyond the screen edge, and behind
-- below the screen on the side the character would turn to.
local function TargetPoint(angle)
	local dx, dy = -math.sin(angle), math.cos(angle)
	local forward, backward = math.max(0, dy), math.max(0, -dy)
	local turn = angle >= 0 and -1 or 1
	local x = ANCHOR_X + dx * (0.66 - 0.36 * forward) + turn * 0.22 * backward
	local y = ANCHOR_Y + (dy >= 0 and dy * 0.22 or dy * 0.62)
	return x, y
end

-- Where the wind comes from: the opposite side (behind the camera for targets ahead).
local function OriginPoint(angle)
	local dx, dy = -math.sin(angle), math.cos(angle)
	return ANCHOR_X - dx * 0.75, ANCHOR_Y - (dy >= 0 and dy * 0.62 or dy * 0.22)
end

-- Position (normalized) and perspective scale at progress p (0..1) along a lane (-1..1): lanes fan
-- out widely at the origin, pass the character and converge on the target point.
local function SilkPath(angle, lane, p, phase)
	local dx, dy = -math.sin(angle), math.cos(angle)
	local nx, ny = -dy, dx
	local side, backward = math.abs(dx), math.max(0, -dy)
	local turn = angle >= 0 and -1 or 1
	local ox, oy = OriginPoint(angle)
	local tx, ty = TargetPoint(angle)
	-- Sideways the fan stays low (ground and character), ahead/behind it spans the screen width.
	local spread = 0.75 * math.abs(dy) + 0.30 * side
	local low = -0.08 * side

	local x0 = ox + nx * lane * spread
	local y0 = oy + ny * lane * spread + low
	local x1 = ox + (tx - ox) * 0.33 + nx * lane * spread * 0.8
	local y1 = oy + (ty - oy) * 0.33 + ny * lane * spread * 0.8 + low + 0.05 * side
	local x2 = ox + (tx - ox) * 0.70 + nx * lane * spread * 0.38 + turn * 0.20 * backward
	local y2 = oy + (ty - oy) * 0.70 + ny * lane * spread * 0.38 + low * 0.5 + 0.04 * side
	local x3 = tx + nx * lane * 0.02
	local y3 = ty + ny * lane * 0.02

	local e = Ease(p)
	local u = 1 - e
	local c0, c1, c2, c3 = u * u * u, 3 * u * u * e, 3 * u * e * e, e * e * e
	local x = c0 * x0 + c1 * x1 + c2 * x2 + c3 * x3
	local y = c0 * y0 + c1 * y1 + c2 * y2 + c3 * y3
	local sway = math.sin(e * 1.6 * math.pi + (phase or 0)) * 0.06 * u
	x, y = x + nx * sway, y + ny * sway
	return x, y, DepthScale(y)
end

-- Centre of a ground sheen wave after travelling s (0..1) from the origin side toward the target:
-- ahead it rolls from the bottom edge up to the horizon, sideways across the ground.
local function WaveCenter(angle, s)
	local dx, dy = -math.sin(angle), math.cos(angle)
	local forward, backward, side = math.max(0, dy), math.max(0, -dy), math.abs(dx)
	local total = forward + backward + side
	local x = ANCHOR_X + dx * (1.3 * s - 0.65)
	local y = (forward * (0.58 - 0.64 / (1 + 5 * s)) + backward * (0.58 - 0.64 / (1 + 5 * (1 - s))) + side * 0.22) / total
	return x, y
end

-- Point on a ground sheen wave: u = position across the wave (-1..1). Waves bow toward the target.
local function WavePoint(angle, s, u)
	local x, y = WaveCenter(angle, s)
	local ax, ay = WaveCenter(angle, math.max(0, s - 0.02))
	local bx, by = WaveCenter(angle, math.min(1, s + 0.02))
	local mx, my = bx - ax, by - ay
	local len = math.sqrt(mx * mx + my * my)
	if len < 1e-6 then
		mx, my, len = 0, 1, 1
	end
	mx, my = mx / len, my / len
	local scale = DepthScale(y)
	local halfLen = 0.32 * scale
	local bow = 0.07 * scale * u * u
	return x - my * u * halfLen - mx * bow, y + mx * u * halfLen * 0.6 - my * bow, scale
end

GuidingWind.SilkTargetPoint = TargetPoint
GuidingWind.SilkPath = SilkPath

local S = {} -- overlay state of this style
local ptX, ptY, ptScale = {}, {}, {}

local function HideList(list)
	for _, item in ipairs(list) do
		item:Hide()
	end
end

local function HideAll()
	S.gust = nil
	if not S.root then
		return
	end
	for _, ribbon in ipairs(S.ribbons) do
		HideList(ribbon.segments)
		HideList(ribbon.glints)
	end
	for _, wave in ipairs(S.waves) do
		HideList(wave.segments)
	end
	for _, leaf in ipairs(S.leaves) do
		leaf.texture:Hide()
	end
	for _, mote in ipairs(S.motes) do
		mote.texture:Hide()
	end
	S.vignette:Hide()
	S.glow:Hide()
	S.glowCore:Hide()
	S.root:Hide()
end

local function SetLine(line, x1, y1, x2, y2, thickness, alpha)
	-- Extend each feathered segment by 18 % along its tangent so joins cross-fade seamlessly.
	local dx, dy = (x2 - x1) * 0.18, (y2 - y1) * 0.18
	line:SetStartPoint("BOTTOMLEFT", S.root, x1 - dx, y1 - dy)
	line:SetEndPoint("BOTTOMLEFT", S.root, x2 + dx, y2 + dy)
	line:SetThickness(thickness)
	line:SetAlpha(alpha)
	line:Show()
end

-- Returns true while the ribbon is pending or visible.
local function DrawRibbon(ribbon, gust, w, h, uiScale, strength)
	local t = gust.age - ribbon.delay
	if t <= 0 then
		return true
	end
	if (ribbon.manualOnly and not gust.manual) or t >= ribbon.duration * (1 + ribbon.span) then
		HideList(ribbon.segments)
		HideList(ribbon.glints)
		return false
	end
	local pHead = t / ribbon.duration
	local pTail = pHead - ribbon.span
	local pStart, pEnd = math.max(0, pTail), math.min(1, pHead)
	local visible = pEnd - pStart
	local count = #ribbon.segments
	if visible <= 0.008 then
		HideList(ribbon.segments)
		HideList(ribbon.glints)
		return true
	end
	local lane = ribbon.lane + ribbon.jitter
	for i = 0, count do
		local x, y, scale = SilkPath(gust.angle, lane, pStart + (i / count) * visible, ribbon.phase)
		ptX[i], ptY[i], ptScale[i] = x * w, y * h, scale
	end
	local firstGlint = count - #ribbon.glints + 1
	for s = 1, count do
		local line = ribbon.segments[s]
		local glint = s >= firstGlint and ribbon.glints[s - firstGlint + 1] or nil
		local x1, y1, x2, y2 = ptX[s - 1], ptY[s - 1], ptX[s], ptY[s]
		if (x2 - x1) ^ 2 + (y2 - y1) ^ 2 > 0.25 then
			local pMid = pStart + ((s - 0.5) / count) * visible
			local width, fade = RibbonTaper((pMid - pTail) / ribbon.span)
			local env = math.sin(pMid * math.pi) ^ 0.6
			local scale = (ptScale[s - 1] + ptScale[s]) * 0.5
			local thick = math.max(1.2, ribbon.thickness * (0.14 + 0.86 * width) * scale * uiScale)
			local alpha = ribbon.alpha * strength * fade * env
			SetLine(line, x1, y1, x2, y2, thick, alpha)
			if glint then
				SetLine(glint, x1, y1, x2, y2, math.max(1, thick * 0.45), alpha * 0.5)
			end
		else
			line:Hide()
			if glint then
				glint:Hide()
			end
		end
	end
	return true
end

local function DrawWave(wave, gust, w, h, uiScale, strength)
	local t = gust.age - wave.delay
	if t <= 0 then
		return true
	end
	if (wave.manualOnly and not gust.manual) or t >= wave.duration then
		HideList(wave.segments)
		return false
	end
	local p = t / wave.duration
	local travel = p
	-- Fronts read as rolling grass toward or away from the camera; sideways they would stand upright.
	local env = math.sin(p * math.pi) ^ 0.8 * math.abs(math.cos(gust.angle)) ^ 0.5
	if env < 0.01 then
		HideList(wave.segments)
		return t < wave.duration
	end
	local count = #wave.segments
	for i = 0, count do
		local x, y, scale = WavePoint(gust.angle, travel, (i / count) * 2 - 1)
		ptX[i], ptY[i], ptScale[i] = x, y, scale
	end
	for k = 1, count do
		local um = ((k - 0.5) / count) * 2 - 1
		local yMid = (ptY[k - 1] + ptY[k]) * 0.5
		-- Only the ground glows; the sheen fades out above the horizon.
		local ground = Smooth((0.58 - yMid) / 0.14)
		local alpha = 0.26 * strength * env * ((1 - um * um) ^ 0.7) * ground
		if alpha > 0.005 then
			local thick = wave.thickness * uiScale * (ptScale[k - 1] + ptScale[k]) * 0.5
			SetLine(wave.segments[k], ptX[k - 1] * w, ptY[k - 1] * h, ptX[k] * w, ptY[k] * h, thick, alpha)
		else
			wave.segments[k]:Hide()
		end
	end
	return true
end

local function Tangent(gust, lane, p, phase, w, h)
	local px, py = SilkPath(gust.angle, lane, math.max(0, p - 0.012), phase)
	local nx, ny = SilkPath(gust.angle, lane, math.min(1, p + 0.012), phase)
	return math.atan2((ny - py) * h, (nx - px) * w)
end

local function DrawLeaf(leaf, gust, w, h, uiScale, strength)
	local t = gust.age - leaf.delay
	if t <= 0 then
		return true
	end
	if (leaf.manualOnly and not gust.manual) or t >= leaf.duration then
		leaf.texture:Hide()
		return false
	end
	local biome = gust.biome
	local p = t / leaf.duration
	local lane = leaf.lane + leaf.jitter
	local x, y, scale = SilkPath(gust.angle, lane, p, leaf.phase)
	y = y + (biome.lift or 0) * Ease(p)
	local pulse = biome.pulse and (0.65 + 0.35 * math.sin(t * 7 + leaf.phase)) or 1
	local alpha = biome.alpha * strength * Smooth(p / 0.12) * Smooth((1 - p) / 0.28) * pulse
	local size = leaf.size * biome.size * uiScale * scale * (0.45 + 0.55 * Smooth(p / 0.15))
	local tumble = biome.tumble or 0
	local height = tumble > 0 and size * (0.48 + 0.52 * math.abs(math.cos(t * tumble + leaf.phase))) or size
	local rotation = biome.alignFlow and Tangent(gust, lane, p, leaf.phase, w, h)
		or (leaf.startRot + t * biome.spin * leaf.spinDir)
	leaf.texture:SetSize(size, height)
	leaf.texture:ClearAllPoints()
	leaf.texture:SetPoint("CENTER", S.root, "BOTTOMLEFT", x * w, y * h)
	leaf.texture:SetRotation(rotation)
	leaf.texture:SetAlpha(alpha)
	leaf.texture:Show()
	return true
end

local function DrawMote(mote, gust, w, h, uiScale, strength)
	local t = gust.age - mote.delay
	if t <= 0 then
		return true
	end
	if (mote.manualOnly and not gust.manual) or t >= mote.duration then
		mote.texture:Hide()
		return false
	end
	local p = t / mote.duration
	local lane = mote.lane + mote.jitter
	local x, y, scale = SilkPath(gust.angle, lane, p, mote.phase)
	local size = mote.size * uiScale * scale
	mote.texture:SetSize(size, size)
	mote.texture:ClearAllPoints()
	mote.texture:SetPoint("CENTER", S.root, "BOTTOMLEFT", x * w, y * h)
	mote.texture:SetRotation(Tangent(gust, lane, p, mote.phase, w, h))
	mote.texture:SetAlpha(0.60 * strength * math.sin(p * math.pi) ^ 0.85)
	mote.texture:Show()
	return true
end

-- Edge darkening: in over 0.35 s, held, out until 2.3 s.
local function VignetteAlpha(age, manual, strength)
	local env = Smooth(age / 0.35) * Smooth((2.3 - age) / 0.8)
	return (manual and 0.5 or 0.14) * strength * env
end

-- Target glow from 1.05 s to 2.25 s, only when the target point is on screen.
local function DrawGlow(gust, w, h, uiScale, strength)
	local t = gust.age - 1.05
	local tx, ty = TargetPoint(gust.angle)
	if t <= 0 or t >= 1.2 or tx < 0.04 or tx > 0.96 or ty < 0.04 or ty > 0.96 then
		S.glow:Hide()
		S.glowCore:Hide()
		return t <= 0
	end
	local q = t / 1.2
	local env = math.sin(q * math.pi)
	local size = (160 + 100 * q) * uiScale
	S.glow:SetSize(size, size)
	S.glow:ClearAllPoints()
	S.glow:SetPoint("CENTER", S.root, "BOTTOMLEFT", tx * w, ty * h)
	S.glow:SetAlpha(0.45 * strength * env)
	S.glow:Show()
	S.glowCore:SetSize(size * 0.3, size * 0.3)
	S.glowCore:ClearAllPoints()
	S.glowCore:SetPoint("CENTER", S.glow, "CENTER")
	S.glowCore:SetAlpha(0.8 * strength * env)
	S.glowCore:Show()
	return true
end

local function Update(_, delta)
	local gust = S.gust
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
	local w, h = RootSize()
	local uiScale = math.min(w / 1200, h / 800)
	local strength = gust.strength * (gust.manual and 1 or 0.8)
	local active = false
	for _, ribbon in ipairs(S.ribbons) do
		active = DrawRibbon(ribbon, gust, w, h, uiScale, strength) or active
	end
	for _, wave in ipairs(S.waves) do
		active = DrawWave(wave, gust, w, h, uiScale, strength) or active
	end
	if gust.showParticles then
		for _, leaf in ipairs(S.leaves) do
			active = DrawLeaf(leaf, gust, w, h, uiScale, strength) or active
		end
		for _, mote in ipairs(S.motes) do
			active = DrawMote(mote, gust, w, h, uiScale, strength) or active
		end
	end
	active = DrawGlow(gust, w, h, uiScale, strength) or active
	local vignette = VignetteAlpha(gust.age, gust.manual, gust.strength)
	S.vignette:SetAlpha(vignette)
	S.vignette:SetShown(vignette > 0.003)
	if not active then
		HideAll()
	end
end

local function NewLine(texture, sublevel, blend)
	local line = S.root:CreateLine(nil, "ARTWORK", nil, sublevel)
	line:SetTexture(texture, "CLAMP", "CLAMP")
	line:SetBlendMode(blend)
	line:Hide()
	return line
end

local function NewTexture(texture, layer, sublevel, blend)
	local tex = S.root:CreateTexture(nil, layer, nil, sublevel)
	tex:SetTexture(texture)
	tex:SetBlendMode(blend)
	tex:Hide()
	return tex
end

-- Deterministic spread (golden-ratio sequence) so every gust has an even, natural-looking swarm.
local function Spread(i, k)
	return (i * k) % 1
end

local function EnsureOverlay()
	if S.root then
		return
	end
	-- Parent to WorldFrame so the wind stays visible while Wanderlust hides UIParent.
	local parent = WorldFrame or UIParent
	S.root = CreateFrame("Frame", "ForeverPlusGuidingWindSilk", parent)
	S.root:SetAllPoints(parent)
	S.root:SetFrameStrata("LOW")
	S.root:EnableMouse(false)

	S.vignette = NewTexture(VIGNETTE_TEXTURE, "BACKGROUND", 0, "BLEND")
	S.vignette:SetAllPoints(S.root)

	S.waves = {}
	for i, spec in ipairs(WAVE_SPECS) do
		local segments = {}
		for k = 1, WAVE_SEGMENTS do
			segments[k] = NewLine(SHEEN_TEXTURE, 0, "ADD")
		end
		S.waves[i] = { segments = segments, delay = spec[1], duration = spec[2], thickness = spec[3], manualOnly = spec[4] }
	end

	S.ribbons = {}
	for i, spec in ipairs(RIBBON_SPECS) do
		local segments, glints = {}, {}
		local veil = spec[10]
		for s = 1, spec[8] do
			segments[s] = veil and NewLine(SHEEN_TEXTURE, 0, "ADD") or NewLine(RIBBON_TEXTURE, 1, "BLEND")
		end
		for g = 1, veil and 0 or GLINT_SEGMENTS do
			glints[g] = NewLine(RIBBON_TEXTURE, 2, "ADD")
		end
		S.ribbons[i] = {
			segments = segments, glints = glints,
			lane = spec[1], delay = spec[2], duration = spec[3], span = spec[4], thickness = spec[5],
			alpha = spec[6], phase = spec[7], manualOnly = spec[9], jitter = 0,
		}
	end

	S.leaves = {}
	for i = 1, LEAF_COUNT do
		S.leaves[i] = {
			texture = NewTexture(ATLAS_TEXTURE, "ARTWORK", 3, "BLEND"),
			lane = Spread(i, 0.618034) * 2 - 1,
			delay = 0.02 + Spread(i, 0.381966) * 0.70,
			duration = 1.55 + Spread(i, 0.754878) * 0.40,
			size = 26 + Spread(i, 0.569840) * 16,
			phase = i * 1.7,
			spinDir = i % 2 == 0 and 1 or -1,
			mix = Spread(i, 0.245122),
			secondary = i % 3 == 0,
			manualOnly = i > LEAF_AUTO_COUNT,
			startRot = 0, jitter = 0,
		}
	end

	S.motes = {}
	for i = 1, MOTE_COUNT do
		local tex = NewTexture(ATLAS_TEXTURE, "ARTWORK", 2, "ADD")
		tex:SetTexCoord(unpack(TILE_MOTE))
		S.motes[i] = {
			texture = tex,
			lane = Spread(i, 0.7548777) * 2 - 1,
			delay = 0.15 + Spread(i, 0.4142136) * 0.55,
			duration = 1.05 + Spread(i, 0.3247180) * 0.25,
			size = 34 + Spread(i, 0.5698403) * 12,
			phase = i * 2.3,
			manualOnly = i > MOTE_AUTO_COUNT,
			jitter = 0,
		}
	end

	S.glow = NewTexture(GLOW_TEXTURE, "OVERLAY", 0, "ADD")
	S.glowCore = NewTexture(GLOW_TEXTURE, "OVERLAY", 1, "ADD")

	ns.SetUpdate(S.root, "GuidingWind: silk gust", Update)
	S.root:Hide()
end

local function Mix(a, b, f)
	return a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f
end

local function Start(angle, options)
	EnsureOverlay()
	S.root:SetFrameStrata(options.preview and "FULLSCREEN_DIALOG" or "LOW")
	local normAngle = GuidingWind.NormalizeAngle(angle)
	local biomeKey = options.biome or GuidingWind.CurrentBiome()
	local biome = BIOMES[biomeKey] or BIOMES.neutral
	local db = GuidingWind.db

	local worldBearing
	if options.live then
		local facing = ns.Number(GetPlayerFacing())
		if facing then
			worldBearing = normAngle + facing
		end
	end

	for _, ribbon in ipairs(S.ribbons) do
		for _, line in ipairs(ribbon.segments) do
			line:SetVertexColor(unpack(biome.wind))
			line:Hide()
		end
		for _, glint in ipairs(ribbon.glints) do
			glint:SetVertexColor(unpack(biome.glint))
			glint:Hide()
		end
		ribbon.jitter = (math.random() - 0.5) * 0.12
	end
	-- The ground sheen carries a hint of the zone colour (silver-green grass, golden steppe, ...).
	local sr, sg, sb = Mix(biome.glint, biome.particle, 0.30)
	for _, wave in ipairs(S.waves) do
		for _, line in ipairs(wave.segments) do
			line:SetVertexColor(sr, sg, sb)
			line:Hide()
		end
	end
	for _, leaf in ipairs(S.leaves) do
		local tile = (leaf.secondary and biome.secondaryTile) or biome.tile
		leaf.texture:SetTexCoord(unpack(tile))
		leaf.texture:SetBlendMode(biome.blend)
		leaf.texture:SetVertexColor(Mix(biome.particle, biome.particleAlt, leaf.mix))
		leaf.texture:Hide()
		leaf.startRot = math.random() * math.pi * 2
		leaf.jitter = (math.random() - 0.5) * 0.16
	end
	for _, mote in ipairs(S.motes) do
		mote.texture:SetVertexColor(unpack(biome.glint))
		mote.texture:Hide()
		mote.jitter = (math.random() - 0.5) * 0.14
	end
	S.glow:SetVertexColor(unpack(biome.glint))
	S.glowCore:SetVertexColor(1, 1, 1)
	S.vignette:SetVertexColor(1, 1, 1)

	S.gust = {
		age = 0,
		angle = normAngle,
		worldBearing = worldBearing,
		biome = biome,
		biomeKey = biomeKey,
		strength = math.max(0.2, math.min(1.0, ns.Number(db.strength, 75) / 100)),
		showParticles = db.biomeParticles and true or false,
		manual = options.manual and true or false,
		live = options.live and true or false,
	}
	S.root:Show()
	Update(S.root, 0)
	if options.manual then
		PlayWindSound()
	end
	return true
end

GuidingWind.RegisterStyle({
	key = "silk",
	name = L.WIND_STYLE_SILK,
	start = Start,
	hide = HideAll,
	state = function()
		return S.gust, S.root and S.root:IsShown()
	end,
})
