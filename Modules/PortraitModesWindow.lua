-- PortraitModes: WoW-style PortraitFrameTemplate window with PanelTopTabButtonTemplate tabs.
local _, ns = ...
local L = ns.L
local P = ns.PortraitModesPrivate
local ControlStep, ControlText = P.ControlStep, P.ControlText
local FeatureMode, FeatureSubOptions, HasCustomAssignments = P.FeatureMode, P.FeatureSubOptions, P.HasCustomAssignments
local ICON_HIGHLIGHT, ICON_SELECTED, ITEM_BY_KEY, IsFeatureSelected = P.ICON_HIGHLIGHT, P.ICON_SELECTED, P.ITEM_BY_KEY, P.IsFeatureSelected
local IsModeActive, ItemKey, MINUS_DOWN, MINUS_UP = P.IsModeActive, P.ItemKey, P.MINUS_DOWN, P.MINUS_UP
local MODES, MODE_BY_KEY, ModeCounts, ModeFeatures = P.MODES, P.MODE_BY_KEY, P.ModeCounts, P.ModeFeatures
local ModeIcon, ModeIconRotation, ModuleOn, MoveFeature = P.ModeIcon, P.ModeIconRotation, P.ModuleOn, P.MoveFeature
local PLUS_DOWN, PLUS_HIGHLIGHT, PLUS_UP, PortraitModes = P.PLUS_DOWN, P.PLUS_HIGHLIGHT, P.PLUS_UP, P.PortraitModes
local ROW_HIGHLIGHT, ResetAssignments, SELECTABLE_MODES = P.ROW_HIGHLIGHT, P.ResetAssignments, P.SELECTABLE_MODES
local SetFeatureSelected, SetModeIcon, SetModuleOn = P.SetFeatureSelected, P.SetModeIcon, P.SetModuleOn
local ToggleMode, WATCHED_MODULES = P.ToggleMode, P.WATCHED_MODULES

---------------------------------------------------------------------------
-- WoW-style PortraitFrameTemplate window with PanelTopTabButtonTemplate tabs
-- and drag-and-drop reassignment between modes.
---------------------------------------------------------------------------
local MENU_WIDTH = 484
local INSET_TOP = 86
local INSET_BOTTOM = 40
local HEADER_HEIGHT = 36
local FEATURE_ROW_HEIGHT = 26
local SUB_ROW_HEIGHT = 22
local CONTROL_ROW_HEIGHT = 24
local ACTION_ROW_HEIGHT = 26
local MAX_LIST_HEIGHT = 316

local iconPicker, dragGhost
P.selectedMenuMode = "wanderlust"
local expandedFeatures = {}
local draggingFeature, hoveredDropTab
P.listScrollOffset = 0
local pickerIcons, pickerOffset, pickerSearchToken = {}, 0, 0
local PICKER_COLS, PICKER_ROWS = 5, 5
local PICKER_CELL, PICKER_GAP = 36, 5
local PICKER_MAX_RESULTS = 200

local function AtlasIcon(atlas, size)
	if CreateAtlasMarkup then
		local markup = CreateAtlasMarkup(atlas, size, size)
		if type(markup) == "string" and markup ~= "" then
			return markup
		end
	end
	return ""
end

local function StatusText(modeKey)
	local activeCount, selectedCount, totalCount = ModeCounts(modeKey)
	if totalCount == 0 or selectedCount == 0 then
		return GRAY_FONT_COLOR:WrapTextInColorCode(L.PORTRAIT_MODE_OFF)
	elseif activeCount == selectedCount then
		return GREEN_FONT_COLOR:WrapTextInColorCode(L.PORTRAIT_MODE_ON)
	elseif activeCount > 0 then
		return ORANGE_FONT_COLOR:WrapTextInColorCode(L.PORTRAIT_MODE_PARTIAL:format(activeCount, selectedCount))
	end
	return GRAY_FONT_COLOR:WrapTextInColorCode(L.PORTRAIT_MODE_OFF)
end

local function IsExpanded(feature, modeFeatureCount, childCount)
	if not (childCount and childCount > 0) then
		return false
	end
	local saved = expandedFeatures[feature.key]
	if saved ~= nil then
		return saved
	end
	return feature.expandedByDefault or modeFeatureCount == 1 or childCount <= 3
end

local function SelectWoWTab(tab, selected)
	if selected then
		PanelTemplates_SelectTab(tab)
	else
		PanelTemplates_DeselectTab(tab)
	end
end

