-- Chat: Message filters run through Blizzard's filter registry, which calls them
local _, ns = ...
local L = ns.L
local Chat = ns:GetModule("Chat")
local P = ns.ChatPrivate

---------------------------------------------------------------------------
-- Message filters run through Blizzard's filter registry, which calls them
-- with securecallfunction and skips messages that addons cannot read.
---------------------------------------------------------------------------
local AddFilter, RemoveFilter = ns.AddChatFilter, ns.RemoveChatFilter

local function SetFilter(events, enabled, filter)
	for _, event in ipairs(events) do
		RemoveFilter(event, filter)
		if enabled then
			AddFilter(event, filter)
		end
	end
end

---------------------------------------------------------------------------
-- Repeated messages: skill-ups and reputation changes are held back and
-- shown as one line once no new one came for a while ("... increased to 11
-- (x8)"; reputation amounts are added up).
---------------------------------------------------------------------------
local SKILL_RANK = { event = "CHAT_MSG_SKILL", group = "SKILL", format = SKILL_RANK_UP }
local REPEAT_KINDS = {
	SKILL_RANK,
	{ event = "CHAT_MSG_COMBAT_FACTION_CHANGE", group = "COMBAT_FACTION_CHANGE", format = FACTION_STANDING_INCREASED, sum = true, sign = 1 },
	{ event = "CHAT_MSG_COMBAT_FACTION_CHANGE", group = "COMBAT_FACTION_CHANGE", format = FACTION_STANDING_DECREASED, sum = true, sign = -1 },
	-- New spells: one line with all links ("You have learned the spell: [Fireball]").
	{ event = "CHAT_MSG_SYSTEM", group = "SYSTEM", format = ERR_LEARN_SPELL_S, learn = true },
	{ event = "CHAT_MSG_SYSTEM", group = "SYSTEM", format = ERR_LEARN_ABILITY_S, learn = true },
	{ event = "CHAT_MSG_SYSTEM", group = "SYSTEM", format = ERR_LEARN_PASSIVE_S, learn = true },
}
local REPEAT_EVENTS = { "CHAT_MSG_SKILL", "CHAT_MSG_COMBAT_FACTION_CHANGE" }
local repeatPending = {} -- kind index .. name -> { kind, name, value, count, frames, timer }

for _, kind in ipairs(REPEAT_KINDS) do
	if type(kind.format) == "string" then
		kind.match = ns.FormatToPattern(kind.format, true)
		-- Format argument of the number (the other one is the name).
		local position = 0
		for index, placeholder in kind.format:gmatch("%%(%d*)%$?([sd])") do
			position = position + 1
			if placeholder == "d" then
				kind.numberArg = tonumber(index) or position
			end
		end
	end
end

-- Name and number of a message in the order of the format arguments.
local function ParseRepeat(kind, text)
	local captures = { text:match(kind.match.pattern) }
	if not captures[1] then
		return nil
	end
	local args = {}
	for i, value in ipairs(captures) do
		args[kind.match.order[i]] = value
	end
	local number = tonumber(args[kind.numberArg])
	local name = args[kind.numberArg == 2 and 1 or 2]
	if number and name then
		return name, number
	end
end

function ns.ParseSkillRankMessage(text)
	if SKILL_RANK.match and SKILL_RANK.numberArg and type(text) == "string" and not ns.Secret(text) then
		return ParseRepeat(SKILL_RANK, text)
	end
end

-- The reputation change of a chat line as faction name and signed amount.
function ns.ParseReputationMessage(text)
	for _, kind in ipairs(REPEAT_KINDS) do
		if kind.sign and kind.match and kind.numberArg then
			local name, number = ParseRepeat(kind, text)
			if name then
				return name, number * kind.sign
			end
		end
	end
end

local function FormatRepeat(entry)
	if entry.mode == "skill" then
		local parts = {}
		for _, item in ipairs(entry.items) do
			parts[#parts + 1] = L.CHAT_SKILL_ITEM:format(item.name, item.from, item.to)
		end
		return L.CHAT_SKILL_LINE_TEXT:format(table.concat(parts, ", "))
	elseif entry.mode == "rep" then
		local parts = {}
		for _, item in ipairs(entry.items) do
			parts[#parts + 1] = L.CHAT_REP_ITEM:format(item.name, item.total)
		end
		return table.concat(parts, ", ")
	elseif entry.mode == "learn" then
		return L.CHAT_LEARN_LINE:format(table.concat(entry.items, ", "))
	end
	local kind = entry.kind
	local args = {}
	args[kind.numberArg] = entry.value
	args[kind.numberArg == 2 and 1 or 2] = entry.name
	local text = kind.format:format(args[1], args[2])
	if entry.count > 1 then
		text = text .. L.CHAT_REPEAT_COUNT:format(entry.count)
	end
	return text
end

local function FlushRepeat(key)
	local entry = repeatPending[key]
	repeatPending[key] = nil
	if not entry then
		return
	end
	if entry.timer then
		entry.timer:Cancel()
	end
	local info = ChatTypeInfo[entry.kind.group]
	local text = FormatRepeat(entry)
	for chatFrame in pairs(entry.frames) do
		if info then
			chatFrame:AddMessage(text, info.r, info.g, info.b, info.id)
		else
			chatFrame:AddMessage(text)
		end
	end
end

-- Which kinds end up in one common line: skills, reputation, new spells.
local function CombineMode(kind)
	if kind.group == "SKILL" then
		return Chat.db.skillLine and "skill"
	elseif kind.sign then
		return Chat.db.repLine and "rep"
	elseif kind.learn then
		return Chat.db.learnLine and "learn"
	end
end

local function RepeatFilter(chatFrame, event, text, ...)
	if ns.Secret(text) or type(text) ~= "string" then
		return false
	end
	local lineID = select(10, ...)
	for index, kind in ipairs(REPEAT_KINDS) do
		if kind.event == event and kind.match and (kind.numberArg or kind.learn) and (not kind.learn or Chat.db.learnLine) then
			local name, number
			if kind.learn then
				name = text:match(kind.match.pattern)
			else
				name, number = ParseRepeat(kind, text)
			end
			if name then
				local mode = CombineMode(kind)
				local key = mode and ("combined:" .. mode) or (index .. ":" .. name)
				local entry = repeatPending[key]
				if not entry then
					entry = { kind = kind, name = name, value = 0, count = 0, frames = {}, mode = mode }
					if mode then
						entry.items, entry.byName = {}, {}
					end
					repeatPending[key] = entry
				end
				if mode == "skill" or mode == "rep" then
					local item = entry.byName[name]
					if not item then
						-- Skill-ups come in steps of one, so the first message shows the old value.
						item = { name = name, from = (number or 1) - 1, total = 0 }
						entry.byName[name] = item
						entry.items[#entry.items + 1] = item
					end
					item.to = number
					-- The filter runs once per chat window showing the message; counted once per line.
					if mode == "rep" and (not lineID or entry.lastLine ~= lineID) then
						item.total = item.total + number * kind.sign
					end
				elseif mode == "learn" and not entry.byName[name] then
					entry.byName[name] = true
					entry.items[#entry.items + 1] = name
				end
				if not lineID or entry.lastLine ~= lineID then
					entry.count = entry.count + 1
					entry.value = kind.sum and entry.value + number or number or 0
					entry.lastLine = lineID
				end
				entry.frames[chatFrame] = true
				if entry.timer then
					entry.timer:Cancel()
				end
				entry.timer = ns.NewTimer("Chat: RepeatFilter (timer)", Chat.db.repeatDelay, function()
					FlushRepeat(key)
				end)
				return true
			end
		end
	end
	return false
end

function Chat:UpdateRepeatSummary()
	SetFilter(REPEAT_EVENTS, self.db.repeatSummary, RepeatFilter)
	SetFilter({ "CHAT_MSG_SYSTEM" }, self.db.repeatSummary and self.db.learnLine, RepeatFilter)
	if not self.db.repeatSummary then
		for key in pairs(repeatPending) do
			FlushRepeat(key)
		end
	end
end

local COLORS = { "GREY", "ORANGE", "YELLOW", "BLUE", "GREEN", "RED", "WHITE" }
local COLOR_CODES = {
	GREY = "a0a0a0", ORANGE = "ff8000", YELLOW = "ffd100", BLUE = "40c0ff",
	GREEN = "40ff40", RED = "ff4040", WHITE = "ffffff",
}

local function ColorValues()
	local values = {}
	for _, key in ipairs(COLORS) do
		values[#values + 1] = { key, ("|cff%s%s|r"):format(COLOR_CODES[key], L["CHAT_COLOR_" .. key]) }
	end
	return values
end

---------------------------------------------------------------------------
-- Keyword alert: a sound when a chat message contains one of the keywords as
-- a whole word, optionally the word coloured in the chat.
---------------------------------------------------------------------------
local KEYWORD_EVENTS = {
	"CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_EMOTE", "CHAT_MSG_WHISPER", "CHAT_MSG_BN_WHISPER",
	"CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING",
	"CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER", "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_CHANNEL",
}
local KEYWORD_SOUNDS = { "RAID_WARNING", "READY_CHECK", "TELL_MESSAGE", "ALARM_CLOCK_WARNING_3", "MAP_PING" }
local SOUND_THROTTLE = 2
-- Letters, digits and the bytes of UTF-8 characters (umlauts) form words.
local WORD_START = "%f[%w\128-\255]"
local WORD_END = "%f[^%w\128-\255]"
local keywordList = {} -- Lua patterns
local lastAlert = 0
local playerName = UnitName("player")

local function PlayKeywordSound()
	local kit = SOUNDKIT[Chat.db.keywordSound]
	if kit then
		PlaySound(kit, "Master")
	end
end

-- Keywords are kept per character and start with its name and class.
local function Keywords()
	local cdb = Chat.cdb
	if cdb.keywords == nil then
		local list = { playerName, (UnitClass("player")) }
		local old = Chat.db.keywords -- former account wide list
		if old and old ~= "" then
			list[#list + 1] = old
		end
		cdb.keywords = table.concat(list, ", ")
	end
	return cdb.keywords
end

local function KeywordPattern(word)
	local pattern = word:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
	if word:find("^[%w\128-\255]") then
		pattern = WORD_START .. pattern
	end
	if word:find("[%w\128-\255]$") then
		pattern = pattern .. WORD_END
	end
	return pattern
end

local function ParseKeywords()
	wipe(keywordList)
	for word in Keywords():gmatch("[^,;]+") do
		word = strtrim(word):lower()
		if word ~= "" then
			keywordList[#keywordList + 1] = KeywordPattern(word)
		end
	end
end

-- Calls fn on every part of the text outside of hyperlinks; returns the
-- reassembled text.
local function MapPlainText(text, fn)
	if not text:find("|H", 1, true) then
		return fn(text)
	end
	local parts, pos = {}, 1
	while true do
		local first, last = text:find("|H.-|h.-|h", pos)
		if not first then
			break
		end
		parts[#parts + 1] = fn(text:sub(pos, first - 1))
		parts[#parts + 1] = text:sub(first, last)
		pos = last + 1
	end
	parts[#parts + 1] = fn(text:sub(pos))
	return table.concat(parts)
end

local function ContainsKeyword(text)
	local found = false
	MapPlainText(text, function(part)
		if not found then
			local lower = part:lower()
			for _, pattern in ipairs(keywordList) do
				if lower:find(pattern) then
					found = true
					break
				end
			end
		end
		return ""
	end)
	return found
end

local hits = {}
local function SortHits(a, b)
	return a[1] < b[1]
end

local function HighlightPart(part)
	local lower = part:lower()
	wipe(hits)
	for _, pattern in ipairs(keywordList) do
		local init = 1
		while true do
			local first, last = lower:find(pattern, init)
			if not first or last < first then
				break
			end
			hits[#hits + 1] = { first, last }
			init = last + 1
		end
	end
	if #hits == 0 then
		return part
	end
	table.sort(hits, SortHits)
	local color = "|cff" .. (COLOR_CODES[Chat.db.keywordColor] or COLOR_CODES.ORANGE)
	local out, pos = {}, 1
	for _, hit in ipairs(hits) do
		if hit[1] >= pos then
			out[#out + 1] = part:sub(pos, hit[1] - 1)
			out[#out + 1] = color .. part:sub(hit[1], hit[2]) .. "|r"
			pos = hit[2] + 1
		end
	end
	out[#out + 1] = part:sub(pos)
	return table.concat(out)
end

local function IsOwnMessage(sender)
	return sender and Ambiguate(sender, "short") == playerName
end

local function OnChatMessage(_, _, text, sender)
	if #keywordList == 0 or type(text) ~= "string" or ns.Secret(text) or ns.Secret(sender) then
		return
	end
	if IsOwnMessage(sender) or not ContainsKeyword(text) then
		return
	end
	local now = GetTime()
	if now - lastAlert >= SOUND_THROTTLE then
		lastAlert = now
		PlayKeywordSound()
	end
end

local function HighlightFilter(_, _, text, sender, ...)
	if #keywordList == 0 or type(text) ~= "string" or ns.Secret(text) or ns.Secret(sender) or IsOwnMessage(sender)
		or not ContainsKeyword(text) then
		return false
	end
	return false, MapPlainText(text, HighlightPart), sender, ...
end

function Chat:UpdateKeywordAlert()
	ParseKeywords()
	local enabled = self.db.keywordAlert and #keywordList > 0
	for _, event in ipairs(KEYWORD_EVENTS) do
		self:ToggleEvent(event, enabled, OnChatMessage)
	end
	SetFilter(KEYWORD_EVENTS, self.db.keywordHighlight and #keywordList > 0, HighlightFilter)
end

---------------------------------------------------------------------------
-- Short channel names: [2. Handel - Stadt] becomes [2. H]. Blizzard's code
-- needs the number in front and compares the length of the channel string
-- with the joined channel names, so the short name is padded with "|r"
-- (invisible) to the original length.
---------------------------------------------------------------------------
local shortNames = {}

local function ShortName(baseName)
	local short = shortNames[baseName]
	if not short then
		local letters = {}
		for word in baseName:gmatch("[^%s%-%(%)%.:/]+") do
			-- First character (UTF-8 aware) plus inner capitals (LokaleVerteidigung).
			letters[#letters + 1] = word:match("^[%z\1-\127\194-\244][\128-\191]*"):upper()
			for capital in word:sub(2):gmatch("%u") do
				letters[#letters + 1] = capital
			end
		end
		short = table.concat(letters)
		if short == "" then
			short = baseName
		end
		shortNames[baseName] = short
	end
	return short
end

local function ChannelFilter(_, _, a1, a2, a3, a4, a5, a6, a7, a8, a9, ...)
	if type(a4) ~= "string" or type(a8) ~= "number" or type(a9) ~= "string" or ns.Secret(a4) or ns.Secret(a8) or ns.Secret(a9)
		or a9 == "" or a4:find("^Community:") then
		return false
	end
	local short = ("%d. %s"):format(a8, ShortName(a9))
	if #short < #a4 then
		short = short .. ("|r"):rep(math.ceil((#a4 - #short) / 2))
	end
	return false, a1, a2, a3, short, a5, a6, a7, a8, a9, ...
end

function Chat:UpdateChannelNames()
	SetFilter({ "CHAT_MSG_CHANNEL" }, self.db.channelShort, ChannelFilter)
end

-- Pointing at a shortened channel name shows the whole name.
local channelTipOwner
local function OnChannelLinkEnter(_, chatFrame, link)
	if not Chat.db.channelShort or type(link) ~= "string" or ns.Secret(link) then
		return
	end
	local number = tonumber(link:match("^channel:channel:(%d+)$"))
	if not number then
		return
	end
	local _, name = GetChannelName(number)
	if type(name) == "string" and name ~= "" then
		channelTipOwner = chatFrame
		GameTooltip:SetOwner(chatFrame, "ANCHOR_CURSOR")
		GameTooltip:SetText(("%d. %s"):format(number, name), 1, 1, 1)
		GameTooltip:Show()
	end
end

local function OnChannelLinkLeave(_, chatFrame)
	if channelTipOwner and channelTipOwner == chatFrame then
		channelTipOwner = nil
		GameTooltip:Hide()
	end
end

---------------------------------------------------------------------------
-- Coloured timestamps: the colour code is written into Blizzard's timestamp
-- format (CVar showTimestamps). Switching off restores the plain format.
---------------------------------------------------------------------------
local settingTimestamp

local function PlainTimestamp(value)
	return (value:gsub("^|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

function Chat:UpdateTimestampColor()
	-- Also while timestamps are off: they can be switched on in Blizzard's settings later.
	self:ToggleEvent("CVAR_UPDATE", self.db.timestampColor, function(_, _, name)
		if name == "showTimestamps" and not settingTimestamp then
			self:UpdateTimestampColor()
		end
	end)
	local current = GetCVar("showTimestamps")
	if not current or current == "" or current == "none" then
		return
	end
	local wanted = PlainTimestamp(current)
	if self.db.timestampColor then
		local body, space = wanted:match("^(.-)(%s*)$")
		wanted = ("|cff%s%s|r%s"):format(COLOR_CODES[self.db.timestampColorValue] or COLOR_CODES.GREY, body, space)
	end
	if wanted ~= current then
		settingTimestamp = true
		SetCVar("showTimestamps", wanted)
		settingTimestamp = nil
	end
end

function Chat:EditKeywords()
	ns.ShowEditWindow("Keywords", L.CHAT_KEYWORDS, Keywords(), SAVE, function(text)
		self.cdb.keywords = text
		self:UpdateKeywordAlert()
	end, L.CHAT_KEYWORDS_HINT)
end

local function AddKeywordAlertMenuItem(_, rootDescription)
	rootDescription:CreateDivider()
	rootDescription:CreateCheckbox(L.CHAT_KEYWORD_MENU, function()
		return Chat.db.keywordAlert
	end, function()
		Chat.db.keywordAlert = not Chat.db.keywordAlert
		Chat:UpdateKeywordAlert()
	end)
	local extras = rootDescription:CreateButton(L.MENU_EXTRAS)
	ns.AddSortedMenuEntries(extras, function(menu)
		ns.CreateOptionCheckbox(menu, L.CHAT_COPY_BUTTON, "Chat", "copyButton", L.CHAT_COPY_BUTTON_DESC)
		ns.CreateOptionCheckbox(menu, L.CHAT_TAB_FADE, "Chat", "tabFade", L.CHAT_TAB_FADE_DESC)
		ns.CreateOptionCheckbox(menu, L.CHAT_CHANNEL_SHORT, "Chat", "channelShort", L.CHAT_CHANNEL_SHORT_DESC)
		ns.CreateOptionCheckbox(menu, L.CHAT_QUEST_LINKS, "Chat", "questLinks", L.CHAT_QUEST_LINKS_DESC)
		ns.CreateOptionCheckbox(menu, L.CHAT_TIMESTAMP_COLOR, "Chat", "timestampColor", L.CHAT_TIMESTAMP_COLOR_DESC)
		ns.CreateOptionCheckbox(menu, L.CHATINDENT, "ChatIndent", "enabled", L.CHATINDENT_DESC)
		ns.CreateOptionCheckbox(menu, L.CHATEMOTES, "ChatEmotes", "enabled", L.CHATEMOTES_DESC)
		ns.CreateOptionCheckbox(menu, L.AUTOEMOTES_CHEER, "AutoEmotes", "levelCheer", L.AUTOEMOTES_CHEER_DESC)
		ns.CreateOptionCheckbox(menu, L.AUTOEMOTES_WAVE, "AutoEmotes", "waveBack", L.AUTOEMOTES_WAVE_DESC)
		ns.CreateOptionCheckbox(menu, L.AUTOEMOTES_GREET, "AutoEmotes", "greetBack", L.AUTOEMOTES_GREET_DESC)
		ns.CreateOptionCheckbox(menu, L.CHAT_REPEAT, "Chat", "repeatSummary", L.CHAT_REPEAT_DESC)
		ns.CreateOptionCheckbox(menu, L.CHAT_SKILL_LINE, "Chat", "skillLine", L.CHAT_SKILL_LINE_DESC)
		ns.CreateOptionCheckbox(menu, L.CHAT_REP_LINE, "Chat", "repLine", L.CHAT_REP_LINE_DESC)
		ns.CreateOptionCheckbox(menu, L.CHAT_LEARN_OPTION, "Chat", "learnLine", L.CHAT_LEARN_OPTION_DESC)
		ns.CreateOptionCheckbox(menu, L.LOOT_SUMMARY, "Loot", "summary", L.LOOT_SUMMARY_DESC)
	end)
end

local function RegisterKeywordAlertMenuItem()
	if Menu and type(Menu.ModifyMenu) == "function" then
		Menu.ModifyMenu("MENU_FCF_TAB", ns.Measured("Chat: tab menu", AddKeywordAlertMenuItem))
	end
end

-- For the Chat*.lua files loaded after this one.
P.AddFilter = AddFilter
P.ColorValues = ColorValues
P.FlushRepeat = FlushRepeat
P.KEYWORD_SOUNDS = KEYWORD_SOUNDS
P.OnChannelLinkEnter = OnChannelLinkEnter
P.OnChannelLinkLeave = OnChannelLinkLeave
P.PlayKeywordSound = PlayKeywordSound
P.RegisterKeywordAlertMenuItem = RegisterKeywordAlertMenuItem
P.RemoveFilter = RemoveFilter
P.SetFilter = SetFilter
P.repeatPending = repeatPending
