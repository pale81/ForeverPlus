-- Kranichflug. The wind takes the shape of a flight of cranes. Each pair of brushstrokes
-- traces the bird's wingtips a little way back in time, including the preceding wingbeats.
local _, ns = ...
local wind = ns:GetModule("GuidingWind")
local P = ns.GuidingWindPrivate
local CRANE = [[Interface\AddOns\ForeverPlus\Media\GuidingWindCrane]]
local PI = math.pi
local SEGMENTS, WAKE = 14, 0.29
local birds = {
	{ lane = 0, delay = 0, duration = 2.15, size = 148, phase = 0.12 },
	{ lane = -1, delay = 0.21, duration = 2.29, size = 101, phase = 0.46 },
	{ lane = 1, delay = 0.33, duration = 2.34, size = 94, phase = 0.76 },
}
local leaves, root, gust = {}, nil, nil

local function Smooth(v)
	v = math.max(0, math.min(1, v))
	return v * v * (3 - 2 * v)
end

-- Four control points in screen pixels. Lane separation is widest around the player and
-- narrows at the destination. Behind the player the flock banks back past one shoulder.
local function SetCourse(bird, dx, dy, w, h)
	local lane, crossX, crossY = bird.lane, dy, -dx
	local bend = (0.26 + 0.20 * math.max(0, -dy)) * gust.bank
	local x0 = 0.50 - 0.48 * dx + crossX * (-bend + 0.23 * lane)
	local y0 = 0.46 - dy * (dy > 0 and 0.48 or 0.32) + crossY * (0.08 + 0.14 * lane)
	local x3 = 0.50 + 0.57 * dx + crossX * 0.023 * lane
	local y3 = 0.46 + dy * (dy > 0 and 0.27 or 0.52) + crossY * 0.025 * lane
	bird.x0, bird.y0 = x0 * w, y0 * h
	bird.x1 = (x0 + 0.33 * dx + crossX * (bend * 1.65 - 0.03 * lane)) * w
	bird.y1 = (y0 + dy * 0.19 + 0.14 + crossY * 0.04 * lane) * h
	bird.x2 = (x3 - dx * 0.21 + crossX * (-0.46 * bend + 0.15 * lane)) * w
	bird.y2 = (y3 - dy * 0.15 - 0.02 + crossY * 0.15 * lane) * h
	bird.x3, bird.y3 = x3 * w, y3 * h
end

-- The derivative gives the direction of the bill and the normal for both vapour trails.
local function Pose(bird, p)
	local e = p * (1.42 - 0.42 * p)
	local u = 1 - e
	local a, b, c, d = u^3, 3 * u*u * e, 3 * u * e*e, e^3
	local x = a*bird.x0 + b*bird.x1 + c*bird.x2 + d*bird.x3
	local y = a*bird.y0 + b*bird.y1 + c*bird.y2 + d*bird.y3
	local vx = u*u*(bird.x1-bird.x0) + 2*u*e*(bird.x2-bird.x1) + e*e*(bird.x3-bird.x2)
	local vy = u*u*(bird.y1-bird.y0) + 2*u*e*(bird.y2-bird.y1) + e*e*(bird.y3-bird.y2)
	local length = math.max(0.001, (vx*vx + vy*vy)^0.5)
	local size = bird.size * gust.scale * (1 - gust.forward * 0.72 * e + gust.backward * (0.78 * e - 0.30))
	local beat = (bird.phase + p * 2.40 + 0.13 * math.sin(2 * PI * p)) * 2 * PI
	return x, y, vx/length, vy/length, size, beat
end

local function Stroke(line, x1, y1, x2, y2, thickness, alpha)
	if alpha < 0.006 or (x2-x1)^2 + (y2-y1)^2 < 0.3 then
		line:Hide()
		return
	end
	-- The ribbon texture feathers both ends. Overlap adjoining segments at their joints.
	local ex, ey = 0.16 * (x2-x1), 0.16 * (y2-y1)
	line:SetStartPoint("BOTTOMLEFT", root, x1-ex, y1-ey)
	line:SetEndPoint("BOTTOMLEFT", root, x2+ex, y2+ey)
	line:SetThickness(math.max(1, thickness))
	line:SetAlpha(alpha)
	line:Show()
end

