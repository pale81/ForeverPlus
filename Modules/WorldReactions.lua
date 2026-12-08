-- WorldReactions: subtle physical world and screen-edge reactions:
-- 1. Emerging from water: brief droplets running down the screen edges + wet splash/drip audio.
-- 2. Drying off after swimming: subtle character-area drips, wet player portrait, drip audio & faster campfire drying.
-- 3. Standing near a campfire: gentle rising embers and a warm amber shimmer along the bottom edge.
-- 4. Worn armor: subtle metallic clinking when armor durability drops below 30%.
local _, ns = ...
local P = {} -- shared with the WorldReactions*.lua files after this one in ForeverPlus.toc
ns.WorldReactionsPrivate = P
local L = ns.L

local WorldReactions = ns:NewModule("WorldReactions", {
	title = L.WORLD_REACTIONS_TITLE,
	order = 5.39,
	defaults = {
		enabled = true,
		waterDrops = true,
		wetCharacter = true,
		wetPortrait = true,
		campfireGlow = true,
		armorRattle = true,
		coldFrost = true,
		desertHeat = true,
		intensity = 75,
	},
})

local TEXTURE = [[Interface\AddOns\ForeverPlus\Media\WorldReactions]]
local PIXEL = 1 / 512

-- UV regions in Media/WorldReactions.tga (512x512) with 1px inset against bilinear bleed.
local UV_GLOW = { PIXEL, 1 - PIXEL, PIXEL, 0.25 - PIXEL }
local UV_HEADS = {
	{ PIXEL, 0.125 - PIXEL, 0.25 + PIXEL, 0.50 - PIXEL },        -- heavy gravity-bulged running droplet head
	{ 0.125 + PIXEL, 0.25 - PIXEL, 0.25 + PIXEL, 0.50 - PIXEL }, -- slender faster running droplet head
}
local UV_BEADS = {
	{ 0.25 + PIXEL, 0.375 - PIXEL, 0.25 + PIXEL, 0.375 - PIXEL }, -- large clear round-oval lens bead
	{ 0.375 + PIXEL, 0.50 - PIXEL, 0.25 + PIXEL, 0.375 - PIXEL }, -- gravity-slumped oval clinging bead
	{ 0.25 + PIXEL, 0.375 - PIXEL, 0.375 + PIXEL, 0.50 - PIXEL }, -- compact crisp small lens bead
	{ 0.375 + PIXEL, 0.50 - PIXEL, 0.375 + PIXEL, 0.50 - PIXEL }, -- paired micro-beads
}
local UV_TRAILS = {
	{ PIXEL, 0.125 - PIXEL, 0.50 + PIXEL, 0.75 - PIXEL },
	{ 0.125 + PIXEL, 0.25 - PIXEL, 0.50 + PIXEL, 0.75 - PIXEL },
	{ 0.25 + PIXEL, 0.375 - PIXEL, 0.50 + PIXEL, 0.75 - PIXEL },
	{ 0.375 + PIXEL, 0.50 - PIXEL, 0.50 + PIXEL, 0.75 - PIXEL },
}
-- Must stay in sync with TRAIL_CURVES in tools/build_world_reactions.py so droplet heads track their stationary trails.
local TRAIL_CURVES = {
	{ 0.24, 1.35 * math.pi, 0.30, 0.09, 3.10 * math.pi, 1.20 },
	{ -0.26, 1.15 * math.pi, 0.75, 0.08, 2.85 * math.pi, 2.40 },
	{ 0.22, 1.65 * math.pi, 1.60, -0.09, 3.40 * math.pi, 0.50 },
	{ -0.23, 1.25 * math.pi, 2.15, 0.08, 2.60 * math.pi, 0.90 },
}
local UV_SHEET = { 0.50 + PIXEL, 1 - PIXEL, 0.25 + PIXEL, 0.75 - PIXEL }
local UV_EMBERS = {
	{ PIXEL, 0.25 - PIXEL, 0.75 + PIXEL, 1 - PIXEL },            -- rising spark with tail
	{ 0.25 + PIXEL, 0.50 - PIXEL, 0.75 + PIXEL, 1 - PIXEL },     -- glowing ash flake
	{ 0.50 + PIXEL, 0.75 - PIXEL, 0.75 + PIXEL, 1 - PIXEL },     -- paired twin embers
	{ 0.75 + PIXEL, 1 - PIXEL, 0.75 + PIXEL, 1 - PIXEL },        -- soft radial spark halo
}

