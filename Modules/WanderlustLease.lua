-- Wanderlust: Soft-hide lease for Helpers' angler mode: avoids 20-50 ms SetUIVisibility stalls
local _, ns = ...
local L = ns.L
local Wanderlust = ns:GetModule("Wanderlust")
local P = ns.WanderlustPrivate
local ActivityBlocked, BAG_KEY_PEEK_SECONDS, CancelTimer = P.ActivityBlocked, P.BAG_KEY_PEEK_SECONDS, P.CancelTimer
local ClearTeleport, DialogHandlesEvent, EndPeek, EnterSoftHide = P.ClearTeleport, P.DialogHandlesEvent, P.EndPeek, P.EnterSoftHide
local ExitSoftHide, FadeFishingExtras, HardBlocked = P.ExitSoftHide, P.FadeFishingExtras, P.HardBlocked
local HideUI, MIN_TELEPORT_CAST_MS, PEEK_INTERVAL = P.HideUI, P.MIN_TELEPORT_CAST_MS, P.PEEK_INTERVAL
local QUIET_SECONDS, RestoreFishingExtras, SOFT_HARD_CHECK_INTERVAL = P.QUIET_SECONDS, P.RestoreFishingExtras, P.SOFT_HARD_CHECK_INTERVAL
local SetInterfaceVisibility, SyncSoftChat, SyncSoftPeek = P.SetInterfaceVisibility, P.SyncSoftChat, P.SyncSoftPeek
local TELEPORT_TRANSITION, UpdateHiddenChat, UpdatePeekDriver = P.TELEPORT_TRANSITION, P.UpdateHiddenChat, P.UpdatePeekDriver
local WindowShown = P.WindowShown

-- Soft-hide lease for Helpers' angler mode: avoids 20-50 ms SetUIVisibility stalls
-- while preserving exact original alphas if Wanderlust is also active.
function Wanderlust.SetFishingHidden(active)
	if active then
		if P.fishingHidden then return true end
		if P.peek or (not P.softHidden and not UIParent:IsShown()) then
			return false
		end
		P.fishingHidden = true
		if P.softHidden then
			FadeFishingExtras(P.softHidden)
		else
			EnterSoftHide()
		end
		SyncSoftPeek()
		UpdatePeekDriver()
		return true
	end
	if not P.fishingHidden then return false end
	P.fishingHidden = nil
	if P.hidUI and Wanderlust.db.enabled then
		if Wanderlust.db.softHide then
			RestoreFishingExtras(P.softHidden)
			P.UpdateHiddenUI()
		else
			ExitSoftHide()
			HideUI()
		end
	else
		ExitSoftHide()
		UpdatePeekDriver()
	end
	return true
end

P.StartTimer = function()
	CancelTimer()
	-- hidUI: the interface is Wanderlust's, also while it is see-through over the minimap.
	if not Wanderlust.db.enabled or InCombatLockdown() or not UIParent:IsShown() or P.hidUI then
		return
	end
	P.blocked = ActivityBlocked()
	if P.blocked then return end
	if P.teleport then
		if not P.teleport.ending then HideUI() end
		return
	end
	local pending
	pending = ns.NewTimer("Wanderlust: hide interface", QUIET_SECONDS, function()
		if P.timer ~= pending then
			return
		end
		P.timer = nil
		if Wanderlust.db.enabled and not InCombatLockdown() and UIParent:IsShown() then
			P.blocked = ActivityBlocked()
			if not P.blocked then HideUI() end
		end
	end)
	P.timer = pending
end

local function OnUIShown()
	if P.peek then return end -- Wanderlust's own see-through reveal over the minimap
	-- Escape, Toggle UI and other features give the player another full minute.
	-- A later manual hide now belongs to the player, not to Wanderlust.
	ClearTeleport()
	P.hidUI = nil
	P.UpdateHiddenUI()
	if not P.restoring then
		P.StartTimer()
	end
end

