-- ProfessionBrowseUI: read-only multi-profession browser window, native side tabs,
-- live material updates, crafting status bar and ProfessionsFrame shortcut button.
local _, ns = ...
local L = ns.L
local ProfessionBrowse = ns:GetModule("ProfessionBrowse")
local BankView = ns:GetModule("BankView")
local P = ns.ProfessionBrowsePrivate

local BuildDetailPane, BuildDisplayRows, CreateLabel = P.BuildDetailPane, P.BuildDisplayRows, P.CreateLabel
local GetActiveCraft, GetStock, HideTooltip = P.GetActiveCraft, P.GetStock, P.HideTooltip
local InsertItemChatLink, ListProfessions, OutputLink = P.InsertItemChatLink, P.ListProfessions, P.OutputLink
local PickInitialProfession, PlainText, PositiveInteger = P.PickInitialProfession, P.PlainText, P.PositiveInteger
local RenderDetailPane, SetColor, UpdateScrollHeight = P.RenderDetailPane, P.SetColor, P.UpdateScrollHeight

local BROWSE_ICON = [[Interface\Icons\INV_SideTab_Professions_c60]]
local WIDTH, HEIGHT = 640, 526
local LIST_W, LIST_H, ROW_H = 296, 400, 22

local SKILLUP_ATLAS = {
	[0] = "Professions-Icon-Skill-High",
	[1] = "Professions-Icon-Skill-Medium",
	[2] = "Professions-Icon-Skill-Low",
}

local window, shortcut, craftingPage, uiInitialized
local selectedSkillLine, selectedRecipeID
local filter = { query = "", onlyMakeable = false, onlySkillUp = false, withMaterials = false }
local collapsed = {}
local waitingForItems = {}
local watching, refreshPending, wasCrafting
local hoveredRow, currentProfessions, currentRows, currentEvalByID = nil, {}, {}, {}
local Refresh, RenderDetails, UpdateCraftStatus, UpdateShortcutPosition

---------------------------------------------------------------------------
-- Small UI helpers
---------------------------------------------------------------------------
local function CreateFilterCheck(parent, label, key, onToggle)
	local check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	check:SetSize(22, 22)
	local text = CreateLabel(check, "GameFontNormalSmall", label)
	text:SetPoint("LEFT", check, "RIGHT", 1, 0)
	check.label = text
	check:SetHitRectInsets(0, -math.max(40, ns.Number(text:GetStringWidth(), 60)) - 2, 0, 0)
	check:SetScript("OnClick", ns.Measured("ProfessionBrowse: filter " .. key, function(self)
		filter[key] = self:GetChecked() and true or false
		onToggle()
	end))
	return check
end

local function RecipeTextColor(recipe)
	local diff = recipe and recipe.difficulty
	if diff == 3 then
		return GRAY_FONT_COLOR or DISABLED_FONT_COLOR
	end
	return PROFESSION_RECIPE_COLOR or HIGHLIGHT_FONT_COLOR
end

local function FormatSkillRank(prof)
	if not prof or (prof.maxSkillLevel or 0) <= 0 then
		return ""
	end
	if (prof.skillModifier or 0) > 0 then
		return ("%d (+%d) / %d"):format(prof.skillLevel or 0, prof.skillModifier, prof.maxSkillLevel)
	end
	return ("%d / %d"):format(prof.skillLevel or 0, prof.maxSkillLevel)
end

local function FindProfession(skillLineID)
	for _, prof in ipairs(currentProfessions) do
		if prof.skillLineID == skillLineID then
			return prof
		end
	end
end

local function FindRecipeInCurrent(recipeID)
	local prof = FindProfession(selectedSkillLine)
	if not (prof and prof.cached and prof.cached.recipes) then
		return
	end
	for _, recipe in ipairs(prof.cached.recipes) do
		if recipe.id == recipeID then
			return recipe
		end
	end
end

