-- Dialog: a talk as in a film (option "profile", once a head in a portrait). Black bars close in at the top and
-- the bottom of the screen, the conversation camera moves close over the shoulder to the NPC, the reader speaks
-- the words (voice only, as with the free-standing choices) and above the lower bar stands only a plain list of
-- words: the NPC's name, the options and the buttons of the step, the chosen one bright. No portrait: the NPC in
-- the world is the speaker (a model in a frame looked cheap).
local _, ns = ...
local Dialog = ns:GetModule("Dialog")
local P = ns.DialogPrivate
local Film = {}
P.Film = Film

local BAR_SHARE = 0.1 -- each bar covers this share of the screen height
local BAR_TIME = 0.5  -- seconds the bars take to close in
local LIST_GAP = 28   -- room between the lower bar and the list above it

-- Whether a step is shown as a film: option on and the screen layout (a conversation, the reader in voice only).
function Film.Active(view)
	return Dialog.db.profile and view ~= nil and P.ScreenDialog(view) and true or false
end

-- The kind of the step shown as a film, for the camera; nil when none is.
function Dialog.FilmKind()
	local current = P.current
	if current and P.bubble and Film.Active(current.view) then
		return current.view.kind
	end
end

function Film.BarHeight(screenHeight)
	return math.floor(ns.Number(screenHeight, 0) * BAR_SHARE + 0.5)
end

-- Where the list stands: its lower edge above the lower bar.
function Film.ListBottom(screenHeight)
	return Film.BarHeight(screenHeight) + LIST_GAP
end

-- How far the bars have closed in `elapsed` seconds after they began: slow start, slow end.
function Film.BarStep(full, elapsed)
	local t = math.max(0, math.min(1, elapsed / BAR_TIME))
	return full * t * t * (3 - 2 * t)
end

-- The left edge of the first item of each line when `count` items of `size` points (`gap` between them) stand
-- centred in `width`; also how many fit into a line.
function Film.ItemLineStarts(count, size, gap, width)
	local perLine = math.max(1, math.floor((width + gap) / (size + gap)))
	local starts, left = {}, count
	while left > 0 do
		local inLine = math.min(perLine, left)
		starts[#starts + 1] = math.floor((width - (inLine * (size + gap) - gap)) / 2)
		left = left - inLine
	end
	return starts, perLine
end

-- The buttons of a step (accept, goodbye, back) as rows of the list; a button that cannot be used stays dim.
function Film.ButtonRows(buttons)
	local rows = {}
	for _, info in ipairs(buttons) do
		local usable = info.enabled ~= false
		rows[#rows + 1] = { text = info.text, action = usable and info.action or nil, dim = not usable,
			tooltip = info.tooltip }
	end
	return rows
end

local function Create(parent)
	local bars = CreateFrame("Frame", nil, parent)
	-- Behind everything else of the interface (the list, the subtitles, any frame still shown); set before the
	-- bars are made, so they take it on.
	bars:SetFrameStrata("BACKGROUND")
	bars:SetAllPoints(UIParent)
	bars:EnableMouse(false)
	bars.Top = bars:CreateTexture(nil, "BACKGROUND")
	bars.Top:SetColorTexture(0, 0, 0, 1)
	bars.Top:SetPoint("TOPLEFT", UIParent, "TOPLEFT")
	bars.Top:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT")
	bars.Bottom = bars:CreateTexture(nil, "BACKGROUND")
	bars.Bottom:SetColorTexture(0, 0, 0, 1)
	bars.Bottom:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT")
	bars.Bottom:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT")
	bars:Hide()
	return bars
end

local function SetBars(bars, height)
	-- A texture of height 0 draws at its natural size: a closed bar is hidden instead.
	bars.Top:SetShown(height > 0)
	bars.Bottom:SetShown(height > 0)
	bars.Top:SetHeight(math.max(height, 1))
	bars.Bottom:SetHeight(math.max(height, 1))
end

function Film.Stop(frame)
	if frame and frame.FilmShade then
		frame.FilmShade:Hide()
	end
	local bars = frame and frame.FilmBars
	if not bars then
		return
	end
	ns.SetUpdate(bars, "Dialog: film bars", nil)
	bars.full = false
	bars:Hide()
end

-- Shows the bars for the step on `frame` (closing in when they were not there yet), or takes them away.
function Film.Update(frame, view)
	if not Film.Active(view) then
		Film.Stop(frame)
		return
	end
	-- The list stands on a soft shadow that fades out around it: readable over a bright world, no box.
	frame.FilmShade = frame.FilmShade or P.Cinematic.CreateShade(frame, frame, 110, 36)
	frame.FilmShade:Show()
	local bars = frame.FilmBars or Create(frame)
	frame.FilmBars = bars
	local full = Film.BarHeight(UIParent:GetHeight())
	if bars:IsShown() and bars.full == full then
		return -- the next step of the same talk: the bars stay
	end
	bars.full = full
	bars:Show()
	if ns.db and ns.db.fadeIn == false then
		SetBars(bars, full)
		return
	end
	SetBars(bars, 0)
	local elapsed = 0
	ns.SetUpdate(bars, "Dialog: film bars", function(_, delta)
		elapsed = elapsed + delta
		SetBars(bars, Film.BarStep(full, elapsed))
		if elapsed >= BAR_TIME then
			ns.SetUpdate(bars, "Dialog: film bars", nil)
		end
	end)
end
