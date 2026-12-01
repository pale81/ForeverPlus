-- Dialog: a talk as in a film (option "profile", once a head in a portrait). The interface fades out, black bars
-- close in at the top and the bottom of the screen with a dark vignette, the conversation camera moves close over
-- the shoulder to the NPC, the reader speaks the words (voice only, as with the free-standing choices) and above
-- the lower bar stands only a plain list of words on a soft shadow: the NPC's name in the fantasy font over a thin
-- golden line, the options and the buttons of the step, the chosen one bright. No portrait: the NPC in the world
-- is the speaker (a model in a frame looked cheap).
local _, ns = ...
local Dialog = ns:GetModule("Dialog")
local P = ns.DialogPrivate
local Film = {}
P.Film = Film

local BAR_SHARE = 0.1 -- each bar covers this share of the screen height
local BAR_TIME = 0.5  -- seconds the bars take to close in
local LIST_GAP = 28   -- room between the lower bar and the list above it
local MEDIA = [[Interface\AddOns\ForeverPlus\Media\Bubble\]]
local DIVIDER_WIDTH = 260 -- the golden line under the name
local GOLD = { 1, 0.82, 0 }
local ROW_STEP, ROW_TIME = 0.07, 0.3 -- the rows come in one after another: delay between them, time for each

-- The sound as the bars close in: some of the game's own (key, text, sound kit name).
Film.SOUNDS = {
	{ "questlog", "DIALOG_FILM_SOUND_QUESTLOG", "IG_QUEST_LOG_OPEN" },
	{ "landing", "DIALOG_FILM_SOUND_LANDING", "UI_EXPANSION_LANDING_PAGE_OPEN" },
	{ "scrapping", "DIALOG_FILM_SOUND_SCRAPPING", "UI_80_SCRAPPING_WINDOW_OPEN" },
	{ "table", "DIALOG_FILM_SOUND_TABLE", "UI_80_ISLANDS_TABLE_OPEN" },
}

