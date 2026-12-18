-- Talents: Class switcher and cross-class talent preview/planner overlay (taint-free via VIEW_TRAIT_CONFIG_ID).
local _, ns = ...
local L = ns.L
local Talents = ns:GetModule("Talents")
local P = ns.TalentsPrivate
local CheckNode, CurrentPlan = P.CheckNode, P.CurrentPlan
local GroupOf, PLAN_COLOR, PlanOrder, QueuePlanUpdate = P.GroupOf, P.PLAN_COLOR, P.PlanOrder, P.QueuePlanUpdate
local RankDescription, TalentsFrame, TreeState = P.RankDescription, P.TalentsFrame, P.TreeState
local playerClass, playerClassName = P.playerClass, P.playerClassName

-- All 9 playable classes in WoW Forever (Camelot) with their ClassID, single SpecID and background atlas
-- (source: Blizzard_PlayerSpells/Camelot/ClassTalents/Blizzard_ClassTalentUtil.lua & docs/wissen/klassen.md).
local CLASSES = {
	{ classID = 1, file = "WARRIOR", specID = 1491, bg = "talent-background-warrior" },
	{ classID = 2, file = "PALADIN", specID = 1486, bg = "talent-background-paladin" },
	{ classID = 3, file = "HUNTER", specID = 1485, bg = "talent-background-hunter" },
	{ classID = 4, file = "ROGUE", specID = 1488, bg = "talent-background-rogue" },
	{ classID = 5, file = "PRIEST", specID = 1487, bg = "talent-background-priest" },
	{ classID = 7, file = "SHAMAN", specID = 1489, bg = "talent-background-shaman" },
	{ classID = 8, file = "MAGE", specID = 1482, bg = "talent-background-mage" },
	{ classID = 9, file = "WARLOCK", specID = 1490, bg = "talent-background-warlock" },
	{ classID = 11, file = "DRUID", specID = 1484, bg = "talent-background-druid" },
}

local CLASS_BY_FILE = {}
for _, info in ipairs(CLASSES) do
	CLASS_BY_FILE[info.file] = info
end

local PREVIEW_LEVEL = 60
local ROW_TOLERANCE = 50
local TREE_HEADER_OFFSET_X = 140
local TREE_HEADER_OFFSET_Y = -100
local TREE_HEADER_SPACING_X = 400
local DEFAULT_PAN_X, DEFAULT_PAN_Y = -11, -7 -- Camelot: basePanOffset (49, 24) - class panOffset (60, 31)

-- Native Blizzard talent button art sets (Blizzard_SharedTalentUI/Blizzard_TalentButtonArt.lua).
local ART_SQUARE = {
	shadow = "talents-node-square-shadow",
	yellow = "talents-node-square-yellow",
	green = "talents-node-square-green",
	gray = "talents-node-square-gray",
	locked = "talents-node-square-locked",
}

local ART_CIRCLE = {
	mask = "talents-node-circle-mask",
	shadow = "talents-node-circle-shadow",
	yellow = "talents-node-circle-yellow",
	green = "talents-node-circle-green",
	gray = "talents-node-circle-gray",
	locked = "talents-node-circle-locked",
}

local previewClass, previewSpecID, previewTreeID, previewConfigID
local previewFrame

local function LocalizedClassName(file)
	if file == playerClass and playerClassName and not ns.Secret(playerClassName) then
		return playerClassName
	end
	local entry = CLASS_BY_FILE[file]
	if entry and C_CreatureInfo and C_CreatureInfo.GetClassInfo then
		local info = C_CreatureInfo.GetClassInfo(entry.classID)
		if info and info.className and not ns.Secret(info.className) then
			return info.className
		end
	end
	return (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[file]) or file
end

local function ClassColor(file)
	if C_ClassColor and C_ClassColor.GetClassColor then
		local color = C_ClassColor.GetClassColor(file)
		if color then
			return color
		end
	end
	return HIGHLIGHT_FONT_COLOR
end

local function ViewConfigID()
	return (Constants and Constants.TraitConsts and Constants.TraitConsts.VIEW_TRAIT_CONFIG_ID) or -3
end

function P.ViewingClass()
	if previewClass then
		return previewClass, LocalizedClassName(previewClass), previewSpecID
	end
	return playerClass, playerClassName, PlayerUtil.GetCurrentSpecID()
end

function P.IsPreviewing()
	return previewClass ~= nil
end

function P.ActiveConfigID(frame)
	if previewClass then
		return previewConfigID
	end
	return frame and frame.GetConfigID and frame:GetConfigID()
end

function P.ActiveTreeID(frame)
	if previewClass then
		return previewTreeID
	end
	local info = frame and frame.GetTreeInfo and frame:GetTreeInfo()
	return info and info.ID
end

function P.HidePreview()
	if previewFrame then
		previewFrame:Hide()
	end
end