local function DrawBird(bird, progress, strength)
	local past, head = math.max(0, progress - WAKE), math.min(progress, 1)
	local lastLX, lastLY, lastRX, lastRY
	for i = 0, SEGMENTS do
		local p = past + (head - past) * i / SEGMENTS
		local x, y, tx, ty, size, beat = Pose(bird, p)
		-- Wingtip coordinates follow the same wrist lag and outer primary as the atlas.
		local span = size * (2 + 54 * (0.85 + 0.15 * math.cos(beat - 0.63))) / 128
		local sweep = size * (2 + 11 * math.sin(beat - 0.63) - 3) / 128
		x, y = x + tx*sweep, y + ty*sweep
		local lx, ly = x - ty*span, y + tx*span
		local rx, ry = x + ty*span, y - tx*span
		-- A pair of counter-rotating eddies opens behind the pinions. At the bird the
		-- displacement is zero. Older air rolls outward and peels away in a loose curl.
		local along = (p - progress + WAKE) / WAKE
		local lag = 1 - along
		local roll = 2 * PI * (1.10 * lag + 0.67 * p + bird.phase)
		local radius = size * Smooth(lag / 0.68) * (gust.manual and 0.45 or 0.23)
		local across = radius * math.sin(roll)
		local alongFlow = radius * 0.84 * math.cos(roll)
		lx, ly = lx - ty*across + tx*alongFlow, ly + tx*across + ty*alongFlow
		rx, ry = rx + ty*across*0.68 + tx*alongFlow, ry - tx*across*0.68 + ty*alongFlow
		if i > 0 then
			local fade = Smooth(p / 0.09) * Smooth((1 - p) / 0.18) * Smooth(along / 0.60)
			local thickness = (0.035 + 0.18 * math.sin(PI * along)) * size
			Stroke(bird.left[i], lastLX, lastLY, lx, ly, thickness, strength * fade * 0.84)
			Stroke(bird.right[i], lastRX, lastRY, rx, ry, thickness * 0.82, strength * fade * 0.94)
		end
		lastLX, lastLY, lastRX, lastRY = lx, ly, rx, ry
	end
	local tex = bird.texture
	if progress >= 1 then tex:Hide() return end
	local x, y, tx, ty, size, beat = Pose(bird, head)
	local frame = math.floor(beat * 8 / PI + 0.5) % 16
	if bird.frame ~= frame then
		local col, row = (frame % 4) / 4, math.floor(frame / 4) / 4
		tex:SetTexCoord(col, col + 0.25, row, row + 0.25)
		bird.frame = frame
	end
	tex:SetSize(size, size)
	tex:SetPoint("CENTER", root, "BOTTOMLEFT", x, y)
	tex:SetRotation(math.atan2(-tx, ty))
	tex:SetAlpha(strength * Smooth(progress / 0.085) * Smooth((1 - progress) / 0.18))
	tex:Show()
end

local function DrawLeaves(strength)
	-- A downstroke catches the foliage. Each leaf spirals out of the leader's wake.
	for _, leaf in ipairs(leaves) do
		local p = (gust.age - leaf.delay) / leaf.duration
		local tex = leaf.texture
		if not wind.db.biomeParticles or p <= 0 or p >= 1 or (not gust.manual and leaf.index > 4) then
			tex:Hide()
		else
			local x, y, tx, ty, size = Pose(birds[1], 0.07 + 0.78 * p)
			local whirl = leaf.phase + p * 8.5
			local radius = leaf.side * size * (0.16 + 0.55 * math.sin(PI * p))
			local offset = radius * (0.67 + 0.42 * math.sin(whirl))
			local biome = gust.biome
			tex:SetPoint("CENTER", root, "BOTTOMLEFT", x + ty*offset, y - tx*offset + size * (0.11*math.cos(whirl) + biome.lift*p))
			local width = math.max(1, size * leaf.size * biome.size)
			local fold = biome.tumble > 0 and 0.42 + 0.58 * math.abs(math.cos(whirl)) or 1
			tex:SetSize(width, width * fold)
			tex:SetRotation(biome.alignFlow and math.atan2(ty, tx) or leaf.phase + leaf.side * p * biome.spin)
			tex:SetAlpha(strength * biome.alpha * Smooth(p / 0.14) * Smooth((1 - p) / 0.32))
			tex:Show()
		end
	end
end

local function HideBird(bird)
	bird.texture:Hide()
	for i = 1, SEGMENTS do
		bird.left[i]:Hide()
		bird.right[i]:Hide()
	end
end

