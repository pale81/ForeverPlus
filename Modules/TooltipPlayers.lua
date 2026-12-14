-- Tooltip: Players in the tooltip: name and class in class colour
local _, ns = ...
local L = ns.L
local Tooltip = ns:GetModule("Tooltip")
local P = ns.TooltipPrivate
local AddUnitPrice, ApplyNameColor, ColorBorder, IsSecretData = P.AddUnitPrice, P.ApplyNameColor, P.ColorBorder, P.IsSecretData
local Layout, Secret, WithQuestIcon = P.Layout, P.Secret, P.WithQuestIcon

---------------------------------------------------------------------------
-- Players in the tooltip: name and class in class colour
---------------------------------------------------------------------------
local function ClassColorTooltip(tooltip)
	if not Tooltip.db.classColors or tooltip:IsForbidden() or tooltip ~= GameTooltip then
		return
	end
	local _, unit = tooltip:GetUnit()
	if not unit or Secret(unit) or not UnitIsPlayer(unit) then
		return
	end
	local className, classFile = UnitClass(unit)
	local color = classFile and not Secret(classFile) and C_ClassColor.GetClassColor(classFile)
	if not color then
		return
	end
	local first = GameTooltipTextLeft1
	if first then
		first:SetTextColor(color:GetRGB())
	end
	if not className or Secret(className) then
		return
	end
	for i = 2, tooltip:NumLines() do
		local line = _G["GameTooltipTextLeft" .. i]
		local text = line and line:GetText()
		if text and not Secret(text) then
			local from, to = text:find(className, 1, true)
			if from then
				line:SetText(text:sub(1, from - 1) .. color:WrapTextInColorCode(className) .. text:sub(to + 1))
				break
			end
		end
	end
end

-- The name over the cursor takes the colour of the first tooltip line, so pets
-- and other units whose colour the game decides while it builds the tooltip match it.
local function SyncHoverColor(tooltip, data)
	if not P.hover or not P.hover:IsShown() or P.hover.object or tooltip ~= GameTooltip or tooltip:IsForbidden() then
		return
	end
	local _, unit = tooltip:GetUnit()
	if not unit or Secret(unit) then
		return
	end
	local same = UnitIsUnit(unit, "mouseover")
	if Secret(same) or not same then
		return
	end
	-- Tooltip updates also remove the icon when this unit's objectives become complete.
	if Tooltip.db.questIcon then
		Layout(P.hover, data)
	end
	local first = GameTooltipTextLeft1
	if first then
		local r, g, b = first:GetTextColor()
		if r and g and b then
			ApplyNameColor(P.hover, r, g, b)
		end
	end
end

---------------------------------------------------------------------------
-- Talent tree of players: after the class in the tooltip, as a symbol before the name over the cursor (option).
-- One's own from the active talents; others from an inspection, asked for while pointing at them (out of combat,
-- not while the inspect window is open, at most every 1.5 s), kept per player for the session.
---------------------------------------------------------------------------
Tooltip.trees = {} -- GUID -> { name =, icon = }
local INSPECT_GAP = 1.5
local inspect = { last = -INSPECT_GAP, guid = nil }

-- The line with the class gets the tree: "Stufe 20 Krieger" -> "Stufe 20 Krieger (Waffen)".
function Tooltip.WithTree(text, className, tree)
	local from, to = text:find(className, 1, true)
	if not from or text:find(tree, to + 1, true) then
		return nil
	end
	return text:sub(1, to) .. " (" .. tree .. ")" .. text:sub(to + 1)
end

function Tooltip.TreeOf(unit)
	local own = UnitIsUnit(unit, "player")
	if own and not Secret(own) then
		local name, icon = ns.TalentTreeOf(nil)
		return name and { name = name, icon = icon } or nil
	end
	local guid = UnitGUID(unit)
	if type(guid) ~= "string" or Secret(guid) then
		return nil
	end
	if Tooltip.trees[guid] then
		return Tooltip.trees[guid]
	end
	local canInspect = CanInspect and CanInspect(unit)
	if not InCombatLockdown() and canInspect and not Secret(canInspect) and not (InspectFrame and InspectFrame:IsShown())
		and GetTime() - inspect.last >= INSPECT_GAP then
		inspect.last, inspect.guid = GetTime(), guid
		NotifyInspect(unit)
	end
end

local function AddTree(tooltip, unit)
	if not Tooltip.db.talentTree then
		return
	end
	local tree = Tooltip.TreeOf(unit)
	local className = UnitClass(unit)
	if not tree or not className or Secret(className) then
		return
	end
	for i = 2, tooltip:NumLines() do
		local line = _G["GameTooltipTextLeft" .. i]
		local text = line and line:GetText()
		if text and not Secret(text) then
			local changed = Tooltip.WithTree(text, className, tree.name)
			if changed or text:find(className, 1, true) then
				if changed then
					line:SetText(changed)
				end
				return
			end
		end
	end
end

