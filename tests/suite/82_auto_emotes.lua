-- Automatic emotes: the WAVE, HELLO and GREET texts of the client are recognised, replies respect the cooldowns.
(function()
	local auto = ns:GetModule("AutoEmotes")
	local atYou = auto.Pattern("%s winkt Euch zu.")
	assert(("Bob winkt Euch zu."):match(atYou) == "Bob", "the name is captured")
	assert(not ("Bob winkt Euch zu!"):match(atYou), "the dot is literal")
	assert(("Bob-Realm waves at you."):match(auto.Pattern("%s waves at you.")) == "Bob-Realm", "a dash in the name")

	local savedLocale = GetLocale
	GetLocale = function() return "deDE" end
	auto:Apply()
	local kind, name, reply = auto.Match("Bob winkt Euch zu.")
	assert(kind == "atYou" and name == "Bob" and reply.reply == "WAVE", "someone waves at the player")
	kind, name = auto.Match("Ihr winkt Bob zu.")
	assert(kind == "youAt" and name == "Bob", "the player waves at someone")
	kind, name, reply = auto.Match("Bob begrüßt Euch mit einem herzlichen Hallo!")
	assert(kind == "atYou" and name == "Bob" and reply.reply == "HELLO", "/hallo at the player is answered with hello")
	kind, name, reply = auto.Match("Bob begrüßt Euch herzlich.")
	assert(kind == "atYou" and name == "Bob" and reply.reply == "HELLO", "/grüßen at the player is answered with hello")
	kind, name = auto.Match("Ihr begrüßt Bob mit einem herzlichen Hallo!")
	assert(kind == "youAt" and name == "Bob", "the player greets someone")
	assert(auto.Match("Bob winkt.") == nil, "a wave without target is no reason to wave back")
	assert(auto.Match("Bob jubelt Euch zu.") == nil, "other emotes are ignored")
	assert(auto.Match(nil) == nil, "no text, no match")

	GetLocale = function() return "frFR" end
	auto:Apply()
	assert(auto.Match("Bob winkt Euch zu.") == nil, "unknown client language: no recognition")
	GetLocale = function() return "enUS" end
	auto:Apply()
	kind, name, reply = auto.Match("Bob greets you with a hearty hello!")
	assert(kind == "atYou" and name == "Bob" and reply.reply == "HELLO", "English client: hello")
	GetLocale = savedLocale
	auto:Apply()

	assert(auto.TakeReply("Carla", 1000), "first wave back")
	assert(not auto.TakeReply("Dora", 1003), "5 s between any two replies")
	assert(auto.TakeReply("Dora", 1006), "after 5 s another player")
	assert(not auto.TakeReply("Carla", 1020), "30 s per player")
	assert(auto.TakeReply("Carla", 1031), "after 30 s the same player again")

	-- The event handlers: a wave at the player is answered with a targeted WAVE, the own wave blocks a reply.
	local onText, onLevel = upvalue(auto.Apply, "OnTextEmote"), upvalue(auto.Apply, "OnLevelUp")
	local saved = { GetTime, InCombatLockdown, UnitGUID, C_ChatInfo.PerformEmote, GetLocale, UnitName }
	local calls, now, combat = {}, 5000, false
	GetTime = function() return now end
	InCombatLockdown = function() return combat end
	UnitGUID = function() return "Player-1-ME" end
	UnitName = function() return "Ich" end
	GetLocale = function() return "deDE" end
	C_ChatInfo.PerformEmote = function(token, target, suppress)
		calls[#calls + 1] = { token, target, suppress }
		return false
	end
	local voice = ns:GetModule("EmoteVoice")
	local savedSilence, silenced = voice.Silence, {}
	voice.Silence = function(token) silenced[#silenced + 1] = token end
	auto:Apply()
	local function Emote(text, sender, guid)
		onText(auto, "CHAT_MSG_TEXT_EMOTE", text, sender, "", "", "", "", 0, 0, "", 0, 0, guid)
	end
	Emote("Erik winkt Euch zu.", "Erik-Realm", "Player-1-ERIK")
	assert(#calls == 1 and calls[1][1] == "WAVE" and calls[1][2] == "Erik-Realm" and calls[1][3] == true,
		"waves back at the sender, move errors suppressed")
	assert(#silenced == 1 and silenced[1] == "WAVE", "the wave back is only a gesture, without the farewell line")
	now = now + 100
	Emote("Ihr winkt Frida zu.", "", "Player-1-ME")
	Emote("Frida winkt Euch zu.", "Frida", "Player-1-FRIDA")
	assert(#calls == 1, "no reply to someone the player just waved at")
	now = now + 100
	combat = true
	Emote("Gerd winkt Euch zu.", "Gerd", "Player-1-GERD")
	assert(#calls == 1, "no wave back in combat")
	onLevel(auto, "PLAYER_LEVEL_UP", 20)
	assert(#calls == 1, "the cheer waits for the end of combat")
	combat = false
	-- What ns.RunOutOfCombat queued runs on PLAYER_REGEN_ENABLED.
	for _, fn in ipairs(ns.CorePrivate.regenQueue) do fn() end
	wipe(ns.CorePrivate.regenQueue)
	assert(#calls == 2 and calls[2][1] == "CHEER" and calls[2][2] == "Ich",
		"cheers after combat, at the own name so not at the current target")
	now = now + 100
	Emote("Ida begrüßt Euch mit einem herzlichen Hallo!", "Ida", "Player-1-IDA")
	assert(#calls == 3 and calls[3][1] == "HELLO" and calls[3][2] == "Ida", "greeted: says hello back to the sender")
	now = now + 10
	Emote("Ida winkt Euch zu.", "Ida", "Player-1-IDA")
	assert(#calls == 3, "one reply per player within 30 s, whether wave or greeting")
	auto.db.waveBack = false
	now = now + 100
	Emote("Hans winkt Euch zu.", "Hans", "Player-1-HANS")
	assert(#calls == 3, "option off: no wave back")
	Emote("Hans begrüßt Euch herzlich.", "Hans", "Player-1-HANS")
	assert(#calls == 4 and calls[4][1] == "HELLO", "the greeting has its own option")
	auto.db.waveBack = true
	auto.db.greetBack = false
	now = now + 100
	Emote("Jana begrüßt Euch herzlich.", "Jana", "Player-1-JANA")
	assert(#calls == 4, "option off: no hello back")
	auto.db.greetBack = true
	GetTime, InCombatLockdown, UnitGUID, C_ChatInfo.PerformEmote, GetLocale, UnitName = unpack(saved)
	voice.Silence = savedSilence
	auto:Apply()
	print("auto emotes OK")
end)()
