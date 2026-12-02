-- Buff reminders of a Paladin or Shaman: the advisor's choice costs several milliseconds to read. It is read anew
-- when stats, talents, gear or the group change, not on every aura or target change.
(function()
	local P = ns.BuffsPrivate
	assert(P.events, "the buff reminders listen to events")
	local onEvent = P.events.scripts.OnEvent
	local update = uv(P.RequestUpdate, "Update")
	local savedInvalidate, savedClass, savedLockdown = ns.BuffAdvisor.Invalidate, P.playerClass, InCombatLockdown
	local invalidated = 0
	ns.BuffAdvisor.Invalidate = function() invalidated = invalidated + 1 end
	InCombatLockdown = function() return false end
	P.playerClass = "PALADIN"
	for _, event in ipairs({ "UNIT_AURA", "PLAYER_TARGET_CHANGED", "UPDATE_BINDINGS", "PLAYER_UPDATE_RESTING" }) do
		onEvent(P.events, event, "player")
		update()
	end
	assert(invalidated == 0, "auras and targets keep the advisor's choice: " .. invalidated)
	for _, event in ipairs({ "UNIT_STATS", "PLAYER_EQUIPMENT_CHANGED", "TRAIT_CONFIG_UPDATED", "GROUP_ROSTER_UPDATE" }) do
		invalidated = 0
		onEvent(P.events, event, "player")
		assert(invalidated >= 1, event .. " reads the advisor anew")
	end
	P.playerClass = "MAGE"
	invalidated = 0
	onEvent(P.events, "UNIT_STATS", "player")
	assert(invalidated == 0, "other classes do not use the advisor")
	ns.BuffAdvisor.Invalidate, P.playerClass, InCombatLockdown = savedInvalidate, savedClass, savedLockdown
	update()
	print("buff advisor read on changes only OK")
end)()
