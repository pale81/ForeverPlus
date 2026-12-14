-- Account-wide player notes in a separate view of the Social window.
local _, ns = ...
local L = ns.L
local Notes = ns:GetModule("PlayerNotes")

local TAB_TOP, TAB_GAP = -122, 3 -- Blizzard_SocialUI's tab column
local NOTE_COLOR = { 0.7, 0.7, 0.7 }
local FILTERS = {
	{ label = L.NOTES_SOCIAL_ALL },
	{ label = L.NOTES_SOCIAL_FRIENDS, tag = "friend" },
	{ label = L.NOTES_SOCIAL_ENEMIES, tag = "enemy" },
}
local social, tab, panel, filter

function Notes:RefreshSocialTab(retainScroll)
	if not (panel and panel:IsShown()) then return end
	local rows = self.GetList(panel.Search:GetText(), filter)
	panel.Empty:SetShown(#rows == 0)
	local provider = CreateDataProvider(rows)
	panel.List:SetDataProvider(provider, retainScroll and ScrollBoxConstants.RetainScrollPosition or nil)
end

local function AddPlayer(tag)
	if Notes.MarkByName(panel.PlayerName:GetText(), tag) then
		local switchFilter = filter and filter ~= tag
		if switchFilter then filter = tag end
		panel.PlayerName:SetText("")
		panel.PlayerName:ClearFocus()
		if panel.Search:GetText() ~= "" then
			panel.Search:SetText("")
		elseif switchFilter then
			Notes:RefreshSocialTab()
		end
	else
		panel.Notice:Show()
		panel.PlayerName:SetFocus()
	end
end

local function ShowAddMenu(owner)
	if strtrim(panel.PlayerName:GetText()) == "" then return end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		ns.AddSortedMenuEntries(root, function(menu)
			menu:CreateButton(L.NOTES_SOCIAL_ADD_FRIEND, function() AddPlayer("friend") end)
			menu:CreateButton(L.NOTES_SOCIAL_ADD_ENEMY, function() AddPlayer("enemy") end)
		end)
	end)
end

local function ShowListMenu(owner)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(L.NOTES_SOCIAL_FILTER)
		for _, item in ipairs(FILTERS) do
			ns.CreateMenuRadio(root, item.label, function() return filter == item.tag end, function()
				filter = item.tag
				Notes:RefreshSocialTab()
			end)
		end
		root:CreateDivider()
		ns.AddSortedMenuEntries(root, function(menu)
			ns.CreateOptionCheckbox(menu, L.NOTES_CHAT_MARKS, "PlayerNotes", "chatMarks", L.NOTES_CHAT_MARKS_DESC)
			ns.CreateOptionCheckbox(menu, L.NOTES_RECENT_MARKS, "PlayerNotes", "recentMarks", L.NOTES_RECENT_MARKS_DESC)
			ns.CreateOptionCheckbox(menu, L.NOTES_TOOLTIP, "PlayerNotes", "tooltip", L.NOTES_TOOLTIP_DESC)
			ns.CreateOptionCheckbox(menu, L.NOTES_WARN, "PlayerNotes", "enemyWarn", L.NOTES_WARN_DESC)
		end)
	end)
end

local function ShowEntryMenu(row)
	local item = row.playerNote
	local entry = Notes.Get(item.key)
	if not entry then return end
	MenuUtil.CreateContextMenu(row, function(_, root)
		root:CreateTitle(item.name)
		ns.AddSortedMenuEntries(root, function(menu)
			Notes.AddEntryMenu(menu, item.key, item.name, entry.name)
		end)
	end)
end

local function ShowEntryTooltip(row)
	local item = row.playerNote
	local entry = Notes.Get(item.key)
	if not (entry and (entry.note or entry.seen)) then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip_SetTitle(GameTooltip, item.name)
	if type(entry.note) == "string" then GameTooltip_AddNormalLine(GameTooltip, entry.note, true) end
	if type(entry.seen) == "number" then
		GameTooltip_AddNormalLine(GameTooltip, L.NOTES_SEEN:format(date(L.NOTES_DATE, entry.seen)))
	end
	GameTooltip:Show()
