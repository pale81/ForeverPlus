-- Guiding Wind style "Sturmdrache" (Tempest Dragon): an articulated elemental wind-dragon
-- woven from storm clouds, luminous wind-scales and beating cloud-pinions coils out of the air,
-- punches through 3D wind-shockwave rings with crackling forked sky-lightning and billowing wake
-- clouds, and plunges straight toward the active waypoint or corpse.
local _, ns = ...
local L = ns.L
local GuidingWind = ns:GetModule("GuidingWind")
local P = ns.GuidingWindPrivate
local ATLAS_TEXTURE, BIOMES, PlayWindSound, RIBBON_TEXTURE =
	P.ATLAS_TEXTURE, P.BIOMES, P.PlayWindSound, P.RIBBON_TEXTURE

local DRAGON_TEXTURE = [[Interface\AddOns\ForeverPlus\Media\GuidingWindDragon]]
local PI = math.pi
local TWO_PI = PI * 2

-- 4x2 atlas UV tiles in Media/GuidingWindDragon.tga (1024x512) with 1px bleed-safe inset.
local PU, PV = 1 / 1024, 1 / 512
local TILE_HEAD = { PU, 0.25 - PU, PV, 0.50 - PV }
local TILE_BODY = { 0.25 + PU, 0.50 - PU, PV, 0.50 - PV }
local TILE_WING_L = { 0.50 + PU, 0.75 - PU, PV, 0.50 - PV }
local TILE_WING_R = { 0.50 + PU, 0.75 - PU, 0.50 - PV, PV } -- vertically mirrored for right pinion
local TILE_TAIL = { 0.75 + PU, 1.00 - PU, PV, 0.50 - PV }
local TILE_CLOUD = { PU, 0.25 - PU, 0.50 + PV, 1.00 - PV }
local TILE_RING = { 0.25 + PU, 0.50 - PU, 0.50 + PV, 1.00 - PV }
local TILE_SPARK = { 0.50 + PU, 0.75 - PU, 0.50 + PV, 1.00 - PV }
local TILE_FLASH = { 0.75 + PU, 1.00 - PU, 0.50 + PV, 1.00 - PV }

local ANCHOR_X, ANCHOR_Y = 0.50, 0.44
local BODY_SEGMENTS = 22
local BODY_LEN = 0.44
local WHISKER_SEGMENTS = 8
local BOLT_SEGMENTS = 7
local BRANCH_SEGMENTS = 3
local CLOUD_COUNT, CLOUD_AUTO_COUNT = 14, 5
local LEAF_COUNT, LEAF_AUTO_COUNT = 18, 6

-- Biome-attuned elemental tempest palettes: { body, crest, bolt, cloud }
local TEMPEST_PALETTES = {
	forest = {
		body = { 0.42, 0.94, 0.74 },
		crest = { 0.84, 1.00, 0.92 },
		bolt = { 0.76, 1.00, 0.86 },
		cloud = { 0.68, 0.94, 0.84 },
	},
	autumn = {
		body = { 0.98, 0.82, 0.42 },
		crest = { 1.00, 0.96, 0.82 },
		bolt = { 1.00, 0.94, 0.62 },
		cloud = { 0.98, 0.90, 0.72 },
	},
	snow = {
		body = { 0.62, 0.88, 1.00 },
		crest = { 0.94, 0.99, 1.00 },
		bolt = { 0.82, 0.96, 1.00 },
		cloud = { 0.86, 0.95, 1.00 },
	},
	desert = {
		body = { 0.96, 0.78, 0.46 },
		crest = { 1.00, 0.95, 0.80 },
		bolt = { 1.00, 0.92, 0.68 },
		cloud = { 0.94, 0.84, 0.64 },
	},
	volcanic = {
		body = { 1.00, 0.50, 0.16 },
		crest = { 1.00, 0.88, 0.48 },
		bolt = { 1.00, 0.80, 0.34 },
		cloud = { 0.94, 0.56, 0.30 },
	},
	marsh = {
		body = { 0.54, 0.92, 0.82 },
		crest = { 0.84, 0.76, 1.00 },
		bolt = { 0.78, 0.96, 1.00 },
		cloud = { 0.66, 0.78, 0.92 },
	},
	neutral = {
		body = { 0.66, 0.88, 1.00 },
		crest = { 0.96, 0.99, 1.00 },
		bolt = { 0.84, 0.96, 1.00 },
		cloud = { 0.84, 0.92, 0.98 },
	},
	ghost = {
		body = { 0.54, 0.82, 1.00 },
		crest = { 0.88, 0.96, 1.00 },
		bolt = { 0.76, 0.92, 1.00 },
		cloud = { 0.72, 0.88, 1.00 },
	},
}

