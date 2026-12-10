-- RP nameplate names hide the quest marks on nameplates (quest unit "!" and dungeon offer mark) and restores them.
(function()
	local quests, roleplay = ns:GetModule("Quests"), ns:GetModule("Roleplay")
	assert(roleplay.defaults.hideQuestPlateIcons == true, "RP mode hides nameplate quest marks by default")
	local found
	for _, opt in ipairs(roleplay.options) do
		if opt.key == "hideQuestPlateIcons" then found = opt end
	end
	assert(found and found.parent == "unknownNames" and found.new == true, "option sits under RP names with the NEW badge")
	local inMode
	for _, feature in ipairs(ns.PortraitModes.FEATURES or {}) do
		for _, sub in ipairs(feature.key == "rpProfiles" and feature.subOptions or {}) do
			if sub.key == "hideQuestPlateIcons" then inMode = sub end
		end
	end
	assert(inMode and inMode.module == "Roleplay", "RP portrait mode lists the option")

	local saved = { C_NamePlate, UnitGUID, UnitCanAttack, UnitIsPlayer, ns.IsPlateHidden,
		C_QuestLog.UnitIsRelatedToActiveQuest, C_TooltipInfo.GetUnit,
		quests.db.nameplateIcons, quests.db.questMobArrow, roleplay.db.enabled, roleplay.db.hideQuestPlateIcons,
		roleplay.db.unknownNames }
	local plate = CreateFrame("Frame")
	plate.unitToken = "nameplate1"
	plate.IsForbidden = function() return false end
	C_NamePlate = {
		GetNamePlates = function() return { plate } end,
		GetNamePlateForUnit = function() return plate end,
	}
	UnitGUID = function() return "Creature-0-0-0-0-1267-1" end
	UnitCanAttack = function() return false end
	UnitIsPlayer = function() return false end
	ns.IsPlateHidden = function() return false end
	C_QuestLog.UnitIsRelatedToActiveQuest = function() return true end
	C_TooltipInfo.GetUnit = function() return { lines = {} } end
	quests.db.nameplateIcons, quests.db.questMobArrow = true, false
	local markers = ns.QuestsPrivate.markers

	roleplay.db.enabled, roleplay.db.hideQuestPlateIcons, roleplay.db.unknownNames = false, true, true
	quests:RefreshNameplates()
	assert(markers[plate] and markers[plate]:IsShown(), "without RP mode the quest giver keeps its mark")
	ns.SetOption("Roleplay", "enabled", true)
	assert(not markers[plate]:IsShown(), "turning RP mode on hides the mark at once")
	ns.SetOption("Roleplay", "hideQuestPlateIcons", false)
	assert(markers[plate]:IsShown(), "turning the sub-option off restores the mark")
	ns.SetOption("Roleplay", "hideQuestPlateIcons", true)
	assert(not markers[plate]:IsShown(), "sub-option on hides the mark again")
	ns.SetOption("Roleplay", "enabled", false)
	assert(markers[plate]:IsShown(), "leaving RP mode restores the mark")
	ns.SetOption("Roleplay", "enabled", true)
	roleplay.db.unknownNames = false
	quests:RefreshNameplates()
	assert(markers[plate]:IsShown(), "RP mode without described names keeps the mark")

	C_NamePlate, UnitGUID, UnitCanAttack, UnitIsPlayer, ns.IsPlateHidden = saved[1], saved[2], saved[3], saved[4], saved[5]
	C_QuestLog.UnitIsRelatedToActiveQuest, C_TooltipInfo.GetUnit = saved[6], saved[7]
	quests.db.nameplateIcons, quests.db.questMobArrow = saved[8], saved[9]
	roleplay.db.enabled, roleplay.db.hideQuestPlateIcons, roleplay.db.unknownNames = saved[10], saved[11], saved[12]
	if markers[plate] then markers[plate]:Hide() end
	print("RP mode quest nameplate marks OK")
end)()
