-- PetHappiness: warns a hunter once when the pet becomes unhappy (optionally already at "content"),
-- so it can be fed before it deals less damage or loses loyalty. Read-only: C_PetInfo.GetPetHappiness,
-- UNIT_HAPPINESS and UNIT_PET, the same sources as Blizzard's PetFrameHappiness. In combat the warning
-- waits for the end of combat and is only shown if the pet is still that unhappy.
local _, ns = ...
local L = ns.L

local PetHappiness = ns:NewModule("PetHappiness", {
	title = L.PETHAPPY_TITLE,
	order = 4.86,
	defaults = {
		warn = true,
		warnContent = false,
		sound = true,
		soundChoice = "warning",
	},
})

-- Levels of C_PetInfo.GetPetHappiness (Blizzard_FrameXML/PetHappiness.lua: Mad, Neutral, Happy).
local UNHAPPY, CONTENT, HAPPY = 1, 2, 3
PetHappiness.UNHAPPY, PetHappiness.CONTENT, PetHappiness.HAPPY = UNHAPPY, CONTENT, HAPPY

-- Lowest level already warned about since the pet was last above the threshold (nil = armed).
local state = { warned = nil }
PetHappiness.state = state

---------------------------------------------------------------------------
-- Rules (no side effects, tested without the game)
---------------------------------------------------------------------------

-- A readable level 1..3, or nil (no pet, secret or unknown value).
function PetHappiness.Level(value)
	local level = ns.Number(value)
	if level == UNHAPPY or level == CONTENT or level == HAPPY then
		return level
	end
	return nil
end

-- "warn" when the pet has dropped to the threshold or below and has not been warned about this level
-- (or a lower one) yet, "rearm" when it is above the threshold again, nil otherwise.
-- Unknown levels change nothing, so a dismissed pet or a secret value neither warns nor re-arms.
function PetHappiness.Decide(level, warned, warnContent)
	if not level then
		return nil
	end
	local threshold = warnContent and CONTENT or UNHAPPY
	if level > threshold then
		return warned and "rearm" or nil
	end
	if warned and level >= warned then
		return nil
	end
	return "warn"
end

-- The warning line, with the damage the pet deals now if the client tells it.
function PetHappiness.Message(level, damagePercentage)
	local damage = ns.Number(damagePercentage)
	local base = level == UNHAPPY and L.PETHAPPY_UNHAPPY or L.PETHAPPY_CONTENT
	if damage and damage > 0 then
		return base .. " " .. L.PETHAPPY_DAMAGE:format(damage)
	end
	return base
end

---------------------------------------------------------------------------
-- Game
---------------------------------------------------------------------------

local function IsHunter()
	local _, classFile = UnitClass("player")
	return not ns.Secret(classFile) and classFile == "HUNTER"
end

local function HasHunterPet()
	local hasUI, isHunterPet = HasPetUI()
	return not ns.Secret(hasUI) and not ns.Secret(isHunterPet) and hasUI and isHunterPet and true or false
end

-- A secret combat flag counts as combat, so the warning rather waits.
local function InCombat()
	if InCombatLockdown() then
		return true
	end
	local combat = UnitAffectingCombat("player")
	return ns.Secret(combat) or combat == true
end

local function PlayWarningSound()
	if ns.AlertSounds then
		ns.AlertSounds.PlayWarning(PetHappiness.db.soundChoice)
	end
end

local function Warn(level, damagePercentage)
	local text = PetHappiness.Message(level, damagePercentage)
	ns.Print(text)
	if UIErrorsFrame and UIErrorsFrame.AddExternalWarningMessage then
		UIErrorsFrame:AddExternalWarningMessage(text)
	end
	if PetHappiness.db.sound then
		PlayWarningSound()
	end
end

-- Reads the pet's happiness and warns or re-arms. Returns the decision (for tests).
function PetHappiness.Check()
	local db = PetHappiness.db
	if not (db.warn and HasHunterPet() and C_PetInfo and C_PetInfo.GetPetHappiness) then
		return nil
	end
	local happiness, damagePercentage = C_PetInfo.GetPetHappiness()
	local level = PetHappiness.Level(happiness)
	local decision = PetHappiness.Decide(level, state.warned, db.warnContent)
	if decision == "rearm" then
		state.warned = nil
	elseif decision == "warn" then
		if InCombat() then
			-- Checked again after combat; by then the pet may have been fed or dismissed.
			PetHappiness:RegisterEvent("PLAYER_REGEN_ENABLED", PetHappiness.OnCombatEnd)
			return "wait"
		end
		state.warned = level
		Warn(level, damagePercentage)
	end
	return decision
end

function PetHappiness.OnCombatEnd()
	PetHappiness:UnregisterEvent("PLAYER_REGEN_ENABLED")
	PetHappiness.Check()
end

local function OnHappiness(_, _, unit)
	if not ns.Secret(unit) and unit == "pet" then
		PetHappiness.Check()
	end
end

local function OnPet(_, _, unit)
	if not ns.Secret(unit) and unit == "player" then
		PetHappiness.Check()
	end
end

function PetHappiness:Apply()
	local active = self.db.warn and IsHunter()
	self:ToggleEvent("UNIT_HAPPINESS", active, OnHappiness)
	self:ToggleEvent("UNIT_PET", active, OnPet)
	if not active then
		self:UnregisterEvent("PLAYER_REGEN_ENABLED")
		return
	end
	-- The pet is only known a moment after login.
	ns.After("PetHappiness: check", 2, PetHappiness.Check)
end

function PetHappiness:OnLogin()
	self:Apply()
end

function PetHappiness:OnOptionChanged(key)
	if key == "warn" or key == "warnContent" then
		state.warned = nil
	end
	self:Apply()
end

PetHappiness.options = {
	{ key = "warn", type = "toggle", name = L.PETHAPPY_WARN, desc = L.PETHAPPY_WARN_DESC, new = true },
	{ key = "warnContent", type = "toggle", name = L.PETHAPPY_WARN_CONTENT, desc = L.PETHAPPY_WARN_CONTENT_DESC,
		parent = "warn", new = true },
	{ key = "sound", type = "toggle", name = L.PETHAPPY_SOUND, parent = "warn", new = true },
	{ key = "soundChoice", type = "dropdown", name = L.ITEMS_FULL_SOUND_CHOICE, parent = "sound", new = true,
		values = function() return ns.AlertSounds.WarningChoices() end },
	{ type = "button", name = L.ITEMS_FULL_SOUND_TEST, text = L.QUESTS_TEST, func = PlayWarningSound },
}