end

local function InitializeRow(row, item)
	if not row.Tag then
		row.Name:SetPoint("RIGHT", row, "RIGHT", -105, 0)
		row.Tag = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.Tag:SetPoint("RIGHT", -8, 0)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		row:SetScript("OnClick", ns.Measured("PlayerNotes: entry menu", ShowEntryMenu))
		row:SetScript("OnEnter", ns.Measured("PlayerNotes: entry tooltip", ShowEntryTooltip))
		row:SetScript("OnLeave", GameTooltip_Hide)
	end
	row.playerNote = item
	row.Name:SetText(item.name)
	local mark = Notes.GetMark(item)
	row.Tag:SetText(mark and mark.label or L.NOTES_TITLE)
	row.Tag:SetTextColor(unpack(mark and mark.color or NOTE_COLOR))
end

local function CreateList()
	local list = CreateFrame("Frame", nil, panel, "WowScrollBoxList")
	list:SetPoint("TOPLEFT", panel.Search, "BOTTOMLEFT", 0, -12)
	list:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -24, 62)
	local scrollBar = CreateFrame("EventFrame", nil, panel, "MinimalScrollBar")
	scrollBar:SetPoint("TOPLEFT", list, "TOPRIGHT", 4, 0)
	scrollBar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 4, 0)
	local view = CreateScrollBoxListLinearView()
	view:SetElementExtent(24)
	view:SetElementInitializer("SocialUIIgnoreListEntryTemplate", ns.Measured("PlayerNotes: init social row", InitializeRow))
	ScrollUtil.InitScrollBoxListWithScrollBar(list, scrollBar, view)
	panel.List = list

	panel.Empty = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	panel.Empty:SetPoint("TOP", list, "TOP", 0, -20)
	panel.Empty:SetText(L.NOTES_SOCIAL_EMPTY)
end

local function CreateAddControls()
	local enemy = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	enemy:SetSize(84, 22)
	enemy:SetPoint("BOTTOMRIGHT", -14, 14)
	enemy:SetText(L.NOTES_ENEMY)
	enemy:SetScript("OnClick", ns.Measured("PlayerNotes: add enemy", function() AddPlayer("enemy") end))
	local friend = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	friend:SetSize(84, 22)
	friend:SetPoint("RIGHT", enemy, "LEFT", -6, 0)
	friend:SetText(L.NOTES_FRIEND)
	friend:SetScript("OnClick", ns.Measured("PlayerNotes: add friend", function() AddPlayer("friend") end))

	local name = CreateFrame("EditBox", nil, panel, "InputBoxInstructionsTemplate")
	name:SetAutoFocus(false)
	name:SetMaxLetters(120)
	name:SetPoint("LEFT", panel, "LEFT", 14, 0)
	name:SetPoint("RIGHT", friend, "LEFT", -10, 0)
	name:SetPoint("BOTTOM", panel, "BOTTOM", 0, 14)
	name:SetHeight(22)
	name.Instructions:SetText(L.NOTES_SOCIAL_NAME)
	name:SetScript("OnEnterPressed", ns.Measured("PlayerNotes: add menu", ShowAddMenu))
	panel.Notice = panel:CreateFontString(nil, "OVERLAY", "GameFontRedSmall")
	panel.Notice:SetPoint("BOTTOMLEFT", 14, 42)
	panel.Notice:SetText(L.NOTES_SOCIAL_BAD_NAME)
	panel.Notice:Hide()
	name:HookScript("OnTextChanged", function() panel.Notice:Hide() end)
	panel.PlayerName = name
end

