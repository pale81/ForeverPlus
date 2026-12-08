-- AutoSheath: gently sheathes drawn weapons after a brief idle period in resting areas
-- (cities and inns) outside combat. Respects manual ToggleSheath calls while standing still.
local _, ns = ...
local L = ns.L

local AutoSheath = ns:NewModule("AutoSheath", {
	title = L.AUTOSHEATH_TITLE,
	order = 16.05,
	defaults = {
		enabled = false,
		delay = 5,
	},
})

local POLL_INTERVAL = 0.5  -- seconds between idle checks while resting
local RETRY_COOLDOWN = 30  -- backoff if ToggleSheath leaves weapons drawn
local MIN_DELAY, MAX_DELAY = 2, 20

local state = { idleSince = nil, manualHold = false, attemptAt = nil }
local ticker, hooked, callingOwn

local function SafeBool(fn, ...)
	if type(fn) ~= "function" then
		return false
	end
	local value = fn(...)
	if ns.Secret(value) then
		return nil
	end
	return value and true or false
end

local function SheathDrawn()
	if type(GetSheathState) ~= "function" then
		return false
	end
	local sheath = ns.Number(GetSheathState())
	return sheath == 2 or sheath == 3
end

local function IsBusy()
	if type(UnitCastingInfo) == "function" then
		local cast = UnitCastingInfo("player")
		if ns.Secret(cast) or cast ~= nil then
			return true
		end
	end
	if type(UnitChannelInfo) == "function" then
		local channel = UnitChannelInfo("player")
		if ns.Secret(channel) or channel ~= nil then
			return true
		end
	end
	for _, fn in ipairs({ UnitIsDeadOrGhost, UnitOnTaxi }) do
		local flag = SafeBool(fn, "player")
		if flag ~= false then
			return true
		end
	end
	for _, fn in ipairs({ IsMounted, IsFlying, IsSwimming, IsFalling, IsStealthed }) do
		if type(fn) == "function" then
			local flag = SafeBool(fn)
			if flag ~= false then
				return true
			end
		end
	end
	return false
end

-- Pure state transition for deterministic tests.
-- snap: { resting = bool, combat = bool, moving = bool, busy = bool, drawn = bool }
-- Returns true when weapons should be sheathed now.
function AutoSheath.Step(s, now, delay, snap)
	if not snap.resting or snap.combat or snap.moving or snap.busy then
		s.idleSince = nil
		if not snap.resting or snap.combat or snap.moving then
			s.manualHold = false
			s.attemptAt = nil
		end
		return false
	end
	if not snap.drawn then
		s.idleSince = nil
		s.manualHold = false
		s.attemptAt = nil
		return false
	end
	if s.manualHold then
		s.idleSince = nil
		return false
	end
	if s.attemptAt and now - s.attemptAt < RETRY_COOLDOWN then
		return false
	end
	if not s.idleSince then
		s.idleSince = now
		return false
	end
	if now - s.idleSince < delay then
		return false
	end
	s.idleSince = nil
	s.attemptAt = now
	return true
end

function AutoSheath.OnManualToggle(drawn)
	if drawn then
		state.manualHold = true
		state.idleSince = nil
	else
		state.manualHold = false
		state.idleSince = nil
		state.attemptAt = nil
	end
end

local function ResetState()
	state.idleSince = nil
	state.manualHold = false
	state.attemptAt = nil
end

local function StopTicker()
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
end

local function Snapshot()
	local resting = SafeBool(IsResting) == true
	local combat = InCombatLockdown() or SafeBool(UnitAffectingCombat, "player") ~= false
	local speed = type(GetUnitSpeed) == "function" and ns.Number((GetUnitSpeed("player")), 0) or 0
	return {
		resting = resting,
		combat = combat,
		moving = speed > 0,
		busy = IsBusy(),
		drawn = SheathDrawn(),
	}
end

local function SheatheNow()
	if type(ToggleSheath) ~= "function" or InCombatLockdown() then
		return
	end
	callingOwn = true
	pcall(ToggleSheath)
	callingOwn = false
end

function AutoSheath.CheckNow(now)
	if not (AutoSheath.db and AutoSheath.db.enabled) then
		return false
	end
	local delay = math.max(MIN_DELAY, math.min(MAX_DELAY, ns.Number(AutoSheath.db.delay, 5)))
	now = ns.Number(now) or ns.Number(GetTime(), 0)
	if AutoSheath.Step(state, now, delay, Snapshot()) then
		SheatheNow()
		return true
	end
	return false
end

local ScheduleWatch

local function OnTick()
	ticker = nil
	if not (AutoSheath.db and AutoSheath.db.enabled) then
		return
	end
	if SafeBool(IsResting) ~= true or InCombatLockdown() then
		ResetState()
		return
	end
	AutoSheath.CheckNow()
	ScheduleWatch()
end

ScheduleWatch = function()
	StopTicker()
	if not (AutoSheath.db and AutoSheath.db.enabled) then
		return
	end
	if SafeBool(IsResting) ~= true or InCombatLockdown() then
		return
	end
	local pending
	pending = ns.NewTimer("AutoSheath: watch", POLL_INTERVAL, function()
		if ticker == pending then
			OnTick()
		end
	end)
	ticker = pending
end

local function SyncWatcher()
	local on = AutoSheath.db and AutoSheath.db.enabled and true or false
	local resting = on and SafeBool(IsResting) == true and not InCombatLockdown()
	if resting then
		if not ticker then
			ScheduleWatch()
		end
	else
		StopTicker()
		ResetState()
	end
end

local function OnEnteringWorld()
	ResetState()
	SyncWatcher()
end

local function OnCombatStart()
	ResetState()
	StopTicker()
end

local function OnCombatEnd()
	ResetState()
	SyncWatcher()
end

function AutoSheath.GetState()
	return {
		idleSince = state.idleSince,
		manualHold = state.manualHold,
		attemptAt = state.attemptAt,
		watcherActive = ticker ~= nil,
	}
end

function AutoSheath:Apply()
	local on = self.db.enabled and true or false
	self:ToggleEvent("PLAYER_UPDATE_RESTING", on, SyncWatcher)
	self:ToggleEvent("PLAYER_ENTERING_WORLD", on, OnEnteringWorld)
	self:ToggleEvent("PLAYER_REGEN_DISABLED", on, OnCombatStart)
	self:ToggleEvent("PLAYER_REGEN_ENABLED", on, OnCombatEnd)
	if not on then
		StopTicker()
		ResetState()
		return
	end
	SyncWatcher()
end

function AutoSheath:OnLogin()
	if not hooked and type(ToggleSheath) == "function" then
		hooked = true
		hooksecurefunc("ToggleSheath", ns.Measured("AutoSheath: manual toggle", function()
			if not callingOwn and AutoSheath.db and AutoSheath.db.enabled then
				AutoSheath.OnManualToggle(SheathDrawn())
			end
		end))
	end
	self:Apply()
end

function AutoSheath:OnOptionChanged()
	self:Apply()
end

AutoSheath.options = {
	{ key = "enabled", type = "toggle", name = L.AUTOSHEATH_ENABLE, desc = L.AUTOSHEATH_ENABLE_DESC, new = true },
	{ key = "delay", type = "slider", name = L.AUTOSHEATH_DELAY, desc = L.AUTOSHEATH_DELAY_DESC,
		min = MIN_DELAY, max = MAX_DELAY, step = 1,
		format = function(v) return L.AUTOSHEATH_DELAY_FMT:format(v) end,
		parent = "enabled", new = true },
}