---------------------------------------------------------------------------
-- Recipe hover tooltip (Shift shows upgrade score; bank hint when relevant)
---------------------------------------------------------------------------
local OnRowModifier

local function ShowRowTooltip(button)
	hoveredRow = button
	if ns.RecipePreviewOn and ns.RecipePreviewOn() then
		ProfessionBrowse:RegisterEvent("MODIFIER_STATE_CHANGED", OnRowModifier)
	end
	local recipe = button.recipe
	local eval = button.eval
	if not recipe then
		return
	end
	local link = OutputLink(recipe)
	local equippable = ns.RecipePreviewOn and ns.RecipePreviewOn() and IsShiftKeyDown() and link
		and C_Item and C_Item.IsEquippableItem and C_Item.IsEquippableItem(link)
	local rated = (not ns.Secret(equippable) and equippable) and link or nil
	local truncated = button.label and button.label.IsTruncated and button.label:IsTruncated()
	local bank = eval and eval.usesBank
	if not (rated or bank or truncated) then
		return
	end
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, recipe.name)
	if bank then
		GameTooltip_AddNormalLine(GameTooltip, L.PROFPLAN_BANK_REAGENT)
	end
	if rated and ns.AddRecipeScoreLine then
		ns.AddRecipeScoreLine(GameTooltip, rated)
	end
	GameTooltip:Show()
end

local function LeaveRow(button)
	if hoveredRow == button then
		hoveredRow = nil
		ProfessionBrowse:UnregisterEvent("MODIFIER_STATE_CHANGED")
	end
	HideTooltip(button)
end

OnRowModifier = ns.Measured("ProfessionBrowse: row Shift tooltip", function(_, _, key)
	if key ~= "LSHIFT" and key ~= "RSHIFT" or not hoveredRow then
		return
	end
	if not (hoveredRow:IsVisible() and hoveredRow:IsMouseOver()) then
		LeaveRow(hoveredRow)
		return
	end
	HideTooltip(hoveredRow)
	ShowRowTooltip(hoveredRow)
end)

---------------------------------------------------------------------------
-- Side tabs (all learned professions in native WoW Forever style)
---------------------------------------------------------------------------
local function CreateSideTab(parent)
	local tab = CreateFrame("Frame", nil, parent, "LargeSideTabButtonTemplate")
	if tab.SetFillToInterior then
		tab:SetFillToInterior(true)
	end
	local function OnTabClick(self, mouseButton, upInside)
		if mouseButton == "LeftButton" and upInside ~= false and self.skillLineID then
			selectedSkillLine = self.skillLineID
			selectedRecipeID = nil
			Refresh()
		end
	end
	local measuredClick = ns.Measured("ProfessionBrowse: select profession tab", OnTabClick)
	if tab.SetCustomOnMouseUpHandler then
		tab:SetCustomOnMouseUpHandler(measuredClick)
	else
		tab:SetScript("OnMouseUp", measuredClick)
	end
	tab.GetTooltipTextSetupFunction = function(self)
		return function(tooltip)
			local prof = FindProfession(self.skillLineID)
			if not prof then return false end
			GameTooltip_SetTitle(tooltip, prof.name)
			local rank = FormatSkillRank(prof)
			if rank ~= "" then
				GameTooltip_AddHighlightLine(tooltip, rank)
			end
			if prof.cached then
				GameTooltip_AddNormalLine(tooltip, L.PROFBROWSE_TAB_COUNT:format(prof.recipeCount))
			else
				GameTooltip_AddColoredLine(tooltip, L.PROFBROWSE_TAB_UNCACHED, DISABLED_FONT_COLOR, true)
			end
			return true
		end
	end
	tab:HookScript("OnHide", ns.Measured("ProfessionBrowse: hide tab tooltip", HideTooltip))
	return tab
end