local function OnUIHidden()
	if P.hidingUI then return end
	local now = ns.Number(GetTime(), 0)
	local fromSoftToggle = P.softHidden ~= nil or (P.escRestoredAt ~= nil and P.escRestoredAt == now)
	if not fromSoftToggle then return end
	P.escRestoredAt = nil
	P.fishingHidden = nil
	ClearTeleport()
	ExitSoftHide()
	P.hidUI = nil
	P.UpdateHiddenUI()
	if InCombatLockdown() then return end
	-- In soft-hide mode UIParent stayed shown, so pressing Alt+Z (TOGGLEUI) hid UIParent instead of
	-- revealing the interface. Bring UIParent back right away so one keypress restores the UI.
	ns.After("Wanderlust: toggle ui restore", 0, function()
		if not UIParent:IsShown() then
			P.restoring = true
			SetInterfaceVisibility(true)
			P.restoring = nil
			P.StartTimer()
		end
	end)
end

P.EnsureUIHideHook = function()
	if P.uiHideHooked then return end
	P.uiHideHooked = true
	UIParent:HookScript("OnHide", ns.Measured("Wanderlust: interface hidden", OnUIHidden))
end

local function Stop()
	CancelTimer()
	P.RestoreUI()
end

local function RefreshActivity()
	if not Wanderlust.db.enabled or InCombatLockdown() then return end
	if P.softHidden and not UIParent:IsShown() then
		-- The player manually hid UIParent (Alt+Z): hand visibility ownership back cleanly.
		P.fishingHidden = nil
		ExitSoftHide()
		ClearTeleport()
		P.hidUI = nil
		P.UpdateHiddenUI()
		return
	end
	if HardBlocked() then
		P.blocked = true
		if P.hidUI then Stop() else CancelTimer() end
	elseif P.SoftBlocked() then
		if P.hidUI then
			P.SyncPeek()
		else
			P.blocked = true
			CancelTimer()
		end
	elseif P.hidUI then
		if P.peek or P.softHidden then P.SyncPeek() end
	elseif P.blocked then
		P.blocked = false
		P.StartTimer()
	end
end

P.CheckPeek = function()
	P.bagJustClosed = nil
	if InCombatLockdown() then return end -- the combat events bring the whole interface back
	if P.peek or P.softHidden then
		if not UIParent:IsShown() then
			-- The player hid the interface: it stays hidden and is no longer Wanderlust's.
			P.fishingHidden = nil
			EndPeek(false)
			ExitSoftHide()
			ClearTeleport()
			P.hidUI = nil
			P.UpdateHiddenUI()
			return
		end
		-- Classic see-through peek checks hard blockers immediately; soft hide throttles the
		-- full panel scan (standard windows also trigger events and activityTicker runs every 1s).
		local checkHard = P.peek ~= nil
		if not checkHard then
			P.softHardCheckElapsed = P.softHardCheckElapsed + PEEK_INTERVAL
			if P.softHardCheckElapsed >= SOFT_HARD_CHECK_INTERVAL then
				P.softHardCheckElapsed = 0
				checkHard = true
			end
		end
		if checkHard and HardBlocked() then
			P.blocked = true
			Stop()
			return
		end
	end
	P.SyncPeek()
end

P.UpdateHiddenUI = function(skipSoftChat)
	local hidden = P.hidUI and Wanderlust.db.enabled
	UpdateHiddenChat()
	ns:GetModule("Tooltip").SetWanderlustHover(hidden and Wanderlust.db.hoverText or false)
	if P.softHidden then
		if hidden or P.fishingHidden then
			if not skipSoftChat then
				SyncSoftChat()
			end
			SyncSoftPeek()
			UpdatePeekDriver()
		else
			ExitSoftHide()
			UpdatePeekDriver()
		end
	elseif not hidden or P.peek then
		P.SyncPeek()
	else
		UpdatePeekDriver()
	end
end

local function InteractionOpened()
	P.blocked = true
	Stop()
end

local function BagOpened()
	P.bagJustClosed = nil
	if Wanderlust.db.showBags then
		P.bagKeyUntil = nil
		if P.hidUI then
			P.SyncPeek()
		else
			P.blocked = true
			CancelTimer()
		end
	else
		InteractionOpened()
	end
end

local function BagKeyPressed()
	if P.bagJustClosed then
		P.bagJustClosed = nil
		return
	end
	if P.hidUI and Wanderlust.db.enabled and Wanderlust.db.showBags
		and not P.peek and not UIParent:IsShown() and not InCombatLockdown() then
		P.bagKeyUntil = ns.Number(GetTime(), 0) + BAG_KEY_PEEK_SECONDS
		P.SyncPeek()
	end
end

