-- Small shared windows: a scrolling text view and a text input with a button.
local _, ns = ...
local P = {} -- shared with the Widgets*.lua files after this one in ForeverPlus.toc
ns.WidgetsPrivate = P

---------------------------------------------------------------------------
-- Panel: the one look of all ForeverPlus popups and windows, taken from the
-- quest preview at the tracker: tooltip background and border, the title in
-- the tooltip header font at the top left, 10 px padding, a short fade-in.
-- options: strata, close (small X at the top right), movable (drag),
-- escape (false: Escape does not close it; needs a name).
---------------------------------------------------------------------------
local PADDING = 10
ns.PANEL_PADDING = PADDING

local function OnCloseEnter(button)
	button.Icon:SetVertexColor(1, 1, 1)
end

local function OnCloseLeave(button)
	button.Icon:SetVertexColor(0.7, 0.7, 0.7)
end

-- Soft fade-in every time the frame is shown (one switch in the main options; nil counts as on).
function ns.FadeIn(frame, duration)
	local group = frame:CreateAnimationGroup()
	local alpha = group:CreateAnimation("Alpha")
	alpha:SetFromAlpha(0)
	alpha:SetToAlpha(1)
	alpha:SetDuration(duration or 0.25)
	alpha:SetSmoothing("OUT")
	group:SetToFinalAlpha(true)
	frame:HookScript("OnShow", ns.Measured("Widgets: fade in", function()
		group:Stop()
		if not (ns.db and ns.db.fadeIn == false) then
			group:Play()
		end
	end))
	return group
end

-- The bronze of the game's portrait frame (measured on a screenshot: mid tones 162/117/70 to 180/133/77, lights up
-- to 231/192/132), the same colour as the bronze dragon; the border art is light grey, so the tint is a little
-- brighter than the colour that shows.
ns.PANEL_BORDER = { 0.88, 0.65, 0.40 }

-- The windows of ForeverPlus carry the border colour of the game's tooltips (the same call the tooltips get from the
-- "bronze border" option), so a map preview or a list looks like the tooltips beside it.
do
	local color = _G.TOOLTIP_DEFAULT_COLOR
	local r, g, b
	if type(color) == "table" and color.GetRGB then
		r, g, b = color:GetRGB()
	end
	if type(r) == "number" and type(g) == "number" and type(b) == "number" then
		ns.PANEL_BORDER = { r, g, b }
	end
end

function ns.CreatePanel(name, options)
	options = options or {}
	local panel = CreateFrame("Frame", name, UIParent, "TooltipBackdropTemplate")
	panel:SetFrameStrata(options.strata or "DIALOG")
	-- Bronze border and a blue-grey ground as bright as the game's own tooltips (measured on a screenshot: about 38/43/59
	-- under the 0.96 alpha), not the grey default and not darker than the other tooltips.
	if panel.NineSlice then
		if panel.NineSlice.SetBorderColor then
			panel.NineSlice:SetBorderColor(ns.PANEL_BORDER[1], ns.PANEL_BORDER[2], ns.PANEL_BORDER[3], 1)
		end
		if panel.NineSlice.SetCenterColor then
			panel.NineSlice:SetCenterColor(0.15, 0.17, 0.23, 0.96)
		end
	end
	panel:SetToplevel(true)
	panel:SetClampedToScreen(true)
	panel:EnableMouse(true)
	panel:Hide()
	panel.Title = panel:CreateFontString(nil, "ARTWORK", "GameTooltipHeaderText")
	panel.Title:SetPoint("TOPLEFT", PADDING, -PADDING)
	panel.Title:SetPoint("RIGHT", -(PADDING + (options.close and 18 or 0)), 0)
	panel.Title:SetJustifyH("LEFT")
	if options.close then
		local close = CreateFrame("Button", nil, panel)
		close:SetSize(16, 16)
		close:SetPoint("TOPRIGHT", -7, -7)
		close.Icon = close:CreateTexture(nil, "ARTWORK")
		close.Icon:SetAllPoints()
		close.Icon:SetAtlas("uitools-icon-close")
		close:SetScript("OnClick", function()
			panel:Hide()
		end)
		close:SetScript("OnEnter", OnCloseEnter)
		close:SetScript("OnLeave", OnCloseLeave)
		OnCloseLeave(close)
		panel.Close = close
	end
	if options.movable then
		panel:SetMovable(true)
		panel:RegisterForDrag("LeftButton")
		panel:SetScript("OnDragStart", panel.StartMoving)
		panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
	end
	if name and options.escape ~= false then
		tinsert(UISpecialFrames, name)
	end
	panel.Fade = ns.FadeIn(panel)
	return panel
