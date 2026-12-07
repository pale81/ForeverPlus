-- Automatic emotes: the WAVE texts of the client are recognised, waves back respect the cooldowns.
(function()
	local auto = ns:GetModule("AutoEmotes")
	local atYou = auto.Pattern("%s winkt Euch zu.")
	assert(("Bob winkt Euch zu."):match(atYou) == "Bob", "the name is captured")
	assert(not ("Bob winkt Euch zu!"):match(atYou), "the dot is literal")
	assert(("Bob-Realm waves at you."):match(auto.Pattern("%s waves at you.")) == "Bob-Realm", "a dash in the name")

	local savedLocale = GetLocale
	GetLocale = function() return "deDE" end
	auto:Apply()
	local kind, name = auto.MatchWave("Bob winkt Euch zu.")
	assert(kind == "atYou" and name == "Bob", "someone waves at the player")
	kind, name = auto.MatchWave("Ihr winkt Bob zu.")
	assert(kind == "youAt" and name == "Bob", "the player waves at someone")
	assert(auto.MatchWave("Bob winkt.") == nil, "a wave without target is no reason to wave back")
	assert(auto.MatchWave("Bob jubelt Euch zu.") == nil, "other emotes are ignored")
	assert(auto.MatchWave(nil) == nil, "no text, no match")

	GetLocale = function() return "frFR" end
	auto:Apply()
	assert(auto.MatchWave("Bob winkt Euch zu.") == nil, "unknown client language: no recognition")
	GetLocale = savedLocale
	auto:Apply()

	assert(auto.TakeWaveBack("Carla", 1000), "first wave back")
	assert(not auto.TakeWaveBack("Dora", 1003), "5 s between any two waves back")
	assert(auto.TakeWaveBack("Dora", 1006), "after 5 s another player")
	assert(not auto.TakeWaveBack("Carla", 1020), "30 s per player")
	assert(auto.TakeWaveBack("Carla", 1031), "after 30 s the same player again")

	-- The event handlers: a wave at the player is answered with a targeted WAVE, the own wave blocks a reply.
	local onText, onLevel = upvalue(auto.Apply, "OnTextEmote"), upvalue(auto.Apply, "OnLevelUp")
	local saved = { GetTime, InCombatLockdown, UnitGUID, C_ChatInfo.PerformEmote, GetLocale }
	local calls, now, combat = {}, 5000, false
	GetTime = function() return now end
	InCombatLockdown = function() return combat end
	UnitGUID = function() return "Player-1-ME" end
	GetLocale = function() return "deDE" end
	C_ChatInfo.PerformEmote = function(token, target, suppress)
		calls[#calls + 1] = { token, target, suppress }
		return false
	end
	auto:Apply()
	local function Emote(text, sender, guid)
		onText(auto, "CHAT_MSG_TEXT_EMOTE", text, sender, "", "", "", "", 0, 0, "", 0, 0, guid)
	end
	Emote("Erik winkt Euch zu.", "Erik-Realm", "Player-1-ERIK")
	assert(#calls == 1 and calls[1][1] == "WAVE" and calls[1][2] == "Erik-Realm" and calls[1][3] == true,
		"waves back at the sender, move errors suppressed")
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
	assert(#calls == 2 and calls[2][1] == "CHEER", "cheers after combat")
	auto.db.waveBack = false
	now = now + 100
	Emote("Hans winkt Euch zu.", "Hans", "Player-1-HANS")
	assert(#calls == 2, "option off: no wave back")
	auto.db.waveBack = true
	GetTime, InCombatLockdown, UnitGUID, C_ChatInfo.PerformEmote, GetLocale = unpack(saved)
	auto:Apply()
	print("auto emotes OK")
end)()
