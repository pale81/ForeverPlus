-- Automatic emotes: the character cheers on a level up, waves back when another player waves at it and says hello
-- when another player greets it. C_ChatInfo.PerformEmote needs no hardware event (tested in game from a timer, out of
-- combat). Reactions wait for the end of combat (cheer) or are skipped in combat (replies): an emote in combat is
-- untested on Forever, and CHAT_MSG_TEXT_EMOTE can be secret during chat lockdown.
local _, ns = ...
local L = ns.L

local AutoEmotes = ns:NewModule("AutoEmotes", {
	title = L.AUTOEMOTES_TITLE,
	order = 5.975,
	defaults = {
		levelCheer = true,
		waveBack = true,
		greetBack = true,
	},
})

local REACT_DELAY = 1          -- seconds before reacting, so the emote does not collide with the triggering one
local PLAYER_COOLDOWN = 30     -- seconds before replying to the same player again
local GLOBAL_COOLDOWN = 5      -- seconds between two replies to anyone (crowds in a city)

-- Game texts of the emotes that get a reply (EmotesTextData, client 1.60.1), by client locale: "atYou" is shown
-- when another player targets the player, "youAt" when the player targets someone. WAVE 527/528, HELLO 280/281,
-- GREET 244/245.
local REPLIES = {
	{ reply = "WAVE", option = "waveBack", texts = {
		deDE = { { "%s winkt Euch zu.", "Ihr winkt %s zu." } },
		enUS = { { "%s waves at you.", "You wave at %s." } },
	} },
	{ reply = "HELLO", option = "greetBack", texts = {
		deDE = {
			{ "%s begrüßt Euch mit einem herzlichen Hallo!", "Ihr begrüßt %s mit einem herzlichen Hallo!" },
			{ "%s begrüßt Euch herzlich.", "Ihr begrüßt %s herzlich." },
		},
		enUS = {
			{ "%s greets you with a hearty hello!", "You greet %s with a hearty hello!" },
			{ "%s greets you warmly.", "You greet %s warmly." },
		},
	} },
}
for _, entry in ipairs(REPLIES) do
	entry.texts.enGB = entry.texts.enUS
end

local lastReplyTo = {} -- player name -> GetTime() of the last wave or greeting between us
local lastReply = nil
local patterns = {} -- { atYou, youAt, entry } for the client locale

-- A format with one %s as an anchored Lua pattern that captures the name.
function AutoEmotes.Pattern(format)
	local escaped = format:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
	return "^" .. escaped:gsub("%%s", "(.+)", 1) .. "$"
end

-- Who targeted the player ("atYou") or whom the player targeted ("youAt") with an emote that gets a reply, and the
-- token of that reply; nil for any other text.
function AutoEmotes.Match(text)
	if type(text) ~= "string" then
		return nil
	end
	for _, pattern in ipairs(patterns) do
		local name = text:match(pattern[1])
		if name then
			return "atYou", name, pattern[3]
		end
		name = text:match(pattern[2])
		if name then
			return "youAt", name, pattern[3]
		end
	end
	return nil
end

-- Whether to reply to name now; remembers the reply when it is due.
function AutoEmotes.TakeReply(name, now)
	local last = lastReplyTo[name]
	if (last and now - last < PLAYER_COOLDOWN) or (lastReply and now - lastReply < GLOBAL_COOLDOWN) then
		return false
	end
	lastReplyTo[name], lastReply = now, now
	return true
end

local function Perform(token, target)
	if InCombatLockdown() or UnitIsDeadOrGhost("player") then
		return
	end
	-- Only the gesture: no added speech line (EmoteVoice), e.g. no farewell on a wave back.
	local voice = ns:GetModule("EmoteVoice")
	if voice and voice.Silence then
		voice.Silence(token)
	end
	C_ChatInfo.PerformEmote(token, target, true)
end

-- The player's own name as emote target gives the untargeted text ("Ihr jubelt.", tested in game): the cheer is not
-- aimed at the current target. ClearTarget is protected, so the target cannot be cleared instead.
local function Cheer()
	local name = UnitName("player")
	if type(name) ~= "string" or ns.Secret(name) or name == "" then
		name = nil
	end
	Perform("CHEER", name)
end

local function OnLevelUp()
	ns.After("AutoEmotes: cheer", REACT_DELAY, function()
		if AutoEmotes.db.levelCheer then
			ns.RunOutOfCombat(Cheer)
		end
	end)
end

local function OnTextEmote(_, _, text, playerName, ...)
	if ns.Secret(text) or InCombatLockdown() then
		return
	end
	local kind, name, reply = AutoEmotes.Match(text)
	if kind == "youAt" then
		-- Our own wave or greeting (by hand or automatic) counts: someone answering it gets no second reply.
		lastReplyTo[name] = GetTime()
	elseif kind == "atYou" and AutoEmotes.db[reply.option] then
		local guid = select(10, ...)
		local playerGUID = UnitGUID("player")
		if type(guid) == "string" and not ns.Secret(guid) and not ns.Secret(playerGUID) and guid == playerGUID then
			return
		end
		if AutoEmotes.TakeReply(name, GetTime()) then
			local target = name
			if type(playerName) == "string" and not ns.Secret(playerName) and playerName ~= "" then
				target = playerName
			end
			ns.After("AutoEmotes: reply", REACT_DELAY, function()
				if AutoEmotes.db[reply.option] then
					Perform(reply.reply, target)
				end
			end)
		end
	end
end

function AutoEmotes:Apply()
	wipe(patterns)
	local locale, anyReply = GetLocale(), false
	for _, entry in ipairs(REPLIES) do
		for _, pair in ipairs(entry.texts[locale] or {}) do
			patterns[#patterns + 1] = { self.Pattern(pair[1]), self.Pattern(pair[2]), entry }
		end
		anyReply = anyReply or (self.db[entry.option] and entry.texts[locale] ~= nil)
	end
	local supported = C_ChatInfo and type(C_ChatInfo.PerformEmote) == "function"
	self:ToggleEvent("PLAYER_LEVEL_UP", supported and self.db.levelCheer, OnLevelUp)
	self:ToggleEvent("CHAT_MSG_TEXT_EMOTE", supported and anyReply, OnTextEmote)
end

function AutoEmotes:OnLogin()
	self:Apply()
end

function AutoEmotes:OnOptionChanged()
	self:Apply()
end

AutoEmotes.options = {
	{ key = "levelCheer", type = "toggle", name = L.AUTOEMOTES_CHEER, desc = L.AUTOEMOTES_CHEER_DESC, new = true },
	{ key = "waveBack", type = "toggle", name = L.AUTOEMOTES_WAVE, desc = L.AUTOEMOTES_WAVE_DESC, new = true },
	{ key = "greetBack", type = "toggle", name = L.AUTOEMOTES_GREET, desc = L.AUTOEMOTES_GREET_DESC, new = true },
}
