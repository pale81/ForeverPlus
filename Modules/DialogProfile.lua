-- Dialog: the speaker in profile (option "profile"). Instead of the bubble the NPC's head speaks from the upper
-- right, half turned towards the player and lightly transparent; only the choices stay at the bottom of the screen.
-- The reader speaks the words (voice only, as with the free-standing choices). The head talks while its line plays
-- and stands still otherwise.
local _, ns = ...
local Dialog = ns:GetModule("Dialog")
local P = ns.DialogPrivate
local Profile = {}
P.Profile = Profile

local SIZE = 200        -- width and height of the head
local ALPHA = 0.5       -- lightly transparent: the world stays visible through the face
-- Half turned to the left, towards the middle of the screen and the player (pi / 2 showed the back of the head,
-- looking right).
local FACING = -0.6
local RIGHT, TOP = -230, -130 -- upper right, left of the minimap and below the buffs
local TALK, STAND = 60, 0 -- animations: talk (as the reader's portraits use it) and stand
local TALK_REPEAT = 2   -- the talk animation plays once: start it again after this many seconds
local LOAD_WAIT = 2     -- a model that has not loaded by then is given up (no head for this speaker)
local TICK = 0.1

-- The animation to set now: talk while the line plays (again every TALK_REPEAT seconds), stand once it ended.
-- nil: leave the model as it is.
function Profile.NextAnimation(talking, current, sinceStart)
	if talking then
		if current ~= TALK or sinceStart >= TALK_REPEAT then
			return TALK
		end
	elseif current ~= STAND then
		return STAND
	end
end

-- Whether a step shows the head: option on, the screen layout (choices at the bottom), someone to show.
function Profile.Wanted(view, unit)
	return Dialog.db.profile and P.ScreenDialog(view) and unit ~= nil or false
end

local function UnitKey(unit)
	local guid = UnitGUID(unit)
	if guid == nil or ns.Secret(guid) then
		return unit
	end
	return guid
end

local function Create(parent)
	local holder = CreateFrame("Frame", nil, parent)
	holder:SetSize(SIZE, SIZE)
	holder:EnableMouse(false)
	-- Behind the rest of the interface; set before the model is made, so it takes it on.
	holder:SetFrameStrata("LOW")
	local model = CreateFrame("PlayerModel", nil, holder)
	model:SetAllPoints()
	model:EnableMouse(false)
	holder.Model = model
	holder:Hide()
	return holder
end

function Profile.Stop(frame)
	local holder = frame and frame.Profile
	if not holder then
		return
	end
	ns.SetUpdate(holder, "Dialog: profile", nil)
	holder.key, holder.animation, holder.started = false, false, 0
	pcall(holder.Model.ClearModel, holder.Model)
	holder:Hide()
end

local function Talking()
	local current = P.current
	return current and not current.pending and P.MatchesVoice(current.view, P.PlayingClip(_G.Spoken)) and true or false
end

local function Tick(holder, elapsed)
	holder.tick = (holder.tick or 0) + elapsed
	if holder.tick < TICK then
		return
	end
	holder.age = (holder.age or 0) + holder.tick
	holder.tick = 0
	local model = holder.Model
	if not holder.loaded then
		local ok, file = pcall(model.GetModelFileID, model)
		if ok and ns.Number(file, 0) > 0 then
			holder.loaded = true
			pcall(model.SetPortraitZoom, model, 1)
			pcall(model.SetFacing, model, FACING)
			-- The frame's alpha did not reach the drawn model (it stayed opaque): the model's own alpha.
			pcall(model.SetModelAlpha, model, ALPHA)
			model:SetAlpha(1)
		elseif holder.age >= LOAD_WAIT then
			Profile.Stop(holder:GetParent())
		end
		return
	end
	local now = GetTime()
	local nextAnimation = Profile.NextAnimation(Talking(), holder.animation, now - holder.started)
	if nextAnimation then
		holder.animation, holder.started = nextAnimation, now
		pcall(model.SetAnimation, model, nextAnimation)
	end
end

-- Draws the head of `unit` above `frame` (the choices), or takes it away (unit nil).
function Profile.Update(frame, view, unit)
	if not Profile.Wanted(view, unit) then
		Profile.Stop(frame)
		return
	end
	local holder = frame.Profile or Create(frame)
	frame.Profile = holder
	holder:ClearAllPoints()
	holder:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", RIGHT, TOP)
	local key = UnitKey(unit)
	if holder.key == key and holder:IsShown() then
		return -- the same speaker: the head stays and keeps talking
	end
	Profile.Stop(frame)
	local model = holder.Model
	-- Hidden until loaded: an unloaded model shows nothing or a grey box.
	model:SetAlpha(0)
	if not pcall(model.SetUnit, model, unit) then
		return
	end
	holder.key, holder.loaded, holder.age, holder.tick, holder.animation, holder.started = key, false, 0, 0, false, 0
	holder:Show()
	ns.SetUpdate(holder, "Dialog: profile", Tick)
end
