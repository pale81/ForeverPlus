-- Dialog: rows of lists in the bubble (merchant columns, chosen row glow).
local _, ns = ...
local Dialog = ns:GetModule("Dialog")
local P = ns.DialogPrivate
local Cinematic, ClipMatches, ITEM_SIZE, PlayingClip = P.Cinematic, P.ClipMatches, P.ITEM_SIZE, P.PlayingClip
local SPOKEN_SOURCE, ScreenDialog = P.SPOKEN_SOURCE, P.ScreenDialog

-- The text of the faint copies around a chosen row: without colour codes (the glow has its own colour), but with
-- the same icons. Blanks in their place had another width than the coins of a price, so a row that wraps broke
-- its lines elsewhere and the words stood twice.
function Dialog.GlowText(label)
	return (label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function Pooled(frame, kind, index, create)
	local pool = frame.pools[kind]
	local object = pool[index]
	if not object then
		object = create(frame)
		pool[index] = object
	end
	return object
end

local function TextFont()
	return _G.ChatBubbleFont and "ChatBubbleFont" or "GameFontNormal"
end

local function CreateText(frame)
	local text = frame:CreateFontString(nil, "OVERLAY")
	text:SetFontObject(TextFont())
	text:SetJustifyH("LEFT")
	text:SetJustifyV("TOP")
	text:SetNonSpaceWrap(true)
	return text
end

local function CreateBasketOverflow(frame)
	local hover = CreateFrame("Frame", nil, frame)
	hover:SetMouseMotionEnabled(true)
	hover:SetScript("OnEnter", ns.Measured("Dialog: basket tooltip", function(self)
		Dialog.ShowTooltip(self, function(tooltip)
			tooltip:AddLine(self.total, 1, 1, 1, true)
		end)
	end))
	local hideTooltip = ns.Measured("Dialog: basket tooltip hide", function(self)
		if GameTooltip:IsOwned(self) then
			GameTooltip:Hide()
		end
	end)
	hover:SetScript("OnLeave", hideTooltip)
	hover:SetScript("OnHide", hideTooltip)
	return hover
end

-- Only rows with wares in the basket need the game's quantity field.
local function CreateQuantity(row)
	row.Qty = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
	row.Qty:SetSize(40, 20)
	row.Qty:SetPoint("RIGHT", row, "RIGHT", 0, 0)
	row.Qty:SetAutoFocus(false)
	row.Qty:SetNumeric(true)
	row.Qty:SetMaxLetters(3)
	row.Qty:SetJustifyH("CENTER")
	row.Qty:SetScript("OnEnterPressed", function(self)
		self:ClearFocus()
		local number = tonumber(self:GetText())
		if number and row.onQuantity then
			row.onQuantity(number)
		end
	end)
	row.Qty:SetScript("OnEscapePressed", function(self)
		self:ClearFocus()
	end)
	return row.Qty
end

-- The chosen row uses faint copies of its text one pixel in eight directions.
local function CreateRowGlow(row)
	row.Glow = {}
	for _, direction in ipairs({ { -1, 0 }, { 1, 0 }, { 0, 1 }, { 0, -1 }, { -1, 1 }, { 1, 1 }, { -1, -1 }, { 1, -1 } }) do
		local glow = row:CreateFontString(nil, "ARTWORK", nil)
		glow:SetPoint("TOPLEFT", row.Text, "TOPLEFT", direction[1], direction[2])
		glow:SetPoint("BOTTOMRIGHT", row.Text, "BOTTOMRIGHT", direction[1], direction[2])
		glow:SetJustifyH("LEFT")
		glow:SetJustifyV("TOP")
		glow:SetNonSpaceWrap(true)
		glow:SetTextColor(1, 0.72, 0.2, 0.1)
		glow:Hide()
		row.Glow[#row.Glow + 1] = glow
	end
	return row.Glow
end

local MARQUEE_SPEED = 28 -- points per second
local MARQUEE_PAUSE = 0.8 -- pause at each end per pass (doubled at turnarounds by BOUNCE)
local MARQUEE_MIN_DURATION = 1.0
local MARQUEE_TAIL = 4 -- small breathing room past the last glyph

-- Horizontal ping-pong scroll parameters for an overflowing column label.
function Dialog.MarqueeSpec(textWidth, availableWidth)
	if type(textWidth) ~= "number" or type(availableWidth) ~= "number" or availableWidth <= 0 or textWidth <= availableWidth then
		return 0, 0
	end
	local shift = math.ceil(textWidth - availableWidth) + MARQUEE_TAIL
	return shift, math.max(MARQUEE_MIN_DURATION, shift / MARQUEE_SPEED)
end

-- Native C++ Translation + BOUNCE animation: zero Lua work per frame while scrolling.
local function CreateRowMarquee(row)
	local group = row.Text:CreateAnimationGroup()
	group:SetLooping("BOUNCE")
	local move = group:CreateAnimation("Translation")
	move:SetStartDelay(MARQUEE_PAUSE)
	move:SetEndDelay(MARQUEE_PAUSE)
	move:SetSmoothing("IN_OUT")
	row.Marquee = group
	row.MarqueeMove = move
	return group
end

local function StopRowMarquee(row)
	if row.Marquee then
		row.Marquee:Stop()
	end
	row.marqueeShift = false
	row.marqueeText = false
end

local function PauseBubbleMarquees(frame)
	local rows = frame and frame.pools and frame.pools.row
	if not rows then
		return
	end
	for _, row in pairs(rows) do
		if row.Marquee then
			row.Marquee:Stop()
		end
	end
end

local function ResumeBubbleMarquees(frame)
	local rows = frame and frame.pools and frame.pools.row
	if not rows then
		return
	end
	for _, row in pairs(rows) do
		if row:IsShown() and row.marqueeShift and row.Marquee and not row.Marquee:IsPlaying() then
			row.Marquee:Play()
		end
	end
end

local function StopBubbleMarquees(frame)
	local rows = frame and frame.pools and frame.pools.row
	if not rows then
		return
	end
	for _, row in pairs(rows) do
		StopRowMarquee(row)
	end
end

-- A row of the merchant/trainer list in columns: the key number in front, the price at the right, a tick on the icon,
-- a warm light for the row lit with the keys, and a clipped viewport for overflowing labels.
local function CreateColumns(row)
	row.Num = row:CreateFontString(nil, "OVERLAY")
	row.Num:SetJustifyH("RIGHT")
	row.Num:SetTextColor(0.6, 0.6, 0.6)
	row.Price = row:CreateFontString(nil, "OVERLAY")
	row.Price:SetJustifyH("RIGHT")
	row.Price:SetWordWrap(false)
	row.TextClip = CreateFrame("Frame", nil, row)
	row.TextClip:SetClipsChildren(true)
	row.TextClip:Hide()
	row.Marquee = false
	row.Check = row:CreateTexture(nil, "OVERLAY", nil, 2)
	row.Check:SetAtlas("common-icon-checkmark")
	row.Check:SetSize(12, 12)
	row.Check:SetPoint("BOTTOMRIGHT", row.Icon, "BOTTOMRIGHT", 4, -3)
	-- The game's own soft light of list rows (quest log, friends list), added on top: fades out at the ends, and over
	-- the green of the basket it brightens instead of muddying.
	row.Selected = row:CreateTexture(nil, "BORDER")
	row.Selected:SetPoint("TOPLEFT", -4, 2)
	row.Selected:SetPoint("BOTTOMRIGHT", 4, -2)
	row.Selected:SetTexture([[Interface\QuestFrame\UI-QuestTitleHighlight]])
	row.Selected:SetBlendMode("ADD")
	row.Selected:SetVertexColor(1, 0.85, 0.5, 0.7)
	return row.Price
end

local function CreateRow(frame)
	local row = CreateFrame("Button", nil, frame)
	row.Qty, row.Glow, row.Price, row.TextClip, row.Marquee = false, false, false, false, false
	row.marqueeShift, row.marqueeText = false, false
	row.Icon = row:CreateTexture(nil, "ARTWORK")
	row.Icon:SetSize(16, 16)
	row.Icon:SetPoint("TOPLEFT", 0, -1)
	-- Small equipment comparison arrow beside the icon.
	row.Arrow = row:CreateTexture(nil, "OVERLAY")
	row.Arrow:SetAtlas("bags-greenarrow")
	row.Arrow:SetSize(12, 12)
	row.Arrow:SetPoint("TOPLEFT", 21, -2)
	row.Arrow:Hide()
	row.Text = row:CreateFontString(nil, "OVERLAY")
	row.Text:SetFontObject(TextFont())
	row.Text:SetJustifyH("LEFT")
	row.Text:SetJustifyV("TOP")
	row.Text:SetNonSpaceWrap(true)
	row.Highlight = row:CreateTexture(nil, "BACKGROUND")
	row.Highlight:SetPoint("TOPLEFT", -3, 1)
	row.Highlight:SetPoint("BOTTOMRIGHT", 3, -1)
	row.Highlight:SetColorTexture(0, 0, 0, 0.1)
	row.Highlight:Hide()
	-- In the basket / chosen: a soft green tint behind the row.
	row.Picked = row:CreateTexture(nil, "BACKGROUND", nil, -1)
	row.Picked:SetPoint("TOPLEFT", -4, 2)
	row.Picked:SetPoint("BOTTOMRIGHT", 4, -2)
	row.Picked:SetColorTexture(0.25, 0.9, 0.35, 0.16)
	row.Picked:Hide()
	row.ButtonBack = row:CreateTexture(nil, "BACKGROUND", nil, -2)
	row.ButtonBack:SetAllPoints()
	row.ButtonBack:SetColorTexture(0.05, 0.06, 0.09, 0.88)
	row.ButtonBack:Hide()
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row:EnableMouseWheel(true)
	row:SetScript("OnMouseWheel", ns.Measured("Dialog: scroll", function(_, delta)
		if P.bubble and P.current and P.current.view.kind == "TRAINER_SHOW" then
			Dialog.TrainerScroll(delta)
		elseif P.bubble and P.current and P.current.view.kind == "MERCHANT_SHOW" then
			Dialog.ScrollContent(delta)
		elseif P.current and ScreenDialog(P.current.view) then
			Dialog.ScrollContent(delta)
		end
	end))
	row:SetScript("OnEnter", ns.Measured("Dialog: row tooltip", function(button)
		-- A group heading of the merchant list is no ware: no light under the mouse.
		button.Highlight:SetShown(not button.header)
		if button.tooltip then
			Dialog.ShowTooltip(button, button.tooltip)
		end
	end))
	row:SetScript("OnLeave", function(button)
		button.Highlight:Hide()
		GameTooltip_Hide()
	end)
	row:SetScript("OnClick", ns.Measured("Dialog: row click", function(button, mouseButton)
		-- Ctrl + click on what a recipe makes tries it on, as on items elsewhere.
		if button.link and ns.TryOnRecipe(button.link) then
			return
		end
		-- A click moves the arrow to the row, then does what the row does.
		if button.number and P.bubble and P.bubble.selectedRow ~= button.number then
			P.bubble.selectedRow = button.number
			Dialog.Rerender()
		end
		if button.action then
			button.action(mouseButton)
		end
	end))
	return row
end

local function CreateItem(frame)
	local item = CreateFrame("Button", nil, frame)
	item:SetSize(ITEM_SIZE, ITEM_SIZE)
	item.Icon = item:CreateTexture(nil, "ARTWORK")
	item.Icon:SetAllPoints()
	item.Count = item:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	item.Count:SetPoint("BOTTOMRIGHT", -2, 2)
	-- Action button frame tinted by item quality, with an equipment comparison arrow.
	ns.ApplyActionFrame(item, item.Icon, "standalone", 3)
	-- The coin of the junk mark: the choice that sells for the most.
	item.Coin = item:CreateTexture(nil, "OVERLAY", nil, 6)
	item.Coin:SetAtlas("bags-junkcoin", true)
	item.Coin:SetPoint("TOPLEFT", 1, 0)
	item.Coin:Hide()
	item.Upgrade = item:CreateTexture(nil, "OVERLAY", nil, 6)
	item.Upgrade:SetAtlas("bags-greenarrow", true)
	item.Upgrade:SetPoint("TOPRIGHT", 0, 0)
	item.Upgrade:Hide()
	-- The chosen item glows like the buttons the game points out (the classic gold glow around an action button,
	-- added on top of the picture, breathing softly); no square behind it.
	item.Chosen = item:CreateTexture(nil, "OVERLAY", nil, 7)
	item.Chosen:SetTexture([[Interface\Buttons\UI-ActionButton-Border]])
	item.Chosen:SetBlendMode("ADD")
	item.Chosen:SetPoint("CENTER")
	item.Chosen:SetSize(ITEM_SIZE * 1.75, ITEM_SIZE * 1.75)
	item.Chosen:SetVertexColor(1, 0.85, 0.4)
	item.Chosen.Pulse = item.Chosen:CreateAnimationGroup()
	item.Chosen.Pulse:SetLooping("BOUNCE")
	local pulse = item.Chosen.Pulse:CreateAnimation("Alpha")
	pulse:SetFromAlpha(1)
	pulse:SetToAlpha(0.45)
	pulse:SetDuration(0.8)
	pulse:SetSmoothing("IN_OUT")
	item.Chosen:Hide()
	item:SetScript("OnEnter", ns.Measured("Dialog: item tooltip", function(self)
		if self.tooltip then
			Dialog.ShowTooltip(self, self.tooltip)
		end
	end))
	item:SetScript("OnLeave", GameTooltip_Hide)
	item:SetScript("OnClick", ns.Measured("Dialog: item click", function(self)
		if self.action then
			self.action()
		end
	end))
	return item
end

local function CreateButton(frame)
	local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	button:SetHeight(22)
	button:SetScript("OnClick", ns.Measured("Dialog: button click", function(self)
		if self.action then
			self.action()
		end
	end))
	-- Some buttons explain themselves (the total price of "train all").
	button:SetScript("OnEnter", ns.Measured("Dialog: button tooltip", function(self)
		if self.tooltip then
			Dialog.ShowTooltip(self, self.tooltip)
		end
	end))
	button:SetScript("OnLeave", GameTooltip_Hide)
	return button
end


local function MatchesVoice(view, clip)
	local source = SPOKEN_SOURCE[view.kind]
	return source and not view.stale and clip and not clip.textOnly and ClipMatches(view, clip, source)
end

local function RefreshSubtitle(view, clip)
	if not ScreenDialog(view) or Dialog.SpokenReads(view) or MatchesVoice(view, clip) then
		Cinematic.ShowSubtitle(P.bubble, nil)
		return
	end
	if not P.current.subtitleReady then
		Cinematic.ShowSubtitle(P.bubble, nil)
		if P.current.subtitleWaiting ~= view then
			P.current.subtitleWaiting = view
			-- Give autoplay a moment to resolve the recording before showing fallback text.
			ns.After("Dialog: unvoiced text", 0.45, function()
				if not P.current or P.current.view ~= view or P.current.pending then
					if P.current and P.current.subtitleWaiting == view then P.current.subtitleWaiting = nil end
					return
				end
				P.current.subtitleReady = true
				RefreshSubtitle(view, PlayingClip(_G.Spoken))
			end)
		end
		return
	end
	local text = {}
	for _, block in ipairs(view.blocks) do
		local line = block.title or block.text
		if line and line ~= "" then
			text[#text + 1] = block.title and ("|cffffd100%s|r"):format(line) or line
		end
	end
	-- The film shows the name above its list already.
	if #text > 0 and view.name and view.name ~= "" and not P.Film.Active(view) then
		table.insert(text, 1, ("|cffffd100%s|r"):format(view.name))
	end
	Cinematic.ShowSubtitle(P.bubble, table.concat(text, "\n\n"))
end

-- For the Dialog*.lua files loaded after this one.
P.CreateBasketOverflow = CreateBasketOverflow
P.CreateButton = CreateButton
P.CreateColumns = CreateColumns
P.CreateItem = CreateItem
P.CreateQuantity = CreateQuantity
P.CreateRow = CreateRow
P.CreateRowGlow = CreateRowGlow
P.CreateRowMarquee = CreateRowMarquee
P.CreateText = CreateText
P.MatchesVoice = MatchesVoice
P.PauseBubbleMarquees = PauseBubbleMarquees
P.Pooled = Pooled
P.RefreshSubtitle = RefreshSubtitle
P.ResumeBubbleMarquees = ResumeBubbleMarquees
P.StopBubbleMarquees = StopBubbleMarquees
P.StopRowMarquee = StopRowMarquee
P.TextFont = TextFont