local function RenderTabs()
	local tabs = window.tabs
	local width, height = 48, 52
	local first = tabs[1]
	if not first and #currentProfessions > 0 then
		first = CreateSideTab(window)
		tabs[1] = first
	end
	if first and first.GetSize then
		local tw, th = first:GetSize()
		tw, th = ns.Number(tw), ns.Number(th)
		if tw and tw > 0 and tw < math.huge and th and th > 0 and th < math.huge then
			width, height = tw, th
		end
	end
	local step = height + 2
	local rows = math.max(1, math.floor((HEIGHT - 64) / step))
	for i, prof in ipairs(currentProfessions) do
		local tab = tabs[i] or CreateSideTab(window)
		tabs[i] = tab
		tab.skillLineID = prof.skillLineID
		tab.tooltipText = prof.name
		if tab.Icon then
			tab.Icon:SetTexture(prof.icon or BROWSE_ICON)
		end
		if tab.SetChecked then
			tab:SetChecked(prof.skillLineID == selectedSkillLine)
		end
		local idx = i - 1
		tab:ClearAllPoints()
		tab:SetPoint("TOPLEFT", window, "TOPRIGHT", math.floor(idx / rows) * (width + 2), -60 - (idx % rows) * step)
		tab:Show()
	end
	for i = #currentProfessions + 1, #tabs do
		tabs[i]:Hide()
	end
end

---------------------------------------------------------------------------
-- Left column: recipe list rows
---------------------------------------------------------------------------
local function MakeListRow(scroll, index)
	local row = CreateFrame("Button", nil, scroll.content)
	scroll.rows[index] = row
	row:SetSize(LIST_W - 26, ROW_H)
	row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_H)
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.selectedBg = row:CreateTexture(nil, "BACKGROUND")
	row.selectedBg:SetAllPoints()
	row.selectedBg:SetColorTexture(1, 0.82, 0, 0.16)
	row.selectedBg:Hide()
	row.skillIcon = row:CreateTexture(nil, "ARTWORK")
	row.skillIcon:SetSize(14, 14)
	row.skillIcon:SetPoint("LEFT", 4, 0)
	row.skillIcon:Hide()
	row.arrow = row:CreateTexture(nil, "OVERLAY")
	row.arrow:SetAtlas("bags-greenarrow")
	row.arrow:SetSize(14, 14)
	row.arrow:SetPoint("RIGHT", -4, 0)
	row.arrow:Hide()
	row.label = CreateLabel(row, "GameFontHighlightSmall")
	row.label:SetJustifyH("LEFT")
	row.label:SetWordWrap(false)
	row:SetScript("OnClick", ns.Measured("ProfessionBrowse: click list row", function(self)
		if self.kind == "category" then
			collapsed[self.categoryKey] = not collapsed[self.categoryKey]
			Refresh()
			return
		end
		local recipe = self.recipe
		if not recipe then return end
		local link = OutputLink(recipe)
		if link and ns.TryOnRecipe and ns.TryOnRecipe(link) then
			return
		end
		if recipe.outputItemID and IsModifiedClick and IsModifiedClick("CHATLINK") then
			InsertItemChatLink(recipe.outputItemID)
			return
		end
		selectedRecipeID = recipe.id
		Refresh()
	end))
	row:SetScript("OnEnter", ns.Measured("ProfessionBrowse: recipe row enter", ShowRowTooltip))
	row:SetScript("OnLeave", ns.Measured("ProfessionBrowse: recipe row leave", LeaveRow))
	row:SetScript("OnHide", ns.Measured("ProfessionBrowse: recipe row hide", LeaveRow))
	return row
end

