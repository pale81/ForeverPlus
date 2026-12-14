-- Dialog: the bubble frame, its portrait and book button.
local _, ns = ...
local L = ns.L
local Dialog = ns:GetModule("Dialog")
local P = ns.DialogPrivate
local BOOK_RIM, BOOK_SIZE, FinishReveal, INSET, PORTRAIT_RIM = P.BOOK_RIM, P.BOOK_SIZE, P.FinishReveal, P.INSET, P.PORTRAIT_RIM
local PORTRAIT_SIZE, Portrait, Readable, Trace, WIDTH = P.PORTRAIT_SIZE, P.Portrait, P.Readable, P.Trace, P.WIDTH

---------------------------------------------------------------------------
-- The bubble
---------------------------------------------------------------------------
-- Digits typed one after the other make one number (1 then 4 within half a second is 14). The row is taken at once
-- when no longer number can follow, else when the half second is over.
local TYPE_WAIT = 0.5

function Dialog.TypeNumber(frame, digit)
	frame.typed = (frame.typed or "") .. digit
	frame.typedToken = (frame.typedToken or 0) + 1
	local token = frame.typedToken
	local function Take()
		if frame.typedToken ~= token then
			return
		end
		local number = tonumber(frame.typed)
		frame.typed = nil
		local index = number and frame.numberIndex[number]
		local action = index and frame.rowActions[index]
		if action then
			action()
		end
	end
	if tonumber(frame.typed) * 10 > frame.maxRowNumber or #frame.typed >= 3 then
		Take()
	else
		ns.After("Dialog: Take", TYPE_WAIT, Take)
	end
end

-- The bubble of the conversation: our own rounded shape with a curved tail (Media/Bubble, tools/build_bubble.py,
-- drawn at twice the size): nine pieces, corners 24 points, the shape edge 6 points inside the art (shadow room).
local BUBBLE_ART = [[Interface\AddOns\ForeverPlus\Media\Bubble\]]
local CORNER, SHADOW_ROOM = 24, 6

function Dialog.CreateBubbleShape(frame)
	local art = CreateFrame("Frame", nil, frame)
	art:SetPoint("TOPLEFT", -INSET - SHADOW_ROOM, INSET + SHADOW_ROOM)
	art:SetPoint("BOTTOMRIGHT", INSET + SHADOW_ROOM, -INSET - SHADOW_ROOM)
	art:SetFrameLevel(math.max(frame:GetFrameLevel() - 1, 0))
	local edge = 48 / 128 -- texture share of a corner
	local pieces = {
		{ "TOPLEFT", "TOPLEFT", 0, edge, 0, edge }, { "TOPRIGHT", "TOPRIGHT", 1 - edge, 1, 0, edge },
		{ "BOTTOMLEFT", "BOTTOMLEFT", 0, edge, 1 - edge, 1 }, { "BOTTOMRIGHT", "BOTTOMRIGHT", 1 - edge, 1, 1 - edge, 1 },
	}
	local corners = {}
	for index, piece in ipairs(pieces) do
		local texture = art:CreateTexture(nil, "BACKGROUND")
		texture:SetTexture(BUBBLE_ART .. "bubble")
		texture:SetTexCoord(piece[3], piece[4], piece[5], piece[6])
		texture:SetSize(CORNER, CORNER)
		texture:SetPoint(piece[1], art, piece[2])
		corners[index] = texture
	end
	local function Between(from, to, left, right, top, bottom)
		local texture = art:CreateTexture(nil, "BACKGROUND")
		texture:SetTexture(BUBBLE_ART .. "bubble")
		texture:SetTexCoord(left, right, top, bottom)
		texture:SetPoint("TOPLEFT", from, "TOPRIGHT")
		texture:SetPoint("BOTTOMRIGHT", to, "BOTTOMLEFT")
		return texture
	end
	-- top and bottom edges between the corners, left and right edges, the middle
	Between(corners[1], corners[2], edge, 1 - edge, 0, edge)
	Between(corners[3], corners[4], edge, 1 - edge, 1 - edge, 1)
	local left = art:CreateTexture(nil, "BACKGROUND")
	left:SetTexture(BUBBLE_ART .. "bubble")
	left:SetTexCoord(0, edge, edge, 1 - edge)
	left:SetPoint("TOPLEFT", corners[1], "BOTTOMLEFT")
	left:SetPoint("BOTTOMRIGHT", corners[3], "TOPRIGHT")
	local right = art:CreateTexture(nil, "BACKGROUND")
	right:SetTexture(BUBBLE_ART .. "bubble")
	right:SetTexCoord(1 - edge, 1, edge, 1 - edge)
	right:SetPoint("TOPLEFT", corners[2], "BOTTOMLEFT")
	right:SetPoint("BOTTOMRIGHT", corners[4], "TOPRIGHT")
	local middle = art:CreateTexture(nil, "BACKGROUND")
	middle:SetTexture(BUBBLE_ART .. "bubble")
	middle:SetTexCoord(edge, 1 - edge, edge, 1 - edge)
	middle:SetPoint("TOPLEFT", corners[1], "BOTTOMRIGHT")
	middle:SetPoint("BOTTOMRIGHT", corners[4], "TOPLEFT")
	-- The tail: its top 5 points lie on the bubble and cover the rim there.
	local tail = art:CreateTexture(nil, "BORDER")
	tail:SetTexture(BUBBLE_ART .. "tail")
	tail:SetSize(32, 32)
	-- The tip (4 points from the left of the art) right over the NPC's head, the middle of the bubble; the start
	-- of the tail lies a little right of the middle (it stood 27 points left, the tip 40).
	tail:SetPoint("TOPLEFT", frame, "BOTTOM", -4, -INSET + 5)
	return art, tail
