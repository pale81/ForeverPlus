-- Guiding Wind: Ghost-of-Tsushima-inspired directional silk wind ribbons pointing toward the
-- active waypoint (or corpse), paired with zone-matched wind-blown leaves, blades and particles.
local _, ns = ...
local P = {} -- shared with the GuidingWind*.lua files after this one in ForeverPlus.toc
ns.GuidingWindPrivate = P
local L = ns.L

local GuidingWind = ns:NewModule("GuidingWind", {
	title = L.WIND_TITLE,
	order = 5.36,
	defaults = {
		enabled = true,
		autoGusts = true,
		interval = 14,
		sensePulse = true,
		biomeParticles = true,
		sound = true,
		strength = 75,
		style = "standard",
	},
})

local RIBBON_TEXTURE = [[Interface\AddOns\ForeverPlus\Media\GuidingWindRibbon]]
local ATLAS_TEXTURE = [[Interface\AddOns\ForeverPlus\Media\GuidingWind]]
local PU = 1 / 512
local PV = 1 / 256

-- UV tiles in Media/GuidingWind.tga (512x256, 4x2 grid) with 1px inset against bilinear bleed.
local TILE_BLADE = { PU, 0.25 - PU, PV, 0.50 - PV }
local TILE_LEAF = { 0.25 + PU, 0.50 - PU, PV, 0.50 - PV }
local TILE_SNOW = { 0.50 + PU, 0.75 - PU, PV, 0.50 - PV }
local TILE_DUST = { 0.75 + PU, 1 - PU, PV, 0.50 - PV }
local TILE_EMBER = { PU, 0.25 - PU, 0.50 + PV, 1 - PV }
local TILE_SPORE = { 0.25 + PU, 0.50 - PU, 0.50 + PV, 1 - PV }
local TILE_PETAL = { 0.50 + PU, 0.75 - PU, 0.50 + PV, 1 - PV }
local TILE_MOTE = { 0.75 + PU, 1 - PU, 0.50 + PV, 1 - PV }

-- Real WoW Forever wind-gust one-shots (Data/EmitterSounds.lua: fx_windgust_oneshot_01..07.ogg).
local WIND_SOUNDS = { 982361, 982363, 982365, 982367, 982369, 982371, 982373 }
local SOUND_COOLDOWN = 0.6