-- Sonic wind-shockwave rings punched open by the dragon's surge: { triggerP, duration, maxSize, manualOnly }
local RING_SPECS = {
	{ 0.14, 0.76, 290, false },
	{ 0.40, 0.72, 240, true  },
	{ 0.68, 0.68, 195, true  },
}

-- Procedural forked lightning bolts crackling along the dragon's wake: { delay, duration, pOffset, side }
local BOLT_SPECS = {
	{ 0.08, 1.55, 0.06,  1 },
	{ 0.24, 1.45, 0.18, -1 },
	{ 0.44, 1.35, 0.30,  1 },
}

local D = {} -- overlay state

local function Smooth(x)
	if x <= 0 then return 0 end
	if x >= 1 then return 1 end
	return x * x * (3 - 2 * x)
end

-- Explosive initial launch, long soaring glide into the distance.
local function Ease(p)
	if p <= 0 then return 0 end
	if p >= 1 then return 1 end
	return 1 - ((1 - p) ^ 1.42)
end

local function Spread(i, k)
	return (i * k) % 1
end

-- 3D perspective spine with live traveling sinusoidal serpentine undulation.
-- Returns normalized screen (x, y), perspective scale, and unit normal (nx, ny).
local function DragonPoint(angle, p, age, bank)
	local dx, dy = -math.sin(angle), math.cos(angle)
	local nx, ny = -dy, dx
	local forward = math.max(0, dy)
	local backward = math.max(0, -dy)
	local fBlend = forward * forward * (3 - 2 * forward)
	local e = Ease(p)
	local b = bank or 1

	-- 1. Wide sweeping flight arc (left/right/diagonal/behind).
	local travel = 1.04 - 0.16 * backward
	local sx = ANCHOR_X + dx * (e - 0.38) * travel + nx * b * 0.12 * math.sin(e * PI)
	local sy = ANCHOR_Y + dy * (e - 0.38) * travel + ny * b * 0.08 * math.sin(e * PI) + 0.05 * math.sin(e * PI) * (1 - backward)

	if backward > 0 then
		local turn = angle >= 0 and -1 or 1
		local arc = math.sin(e * PI)
		sx = sx + turn * 0.30 * backward * arc
		sy = sy - 0.07 * backward * e
	end

	-- 2. True 3D perspective plunge into the horizon when heading ahead.
	local invDepth = 1 / (1 + 2.65 * e)
	local persp = (1 - invDepth) / (1 - (1 / 3.65))
	local startX = ANCHOR_X - dx * 0.24 + b * 0.16
	local startY = 0.14
	local endX = ANCHOR_X + dx * 0.36
	local endY = 0.67
	local px = startX + (endX - startX) * persp + b * 0.14 * math.sin(persp * PI) * (1 - persp)
	local py = startY + (endY - startY) * persp + 0.03 * math.sin(persp * PI)

	local x = sx + (px - sx) * fBlend
	local y = sy + (py - sy) * fBlend

	-- Perspective scale: monumental foreground presence, sleek dive to the horizon.
	local scale = (1 - fBlend) * (0.88 + 0.56 * backward * e) + fBlend * (0.30 + 1.18 * invDepth)

	-- Living serpentine swimming wave traveling head-to-tail along the spine.
	local waveEnv = Smooth(p / 0.10) * (1 - 0.48 * e)
	local slither = math.sin(p * 11.5 - (age or 0) * 8.2) * 0.038 * waveEnv * (0.55 + 0.45 * scale)
	x = x + nx * slither
	y = y + ny * slither
	return x, y, scale, nx, ny
end

-- Exported pure helper for regression tests.
GuidingWind.DragonPoint = DragonPoint

local function OverlaySize()
	if not D.root then
		return 1200, 800
	end
	local w, h = D.root:GetSize()
	w, h = ns.Number(w), ns.Number(h)
	if not w or w < 100 or not h or h < 100 then
		return 1200, 800
	end
	return w, h
end

local function HideList(list)
	for _, item in ipairs(list) do
		item:Hide()
	end
end

local function HideAll()
	D.gust = nil
	if not D.root then
		return
	end
	D.head:Hide()
	D.headGlow:Hide()
	D.wingL:Hide()
	D.wingR:Hide()
	D.tail:Hide()
	HideList(D.body)
	HideList(D.whiskerL)
	HideList(D.whiskerR)
	for _, ring in ipairs(D.rings) do
		ring.texture:Hide()
	end
	for _, bolt in ipairs(D.bolts) do
		HideList(bolt.main)
		HideList(bolt.branch)
		bolt.node:Hide()
	end
	for _, cloud in ipairs(D.clouds) do
		cloud.texture:Hide()
	end
	for _, leaf in ipairs(D.leaves) do
		leaf.texture:Hide()
	end
	D.flash:Hide()
	D.flashRing:Hide()
	D.root:Hide()
