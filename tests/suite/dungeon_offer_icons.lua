(function()
	local quests, dialog = ns:GetModule("Quests"), ns:GetModule("Dialog")
	local private = ns.QuestsPrivate
	local dungeonID, taggedID, normalID, raidID = 168, 999001, 999002, 7490
	local savedTag, savedOnQuest, savedMapQuests = C_QuestLog.GetQuestTagInfo, C_QuestLog.IsOnQuest, C_QuestLog.GetQuestsOnMap
	local savedAvailable, savedGossip, savedMap = rawget(_G, "C_QuestLine"), C_GossipInfo, C_Map.GetBestMapForUnit
	local savedGuid, savedPlates, savedAttack = UnitGUID, C_NamePlate, UnitCanAttack
	local savedHidden, savedSecret, savedGetActive = ns.IsPlateHidden, issecretvalue, C_QuestLog.UnitIsRelatedToActiveQuest
	local savedNameplates, savedOption = quests.db.nameplateIcons, quests.db.dungeonOfferIcons
	local secret = {}
	issecretvalue = function(value) return value == secret end
	C_QuestLog.GetQuestTagInfo = function(id)
		assert(id ~= secret, "does not pass secret quest IDs to the client")
		if id == taggedID then return { tagID = 81 } end
		if id == raidID then return { tagID = 62 } end
		return { tagID = secret }
	end
	assert(quests.IsDungeonOffer(dungeonID) and quests.IsDungeonOffer(taggedID), "journal and client tag classify dungeons")
	assert(not quests.IsDungeonOffer(raidID) and not quests.IsDungeonOffer(secret), "raid and secret IDs do not qualify")

	C_GossipInfo = {
		GetText = function() return "" end,
		GetOptions = function() return {} end,
		GetActiveQuests = function() return { { title = "Hand in", questID = dungeonID, isComplete = true } } end,
		GetAvailableQuests = function()
			return { { title = "Dungeon", questID = dungeonID }, { title = "Normal", questID = normalID } }
		end,
	}
	local rows = dialog.GossipView().blocks[1].rows
	assert(not rows[1].dungeonOffer and rows[2].dungeonOffer and not rows[3].dungeonOffer, "only available dungeon rows turn green")
	local savedGreeting, savedCountActive, savedCountOffers = GetGreetingText, GetNumActiveQuests, GetNumAvailableQuests
	local savedOfferInfo, savedOfferTitle = GetAvailableQuestInfo, GetAvailableTitle
	GetGreetingText = function() return "" end
	GetNumActiveQuests = function() return 0 end
	GetNumAvailableQuests = function() return 2 end
	GetAvailableQuestInfo = function(i) return false, nil, nil, nil, i == 1 and normalID or taggedID end
	GetAvailableTitle = function() return "Quest" end
	rows = dialog.GreetingView().blocks[1].rows
	assert(not rows[1].dungeonOffer and rows[2].dungeonOffer, "greeting list reads the ID of each separate quest")
	GetGreetingText, GetNumActiveQuests, GetNumAvailableQuests = savedGreeting, savedCountActive, savedCountOffers
	GetAvailableQuestInfo, GetAvailableTitle = savedOfferInfo, savedOfferTitle
	local texture = CreateFrame("Frame"):CreateTexture()
	local desaturated
	texture.SetDesaturated = function(_, state) desaturated = state end
	quests.ColorDungeonOfferIcon(texture, true)
	assert(desaturated and texture.vertexColor[1] < texture.vertexColor[2], "dungeon icon uses a green tint")
	quests.ColorDungeonOfferIcon(texture, false)
	assert(not desaturated and texture.vertexColor[1] == 1 and texture.vertexColor[3] == 1, "recycled icon resets the tint")

	local map, npc, accepted, hidden, enemy = 1453, 656, false, false, false
	local icon, requests = nil, 0
	local plate = CreateFrame("Frame")
	plate.unitToken = "nameplate1"
	plate.CreateTexture = function()
		assert(not icon, "reuses the nameplate texture")
		icon = texture
		return icon
	end
	C_NamePlate = {
		GetNamePlates = function() return { plate } end,
		GetNamePlateForUnit = function() return plate end,
	}
	UnitGUID = function() return "Creature-0-0-0-0-" .. npc .. "-1" end
	UnitCanAttack = function() return enemy end
	ns.IsPlateHidden = function() return hidden end
	C_Map.GetBestMapForUnit = function() return map end
	C_QuestLog.IsOnQuest = function(id) return id == dungeonID and accepted end
	C_QuestLog.UnitIsRelatedToActiveQuest = function() return false end
	C_QuestLog.GetQuestsOnMap = function() return { { questID = dungeonID, isQuestStart = false, inProgress = false } } end
	C_QuestLine = {
		RequestQuestLinesForMap = function(id) assert(id == map); requests = requests + 1 end,
		GetAvailableQuestLines = function(id)
			return id == 1453 and { { questID = dungeonID, isQuestStart = true, inProgress = false } } or {}
		end,
	}
	quests.db.nameplateIcons, quests.db.dungeonOfferIcons = false, true
	private.RefreshDungeonOfferMap(true)
	assert(requests == 1 and icon and icon:IsShown(), "known quest giver with a client offer gets a green mark")
	npc = 240
	quests:RefreshNameplates()
	assert(not icon:IsShown(), "reused plate does not mark an unrelated quest giver")
	npc, hidden = 656, true
	quests:RefreshNameplates()
	assert(not icon:IsShown(), "hidden nameplate stays clear")
	hidden, enemy = false, true
	quests:RefreshNameplates()
	assert(not icon:IsShown(), "enemy nameplate stays clear")
	enemy = false
	quests:RefreshNameplates()
	assert(icon:IsShown(), "mark returns on the visible quest giver")
	accepted = true
	private.AcceptedDungeonOffer(dungeonID)
	assert(not icon:IsShown(), "accepting a dungeon quest removes its mark immediately")
	private.RefreshDungeonOfferMap()
	assert(requests == 1 and not icon:IsShown(), "stale map offer cannot restore an accepted quest")
	accepted = false
	private.RefreshDungeonOfferMap()
	assert(icon:IsShown(), "a quest offered again gets its mark back")
	ns.SetOption("Quests", "dungeonOfferIcons", false)
	assert(not icon:IsShown(), "turning the option off clears the mark")
	ns.SetOption("Quests", "dungeonOfferIcons", true)
	assert(icon:IsShown(), "turning the option on restores the mark")
	map = 1429
	private.RefreshDungeonOfferMap()
	assert(not icon:IsShown(), "changing zones clears old offers and ignores objective POIs")

	C_QuestLog.GetQuestTagInfo, C_QuestLog.IsOnQuest, C_QuestLog.GetQuestsOnMap = savedTag, savedOnQuest, savedMapQuests
	C_QuestLine, C_GossipInfo, C_Map.GetBestMapForUnit = savedAvailable, savedGossip, savedMap
	UnitGUID, C_NamePlate, UnitCanAttack = savedGuid, savedPlates, savedAttack
	ns.IsPlateHidden, issecretvalue, C_QuestLog.UnitIsRelatedToActiveQuest = savedHidden, savedSecret, savedGetActive
	quests.db.nameplateIcons, quests.db.dungeonOfferIcons = savedNameplates, savedOption
	print("dungeon quest offer icons OK")
end)()