local function RenderListRow(scroll, index, entry)
	local row = scroll.rows[index] or MakeListRow(scroll, index)
	local prevKind, prevRecipe = row.kind, row.recipe
	row.kind = entry.kind
	if entry.kind == "category" then
		if hoveredRow == row and prevKind ~= "category" then
			HideTooltip(row)
		end
		row.categoryKey, row.recipe, row.eval = entry.key, nil, nil
		row.selectedBg:Hide()
		row.skillIcon:Hide()
		row.arrow:Hide()
		row.label:SetFontObject("GameFontNormal")
		row.label:ClearAllPoints()
		row.label:SetPoint("LEFT", 4, 0)
		row.label:SetPoint("RIGHT", -4, 0)
		local mark = entry.collapsed and "+ " or "- "
		row.label:SetText(("%s%s (%d)"):format(mark, entry.name, entry.count))
		SetColor(row.label, NORMAL_FONT_COLOR, 1, 0.82, 0)
		row:Show()
		return
	end
	local recipe, eval = entry.recipe, entry.eval
	if hoveredRow == row and prevRecipe ~= recipe then
		HideTooltip(row)
	end
	row.categoryKey, row.recipe, row.eval = nil, recipe, eval
	local isSelected = recipe.id == selectedRecipeID
	row.selectedBg:SetShown(isSelected)
	local atlas = recipe.canSkillUp and SKILLUP_ATLAS[recipe.difficulty]
	if atlas then
		row.skillIcon:SetAtlas(atlas)
		row.skillIcon:Show()
	else
		row.skillIcon:Hide()
	end
	local link = OutputLink(recipe)
	local previewOn = link and ns.RecipePreviewOn and ns.RecipePreviewOn()
	local state = previewOn and ns.RecipeUpgradeState and ns.RecipeUpgradeState(link)
	if state and ns.SetItemComparisonArrow then
		ns.SetItemComparisonArrow(row.arrow, state)
	else
		row.arrow:Hide()
		if previewOn and recipe.outputItemID and C_Item and C_Item.IsItemDataCachedByID
			and not C_Item.IsItemDataCachedByID(recipe.outputItemID) then
			waitingForItems[recipe.outputItemID] = true
			if C_Item.GetItemInfo then
				C_Item.GetItemInfo(recipe.outputItemID)
			end
		end
	end
	row.label:SetFontObject("GameFontHighlightSmall")
	row.label:ClearAllPoints()
	row.label:SetPoint("LEFT", 22, 0)
	row.label:SetPoint("RIGHT", row.arrow:IsShown() and -20 or -4, 0)
	local suffix = eval and eval.craftable > 0 and (" [%d]"):format(eval.craftable) or ""
	row.label:SetText(recipe.name .. suffix)
	SetColor(row.label, isSelected and HIGHLIGHT_FONT_COLOR or RecipeTextColor(recipe), 1, 1, 1)
	row:Show()
	if hoveredRow == row and prevRecipe ~= recipe and row:IsMouseOver() then
		ShowRowTooltip(row)
	end
end

---------------------------------------------------------------------------
-- Live crafting status & detail delegation
---------------------------------------------------------------------------
UpdateCraftStatus = function()
	if not (window and window:IsShown()) then
		return
	end
	local craft = GetActiveCraft()
	local combat = InCombatLockdown()
	local prof = FindProfession(selectedSkillLine)
	window.switchBtn:SetEnabled(not craft.active and not combat and prof ~= nil)
	if craft.active then
		wasCrafting = true
		local label = craft.name or L.PROFBROWSE_CRAFTING_GENERIC
		if (craft.totalRemaining or 0) > 1 then
			window.status:SetText(L.PROFBROWSE_STATUS_RUNNING_COUNT:format(label, craft.totalRemaining))
		else
			window.status:SetText(L.PROFBROWSE_STATUS_RUNNING:format(label))
		end
		SetColor(window.status, GREEN_FONT_COLOR, 0.1, 1, 0.1)
	elseif wasCrafting then
		wasCrafting = false
		window.status:SetText(L.PROFBROWSE_STATUS_DONE)
		SetColor(window.status, NORMAL_FONT_COLOR, 1, 0.82, 0)
	else
		window.status:SetText(L.PROFBROWSE_STATUS_IDLE)
		SetColor(window.status, DISABLED_FONT_COLOR, 0.5, 0.5, 0.5)
	end
