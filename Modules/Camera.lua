-- Cinematic camera: the camera stays over the shoulder at the player's own distance and changes only in a few
-- situations (conversation, indoors, flight path, teleport), blending smoothly. Uses the game's action camera
-- (test_camera*), which only works with "keep character centered" off; every changed setting is put back when the
-- option is turned off.
local _, ns = ...
local L = ns.L

local Camera = ns:NewModule("Camera", {
	title = L.CAMERA_TITLE,
	order = 9.1,
	defaults = {
		enabled = false,
		taxi = true,
		teleport = true,
		bubble = true,
		talk = true,
		combat = true,
		mounted = true,
		indoors = true,
		resting = true,
		close = false,
		move = false,
		warnOnce = true,
		filmZoom = false, -- the distance the player last zoomed to during a talk as a film (false: the film's own)
		-- style (no default, so older saved settings are recognised): 2 since the camera keeps the own distance
		saved = {}, -- cvar -> { original =, applied = } while the module controls it
	},
	charDefaults = {
		warningSeen = false, -- Blizzard's warning about experimental camera settings was shown to this character
	},
})

-- Highest priority first. zoom: distance in yards (nil: the player's own distance); shoulder: sideways offset;
-- pad: how far the dynamic pitch tilts the view; move: closer standing still, further while moving (option);
-- rotate: degrees per second around the character; always: no option, applies when nothing else does.
local MERCHANT_BUBBLE = {
	key = "merchantBubble", option = "bubble", zoom = 6.5, shoulder = 1, pad = 0.08, cutoff = 0, duration = 0.9,
	instant = true, focus = true,
}
local DIALOG_BUBBLE = {
	key = "dialogBubble", option = "bubble", zoom = 4.8, shoulder = 1.35, pad = 0.22, cutoff = 0, duration = 1.2,
	instant = true, focus = true, ease = "out",
}

-- A talk as in a film (Dialog, option "profile"): close over the shoulder, the NPC large beside the player; the
-- camera glides in slowly, as a camera move of a film.
local DIALOG_FILM = {
	key = "dialogFilm", option = "bubble", zoom = 4.5, shoulder = 1.1, pad = 0.2, cutoff = 0, duration = 6,
	instant = true, focus = true,
}

local SITUATIONS = {
	{ key = "taxi", zoom = 12, shoulder = 0, pad = 0.35 },
	{ key = "teleport", shoulder = 0, pad = 0.3, rotate = 45 },
	DIALOG_FILM,
	MERCHANT_BUBBLE,
	DIALOG_BUBBLE,
	{ key = "talk", zoom = 4.8, shoulder = 1.45, pad = 0.24, focus = true },
	{ key = "combat", zoomDelta = 4, shoulder = 0.6, pad = 0.35, duration = 1.2, ease = "out" },
	{ key = "mounted", shoulder = 0.4, pad = 0.35 },
	{ key = "close", zoom = 3.8, shoulder = 1.25, pad = 0.3, move = true },
	{ key = "indoors", zoom = 5.5, shoulder = 1, pad = 0.3, move = true },
	{ key = "resting", shoulder = 1, pad = 0.3 },
	{ key = "outdoors", shoulder = 1, pad = 0.3, always = true },
}
Camera.SITUATIONS = SITUATIONS

-- Hearthstone, Astral Recall and the mage teleports: the camera circles the character while they are cast.
local TELEPORTS = { [8690] = true, [556] = true, [3561] = true, [3562] = true, [3563] = true, [3565] = true,
	[3566] = true, [3567] = true }

local SHOULDER, PAD = "test_cameraOverShoulder", "test_cameraDynamicPitchBaseFovPad"
local CUTOFF = "test_cameraDynamicPitchSmartPivotCutoffDist"
local FOCUS_ENABLE = "test_cameraTargetFocusInteractEnable"
local INTERACTION_FOCUS = {
	{ "test_cameraTargetFocusInteractStrengthYaw", "0" },
	{ "test_cameraTargetFocusInteractStrengthPitch", "1" },
	{ FOCUS_ENABLE, "1" },
}
-- Set once while the module runs: without them the action camera does nothing.
local CONTROL = {
	{ "CameraKeepCharacterCentered", "0" },
	{ "CameraReduceUnexpectedMovement", "0" },
	{ "test_cameraDynamicPitch", "1" },
}
local MANAGED = { [SHOULDER] = true, [PAD] = true, [CUTOFF] = true }
local CONTROLLED = {}
for _, control in ipairs(CONTROL) do
	MANAGED[control[1]] = true
	CONTROLLED[control[1]] = true
end
for _, focus in ipairs(INTERACTION_FOCUS) do
	MANAGED[focus[1]] = true
end
local DURATION = 2.5
local BACK_DURATION = 3 -- back to the player's own distance: slower
local DIALOG_BACK_DURATION = 1 -- temporary bubble focus returns promptly when the bubble closes
local MOVE_DURATION = 1.8 -- only the movement changed: the distance glides alone
local BLEND_INTERVAL = 0.08 -- ~12.5 Hz: SetCVar fires CVAR_UPDATE and logs test CVars on every write
local SHOULDER_STEP, PAD_STEP, ZOOM_STEP = 0.05, 0.02, 0.05
local STILL_IN, MOVE_OUT = -0.6, 0.9 -- distance standing still and while moving, against the situation's
local HOLD = 0.6 -- a situation must hold this long before the camera follows (doorways, short flickers)
local MAX_ZOOM_PER_FACTOR = 15 -- the game's farthest distance is this times cameraDistanceMaxZoomFactor
local DEFAULT_YAW_SPEED = 180

local running, ticker, current
local dialogSession, restoreAfterBlend = false, false
local leavingWorld = false
local currentMoving = false
local playerZoom = 0 -- the player's own zoom steps since the situation began
local zoomBefore -- the player's own distance before the first situation that zooms
-- Where the game's camera is headed. GetCameraZoom gives the distance on the way there, so it is only read
-- when the module starts; the module's and the player's zoom steps are added up here instead.
local zoomTarget
local ownZoom = false -- the module zooms right now (the zoom hooks ignore it)
local rotating = false
local blend -- { from = { shoulder, pad, zoom }, to = { shoulder, pad, zoom }, start, duration }
local blender
local restoring = false -- after a dialog bubble: the settings go back one per frame
local focusPending = false -- the focus is released, its strengths still go back (one per frame)
local queued = {} -- settings still to set, in order, one per frame: { cvar, value }
local writtenAt -- GetTime() of the last write; the game's time is the same for the whole frame
local BlendStep
local hold = {} -- the shot waiting to be followed and since when

---------------------------------------------------------------------------
-- Pure logic
---------------------------------------------------------------------------
-- The situation with the highest priority that is switched on and active, or nil.
function Camera.Pick(state, db)
	for _, situation in ipairs(SITUATIONS) do
		local opt = situation.option or situation.key
		if situation.always or (db[opt] and state[situation.key]) then
			return situation
		end
	end
	return nil
end

-- Smoothstep (default) or cubic ease-out ("out": brisk start, soft landing).
function Camera.Ease(t, mode)
	t = math.max(0, math.min(1, t))
	if mode == "out" then
		local inv = 1 - t
		return 1 - inv * inv * inv
	end
	return t * t * (3 - 2 * t)
end

function Camera.Blend(from, to, t, mode)
	return from + (to - from) * Camera.Ease(t, mode)
end

local function HasOwnZoom(situation)
	return situation ~= nil and (situation.zoom ~= nil or situation.zoomDelta ~= nil)
end

-- Whether moving changes the distance in this situation.
local function Moves(situation, moveOn)
	return moveOn and situation.move and situation.zoom and true or false
end

-- The distance of a situation (nil: the player's own); with the option a little closer standing still and a
-- little further while moving.
function Camera.ZoomFor(situation, moving, moveOn)
	if situation == DIALOG_FILM then
		return Camera.FilmZoom(Camera.db)
	end
	if not Moves(situation, moveOn) then
		return situation.zoom
	end
	return situation.zoom + (moving and MOVE_OUT or STILL_IN)
end

-- The film's distance: the one the player last zoomed to during a film, else the film's own.
function Camera.FilmZoom(db)
	return ns.Number(db and db.filmZoom, nil) or DIALOG_FILM.zoom
end

-- The player zoomed during a film: that distance is the film's from now on.
function Camera.RememberFilmZoom(db, situation, distance)
	if situation == DIALOG_FILM and ns.Number(distance, nil) then
		db.filmZoom = distance
	end
end

-- What the camera shows: the situation, and whether moving matters in it.
function Camera.ShotKey(situation, moving, moveOn)
	if not situation then
		return ""
	end
	return situation.key .. ((Moves(situation, moveOn) and moving) and ":moving" or "")
end

-- True once the same shot (see ShotKey) has been picked for HOLD seconds.
function Camera.Settled(waiting, shot, now)
	if not waiting.seen or waiting.shot ~= shot then
		waiting.seen, waiting.shot, waiting.since = true, shot, now
	end
	return now - waiting.since >= HOLD
end

-- The zoom target after a step, kept within the distances the game allows.
function Camera.StepZoom(target, delta, maxZoom)
	return math.max(0, math.min(maxZoom, target + delta))
end

function Camera.IsTeleport(spellID)
	return spellID ~= nil and TELEPORTS[spellID] == true
end

---------------------------------------------------------------------------
-- Settings the module owns: the player's value is kept and put back later
---------------------------------------------------------------------------
-- Every write fires CVAR_UPDATE for all addons and the game's own frames: measured on its own.
local WriteCVar = ns.Measured("Camera: CVar write", function(cvar, value)
	writtenAt = GetTime()
	SetCVar(cvar, value)
end)

local function Unqueue(cvar)
	for index = #queued, 1, -1 do
		if queued[index][1] == cvar then
			table.remove(queued, index)
		end
	end
end

-- The client can return a float with more digits than the value sent to SetCVar.
local function SameCVar(currentValue, requestedValue)
	if currentValue == requestedValue then return true end
	local actual, requested = tonumber(currentValue), tonumber(requestedValue)
	return actual and requested and math.abs(actual - requested) < 0.000001
end

local function Set(cvar, value)
	Unqueue(cvar)
	local saved = Camera.db.saved
	local state = saved[cvar]
	if not state then
		state = { original = GetCVar(cvar) }
		saved[cvar] = state
	end
	value = tostring(value)
	if SameCVar(state.applied, value) then
		return false
	end
	local actual = GetCVar(cvar)
	if SameCVar(actual, value) then
		state.applied = actual
		return false
	end
	WriteCVar(cvar, value)
	state.applied = GetCVar(cvar)
	return true
end

-- The player's own value of a setting the module may have changed.
local function Original(cvar)
	local saved = Camera.db.saved[cvar]
	if saved then
		return saved.original
	end
	return GetCVar(cvar)
end

-- True if it wrote the setting (not when it already has the player's value).
local function PutBack(cvar, state)
	Unqueue(cvar)
	local value = GetCVar(cvar)
	if state.original ~= nil and value == state.applied and value ~= state.original then
		WriteCVar(cvar, state.original)
		return true
	end
	return false
end

-- Sets a setting now if nothing was written in this frame yet, else in one of the next frames (see BlendStep).
local function SetSoon(cvar, value)
	local state = Camera.db.saved[cvar]
	if state and SameCVar(state.applied, tostring(value)) then
		Unqueue(cvar)
		return
	end
	if #queued == 0 and writtenAt ~= GetTime() then
		Set(cvar, value)
		return
	end
	Unqueue(cvar)
	queued[#queued + 1] = { cvar, value }
	blender = blender or CreateFrame("Frame")
	ns.SetUpdate(blender, "Camera: blend", BlendStep)
end

-- Sets the next queued setting; false once none is left.
local function SetQueued()
	while queued[1] do
		local entry = table.remove(queued, 1)
		if Set(entry[1], entry[2]) and writtenAt == GetTime() then
			return true
		end
	end
	return false
end

-- Dynamic pitch adjusts the framing around the existing view. The interaction focus aims at the NPC even
-- when the view starts pointed down. Only take over the vertical axis, and release it as the shot ends.
local function ApplyInteractionFocus(on)
	focusPending = false
	if on then
		if leavingWorld or Camera.db.saved[FOCUS_ENABLE] or GetCVar(FOCUS_ENABLE) == nil then return end
		for _, focus in ipairs(INTERACTION_FOCUS) do
			SetSoon(focus[1], focus[2])
		end
	else
		for _, focus in ipairs(INTERACTION_FOCUS) do
			Unqueue(focus[1])
		end
		local saved = Camera.db.saved
		for index = #INTERACTION_FOCUS, 1, -1 do
			local cvar = INTERACTION_FOCUS[index][1]
			if saved[cvar] then
				PutBack(cvar, saved[cvar])
				saved[cvar] = nil
			end
		end
	end
end

-- Puts back one strength of a released focus; false once none is left.
local function PutBackFocusStrength()
	if not focusPending then
		return false
	end
	local saved = Camera.db.saved
	for index = #INTERACTION_FOCUS, 1, -1 do
		local cvar = INTERACTION_FOCUS[index][1]
		local state = cvar ~= FOCUS_ENABLE and saved[cvar]
		if state then
			saved[cvar] = nil
			if PutBack(cvar, state) then
				return true
			end
		end
	end
	focusPending = false
	return false
end

-- Puts every changed setting back, unless the player changed it in the meantime.
function Camera.Restore()
	wipe(queued)
	ApplyInteractionFocus(false)
	for cvar, state in pairs(Camera.db.saved) do
		PutBack(cvar, state)
	end
	Camera.db.saved = {}
end

-- Puts back one changed setting, the action camera's switches last; false once nothing is left to write.
local function RestoreOne()
	local saved = Camera.db.saved
	for cvar, state in pairs(saved) do
		if not CONTROLLED[cvar] then
			saved[cvar] = nil
			if PutBack(cvar, state) then
				return true
			end
		end
	end
	for index = #CONTROL, 1, -1 do
		local cvar = CONTROL[index][1]
		local state = saved[cvar]
		if state then
			saved[cvar] = nil
			if PutBack(cvar, state) then
				return true
			end
		end
	end
	return false
end

-- Settings older versions changed and this one no longer does (zoom speed, turning towards targets).
local function RestoreUnmanaged()
	local saved = Camera.db.saved
	for cvar, state in pairs(saved) do
		if not MANAGED[cvar] then
			PutBack(cvar, state)
			saved[cvar] = nil
		end
	end
end

---------------------------------------------------------------------------
-- Moving the camera
---------------------------------------------------------------------------
local function Zoom()
	return ns.Number(GetCameraZoom and GetCameraZoom(), nil)
end

local function MaxZoom()
	return MAX_ZOOM_PER_FACTOR * (tonumber(GetCVar("cameraDistanceMaxZoomFactor")) or 1)
end

-- Moves the zoom target to a distance in one step (the game glides there at its own zoom speed).
local function ZoomTo(distance, maxZoom)
	if not zoomTarget or not distance then
		return
	end
	distance = Camera.StepZoom(distance, 0, maxZoom or MaxZoom())
	local delta = distance - zoomTarget
	if delta == 0 then
		return
	end
	ownZoom = true
	if delta > 0 then
		CameraZoomOut(delta)
	else
		CameraZoomIn(-delta)
	end
	ownZoom = false
	zoomTarget = distance
end

-- The player zooms (mouse wheel, keys): the target moves along, and a running zoom blend stops.
local function OnPlayerZoom(delta)
	if not (running or dialogSession) or ownZoom or not zoomTarget then
		return
	end
	zoomTarget = Camera.StepZoom(zoomTarget, delta, MaxZoom())
	playerZoom = playerZoom + delta
	Camera.RememberFilmZoom(Camera.db, current, zoomTarget)
	if blend then
		blend.to[3] = nil
	end
	if not HasOwnZoom(current) then
		zoomBefore = nil
	end
end

local function ApplyCutoff(value)
	Unqueue(CUTOFF)
	if value ~= nil then
		SetSoon(CUTOFF, value)
	elseif Camera.db.saved[CUTOFF] then
		SetSoon(CUTOFF, Original(CUTOFF))
	end
end

local function FinishDialogRestore()
	dialogSession = false
	restoreAfterBlend = false
	zoomBefore, zoomTarget, current = nil, nil, nil
	currentMoving, playerZoom = false, 0
	Camera.Restore()
end

local function Rotate(degrees)
	if rotating then
		MoveViewLeftStop()
		rotating = false
	end
	if degrees then
		local yawSpeed = tonumber(GetCVar("cameraYawMoveSpeed")) or DEFAULT_YAW_SPEED
		MoveViewLeftStart(degrees / (yawSpeed > 0 and yawSpeed or DEFAULT_YAW_SPEED))
		rotating = true
	end
end

local function Number(cvar, fallback)
	return tonumber(GetCVar(cvar)) or fallback
end

local function Quantize(value, step)
	return math.floor(value / step + 0.5) * step
end

-- Only the switch of the interaction focus at once: the NPC is no longer aimed at. Its two strengths do nothing
-- without the switch and go back over the next frames (one write per frame instead of three at once).
local function ReleaseFocus()
	for _, focus in ipairs(INTERACTION_FOCUS) do
		Unqueue(focus[1])
	end
	local saved = Camera.db.saved
	local state = saved[FOCUS_ENABLE]
	if not state then
		return
	end
	PutBack(FOCUS_ENABLE, state)
	saved[FOCUS_ENABLE] = nil
	focusPending = true
	blender = blender or CreateFrame("Frame")
	ns.SetUpdate(blender, "Camera: blend", BlendStep)
end

local function FinishBlend()
	blend = nil
	if restoreAfterBlend and not running then
		-- The blender stays on and puts the settings back one per frame (see BlendStep).
		if not restoring then
			restoring = true
			blender = blender or CreateFrame("Frame")
			ns.SetUpdate(blender, "Camera: blend", BlendStep)
		end
		return
	end
	if blender and not focusPending and not queued[1] then
		ns.SetUpdate(blender, "Camera: blend", nil)
	end
	if not HasOwnZoom(current) then
		-- A bubble opened during the return must still inherit the original distance.
		zoomBefore = nil
	end
end

function BlendStep()
	if SetQueued() then
		return
	end
	if not blend then
		if PutBackFocusStrength() or (restoring and RestoreOne()) then
			return
		end
		local finished = restoring
		restoring = false
		ns.SetUpdate(blender, "Camera: blend", nil)
		if finished and restoreAfterBlend and not running then
			FinishDialogRestore()
		end
		return
	end
	local now = GetTime()
	local t = (now - blend.start) / blend.duration
	local done = t >= 1
	if not done and blend.last and now - blend.last < BLEND_INTERVAL then
		return
	end
	blend.last = now
	-- At most one SetCVar per frame: shoulder and pad take turns, at the end one after the other.
	local wroteCVar = false
	if done or blend.from[1] ~= blend.to[1] then
		local value = done and blend.to[1]
			or Quantize(Camera.Blend(blend.from[1], blend.to[1], t, blend.ease), SHOULDER_STEP)
		if Set(SHOULDER, value) then
			wroteCVar = true
		end
	end
	if (done or blend.from[2] ~= blend.to[2]) and not wroteCVar then
		local value = done and blend.to[2]
			or Quantize(Camera.Blend(blend.from[2], blend.to[2], t, blend.ease), PAD_STEP)
		if Set(PAD, value) then
			wroteCVar = true
		end
	end
	if not wroteCVar then
		wroteCVar = PutBackFocusStrength()
	end
	if done and wroteCVar then
		return -- the rest next frame
	end
	if blend.from[3] and blend.to[3] then
		local nextZoom = done and blend.to[3] or Camera.Blend(blend.from[3], blend.to[3], t, blend.ease)
		if done or not zoomTarget or math.abs(nextZoom - zoomTarget) >= ZOOM_STEP then
			ZoomTo(nextZoom, blend.maxZoom)
		end
	end
	if done then
		FinishBlend()
	end
end

local function BlendTo(shoulder, pad, zoom, duration, ease)
	restoring = false
	local fromShoulder, fromPad = Number(SHOULDER, 0), Number(PAD, 0)
	local fromZoom = zoomTarget
	if fromShoulder == shoulder and fromPad == pad and (not zoom or zoom == fromZoom) then
		Set(SHOULDER, shoulder)
		Set(PAD, pad)
		FinishBlend()
		return
	end
	blend = {
		from = { fromShoulder, fromPad, fromZoom },
		to = { shoulder, pad, zoom },
		start = GetTime(),
		last = GetTime(),
		duration = duration,
		ease = ease,
		maxZoom = MaxZoom(),
	}
	blender = blender or CreateFrame("Frame")
	ns.SetUpdate(blender, "Camera: blend", BlendStep)
end

-- Moves the camera to a situation (nil: back to the player's own camera).
function Camera.Apply(situation, moving)
	moving = moving and true or false
	local moveOn = Camera.db.move
	if situation == current then
		if situation and situation.focus then
			ApplyInteractionFocus(true)
		end
		if not situation or not Moves(situation, moveOn) or moving == currentMoving then
			return
		end
		-- Only the movement changed: the distance glides, the player's own zoom steps stay.
		currentMoving = moving
		BlendTo(situation.shoulder, situation.pad, Camera.ZoomFor(situation, moving, moveOn) + playerZoom,
			MOVE_DURATION)
		return
	end
	local prev = current
	current, currentMoving, playerZoom = situation, moving, 0
	if situation and situation.focus then
		ApplyInteractionFocus(true)
	else
		ReleaseFocus()
	end
	if not situation then
		ApplyCutoff(nil)
		BlendTo(tonumber(Original(SHOULDER)) or 0, tonumber(Original(PAD)) or 0, zoomBefore, BACK_DURATION)
		Rotate(nil)
		return
	end
	-- Re-sync zoomTarget when idle at the player's own distance so external shifts don't drift.
	if not blend and not zoomBefore then
		zoomTarget = Zoom() or zoomTarget
	end
	ApplyCutoff(situation.cutoff)
	local zoom = Camera.ZoomFor(situation, moving, moveOn)
	local duration = situation.duration or DURATION
	if situation.zoomDelta then
		zoomBefore = zoomBefore or zoomTarget
		local base = (prev and prev.key == "close" and zoomTarget) or zoomBefore
		zoom = base and Camera.StepZoom(base, situation.zoomDelta, MaxZoom()) or nil
	elseif zoom then
		zoomBefore = zoomBefore or zoomTarget
	elseif zoomBefore then
		-- A situation at the player's own distance: back there, slowly.
		zoom, duration = zoomBefore, BACK_DURATION
	end
	BlendTo(situation.shoulder, situation.pad, zoom, duration, situation.ease)
	Rotate(situation.rotate)
end

---------------------------------------------------------------------------
-- What is going on
---------------------------------------------------------------------------
local function Flag(value)
	return not ns.Secret(value) and value and true or false
end

local function CastingTeleport()
	local spellID = select(9, UnitCastingInfo("player"))
	return Camera.IsTeleport(ns.Number(spellID, nil))
end

local function ActiveBubbleKind()
	local dialog = ns:GetModule("Dialog")
	return dialog and dialog.ActiveBubbleKind and dialog.ActiveBubbleKind() or nil
end

local function DialogSituationForKind(kind)
	if kind == "MERCHANT_SHOW" or kind == "TRAINER_SHOW" then
		return MERCHANT_BUBBLE
	elseif kind then
		return DIALOG_BUBBLE
	end
	return nil
end

local function FilmKind()
	local dialog = ns:GetModule("Dialog")
	return dialog and dialog.FilmKind and dialog.FilmKind() or nil
end

local stateCache = { close = true }

function Camera.State()
	local bubbleKind = ActiveBubbleKind()
	stateCache.taxi = Flag(UnitOnTaxi("player"))
	stateCache.teleport = CastingTeleport()
	stateCache.merchantBubble = bubbleKind == "MERCHANT_SHOW" or bubbleKind == "TRAINER_SHOW"
	stateCache.dialogBubble = bubbleKind ~= nil and not stateCache.merchantBubble
	stateCache.dialogFilm = FilmKind() ~= nil
	stateCache.talk = Flag(UnitExists("npc"))
	stateCache.combat = Flag(InCombatLockdown())
	stateCache.mounted = Flag(IsMounted())
	stateCache.indoors = Flag(IsIndoors())
	stateCache.resting = Flag(IsResting())
	stateCache.close = not Flag(IsInInstance()) -- only in the open world, not in dungeons, raids or battlegrounds
	stateCache.moving = ns.Number((GetUnitSpeed("player")), 0) > 0
	return stateCache
end

function Camera.Update()
	if not running then
		return
	end
	local state = Camera.State()
	local situation = Camera.Pick(state, Camera.db)
	local shot = Camera.ShotKey(situation, state.moving, Camera.db.move)
	-- Always asked, so a short flicker back to the current shot starts the wait anew.
	local settled = Camera.Settled(hold, shot, GetTime())
	if settled or (situation and situation.instant) then
		Camera.Apply(situation, state.moving)
	elseif current and current.focus and Camera.db.saved[FOCUS_ENABLE] then
		-- Release the focus as soon as the bubble ends, before the next shot is settled.
		ReleaseFocus()
	end
end

-- Dialog bubbles can frame the camera even when Cinematic Camera itself is turned off.
function Camera.OnDialogChanged()
	if running then
		Camera.Update()
		return
	end
	local dialog = ns:GetModule("Dialog")
	local framing = dialog and dialog.db and dialog.db.camera and not InCombatLockdown()
	local kind = framing and ActiveBubbleKind() or nil
	local situation = framing and FilmKind() and DIALOG_FILM or DialogSituationForKind(kind)
	if situation then
		if not dialogSession then
			dialogSession = true
			RestoreUnmanaged()
			zoomTarget = zoomTarget or Zoom()
		end
		-- Also when the settings are already going back after the last bubble (no write if still set).
		for _, control in ipairs(CONTROL) do
			SetSoon(control[1], control[2])
		end
		restoreAfterBlend = false
		Camera.Apply(situation, false)
	elseif dialogSession and not restoreAfterBlend then
		restoreAfterBlend = true
		current, currentMoving, playerZoom = nil, false, 0
		ReleaseFocus()
		ApplyCutoff(nil)
		BlendTo(tonumber(Original(SHOULDER)) or 0, tonumber(Original(PAD)) or 0, zoomBefore, DIALOG_BACK_DURATION)
	end
end

-- Conversations and casts start and end between two checks: these events check at once.
local FAST_EVENTS = {
	"GOSSIP_SHOW", "GOSSIP_CLOSED", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE",
	"QUEST_FINISHED", "MERCHANT_SHOW", "MERCHANT_CLOSED", "TRAINER_SHOW", "TRAINER_CLOSED", "PLAYER_REGEN_DISABLED",
	"PLAYER_REGEN_ENABLED", "PLAYER_MOUNT_DISPLAY_CHANGED", "PLAYER_UPDATE_RESTING", "ZONE_CHANGED_INDOORS",
	"UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP",
}

local function OnFastEvent(_, event, unit)
	if (event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_STOP")
		and (ns.Secret(unit) or unit ~= "player") then
		return
	end
	Camera.Update()
end

-- A loading screen (after a teleport) must not leave the camera turning.
local function OnLeavingWorld()
	leavingWorld = true
	Rotate(nil)
	ApplyInteractionFocus(false)
end

---------------------------------------------------------------------------
-- Blizzard's warning about experimental camera settings: once per character
---------------------------------------------------------------------------
local WARNING, WARNING_EVENT = "EXPERIMENTAL_CVAR_WARNING", "EXPERIMENTAL_CVAR_CONFIRMATION_NEEDED"
local silenced = {} -- frames of the game that no longer hear the event

-- "Accept" changes nothing in the game, so not showing the warning again is the same as accepting it. The game's
-- frame stops hearing the event instead of the popup being hidden: hiding it from addon code would taint it.
function Camera.SilenceWarning(silence)
	if silence then
		if next(silenced) or not GetFramesRegisteredForEvent then
			return
		end
		for _, frame in ipairs({ GetFramesRegisteredForEvent(WARNING_EVENT) }) do
			frame:UnregisterEvent(WARNING_EVENT)
			silenced[#silenced + 1] = frame
		end
	else
		for _, frame in ipairs(silenced) do
			frame:RegisterEvent(WARNING_EVENT)
		end
		wipe(silenced)
	end
end

function Camera.OnPopupShown(which)
	if which == WARNING then
		Camera.cdb.warningSeen = true
		Camera.SilenceWarning(Camera.db.warnOnce)
	end
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
function Camera.Start()
	if running then
		return
	end
	running = true
	dialogSession, restoreAfterBlend, restoring = false, false, false
	RestoreUnmanaged()
	zoomTarget = zoomTarget or Zoom()
	hold = {}
	for _, control in ipairs(CONTROL) do
		Set(control[1], control[2])
	end
	for _, event in ipairs(FAST_EVENTS) do
		Camera:RegisterEvent(event, OnFastEvent)
	end
	ticker = ns.NewTicker("Camera: situation", 0.25, Camera.Update)
	Camera.Update()
end

function Camera.Stop()
	if not (running or dialogSession) then
		return
	end
	running = false
	dialogSession, restoreAfterBlend, restoring = false, false, false
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
	for _, event in ipairs(FAST_EVENTS) do
		Camera:UnregisterEvent(event)
	end
	Rotate(nil)
	ZoomTo(zoomBefore)
	zoomBefore, zoomTarget, current, blend = nil, nil, nil, nil
	currentMoving, playerZoom = false, 0
	if blender then
		ns.SetUpdate(blender, "Camera: blend", nil)
	end
	Camera.Restore()
end

function Camera:OnInitialize()
	-- Before the camera settings are set at login, which is what brings the warning.
	Camera.SilenceWarning(self.db.warnOnce and self.cdb.warningSeen)
	hooksecurefunc("StaticPopup_Show", ns.Measured("Camera: popup", Camera.OnPopupShown))
end

function Camera:OnLogin()
	if (self.db.style or 1) < 2 then
		-- The first versions kept the camera close everywhere; now it keeps the player's own distance.
		self.db.close, self.db.style = false, 2
	end
	hooksecurefunc("CameraZoomIn", ns.Measured("Camera: zoom in", function(amount)
		OnPlayerZoom(-(tonumber(amount) or 1))
	end))
	hooksecurefunc("CameraZoomOut", ns.Measured("Camera: zoom out", function(amount)
		OnPlayerZoom(tonumber(amount) or 1)
	end))
	self:RegisterEvent("PLAYER_LEAVING_WORLD", OnLeavingWorld)
	self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
		leavingWorld = false
	end)
	ApplyInteractionFocus(false) -- also release focus saved before a /reload
	if self.db.enabled then
		Camera.Start()
	elseif next(self.db.saved) then
		-- Left over from a session that ended while it ran.
		Camera.Restore()
	end
end

function Camera:OnOptionChanged()
	Camera.SilenceWarning(self.db.warnOnce and self.cdb.warningSeen)
	if self.db.enabled then
		Camera.Start()
		Camera.Update()
	else
		Camera.Stop()
		Camera.OnDialogChanged()
	end
end

Camera.options = {
	{ key = "enabled", type = "toggle", name = L.CAMERA_ENABLE, desc = L.CAMERA_ENABLE_DESC },
	{ key = "taxi", type = "toggle", name = L.CAMERA_TAXI, desc = L.CAMERA_TAXI_DESC, parent = "enabled" },
	{ key = "teleport", type = "toggle", name = L.CAMERA_TELEPORT, desc = L.CAMERA_TELEPORT_DESC, parent = "enabled" },
	{ key = "bubble", type = "toggle", name = L.CAMERA_BUBBLE, desc = L.CAMERA_BUBBLE_DESC, parent = "enabled", new = true },
	{ key = "talk", type = "toggle", name = L.CAMERA_TALK, desc = L.CAMERA_TALK_DESC, parent = "enabled" },
	{ key = "combat", type = "toggle", name = L.CAMERA_COMBAT, desc = L.CAMERA_COMBAT_DESC, parent = "enabled" },
	{ key = "mounted", type = "toggle", name = L.CAMERA_MOUNTED, desc = L.CAMERA_MOUNTED_DESC, parent = "enabled" },
	{ key = "indoors", type = "toggle", name = L.CAMERA_INDOORS, desc = L.CAMERA_INDOORS_DESC, parent = "enabled" },
	{ key = "resting", type = "toggle", name = L.CAMERA_RESTING, desc = L.CAMERA_RESTING_DESC, parent = "enabled" },
	{ key = "close", type = "toggle", name = L.CAMERA_CLOSE, desc = L.CAMERA_CLOSE_DESC, parent = "enabled" },
	{ key = "move", type = "toggle", name = L.CAMERA_MOVE, desc = L.CAMERA_MOVE_DESC, parent = "enabled" },
	{ key = "warnOnce", type = "toggle", name = L.CAMERA_WARN_ONCE, desc = L.CAMERA_WARN_ONCE_DESC },
}
