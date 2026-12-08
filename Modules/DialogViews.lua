-- Dialog: views for each step of a conversation.
local _, ns = ...
local L = ns.L
local Dialog = ns:GetModule("Dialog")
local Quests = ns:GetModule("Quests")
local P = ns.DialogPrivate
local Hide, PENDING_KINDS, Readable, Trace = P.Hide, P.PENDING_KINDS, P.Readable, P.Trace

---------------------------------------------------------------------------
-- Views for each step of a conversation
---------------------------------------------------------------------------
local function NpcName()
	return Readable(UnitName("npc")) or ""
end

-- Whether the game's window of a conversation (gossip or quest) is still open; it carries the conversation.
local function ConversationWindowShown()
	return (GossipFrame and GossipFrame:IsShown()) or (QuestFrame and QuestFrame:IsShown()) or false
end

local function CloseConversation()
	-- The window may be gone already (the player walked away; the game closed it without an event for us): then
	-- nothing would ever close the bubble, so it closes itself.
	local windowShown = ConversationWindowShown()
	Trace(L.DIALOG_TRACE_GOODBYE, tostring(windowShown))
	if C_GossipInfo and C_GossipInfo.CloseGossip and GossipFrame and GossipFrame:IsShown() then
		C_GossipInfo.CloseGossip()
	elseif CloseQuest then
		CloseQuest()
	end
	if not windowShown then
		Hide()
	end
end

-- The game's window went away (distance, Escape, another step): a moment later, with no window and no new step,
-- the bubble closes.
local function HideIfWindowsGone()
	local token = P.showToken
	ns.After("Dialog: HideIfWindowsGone (timer)", 0.3, function()
		if token == P.showToken and P.current and PENDING_KINDS[P.current.view.kind]
			and not ConversationWindowShown() then
			Hide()
		end
	end)
end

local function GoodbyeButton()
	return { text = GOODBYE or CLOSE, action = CloseConversation }
end

-- The game's own quest symbols in front of the quests of a gossip or greeting step: ! available, ? to hand in,
-- grey ? not finished yet.
local QUEST_ICON = {
	available = [[Interface\GossipFrame\AvailableQuestIcon]],
	turnin = [[Interface\GossipFrame\ActiveQuestIcon]],
	incomplete = [[Interface\GossipFrame\IncompleteQuestIcon]],
}