end

RenderDetails = function()
	local prof = FindProfession(selectedSkillLine)
	local recipe = selectedRecipeID and FindRecipeInCurrent(selectedRecipeID)
	local eval = recipe and currentEvalByID[recipe.id]
	RenderDetailPane(window, prof, recipe, eval, waitingForItems)
	UpdateCraftStatus()
end

---------------------------------------------------------------------------
-- Refresh & event watches (active only while the window is open)
---------------------------------------------------------------------------
local function QueueRefresh()
	if refreshPending or not (window and window:IsShown()) then
		return
	end
	refreshPending = true
	ns.After("ProfessionBrowse: refresh", 0, function()
		refreshPending = nil
		if window and window:IsShown() then
			Refresh()
		end
	end)
end

local function OnItemInfo(_, _, itemID, success)
	itemID = PositiveInteger(itemID)
	if itemID and waitingForItems[itemID] and not ns.Secret(success) and success then
		QueueRefresh()
	end
end

local function OnCraftEvent()
	if window and window:IsShown() then
		UpdateCraftStatus()
	end
end

local function SetWatches(active)
	active = not not active
	if watching == active then
		return
	end
	watching = active
	ProfessionBrowse:ToggleEvent("BAG_UPDATE_DELAYED", active, QueueRefresh)
	ProfessionBrowse:ToggleEvent("GET_ITEM_INFO_RECEIVED", active, OnItemInfo)
	ProfessionBrowse:ToggleEvent("TRADE_SKILL_CRAFT_BEGIN", active, OnCraftEvent)
	ProfessionBrowse:ToggleEvent("UPDATE_TRADESKILL_CAST_STOPPED", active, OnCraftEvent)
	ProfessionBrowse:ToggleEvent("PLAYER_REGEN_DISABLED", active, OnCraftEvent)
	ProfessionBrowse:ToggleEvent("PLAYER_REGEN_ENABLED", active, OnCraftEvent)
	ProfessionBrowse:TogglePlayerEvent("UNIT_SPELLCAST_START", active, OnCraftEvent)
	ProfessionBrowse:TogglePlayerEvent("UNIT_SPELLCAST_STOP", active, OnCraftEvent)
	ProfessionBrowse:TogglePlayerEvent("UNIT_SPELLCAST_SUCCEEDED", active, OnCraftEvent)
	ProfessionBrowse:TogglePlayerEvent("UNIT_SPELLCAST_INTERRUPTED", active, OnCraftEvent)
	ProfessionBrowse:TogglePlayerEvent("UNIT_SPELLCAST_FAILED", active, OnCraftEvent)
	BankView:SetStockListener(ProfessionBrowse, active and QueueRefresh or nil)
	if not active then
		wipe(waitingForItems)
		wasCrafting = false
		if hoveredRow then
			LeaveRow(hoveredRow)
		end
	end
end

