-- SoloParty: shared-target suppression in parties and raids (including pets, dead members and secret values).
(function()
	local solo = ns:GetModule("SoloParty")
	local combat = ns:GetModule("CombatText")
	local savedGlobals = {
		IsInGroup = rawget(_G, "IsInGroup"),
		IsInRaid = rawget(_G, "IsInRaid"),
		GetNumGroupMembers = rawget(_G, "GetNumGroupMembers"),
		GetNumSubgroupMembers = rawget(_G, "GetNumSubgroupMembers"),
		UnitExists = rawget(_G, "UnitExists"),
		UnitIsUnit = rawget(_G, "UnitIsUnit"),
		UnitIsDeadOrGhost = rawget(_G, "UnitIsDeadOrGhost"),
		UnitCanAttack = rawget(_G, "UnitCanAttack"),
		UnitThreatSituation = rawget(_G, "UnitThreatSituation"),
		PlaySoundFile = rawget(_G, "PlaySoundFile"),
		issecretvalue = rawget(_G, "issecretvalue"),
	}
	local savedDB = {
		enabled = solo.db.enabled,
		criticals = solo.db.criticals,
		bloody = solo.db.bloody,
		critOwnTarget = solo.db.critOwnTarget,
		sounds = solo.db.sounds,
		critSound = solo.db.critSound,
		effects = solo.db.effects,
		combatEnabled = combat.db.enabled,
	}

	assert(solo.db.critOwnTarget == true, "shared-target filtering defaults to on")
	local ownTargetOption
	for _, opt in ipairs(solo.options) do
		if opt.key == "critOwnTarget" then
			ownTargetOption = opt
			break
		end
	end
	assert(ownTargetOption and ownTargetOption.new == true and ownTargetOption.parent == "criticals",
		"critOwnTarget option is registered under criticals with the new badge")

	local inGroup, inRaid, raidSize, partySize = false, false, 0, 0
	local existing, sameTarget, deadUnits, playerUnits = {}, {}, {}, {}
	local secretValue = {}
	issecretvalue = function(v) return v == secretValue end
	IsInGroup = function() return inGroup end
	IsInRaid = function() return inRaid end
	GetNumGroupMembers = function() return raidSize end
	GetNumSubgroupMembers = function() return partySize end
	UnitExists = function(u) return existing[u] or false end
	UnitIsDeadOrGhost = function(u) return deadUnits[u] or false end
	UnitCanAttack = function() return true end
	UnitThreatSituation = function() return 1 end
	UnitIsUnit = function(a, b)
		if b == "player" then
			return playerUnits[a] or false
		end
		if b == "target" then
			return sameTarget[a] or false
		end
		return false
	end

	local hits = 0
	PlaySoundFile = function()
		hits = hits + 1
		return true
	end

	local eventFrame = uv(ns.RegisterEvent, "eventFrame")
	local function FireCrit(amount)
		eventFrame:GetScript("OnEvent")(eventFrame, "UNIT_COMBAT", "target", "WOUND", "CRITICAL", amount or 1500)
	end

	combat.db.enabled = false
	solo.db.sounds, solo.db.critSound, solo.db.effects = true, true, false
	solo.db.criticals, solo.db.bloody, solo.db.critOwnTarget = true, true, true
	solo.db.enabled = true
	solo:OnOptionChanged("enabled")

	-- Solo: criticals show normally.
	FireCrit(1500)
	assert(hits == 1, "solo Bloody crit shows")

	-- Party: no member targets the current target -> critical shows.
	inGroup, inRaid, partySize = true, false, 2
	existing = { party1target = true }
	sameTarget = { party1target = false }
	FireCrit(1600)
	assert(hits == 2, "party crit shows when no group member shares the target")

	-- Party: another member targets the same enemy -> critical suppressed.
	existing.party2target = true
	sameTarget.party2target = true
	FireCrit(1700)
	assert(hits == 2, "party crit is suppressed when a living party member shares the target")

	-- Party: dead member still targeting the enemy does not suppress the player's own crit.
	deadUnits.party2 = true
	FireCrit(1800)
	assert(hits == 3, "a dead party member targeting the enemy does not suppress the crit")
	deadUnits.party2 = false
	sameTarget.party2target = false

	-- Party: a party member's pet targeting the enemy suppresses the crit.
	existing.partypet1target = true
	sameTarget.partypet1target = true
	FireCrit(1900)
	assert(hits == 3, "a party pet targeting the same enemy suppresses the crit")

	-- Preview always works even while a party member shares the target.
	solo.PreviewBloody()
	assert(hits == 4, "Bloody preview is unaffected by group target suppression")

	-- Turning the option off lets shared-target crits through without resetting the module.
	ns.SetOption("SoloParty", "critOwnTarget", false)
	FireCrit(2000)
	assert(hits == 5, "disabling critOwnTarget allows shared-target crits again")
	ns.SetOption("SoloParty", "critOwnTarget", true)

	-- Raid: the player's own raid slot and pet do not suppress their own crits.
	inGroup, inRaid, raidSize = true, true, 3
	existing = { raid2target = true, raidpet2target = true }
	playerUnits = { raid2 = true }
	sameTarget = { raid2target = true, raidpet2target = true }
	deadUnits = {}
	FireCrit(2100)
	assert(hits == 6, "player's own raid slot and pet do not suppress their own crits")

	-- Raid: another raid member sharing the target suppresses the crit.
	existing.raid3target = true
	sameTarget.raid3target = true
	FireCrit(2200)
	assert(hits == 6, "another raid member targeting the same enemy suppresses the crit")
	sameTarget.raid3target = false

	-- Raid: another raid member's pet sharing the target suppresses the crit.
	existing.raidpet1target = true
	sameTarget.raidpet1target = true
	FireCrit(2300)
	assert(hits == 6, "another raid member's pet targeting the same enemy suppresses the crit")

	-- Secret values: restricted UnitIsUnit/UnitExists/UnitIsDeadOrGhost never error.
	inGroup, inRaid, partySize = true, false, 1
	existing = { party1target = true }
	sameTarget = { party1target = secretValue }
	deadUnits = { party1 = secretValue }
	FireCrit(2400)
	assert(hits == 6, "secret target comparison suppresses safely without error")

	existing = { party1target = secretValue }
	sameTarget = { party1target = true }
	FireCrit(2500)
	assert(hits == 7, "secret UnitExists is treated as non-matching without error")

	inGroup, inRaid, raidSize = true, true, 1
	existing = { raid1target = true }
	playerUnits = { raid1 = secretValue }
	sameTarget = { raid1target = true }
	deadUnits = {}
	FireCrit(2600)
	assert(hits == 8, "secret raid self-check skips safely instead of matching self")

	-- Restore state cleanly.
	solo.db.enabled = savedDB.enabled
	solo.db.criticals = savedDB.criticals
	solo.db.bloody = savedDB.bloody
	solo.db.critOwnTarget = savedDB.critOwnTarget
	solo.db.sounds = savedDB.sounds
	solo.db.critSound = savedDB.critSound
	solo.db.effects = savedDB.effects
	solo:OnOptionChanged("enabled")
	combat.db.enabled = savedDB.combatEnabled
	for key, value in pairs(savedGlobals) do
		_G[key] = value
	end
	print("solo party group crits OK")
end)()