local function Hide()
	if not gust then return end
	root:Hide()
	for _, bird in ipairs(birds) do HideBird(bird) end
	for _, leaf in ipairs(leaves) do leaf.texture:Hide() end
	gust = nil
end

local function Update(_, elapsed)
	gust.age = gust.age + elapsed
	if gust.worldBearing then
		local facing = ns.Number(GetPlayerFacing())
		if facing then gust.angle = wind.NormalizeAngle(gust.worldBearing - facing) end
	end
	local w, h = root:GetSize()
	if w < 1 or h < 1 then Hide() return end
	local dx, dy = -math.sin(gust.angle), math.cos(gust.angle)
	gust.forward, gust.backward = math.max(0, dy), math.max(0, -dy)
	gust.scale = math.min(w/1200, h/800) * (gust.manual and 1 or 0.76)
	local strength = math.max(0.3, math.min(1, ns.Number(wind.db.strength, 75) / 100)) * (gust.manual and 1 or 0.76)
	local active = false
	for i = 1, gust.count do
		local bird = birds[i]
		local p = (gust.age - bird.delay) / bird.duration
		if p < 1 + WAKE then
			active = true
			SetCourse(bird, dx, dy, w, h)
			if p > 0 then DrawBird(bird, p, strength) end
		elseif bird.visible then
			HideBird(bird)
		end
		bird.visible = p > 0 and p < 1 + WAKE
	end
	if active then DrawLeaves(strength) else Hide() end
end

local function NewTrail(r, g, b)
	local lines = {}
	for i = 1, SEGMENTS do
		local line = root:CreateLine(nil, "ARTWORK", nil, 0)
		line:SetTexture(P.RIBBON_TEXTURE, "CLAMP", "CLAMP")
		line:SetBlendMode("BLEND")
		line:SetVertexColor(r, g, b)
		line:Hide()
		lines[i] = line
	end
	return lines
end

local function EnsureOverlay()
	if root then return end
	local parent = WorldFrame or UIParent
	root = CreateFrame("Frame", "ForeverPlusGuidingWindCrane", parent)
	root:SetAllPoints(parent)
	root:EnableMouse(false)
	root:Hide()
	for _, bird in ipairs(birds) do
		bird.left = NewTrail(1, 0.76, 0.40)
		bird.right = NewTrail(1, 0.97, 0.83)
		bird.texture = root:CreateTexture(nil, "ARTWORK", nil, 2)
		bird.texture:SetTexture(CRANE)
		bird.texture:Hide()
	end
	for i = 1, 14 do
		local texture = root:CreateTexture(nil, "ARTWORK", nil, 1)
		texture:SetTexture(P.ATLAS_TEXTURE)
		texture:Hide()
		leaves[i] = { texture = texture, index = i, side = i % 2 == 0 and -1 or 1, phase = i * 2.40,
			delay = 0.16 + (i * 0.39 % 1) * 0.74, duration = 1.18 + (i * 0.68 % 1) * 0.47,
			size = 0.14 + (i * 0.57 % 1) * 0.12 }
	end
	ns.SetUpdate(root, "GuidingWind: crane flight", Update)
end

local function Start(angle, options)
	Hide()
	EnsureOverlay()
	local biomeKey = options.biome or wind.CurrentBiome()
	local biome = P.BIOMES[biomeKey] or P.BIOMES.neutral
	local facing = options.live and ns.Number(GetPlayerFacing())
	gust = { angle = wind.NormalizeAngle(angle), age = 0, manual = options.manual, count = options.manual and 3 or 1,
		biomeKey = biomeKey, biome = biome, worldBearing = facing and facing + angle,
		bank = math.random(2) == 1 and -1 or 1 }
	for i, leaf in ipairs(leaves) do
		local tile = i % 3 == 0 and biome.secondaryTile or biome.tile
		leaf.texture:SetTexCoord(unpack(tile))
		leaf.texture:SetBlendMode(biome.blend)
		leaf.texture:SetVertexColor(unpack(i % 2 == 0 and biome.particleAlt or biome.particle))
	end
	root:SetFrameStrata(options.preview and "FULLSCREEN_DIALOG" or "LOW")
	root:Show()
	if options.manual then P.PlayWindSound() end
	return true
end

wind.RegisterStyle({
	key = "craneFlight", name = ns.L.WIND_STYLE_CRANE,
	start = Start, hide = Hide, state = function() return gust, gust ~= nil end,
})