local function TreeTooltip(tooltip)
	if tooltip:IsForbidden() or tooltip ~= GameTooltip then
		return
	end
	local _, unit = tooltip:GetUnit()
	if not unit or Secret(unit) then
		return
	end
	local isPlayer = UnitIsPlayer(unit)
	if isPlayer and not Secret(isPlayer) then
		AddTree(tooltip, unit)
	end
end

local function OnInspectReady(_, _, guid)
	if not guid or Secret(guid) or guid ~= inspect.guid then
		return
	end
	inspect.guid = nil
	local configID = Constants and Constants.TraitConsts and Constants.TraitConsts.INSPECT_TRAIT_CONFIG_ID or -1
	local name, icon = ns.TalentTreeOf(configID)
	if name then
		Tooltip.trees[guid] = { name = name, icon = icon }
	end
	if ClearInspectPlayer and not (InspectFrame and InspectFrame:IsShown()) then
		ClearInspectPlayer()
	end
	-- The tooltip and the name over the cursor of that player show it at once.
	local mouseGuid = UnitGUID("mouseover")
	if name and not Secret(mouseGuid) and mouseGuid == guid then
		local _, unit = GameTooltip:GetUnit()
		if unit and not Secret(unit) then
			AddTree(GameTooltip, unit)
			GameTooltip:Show()
		end
		if P.hover and P.hover:IsShown() and not P.hover.object then
			Layout(P.hover)
		end
	end
end
Tooltip.OnInspectReady = OnInspectReady

local targetSourceGUID, lastTargetName, targetLine
local targetCheckElapsed = 0

local function IsWorldUnitTooltip(tooltip)
	local info = tooltip:GetPrimaryTooltipInfo()
	if IsSecretData(info) or not info or Secret(info.getterName) or info.getterName ~= "GetWorldCursor" then
		return false
	end
	local data = info.tooltipData
	return not IsSecretData(data) and data and not Secret(data.type) and data.type == Enum.TooltipDataType.Unit
end

local function UnitTargetName(guid)
	local unit = UnitTokenFromGUID(guid)
	if Secret(unit) or type(unit) ~= "string" then
		return
	end
	local target = unit .. "target"
	local exists = UnitExists(target)
	if Secret(exists) or not exists then
		return
	end
	local name = ns.RoleplayUnitLabel(target) or UnitName(target)
	if not Secret(name) and type(name) == "string" and name ~= "" then
		return name
	end
end

local function AddUnitTarget(tooltip, data)
	if tooltip ~= GameTooltip or tooltip:IsForbidden() or IsSecretData(data) then
		return
	end
	local guid = data and data.guid
	if Secret(guid) or type(guid) ~= "string" then
		return
	end
	-- Unit frames rebuild their own tooltips, including instructions outside the tooltip data.
	targetSourceGUID = IsWorldUnitTooltip(tooltip) and guid or nil
	if not Tooltip.db.unitTarget then
		return
	end
	lastTargetName = UnitTargetName(guid)
	if lastTargetName then
		local gold = NORMAL_FONT_COLOR
		tooltip:AddDoubleLine(L.TOOLTIP_UNIT_TARGET_LABEL, lastTargetName, gold.r, gold.g, gold.b, 1, 1, 1)
		targetLine = tooltip:NumLines()
	end
end

function P.ClearUnitTarget()
	targetSourceGUID, lastTargetName, targetLine, targetCheckElapsed = nil, nil, nil, 0
end

function P.HideUnitTarget(tooltip)
	if targetLine and not tooltip:IsForbidden() and targetLine <= tooltip:NumLines() then
		local left, right = tooltip:GetLeftLine(targetLine), tooltip:GetRightLine(targetLine)
		local label, name = left:GetText(), right:GetText()
		if not Secret(label) and not Secret(name) and label == L.TOOLTIP_UNIT_TARGET_LABEL and name == lastTargetName then
			left:SetText("")
			right:SetText("")
		end
	end
	targetLine, lastTargetName = nil, nil
end

function P.RefreshUnitTarget(tooltip)
	if not tooltip:IsForbidden() and IsWorldUnitTooltip(tooltip) then
		ns.RefreshGameTooltip()
	end
end

function P.HasUnitTarget()
	return targetSourceGUID ~= nil
end

function P.UpdateUnitTarget(tooltip, elapsed)
	if not targetSourceGUID or not Tooltip.db.unitTarget or tooltip:IsForbidden() then
		return
	end
	targetCheckElapsed = targetCheckElapsed + elapsed
	if targetCheckElapsed < 0.2 then
		return
	end
	targetCheckElapsed = 0
	if not IsWorldUnitTooltip(tooltip) then
		P.ClearUnitTarget()
		return
	end
	local name = UnitTargetName(targetSourceGUID)
	if name ~= lastTargetName then
		-- The refresh may be refused if the tooltip has become restricted.
		P.HideUnitTarget(tooltip)
		ns.RefreshGameTooltip()
		if name and not lastTargetName then
			targetCheckElapsed = -0.8 -- Retry without scanning a restricted tooltip five times a second.
		end
	end
