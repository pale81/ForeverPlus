-- Tooltip: health bar inside the tooltip, unit price for stacks, quality border.
local _, ns = ...
local P = {} -- shared with the Tooltip*.lua files after this one in ForeverPlus.toc
ns.TooltipPrivate = P
local L = ns.L

local Tooltip = ns:NewModule("Tooltip", {
	title = L.TOOLTIP_TITLE,
	order = 2,
	defaults = {
		shiftInfo = false,
		unitPrice = true,
		stackSize = true,
		vendorSource = true,
		questRewardSource = true,
		recipeUsage = true,
		reagentSkillUp = true,
		reagentSkillUpMin = "easy",
		buffAdvisorInfo = true,
		foodBuffs = true,
		weaponBuffDPS = true,
		auraSource = true,
		spellEfficiency = true,
		trainerCompare = true,
		chatItemLinks = true,
		chatQuestLinks = true,
		hoverName = true,
		questIcon = true,
		hoverLevel = true,
		hoverHealth = true,
		hoverFullName = false,
		hoverObjects = true,
		classColors = true,
		unitTarget = true,
		talentTree = true,      -- the talent tree after the class of players
		hoverTalentIcon = false, -- its symbol in front of the name over the cursor
		qualityBorder = true,
		bronzeBorder = true,
	},
	charDefaults = {
		skillUpReagents = {},
	},
})

local CONTAINER_OFFSET_X, CONTAINER_OFFSET_Y = 20, 100 -- corner position without the game's tooltip container
local BAR_HEIGHT = 6
local BAR_INSET = 10

---------------------------------------------------------------------------
-- Health bar inside the bottom of the tooltip
---------------------------------------------------------------------------
local function SetupHealthBar()
	local bar = GameTooltip.StatusBar
	if not bar then
		return
	end
	bar:ClearAllPoints()
	bar:SetPoint("BOTTOMLEFT", GameTooltip, "BOTTOMLEFT", BAR_INSET, BAR_INSET - 2)
	bar:SetPoint("BOTTOMRIGHT", GameTooltip, "BOTTOMRIGHT", -BAR_INSET, BAR_INSET - 2)
	bar:SetHeight(BAR_HEIGHT)
end

-- Reserve room for the bar with an empty last line. Done after Show, because
-- Blizzard adds lines (e.g. the right click hint) after the unit data.
local spacerLine = {}
local addingSpacer = false

local function ReserveHealthBarSpace(tooltip)
	if addingSpacer or tooltip:IsForbidden() then
		return
	end
	local bar = tooltip.StatusBar
	if not bar or not bar:IsShown() or spacerLine[tooltip] == tooltip:NumLines() then
		return
	end
	addingSpacer = true
	tooltip:AddLine(" ")
	spacerLine[tooltip] = tooltip:NumLines()
	tooltip:Show()
	addingSpacer = false
end

local function ClearSpacer(tooltip)
	spacerLine[tooltip] = nil
end

---------------------------------------------------------------------------
-- Unit price for stacks
---------------------------------------------------------------------------
local stackCountGetters = {
	GetBagItem = function(bag, slot)
		local info = C_Container.GetContainerItemInfo(bag, slot)
		return info and info.stackCount
	end,
	GetInventoryItem = function(unit, slot)
		return GetInventoryItemCount(unit, slot)
	end,
	GetMerchantItem = function(index)
		local info = C_MerchantFrame.GetItemInfo(index)
		return info and info.stackCount, info and info.price
	end,
	GetLootItem = function(slot)
		local _, _, quantity = GetLootSlotInfo(slot)
		return quantity
	end,
}

local SELL_PREFIX = SELL_PRICE .. ":"

local function AppendToSellLine(tooltip, suffix)
	local name = tooltip:GetName()
	if not name then
		return false
	end
	for i = tooltip:NumLines(), 1, -1 do
		local line = _G[name .. "TextLeft" .. i]
		local text = line and line:GetText()
		if text and not ns.Secret(text) and text:find(SELL_PREFIX, 1, true) == 1 then
			if not text:find(suffix, 1, true) then
				line:SetText(text .. " " .. suffix)
			end
			return true
		end
	end
	return false
