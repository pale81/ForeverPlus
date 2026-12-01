-- Combat buff recommendations: UNIT_STATS and UNIT_ATTACK_POWER fire all through a fight. They must not choose the
-- buff anew and scan every action button each time; a stat change before the pull counts at the pull.
(function()
	local visuals = ns:GetModule("Visuals")
	local oldClass, oldTree, oldCombat = UnitClass, ns.TalentTreeOf, InCombatLockdown
	local oldSpellbook, oldAuras, oldEvents = C_SpellBook, C_UnitAuras, C_EventUtils
	local oldName, oldAction, oldUsable = C_Spell.GetSpellName, GetActionInfo, C_ActionBar.IsUsableAction
	local oldButtons, oldOption = ActionBarButtonEventsFrame.frames, visuals.db.combatBuffRecommendation
	local combat, choices, scans = false, 0, 0
	local names = { [324] = "Lightning Shield", [408510] = "Water Shield" }
	local buttons = { CreateFrame("Button"), CreateFrame("Button") }
	buttons[1].action, buttons[2].action = 1, 2
	ActionBarButtonEventsFrame.frames = buttons
	UnitClass = function() return "SHAMAN", "SHAMAN" end
	ns.TalentTreeOf = function()
		choices = choices + 1
		return nil, nil, 2
	end
	InCombatLockdown = function() return combat end
	C_Spell.GetSpellName = function(id) return names[id] end
	GetActionInfo = function(slot)
		scans = scans + 1
		return "spell", slot == 1 and 324 or 408510
	end
	C_ActionBar.IsUsableAction = function() return true end
	C_SpellBook = { IsSpellKnown = function(id) return id == 324 end, FindSpellBookSlotForSpell = function() end }
	C_EventUtils = { IsEventValid = function() return true end }
	C_UnitAuras = {
		GetAuraDataBySpellName = function() return nil end,
		GetUnitAuraInstanceIDs = function() return {} end,
	}
	local updateWatch = uv(visuals.OnLogin, "UpdateCombatBuffWatch")
	local glows = uv(uv(updateWatch, "UpdateCombatBuffHighlights"), "recommendationGlows")
	local function Lit(slot) return glows[buttons[slot]] and glows[buttons[slot]]:IsShown() end
	local function Fire(event)
		local watcher = uv(updateWatch, "combatBuffWatch")
		watcher.scripts.OnEvent(watcher, event, "player")
	end
	visuals.db.combatBuffRecommendation = true
	visuals:OnOptionChanged("combatBuffRecommendation")
	combat = true
	Fire("PLAYER_REGEN_DISABLED")
	assert(Lit(1) and not Lit(2), "Lightning Shield is recommended in the fight")
	choices, scans = 0, 0
	for _ = 1, 20 do
		Fire("UNIT_STATS")
		Fire("UNIT_ATTACK_POWER")
	end
	assert(choices == 0 and scans == 0,
		"stat changes in combat neither choose anew nor scan the buttons: " .. choices .. " / " .. scans)
	assert(Lit(1), "the recommendation stays")

	combat = false
	Fire("PLAYER_REGEN_ENABLED")
	choices = 0
	Fire("UNIT_STATS")
	assert(choices == 0, "a stat change out of combat waits for the pull")
	combat = true
	Fire("PLAYER_REGEN_DISABLED")
	assert(choices == 1 and Lit(1), "the pull after a stat change chooses once")
	combat = false
	Fire("PLAYER_REGEN_ENABLED")
	choices = 0
	combat = true
	Fire("PLAYER_REGEN_DISABLED")
	assert(choices == 0, "a pull without a stat change keeps the choice")
	Fire("SPELLS_CHANGED")
	assert(choices == 1, "new spells still choose anew at once")

	combat = false
	visuals.db.combatBuffRecommendation = false
	visuals:OnOptionChanged("combatBuffRecommendation")
	UnitClass, ns.TalentTreeOf, InCombatLockdown = oldClass, oldTree, oldCombat
	C_SpellBook, C_UnitAuras, C_EventUtils = oldSpellbook, oldAuras, oldEvents
	C_Spell.GetSpellName, GetActionInfo, C_ActionBar.IsUsableAction = oldName, oldAction, oldUsable
	ActionBarButtonEventsFrame.frames, visuals.db.combatBuffRecommendation = oldButtons, oldOption
	print("combat buff recommendations ignore stat events OK")
end)()