-- Ghost-of-Tsushima palette: wind ribbons stay luminous silver-white with only a whisper
-- of ambient biome tint, while carried foliage/particles carry the vivid zone color.
local BIOMES = {
	forest = {
		wind = { 0.94, 0.98, 0.95 },
		glint = { 1.00, 1.00, 0.98 },
		particle = { 0.42, 0.74, 0.28 },
		particleAlt = { 0.68, 0.80, 0.30 },
		tile = TILE_LEAF,
		secondaryTile = TILE_BLADE,
		blend = "BLEND",
		spin = 2.4,
		tumble = 3.4,
		lift = 0.014,
		size = 1.02,
		alpha = 0.92,
	},
	autumn = {
		wind = { 0.99, 0.96, 0.90 },
		glint = { 1.00, 0.98, 0.92 },
		particle = { 0.90, 0.44, 0.16 },
		particleAlt = { 0.98, 0.76, 0.24 },
		tile = TILE_PETAL,
		secondaryTile = TILE_BLADE,
		blend = "BLEND",
		spin = 2.6,
		tumble = 3.6,
		lift = 0.018,
		size = 0.98,
		alpha = 0.92,
	},
	snow = {
		wind = { 0.92, 0.97, 1.00 },
		glint = { 0.98, 1.00, 1.00 },
		particle = { 0.94, 0.98, 1.00 },
		particleAlt = { 0.80, 0.92, 1.00 },
		tile = TILE_SNOW,
		blend = "ADD",
		spin = 1.1,
		tumble = 0,
		lift = -0.024,
		size = 0.90,
		alpha = 0.86,
	},
	desert = {
		wind = { 0.98, 0.94, 0.86 },
		glint = { 1.00, 0.97, 0.88 },
		particle = { 0.88, 0.74, 0.50 },
		particleAlt = { 0.78, 0.62, 0.40 },
		tile = TILE_DUST,
		blend = "BLEND",
		spin = 0.8,
		tumble = 0,
		lift = 0.020,
		size = 1.16,
		alpha = 0.74,
	},
	volcanic = {
		wind = { 0.96, 0.88, 0.80 },
		glint = { 1.00, 0.82, 0.56 },
		particle = { 1.00, 0.52, 0.14 },
		particleAlt = { 1.00, 0.80, 0.28 },
		tile = TILE_EMBER,
		blend = "ADD",
		spin = 0.5,
		tumble = 0,
		lift = 0.105,
		size = 0.96,
		alpha = 0.94,
	},
	marsh = {
		wind = { 0.90, 0.98, 0.94 },
		glint = { 0.94, 1.00, 0.96 },
		particle = { 0.72, 0.98, 0.50 },
		particleAlt = { 0.58, 0.95, 0.80 },
		tile = TILE_SPORE,
		blend = "ADD",
		spin = 0.4,
		tumble = 0,
		lift = 0.055,
		size = 0.88,
		alpha = 0.86,
		pulse = true,
	},
	neutral = {
		wind = { 0.95, 0.97, 1.00 },
		glint = { 1.00, 1.00, 1.00 },
		particle = { 0.92, 0.96, 1.00 },
		particleAlt = { 0.98, 0.99, 1.00 },
		tile = TILE_MOTE,
		blend = "ADD",
		spin = 0.2,
		tumble = 0,
		lift = 0.022,
		size = 0.86,
		alpha = 0.70,
		alignFlow = true,
	},
}

-- UiMapID -> biome key (Classic & WoW Forever outdoor zones and capitals).
local ZONE_BIOMES = {
	-- Forests
	[1425] = "forest", -- The Hinterlands
	[1429] = "forest", -- Elwynn Forest
	[1434] = "forest", -- Stranglethorn Vale
	[1438] = "forest", -- Teldrassil
	[1440] = "forest", -- Ashenvale
	[1444] = "forest", -- Feralas
	[1457] = "forest", -- Darnassus
	[2482] = "forest", -- Mount Hyjal
	[2652] = "forest", -- Shen'dralas
	-- Meadows, valleys & autumn groves
	[1412] = "autumn", -- Mulgore
	[1417] = "autumn", -- Arathi Highlands
	[1424] = "autumn", -- Hillsbrad Foothills
	[1432] = "autumn", -- Loch Modan
	[1433] = "autumn", -- Redridge Mountains
	[1447] = "autumn", -- Azshara
	[1453] = "autumn", -- Stormwind City
	[1456] = "autumn", -- Thunder Bluff
	[2521] = "autumn", -- Zephras Isle
	[2548] = "autumn", -- Riverglades
	-- Snow & alpine peaks
	[1416] = "snow", -- Alterac Mountains
	[1426] = "snow", -- Dun Morogh
	[1452] = "snow", -- Winterspring
	[1455] = "snow", -- Ironforge
	-- Deserts, canyons & steppes
	[1411] = "desert", -- Durotar
	[1413] = "desert", -- The Barrens
	[1418] = "desert", -- Badlands
	[1436] = "desert", -- Westfall
	[1441] = "desert", -- Thousand Needles
	[1442] = "desert", -- Stonetalon Mountains
	[1443] = "desert", -- Desolace
	[1446] = "desert", -- Tanaris
	[1451] = "desert", -- Silithus
	[1454] = "desert", -- Orgrimmar
	-- Volcanic & scorched lands
	[1419] = "volcanic", -- Blasted Lands
	[1427] = "volcanic", -- Searing Gorge
	[1428] = "volcanic", -- Burning Steppes
	-- Marshes, shadowed woods & blighted zones
	[1420] = "marsh", -- Tirisfal Glades
	[1421] = "marsh", -- Silverpine Forest
	[1422] = "marsh", -- Western Plaguelands
	[1423] = "marsh", -- Eastern Plaguelands
	[1431] = "marsh", -- Duskwood
	[1435] = "marsh", -- Swamp of Sorrows
	[1437] = "marsh", -- Wetlands
	[1439] = "marsh", -- Darkshore
	[1445] = "marsh", -- Dustwallow Marsh
	[1448] = "marsh", -- Felwood
	[1449] = "marsh", -- Un'Goro Crater
	[1458] = "marsh", -- Undercity
}

