-- Chat with hanging indent: a message with a timestamp that wraps puts its next lines under the text,
-- not under the timestamp. Blizzard's built-in indented word wrap is turned off while active so it does
-- not stack on top of our padding; lines without a timestamp wrap flush left when timestamps are on, or
-- with a subtle fallback indent when timestamps are off. Done after the message was added, with the chat
-- window's own TransformMessages; Blizzard's functions stay untouched. The saved chat log keeps the
-- unwrapped text.
local _, ns = ...
local L = ns.L

local Indent = ns:NewModule("ChatIndent", {
	title = L.CHATINDENT_TITLE,
	order = 5.95,
	defaults = {
		enabled = false,
	},
})

local MARGIN = 6          -- pixels kept free at the right edge (measuring is not exact)
local FALLBACK_BLANKS = 2 -- subtle indentation when timestamps are turned off
local MAX_REMEMBERED = 400
local MAX_WIDTHS = 512

local meterHost, meter
local meterFont, meterFile, meterSize, meterFlags, meterMeasure
local widths = {}         -- token -> width for the current font
local widthCount = 0
local spaceWidth = 4
local originals = {}     -- wrapped text -> original text
local remembered = 0
local hooked = {}
local savedIndentedWrap = {}

-- Width of a text in the font of the chat window; replaceable for tests.
function Indent.measure(text)
	meter:SetText(text)
	local width = meter.GetUnboundedStringWidth and meter:GetUnboundedStringWidth() or meter:GetStringWidth()
	return ns.Number(width, 0)
end

local function PrepareMeter(frame)
	if not meter then
		meterHost = CreateFrame("Frame", nil, UIParent)
		meterHost:Hide()
		meter = meterHost:CreateFontString(nil, "ARTWORK")
		if meter.SetIndentedWordWrap then
			meter:SetIndentedWordWrap(false)
		end
	end
	local object = frame.GetFontObject and frame:GetFontObject()
	if object and object ~= meterFont then
		meter:SetFontObject(object)
		if meter.SetIndentedWordWrap then
			meter:SetIndentedWordWrap(false)
		end
		meterFont = object
	end
	local file, size, flags = meter:GetFont()
	if meterMeasure ~= Indent.measure or file ~= meterFile or size ~= meterSize or flags ~= meterFlags then
		meterMeasure = Indent.measure
		meterFile, meterSize, meterFlags = file, size, flags
		wipe(widths)
		widthCount = 0
		spaceWidth = math.max(1, (Indent.measure("a          a") - Indent.measure("aa")) / 10)
	end
end

local function TokenWidth(token)
	local width = widths[token]
	if not width then
		width = Indent.measure(token)
		if widthCount >= MAX_WIDTHS then
			wipe(widths)
			widthCount = 0
		end
		widths[token] = width
		widthCount = widthCount + 1
	end
	return width
end

-- Width of a text including blanks at its end (a measured string may leave those out).
local function PaddedWidth(text)
	return math.max(0, Indent.measure(text .. "a") - TokenWidth("a"))
end

-- Blanks whose measured width matches indent as closely as possible.
local function MakePad(indent)
	local blanks = math.max(1, math.floor(indent / spaceWidth + 0.5))
	local pad = (" "):rep(blanks)
	local padWidth = PaddedWidth(pad)
	while blanks > 1 do
		local narrower = (" "):rep(blanks - 1)
		local narrowerWidth = PaddedWidth(narrower)
		if math.abs(narrowerWidth - indent) < math.abs(padWidth - indent) then
			blanks, pad, padWidth = blanks - 1, narrower, narrowerWidth
		else
			break
		end
	end
	while blanks < 64 do
		local wider = (" "):rep(blanks + 1)
		local widerWidth = PaddedWidth(wider)
		if math.abs(widerWidth - indent) < math.abs(padWidth - indent) then
			blanks, pad, padWidth = blanks + 1, wider, widerWidth
		else
			break
		end
	end
	return pad, padWidth
end

local function StripColor(text)
	return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]+:", ""):gsub("|r", ""))
end