end

local function OnUnitTooltip(tooltip, data)
	if tooltip == GameTooltip and not tooltip:IsForbidden() then
		local _, unit = tooltip:GetUnit()
		local first = GameTooltipTextLeft1
		if first then
			local name = first:GetText()
			local marked = WithQuestIcon(ns.RoleplayUnitLabel(unit) or name, unit, data)
			if not Secret(name) and marked ~= name then
				first:SetText(marked)
			end
		end
	end
	ClassColorTooltip(tooltip)
	SyncHoverColor(tooltip, data)
	TreeTooltip(tooltip)
	AddUnitTarget(tooltip, data)
end

-- Maximum stack size of stackable items (a section of the extra block).
ns.AddItemSection(10, function(data)
	if not Tooltip.db.stackSize then
		return
	end
	local itemID = data and data.id
	if type(itemID) ~= "number" or Secret(itemID) then
		return
	end
	local stackSize = select(8, C_Item.GetItemInfo(itemID))
	if type(stackSize) == "number" and stackSize > 1 then
		return { { left = L.TOOLTIP_STACK_SIZE, right = tostring(stackSize),
			lc = { NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b }, rc = { 1, 1, 1 } } }
	end
end, "summary")

-- The thin line the game uses to separate tooltip blocks (as in its social tooltips).
function ns.AddTooltipSeparator(tooltip)
	tooltip:AddLine(" ", 0, 0, 0, true)
	if tooltip.AddTexture and Enum.TooltipTextureAnchor then
		tooltip:AddTexture("Interface\\Common\\UI-TooltipDivider-Transparent", {
			height = 10, anchor = Enum.TooltipTextureAnchor.All, margin = { left = 0, right = 0, top = -2, bottom = -2 },
		})
	end
end

local function AddItemLines(tooltip, lines, hasPrevious, sameGroup)
	if not lines or #lines == 0 then return hasPrevious end
	if hasPrevious then
		if not sameGroup then
			GameTooltip_AddBlankLineToTooltip(tooltip)
		end
	else
		ns.AddTooltipSeparator(tooltip)
	end
	for _, line in ipairs(lines) do
		local lc, rc = line.lc or { 1, 1, 1 }, line.rc or { 0.8, 0.8, 0.8 }
		if line.right then
			tooltip:AddDoubleLine(line.left, line.right, lc[1], lc[2], lc[3], rc[1], rc[2], rc[3], line.wrap, line.indent)
		else
			tooltip:AddLine(line.left, lc[1], lc[2], lc[3], line.wrap, line.indent)
		end
	end
	return true
end

-- Shift-only BuffAdvisor info on Rogue poisons and Warrior weapon stones.
function P.BuffAdvisorLines(tooltip, data)
	if not Tooltip.db.buffAdvisorInfo or not IsShiftKeyDown() or (tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip) then
		return
	end
	if type(data) ~= "table" or IsSecretData(data) then
		return
	end
	local itemID = ns.Number(data.id)
	if not itemID or not (ns.BuffAdvisor and ns.BuffAdvisor.IsTooltipItem and ns.BuffAdvisor.IsTooltipItem(itemID)) then
		return
	end
	local primary = tooltip:GetPrimaryTooltipData()
	if IsSecretData(primary) or primary ~= data then
		return
	end
	return ns.BuffAdvisor.TooltipItemLines(itemID)
end

function P.IsBuffAdvisorTooltip(tooltip)
	if tooltip and tooltip:IsShown() and not tooltip:IsForbidden() then
		local data = tooltip:GetPrimaryTooltipData()
		return type(data) == "table" and not IsSecretData(data)
			and ns.Number(data.type) == Enum.TooltipDataType.Item
			and ns.BuffAdvisor ~= nil and ns.BuffAdvisor.IsTooltipItem ~= nil
			and ns.BuffAdvisor.IsTooltipItem(data.id)
	end
	return false
end

-- All extra lines of the item tooltip in one block under a separator.
local function AddItemSections(tooltip, data)
	if ns.IsShoppingTooltip(tooltip) or not ns.ExtraInfoShown() then
		return
	end
	local shown = AddItemLines(tooltip, P.RecipeUsageLines(tooltip, data), false, false)
	shown = AddItemLines(tooltip, P.BuffAdvisorLines(tooltip, data), shown, false)
	local lastGroup
	for _, section in ipairs(ns.itemSections) do
		local lines = section.fn(data, tooltip)
		if lines and #lines > 0 then
			local sameGroup = shown and section.group ~= nil and section.group == lastGroup
			shown = AddItemLines(tooltip, lines, shown, sameGroup)
			lastGroup = section.group
		end
	end
	if shown then tooltip:Show() end
end

