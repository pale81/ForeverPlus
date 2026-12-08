-- Chat: quests written as plain text ("[[32] Ein Blick in unsere Zukunft (98310)]", as other quest
-- addons post them) become clickable. A click opens the game's own quest tooltip for that quest.
local _, ns = ...
local L = ns.L
local Chat = ns:GetModule("Chat")
local P = ns.ChatPrivate

local LINK_PREFIX = "addon:ForeverPlus:quest:"
local QUEST_EVENTS = { "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID",
	"CHAT_MSG_RAID_LEADER", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER", "CHAT_MSG_GUILD",
	"CHAT_MSG_OFFICER", "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_CHANNEL" }

local pendingID, pendingTitle -- quest whose data the game is still loading

-- "[[level] name (id)]" outside of existing links becomes a link of ours with the same text.
function Chat.LinkifyQuests(text)
	return (text:gsub("()(%[%[%d+[^%]%s]*%] [^%[%]|]+ %((%d+)%)%])", function(position, whole, id)
		if text:sub(position - 2, position - 1) == "|h" then
			return nil
		end
		return ("|cffffff00|H%s%s|h%s|h|r"):format(LINK_PREFIX, id, whole)
	end))
end

local function QuestFilter(_, _, message, ...)
	if type(message) ~= "string" or ns.Secret(message) or not message:find("[[", 1, true) then
		return false
	end
	local linked = Chat.LinkifyQuests(message)
	if linked == message then
		return false
	end
	return false, linked, ...
end

-- Opens the quest in the window for clicked links, as a quest link from the game does; a second click closes it.
-- Without data from the game yet: the title from the chat line until the quest has loaded.
function Chat.ShowQuest(id, title, retry)
	local tooltip = ItemRefTooltip
	local wasOpen = not retry and tooltip:IsShown() and pendingID == nil and Chat.shownQuest == id
	if not tooltip:IsShown() then
		tooltip:SetOwner(UIParent, "ANCHOR_PRESERVE")
	end
	tooltip:ItemRefSetHyperlink(("quest:%d:0"):format(id))
	if tooltip:IsShown() or wasOpen then
		Chat.shownQuest = tooltip:IsShown() and id or nil
		pendingID = nil
		return
	end
	if retry then
		return
	end
	pendingID, pendingTitle, Chat.shownQuest = id, title, id
	tooltip:SetOwner(UIParent, "ANCHOR_PRESERVE")
	tooltip:SetText(title, 1, 1, 0)
	tooltip:AddLine(L.CHAT_QUEST_LOADING, 0.68, 0.73, 0.81, true)
	tooltip:Show()
	if C_QuestLog.RequestLoadQuestByID then
		C_QuestLog.RequestLoadQuestByID(id)
	end
end

local function OnQuestLoaded(_, _, questID, success)
	if questID ~= pendingID then
		return
	end
	local title = pendingTitle
	pendingID, pendingTitle = nil, nil
	if success and ItemRefTooltip:IsShown() and Chat.shownQuest == questID then
		Chat.ShowQuest(questID, title, true)
	end
end

local function OnLinkClicked(_, link, text)
	if type(link) ~= "string" or link:sub(1, #LINK_PREFIX) ~= LINK_PREFIX or not Chat.db.questLinks then
		return
	end
	local id = tonumber(link:sub(#LINK_PREFIX + 1))
	if id and not IsModifiedClick() then
		Chat.ShowQuest(id, type(text) == "string" and text:match("|h(.-)|h") or "")
	end
end

local registered
function Chat:UpdateQuestLinks()
	P.SetFilter(QUEST_EVENTS, self.db.questLinks, QuestFilter)
	if self.db.questLinks and not registered then
		registered = true
		EventRegistry:RegisterCallback("SetItemRef", ns.Measured("Chat: quest link", OnLinkClicked), self)
	end
	self:ToggleEvent("QUEST_DATA_LOAD_RESULT", self.db.questLinks, OnQuestLoaded)
end

P.QuestFilter = QuestFilter