Refresh = function()
	if not (window and window:IsShown()) then
		return
	end
	wipe(waitingForItems)
	currentProfessions = ListProfessions()
	if not FindProfession(selectedSkillLine) then
		selectedSkillLine = PickInitialProfession(currentProfessions, nil, selectedSkillLine)
		selectedRecipeID = nil
	end
	RenderTabs()
	local prof = FindProfession(selectedSkillLine)
	if not prof then
		window:SetTitle(L.PROFBROWSE_TITLE)
		window:SetPortraitToAsset(BROWSE_ICON)
		window.rankText:SetText("")
		currentRows, currentEvalByID = {}, {}
		UpdateScrollHeight(window.list, 0, ROW_H)
		window.listEmpty:SetText(L.PROFBROWSE_NO_PROFESSIONS)
		window.listEmpty:Show()
		RenderDetails()
		return
	end
	window:SetTitle(L.PROFBROWSE_WINDOW_TITLE:format(prof.name))
	window:SetPortraitToAsset(prof.icon or BROWSE_ICON)
	window.rankText:SetText(FormatSkillRank(prof))
	local bags, bank = GetStock()
	currentRows, currentEvalByID = BuildDisplayRows(prof.cached, filter, collapsed, bags, bank, waitingForItems)
	local selectedVisible = false
	local firstRecipeID
	for index, row in ipairs(currentRows) do
		if row.kind == "recipe" then
			if not firstRecipeID then firstRecipeID = row.recipe.id end
			if row.recipe.id == selectedRecipeID then selectedVisible = true end
		end
		RenderListRow(window.list, index, row)
	end
	if not selectedVisible then
		selectedRecipeID = firstRecipeID
		for index, row in ipairs(currentRows) do
			if row.kind == "recipe" and row.recipe.id == selectedRecipeID then
				RenderListRow(window.list, index, row)
			end
		end
	end
	UpdateScrollHeight(window.list, #currentRows, ROW_H)
	if not prof.cached then
		window.listEmpty:SetText(L.PROFBROWSE_OPEN_ONCE:format(prof.name))
		window.listEmpty:Show()
	elseif #currentRows == 0 then
		window.listEmpty:SetText(L.PROFBROWSE_NO_MATCH)
		window.listEmpty:Show()
	else
		window.listEmpty:Hide()
	end
	RenderDetails()
end

---------------------------------------------------------------------------
-- Window construction
---------------------------------------------------------------------------
local function CreateScrollList(parent, x, y, width, height)
	local inset = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")
	inset:SetSize(width, height)
	inset:SetPoint("TOPLEFT", x, y)
	local scroll = CreateFrame("ScrollFrame", nil, inset, "ScrollFrameTemplate")
	scroll:SetSize(width - 26, height - 10)
	scroll:SetPoint("TOPLEFT", 5, -5)
	scroll:EnableMouseWheel(true)
	scroll:SetPanExtent(ROW_H)
	if scroll.ScrollBar then
		scroll.ScrollBar:ClearAllPoints()
		scroll.ScrollBar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 4, 0)
		scroll.ScrollBar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 4, 0)
		if scroll.ScrollBar.SetHideIfUnscrollable then
			scroll.ScrollBar:SetHideIfUnscrollable(true)
		end
	end
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(width - 26, height - 10)
	scroll:SetScrollChild(content)
	scroll.inset, scroll.content, scroll.rows = inset, content, {}
	return scroll
end