---------------------------------------------------------------------------
-- Item links in chat use GameTooltip so item data updates and Shift work
-- exactly as they do for the other item tooltips. Quest links get the same
-- preview plus the quest level.
---------------------------------------------------------------------------
local chatItemArrow

local function IsChatItemTooltip(tooltip)
	if tooltip ~= GameTooltip or not P.chatItemOwner or tooltip:GetOwner() ~= P.chatItemOwner then
		return false
	end
	local info = tooltip:GetPrimaryTooltipInfo()
	if IsSecretData(info) or not info or Secret(info.getterName) or info.getterName ~= "GetHyperlink" then
		return false
	end
	local args = info.getterArgs
	local link = not IsSecretData(args) and args and args[1]
	return not Secret(link) and link == P.chatItemLink
end

local function HideChatItemArrow()
	if chatItemArrow then
		chatItemArrow:Hide()
	end
end

local function HideChatItemTooltip()
	local ownsTooltip = not GameTooltip:IsForbidden() and IsChatItemTooltip(GameTooltip)
	P.chatItemOwner, P.chatItemLink = nil, nil
	if ownsTooltip then
		GameTooltip:Hide()
	end
end

-- Level line of a quest link ("quest:ID:level:..."): the level from the link, otherwise from the data,
-- in the game's quest difficulty colour; red with the required level while the player is below it.
local function QuestLevelLine(link)
	local questID, linkLevel = link:match("^quest:(%d+):?(%-?%d*)")
	questID, linkLevel = tonumber(questID), tonumber(linkLevel)
	local lib = ns.QuestieDB.Get()
	local values = lib and lib.Quest.GetAll(questID, { "questLevel", "requiredLevel" })
	local level = linkLevel and linkLevel > 0 and linkLevel or values and values[1]
	local required = values and values[2]
	if type(level) ~= "number" or level <= 0 then
		level = required
	end
	if type(level) ~= "number" or level <= 0 then
		return nil
	end
	if type(required) == "number" and required > UnitLevel("player") then
		return L.TOOLTIP_QUEST_LEVEL_REQUIRED:format(level, required), RED_FONT_COLOR
	end
	return L.TOOLTIP_QUEST_LEVEL:format(level), GetQuestDifficultyColor(level)
end

local function AddChatQuestLevel(tooltip)
	if P.chatQuestLevelShown or not P.chatItemLink or not P.chatItemLink:match("^quest:")
		or not IsChatItemTooltip(tooltip) then
		return
	end
	local text, color = QuestLevelLine(P.chatItemLink)
	if text then
		P.chatQuestLevelShown = true
		GameTooltip_AddColoredLine(tooltip, text, color, false)
		tooltip:Show()
	end
end

local function OnChatItemLinkEnter(_, chatFrame, link)
	if type(link) ~= "string" or Secret(link) or GameTooltip:IsForbidden() then
		return
	end
	local isItem = Tooltip.db.chatItemLinks and link:match("^item:%d+")
	local isQuest = Tooltip.db.chatQuestLinks and link:match("^quest:%d+")
	if not isItem and not isQuest then
		return
	end
	GameTooltip:SetOwner(chatFrame, "ANCHOR_CURSOR")
	P.chatItemOwner, P.chatItemLink = chatFrame, link
	GameTooltip:SetHyperlink(link)
	if isQuest then
		AddChatQuestLevel(GameTooltip) -- in case the quest data reached no post call
	end
end

local function OnChatItemLinkLeave(_, chatFrame)
	if P.chatItemOwner and P.chatItemOwner == chatFrame then
		HideChatItemTooltip()
	end
end

local function AddChatItemUpgrade(tooltip, link)
	local state = ns.ItemLinkUpgradeState(link)
	if not state then
		return
	end
	local worse = state == "worse"
	local color = worse and RED_FONT_COLOR or state == "later" and GRAY_FONT_COLOR or GREEN_FONT_COLOR
	local label = worse and L.ITEMS_DOWNGRADE or L.ITEMS_UPGRADE_POPUP_HEAD
	GameTooltip_AddColoredLine(tooltip, label, color, false, 16)
	if not chatItemArrow then
		chatItemArrow = tooltip:CreateTexture(nil, "OVERLAY")
		chatItemArrow:SetAtlas("bags-greenarrow")
		chatItemArrow:SetSize(12, 12)
	end
	chatItemArrow:ClearAllPoints()
	chatItemArrow:SetPoint("RIGHT", tooltip:GetLeftLine(tooltip:NumLines()), "LEFT", -3, 0)
	ns.SetItemComparisonArrow(chatItemArrow, state)
end

-- Comparison arrows sit in the top right corner; a narrow tooltip is widened with right padding
-- so the arrow stays inside instead of overlapping the item name (falling back to the top edge
-- only if padding cannot be read or changed).
local compareArrows = {}
-- Gain in percent left of the hovered item's arrow (option "upgradePercent").
local compareLabels = {}
local comparePadding = {}
-- Tooltips whose arrow came from OnItemTooltip (preserved when Blizzard clears comparison tips).
local standaloneArrowTooltips = setmetatable({}, { __mode = "k" })
local ARROW_SIZE, ARROW_INSET, ARROW_GAP, TITLE_LEFT_INSET, LABEL_GAP = 22, 6, 6, 10, 2

