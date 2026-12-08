-- In a group the unit tooltip lists the quest objectives of every member under their name (QuestPlayer lines).
-- Only the player's own objectives decide whether the creature is a quest unit and which count is shown.
(function()
	local quests = ns:GetModule("Quests")
	local T = { QuestObjective = 8, QuestTitle = 17, QuestPlayer = 18 }
	local function Title(id, text) return { type = T.QuestTitle, id = id, leftText = text } end
	local function Player(name) return { type = T.QuestPlayer, leftText = name } end
	local function Objective(text) return { type = T.QuestObjective, leftText = text } end
	local log = { [101] = { complete = true }, [102] = { complete = false } }
	local lines

	WithMocks({
		{ Enum, "TooltipDataLineType", T },
		{ C_QuestLog, "UnitIsRelatedToActiveQuest", function() return true end },
		{ C_QuestLog, "GetLogIndexForQuestID", function(id) return log[id] and 1 or nil end },
		{ C_QuestLog, "IsComplete", function(id) return log[id] and log[id].complete or false end },
		{ C_TooltipInfo, "GetUnit", function() return { lines = lines } end },
		{ _G, "UnitIsPlayer", function() return false end },
		{ _G, "UnitCanAttack", function() return true end },
		{ _G, "UnitName", function(unit) if unit == "player" then return "Kazgrim", "Narfison" end end },
		{ _G, "issecretvalue", function() return false end },
	}, function()
		-- The player has the item (1/1), a party member not (0/1); a second member's quest is not in the log.
		lines = {
			Title(101, "Alchimistische Gefahren"),
			Player("Kazgrim Narfison"), Objective("Intakte Pirscherdrüse: 1/1"),
			Player("Mobis Morias"), Objective("Intakte Pirscherdrüse: 0/1"),
			Title(103, "Feuergehärteter Panzer"),
			Player("Warkili Stonehamer"), Objective("Versengter Spinnenfangzahn: 0/50"),
		}
		local isQuest, progress = quests.IsQuestUnit("mouseover")
		assert(not isQuest, "objectives of party members do not make the creature a quest unit: " .. tostring(progress))

		-- Own open objective: its count is shown, not the one of the party member.
		lines = {
			Title(102, "Offene Quest"),
			Player("Mobis Morias"), Objective("Zahn: 0/8"),
			Player("|cffffffffKazgrim Narfison|r"), Objective("Zahn: 3/8"),
		}
		isQuest, progress = quests.IsQuestUnit("mouseover")
		assert(isQuest and progress == "3/8", "own count wins: " .. tostring(progress))

		-- Solo (no QuestPlayer lines): unchanged.
		lines = { Title(102, "Offene Quest"), Objective("Zahn: 5/8") }
		isQuest, progress = quests.IsQuestUnit("mouseover")
		assert(isQuest and progress == "5/8", "solo objectives count: " .. tostring(progress))

		-- Quest complete in the own log although the line still reads open: not a quest unit.
		lines = { Title(101, "Alchimistische Gefahren"), Objective("Intakte Pirscherdrüse: 0/1") }
		isQuest = quests.IsQuestUnit("mouseover")
		assert(not isQuest, "a quest complete in the own log does not count")
	end)
	print("quest_unit_party OK")
end)()