-- Continuous silk wind ribbons rendered via connected SimpleLine segments.
-- Each ribbon has 16 seamless segments along its curved tail-to-head span, plus 6 fine ADD
-- glint segments hugging the leading crest.
local RIBBON_SEGMENTS = 16
local GLINT_FIRST_SEG = 10
local GLINT_LAST_SEG = 15

-- { lane, heightBias, delay, duration, span, thickness, amp, freq, phase, depthLayer, alpha, manualOnly }
local STREAM_SPECS = {
	-- Primary hero ribbons (sweeping left/right/upper-mid lanes with bold Tsushima S-curves)
	{ -0.24, -0.04, 0.00, 1.42, 0.56, 22.0, 0.068, 2.05, 0.25, 1.14, 0.84, false },
	{  0.22,  0.07, 0.11, 1.48, 0.54, 20.5, 0.072, 1.90, 2.05, 1.08, 0.80, false },
	{ -0.09,  0.17, 0.24, 1.38, 0.52, 17.5, 0.058, 2.20, 3.70, 0.96, 0.72, true  },
	-- Intertwined companion silk filaments (paired near the hero streams + airy outer wisps)
	{ -0.21, -0.01, 0.06, 1.38, 0.48, 11.5, 0.074, 2.15, 0.90, 1.02, 0.60, false },
	{  0.25,  0.10, 0.18, 1.44, 0.48, 11.0, 0.066, 2.00, 2.65, 0.94, 0.56, false },
	{  0.13, -0.14, 0.29, 1.34, 0.46, 10.5, 0.056, 2.30, 4.55, 0.88, 0.54, true  },
}

-- Biome particles (leaves, grass blades, petals, snow, dust, embers, spores):
-- { lane, heightBias, delay, duration, size, amp, freq, phase, spinDir, altColor, secondary, depthLayer, manualOnly }
local PARTICLE_SPECS = {
	{ -0.28, -0.05, 0.02, 1.54, 34, 0.072, 2.1, 0.3,  1, false, false, 1.18, false },
	{  0.26,  0.08, 0.08, 1.58, 30, 0.068, 1.9, 1.6, -1, true,  true,  1.12, false },
	{ -0.14,  0.16, 0.14, 1.50, 27, 0.060, 2.2, 2.9,  1, true,  false, 1.02, false },
	{  0.18, -0.11, 0.19, 1.60, 32, 0.070, 1.8, 4.1, -1, false, true,  1.14, false },
	{ -0.34,  0.05, 0.25, 1.48, 25, 0.064, 2.0, 0.9, -1, false, true,  0.96, false },
	{  0.32,  0.13, 0.30, 1.56, 28, 0.066, 2.2, 2.3,  1, true,  false, 0.98, false },
	{ -0.07, -0.13, 0.36, 1.46, 24, 0.054, 2.4, 5.0,  1, false, false, 0.90, false },
	{  0.10,  0.17, 0.41, 1.52, 26, 0.058, 1.9, 1.2, -1, true,  true,  0.88, false },
	{ -0.22,  0.20, 0.47, 1.48, 23, 0.052, 2.1, 3.7,  1, true,  false, 0.84, false },
	-- Extra dense swarm particles for manual summon
	{  0.21, -0.01, 0.05, 1.44, 32, 0.076, 2.0, 5.5, -1, false, false, 1.20, true  },
	{ -0.20, -0.15, 0.16, 1.52, 29, 0.064, 1.8, 2.0,  1, true,  true,  1.06, true  },
	{  0.05,  0.08, 0.28, 1.42, 24, 0.058, 2.4, 4.6, -1, false, true,  0.94, true  },
	{ -0.36, -0.01, 0.39, 1.50, 27, 0.068, 1.8, 0.5,  1, true,  false, 0.92, true  },
	{  0.36, -0.09, 0.50, 1.46, 24, 0.056, 2.2, 3.1, -1, false, true,  0.86, true  },
}