local function ReadPadding(tooltip)
	if type(tooltip.GetPadding) ~= "function" then
		return nil
	end
	local ok, right, bottom, left, top = pcall(tooltip.GetPadding, tooltip)
	if not ok or Secret(right) or Secret(bottom) or Secret(left) or Secret(top) then
		return nil
	end
	right = ns.Number(right)
	if not right then
		return nil
	end
	return right, ns.Number(bottom, 0), ns.Number(left, 0), ns.Number(top, 0)
end

local function ApplyPadding(tooltip, right, bottom, left, top)
	if right == 0 and bottom == 0 and left == 0 and top == 0 and type(tooltip.ClearPadding) == "function" then
		return pcall(tooltip.ClearPadding, tooltip)
	end
	if type(tooltip.SetPadding) ~= "function" then
		return false
	end
	return pcall(tooltip.SetPadding, tooltip, right, bottom, left, top)
end

local function ResetComparePadding(tooltip)
	local added = comparePadding[tooltip]
	if not added then
		return
	end
	comparePadding[tooltip] = nil
	if tooltip:IsForbidden() then
		return
	end
	local right, bottom, left, top = ReadPadding(tooltip)
	if not right then
		return
	end
	local restored = math.max(0, right - added)
	if restored ~= right then
		ApplyPadding(tooltip, restored, bottom, left, top)
	end
end

local function HideTooltipArrow(tooltip)
	local arrow = compareArrows[tooltip]
	if arrow then
		arrow:Hide()
	end
	if compareLabels[tooltip] then
		compareLabels[tooltip]:Hide()
	end
	ResetComparePadding(tooltip)
end

local function HideCompareArrows(keep1, keep2)
	for tooltip in pairs(compareArrows) do
		if tooltip ~= keep1 and tooltip ~= keep2 and not standaloneArrowTooltips[tooltip] then
			HideTooltipArrow(tooltip)
		end
	end
	for tooltip in pairs(comparePadding) do
		if tooltip ~= keep1 and tooltip ~= keep2 and not standaloneArrowTooltips[tooltip] then
			ResetComparePadding(tooltip)
		end
	end
end

local function ClearCompareArrows(tooltip)
	if tooltip then
		standaloneArrowTooltips[tooltip] = nil
		HideTooltipArrow(tooltip)
		return
	end
	wipe(standaloneArrowTooltips)
	HideCompareArrows()
end

local function LayoutCompareArrow(tooltip)
	local arrow = compareArrows[tooltip]
	if not arrow or tooltip:IsForbidden() then
		return
	end
	local titleLine = tooltip.GetLeftLine and tooltip:GetLeftLine(1)
	local okTitle, titleWidth
	if titleLine then
		okTitle, titleWidth = pcall(titleLine.GetStringWidth, titleLine)
	end
	local okWidth, width = pcall(tooltip.GetWidth, tooltip)
	titleWidth = okTitle and ns.Number(titleWidth)
	width = okWidth and ns.Number(width)
	local label = compareLabels[tooltip]
	local labelWidth = 0
	if label and label:IsShown() then
		local okLabel, value = pcall(label.GetStringWidth, label)
		value = okLabel and ns.Number(value)
		labelWidth = value and value + LABEL_GAP or 0
	end
	local collides = false
	if titleWidth and width then
		local right, bottom, left, top = ReadPadding(tooltip)
		local added = comparePadding[tooltip] or 0
		local baseRight = right and math.max(0, right - added) or 0
		local baseWidth = right and (width - (right - baseRight)) or width
		local neededWidth = (left or 0) + TITLE_LEFT_INSET + titleWidth + ARROW_GAP + labelWidth + ARROW_SIZE + ARROW_INSET
		local extra = math.ceil(neededWidth - baseWidth)
		if extra > 0 then
			if right and (baseRight + extra == right or ApplyPadding(tooltip, baseRight + extra, bottom, left, top)) then
				comparePadding[tooltip] = extra
			else
				collides = true
			end
		elseif added > 0 then
			comparePadding[tooltip] = nil
			if right and baseRight ~= right then
				ApplyPadding(tooltip, baseRight, bottom, left, top)
			end
		end
	end
	arrow:ClearAllPoints()
	if collides then
		arrow:SetPoint("BOTTOMRIGHT", tooltip, "TOPRIGHT", -ARROW_INSET, 1)
	else
		arrow:SetPoint("TOPRIGHT", tooltip, "TOPRIGHT", -ARROW_INSET, -ARROW_INSET)
	end
	if label and label:IsShown() then
		label:ClearAllPoints()
		label:SetPoint("RIGHT", arrow, "LEFT", -LABEL_GAP, 0)
	end