-- Verified Forever 1.60.1.71037 sounds from Data/EmitterSounds.lua, plus locally synthesized
-- dry outdoor water-drip / shake-off MP3s (Media/WorldReactions/WetDrip01..06.mp3, WetShake01..02.mp3)
-- to avoid the cavernous room reverb of dungeon drip emitters.
local WET_SOUND_DIR = [[Interface\AddOns\ForeverPlus\Media\WorldReactions\]]
local LOCAL_SPLASH_DIR = [[Interface\AddOns\ForeverPlus\Media\LocalWaterSplash\]]
local WATER_SPLASH_FALLBACK = {
	4531307, 4531309, 4531311, 4531313, 4531315,
	4531317, 4531319, 4531321, 4531323, 4531325,
}
local WATER_SPLASH_SOUNDS = {}
for i = 1, #WATER_SPLASH_FALLBACK do
	WATER_SPLASH_SOUNDS[i] = LOCAL_SPLASH_DIR .. WATER_SPLASH_FALLBACK[i] .. ".mp3"
end
local WATER_DRIP_SOUNDS = {
	WET_SOUND_DIR .. "WetDrip01.mp3",
	WET_SOUND_DIR .. "WetDrip02.mp3",
	WET_SOUND_DIR .. "WetDrip03.mp3",
	WET_SOUND_DIR .. "WetDrip04.mp3",
	WET_SOUND_DIR .. "WetDrip05.mp3",
	WET_SOUND_DIR .. "WetDrip06.mp3",
}
local WATER_SHAKE_SOUNDS = {
	WET_SOUND_DIR .. "WetShake01.mp3",
	WET_SOUND_DIR .. "WetShake02.mp3",
}
local WATER_DRIP_FALLBACK = {
	1869577, 1869576, 1869575, 1869574, 1869573,
}
local ARMOR_RATTLE_SOUNDS = {
	1561730, 1561731, 1561732, 1561733, 1561734,
	1561735, 1561736, 1561737, 1561738, 1561739,
}

-- Fallback campfire spell IDs if Minimap has not exposed ns.CAMPFIRE_SPELLS.
local DEFAULT_CAMPFIRE_SPELLS = {
	[1307227] = 15 * 60, -- Basic Campfire
	[1307252] = 15 * 60, -- Journeyman Campfire
	[1307237] = 15 * 60, -- Expert Campfire
}
local COZY_FIRE_SPELL_ID = 7353
local CAMPFIRE_RADIUS = 14
local CAMPFIRE_PREVIEW_DURATION = 4.2
local MAX_TRACKED_FIRES = 8

-- Equipment slots that represent worn armor (same set as Modules/Durability.lua minus weapons/shield).
local ARMOR_SLOTS = { 1, 3, 5, 6, 7, 8, 9, 10 }
local ARMOR_THRESHOLD = 30
local ARMOR_COOLDOWN = 25.0
local ARMOR_MIN_AIRTIME = 0.15

local SUBMERGED_MIN = 0.35
local SWIM_MIN = 0.50
local WATER_COOLDOWN = 4.0
local WATER_DURATION = 3.10
local WATER_SHEET_DURATION = 0.60
local WATER_DRIP_DELAY = 0.28

local WET_DURATION = 18.0
local WET_PREVIEW_DURATION = 9.0
local WET_CAMPFIRE_MULT = 3.5
local WET_MOVE_MULT = 1.25
local WET_JUMP_SHED = 0.06
local WET_JUMP_MIN_AIRTIME = 0.15
local WET_JUMP_COOLDOWN = 1.8

local LOGIN_GRACE = 2.0
local POLL_INTERVAL = 0.15
local CAMPFIRE_POLL_INTERVAL = 0.50
local CAMPFIRE_FRAME_INTERVAL = 1 / 30

local mabs, mcos, mmax, mmin, mrandom, msin, mPI = math.abs, math.cos, math.max, math.min, math.random, math.sin, math.pi
local TWO_PI = mPI * 2

