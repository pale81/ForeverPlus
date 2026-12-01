-- Dialog: events and slash commands.
local _, ns = ...
local L = ns.L
local Dialog = ns:GetModule("Dialog")
local P = ns.DialogPrivate
local Cinematic, Collapse, CreateBubble, CreateButton = P.Cinematic, P.Collapse, P.CreateBubble, P.CreateButton
local CreateRow, CreateRowGlow, CreateText, Hide = P.CreateRow, P.CreateRowGlow, P.CreateText, P.Hide
local HideIfWindowsGone, HookWindows, NotifyCamera, PickSaying, PlaceCurrent = P.HideIfWindowsGone, P.HookWindows, P.NotifyCamera, P.PickSaying, P.PlaceCurrent
local Pooled, SPOKEN_SOURCE, ScreenDialog, Show, Trace = P.Pooled, P.SPOKEN_SOURCE, P.ScreenDialog, P.Show, P.Trace
local UseBlizzard, WindowState, WrapActions, history = P.UseBlizzard, P.WindowState, P.WrapActions, P.history
local knownWares, merchantPicked, merchantQty, removedPlates = P.knownWares, P.merchantPicked, P.merchantQty, P.removedPlates

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local VIEWS = {
	GOSSIP_SHOW = "GossipView", QUEST_GREETING = "GreetingView", QUEST_DETAIL = "DetailView",
	QUEST_PROGRESS = "ProgressView", QUEST_COMPLETE = "RewardView",
	TRAINER_SHOW = "TrainerView", TRAINER_UPDATE = "TrainerView",
	MERCHANT_SHOW = "MerchantView", MERCHANT_UPDATE = "MerchantView",
}

-- Steps Blizzard has to confirm itself (the confirmation windows cannot be opened by addon code).
local function NeedsBlizzard(event)
	if event == "QUEST_DETAIL" then
		return QuestFlagsPVP() or QuestGetAutoAccept()
	elseif event == "QUEST_COMPLETE" or event == "QUEST_PROGRESS" then
		local money = GetQuestMoneyToGet()
		return money and money > 0
	end
	return false
end

-- Back to the step before (gossip and greeting steps are kept); the game's own
-- state is not changed, a choice made there is made again.
function Dialog.GoBack()
	local previous = table.remove(history)
	if previous then
		previous.stale = true
		Show(previous, true)
	end
end

function Dialog.AbandonQuest(questID)
	if not questID or InCombatLockdown() then
		return
	end
	local selected = C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest()
	pcall(function()
		C_QuestLog.SetSelectedQuest(questID)
		C_QuestLog.SetAbandonQuest()
		C_QuestLog.AbandonQuest()
	end)
	if selected and selected ~= questID then
		C_QuestLog.SetSelectedQuest(selected)
	end
	if CloseQuest then
		CloseQuest()
	end
end

function Dialog:OnConversation(event, itemID)
	local readable = ns:GetModule("Readable")
	if event == "QUEST_DETAIL" and readable.CanShowQuest(itemID) then
		UseBlizzard() -- Readable also listens to this event, independently of the bubble option.
		return
	end
	if readable.HasQuest() then readable.Hide() end
	if not self.db.enabled or InCombatLockdown() then
		return
	end
	Trace(L.DIALOG_TRACE_EVENT, event)
	if event == "MERCHANT_SHOW" or event == "MERCHANT_UPDATE" then
		-- Updates (stock, money, bags) only refresh the list that is on show.
		if not self.db.merchant or (event == "MERCHANT_UPDATE" and not (P.current and P.current.view.kind == "MERCHANT_SHOW")) then
			return
		end
		if event == "MERCHANT_SHOW" then
			P.repairSeen, Dialog.repairDone = nil, nil
			wipe(merchantPicked)
			wipe(merchantQty)
			P.merchantScrollReset, P.merchantSaying = true, PickSaying()
			P.merchantMode = "wares"
			wipe(knownWares)
		end
		event = "MERCHANT_SHOW"
	end
	if event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" then
		-- Only while the trainer is open and its list is the step on show (updates alone do not open it).
		if not self.db.trainer or (event == "TRAINER_UPDATE" and not (P.current and P.current.view.kind == "TRAINER_SHOW")) then
			return
		end
		if event == "TRAINER_SHOW" then
			P.trainerSelected, P.trainerOffset = nil, 0
		end
		event = "TRAINER_SHOW"
	end
	if NeedsBlizzard(event) then
		UseBlizzard()
		return
	end
	local ok, view = pcall(Dialog[VIEWS[event]])
	if ok and view then
		view.kind = event
		if SPOKEN_SOURCE[event] == "quests" and GetQuestID then
			local id = ns.Number(GetQuestID(), 0)
			view.questID = id > 0 and id or nil
			if event == "QUEST_PROGRESS" then
				view.abandonQuestID = view.questID
			end
		end
		WrapActions(view)
		Show(view)
	else
		-- Blizzard's window shows instead; the reason is reported once.
		if not ok and not Dialog.reported then
			Dialog.reported = true
			ns.Print(L.DIALOG_ERROR:format(tostring(view)))
		end
		UseBlizzard()
	end