-- Fine directional wind-glint / air-spark needles (rotated along exact flow tangent):
-- { lane, heightBias, delay, duration, size, amp, freq, phase, depthLayer, alpha, manualOnly }
local MOTE_SPECS = {
	{ -0.30,  0.03, 0.03, 1.20, 42, 0.062, 2.0, 0.5, 1.10, 0.58, false },
	{  0.28, -0.07, 0.12, 1.24, 38, 0.058, 1.9, 2.1, 1.04, 0.54, false },
	{ -0.13,  0.17, 0.22, 1.16, 34, 0.052, 2.2, 3.6, 0.96, 0.50, false },
	{  0.15,  0.11, 0.31, 1.22, 40, 0.058, 1.8, 4.9, 0.98, 0.52, false },
	{ -0.24, -0.13, 0.40, 1.18, 32, 0.054, 2.1, 1.4, 0.90, 0.46, false },
	{  0.22,  0.19, 0.48, 1.20, 34, 0.050, 2.0, 3.9, 0.86, 0.46, true  },
	{ -0.04, -0.03, 0.17, 1.14, 36, 0.048, 2.3, 5.4, 1.00, 0.48, true  },
	{  0.34,  0.05, 0.35, 1.18, 32, 0.054, 1.9, 0.8, 0.88, 0.44, true  },
}

-- Precomputed ribbon taper profile across u in [0..1] (tail=0, leading tip=1).
-- Peaked smoothly at u ~ 0.64 for a calligraphic leading crest and long silk tail.
local function RibbonTaper(u)
	if u <= 0 or u >= 1 then
		return 0, 0
	end
	local width = ((u ^ 0.62) * ((1 - u) ^ 0.42)) / 0.505
	if width > 1 then
		width = 1
	end
	local tailFade = u < 0.38 and (u / 0.38) or 1
	tailFade = tailFade * tailFade * (3 - 2 * tailFade)
	local headFade = u > 0.82 and ((1 - u) / 0.18) or 1
	headFade = headFade * headFade * (3 - 2 * headFade)
	return width, tailFade * headFade
end

local soundVariants = {}
local lastSoundAt, lastSoundHandle = 0, nil

-- Reusable scratch tables for polyline sampling (zero per-frame allocations).
local ptX, ptY, ptScale = {}, {}, {}

-- Normalizes an angle in radians into (-pi, pi].
function GuidingWind.NormalizeAngle(angle)
	angle = (angle or 0) % (2 * math.pi)
	if angle > math.pi then
		angle = angle - 2 * math.pi
	end
	return angle
end

-- Screen-space unit vector and coarse direction label from relative bearing angle:
-- 0 = straight ahead (up), +pi/2 = left, -pi/2 = right, +-pi = behind (down).
function GuidingWind.DirectionVector(angle)
	local norm = GuidingWind.NormalizeAngle(angle)
	local dx = -math.sin(norm)
	local dy = math.cos(norm)
	local absAngle = math.abs(norm)
	local mode
	if absAngle <= math.pi * 0.25 then
		mode = "ahead"
	elseif absAngle >= math.pi * 0.75 then
		mode = "behind"
	elseif norm > 0 then
		mode = "left"
	else
		mode = "right"
	end
	return dx, dy, mode, norm