end

-- Extra lines (stack size, unit price, sources, quests) can be limited to Shift.
function ns.ExtraInfoShown()
	return not Tooltip.db.shiftInfo or IsShiftKeyDown()
end

-- Comparison tooltips next to an item tooltip.
function ns.IsShoppingTooltip(tooltip)
	return tooltip == ShoppingTooltip1 or tooltip == ShoppingTooltip2
		or tooltip == ItemRefShoppingTooltip1 or tooltip == ItemRefShoppingTooltip2
end

local function OnTooltipAddMoney(tooltip)
	if tooltip.fpUnitSuffix and AppendToSellLine(tooltip, tooltip.fpUnitSuffix) then
		tooltip.fpUnitSuffix = nil
	end
end

local function AddUnitPrice(tooltip, data)
	if not Tooltip.db.unitPrice or ns.IsShoppingTooltip(tooltip) or not ns.ExtraInfoShown() then
		return
	end
	local info = tooltip.GetPrimaryTooltipInfo and tooltip:GetPrimaryTooltipInfo()
	local getter = info and info.getterName and stackCountGetters[info.getterName]
	if not getter then
		return
	end
	local count, stackPrice = getter(unpack(info.getterArgs or {}))
	if not count or count <= 1 then
		return
	end

	local unitPrice
	if stackPrice then
		unitPrice = floor(stackPrice / count)
	else
		local itemID = data and data.id
		local sellPrice = itemID and select(11, C_Item.GetItemInfo(itemID))
		unitPrice = sellPrice
	end
	if not unitPrice or unitPrice <= 0 then
		return
	end
	if stackPrice then
		-- Merchant: the shown price is the buying price, so a line of its own.
		tooltip:AddDoubleLine(L.TOOLTIP_UNIT_PRICE, GetMoneyString(unitPrice, true), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, 1, 1, 1)
		return
	end
	-- Behind the sell price: "Sell price: 40c (20c / each)". The sell price line
	-- may come after this call; the money hook appends it then.
	tooltip.fpUnitSuffix = L.TOOLTIP_UNIT_PRICE_SUFFIX:format(GetMoneyString(unitPrice, true))
	if AppendToSellLine(tooltip, tooltip.fpUnitSuffix) then
		tooltip.fpUnitSuffix = nil
	end
end

---------------------------------------------------------------------------
-- Border coloured by item quality
---------------------------------------------------------------------------
local defaultBorder = {}
local borderFrames = {}

-- Crisp frame in quality colour along the tooltip edge (Core/Widgets.lua).
local function ShowBorderFrame(tooltip, r, g, b)
	local frame = borderFrames[tooltip]
	if not frame then
		frame = CreateFrame("Frame", nil, tooltip)
		-- One pixel inside the edge, 2 pixels wide like the item frames.
		frame:SetPoint("TOPLEFT", tooltip.NineSlice, "TOPLEFT", 1, -1)
		frame:SetPoint("BOTTOMRIGHT", tooltip.NineSlice, "BOTTOMRIGHT", -1, 1)
		frame:SetFrameLevel(tooltip:GetFrameLevel() + 1)
		frame.border = ns.CreatePixelBorder(frame, frame, 2)
		borderFrames[tooltip] = frame
	end
	frame.border:ShowColor(r, g, b)
	frame:Show()
end

local function ResetBorder(tooltip)
	local color = defaultBorder[tooltip]
	if color and tooltip.NineSlice then
		tooltip.NineSlice:SetBorderColor(color[1], color[2], color[3], color[4])
	end
	if borderFrames[tooltip] then
		borderFrames[tooltip]:Hide()
	end
end

