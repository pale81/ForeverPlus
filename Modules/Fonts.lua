-- Fonts: global font face and size plus face/size per group of UI fonts.
-- Works on Blizzard's font objects, so every text that uses them follows.
local _, ns = ...
local L = ns.L

local GROUPS = { "small", "normal", "large", "number", "tooltip", "quest", "chat" }
-- Chat window sizes stay with Blizzard's own chat setting.
local NO_SIZE = { chat = true }

local defaults = { face = "", size = 100 }
for _, group in ipairs(GROUPS) do
	defaults["face_" .. group] = ""
	if not NO_SIZE[group] then
		defaults["size_" .. group] = 100
	end
end

local Fonts = ns:NewModule("Fonts", {
	title = L.FONTS_TITLE,
	order = 9.5,
	defaults = defaults,
})

local FACES = {
	{ "Fonts\\FRIZQT__.TTF", "Friz Quadrata" },
	{ "Fonts\\ARIALN.TTF", "Arial Narrow" },
	{ "Fonts\\skurri.ttf", "Skurri" },
	{ "Fonts\\MORPHEUS.TTF", "Morpheus" },
}

local originals = {} -- font object name -> { font, face, size, group }
local fontsChanged = false

local function GroupOf(name, size)
	if name:find("Tooltip") then
		return "tooltip"
	elseif name:find("^Chat") then
		return "chat"
	elseif name:find("Number") then
		return "number"
	elseif name:find("^Quest") then
		return "quest"
	elseif size < 11 then
		return "small"
	elseif size < 15 then
		return "normal"
	end
	return "large"
end