function Film.SoundValues()
	local values = {}
	for _, sound in ipairs(Film.SOUNDS) do
		values[#values + 1] = { sound[1], ns.L[sound[2]] }
	end
	return values
end

-- Plays the chosen sound; false when there is none by that key or the game lacks it.
function Film.PlaySound(choice)
	for _, sound in ipairs(Film.SOUNDS) do
		local kit = sound[1] == choice and SOUNDKIT and SOUNDKIT[sound[3]]
		if kit then
			PlaySound(kit, "SFX")
			return true
		end
	end
	return false
end

-- How visible the `index`-th row is `elapsed` seconds after its step appeared.
function Film.RowAlpha(index, elapsed)
	return math.max(0, math.min(1, (elapsed - (index - 1) * ROW_STEP) / ROW_TIME))
end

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

-- The items of a block as rows of words, no frames: the icon in the line (its painted border cut off: 5 to 59 of
-- 64 texels, as the action buttons crop it), the name in its quality colour, the count after it, a green arrow for an upgrade (`upgrade(link)`: true for one). A reward to choose is a row that
-- chooses it (`choose(choice)`), the chosen one ticked.
function Film.ItemRows(items, choosing, selected, choose, upgrade)
	local rows = {}
	for _, info in ipairs(items) do
		local name = type(info.name) == "string" and info.name ~= "" and info.name
			or type(info.link) == "string" and info.link:match("%[(.-)%]") or "?"
		local hex = info.quality and C_Item.GetItemQualityColor and select(4, C_Item.GetItemQualityColor(info.quality))
		local text = type(hex) == "string" and ("|c%s%s|r"):format(hex, name) or name
		if (info.count or 1) > 1 then
			text = ("%s \195\151%d"):format(text, info.count)
		end
		if upgrade and upgrade(info.link) == true then
			text = text .. " |A:bags-greenarrow:14:14|a"
		end
		if info.icon then
			text = ("|T%s:16:16:0:0:64:64:5:59:5:59|t %s"):format(tostring(info.icon), text)
		end
		local choice = info.choice
		rows[#rows + 1] = {
			text = text, tooltip = info.tooltip, link = info.link,
			picked = choosing and choice ~= nil and selected == choice or nil,
			action = choosing and choice and function() choose(choice) end or nil,
		}
	end
	return rows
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
	-- Darker towards the edges and corners: the eye goes to the middle, to the NPC.
	bars.Vignette = bars:CreateTexture(nil, "BACKGROUND", nil, -1)
	bars.Vignette:SetTexture(MEDIA .. "vignette")
	bars.Vignette:SetAllPoints(UIParent)
	bars:Hide()
	return bars
end

local function SetBars(bars, height)
	-- A texture of height 0 draws at its natural size: a closed bar is hidden instead.
	bars.Top:SetShown(height > 0)
	bars.Bottom:SetShown(height > 0)
	bars.Top:SetHeight(math.max(height, 1))
	bars.Bottom:SetHeight(math.max(height, 1))
	bars.Vignette:SetAlpha(bars.full and bars.full > 0 and height / bars.full or 0)
end

-- The thin golden line under the name: fading out to both sides. `name`: the name's text, nil: no line.
function Film.PlaceDivider(frame, name)
	local divider = frame.FilmDivider
	if not name then
		if divider then divider:Hide() end
		return
	end
	if not divider then
		divider = CreateFrame("Frame", nil, frame)
		divider:SetSize(DIVIDER_WIDTH, 1)
		for index, side in ipairs({ "LEFT", "RIGHT" }) do
			local half = divider:CreateTexture(nil, "ARTWORK")
			half:SetTexture([[Interface\Buttons\WHITE8x8]])
			half:SetPoint(side)
			half:SetSize(DIVIDER_WIDTH / 2, 1)
			local clear, gold = CreateColor(GOLD[1], GOLD[2], GOLD[3], 0), CreateColor(GOLD[1], GOLD[2], GOLD[3], 0.8)
			half:SetGradient("HORIZONTAL", index == 1 and clear or gold, index == 1 and gold or clear)
		end
		frame.FilmDivider = divider
	end
	divider:SetParent(name:GetParent())
	divider:ClearAllPoints()
	divider:SetPoint("TOP", name, "BOTTOM", 0, -3)
	divider:Show()
end

-- The interface fades out for the film (UIParent see-through, as for the moments' pictures), the list and the
-- tooltips stay. The minimap is hidden: the game draws its arrow and dots past any alpha. Not while Wanderlust
-- hides the interface (it shows the bubble itself) or could start to (it does not know the bubble): the two would
-- put each other's alpha back. In combat it comes back at once.
local hidden -- { alpha = before, kept = { [frame] = ignored the parent's alpha before }, minimap = hidden by us }
local combatWatch

local function ShowMinimap()
	if Minimap and not (Minimap.IsForbidden and Minimap:IsForbidden()) then
		Minimap:Show()
	end
end

function Film.ShowUI()
	if not hidden then
		return
	end
	UIParent:SetAlpha(hidden.alpha)
	for kept, ignore in pairs(hidden.kept) do
		kept:SetIgnoreParentAlpha(ignore)
	end
	if hidden.minimap then
		if Minimap.IsProtected and Minimap:IsProtected() and InCombatLockdown() then
			ns.RunOutOfCombat(ShowMinimap)
		else
			ShowMinimap()
		end
	end
	hidden = nil
end

local function WanderlustHides()
	local wanderlust = ns:GetModule("Wanderlust")
	if not (wanderlust and wanderlust.db and wanderlust.db.enabled) then
		return false
	end
	return not wanderlust.db.showBubbles or (wanderlust.IsHidingUI and wanderlust.IsHidingUI()) or false
end

function Film.HideUI(frame)
	if hidden or InCombatLockdown() or WanderlustHides() then
		return
	end
	hidden = { alpha = UIParent:GetAlpha(), kept = {} }
	for _, kept in pairs({ frame, GameTooltip, ShoppingTooltip1, ShoppingTooltip2 }) do -- pairs: a missing one is nil
		if kept.SetIgnoreParentAlpha then
			hidden.kept[kept] = kept:IsIgnoringParentAlpha()
			kept:SetIgnoreParentAlpha(true)
		end
	end
	UIParent:SetAlpha(0)
	if Minimap and not (Minimap.IsForbidden and Minimap:IsForbidden()) and Minimap:IsShown() then
		hidden.minimap = true
		Minimap:Hide()
	end
	if not combatWatch then
		combatWatch = CreateFrame("Frame")
		combatWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
		combatWatch:SetScript("OnEvent", ns.Measured("Dialog: film in combat", Film.ShowUI))
	end
end

-- The rows of a new step come in one after another, from the top. The same step drawn again (a key moved the
-- light, the game sent its event twice) stays as it is.
local function RevealRows(frame, view)
	local rows, key = {}, { view.kind or "?" }
	for _, row in ipairs(frame.pools.row or {}) do
		if row:IsShown() then
			rows[#rows + 1] = row
			key[#key + 1] = tostring(row.action ~= nil) .. tostring(row.Text:GetText())
		end
	end
	key = table.concat(key, "\0")
	if frame.filmRowsKey == key then
		return
	end
	frame.filmRowsKey = key
	local driver = frame.FilmRows or CreateFrame("Frame", nil, frame)
	frame.FilmRows = driver
	local elapsed = 0
	local function Step(_, delta)
		elapsed = elapsed + delta
		for index, row in ipairs(rows) do
			row:SetAlpha(Film.RowAlpha(index, elapsed))
		end
		if Film.RowAlpha(#rows, elapsed) >= 1 then
			ns.SetUpdate(driver, "Dialog: film rows", nil)
		end
	end
	Step(nil, 0)
	ns.SetUpdate(driver, "Dialog: film rows", Step)
end

function Film.Stop(frame)
	Film.ShowUI()
	if frame then
		frame.filmRowsKey = nil
	end
	Film.PlaceDivider(frame or {}, nil)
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
	Film.HideUI(frame)
	if not (ns.db and ns.db.fadeIn == false) then
		RevealRows(frame, view)
	end
	local full = Film.BarHeight(UIParent:GetHeight())
	if bars:IsShown() and bars.full == full then
		return -- the next step of the same talk: the bars stay
	end
	bars.full = full
	bars:Show()
	if Dialog.db.filmSound then
		Film.PlaySound(Dialog.db.filmSoundChoice)
	end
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
