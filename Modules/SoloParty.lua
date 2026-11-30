-- Local comic bursts for skill ranks, experience, critical hits, looted coins and large expenses.
local _, ns = ...
local L = ns.L

local SoloParty = ns:NewModule("SoloParty", {
	title = L.SOLO_PARTY_TITLE,
	order = 5.37,
	defaults = { enabled = false, sounds = true, critSound = true, effects = true, criticals = true, bloody = false },
})

local MEDIA = "Interface\\AddOns\\ForeverPlus\\Media\\"
local BURSTS = { MEDIA .. "SoloPartyBurst", MEDIA .. "SoloPartyCloud", MEDIA .. "SoloPartyBalloon" }
local BLOODY_BURST = MEDIA .. "SoloPartyBloody"
local BLOOD_SPLATS = MEDIA .. "SoloPartyBloodSplats"
local MAX_POP_SCALE = 1.10
local SOUNDS = {
	reward = { "UI_MISSION_SUCCESS_CHEERS", "UI_RAID_BOSS_DEFEATED", "UI_SCENARIO_STAGE_END" },
	spent = { "UI_GARRISON_MISSION_COMPLETE_ENCOUNTER_FAIL", "UI_ADVENTURES_ADVENTURE_FAILURE_COMPLETE",
		"UI_GARRISON_MISSION_COMPLETE_MISSION_FAIL_STINGER" },
	crit = { 1240622, 1324858, 1240623, 1324859, 1240624, 1324860 }, -- Original two-handed sword and axe impacts.
}
local TEXT_SIZES = {
	skill = 36,
	loot = 44,
	spent = 37,
	xp = 40,
	crit = 50,
}

local STAR = [[Interface\Cooldown\star4]]
local WATER = MEDIA .. "SoloPartyWater"
local MOTIF_ART = MEDIA .. "SoloPartyMotifs"
local SOFT_MASK = MEDIA .. "SoloPartyEffectMask"
local ROUND_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local SEAL_SIZE, SEAL_GAP = 46, 12
local SMOKE = { atlas = "BonusChest-OrangeSmoke-Wide", file = STAR }
local MIST = { atlas = "UF-DruidCP-Smoke", file = STAR }
local ARCANE = { atlas = "Cast_Channel_Sparkles_01", file = STAR }
local COIN = { file = [[Interface\MoneyFrame\UI-GoldIcon]], blend = "BLEND" }
local MOTES = { file = STAR }
local RIPPLE = { file = WATER, coords = { 0, 0.5, 0, 1 } }
local BUBBLE = { file = WATER, coords = { 0.5, 1, 0, 1 }, blend = "BLEND" }
local LEAF = { file = MOTIF_ART, coords = { 0, 0.5, 0, 0.5 }, blend = "BLEND" }
local FIBERS = { file = MOTIF_ART, coords = { 0.5, 1, 0, 0.5 } }
local STEAM = { file = MOTIF_ART, coords = { 0, 0.5, 0.5, 1 } }
local HEAL = { file = MOTIF_ART, coords = { 0.5, 1, 0.5, 1 } }
local THEMES = {
	skill = { paper = { 0.90, 0.87, 0.80 }, text = { 1, 0.94, 0.78 }, light = { 0.90, 0.78, 0.53 },
		particle = MOTES, lift = 0.33 },
	fishing = { paper = { 0.78, 0.91, 0.96 }, text = { 0.85, 0.98, 1 }, light = { 0.55, 0.83, 0.94 },
		aura = RIPPLE, particle = BUBBLE, lift = 0.65 },
	forge = { paper = { 0.95, 0.78, 0.61 }, text = { 1, 0.85, 0.64 }, light = { 1, 0.49, 0.20 },
		aura = SMOKE, particle = MOTES, lift = 0.62 },
	nature = { paper = { 0.87, 0.90, 0.70 }, text = { 0.91, 0.98, 0.75 }, light = { 0.60, 0.78, 0.34 },
		aura = MIST, particle = LEAF, accent = MOTES, lift = 0.26 },
	alchemy = { paper = { 0.88, 0.91, 0.74 }, text = { 0.94, 1, 0.78 }, light = { 0.65, 0.87, 0.49 },
		aura = MIST, particle = BUBBLE, lift = 0.55 },
	fibers = { paper = { 0.80, 0.90, 0.87 }, text = { 0.84, 0.96, 0.91 }, light = { 0.52, 0.86, 0.80 },
		particle = FIBERS, accent = MOTES, lift = 0.18 },
	cooking = { paper = { 0.95, 0.83, 0.69 }, text = { 1, 0.89, 0.72 }, light = { 0.87, 0.84, 0.78 },
		particle = STEAM, lift = 0.65 },
	firstAid = { paper = { 0.83, 0.91, 0.73 }, text = { 0.89, 1, 0.79 }, light = { 0.59, 0.89, 0.43 },
		particle = HEAL, accent = MOTES, lift = 0.35 },
	arcane = { paper = { 0.89, 0.82, 0.95 }, text = { 0.95, 0.88, 1 }, light = { 0.63, 0.49, 0.92 },
		aura = ARCANE, particle = MOTES, lift = 0.44 },
	loot = { paper = { 1, 0.93, 0.77 }, text = { 1, 0.89, 0.57 }, light = { 1, 0.79, 0.34 },
		particle = COIN, accent = MOTES, lift = 0.40 },
	xp = { paper = { 0.80, 0.85, 0.97 }, text = { 0.86, 0.93, 1 }, light = { 0.45, 0.62, 1 },
		aura = ARCANE, particle = MOTES, accent = MOTES, lift = 0.48 },
	crit = { paper = { 1, 0.83, 0.60 }, text = { 1, 0.87, 0.48 }, light = { 1, 0.52, 0.15 },
		particle = MOTES, lift = 0.66 },
	spent = { paper = { 0.89, 0.72, 0.62 }, text = { 1, 0.82, 0.68 }, light = { 0.80, 0.38, 0.23 },
		aura = SMOKE, particle = MOTES, lift = 0.12 },
}
local function SkillStyle(icon, theme, r, g, b)
	return { icon = icon, theme = theme, color = r and { r, g, b } or THEMES[theme].light }