end

local function ShowCompareArrow(tooltip, state, percent)
	local arrow = compareArrows[tooltip]
	if not arrow then
		arrow = tooltip:CreateTexture(nil, "OVERLAY", nil, 7)
		arrow:SetAtlas("bags-greenarrow")
		arrow:SetSize(ARROW_SIZE, ARROW_SIZE)
		compareArrows[tooltip] = arrow
	end
	local label = compareLabels[tooltip]
	if percent then
		if not label then
			label = tooltip:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			compareLabels[tooltip] = label
		end
		label:SetText(L.ITEMS_UPGRADE_PERCENT:format(percent))
		-- Same colours as the arrow: green, grey when only the level is missing, red when worse.
		if state == "worse" then
			label:SetTextColor(1, 0.2, 0.2)
		elseif state == "later" then
			label:SetTextColor(0.6, 0.6, 0.6)
		else
			label:SetTextColor(0.1, 1, 0.1)
		end
		label:Show()
	elseif label then
		label:Hide()
	end
	LayoutCompareArrow(tooltip)
	ns.SetItemComparisonArrow(arrow, state)
end

local function IsEquippedPlayerTooltip(tooltip)
	if type(tooltip.GetPrimaryTooltipInfo) ~= "function" then
		return false
	end
	local info = tooltip:GetPrimaryTooltipInfo()
	if type(info) ~= "table" or IsSecretData(info) or Secret(info.getterName)
		or info.getterName ~= "GetInventoryItem" then
		return false
	end
	local args = info.getterArgs
	return type(args) == "table" and not IsSecretData(args)
		and not Secret(args[1]) and args[1] == "player"
		and type(args[2]) == "number" and not Secret(args[2]) and args[2] >= 1 and args[2] <= 19
end

local function IsBagDowngradeTooltip(tooltip, data)
	if tooltip ~= GameTooltip or type(tooltip.GetPrimaryTooltipInfo) ~= "function" or IsSecretData(data) then
		return false
	end
	local info = tooltip:GetPrimaryTooltipInfo()
	if type(info) ~= "table" or IsSecretData(info) or Secret(info.getterName) or info.getterName ~= "GetBagItem"
		or IsSecretData(info.tooltipData) or info.tooltipData ~= data then
		return false
	end
	local args = info.getterArgs
	if type(args) ~= "table" or IsSecretData(args) then
		return false
	end
	local bag, slot = args[1], args[2]
	if Secret(bag) or Secret(slot) or type(bag) ~= "number" or type(slot) ~= "number" then
		return false
	end
	local items = ns:GetModule("Items")
	local owner = tooltip:GetOwner()
	return not Secret(owner) and items and items:IsBagItemDowngrade(owner, bag, slot) or false
end

local function ItemLinkOf(tooltip)
	-- Blizzard can build the comparison before showing the primary item tooltip.
	if tooltip:IsForbidden() then
		return nil
	end
	-- Comparison tooltips do not always offer GetItem; their data carries the link.
	local link
	if type(tooltip.GetItem) == "function" then
		link = select(2, tooltip:GetItem())
	end
	if not link and type(tooltip.GetTooltipData) == "function" then
		local data = tooltip:GetTooltipData()
		if type(data) == "table" and not Secret(data) then
			link = data.hyperlink
			-- Worn items in comparison tooltips come by GUID, without a hyperlink.
			if not link and type(data.guid) == "string" and not Secret(data.guid) then
				link = C_Item.GetItemLinkByGUID(data.guid)
			end
		end
	end
	if not link and type(tooltip.GetPrimaryTooltipInfo) == "function" then
		local info = tooltip:GetPrimaryTooltipInfo()
		local args = type(info) == "table" and not IsSecretData(info) and info.getterArgs
		if type(args) == "table" and not IsSecretData(args) and not Secret(info.getterName) then
			if info.getterName == "GetHyperlink" then
				link = args[1]
			elseif info.getterName == "GetInventoryItem" and type(args[2]) == "number" then
				link = GetInventoryItemLink(args[1], args[2])
			end
		end
	end
	return type(link) == "string" and not Secret(link) and link or nil
end