end

-- Portrait mode: Spoken (when loaded) reads the NPC's words, so the bubble keeps only who speaks (a round
-- portrait in the bronze of the game's portrait frame) and what can be chosen (options, quests, rewards, buttons).
-- The source key tells Spoken which part reads the step.
local SPOKEN_SOURCE = {
	GOSSIP_SHOW = "gossip", QUEST_GREETING = "gossip", QUEST_DETAIL = "quests", QUEST_PROGRESS = "quests",
	QUEST_COMPLETE = "quests",
}

local function SpokenFlag(spoken, method, arg)
	if type(spoken[method]) == "function" then
		local ok, result = pcall(spoken[method], spoken, arg)
		return ok and result == true
	end
end

local function PlayingClip(spoken)
	if type(spoken) ~= "table" then return end
	local ok, clip = pcall(spoken.GetNowPlaying, spoken)
	if ok and type(clip) == "table" and SpokenFlag(spoken, "IsPaused") ~= true
		and SpokenFlag(spoken, "IsPlaying", clip) ~= false then
		return clip
	end
end

local function ClipSpeakerGUID(clip)
	local guid = Readable(clip.unitGUID)
	-- A quest-log replay may use a synthetic creature GUID, which is not a live target.
	if type(guid) == "string" and not guid:find("^Creature%-0%-0%-0%-0%-") then return guid end
end

local function ClipMatches(view, clip, source)
	if not clip or type(clip.source) ~= "table" or clip.source.key ~= source then return false end
	local guid = ClipSpeakerGUID(clip)
	if (view.questID and clip.questID ~= view.questID) or (view.speakerGUID and guid and guid ~= view.speakerGUID) then
		return false
	end
	for _, block in ipairs(view.blocks) do
		if (block.speech or block.serviceIntro) and block.text ~= "" and block.text == clip.text then return true end
	end
	return false
end

