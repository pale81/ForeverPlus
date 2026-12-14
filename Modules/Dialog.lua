-- Dialog bubble: the whole conversation with an NPC (gossip text and options,
-- quests on offer and in progress, quest text, objectives, rewards, buttons)
-- in one speech bubble above its head, in the look of the players' chat
-- bubbles. As an option it replaces Blizzard's gossip and quest windows: they
-- stay open but shrink to nothing (Escape still closes them). Steps that need
-- a Blizzard confirmation (PvP quests, quests with costs, auto-accepted
-- quests) show Blizzard's own window instead. This file: the module, its options and the trace; the
-- rest follows in the Dialog*.lua files listed after it in ForeverPlus.toc.
local _, ns = ...
local L = ns.L
local P = {} -- shared by the Dialog*.lua files
ns.DialogPrivate = P
local Cinematic = ns.DialogCinematic
local Portrait = ns.DialogPortrait

local Dialog = ns:NewModule("Dialog", {
	title = L.DIALOG_TITLE,
	order = 5.6,
	charDefaults = {},
	defaults = {
		enabled = false,
		style = "PLAYER",
		plates = true,
		trainer = true,        -- the trainer's list in the bubble too
		merchant = false,      -- the merchant's wares as a list in the bubble (test)
		skipServiceIntro = true,
		merchantHide = false,  -- hide wares that cannot be used or are known already
		merchantGroups = true, -- long merchant lists grouped by equipment slot or item class
		hidePlate = true,      -- the plate of the NPC is hidden while the bubble covers it
		onScreen = true,       -- a big bubble slides down or aside so that it stays on the screen
		camera = false,        -- tilt and back up the camera via action camera so the whole bubble fits
		fallback = true,       -- keep the bubble available when the NPC has no nameplate
		textSpeed = "INSTANT", -- INSTANT, NORMAL, SLOW: how fast the NPC's words appear
		portrait = true,       -- only the speaker's portrait for voiced lines
		portraitAnimation = true,
		portraitText = false,  -- also show the NPC's words below the portrait
		cinematic = false,     -- separate subtitles and choices with voice only in the reader
	profile = false,       -- instead of the bubble a talk as in a film (DialogFilm.lua), voice only
	filmSound = true,      -- a sound as the film's bars close in
	filmSoundChoice = "questlog",
	},
})

local WIDTH = 340
local PORTRAIT_SIZE, PORTRAIT_RIM, PORTRAIT_GAP = 64, 3, 8 -- picture, bronze ring around it, room below it
local BOOK_SIZE, BOOK_RIM = 16, 2 -- small round WoW book button hugging the portrait rim
local INSET = 16 -- the border art of the bubble lies this far around the content
local ROW_GAP, BLOCK_GAP = 3, 8
local NUM_WIDTH = 18 -- the column of the key numbers in front of the merchant's wares
local ITEM_SIZE = 34

local PALETTES = {
	PLAYER = {
		text = { 1, 1, 1 }, name = { 1, 0.82, 0 }, title = { 1, 0.82, 0 },
		row = { 0.55, 0.8, 1 }, marker = "ffffd100", dim = { 0.65, 0.65, 0.65 },
	},
	DARK = {
		text = { 1, 1, 1 }, name = { 1, 0.82, 0 }, title = { 1, 0.82, 0 },
		row = { 0.45, 0.78, 1 }, marker = "ffffd100", dim = { 0.62, 0.62, 0.62 },
	},
}

local history = {} -- earlier gossip and greeting steps of this conversation, for "back"
P.showToken = 0 -- counts the steps shown (a closing event only counts when no new step followed)
local collapsed = {} -- Blizzard window -> original scale