-- Blizzard's text size setting (TextSizeManager, CVar userFontScale) sets the height of every font that can be
-- scaled by the user, once after VARIABLES_LOADED and on every change, and so overwrote our sizes ("bigger, then
-- small again"). For those fonts the base height comes from Blizzard, its scale is multiplied in, and after each of
-- its updates our sizes are set again.
local function BlizzardScale(name)
	local manager = TextSizeManager
	local fonts = manager and manager.GetFonts and manager:GetFonts()
	local data = fonts and fonts[name]
	local baseHeight = data and ns.Number(data.baseHeight, 0) or 0
	if baseHeight <= 0 then
		return 1, nil
	end
	local ok, scale = pcall(manager.GetScale, manager)
	scale = ok and ns.Number(scale, 1) or 1
	return scale > 0 and scale or 1, baseHeight
end

Fonts.BlizzardScale = BlizzardScale

-- Remembers face and size of font objects the first time they are seen.
local function Collect()
	local added
	for _, name in ipairs(GetFonts()) do
		-- The fonts of the name plates stay as the game made them: set again with one file they lose the glyphs of
		-- other alphabets (Korean, Chinese, Russian names turned into boxes).
		if not originals[name] and not name:find("NamePlate", 1, true) then
			local font = _G[name]
			if type(font) == "table" and font.GetFont and not font:IsForbidden() then
				local face, size = font:GetFont()
				local _, baseHeight = BlizzardScale(name)
				size = baseHeight or size
				if face and size and size > 0 then
					local data = ns.FontFamilies
					local family = data and (data.families[name] and name or data.inherits[name])
					local entry = { name = name, font = font, face = face, size = size, group = GroupOf(name, size),
						members = family and data.families[family] or nil }
					originals[name] = entry
					added = added or {}
					added[#added + 1] = entry
				end
			end
		end
	end
	return added
end

local function IsDefault()
	for key, value in pairs(defaults) do
		if Fonts.db[key] ~= value then
			return false
		end
	end
	return true
end

local function FaceFor(group, originalFace)
	local db = Fonts.db
	local face = db["face_" .. group]
	if face == "" then
		face = db.face
	end
	return face ~= "" and face or originalFace
end

-- A font object of the game is a family: one file per alphabet. Font:SetFont leaves one file and the letters of
-- the other alphabets turn into boxes (Korean, Chinese, Russian names). So a new family is made (CreateFontFamily):
-- the chosen face for the roman alphabet, the game's files for the others, all heights scaled alike
-- (Data/FontFamilies.lua, tools/build_fonts.py). Colour, shadow, alignment and spacing of the object stay.
local familyCount = 0

local function FamilyFor(members, face, size, baseSize, flags)
	if not (members and CreateFontFamily) then
		return nil
	end
	local list = {}
	for alphabet, member in pairs(members) do
		list[#list + 1] = {
			alphabet = alphabet,
			file = alphabet == "roman" and face or member[1],
			height = floor(member[2] * size / baseSize * 2 + 0.5) / 2,
			flags = flags or "",
		}
	end
	familyCount = familyCount + 1
	local ok, family = pcall(CreateFontFamily, "ForeverPlusFontFamily" .. familyCount, list)
	return ok and family or nil
end

local function SetFamily(font, family)
	local r, g, b, a = font:GetTextColor()
	local shadowX, shadowY = font:GetShadowOffset()
	local sr, sg, sb, sa = font:GetShadowColor()
	local justifyH, justifyV = font:GetJustifyH(), font:GetJustifyV()
	local spacing = font:GetSpacing()
	font:SetFontObject(family)
	font:SetTextColor(r, g, b, a)
	font:SetShadowOffset(shadowX, shadowY)
	font:SetShadowColor(sr, sg, sb, sa)
	font:SetJustifyH(justifyH)
	font:SetJustifyV(justifyV)
	font:SetSpacing(spacing)
end

local function Apply(entry)
	local db = Fonts.db
	local scale = db.size / 100 * (db["size_" .. entry.group] or 100) / 100 * BlizzardScale(entry.name)
	local size = floor(entry.size * scale * 2 + 0.5) / 2
	local face = FaceFor(entry.group, entry.face)
	local currentFace, currentSize, flags = entry.font:GetFont()
	-- Heights come back as fractions (12.99…): compared with a margin, so unchanged objects are left alone.
	if face == currentFace and math.abs(size - ns.Number(currentSize, 0)) < 0.05 then
		return
	end
	local family = FamilyFor(entry.members, face, size, entry.size, flags)
	if family and pcall(SetFamily, entry.font, family) then
		return
	end
	-- Flags stay untouched (outline from the appearance module).
	-- Font:SetFont has no documented result; an unusable file (e.g. a removed
	-- SharedMedia font) raises an error, then the original face stays.
	if not pcall(entry.font.SetFont, entry.font, face, size, flags or "") then
		entry.font:SetFont(entry.face, size, flags or "")
	end
end

local function ApplyChatWindows()
	local original = originals.ChatFontNormal
	if not original then
		return
	end
	local face = FaceFor("chat", original.face)
	for _, name in ipairs(CHAT_FRAMES) do
		local frame = _G[name]
		local currentFace, size, flags = frame:GetFont()
		if currentFace and currentFace ~= face then
			pcall(frame.SetFont, frame, face, size, flags or "")
		end
	end
end

-- Face for ForeverPlus' own texts.
function ns.GetFontFace()
	local face = Fonts.db and Fonts.db.face
	return face and face ~= "" and face or STANDARD_TEXT_FONT
end

-- A font object for own texts that can hold names of every alphabet: the chosen face for roman letters, the game's
-- files for Korean, Chinese and Russian (members of the game's standard font). nil when the client cannot make one.
local ownFamilies = {}

function ns.FontObject(size, flags)
	local face = ns.GetFontFace()
	local key = ("%s|%s|%s"):format(tostring(face), tostring(size), tostring(flags or ""))
	if ownFamilies[key] == nil then
		local members = ns.FontFamilies and ns.FontFamilies.families.SystemFont_Shadow_Med1
		local base = members and members.roman and members.roman[2]
		ownFamilies[key] = base and FamilyFor(members, face, size, base, flags) or false
	end
	return ownFamilies[key] or nil
end

-- A copy of one of the game's font objects without outline, at its current height, with the files of every
-- alphabet (dark text on parchment: the outline of the appearance option makes it black blobs). The game's object
-- itself when no copy can be made.
local plainFonts = {}

function ns.PlainFont(name)
	local font = _G[name]
	if not (font and font.GetFont) then
		return nil
	end
	local _, size = font:GetFont()
	size = ns.Number(size, 0)
	local key = ("%s|%.1f"):format(name, size)
	if plainFonts[key] == nil then
		local members = ns.FontFamilies and ns.FontFamilies.families[name]
		local roman = members and members.roman
		plainFonts[key] = roman and size > 0 and FamilyFor(members, roman[1], size, roman[2], "") or false
	end
	return plainFonts[key] or font
end

function Fonts:ApplyAll()
	Collect()
	if IsDefault() and not fontsChanged then
		return
	end
	fontsChanged = true
	for _, entry in pairs(originals) do
		Apply(entry)
	end
	ApplyChatWindows()
	-- Own texts of other modules follow the global face.
	for _, module in ipairs(ns.modules) do
		if module ~= self and module.UpdateFont then
			module:UpdateFont()
		end
	end
end

-- /fp schrift: which font object and which group of the options the texts under the mouse (and of an open
-- tooltip) use, to see which slider changes them.
function Fonts.InspectLines(frames)
	local lines = {}
	for _, frame in ipairs(frames) do
		local ok, regions = pcall(function()
			return { frame:GetRegions() }
		end)
		for _, region in ipairs(ok and regions or {}) do
			pcall(function()
				if region:GetObjectType() ~= "FontString" or not region:IsVisible() then
					return
				end
				local text = region:GetText()
				if not text or ns.Secret(text) or text == "" then
					return
				end
				local object = region:GetFontObject()
				local name = object and object:GetName()
				local entry = name and originals[name]
				local _, size = region:GetFont()
				lines[#lines + 1] = L.FONTS_INSPECT_LINE:format(text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):sub(1, 30),
					name or L.FONTS_INSPECT_OWN, entry and L["FONTS_GROUP_" .. entry.group] or "-", ns.Number(size, 0))
			end)
		end
	end
	return lines
end

function Fonts.Inspect()
	local frames = {}
	for _, focus in ipairs(GetMouseFoci() or {}) do
		frames[#frames + 1] = focus
		if focus.GetParent and focus:GetParent() then
			frames[#frames + 1] = focus:GetParent()
		end
	end
	if GameTooltip:IsShown() then
		frames[#frames + 1] = GameTooltip
	end
	local lines = Fonts.InspectLines(frames)
	if #lines == 0 then
		lines[1] = L.FONTS_INSPECT_NONE
	end
	Fonts.SaveInspect(lines)
	ns.ShowTrace(L.FONTS_INSPECT_HEADER, lines)
end

-- Keeps the last results with the slider values in the saved variables, to read them after /reload.
local INSPECT_KEEP = 10
function Fonts.SaveInspect(lines)
	local settings = {}
	for _, key in ipairs({ "face", "size" }) do
		settings[#settings + 1] = key .. "=" .. tostring(Fonts.db[key])
	end
	for _, group in ipairs(GROUPS) do
		settings[#settings + 1] = group .. "=" .. tostring(Fonts.db["face_" .. group]) .. "/" .. tostring(Fonts.db["size_" .. group])
	end
	local saved = type(ns.db.fontInspect) == "table" and ns.db.fontInspect or {}
	local entry = { date("%Y-%m-%d %H:%M:%S"), table.concat(settings, " ") }
	for _, line in ipairs(lines) do
		entry[#entry + 1] = line
	end
	table.insert(saved, entry)
	while #saved > INSPECT_KEEP do
		table.remove(saved, 1)
	end
	ns.db.fontInspect = saved
end

-- Sliders fire on every step; apply once the value settles.
local applyPending
function Fonts:QueueApply()
	if applyPending then
		return
	end
	applyPending = true
	ns.After("Fonts: QueueApply (timer)", 0.2, function()
		applyPending = false
		self:ApplyAll()
	end)
end

function Fonts:OnInitialize()
	self:ApplyAll()
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("TextSizeManager.OnTextScaleUpdated", ns.Measured("Fonts: after text size", function()
			if fontsChanged then
				for _, entry in pairs(originals) do
					Apply(entry)
				end
			end
		end), self)
	end
	-- Load on demand addons bring new font objects.
	self:RegisterEvent("ADDON_LOADED", function()
		local added = Collect()
		if added and fontsChanged then
			for _, entry in ipairs(added) do
				Apply(entry)
			end
		end
	end)
end

function Fonts:OnLogin()
	if fontsChanged then
		ApplyChatWindows()
	end
	local onNewWindow = ns.Measured("Fonts: new chat window", function()
		if fontsChanged then
			ApplyChatWindows()
		end
	end)
	hooksecurefunc("FCF_OpenTemporaryWindow", onNewWindow)
	hooksecurefunc("FCF_OpenNewWindow", onNewWindow)
end

function Fonts:OnOptionChanged()
	self:QueueApply()
end

---------------------------------------------------------------------------
-- Options
---------------------------------------------------------------------------
local function FaceValues(firstLabel)
	return function()
		local values = { { "", firstLabel } }
		local known = {}
		for _, entry in ipairs(FACES) do
			values[#values + 1] = entry
			known[entry[1]:lower()] = true
		end
		-- Fonts registered by shared media libraries of other addons.
		local media = LibStub and LibStub("LibSharedMedia-3.0", true)
		if media then
			local extra = {}
			for name, path in pairs(media:HashTable("font")) do
				if not known[path:lower()] then
					extra[#extra + 1] = { path, name }
				end
			end
			table.sort(extra, function(a, b)
				return a[2] < b[2]
			end)
			for _, entry in ipairs(extra) do
				values[#values + 1] = entry
			end
		end
		return values
	end
end

local function Percent(value)
	return ("%d %%"):format(value)
end

function Fonts:options()
	local options = {
		{ type = "header", name = L.FONTS_GLOBAL, desc = L.FONTS_GLOBAL_DESC },
		{ key = "face", type = "dropdown", name = L.FONTS_FACE, values = FaceValues(L.FONTS_ORIGINAL) },
		{ key = "size", type = "slider", name = L.FONTS_SIZE, min = 50, max = 200, step = 5, format = Percent },
	}
	for _, group in ipairs(GROUPS) do
		options[#options + 1] = { type = "header", name = L["FONTS_GROUP_" .. group], desc = L["FONTS_GROUP_" .. group .. "_DESC"] }
		options[#options + 1] = { key = "face_" .. group, type = "dropdown", name = L.FONTS_FACE, values = FaceValues(L.FONTS_USE_GLOBAL) }
		if not NO_SIZE[group] then
			options[#options + 1] = { key = "size_" .. group, type = "slider", name = L.FONTS_SIZE, min = 50, max = 200, step = 5, format = Percent }
		end
	end
	return options
end
