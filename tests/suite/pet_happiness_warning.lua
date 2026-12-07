-- PetHappiness: a hunter is warned once when the pet becomes unhappy (optionally at "content"),
-- again only after the pet was happier in between; in combat the warning waits for the end of combat.
(function()
	local mod = ns:GetModule("PetHappiness")
	local L = ns.L
	assert(mod, "PetHappiness module loaded")
	assert(mod.db.warn == true and mod.db.warnContent == false and mod.db.sound == true and mod.db.soundChoice == "warning",
		"defaults: warn at unhappy with the raid warning sound, no early warning")
	for _, opt in ipairs(mod.options) do
		assert(opt.key == nil or opt.new == true, "PetHappiness option marked new: " .. tostring(opt.key))
	end

	local U, C, H = mod.UNHAPPY, mod.CONTENT, mod.HAPPY
	local SECRET = {}

	-- Level: only readable 1..3.
	WithMocks({ issecretvalue = function(value) return value == SECRET end }, function()
		assert(mod.Level(1) == U and mod.Level(3) == H, "levels 1..3 readable")
		assert(mod.Level(SECRET) == nil, "secret happiness unknown")
		assert(mod.Level(nil) == nil and mod.Level(0) == nil and mod.Level(4) == nil, "no pet or odd value unknown")
	end)

	-- Decide: warn on the way down, once per level, re-arm when above the threshold again.
	assert(mod.Decide(H, nil, false) == nil, "happy: nothing")
	assert(mod.Decide(C, nil, false) == nil, "content without early warning: nothing")
	assert(mod.Decide(U, nil, false) == "warn", "unhappy: warn")
	assert(mod.Decide(U, U, false) == nil, "still unhappy: no repeat")
	assert(mod.Decide(C, U, false) == "rearm", "content again: re-armed")
	assert(mod.Decide(nil, U, false) == nil, "no pet or secret: keep state")
	assert(mod.Decide(C, nil, true) == "warn", "early warning at content")
	assert(mod.Decide(C, C, true) == nil, "content again: no repeat")
	assert(mod.Decide(U, C, true) == "warn", "early warning: warn again at unhappy")
	assert(mod.Decide(H, C, true) == "rearm", "happy again: re-armed")

	-- Message: with the damage the client reports, without a secret or missing one.
	WithMocks({ issecretvalue = function(value) return value == SECRET end }, function()
		local text = mod.Message(U, 75)
		assert(text:find(L.PETHAPPY_UNHAPPY, 1, true) and text:find("75", 1, true), "unhappy message with damage")
		assert(mod.Message(C, SECRET) == L.PETHAPPY_CONTENT, "secret damage left out")
		assert(mod.Message(U, nil) == L.PETHAPPY_UNHAPPY, "missing damage left out")
	end)

	-- Events: only for hunters with a hunter pet; combat defers the warning.
	local handlers, printed, warnings, sounds = {}, {}, {}, {}
	local game = { class = "HUNTER", hasUI = true, hunterPet = true, happiness = H, damage = 125,
		lockdown = false, combat = false }
	local function Fire(event, ...)
		local fn = handlers[event]
		if fn then fn(mod, event, ...) end
	end
	local function Run(fn)
		mod.state.warned = nil
		WithMocks({
			issecretvalue = function(value) return value == SECRET end,
			UnitClass = function() return "Jäger", game.class end,
			HasPetUI = function() return game.hasUI, game.hunterPet end,
			C_PetInfo = { GetPetHappiness = function() return game.happiness, game.damage, 0 end },
			InCombatLockdown = function() return game.lockdown end,
			UnitAffectingCombat = function() return game.combat end,
			UIErrorsFrame = { AddExternalWarningMessage = function(_, text) warnings[#warnings + 1] = text end },
			C_Timer = { After = function(_, f) f() end },
		}, function()
			WithMocks({
				{ mod, "RegisterEvent", function(_, event, handler) handlers[event] = handler end },
				{ mod, "UnregisterEvent", function(_, event) handlers[event] = nil end },
				{ ns, "Print", function(msg) printed[#printed + 1] = msg end },
				{ ns.AlertSounds, "PlayWarning", function(choice) sounds[#sounds + 1] = choice end },
			}, fn)
		end)
	end

	Run(function()
		mod:Apply()
		assert(handlers.UNIT_HAPPINESS and handlers.UNIT_PET, "hunter: events registered")
		assert(#printed == 0, "happy pet at login: no warning")

		game.happiness = U
		game.damage = 75
		Fire("UNIT_HAPPINESS", "target")
		assert(#printed == 0, "other units ignored")
		Fire("UNIT_HAPPINESS", SECRET)
		assert(#printed == 0, "secret unit ignored")
		Fire("UNIT_HAPPINESS", "pet")
		assert(#printed == 1 and printed[1]:find("75", 1, true), "unhappy: one warning with damage")
		assert(#warnings == 1 and #sounds == 1 and sounds[1] == "warning", "screen warning and sound")
		Fire("UNIT_HAPPINESS", "pet")
		Fire("UNIT_PET", "player")
		assert(#printed == 1, "no repeat while unhappy, also after resummoning")

		game.happiness = SECRET
		Fire("UNIT_HAPPINESS", "pet")
		assert(#printed == 1 and mod.state.warned == U, "secret happiness changes nothing")

		-- Fed, then unhappy again during combat: waits, then warns after combat.
		game.happiness = C
		Fire("UNIT_HAPPINESS", "pet")
		assert(mod.state.warned == nil, "content again: re-armed")
		game.happiness = U
		game.combat = true
		Fire("UNIT_HAPPINESS", "pet")
		assert(#printed == 1 and handlers.PLAYER_REGEN_ENABLED, "in combat: deferred")
		game.combat = SECRET
		Fire("UNIT_HAPPINESS", "pet")
		assert(#printed == 1, "secret combat flag counts as combat")
		game.combat = false
		Fire("PLAYER_REGEN_ENABLED")
		assert(#printed == 2 and handlers.PLAYER_REGEN_ENABLED == nil, "after combat: warned once")

		-- Fed during combat: no late warning.
		game.happiness = H
		Fire("UNIT_HAPPINESS", "pet")
		game.happiness = U
		game.lockdown = true
		Fire("UNIT_HAPPINESS", "pet")
		game.happiness = C
		game.lockdown = false
		Fire("PLAYER_REGEN_ENABLED")
		assert(#printed == 2, "fed in combat: nothing after combat")

		-- Sound off: warning without sound.
		game.happiness = U
		mod.db.sound = false
		Fire("UNIT_HAPPINESS", "pet")
		assert(#printed == 3 and #sounds == 2, "sound option respected")
		mod.db.sound = true

		-- Early warning at content.
		mod.db.warnContent = true
		mod:OnOptionChanged("warnContent", true)
		assert(#printed == 4 and printed[4]:find(L.PETHAPPY_UNHAPPY, 1, true), "option change re-arms and checks")
		game.happiness = H
		Fire("UNIT_HAPPINESS", "pet")
		game.happiness = C
		Fire("UNIT_HAPPINESS", "pet")
		assert(#printed == 5 and printed[5]:find(L.PETHAPPY_CONTENT, 1, true), "early warning at content")
		mod.db.warnContent = false

		-- Warlock demon or no pet: nothing.
		mod.state.warned = nil
		game.happiness = U
		game.hunterPet = false
		Fire("UNIT_PET", "player")
		assert(#printed == 5, "no hunter pet: no warning")
		game.hunterPet = true

		-- Option off: events gone.
		mod.db.warn = false
		mod:OnOptionChanged("warn", false)
		assert(handlers.UNIT_HAPPINESS == nil and handlers.UNIT_PET == nil, "option off: events unregistered")
		mod.db.warn = true

		-- Other classes never listen.
		game.class = "WARLOCK"
		mod:Apply()
		assert(handlers.UNIT_HAPPINESS == nil, "non-hunter: no events")
		game.class = "HUNTER"
	end)
	mod.state.warned = nil
end)()