-- The last steps of the bubble with their time (/fp blase verlauf), to see in what order things happened when a
-- text shows up too early.
P.trace = {}
local function Trace(text, ...)
	if select("#", ...) > 0 then
		text = text:format(...)
	end
	if #P.trace >= 100 then
		table.remove(P.trace, 1)
	end
	P.trace[#P.trace + 1] = ("%.2f %s"):format(ns.Number(GetTime(), 0) % 1000, text)
end

local function WindowState(window)
	if not window then
		return "-"
	end
	local name = window:GetName()
	return ("%s:%s/%.3f/%.1f"):format(type(name) == "string" and name or "?", window:IsShown() and L.TRACE_ON or L.TRACE_OFF, ns.Number(window:GetScale(), 0), ns.Number(window:GetAlpha(), 0))
end

local function Readable(value)
	if value == nil or ns.Secret(value) then
		return nil
	end
	return value
end

local function Palette()
	return PALETTES[Dialog.db.style] or PALETTES.PLAYER
end

---------------------------------------------------------------------------
-- The text of a conversation step (name, words, objectives, rewards) scrolls when it is taller than CONTENT_MAX;
-- the buttons stay below. Slow text appears word by word: the string only ever holds the words already said
-- (a whole word wraps the same as in the whole text), the whole text is never shown first.
---------------------------------------------------------------------------
local CONTENT_MAX = 220
-- When a talk begins the NPC's plate grows into its size for about a quarter second (scale 0.5 to 0.95) and the
-- bubble hanging on it moved with it: the bubble stays invisible until the plate's scale has been still for
-- OPEN_QUIET seconds, at least OPEN_DELAY and at most OPEN_MAX seconds.
local OPEN_DELAY = 0.15
local OPEN_QUIET = 0.05
local OPEN_MAX = 0.5
local OPEN_STEP = 0.002 -- smaller changes of the scale per picture do not count as moving
local SCROLL_KINDS = { GOSSIP_SHOW = true, QUEST_GREETING = true, QUEST_DETAIL = true, QUEST_PROGRESS = true,
	QUEST_COMPLETE = true }
local function ScreenDialog(view)
	return P.cinematicActive and SCROLL_KINDS[view.kind] or false
end
local REVEAL_SPEEDS = { NORMAL = 70, SLOW = 28 } -- letters per second
local reveal = { active = false }

-- Visible height of the text of a step: all of it up to CONTENT_MAX.
function Dialog.ContentHeight(full)
	return math.ceil(math.min(full, CONTENT_MAX))
end

-- How much of the text is said after `position` letters: up to the last whole word.
function Dialog.RevealCut(text, position)
	if position >= #text then
		return #text
	end
	local cut = 0
	for index in text:gmatch("()%s") do
		if index > position + 1 then
			break
		end
		cut = index - 1
	end
	return cut
end

-- Scrolls the text of the step: by the mouse wheel (delta) or to an offset (follows the slow text).
function Dialog.ScrollContent(delta, to)
	local scroll = P.bubble and P.bubble.Scroll
	if not scroll or not scroll:IsShown() then
		return
	end
	local range = math.max(0, (scroll.full or 0) - (scroll.visible or 0))
	-- A list in columns (merchant) moves by whole rows and always stops on a row.
	local step = scroll.step
	local offset = to or ns.Number(scroll:GetVerticalScroll(), 0) - (delta or 0) * (step or 28)
	if step then
		offset = math.floor(offset / step + 0.5) * step
	end
	offset = math.max(0, math.min(range, offset))
	scroll:SetVerticalScroll(offset)
	if P.current and SCROLL_KINDS[P.current.view.kind] then
		P.current.scrollOffset = offset
	end
	-- The list shows a thin bar at its right edge instead of the arrow (the arrow covered the last price).
	scroll.More:SetShown(not step and offset < range - 1)
	scroll.Track:SetShown(step and range > 0 or false)
	scroll.Thumb:SetShown(step and range > 0 or false)
	if step and range > 0 then
		local top, height = Dialog.ScrollThumb(offset, scroll.full, scroll.visible)
		scroll.Track:SetHeight(scroll.visible)
		scroll.Thumb:SetHeight(height)
		scroll.Thumb:SetPoint("TOP", scroll.Track, "TOP", 0, -top)
	end
end

-- A list in columns (merchant): the visible part shows whole rows only (step: height of a row and its gap).
function Dialog.ListVisible(full, step)
	if full <= CONTENT_MAX then
		return math.ceil(full)
	end
	return math.max(1, math.floor((CONTENT_MAX + ROW_GAP) / step)) * step - ROW_GAP
end

-- The thin bar beside a scrolled list: where its thumb starts below the top and how tall it is.
function Dialog.ScrollThumb(offset, full, visible)
	local range = full - visible
	if range <= 0 then
		return 0, visible
	end
	local height = math.max(8, visible * visible / full)
	return (visible - height) * math.max(0, math.min(1, offset / range)), height
end

-- Where a scrolled list stands: where it was, moved just enough to show the row lit with the keys (top, height).
function Dialog.ListOffset(offset, top, height, visible)
	if top and height and visible then
		if top < offset then
			return top
		elseif top + height > offset + visible then
			return top + height - visible
		end
	end
	return offset
end

local function FinishReveal()
	if not reveal.active then
		return
	end
	Trace(L.DIALOG_TRACE_READING_END)
	reveal.active = false
	if reveal.fs then
		reveal.fs:SetText(reveal.text)
	end
	if P.bubble then
		ns.SetUpdate(P.bubble, "Dialog: text reveal", nil)
	end
end

local function RevealStep(_, elapsed)
	local speed = REVEAL_SPEEDS[Dialog.db.textSpeed]
	local fs = reveal.fs
	if not speed or not fs or not fs:IsShown() then
		FinishReveal()
		return
	end
	reveal.position = reveal.position + elapsed * speed
	local cut = Dialog.RevealCut(reveal.text, reveal.position)
	if cut ~= reveal.cut then
		reveal.cut = cut
		fs:SetText(reveal.text:sub(1, cut))
		-- The view follows the words being said.
		local scroll = P.bubble.Scroll
		Dialog.ScrollContent(nil, reveal.top + ns.Number(fs:GetStringHeight(), 0) - (scroll.visible or 0))
	end
	if cut >= #reveal.text then
		FinishReveal()
	end
end

-- The words of a step, slowly once per step. The same step drawn again (the game often sends its event twice,
-- each builds a new view) goes on where it was, or stays whole once said. top: where the words start.
local function StartReveal(view, fs, text, top)
	local key = (view.kind or "?") .. "\0" .. text
	if reveal.active and reveal.key == key then
		reveal.fs, reveal.top = fs, top
		fs:SetText(text:sub(1, reveal.cut or 0))
		Trace(L.DIALOG_TRACE_READING_RESUME)
		return
	end
	FinishReveal()
	if reveal.key == key or not REVEAL_SPEEDS[Dialog.db.textSpeed] or text == "" then
		return
	end
	reveal.active, reveal.key, reveal.fs, reveal.top, reveal.text, reveal.position, reveal.cut =
		true, key, fs, top, text, 0, 0
	fs:SetText("")
	Trace(L.DIALOG_TRACE_READING_START, #text)
	ns.SetUpdate(P.bubble, "Dialog: text reveal", RevealStep)
end

local TOOLTIP_GAP = 4
local TOOLTIP_PAD = 8

local function SafeNumber(fn, object)
	if not fn then return nil end
	local ok, value = pcall(fn, object)
	if not ok then return nil end
	return ns.Number(value)
end

local function PlaceTooltip(owner, tooltip)
	local uiScale = SafeNumber(UIParent and UIParent.GetEffectiveScale, UIParent) or 1
	if uiScale <= 0 then uiScale = 1 end
	local screenW = SafeNumber(UIParent and UIParent.GetWidth, UIParent)
	local screenH = SafeNumber(UIParent and UIParent.GetHeight, UIParent)
	local tipScale = SafeNumber(tooltip.GetEffectiveScale, tooltip) or uiScale
	if tipScale <= 0 then tipScale = uiScale end
	local tipRatio = tipScale / uiScale
	local tipW = (SafeNumber(tooltip.GetWidth, tooltip) or 0) * tipRatio
	local tipH = (SafeNumber(tooltip.GetHeight, tooltip) or 0) * tipRatio

	local left = SafeNumber(owner.GetLeft, owner)
	local right = SafeNumber(owner.GetRight, owner)
	local top = SafeNumber(owner.GetTop, owner)
	local ownerScale = SafeNumber(owner.GetEffectiveScale, owner) or uiScale
	if left and right and top then
		local ownerRatio = ownerScale / uiScale
		left = left * ownerRatio
		right = right * ownerRatio
		top = top * ownerRatio
	else
		-- Bubble hangs on a restricted nameplate: fall back to the cursor that triggered OnEnter.
		local ok, cx, cy = pcall(GetCursorPosition)
		if ok then
			cx, cy = ns.Number(cx), ns.Number(cy)
			if cx and cy then
				left = cx / uiScale
				right = left
				top = cy / uiScale
			end
		end
	end

	local toLeft = false
	if screenW and screenW > 0 and right and left and tipW > 0 then
		if right + TOOLTIP_GAP + tipW > screenW - TOOLTIP_PAD and left - TOOLTIP_GAP - tipW >= TOOLTIP_PAD then
			toLeft = true
		end
	end

	local yOff = 0
	if screenH and screenH > 0 and top and tipH > 0 then
		local clampedTop = top
		if clampedTop - tipH < TOOLTIP_PAD then
			clampedTop = TOOLTIP_PAD + tipH
		end
		if clampedTop > screenH - TOOLTIP_PAD then
			clampedTop = screenH - TOOLTIP_PAD
		end
		yOff = (clampedTop - top) / tipRatio
	end

	tooltip:ClearAllPoints()
	if toLeft then
		tooltip:SetPoint("TOPRIGHT", owner, "TOPLEFT", -TOOLTIP_GAP, yOff)
	else
		tooltip:SetPoint("TOPLEFT", owner, "TOPRIGHT", TOOLTIP_GAP, yOff)
	end
end

-- Bubble tooltips grow downward beside their row and shift into the screen (ANCHOR_RIGHT grows upward and
-- clips past the top edge when anchored to a nameplate-attached bubble).
function Dialog.ShowTooltip(owner, fill)
	if not owner or not GameTooltip then return end
	GameTooltip:SetOwner(owner, "ANCHOR_NONE")
	if GameTooltip.SetClampedToScreen then
		pcall(GameTooltip.SetClampedToScreen, GameTooltip, true)
	end
	GameTooltip:ClearAllPoints()
	if fill then
		fill(GameTooltip)
	end
	GameTooltip:Show()
	PlaceTooltip(owner, GameTooltip)
end

-- For the Dialog*.lua files loaded after this one.
P.BLOCK_GAP = BLOCK_GAP
P.BOOK_RIM = BOOK_RIM
P.BOOK_SIZE = BOOK_SIZE
P.Cinematic = Cinematic
P.FinishReveal = FinishReveal
P.INSET = INSET
P.ITEM_SIZE = ITEM_SIZE
P.NUM_WIDTH = NUM_WIDTH
P.OPEN_DELAY = OPEN_DELAY
P.OPEN_MAX = OPEN_MAX
P.OPEN_QUIET = OPEN_QUIET
P.OPEN_STEP = OPEN_STEP
P.PORTRAIT_GAP = PORTRAIT_GAP
P.PORTRAIT_RIM = PORTRAIT_RIM
P.PORTRAIT_SIZE = PORTRAIT_SIZE
P.Palette = Palette
P.Portrait = Portrait
P.ROW_GAP = ROW_GAP
P.Readable = Readable
P.SCROLL_KINDS = SCROLL_KINDS
P.ScreenDialog = ScreenDialog
P.StartReveal = StartReveal
P.Trace = Trace
P.WIDTH = WIDTH
P.WindowState = WindowState
P.collapsed = collapsed
P.history = history
P.reveal = reveal