end

function Dialog:Apply()
	local on = self.db.enabled
	P.cinematicActive = Cinematic.Configure(on and (self.db.cinematic or self.db.profile), self.cdb)
	Dialog.BindSpoken()
	ns.dialogBubbles = on
	for event in pairs(VIEWS) do
		self:ToggleEvent(event, on, event == "MERCHANT_UPDATE" and P.QueueMerchantRefresh or self.OnConversation)
	end
	self:ToggleEvent("NEW_RECIPE_LEARNED", on and self.db.merchant, function()
		wipe(knownWares)
		if P.current and P.current.view.kind == "MERCHANT_SHOW" then
			P.QueueMerchantRefresh()
		end
	end)
	self:ToggleEvent("NAME_PLATE_UNIT_ADDED", on, function(_, _, unit)
		Dialog.OnPlateAdded(unit)
	end)
	self:ToggleEvent("NAME_PLATE_UNIT_REMOVED", on, function(_, _, unit)
		Dialog.OnPlateRemoved(unit)
	end)
	-- Selecting a quest in the gossip closes the gossip and opens the quest: only a
	-- close with no new step right after ends the bubble.
	for _, event in ipairs({ "GOSSIP_CLOSED", "QUEST_FINISHED", "TRAINER_CLOSED", "MERCHANT_CLOSED" }) do
		self:ToggleEvent(event, on, function()
			local token = P.showToken
			ns.After("Dialog: Apply (timer)", 0.15, function()
				if token == P.showToken then
					Hide()
				end
			end)
		end)
	end
	if not on then
		Hide()
	elseif P.current and P.bubble then
		local changed = P.bubble.screen ~= ScreenDialog(P.current.view)
		ns.ShowFriendlyPlates(not ScreenDialog(P.current.view) and self.db.plates and P.npcGuid ~= nil, "dialog")
		P.Render(P.current.view)
		if (changed or P.floating) and P.current then
			PlaceCurrent()
		elseif Dialog.anchorPlate then
			ns.SetBubblePlate(Dialog.anchorPlate, "dialog", self.db.hidePlate)
		end
		NotifyCamera()
	end
end

-- The bubble is meant to be the conversation window: on once, then the player's choice stays.
function Dialog:OnInitialize()
	-- The trace is kept in the saved variables (the last 100 steps), to read it after /reload.
	if type(ns.db.bubbleTrace) ~= "table" then
		ns.db.bubbleTrace = {}
	end
	for _, line in ipairs(P.trace) do
		table.insert(ns.db.bubbleTrace, line)
	end
	P.trace = ns.db.bubbleTrace
	if self.db.onByDefault == nil then
		self.db.onByDefault = true
		self.db.enabled = true
	end
end