local function UpdateTabStyles()
	if not P.menu then return end
	local sourceMode = draggingFeature and FeatureMode(draggingFeature) or nil
	local checkMark = AtlasIcon("common-icon-checkmark", 11)
	for _, tab in ipairs(P.menu.tabs) do
		local mode = MODE_BY_KEY[tab.modeKey]
		local active = IsModeActive(tab.modeKey)
		local selected = tab.modeKey == P.selectedMenuMode
		local isDropTarget = draggingFeature ~= nil and tab.modeKey ~= sourceMode
		local isDropHover = isDropTarget and tab == hoveredDropTab
		local label = active and checkMark ~= "" and (checkMark .. " " .. mode.short) or mode.short
		tab:SetText(label)
		if PanelTemplates_TabResize then
			PanelTemplates_TabResize(tab, 0)
		end
		SelectWoWTab(tab, selected)
		if tab.DropGlow then
			if isDropHover then
				tab.DropGlow:SetVertexColor(1, 0.90, 0.35)
				tab.DropGlow:SetAlpha(0.95)
				tab.DropGlow:Show()
			elseif isDropTarget then
				tab.DropGlow:SetVertexColor(1, 0.80, 0.25)
				tab.DropGlow:SetAlpha(0.45)
				tab.DropGlow:Show()
			else
				tab.DropGlow:Hide()
			end
		end
	end
end

local function TabUnderCursor()
	if not (P.menu and P.menu:IsShown()) then return nil end
	for _, tab in ipairs(P.menu.tabs) do
		if tab:IsShown() and tab:IsMouseOver() then
			return tab
		end
	end
	return nil
end

local function UpdateDragGhost()
	if not (draggingFeature and dragGhost) then return end
	local x, y = GetCursorPosition()
	local scale = ns.Number(UIParent:GetEffectiveScale(), 1)
	dragGhost:ClearAllPoints()
	dragGhost:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x / scale + 14, y / scale - 10)
	local over = TabUnderCursor()
	if over ~= hoveredDropTab then
		hoveredDropTab = over
		UpdateTabStyles()
	end
end

local function EnsureDragGhost()
	if dragGhost then return dragGhost end
	local ghost = CreateFrame("Frame", nil, UIParent, "TooltipBackdropTemplate")
	ghost:SetFrameStrata("TOOLTIP")
	ghost:SetHeight(26)
	ghost:EnableMouse(false)
	ghost.Text = ghost:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	ghost.Text:SetPoint("CENTER")
	ghost:Hide()
	dragGhost = ghost
	return ghost
end

local function StartDrag(itemKey)
	local item = ITEM_BY_KEY[itemKey]
	if not item then return end
	GameTooltip_Hide()
	draggingFeature = itemKey
	hoveredDropTab = TabUnderCursor()
	local ghost = EnsureDragGhost()
	ghost.Text:SetText(item.name)
	ghost:SetWidth(math.max(120, ns.Number(ghost.Text:GetStringWidth(), 100) + 24))
	ghost:Show()
	UpdateDragGhost()
	ns.SetUpdate(ghost, "PortraitModes: drag ghost", UpdateDragGhost)
	UpdateTabStyles()
end

P.StopDrag = function(commit)
	if not draggingFeature then return end
	local featureKey = draggingFeature
	local dropTab = commit and (TabUnderCursor() or hoveredDropTab) or nil
	draggingFeature = nil
	hoveredDropTab = nil
	if dragGhost then
		ns.SetUpdate(dragGhost, "PortraitModes: drag ghost", nil)
		dragGhost:Hide()
	end
	if dropTab and dropTab.modeKey then
		MoveFeature(featureKey, dropTab.modeKey)
	else
		UpdateTabStyles()
	end
end

local function SetExpandVisual(button, expanded)
	button:SetNormalTexture(expanded and MINUS_UP or PLUS_UP)
	button:SetPushedTexture(expanded and MINUS_DOWN or PLUS_DOWN)
end