local function ColorBorder(tooltip, data)
	local nineSlice = tooltip.NineSlice
	if not Tooltip.db.qualityBorder or not nineSlice or not data or not data.id or tooltip.IsEmbedded then
		return
	end
	-- Movie Mode's tooltip has no box: the name in its quality colour is enough.
	local movie = ns:GetModule("MovieMode")
	if movie and movie.TooltipBare and movie.TooltipBare() then
		return
	end
	if not defaultBorder[tooltip] then
		defaultBorder[tooltip] = { nineSlice:GetBorderColor() }
		tooltip:HookScript("OnTooltipCleared", ns.Measured("Tooltip: reset border", ResetBorder))
	end
	local quality = C_Item.GetItemQualityByID(data.hyperlink or data.id)
	-- Grey and white items keep the normal border; the quality frame starts at green.
	if quality and quality >= (Enum.ItemQuality and Enum.ItemQuality.Good or 2) then
		local r, g, b = C_Item.GetItemQualityColor(quality)
		-- Blizzard's rounded border takes the background colour so its
		-- corners do not show inside the quality frame.
		local bgR, bgG, bgB = TOOLTIP_DEFAULT_BACKGROUND_COLOR:GetRGB()
		nineSlice:SetBorderColor(bgR, bgG, bgB, 1)
		ShowBorderFrame(tooltip, r, g, b)
	end
end

-- Tooltips without a quality colour (quests, the quest tracker) get the border colour of the game's normal tooltips
-- (TOOLTIP_DEFAULT_COLOR), so they look alike; the game's border art stays, nothing is drawn on top.
local BRONZE_TOOLTIPS = { "GameTooltip", "ItemRefTooltip", "ShoppingTooltip1", "ShoppingTooltip2",
	"ItemRefShoppingTooltip1", "ItemRefShoppingTooltip2" }

local function BronzeBorder(tooltip)
	local nineSlice = tooltip.NineSlice
	if not Tooltip.db.bronzeBorder or not nineSlice or tooltip.IsEmbedded or tooltip:IsForbidden() or not TOOLTIP_DEFAULT_COLOR then
		return
	end
	-- An item already has its quality frame.
	if borderFrames[tooltip] and borderFrames[tooltip]:IsShown() then
		return
	end
	if not defaultBorder[tooltip] then
		defaultBorder[tooltip] = { nineSlice:GetBorderColor() }
		tooltip:HookScript("OnTooltipCleared", ns.Measured("Tooltip: reset border", ResetBorder))
	end
	nineSlice:SetBorderColor(TOOLTIP_DEFAULT_COLOR:GetRGBA())
end

local function HookBronzeBorders()
	for _, name in ipairs(BRONZE_TOOLTIPS) do
		local tooltip = _G[name]
		if tooltip and tooltip.HookScript then
			tooltip:HookScript("OnShow", ns.Measured("Tooltip: bronze border", BronzeBorder))
		end
	end
end

local function ResetBronzeBorders()
	for _, name in ipairs(BRONZE_TOOLTIPS) do
		local tooltip = _G[name]
		if tooltip and defaultBorder[tooltip] then
			ResetBorder(tooltip)
		end
	end
end

---------------------------------------------------------------------------
-- Name and level of the unit under the mouse, centred above the cursor
---------------------------------------------------------------------------
P.wanderlustHover = false

local function Secret(value)
	return ns.Secret(value)
end

local function IsSecretData(value)
	return Secret(value) or (type(value) == "table" and issecrettable and issecrettable(value))
end