end

local function SetLine(line, x1, y1, x2, y2, thickness, alpha)
	if alpha < 0.008 or (x2 - x1) ^ 2 + (y2 - y1) ^ 2 < 0.25 then
		line:Hide()
		return
	end
	local ex, ey = (x2 - x1) * 0.14, (y2 - y1) * 0.14
	line:SetStartPoint("BOTTOMLEFT", D.root, x1 - ex, y1 - ey)
	line:SetEndPoint("BOTTOMLEFT", D.root, x2 + ex, y2 + ey)
	line:SetThickness(math.max(1.0, thickness))
	line:SetAlpha(alpha)
	line:Show()
end

-- Anatomical girth profile along the dragon spine: u=0 tail tip, u=1 neck behind head.
local function BodyGirth(u)
	if u < 0.65 then
		return 0.26 + 0.82 * ((u / 0.65) ^ 0.78)
	end
	local neck = (u - 0.65) / 0.35
	return 1.08 - 0.34 * (neck * neck)
end

local function DrawWhisker(lines, hx, hy, tx, ty, side, scale, uiScale, age, alpha)
	local nx, ny = -ty * side, tx * side
	local stepLen = 19 * scale * uiScale
	local prevX = hx + tx * (24 * scale * uiScale) + nx * (10 * scale * uiScale)
	local prevY = hy + ty * (24 * scale * uiScale) + ny * (10 * scale * uiScale)
	for i = 1, WHISKER_SEGMENTS do
		local f = i / WHISKER_SEGMENTS
		local flutter = math.sin(age * 16.5 - i * 0.85 + side) * (14 * f * scale * uiScale)
		local spread = (12 + 30 * (f ^ 0.85)) * scale * uiScale
		local curX = prevX - tx * stepLen + nx * (spread * 0.22 + flutter * 0.32)
		local curY = prevY - ty * stepLen + ny * (spread * 0.22 + flutter * 0.32)
		local thick = math.max(1.0, (4.8 * (1 - 0.72 * f)) * scale * uiScale)
		SetLine(lines[i], prevX, prevY, curX, curY, thick, alpha * (1 - 0.75 * f) * 0.82)
		prevX, prevY = curX, curY
	end
end

