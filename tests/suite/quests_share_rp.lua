(function()
	local quests = ns:GetModule("Quests")
	local scan = uv(uv(quests.OnLogin, "QueueScan"), "ScanQuests")
	local shareLine = uv(scan, "ShareLine")
	local formatShare = uv(shareLine, "FormatShareMessage")
	local questState = uv(scan, "state")

	-- Option defaults and registration.
	assert(quests.defaults.shareRP == false, "shareRP defaults to false")
	local rpOpt
	for _, opt in ipairs(quests.options) do
		if opt.key == "shareRP" then
			rpOpt = opt
			break
		end
	end
	assert(rpOpt and rpOpt.type == "toggle" and rpOpt.new == true, "shareRP option is registered with new badge")

	-- Every RP template embeds %s cleanly, including literal % in quest/objective text.
	for _, kind in ipairs({ "DONE", "READY" }) do
		for index = 1, 10 do
			local tpl = ns.L["QUESTS_SHARE_RP_" .. kind .. index]
			assert(type(tpl) == "string" and tpl:find("%s", 1, true), "RP template has %s: " .. kind .. index)
			local sample = "Test 100%: Ziel: 2/2"
			local formatted = tpl:format(sample)
			assert(formatted:find(sample, 1, true) and formatted ~= sample, "RP template wraps standard message: " .. kind .. index)
		end
	end

	-- Save globals and quest state.
	local savedEntries = C_QuestLog.GetNumQuestLogEntries
	local savedInfo = C_QuestLog.GetInfo
	local savedNumObj = C_QuestLog.GetNumQuestObjectives
	local savedObjInfo = GetQuestObjectiveInfo
	local savedReady = ns.IsQuestReady
	local savedChat = C_ChatInfo
	local savedInGroup, savedInRaid = IsInGroup, IsInRaid
	local savedDone, savedPartial, savedRP = quests.db.shareDone, quests.db.sharePartial, quests.db.shareRP

	local doneCount, complete, objText, title = 0, false, "Wolf getoetet: 0/2", "Wolfsjagd"
	local active = { 991 }
	C_QuestLog.GetNumQuestLogEntries = function() return #active end
	C_QuestLog.GetInfo = function(index) return { questID = active[index], isHeader = false, title = title } end
	C_QuestLog.GetNumQuestObjectives = function() return 1 end
	GetQuestObjectiveInfo = function() return objText, "monster", doneCount >= 2, doneCount, 2 end
	ns.IsQuestReady = function() return complete end
	IsInGroup = function(category) return category == nil end
	IsInRaid = function() return false end

	local sent = {}
	C_ChatInfo = { SendChatMessage = function(text, channel) sent[#sent + 1] = { channel = channel, text = text } end }

	quests.db.shareDone = true
	quests.db.sharePartial = true
	quests.db.shareRP = true

	-- Initial baseline scan records the quest without sending.
	questState[991] = nil
	scan()
	assert(#sent == 0, "baseline scan sends nothing")

	-- Partial step stays plain standard text even with shareRP enabled.
	doneCount, objText = 1, "Wolf getoetet: 1/2"
	scan()
	local plainPartial = ns.L.QUESTS_SHARE_LINE:format(title, objText)
	assert(#sent == 1 and sent[1].channel == "PARTY" and sent[1].text == plainPartial, "partial step stays plain with shareRP")

	-- Finished objective and ready quest both embed their exact standard messages in RP remarks.
	doneCount, complete, objText = 2, true, "Wolf getoetet: 2/2"
	scan()
	local plainDone = ns.L.QUESTS_SHARE_LINE:format(title, objText)
	local plainReady = ns.L.QUESTS_SHARE_READY:format(title)
	assert(#sent == 3, "finished objective and quest ready both post")
	assert(sent[2].text ~= plainDone and sent[2].text:find(plainDone, 1, true), "finished objective embeds standard message in RP line")
	assert(sent[3].text ~= plainReady and sent[3].text:find(plainReady, 1, true), "ready quest embeds standard message in RP line")

	-- Consecutive RP comments never repeat the exact same template back-to-back.
	for _, kind in ipairs({ "DONE", "READY" }) do
		local previous
		for _ = 1, 20 do
			local line = formatShare(kind, "Aufgabe: 1/1")
			assert(line ~= previous, "RP comment does not repeat consecutively for " .. kind)
			previous = line
		end
	end

	-- 255-byte chat limit falls back cleanly to the plain standard message.
	local longStandard = string.rep("A", 245)
	assert(formatShare("DONE", longStandard) == longStandard, "overlong RP message falls back to standard text")

	-- Disabling shareRP restores plain standard messages.
	quests.db.shareRP = false
	assert(formatShare("DONE", plainDone) == plainDone, "shareRP off keeps plain objective message")
	assert(formatShare("READY", plainReady) == plainReady, "shareRP off keeps plain ready message")

	-- Cleanup quest from state and restore globals.
	active = {}
	scan()
	quests.db.shareDone, quests.db.sharePartial, quests.db.shareRP = savedDone, savedPartial, savedRP
	C_QuestLog.GetNumQuestLogEntries, C_QuestLog.GetInfo = savedEntries, savedInfo
	C_QuestLog.GetNumQuestObjectives, GetQuestObjectiveInfo = savedNumObj, savedObjInfo
	ns.IsQuestReady, C_ChatInfo, IsInGroup, IsInRaid = savedReady, savedChat, savedInGroup, savedInRaid
	print("quest share RP comments OK")
end)()
