(function()
	local Chat = ns:GetModule("Chat")
	local P = ns.ChatPrivate
	assert(Chat.LinkifyQuests and P.QuestFilter, "chat quest links loaded")
	assert(Chat.defaults.questLinks == true, "quest links are on by default")

	-- Real lines from the channel (German client, names in German and English).
	local line = "noch jemand für die elitequest [[32] Ein Blick in unsere Zukunft (98310)] ?"
	local linked = Chat.LinkifyQuests(line)
	assert(linked == "noch jemand für die elitequest |cffffff00|Haddon:ForeverPlus:quest:98310|h[[32] Ein Blick in unsere Zukunft (98310)]|h|r ?",
		"quest text becomes a link: " .. linked)
	linked = Chat.LinkifyQuests("Findet sich jemand für [[32] Gleaning Our Future (98310)] oder [[34] Den Kreislauf durchbrechen (98297)]?")
	assert(linked:find("|Haddon:ForeverPlus:quest:98310|h[[32] Gleaning Our Future (98310)]|h", 1, true)
		and linked:find("|Haddon:ForeverPlus:quest:98297|h[[34] Den Kreislauf durchbrechen (98297)]|h", 1, true), "two quests: " .. linked)
	for _, text in ipairs({ "[32] Ein Blick (98310)", "[[32] Ein Blick]", "[[abc] Ein Blick (98310)]",
		"|Hquest:98310:0|h[[32] Ein Blick (98310)]|h" }) do
		assert(Chat.LinkifyQuests(text) == text, "stays text: " .. text)
	end

	local blocked, message, author = P.QuestFilter(nil, "CHAT_MSG_CHANNEL", line, "Danthor")
	assert(blocked == false and message:find("|Haddon:ForeverPlus:quest:98310|h", 1, true) and author == "Danthor", "filter passes the link on")
	assert(P.QuestFilter(nil, "CHAT_MSG_CHANNEL", "Hallo [[Welt]]") == false
		and select("#", P.QuestFilter(nil, "CHAT_MSG_CHANNEL", "Hallo")) == 1, "other lines stay untouched")

	-- Clicking: the game's quest tooltip, a second click closes it, without data the title until it loads.
	local hasData, requested = true, nil
	local tip = { shown = false, lines = {} }
	function tip:IsShown() return self.shown end
	function tip:SetOwner() self.lines = {} end
	function tip:ItemRefSetHyperlink(link)
		if self.shown and self.link == link then
			self.shown = false
			return
		end
		self.shown = hasData
		self.link = hasData and link or nil
	end
	function tip:SetText(text) self.lines = { text } end
	function tip:AddLine(text) self.lines[#self.lines + 1] = text end
	function tip:Show() self.shown = true end
	WithMocks({
		{ _G, "ItemRefTooltip", tip },
		{ C_QuestLog, "RequestLoadQuestByID", function(id) requested = id end },
	}, function()
		Chat.ShowQuest(98310, "[[32] Ein Blick in unsere Zukunft (98310)]")
		assert(tip.shown and tip.link == "quest:98310:0" and not requested, "known quest: the game's tooltip")
		Chat.ShowQuest(98310, "[[32] Ein Blick in unsere Zukunft (98310)]")
		assert(not tip.shown, "second click closes")
		hasData = false
		Chat.ShowQuest(98297, "[[34] Den Kreislauf durchbrechen (98297)]")
		assert(tip.shown and tip.lines[1] == "[[34] Den Kreislauf durchbrechen (98297)]" and tip.lines[2] == ns.L.CHAT_QUEST_LOADING
			and requested == 98297, "unknown quest: title and loading")
		hasData = true
		Chat.ShowQuest(98297, nil, true)
		assert(tip.shown and tip.link == "quest:98297:0", "loaded quest replaces the placeholder")
	end)
	tip.shown = false
end)()