end

-- FileDataIDs of built-in icons. Chat supplies localized names rather than skill IDs.
local PROFESSION_STYLES = {
	[40] = SkillStyle(136242, "skill", 0.64, 0.90, 0.40), -- Poisons
	[129] = SkillStyle(133671, "firstAid", 0.82, 0.95, 0.66), -- First Aid
	[164] = SkillStyle(136241, "forge", 1, 0.59, 0.36), -- Blacksmithing
	[165] = SkillStyle(136247, "fibers", 0.90, 0.63, 0.38), -- Leatherworking
	[171] = SkillStyle(136240, "alchemy"),
	[182] = SkillStyle(136246, "nature"), -- Herbalism
	[185] = SkillStyle(133971, "cooking", 1, 0.77, 0.42),
	[186] = SkillStyle(136248, "forge", 0.66, 0.82, 0.98), -- Mining
	[197] = SkillStyle(136249, "fibers", 0.68, 0.83, 0.96), -- Tailoring
	[202] = SkillStyle(136243, "forge", 0.53, 0.87, 0.80), -- Engineering
	[333] = SkillStyle(136244, "arcane"), -- Enchanting
	[356] = SkillStyle(136245, "fishing"),
	[393] = SkillStyle(134366, "fibers", 0.92, 0.74, 0.57), -- Skinning
	[755] = SkillStyle(134097, "arcane", 0.50, 0.88, 1), -- Jewelcrafting
	[773] = SkillStyle(237171, "arcane", 1, 0.76, 0.51), -- Inscription
}
local FIST_STYLE = SkillStyle(132938, "skill", 0.94, 0.64, 0.47)
local SKILL_STYLES = {
	[43] = SkillStyle(135274, "skill", 0.74, 0.85, 1), -- Swords
	[44] = SkillStyle(132392, "skill", 1, 0.67, 0.44), -- Axes
	[45] = SkillStyle(135495, "skill", 0.76, 0.89, 0.47), -- Bows
	[46] = SkillStyle(135610, "skill", 0.83, 0.72, 0.56), -- Guns
	[54] = SkillStyle(133476, "skill", 0.91, 0.77, 0.57), -- Maces
	[55] = SkillStyle(135317, "skill", 0.76, 0.78, 1), -- Two-Handed Swords
	[95] = SkillStyle(134950, "skill", 0.54, 0.76, 1), -- Defense
	[136] = SkillStyle(135145, "skill", 0.78, 0.68, 0.92), -- Staves
	[160] = SkillStyle(133040, "skill", 0.94, 0.64, 0.60), -- Two-Handed Maces
	[162] = FIST_STYLE, -- Unarmed and fist weapons in Forever's character pane
	[172] = SkillStyle(132400, "skill", 0.97, 0.61, 0.42), -- Two-Handed Axes
	[173] = SkillStyle(135641, "skill", 0.64, 0.88, 0.78), -- Daggers
	[176] = SkillStyle(135426, "skill", 0.72, 0.80, 0.88), -- Thrown
	[226] = SkillStyle(135530, "skill", 0.83, 0.85, 0.53), -- Crossbows
	[228] = SkillStyle(135464, "skill", 0.78, 0.59, 1), -- Wands
	[229] = SkillStyle(135129, "skill", 0.67, 0.83, 0.96), -- Polearms
	[473] = FIST_STYLE,
	[633] = SkillStyle(134237, "skill", 0.94, 0.79, 0.50), -- Lockpicking
	[762] = SkillStyle(132261, "skill", 0.85, 0.72, 0.48), -- Riding
	[3012] = SkillStyle(133742, "skill", 0.76, 0.78, 0.97), -- Comprehension
	[3014] = SkillStyle(132140, "skill", 0.89, 0.64, 0.49), -- Feral Combat
}
local DEFAULT_SKILL_STYLE = SkillStyle(133743, "skill")
local skillStylesByName = { [L.SOLO_PARTY_PREVIEW_SKILL] = PROFESSION_STYLES[356] }

