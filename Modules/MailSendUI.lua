-- MailSend: compact recipient bar and category quick-attach panel on SendMailFrame,
-- plus direct options menu button on MailFrame.
local _, ns = ...
local L = ns.L
local MailSend = ns:GetModule("MailSend")
local P = ns.MailSendPrivate

local CATEGORIES = P.CATEGORIES
local IsFrameShown = P.IsFrameShown
local MAX_PREVIEW_ITEMS = P.MAX_PREVIEW_ITEMS
local LowerName = P.LowerName
local PlayerIdentity = P.PlayerIdentity

local PANEL_WIDTH = 216
local PAD = 10
local INNER_WIDTH = PANEL_WIDTH - PAD * 2
local ROW_HEIGHT = 20
local ROW_GAP = 3
local CAT_HEIGHT = 22
local CAT_GAP = 4
local CAT_WIDTH = math.floor((INNER_WIDTH - CAT_GAP) / 2)
local MAX_ALT_BUTTONS = 10

local panel
local menuButton
local hooksInstalled = false
local hoveredButton
local cachedItemsByCategory = {}

local function HasAtlas(name)
	return C_Texture and type(C_Texture.GetAtlasInfo) == "function" and C_Texture.GetAtlasInfo(name) ~= nil
end

local function ClassColorRGB(classFile)
	local color = classFile and C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(classFile)
	if color then
		return color.r, color.g, color.b
	end
	return 1, 1, 1
end

local function ClassDisplayName(classFile)
	if not classFile then
		return nil
	end
	if type(LOCALIZED_CLASS_NAMES_MALE) == "table" and LOCALIZED_CLASS_NAMES_MALE[classFile] then
		return LOCALIZED_CLASS_NAMES_MALE[classFile]
	end
	return classFile
end

local function CurrentRecipientLower()
	if not (SendMailNameEditBox and type(SendMailNameEditBox.GetText) == "function") then
		return ""
	end
	return LowerName(SendMailNameEditBox:GetText())
end