local function DrawDragon(gust, w, h, uiScale, strength)
	local dur = gust.manual and 1.72 or 1.60
	local pHead = gust.age / dur
	local pTail = pHead - BODY_LEN
	if pTail >= 1.0 then
		D.head:Hide()
		D.headGlow:Hide()
		D.wingL:Hide()
		D.wingR:Hide()
		D.tail:Hide()
		HideList(D.body)
		HideList(D.whiskerL)
		HideList(D.whiskerR)
		return false
	end

	local bodyScale = gust.manual and 1.0 or 0.72
	-- Sample 22 articulated spine segments from tail (1) to neck (BODY_SEGMENTS).
	for i = 1, BODY_SEGMENTS do
		local u = (i - 1) / (BODY_SEGMENTS - 1) -- 0 = tail, 1 = neck
		local ps = pTail + u * BODY_LEN
		if ps > 0 and ps < 1 then
			local x, y, sc = DragonPoint(gust.angle, ps, gust.age, gust.bank)
			local x2, y2 = DragonPoint(gust.angle, math.min(1, ps + 0.016), gust.age, gust.bank)
			local px, py = x * w, y * h
			local rot = math.atan2((y2 - y) * h, (x2 - x) * w)

			local girth = BodyGirth(u)
			local segW = 86 * girth * sc * uiScale * bodyScale
			local segH = 66 * girth * sc * uiScale * bodyScale
			local env = Smooth(ps / 0.08) * Smooth((1 - ps) / 0.14)
			local alpha = math.min(1, strength * env * (0.68 + 0.24 * u))
			local tex = D.body[i]
			tex:SetSize(segW, segH)
			tex:SetPoint("CENTER", D.root, "BOTTOMLEFT", px, py)
			tex:SetRotation(rot)
			tex:SetAlpha(alpha)
			tex:Show()
		else
			D.body[i]:Hide()
		end
	end

	-- Whip-like feathered tail fin attached at tail tip.
	if pTail > 0 and pTail < 1 then
		local x, y, sc = DragonPoint(gust.angle, pTail, gust.age, gust.bank)
		local x2, y2 = DragonPoint(gust.angle, math.min(1, pTail + 0.018), gust.age, gust.bank)
		local rot = math.atan2((y2 - y) * h, (x2 - x) * w)
		local env = Smooth(pTail / 0.08) * Smooth((1 - pTail) / 0.14)
		local tailW = 110 * sc * uiScale * bodyScale
		local tailH = 74 * sc * uiScale * bodyScale
		local wag = math.sin(gust.age * 12.0) * 0.18
		D.tail:SetSize(tailW, tailH)
		D.tail:SetPoint("CENTER", D.root, "BOTTOMLEFT", x * w - math.cos(rot) * tailW * 0.30, y * h - math.sin(rot) * tailW * 0.30)
		D.tail:SetRotation(rot + wag)
		D.tail:SetAlpha(strength * env * 0.82)
		D.tail:Show()
	else
		D.tail:Hide()
	end

	-- Twin sweeping elemental wind-wings attached at the muscular shoulders (segment 18).
	local pShoulder = pHead - BODY_LEN * 0.20
	if pShoulder > 0.02 and pShoulder < 0.98 then
		local sx, sy, sc = DragonPoint(gust.angle, pShoulder, gust.age, gust.bank)
		local sx2, sy2 = DragonPoint(gust.angle, math.min(1, pShoulder + 0.016), gust.age, gust.bank)
		local dx, dy = (sx2 - sx) * w, (sy2 - sy) * h
		local len = math.max(0.001, math.sqrt(dx * dx + dy * dy))
		local tx, ty = dx / len, dy / len
		local rot = math.atan2(dy, dx)
		local flap = math.sin(gust.age * 10.2)
		local span = 0.80 + 0.26 * flap
		local sweep = flap * 0.34
		local env = Smooth(pShoulder / 0.10) * Smooth((1 - pShoulder) / 0.16)
		local wingW = 165 * sc * uiScale * bodyScale
		local wingH = 175 * span * sc * uiScale * bodyScale
		local offset = wingH * 0.36
		local back = wingW * 0.14
		local px, py = sx * w - tx * back, sy * h - ty * back
		local alpha = math.min(1, strength * env * 0.88)

		D.wingL:SetSize(wingW, wingH)
		D.wingL:SetPoint("CENTER", D.root, "BOTTOMLEFT", px - ty * offset, py + tx * offset)
		D.wingL:SetRotation(rot + sweep)
		D.wingL:SetAlpha(alpha)
		D.wingL:Show()

		D.wingR:SetSize(wingW, wingH)
		D.wingR:SetPoint("CENTER", D.root, "BOTTOMLEFT", px + ty * offset, py - tx * offset)
		D.wingR:SetRotation(rot - sweep)
		D.wingR:SetAlpha(alpha)
		D.wingR:Show()
	else
		D.wingL:Hide()
		D.wingR:Hide()
	end

	-- Sculpted Dragon Head + blazing additive spirit-eyes & flowing wind-whiskers.
	if pHead > 0 and pHead < 1 then
		local hx, hy, sc = DragonPoint(gust.angle, pHead, gust.age, gust.bank)
		local hx2, hy2 = DragonPoint(gust.angle, math.min(1, pHead + 0.016), gust.age, gust.bank)
		local dx, dy = (hx2 - hx) * w, (hy2 - hy) * h
		local len = math.max(0.001, math.sqrt(dx * dx + dy * dy))
		local tx, ty = dx / len, dy / len
		local rot = math.atan2(dy, dx)
		local px, py = hx * w, hy * h
		local env = Smooth(pHead / 0.07) * Smooth((1 - pHead) / 0.14)
		local headW = 136 * sc * uiScale * bodyScale
		local headH = 104 * sc * uiScale * bodyScale
		local alpha = math.min(1, strength * env)

		D.head:SetSize(headW, headH)
		D.head:SetPoint("CENTER", D.root, "BOTTOMLEFT", px, py)
		D.head:SetRotation(rot)
		D.head:SetAlpha(alpha * 0.96)
		D.head:Show()

		D.headGlow:SetSize(headW * 1.12, headH * 1.12)
		D.headGlow:SetPoint("CENTER", D.root, "BOTTOMLEFT", px, py)
		D.headGlow:SetRotation(rot)
		D.headGlow:SetAlpha(alpha * 0.52)
		D.headGlow:Show()

		DrawWhisker(D.whiskerL, px, py, tx, ty,  1, sc * bodyScale, uiScale, gust.age, alpha)
		DrawWhisker(D.whiskerR, px, py, tx, ty, -1, sc * bodyScale, uiScale, gust.age, alpha)
	else
		D.head:Hide()
		D.headGlow:Hide()
		HideList(D.whiskerL)
		HideList(D.whiskerR)
	end

	return true
end