-- The same open objectives and icon as the nameplates, independent of their visibility option.
local function WithQuestIcon(name, unit, data)
	if Secret(name) or type(name) ~= "string" or name == "" or Secret(unit) or not unit then
		return name, nil
	end
	local quests = ns:GetModule("Quests")
	local prefix = quests.unitIconPrefix
	if name:find(prefix, 1, true) == 1 then
		name = name:sub(#prefix + 1)
	end
	if Tooltip.db.questIcon then
		local isQuest, progress, drops = quests.IsQuestUnit(unit, data)
		if isQuest then
			if not progress then
				progress = quests.UnitDropProgress(unit, drops)
			end
			return prefix .. name, progress ~= "" and progress or nil
		end
	end
	return name, nil
end

local function ObjectQuestInfo(name, data)
	if not Tooltip.db.questIcon or Secret(name) or type(name) ~= "string" or name == "" then
		return name, nil
	end
	local quests = ns:GetModule("Quests")
	local prefix = quests.unitIconPrefix
	if name:find(prefix, 1, true) == 1 then
		name = name:sub(#prefix + 1)
	end
	local status, progress = quests.ScanTooltipData(data)
	if status == "open" then
		return prefix .. name, progress
	end
	return name, nil
end

-- Only for units in the 3D world (or their nameplates), not unit frames.
local function OverWorld()
	local focus = GetMouseFoci()[1]
	if not focus or focus == WorldFrame or focus:IsForbidden() then
		return true
	end
	local nameplate = C_NamePlate.GetNamePlateForUnit("mouseover")
	return nameplate and not nameplate:IsForbidden() and DoesAncestryInclude(nameplate, focus) or false
end

-- The name is drawn twice: desaturated underneath and in the unit colour on
-- top, clipped to the health share. The share comes from a status bar fed
-- with the protected health value: display widgets accept protected values,
-- only Lua cannot calculate with them.
local MIN_GREY = 0.6
local NAME_SIZE = 13

-- A font only when it differs from the one the text has (setting one makes the client lay the text out anew).
local function ApplyHoverFont(text, family)
	local face = ns.GetFontFace()
	local key = family or face
	if text.fpHoverFont == key then
		return
	end
	text.fpHoverFont = key
	if family then
		text:SetFontObject(family)
	else
		text:SetFont(face, NAME_SIZE, "OUTLINE")
	end
end

-- The data of the game's tooltip when it shows the unit under the cursor: no second unit tooltip is built.
local function MouseoverTooltipData()
	if GameTooltip:IsForbidden() or not GameTooltip:IsShown() or not GameTooltip.GetPrimaryTooltipData then
		return nil
	end
	local data = GameTooltip:GetPrimaryTooltipData()
	if type(data) ~= "table" or IsSecretData(data) or Secret(data.type) or data.type ~= Enum.TooltipDataType.Unit then
		return nil
	end
	local guid = UnitGUID("mouseover")
	if Secret(guid) or Secret(data.guid) or not guid or data.guid ~= guid then
		return nil
	end
	return data
end

local function UpdateHealthMask(frame)
	if Tooltip.db.hoverHealth and frame.masked then
		frame.Bar:SetValue(UnitHealthPercent("mouseover", true))
	end
end

-- Class colour of a player unit (r, g, b) when the class colours of the tooltip are on.
local function PlayerClassColor(unit)
	if not Tooltip.db.classColors or Secret(UnitIsPlayer(unit)) or not UnitIsPlayer(unit) then
		return
	end
	local _, classFile = UnitClass(unit)
	local color = classFile and not Secret(classFile) and C_ClassColor.GetClassColor(classFile)
	if color then
		return color:GetRGB()
	end
end

-- Name colour and the desaturated copy underneath it.
local function ApplyNameColor(frame, r, g, b)
	frame.Name:SetTextColor(r, g, b)
	if not frame.masked then
		return
	end
	local grey = MIN_GREY
	if not Secret(r) and not Secret(g) and not Secret(b) then
		grey = max(MIN_GREY, 0.3 * r + 0.59 * g + 0.11 * b)
	end
	frame.Grey:SetTextColor(grey, grey, grey)
end

local SKULL_ATLAS = "UI-HUD-UnitFrame-Target-HighLevelTarget_Icon"
local SKULL_SIZE = NAME_SIZE + 1

local function IsUnitFlag(fn, unit)
	if type(fn) ~= "function" then
		return false, false
	end
	local value = fn(unit)
	if Secret(value) then
		return false, true
	end
	return value == true, false
end

local function SkullSize()
	local info = C_Texture and type(C_Texture.GetAtlasInfo) == "function" and C_Texture.GetAtlasInfo(SKULL_ATLAS)
	if not info or IsSecretData(info) then
		return nil
	end
	local w, h = ns.Number(info.width), ns.Number(info.height)
	if w and h and w > 0 and h > 0 then
		return max(1, floor(SKULL_SIZE * w / h + 0.5)), SKULL_SIZE
	end
	return SKULL_SIZE, SKULL_SIZE
end

-- Matches Blizzard's TargetFrameMixin:CheckLevel and Camelot's CheckBattlePet:
-- corpses and units with UnitEffectiveLevel <= 0 show the skull icon; battle pets show no level.
function Tooltip.HoverLevel(unit)
	if not Tooltip.db.hoverLevel or not unit or Secret(unit) then
		return nil, false
	end
	local isCorpse, secretCorpse = IsUnitFlag(UnitIsCorpse, unit)
	if secretCorpse then
		return nil, false
	end
	if isCorpse then
		return nil, true
	end
	local isWildPet, secretWild = IsUnitFlag(UnitIsWildBattlePet, unit)
	local isCompanionPet, secretComp = IsUnitFlag(UnitIsBattlePetCompanion, unit)
	if secretWild or secretComp or isWildPet or isCompanionPet then
		return nil, false
	end
	local rawLevel
	if type(UnitEffectiveLevel) == "function" then
		rawLevel = UnitEffectiveLevel(unit)
	elseif type(UnitLevel) == "function" then
		rawLevel = UnitLevel(unit)
	end
	if Secret(rawLevel) then
		return nil, false
	end
	local level = ns.Number(rawLevel)
	if not level then
		return nil, false
	end
	if level > 0 then
		return level, false
	end
	return nil, true
end

local function LayoutHoverText(frame, name, level, showHealth, isSkull, questProgress)
	local skullW, skullH
	if isSkull then
		skullW, skullH = SkullSize()
		if not skullW then
			level, isSkull = "??", false
		end
	end
	local questText = type(questProgress) == "string" and questProgress ~= "" and not Secret(questProgress) and questProgress or nil
	frame.Name:SetText(name)
	frame.Level:SetText(level or "")
	if frame.Quest then
		frame.Quest:SetText(questText or "")
	end
	frame.Clip:ClearAllPoints()
	frame.Name:ClearAllPoints()

	-- The health texture can make the clipped copy's dimensions secret.
	-- Measure the copy anchored directly to the box.
	local width, height
	if not Secret(name) then
		frame.Grey:SetText(name)
		width = ns.Number(frame.Grey:GetStringWidth())
		height = ns.Number(frame.Grey:GetStringHeight())
	end
	local hasSize = width ~= nil and height ~= nil
	local showSkull = hasSize and isSkull and skullW ~= nil
	local levelWidth = hasSize and not showSkull and level and ns.Number(frame.Level:GetStringWidth()) or nil
	local questWidth = hasSize and frame.Quest and questText and ns.Number(frame.Quest:GetStringWidth()) or nil
	frame.Level:SetShown(not not levelWidth)
	if frame.Skull then
		if showSkull then
			frame.Skull:SetSize(skullW, skullH)
		end
		frame.Skull:SetShown(showSkull)
	end
	if frame.Quest then
		if questWidth then
			frame.Quest:ClearAllPoints()
			if showSkull then
				frame.Quest:SetPoint("LEFT", frame.Skull, "RIGHT", 4, 0)
			elseif levelWidth then
				frame.Quest:SetPoint("LEFT", frame.Level, "RIGHT", 4, 0)
			else
				frame.Quest:SetPoint("LEFT", frame.Box, "RIGHT", 4, 0)
			end
		end
		frame.Quest:SetShown(not not questWidth)
	end
	local extraWidth = (showSkull and (skullW + 4) or (levelWidth and levelWidth + 4 or 0))
		+ (questWidth and (questWidth + 5) or 0)
	frame.masked = hasSize and showHealth
	frame.Grey:SetShown(frame.masked)
	frame.Clip:SetClipsChildren(frame.masked)

	if hasSize then
		width, height = width + 2, height + 2
		frame.Name:SetPoint("LEFT", frame.Box, "LEFT", 1, 0)
	else
		width, height = 1, NAME_SIZE
		frame.Name:SetPoint("CENTER", frame.Box)
	end
	frame.Box:SetSize(width, height)
	frame:SetSize(width + extraWidth, height)

	if frame.masked then
		frame.Clip:SetPoint("TOPLEFT", frame.Box, "TOPLEFT")
		frame.Clip:SetPoint("BOTTOMRIGHT", frame.Bar:GetStatusBarTexture(), "BOTTOMRIGHT")
	else
		frame.Clip:SetAllPoints(frame.Box)
	end
end

local function Layout(frame, data)
	local name = UnitName("mouseover")
	-- First name and surname, as Blizzard's own unit display does.
	if Tooltip.db.hoverFullName and not Secret(name) and NameUtil and NameUtil.FormatUnitNameForDisplay then
		local ok, full = pcall(NameUtil.FormatUnitNameForDisplay, "mouseover")
		if ok and full and not Secret(full) then
			name = full
		end
	end
	name = ns.RoleplayUnitLabel("mouseover") or name
	-- Players in the colour of the tooltip: their class colour when that is on.
	local r, g, b = PlayerClassColor("mouseover")
	if not r then
		local ok
		ok, r, g, b = pcall(GameTooltip_UnitColor, "mouseover")
		if not ok then
			r, g, b = NORMAL_FONT_COLOR:GetRGB()
		end
	end
	-- A family with a font for each alphabet (Korean, Chinese, Cyrillic …): one font file set by SetFont has no such
	-- glyphs and shows boxes.
	local family = ns.FontObject(NAME_SIZE, "OUTLINE")
	ApplyHoverFont(frame.Name, family)
	ApplyHoverFont(frame.Grey, family)
	-- The symbol of the talent tree in front of the name (option).
	local isPlayer = UnitIsPlayer("mouseover")
	local tree = Tooltip.db.hoverTalentIcon and isPlayer and not Secret(isPlayer) and Tooltip.TreeOf and Tooltip.TreeOf("mouseover")
	if tree and tree.icon then
		name = ("|T%d:0|t "):format(tree.icon) .. name
	end
	local questProgress
	name, questProgress = WithQuestIcon(name, "mouseover", data)
	local levelText, isSkull = Tooltip.HoverLevel("mouseover")
	LayoutHoverText(frame, name, levelText, Tooltip.db.hoverHealth, isSkull, questProgress)
	ApplyNameColor(frame, r, g, b)
	UpdateHealthMask(frame)
end

local function SetHoverParent(frame)
	-- Keep the cursor text visible when UIParent is hidden or transparent during the minimap preview.
	frame:SetParent(P.wanderlustHover and WorldFrame or UIParent)
	frame:SetScale(P.wanderlustHover and UIParent:GetEffectiveScale() / WorldFrame:GetEffectiveScale() or 1)
end

local function CreateHover()
	local frame = CreateFrame("Frame", nil, UIParent)
	if P.wanderlustHover then SetHoverParent(frame) end
	frame:SetFrameStrata("TOOLTIP")
	frame.Box = CreateFrame("Frame", nil, frame)
	frame.Box:SetPoint("BOTTOMLEFT")
	frame.Grey = frame.Box:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	frame.Grey:SetPoint("LEFT", frame.Box, "LEFT", 1, 0)
	frame.Bar = CreateFrame("StatusBar", nil, frame.Box)
	frame.Bar:SetAllPoints(frame.Box)
	frame.Bar:SetStatusBarTexture([[Interface\Buttons\WHITE8X8]])
	frame.Bar:SetStatusBarColor(0, 0, 0, 0)
	frame.Bar:SetMinMaxValues(0, 1)
	frame.Clip = CreateFrame("Frame", nil, frame)
	frame.Clip:SetFrameLevel(frame.Box:GetFrameLevel() + 2)
	frame.Name = frame.Clip:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	frame.Level = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	frame.Level:SetPoint("LEFT", frame.Box, "RIGHT", 3, 0)
	frame.Level:SetTextColor(0.8, 0.8, 0.8)
	frame.Skull = frame:CreateTexture(nil, "OVERLAY")
	frame.Skull:SetPoint("LEFT", frame.Box, "RIGHT", 3, 0)
	if frame.Skull.SetAtlas then
		frame.Skull:SetAtlas(SKULL_ATLAS)
	end
	frame.Skull:Hide()
	frame.Quest = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	frame.Quest:SetTextColor(1, 1, 1)
	frame.Quest:Hide()
	return frame
end

local sinceMaskUpdate = 0

-- Whether the name of an object stays: shortly after the tooltip data came (the tooltip may not show yet, the
-- name vanished then at once), and while the tooltip shows without fading. The game fades an object's tooltip out
-- slowly after the cursor left the object (it stays shown meanwhile): the name goes as soon as the opacity falls
-- below the highest one seen (a tooltip taken over while still fading starts low and comes back up).
local OBJECT_GRACE = 0.25
function Tooltip.ObjectNameStays(shown, alpha, peak, age)
	peak = math.max(peak or 0, alpha)
	if age < OBJECT_GRACE then
		return true, peak
	end
	return shown and alpha >= peak - 0.01, peak
end

-- Runs while a mouseover unit exists; the text hides over other frames.
local function UpdateHover(frame, elapsed)
	-- An object (sign, mailbox, node) has no unit: the text stays while its tooltip does.
	if frame.object and UnitExists("mouseover") then
		frame.object = false
	end
	local objectStays = frame.object and P.wanderlustHover
	if frame.object and not P.wanderlustHover then
		objectStays, frame.objectAlpha = Tooltip.ObjectNameStays(GameTooltip:IsShown(), ns.Number(GameTooltip:GetAlpha(), 1),
			frame.objectAlpha, GetTime() - (frame.objectSince or 0))
	end
	if not (objectStays or UnitExists("mouseover")) then
		frame:Hide()
		return
	end
	sinceMaskUpdate = sinceMaskUpdate + (elapsed or 0)
	if sinceMaskUpdate >= 0.1 or elapsed == 0 then
		sinceMaskUpdate = 0
		local alpha = OverWorld() and 1 or 0
		if frame.lastHoverAlpha ~= alpha then
			frame.lastHoverAlpha = alpha
			frame:SetAlpha(alpha)
		end
		UpdateHealthMask(frame)
	end
	local x, y = GetCursorPosition()
	local scale = frame:GetEffectiveScale()
	local parent = P.wanderlustHover and WorldFrame or UIParent
	if x ~= frame.lastHoverX or y ~= frame.lastHoverY or scale ~= frame.lastHoverScale or parent ~= frame.lastHoverParent then
		frame.lastHoverX, frame.lastHoverY, frame.lastHoverScale, frame.lastHoverParent = x, y, scale, parent
		frame:ClearAllPoints()
		frame:SetPoint("BOTTOM", parent, "BOTTOMLEFT", x / scale, y / scale + 18)
	end
end

local function GetHover()
	if not P.hover then
		P.hover = CreateHover()
		ns.SetUpdate(P.hover, "Tooltip: hover update", UpdateHover)
	end
	ApplyHoverFont(P.hover.Level)
	ApplyHoverFont(P.hover.Quest)
	return P.hover
end

local function ShowHoverName()
	if not Tooltip.db.hoverName or not UnitExists("mouseover") then
		return
	end
	local frame = GetHover()
	frame.object = false
	Layout(frame, Tooltip.db.questIcon and MouseoverTooltipData() or nil)
	frame:Show()
	UpdateHover(frame, 0)
	return true
end

function Tooltip.RefreshRoleplayHover()
	if not P.hover or not P.hover:IsShown() or P.hover.object then return end
	local exists = UnitExists("mouseover")
	if not Secret(exists) and exists then
		Layout(P.hover, Tooltip.db.questIcon and MouseoverTooltipData() or nil)
	end
end

-- The tooltip of an object hangs at the cursor, where the name is: it goes
-- back to the corner the game puts unit tooltips in.
local CORNERS = { BOTTOMRIGHT = true, BOTTOMLEFT = true, TOPRIGHT = true, TOPLEFT = true }

local function MoveToCorner(tooltip)
	local anchorType = tooltip.GetAnchorType and tooltip:GetAnchorType()
	if type(anchorType) ~= "string" or not anchorType:find("^ANCHOR_CURSOR") then
		return
	end
	local container = GameTooltipDefaultContainer or SharedTooltipDefaultContainer
	local point = container and container:GetPoint(1)
	tooltip:SetAnchorType("ANCHOR_NONE")
	tooltip:ClearAllPoints()
	if container then
		tooltip:SetPoint(CORNERS[point] and point or "BOTTOMRIGHT", container)
	else
		tooltip:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -CONTAINER_OFFSET_X, CONTAINER_OFFSET_Y)
	end
end

local function ShowObjectHover(name, r, g, b, tooltip, data)
	-- Opened texts are grey; the reading module colours the tooltip line only after this call.
	if ns:GetModule("Readable").WasOpened(name) then
		r, g, b = GRAY_FONT_COLOR:GetRGB()
	end
	local displayName, questProgress = ObjectQuestInfo(name, data)
	local frame = GetHover()
	ApplyHoverFont(frame.Name)
	ApplyHoverFont(frame.Grey)
	frame.object = true
	if tooltip then
		frame.objectAlpha = ns.Number(tooltip:GetAlpha(), 1)
		frame.objectSince = GetTime()
		MoveToCorner(tooltip)
	end
	LayoutHoverText(frame, displayName, nil, false, false, questProgress)
	frame.Name:SetTextColor(r or 1, g or 1, b or 1)
	frame:Show()
	UpdateHover(frame, 0)
end

local function OnObjectTooltip(tooltip, data)
	if P.wanderlustHover or not Tooltip.db.hoverName or not Tooltip.db.hoverObjects or tooltip ~= GameTooltip
		or tooltip:IsForbidden() or UnitExists("mouseover") or not OverWorld() then
		return
	end
	local first = GameTooltipTextLeft1
	local name = first and first:GetText()
	if type(name) ~= "string" or Secret(name) or name == "" then
		return
	end
	local r, g, b = first:GetTextColor()
	data = data or (tooltip.GetPrimaryTooltipData and tooltip:GetPrimaryTooltipData())
	ShowObjectHover(name, r, g, b, tooltip, data)
end

local function OnWanderlustWorldCursor()
	local unit = UnitExists("mouseover")
	if Secret(unit) or unit then return end
	-- Read the cursor directly while the normal tooltip is hidden.
	if Tooltip.db.hoverName and Tooltip.db.hoverObjects and OverWorld() then
		local data = C_TooltipInfo.GetWorldCursor()
		if not IsSecretData(data) and data and not Secret(data.type) and data.type == Enum.TooltipDataType.Object then
			local lines = data.lines
			local line = not IsSecretData(lines) and lines and lines[1]
			local name = not IsSecretData(line) and line and line.leftText
			if type(name) == "string" and not Secret(name) and name ~= "" then
				local color = line.leftColor
				if IsSecretData(color) or not color then color = NORMAL_FONT_COLOR end
				ShowObjectHover(name, ns.Number(color.r, 1), ns.Number(color.g, 1), ns.Number(color.b, 1), nil, data)
				return
			end
		end
	end
	if P.hover then P.hover:Hide() end
end

local function RefreshWanderlustHover()
	if P.hover then P.hover:Hide() end
	if not ShowHoverName() then OnWanderlustWorldCursor() end
end

function Tooltip.SetWanderlustHover(active)
	if active == P.wanderlustHover then return end
	P.wanderlustHover = active
	Tooltip:ToggleEvent("WORLD_CURSOR_TOOLTIP_UPDATE", active, OnWanderlustWorldCursor)
	if P.hover then SetHoverParent(P.hover) end
	if active then
		RefreshWanderlustHover()
	elseif P.hover and P.hover.object then
		P.hover:Hide()
	end
end

-- For the Tooltip*.lua files loaded after this one.
P.AddUnitPrice = AddUnitPrice
P.ApplyNameColor = ApplyNameColor
P.ClearSpacer = ClearSpacer
P.ColorBorder = ColorBorder
P.HookBronzeBorders = HookBronzeBorders
P.IsSecretData = IsSecretData
P.PlayerClassColor = PlayerClassColor
P.Layout = Layout
P.OnObjectTooltip = OnObjectTooltip
P.OnTooltipAddMoney = OnTooltipAddMoney
P.RefreshWanderlustHover = RefreshWanderlustHover
P.ReserveHealthBarSpace = ReserveHealthBarSpace
P.ResetBronzeBorders = ResetBronzeBorders
P.Secret = Secret
P.SetupHealthBar = SetupHealthBar
P.ShowHoverName = ShowHoverName
P.WithQuestIcon = WithQuestIcon