local function SameSpeech(first, second)
	if not SPOKEN_SOURCE[first.kind] or first.kind ~= second.kind or first.questID ~= second.questID
		or first.speakerGUID ~= second.speakerGUID then return false end
	local a, b = {}, {}
	for _, block in ipairs(first.blocks) do if block.speech then a[#a + 1] = block.text end end
	for _, block in ipairs(second.blocks) do if block.speech then b[#b + 1] = block.text end end
	if #a == 0 or #a ~= #b then return false end
	for i, text in ipairs(a) do if text ~= b[i] then return false end end
	return true
end

local function VoiceEnabled(view)
	local source, spoken = SPOKEN_SOURCE[view.kind], _G.Spoken
	return source and not view.stale and type(spoken) == "table" and SpokenFlag(spoken, "IsCompatible", 1) ~= false
		and SpokenFlag(spoken, "IsPartOn", source) ~= false
end

local function VoiceReader()
	local env = _G.VoiceOver
	local reader = type(env) == "table" and rawget(env, "Addon")
	if type(reader) == "table" and type(reader.GetVisibleLine) == "function"
		and SpokenFlag(reader, "IsAutoplayOn") == true then return reader end
end

local function HasRecording(view, reader, source)
	local ok, line = pcall(reader.GetVisibleLine, reader, view.kind)
	if not ok then return nil end
	if type(line) ~= "table" or line.textOnly then return false end
	return ClipMatches(view, {
		source = { key = source }, text = line.text,
		questID = line.questID, unitGUID = line.unitGUID,
	}, source)
end

-- Query the reader without starting playback, before it handles the game's event.
local function ExpectVoice(view)
	if not VoiceEnabled(view) then return false end
	local reader, source = VoiceReader(), SPOKEN_SOURCE[view.kind]
	if not reader or (source == "gossip" and SpokenFlag(reader, "IsNever") == true) then return false end
	return HasRecording(view, reader, source) == true
end

local function HasQueuedVoice(view, spoken, source)
	if type(spoken.GetQueue) ~= "function" then return false end
	local ok, queue = pcall(spoken.GetQueue, spoken)
	if ok and type(queue) == "table" then
		for _, queued in ipairs(queue) do
			if not queued.textOnly and ClipMatches(view, queued, source) then return true end
		end
	end
	return false
end

function Dialog.SkipServiceIntro(view)
	local intro = view.blocks[1]
	if not (Dialog.db.skipServiceIntro and intro and intro.serviceIntro) then return false end
	local spoken = _G.Spoken
	if type(spoken) ~= "table" or SpokenFlag(spoken, "IsCompatible", 1) == false
		or SpokenFlag(spoken, "IsPartOn", "gossip") ~= true
		or SpokenFlag(spoken, "IsPaused") == true then return false end
	local reader = VoiceReader()
	if not reader or SpokenFlag(reader, "IsNever") == true then return false end
	local clip = PlayingClip(spoken)
	if ClipMatches(view, clip, "gossip") and not clip.textOnly then return false end
	-- A failed recording lookup leaves the greeting readable.
	return not HasQueuedVoice(view, spoken, "gossip") and HasRecording(view, reader, "gossip") == false
end

-- A voiced page stays compact before, during and after playback. A paused or
-- interrupted line becomes readable again; choices and rewards always stay available.
function Dialog.SpokenReads(view)
	local source = SPOKEN_SOURCE[view.kind]
	local spoken = _G.Spoken
	if not VoiceEnabled(view) then return false end
	if type(spoken.GetNowPlaying) ~= "function" then
		-- Older players can only report whether they show the text for the source.
		return SpokenFlag(spoken, "ShowsNarratorFor", source) == true
	end
	local clip = PlayingClip(spoken)
	if ClipMatches(view, clip, source) and not clip.textOnly then return true end
	if P.current and P.current.view == view and P.current.readView == view then return true end
	if SpokenFlag(spoken, "IsPaused") == true then return false end
	if HasQueuedVoice(view, spoken, source) then return true end
	return P.current and P.current.view == view and P.current.expectVoice == true
end

-- The blocks of a step without what Spoken says: the quest title, the NPC's words and the objectives.
function Dialog.WithoutWords(blocks)
	local kept = {}
	for _, block in ipairs(blocks) do
		if not (block.title or block.speech or block.objective) then
			kept[#kept + 1] = block
		end
	end
	return kept
end

-- The round portrait of the speaker: a bronze ring, a dark disc, the face (`SetPortraitTexture`) in a circle.
local function CreatePortrait(frame)
	local size = PORTRAIT_SIZE + PORTRAIT_RIM * 2
	local holder = CreateFrame("Frame", nil, frame)
	holder:SetSize(size, size)
	holder:SetPoint("TOP", frame, "TOP", 0, 0)
	local function Disc(subLevel, diameter)
		local disc = holder:CreateTexture(nil, "ARTWORK", nil, subLevel)
		disc:SetSize(diameter, diameter)
		disc:SetPoint("CENTER")
		local mask = holder:CreateMaskTexture()
		mask:SetAllPoints(disc)
		mask:SetTexture([[Interface\CharacterFrame\TempPortraitAlphaMask]], "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		disc:AddMaskTexture(mask)
		return disc
	end
	holder.Rim = Disc(0, size)
	holder.Rim:SetColorTexture(unpack(ns.PANEL_BORDER))
	Disc(1, PORTRAIT_SIZE):SetColorTexture(0.04, 0.05, 0.09, 1)
	holder.Face = Disc(2, PORTRAIT_SIZE)
	holder:SetScript("OnHide", ns.Measured("Dialog: portrait hidden", function() Portrait.Stop(holder) end))
	-- The picture may not be loaded yet when the step shows: asked again once more a moment later.
	function holder:Update(unit)
		if unit and UnitExists(unit) then
			SetPortraitTexture(self.Face, unit)
		end
	end
	holder:Hide()
	return holder
end

local function ShowTextToggleTooltip(button)
	Dialog.ShowTooltip(button, function(tooltip)
		GameTooltip_SetTitle(tooltip, L.DIALOG_PORTRAIT_TEXT)
		GameTooltip_AddNormalLine(tooltip, Dialog.db.portraitText and L.DIALOG_PORTRAIT_TEXT_ON or L.DIALOG_PORTRAIT_TEXT_OFF)
	end)
end

function Dialog.UpdateTextToggle(useDark)
	local button = P.bubble and P.bubble.TextToggle
	if not button then return end
	local active = Dialog.db.portraitText and true or false
	local border = useDark and ns.PANEL_BORDER or Portrait.PLAYER_BORDER
	button.Rim:SetColorTexture(unpack(border))
	button.Icon:SetDesaturated(not active)
	button.Icon:SetAlpha((button.hover or active) and 1 or 0.65)
	button:ClearAllPoints()
	if P.bubble.speaker then
		button:SetPoint("CENTER", P.bubble.Portrait, "BOTTOMRIGHT", -4, 6)
		local level = P.bubble.Portrait:GetFrameLevel() + 4
		if P.bubble.Portrait.Cover then
			level = math.max(level, P.bubble.Portrait.Cover:GetFrameLevel() + 2)
		end
		button:SetFrameLevel(level)
	else
		button:SetPoint("BOTTOMRIGHT", P.bubble, "BOTTOMRIGHT", 2, -2)
		button:SetFrameLevel(P.bubble:GetFrameLevel() + 4)
	end
end

-- Small round WoW book button in the same bronze ring as the portrait: toggles the NPC's text below the face.
local function CreateTextToggle(frame)
	local size = BOOK_SIZE + BOOK_RIM * 2
	local button = CreateFrame("Button", nil, frame)
	button:SetSize(size, size)
	local function Disc(subLevel, diameter)
		local disc = button:CreateTexture(nil, "ARTWORK", nil, subLevel)
		disc:SetSize(diameter, diameter)
		disc:SetPoint("CENTER")
		local mask = button:CreateMaskTexture()
		mask:SetAllPoints(disc)
		mask:SetTexture([[Interface\CharacterFrame\TempPortraitAlphaMask]], "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		disc:AddMaskTexture(mask)
		return disc
	end
	button.Rim = Disc(0, size)
	button.Rim:SetColorTexture(unpack(ns.PANEL_BORDER))
	Disc(1, BOOK_SIZE):SetColorTexture(0.04, 0.05, 0.09, 1)
	button.Icon = Disc(2, BOOK_SIZE)
	button.Icon:SetTexture([[Interface\Icons\INV_Misc_Book_09]])
	button.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	button:SetHighlightTexture([[Interface\Buttons\UI-Common-MouseHilight]], "ADD")
	button:SetScript("OnEnter", ns.Measured("Dialog: text book hover", function(self)
		self.hover = true
		Dialog.UpdateTextToggle(frame.Portrait and frame.Portrait.dark)
		ShowTextToggleTooltip(self)
	end))
	button:SetScript("OnLeave", ns.Measured("Dialog: text book leave", function(self)
		self.hover = nil
		Dialog.UpdateTextToggle(frame.Portrait and frame.Portrait.dark)
		GameTooltip_Hide()
	end))
	button:SetScript("OnHide", ns.Measured("Dialog: text book hide", function(self)
		self.hover = nil
		if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
			GameTooltip:Hide()
		end
	end))
	button:SetScript("OnClick", ns.Measured("Dialog: text book toggle", function(self)
		if P.current and P.current.pending then return end
		local showText = not Dialog.db.portraitText
		if showText and P.current then
			P.current.scrollOffset = 0
		end
		ns.SetOption("Dialog", "portraitText", showText)
		if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
			ShowTextToggleTooltip(self)
		end
	end))
	button:Hide()
	return button
end

local function CreateBubble()
	local frame = CreateFrame("Frame", "ForeverPlusDialogBubble", UIParent)
	frame:SetFrameStrata("HIGH")
	frame:EnableMouse(true)
	frame:SetScript("OnMouseDown", ns.Measured("Dialog: click reveal", function()
		Trace(L.DIALOG_TRACE_CLICK)
		FinishReveal()
	end))
	frame:EnableMouseWheel(true)
	frame:SetScript("OnMouseWheel", ns.Measured("Dialog: bubble scroll", function(_, delta)
		if P.current and P.current.view.kind == "TRAINER_SHOW" then
			Dialog.TrainerScroll(delta)
		elseif frame.Scroll:IsShown() then
			FinishReveal()
			Dialog.ScrollContent(delta)
		end
	end))
	frame:SetWidth(WIDTH)
	frame:Hide()
	frame:HookScript("OnHide", ns.Measured("Dialog: marquee pause", function(self)
		if P.PauseBubbleMarquees then
			P.PauseBubbleMarquees(self)
		end
	end))
	frame:HookScript("OnShow", ns.Measured("Dialog: marquee resume", function(self)
		if P.ResumeBubbleMarquees then
			P.ResumeBubbleMarquees(self)
		end
	end))
	frame.Fade = ns.FadeIn(frame, 0.25)
	-- Dark variant: one plain pane.
	frame.Dark = frame:CreateTexture(nil, "BACKGROUND")
	frame.Dark:SetPoint("TOPLEFT", -INSET / 2, INSET / 2)
	frame.Dark:SetPoint("BOTTOMRIGHT", INSET / 2, -INSET / 2)
	frame.Dark:SetTexture([[Interface\Tooltips\UI-Tooltip-Background]])
	frame.Dark:SetVertexColor(0.08, 0.08, 0.1, 0.94)
	frame.DarkBorder = ns.CreatePixelBorder(frame, frame.Dark, 1, "BORDER")
	-- Player variant: the nine-slice art and tail of the chat bubbles.
	frame.Art, frame.Tail = Dialog.CreateBubbleShape(frame)
	frame.hasArt = frame.Art ~= nil
	frame.Subtitles = false
	frame.Portrait = CreatePortrait(frame)
	frame.TextToggle = CreateTextToggle(frame)
	frame.Abandon =CreateFrame("Button", nil, frame)
	frame.Abandon:SetSize(16, 16)
	-- Inside the content corner, clear of the rounded border art (it lies INSET around the content).
	frame.Abandon:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 2, 2)
	frame.Abandon.Icon = frame.Abandon:CreateTexture(nil, "ARTWORK")
	frame.Abandon.Icon:SetAllPoints()
	frame.Abandon.Icon:SetAtlas("common-icon-redx")
	frame.Abandon:SetScript("OnEnter", ns.Measured("Dialog: abandon tooltip", function(self)
		self.Icon:SetVertexColor(1, 1, 1)
		Dialog.ShowTooltip(self, function(tooltip)
			GameTooltip_SetTitle(tooltip, L.DIALOG_ABANDON)
			GameTooltip_AddNormalLine(tooltip, self.armed and L.DIALOG_ABANDON_CONFIRM or L.DIALOG_ABANDON_HINT)
		end)
	end))
	frame.Abandon:SetScript("OnLeave", function(self)
		self.Icon:SetVertexColor(self.armed and 1 or 0.8, self.armed and 0.4 or 0.8, self.armed and 0.4 or 0.8)
		GameTooltip_Hide()
	end)
	frame.Abandon:SetScript("OnClick", ns.Measured("Dialog: abandon click", function(self)
		if not self.armed then
			self.armed = true
			self.Icon:SetVertexColor(1, 0.4, 0.4)
			GameTooltip:Hide()
			ns.After("Dialog: CreateBubble (timer)", 3, function()
				self.armed = false
			end)
			return
		end
		Dialog.AbandonQuest(self.questID)
	end))
	-- Space takes the main step (accept, continue, complete), like in the parchment windows.
	frame:EnableKeyboard(true)
	frame:SetPropagateKeyboardInput(true)
	frame:SetScript("OnKeyDown", ns.Measured("Dialog: key", function(self, key)
		-- In combat the game does not let an addon change what a key does (SetPropagateKeyboardInput): the keys
		-- stay with the game, and each key that was taken is given back when it is released (OnKeyUp below).
		if InCombatLockdown() then
			return
		end
		local action
		if P.current and not InCombatLockdown() and (key == "TAB" or not (IsShiftKeyDown() or IsControlKeyDown() or IsAltKeyDown())) then
			-- Lists that spend money (merchant, trainer) are never bought from with a key: Space is also the jump
			-- key and the number keys are the action bar. There Space only takes a row the cursor was moved to.
			local spends = P.current.view.kind == "MERCHANT_SHOW" or P.current.view.kind == "TRAINER_SHOW"
			if key == "SPACE" then
				for _, info in ipairs(P.current.view.buttons or {}) do
					if info.primary and info.enabled ~= false and not info.spends then
						action = info.action
					end
				end
				-- Otherwise the chosen option (the first one, or the one picked with Tab).
				if not action and (not spends or self.cursorMoved) then
					action = self.rowActions[self.selectedRow or 1]
				end
				-- Only a "goodbye" to choose: Space says it.
				if not action and not spends and #self.rowActions == 0 and #(P.current.view.buttons or {}) == 1 then
					local only = P.current.view.buttons[1]
					action = only.enabled ~= false and only.action or nil
				end
			elseif key == "TAB" or key == "UP" or key == "DOWN" then
				local count = #self.rowActions
				if count > 1 then
					local step = (key == "UP" or (key == "TAB" and IsShiftKeyDown())) and -1 or 1
					self.selectedRow = ((self.selectedRow or 1) - 1 + step) % count + 1
					self.cursorMoved = true
					Dialog.Rerender()
					self:SetPropagateKeyboardInput(false)
					return
				end
			else
				-- The digits (also on the number block) choose the numbered options; for lists with more than nine rows
				-- two digits in a row (14) make one number. Choosing never buys or learns, that is the button's.
				local digit = tonumber(key:match("^NUMPAD(%d)$") or key:match("^(%d)$"))
				if digit and digit <= (self.maxRowNumber or 0) then
					action = function()
						Dialog.TypeNumber(self, digit)
					end
				end
			end
		end
		self:SetPropagateKeyboardInput(not action)
		if action then
			action()
		end
	end))
	frame:SetScript("OnKeyUp", ns.Measured("Dialog: key up", function(self)
		if not InCombatLockdown() then
			self:SetPropagateKeyboardInput(true)
		end
	end))
	frame.pools = { text = {}, row = {}, item = {}, button = {} }
	-- The text of a conversation step in a clipped area; an arrow at its lower right shows there is more.
	frame.Scroll = CreateFrame("ScrollFrame", nil, frame)
	frame.Content = CreateFrame("Frame", nil, frame.Scroll)
	frame.Content:SetSize(WIDTH, 1)
	frame.Scroll:SetScrollChild(frame.Content)
	frame.Scroll:Hide()
	frame.Scroll.More = frame.Scroll:CreateTexture(nil, "OVERLAY")
	frame.Scroll.More:SetTexture([[Interface\ChatFrame\UI-ChatIcon-ScrollDown-Up]])
	frame.Scroll.More:SetSize(16, 16)
	frame.Scroll.More:SetPoint("BOTTOMRIGHT", frame.Scroll, "BOTTOMRIGHT", 0, 0)
	frame.Scroll.More:SetAlpha(0.8)
	-- Merchant list: a thin bar in the margin right of the list (track and thumb), shown only while it scrolls.
	frame.Scroll.Track = frame:CreateTexture(nil, "ARTWORK")
	frame.Scroll.Track:SetWidth(3)
	frame.Scroll.Track:SetPoint("TOPLEFT", frame.Scroll, "TOPRIGHT", 6, 0)
	frame.Scroll.Track:SetColorTexture(1, 1, 1, 0.08)
	frame.Scroll.Track:Hide()
	frame.Scroll.Thumb = frame:CreateTexture(nil, "OVERLAY")
	frame.Scroll.Thumb:SetWidth(3)
	frame.Scroll.Thumb:SetColorTexture(1, 1, 1, 0.3)
	frame.Scroll.Thumb:SetPoint("TOP", frame.Scroll.Track, "TOP")
	frame.Scroll.Thumb:Hide()
	frame.Scroll.step = false -- row step of a list in columns; false for text that scrolls freely
	-- Merchant list: a small grey book icon of the game (round, like the buttons at the minimap) at the lower right
	-- corner, mirror image of the x at the top right (same size, same distance); a small red x over it while
	-- unusable and known wares are hidden.
	local filter = CreateFrame("Button", nil, frame)
	filter:SetSize(14, 14)
	filter:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 2, -2)
	ns.SetRoundGreyIcon(filter, [[Interface\Icons\INV_Misc_Book_09]])
	filter.Cross = filter:CreateTexture(nil, "OVERLAY")
	filter.Cross:SetAtlas("common-icon-redx")
	filter.Cross:SetSize(10, 10)
	filter.Cross:SetPoint("CENTER")
	filter:SetScript("OnEnter", function(self)
		self.hover = true
		Dialog.UpdateFilter()
	end)
	filter:SetScript("OnLeave", function(self)
		self.hover = nil
		Dialog.UpdateFilter()
	end)
	filter:SetScript("OnClick", ns.Measured("Dialog: filter click", function()
		ns.SetOption("Dialog", "merchantHide", not Dialog.db.merchantHide)
		Dialog.OnConversation(Dialog, "MERCHANT_UPDATE")
	end))
	filter:HookScript("OnEnter", ns.Measured("Dialog: filter tooltip", function(self)
		Dialog.ShowTooltip(self, function(tooltip)
			GameTooltip_SetTitle(tooltip, L.DIALOG_MERCHANT_HIDE)
			GameTooltip_AddNormalLine(tooltip, Dialog.db.merchantHide and L.DIALOG_FILTER_ON or L.DIALOG_FILTER_OFF)
		end)
	end))
	filter:HookScript("OnLeave", GameTooltip_Hide)
	filter:Hide()
	frame.Filter = filter
	-- Beside the book, same style and size: repair, sell junk, restock (each only where the merchant can do it).
	frame.Tools = {}
	local function Tool(key, texture, onClick, onTip)
		local tool = CreateFrame("Button", nil, frame)
		tool:SetSize(14, 14)
		ns.SetRoundGreyIcon(tool, texture)
		tool:SetScript("OnEnter", ns.Measured("Dialog: tool tooltip", function(self)
			self.hover = true
			Dialog.ToolLook(self, key)
			Dialog.ShowTooltip(self, onTip)
		end))
		tool:SetScript("OnLeave", function(self)
			self.hover = nil
			Dialog.ToolLook(self, key)
			GameTooltip_Hide()
		end)
		tool:SetScript("OnClick", ns.Measured("Dialog: tool click", function(self)
			if Dialog.ToolClickable(key, self.enabledLook) then
				onClick()
			end
		end))
		tool:Hide()
		frame.Tools[key] = tool
	end
	Tool("locked", [[Interface\Icons\INV_Misc_Book_09]], function()
		Dialog.ToggleTrainerLocked()
	end, function(tooltip)
		GameTooltip_SetTitle(tooltip, L.DIALOG_TOOL_LOCKED)
		GameTooltip_AddNormalLine(tooltip, Dialog.showLocked and L.DIALOG_TOOL_LOCKED_ON or L.DIALOG_TOOL_LOCKED_OFF)
	end)
	Tool("camera", [[Interface\Icons\INV_Misc_Spyglass_03]], function()
		Dialog.ToggleCameraFit()
	end, function(tooltip)
		GameTooltip_SetTitle(tooltip, L.DIALOG_TOOL_CAMERA)
		GameTooltip_AddNormalLine(tooltip, Dialog.IsCameraFitOn() and L.DIALOG_TOOL_CAMERA_ON or L.DIALOG_TOOL_CAMERA_OFF)
	end)
	Tool("repair", [[Interface\Icons\Trade_BlackSmithing]], function()
		local tools = ns.MerchantTools
		if tools then
			Dialog.repairDone = true
			tools.Repair()
		end
	end, function(tooltip)
		local cost = GetRepairAllCost()
		GameTooltip_SetTitle(tooltip, L.DIALOG_REPAIR)
		GameTooltip_AddNormalLine(tooltip, GetMoneyString(cost or 0, true))
	end)
	Tool("sell", [[Interface\Icons\INV_Misc_Coin_01]], function()
		local tools = ns.MerchantTools
		if tools then
			tools.SellJunk()
		end
	end, function(tooltip)
		local tools = ns.MerchantTools
		local count, value = 0, 0
		if tools then
			count, value = tools.JunkValue()
		end
		GameTooltip_SetTitle(tooltip, L.DIALOG_SELL_JUNK:format(count))
		GameTooltip_AddNormalLine(tooltip, GetMoneyString(value or 0, true))
	end)
	Tool("restock", [[Interface\Icons\INV_Misc_Bag_08]], function()
		local restock = ns:GetModule("Restock")
		restock.MerchantBuy()
	end, function(tooltip)
		local restock = ns:GetModule("Restock")
		local plan, cost = restock.MerchantPlan()
		GameTooltip_SetTitle(tooltip, L.DIALOG_TOOL_RESTOCK)
		GameTooltip_AddNormalLine(tooltip, L.DIALOG_TOOL_RESTOCK_TIP)
		for _, entry in ipairs(plan) do
			tooltip:AddLine(("%d x %s"):format(entry.amount, entry.name), 1, 1, 1)
		end
		tooltip:AddLine(GetMoneyString(cost, true), 1, 1, 1)
	end)
	frame.rowActions = {} -- the options of the step on show, in the order of their numbers
	frame.numberIndex = {} -- number shown in front of a row -> its place in rowActions
	frame.maxRowNumber = 0
	frame.selectedRow = 1
	return frame
end

-- For the Dialog*.lua files loaded after this one.
P.ClipMatches = ClipMatches
P.CreateBubble = CreateBubble
P.ExpectVoice = ExpectVoice
P.PlayingClip = PlayingClip
P.SHADOW_ROOM = SHADOW_ROOM
P.SPOKEN_SOURCE = SPOKEN_SOURCE
P.SameSpeech = SameSpeech
