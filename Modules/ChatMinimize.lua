-- Chat that makes room by itself, two independent steps, each with its own waiting time (inspired by the chat
-- addon Glass): the chat can fade out smoothly when nothing was written for a while, and it can fold smoothly down
-- to the last message without resizing the Blizzard ChatFrame itself. Clipping happens on FontStringContainer so
-- position, size, scrollback layout and full-area mouseover hitbox stay intact while tabs, background and buttons
-- fade away and a subtle horizontal gradient pill frames the visible last message.
local _, ns = ...
local L = ns.L

local Minimize = ns:NewModule("ChatMinimize", {
	title = L.CHATMIN_TITLE,
	order = 5.96,
	defaults = {
		enabled = false, -- fold down to the last message
		delay = 20,      -- seconds before it folds
		fade = false,    -- fade out completely
		fadeDelay = 10,  -- seconds before it fades
	},
})

local FADE_OUT, FADE_IN = 0.6, 0.25    -- seconds (smooth like Glass)
local FOLD_TIME, OPEN_TIME = 0.55, 0.25 -- seconds
local SLIDE_TIME = 0.30                -- seconds for smooth height transition on new message
local PULSE_TIME = 0.25                -- seconds for soft fade-in of a new message while folded
local CHECK = 0.25                     -- seconds between idle / hover checks

local MAX_LINES = 4
local MARGIN = 6       -- fallback measurement margin
local PILL_PAD_X = 8   -- horizontal padding for the folded message backdrop
local PILL_PAD_Y = 3   -- vertical padding above/below the folded last message
local PILL_LEFT = 12   -- left horizontal gradient ramp
local PILL_RIGHT = 72  -- right horizontal gradient fade-out
local PILL_ALPHA = 0.55

local CHROME_TEXTURES = {
	"Background",
	"TopLeftTexture", "BottomLeftTexture", "TopRightTexture", "BottomRightTexture",
	"LeftTexture", "RightTexture", "TopTexture", "BottomTexture",
}

local driver, ticker
local fade, fadeTarget = 0, 0 -- 0: shown, 1: faded away
local fold, foldTarget = 0, 0 -- 0: full chat, 1: last message only
local lastMouse, lastMessage = 0, 0

local heights = {}      -- chat window -> full height recorded when folding starts
local foldHeights = {}  -- chat window -> target folded height (last message)
local shown = {}        -- chat window -> current clipped height
local slideFrom = {}    -- chat window -> height at start of a new-message height slide
local slideElapsed = {} -- chat window -> elapsed seconds in new-message height slide
local pulse = {}        -- chat window -> elapsed seconds in new-message alpha pulse (nil = idle)
local chromeAlpha = {}  -- chrome region -> alpha saved before folding
local pills = {}        -- chat window -> subtle Glass-style horizontal gradient textures (BACKGROUND -8)

local function WindowCount()
	return ns.Number(NUM_CHAT_WINDOWS, 10)
end