local function DrawShockRings(gust, w, h, uiScale, strength)
	local dur = gust.manual and 1.72 or 1.60
	local active = false
	for _, ring in ipairs(D.rings) do
		if ring.manualOnly and not gust.manual then
			ring.texture:Hide()
		else
			local triggerAge = ring.triggerP * dur
			local t = gust.age - triggerAge
			if t <= 0 then
				ring.texture:Hide()
				active = true
			elseif t < ring.duration then
				active = true
				local q = t / ring.duration
				local x, y, sc = DragonPoint(gust.angle, ring.triggerP, triggerAge, gust.bank)
				local x2, y2 = DragonPoint(gust.angle, math.min(1, ring.triggerP + 0.02), triggerAge, gust.bank)
				local rot = math.atan2((y2 - y) * h, (x2 - x) * w)
				local radius = (42 + ring.maxSize * Ease(q)) * sc * uiScale
				local env = Smooth(q / 0.14) * Smooth((1 - q) / 0.62)
				-- Foreshortened ellipse perpendicular to the flight direction -> true 3D sonic ring!
				ring.texture:SetSize(radius * 0.52, radius * 1.18)
				ring.texture:SetPoint("CENTER", D.root, "BOTTOMLEFT", x * w, y * h)
				ring.texture:SetRotation(rot)
				ring.texture:SetAlpha(0.76 * strength * env)
				ring.texture:Show()
			else
				ring.texture:Hide()
			end
		end
	end
	return active
end

-- Procedural jagged sky-lightning bolts crackling along the dragon's wake (manual summon).
local function DrawBolts(gust, w, h, uiScale, strength)
	if not gust.manual then
		for _, bolt in ipairs(D.bolts) do
			HideList(bolt.main)
			HideList(bolt.branch)
			bolt.node:Hide()
		end
		return false
	end
	local dur = 1.72
	local active = false
	for idx, bolt in ipairs(D.bolts) do
		local t = gust.age - bolt.delay
		if t <= 0 then
			HideList(bolt.main)
			HideList(bolt.branch)
			bolt.node:Hide()
			active = true
		elseif t < bolt.duration then
			active = true
			local pHead = gust.age / dur
			local pStart = math.max(0.02, pHead - bolt.pOffset - 0.24)
			local pEnd = math.min(0.98, pHead - bolt.pOffset)
			-- Crisp 2-frame electrical strobe flicker (refreshes geometry every ~0.065s).
			local tick = math.floor((gust.age + idx * 0.023) / 0.065)
			local flash = ((tick + idx) % 3) ~= 0
			if pEnd - pStart > 0.04 and flash then
				if bolt.lastTick ~= tick then
					bolt.lastTick = tick
					for i = 1, BOLT_SEGMENTS - 1 do
						bolt.jitter[i] = (math.random() - 0.5) * 2.0
					end
					bolt.branchDir = math.random() > 0.5 and 1 or -1
				end
				local x0, y0 = DragonPoint(gust.angle, pStart, gust.age, gust.bank)
				local prevX, prevY = x0 * w, y0 * h
				local env = Smooth(t / 0.14) * Smooth((bolt.duration - t) / 0.30)
				local alpha = 0.86 * strength * env
				local branchX, branchY, branchSc, branchNx, branchNy
				for s = 1, BOLT_SEGMENTS do
					local f = s / BOLT_SEGMENTS
					local ps = pStart + (pEnd - pStart) * f
					local sx, sy, sc, nx, ny = DragonPoint(gust.angle, ps, gust.age, gust.bank)
					local amp = (s < BOLT_SEGMENTS) and (0.048 * sc * bolt.jitter[s]) or 0
					local sideShift = bolt.side * 0.024 * math.sin(f * PI) * sc
					local curX = (sx + nx * (amp + sideShift)) * w
					local curY = (sy + ny * (amp + sideShift)) * h
					local thick = (2.4 + 2.2 * (1 - math.abs(f - 0.5) * 2)) * sc * uiScale
					SetLine(bolt.main[s], prevX, prevY, curX, curY, thick, alpha)
					if s == 3 then
						branchX, branchY, branchSc, branchNx, branchNy = curX, curY, sc, nx, ny
					end
					prevX, prevY = curX, curY
				end
				-- Forked lightning side-branch + plasma flash node at the fork junction.
				if branchX then
					local bx, by = branchX, branchY
					local bDir = bolt.branchDir or 1
					for b = 1, BRANCH_SEGMENTS do
						local step = (24 + b * 10) * branchSc * uiScale
						local nxB = bx + (branchNx * bDir + (bolt.jitter[b] or 0) * 0.5) * step
						local nyB = by + (branchNy * bDir + (bolt.jitter[b + 2] or 0) * 0.5) * step
						SetLine(bolt.branch[b], bx, by, nxB, nyB, 2.0 * branchSc * uiScale, alpha * (0.85 - 0.22 * b))
						bx, by = nxB, nyB
					end
					local nodeSize = 42 * branchSc * uiScale
					bolt.node:SetSize(nodeSize, nodeSize)
					bolt.node:SetPoint("CENTER", D.root, "BOTTOMLEFT", branchX, branchY)
					bolt.node:SetRotation(tick * 0.9)
					bolt.node:SetAlpha(alpha * 0.90)
					bolt.node:Show()
				end
			else
				HideList(bolt.main)
				HideList(bolt.branch)
				bolt.node:Hide()
			end
		else
			HideList(bolt.main)
			HideList(bolt.branch)
			bolt.node:Hide()
		end
	end
	return active