end

-- A small round grey game icon on a button (like the buttons at the minimap), dull until the mouse is over it:
-- button.Icon and button.Mask.
function ns.SetRoundGreyIcon(button, texture)
	button.Icon = button:CreateTexture(nil, "ARTWORK")
	button.Icon:SetAllPoints()
	button.Icon:SetTexture(texture)
	button.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	button.Icon:SetDesaturated(true)
	button.Icon:SetAlpha(0.6)
	button.Mask = button:CreateMaskTexture()
	button.Mask:SetAllPoints(button.Icon)
	button.Mask:SetTexture([[Interface\CharacterFrame\TempPortraitAlphaMask]], "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	button.Icon:AddMaskTexture(button.Mask)
end

-- A small bright purple "NEW" label with rays turning slowly behind it and a soft pulse; parent: the button or tab it
-- marks. Shown or hidden by the caller.
function ns.CreateNewBadge(parent, label)
	local badge = CreateFrame("Frame", nil, parent)
	badge:SetSize(30, 14)
	badge:SetFrameLevel(parent:GetFrameLevel() + 10)
	badge:EnableMouse(false)
	badge.Rays = badge:CreateTexture(nil, "BACKGROUND")
	badge.Rays:SetTexture([[Interface\Cooldown\star4]])
	badge.Rays:SetBlendMode("ADD")
	badge.Rays:SetVertexColor(0.66, 0.33, 1)
	badge.Rays:SetSize(40, 40)
	badge.Rays:SetPoint("CENTER")
	badge.Text = badge:CreateFontString(nil, "OVERLAY")
	badge.Text:SetFont(ns.GetFontFace(), 10, "THICKOUTLINE")
	badge.Text:SetPoint("CENTER")
	badge.Text:SetTextColor(0.85, 0.6, 1)
	badge.Text:SetText(label or ns.L.SETTINGS_NEW)
	badge.Turn = badge.Rays:CreateAnimationGroup()
	badge.Turn:SetLooping("REPEAT")
	local turn = badge.Turn:CreateAnimation("Rotation")
	turn:SetDegrees(-360)
	turn:SetDuration(6)
	badge.Pulse = badge:CreateAnimationGroup()
	badge.Pulse:SetLooping("BOUNCE")
	local pulse = badge.Pulse:CreateAnimation("Alpha")
	pulse:SetFromAlpha(1)
	pulse:SetToAlpha(0.6)
	pulse:SetDuration(0.8)
	pulse:SetSmoothing("IN_OUT")
	badge:SetScript("OnShow", function(self)
		self.Turn:Play()
		self.Pulse:Play()
	end)
	badge:SetScript("OnHide", function(self)
		self.Turn:Stop()
		self.Pulse:Stop()
	end)
	badge:Hide()
	return badge
end

-- Copy symbol in the colour of the tab labels (gold), white while hovered;
-- the symbol itself is drawn desaturated so it matches the rest of the UI.
function ns.StyleCopyButton(button)
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	if C_Texture.GetAtlasInfo("friends-icon-battlenet-copy") then
		icon:SetAtlas("friends-icon-battlenet-copy")
	else
		icon:SetTexture([[Interface\Buttons\UI-GuildButton-PublicNote-Up]])
	end
	icon:SetDesaturated(true)
	button.Icon = icon
	ns.SetCopyHot(button, false)
end

function ns.SetCopyHot(button, hot)
	if hot then
		button.Icon:SetVertexColor(1, 1, 1)
	else
		button.Icon:SetVertexColor(NORMAL_FONT_COLOR:GetRGB())
	end
end

-- Darker area behind scrolling texts inside a panel.
function ns.AddPanelInset(panel, region)
	local inset = panel:CreateTexture(nil, "BACKGROUND", nil, 1)
	inset:SetColorTexture(0, 0, 0, 0.3)
	inset:SetPoint("TOPLEFT", region, "TOPLEFT", -4, 4)
	inset:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", 4, -4)
	return inset
end

local windows = {}

local function CreateWindow(key, width, height)
	local frame = ns.CreatePanel("ForeverPlus" .. key .. "Window", { close = true, movable = true })
	frame:SetSize(width, height)
	frame:SetPoint("CENTER")
	frame.TitleText = frame.Title
	windows[key] = frame
	return frame
end

local function AddScrollBar(frame, scroll)
	local scrollBar = CreateFrame("EventFrame", nil, frame, "MinimalScrollBar")
	scrollBar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 6, 0)
	scrollBar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 6, 0)
	ScrollUtil.RegisterScrollBoxWithScrollBar(scroll:GetScrollBox(), scrollBar)