local function CreatePanel()
	-- Overlay the content area with addon-owned frames. The Social UI owns its tab selection and content.
	panel = CreateFrame("Frame", nil, social)
	panel:Hide()
	panel:SetFrameStrata("DIALOG") -- the native recruit-a-friend view can use a HIGH-strata model
	panel:EnableMouse(true)
	panel:SetPoint("TOPLEFT", social.BattleNetBar, "BOTTOMLEFT", 0, 0)
	panel:SetPoint("BOTTOMRIGHT", social, "BOTTOMRIGHT", -4, 5)
	local background = panel:CreateTexture(nil, "BACKGROUND")
	background:SetAllPoints()
	background:SetColorTexture(0.045, 0.03, 0.018, 1)

	local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 14, -13)
	title:SetText(L.NOTES_SOCIAL_TITLE)
	local menu = CreateFrame("Button", nil, panel)
	menu:SetPoint("TOPRIGHT", -14, -9)
	menu:SetSize(28, 28)
	menu:SetNormalAtlas("common-button-tertiary-square-normal")
	menu:SetPushedAtlas("common-button-tertiary-square-pressed")
	menu:SetHighlightAtlas("common-button-tertiary-square-normal", "ADD")
	local icon = menu:CreateTexture(nil, "OVERLAY")
	icon:SetPoint("CENTER")
	icon:SetAtlas("friends-icon-menu", true)
	menu:SetScript("OnClick", ns.Measured("PlayerNotes: list menu", ShowListMenu))
	menu:SetScript("OnEnter", function(owner)
		GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, L.NOTES_SOCIAL_MENU)
		GameTooltip:Show()
	end)
	menu:SetScript("OnLeave", GameTooltip_Hide)

	local search = CreateFrame("EditBox", nil, panel, "SearchBoxTemplate")
	search:SetPoint("TOPLEFT", 14, -43)
	search:SetPoint("RIGHT", panel, "RIGHT", -14, 0)
	search:SetHeight(22)
	search:HookScript("OnTextChanged", ns.Measured("PlayerNotes: search", function() Notes:RefreshSocialTab() end))
	panel.Search = search
	CreateList()
	CreateAddControls()
end

local function ClosePanel()
	if not (panel and panel:IsShown()) then return end
	panel:Hide()
	panel.Search:ClearFocus()
	panel.PlayerName:ClearFocus()
	panel.Notice:Hide()
	tab:SetChecked(false)
end

local function TogglePanel()
	if not (Notes.db.enabled and Notes.db.socialTab) then return end
	if panel and panel:IsShown() then
		ClosePanel()
		return
	end
	if not panel then CreatePanel() end
	-- Keep the addon view above the active content, while leaving the Battle.net controls accessible.
	local content = social.activeContentFrame or social
	panel:SetFrameLevel(content:GetFrameLevel() + 10)
	panel:Show()
	tab:SetChecked(true)
	Notes:RefreshSocialTab()
end

function Notes:UpdateSocialTabVisibility()
	if not tab then return end
	local show = self.db.enabled and self.db.socialTab
	if not show then ClosePanel() end
	tab:SetShown(show)
	if not show then return end
	local count = #social.availableTabData
	tab:ClearAllPoints()
	tab:SetPoint("TOPLEFT", social, "TOPRIGHT", 0, TAB_TOP - count * (tab:GetHeight() + TAB_GAP))
end

function Notes:InitializeSocialTab()
	ns.OnAddOnLoaded("Blizzard_SocialUI", function()
		local frame = SocialUIFrame
		if tab or not frame or type(frame.RefreshTabs) ~= "function" or type(frame.SelectTab) ~= "function" then return end
		social = frame
		tab = CreateFrame("Button", nil, social, "SocialUITabTemplate")
		tab:Initialize({ tabName = L.NOTES_SOCIAL_TITLE, iconAtlas = "common-icon-checkmark" })
		tab:SetFillToInterior(true, 22)
		tab:SetChecked(false)
		tab:SetScript("OnClick", ns.Measured("PlayerNotes: open social tab", TogglePanel))
		hooksecurefunc(social, "RefreshTabs", ns.Measured("PlayerNotes: position social tab", function()
			Notes:UpdateSocialTabVisibility()
		end))
		hooksecurefunc(social, "SelectTab", ns.Measured("PlayerNotes: close social view", ClosePanel))
		social:HookScript("OnHide", ns.Measured("PlayerNotes: close social window", ClosePanel))
		Notes:UpdateSocialTabVisibility()
	end)
end