end

local function DrawClouds(gust, w, h, uiScale, strength)
	local active = false
	for _, cloud in ipairs(D.clouds) do
		if cloud.manualOnly and not gust.manual then
			cloud.texture:Hide()
		else
			local t = gust.age - cloud.delay
			if t <= 0 then
				cloud.texture:Hide()
				active = true
			elseif t < cloud.duration then
				active = true
				local q = t / cloud.duration
				local p = cloud.pStart + q * 0.22
				if p < 1 then
					local x, y, sc, nx, ny = DragonPoint(gust.angle, p, gust.age, gust.bank)
					local drift = cloud.side * (0.025 + 0.075 * Ease(q)) * sc
					local size = cloud.size * (0.65 + 0.75 * Ease(q)) * sc * uiScale
					local env = Smooth(q / 0.18) * Smooth((1 - q) / 0.52)
					cloud.texture:SetSize(size, size)
					cloud.texture:SetPoint("CENTER", D.root, "BOTTOMLEFT", (x + nx * drift) * w, (y + ny * drift) * h)
					cloud.texture:SetRotation(cloud.rot + t * cloud.spin)
					cloud.texture:SetAlpha(0.46 * strength * env)
					cloud.texture:Show()
				else
					cloud.texture:Hide()
				end
			else
				cloud.texture:Hide()
			end
		end
	end
	return active
end

local function DrawLeaves(gust, w, h, uiScale, strength)
	if not gust.showParticles then
		for _, leaf in ipairs(D.leaves) do
			leaf.texture:Hide()
		end
		return false
	end
	local biome = gust.biome
	local active = false
	for _, leaf in ipairs(D.leaves) do
		if leaf.manualOnly and not gust.manual then
			leaf.texture:Hide()
		else
			local t = gust.age - leaf.delay
			if t <= 0 then
				leaf.texture:Hide()
				active = true
			elseif t < leaf.duration then
				active = true
				local q = t / leaf.duration
				local p = math.min(0.99, leaf.pStart + q * 0.72)
				local x, y, sc, nx, ny = DragonPoint(gust.angle, p, gust.age, gust.bank)
				local whirl = leaf.phase + q * 9.5
				local spread = leaf.side * (0.03 + 0.11 * math.sin(q * PI)) * sc
				local px = (x + nx * spread * (0.7 + 0.3 * math.sin(whirl))) * w
				local py = (y + ny * spread * (0.7 + 0.3 * math.sin(whirl)) + (biome.lift or 0) * Ease(q)) * h
				local pulse = biome.pulse and (0.65 + 0.35 * math.sin(t * 7 + leaf.phase)) or 1
				local alpha = biome.alpha * strength * Smooth(q / 0.12) * Smooth((1 - q) / 0.32) * pulse
				local size = leaf.size * biome.size * sc * uiScale
				local tumble = biome.tumble or 0
				local height = tumble > 0 and size * (0.44 + 0.56 * math.abs(math.cos(t * tumble + leaf.phase))) or size
				local rot
				if biome.alignFlow then
					local x2, y2 = DragonPoint(gust.angle, math.min(1, p + 0.015), gust.age, gust.bank)
					rot = math.atan2((y2 - y) * h, (x2 - x) * w)
				else
					rot = leaf.startRot + t * biome.spin * leaf.spinDir
				end
				leaf.texture:SetSize(size, height)
				leaf.texture:SetPoint("CENTER", D.root, "BOTTOMLEFT", px, py)
				leaf.texture:SetRotation(rot)
				leaf.texture:SetAlpha(alpha)
				leaf.texture:Show()
			else
				leaf.texture:Hide()
			end
		end
	end
	return active
end