function P.SetPreviewClass(classFile)
	if not classFile or classFile == playerClass then
		local changed = previewClass ~= nil
		previewClass, previewSpecID, previewTreeID, previewConfigID = nil, nil, nil, nil
		P.HidePreview()
		if changed then
			P.blocked = nil
			QueuePlanUpdate()
		end
		return true
	end
	local entry = CLASS_BY_FILE[classFile]
	if not entry then
		return false
	end
	local treeID = C_ClassTalents and C_ClassTalents.GetTraitTreeForSpec and C_ClassTalents.GetTraitTreeForSpec(entry.specID)
	if not treeID then
		ns.Print(L.TALENTS_CLASS_PREVIEW_UNAVAILABLE)
		return false
	end
	if C_ClassTalents and C_ClassTalents.InitializeViewLoadout then
		local ok = pcall(C_ClassTalents.InitializeViewLoadout, entry.specID, PREVIEW_LEVEL)
		if not ok then
			ns.Print(L.TALENTS_CLASS_PREVIEW_UNAVAILABLE)
			return false
		end
		if C_ClassTalents.ViewLoadout then
			pcall(C_ClassTalents.ViewLoadout, {}, nil)
		end
	end
	previewClass = entry.file
	previewSpecID = entry.specID
	previewTreeID = treeID
	previewConfigID = ViewConfigID()
	P.blocked = nil
	QueuePlanUpdate()
	return true
end

function P.ResetPreviewClass()
	if previewClass then
		P.SetPreviewClass(nil)
	end
end

local function IsSquareEntryType(entryType)
	if not (entryType and Enum and Enum.TraitNodeEntryType) then
		return false
	end
	return entryType == Enum.TraitNodeEntryType.SpendSquare or entryType == Enum.TraitNodeEntryType.SpendCapstoneSquare
end

