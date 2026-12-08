-- Dialog: blocks of a step and drawing them into the bubble.
local _, ns = ...
local L = ns.L
local Dialog = ns:GetModule("Dialog")
local Quests = ns:GetModule("Quests")
local P = ns.DialogPrivate
local BLOCK_GAP, CreateBasketOverflow, CreateButton = P.BLOCK_GAP, P.CreateBasketOverflow, P.CreateButton
local CreateColumns, CreateItem, CreateQuantity, CreateRow = P.CreateColumns, P.CreateItem, P.CreateQuantity, P.CreateRow
local CreateRowGlow, CreateRowMarquee, CreateText, FinishReveal = P.CreateRowGlow, P.CreateRowMarquee, P.CreateText, P.FinishReveal
local ITEM_SIZE, MatchesVoice, NUM_WIDTH, PORTRAIT_GAP = P.ITEM_SIZE, P.MatchesVoice, P.NUM_WIDTH, P.PORTRAIT_GAP
local PORTRAIT_RIM, PORTRAIT_SIZE, Palette, PlayingClip = P.PORTRAIT_RIM, P.PORTRAIT_SIZE, P.Palette, P.PlayingClip
local Pooled, Portrait, ROW_GAP, RefreshSubtitle = P.Pooled, P.Portrait, P.ROW_GAP, P.RefreshSubtitle
local SCROLL_KINDS, ScreenDialog, StartReveal, StopRowMarquee = P.SCROLL_KINDS, P.ScreenDialog, P.StartReveal, P.StopRowMarquee
local TextFont, WIDTH = P.TextFont, P.WIDTH
local history = P.history
local FILM_ROW = { 0.86, 0.86, 0.86 } -- the options of the film: quiet white, the chosen one warm and bright

local function MeasureTextWidth(fs)
	local unbounded = fs.GetUnboundedStringWidth and ns.Number(fs:GetUnboundedStringWidth(), nil)
	if unbounded then
		return math.ceil(unbounded)
	end
	return math.ceil(ns.Number(fs:GetStringWidth(), 0))
end