local function DrawHorizonFlash(gust, w, h, uiScale, strength)
	local dur = gust.manual and 1.72 or 1.60
	local t = gust.age - (dur * 0.80)
	local tx, ty = DragonPoint(gust.angle, 1.0, dur, gust.bank)
	if t <= 0 or t >= 1.05 or tx < 0.04 or tx > 0.96 or ty < 0.04 or ty > 0.96 then
		D.flash:Hide()
		D.flashRing:Hide()
		return t <= 0
	end
	local q = t / 1.05
	local env = Smooth(q / 0.16) * Smooth((1 - q) / 0.62)
	local base = (gust.manual and 1.0 or 0.60) * strength * env
	local fx, fy = tx * w, ty * h

	local fW = (240 + 180 * Ease(q)) * uiScale
	local fH = (120 + 70 * Ease(q)) * uiScale
	D.flash:SetSize(fW, fH)
	D.flash:SetPoint("CENTER", D.root, "BOTTOMLEFT", fx, fy)
	D.flash:SetAlpha(0.72 * base)
	D.flash:Show()

	local rSize = (55 + 165 * Ease(q)) * uiScale
	D.flashRing:SetSize(rSize, rSize * 0.62)
	D.flashRing:SetPoint("CENTER", D.root, "BOTTOMLEFT", fx, fy)
	D.flashRing:SetRotation(t * 0.8)
	D.flashRing:SetAlpha(0.55 * base)
	D.flashRing:Show()
	return true
end

local function Update(_, delta)
	local gust = D.gust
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
	local strength = dbStrength * (gust.manual and 1.0 or 0.76)
	local w, h = OverlaySize()
	local uiScale = math.min(w / 1200, h / 800)

	local active = false
	active = DrawClouds(gust, w, h, uiScale, strength) or active
	active = DrawShockRings(gust, w, h, uiScale, strength) or active
	active = DrawDragon(gust, w, h, uiScale, strength) or active
	active = DrawBolts(gust, w, h, uiScale, strength) or active
	active = DrawLeaves(gust, w, h, uiScale, strength) or active
	active = DrawHorizonFlash(gust, w, h, uiScale, strength) or active

	if not active then
		HideAll()
	end
end

local function NewDragonTex(tile, layer, sublevel, blend)
	local tex = D.root:CreateTexture(nil, layer, nil, sublevel)
	tex:SetTexture(DRAGON_TEXTURE)
	tex:SetTexCoord(unpack(tile))
	tex:SetBlendMode(blend)
	tex:Hide()
	return tex
end

local function NewLine(sublevel, blend)
	local line = D.root:CreateLine(nil, "ARTWORK", nil, sublevel)
	line:SetTexture(RIBBON_TEXTURE, "CLAMP", "CLAMP")
	line:SetBlendMode(blend)
	line:Hide()
	return line
end

local function EnsureOverlay()
	if D.root then
		return
	end
	local parent = WorldFrame or UIParent
	D.root = CreateFrame("Frame", "ForeverPlusGuidingWindDragon", parent)
	D.root:SetAllPoints(parent)
	D.root:SetFrameStrata("LOW")
	D.root:EnableMouse(false)

	D.clouds = {}
	for i = 1, CLOUD_COUNT do
		D.clouds[i] = {
			texture = NewDragonTex(TILE_CLOUD, "BACKGROUND", 0, "BLEND"),
			delay = 0.04 + Spread(i, 0.381966) * 0.92,
			duration = 0.95 + Spread(i, 0.618034) * 0.48,
			pStart = 0.06 + Spread(i, 0.754878) * 0.68,
			size = 120 + Spread(i, 0.569840) * 95,
			side = i % 2 == 0 and 1 or -1,
			rot = i * 1.4,
			spin = (i % 2 == 0 and 0.45 or -0.45),
			manualOnly = i > CLOUD_AUTO_COUNT,
		}
	end

	D.rings = {}
	for i, spec in ipairs(RING_SPECS) do
		D.rings[i] = {
			texture = NewDragonTex(TILE_RING, "ARTWORK", 0, "ADD"),
			triggerP = spec[1],
			duration = spec[2],
			maxSize = spec[3],
			manualOnly = spec[4],
		}
	end

	D.tail = NewDragonTex(TILE_TAIL, "ARTWORK", 1, "BLEND")
	D.body = {}
	for i = 1, BODY_SEGMENTS do
		D.body[i] = NewDragonTex(TILE_BODY, "ARTWORK", 2, "BLEND")
	end
	D.wingL = NewDragonTex(TILE_WING_L, "ARTWORK", 3, "ADD")
	D.wingR = NewDragonTex(TILE_WING_R, "ARTWORK", 3, "ADD")
	D.head = NewDragonTex(TILE_HEAD, "ARTWORK", 4, "BLEND")
	D.headGlow = NewDragonTex(TILE_HEAD, "ARTWORK", 5, "ADD")

	D.whiskerL, D.whiskerR = {}, {}
	for i = 1, WHISKER_SEGMENTS do
		D.whiskerL[i] = NewLine(4, "ADD")
		D.whiskerR[i] = NewLine(4, "ADD")
	end

	D.bolts = {}
	for i, spec in ipairs(BOLT_SPECS) do
		local main, branch = {}, {}
		for s = 1, BOLT_SEGMENTS do
			main[s] = NewLine(6, "ADD")
		end
		for b = 1, BRANCH_SEGMENTS do
			branch[b] = NewLine(6, "ADD")
		end
		D.bolts[i] = {
			main = main,
			branch = branch,
			node = NewDragonTex(TILE_SPARK, "ARTWORK", 7, "ADD"),
			delay = spec[1],
			duration = spec[2],
			pOffset = spec[3],
			side = spec[4],
			jitter = {},
			lastTick = -1,
			branchDir = 1,
		}
	end

	D.leaves = {}
	for i = 1, LEAF_COUNT do
		local tex = D.root:CreateTexture(nil, "ARTWORK", nil, 5)
		tex:SetTexture(ATLAS_TEXTURE)
		tex:Hide()
		D.leaves[i] = {
			texture = tex,
			delay = 0.06 + Spread(i, 0.414214) * 0.78,
			duration = 1.10 + Spread(i, 0.732051) * 0.44,
			pStart = 0.04 + Spread(i, 0.618034) * 0.42,
			size = 26 + Spread(i, 0.524890) * 16,
			phase = i * 2.1,
			side = i % 2 == 0 and 1 or -1,
			spinDir = i % 2 == 0 and 1 or -1,
			secondary = i % 3 == 0,
			altColor = i % 2 == 0,
			manualOnly = i > LEAF_AUTO_COUNT,
			startRot = 0,
		}
	end

	D.flash = NewDragonTex(TILE_FLASH, "OVERLAY", 0, "ADD")
	D.flashRing = NewDragonTex(TILE_RING, "OVERLAY", 1, "ADD")

	ns.SetUpdate(D.root, "GuidingWind: tempest dragon", Update)
	D.root:Hide()