local function DialogOpened(_, event, interactionType)
	if Wanderlust.db.showBubbles and DialogHandlesEvent(event, interactionType) then
		if not P.hidUI then
			P.blocked = true
			CancelTimer()
		end
		ns.After("Wanderlust: dialog opened", 0, RefreshActivity)
	else
		InteractionOpened()
	end
end

function Wanderlust.OnDialogChanged()
	if not Wanderlust.db.enabled or InCombatLockdown() then return end
	RefreshActivity()
end

local function ChatInputOpened()
	if not P.hidUI then return end
	-- Let the edit box take focus before moving it back to the visible interface.
	ns.After("Wanderlust: chat input", 0, function()
		if P.hidUI and WindowShown(ChatEdit_GetActiveWindow()) then InteractionOpened() end
	end)
end

-- The bank's OnShow buys a free first tab (protected C_Bank.PurchaseBankTab). The interaction event reaches
-- Blizzard first: if Wanderlust's SetUIVisibility(true) only afterwards made the shown bank visible, that OnShow
-- ran tainted and the purchase was blocked. BankFrame_Open sets the portrait right before ShowUIPanel.
local function BankOpening()
	if Wanderlust.db.enabled then InteractionOpened() end
end

local professionSpells, professionNames
local nativeProfessions = {}

local function InvalidateProfessions()
	professionSpells, professionNames = nil, nil
end

local function ReadProfessions()
	professionSpells, professionNames = {}, {}
	for _, index in pairs({ GetProfessions() }) do
		local _, _, _, _, count, offset = GetProfessionInfo(index)
		if count and offset then
			for slot = offset + 1, offset + count do
				local spell = C_SpellBook.GetSpellBookItemInfo(slot, Enum.SpellBookSpellBank.Player)
				if spell then
					local id = ns.Number(spell.spellID)
					if id then professionSpells[id] = true end
					if type(spell.name) == "string" and not ns.Secret(spell.name) then
						professionNames[spell.name] = true
					end
				end
			end
		end
	end
end

local function IsProfessionSpell(event, spellID)
	local tradeskill
	if event == "UNIT_SPELLCAST_START" then
		tradeskill = select(6, UnitCastingInfo("player"))
	elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
		tradeskill = select(6, UnitChannelInfo("player"))
	end
	if tradeskill == true then
		-- Keep the native classification for SUCCEEDED, after cast info disappears.
		-- A skill-up can invalidate the spellbook cache before that event arrives.
		if spellID then nativeProfessions[spellID] = true end
		return true
	end
	if not spellID then return false end
	if nativeProfessions[spellID] then return true end
	if not professionSpells then ReadProfessions() end
	if professionSpells[spellID] == nil then
		local info = C_TradeSkillUI.GetProfessionInfoByRecipeID(spellID)
		local name = C_Spell.GetSpellName(spellID)
		-- The cast can use a different rank ID than the spellbook (notably Fishing).
		professionSpells[spellID] = (info and ns.Number(info.professionID, 0) > 0)
			or (type(name) == "string" and not ns.Secret(name) and professionNames[name]) or false
	end
	return professionSpells[spellID]
end

local function FinishTeleport()
	P.RestoreUI()
	P.StartTimer()
end

local function ScheduleTeleportFinish(seconds)
	if P.teleport.timer then P.teleport.timer:Cancel() end
	local pending
	pending = ns.NewTimer("Wanderlust: teleport finish", seconds, function()
		if P.teleport and P.teleport.timer == pending then FinishTeleport() end
	end)
	P.teleport.timer = pending
end

local function AwaitTeleportArrival()
	if P.teleport.ending then return end
	-- STOP can precede success and the loading screen. Same-map arrivals also need a finish.
	P.teleport.ending = true
	ScheduleTeleportFinish(TELEPORT_TRANSITION)
end

local function StartTeleport(event, guid, spellID)
	if not Wanderlust.db.hideTeleports or not spellID or ns.Secret(guid) or not guid then return false end
	local channel = event == "UNIT_SPELLCAST_CHANNEL_START"
	local readCast = channel and UnitChannelInfo or UnitCastingInfo
	local _, _, _, startMS, endMS = readCast("player")
	startMS, endMS = ns.Number(startMS), ns.Number(endMS)
	if not startMS or not endMS or endMS - startMS < MIN_TELEPORT_CAST_MS
		or not ns:GetModule("Teleports").IsTravelSpell(spellID) then
		return false
	end
	ClearTeleport()
	P.teleport = { guid = guid, channel = channel }
	-- Recover at the end of the cast even if no terminal event arrives.
	ScheduleTeleportFinish((endMS - startMS) / 1000 + 1)
	P.StartTimer()
	return true