local function BuildWindow()
	window = CreateFrame("Frame", "ForeverPlusProfessionBrowse", UIParent, "PortraitFrameTemplate")
	window:Hide()
	window:SetSize(WIDTH, HEIGHT)
	window:SetPoint("RIGHT", UIParent, "RIGHT", -84, 0)
	window:SetFrameStrata("DIALOG")
	if window.SetToplevel then
		window:SetToplevel(true)
	end
	window:SetClampedToScreen(true)
	window:EnableMouse(true)
	window:SetPortraitToAsset(BROWSE_ICON)
	window:SetTitle(L.PROFBROWSE_TITLE)
	window.CloseButton:SetScript("OnClick", ns.Measured("ProfessionBrowse: close", function() window:Hide() end))
	tinsert(UISpecialFrames, window:GetName())
	window.tabs = {}

	local rankText = CreateLabel(window, "GameFontHighlightSmall")
	rankText:SetPoint("TOPLEFT", 64, -34)
	window.rankText = rankText

	local search = CreateFrame("EditBox", nil, window, "SearchBoxTemplate")
	search:SetSize(220, 20)
	search:SetPoint("TOPRIGHT", -16, -30)
	search:SetAutoFocus(false)
	search:SetScript("OnTextChanged", ns.Measured("ProfessionBrowse: search", function(self)
		if SearchBoxTemplate_OnTextChanged then
			SearchBoxTemplate_OnTextChanged(self)
		end
		filter.query = PlainText(self:GetText()) or ""
		Refresh()
	end))
	search:SetScript("OnEscapePressed", ns.Measured("ProfessionBrowse: clear search focus", search.ClearFocus))
	window.search = search

	local makeable = CreateFilterCheck(window, L.PROFBROWSE_FILTER_MAKEABLE, "onlyMakeable", Refresh)
	makeable:SetPoint("TOPLEFT", 14, -62)
	local skillUp = CreateFilterCheck(window, L.PROFBROWSE_FILTER_SKILLUP, "onlySkillUp", Refresh)
	skillUp:SetPoint("LEFT", makeable.label, "RIGHT", 14, 0)
	local materials = CreateFilterCheck(window, L.PROFBROWSE_FILTER_MATERIALS, "withMaterials", Refresh)
	materials:SetPoint("LEFT", skillUp.label, "RIGHT", 14, 0)
	window.filterMakeable, window.filterSkillUp, window.filterMaterials = makeable, skillUp, materials

	window.list = CreateScrollList(window, 12, -88, LIST_W, LIST_H)
	window.listEmpty = CreateLabel(window.list.inset, "GameFontDisable")
	window.listEmpty:SetPoint("LEFT", 12, 0)
	window.listEmpty:SetPoint("RIGHT", -12, 0)
	window.listEmpty:SetJustifyH("CENTER")
	window.listEmpty:SetWordWrap(true)

	BuildDetailPane(window, function()
		return selectedSkillLine, selectedRecipeID and FindRecipeInCurrent(selectedRecipeID)
	end, UpdateCraftStatus)

	window.status = CreateLabel(window, "GameFontHighlightSmall")
	window.status:SetPoint("BOTTOMLEFT", 16, 12)
	window.status:SetPoint("BOTTOMRIGHT", -16, 12)
	window.status:SetJustifyH("LEFT")
	window.status:SetWordWrap(false)

	window:SetScript("OnShow", ns.Measured("ProfessionBrowse: start watches", function()
		SetWatches(true)
	end))
	window:SetScript("OnHide", ns.Measured("ProfessionBrowse: stop watches", function()
		SetWatches(false)
	end))
end

---------------------------------------------------------------------------
-- Public API & ProfessionsFrame shortcut
---------------------------------------------------------------------------
function ProfessionBrowse.Open(skillLineID)
	if not ProfessionBrowse.db.enabled then
		ns.PrintAlways(L.PROFBROWSE_DISABLED)
		return
	end
	if not window then
		BuildWindow()
	end
	currentProfessions = ListProfessions()
	selectedSkillLine = PickInitialProfession(currentProfessions, PositiveInteger(skillLineID), selectedSkillLine)
	selectedRecipeID = nil
	window:Show()
	if window.Raise then
		window:Raise()
	end
	Refresh()
end

function ProfessionBrowse.Toggle(skillLineID)
	if window and window:IsShown() and (not skillLineID or skillLineID == selectedSkillLine) then
		window:Hide()
		return
	end
	ProfessionBrowse.Open(skillLineID)
end

function ProfessionBrowse.AddMenuEntries(menu)
	ns.CreateOptionCheckbox(menu, L.PROFBROWSE_TITLE, "ProfessionBrowse", "enabled", L.PROFBROWSE_DESC)
	menu:CreateButton(L.PROFBROWSE_OPEN, function() ProfessionBrowse.Open() end)
		:SetEnabled(function() return ProfessionBrowse.db.enabled end)
end