end

local function PaletteFor(biomeKey)
	local ghost = UnitIsGhost and UnitIsGhost("player")
	if not ns.Secret(ghost) and ghost then
		return TEMPEST_PALETTES.ghost
	end
	return TEMPEST_PALETTES[biomeKey] or TEMPEST_PALETTES.neutral
end

local function Start(angle, options)
	HideAll()
	EnsureOverlay()
	D.root:SetFrameStrata(options.preview and "FULLSCREEN_DIALOG" or "LOW")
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

	D.head:SetVertexColor(unpack(palette.body))
	D.headGlow:SetVertexColor(unpack(palette.crest))
	D.wingL:SetVertexColor(unpack(palette.crest))
	D.wingR:SetVertexColor(unpack(palette.crest))
	D.tail:SetVertexColor(unpack(palette.body))
	for _, seg in ipairs(D.body) do
		seg:SetVertexColor(unpack(palette.body))
	end
	for i = 1, WHISKER_SEGMENTS do
		D.whiskerL[i]:SetVertexColor(unpack(palette.crest))
		D.whiskerR[i]:SetVertexColor(unpack(palette.crest))
	end
	for _, ring in ipairs(D.rings) do
		ring.texture:SetVertexColor(unpack(palette.crest))
	end
	for _, bolt in ipairs(D.bolts) do
		for _, line in ipairs(bolt.main) do
			line:SetVertexColor(unpack(palette.bolt))
		end
		for _, line in ipairs(bolt.branch) do
			line:SetVertexColor(unpack(palette.bolt))
		end
		bolt.node:SetVertexColor(unpack(palette.crest))
		bolt.lastTick = -1
	end
	for _, cloud in ipairs(D.clouds) do
		cloud.texture:SetVertexColor(unpack(palette.cloud))
	end
	for _, leaf in ipairs(D.leaves) do
		local tile = (leaf.secondary and biome.secondaryTile) or biome.tile
		leaf.texture:SetTexCoord(unpack(tile))
		leaf.texture:SetBlendMode(biome.blend)
		leaf.texture:SetVertexColor(unpack(leaf.altColor and biome.particleAlt or biome.particle))
		leaf.startRot = math.random() * TWO_PI
	end
	D.flash:SetVertexColor(unpack(palette.crest))
	D.flashRing:SetVertexColor(unpack(palette.bolt))

	D.gust = {
		age = 0,
		angle = normAngle,
		worldBearing = worldBearing,
		biome = biome,
		biomeKey = biomeKey,
		showParticles = db and db.biomeParticles and true or false,
		manual = options.manual and true or false,
		live = options.live and true or false,
		bank = math.random(2) == 1 and -1 or 1,
	}
	D.root:Show()
	Update(D.root, 0)
	if options.manual then
		PlayWindSound()
	end
	return true
end

GuidingWind.RegisterStyle({
	key = "tempestDragon",
	name = L.WIND_STYLE_DRAGON,
	start = Start,
	hide = HideAll,
	state = function()
		return D.gust, D.root and D.root:IsShown()
	end,
})