local function Windows(onlyShown)
	local list = {}
	for index = 1, WindowCount() do
		local frame = _G["ChatFrame" .. index]
		if frame and frame ~= COMBATLOG and (not onlyShown or frame:IsShown()) then
			list[#list + 1] = frame
		end
	end
	return list
end

local function Ease(t) -- OutCubic, matching Glass
	local inv = 1 - t
	return 1 - inv * inv * inv
end

-- Height of one line (font plus spacing), used as safe lower bound and fallback.
local function LineHeight(frame)
	local _, size = frame:GetFont()
	local spacing = frame.GetSpacing and ns.Number(frame:GetSpacing(), 0) or 0
	return math.ceil(ns.Number(size, 14) + spacing)
end

local meter, meterFile, meterSize, meterFlags, meterSpacing, meterWidth, meterIndent
local tsFormatCache, tsTimeCache, tsSampleCache

-- Timestamp the window puts in front of a line (nil when it shows none).
local function TimestampSample()
	local format = ChatFrameUtil and ChatFrameUtil.GetTimestampFormat and ChatFrameUtil.GetTimestampFormat()
	if not format or not TimeUtil or not TimeUtil.BetterDate then
		return nil
	end
	local nowSec = time()
	if format == tsFormatCache and nowSec == tsTimeCache then
		return tsSampleCache
	end
	local sample = TimeUtil.BetterDate(format, nowSec)
	tsFormatCache, tsTimeCache = format, nowSec
	if type(sample) ~= "string" or sample == "" then
		tsSampleCache = nil
		return nil
	end
	tsSampleCache = (sample:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
	return tsSampleCache
end

-- Fallback measurement when the live rendered FontString height is unavailable or secret.
local function LastMessageSize(frame)
	local count = frame.GetNumMessages and ns.Number(frame:GetNumMessages(), 0) or 0
	local text = count > 0 and frame.GetMessageInfo and frame:GetMessageInfo(count)
	if type(text) ~= "string" or ns.Secret(text) then
		return 1, LineHeight(frame)
	end
	local file, size, flags = frame:GetFont()
	if not file then
		return 1, LineHeight(frame)
	end
	size = ns.Number(size, 14)
	flags = flags or ""
	if not meter then
		meter = ns.hider:CreateFontString(nil, "ARTWORK")
		meter:SetWordWrap(true)
		if meter.SetNonSpaceWrap then
			meter:SetNonSpaceWrap(true)
		end
	end
	if file ~= meterFile or size ~= meterSize or flags ~= meterFlags then
		meter:SetFont(file, size, flags)
		meterFile, meterSize, meterFlags = file, size, flags
	end
	if meter.SetSpacing and frame.GetSpacing then
		local spacing = ns.Number(frame:GetSpacing(), 0)
		if spacing ~= meterSpacing then
			meter:SetSpacing(spacing)
			meterSpacing = spacing
		end
	end
	if meter.SetIndentedWordWrap and frame.GetIndentedWordWrap then
		local indent = not not frame:GetIndentedWordWrap()
		if indent ~= meterIndent then
			meter:SetIndentedWordWrap(indent)
			meterIndent = indent
		end
	end
	local width = math.max(50, ns.Number(frame:GetWidth(), 300) - MARGIN)
	if width ~= meterWidth then
		meter:SetWidth(width)
		meterWidth = width
	end
	meter:SetText((TimestampSample() or "") .. text)
	local height = ns.Number(meter:GetStringHeight(), 0)
	local lines = math.max(1, math.floor(height / math.max(1, size) + 0.5))
	if lines > MAX_LINES then
		height = height / lines * MAX_LINES
		lines = MAX_LINES
	end
	return lines, math.max(height, LineHeight(frame))
end

-- Prefer the actual rendered height of Blizzard's bottom-most visible line (exact with icons, links and indents);
-- fall back to off-chain measurement when secret or not yet laid out.
local function FoldHeight(frame)
	local lineH = LineHeight(frame)
	local maxH = lineH * MAX_LINES
	local visible = frame.visibleLines
	local bottom = visible and visible[1]
	if bottom and bottom.IsShown and bottom:IsShown() and bottom.GetHeight then
		local h = bottom:GetHeight()
		if type(h) == "number" and not ns.Secret(h) and h > 0 then
			return math.ceil(math.min(maxH, math.max(lineH, h)))
		end
	end
	local _, height = LastMessageSize(frame)
	return math.ceil(math.min(maxH, math.max(lineH, height)))
end

local function IsTopInsert(frame)
	return frame.GetInsertMode and frame:GetInsertMode() == "TOP"
end

-- Collect Blizzard chrome regions around a chat window that should fade out when folded (like Glass).
local function ChromeRegions(frame)
	local list = {}
	local name = frame.GetName and frame:GetName()
	if name then
		local textures = _G.CHAT_FRAME_TEXTURES or CHROME_TEXTURES
		for _, suffix in ipairs(textures) do
			local tex = _G[name .. suffix]
			if tex then
				list[#list + 1] = tex
			end
		end
		local bf = _G[name .. "ButtonFrame"]
		if bf then
			list[#list + 1] = bf
		end
	end
	if frame.Background then
		list[#list + 1] = frame.Background
	end
	if frame.ScrollBar then
		list[#list + 1] = frame.ScrollBar
	end
	if frame.ScrollToBottomButton then
		list[#list + 1] = frame.ScrollToBottomButton
	end
	if frame.ResizeButton then
		list[#list + 1] = frame.ResizeButton
	end
	return list
end

local function SaveChrome(frame)
	for _, region in ipairs(ChromeRegions(frame)) do
		if chromeAlpha[region] == nil and region.GetAlpha then
			chromeAlpha[region] = ns.Number(region:GetAlpha(), 1)
		end
	end
end

local function ApplyChrome(foldEased)
	local keep = 1 - foldEased
	for region, orig in pairs(chromeAlpha) do
		if region.SetAlpha then
			region:SetAlpha(orig * keep)
		end
	end
end

local function RestoreChrome()
	for region, orig in pairs(chromeAlpha) do
		if region.SetAlpha then
			region:SetAlpha(orig)
		end
	end
	wipe(chromeAlpha)
end

-- Subtle Glass-style horizontal gradient strip drawn directly on the chat frame's BACKGROUND sublevel -8,
-- so it is guaranteed to stay behind FontStringContainer and can never cover message text or steal clicks.
local function EnsurePill(frame)
	local pill = pills[frame]
	if pill then
		return pill
	end
	local left = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
	local center = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
	local right = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
	local CreateColor = _G.CreateColor
	if left.SetGradient and CreateColor then
		left:SetColorTexture(1, 1, 1, 1)
		right:SetColorTexture(1, 1, 1, 1)
		left:SetGradient("HORIZONTAL", CreateColor(0.06, 0.06, 0.06, 0), CreateColor(0.06, 0.06, 0.06, PILL_ALPHA))
		right:SetGradient("HORIZONTAL", CreateColor(0.06, 0.06, 0.06, PILL_ALPHA), CreateColor(0.06, 0.06, 0.06, 0))
	else
		left:SetColorTexture(0.06, 0.06, 0.06, PILL_ALPHA * 0.5)
		right:SetColorTexture(0.06, 0.06, 0.06, PILL_ALPHA * 0.5)
	end
	center:SetColorTexture(0.06, 0.06, 0.06, PILL_ALPHA)
	left:Hide()
	center:Hide()
	right:Hide()
	pill = { left = left, center = center, right = right, shown = false }
	pills[frame] = pill
	return pill
end

local function HidePill(pill)
	if not pill then
		return
	end
	pill.left:Hide()
	pill.center:Hide()
	pill.right:Hide()
	pill.shown = false
end

local function HasVisibleMessage(frame)
	local visible = frame.visibleLines
	local bottom = visible and visible[1]
	if bottom and bottom.IsShown and bottom:IsShown() then
		return true
	end
	return frame.GetNumMessages and ns.Number(frame:GetNumMessages(), 0) > 0 or false
end

local function UpdatePill(frame, currentHeight, foldEased, fadeEased)
	local alpha = foldEased * (1 - fadeEased)
	local pill = pills[frame]
	if alpha <= 0.01 or not HasVisibleMessage(frame) then
		HidePill(pill)
		return
	end
	pill = EnsurePill(frame)
	local width = math.max(40, ns.Number(frame:GetWidth(), 300) + PILL_PAD_X * 2)
	local leftW = math.min(PILL_LEFT, width * 0.25)
	local rightW = math.min(PILL_RIGHT, width - leftW)
	local h = math.max(1, currentHeight + PILL_PAD_Y * 2)
	pill.left:ClearAllPoints()
	pill.right:ClearAllPoints()
	pill.center:ClearAllPoints()
	if IsTopInsert(frame) then
		pill.left:SetPoint("TOPLEFT", frame, "TOPLEFT", -PILL_PAD_X, PILL_PAD_Y)
		pill.right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", PILL_PAD_X, PILL_PAD_Y)
	else
		pill.left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", -PILL_PAD_X, -PILL_PAD_Y)
		pill.right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", PILL_PAD_X, -PILL_PAD_Y)
	end
	pill.left:SetSize(leftW, h)
	pill.right:SetSize(rightW, h)
	pill.center:SetPoint("TOPLEFT", pill.left, "TOPRIGHT")
	pill.center:SetPoint("BOTTOMRIGHT", pill.right, "BOTTOMLEFT")
	pill.left:SetAlpha(alpha)
	pill.center:SetAlpha(alpha)
	pill.right:SetAlpha(alpha)
	pill.left:Show()
	pill.center:Show()
	pill.right:Show()
	pill.shown = true
end

local function ApplyClip(frame, currentHeight, foldEased)
	local container = frame.FontStringContainer
	if not container then
		return
	end
	if foldEased <= 0 then
		container:ClearAllPoints()
		container:SetAllPoints(frame)
		return
	end
	container:ClearAllPoints()
	if IsTopInsert(frame) then
		container:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
		container:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
	else
		container:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
		container:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
	end
	container:SetHeight(math.max(1, currentHeight))
end

local function RestoreContainer(frame)
	local container = frame.FontStringContainer
	if container then
		container:ClearAllPoints()
		container:SetAllPoints(frame)
		container:SetAlpha(1)
	end
	HidePill(pills[frame])
end

local function ApplyAlpha()
	local foldEased = Ease(fold)
	local fadeEased = Ease(fade)
	local wanderlust = ns:GetModule("Wanderlust")
	if wanderlust and ((wanderlust.IsChatSoftHidden and wanderlust.IsChatSoftHidden())
		or (wanderlust.IsSoftHidden and wanderlust.IsSoftHidden() and not wanderlust.db.showChat)) then
		return foldEased, fadeEased
	end
	local alpha = 1 - fadeEased
	local hidden = fade >= 1
	for _, frame in ipairs(Windows()) do
		frame:SetAlpha(alpha)
		if frame.SetMouseClickEnabled then
			frame:SetMouseClickEnabled(not hidden)
		end
	end
	if GeneralDockManager then
		local dockAlpha = alpha * (1 - foldEased)
		GeneralDockManager:SetAlpha(dockAlpha)
		if GeneralDockManager.SetMouseClickEnabled then
			GeneralDockManager:SetMouseClickEnabled(not hidden)
		end
	end
	ApplyChrome(foldEased)
	return foldEased, fadeEased
end

-- Smoothly animate clipped heights, Glass-style backdrop pill, and new-message pulse without touching ChatFrame height.
local function MoveHeights(elapsed, foldEased, fadeEased)
	local moving = false
	for frame, full in pairs(heights) do
		local targetFold = math.min(full, foldHeights[frame] or LineHeight(frame))
		local current
		if fold == 1 and foldTarget == 1 and slideElapsed[frame] then
			local t = math.min(1, (slideElapsed[frame] + elapsed) / SLIDE_TIME)
			slideElapsed[frame] = t < 1 and (slideElapsed[frame] + elapsed) or nil
			local startH = slideFrom[frame] or targetFold
			current = startH + (targetFold - startH) * Ease(t)
			if t < 1 then
				moving = true
			else
				slideFrom[frame] = nil
			end
		else
			slideElapsed[frame] = nil
			slideFrom[frame] = nil
			current = full + (targetFold - full) * foldEased
		end
		shown[frame] = current
		ApplyClip(frame, current, foldEased)
		UpdatePill(frame, current, foldEased, fadeEased)
		if pulse[frame] then
			local pt = math.min(1, (pulse[frame] + elapsed) / PULSE_TIME)
			local container = frame.FontStringContainer
			if container then
				container:SetAlpha(0.35 + 0.65 * Ease(pt))
			end
			if pt < 1 then
				pulse[frame] = pulse[frame] + elapsed
				moving = true
			else
				pulse[frame] = nil
				if container then
					container:SetAlpha(1)
				end
			end
		end
	end
	return moving
end

local function Move(value, target, timeUp, timeDown, elapsed)
	local change = elapsed / (target > value and timeUp or timeDown)
	if value < target then
		return math.min(target, value + change)
	end
	return math.max(target, value - change)
end

local function Step(_, elapsed)
	fade = Move(fade, fadeTarget, FADE_OUT, FADE_IN, elapsed)
	fold = Move(fold, foldTarget, FOLD_TIME, OPEN_TIME, elapsed)
	local foldEased, fadeEased = ApplyAlpha()
	local moving = MoveHeights(elapsed, foldEased, fadeEased)
	if fade == fadeTarget and fold == foldTarget and not moving then
		ns.SetUpdate(driver, "ChatMinimize: animation", nil)
		if foldTarget == 0 then
			for frame in pairs(heights) do
				RestoreContainer(frame)
			end
			RestoreChrome()
			wipe(heights)
			wipe(foldHeights)
			wipe(shown)
			wipe(slideFrom)
			wipe(slideElapsed)
			wipe(pulse)
		end
	end
end

local function Animate()
	ns.SetUpdate(driver, "ChatMinimize: animation", Step)
end

local function SetFade(value)
	if fadeTarget ~= value then
		fadeTarget = value
		Animate()
	end
end

local function SetFold(value)
	if foldTarget == value then
		return
	end
	if value == 1 and not next(heights) then
		for _, frame in ipairs(Windows(true)) do
			heights[frame] = ns.Number(frame:GetHeight(), 120)
			foldHeights[frame] = FoldHeight(frame)
			shown[frame] = heights[frame]
			SaveChrome(frame)
		end
		if not next(heights) then
			return
		end
	end
	foldTarget = value
	Animate()
end

local function MouseOverChat()
	if GeneralDockManager and GeneralDockManager:IsMouseOver() then
		return true
	end
	for _, frame in ipairs(Windows(true)) do
		if frame:IsMouseOver() then
			return true
		end
	end
	return false
end

local function ScrolledUp()
	for _, frame in ipairs(Windows(true)) do
		if frame.AtBottom and frame:AtBottom() == false then
			return true
		end
	end
	return false
end

-- The emote list lies over the chat window and takes its size: while it is open the chat is in use.
local function EmoteListOpen()
	local emotes = ns:GetModule("ChatEmotes")
	return emotes and emotes.IsOpen and emotes.IsOpen() or false
end

local function Check()
	local db = Minimize.db
	local now = GetTime()
	-- Typing, hovering anywhere over the chat area, reading scrollback or an open emote list brings everything back.
	local getActive = ChatFrameUtil and ChatFrameUtil.GetActiveWindow or ChatEdit_GetActiveWindow
	if (getActive and getActive()) or MouseOverChat() or ScrolledUp() or EmoteListOpen() then
		lastMouse = now
		SetFade(0)
		SetFold(0)
		return
	end
	local idle = now - math.max(lastMouse, lastMessage)
	if db.fade and fadeTarget == 0 and idle >= db.fadeDelay then
		SetFade(1)
	end
	if db.enabled and foldTarget == 0 and idle >= db.delay then
		SetFold(1)
	end
end

local hooked = {}
local pendingFold = {}

local function HookFrames()
	for _, frame in ipairs(Windows()) do
		if not hooked[frame] and type(frame.AddMessage) == "function" then
			hooked[frame] = true
			hooksecurefunc(frame, "AddMessage", ns.Measured("ChatMinimize: message", function(window)
				lastMessage = GetTime()
				-- A new message reveals a faded chat; a folded chat stays folded, glides smoothly to the new
				-- message's height and softly fades the new line in. Coalesce bursts to one measure per frame.
				if fadeTarget == 1 then
					SetFade(0)
				end
				if foldTarget == 1 and heights[window] and not pendingFold[window] then
					pendingFold[window] = true
					ns.After("ChatMinimize: measure folded height", 0, function()
						pendingFold[window] = nil
						if foldTarget == 1 and heights[window] then
							local nextH = FoldHeight(window)
							slideFrom[window] = shown[window] or foldHeights[window] or nextH
							slideElapsed[window] = 0
							foldHeights[window] = nextH
							pulse[window] = 0
							Animate()
						end
					end)
				end
			end))
		end
	end
end

-- Full visibility and unclipped containers back at once: on logout or when switched off.
local function Restore()
	fade, fadeTarget, fold, foldTarget = 0, 0, 0, 0
	ns.SetUpdate(driver, "ChatMinimize: animation", nil)
	for frame in pairs(heights) do
		RestoreContainer(frame)
	end
	for frame in pairs(pills) do
		RestoreContainer(frame)
	end
	RestoreChrome()
	wipe(heights)
	wipe(foldHeights)
	wipe(shown)
	wipe(slideFrom)
	wipe(slideElapsed)
	wipe(pulse)
	ApplyAlpha()
end

function Minimize:Apply()
	if not ChatFrame1 then
		return
	end
	driver = driver or CreateFrame("Frame")
	HookFrames()
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
	if self.db.enabled or self.db.fade then
		lastMouse, lastMessage = GetTime(), GetTime()
		ticker = ns.NewTicker("ChatMinimize: Check", CHECK, Check)
		self:RegisterEvent("PLAYER_LOGOUT", Restore)
		self:RegisterEvent("PLAYER_LEAVING_WORLD", Restore)
	else
		self:UnregisterEvent("PLAYER_LOGOUT")
		self:UnregisterEvent("PLAYER_LEAVING_WORLD")
		Restore()
		return
	end
	if not self.db.enabled and foldTarget == 1 then
		SetFold(0)
	end
	if not self.db.fade and fadeTarget == 1 then
		SetFade(0)
	end
end

function Minimize:OnLogin()
	self:Apply()
end

function Minimize:OnOptionChanged()
	self:Apply()
end

local function Seconds(value)
	return ("%d s"):format(value)
end

Minimize.options = {
	{ key = "fade", type = "toggle", name = L.CHATMIN_FADE, desc = L.CHATMIN_FADE_DESC, new = true },
	{ key = "fadeDelay", type = "slider", name = L.CHATMIN_FADE_DELAY, parent = "fade", min = 3, max = 120, step = 1, format = Seconds },
	{ key = "enabled", type = "toggle", name = L.CHATMIN_ENABLE, desc = L.CHATMIN_DESC, new = true },
	{ key = "delay", type = "slider", name = L.CHATMIN_DELAY, parent = "enabled", min = 3, max = 300, step = 1, format = Seconds },
}