local function ReadSkillName(info, field)
	if type(info) ~= "table" or ns.Secret(info) or (issecrettable and issecrettable(info)) then
		return
	end
	local name = info[field]
	return type(name) == "string" and not ns.Secret(name) and name ~= "" and name or nil
end

local function CacheSkillStyles(styles, getProfessionInfo)
	local getSkillInfo = C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID
	for id, style in pairs(styles) do
		local alias = getProfessionInfo and ReadSkillName(getProfessionInfo(id), "professionName")
		if alias and not skillStylesByName[alias] then
			skillStylesByName[alias] = style
		end
		local name = getSkillInfo and ReadSkillName(getSkillInfo(id), "name")
		if name then
			skillStylesByName[name] = style
		end
	end
end

local function GetSkillStyle(name)
	if not skillStylesByName[name] then
		-- Retry on a miss: a newly learned skill may not have had a name when we last looked.
		CacheSkillStyles(PROFESSION_STYLES, C_TradeSkillUI and C_TradeSkillUI.GetProfessionInfoBySkillLineID)
		CacheSkillStyles(SKILL_STYLES)
	end
	return skillStylesByName[name] or DEFAULT_SKILL_STYLE
end

local POSITIONS = { { 0.21, 0.66 }, { 0.79, 0.37 }, { 0.50, 0.67 }, { 0.21, 0.37 }, { 0.79, 0.66 }, { 0.50, 0.38 } }
local POP, HOLD, END = 0.22, 1.35, 1.78
-- Start on either side at different heights, then drift away from the lettering.
-- Each path gives x, y, outward drift, delay in seconds and size relative to the card.
local PARTICLE_PATHS = {
	{ -0.33, -0.24, -0.12, 0.00, 0.18 },
	{  0.25,  0.14,  0.09, 0.09, 0.15 },
	{  0.34, -0.30,  0.13, 0.18, 0.18 },
	{ -0.28,  0.20, -0.11, 0.28, 0.12 },
	{ -0.36, -0.04, -0.12, 0.38, 0.13 },
	{  0.30, -0.10,  0.12, 0.49, 0.11 },
}
local root, cards, nextSlot = nil, {}, 0
local bloodFrame, bloodSplats
local burstVariants, soundVariants = {}, { reward = {}, spent = {}, crit = {} }
local balance, lootTimer, previewTimer
local lastXP
local lootAmounts, lootTotal = {}, 0

local function DrawVariant(variants, count)
	local remaining = variants.remaining
	local first = 1
	if not remaining then
		for index = 1, count do
			variants[index] = index
		end
		remaining = count
	elseif remaining == 0 then
		remaining = count
		first = 2 -- The last draw of the previous round is at index 1.
	end
	local index = math.random(first, remaining)
	local variant = variants[index]
	variants[index], variants[remaining] = variants[remaining], variant
	variants.remaining = remaining - 1
	return variant
end