end

local function OnTeleportStopped(_, event, unit, guid)
	if not P.teleport or ns.Secret(unit) or unit ~= "player" or ns.Secret(guid) or guid ~= P.teleport.guid then return end
	if event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
		if (event == "UNIT_SPELLCAST_CHANNEL_STOP") == P.teleport.channel then
			AwaitTeleportArrival()
		end
	else
		FinishTeleport()
	end
end

local function OnSpellCast(_, event, unit, guid, spellID)
	if ns.Secret(unit) or unit ~= "player" then return end
	if InCombatLockdown() then
		Stop()
		return
	end
	if not P.hidUI and not UIParent:IsShown() then return end
	spellID = ns.Number(spellID)
	if event == "UNIT_SPELLCAST_SUCCEEDED" then
		if P.teleport then
			if not P.teleport.channel and not ns.Secret(guid) and guid == P.teleport.guid then
				AwaitTeleportArrival()
			end
			return
		end
	elseif StartTeleport(event, guid, spellID) then
		return
	end
	if not Wanderlust.db.showProfessions and IsProfessionSpell(event, spellID) then return end
	P.RestoreUI()
	P.StartTimer()
end

local function EnteringWorld()
	if P.teleport then P.RestoreUI() end
	P.StartTimer()
end

local function InteractionClosed(_, event)
	if event == "BAG_CLOSED" and P.hidUI and P.peek and Wanderlust.db.showBags then
		P.bagJustClosed = true
	end
	-- The closing event can precede the native frame's OnHide. Check next frame,
	-- also allowing a gossip-to-quest transition to open its replacement window.
	ns.After("Wanderlust: interaction closed", 0, function()
		if P.hidUI or P.blocked then
			RefreshActivity()
		else
			P.StartTimer()
		end
	end)
end

function Wanderlust:Apply()
	local enabled = self.db.enabled
	if P.teleport and not self.db.hideTeleports then Stop() end
	InvalidateProfessions()
	nativeProfessions = {}
	if enabled and not P.hooked then
		P.hooked = true
		UIParent:HookScript("OnShow", ns.Measured("Wanderlust: interface shown", OnUIShown))
		P.EnsureUIHideHook()
		if GameMenuFrame and GameMenuFrame.HookScript then
			GameMenuFrame:HookScript("OnShow", ns.Measured("Wanderlust: game menu shown", function()
				if Wanderlust.db.enabled and P.hidUI then InteractionOpened() end
			end))
		end
		EventRegistry:RegisterCallback("ChatFrame.OnEditBoxShow", ns.Measured("Wanderlust: chat opened", ChatInputOpened), self)
		if BankFrame and BankFrame.SetPortraitToUnit then
			hooksecurefunc(BankFrame, "SetPortraitToUnit", ns.Measured("Wanderlust: bank opening", BankOpening))
		end
		local onBagKey = ns.Measured("Wanderlust: bag key", BagKeyPressed)
		for _, name in ipairs({ "ToggleAllBags", "ToggleBackpack", "ToggleBag" }) do
			if _G[name] then hooksecurefunc(name, onBagKey) end
		end
	end
	self:ToggleEvent("PLAYER_REGEN_DISABLED", enabled, Stop)
	self:ToggleEvent("PLAYER_REGEN_ENABLED", enabled, P.StartTimer)
	self:ToggleEvent("PLAYER_ENTERING_WORLD", enabled, EnteringWorld)
	self:ToggleEvent("PLAYER_LEAVING_WORLD", enabled, Stop)
	self:ToggleEvent("PLAYER_LOGOUT", enabled, Stop)
	local watchTarget = enabled and self.db.showOnTarget
	self:ToggleEvent("PLAYER_TARGET_CHANGED", watchTarget, RefreshActivity)
	self:ToggleEvent("PLAYER_FOCUS_CHANGED", watchTarget, RefreshActivity)
	for _, event in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_SUCCEEDED" }) do
		self:TogglePlayerEvent(event, enabled, OnSpellCast)
	end
	for _, event in ipairs({ "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_FAILED",
		"UNIT_SPELLCAST_FAILED_QUIET", "UNIT_SPELLCAST_INTERRUPTED" }) do
		self:TogglePlayerEvent(event, enabled and self.db.hideTeleports, OnTeleportStopped)
	end
	for _, event in ipairs({ "SPELLS_CHANGED", "SKILL_LINES_CHANGED" }) do
		self:ToggleEvent(event, enabled and not self.db.showProfessions, InvalidateProfessions)
	end
	for _, event in ipairs({ "GOSSIP_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE",
		"MERCHANT_SHOW", "TRAINER_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" }) do
		self:ToggleEvent(event, enabled, DialogOpened)
	end
	self:ToggleEvent("BAG_OPEN", enabled, BagOpened)
	for _, event in ipairs({ "AUCTION_HOUSE_SHOW", "BANKFRAME_OPENED", "GUILDBANKFRAME_OPENED",
		"MAIL_SHOW", "TRADE_SHOW", "LOOT_OPENED", "TAXIMAP_OPENED" }) do
		self:ToggleEvent(event, enabled, InteractionOpened)
	end
	for _, event in ipairs({ "GOSSIP_CLOSED", "QUEST_FINISHED", "MERCHANT_CLOSED", "TRAINER_CLOSED", "BAG_CLOSED",
		"AUCTION_HOUSE_CLOSED", "BANKFRAME_CLOSED", "GUILDBANKFRAME_CLOSED", "MAIL_CLOSED", "TRADE_CLOSED", "LOOT_CLOSED",
		"TAXIMAP_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" }) do
		self:ToggleEvent(event, enabled, InteractionClosed)
	end
	if enabled then
		-- Catch direct frame Show/Hide calls and newly created addon windows too.
		if not P.activityTicker then
			P.activityTicker = ns.NewTicker("Wanderlust: window activity", 1, RefreshActivity)
		end
		RefreshActivity()
		P.StartTimer()
	else
		if P.activityTicker then
			P.activityTicker:Cancel()
			P.activityTicker = nil
		end
		P.blocked = nil
		Stop()
	end
	P.UpdateHiddenUI()