-- Words, split at blanks outside of links; nil for texts that already have line breaks or escapes
-- that cannot be measured.
local function Tokens(text)
	local list, start, state, i, last = {}, 1, 0, 1, #text
	while i <= last do
		local byte = text:byte(i)
		if byte == 124 then -- |
			local code = text:sub(i + 1, i + 1)
			if code == "n" or code == "K" then
				return nil
			elseif code == "H" then
				state = 1
			elseif code == "h" then
				state = state == 1 and 2 or 0
			end
			i = i + 2
		elseif byte == 10 then
			return nil
		elseif byte == 32 and state == 0 then
			list[#list + 1] = text:sub(start, i - 1)
			start = i + 1
			i = i + 1
		else
			i = i + 1
		end
	end
	list[#list + 1] = text:sub(start)
	return list
end

-- The timestamp of the chat window as text (nil when the chat shows none).
local tsFormatCache, tsTimeCache, tsSampleCache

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
	tsSampleCache = StripColor(sample)
	return tsSampleCache
end

-- The timestamp prefix actually present at the start of the message, or nil if the message has none.
local function MessageTimestamp(message, sample)
	local plain = StripColor(message)
	local prefix = plain:sub(1, #sample)
	if #prefix == #sample and (prefix:gsub("%d", "#")) == (sample:gsub("%d", "#")) then
		return prefix
	end
	return nil
end

-- Only subtract the scroll bar when it actually overlaps the chat frame's text width.
-- In Blizzard's FloatingChatFrame the scroll bar is anchored outside (TOPLEFT to frame TOPRIGHT).
local function ScrollBarOverlap(frame)
	local scrollBar = frame.ScrollBar
	if not (scrollBar and scrollBar.IsShown and scrollBar:IsShown()) then
		return 0
	end
	if scrollBar.GetLeft and frame.GetRight then
		local barLeft = ns.Number(scrollBar:GetLeft())
		local frameRight = ns.Number(frame:GetRight())
		if barLeft and frameRight then
			return math.max(0, frameRight - barLeft)
		end
	end
	return 0
end

-- The message with line breaks and blanks in front of the continuation lines; nil when it fits or
-- cannot be wrapped (or needs no hanging indent).
function Indent.Wrap(frame, message)
	if type(message) ~= "string" or ns.Secret(message) or not message:find(" ", 1, true) then
		return nil
	end
	local width = ns.Number(frame:GetWidth(), 0)
	if width < 50 then
		return nil
	end
	local sample = TimestampSample()
	local prefix = sample and MessageTimestamp(message, sample) or nil
	-- With timestamps enabled, lines without a timestamp (system, loot, addon messages) start at the
	-- left edge and should wrap flush left rather than hanging under an absent timestamp.
	if sample and not prefix then
		return nil
	end
	local available = width - MARGIN - ScrollBarOverlap(frame)
	PrepareMeter(frame)
	if Indent.measure(message) <= available then
		return nil
	end
	local tokens = Tokens(message)
	if not tokens or #tokens < 2 then
		return nil
	end
	local indent = prefix and PaddedWidth(prefix) or spaceWidth * FALLBACK_BLANKS
	local pad, padWidth = MakePad(indent)
	-- The timestamp is part of the first word; the first line is measured as it is.
	local lines, line, lineWidth = {}, nil, 0
	for _, token in ipairs(tokens) do
		local tokenWidth = TokenWidth(token)
		if not line then
			line, lineWidth = token, tokenWidth
		elseif lineWidth + spaceWidth + tokenWidth <= available then
			line, lineWidth = line .. " " .. token, lineWidth + spaceWidth + tokenWidth
		else
			lines[#lines + 1] = (#lines > 0 and pad or "") .. line
			line, lineWidth = token, padWidth + tokenWidth
		end
	end
	lines[#lines + 1] = (#lines > 0 and pad or "") .. line
	if #lines < 2 then
		return nil
	end
	return table.concat(lines, "\n")
end

local function Remember(wrapped, original)
	if remembered >= MAX_REMEMBERED then
		wipe(originals)
		remembered = 0
	end
	originals[wrapped] = original
	remembered = remembered + 1
end

local pendingWraps = {}

local function OnAddMessage(frame, message)
	if not Indent.db.enabled or type(message) ~= "string" or ns.Secret(message) or not message:find(" ", 1, true) then
		return
	end
	local batch = pendingWraps[frame]
	if batch then
		batch[message] = true
		return
	end
	batch = { [message] = true }
	pendingWraps[frame] = batch
	-- Measure, wrap and TransformMessages once on the next frame so message bursts do not stall AddMessage.
	ns.After("Chat: apply indented wraps", 0, function()
		if pendingWraps[frame] ~= batch then
			return
		end
		pendingWraps[frame] = nil
		if not Indent.db.enabled then
			return
		end
		local replacements
		for original in pairs(batch) do
			local wrapped = Indent.Wrap(frame, original)
			if wrapped then
				replacements = replacements or {}
				replacements[original] = wrapped
				Remember(wrapped, original)
			end
		end
		if not replacements then
			return
		end
		frame:TransformMessages(function(text)
			return not ns.Secret(text) and replacements[text] ~= nil
		end, function(text, ...)
			return replacements[text], ...
		end)
	end)
end

-- Wraps the lines again (after a resize) or gives them back unwrapped (rewrap false).
local function Redo(frame, rewrap)
	if not next(originals) then
		return
	end
	frame:TransformMessages(function(text)
		return not ns.Secret(text) and originals[text] ~= nil
	end, function(text, ...)
		local original = originals[text]
		local wrapped = rewrap and Indent.Wrap(frame, original)
		if wrapped then
			Remember(wrapped, original)
			return wrapped, ...
		end
		return original, ...
	end)
end

local pending = {}
local lastWidths = {}

local function FrameWidth(frame, width)
	width = ns.Number(width) or (frame.GetWidth and ns.Number(frame:GetWidth()))
	if not width or width <= 0 then
		return nil
	end
	return math.floor(width + 0.5)
end

local function OnSizeChanged(frame, width)
	if pending[frame] or not Indent.db.enabled then
		return
	end
	local current = FrameWidth(frame, width)
	local previous = lastWidths[frame]
	if current then
		lastWidths[frame] = current
		-- Height-only changes (such as ChatMinimize folding) do not change line wrapping.
		if previous and math.abs(current - previous) < 1 then
			return
		end
	end
	pending[frame] = true
	ns.After("ChatIndent: OnSizeChanged (timer)", 0.4, function()
		pending[frame] = nil
		if Indent.db.enabled then
			local latest = FrameWidth(frame)
			if latest then
				lastWidths[frame] = latest
			end
			Redo(frame, true)
		end
	end)
end

local function ApplyFrameWrapMode(frame, enabled)
	if not frame.SetIndentedWordWrap then
		return
	end
	if enabled then
		if savedIndentedWrap[frame] == nil then
			savedIndentedWrap[frame] = frame.GetIndentedWordWrap and frame:GetIndentedWordWrap() or false
		end
		frame:SetIndentedWordWrap(false)
	elseif savedIndentedWrap[frame] ~= nil then
		frame:SetIndentedWordWrap(savedIndentedWrap[frame])
		savedIndentedWrap[frame] = nil
	end
end

local function Hook(frame)
	if hooked[frame] or not frame.TransformMessages then
		return
	end
	hooked[frame] = true
	lastWidths[frame] = FrameWidth(frame)
	hooksecurefunc(frame, "AddMessage", ns.Measured("Chat: indented wrap", OnAddMessage))
	frame:HookScript("OnSizeChanged", ns.Measured("Chat: indented resize", OnSizeChanged))
end

local function RedoAll()
	for _, name in ipairs(CHAT_FRAMES) do
		local frame = _G[name]
		if frame and frame ~= COMBATLOG and hooked[frame] then
			Redo(frame, true)
		end
	end
end

function Indent:Apply()
	if not self.db.enabled then
		wipe(pendingWraps)
	end
	for _, name in ipairs(CHAT_FRAMES) do
		local frame = _G[name]
		-- The combat log is far too busy.
		if frame and frame ~= COMBATLOG then
			Hook(frame)
			ApplyFrameWrapMode(frame, self.db.enabled)
			if not self.db.enabled then
				Redo(frame, false)
			end
		end
	end
	if not self.db.enabled then
		wipe(originals)
		remembered = 0
	end
end

local hooksInstalled

function Indent:OnLogin()
	if not hooksInstalled then
		hooksInstalled = true
		local apply = ns.Measured("ChatIndent: new window", function()
			self:Apply()
		end)
		for _, name in ipairs({ "FCF_OpenNewWindow", "FCF_OpenTemporaryWindow" }) do
			if _G[name] then
				hooksecurefunc(name, apply)
			end
		end
		if _G.FCF_SetChatWindowFontSize then
			hooksecurefunc("FCF_SetChatWindowFontSize", ns.Measured("ChatIndent: font size", function(_, chatFrame)
				if not self.db.enabled then
					return
				end
				local target = chatFrame or (FCF_GetCurrentChatFrame and FCF_GetCurrentChatFrame())
				if target and target ~= COMBATLOG and hooked[target] then
					Redo(target, true)
				end
			end))
		end
		self:RegisterEvent("CVAR_UPDATE", function(_, _, name)
			if name == "showTimestamps" then
				tsFormatCache, tsTimeCache, tsSampleCache = nil, nil, nil
				if self.db.enabled then
					RedoAll()
				end
			end
		end)
	end
	self:Apply()
end

function Indent:OnOptionChanged()
	self:Apply()
end

Indent.options = {
	{ key = "enabled", type = "toggle", name = L.CHATINDENT, desc = L.CHATINDENT_DESC, new = true },
}
