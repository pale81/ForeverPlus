-- AutoAccept: resurrection, summons, invites from friends and guild, declined duels. Each request is only
-- answered where Blizzard's own dialog would offer the same choice, and never on a secret or unknown answer.
(function()
	local mod = ns:GetModule("AutoAccept")
	assert(mod, "AutoAccept module loaded")
	assert(mod.db.resurrect == true and mod.db.summon == true and mod.db.invite == true and mod.db.declineDuels == false,
		"defaults: accept resurrection, summons and trusted invites; duels untouched")
	for _, opt in ipairs(mod.options) do
		assert(opt.new == true, "AutoAccept option marked new: " .. opt.key)
	end

	-- Capture the handlers Apply registers.
	local handlers = {}
	local function Capture(fn)
		WithMocks({
			{ mod, "RegisterEvent", function(_, event, handler) handlers[event] = handler end },
			{ mod, "UnregisterEvent", function(_, event) handlers[event] = nil end },
		}, fn)
	end

	local SECRET = {}
	local calls, printed = {}, {}
	local function Count(name)
		return function() calls[name] = (calls[name] or 0) + 1 end
	end
	local state = {
		hardcore = false, encounter = false, combat = {}, lockdown = false, canTeleport = true,
		summoner = "Hexer", timeLeft = 60, reason = 0, skipStart = false,
		friends = {}, bnet = {}, guild = {}, removesQueue = false, inGroup = false,
	}
	local function Run(fn)
		WithMocks({
			issecretvalue = function(value) return value == SECRET end,
			C_GameRules = { IsHardcoreActive = function() return state.hardcore end },
			IsEncounterInProgress = function() return state.encounter end,
			UnitAffectingCombat = function(unit) return state.combat[unit] or false end,
			InCombatLockdown = function() return state.lockdown end,
			PlayerCanTeleport = function() return state.canTeleport end,
			Enum = { SummonReason = { Scenario = 1 } },
			C_SummonInfo = {
				GetSummonConfirmSummoner = function() return state.summoner end,
				GetSummonConfirmTimeLeft = function() return state.timeLeft end,
				GetSummonConfirmAreaName = function() return "Ironforge" end,
				GetSummonReason = function() return state.reason end,
				IsSummonSkippingStartExperience = function() return state.skipStart end,
				ConfirmSummon = Count("ConfirmSummon"),
			},
			C_FriendList = { IsFriend = function(guid) return state.friends[guid] or false end },
			C_BattleNet = { GetGameAccountInfoByGUID = function(guid) return state.bnet[guid] and {} or nil end },
			IsGuildMember = function(guid) return state.guild[guid] or false end,
			WillAcceptInviteRemoveQueues = function() return state.removesQueue end,
			IsInGroup = function() return state.inGroup end,
			AcceptResurrect = Count("AcceptResurrect"),
			AcceptGroup = Count("AcceptGroup"),
			CancelDuel = Count("CancelDuel"),
			StaticPopup_Hide = function(which) calls["hide:" .. which] = (calls["hide:" .. which] or 0) + 1 end,
			C_Timer = { After = function(_, fn) fn() end },
		}, function()
			WithMocks({ { ns, "Print", function(msg, ...) printed[#printed + 1] = msg:format(...) end } }, fn)
		end)
	end

	Run(function()
		-- Resurrection
		assert(mod.ShouldAcceptResurrect("Priesterin") == true, "ordinary resurrection accepted")
		state.combat["Druide"] = true
		assert(mod.ShouldAcceptResurrect("Druide") == false, "combat resurrection left to the player")
		state.combat["Druide"] = SECRET
		assert(mod.ShouldAcceptResurrect("Druide") == false, "secret combat state: no guess")
		state.encounter = true
		assert(mod.ShouldAcceptResurrect("Priesterin") == false, "no resurrection during a boss encounter")
		state.encounter = false
		state.hardcore = true
		assert(mod.ShouldAcceptResurrect("Priesterin") == false, "never in hardcore")
		state.hardcore = SECRET
		assert(mod.ShouldAcceptResurrect("Priesterin") == false, "secret hardcore flag counts as hardcore")
		state.hardcore = false

		-- Summon
		assert(mod.SummonDecision() == "yes", "ordinary summon accepted")
		state.lockdown = true
		assert(mod.SummonDecision() == "wait", "in combat: wait for the end of combat")
		state.lockdown = false
		state.combat.player = SECRET
		assert(mod.SummonDecision() == "wait", "secret combat state waits")
		state.combat.player = nil
		state.canTeleport = false
		assert(mod.SummonDecision() == "no", "no teleport possible: dialog stays")
		state.canTeleport = true
		state.reason = 1
		assert(mod.SummonDecision() == "no", "scenario summon stays with the dialog")
		state.reason = 0
		state.skipStart = true
		assert(mod.SummonDecision() == "no", "starting area skip stays with the dialog")
		state.skipStart = false
		state.timeLeft = 0
		assert(mod.SummonDecision() == "no", "expired summon ignored")
		state.timeLeft = 60

		-- Invites
		state.friends["G-1"], state.bnet["G-2"], state.guild["G-3"] = true, true, true
		assert(mod.ShouldAcceptInvite(false, false, false, "G-1") == true, "friend accepted")
		assert(mod.ShouldAcceptInvite(false, false, false, "G-2") == true, "Battle.net friend accepted")
		assert(mod.ShouldAcceptInvite(false, false, false, "G-3") == true, "guild member accepted")
		assert(mod.ShouldAcceptInvite(false, false, false, "G-9") == false, "stranger left to the player")
		assert(mod.ShouldAcceptInvite(false, false, false, nil) == false, "unknown inviter left to the player")
		assert(mod.ShouldAcceptInvite(true, false, false, "G-1") == false, "role choice stays with the dialog")
		assert(mod.ShouldAcceptInvite(false, false, false, "G-1", true) == false, "quest session stays with the dialog")
		state.removesQueue = true
		assert(mod.ShouldAcceptInvite(false, false, false, "G-1") == false, "invite that ends a queue stays with the dialog")
		state.removesQueue = false

		-- Events, all options on
		mod.db.declineDuels = true
		Capture(function() mod:Apply() end)
		assert(handlers.RESURRECT_REQUEST and handlers.CONFIRM_SUMMON and handlers.PARTY_INVITE_REQUEST
			and handlers.DUEL_REQUESTED and handlers.DUEL_TO_THE_DEATH_REQUESTED, "all requests handled")

		handlers.RESURRECT_REQUEST(mod, "RESURRECT_REQUEST", "Priesterin")
		assert(calls.AcceptResurrect == 1 and printed[#printed]:find("Priesterin", 1, true), "resurrection accepted and reported")

		Capture(function()
			state.lockdown = true
			handlers.CONFIRM_SUMMON(mod, "CONFIRM_SUMMON")
			assert(not calls.ConfirmSummon and handlers.PLAYER_REGEN_ENABLED, "summon in combat waits for combat end")
			state.lockdown = false
			handlers.PLAYER_REGEN_ENABLED(mod, "PLAYER_REGEN_ENABLED")
		end)
		assert(calls.ConfirmSummon == 1 and calls["hide:CONFIRM_SUMMON"] == 1, "summon accepted after combat, dialog closed")
		assert(handlers.PLAYER_REGEN_ENABLED == nil, "combat end no longer watched")

		Capture(function()
			handlers.PARTY_INVITE_REQUEST(mod, "PARTY_INVITE_REQUEST", "Gildi", false, false, false, false, false, false, "G-3", false)
			assert(calls.AcceptGroup == 1 and handlers.GROUP_ROSTER_UPDATE, "trusted invite accepted")
			assert(not calls["hide:PARTY_INVITE"], "dialog stays until the group exists (hiding it earlier declines)")
			handlers.GROUP_ROSTER_UPDATE(mod, "GROUP_ROSTER_UPDATE")
			assert(not calls["hide:PARTY_INVITE"], "not yet in a group")
			state.inGroup = true
			handlers.GROUP_ROSTER_UPDATE(mod, "GROUP_ROSTER_UPDATE")
			assert(calls["hide:PARTY_INVITE"] == 1 and handlers.GROUP_ROSTER_UPDATE == nil, "dialog closed once in the group")
			handlers.PARTY_INVITE_REQUEST(mod, "PARTY_INVITE_REQUEST", "Fremder", false, false, false, false, false, false, "G-9", false)
			assert(calls.AcceptGroup == 1 and handlers.GROUP_ROSTER_UPDATE == nil, "stranger not accepted")
		end)

		handlers.DUEL_REQUESTED(mod, "DUEL_REQUESTED", "Raufbold")
		handlers.DUEL_TO_THE_DEATH_REQUESTED(mod, "DUEL_TO_THE_DEATH_REQUESTED", "Raufbold")
		assert(calls.CancelDuel == 2 and calls["hide:DUEL_REQUESTED"] == 1 and calls["hide:DUEL_TO_THE_DEATH_REQUESTED"] == 1,
			"both duel kinds declined and their dialogs closed")

		-- Options off: nothing stays registered.
		mod.db.resurrect, mod.db.summon, mod.db.invite, mod.db.declineDuels = false, false, false, false
		Capture(function() mod:Apply() end)
		assert(next(handlers) == nil, "all options off: no handlers left")
	end)
	mod.db.resurrect, mod.db.summon, mod.db.invite, mod.db.declineDuels = true, true, true, false
	print("AutoAccept OK")
end)()