end

-- Resolves the biome key for a UiMapID (walking up parentMapID for sub-maps/caves).
function GuidingWind.BiomeForMap(mapID)
	local id = ns.Number(mapID)
	local depth = 0
	while id and id > 0 and depth < 4 do
		local biome = ZONE_BIOMES[id]
		if biome then
			return biome
		end
		local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(id)
		if type(info) ~= "table" or ns.Secret(info) then
			break
		end
		id = ns.Number(info.parentMapID)
		depth = depth + 1
	end
	return "neutral"
end

function GuidingWind.CurrentBiome()
	local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	return GuidingWind.BiomeForMap(mapID)
end

-- Wind styles. "standard" is drawn in GuidingWindGust.lua; further styles register with
-- { key, name, start(angle, options), hide(), state() } and are then offered in the menu.
local STYLES = { { key = "standard", name = L.WIND_STYLE_STANDARD } }

function GuidingWind.RegisterStyle(style)
	STYLES[#STYLES + 1] = style
end

function GuidingWind.Styles()
	return STYLES
end

-- Unknown keys (e.g. a style that no longer exists) fall back to the standard wind.
local function ActiveStyle()
	local key = GuidingWind.db and GuidingWind.db.style
	for _, style in ipairs(STYLES) do
		if style.key == key then
			return style
		end
	end
	return STYLES[1]
end

local function HideStyles(except)
	for _, style in ipairs(STYLES) do
		if style ~= except and style.hide then
			style.hide()
		end
	end
end

function GuidingWind.HidesWaypointArrow()
	return GuidingWind.db and GuidingWind.db.enabled and true or false
end

local function DrawSoundIndex()
	local count = #WIND_SOUNDS
	local remaining = soundVariants.remaining
	local first = 1
	if not remaining then
		for index = 1, count do
			soundVariants[index] = index
		end
		remaining = count
	elseif remaining == 0 then
		remaining = count
		first = 2
	end
	local index = math.random(first, remaining)
	local choice = soundVariants[index]
	soundVariants[index], soundVariants[remaining] = soundVariants[remaining], choice
	soundVariants.remaining = remaining - 1
	return choice
end

local function StopGustSound()
	if lastSoundHandle and StopSound then
		StopSound(lastSoundHandle)
		lastSoundHandle = nil
	end
end

local function PlayWindSound()
	if not (GuidingWind.db and GuidingWind.db.sound) then
		return
	end
	local now = ns.Number(GetTime(), 0)
	if now - lastSoundAt < SOUND_COOLDOWN then
		return
	end
	lastSoundAt = now
	local fileID = WIND_SOUNDS[DrawSoundIndex()]
	if fileID and PlaySoundFile then
		local ok, handle = PlaySoundFile(fileID, "SFX")
		if ok then
			lastSoundHandle = handle
		end
	end
end

local function RootSize()
	if not P.root then
		return 1200, 800
	end
	local w, h = P.root:GetSize()
	w, h = ns.Number(w), ns.Number(h)
	if not w or w < 100 or not h or h < 100 then
		return 1200, 800
	end
	return w, h
end

-- Evaluates normalized screen coordinates (0..1, 0..1) and perspective scale along a Tsushima gust path.
-- Ahead: ribbons sweep from wide foreground flanks past the player toward a distant upper horizon
--        with true perspective depth foreshortening.
-- Left/Right: long, sweeping silk ribbons whip gracefully across nearly the full viewport width.
-- Behind: ribbons curve around the player on the nearer turning side and pull back downward.
local function EvaluateTrack(lane, heightBias, amp, freq, phase, p, angle, extraLift, depthLayer)
	local dirX = -math.sin(angle)
	local dirY = math.cos(angle)
	local perpX = -dirY
	local perpY = dirX

	local forwardness = math.max(0, dirY)
	local backwardness = math.max(0, -dirY - 0.15) / 0.85
	local fBlend = forwardness * forwardness * (3 - 2 * forwardness)
	local layer = depthLayer or 1.0

	-- Snappy Ghost-of-Tsushima surge easing: accelerates fast, glides long into the distance.
	local ease = 1 - ((1 - p) ^ 1.55)

	-- 1. Wide sweeping track (left/right/diagonal/behind).
	local travel = 0.88 - 0.16 * backwardness
	local sweepCenterX = 0.50
	local sweepCenterY = 0.47 + heightBias * 0.55 - 0.05 * backwardness
	local sweepX = sweepCenterX + dirX * (ease - 0.50) * travel + perpX * lane
	local sweepY = sweepCenterY + dirY * (ease - 0.50) * travel + perpY * lane

	if backwardness > 0 then
		local turnSign = angle >= 0 and -1 or 1
		local arc = math.sin(ease * math.pi)
		sweepX = sweepX + turnSign * 0.22 * backwardness * arc
		sweepY = sweepY + 0.04 * backwardness * (1 - 2 * ease) * (1 - arc * 0.45)
	end

	-- 2. True 3D perspective depth track when blowing forward into the world.
	local invDepth = 1 / (1 + 2.05 * ease)
	local perspProgress = (1 - invDepth) / (1 - (1 / 3.05))
	local sideSign = lane < 0 and -1 or 1
	local startX = 0.50 + lane * 1.18 + sideSign * 0.075 - dirX * 0.24
	local startY = 0.14 + heightBias * 0.55 + math.abs(lane) * 0.12
	local vanishX = 0.50 + dirX * 0.30 + lane * 0.15
	local vanishY = 0.66 + heightBias * 0.18
	local perspX = startX + (vanishX - startX) * perspProgress
	local perspY = startY + (vanishY - startY) * perspProgress

	local x = sweepX + (perspX - sweepX) * fBlend
	local y = sweepY + (perspY - sweepY) * fBlend

	-- Perspective scale: bold in the foreground, fine and delicate toward the horizon.
	local depthScale = layer * ((1 - fBlend) + fBlend * (0.40 + 0.82 * invDepth))

	-- Expressive Ghost-of-Tsushima S-wave undulation (lateral + gentle vertical ripple).
	local waveAmp = amp * (0.55 + 0.45 * depthScale)
	local wave = math.sin(ease * freq * math.pi + phase) * waveAmp
	local vRipple = math.sin(ease * (freq * 1.15) * math.pi + phase + 1.3) * (waveAmp * 0.42)
	local crestLift = 0.045 * (ease * ease) * (1 - backwardness)
	x = x + perpX * wave
	y = y + perpY * wave + vRipple + crestLift + (extraLift or 0) * ease

	return x, y, depthScale
end

-- For the GuidingWind*.lua files loaded after this one.
P.ActiveStyle = ActiveStyle
P.ATLAS_TEXTURE = ATLAS_TEXTURE
P.BIOMES = BIOMES
P.EvaluateTrack = EvaluateTrack
P.HideStyles = HideStyles
P.GLINT_FIRST_SEG = GLINT_FIRST_SEG
P.GLINT_LAST_SEG = GLINT_LAST_SEG
P.MOTE_SPECS = MOTE_SPECS
P.PARTICLE_SPECS = PARTICLE_SPECS
P.PlayWindSound = PlayWindSound
P.RIBBON_SEGMENTS = RIBBON_SEGMENTS
P.RIBBON_TEXTURE = RIBBON_TEXTURE
P.RibbonTaper = RibbonTaper
P.RootSize = RootSize
P.STREAM_SPECS = STREAM_SPECS
P.StopGustSound = StopGustSound
P.TILE_EMBER = TILE_EMBER
P.TILE_MOTE = TILE_MOTE
P.ptScale = ptScale
P.ptX = ptX
P.ptY = ptY