-- /fp blase verlauf: the last steps with their time.
function Dialog.PrintTrace()
	ns.ShowTrace(L.DIALOG_TRACE:format(#P.trace), P.trace)
end

function Dialog.OnPlateAdded(unit)
	removedPlates[unit] = nil
	Dialog.WatchPlate()
end

function Dialog.OnPlateRemoved(unit)
	if P.current then
		removedPlates[unit] = true
		Dialog.WatchPlate()
	end
end

-- /fp blase: state of the bubble and of what the conversation offers.
function Dialog.PrintStatus()
	local options = C_GossipInfo and C_GossipInfo.GetOptions and C_GossipInfo.GetOptions() or {}
	local available = C_GossipInfo and C_GossipInfo.GetAvailableQuests and C_GossipInfo.GetAvailableQuests() or {}
	local active = C_GossipInfo and C_GossipInfo.GetActiveQuests and C_GossipInfo.GetActiveQuests() or {}
	local point, relativeTo, relativePoint, x, y, height
	if P.bubble then
		-- At an NPC's plate the bubble is a restricted region: measuring it is an error, not nil.
		local ok
		ok, point, relativeTo, relativePoint, x, y = pcall(P.bubble.GetPoint, P.bubble, 1)
		if not ok then
			point, relativeTo, relativePoint, x, y = L.DIALOG_STATUS_RESTRICTED, nil, nil, nil, nil
		end
		local measured
		ok, measured = pcall(P.bubble.GetHeight, P.bubble)
		height = ok and ns.Number(measured, 0) or 0
	end
	ns.PrintAlways(L.DIALOG_STATUS, Dialog.db.enabled and YES or NO, P.bubble and YES or NO,
		P.bubble and P.bubble:IsShown() and YES or NO, height or 0,
		tostring(point), tostring(relativeTo and relativeTo.GetName and relativeTo:GetName() or relativeTo),
		tostring(relativePoint), ns.Number(x, 0), ns.Number(y, 0), #options, #available, #active,
		GossipFrame and GossipFrame:IsShown() and YES or NO, GossipFrame and ns.Number(GossipFrame:GetScale(), 0) or 0)
end

function Dialog:OnLogin()
	for _, window in ipairs({ GossipFrame, QuestFrame }) do
		if window then
			window:HookScript("OnHide", ns.Measured("Dialog: window hide", function(shown)
				Trace(L.DIALOG_TRACE_WINDOW_HIDE, WindowState(shown))
				Collapse(shown, false)
				HideIfWindowsGone()
			end))
			window:HookScript("OnShow", ns.Measured("Dialog: window show", function(shown)
				if Dialog.db.enabled and P.current and P.bubble and P.bubble:IsShown() then
					Collapse(shown, true)
				end
			end))
		end
	end
	HookWindows()
	ns.OnAddOnLoaded("Blizzard_TrainerUI", HookWindows)
	ns.OnAddOnLoaded("Spoken", function()
		ns.After("Dialog: Spoken ready", 0, function()
			if self.db.cinematic or self.db.profile or self.cdb.spokenStyleBeforeCinematic then self:Apply() end
		end)
	end)
	self:Apply()
	-- Build the hidden shell during login warmup. Prepare common rows in separate slices.
	ns.After("Dialog: prepare bubble", 2, function()
		if P.bubble or not self.db.enabled or InCombatLockdown() then
			return
		end
		P.bubble = CreateBubble()
		ns.RunSliced("Dialog: prepare rows", 6, function(index)
			if P.current or not self.db.enabled or InCombatLockdown() then
				return
			end
			if index <= 3 then
				local row = Pooled(P.bubble, "row", index, CreateRow)
				if index == 1 and not row.Glow then
					CreateRowGlow(row)
				end
			elseif index <= 5 then
				Pooled(P.bubble, "text", index - 3, CreateText)
			else
				Pooled(P.bubble, "button", 1, CreateButton)
			end
		end)
	end)
end

function Dialog:OnOptionChanged()
	self:Apply()
end

Dialog.options = {
	{ key = "enabled", type = "toggle", name = L.DIALOG_ENABLE, desc = L.DIALOG_ENABLE_DESC, new = true },
	{ key = "plates", type = "toggle", name = L.DIALOG_PLATES, desc = L.DIALOG_PLATES_DESC, parent = "enabled" },
	{ key = "style", type = "dropdown", name = L.DIALOG_STYLE, desc = L.DIALOG_STYLE_DESC, parent = "enabled", values = {
		{ "PLAYER", L.DIALOG_STYLE_PLAYER }, { "DARK", L.DIALOG_STYLE_DARK },
	} },
	{ key = "textSpeed", type = "dropdown", name = L.DIALOG_SPEED, desc = L.DIALOG_SPEED_DESC, parent = "enabled", values = {
		{ "INSTANT", L.DIALOG_SPEED_INSTANT }, { "NORMAL", L.DIALOG_SPEED_NORMAL }, { "SLOW", L.DIALOG_SPEED_SLOW },
	}, new = true },
	{ key = "portrait", type = "toggle", name = L.DIALOG_PORTRAIT, desc = L.DIALOG_PORTRAIT_DESC, parent = "enabled", new = true },
	{ key = "portraitAnimation", type = "toggle", name = L.DIALOG_PORTRAIT_ANIMATION, desc = L.DIALOG_PORTRAIT_ANIMATION_DESC, parent = "portrait" },
	{ key = "portraitText", type = "toggle", name = L.DIALOG_PORTRAIT_TEXT, desc = L.DIALOG_PORTRAIT_TEXT_DESC, parent = "portrait" },
	{ key = "cinematic", type = "toggle", name = L.DIALOG_CINEMATIC, desc = L.DIALOG_CINEMATIC_DESC, parent = "enabled" },
	{ key = "profile", type = "toggle", name = L.DIALOG_PROFILE, desc = L.DIALOG_PROFILE_DESC, parent = "enabled", new = true },
	{ key = "filmSound", type = "toggle", name = L.DIALOG_FILM_SOUND, desc = L.DIALOG_FILM_SOUND_DESC, parent = "profile",
		new = true },
	{ key = "filmSoundChoice", type = "dropdown", name = L.DIALOG_FILM_SOUND_CHOICE, parent = "filmSound", new = true,
		values = function() return P.Film.SoundValues() end },
	{ key = "filmSoundTest", type = "button", name = L.DIALOG_FILM_SOUND_TEST, text = L.QUESTS_TEST, func = function()
		P.Film.PlaySound(Dialog.db.filmSoundChoice)
	end },
	{ key = "hidePlate", type = "toggle", name = L.DIALOG_HIDE_PLATE, desc = L.DIALOG_HIDE_PLATE_DESC, parent = "enabled", new = true },
	{ key = "onScreen", type = "toggle", name = L.DIALOG_ONSCREEN, desc = L.DIALOG_ONSCREEN_DESC, parent = "enabled", new = true },
	{ key = "camera", type = "toggle", name = L.DIALOG_CAMERA, desc = L.DIALOG_CAMERA_DESC, parent = "enabled", new = true },
	{ key = "fallback", type = "toggle", name = L.DIALOG_FALLBACK, desc = L.DIALOG_FALLBACK_DESC, parent = "enabled" },
	{ key = "merchant", type = "toggle", name = L.DIALOG_MERCHANT, desc = L.DIALOG_MERCHANT_DESC, parent = "enabled", new = true },
	{ key = "merchantHide", type = "toggle", name = L.DIALOG_MERCHANT_HIDE, desc = L.DIALOG_MERCHANT_HIDE_DESC, parent = "merchant", new = true },
	{ key = "merchantGroups", type = "toggle", name = L.DIALOG_MERCHANT_GROUPS, desc = L.DIALOG_MERCHANT_GROUPS_DESC, parent = "merchant", new = true },
	{ key = "trainer", type = "toggle", name = L.DIALOG_TRAINER, desc = L.DIALOG_TRAINER_DESC, parent = "enabled", new = true },
	{ key = "skipServiceIntro", type = "toggle", name = L.DIALOG_SKIP_SERVICE_INTRO,
		desc = L.DIALOG_SKIP_SERVICE_INTRO_DESC, parent = "enabled" },
}