-- Worn items by slot, in the order the game lists the comparison tooltips; used when a
-- comparison tooltip does not reveal its item.
local MAIN_HAND = { INVSLOT_MAINHAND }
local BOTH_HANDS = { INVSLOT_MAINHAND, INVSLOT_OFFHAND }
local function WornLinksFor(link)
	local equipLoc = select(4, C_Item.GetItemInfoInstant(link))
	local slots = ns.EquipSlots(equipLoc)
	if equipLoc == "INVTYPE_2HWEAPON" then
		slots = BOTH_HANDS
	elseif slots and slots[1] == INVSLOT_OFFHAND and ns.ItemsPrivate.HasEquippedTwoHand() then
		slots = MAIN_HAND
	end
	local links = {}
	for _, slot in ipairs(slots or {}) do
		local worn = GetInventoryItemLink("player", slot)
		if type(worn) == "string" and not Secret(worn) then
			links[#links + 1] = worn
		end
	end
	return links
end

-- What the last comparison saw, for /fp vergleich.
local compareTrace = { calls = 0 }
function Tooltip.PrintCompareTrace()
	local t = compareTrace
	ns.PrintAlways(L.TOOLTIP_COMPARE_TRACE, t.calls, tostring(t.link), tostring(t.shown), tostring(t.sources),
		tostring(t.result))
end

local function UpdateCompareArrows(manager)
	compareTrace.calls = compareTrace.calls + 1
	compareTrace.link, compareTrace.shown, compareTrace.sources, compareTrace.result = nil, nil, nil, nil
	local tooltip = manager.tooltip
	if not tooltip or tooltip:IsForbidden() or type(tooltip.shoppingTooltips) ~= "table" then
		HideCompareArrows()
		compareTrace.result = L.TOOLTIP_COMPARE_NO_TOOLTIP
		return
	end
	local link = ItemLinkOf(tooltip)
	compareTrace.link = link
	if not link then
		HideCompareArrows()
		compareTrace.result = L.TOOLTIP_COMPARE_NO_ITEM
		return
	end
	local info = manager.compareInfo
	local method = not IsSecretData(info) and type(info) == "table" and info.method
	local methods = Enum.TooltipComparisonMethod
	local bagPartner = type(method) == "number" and not Secret(method) and methods
		and (method == methods.WithBagMainHandItem or method == methods.WithBagOffHandItem)
	local worn, wornTips, unknown, sources = {}, {}, false, {}
	for index, shopping in ipairs(tooltip.shoppingTooltips) do
		-- The secondary tooltip can show a bag item as part of the proposed setup.
		if (index == 1 or not bagPartner) and not shopping:IsForbidden() and shopping:IsShown() then
			local wornLink = ItemLinkOf(shopping)
			unknown = unknown or not wornLink
			sources[#sources + 1] = wornLink and "link" or "none"
			worn[#worn + 1] = wornLink or false
			wornTips[#wornTips + 1] = shopping
		end
	end
	compareTrace.shown, compareTrace.sources = #worn, table.concat(sources, ",")
	if unknown then
		local bySlot = WornLinksFor(link)
		if #bySlot ~= #worn then
			HideCompareArrows()
			compareTrace.result = L.TOOLTIP_COMPARE_COUNTS:format(#bySlot, #worn)
			return
		end
		for index, wornLink in ipairs(worn) do
			worn[index] = wornLink or bySlot[index]
		end
	end
	if #worn == 0 then
		HideCompareArrows()
		compareTrace.result = L.TOOLTIP_COMPARE_NONE_SHOWN
		return
	end
	local winner, value, percent, showWorse = ns.CompareWinner(link, worn)
	compareTrace.result = tostring(winner) .. " " .. tostring(value)
	if winner == "hovered" then
		HideCompareArrows(tooltip)
		ShowCompareArrow(tooltip, value, percent)
	elseif winner == "worn" then
		local wornTip = wornTips[value]
		local keepStandalone = standaloneArrowTooltips[tooltip]
		showWorse = showWorse and not keepStandalone
		HideCompareArrows(wornTip, showWorse and tooltip or nil)
		ShowCompareArrow(wornTip, true)
		if showWorse or (keepStandalone and percent) then
			ShowCompareArrow(tooltip, "worse", percent)
		end
	else
		HideCompareArrows()
	end
end

local function HighlightRecovery(text, patterns, orange, baseColor)
	if not patterns then
		return text, false
	end
	local changed = false
	for _, pattern in ipairs(patterns) do
		text = text:gsub(pattern, function(match)
			changed = true
			return orange:WrapTextInColorCode(match) .. baseColor
		end)
	end
	return text, changed
end

local function FormatFoodUseText(text, format)
	local orange = ORANGE_FONT_COLOR
	local orangePrefix = orange:WrapTextInColorCode("\1"):match("^(.-)\1")
	if orangePrefix and orangePrefix ~= "" and text:find(orangePrefix, 1, true) then
		return
	end
	local hexColor = "|c%x%x%x%x%x%x%x%x"
	local namedColor = "|cn[%w_]+:"
	local color = text:match("^(" .. hexColor .. ")") or text:match("^(" .. namedColor .. ")")
	text = text:gsub(hexColor, ""):gsub(namedColor, ""):gsub("|r", ""):gsub("|n", " ")
		:gsub("\194\160", " "):gsub("\226\128\175", " "):gsub("%s+", " ")
	if text:find("|", 1, true) then
		return
	end
	local baseColor = color or ""
	local use, wait, activity, bonus, duration, extra = text:match(format.pattern)
	if not use then
		if not (format.seatedMarker and text:find(format.seatedMarker, 1, true)) then
			return
		end
		local highlighted, changed = HighlightRecovery(text, format.recovery, orange, baseColor)
		if not changed then
			return
		end
		return color and (baseColor .. highlighted .. "|r") or highlighted
	end
	if format.durationFirst then
		local effect, rest = duration:match("^(.-)%.%f[%s%z](.*)$")
		bonus, duration, extra = effect or duration, bonus, rest
	end
	if bonus:sub(1, 1) ~= "+" then
		bonus = "+" .. bonus
	end
	use = HighlightRecovery(use, format.recovery, orange, baseColor)
	local orangeBonus = orange:WrapTextInColorCode(bonus) .. baseColor
	local orangeDuration = orange:WrapTextInColorCode(duration) .. baseColor
	local buff = L.TOOLTIP_FOOD_BUFF_LINE:format(orangeBonus, orangeDuration)
	local result = baseColor .. use .. "\n" .. buff
	if not wait:match(format.standardWait) then
		result = result .. "\n" .. L.TOOLTIP_FOOD_BUFF_WAIT:format(wait, activity)
	end
	extra = extra and strtrim(extra) or ""
	if extra ~= "" then
		extra = extra:gsub(format.experience, function(effect) return orange:WrapTextInColorCode(effect) .. baseColor end)
		result = result .. "\n" .. extra
	end
	return color and result .. "|r" or result
end

-- Read the text Blizzard rendered, independent of the client's tooltip line type.
local function FormatFoodTooltip(tooltip)
	if not Tooltip.db.foodBuffs or not tooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) then
		return
	end
	local getLeftLine = tooltip.GetLeftLine
	local name = tooltip.GetName and tooltip:GetName()
	local validName = type(name) == "string" and not Secret(name) and name or nil
	if not getLeftLine and not validName then
		return
	end
	local format = L.TOOLTIP_FOOD_BUFF_TEXT
	for i = 2, ns.Number(tooltip:NumLines(), 0) do
		local line = (getLeftLine and getLeftLine(tooltip, i)) or (validName and _G[validName .. "TextLeft" .. i])
		local text = line and line:GetText()
		if type(text) == "string" and not Secret(text)
			and (text:find(format.marker, 1, true) or (format.seatedMarker and text:find(format.seatedMarker, 1, true))) then
			local formatted = FormatFoodUseText(text, format)
			if formatted then
				line:SetText(formatted)
				return
			end
		end
	end
end

local function ShowTooltipItemArrow(tooltip, data)
	if ns.IsShoppingTooltip and ns.IsShoppingTooltip(tooltip) then
		return
	end
	if IsEquippedPlayerTooltip(tooltip) then
		ClearCompareArrows(tooltip)
		return
	end
	local link = not IsSecretData(data) and type(data) == "table" and type(data.hyperlink) == "string"
		and not Secret(data.hyperlink) and data.hyperlink or ItemLinkOf(tooltip)
	local state, percent
	if ns.TooltipItemArrow then state, percent = ns.TooltipItemArrow(link) end
	if not state and IsBagDowngradeTooltip(tooltip, data) then
		state = "worse"
	end
	if state then
		standaloneArrowTooltips[tooltip] = true
		ShowCompareArrow(tooltip, state, percent)
	else
		ClearCompareArrows(tooltip)
	end
end

local function OnItemTooltip(tooltip, data)
	if tooltip:IsForbidden() then
		return
	end
	ColorBorder(tooltip, data)
	P.ApplyReagentSkillUpIcon(tooltip, data)
	AddUnitPrice(tooltip, data)
	local chatItem = IsChatItemTooltip(tooltip)
	local link = chatItem and data.hyperlink
	local compare = type(link) == "string" and not Secret(link) and C_Item.IsEquippableItem(link)
	if compare then
		AddChatItemUpgrade(tooltip, link)
	end
	ShowTooltipItemArrow(tooltip, data)
	AddItemSections(tooltip, data)
	-- The game has already compared if its own setting or modifier is active.
	if compare and not TooltipUtil.ShouldDoItemComparison(tooltip) then
		GameTooltip_ShowCompareItem(tooltip)
	end
end

-- For the Tooltip*.lua files loaded after this one.
P.AddChatQuestLevel = AddChatQuestLevel
P.ClearCompareArrows = ClearCompareArrows
P.FormatFoodTooltip = FormatFoodTooltip
P.HideChatItemArrow = HideChatItemArrow
P.HideChatItemTooltip = HideChatItemTooltip
P.HideCompareArrows = HideCompareArrows
P.LayoutCompareArrow = LayoutCompareArrow
P.OnChatItemLinkEnter = OnChatItemLinkEnter
P.OnChatItemLinkLeave = OnChatItemLinkLeave
P.OnInspectReady = OnInspectReady
P.OnItemTooltip = OnItemTooltip
P.OnUnitTooltip = OnUnitTooltip
P.UpdateCompareArrows = UpdateCompareArrows
P.compareArrows = compareArrows