local function ExtraCharacterSources()
	local sources = {}
	local timers = ns:GetModule("AccountTimers")
	if timers and timers.db and type(timers.db.characters) == "table" then
		sources[#sources + 1] = timers.db.characters
	end
	if ns.db and type(ns.db.inventories) == "table" then
		sources[#sources + 1] = ns.db.inventories
	end
	return sources
end

local function IsOwnerTooltip(owner)
	if not (GameTooltip and owner) then
		return false
	end
	if type(GameTooltip.IsOwned) == "function" then
		return GameTooltip:IsOwned(owner)
	end
	return type(GameTooltip.GetOwner) == "function" and GameTooltip:GetOwner() == owner or false
end

---------------------------------------------------------------------------
-- Tooltips (Shift-only item preview with live MODIFIER_STATE_CHANGED)
---------------------------------------------------------------------------
local function ShowRecipientTooltip(button)
	local entry = button.entry
	if not entry then
		return
	end
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	local r, g, b = ClassColorRGB(entry.class)
	GameTooltip:AddLine(entry.name, r, g, b)
	if entry.isRecent then
		GameTooltip:AddLine(L.MAILSEND_RECENT_TOOLTIP, 0.8, 0.8, 0.8, true)
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip_AddInstructionLine(GameTooltip, L.MAILSEND_RECENT_HINT)
	else
		local meta = {}
		if entry.level and entry.level > 0 then
			meta[#meta + 1] = L.MAILSEND_LEVEL_FMT:format(entry.level)
		end
		local className = ClassDisplayName(entry.class)
		if className then
			meta[#meta + 1] = className
		end
		if #meta > 0 then
			GameTooltip:AddLine(table.concat(meta, " · "), 0.85, 0.85, 0.85)
		end
		if entry.allProfessions and #entry.allProfessions > 0 then
			for _, prof in ipairs(entry.allProfessions) do
				local right = prof.rank > 0 and tostring(prof.rank) or nil
				if right then
					GameTooltip:AddDoubleLine(prof.name, right, 1, 0.82, 0, 1, 1, 1)
				else
					GameTooltip:AddLine(prof.name, 1, 0.82, 0)
				end
			end
		end
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		GameTooltip_AddInstructionLine(GameTooltip, L.MAILSEND_RECIPIENT_HINT)
	end
	GameTooltip:Show()
end

local function ShowCategoryTooltip(button)
	local cat = button.category
	if not cat then
		return
	end
	local items = cachedItemsByCategory[cat.key] or {}
	local free, _, limit = MailSend.FreeAttachmentSlots()
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip:AddLine(L[cat.labelKey], 1, 0.82, 0)
	GameTooltip:AddLine(L[cat.descKey], 0.9, 0.9, 0.9, true)
	GameTooltip:AddLine(L.MAILSEND_CAT_STATUS:format(#items, #free, limit), 0.75, 0.85, 1)

	if #items == 0 then
		GameTooltip:AddLine(L.MAILSEND_CAT_NONE, 0.65, 0.65, 0.65, true)
	else
		local showItems = IsShiftKeyDown and IsShiftKeyDown()
		if showItems then
			GameTooltip_AddBlankLineToTooltip(GameTooltip)
			GameTooltip:AddLine(L.MAILSEND_SHIFT_PREVIEW_HEADER, 1, 0.82, 0)
			local shown = math.min(#items, MAX_PREVIEW_ITEMS)
			for i = 1, shown do
				local item = items[i]
				local label = item.link or item.name or ("#" .. tostring(item.itemID))
				if item.stackCount and item.stackCount > 1 then
					GameTooltip:AddDoubleLine(label, "x" .. tostring(item.stackCount), 1, 1, 1, 0.85, 0.85, 0.85, true, 8)
				else
					GameTooltip:AddLine(label, 1, 1, 1, true, 8)
				end
			end
			if #items > shown then
				GameTooltip:AddLine(L.MAILSEND_SHIFT_PREVIEW_MORE:format(#items - shown), 0.7, 0.7, 0.7)
			end
		end
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		if #free == 0 then
			GameTooltip:AddLine(L.MAILSEND_CAT_FULL, 1, 0.35, 0.35, true)
		else
			GameTooltip_AddInstructionLine(GameTooltip, L.MAILSEND_CAT_CLICK_HINT)
		end
		if not showItems then
			GameTooltip:AddLine(L.MAILSEND_SHIFT_PREVIEW_HINT, 0.7, 0.7, 0.7, true)
		end
	end
	GameTooltip:Show()
end

function P.RefreshHoveredTooltip()
	if not hoveredButton or not hoveredButton:IsVisible() or not IsOwnerTooltip(hoveredButton) then
		return
	end
	if hoveredButton.category then
		ShowCategoryTooltip(hoveredButton)
	end
end

---------------------------------------------------------------------------
-- Direct options menu button on MailFrame
---------------------------------------------------------------------------
local function OpenMailOptionsMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(L.MAILSEND_TITLE)
		ns.AddSortedMenuEntries(root, function(menu)
			ns.CreateOptionCheckbox(menu, L.MAILSEND_ENABLE, "MailSend", "enabled", L.MAILSEND_ENABLE_DESC)
			local function SetChild(key, label, desc)
				local box = ns.CreateOptionCheckbox(menu, label, "MailSend", key, desc)
				if box and box.SetEnabled then
					box:SetEnabled(function()
						return MailSend.db.enabled == true
					end)
				end
			end
			SetChild("showCategories", L.MAILSEND_SHOW_CATEGORIES, L.MAILSEND_SHOW_CATEGORIES_DESC)
			SetChild("showRecent", L.MAILSEND_SHOW_RECENT, L.MAILSEND_SHOW_RECENT_DESC)
			SetChild("showProfessions", L.MAILSEND_SHOW_PROFESSIONS, L.MAILSEND_SHOW_PROFESSIONS_DESC)
			SetChild("chatSummary", L.MAILSEND_CHAT_SUMMARY, L.MAILSEND_CHAT_SUMMARY_DESC)
		end)
	end)
end

local function EnsureMenuButton()
	if menuButton or not (MailFrame and MailFrame.CloseButton and MenuUtil and MenuUtil.CreateContextMenu) then
		return menuButton
	end
	local close = MailFrame.CloseButton
	local button = CreateFrame("Button", nil, MailFrame)
	button:SetSize(16, 16)
	button:SetPoint("RIGHT", close, "LEFT", -4, 0)
	if close.GetFrameLevel then
		button:SetFrameLevel(close:GetFrameLevel())
	end
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	if icon.SetAtlas and HasAtlas("ui-questtrackerbutton-filter") then
		icon:SetAtlas("ui-questtrackerbutton-filter")
	else
		icon:SetTexture([[Interface\ChatFrame\ChatFrameExpandArrow]])
	end
	if button.SetHighlightAtlas and HasAtlas("ui-questtrackerbutton-yellow-highlight") then
		button:SetHighlightAtlas("ui-questtrackerbutton-yellow-highlight", "ADD")
	end
	button:SetScript("OnClick", ns.Measured("MailSend: options menu", OpenMailOptionsMenu))
	button:SetScript("OnEnter", ns.Measured("MailSend: menu tip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(L.MAILSEND_MENU_TOOLTIP, 1, 1, 1)
		GameTooltip:Show()
	end))
	button:SetScript("OnLeave", GameTooltip_Hide)
	menuButton = button
	return button
end

---------------------------------------------------------------------------
-- Panel & button pools
---------------------------------------------------------------------------
local function StyleChipButton(button)
	local bg = button:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.08, 0.10, 0.14, 0.85)
	button.Bg = bg

	local border = ns.CreatePixelBorder and ns.CreatePixelBorder(button, button, 1) or nil
	button.Border = border
	if border then
		border:ShowColor(0.35, 0.32, 0.25, 0.7)
	end

	local hl = button:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 0.82, 0, 0.16)
	button.Highlight = hl
end

local function SetChipSelected(button, selected)
	if not button then
		return
	end
	if button.Bg then
		if selected then
			button.Bg:SetColorTexture(0.22, 0.18, 0.08, 0.92)
		else
			button.Bg:SetColorTexture(0.08, 0.10, 0.14, 0.85)
		end
	end
	if button.Border then
		if selected then
			button.Border:ShowColor(1, 0.82, 0, 0.95)
		else
			button.Border:ShowColor(0.35, 0.32, 0.25, 0.7)
		end
	end
end

local function OnRecipientClick(self, mouseButton)
	local entry = self.entry
	if not entry then
		return
	end
	if mouseButton == "RightButton" and entry.isRecent then
		MailSend.RemoveRecentRecipient(entry.name)
		if IsOwnerTooltip(self) then
			GameTooltip:Hide()
		end
		P.RefreshUI()
		return
	end
	if MailSend.SetRecipient(entry.name) then
		if type(PlaySound) == "function" and SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON then
			PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		end
		P.UpdateRecipientHighlight()
	end
end

local function CreateRecipientButton(parent)
	local button = CreateFrame("Button", nil, parent)
	button:SetHeight(ROW_HEIGHT)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	StyleChipButton(button)

	local nameText = button:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	nameText:SetPoint("LEFT", button, "LEFT", 6, 0)
	nameText:SetJustifyH("LEFT")
	nameText:SetWordWrap(false)
	button.Name = nameText

	local profText = button:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	profText:SetPoint("RIGHT", button, "RIGHT", -6, 0)
	profText:SetJustifyH("RIGHT")
	profText:SetWordWrap(false)
	button.Prof = profText

	nameText:SetPoint("RIGHT", profText, "LEFT", -4, 0)

	button:SetScript("OnClick", ns.Measured("MailSend: pick recipient", OnRecipientClick))
	button:SetScript("OnEnter", ns.Measured("MailSend: recipient tip", function(self)
		hoveredButton = self
		ShowRecipientTooltip(self)
	end))
	button:SetScript("OnLeave", ns.Measured("MailSend: recipient leave", function(self)
		if hoveredButton == self then
			hoveredButton = nil
		end
		GameTooltip:Hide()
	end))
	return button
end

local function OnCategoryClick(self)
	local cat = self.category
	if not cat then
		return
	end
	local attached, reason, remaining = MailSend.AttachCategory(cat.key)
	if attached > 0 then
		if type(PlaySound) == "function" and SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON then
			PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		end
		if MailSend.db.chatSummary then
			if remaining > 0 then
				ns.Print(L.MAILSEND_ATTACHED_MORE, L[cat.labelKey], attached, remaining)
			else
				ns.Print(L.MAILSEND_ATTACHED, L[cat.labelKey], attached)
			end
		end
	elseif MailSend.db.chatSummary then
		if reason == "cursor" then
			ns.Print(L.MAILSEND_ERR_CURSOR)
		elseif reason == "combat" then
			ns.Print(L.MAILSEND_ERR_COMBAT)
		elseif reason == "full" then
			ns.Print(L.MAILSEND_ERR_FULL)
		end
	end
	P.RefreshUI()
	if hoveredButton == self and IsOwnerTooltip(self) then
		ShowCategoryTooltip(self)
	end
end

local function CreateCategoryButton(parent, cat)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(CAT_WIDTH, CAT_HEIGHT)
	button:RegisterForClicks("LeftButtonUp")
	if button.SetMotionScriptsWhileDisabled then
		button:SetMotionScriptsWhileDisabled(true)
	end
	StyleChipButton(button)
	button.category = cat

	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetSize(14, 14)
	icon:SetPoint("LEFT", button, "LEFT", 4, 0)
	icon:SetTexture(cat.icon)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	button.Icon = icon

	local count = button:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	count:SetPoint("RIGHT", button, "RIGHT", -4, 0)
	count:SetJustifyH("RIGHT")
	count:SetWordWrap(false)
	button.Count = count

	local label = button:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	label:SetPoint("LEFT", icon, "RIGHT", 4, 0)
	label:SetPoint("RIGHT", count, "LEFT", -2, 0)
	label:SetJustifyH("LEFT")
	label:SetWordWrap(false)
	label:SetText(L[cat.labelKey])
	button.Label = label

	button:SetScript("OnClick", ns.Measured("MailSend: attach category", OnCategoryClick))
	button:SetScript("OnEnter", ns.Measured("MailSend: category tip", function(self)
		hoveredButton = self
		ShowCategoryTooltip(self)
	end))
	button:SetScript("OnLeave", ns.Measured("MailSend: category leave", function(self)
		if hoveredButton == self then
			hoveredButton = nil
		end
		GameTooltip:Hide()
	end))
	return button
end

local function UpdateAnchor()
	if not (panel and SendMailFrame) then
		return
	end
	panel:ClearAllPoints()
	if IsFrameShown(OpenMailFrame) then
		panel:SetPoint("TOPLEFT", OpenMailFrame, "TOPRIGHT", 4, -22)
		return
	end
	local right = type(SendMailFrame.GetRight) == "function" and ns.Number(SendMailFrame:GetRight())
	local screenWidth = type(GetScreenWidth) == "function" and ns.Number(GetScreenWidth())
	if right and screenWidth and (right + PANEL_WIDTH + 8 > screenWidth) then
		panel:SetPoint("TOPRIGHT", SendMailFrame, "TOPLEFT", -4, -22)
	else
		panel:SetPoint("TOPLEFT", SendMailFrame, "TOPRIGHT", 4, -22)
	end
end

local function CreatePanel()
	if panel or not SendMailFrame then
		return panel
	end
	local frame = CreateFrame("Frame", "ForeverPlusMailSendPanel", SendMailFrame, "TooltipBackdropTemplate")
	frame:SetWidth(PANEL_WIDTH)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	if frame.NineSlice then
		if frame.NineSlice.SetBorderColor and ns.PANEL_BORDER then
			frame.NineSlice:SetBorderColor(ns.PANEL_BORDER[1], ns.PANEL_BORDER[2], ns.PANEL_BORDER[3], 1)
		end
		if frame.NineSlice.SetCenterColor then
			frame.NineSlice:SetCenterColor(0.15, 0.17, 0.23, 0.96)
		end
	end

	local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	title:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -PAD)
	title:SetText(L.MAILSEND_PANEL_TITLE)
	frame.Title = title

	local slotCount = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	slotCount:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -PAD - 2)
	frame.SlotCount = slotCount

	local altsHeader = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	altsHeader:SetText(L.MAILSEND_ALTS_HEADER)
	frame.AltsHeader = altsHeader

	local emptyAlts = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	emptyAlts:SetWidth(INNER_WIDTH)
	emptyAlts:SetJustifyH("LEFT")
	emptyAlts:SetText(L.MAILSEND_NO_ALTS)
	frame.EmptyAlts = emptyAlts

	local recentHeader = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	recentHeader:SetText(L.MAILSEND_RECENT_HEADER)
	frame.RecentHeader = recentHeader

	local catDivider = frame:CreateTexture(nil, "ARTWORK")
	catDivider:SetHeight(1)
	catDivider:SetColorTexture(1, 0.82, 0, 0.25)
	frame.CatDivider = catDivider

	local catHeader = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	catHeader:SetText(L.MAILSEND_CATEGORIES_HEADER)
	frame.CatHeader = catHeader

	local clearButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	clearButton:SetSize(64, 18)
	clearButton:SetText(L.MAILSEND_CLEAR)
	clearButton:SetScript("OnClick", ns.Measured("MailSend: clear attachments", function()
		MailSend.ClearAttachments()
		P.RefreshUI()
	end))
	clearButton:SetScript("OnEnter", ns.Measured("MailSend: clear tip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(L.MAILSEND_CLEAR_DESC, 1, 1, 1, true)
		GameTooltip:Show()
	end))
	clearButton:SetScript("OnLeave", GameTooltip_Hide)
	frame.ClearButton = clearButton

	frame.altButtons = {}
	frame.recentButtons = {}
	frame.catButtons = {}
	for i, cat in ipairs(CATEGORIES) do
		frame.catButtons[i] = CreateCategoryButton(frame, cat)
	end

	frame:HookScript("OnHide", ns.Measured("MailSend: panel hide", function()
		hoveredButton = nil
	end))

	panel = frame
	UpdateAnchor()
	return panel
end

---------------------------------------------------------------------------
-- Rendering & layout
---------------------------------------------------------------------------
local function ProfessionSummary(entry)
	if not (MailSend.db.showProfessions and entry.primaryProfessions and #entry.primaryProfessions > 0) then
		return ""
	end
	local parts = {}
	for i = 1, math.min(#entry.primaryProfessions, 2) do
		parts[#parts + 1] = entry.primaryProfessions[i].short
	end
	return table.concat(parts, "/")
end

function P.UpdateRecipientHighlight()
	if not (panel and panel:IsShown()) then
		return
	end
	local current = CurrentRecipientLower()
	for _, btn in ipairs(panel.altButtons) do
		if btn:IsShown() and btn.entry then
			SetChipSelected(btn, current ~= "" and LowerName(btn.entry.name) == current)
		end
	end
	for _, btn in ipairs(panel.recentButtons) do
		if btn:IsShown() and btn.entry then
			SetChipSelected(btn, current ~= "" and LowerName(btn.entry.name) == current)
		end
	end
end

function P.RefreshUI()
	if not panel then
		return
	end
	if not (MailSend.db.enabled and IsFrameShown(SendMailFrame)) then
		panel:Hide()
		return
	end

	UpdateAnchor()

	local free, occupied, limit = MailSend.FreeAttachmentSlots()
	panel.SlotCount:SetText(("%d/%d"):format(occupied, limit))
	if #free == 0 then
		panel.SlotCount:SetTextColor(1, 0.35, 0.35)
	elseif occupied > 0 then
		panel.SlotCount:SetTextColor(1, 0.82, 0)
	else
		panel.SlotCount:SetTextColor(0.7, 0.7, 0.7)
	end

	local alts, recent = MailSend.CollectRecipients(MailSend.db, PlayerIdentity(), ExtraCharacterSources())
	local current = CurrentRecipientLower()
	local y = PAD + 22

	-- Own characters section
	panel.AltsHeader:ClearAllPoints()
	panel.AltsHeader:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -y)
	panel.AltsHeader:Show()
	y = y + 15

	local shownAlts = math.min(#alts, MAX_ALT_BUTTONS)
	if shownAlts == 0 then
		panel.EmptyAlts:ClearAllPoints()
		panel.EmptyAlts:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -y)
		panel.EmptyAlts:Show()
		y = y + 26
	else
		panel.EmptyAlts:Hide()
		for i = 1, shownAlts do
			local btn = panel.altButtons[i]
			if not btn then
				btn = CreateRecipientButton(panel)
				panel.altButtons[i] = btn
			end
			local entry = alts[i]
			btn.entry = entry
			btn:SetWidth(INNER_WIDTH)
			btn:ClearAllPoints()
			btn:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -y)
			btn.Name:SetText(entry.name)
			btn.Name:SetTextColor(ClassColorRGB(entry.class))
			btn.Prof:SetText(ProfessionSummary(entry))
			SetChipSelected(btn, current ~= "" and LowerName(entry.name) == current)
			btn:Show()
			y = y + ROW_HEIGHT + ROW_GAP
		end
	end
	for i = shownAlts + 1, #panel.altButtons do
		panel.altButtons[i]:Hide()
	end

	-- Recent recipients section
	if MailSend.db.showRecent and #recent > 0 then
		y = y + 4
		panel.RecentHeader:ClearAllPoints()
		panel.RecentHeader:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -y)
		panel.RecentHeader:Show()
		y = y + 15
		local chipWidth = CAT_WIDTH
		for i, entry in ipairs(recent) do
			local btn = panel.recentButtons[i]
			if not btn then
				btn = CreateRecipientButton(panel)
				panel.recentButtons[i] = btn
			end
			btn.entry = entry
			local col = (i - 1) % 2
			local row = math.floor((i - 1) / 2)
			btn:SetWidth(chipWidth)
			btn:ClearAllPoints()
			btn:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD + col * (chipWidth + CAT_GAP), -(y + row * (ROW_HEIGHT + ROW_GAP)))
			btn.Name:SetText(entry.name)
			btn.Name:SetTextColor(0.92, 0.92, 0.92)
			btn.Prof:SetText("")
			SetChipSelected(btn, current ~= "" and LowerName(entry.name) == current)
			btn:Show()
		end
		local recentRows = math.ceil(#recent / 2)
		y = y + recentRows * (ROW_HEIGHT + ROW_GAP)
		for i = #recent + 1, #panel.recentButtons do
			panel.recentButtons[i]:Hide()
		end
	else
		panel.RecentHeader:Hide()
		for i = 1, #panel.recentButtons do
			panel.recentButtons[i]:Hide()
		end
	end

	-- Category buttons section
	if MailSend.db.showCategories then
		cachedItemsByCategory = MailSend.ScanBagCategories()
		local locked = IsFrameShown(SendMailFrameLockSendMail)

		y = y + 5
		panel.CatDivider:ClearAllPoints()
		panel.CatDivider:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -y)
		panel.CatDivider:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, -y)
		panel.CatDivider:Show()
		y = y + 7

		panel.CatHeader:ClearAllPoints()
		panel.CatHeader:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -y - 2)
		panel.CatHeader:Show()

		panel.ClearButton:ClearAllPoints()
		panel.ClearButton:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, -y + 1)
		panel.ClearButton:SetEnabled(occupied > 0 and not locked)
		panel.ClearButton:Show()
		y = y + 21

		for i, cat in ipairs(CATEGORIES) do
			local btn = panel.catButtons[i]
			local col = (i - 1) % 2
			local row = math.floor((i - 1) / 2)
			btn:ClearAllPoints()
			btn:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD + col * (CAT_WIDTH + CAT_GAP), -(y + row * (CAT_HEIGHT + CAT_GAP)))

			local items = cachedItemsByCategory[cat.key] or {}
			local count = #items
			local active = count > 0 and #free > 0 and not locked
			btn:SetEnabled(active)
			btn.Count:SetText(count > 0 and tostring(count) or "")
			if active then
				btn.Icon:SetDesaturated(false)
				btn.Icon:SetAlpha(1)
				btn.Label:SetTextColor(1, 1, 1)
				btn.Count:SetTextColor(0.35, 1, 0.35)
			else
				btn.Icon:SetDesaturated(true)
				btn.Icon:SetAlpha(0.45)
				btn.Label:SetTextColor(0.55, 0.55, 0.55)
				btn.Count:SetTextColor(0.55, 0.55, 0.55)
			end
			btn:Show()
		end
		local catRows = math.ceil(#CATEGORIES / 2)
		y = y + catRows * (CAT_HEIGHT + CAT_GAP)
	else
		cachedItemsByCategory = {}
		panel.CatDivider:Hide()
		panel.CatHeader:Hide()
		panel.ClearButton:Hide()
		for i = 1, #panel.catButtons do
			panel.catButtons[i]:Hide()
		end
	end

	panel:SetHeight(y + PAD - 2)
	panel:Show()
end

---------------------------------------------------------------------------
-- Initialization & hooks on Blizzard_MailFrame
---------------------------------------------------------------------------
function P.InitUI()
	if not (type(MailFrame) == "table" and type(SendMailFrame) == "table"
		and type(SendMailFrame.HookScript) == "function") then
		return
	end
	EnsureMenuButton()
	CreatePanel()
	if not hooksInstalled then
		hooksInstalled = true
		SendMailFrame:HookScript("OnShow", ns.Measured("MailSend: SendMail OnShow", P.RefreshUI))
		SendMailFrame:HookScript("OnHide", ns.Measured("MailSend: SendMail OnHide", function()
			if panel then
				panel:Hide()
			end
		end))
		if type(OpenMailFrame) == "table" and type(OpenMailFrame.HookScript) == "function" then
			OpenMailFrame:HookScript("OnShow", ns.Measured("MailSend: OpenMail OnShow", UpdateAnchor))
			OpenMailFrame:HookScript("OnHide", ns.Measured("MailSend: OpenMail OnHide", UpdateAnchor))
		end
		if type(SendMailNameEditBox) == "table" and type(SendMailNameEditBox.HookScript) == "function" then
			SendMailNameEditBox:HookScript("OnTextChanged", ns.Measured("MailSend: recipient text", P.UpdateRecipientHighlight))
		end
		if type(SendMailFrame_Update) == "function" then
			hooksecurefunc("SendMailFrame_Update", ns.Measured("MailSend: SendMailFrame_Update", function()
				if IsFrameShown(SendMailFrame) then
					P.RefreshUI()
				end
			end))
		end
	end
	if IsFrameShown(SendMailFrame) then
		P.RefreshUI()
	end
end

-- Helpers exposed for tests
MailSend.GetPanel = function()
	return panel
end
MailSend.GetMenuButton = function()
	return menuButton
end
MailSend.RefreshUI = P.RefreshUI
MailSend.InitUI = P.InitUI
MailSend.ResetUIForTests = function()
	panel, menuButton, hooksInstalled, hoveredButton = nil, nil, false, nil
	cachedItemsByCategory = {}
end