function Dialog.GossipView()
	local blocks, rows = {}, {}
	local text = Readable(C_GossipInfo.GetText())
	if text and text ~= "" then
		blocks[#blocks + 1] = { text = text, speech = true }
	end
	for _, info in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
		rows[#rows + 1] = {
			text = Readable(info.title) or "",
			icon = info.isComplete and QUEST_ICON.turnin or QUEST_ICON.incomplete,
			dim = not info.isComplete,
			action = function()
				C_GossipInfo.SelectActiveQuest(info.questID)
			end,
		}
	end
	for _, info in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
		rows[#rows + 1] = {
			text = Readable(info.title) or "",
			icon = QUEST_ICON.available,
			dungeonOffer = Quests.IsDungeonOffer(info.questID),
			dim = info.isTrivial,
			action = function()
				C_GossipInfo.SelectAvailableQuest(info.questID)
			end,
		}
	end
	-- Like Blizzard's window: sorted the same way, chosen by the order index.
	local options = C_GossipInfo.GetOptions() or {}
	if GossipOptionSort then
		pcall(table.sort, options, GossipOptionSort)
	end
	for _, info in ipairs(options) do
		rows[#rows + 1] = {
			text = Readable(info.name) or "",
			icon = info.overrideIconID or info.icon,
			action = function()
				if C_GossipInfo.SelectOptionByIndex and info.orderIndex then
					C_GossipInfo.SelectOptionByIndex(info.orderIndex)
				else
					C_GossipInfo.SelectOption(info.gossipOptionID)
				end
			end,
		}
	end
	if #rows > 0 then
		blocks[#blocks + 1] = { rows = rows }
	end
	return { name = NpcName(), blocks = blocks, buttons = { GoodbyeButton() } }
end

function Dialog.GreetingView()
	local blocks, rows = {}, {}
	local text = Readable(GetGreetingText())
	if text and text ~= "" then
		blocks[#blocks + 1] = { text = text, speech = true }
	end
	for i = 1, GetNumActiveQuests() do
		local title, isComplete = GetActiveTitle(i)
		rows[#rows + 1] = {
			text = Readable(title) or "",
			icon = isComplete and QUEST_ICON.turnin or QUEST_ICON.incomplete,
			dim = not isComplete,
			action = function()
				SelectActiveQuest(i)
			end,
		}
	end
	for i = 1, GetNumAvailableQuests() do
		local isTrivial, _, _, _, questID = GetAvailableQuestInfo(i)
		rows[#rows + 1] = {
			text = Readable(GetAvailableTitle(i)) or "",
			icon = QUEST_ICON.available,
			dungeonOffer = Quests.IsDungeonOffer(questID),
			dim = isTrivial,
			action = function()
				SelectAvailableQuest(i)
			end,
		}
	end
	if #rows > 0 then
		blocks[#blocks + 1] = { rows = rows }
	end
	return { name = NpcName(), blocks = blocks, buttons = { GoodbyeButton() } }
end

-- Item blocks (rewards, choices, required items) of the open quest dialog.
local function ItemInfos(kind, count, choiceOffset)
	local infos = {}
	for i = 1, count do
		local name, texture, number, quality = GetQuestItemInfo(kind, i)
		infos[#infos + 1] = {
			icon = texture, count = number, quality = quality, choice = choiceOffset and i or nil,
			link = GetQuestItemLink(kind, i),
			tooltip = function(tooltip)
				tooltip:SetQuestItem(kind, i)
			end,
			name = name,
		}
	end
	return infos
end

local function AddRewards(blocks, withChoice)
	local choices = GetNumQuestChoices() or 0
	if choices > 0 then
		blocks[#blocks + 1] = {
			header = choices > 1 and withChoice and (REWARD_CHOOSE or L.DIALOG_CHOOSE) or (REWARD_ITEMS or L.DIALOG_REWARDS),
			items = ItemInfos("choice", choices, true), choose = withChoice and choices > 1,
		}
	end
	local rewards = GetNumQuestRewards() or 0
	if rewards > 0 then
		blocks[#blocks + 1] = { header = choices > 0 and (REWARD_ITEMS or L.DIALOG_REWARDS) or (REWARD_ITEMS_ONLY or L.DIALOG_REWARDS), items = ItemInfos("reward", rewards) }
	end
	local money, xp = GetRewardMoney(), GetRewardXP and GetRewardXP() or 0
	local parts = {}
	if xp and xp > 0 then
		parts[#parts + 1] = L.DIALOG_XP:format(xp)
	end
	if money and money > 0 then
		parts[#parts + 1] = GetMoneyString(money, true)
	end
	if #parts > 0 then
		blocks[#blocks + 1] = { money = table.concat(parts, "   ") }
	end
end

function Dialog.DetailView()
	local blocks = {
		{ title = Readable(GetTitleText()), dungeonOffer = Quests.IsDungeonOffer(GetQuestID()) },
		{ text = Readable(GetQuestText()) or "", speech = true },
	}
	local objective = Readable(GetObjectiveText())
	if objective and objective ~= "" then
		blocks[#blocks + 1] = { text = objective, objective = true }
	end
	AddRewards(blocks, false)
	return {
		name = NpcName(), blocks = blocks,
		buttons = {
			{ text = ACCEPT, primary = true, action = function()
				AcceptQuest()
			end },
			{ text = DECLINE, action = function()
				CloseQuest()
			end },
		},
	}
end

function Dialog.ProgressView()
	local blocks = { { title = Readable(GetTitleText()) }, { text = Readable(GetProgressText()) or "", speech = true } }
	local required = GetNumQuestItems() or 0
	if required > 0 then
		blocks[#blocks + 1] = { header = L.DIALOG_REQUIRED, items = ItemInfos("required", required) }
	end
	local money = GetQuestMoneyToGet()
	if money and money > 0 then
		blocks[#blocks + 1] = { money = GetMoneyString(money, true) }
	end
	return {
		name = NpcName(), blocks = blocks,
		buttons = {
			{ text = CONTINUE, primary = true, enabled = IsQuestCompletable(), action = function()
				CompleteQuest()
			end },
			{ text = CANCEL, action = function()
				CloseQuest()
			end },
		},
	}
end

function Dialog.RewardView()
	local blocks = { { title = Readable(GetTitleText()) }, { text = Readable(GetRewardText()) or "", speech = true } }
	AddRewards(blocks, true)
	local choices = GetNumQuestChoices() or 0
	return {
		name = NpcName(), blocks = blocks, choiceCount = choices,
		buttons = {
			{ text = COMPLETE_QUEST, primary = true, action = function()
				local choice = P.current and P.current.selected or (choices == 1 and 1) or 0
				if choices > 1 and choice == 0 then
					ns.Print(L.DIALOG_CHOOSE_FIRST)
					return
				end
				GetQuestReward(choice)
			end },
			{ text = CANCEL, action = function()
				CloseQuest()
			end },
		},
	}
end

---------------------------------------------------------------------------
-- Trainer: the list of what can be learned, as rows; a click selects, the buttons train.
---------------------------------------------------------------------------
local TRAINER_ROWS = 12 -- rows in the bubble; more are scrolled with the mouse wheel
P.trainerOffset = 0
Dialog.showLocked = false -- what cannot be learned yet is shown only on request

local function TrainerServices()
	local available, locked = {}, {}
	for index = 1, GetNumTrainerServices() or 0 do
		local name, kind, icon, level, subText = GetTrainerServiceInfo(index)
		if name and not ns.Secret(name) then
			local cost = GetTrainerServiceCost(index) or 0
			local entry = { index = index, name = name, icon = icon, level = level, subText = subText, cost = cost,
				link = GetTrainerServiceItemLink and ns.RecipeLink(GetTrainerServiceItemLink(index)) }
			if kind == "available" then
				available[#available + 1] = entry
			elseif kind == "unavailable" then
				locked[#locked + 1] = entry
			end
		end
	end
	return available, locked
end

function Dialog.TrainerScroll(delta)
	P.trainerOffset = math.max(0, P.trainerOffset - delta * 3)
	Dialog:OnConversation("TRAINER_UPDATE")
end

function Dialog.ToggleTrainerLocked()
	Dialog.showLocked = not Dialog.showLocked
	P.trainerOffset = 0
	Dialog:OnConversation("TRAINER_UPDATE")
end

function Dialog.TrainerView()
	local available, locked = TrainerServices()
	-- Compare the crafted equipment with what is worn.
	local previewArrows = false
	for _, entry in ipairs(available) do
		previewArrows = previewArrows or entry.link ~= nil
	end
	for _, entry in ipairs(locked) do
		previewArrows = previewArrows or entry.link ~= nil
	end
	previewArrows = previewArrows and ns.RecipePreviewOn() and ns.RecipeUpgradeState ~= nil
	local money = GetMoney()
	local rows = {}
	local function AddRow(entry, isAvailable)
		local label = entry.name
		if entry.subText and entry.subText ~= "" then
			label = ("%s (%s)"):format(label, entry.subText)
		end
		if not isAvailable and entry.level and entry.level > UnitLevel("player") then
			label = ("%s   %s"):format(label, L.DIALOG_TRAIN_LEVEL:format(entry.level))
		end
		local price = ""
		if entry.cost > 0 then
			price = isAvailable and (Dialog.PriceText(entry.cost, money) or "") or GetMoneyString(entry.cost, true)
		end
		local selected = isAvailable and P.trainerSelected == entry.index
		rows[#rows + 1] = {
			text = label,
			price = price,
			picked = selected,
			icon = entry.icon,
			link = entry.link,
			arrowSlot = previewArrows,
			upgrade = previewArrows and entry.link and ns.RecipeUpgradeState(entry.link) or nil,
			dim = not isAvailable,
			action = isAvailable and function()
				P.trainerSelected = entry.index
				Dialog:OnConversation("TRAINER_UPDATE")
			end or nil,
			tooltip = function(tooltip)
				if tooltip.SetTrainerService then
					tooltip:SetTrainerService(entry.index)
				end
				if ns.RecipePreviewOn() then
					ns.AddRecipeScoreLine(tooltip, entry.link)
				end
			end,
		}
	end
	-- What can be learned now; what is still too high only while the symbol at the lower right is switched on.
	local entries = {}
	for _, entry in ipairs(available) do
		entries[#entries + 1] = { entry = entry, isAvailable = true }
	end
	if Dialog.showLocked then
		for _, entry in ipairs(locked) do
			entries[#entries + 1] = { entry = entry, isAvailable = false }
		end
	end
	local listed = #entries
	P.trainerOffset = math.max(0, math.min(P.trainerOffset, math.max(0, listed - TRAINER_ROWS)))
	for position = P.trainerOffset + 1, math.min(listed, P.trainerOffset + TRAINER_ROWS) do
		AddRow(entries[position].entry, entries[position].isAvailable)
	end
	local blocks = {}
	local greeting = Readable(GetTrainerGreetingText and GetTrainerGreetingText())
	if greeting and greeting ~= "" then
		blocks[#blocks + 1] = { text = greeting, serviceIntro = true }
	end
	if #rows == 0 then
		blocks[#blocks + 1] = { text = L.DIALOG_TRAIN_NONE, dim = true }
	else
		blocks[#blocks + 1] = { rows = rows, columns = true }
	end
	if listed > TRAINER_ROWS then
		blocks[#blocks + 1] = { text = L.DIALOG_MERCHANT_RANGE:format(P.trainerOffset + 1, math.min(listed, P.trainerOffset + TRAINER_ROWS), listed), dim = true }
	end
	blocks[#blocks + 1] = { money = L.DIALOG_MONEY:format(GetMoneyString(money, true)) }
	-- Keep a selection only while it can still be trained and paid.
	local selection
	for _, entry in ipairs(available) do
		if entry.index == P.trainerSelected and entry.cost <= money then
			selection = entry
		end
	end
	local affordable = 0
	for _, entry in ipairs(available) do
		if entry.cost <= money then
			affordable = affordable + 1
		end
	end
	return {
		name = NpcName(), blocks = blocks,
		tools = #locked > 0 and { locked = Dialog.showLocked } or {},
		buttons = {
			{ text = GOODBYE or CLOSE, action = Dialog.CloseCurrent },
			{ text = TRAIN or L.DIALOG_TRAIN, primary = true, spends = true, enabled = selection ~= nil, action = function()
				BuyTrainerService(selection.index)
			end },
			{ text = L.DIALOG_TRAIN_ALL, enabled = affordable > 0, tooltip = function(tooltip)
				-- What "train all" would buy and cost: from the top down, as long as the money lasts.
				local left, total, count = money, 0, 0
				local names = {}
				for _, entry in ipairs(available) do
					if entry.cost <= left then
						left = left - entry.cost
						total, count = total + entry.cost, count + 1
						names[#names + 1] = entry.subText and entry.subText ~= "" and ("%s (%s)"):format(entry.name, entry.subText) or entry.name
					end
				end
				GameTooltip_SetTitle(tooltip, L.DIALOG_TRAIN_ALL)
				if count == 0 then
					GameTooltip_AddNormalLine(tooltip, L.DIALOG_TRAIN_ALL_NONE)
					return
				end
				GameTooltip_AddNormalLine(tooltip, L.DIALOG_TRAIN_ALL_TOTAL:format(count, GetMoneyString(total, true)))
				for index, name in ipairs(names) do
					if index > 12 then
						tooltip:AddLine(L.DIALOG_TRAIN_ALL_MORE:format(count - 12), 0.7, 0.7, 0.7)
						break
					end
					tooltip:AddLine(name, 1, 1, 1)
				end
			end, action = function()
				-- Most expensive last: what was bought first changes what the list shows, so go from the top
				-- and count the money down.
				local left = GetMoney()
				for _, entry in ipairs(available) do
					if entry.cost <= left then
						left = left - entry.cost
						BuyTrainerService(entry.index)
					end
				end
			end },
		},
	}
end

-- For the Dialog*.lua files loaded after this one.
P.HideIfWindowsGone = HideIfWindowsGone
P.NpcName = NpcName