local function PlayBurstSound(kind)
	if not SoloParty.db.sounds or (kind == "crit" and not SoloParty.db.critSound) then
		return
	end
	local group = (kind == "crit" or kind == "spent") and kind or "reward"
	local pool = SOUNDS[group]
	local index = DrawVariant(soundVariants[group], #pool)
	if group == "crit" then
		local fileID = pool[index]
		if not PlaySoundFile(MEDIA .. "LocalCrit\\" .. fileID .. ".mp3", "SFX") then
			PlaySoundFile(fileID, "SFX")
		end
		return
	end
	local kit = SOUNDKIT[pool[index]]
	if kit then
		PlaySound(kit, "SFX")
	end
end

local function SetEffectArt(texture, art)
	if art.atlas and C_Texture.GetAtlasInfo(art.atlas) then
		texture:SetAtlas(art.atlas)
	else
		texture:SetTexture(art.file)
		if art.coords then
			texture:SetTexCoord(unpack(art.coords))
		else
			texture:SetTexCoord(0, 1, 0, 1)
		end
	end
	texture:SetBlendMode(art.blend or "ADD")
end

local function AnimateEffects(card, age)
	local theme = card.effects
	if not theme then
		return
	end
	local progress = age / END
	local pulse = math.sin(math.pi * progress)
	if theme.aura then
		card.aura:SetSize(card.height * (0.55 + 0.61 * progress), card.height * (0.38 + 0.28 * progress))
		card.aura:SetAlpha(0.42 * pulse)
	end
	for i, path in ipairs(PARTICLE_PATHS) do
		local phase = math.max(0, (age - path[4]) / (END - path[4]))
		local arc = math.sin(math.pi * phase)
		local x = path[1] + path[3] * (phase + 0.30 * math.sin(phase * 2 * math.pi))
		local y = path[2] + phase * theme.lift + path[3] * arc
		local particle = card.particles[i]
		particle:SetPoint("CENTER", card.art, "CENTER", x * card.width, y * card.height)
		particle:SetAlpha(pulse * arc * 0.9)
	end
end

local function SetEffects(card, theme)
	card.effects = theme
	card.aura:SetShown(theme ~= nil and theme.aura ~= nil)
	for _, particle in ipairs(card.particles) do
		particle:SetShown(theme ~= nil)
	end
	if not theme then
		return
	end
	if theme.aura then
		SetEffectArt(card.aura, theme.aura)
		card.aura:SetVertexColor(unpack(theme.light))
	end
	for i, particle in ipairs(card.particles) do
		SetEffectArt(particle, i % 3 == 0 and theme.accent or theme.particle)
		particle:SetVertexColor(unpack(theme.light))
		local size = PARTICLE_PATHS[i][5] * card.height
		particle:SetSize(size, size)
	end
	AnimateEffects(card, 0)
end

local function HideBlood()
	if bloodFrame then
		bloodFrame:Hide()
	end
end

local function RootSize()
	local w, h = root:GetSize()
	return ns.Number(w, 1200), ns.Number(h, 800)
end

local function CharacterZone(w, h)
	-- The world model has no screen anchor available to the overlay. Use the usual third-person view.
	return w * 0.50, h * 0.45, math.min(w, h) * 0.12
end

local function BloodyCardY(x, y, w, h, halfWidth, halfHeight)
	local centerX, centerY, radius = CharacterZone(w, h)
	local dx = math.max(0, math.abs(x - centerX) - halfWidth)
	local dy = math.max(0, math.abs(y - centerY) - halfHeight)
	if dx * dx + dy * dy < radius * radius then
		local clearance = math.sqrt(radius * radius - dx * dx) + halfHeight
		return centerY + (y < centerY and -clearance or clearance)
	end
	return y
end

local function SplashBlood(w, h)
	if not bloodFrame then
		bloodFrame = CreateFrame("Frame", nil, root)
		bloodFrame:SetAllPoints(root)
		bloodFrame:EnableMouse(false)
		bloodSplats = {}
		local firstVariant = math.random(0, 3)
		for i = 1, 8 do
			local texture = bloodFrame:CreateTexture(nil, "ARTWORK")
			texture:SetTexture(BLOOD_SPLATS)
			bloodSplats[i] = { texture = texture, variant = (firstVariant + i - 1) % 4 }
		end
	end
	local scale = math.min(w / 1200, h / 800)
	local centerX, centerY, radius = CharacterZone(w, h)
	for i, splat in ipairs(bloodSplats) do
		splat.variant = splat.variant % 4 + 1
		local column, row = (splat.variant - 1) % 2, math.floor((splat.variant - 1) / 2)
		splat.texture:SetTexCoord(column * 0.5, (column + 1) * 0.5, row * 0.5, (row + 1) * 0.5)
		-- Advance the horizontal offset on every hit so consecutive impacts move.
		splat.jitter = (splat.jitter and splat.jitter + math.random(25, 70) or math.random(0, 99)) % 100
		local x, y, size
		if i == 3 then
			-- Keep a small splash near the character on every hit.
			x = centerX + radius * (splat.jitter * 0.012 - 0.60)
			y = centerY + radius * (math.random() - 0.50)
			size = math.random(35, 60) * scale
		else
			x = ((i - 1) % 4 + 0.20 + splat.jitter * 0.006) * w / 4
			y = (math.floor((i - 1) / 4) + 0.20 + math.random() * 0.60) * h / 2
			size = math.random(90, 190) * scale
			local dx, dy = x - centerX, y - centerY
			local reach = radius + size / math.sqrt(2) -- Includes the corners after rotation.
			if dx * dx + dy * dy < reach * reach then
				size = 60 * scale
			end
		end
		splat.texture:SetSize(size, size)
		splat.texture:SetPoint("CENTER", bloodFrame, "BOTTOMLEFT", x, y)
		splat.texture:SetRotation(math.random() * math.pi * 2)
		splat.texture:SetAlpha(0)
		splat.opacity = math.random(65, 90) / 100
		splat.age = -(i - 1) * 0.025
	end
	bloodFrame:Show()
end

local function UpdateBlood(delta)
	if not bloodFrame or not bloodFrame:IsShown() then
		return false
	end
	local visible = false
	for _, splat in ipairs(bloodSplats) do
		splat.age = splat.age + delta
		local t = math.max(0, splat.age)
		local alpha = math.min(1, t / 0.09) * math.max(0, 1 - (t - 0.65) / (END - 0.65))
		splat.texture:SetAlpha(splat.opacity * alpha)
		visible = visible or splat.age < END
	end
	if not visible then
		HideBlood()
	end
	return visible
end

local function Update(_, delta)
	local visible = UpdateBlood(delta)
	for _, card in pairs(cards) do
		if card.art:IsShown() then
			card.age = card.age + delta
			local t = card.age
			if t >= END then
				card.art:Hide()
			else
				visible = true
				if t < POP then
					local progress = t / POP - 1
					local pop = 1 + progress * progress * (2.9 * progress + 1.9)
					card.art:SetScale(card.fit * (0.34 + 0.66 * pop))
					card.art:SetAlpha(math.min(1, t * 26))
				else
					local fade = math.max(0, (t - HOLD) / (END - HOLD))
					card.art:SetScale(card.fit * (1 - 0.13 * fade))
					card.art:SetAlpha(1 - fade)
				end
				AnimateEffects(card, t)
			end
		end
	end
	if not visible then
		root:Hide()
	end
end

local function SetCardFont(text, baseSize, displaySize)
	local face = ns.GetFontFace()
	if text.fpFontFace ~= face or text.fpFontSize ~= baseSize then
		if text:SetFont(face, baseSize, "") == false then
			text:SetFont(GameFontNormal:GetFont(), baseSize, "")
		end
		text.fpFontFace, text.fpFontSize = face, baseSize
		text.fpTextHeight = baseSize
	end
	local height = displaySize or baseSize
	if text.SetTextHeight and text.fpTextHeight ~= height then
		text:SetTextHeight(height)
		text.fpTextHeight = height
	end
end

local function CreateCard()
	local anchor = CreateFrame("Frame", nil, root)
	anchor:SetSize(1, 1)
	local art = CreateFrame("Frame", nil, anchor)
	art:SetPoint("CENTER")
	art:EnableMouse(false)
	local burst = art:CreateTexture(nil, "BACKGROUND")
	burst:SetAllPoints()
	local aura = art:CreateTexture(nil, "ARTWORK")
	aura:SetPoint("CENTER", art, "CENTER", 0, -8)
	local auraMask = art:CreateMaskTexture()
	auraMask:SetTexture(SOFT_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	auraMask:SetAllPoints(aura)
	aura:AddMaskTexture(auraMask)
	local particles = {}
	for i = 1, #PARTICLE_PATHS do
		particles[i] = art:CreateTexture(nil, "ARTWORK", nil, 1)
	end
	local label = art:CreateFontString(nil, "OVERLAY")
	local value = art:CreateFontString(nil, "OVERLAY")
	-- Secret values (critical damage) taint a FontString's width queries persistently; keep them off card.value.
	local secretValue = art:CreateFontString(nil, "OVERLAY")
	label:SetShadowOffset(1, -1)
	label:SetShadowColor(0.05, 0.03, 0.02, 0.85)
	value:SetShadowOffset(2, -2)
	secretValue:SetShadowOffset(2, -2)
	return { anchor = anchor, art = art, burst = burst, aura = aura, particles = particles,
		label = label, value = value, secretValue = secretValue }
end

local function SetSkillSeal(card, style, textWidth)
	if not style then
		if card.seal then
			card.seal:Hide()
			card.sealRim:Hide()
		end
		return 0
	end
	if not card.seal then
		local rim = card.art:CreateTexture(nil, "ARTWORK", nil, 2)
		rim:SetTexture(ROUND_MASK)
		rim:SetSize(SEAL_SIZE, SEAL_SIZE)
		local icon = card.art:CreateTexture(nil, "ARTWORK", nil, 3)
		icon:SetSize(SEAL_SIZE - 6, SEAL_SIZE - 6)
		icon:SetPoint("CENTER", rim)
		icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		local mask = card.art:CreateMaskTexture()
		mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetAllPoints(icon)
		icon:AddMaskTexture(mask)
		card.seal, card.sealRim = icon, rim
	end
	card.sealRim:SetPoint("CENTER", card.art, "CENTER", -(textWidth + SEAL_GAP) / 2, 1)
	card.sealRim:SetVertexColor(unpack(style.color))
	card.sealRim:Show()
	card.seal:SetTexture(style.icon)
	card.seal:Show()
	return (SEAL_SIZE + SEAL_GAP) / 2
end

local function ShowBurst(kind, label, value, skillStyle, bloodyPreview)
	if not root then
		root = CreateFrame("Frame", nil, UIParent)
		root:SetAllPoints()
		root:SetFrameStrata("TOOLTIP")
		root:EnableMouse(false)
		ns.SetUpdate(root, "SoloParty: comic bursts", Update)
		nextSlot = math.random(#POSITIONS) - 1
	end
	nextSlot = nextSlot % #POSITIONS + 1
	local card = cards[nextSlot] or CreateCard()
	cards[nextSlot] = card
	local theme = THEMES[skillStyle and skillStyle.theme or kind]
	local baseSize = TEXT_SIZES[kind]
	local size = baseSize + math.random(-3, 3)
	card.bloody = kind == "crit" and (bloodyPreview or SoloParty.db.bloody)
	card.burst:SetTexture(card.bloody and BLOODY_BURST or BURSTS[DrawVariant(burstVariants, #BURSTS)])
	local secret = kind == "crit" or ns.Secret(value)
	local valueText = secret and card.secretValue or card.value
	card.value:SetShown(not secret)
	card.secretValue:SetShown(secret)
	SetCardFont(card.label, 18)
	SetCardFont(valueText, baseSize, size)
	card.label:SetText(label)
	valueText:SetText(value)
	valueText:SetTextColor(unpack(theme.text))
	valueText:SetShadowColor(0.05, 0.03, 0.02, 0.90)
	card.burst:SetDesaturated(skillStyle ~= nil)
	if skillStyle then
		local r, g, b = unpack(skillStyle.color)
		card.burst:SetVertexColor(0.46 + 0.54 * r, 0.46 + 0.54 * g, 0.46 + 0.54 * b)
		card.label:SetTextColor(0.55 + 0.45 * r, 0.55 + 0.45 * g, 0.55 + 0.45 * b)
	else
		card.label:SetTextColor(0.94, 0.87, 0.72)
		if card.bloody then
			card.burst:SetVertexColor(1, 1, 1)
		else
			card.burst:SetVertexColor(unpack(theme.paper))
		end
	end
	-- Critical damage is secret. Its text and text width must stay out of layout calculations.
	local textWidth = secret and 220
		or math.max(ns.Number(card.label:GetStringWidth(), 220), ns.Number(card.value:GetStringWidth(), 220))
	local textX = SetSkillSeal(card, skillStyle, textWidth)
	card.label:SetPoint("CENTER", card.art, "CENTER", textX, size * 0.43)
	valueText:SetPoint("CENTER", card.art, "CENTER", textX, -size * 0.24)
	local width, height = math.max(225, textWidth * 1.50 + 30), 55 + size * 1.45
	if skillStyle then
		-- Reserve the seal and its gap as part of the lettering area, clear of the jagged frame.
		width = math.max(width, (textWidth + SEAL_SIZE + SEAL_GAP) * 1.40 + 31)
	end
	card.width, card.height = width, height
	card.art:SetSize(width, height)
	SetEffects(card, SoloParty.db.effects and theme or nil)
	local w, h = RootSize()
	card.fit = math.min(1, w * 0.24 / width, h * 0.21 / height)
	local point = POSITIONS[nextSlot]
	local x = (point[1] + math.random(-15, 15) / 1000) * w
	local y = (point[2] + math.random(-25, 25) / 1000) * h
	if card.bloody then
		local maxScale = card.fit * MAX_POP_SCALE
		y = BloodyCardY(x, y, w, h, width * maxScale / 2, height * maxScale / 2)
	end
	card.anchor:SetPoint("CENTER", root, "BOTTOMLEFT", x, y)
	card.age = 0
	card.art:SetScale(card.fit * 0.34)
	card.art:SetAlpha(0)
	card.art:Show()
	root:Show()
	if card.bloody then
		SplashBlood(w, h)
	end
	PlayBurstSound(kind)
end

local function ShowMoney(kind, amount)
	local label = kind == "loot" and L.SOLO_PARTY_LOOT or L.SOLO_PARTY_SPENT
	local sign = kind == "loot" and "+" or "−"
	ShowBurst(kind, label, sign .. GetMoneyString(amount, true))
end

local function ResetBaselines()
	balance = SoloParty.db.enabled and ns.Number(GetMoney()) or nil
	lastXP = SoloParty.db.enabled and { ns.Number(UnitXP("player")), ns.Number(UnitXPMax("player")) } or nil
	if lootTimer then
		lootTimer:Cancel()
		lootTimer = nil
	end
	wipe(lootAmounts)
	lootTotal = 0
end

function SoloParty:PLAYER_MONEY()
	local previous = balance
	balance = ns.Number(GetMoney())
	if previous and balance and balance < previous and (previous - balance) * 10 >= previous then
		ShowMoney("spent", previous - balance)
	end
end

local function FlushLoot()
	lootTimer = nil
	local current = ns.Number(GetMoney())
	if current then
		local previous = math.max(0, current - lootTotal)
		for _, amount in ipairs(lootAmounts) do
			if amount * 10 >= previous then
				ShowMoney("loot", amount)
			end
			previous = previous + amount
		end
	end
	wipe(lootAmounts)
	lootTotal = 0
end

function SoloParty:CHAT_MSG_MONEY(_, message)
	local amount = ns.ParseLootMoney(message)
	if amount then
		lootAmounts[#lootAmounts + 1] = amount
		lootTotal = lootTotal + amount
		-- Give both the chat messages and the associated balance updates time to arrive.
		lootTimer = lootTimer or ns.NewTimer("SoloParty: settle loot", 0.1, FlushLoot)
	end
end

-- Experience by the change of the experience points, whatever the source (kills, quests, discoveries).
-- Like money, it must reach 10% of what the level needed before the change.
function SoloParty:PLAYER_XP_UPDATE()
	local previous = lastXP
	local current, maximum = ns.Number(UnitXP("player")), ns.Number(UnitXPMax("player"))
	lastXP = { current, maximum }
	if previous and previous[1] and previous[2] and current then
		local gained = current - previous[1]
		if gained < 0 then
			gained = previous[2] - previous[1] + current -- a level up
		end
		if gained > 0 and gained * 10 >= previous[2] then
			ShowBurst("xp", L.SOLO_PARTY_XP, L.SOLO_PARTY_XP_VALUE:format(gained))
		end
	end
end

function SoloParty:CHAT_MSG_SKILL(_, message)
	local name, rank = ns.ParseSkillRankMessage(message)
	if name then
		ShowBurst("skill", name, L.SOLO_PARTY_RANK:format(rank), GetSkillStyle(name))
	end
end

function SoloParty:UNIT_COMBAT(_, unit, event, flagText, amount)
	if ns.Secret(unit) or ns.Secret(event) or ns.Secret(flagText)
		or unit ~= "target" or event ~= "WOUND" or flagText ~= "CRITICAL" then
		return
	end
	-- The client always hands out critical damage as a protected value: it can be shown, never compared.
	if type(amount) ~= "number" or (not ns.Secret(amount) and amount <= 0) then
		return
	end
	local hostile = UnitCanAttack("player", "target")
	if ns.Secret(hostile) or not hostile
		or not ns:GetModule("CombatText").TargetInvolved() then
		return
	end
	local ok, text = pcall(string.format, "%d", amount)
	if ok then
		ShowBurst("crit", L.SOLO_PARTY_CRIT, text)
	end
end

function SoloParty:OnOptionChanged(key)
	if key == "sounds" or key == "critSound" then
		return
	end
	if key == "bloody" then
		if not self.db.bloody then
			HideBlood()
			for _, card in pairs(cards) do
				if card.bloody and card.art:IsShown() then
					card.bloody = false
					card.burst:SetTexture(BURSTS[DrawVariant(burstVariants, #BURSTS)])
					card.burst:SetVertexColor(unpack(THEMES.crit.paper))
				end
			end
		end
		return
	end
	if key == "criticals" then
		self:ToggleEvent("UNIT_COMBAT", self.db.enabled and self.db.criticals, self.UNIT_COMBAT)
		return
	end
	if key == "effects" then
		if not self.db.effects then
			for _, card in pairs(cards) do
				SetEffects(card)
			end
		end
		return
	end
	local enabled = self.db.enabled
	ResetBaselines()
	self:ToggleEvent("PLAYER_ENTERING_WORLD", enabled, ResetBaselines)
	self:ToggleEvent("PLAYER_MONEY", enabled, self.PLAYER_MONEY)
	self:ToggleEvent("PLAYER_XP_UPDATE", enabled, self.PLAYER_XP_UPDATE)
	self:ToggleEvent("CHAT_MSG_MONEY", enabled, self.CHAT_MSG_MONEY)
	self:ToggleEvent("CHAT_MSG_SKILL", enabled, self.CHAT_MSG_SKILL)
	self:ToggleEvent("UNIT_COMBAT", enabled and self.db.criticals, self.UNIT_COMBAT)
	if not enabled then
		HideBlood()
		if previewTimer then
			previewTimer:Cancel()
			previewTimer = nil
		end
		if root then
			for _, card in pairs(cards) do
				card.art:Hide()
			end
			root:Hide()
		end
	end
end

function SoloParty:OnLogin()
	self:OnOptionChanged()
end

local PREVIEW_STEPS = {
	function() ShowBurst("skill", L.SOLO_PARTY_PREVIEW_SKILL, L.SOLO_PARTY_RANK:format(75), PROFESSION_STYLES[356]) end,
	function() ShowMoney("loot", 12500) end,
	function() ShowMoney("spent", 3500) end,
	function() ShowBurst("xp", L.SOLO_PARTY_XP, L.SOLO_PARTY_XP_VALUE:format(450)) end,
	function() ShowBurst("crit", L.SOLO_PARTY_CRIT, "1234") end,
}

local function Preview()
	if previewTimer then
		previewTimer:Cancel()
	end
	local step = 1
	local function Advance()
		PREVIEW_STEPS[step]()
		step = step + 1
		previewTimer = PREVIEW_STEPS[step] and ns.NewTimer("SoloParty: next preview", 2.4, Advance) or nil
	end
	Advance()
end

local function PreviewBloody()
	if previewTimer then
		previewTimer:Cancel()
		previewTimer = nil
	end
	ShowBurst("crit", L.SOLO_PARTY_CRIT, "1234", nil, true)
end
-- Also the test button of the Bloody entry in the portrait mode window.
SoloParty.PreviewBloody = ns.Measured("SoloParty: test Bloody critical", PreviewBloody)

SoloParty.options = {
	{ key = "enabled", type = "toggle", name = L.SOLO_PARTY_ENABLED, desc = L.SOLO_PARTY_DESC, new = true },
	{ key = "sounds", type = "toggle", name = L.SOLO_PARTY_SOUNDS, desc = L.SOLO_PARTY_SOUNDS_DESC, new = true },
	{ key = "critSound", type = "toggle", name = L.SOLO_PARTY_CRIT_SOUND, desc = L.SOLO_PARTY_CRIT_SOUND_DESC, parent = "sounds" },
	{ key = "effects", type = "toggle", name = L.SOLO_PARTY_EFFECTS, desc = L.SOLO_PARTY_EFFECTS_DESC, new = true },
	{ key = "criticals", type = "toggle", name = L.SOLO_PARTY_CRITICALS, desc = L.SOLO_PARTY_CRITICALS_DESC, parent = "enabled", new = true },
	{ key = "bloody", type = "toggle", name = L.SOLO_PARTY_BLOODY, desc = L.SOLO_PARTY_BLOODY_DESC, parent = "criticals", new = true },
	{ type = "button", id = "bloodyPreview", name = L.SOLO_PARTY_BLOODY_PREVIEW, text = L.SOLO_PARTY_BLOODY_PREVIEW_BUTTON,
		desc = L.SOLO_PARTY_BLOODY_PREVIEW_DESC, func = SoloParty.PreviewBloody },
	{ type = "button", name = L.SOLO_PARTY_PREVIEW, text = L.SOLO_PARTY_PREVIEW_BUTTON, func = Preview },
}
