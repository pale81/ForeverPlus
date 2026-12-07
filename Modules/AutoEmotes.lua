-- Automatic emotes: the character cheers on a level up and waves back when another player waves at it.
-- C_ChatInfo.PerformEmote needs no hardware event (tested in game from a timer, out of combat). Reactions wait for
-- the end of combat (cheer) or are skipped in combat (wave back): an emote in combat is untested on Forever, and
-- CHAT_MSG_TEXT_EMOTE can be secret during chat lockdown.
local _, ns = ...
local L = ns.L

local AutoEmotes = ns:NewModule("AutoEmotes", {
	title = L.AUTOEMOTES_TITLE,
	order = 5.975,
	defaults = {
		levelCheer = true,
		waveBack = true,
	},
})

local REACT_DELAY = 1          -- seconds before reacting, so the emote does not collide with the triggering one
local PLAYER_COOLDOWN = 30     -- seconds before waving back at the same player again
local GLOBAL_COOLDOWN = 5      -- seconds between two waves back at anyone (crowds in a city)

-- Game texts of the WAVE emote (EmotesTextData 527 and 528, client 1.60.1), by client locale.
local WAVE_TEXTS = {
	deDE = { atYou = "%s winkt Euch zu.", youAt = "Ihr winkt %s zu." },
	enUS = { atYou = "%s waves at you.", youAt = "You wave at %s." },
	enGB = { atYou = "%s waves at you.", youAt = "You wave at %s." },
}

local lastWaveAt = {} -- player name -> GetTime() of the last wave between us
local lastWaveBack = nil
local atYouPattern, youAtPattern

-- A format with one %s as an anchored Lua pattern that captures the name.
function AutoEmotes.Pattern(format)
	local escaped = format:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
	return "^" .. escaped:gsub("%%s", "(.+)", 1) .. "$"
end

-- Who waved at the player ("atYou") or at whom the player waved ("youAt"); nil for any other text.
function AutoEmotes.MatchWave(text)
	if type(text) ~= "string" or not atYouPattern then
		return nil
	end
	local name = text:match(atYouPattern)
	if name then
		return "atYou", name
	end
	name = text:match(youAtPattern)
	if name then
		return "youAt", name
	end
	return nil
end

-- Whether to wave back at name now; remembers the wave when it is due.
function AutoEmotes.TakeWaveBack(name, now)
	local last = lastWaveAt[name]
	if (last and now - last < PLAYER_COOLDOWN) or (lastWaveBack and now - lastWaveBack < GLOBAL_COOLDOWN) then
		return false
	end
	lastWaveAt[name], lastWaveBack = now, now
	return true
end

local function Perform(token, target)
	if InCombatLockdown() or UnitIsDeadOrGhost("player") then
		return
	end
	C_ChatInfo.PerformEmote(token, target, true)
end

local function OnLevelUp()
	ns.After("AutoEmotes: cheer", REACT_DELAY, function()
		if AutoEmotes.db.levelCheer then
			ns.RunOutOfCombat(function() Perform("CHEER") end)
		end
	end)
end

local function OnTextEmote(_, _, text, playerName, ...)
	if ns.Secret(text) or InCombatLockdown() then
		return
	end
	local kind, name = AutoEmotes.MatchWave(text)
	if kind == "youAt" then
		-- Our own wave (by hand or automatic) counts: someone answering it is not waved at a second time.
		lastWaveAt[name] = GetTime()
	elseif kind == "atYou" then
		local guid = select(10, ...)
		local playerGUID = UnitGUID("player")
		if type(guid) == "string" and not ns.Secret(guid) and not ns.Secret(playerGUID) and guid == playerGUID then
			return
		end
		if AutoEmotes.TakeWaveBack(name, GetTime()) then
			local target = name
			if type(playerName) == "string" and not ns.Secret(playerName) and playerName ~= "" then
				target = playerName
			end
			ns.After("AutoEmotes: wave back", REACT_DELAY, function()
				if AutoEmotes.db.waveBack then
					Perform("WAVE", target)
				end
			end)
		end
	end
end

function AutoEmotes:Apply()
	local texts = WAVE_TEXTS[GetLocale()]
	atYouPattern = texts and self.Pattern(texts.atYou)
	youAtPattern = texts and self.Pattern(texts.youAt)
	local supported = C_ChatInfo and type(C_ChatInfo.PerformEmote) == "function"
	self:ToggleEvent("PLAYER_LEVEL_UP", supported and self.db.levelCheer, OnLevelUp)
	self:ToggleEvent("CHAT_MSG_TEXT_EMOTE", supported and texts ~= nil and self.db.waveBack, OnTextEmote)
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
}