-- Reads the previewed class's talent tree directly from C_Traits without touching Blizzard's frame state.
function P.PreviewTreeState(configID)
	local nodes, rowsY, names = {}, {}, {}
	if not (previewTreeID and configID and C_Traits and C_Traits.GetTreeNodes and C_Traits.GetNodeInfo) then
		return nodes, {}, names
	end
	for _, nodeID in ipairs(C_Traits.GetTreeNodes(previewTreeID) or {}) do
		local raw = C_Traits.GetNodeInfo(configID, nodeID)
		if raw and raw.maxRanks and raw.maxRanks > 0 and raw.isVisible ~= false then
			local node = {}
			for k, v in pairs(raw) do
				node[k] = v
			end
			node.ID = node.ID or nodeID
			node.posX = node.posX or 0
			node.posY = node.posY or 0
			node.ranksPurchased = 0 -- previewed class has no learned ranks on this character
			local entryID = node.activeEntry and node.activeEntry.entryID or (node.entryIDs and node.entryIDs[1])
			node.fpEntryID = entryID
			if entryID and C_Traits.GetEntryInfo and C_Traits.GetDefinitionInfo then
				local entry = C_Traits.GetEntryInfo(configID, entryID)
				node.fpSquare = entry and IsSquareEntryType(entry.type) or false
				local def = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
				if def then
					node.fpSpellID = def.spellID
					node.fpIcon = def.overrideIcon or (def.spellID and C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(def.spellID))
					local name = def.overrideName or (def.spellID and C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(def.spellID))
					if name and not ns.Secret(name) then
						names[nodeID] = name
					end
				end
			end
			nodes[nodeID] = node
			rowsY[node.posY] = true
		end
	end

	local sorted = {}
	for y in pairs(rowsY) do
		sorted[#sorted + 1] = y
	end
	table.sort(sorted)
	local rowOf, row, previous = {}, -1, nil
	for _, y in ipairs(sorted) do
		if not previous or y - previous > ROW_TOLERANCE then
			row = row + 1
		end
		rowOf[y] = row
		previous = y
	end

	local groupIndex = {}
	if C_Traits.GetGroupDisplayInfoByTreeID then
		local groups = {}
		for _, info in ipairs(C_Traits.GetGroupDisplayInfoByTreeID(previewTreeID) or {}) do
			groups[#groups + 1] = info
		end
		table.sort(groups, function(a, b)
			return (a.orderIndex or 0) < (b.orderIndex or 0)
		end)
		for index, group in ipairs(groups) do
			groupIndex[group.groupID] = index
		end
	end

	local xs = {}
	for _, node in pairs(nodes) do
		xs[ns.Number(node.posX, 0)] = true
	end
	local sortedX = {}
	for x in pairs(xs) do
		sortedX[#sortedX + 1] = x
	end
	table.sort(sortedX)
	local gaps = {}
	for i = 2, #sortedX do
		gaps[#gaps + 1] = sortedX[i] - sortedX[i - 1]
	end
	local ordered = { unpack(gaps) }
	table.sort(ordered)
	local median = ordered[math.ceil(#ordered / 2)] or 0
	local limit = math.max(ordered[#ordered - 1] or 0, median * 2.5)
	local specOf, spec = {}, 1
	for i, x in ipairs(sortedX) do
		if i > 1 and gaps[i - 1] >= limit and gaps[i - 1] > median * 2.5 then
			spec = spec + 1
		end
		specOf[x] = spec
	end
	for _, node in pairs(nodes) do
		for _, groupID in ipairs(node.groupIDs or {}) do
			local index = groupIndex[groupID]
			if index then
				node.fpSpec = index
				break
			end
		end
		node.fpSpec = node.fpSpec or specOf[ns.Number(node.posX, 0)]
	end
	return nodes, rowOf, names
end

---------------------------------------------------------------------------
-- Preview UI: overlay matching Blizzard's Camelot talent window 1:1.
---------------------------------------------------------------------------
local function AddTraitRankInfo(entryID, spellID, rank)
	if entryID and GameTooltip.AppendInfo then
		local before = GameTooltip.NumLines and GameTooltip:NumLines() or 0
		local ok = pcall(GameTooltip.AppendInfo, GameTooltip, "GetTraitEntry", entryID, rank)
		local after = GameTooltip.NumLines and GameTooltip:NumLines() or 0
		if ok and after > before then
			return true
		end
	end
	local desc = entryID and RankDescription(entryID, rank)
	if not desc and spellID and C_Spell and C_Spell.GetSpellDescription then
		local ok, text = pcall(C_Spell.GetSpellDescription, spellID)
		if ok and type(text) == "string" and text ~= "" and not ns.Secret(text) then
			desc = text
		end
	end
	if desc then
		GameTooltip_AddHighlightLine(GameTooltip, desc, true)
		return true
	end
	return false
end

local function ShowPreviewTooltip(button)
	local nodeID = button.nodeID
	if not (nodeID and (previewClass or P.IsEditMode())) then
		return
	end
	local frame = TalentsFrame()
	local configID = P.ActiveConfigID(frame)
	if not configID then
		return
	end
	local nodes, rowOf, names = TreeState(frame, configID)
	local node = nodes[nodeID]
	if not node then
		return
	end
	local plan = CurrentPlan()
	local learned = previewClass and 0 or (node.ranksPurchased or 0)
	local planned = math.max(learned, plan[nodeID] or 0)
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip:SetText(names[nodeID] or ("Talent " .. nodeID), 1, 1, 1)
	local rankLine = L.TALENTS_PLAN_RANK:format(planned, node.maxRanks)
	if learned > 0 then
		rankLine = rankLine .. " " .. L.TALENTS_PLAN_LEARNED_TAG:format(learned)
	end
	GameTooltip_AddColoredLine(GameTooltip, rankLine, PLAN_COLOR)
	local entryID = node.fpEntryID or (node.activeEntry and node.activeEntry.entryID) or (node.entryIDs and node.entryIDs[1])
	if entryID or node.fpSpellID then
		if planned > 0 then
			GameTooltip_AddBlankLineToTooltip(GameTooltip)
			AddTraitRankInfo(entryID, node.fpSpellID, planned)
			if planned < node.maxRanks then
				GameTooltip_AddBlankLineToTooltip(GameTooltip)
				GameTooltip_AddNormalLine(GameTooltip, L.TALENTS_CLASS_PREVIEW_NEXT_RANK)
				AddTraitRankInfo(entryID, node.fpSpellID, planned + 1)
			end
		else
			GameTooltip_AddBlankLineToTooltip(GameTooltip)
			AddTraitRankInfo(entryID, node.fpSpellID, 1)
		end
	end
	if planned > learned and Talents.db.planNext then
		local levels = ns.TalentOrder.LevelTexts(PlanOrder(nodes, rowOf, names, plan))[nodeID]
		if levels then
			GameTooltip_AddBlankLineToTooltip(GameTooltip)
			GameTooltip_AddColoredLine(GameTooltip, L.TALENTS_PLAN_LEVELS:format(levels), PLAN_COLOR)
		end
	end
	local notes = {}
	if planned + 1 <= node.maxRanks then
		local problem = CheckNode(nodes, rowOf, names, plan, node, planned + 1)
		if problem then
			notes[#notes + 1] = problem
		end
	end
	if P.blocked and P.blocked.nodeID == nodeID and P.blocked.text ~= notes[1] then
		notes[#notes + 1] = P.blocked.text
	end
	if #notes > 0 then
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		for _, note in ipairs(notes) do
			GameTooltip_AddColoredLine(GameTooltip, L.TALENTS_PLAN_NOTE:format(note), P.WARN_COLOR, true)
		end
	end
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	GameTooltip:AddLine(L.TALENTS_CLASS_PREVIEW_CLICK_HINT, 0.7, 0.7, 0.7, true)
	GameTooltip:Show()
end

local function HandlePreviewEdit(button, input)
	if IsControlKeyDown() or not (Talents.db.enabled and Talents.db.planner and (previewClass or P.IsEditMode())) then
		return
	end
	local action
	if input == "LeftButton" then
		action = IsShiftKeyDown() and "max" or "add"
	elseif input == "RightButton" then
		action = IsShiftKeyDown() and "clear" or "remove"
	elseif input == "WheelUp" then
		action = "add"
	elseif input == "WheelDown" then
		action = "remove"
	else
		return
	end
	local nodeID = button.nodeID
	local frame = TalentsFrame()
	local configID = P.ActiveConfigID(frame)
	if not (nodeID and configID) then
		return
	end
	local nodes, rowOf, names = TreeState(frame, configID)
	local node = nodes[nodeID]
	if not node then
		return
	end
	P.blocked = nil
	local changed, problem = P.ApplyNodeAction(nodes, rowOf, names, node, action)
	if not changed then
		if problem then
			P.blocked = { nodeID = nodeID, text = problem }
			ShowPreviewTooltip(button)
		end
		return
	end
	QueuePlanUpdate()
	if GameTooltip:GetOwner() == button then
		ShowPreviewTooltip(button)
	end
end

local OnPreviewButtonClick = ns.Measured("Talents: preview click", HandlePreviewEdit)
local OnPreviewButtonWheel = ns.Measured("Talents: preview wheel", function(button, delta)
	HandlePreviewEdit(button, delta > 0 and "WheelUp" or "WheelDown")
end)

local function CreatePreviewHeader(parent)
	local header = CreateFrame("Frame", nil, parent)
	header:SetSize(48, 48)
	header.Icon = header:CreateTexture(nil, "BORDER")
	header.Icon:SetSize(36, 36)
	header.Icon:SetPoint("CENTER", -3, 3)
	if header.CreateMaskTexture then
		local mask = header:CreateMaskTexture()
		mask:SetTexture([[Interface\CharacterFrame\TempPortraitAlphaMask]], "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetSize(40, 40)
		mask:SetPoint("CENTER", -2, 2)
		header.Icon:AddMaskTexture(mask)
	end
	header.Name = header:CreateFontString(nil, "OVERLAY", "GameFontWhiteLarge")
	header.Name:SetPoint("LEFT", 54, 2)
	header.MainRing = header:CreateTexture(nil, "OVERLAY")
	header.MainRing:SetAtlas("Talents-Main-Ring-c60", true)
	header.MainRing:SetPoint("CENTER", header.Icon, "CENTER", 0, 0)
	header.TextBackground = header:CreateTexture(nil, "OVERLAY")
	header.TextBackground:SetAtlas("talents-main-ring-box-c60", true)
	header.TextBackground:SetPoint("CENTER", 14, -12)
	header.Text = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	header.Text:SetPoint("CENTER", header.TextBackground, "CENTER", 0, 0)
	header.Divider = header:CreateTexture(nil, "OVERLAY")
	header.Divider:SetAtlas("Talents-small-divider-c60", true)
	header.Divider:SetPoint("BOTTOM", header, "BOTTOM", 60, -20)
	return header
end

-- Matches Blizzard's TalentButtonArtTemplate (Blizzard_SharedTalentUI/Blizzard_TalentButtonArt.xml)
-- plus ForeverPlus's own blue planner overlay (Modules/TalentsPlanner.lua).
local function CreatePreviewButton(parent)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(40, 40)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	if button.EnableMouseWheel then
		button:EnableMouseWheel(true)
	end

	button.Shadow = button:CreateTexture(nil, "BACKGROUND")
	button.Shadow:SetPoint("CENTER")

	button.Icon = button:CreateTexture(nil, "BORDER", nil, 0)
	button.Icon:SetSize(36, 36)
	button.Icon:SetPoint("CENTER")

	button.DisabledOverlay = button:CreateTexture(nil, "BORDER", nil, 1)
	button.DisabledOverlay:SetSize(36, 36)
	button.DisabledOverlay:SetPoint("CENTER")
	button.DisabledOverlay:SetColorTexture(0, 0, 0, 1)
	button.DisabledOverlay:Hide()

	if button.CreateMaskTexture then
		button.CircleMask = button:CreateMaskTexture()
		button.CircleMask:SetSize(36, 36)
		button.CircleMask:SetPoint("CENTER", button.Icon, "CENTER")
		button.CircleMask:SetAtlas(ART_CIRCLE.mask, false)
	end

	button.StateBorder = button:CreateTexture(nil, "ARTWORK", nil, 0)
	button.StateBorder:SetPoint("CENTER")

	button.StateBorderHover = button:CreateTexture(nil, "ARTWORK", nil, 1)
	button.StateBorderHover:SetPoint("CENTER")
	button.StateBorderHover:SetBlendMode("ADD")
	button.StateBorderHover:SetAlpha(0.55)
	button.StateBorderHover:Hide()

	local ok, spendText = pcall(button.CreateFontString, button, nil, "OVERLAY", "SystemFont16_Shadow_ThickOutline")
	button.SpendText = ok and spendText or button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	button.SpendText:SetPoint("BOTTOM", button, "BOTTOM", 11, 4)
	button.SpendText:SetJustifyH("CENTER")

	-- Compact muted pill in the bottom-left corner for opt-in level ranges (clear of SpendText and next row).
	local levelBadge = P.CreateBackdropFrame("Frame", button)
	levelBadge:SetSize(18, 13)
	levelBadge:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", -4, -3)
	levelBadge:SetFrameLevel(ns.Number(button:GetFrameLevel(), 0) + 6)
	P.ApplyBackdrop(levelBadge, P.PILL_BACKDROP, 0.06, 0.07, 0.10, 0.88, 0.48, 0.56, 0.70, 0.72)
	levelBadge:Hide()
	button.LevelBadge = levelBadge

	button.Level = levelBadge:CreateFontString(nil, "OVERLAY", "GameFontHighlightExtraSmall")
	button.Level:SetPoint("CENTER", levelBadge, "CENTER", 0, 0)
	button.Level:SetTextColor(P.LEVEL_COLOR:GetRGB())

	button:SetScript("OnClick", OnPreviewButtonClick)
	if button.SetScript then
		button:SetScript("OnMouseWheel", OnPreviewButtonWheel)
	end
	button:SetScript("OnEnter", ns.Measured("Talents: preview tooltip", function(self)
		self.StateBorderHover:Show()
		ShowPreviewTooltip(self)
	end))
	button:SetScript("OnLeave", function(self)
		self.StateBorderHover:Hide()
		GameTooltip_Hide()
	end)
	return button
end

local function ApplyButtonShape(button, isSquare)
	if button.isSquare == isSquare then
		return
	end
	button.isSquare = isSquare
	local art = isSquare and ART_SQUARE or ART_CIRCLE
	button.Shadow:SetAtlas(art.shadow, true)
	if isSquare then
		button.Icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		if button.CircleMask and button.Icon.RemoveMaskTexture then
			button.Icon:RemoveMaskTexture(button.CircleMask)
			button.DisabledOverlay:RemoveMaskTexture(button.CircleMask)
		end
	else
		button.Icon:SetTexCoord(0, 1, 0, 1)
		if button.CircleMask and button.Icon.AddMaskTexture then
			button.Icon:AddMaskTexture(button.CircleMask)
			button.DisabledOverlay:AddMaskTexture(button.CircleMask)
		end
	end
end

local function CreatePreviewEdge(parent)
	local edge = {}
	edge.Line = parent:CreateLine(nil, "ARTWORK")
	edge.Line:SetThickness(6)
	edge.ArrowHead = parent:CreateTexture(nil, "OVERLAY")
	return edge
end

local function EnsurePreviewFrame(talentsFrame)
	if previewFrame and previewFrame:GetParent() == talentsFrame then
		return previewFrame
	end
	local baseLevel = math.max(1020, ns.Number(talentsFrame:GetFrameLevel(), 0) + 1015)
	local frame = CreateFrame("Frame", nil, talentsFrame)
	frame:SetAllPoints(talentsFrame)
	frame:SetFrameLevel(baseLevel)
	frame:EnableMouse(true)

	-- Background & class art match Camelot/ClassTalents/Blizzard_ClassTalentsFrame.xml.
	frame.Background = frame:CreateTexture(nil, "BACKGROUND", nil, 0)
	if talentsFrame.Background then
		frame.Background:SetAllPoints(talentsFrame.Background)
	else
		frame.Background:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT")
		frame.Background:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT")
		frame.Background:SetHeight(701)
	end
	frame.Background:SetAtlas("Talents-Background-c60")

	frame.ClassBackground = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
	if talentsFrame.ClassBackground then
		frame.ClassBackground:SetAllPoints(talentsFrame.ClassBackground)
	else
		frame.ClassBackground:SetPoint("TOPLEFT", frame.Background, "TOPLEFT", 0, -70)
		frame.ClassBackground:SetPoint("BOTTOMRIGHT", frame.Background, "BOTTOMRIGHT", 0, 36)
	end

	-- Inner gold border & 3-tree dividers (Camelot/ClassTalents/Blizzard_ClassTalentsFrame.xml:314-341).
	frame.BorderLayer = CreateFrame("Frame", nil, frame)
	frame.BorderLayer:SetAllPoints()
	frame.BorderLayer:SetFrameLevel(baseLevel + 1)

	frame.BackgroundBorder = frame.BorderLayer:CreateTexture(nil, "OVERLAY", nil, 0)
	frame.BackgroundBorder:SetAtlas("Talents-inner-frame-c60", false)
	frame.BackgroundBorder:SetPoint("TOPLEFT", frame.ClassBackground, "TOPLEFT", -2, 4)
	frame.BackgroundBorder:SetPoint("BOTTOMRIGHT", frame.ClassBackground, "BOTTOMRIGHT", 2, -4)

	frame.DividerHorizontalLeft = frame.BorderLayer:CreateTexture(nil, "OVERLAY", nil, 1)
	frame.DividerHorizontalLeft:SetAtlas("Talents-divider-left-c60", true)
	frame.DividerHorizontalLeft:SetPoint("RIGHT", frame.BackgroundBorder, "CENTER")
	frame.DividerHorizontalLeft:SetPoint("TOP", frame.BackgroundBorder, "TOP", 0, -4)

	frame.DividerHorizontalRight = frame.BorderLayer:CreateTexture(nil, "OVERLAY", nil, 1)
	frame.DividerHorizontalRight:SetAtlas("Talents-divider-right-c60", true)
	frame.DividerHorizontalRight:SetPoint("LEFT", frame.BackgroundBorder, "CENTER")
	frame.DividerHorizontalRight:SetPoint("TOP", frame.BackgroundBorder, "TOP", 0, -4)

	frame.DividerVerticalLeft = frame.BorderLayer:CreateTexture(nil, "OVERLAY", nil, 1)
	frame.DividerVerticalLeft:SetAtlas("Talents-divider-vertical-c60", true)
	frame.DividerVerticalLeft:SetPoint("TOP", frame.DividerHorizontalLeft, "CENTER", 95, -60)

	frame.DividerVerticalRight = frame.BorderLayer:CreateTexture(nil, "OVERLAY", nil, 1)
	frame.DividerVerticalRight:SetAtlas("Talents-divider-vertical-c60", true)
	frame.DividerVerticalRight:SetPoint("TOP", frame.DividerHorizontalRight, "CENTER", -95, -60)

	frame.Canvas = CreateFrame("Frame", nil, frame)
	if talentsFrame.ButtonsParent then
		frame.Canvas:SetAllPoints(talentsFrame.ButtonsParent)
	else
		frame.Canvas:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
		frame.Canvas:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 40)
	end
	frame.Canvas:SetFrameLevel(baseLevel + 2)

	frame.EdgeLayer = CreateFrame("Frame", nil, frame.Canvas)
	frame.EdgeLayer:SetAllPoints()
	frame.EdgeLayer:SetFrameLevel(baseLevel + 3)

	frame.ButtonLayer = CreateFrame("Frame", nil, frame.Canvas)
	frame.ButtonLayer:SetAllPoints()
	frame.ButtonLayer:SetFrameLevel(baseLevel + 5)

	frame.HeaderLayer = CreateFrame("Frame", nil, frame)
	frame.HeaderLayer:SetAllPoints()
	frame.HeaderLayer:SetFrameLevel(baseLevel + 6)

	frame.Headers = {}
	for i = 1, 3 do
		local header = CreatePreviewHeader(frame.HeaderLayer)
		header:SetPoint("CENTER", frame.BackgroundBorder, "TOPLEFT",
			TREE_HEADER_OFFSET_X + ((i - 1) * TREE_HEADER_SPACING_X), TREE_HEADER_OFFSET_Y)
		frame.Headers[i] = header
	end

	frame.Banner = frame.HeaderLayer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	frame.Banner:SetPoint("BOTTOM", frame, "BOTTOM", 0, 14)

	frame.Buttons = {}
	frame.Edges = {}
	frame:Hide()
	previewFrame = frame
	return frame
end

function P.UpdatePreview(talentsFrame, nodes, levels, plan)
	local frame = EnsurePreviewFrame(talentsFrame)
	local activeClass = previewClass or playerClass
	local activeTreeID = previewClass and previewTreeID or P.ActiveTreeID(talentsFrame)
	local classInfo = CLASS_BY_FILE[activeClass]
	if classInfo and classInfo.bg then
		frame.ClassBackground:SetAtlas(classInfo.bg)
	end

	if previewClass then
		local color = ClassColor(previewClass)
		frame.Banner:SetText(L.TALENTS_CLASS_PREVIEW_BANNER:format(
			color:WrapTextInColorCode(LocalizedClassName(previewClass)),
			L.TALENTS_CLASS_PREVIEW_CLICK_HINT
		))
	else
		frame.Banner:SetText(L.TALENTS_PLAN_EDIT_HINT)
	end

	-- Count effective planned points per tree for the 3 headers.
	local perTree = { 0, 0, 0 }
	for nodeID, node in pairs(nodes) do
		local tree = GroupOf(node)
		if tree and perTree[tree] ~= nil then
			local learned = previewClass and 0 or (node.ranksPurchased or 0)
			perTree[tree] = perTree[tree] + math.max(learned, plan[nodeID] or 0)
		end
	end

	local displayInfos = {}
	if activeTreeID and C_Traits and C_Traits.GetGroupDisplayInfoByTreeID then
		for _, info in ipairs(C_Traits.GetGroupDisplayInfoByTreeID(activeTreeID) or {}) do
			displayInfos[#displayInfos + 1] = info
		end
		table.sort(displayInfos, function(a, b)
			return (a.orderIndex or 0) < (b.orderIndex or 0)
		end)
	end
	for i = 1, 3 do
		local header = frame.Headers[i]
		local info = displayInfos[i]
		if info then
			header.Name:SetText(info.displayName or "")
			if info.icon then
				header.Icon:SetTexture(info.icon)
			end
			header.Text:SetText(perTree[i] or 0)
			header:Show()
		else
			header:Hide()
		end
	end

	local offsetX, offsetY = DEFAULT_PAN_X, DEFAULT_PAN_Y
	if talentsFrame.GetPanOffset then
		local px, py = talentsFrame:GetPanOffset()
		if type(px) == "number" and type(py) == "number" then
			offsetX, offsetY = px, py
		end
	end
	local buttonSize = (talentsFrame.GetButtonSize and talentsFrame:GetButtonSize()) or 40

	-- Sort nodeIDs deterministically for stable button reuse.
	local nodeList = {}
	for nodeID in pairs(nodes) do
		nodeList[#nodeList + 1] = nodeID
	end
	table.sort(nodeList)

	local configID = P.ActiveConfigID(talentsFrame)
	local _, rowOf, names = TreeState(talentsFrame, configID)
	local buttonByNode, posByNode, stateByNode = {}, {}, {}
	for index, nodeID in ipairs(nodeList) do
		local node = nodes[nodeID]
		local button = frame.Buttons[index]
		if not button then
			button = CreatePreviewButton(frame.ButtonLayer)
			frame.Buttons[index] = button
		end
		button.nodeID = nodeID
		button:SetSize(buttonSize, buttonSize)
		button:ClearAllPoints()
		local x = (ns.Number(node.posX, 0) / 10) - offsetX
		local y = (-ns.Number(node.posY, 0) / 10) + offsetY
		button:SetPoint("CENTER", frame.Canvas, "TOPLEFT", x, y)
		button.Icon:SetTexture(node.fpIcon or [[Interface\Icons\INV_Misc_QuestionMark]])
		ApplyButtonShape(button, node.fpSquare and true or false)

		local art = node.fpSquare and ART_SQUARE or ART_CIRCLE
		local learned = previewClass and 0 or (node.ranksPurchased or 0)
		local planned = math.max(learned, plan[nodeID] or 0)
		local canAdd = planned < node.maxRanks and CheckNode(nodes, rowOf, names, plan, node, planned + 1) == nil
		local borderAtlas
		if planned >= node.maxRanks then
			borderAtlas = art.yellow
			button.Icon:SetDesaturated(false)
			button.DisabledOverlay:Hide()
			button.SpendText:SetText(tostring(planned))
			button.SpendText:SetTextColor(1, 0.82, 0)
			stateByNode[nodeID] = "maxed"
		elseif planned > 0 then
			borderAtlas = art.green
			button.Icon:SetDesaturated(false)
			button.DisabledOverlay:Hide()
			button.SpendText:SetText(tostring(planned))
			button.SpendText:SetTextColor(0.1, 1, 0.1)
			stateByNode[nodeID] = "selectable"
		elseif canAdd then
			borderAtlas = art.green
			button.Icon:SetDesaturated(false)
			button.DisabledOverlay:Hide()
			button.SpendText:SetText("0")
			button.SpendText:SetTextColor(0.1, 1, 0.1)
			stateByNode[nodeID] = "selectable"
		else
			borderAtlas = art.locked
			button.Icon:SetDesaturated(true)
			button.DisabledOverlay:SetAlpha(0.55)
			button.DisabledOverlay:Show()
			button.SpendText:SetText("")
			stateByNode[nodeID] = "gated"
		end
		button.StateBorder:SetAtlas(borderAtlas, true)
		button.StateBorderHover:SetAtlas(borderAtlas, true)
		local short = planned > learned and P.CompactLevelText(levels and levels[nodeID]) or ""
		if short ~= "" then
			button.Level:SetText(short)
			local lw = button.Level.GetUnboundedStringWidth and ns.Number(button.Level:GetUnboundedStringWidth(), 0) or 0
			if lw <= 0 then
				lw = ns.Number(button.Level:GetStringWidth(), 14)
			end
			button.LevelBadge:SetWidth(math.max(18, math.ceil(lw) + 8))
			button.LevelBadge:Show()
		else
			button.Level:SetText("")
			button.LevelBadge:Hide()
		end
		button:Show()
		buttonByNode[nodeID] = button
		posByNode[nodeID] = { x = x, y = y }
	end
	for index = #nodeList + 1, #frame.Buttons do
		frame.Buttons[index]:Hide()
		frame.Buttons[index].nodeID = nil
	end

	-- Draw native Blizzard dependency arrows (talents-arrow-line-* & talents-arrow-head-*).
	local edgeIndex = 0
	if frame.EdgeLayer.CreateLine then
		local half = (buttonSize / 2) * 1.15
		for _, nodeID in ipairs(nodeList) do
			local source = nodes[nodeID]
			local fromBtn = buttonByNode[nodeID]
			local fromPos = posByNode[nodeID]
			for _, edgeInfo in ipairs(source.visibleEdges or {}) do
				local targetID = edgeInfo.targetNode
				local toBtn = buttonByNode[targetID]
				local toPos = posByNode[targetID]
				if fromBtn and toBtn and fromPos and toPos then
					edgeIndex = edgeIndex + 1
					local edge = frame.Edges[edgeIndex]
					if not edge then
						edge = CreatePreviewEdge(frame.EdgeLayer)
						frame.Edges[edgeIndex] = edge
					end
					local angle = math.atan2(fromPos.y - toPos.y, fromPos.x - toPos.x)
					local xOffset = math.cos(angle) * half
					local yOffset = math.sin(angle) * half
					local srcLearned = previewClass and 0 or (source.ranksPurchased or 0)
					local active = math.max(srcLearned, plan[nodeID] or 0) >= source.maxRanks
					local targetGated = stateByNode[targetID] == "gated"
					local suffix = active and "yellow" or (targetGated and "locked" or "gray")
					edge.Line:SetAtlas("talents-arrow-line-" .. suffix, false)
					edge.Line:SetStartPoint("CENTER", fromBtn, 0, 0)
					edge.Line:SetEndPoint("CENTER", toBtn, xOffset, yOffset)
					edge.Line:Show()
					edge.ArrowHead:SetAtlas("talents-arrow-head-" .. suffix, true)
					edge.ArrowHead:ClearAllPoints()
					edge.ArrowHead:SetPoint("CENTER", toBtn, xOffset, yOffset)
					edge.ArrowHead:SetRotation(angle - (math.pi / 2))
					edge.ArrowHead:Show()
				end
			end
		end
	end
	for index = edgeIndex + 1, #frame.Edges do
		frame.Edges[index].Line:Hide()
		frame.Edges[index].ArrowHead:Hide()
	end

	frame:Show()
end

---------------------------------------------------------------------------
-- Class switcher button & menu on P.planBar
---------------------------------------------------------------------------
local UMLAUT_FOLD = { ["Ä"] = "Ae", ["Ö"] = "Oe", ["Ü"] = "Ue", ["ä"] = "ae", ["ö"] = "oe", ["ü"] = "ue", ["ß"] = "ss" }

local function SortKey(text)
	return tostring(text or ""):gsub("\195[\132\150\156\159\164\182\188]", UMLAUT_FOLD):lower()
end

function P.ShowClassMenu(owner)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(L.TALENTS_CLASS_SWITCH)
		local sorted = {}
		for _, info in ipairs(CLASSES) do
			sorted[#sorted + 1] = { file = info.file, name = LocalizedClassName(info.file) }
		end
		table.sort(sorted, function(a, b)
			return SortKey(a.name) < SortKey(b.name)
		end)
		local activeClass = P.ViewingClass()
		for _, item in ipairs(sorted) do
			local label = ClassColor(item.file):WrapTextInColorCode(item.name)
			if item.file == playerClass then
				label = label .. " " .. L.TALENTS_CLASS_OWN_TAG
			end
			ns.CreateMenuRadio(root, label, function()
				return activeClass == item.file
			end, function()
				P.SetPreviewClass(item.file)
			end)
		end
	end)
end

function P.UpdateClassButton(planner)
	local bar = P.planBar
	if not (bar and bar.Class) then
		return 0
	end
	local show = planner and Talents.db.classSwitch and true or false
	bar.Class:SetShown(show)
	bar.Menu:ClearAllPoints()
	if not show then
		bar.Menu:SetPoint("LEFT", bar, "LEFT", 0, 0)
		return 0
	end
	local viewClass, viewName = P.ViewingClass()
	bar.Class:SetText(ClassColor(viewClass):WrapTextInColorCode(viewName or viewClass))
	local width = P.ButtonFitWidth and P.ButtonFitWidth(bar.Class, 72) or math.max(72, ns.Number(bar.Class:GetTextWidth(), 60) + 24)
	bar.Class:SetWidth(width)
	bar.Menu:SetPoint("LEFT", bar.Class, "RIGHT", 4, 0)
	return width + 4
end

-- Exposed for tests.
Talents.SetPreviewClass = P.SetPreviewClass
Talents.ViewingClass = P.ViewingClass
Talents.IsPreviewing = P.IsPreviewing
Talents.CLASSES = CLASSES