-- Blocks: { text }, { title }, { rows }, { items, header, choose }, { money }.
-- buttons: { text, action, enabled }.
local function RenderView(view)
	local frame = P.bubble
	local palette = Palette()
	local screen = ScreenDialog(view)
	-- A talk as in a film (DialogFilm.lua): the name and a plain, centred list of words; the buttons are rows of it.
	local film = P.Film.Active(view)
	frame.filmLook = film -- the subtitles take the film's look too (Cinematic.ShowSubtitle)
	local usePlayer = not screen and Dialog.db.style == "PLAYER" and frame.hasArt
	local useDark = not screen and not usePlayer
	frame.Dark:SetShown(useDark)
	if useDark then
		frame.DarkBorder:ShowColor(unpack(ns.PANEL_BORDER))
	else
		frame.DarkBorder:Hide()
	end
	if frame.Art then
		frame.Art:SetShown(usePlayer)
	end
	if frame.Tail then
		frame.Tail:SetShown(usePlayer and Dialog.anchorPlate ~= nil)
	end
	local used = { text = 0, row = 0, item = 0, button = 0 }
	-- A conversation step puts its text into the scrolling area, lists of merchant and trainer page themselves.
	local scrolling = SCROLL_KINDS[view.kind] and true or false
	local host = scrolling and frame.Content or frame
	-- Portrait mode (see CreatePortrait): the speaker's face on top, the content below it.
	local portraitMode = not screen and Dialog.db.portrait and Dialog.SpokenReads(view) or false
	local wordsHidden = portraitMode and not Dialog.db.portraitText
	local speaker = portraitMode and Dialog.SpeakerUnit(view.kind) or nil
	frame.portraitMode = portraitMode
	frame.wordsHidden = wordsHidden
	frame.serviceIntroHidden = Dialog.SkipServiceIntro(view)
	local portraitChanged = (speaker ~= nil) ~= frame.Portrait:IsShown()
	frame.speaker = speaker
	local faceRoom = speaker and PORTRAIT_SIZE + PORTRAIT_RIM * 2 + PORTRAIT_GAP or 0
	frame.Portrait:SetShown(speaker ~= nil)
	frame.Portrait.dark = useDark
	local talking = PlayingClip(_G.Spoken)
	Portrait.Update(frame.Portrait, speaker and MatchesVoice(view, talking) and talking, Dialog.db.portraitAnimation)
	frame.TextToggle:SetShown(portraitMode)
	if portraitMode then
		Dialog.UpdateTextToggle(useDark)
	end
	if wordsHidden then
		FinishReveal()
		P.current.portraitShown = true
	end
	if speaker then
		frame.Portrait:Update(speaker)
		ns.After("Dialog: portrait (timer)", 0.3, function()
			if P.current and P.current.view == view and frame.Portrait:IsShown() then
				frame.Portrait:Update(Dialog.SpeakerUnit(view.kind))
			end
		end)
	end
	local bestChoice, bestChecked -- most valuable quest choice, looked up once per display
	for _, pool in pairs(frame.pools) do
		for _, object in pairs(pool) do
			object:Hide()
			object:SetAlpha(1) -- a step that waited for the next one had its content hidden (Dialog.Pending)
		end
	end
	if frame.BasketOverflow then
		frame.BasketOverflow:Hide()
	end
	local y = 0
	local listScroll, selectedTop, selectedHeight = false, nil, nil
	local rewardTop
	local textFont = TextFont()
	local baseFont = _G[textFont]
	local fontFile, fontSize, fontFlags
	if baseFont then
		fontFile, fontSize, fontFlags = baseFont:GetFont()
	end
	wipe(frame.rowActions)
	wipe(frame.numberIndex)
	frame.maxRowNumber = 0
	local function AddText(text, color, font, justify, lineHeight)
		used.text = used.text + 1
		local fs = Pooled(frame, "text", used.text, CreateText)
		fs:SetParent(host)
		fs:SetFontObject(font or textFont)
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", host, "TOPLEFT", 0, -y)
		fs:SetWidth(WIDTH)
		fs:SetHeight(lineHeight or 0)
		fs:SetWordWrap(not lineHeight)
		fs:SetJustifyH(justify or "LEFT")
		fs:SetTextColor(unpack(color))
		fs:SetText(text)
		fs:SetAlpha(1)
		fs:SetAlphaGradient(100000, 1)
		fs:Show()
		y = y + (lineHeight or fs:GetStringHeight()) + BLOCK_GAP
		return fs
	end
	-- The NPC's words: laid out whole (the height counts), then emptied for the slow text in the same picture.
	local function AddSpeech(text, color)
		local top = y
		local fs = AddText(text, color)
		if not P.current.portraitShown then
			StartReveal(view, fs, text, top)
		end
	end
	-- Always set the font itself: a font object set again would not undo an earlier size.
	local function SetRowFont(fs, scale)
		if fontFile and fontSize then
			fs:SetFont(fontFile, fontSize * scale, fontFlags or "")
		else
			fs:SetFontObject(textFont)
		end
	end
	-- The merchant/trainer list in columns: key number | icon | name on one line (flows back and forth when longer
	-- than the column) | price at the right without wrapping. The row lit with the keys gets a soft light instead of a
	-- larger font, so every row keeps its height and nothing wraps. Group headings take a row of the same height.
	local function AddColumnRows(rows)
		local first = used.row
		local priceWidth, lineHeight, reserve, arrowSlot = 0, 16, 0, false
		local textWidths = {}
		for i, info in ipairs(rows) do
			local row = Pooled(frame, "row", first + i, CreateRow)
			local price = row.Price or CreateColumns(row)
			SetRowFont(price, 1)
			price:SetWidth(0)
			price:SetText(info.price or "")
			priceWidth = math.max(priceWidth, MeasureTextWidth(price))
			SetRowFont(row.Text, info.header and 0.85 or 1)
			row.Text:SetJustifyH("LEFT")
			row.Text:SetWidth(0)
			row.Text:SetWordWrap(false)
			row.Text:SetText(info.header or info.text or "")
			textWidths[i] = MeasureTextWidth(row.Text)
			lineHeight = math.max(lineHeight, math.ceil(ns.Number(row.Text:GetStringHeight(), 0)),
				math.ceil(ns.Number(price:GetStringHeight(), 0)))
			reserve = math.max(reserve, info.reserve or 0)
			arrowSlot = arrowSlot or info.arrowSlot or false
		end
		local nameLeft = NUM_WIDTH + 4 + 16 + 4 + (arrowSlot and 15 or 0)
		local priceGap = priceWidth > 0 and (priceWidth + 8) or 0
		local availWidth = math.max(20, WIDTH - nameLeft - priceGap - reserve)
		for i, info in ipairs(rows) do
			used.row = first + i
			local row = Pooled(frame, "row", used.row, CreateRow)
			row:SetParent(host)
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", host, "TOPLEFT", 0, -y)
			row:SetWidth(WIDTH)
			row:SetHeight(lineHeight)
			row.ButtonBack:Hide()
			row.header = info.header ~= nil
			row.link = info.link
			row.onQuantity = info.onQuantity
			row.Icon:ClearAllPoints()
			row.Icon:SetPoint("LEFT", row, "LEFT", NUM_WIDTH + 4, 0)
			row.Icon:SetShown(info.icon ~= nil)
			if info.icon then
				row.Icon:SetTexture(info.icon)
				row.Icon:SetVertexColor(1, 1, 1)
				row.Icon:SetDesaturated(info.desaturateIcon == true)
			end
			row.Arrow:ClearAllPoints()
			row.Arrow:SetPoint("LEFT", row.Icon, "RIGHT", 3, 0)
			ns.SetItemComparisonArrow(row.Arrow, info.upgrade)
			row.Check:SetShown(info.picked and true or false)
			row.Picked:SetShown(info.picked and true or false)
			local number, emphasised = nil, false
			if info.action then
				frame.rowActions[#frame.rowActions + 1] = info.action
				-- The number of a row is its place in the whole list (a scrolled list goes on counting).
				number = info.number or #frame.rowActions
				frame.numberIndex[number] = #frame.rowActions
				frame.maxRowNumber = math.max(frame.maxRowNumber, number)
				emphasised = #frame.rowActions == frame.selectedRow
			end
			row.number = info.action and #frame.rowActions or nil
			row.Selected:SetShown(emphasised)
			SetRowFont(row.Num, 0.85)
			row.Num:ClearAllPoints()
			row.Num:SetPoint("LEFT", row, "LEFT", 0, 0)
			row.Num:SetWidth(NUM_WIDTH)
			row.Num:SetText(number and tostring(number) or "")
			row.Num:SetShown(number ~= nil)
			if info.counter ~= nil then
				local quantity = row.Qty or CreateQuantity(row)
				quantity:Show()
				if info.counter and not quantity:HasFocus() then
					quantity:SetText(tostring(info.counter))
				end
			elseif row.Qty then
				row.Qty:Hide()
			end
			if row.Glow then
				for _, glow in ipairs(row.Glow) do
					glow:Hide()
				end
			end
			if emphasised then
				selectedTop, selectedHeight = y, lineHeight
			end
			row.action, row.tooltip = info.action, info.tooltip
			row:Show()
			if info.header then
				StopRowMarquee(row)
				row.TextClip:Hide()
				row.Text:SetParent(row)
				row.Text:ClearAllPoints()
				row.Text:SetPoint("LEFT", row, "LEFT", NUM_WIDTH + 4, 0)
				row.Text:SetWidth(WIDTH - NUM_WIDTH - 4)
				row.Text:SetHeight(0)
				row.Text:SetTextColor(unpack(palette.name))
				row.Price:Hide()
			else
				row.TextClip:ClearAllPoints()
				row.TextClip:SetPoint("LEFT", row, "LEFT", nameLeft, 0)
				row.TextClip:SetSize(availWidth, lineHeight + 4)
				row.TextClip:Show()
				row.Text:SetParent(row.TextClip)
				row.Text:ClearAllPoints()
				row.Text:SetPoint("LEFT", row.TextClip, "LEFT", 0, 0)
				row.Text:SetHeight(0)
				row.Text:SetTextColor(unpack(emphasised and { 1, 0.97, 0.78 } or (info.dim and palette.dim or palette.row)))
				row.Price:ClearAllPoints()
				row.Price:SetPoint("RIGHT", row, "RIGHT", -reserve, 0)
				row.Price:SetWidth(priceWidth + 2)
				row.Price:SetTextColor(unpack(info.dim and palette.dim or palette.text))
				row.Price:Show()
				local labelText = info.text or ""
				local shift, duration = Dialog.MarqueeSpec(textWidths[i], availWidth)
				if shift > 0 then
					row.Text:SetWidth(0)
					local group = row.Marquee or CreateRowMarquee(row)
					if row.marqueeShift ~= shift or row.marqueeText ~= labelText or not group:IsPlaying() then
						group:Stop()
						row.MarqueeMove:SetOffset(-shift, 0)
						row.MarqueeMove:SetDuration(duration)
						row.marqueeShift = shift
						row.marqueeText = labelText
						group:Play()
					end
				else
					StopRowMarquee(row)
					row.Text:SetWidth(availWidth)
				end
			end
			y = y + lineHeight + ROW_GAP
		end
		return lineHeight + ROW_GAP
	end

	if screen then
		FinishReveal()
	end
	if view.name and view.name ~= "" and not wordsHidden and not screen then
		AddText(view.name, palette.name)
	elseif film and view.name and view.name ~= "" then
		-- The name in the fantasy font of the quest titles, a thin golden line below it.
		local name = AddText(view.name, palette.name, _G.Fancy24Font and "Fancy24Font" or "GameFontNormalLarge", "CENTER")
		P.Film.PlaceDivider(frame, name)
		y = y + 6
	end
	if film and not (view.name and view.name ~= "") then
		P.Film.PlaceDivider(frame, nil)
	end
	-- Buttons side by side at the bottom: main step, "back" (when there is a step before), close.
	local buttons = {}
	for _, info in ipairs(view.buttons or {}) do
		buttons[#buttons + 1] = info
	end
	if #history > 0 then
		table.insert(buttons, math.max(#buttons, 1), { text = L.DIALOG_BACK, action = Dialog.GoBack })
	end
	local blocks = wordsHidden and Dialog.WithoutWords(view.blocks) or view.blocks
	if film then
		-- The film's items are rows of words too (no frames); its buttons the last rows.
		local listed = {}
		for _, block in ipairs(blocks) do
			if block.items then
				listed[#listed + 1] = { header = block.header, rows = P.Film.ItemRows(block.items, block.choose,
					P.current and P.current.selected, function(choice)
						if P.current and P.current.view == view then
							P.current.selected = choice
							P.Render(view)
						end
					end, function(link)
						return ns.RewardComparisonState and ns.RewardComparisonState(link, function()
							if P.current and not P.current.pending and frame:IsShown() then
								P.Render(P.current.view)
							end
						end)
					end) }
			else
				listed[#listed + 1] = block
			end
		end
		if #buttons > 0 then
			listed[#listed + 1] = { rows = P.Film.ButtonRows(buttons) }
		end
		blocks, buttons = listed, {}
	end
	for _, block in ipairs(blocks) do
		if block.title and not screen then
			local prefix = block.dungeonOffer and Quests.db.dungeonOfferIcons and Quests.dungeonOfferPrefix or ""
			AddText(prefix .. block.title, palette.title, _G.GameFontNormalLarge and "GameFontNormalLarge" or nil)
		elseif block.text and block.speech and not screen then
			AddSpeech(block.text, palette.text)
		elseif block.text and not screen and not (block.serviceIntro and frame.serviceIntroHidden) then
			AddText(block.text, block.dim and palette.dim or palette.text, block.small and "GameFontHighlightSmall" or nil)
		elseif block.rows then
			if block.header then
				-- The film's items: a small, quiet line above them.
				AddText(block.header, palette.dim, "GameFontHighlightSmall", "CENTER")
			end
			-- A long list (merchant) scrolls on its own, the text above and the money below stay.
			local listTop = y
			if block.scroll and not scrolling then
				listScroll = true
				host, y = frame.Content, 0
			end
			local step = block.columns and AddColumnRows(block.rows) or nil
			for _, info in ipairs(step and {} or block.rows) do
				used.row = used.row + 1
				local row = Pooled(frame, "row", used.row, CreateRow)
				row:SetParent(host)
				row:ClearAllPoints()
				row:SetPoint("TOPLEFT", host, "TOPLEFT", 0, -y)
				row:SetWidth(WIDTH)
				-- A row drawn in columns before (merchant/trainer) is a plain row again.
				row.header = nil
				StopRowMarquee(row)
				if row.TextClip then
					row.TextClip:Hide()
				end
				row.Text:SetParent(row)
				row.Text:SetHeight(0)
				row.Text:SetWordWrap(true)
				if row.Price then
					row.Num:Hide()
					row.Price:Hide()
					row.Check:Hide()
					row.Selected:Hide()
				end
				row.Icon:ClearAllPoints()
				row.Icon:SetPoint("TOPLEFT", 0, -1)
				row.Arrow:ClearAllPoints()
				row.Arrow:SetPoint("TOPLEFT", 21, -2)
				row.ButtonBack:SetShown(screen and not film and info.action ~= nil)
				row.Text:SetJustifyH(film and "CENTER" or "LEFT")
				-- In the film the icon goes into the centred words.
				local iconWidth = film and 0 or (info.icon and 20 or 0) + (info.arrowSlot and 14 or 0)
				ns.SetItemComparisonArrow(row.Arrow, info.upgrade)
				row.link = info.link
				local dungeonOffer = info.dungeonOffer and Quests.db.dungeonOfferIcons
				row.Icon:SetShown(info.icon ~= nil and not film)
				if info.icon then
					row.Icon:SetTexture(info.icon)
					Quests.ColorDungeonOfferIcon(row.Icon, dungeonOffer)
				end
				row.Text:ClearAllPoints()
				row.Text:SetPoint("TOPLEFT", iconWidth, 0)
				-- Keep a free column for the quantity field so long names and prices can wrap.
				row.Text:SetWidth(WIDTH - iconWidth - (info.reserve or 0))
				-- Every option that can be chosen has a number (key 1 to 9).
				local label = info.text
				if info.action then
					frame.rowActions[#frame.rowActions + 1] = info.action
					-- The number of a row is its place in the whole list (a scrolled list goes on counting).
					local number = info.number or #frame.rowActions
					frame.numberIndex[number] = #frame.rowActions
					frame.maxRowNumber = math.max(frame.maxRowNumber, number)
					label = ("|cff9a9a9a%d.|r %s"):format(number, info.text)
				end
				-- The row that is chosen (clicked or lit with Tab): a little larger and bold, as under a magnifying glass.
				local emphasised = info.action and #frame.rowActions == frame.selectedRow
				-- Always set the font itself: a font object set again would not undo an earlier size.
				if fontFile and fontSize then
					row.Text:SetFont(fontFile, emphasised and fontSize * 1.2 or fontSize, emphasised and "" or fontFlags or "")
				else
					row.Text:SetFontObject(textFont)
				end
				-- In the basket: a tick in front (the others get a blank of the same width).
				if film then
					local icon = dungeonOffer and Quests.dungeonOfferPrefix
						or (info.icon and ("|T%s:16:16|t "):format(tostring(info.icon)) or "")
					label = (info.picked and "|A:common-icon-checkmark:14:14|a " or "")
						.. icon .. label
				else
					label = (info.picked and "|A:common-icon-checkmark:14:14|a " or "|TInterface\\Common\\Spacer:14:14|t ") .. label
				end
				row.Text:SetText(label)
				row.Picked:SetShown(info.picked and not film and true or false)
				row.onQuantity = info.onQuantity
				if info.counter ~= nil then
					local quantity = row.Qty or CreateQuantity(row)
					quantity:Show()
					if info.counter and not quantity:HasFocus() then
						quantity:SetText(tostring(info.counter))
					end
				elseif row.Qty then
					row.Qty:Hide()
				end
				-- The chosen text stands out: brighter and warm next to the rest.
				row.Text:SetTextColor(unpack(emphasised and { 1, 0.97, 0.78 } or (info.dim and palette.dim
					or film and FILM_ROW or palette.row)))
				row.number = info.action and #frame.rowActions or nil
				if emphasised then
					local glowText = Dialog.GlowText(label)
					for _, glow in ipairs(row.Glow or CreateRowGlow(row)) do
						if fontFile and fontSize then
							glow:SetFont(fontFile, fontSize * 1.2, "")
						end
						glow:SetJustifyH(film and "CENTER" or "LEFT")
						glow:SetText(glowText)
						glow:Show()
					end
				elseif row.Glow then
					for _, glow in ipairs(row.Glow) do
						glow:Hide()
					end
				end

				local height = math.max(row.Text:GetStringHeight(), screen and 22 or 16)
				row:SetHeight(height)
				if emphasised then
					selectedTop, selectedHeight = y, height
				end
				row.action, row.tooltip = info.action, info.tooltip
				row:Show()
				y = y + height + ROW_GAP
			end
			if host == frame.Content and not scrolling then
				local full = math.max(y - ROW_GAP, 1)
				local visible = step and Dialog.ListVisible(full, step) or Dialog.ContentHeight(full)
				frame.Content:SetHeight(full)
				frame.Scroll:ClearAllPoints()
				frame.Scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -listTop)
				frame.Scroll:SetSize(WIDTH, visible)
				frame.Scroll.full, frame.Scroll.visible, frame.Scroll.step = full, visible, step or false
				host, y = frame, listTop + visible + ROW_GAP
			end
			y = y + BLOCK_GAP - ROW_GAP
		elseif block.items then
			if block.header then
				AddText(block.header, palette.name)
			end
			local x = 0
			for _, info in ipairs(block.items) do
				used.item = used.item + 1
				local item = Pooled(frame, "item", used.item, CreateItem)
				item:SetParent(host)
				item:ClearAllPoints()
				item:SetPoint("TOPLEFT", host, "TOPLEFT", x, -y)
				item.Icon:SetTexture(info.icon)
				item.Count:SetText((info.count or 1) > 1 and info.count or "")
				local r, g, b
				if info.quality and info.quality >= 1 then
					r, g, b = C_Item.GetItemQualityColor(info.quality)
				end
				ns.SizeActionFrame(item)
				ns.SetActionFrameColor(item, r, g, b)
				if info.choice and bestChoice == nil and not bestChecked then
					bestChecked = true
					bestChoice = ns.BestQuestChoice and ns.BestQuestChoice(function()
						if P.current and not P.current.pending and frame:IsShown() then
							P.Render(P.current.view)
						end
					end) or false
				end
				item.Coin:SetShown(info.choice ~= nil and bestChoice == info.choice)
				local state = ns.RewardComparisonState and ns.RewardComparisonState(info.link, function()
					if P.current and not P.current.pending and frame:IsShown() then
						P.Render(P.current.view)
					end
				end)
				ns.SetItemComparisonArrow(item.Upgrade, state)
				item.tooltip = info.tooltip
				local chosen = block.choose and P.current and P.current.selected == info.choice or false
				if chosen then
					rewardTop = y
				end
				item.Chosen:SetShown(chosen)
				if chosen then
					item.Chosen.Pulse:Play()
				else
					item.Chosen.Pulse:Stop()
				end
				item.action = block.choose and function()
					if P.current and P.current.view == view then
						P.current.selected = info.choice
						FinishReveal()
						P.Render(view)
					end
				end or nil
				item:Show()
				x = x + ITEM_SIZE + 6
				if x + ITEM_SIZE > WIDTH then
					x = 0
					y = y + ITEM_SIZE + 6
				end
			end
			if x > 0 then
				y = y + ITEM_SIZE + 6
			end
			y = y + BLOCK_GAP - 6
		elseif block.money then
			if block.right then
				-- Keep the basket's full-width line even when empty so the buttons stay put as prices change.
				local lineHeight = math.max(16, math.ceil((fontSize or 12) * 1.2))
				local basket = AddText(block.money, palette.text, nil, "LEFT", lineHeight)
				y = y - BLOCK_GAP + ROW_GAP
				AddText(block.right, palette.text, nil, "RIGHT", lineHeight)
				if block.money ~= "" and basket:IsTruncated() then
					local hover = frame.BasketOverflow or CreateBasketOverflow(frame)
					frame.BasketOverflow = hover
					hover:SetAllPoints(basket)
					hover.total = block.money
					hover:Show()
				end
			elseif film then
				AddText(block.money, palette.dim, "GameFontHighlightSmall", "CENTER")
			else
				AddText(block.money, palette.text)
			end
		end
	end
	for index = used.row + 1, #frame.pools.row do
		StopRowMarquee(frame.pools.row[index])
	end
	RefreshSubtitle(view, screen and PlayingClip(_G.Spoken))
	P.Film.Update(frame, view)
	if frame.selectedRow > #frame.rowActions and not frame.reclamped then
		-- The arrow row no longer exists: once more with the last one chosen, so the fonts match.
		frame.selectedRow = math.max(1, #frame.rowActions)
		frame.reclamped = true
		P.Render(view)
		frame.reclamped = nil
		return
	end
	-- The text above the buttons: as tall as it is, up to CONTENT_MAX, the rest scrolls.
	frame.Scroll:SetShown(scrolling or listScroll)
	if not listScroll then
		frame.Scroll.step = false
		frame.Scroll.Track:Hide()
		frame.Scroll.Thumb:Hide()
	end
	if listScroll then
		-- A list drawn again (a click, new stock) stays where it was scrolled; the row lit with the keys is shown.
		local offset = Dialog.ListOffset(view.scrollReset and 0 or ns.Number(frame.Scroll:GetVerticalScroll(), 0),
			frame.cursorMoved and selectedTop, selectedHeight, frame.Scroll.visible)
		view.scrollReset = nil
		Dialog.ScrollContent(nil, offset)
	end
	if scrolling then
		local hasContent = y > 0
		local full = hasContent and math.max(y - BLOCK_GAP, 1) or 1
		local visible = Dialog.ContentHeight(full)
		frame.Content:SetHeight(full)
		frame.Scroll:ClearAllPoints()
		frame.Scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -faceRoom)
		frame.Scroll:SetSize(WIDTH, visible)
		frame.Scroll.full, frame.Scroll.visible = full, visible
		local offset = P.current.scrollOffset or 0
		if (portraitChanged or frame.screen ~= screen) and rewardTop then
			offset = Dialog.ListOffset(offset, rewardTop, ITEM_SIZE, visible)
		end
		if screen and frame.cursorMoved then
			offset = Dialog.ListOffset(offset, selectedTop, selectedHeight, visible)
		end
		Dialog.ScrollContent(nil, offset)
		y = faceRoom + visible + (hasContent and BLOCK_GAP or 0)
	end
	-- Abandon the quest of this step (progress): a small cross at the top right, two clicks.
	frame.Filter:SetShown(view.filter and true or false)
	local actionLimit = Dialog.UpdateTools(view)
	Dialog.UpdateFilter()
	frame.Abandon:SetShown(view.abandonQuestID ~= nil)
	frame.Abandon.questID = view.abandonQuestID
	frame.Abandon.armed = false
	frame.Abandon.Icon:SetVertexColor(0.8, 0.8, 0.8)
	if #buttons > 0 then
		local x = 0
		for _, info in ipairs(buttons) do
			used.button = used.button + 1
			local button = Pooled(frame, "button", used.button, CreateButton)
			button:SetText(info.text)
			button:SetWidth(math.max(80, (button:GetTextWidth() or 56) + 24))
			button:ClearAllPoints()
			-- A new line when the next button does not fit.
			if x > 0 and x + button:GetWidth() > WIDTH then
				x = 0
				y = y + 22 + 4
			end
			button:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -y)
			button:SetEnabled(info.enabled ~= false)
			button.action = info.action
			button.tooltip = info.tooltip
			button:Show()
			x = x + button:GetWidth() + 6
		end
		y = y + 22 + 2
		if actionLimit and x - 6 > actionLimit then
			-- The tools are anchored to the bottom. Give them a separate row when they would overlap the last button.
			y = y + 14
		end
	else
		y = y - BLOCK_GAP
	end
	frame:SetHeight(math.max(y, 20))
	frame.lastUsed = used
	frame.screen = screen
end

-- An error halfway left the bubble on screen with all its content hidden (empty until closed by hand): Blizzard's
-- window takes over instead, and the error is in the trace.
P.Render = function(view)
	local ok, err = pcall(RenderView, view)
	if not ok then
		P.RenderFailed(err)
	end
end

ns.RegisterOptionListener(function(module, key)
	local kind = P.current and P.current.view.kind
	if module == "Quests" and key == "dungeonOfferIcons"
		and (kind == "GOSSIP_SHOW" or kind == "QUEST_GREETING" or kind == "QUEST_DETAIL") then
		Dialog.Rerender()
	end
end)