UpdateShortcutPosition = function()
	if not (shortcut and craftingPage) then
		return
	end
	shortcut:ClearAllPoints()
	local link = craftingPage.LinkButton
	local workshop = ns:GetModule("Workshop")
	local workshopBtn = workshop and workshop.GetShortcut and workshop.GetShortcut()
	if link and link:IsShown() then
		if workshopBtn and workshopBtn:IsShown() then
			shortcut:SetPoint("LEFT", workshopBtn, "RIGHT", 3, 0)
		else
			shortcut:SetPoint("LEFT", link, "RIGHT", 3, 0)
		end
	elseif craftingPage.RankBar and craftingPage.RankBar:IsShown() then
		local bar = craftingPage.RankBar
		if shortcut.SetFrameLevel and bar.GetFrameLevel then
			local barLevel = ns.Number(bar:GetFrameLevel(), 0)
			shortcut:SetFrameLevel(math.max(10, barLevel + 5))
		end
		shortcut:SetPoint("LEFT", bar, "RIGHT", 5, -4)
	else
		shortcut:SetPoint("TOPRIGHT", craftingPage, "TOPRIGHT", -36, -40)
	end
end

local function CreateShortcut(page)
	-- Parented to CraftingPage (not LinkButton) so it remains visible on Smelting where LinkButton is hidden.
	-- Match HIGH strata so RankBar (HIGH strata in Blizzard_ProfessionsCrafting.xml) never covers or blocks it.
	local button = CreateFrame("Button", nil, page)
	button:SetSize(23, 23)
	if button.SetFrameStrata then
		button:SetFrameStrata("HIGH")
	end
	button:SetNormalAtlas("common-button-tertiary-square-normal")
	button:SetPushedAtlas("common-button-tertiary-square-pressed")
	button:SetHighlightTexture([[Interface\Buttons\UI-Common-MouseHilight]], "ADD")
	local icon = button:CreateTexture(nil, "OVERLAY")
	icon:SetPoint("CENTER")
	icon:SetSize(17, 17)
	icon:SetTexture(BROWSE_ICON)
	button:SetScript("OnClick", ns.Measured("ProfessionBrowse: profession shortcut", function()
		ProfessionBrowse.Toggle()
	end))
	button:SetScript("OnEnter", ns.Measured("ProfessionBrowse: shortcut tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
		GameTooltip_SetTitle(GameTooltip, L.PROFBROWSE_OPEN)
		GameTooltip_AddNormalLine(GameTooltip, L.PROFBROWSE_SHORTCUT_TIP, true)
		GameTooltip:Show()
	end))
	button:SetScript("OnLeave", ns.Measured("ProfessionBrowse: hide shortcut tooltip", HideTooltip))
	button:SetScript("OnHide", ns.Measured("ProfessionBrowse: hide shortcut tooltip", HideTooltip))
	button:SetShown(ProfessionBrowse.db.enabled)
	return button
end

P.OnCacheUpdated = function(skillLineID)
	if window and window:IsShown() and (not selectedSkillLine or selectedSkillLine == skillLineID) then
		Refresh()
	end
end

P.OnProfessionsChanged = function()
	if window and window:IsShown() then
		Refresh()
	end
end

P.OnOptionChangedUI = function(enabled)
	if shortcut then
		shortcut:SetShown(enabled)
		UpdateShortcutPosition()
	end
	if not enabled and window then
		window:Hide()
	end
end

P.InitUI = function()
	if not uiInitialized then
		uiInitialized = true
		ns.RegisterOptionListener(function(moduleName)
			if moduleName == "Workshop" then
				UpdateShortcutPosition()
			end
		end)
	end
	ns.OnAddOnLoaded("Blizzard_Professions", function()
		craftingPage = ProfessionsFrame and ProfessionsFrame.CraftingPage
		if not craftingPage then
			return
		end
		shortcut = CreateShortcut(craftingPage)
		UpdateShortcutPosition()
		local reposition = ns.Measured("ProfessionBrowse: position shortcut", UpdateShortcutPosition)
		craftingPage:HookScript("OnShow", reposition)
		if type(craftingPage.Refresh) == "function" then
			hooksecurefunc(craftingPage, "Refresh", reposition)
		end
	end)
end