local function AcquireRow(index)
	local row = P.menu.rows[index]
	if row then return row end
	row = CreateFrame("Button", nil, P.menu.List)
	row:RegisterForClicks("LeftButtonUp")
	row:RegisterForDrag("LeftButton")
	row:SetHighlightTexture(ROW_HIGHLIGHT, "ADD")

	local check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
	check:SetSize(24, 24)
	check:SetPoint("LEFT", 4, 0)
	check:EnableMouse(false)
	row.Check = check

	row.Text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	row.Text:SetJustifyH("LEFT")
	row.Text:SetWordWrap(false)

	local expand = CreateFrame("Button", nil, row)
	expand:SetSize(16, 16)
	expand:SetPoint("RIGHT", -6, 0)
	expand:SetHighlightTexture(PLUS_HIGHLIGHT, "ADD")
	expand:SetScript("OnClick", ns.Measured("PortraitModes: toggle details", function()
		local entry = row.entry
		if entry and entry.feature then
			expandedFeatures[entry.feature.key] = not entry.expanded
			P.RefreshMenu()
		end
	end))
	row.Expand = expand

	local actionButton = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
	actionButton:SetSize(196, 21)
	actionButton:SetPoint("LEFT", 32, 0)
	actionButton:SetScript("OnClick", ns.Measured("PortraitModes: action button", function()
		local entry = row.entry
		if entry and entry.action and entry.action.onClick then
			if not entry.action.keepOpen then
				P.menu:Hide()
			end
			entry.action.onClick()
		end
	end))
	actionButton:Hide()
	row.ActionButton = actionButton

	local function StepControl(ctrl, delta)
		local nextVal = ControlStep(ctrl, delta)
		if nextVal ~= nil then
			ns.SetOption(ctrl.module, ctrl.key, nextVal)
			if not WATCHED_MODULES[ctrl.module] then
				P.RefreshMenu()
			end
		end
	end

	local plus = CreateFrame("Button", nil, row)
	plus:SetSize(18, 18)
	plus:SetPoint("RIGHT", -6, 0)
	plus:SetNormalTexture(PLUS_UP)
	plus:SetPushedTexture(PLUS_DOWN)
	plus:SetHighlightTexture(PLUS_HIGHLIGHT, "ADD")
	plus:SetScript("OnClick", ns.Measured("PortraitModes: step up", function()
		local entry = row.entry
		if entry and entry.kind == "control" and entry.controlEnabled then
			StepControl(entry.control, 1)
		end
	end))
	plus:Hide()
	row.Plus = plus

	local valueText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	valueText:SetPoint("RIGHT", plus, "LEFT", -4, 0)
	valueText:SetWidth(48)
	valueText:SetJustifyH("CENTER")
	valueText:Hide()
	row.Value = valueText

	local minus = CreateFrame("Button", nil, row)
	minus:SetSize(18, 18)
	minus:SetPoint("RIGHT", valueText, "LEFT", -4, 0)
	minus:SetNormalTexture(MINUS_UP)
	minus:SetPushedTexture(MINUS_DOWN)
	minus:SetHighlightTexture(PLUS_HIGHLIGHT, "ADD")
	minus:SetScript("OnClick", ns.Measured("PortraitModes: step down", function()
		local entry = row.entry
		if entry and entry.kind == "control" and entry.controlEnabled then
			StepControl(entry.control, -1)
		end
	end))
	minus:Hide()
	row.Minus = minus

	row:SetScript("OnMouseWheel", ns.Measured("PortraitModes: control wheel", function(self, delta)
		local entry = self.entry
		if entry and entry.kind == "control" and entry.controlEnabled then
			StepControl(entry.control, delta > 0 and 1 or -1)
		end
	end))

	row:SetScript("OnClick", ns.Measured("PortraitModes: menu row click", function(self)
		local entry = self.entry
		if not entry then return end
		if entry.kind == "feature" then
			local key = ItemKey(entry.feature)
			SetFeatureSelected(key, not IsFeatureSelected(key))
		elseif entry.kind == "sub" then
			local sub = entry.sub
			SetModuleOn(sub.module, sub.key, not ModuleOn(sub.module, sub.key))
			P.RefreshMenu()
		end
	end))
	row:SetScript("OnDragStart", ns.Measured("PortraitModes: drag start", function(self)
		local entry = self.entry
		if not entry then return end
		if entry.kind == "feature" then
			StartDrag(ItemKey(entry.feature))
		elseif entry.kind == "sub" then
			StartDrag(entry.sub.id)
		end
	end))
	row:SetScript("OnDragStop", ns.Measured("PortraitModes: drag stop", function()
		P.StopDrag(true)
	end))
	row:SetScript("OnEnter", ns.Measured("PortraitModes: menu row enter", function(self)
		if draggingFeature then return end
		local entry = self.entry
		if not entry then return end
		if entry.kind == "feature" then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, entry.feature.name)
			if entry.feature.desc then
				GameTooltip_AddNormalLine(GameTooltip, entry.feature.desc)
			end
			GameTooltip_AddInstructionLine(GameTooltip, L.PORTRAIT_MODES_DRAG_TOOLTIP)
			GameTooltip:Show()
		elseif entry.kind == "sub" then
			if self.NewBadge and entry.sub.new and ns.SeeNewSetting("option:" .. entry.sub.id) then
				self.NewBadge:Hide()
				self.Text:SetPoint("RIGHT", -8, 0)
			end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, entry.sub.name)
			if entry.sub.desc then
				GameTooltip_AddNormalLine(GameTooltip, entry.sub.desc)
			end
			GameTooltip_AddInstructionLine(GameTooltip, L.PORTRAIT_MODES_DRAG_TOOLTIP)
			GameTooltip:Show()
		elseif entry.kind == "control" then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, entry.control.name)
			if entry.control.desc then
				GameTooltip_AddNormalLine(GameTooltip, entry.control.desc)
			end
			GameTooltip:Show()
		end
	end))
	row:SetScript("OnLeave", GameTooltip_Hide)
	P.menu.rows[index] = row
	return row
end

