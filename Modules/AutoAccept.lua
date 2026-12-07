-- Answers requests automatically: resurrection, summons, group invites from friends and guild members,
-- and (optionally) declines duels. Blizzard's own dialogs still appear whenever a request is left alone.
local _, ns = ...
local L = ns.L

local AutoAccept = ns:NewModule("AutoAccept", {
	title = L.AUTOACCEPT_TITLE,
	order = 5.26,
	defaults = {
		resurrect = true,
		summon = true,
		invite = true,
		declineDuels = false,
	},
})

-- true/false for a readable flag, nil for a secret one (then the request is left to the player).
local function Flag(value)
	if issecretvalue and issecretvalue(value) then
		return nil
	end
	return value and true or false
end
AutoAccept.Flag = Flag

local function Call(fn, ...)
	if type(fn) == "function" then
		return fn(...)
	end
end

-- A secret answer counts as hardcore, so nothing is accepted on a guess.
local function IsHardcore()
	if not (C_GameRules and C_GameRules.IsHardcoreActive) then
		return false
	end
	return Flag(C_GameRules.IsHardcoreActive()) ~= false
end

---------------------------------------------------------------------------
-- Rules (no side effects, tested without the game)
---------------------------------------------------------------------------

-- Resurrection: never in hardcore, during a boss encounter, or while the resurrecter fights (combat res).
function AutoAccept.ShouldAcceptResurrect(offerer)
	if IsHardcore() then
		return false
	end
	if Flag(Call(IsEncounterInProgress)) ~= false then
		return false
	end
	if type(offerer) == "string" and offerer ~= "" then
		return Flag(UnitAffectingCombat(offerer)) == false
	end
	return true
end

-- Summon: only an ordinary one (no scenario, no skip of the starting area). "wait" = after combat.
function AutoAccept.SummonDecision()
	if not C_SummonInfo then
		return "no"
	end
	local summoner = Call(C_SummonInfo.GetSummonConfirmSummoner)
	local timeLeft = Call(C_SummonInfo.GetSummonConfirmTimeLeft)
	if not summoner or type(timeLeft) ~= "number" or timeLeft <= 0 then
		return "no"
	end
	local scenario = Enum and Enum.SummonReason and Enum.SummonReason.Scenario
	if scenario and Call(C_SummonInfo.GetSummonReason) == scenario then
		return "no"
	end
	if Call(C_SummonInfo.IsSummonSkippingStartExperience) then
		return "no"
	end
	if InCombatLockdown() or Flag(UnitAffectingCombat("player")) ~= false then
		return "wait"
	end
	if not Call(PlayerCanTeleport) then
		return "no"
	end
	return "yes"
end

-- Inviter is a character friend, a Battle.net friend or a guild member.
function AutoAccept.IsTrusted(guid)
	if type(guid) ~= "string" or guid == "" then
		return false
	end
	if C_FriendList and Call(C_FriendList.IsFriend, guid) then
		return true
	end
	if C_BattleNet and Call(C_BattleNet.GetGameAccountInfoByGUID, guid) then
		return true
	end
	return Call(IsGuildMember, guid) and true or false
end

-- Invite: never with a role choice, during a quest session or when it would end a queue.
function AutoAccept.ShouldAcceptInvite(tank, healer, damage, guid, questSession)
	if tank or healer or damage or questSession then
		return false
	end
	if Call(WillAcceptInviteRemoveQueues) then
		return false
	end
	return AutoAccept.IsTrusted(guid)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local function OnResurrectRequest(_, _, offerer)
	if not AutoAccept.ShouldAcceptResurrect(offerer) then
		return
	end
	AcceptResurrect()
	-- Blizzard hides its dialog itself on PLAYER_ALIVE.
	ns.Print(L.AUTOACCEPT_RESURRECTED, offerer or "?")
end

local function TrySummon()
	local decision = AutoAccept.SummonDecision()
	AutoAccept:ToggleEvent("PLAYER_REGEN_ENABLED", decision == "wait", TrySummon)
	if decision ~= "yes" then
		return
	end
	local summoner = C_SummonInfo.GetSummonConfirmSummoner()
	local area = Call(C_SummonInfo.GetSummonConfirmAreaName) or "?"
	C_SummonInfo.ConfirmSummon()
	StaticPopup_Hide("CONFIRM_SUMMON")
	ns.Print(L.AUTOACCEPT_SUMMONED, summoner or "?", area)
end

-- One frame later, so Blizzard's dialog is already up and can be closed.
local function OnConfirmSummon()
	ns.After("AutoAccept: summon", 0, TrySummon)
end

local function OnCancelSummon()
	AutoAccept:UnregisterEvent("PLAYER_REGEN_ENABLED")
end

-- The invite dialog declines when it is hidden without its own accept button, so it is only closed
-- once the group exists.
local function OnRosterUpdate()
	if not IsInGroup() then
		return
	end
	AutoAccept:UnregisterEvent("GROUP_ROSTER_UPDATE")
	StaticPopup_Hide("PARTY_INVITE")
end

local function OnPartyInvite(_, _, name, tank, healer, damage, _, _, _, guid, questSession)
	if not AutoAccept.ShouldAcceptInvite(tank, healer, damage, guid, questSession) then
		return
	end
	AutoAccept:RegisterEvent("GROUP_ROSTER_UPDATE", OnRosterUpdate)
	AcceptGroup()
	ns.Print(L.AUTOACCEPT_INVITED, name or "?")
end

local function OnDuelRequested(_, event, name)
	CancelDuel()
	local which = event == "DUEL_TO_THE_DEATH_REQUESTED" and "DUEL_TO_THE_DEATH_REQUESTED" or "DUEL_REQUESTED"
	ns.After("AutoAccept: duel dialog", 0, function()
		StaticPopup_Hide(which)
	end)
	ns.Print(L.AUTOACCEPT_DUEL_DECLINED, name or "?")
end

function AutoAccept:Apply()
	local db = self.db
	self:ToggleEvent("RESURRECT_REQUEST", db.resurrect, OnResurrectRequest)
	self:ToggleEvent("CONFIRM_SUMMON", db.summon, OnConfirmSummon)
	self:ToggleEvent("CANCEL_SUMMON", db.summon, OnCancelSummon)
	if not db.summon then
		self:UnregisterEvent("PLAYER_REGEN_ENABLED")
	end
	self:ToggleEvent("PARTY_INVITE_REQUEST", db.invite, OnPartyInvite)
	if not db.invite then
		self:UnregisterEvent("GROUP_ROSTER_UPDATE")
	end
	self:ToggleEvent("DUEL_REQUESTED", db.declineDuels, OnDuelRequested)
	self:ToggleEvent("DUEL_TO_THE_DEATH_REQUESTED", db.declineDuels, OnDuelRequested)
end

function AutoAccept:OnLogin()
	self:Apply()
end

function AutoAccept:OnOptionChanged()
	self:Apply()
end

AutoAccept.options = {
	{ key = "resurrect", type = "toggle", name = L.AUTOACCEPT_RESURRECT, desc = L.AUTOACCEPT_RESURRECT_DESC, new = true },
	{ key = "summon", type = "toggle", name = L.AUTOACCEPT_SUMMON, desc = L.AUTOACCEPT_SUMMON_DESC, new = true },
	{ key = "invite", type = "toggle", name = L.AUTOACCEPT_INVITE, desc = L.AUTOACCEPT_INVITE_DESC, new = true },
	{ key = "declineDuels", type = "toggle", name = L.AUTOACCEPT_DUELS, desc = L.AUTOACCEPT_DUELS_DESC, new = true },
}