end

function Wanderlust:OnLogin()
	self:Apply()
end

function Wanderlust:OnOptionChanged(key)
	if key == "hoverText" or key == "showChat" then
		P.UpdateHiddenUI()
	elseif key == "softHide" then
		if P.hidUI and self.db.enabled and not InCombatLockdown() and not P.fishingHidden then
			local keepTeleport = P.teleport
			P.teleport = nil
			P.RestoreUI()
			P.teleport = keepTeleport
			if not ActivityBlocked() then
				HideUI()
			end
		end
	else
		self:Apply()
	end
end

Wanderlust.options = {
	{ key = "enabled", type = "toggle", name = L.WANDERLUST_TITLE, desc = L.WANDERLUST_DESC },
	{ key = "softHide", type = "toggle", name = L.WANDERLUST_SOFT_HIDE, desc = L.WANDERLUST_SOFT_HIDE_DESC, parent = "enabled", new = true },
	{ key = "minimapMouseover", type = "toggle", name = L.WANDERLUST_MINIMAP, desc = L.WANDERLUST_MINIMAP_DESC, parent = "enabled" },
	{ key = "hoverText", type = "toggle", name = L.WANDERLUST_HOVER_TEXT, desc = L.WANDERLUST_HOVER_TEXT_DESC, parent = "enabled" },
	{ key = "showChat", type = "toggle", name = L.WANDERLUST_CHAT, desc = L.WANDERLUST_CHAT_DESC, parent = "enabled" },
	{ key = "showBags", type = "toggle", name = L.WANDERLUST_BAGS, desc = L.WANDERLUST_BAGS_DESC, parent = "enabled", new = true },
	{ key = "showBubbles", type = "toggle", name = L.WANDERLUST_BUBBLES, desc = L.WANDERLUST_BUBBLES_DESC, parent = "enabled", new = true },
	{ key = "hideTeleports", type = "toggle", name = L.WANDERLUST_TELEPORTS, desc = L.WANDERLUST_TELEPORTS_DESC, parent = "enabled" },
	{ key = "showOnTarget", type = "toggle", name = L.WANDERLUST_TARGET, desc = L.WANDERLUST_TARGET_DESC, parent = "enabled", new = true },
	{ key = "showProfessions", type = "toggle", name = L.WANDERLUST_PROFESSIONS, desc = L.WANDERLUST_PROFESSIONS_DESC, parent = "enabled" },
}
