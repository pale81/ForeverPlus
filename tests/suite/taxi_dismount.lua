-- TaxiDismount: dismount when the flight map opens, but never in combat, in the air or on a secret answer.
(function()
	local mod = ns:GetModule("TaxiDismount")
	assert(mod, "TaxiDismount module loaded")
	assert(mod.db.enabled == true, "default: dismount at the flight master")
	for _, opt in ipairs(mod.options) do
		assert(opt.new == true, "TaxiDismount option marked new: " .. opt.key)
	end

	local handlers = {}
	local function Capture(fn)
		WithMocks({
			{ mod, "RegisterEvent", function(_, event, handler) handlers[event] = handler end },
			{ mod, "UnregisterEvent", function(_, event) handlers[event] = nil end },
		}, fn)
	end

	local SECRET = {}
	local state = { mounted = true, lockdown = false, combat = false, flying = false }
	local dismounts = 0
	local function Run(fn)
		WithMocks({
			issecretvalue = function(value) return value == SECRET end,
			IsMounted = function() return state.mounted end,
			InCombatLockdown = function() return state.lockdown end,
			UnitAffectingCombat = function() return state.combat end,
			IsFlying = function() return state.flying end,
			Dismount = function() dismounts = dismounts + 1 end,
		}, fn)
	end

	Run(function()
		Capture(function() mod:Apply() end)
		assert(handlers.TAXIMAP_OPENED, "flight map watched while enabled")

		handlers.TAXIMAP_OPENED(mod, "TAXIMAP_OPENED", 1)
		assert(dismounts == 1, "mounted at the flight map: dismounted")

		state.mounted = false
		handlers.TAXIMAP_OPENED(mod, "TAXIMAP_OPENED", 1)
		assert(dismounts == 1, "not mounted (or only shapeshifted): nothing done")
		state.mounted = SECRET
		assert(mod.ShouldDismount() == false, "secret mount state: stay mounted")
		state.mounted = true

		for _, case in ipairs({
			{ "lockdown", true, "combat lockdown" },
			{ "combat", true, "player in combat" },
			{ "combat", SECRET, "secret combat state" },
			{ "flying", true, "in the air" },
			{ "flying", SECRET, "secret flying state" },
		}) do
			local key, value, label = case[1], case[2], case[3]
			local saved = state[key]
			state[key] = value
			handlers.TAXIMAP_OPENED(mod, "TAXIMAP_OPENED", 1)
			assert(dismounts == 1, label .. ": stay mounted")
			state[key] = saved
		end

		mod.db.enabled = false
		Capture(function() mod:OnOptionChanged() end)
		assert(handlers.TAXIMAP_OPENED == nil, "option off: flight map no longer watched")
	end)
	mod.db.enabled = true
	print("TaxiDismount OK")
end)()