local DROP_COUNT = 11
local BEAD_COUNT = 16
local EMBER_COUNT = 14
-- Stratified camera-lens lanes for running droplets:
-- { xCenter, xJitter, startYMin, startYMax, alphaBase, combatOnlyEdge }
-- Denser and bolder along the outer thirds and upper corners, sparser and lighter across upper center.
local RUNNER_LANES = {
	{ 0.045, 0.022, 0.72, 0.96, 0.92, true },
	{ 0.095, 0.026, 0.58, 0.92, 0.88, true },
	{ 0.145, 0.014, 0.78, 0.97, 0.82, true },
	{ 0.225, 0.036, 0.80, 0.98, 0.76, false },
	{ 0.335, 0.042, 0.84, 0.98, 0.64, false },
	{ 0.485, 0.048, 0.86, 0.98, 0.54, false },
	{ 0.655, 0.042, 0.84, 0.98, 0.64, false },
	{ 0.775, 0.036, 0.80, 0.98, 0.76, false },
	{ 0.855, 0.014, 0.78, 0.97, 0.82, true },
	{ 0.905, 0.026, 0.58, 0.92, 0.88, true },
	{ 0.955, 0.022, 0.72, 0.96, 0.92, true },
}
-- Clinging / slowly sliding camera-lens droplets scattered across edges and upper corners.
-- { xCenter, xJitter, yMin, yMax, sizeMin, sizeMax, alphaBase, combatOnlyEdge }
local BEAD_ZONES = {
	{ 0.040, 0.022, 0.26, 0.86, 20, 36, 0.90, true },
	{ 0.085, 0.026, 0.44, 0.92, 16, 30, 0.86, true },
	{ 0.125, 0.024, 0.18, 0.68, 18, 32, 0.82, true },
	{ 0.140, 0.018, 0.66, 0.95, 22, 38, 0.86, true },
	{ 0.215, 0.040, 0.72, 0.96, 16, 28, 0.78, false },
	{ 0.305, 0.045, 0.76, 0.97, 14, 24, 0.70, false },
	{ 0.410, 0.055, 0.80, 0.97, 13, 22, 0.62, false },
	{ 0.530, 0.055, 0.82, 0.97, 12, 20, 0.58, false },
	{ 0.650, 0.050, 0.78, 0.97, 14, 25, 0.68, false },
	{ 0.765, 0.042, 0.72, 0.96, 16, 28, 0.78, false },
	{ 0.860, 0.018, 0.66, 0.95, 22, 38, 0.86, true },
	{ 0.875, 0.024, 0.18, 0.68, 18, 32, 0.82, true },
	{ 0.915, 0.026, 0.44, 0.92, 16, 30, 0.86, true },
	{ 0.960, 0.022, 0.26, 0.86, 20, 36, 0.90, true },
	{ 0.065, 0.030, 0.14, 0.42, 16, 28, 0.80, true },
	{ 0.935, 0.030, 0.14, 0.42, 16, 28, 0.80, true },
}

local waterState = {}
local wetState = {}
local armorState = {}
local soundLast = {}
local trackedFires = {}
local mapWorldSizeCache = {}

P.dropsActive = false
P.dropsElapsed = 0
P.dropsCombat = false
P.wetActive = false
P.wetPreview = false
P.wetNearFire = false
P.wetMoving = false
P.wetNextDripAt = 0
P.wetLastDripAt = 0
P.campfireDesired = false
P.campfireAlpha = 0
P.campfireClock = 0
P.campfirePreviewUntil = 0
P.hasCozyFireAura = false
P.inCombat = false
P.campfirePollAt = 0
P.animElapsed = 0
P.cachedW, P.cachedH, P.cachedUiScale = 1280, 720, 1
P.cachedIntensity = 0.75
P.glowW, P.glowH, P.glowShown = 0, 0, false
P.sheetShown = false
P.audioGen = 0

local function Clamp(value, lo, hi)
	if value < lo then
		return lo
	end
	if value > hi then
		return hi
	end
	return value
end

local function RefreshIntensityCache()
	P.cachedIntensity = Clamp(ns.Number(WorldReactions.db and WorldReactions.db.intensity, 75) / 100, 0.30, 1.0)
	return P.cachedIntensity
end

