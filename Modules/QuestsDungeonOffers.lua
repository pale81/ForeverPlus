-- Available dungeon quests in the conversation and on friendly nameplates.
local _, ns = ...
local Quests = ns:GetModule("Quests")
local P = ns.QuestsPrivate

local ICON = [[Interface\GossipFrame\AvailableQuestIcon]]
local GREEN = { 0.43, 1, 0.4 }
Quests.dungeonOfferPrefix = "|cff6eff66!|r "

function Quests.ColorDungeonOfferIcon(texture, green)
	texture:SetDesaturated(green and true or false)
	if green then
		texture:SetVertexColor(unpack(GREEN))
	else
		texture:SetVertexColor(1, 1, 1)
	end
end

local function PlainTable(value)
	return type(value) == "table" and not ns.Secret(value) and not (issecrettable and issecrettable(value))
end

local dungeonQuests = {}
for _, instance in pairs(ns.DungeonJournalData.instances) do
	if instance.kind == "dungeon" then
		for _, quest in ipairs(instance.quests or {}) do
			dungeonQuests[quest[1]] = true
		end
	end
end

function Quests.IsDungeonOffer(questID)
	questID = ns.Number(questID, 0)
	if questID <= 0 then return false end
	if dungeonQuests[questID] then return true end
	local tag = C_QuestLog.GetQuestTagInfo and C_QuestLog.GetQuestTagInfo(questID)
	return PlainTable(tag) and ns.Number(tag.tagID) == 81 -- Enum.QuestTag.Dungeon
end

local mapID, npcData, available = nil, nil, {}
local icons = setmetatable({}, { __mode = "k" })

local function HasOffer(guid)
	local kind, npcID = ns.GuidParts(guid)
	if not npcID or (kind ~= "Creature" and kind ~= "Vehicle") then return false end
	local shipped = ns.QuestData and ns.QuestData.npcs and ns.QuestData.npcs[npcID]
	for _, questID in ipairs(shipped and shipped[5] or {}) do
		if available[questID] then return true end
	end
	local own = ns.db.npcQuests and ns.db.npcQuests[npcID]
	for questID in pairs(own and own.offers or {}) do
		if available[questID] then return true end
	end
	if npcData then
		for _, questID in ipairs(npcData.Get(npcID, "questStarts") or {}) do
			if available[questID] then return true end
		end
	end
	return false
end

local function CanShowOffer(plate, unit)
	if not (unit and next(available) and HasOffer(UnitGUID(unit))) then return false end
	local hostile = UnitCanAttack("player", unit)
	return not ns.Secret(hostile) and hostile == false and not (ns.IsPlateHidden and ns.IsPlateHidden(plate))
end

function P.UpdateDungeonOfferPlate(plate, unit)
	local icon = icons[plate]
	if not (Quests.db.dungeonOfferIcons and not Quests.RoleplayHidesPlateIcons() and CanShowOffer(plate, unit)) then
		if icon then icon:Hide() end
		return
	end
	if not icon then
		icon = plate:CreateTexture(nil, "OVERLAY")
		icon:SetSize(18, 18)
		icon:SetTexture(ICON)
		Quests.ColorDungeonOfferIcon(icon, true)
		icons[plate] = icon
	end
	local health = plate.UnitFrame and plate.UnitFrame.HealthBarsContainer
	icon:ClearAllPoints()
	icon:SetPoint("BOTTOMRIGHT", health or plate, "TOPRIGHT", 0, 2)
	icon:Show()
end

local function AddOffers(offers)
	if not PlainTable(offers) then return end
	for _, info in ipairs(offers) do
		if PlainTable(info) and not ns.Secret(info.isQuestStart) and info.isQuestStart
			and not ns.Secret(info.inProgress) and not info.inProgress then
			local id = ns.Number(info.questID, 0)
			if not available[id] and Quests.IsDungeonOffer(id) then
				local onQuest = C_QuestLog.IsOnQuest(id)
				if not ns.Secret(onQuest) and onQuest == false then
					available[id] = true
				end
			end
		end
	end
end

function P.RefreshDungeonOfferMap(request, immediate)
	wipe(available)
	npcData = nil
	if Quests.db.dungeonOfferIcons then
		local newMapID = C_Map.GetBestMapForUnit and ns.Number(C_Map.GetBestMapForUnit("player"))
		if newMapID then
			if C_QuestLine and type(C_QuestLine.GetAvailableQuestLines) == "function" then
				if (request or newMapID ~= mapID) and type(C_QuestLine.RequestQuestLinesForMap) == "function" then
					C_QuestLine.RequestQuestLinesForMap(newMapID)
				end
				AddOffers(C_QuestLine.GetAvailableQuestLines(newMapID))
			end
			if C_QuestLog.GetQuestsOnMap then
				AddOffers(C_QuestLog.GetQuestsOnMap(newMapID))
			end
			local db = next(available) and ns.QuestieDB.Get()
			if db and type(db.Npc) == "table" and type(db.Npc.Get) == "function" then
				npcData = db.Npc
			end
		end
		mapID = newMapID
	else
		mapID = nil
	end
	if immediate then
		Quests:RefreshNameplates()
	else
		Quests:QueueNameplateRefresh()
	end
end

function P.AcceptedDungeonOffer(questID)
	questID = ns.Number(questID)
	if questID and available[questID] then
		available[questID] = nil
		Quests:QueueNameplateRefresh()
	end
end