end

-- Text input; onAccept(text) is called by the button. The text starts
-- selected, so Ctrl+C copies it right away. extras: more buttons left of the main one, { { text, onClick(text) } }.
-- A trace (/fp taschen verlauf, /fp blase verlauf) in a window to copy, like /fp diagnose.
function ns.ShowTrace(header, lines)
	ns.ShowEditWindow("Trace", ns.L.TRACE_TITLE, header .. "\n" .. table.concat(lines, "\n"), CLOSE, function() end, ns.L.TRACE_HINT)
end

function ns.ShowEditWindow(key, title, text, buttonText, onAccept, hint, extras)
	local frame = windows[key]
	if not frame then
		frame = CreateWindow(key, 460, 260)
		frame.Scroll = CreateFrame("Frame", nil, frame, "ScrollingEditBoxTemplate")
		frame.Scroll:SetPoint("TOPLEFT", PADDING + 4, -40)
		frame.Scroll:SetPoint("BOTTOMRIGHT", -30, 70)
		ns.AddPanelInset(frame, frame.Scroll)
		AddScrollBar(frame, frame.Scroll)
		frame.EditBox = frame.Scroll:GetEditBox()
		frame.EditBox:SetFontObject("GameFontHighlightSmall")
		-- The hint stands above the buttons, in the colour of the other information, and wraps.
		frame.Hint = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		frame.Hint:SetPoint("BOTTOMLEFT", PADDING + 4, PADDING + 36)
		frame.Hint:SetWidth(460 - 2 * (PADDING + 4))
		frame.Hint:SetJustifyH("LEFT")
		frame.Hint:SetJustifyV("BOTTOM")
		frame.Button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
		frame.Button:SetSize(130, 22)
		frame.Button:SetScript("OnClick", ns.Measured("Widgets: edit window accept", function()
			local callback = frame.onAccept
			frame:Hide()
			if callback then
				callback(strtrim(frame.EditBox:GetText() or ""))
			end
		end))
		frame.Extras = {}
	end
	frame.TitleText:SetText(title)
	local hasHint = hint and hint ~= ""
	frame.Hint:SetText(hint or "")
	frame:SetHeight(hasHint and 330 or 260)
	frame.Scroll:SetPoint("BOTTOMRIGHT", -30, hasHint and 120 or 70)
	frame.Button:SetText(buttonText or OKAY)
	frame.onAccept = onAccept
	-- The row of buttons at the bottom, centred.
	extras = extras or {}
	local width, gap = 130, 6
	local left = -((#extras + 1) * width + #extras * gap) / 2
	for index, info in ipairs(extras) do
		local button = frame.Extras[index]
		if not button then
			button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
			button:SetSize(width, 22)
			button:SetScript("OnClick", ns.Measured("Widgets: edit window action", function(self)
				if self.action then
					self.action(strtrim(frame.EditBox:GetText() or ""))
				end
			end))
			frame.Extras[index] = button
		end
		button:SetText(info.text)
		button.action = info.onClick
		button:ClearAllPoints()
		button:SetPoint("BOTTOMLEFT", frame, "BOTTOM", left + (index - 1) * (width + gap), PADDING + 2)
		button:Show()
	end
	for index = #extras + 1, #frame.Extras do
		frame.Extras[index]:Hide()
	end
	frame.Button:ClearAllPoints()
	frame.Button:SetPoint("BOTTOMLEFT", frame, "BOTTOM", left + #extras * (width + gap), PADDING + 2)
	frame:Show()
	frame.EditBox:SetText(text or "")
	frame.EditBox:SetFocus()
	frame.EditBox:HighlightText()
	return frame
end

---------------------------------------------------------------------------
-- Soft popup list at its owner (e.g. a settings button): rows with icon and
-- text, optional check mark and tooltip. A click runs the row's action and
-- rebuilds the list in place. Closes with Escape, a click elsewhere or when
-- the owner disappears. build() returns { title, items, empty, footer }.
---------------------------------------------------------------------------
local POPUP_WIDTH, ROW_HEIGHT, MAX_ROWS, POPUP_PAD = 300, 22, 14, PADDING
local SECTION_GAP = 8
local popups = {} -- frame name -> popup

local function PopupRow(popup, index)
	local row = popup.rows[index]
	if row then
		return row
	end
	row = CreateFrame("Button", nil, popup)
	row:SetHeight(ROW_HEIGHT)
	row:SetPoint("TOPLEFT", popup.Title, "BOTTOMLEFT", 0, -6 - (index - 1) * ROW_HEIGHT)
	row:SetPoint("RIGHT", popup, "RIGHT", -POPUP_PAD, 0)
	local highlight = row:CreateTexture()
	highlight:SetAllPoints()
	highlight:SetColorTexture(1, 1, 1, 0.08)
	row:SetHighlightTexture(highlight)
	-- Thin line under a section title.
	row.Line = row:CreateTexture(nil, "ARTWORK")
	row.Line:SetColorTexture(1, 0.82, 0, 0.35)
	row.Line:SetHeight(1)
	row.Line:SetPoint("BOTTOMLEFT", 0, 0)
	row.Line:SetPoint("BOTTOMRIGHT", 0, 0)
	row.Stripe = row:CreateTexture(nil, "BACKGROUND")
	row.Stripe:SetAllPoints()
	row.Stripe:SetColorTexture(1, 1, 1, 0.05)
	row.Icon = row:CreateTexture(nil, "ARTWORK")
	row.Icon:SetSize(18, 18)
	row.Icon:SetPoint("LEFT", 2, 0)
	row.IconBorder = ns.CreatePixelBorder(row, row.Icon, 1, "OVERLAY", 6)
	row.Value = row:CreateFontString(nil, "OVERLAY", "GameTooltipText")
	row.Value:SetPoint("RIGHT", -4, 0)
	row.Value:SetJustifyH("RIGHT")
	row.Check = row:CreateTexture(nil, "OVERLAY")
	row.Check:SetSize(16, 16)
	row.Check:SetPoint("RIGHT", -2, 0)
	row.Text = row:CreateFontString(nil, "OVERLAY", "GameTooltipText")
	row.Text:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
	row.Text:SetPoint("RIGHT", row.Check, "LEFT", -4, 0)
	row.Text:SetJustifyH("LEFT")
	row.Text:SetWordWrap(false)
	row:SetScript("OnEnter", ns.Measured("Popup: row tooltip", function(self)
		local item = self.item
		if item and item.tooltip then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			item.tooltip(GameTooltip)
			GameTooltip:Show()
		end
	end))
	row:SetScript("OnLeave", GameTooltip_Hide)
	row:SetScript("OnClick", ns.Measured("Popup: row click", function(self)
		local item = self.item
		if item and item.onClick then
			GameTooltip_Hide()
			item.onClick()
			popup:Refresh()
		end
	end))
	popup.rows[index] = row
	return row
end

local function PopupFooter(popup, index)
	local button = popup.footer[index]
	if not button then
		button = CreateFrame("Button", nil, popup, "UIPanelButtonTemplate")
		button:SetSize(120, 20)
		button:SetScript("OnClick", ns.Measured("Popup: footer click", function(self)
			if self.action then
				self.action()
				popup:Refresh()
			end
		end))
		popup.footer[index] = button
	end
	return button
end

local function CreatePopup(name)
	local popup = ns.CreatePanel(name, { strata = "FULLSCREEN_DIALOG" })
	popup:EnableMouseWheel(true)
	popup:SetWidth(POPUP_WIDTH)
	popup.rows, popup.footer, popup.offset = {}, {}, 0
	popup.Info = popup:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	popup.Info:SetPoint("TOPRIGHT", -POPUP_PAD, -POPUP_PAD - 1)
	popup.TotalsLine = popup:CreateTexture(nil, "ARTWORK")
	popup.TotalsLine:SetColorTexture(1, 1, 1, 0.18)
	popup.TotalsLine:SetHeight(1)
	popup.totals = {}
	popup.Empty = popup:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	popup.Empty:SetPoint("TOPLEFT", popup.Title, "BOTTOMLEFT", 2, -8)
	popup:SetScript("OnMouseWheel", ns.Measured("Popup: scroll", function(self, delta)
		self.offset = self.offset - delta * 3
		self:Refresh()
	end))
	popup:SetScript("OnEvent", ns.Measured("Popup: outside click", function(self)
		if not self:IsMouseOver() and not (self.owner and self.owner:IsMouseOver()) then
			self:Hide()
		end
	end))
	popup:HookScript("OnShow", ns.Measured("Popup: show", function(self)
		self:RegisterEvent("GLOBAL_MOUSE_DOWN")
	end))
	popup:SetScript("OnHide", ns.Measured("Popup: hide", function(self)
		self:UnregisterEvent("GLOBAL_MOUSE_DOWN")
		self.owner, self.build = nil, nil
	end))
	ns.SetUpdate(popup, "Popup: update", function(self)
		if self.owner and not self.owner:IsVisible() then
			self:Hide()
		end
	end)

	function popup:Refresh()
		local data = self.build and self.build() or {}
		local items = data.items or {}
		self:SetWidth(data.width or POPUP_WIDTH)
		self.Title:SetText(data.title or "")
		local visible = math.min(#items, data.maxRows or MAX_ROWS)
		self.offset = math.max(0, math.min(self.offset, #items - visible))
		local rowsHeight = 0
		for i = 1, math.max(visible, #self.rows) do
			local item = i <= visible and items[i + self.offset]
			local row = (item or self.rows[i]) and PopupRow(self, i)
			if row then
				row.item = item or nil
				row:SetShown(item and true or false)
				if item then
					-- Rows without an action are section titles: a gap above (not for the
					-- first one), a thin line below.
					local isHeader = item.onClick == nil
					local gap = isHeader and rowsHeight > 0 and SECTION_GAP or 0
					row:ClearAllPoints()
					row:SetPoint("TOPLEFT", self.Title, "BOTTOMLEFT", 0, -6 - rowsHeight - gap)
					row:SetPoint("RIGHT", self, "RIGHT", -POPUP_PAD, 0)
					row.Line:SetShown(isHeader and item.line ~= false)
					rowsHeight = rowsHeight + gap + ROW_HEIGHT + (isHeader and 2 or 0)
					row:SetEnabled(item.onClick ~= nil)
					row.Text:SetText(item.onClick and (item.text or "") or NORMAL_FONT_COLOR:WrapTextInColorCode(item.text or ""))
					row.Icon:SetShown(item.icon ~= nil)
					if item.icon then
						row.Icon:SetTexture(item.icon)
					end
					-- Optional: coloured icon border, value column, striped background.
					local r, g, b
					if item.quality then
						r, g, b = C_Item.GetItemQualityColor(item.quality)
					end
					if item.icon and r and item.quality > 1 then
						row.IconBorder:ShowColor(r, g, b)
					else
						row.IconBorder:Hide()
					end
					row.Stripe:SetShown(data.striped and (i + self.offset) % 2 == 0 or false)
					row.Value:SetShown(item.right ~= nil)
					row.Text:ClearAllPoints()
					row.Text:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
					if item.right ~= nil then
						row.Value:SetText(item.right)
						row.Text:SetPoint("RIGHT", row.Value, "LEFT", -8, 0)
					else
						row.Text:SetPoint("RIGHT", row.Check, "LEFT", -4, 0)
					end
					row.Check:SetShown(item.checked ~= nil)
					if item.checked ~= nil then
						row.Check:SetAtlas(item.checked and "common-icon-checkmark" or "common-icon-redx")
					end
				end
			end
		end
		self.Info:SetText(#items > visible and ("%d-%d / %d"):format(self.offset + 1, self.offset + visible, #items) or "")
		self.Empty:SetText(#items == 0 and (data.empty or "") or "")
		local height = POPUP_PAD * 2 + 20 + (#items == 0 and ROW_HEIGHT or rowsHeight)
		local footer = data.footer or {}
		for _, button in ipairs(self.footer) do
			button:Hide()
		end
		local footerX = POPUP_PAD
		for i, entry in ipairs(footer) do
			local button = PopupFooter(self, i)
			button:SetText(entry.text)
			button.action = entry.onClick
			-- Wide enough for its text.
			local text = button:GetFontString()
			button:SetWidth(math.max(70, ns.Number(text and text:GetStringWidth(), 0) + 24))
			button:ClearAllPoints()
			button:SetPoint("BOTTOMLEFT", footerX, POPUP_PAD)
			footerX = footerX + ns.Number(button:GetWidth(), 70) + 6
			button:Show()
		end
		if #footer > 0 then
			height = height + 28
		end
		-- Summary block at the bottom (above the footer buttons): { label, value, big }.
		local totals = data.totals or {}
		local base = POPUP_PAD + (#footer > 0 and 28 or 0)
		self.TotalsLine:SetShown(#totals > 0)
		for _, line in ipairs(self.totals) do
			line.Label:Hide()
			line.Value:Hide()
		end
		if #totals > 0 then
			local lineHeight, y = 18, base
			self.TotalsLine:ClearAllPoints()
			self.TotalsLine:SetPoint("BOTTOMLEFT", POPUP_PAD, base + #totals * lineHeight + 4)
			self.TotalsLine:SetPoint("BOTTOMRIGHT", -POPUP_PAD, base + #totals * lineHeight + 4)
			for i = #totals, 1, -1 do
				local line = self.totals[i]
				if not line then
					line = {
						Label = self:CreateFontString(nil, "OVERLAY", "GameFontNormal"),
						Value = self:CreateFontString(nil, "OVERLAY", "GameTooltipText"),
					}
					line.Label:SetJustifyH("LEFT")
					line.Value:SetJustifyH("RIGHT")
					self.totals[i] = line
				end
				local entry = totals[i]
				line.Label:ClearAllPoints()
				line.Label:SetPoint("BOTTOMLEFT", POPUP_PAD + 2, y)
				line.Value:ClearAllPoints()
				line.Value:SetPoint("BOTTOMRIGHT", -POPUP_PAD - 2, y)
				line.Label:SetText(entry[1])
				line.Value:SetText(entry[2])
				line.Label:SetFontObject(entry[3] and "GameFontNormal" or "GameFontHighlightSmall")
				line.Label:Show()
				line.Value:Show()
				y = y + lineHeight
			end
			height = height + #totals * lineHeight + 10
		end
		self:SetHeight(height)
	end
	-- Moved once (Alt + right-click unlocks, then drag), it opens there.
	if ns.HookSavedWindow then
		ns.HookSavedWindow(popup)
	end
	return popup
end

-- key: own frame with its own saved position (e.g. "Loot"); without it the
-- shared list frame is used.
function ns.ShowPopupList(owner, build, key, hover)
	local name = key and ("ForeverPlusPopup" .. key) or "ForeverPlusPopupList"
	local popup = popups[name]
	if not popup then
		popup = CreatePopup(name)
		popups[name] = popup
	end
	if owner and popup:IsShown() and popup.owner == owner then
		popup:Hide()
		return
	end
	popup.owner, popup.build, popup.offset = owner, build, 0
	popup:ClearAllPoints()
	-- hover: only a look while the mouse is over its link: above the cursor, the mouse passes through it. A click
	-- shows it again as an ordinary window (Alt + right-click unlocks it, then it can be moved).
	popup.hover = hover and true or false
	popup:EnableMouse(not hover)
	if owner then
		popup:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -4)
	else
		local x, y = GetCursorPosition()
		local scale = UIParent:GetEffectiveScale()
		if hover then
			popup:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x / scale - 10, y / scale + 22)
		else
			popup:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale, y / scale)
			if ns.ApplySavedWindow then
				ns.ApplySavedWindow(popup)
			end
		end
	end
	popup:Refresh()
	popup:Show()
	return popup
end

-- Hides a list that was only shown for a look (see ShowPopupList).
function ns.HidePopupHover(key)
	local popup = popups["ForeverPlusPopup" .. key]
	if popup and popup.hover and popup:IsShown() then
		popup:Hide()
	end
end