local function RefreshOverlaySize()
	if not P.overlay then
		P.cachedW, P.cachedH, P.cachedUiScale = 1280, 720, 1
		return
	end
	local w, h = P.overlay:GetSize()
	w, h = ns.Number(w), ns.Number(h)
	if not w or w < 100 or not h or h < 100 then
		w, h = 1280, 720
	end
	P.cachedW, P.cachedH = w, h
	P.cachedUiScale = mmin(w / 1280, h / 720)
end

local function MapWorldSize(mapID)
	if not (mapID and C_Map and C_Map.GetMapWorldSize) then
		return 0, 0
	end
	local cached = mapWorldSizeCache[mapID]
	if cached then
		return cached[1], cached[2]
	end
	local width, height = C_Map.GetMapWorldSize(mapID)
	width, height = ns.Number(width, 0), ns.Number(height, 0)
	if width > 0 and height > 0 then
		mapWorldSizeCache[mapID] = { width, height }
	end
	return width, height
end

local function PlayFromPool(kind, pool, fallbackKit, fallbackPool)
	if PlaySoundFile and pool and #pool > 0 then
		local index = soundLast[kind] and (soundLast[kind] % #pool + 1) or math.random(#pool)
		soundLast[kind] = index
		local ok = PlaySoundFile(pool[index], "SFX")
		if ok then
			return true
		end
	end
	if PlaySoundFile and fallbackPool and #fallbackPool > 0 then
		local fbKey = kind .. "_fb"
		local index = soundLast[fbKey] and (soundLast[fbKey] % #fallbackPool + 1) or math.random(#fallbackPool)
		soundLast[fbKey] = index
		local ok = PlaySoundFile(fallbackPool[index], "SFX")
		if ok then
			return true
		end
	end
	if fallbackKit and PlaySound and SOUNDKIT and SOUNDKIT[fallbackKit] then
		PlaySound(SOUNDKIT[fallbackKit], "SFX")
		return true
	end
	return false
end

local function IsGroupUnit(unit)
	if type(unit) ~= "string" or ns.Secret(unit) then
		return false
	end
	return unit == "player" or unit:match("^party%d+$") ~= nil or unit:match("^raid%d+$") ~= nil
end

local function CampfireSpells()
	return ns.CAMPFIRE_SPELLS or DEFAULT_CAMPFIRE_SPELLS
end

local function WaterBlocked()
	return (UnitIsDeadOrGhost and UnitIsDeadOrGhost("player"))
		or (UnitOnTaxi and UnitOnTaxi("player"))
		or (IsFlying and IsFlying())
		or false
end

local function ArmorBlocked()
	return (UnitIsDeadOrGhost and UnitIsDeadOrGhost("player"))
		or (UnitOnTaxi and UnitOnTaxi("player"))
		or (IsSwimming and IsSwimming())
		or (IsFlying and IsFlying())
		or false
end

---------------------------------------------------------------------------
-- Pure state transitions (exposed for deterministic unit tests)
---------------------------------------------------------------------------

-- Returns true when the player emerges from underwater or climbs out of swimming water.
function WorldReactions.StepWater(state, submerged, swimming, now, blocked)
	if blocked then
		state.submergedSince = nil
		state.swimmingSince = nil
		return false
	end
	if state.graceUntil and now < state.graceUntil then
		state.submergedSince = submerged and (state.submergedSince or now) or nil
		state.swimmingSince = swimming and (state.swimmingSince or now) or nil
		return false
	end
	local triggered = false
	if submerged then
		state.submergedSince = state.submergedSince or now
	elseif state.submergedSince then
		if now - state.submergedSince >= SUBMERGED_MIN then
			triggered = true
		end
		state.submergedSince = nil
	end
	if swimming then
		state.swimmingSince = state.swimmingSince or now
	elseif state.swimmingSince then
		if now - state.swimmingSince >= SWIM_MIN then
			triggered = true
		end
		state.swimmingSince = nil
	end
	if not triggered then
		return false
	end
	if state.lastTrigger and now - state.lastTrigger < WATER_COOLDOWN then
		return false
	end
	state.lastTrigger = now
	return true
end

-- Lowest durability percentage (0-100) across worn armor slots, or nil when none have durability.
function WorldReactions.LowestArmorDurability()
	if not GetInventoryItemDurability then
		return nil
	end
	local lowest
	for _, slot in ipairs(ARMOR_SLOTS) do
		local current, maximum = GetInventoryItemDurability(slot)
		current, maximum = ns.Number(current), ns.Number(maximum)
		if current and maximum and maximum > 0 then
			local percent = math.max(math.floor(current / maximum * 100 + 0.5), 0)
			if not lowest or percent < lowest then
				lowest = percent
			end
		end
	end
	return lowest
end

-- Triggers a metallic clink on first crossing below 30% armor durability or on landing while below 30%.
function WorldReactions.StepArmor(state, lowest, falling, now, blocked)
	local worn = lowest ~= nil and lowest < ARMOR_THRESHOLD
	if not state.initialized then
		state.initialized = true
		state.wasWorn = worn
		state.fallingSince = nil
		return false
	end
	if blocked then
		state.fallingSince = nil
		state.wasWorn = worn
		return false
	end
	if state.graceUntil and now < state.graceUntil then
		state.fallingSince = nil
		state.wasWorn = worn
		return false
	end
	local triggered = false
	if worn and not state.wasWorn then
		triggered = true
	end
	state.wasWorn = worn
	if worn then
		if falling then
			state.fallingSince = state.fallingSince or now
		elseif state.fallingSince then
			if now - state.fallingSince >= ARMOR_MIN_AIRTIME then
				triggered = true
			end
			state.fallingSince = nil
		end
	else
		state.fallingSince = nil
	end
	if not triggered then
		return false
	end
	if state.lastRattle and now - state.lastRattle < ARMOR_COOLDOWN then
		return false
	end
	state.lastRattle = now
	return true
end

---------------------------------------------------------------------------
-- Campfire detection (Cozy Fire aura 7353 + tracked campfire proximity)
---------------------------------------------------------------------------

local function AurasAreSecret()
	return C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret() or false
end

local function ScanCozyFireAura()
	if not C_UnitAuras or AurasAreSecret() then
		return nil
	end
	if C_UnitAuras.GetPlayerAuraBySpellID then
		local aura = C_UnitAuras.GetPlayerAuraBySpellID(COZY_FIRE_SPELL_ID)
		if ns.Secret(aura) then
			return nil
		end
		return aura ~= nil
	end
	if C_UnitAuras.GetAuraDataByIndex then
		local index = 1
		while true do
			local aura = C_UnitAuras.GetAuraDataByIndex("player", index, "HELPFUL")
			if ns.Secret(aura) then
				return nil
			end
			if not aura then
				break
			end
			local spellID = ns.Number(aura.spellId)
			if spellID == COZY_FIRE_SPELL_ID then
				return true
			end
			index = index + 1
		end
		return false
	end
	return false
end

local function RefreshCozyFireAura()
	local ok, found = pcall(ScanCozyFireAura)
	if ok and found ~= nil then
		P.hasCozyFireAura = found
	end
end

local function RecordTrackedCampfire(unit, duration)
	if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then
		return
	end
	local mapID = C_Map.GetBestMapForUnit(unit)
	local playerMapID = C_Map.GetBestMapForUnit("player")
	if not mapID or mapID ~= playerMapID then
		return
	end
	local pos = C_Map.GetPlayerMapPosition(mapID, unit)
	if not pos then
		return
	end
	local x, y = pos:GetXY()
	x, y = ns.Number(x), ns.Number(y)
	if not (x and y) then
		return
	end
	local now = ns.Number(GetTime(), 0)
	trackedFires[#trackedFires + 1] = { mapID = mapID, x = x, y = y, expires = now + duration }
	while #trackedFires > MAX_TRACKED_FIRES do
		table.remove(trackedFires, 1)
	end
end

local function HasLocalTrackedCampfireNearPlayer(now)
	if #trackedFires == 0 then
		return false
	end
	local currentMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local pos = currentMapID and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(currentMapID, "player")
	local width, height = MapWorldSize(currentMapID)
	local px, py
	if pos then
		px, py = pos:GetXY()
		px, py = ns.Number(px), ns.Number(py)
	end
	local limitSq = CAMPFIRE_RADIUS * CAMPFIRE_RADIUS
	local near = false
	for i = #trackedFires, 1, -1 do
		local fire = trackedFires[i]
		if fire.expires <= now then
			table.remove(trackedFires, i)
		elseif not near and px and py and width > 0 and height > 0 and fire.mapID == currentMapID then
			local dx = (fire.x - px) * width
			local dy = (py - fire.y) * height
			if dx * dx + dy * dy <= limitSq then
				near = true
			end
		end
	end
	return near
end

function WorldReactions.IsNearCampfire(now)
	now = now or ns.Number(GetTime(), 0)
	if P.campfirePreviewUntil > now then
		return true
	end
	if P.inCombat or (UnitIsDeadOrGhost and UnitIsDeadOrGhost("player")) then
		return false
	end
	if P.hasCozyFireAura then
		return true
	end
	if ns.HasCampfireNearPlayer and ns.HasCampfireNearPlayer(CAMPFIRE_RADIUS) then
		return true
	end
	return HasLocalTrackedCampfireNearPlayer(now)
end

-- For the WorldReactions*.lua files loaded after this one.
P.ARMOR_RATTLE_SOUNDS = ARMOR_RATTLE_SOUNDS
P.ArmorBlocked = ArmorBlocked
P.BEAD_COUNT = BEAD_COUNT
P.BEAD_ZONES = BEAD_ZONES
P.CAMPFIRE_FRAME_INTERVAL = CAMPFIRE_FRAME_INTERVAL
P.CAMPFIRE_POLL_INTERVAL = CAMPFIRE_POLL_INTERVAL
P.CAMPFIRE_PREVIEW_DURATION = CAMPFIRE_PREVIEW_DURATION
P.CampfireSpells = CampfireSpells
P.Clamp = Clamp
P.DROP_COUNT = DROP_COUNT
P.EMBER_COUNT = EMBER_COUNT
P.IsGroupUnit = IsGroupUnit
P.LOGIN_GRACE = LOGIN_GRACE
P.POLL_INTERVAL = POLL_INTERVAL
P.PlayFromPool = PlayFromPool
P.RUNNER_LANES = RUNNER_LANES
P.RecordTrackedCampfire = RecordTrackedCampfire
P.RefreshCozyFireAura = RefreshCozyFireAura
P.RefreshIntensityCache = RefreshIntensityCache
P.RefreshOverlaySize = RefreshOverlaySize
P.TEXTURE = TEXTURE
P.TRAIL_CURVES = TRAIL_CURVES
P.TWO_PI = TWO_PI
P.UV_BEADS = UV_BEADS
P.UV_EMBERS = UV_EMBERS
P.UV_GLOW = UV_GLOW
P.UV_HEADS = UV_HEADS
P.UV_SHEET = UV_SHEET
P.UV_TRAILS = UV_TRAILS
P.WATER_DRIP_DELAY = WATER_DRIP_DELAY
P.WATER_DRIP_FALLBACK = WATER_DRIP_FALLBACK
P.WATER_DRIP_SOUNDS = WATER_DRIP_SOUNDS
P.WATER_SHAKE_SOUNDS = WATER_SHAKE_SOUNDS
P.WATER_DURATION = WATER_DURATION
P.WATER_SHEET_DURATION = WATER_SHEET_DURATION
P.WATER_SPLASH_FALLBACK = WATER_SPLASH_FALLBACK
P.WATER_SPLASH_SOUNDS = WATER_SPLASH_SOUNDS
P.SUBMERGED_MIN = SUBMERGED_MIN
P.SWIM_MIN = SWIM_MIN
P.WET_DURATION = WET_DURATION
P.WET_PREVIEW_DURATION = WET_PREVIEW_DURATION
P.WET_CAMPFIRE_MULT = WET_CAMPFIRE_MULT
P.WET_MOVE_MULT = WET_MOVE_MULT
P.WET_JUMP_SHED = WET_JUMP_SHED
P.WET_JUMP_MIN_AIRTIME = WET_JUMP_MIN_AIRTIME
P.WET_JUMP_COOLDOWN = WET_JUMP_COOLDOWN
P.WaterBlocked = WaterBlocked
P.armorState = armorState
P.mPI = mPI
P.mabs = mabs
P.mcos = mcos
P.mmax = mmax
P.mmin = mmin
P.mrandom = mrandom
P.msin = msin
P.trackedFires = trackedFires
P.waterState = waterState
P.wetState = wetState