local function BuildMenuEntries(modeKey)
	local entries = {}
	local features = ModeFeatures(modeKey)
	for _, feature in ipairs(features) do
		local subList = not feature.isSub and FeatureSubOptions(feature, modeKey) or nil
		local controlList = not feature.isSub and feature.controls or nil
		local childCount = (subList and #subList or 0) + (controlList and #controlList or 0)
		local hasSubs = childCount > 0
		local expanded = hasSubs and IsExpanded(feature, #features, childCount) or false
		entries[#entries + 1] = {
			kind = "feature",
			feature = feature,
			hasSubs = hasSubs,
			expanded = expanded,
			height = FEATURE_ROW_HEIGHT,
		}
		if expanded then
			for _, sub in ipairs(subList or {}) do
				entries[#entries + 1] = { kind = "sub", feature = feature, sub = sub, height = SUB_ROW_HEIGHT }
			end
			for _, ctrl in ipairs(controlList or {}) do
				entries[#entries + 1] = { kind = "control", feature = feature, control = ctrl, height = CONTROL_ROW_HEIGHT }
			end
		end
		if not feature.isSub and feature.action then
			entries[#entries + 1] = { kind = "action", feature = feature, action = feature.action, height = ACTION_ROW_HEIGHT }
		end
	end
	return entries
end

P.RefreshMenu = function()
	if not (P.menu and P.menu:IsShown()) then return end
	local mode = MODE_BY_KEY[P.selectedMenuMode] or MODES[2]
	P.selectedMenuMode = mode.key
	P.menu:SetTitle(L.PORTRAIT_MODES_MENU_TITLE)
	local icon = ModeIcon(mode.key)
	if P.menu.SetPortraitToAsset and icon then
		P.menu:SetPortraitToAsset(icon)
	end
	local active = IsModeActive(mode.key)
	local portrait = P.menu.GetPortrait and P.menu:GetPortrait()
	if portrait and portrait.SetDesaturated then
		portrait:SetDesaturated(not active)
	end
	if portrait and portrait.SetRotation then
		portrait:SetRotation(ModeIconRotation(mode.key, icon))
	end
	if iconPicker and iconPicker:IsShown() then
		P.RefreshIconPicker()
	end
	UpdateTabStyles()
	P.menu.ModeStatus:SetText(("%s: %s"):format(mode.name, StatusText(mode.key)))
	P.menu.ToggleButton:SetText(active and L.PORTRAIT_MODE_DISABLE or L.PORTRAIT_MODE_ENABLE)
	local _, selectedCount = ModeCounts(mode.key)
	P.menu.ToggleButton:SetEnabled(selectedCount > 0)

	local entries = BuildMenuEntries(mode.key)
	local totalHeight = 0
	for _, entry in ipairs(entries) do
		totalHeight = totalHeight + entry.height
	end
	local listHeight = math.max(56, math.min(MAX_LIST_HEIGHT, totalHeight))
	local maxScroll = math.max(0, totalHeight - listHeight)
	P.listScrollOffset = math.max(0, math.min(P.listScrollOffset, maxScroll))
	P.menu.List:SetHeight(listHeight)
	P.menu.Empty:SetShown(#entries == 0)

	local y = -P.listScrollOffset
	local visibleCount = 0
	for _, entry in ipairs(entries) do
		local rowTop = y
		local rowBottom = y + entry.height
		y = rowBottom
		if rowBottom > 0 and rowTop < listHeight then
			visibleCount = visibleCount + 1
			local row = AcquireRow(visibleCount)
			row.entry = entry
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", P.menu.List, "TOPLEFT", 0, -rowTop)
			row:SetPoint("RIGHT", P.menu.List, "RIGHT", 0, 0)
			row:SetHeight(entry.height)
			if entry.kind == "feature" then
				local feature = entry.feature
				local checked = IsFeatureSelected(ItemKey(feature))
				row:EnableMouse(true)
				row:EnableMouseWheel(false)
				row.ActionButton:Hide()
				row.Minus:Hide()
				row.Value:Hide()
				row.Plus:Hide()
				row.Check:SetSize(24, 24)
				row.Check:ClearAllPoints()
				row.Check:SetPoint("LEFT", 4, 0)
				row.Check:SetChecked(checked)
				row.Check:SetEnabled(true)
				row.Check:Show()
				row.Text:SetFontObject(checked and "GameFontHighlight" or "GameFontDisable")
				row.Text:SetText(feature.name)
				row.Text:ClearAllPoints()
				row.Text:SetPoint("LEFT", row.Check, "RIGHT", 2, 0)
				row.Text:Show()
				row.Expand:SetShown(entry.hasSubs)
				if entry.hasSubs then
					SetExpandVisual(row.Expand, entry.expanded)
					row.Text:SetPoint("RIGHT", row.Expand, "LEFT", -6, 0)
				else
					row.Text:SetPoint("RIGHT", -8, 0)
				end
			elseif entry.kind == "sub" then
				local sub = entry.sub
				local checked = ModuleOn(sub.module, sub.key)
				local parentSelected = IsFeatureSelected(entry.feature.key)
				row:EnableMouse(true)
				row:EnableMouseWheel(false)
				row.ActionButton:Hide()
				row.Minus:Hide()
				row.Value:Hide()
				row.Plus:Hide()
				row.Expand:Hide()
				row.Check:SetSize(20, 20)
				row.Check:ClearAllPoints()
				row.Check:SetPoint("LEFT", 26, 0)
				row.Check:SetChecked(checked)
				row.Check:SetEnabled(parentSelected)
				row.Check:Show()
				row.Text:SetFontObject(parentSelected and "GameFontHighlightSmall" or "GameFontDisableSmall")
				row.Text:SetText(sub.name)
				row.Text:ClearAllPoints()
				row.Text:SetPoint("LEFT", row.Check, "RIGHT", 2, 0)
				row.Text:SetPoint("RIGHT", -8, 0)
				row.Text:Show()
			elseif entry.kind == "control" then
				local ctrl = entry.control
				local activeCtrl = IsFeatureSelected(entry.feature.key) and (not ctrl.enabled or ctrl.enabled())
				entry.controlEnabled = activeCtrl
				row:EnableMouse(true)
				row:EnableMouseWheel(activeCtrl)
				row.ActionButton:Hide()
				row.Check:Hide()
				row.Expand:Hide()
				row.Text:SetFontObject(activeCtrl and "GameFontHighlightSmall" or "GameFontDisableSmall")
				row.Text:SetText(ctrl.name)
				row.Text:ClearAllPoints()
				row.Text:SetPoint("LEFT", 32, 0)
				row.Text:SetPoint("RIGHT", row.Minus, "LEFT", -8, 0)
				row.Text:Show()
				row.Value:SetFontObject(activeCtrl and "GameFontHighlightSmall" or "GameFontDisableSmall")
				row.Value:SetWidth(ctrl.choices and 96 or 48)
				row.Value:SetText(ControlText(ctrl))
				row.Value:Show()
				local canDown = activeCtrl and ControlStep(ctrl, -1) ~= nil
				local canUp = activeCtrl and ControlStep(ctrl, 1) ~= nil
				row.Minus:SetEnabled(canDown)
				row.Minus:SetAlpha(canDown and 1 or 0.4)
				row.Minus:Show()
				row.Plus:SetEnabled(canUp)
				row.Plus:SetAlpha(canUp and 1 or 0.4)
				row.Plus:Show()
			else
				row:EnableMouse(false)
				row:EnableMouseWheel(false)
				row.Check:Hide()
				row.Expand:Hide()
				row.Minus:Hide()
				row.Value:Hide()
				row.Plus:Hide()
				row.Text:Hide()
				row.ActionButton:SetText(entry.action.text)
				row.ActionButton:Show()
			end
			local new = entry.kind == "sub" and entry.sub.new and ns.IsNewSetting("option:" .. entry.sub.id)
			if new then
				if not row.NewBadge then
					row.NewBadge = ns.CreateNewBadge(row)
					row.NewBadge:SetPoint("RIGHT", -9, 0)
				end
				row.Text:SetPoint("RIGHT", row.NewBadge, "LEFT", -5, 0)
			end
			if row.NewBadge then row.NewBadge:SetShown(new == true) end
			row:Show()
		end
	end
	for i = visibleCount + 1, #P.menu.rows do
		P.menu.rows[i].entry = nil
		P.menu.rows[i]:Hide()
	end
	P.menu.ResetButton:SetEnabled(HasCustomAssignments())
	P.menu:SetHeight(INSET_TOP + HEADER_HEIGHT + listHeight + 16 + INSET_BOTTOM)
end

local function RenderIconGrid()
	if not (iconPicker and iconPicker:IsShown()) then return end
	local perPage = PICKER_COLS * PICKER_ROWS
	local totalRows = math.ceil(#pickerIcons / PICKER_COLS)
	local maxOffset = math.max(0, totalRows - PICKER_ROWS)
	pickerOffset = math.max(0, math.min(pickerOffset, maxOffset))
	local currentIcon = ModeIcon(P.selectedMenuMode)
	if iconPicker.SetPortraitToAsset and currentIcon then
		iconPicker:SetPortraitToAsset(currentIcon)
	end
	local pickerPortrait = iconPicker.GetPortrait and iconPicker:GetPortrait()
	if pickerPortrait and pickerPortrait.SetRotation then
		pickerPortrait:SetRotation(ModeIconRotation(P.selectedMenuMode, currentIcon))
	end
	iconPicker.Empty:SetShown(#pickerIcons == 0)
	local startIndex = pickerOffset * PICKER_COLS
	for i = 1, perPage do
		local cell = iconPicker.cells[i]
		local iconID = pickerIcons[startIndex + i]
		cell.iconID = iconID
		if iconID then
			cell.Icon:SetTexture(iconID)
			cell.Selected:SetShown(iconID == currentIcon)
			cell:Show()
		else
			cell:Hide()
		end
	end
end

local function RunIconSearch(query)
	pickerSearchToken = pickerSearchToken + 1
	local token = pickerSearchToken
	pickerOffset = 0
	local trimmed = strtrim(query or "")
	local mode = MODE_BY_KEY[P.selectedMenuMode] or MODES[2]
	if trimmed == "" then
		pickerIcons = {}
		for _, id in ipairs(mode.presets or {}) do
			pickerIcons[#pickerIcons + 1] = id
		end
		RenderIconGrid()
		return
	end
	local macroIcons = ns:GetModule("MacroIcons")
	local data = ns.MacroIconNames
	if not (macroIcons and macroIcons.StartFind and macroIcons.StepFind and type(data) == "string") then
		pickerIcons = {}
		RenderIconGrid()
		return
	end
	local state = macroIcons.StartFind(data, trimmed)
	if not state then
		pickerIcons = {}
		RenderIconGrid()
		return
	end
	local function Finish()
		if token ~= pickerSearchToken then return end
		local results = {}
		for id in pairs(state.found) do
			results[#results + 1] = id
		end
		table.sort(results)
		pickerIcons = {}
		local limit = math.min(#results, PICKER_MAX_RESULTS)
		for i = 1, limit do
			pickerIcons[i] = results[i]
		end
		RenderIconGrid()
	end
	ns.RunSliced("PortraitModes: icon search", 0.5, function(deadline)
		if token ~= pickerSearchToken then return true end
		return macroIcons.StepFind(state, deadline)
	end, Finish)
end

P.RefreshIconPicker = function()
	if not (iconPicker and iconPicker:IsShown()) then return end
	local query = iconPicker.Search and iconPicker.Search:GetText() or ""
	if strtrim(query) == "" then
		RunIconSearch("")
	else
		RenderIconGrid()
	end
end

local function CreateIconPicker()
	if iconPicker then return iconPicker end
	local width = 22 + PICKER_COLS * PICKER_CELL + (PICKER_COLS - 1) * PICKER_GAP + 20
	local height = 104 + PICKER_ROWS * PICKER_CELL + (PICKER_ROWS - 1) * PICKER_GAP + 22
	local panel = CreateFrame("Frame", "ForeverPlusPortraitModeIconPicker", UIParent, "PortraitFrameTemplate")
	panel:Hide()
	panel:SetSize(width, height)
	panel:SetFrameStrata("DIALOG")
	panel:SetToplevel(true)
	panel:SetClampedToScreen(true)
	panel:EnableMouse(true)
	panel:SetTitle(L.PORTRAIT_MODES_ICON_TITLE)
	panel.CloseButton:SetScript("OnClick", ns.Measured("PortraitModes: close icon picker", function()
		panel:Hide()
	end))
	tinsert(UISpecialFrames, "ForeverPlusPortraitModeIconPicker")
	ns.FadeIn(panel)

	local inset = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
	inset:SetPoint("TOPLEFT", 11, -64)
	inset:SetPoint("BOTTOMRIGHT", -11, 12)

	local search = CreateFrame("EditBox", nil, inset, "SearchBoxTemplate")
	search:SetPoint("TOPLEFT", 12, -10)
	search:SetPoint("TOPRIGHT", -10, -10)
	search:SetHeight(22)
	search:SetAutoFocus(false)
	search:SetMaxLetters(80)
	search.Instructions:SetText(L.PORTRAIT_MODES_ICON_SEARCH)
	search:HookScript("OnTextChanged", ns.Measured("PortraitModes: search mode icons", function(self)
		if panel:IsShown() then
			RunIconSearch(self:GetText())
		end
	end))
	panel.Search = search

	local grid = CreateFrame("Frame", nil, inset)
	grid:SetPoint("TOPLEFT", 10, -38)
	grid:SetPoint("BOTTOMRIGHT", -10, 8)
	grid:EnableMouseWheel(true)
	grid:SetScript("OnMouseWheel", ns.Measured("PortraitModes: scroll icon picker", function(_, delta)
		pickerOffset = pickerOffset - delta
		RenderIconGrid()
	end))

	panel.Empty = grid:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	panel.Empty:SetPoint("CENTER")
	panel.Empty:SetText(L.PORTRAIT_MODES_ICON_EMPTY)
	panel.Empty:Hide()

	panel.cells = {}
	for i = 1, PICKER_COLS * PICKER_ROWS do
		local rowIdx = math.floor((i - 1) / PICKER_COLS)
		local colIdx = (i - 1) % PICKER_COLS
		local cell = CreateFrame("Button", nil, grid)
		cell:SetSize(PICKER_CELL, PICKER_CELL)
		cell:SetPoint("TOPLEFT", colIdx * (PICKER_CELL + PICKER_GAP), -rowIdx * (PICKER_CELL + PICKER_GAP))
		cell:SetHighlightTexture(ICON_HIGHLIGHT, "ADD")
		cell.Icon = cell:CreateTexture(nil, "ARTWORK")
		cell.Icon:SetAllPoints()
		cell.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		cell.Selected = cell:CreateTexture(nil, "OVERLAY")
		cell.Selected:SetTexture(ICON_SELECTED)
		cell.Selected:SetBlendMode("ADD")
		cell.Selected:SetVertexColor(1, 0.85, 0.2)
		cell.Selected:SetPoint("CENTER")
		cell.Selected:SetSize(PICKER_CELL * 1.65, PICKER_CELL * 1.65)
		cell.Selected:Hide()
		cell:SetScript("OnClick", ns.Measured("PortraitModes: pick mode icon", function(self)
			if self.iconID then
				SetModeIcon(P.selectedMenuMode, self.iconID)
			end
		end))
		panel.cells[i] = cell
	end

	panel:SetScript("OnHide", ns.Measured("PortraitModes: hide icon picker", function()
		pickerSearchToken = pickerSearchToken + 1
	end))

	iconPicker = panel
	return panel
end

local function ToggleIconPicker()
	local picker = CreateIconPicker()
	if picker:IsShown() then
		picker:Hide()
		return
	end
	picker:ClearAllPoints()
	picker:SetPoint("TOPLEFT", P.menu, "TOPRIGHT", 6, 0)
	picker.Search:SetText("")
	picker:Show()
	RunIconSearch("")
end

local function CreateModeMenu()
	if P.menu then return P.menu end
	local panel = CreateFrame("Frame", "ForeverPlusPortraitModeMenu", UIParent, "PortraitFrameTemplate")
	panel:Hide()
	panel:SetSize(MENU_WIDTH, 320)
	panel:SetFrameStrata("DIALOG")
	panel:SetToplevel(true)
	panel:SetClampedToScreen(true)
	panel:EnableMouse(true)
	panel:SetMovable(true)
	panel:RegisterForDrag("LeftButton")
	panel:SetScript("OnDragStart", ns.Measured("PortraitModes: move menu", panel.StartMoving))
	panel:SetScript("OnDragStop", ns.Measured("PortraitModes: stop moving menu", panel.StopMovingOrSizing))
	panel.tabPadding = 12
	panel.CloseButton:SetScript("OnClick", ns.Measured("PortraitModes: close menu", function() panel:Hide() end))
	tinsert(UISpecialFrames, "ForeverPlusPortraitModeMenu")
	ns.FadeIn(panel)
	panel.tabs = {}
	panel.rows = {}

	local inset = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
	inset:SetPoint("TOPLEFT", 11, -INSET_TOP)
	inset:SetPoint("BOTTOMRIGHT", -11, INSET_BOTTOM)
	panel.Inset = inset

	local previousTab
	for i, mode in ipairs(SELECTABLE_MODES) do
		local tab = CreateFrame("Button", nil, panel, "PanelTopTabButtonTemplate")
		tab.modeKey = mode.key
		tab:SetText(mode.short)
		if previousTab then
			tab:SetPoint("LEFT", previousTab, "RIGHT", 4, 0)
		else
			tab:SetPoint("BOTTOMLEFT", inset, "TOPLEFT", 6, -2)
		end
		previousTab = tab
		tab.DropGlow = tab:CreateTexture(nil, "OVERLAY")
		tab.DropGlow:SetAllPoints()
		tab.DropGlow:SetTexture(ROW_HIGHLIGHT)
		tab.DropGlow:SetBlendMode("ADD")
		tab.DropGlow:Hide()
		tab:SetScript("OnClick", ns.Measured("PortraitModes: select menu tab", function(self)
			if P.selectedMenuMode ~= self.modeKey then
				P.selectedMenuMode = self.modeKey
				P.listScrollOffset = 0
				P.RefreshMenu()
			end
		end))
		tab:SetScript("OnEnter", ns.Measured("PortraitModes: menu tab enter", function(self)
			if draggingFeature then return end
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip_SetTitle(GameTooltip, mode.name)
			GameTooltip_AddNormalLine(GameTooltip, StatusText(mode.key))
			GameTooltip:Show()
		end))
		tab:SetScript("OnLeave", GameTooltip_Hide)
		panel.tabs[i] = tab
	end

	local header = CreateFrame("Frame", nil, inset)
	header:SetPoint("TOPLEFT", 8, -6)
	header:SetPoint("TOPRIGHT", -8, -6)
	header:SetHeight(HEADER_HEIGHT - 6)
	panel.ModeStatus = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	panel.ModeStatus:SetPoint("LEFT", 4, 0)
	panel.ModeStatus:SetJustifyH("LEFT")
	panel.ModeStatus:SetWordWrap(false)

	local toggleButton = CreateFrame("Button", nil, header, "UIPanelButtonTemplate")
	toggleButton:SetSize(108, 22)
	toggleButton:SetPoint("RIGHT", -2, 0)
	toggleButton:SetScript("OnClick", ns.Measured("PortraitModes: menu toggle mode", function()
		ToggleMode(P.selectedMenuMode)
	end))
	panel.ToggleButton = toggleButton

	local previewButton = CreateFrame("Button", nil, header, "UIPanelButtonTemplate")
	previewButton:SetSize(74, 22)
	previewButton:SetPoint("RIGHT", toggleButton, "LEFT", -6, 0)
	previewButton:SetText(L.PORTRAIT_MODES_PREVIEW)
	previewButton:SetScript("OnClick", ns.Measured("PortraitModes: preview mode flash", function()
		PortraitModes.PreviewFlash(P.selectedMenuMode)
	end))
	previewButton:SetScript("OnEnter", ns.Measured("PortraitModes: preview button tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip_SetTitle(GameTooltip, L.PORTRAIT_MODES_PREVIEW)
		GameTooltip_AddNormalLine(GameTooltip, L.PORTRAIT_MODES_PREVIEW_DESC)
		GameTooltip:Show()
	end))
	previewButton:SetScript("OnLeave", GameTooltip_Hide)
	panel.PreviewButton = previewButton
	panel.ModeStatus:SetPoint("RIGHT", previewButton, "LEFT", -6, 0)

	local divider = inset:CreateTexture(nil, "ARTWORK")
	divider:SetHeight(1)
	divider:SetPoint("TOPLEFT", 8, -(HEADER_HEIGHT + 2))
	divider:SetPoint("TOPRIGHT", -8, -(HEADER_HEIGHT + 2))
	divider:SetColorTexture(0.62, 0.48, 0.28, 0.55)

	local list = CreateFrame("Frame", nil, inset)
	list:SetPoint("TOPLEFT", 6, -(HEADER_HEIGHT + 8))
	list:SetPoint("TOPRIGHT", -6, -(HEADER_HEIGHT + 8))
	list:SetClipsChildren(true)
	list:EnableMouseWheel(true)
	list:SetScript("OnMouseWheel", ns.Measured("PortraitModes: menu scroll", function(_, delta)
		P.listScrollOffset = P.listScrollOffset - delta * 24
		P.RefreshMenu()
	end))
	panel.List = list

	panel.Empty = list:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	panel.Empty:SetPoint("LEFT", 10, 0)
	panel.Empty:SetPoint("RIGHT", -10, 0)
	panel.Empty:SetJustifyH("CENTER")
	panel.Empty:SetText(L.PORTRAIT_MODES_EMPTY)
	panel.Empty:Hide()

	panel.Hint = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	panel.Hint:SetPoint("BOTTOMLEFT", 14, 15)
	panel.Hint:SetPoint("RIGHT", panel, "BOTTOMRIGHT", -196, 15)
	panel.Hint:SetJustifyH("LEFT")
	panel.Hint:SetWordWrap(false)
	panel.Hint:SetText(L.PORTRAIT_MODES_DRAG_HINT)

	local iconButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	iconButton:SetSize(74, 22)
	iconButton:SetPoint("BOTTOMRIGHT", -114, 10)
	iconButton:SetText(L.PORTRAIT_MODES_ICON_BUTTON)
	iconButton:SetScript("OnClick", ns.Measured("PortraitModes: open icon picker", ToggleIconPicker))
	iconButton:SetScript("OnEnter", ns.Measured("PortraitModes: icon button tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip_SetTitle(GameTooltip, L.PORTRAIT_MODES_ICON_TITLE)
		GameTooltip_AddNormalLine(GameTooltip, L.PORTRAIT_MODES_ICON_HINT)
		GameTooltip:Show()
	end))
	iconButton:SetScript("OnLeave", GameTooltip_Hide)
	panel.IconButton = iconButton

	local portraitHit = CreateFrame("Button", nil, panel)
	portraitHit:SetSize(58, 58)
	portraitHit:SetPoint("TOPLEFT", -4, 4)
	portraitHit:SetFrameLevel(panel:GetFrameLevel() + 12)
	portraitHit:SetScript("OnClick", ns.Measured("PortraitModes: portrait icon picker", ToggleIconPicker))
	portraitHit:SetScript("OnEnter", ns.Measured("PortraitModes: portrait icon tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, L.PORTRAIT_MODES_ICON_TITLE)
		GameTooltip_AddNormalLine(GameTooltip, L.PORTRAIT_MODES_ICON_HINT)
		GameTooltip:Show()
	end))
	portraitHit:SetScript("OnLeave", GameTooltip_Hide)

	local resetButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	resetButton:SetSize(96, 22)
	resetButton:SetPoint("BOTTOMRIGHT", -12, 10)
	resetButton:SetText(L.PORTRAIT_MODES_RESET)
	resetButton:SetScript("OnClick", ns.Measured("PortraitModes: reset assignments", ResetAssignments))
	panel.ResetButton = resetButton

	panel:SetScript("OnEvent", ns.Measured("PortraitModes: menu outside click", function(self)
		if draggingFeature then return end
		if iconPicker and iconPicker:IsShown() and iconPicker:IsMouseOver() then return end
		if not self:IsMouseOver() and not (self.owner and self.owner:IsMouseOver()) then
			self:Hide()
		end
	end))
	panel:HookScript("OnShow", ns.Measured("PortraitModes: menu show", function(self)
		self:RegisterEvent("GLOBAL_MOUSE_DOWN")
	end))
	panel:SetScript("OnHide", ns.Measured("PortraitModes: menu hide", function(self)
		self:UnregisterEvent("GLOBAL_MOUSE_DOWN")
		P.StopDrag(false)
		if iconPicker and iconPicker:IsShown() then
			iconPicker:Hide()
		end
	end))

	P.menu = panel
	return panel
end

local function OpenModeMenu(owner, modeKey)
	local panel = CreateModeMenu()
	if panel:IsShown() and P.selectedMenuMode == modeKey then
		panel:Hide()
		return
	end
	P.selectedMenuMode = MODE_BY_KEY[modeKey] and modeKey ~= "normal" and modeKey or "wanderlust"
	P.listScrollOffset = 0
	panel.owner = owner
	panel:ClearAllPoints()
	panel:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -8)
	panel:Show()
	P.RefreshMenu()
end

-- For the PortraitModes*.lua files loaded after this one.
P.AtlasIcon = AtlasIcon
P.OpenModeMenu = OpenModeMenu
P.StatusText = StatusText
