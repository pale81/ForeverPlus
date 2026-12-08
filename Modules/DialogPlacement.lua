-- Dialog: placement above the speaker and Blizzard's windows.
local _, ns = ...
local L = ns.L
local Dialog = ns:GetModule("Dialog")
local P = ns.DialogPrivate
local Cinematic, CreateBubble, ExpectVoice, FinishReveal = P.Cinematic, P.CreateBubble, P.ExpectVoice, P.FinishReveal
local INSET, MatchesVoice, OPEN_DELAY, OPEN_MAX, OPEN_QUIET = P.INSET, P.MatchesVoice, P.OPEN_DELAY, P.OPEN_MAX, P.OPEN_QUIET
local OPEN_STEP, PlayingClip, Portrait, RefreshSubtitle = P.OPEN_STEP, P.PlayingClip, P.Portrait, P.RefreshSubtitle
local SCROLL_KINDS, SHADOW_ROOM, SameSpeech, ScreenDialog, WIDTH = P.SCROLL_KINDS, P.SHADOW_ROOM, P.SameSpeech, P.ScreenDialog, P.WIDTH
local Trace, WindowState, collapsed, history, reveal = P.Trace, P.WindowState, P.collapsed, P.history, P.reveal

---------------------------------------------------------------------------
-- Placement and Blizzard's windows
---------------------------------------------------------------------------
local anchorUnit, plateWatch, plateLostAt
-- The game can still report a removed token while dispatching the removal event.
local removedPlates = {}

local function NpcNameplate()
	local plate
	plate, anchorUnit = ns.NpcBubbleNameplate(P.npcGuid, anchorUnit, removedPlates)
	return plate
end

local function InteractionUnit(kind)
	return kind ~= "GOSSIP_SHOW" and SCROLL_KINDS[kind] and UnitExists("questnpc") and "questnpc" or "npc"
end

-- The unit whose portrait shows: the NPC of the talk, else the plate, soft target or target that is the
-- NPC noted at the start. nil when none can be told (then the words stay in the bubble).
function Dialog.SpeakerUnit(kind)
	local interaction = InteractionUnit(kind)
	if UnitExists(interaction) then
		return interaction
	end
	local candidates = { "softinteract", "target" }
	if anchorUnit and not removedPlates[anchorUnit] then
		table.insert(candidates, 1, anchorUnit)
	end
	for _, unit in ipairs(candidates) do
		if P.npcGuid and UnitExists(unit) then
			local guid = UnitGUID(unit)
			if not ns.Secret(guid) and guid == P.npcGuid then
				return unit
			end
		end
	end
end

-- The speaker for a step shown as portrait only; nil for the full bubble: option off, a step of a list (merchant,
-- trainer), nothing that shows the words in its place, or nobody to show.
function Dialog.PortraitUnit(view)
	if Dialog.db.portrait and Dialog.SpokenReads(view) then
		return Dialog.SpeakerUnit(view.kind)
	end
end

-- The bubble sits on the lower edge of the plate and covers it: the plate is made invisible meanwhile.
local function RestorePlate()
	ns.SetBubblePlate(nil, "dialog")
end

local function HidePlate(plate)
	ns.SetBubblePlate(plate, "dialog", true)
end

-- Whether the bubble may show: elapsed seconds since the talk began, quiet seconds since the plate's scale last moved.
function Dialog.OpenReady(elapsed, quiet)
	return elapsed >= OPEN_MAX or (elapsed >= OPEN_DELAY and quiet >= OPEN_QUIET)
end

-- Whether the plate's scale moved between two pictures (nil: no plate or not readable).
function Dialog.ScaleMoved(before, now)
	if before == nil or now == nil then
		return before ~= now
	end
	return math.abs(now - before) > OPEN_STEP
end

local settler

function Dialog.ShowWhenSettled()
	settler = settler or CreateFrame("Frame")
	local started = GetTime()
	local moved, lastScale = started
	local function Scale()
		local plate = Dialog.anchorPlate
		if not plate then
			return nil
		end
		local ok, scale = pcall(plate.GetScale, plate)
		return ok and ns.Number(scale, nil) or nil
	end
	lastScale = Scale()
	ns.SetUpdate(settler, "Dialog: opening", function()
		if not P.bubble:IsShown() then
			ns.SetUpdate(settler, "Dialog: opening", nil)
			return
		end
		local now, scale = GetTime(), Scale()
		if Dialog.ScaleMoved(lastScale, scale) then
			moved = now
		end
		lastScale = scale
		if not Dialog.OpenReady(now - started, now - moved) then
			return
		end
		ns.SetUpdate(settler, "Dialog: opening", nil)
		Trace(L.DIALOG_TRACE_OPEN, now - started)
		if ns.db.fadeIn == false then
			P.bubble:SetAlpha(1)
		else
			P.bubble.Fade:Play()
		end
	end)
end

-- One screen value for the trace: the number, or why there is none (pcall failed, missing, secret value).
function Dialog.Measure(ok, value)
	if not ok then
		return L.TRACE_ERROR
	elseif value == nil then
		return L.TRACE_MISSING
	elseif ns.Secret(value) then
		return L.TRACE_PROTECTED
	elseif type(value) ~= "number" then
		return type(value)
	end
	return ("%d"):format(value)
end

-- Where a frame is on the screen, for the trace.
local function Where(frame)
	local function Edge(method)
		return Dialog.Measure(pcall(frame[method], frame))
	end
	return L.DIALOG_TRACE_POSITION:format(Edge("GetTop"), Edge("GetBottom"), Edge("GetLeft"),
		Dialog.Measure(pcall(function() return frame:IsVisible() and 1 or 0 end)))
end

local LOST_WAIT = 0.4 -- allow the nameplate to appear before showing Blizzard's window

local function Place(nameplate)
	P.floating = nil
	Dialog.anchorPlate = nameplate
	plateLostAt = nil
	P.bubble:ClearAllPoints()
	-- The game keeps the whole bubble on the screen (title cut off at the top edge when the NPC's head was near it);
	-- a setter only, so it also works while the bubble hangs on a plate that cannot be measured.
	local clamped = pcall(P.bubble.SetClampedToScreen, P.bubble, Dialog.db.onScreen and true or false)
	-- The border art, its shadow and the tail lie outside the frame and count too.
	pcall(P.bubble.SetClampRectInsets, P.bubble, -INSET - SHADOW_ROOM, INSET + SHADOW_ROOM, INSET + SHADOW_ROOM, -INSET - 24)
	if P.bubble.Tail then
		P.bubble.Tail:SetShown(Dialog.db.style == "PLAYER" and P.bubble.hasArt)
	end
	Trace(L.DIALOG_TRACE_ANCHOR,
		tostring(P.npcGuid ~= nil), #(C_NamePlate.GetNamePlates() or {}), clamped and tostring(Dialog.db.onScreen) or L.TRACE_ERROR)
	-- Where the bubble really stands, once the game has laid it out (the last placing only).
	Dialog.placeCount = (Dialog.placeCount or 0) + 1
	local count = Dialog.placeCount
	ns.After("Dialog: Place (timer)", 0.1, function()
		if count == Dialog.placeCount and P.bubble:IsShown() then
			Trace(L.DIALOG_TRACE_PLACED, Where(P.bubble))
		end
	end)
	Trace(L.DIALOG_TRACE_PLATE, Where(nameplate), ns.Number(UIParent:GetHeight(), 0))
	-- The tail (27 points below the shape) ends at the lower edge of the plate, over the head.
	P.bubble:SetPoint("BOTTOM", nameplate, "BOTTOM", 0, INSET + 24)
	if Dialog.db.hidePlate then
		HidePlate(nameplate)
	else
		ns.SetBubblePlate(nameplate, "dialog", false)
	end
end

local function WaitForPlate()
	P.floating = nil
	Dialog.anchorPlate = nil
	P.bubble:Hide()
	P.bubble.Fade:Stop()
	P.bubble:ClearAllPoints()
	RestorePlate()
	if settler then
		ns.SetUpdate(settler, "Dialog: opening", nil)
	end
	plateLostAt = plateLostAt or GetTime()
end

-- Blizzard's window stays open (it carries the conversation) but takes no room.
local function Collapse(window, on)
	if not window or window:IsForbidden() then
		return
	end
	if on then
		if not window:IsShown() then
			return
		end
		if not collapsed[window] then
			collapsed[window] = window:GetScale()
		end
		window:SetScale(0.001)
		window:SetAlpha(0)
	elseif collapsed[window] then
		local scale = collapsed[window]
		collapsed[window] = nil -- first: the hook below must not take the window back
		window:SetScale(scale)
		window:SetAlpha(1)
	end
end

-- The game gives size and opacity back to its windows after they show (panel layout, fitting to the screen): a
-- window the bubble holds is taken back at once, so there is no picture with the game's window (and its text) in
-- between.
local keepingCollapsed = false

local function KeepCollapsed(window)
	for _, method in ipairs({ "SetScale", "SetAlpha" }) do
		hooksecurefunc(window, method, ns.Measured("Dialog: keep collapsed", function(self)
			-- Not while it is being taken back (the calls below run this hook again).
			if keepingCollapsed or not collapsed[self] or InCombatLockdown() then
				return
			end
			if ns.Number(self:GetScale(), 0) > 0.01 or ns.Number(self:GetAlpha(), 0) > 0 then
				Trace(L.DIALOG_TRACE_RESTORED, WindowState(self))
				keepingCollapsed = true
				self:SetScale(0.001)
				self:SetAlpha(0)
				keepingCollapsed = false
			end
		end))
	end
end

local function CollapseAll(on)
	Collapse(GossipFrame, on)
	Collapse(QuestFrame, on)
	Collapse(ClassTrainerFrame, on)
	Collapse(MerchantFrame, on)
end

-- The game's windows are made invisible the moment they show (their own OnShow, before the next picture), not
-- only when our step arrives: no frame with the window of the game at full size in between.
local hookedWindows = {}

-- handled: tells whether the bubble takes this window over at the moment (else it stays as the game shows it).
local function HideWindowAtOnce(window, handled)
	if hookedWindows[window] or not window or window:IsForbidden() then
		return
	end
	hookedWindows[window] = true
	KeepCollapsed(window)
	window:HookScript("OnShow", ns.Measured("Dialog: collapse on show", function(self)
		Trace(L.DIALOG_TRACE_WINDOW_SHOW, WindowState(self))
		if Dialog.db.enabled and handled() and not InCombatLockdown() then
			Collapse(self, true)
		end
	end))
	window:HookScript("OnHide", ns.Measured("Dialog: restore on hide", function(self)
		Collapse(self, false)
	end))
end

local function HookWindows()
	HideWindowAtOnce(GossipFrame, function() return true end)
	HideWindowAtOnce(QuestFrame, function() return not ns:GetModule("Readable").HasQuest() end)
	HideWindowAtOnce(MerchantFrame, function() return Dialog.db.merchant end)
	HideWindowAtOnce(ClassTrainerFrame, function() return Dialog.db.trainer end)
end

local function NotifyWanderlust()
	local wanderlust = ns:GetModule("Wanderlust")
	if wanderlust and wanderlust.OnDialogChanged then
		wanderlust.OnDialogChanged()
	end
end

local function NotifyCamera()
	local camera = ns:GetModule("Camera")
	if camera and camera.OnDialogChanged then
		camera.OnDialogChanged()
	end
end

local DIALOG_EVENTS = {
	GOSSIP_SHOW = true, QUEST_GREETING = true, QUEST_DETAIL = true,
	QUEST_PROGRESS = true, QUEST_COMPLETE = true,
}

function Dialog.IsBubbleActive()
	return P.current ~= nil and P.bubble ~= nil
end

function Dialog.ActiveBubbleKind()
	if P.current and P.bubble and not ScreenDialog(P.current.view) then
		return P.current.view.kind
	end
end

function Dialog.IsCameraFitOn()
	local camera = ns:GetModule("Camera")
	if camera and camera.db and camera.db.enabled then
		return camera.db.bubble and true or false
	end
	return Dialog.db.camera and true or false
end

function Dialog.ToggleCameraFit()
	local camera = ns:GetModule("Camera")
	if camera and camera.db and camera.db.enabled then
		ns.SetOption("Camera", "bubble", not camera.db.bubble)
	else
		ns.SetOption("Dialog", "camera", not Dialog.db.camera)
	end
	if P.current then
		Dialog.UpdateTools(P.current.view)
	end
end

function Dialog.GetBubbleFrame()
	return P.bubble
end

function Dialog.OwnsWindow(frame)
	return P.current ~= nil and frame ~= nil and collapsed[frame] ~= nil
end

function Dialog.HandlesEvent(event, interactionType)
	if not Dialog.db or not Dialog.db.enabled or InCombatLockdown() then
		return false
	end
	if DIALOG_EVENTS[event] then
		return true
	end
	if event == "MERCHANT_SHOW" then
		return Dialog.db.merchant and true or false
	end
	if event == "TRAINER_SHOW" then
		return Dialog.db.trainer and true or false
	end
	if event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
		local kinds = Enum and Enum.PlayerInteractionType
		if not kinds or ns.Secret(interactionType) then return false end
		if interactionType == kinds.Gossip or interactionType == kinds.QuestGiver then return true end
		if interactionType == kinds.Merchant then return Dialog.db.merchant and true or false end
		if interactionType == kinds.Trainer then return Dialog.db.trainer and true or false end
	end
	return false
end

-- Closing a bubble touches the nameplates, the game's windows, Wanderlust and the camera in one frame: each part is
-- measured on its own (/fp messen), so a slow close names its cause.
local CloseNpcPlate = ns.Measured("Dialog close: NPC plate", RestorePlate)
local CloseBubble = ns.Measured("Dialog close: bubble", function()
	Portrait.Stop(P.bubble.Portrait)
	P.Film.Stop(P.bubble)
	P.StopBubbleMarquees(P.bubble)
	P.bubble:Hide()
	P.bubble:ClearAllPoints()
end)
local CloseWindows = ns.Measured("Dialog close: game windows", CollapseAll)
local CloseFriendlyPlates = ns.Measured("Dialog close: friendly plates", function(on, owner)
	ns.ShowFriendlyPlates(on, owner)
end)
local CloseWanderlust = ns.Measured("Dialog close: Wanderlust", NotifyWanderlust)
local CloseCamera = ns.Measured("Dialog close: camera", NotifyCamera)

local function Hide()
	Trace(L.DIALOG_TRACE_HIDDEN)
	CloseNpcPlate()
	if P.bubble then
		CloseBubble()
	end
	if plateWatch then
		plateWatch:Hide()
	end
	if settler then
		ns.SetUpdate(settler, "Dialog: opening", nil)
	end
	Dialog.anchorPlate = nil
	P.floating = nil
	FinishReveal()
	reveal.key = nil -- a new talk says its words again
	P.current = nil
	P.npcGuid, anchorUnit, plateLostAt = nil, nil, nil
	wipe(removedPlates)
	wipe(history)
	CloseWindows(false)
	CloseFriendlyPlates(false, "dialog")
	CloseWanderlust()
	CloseCamera()
end

-- Blizzard's window shows instead of the bubble (confirmation needed).
local function UseBlizzard()
	Trace(L.DIALOG_TRACE_BLIZZARD)
	P.showToken = P.showToken + 1
	Hide()
end

Dialog.ReleaseForReadable = UseBlizzard

local function PlaceFallback()
	if not P.current or P.floating then return end
	Dialog.anchorPlate, P.floating = nil, true
	RestorePlate()
	P.bubble:ClearAllPoints()
	P.bubble:SetClampedToScreen(true)
	P.bubble:SetClampRectInsets(-INSET - SHADOW_ROOM, INSET + SHADOW_ROOM, INSET + SHADOW_ROOM, -INSET - SHADOW_ROOM)
	P.bubble:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
	if P.bubble.Tail then P.bubble.Tail:Hide() end
	-- Hiding the bubble while waiting released its model. Rebuild without discarding
	-- the current step, scroll position or chosen quest reward.
	if not P.current.pending then P.Render(P.current.view) end
	if not P.current then return end
	P.bubble.Fade:Stop()
	P.bubble:SetAlpha(1)
	P.bubble:Show()
	Trace(L.DIALOG_TRACE_CENTERED)
end

-- Keep watching during the brief wait, even though the bubble itself is hidden.
function Dialog.WatchPlate()
	if not P.current or ScreenDialog(P.current.view) then
		return
	end
	local nameplate = NpcNameplate()
	if nameplate then
		if nameplate ~= Dialog.anchorPlate then
			Trace(L.DIALOG_TRACE_PLATE_CHANGED)
			Place(nameplate)
			if not P.bubble:IsShown() then
				P.bubble:SetAlpha(1)
				P.bubble:Show()
			end
		end
	elseif not plateLostAt then
		Trace(L.DIALOG_TRACE_PLATE_MISSING)
		WaitForPlate()
	elseif not P.floating and GetTime() - plateLostAt >= LOST_WAIT then
		if Dialog.db.fallback then PlaceFallback() else UseBlizzard() end
	end
end

local function PlaceCurrent()
	local screen = ScreenDialog(P.current.view)
	ns.ShowFriendlyPlates(not screen and Dialog.db.plates and P.npcGuid ~= nil, "dialog")
	if screen then
		P.floating = nil
		WaitForPlate()
		plateLostAt = nil
		if plateWatch then plateWatch:Hide() end
		P.bubble:SetClampedToScreen(true)
		P.bubble:SetClampRectInsets(0, 0, 0, 0)
		local film = P.Film.Active(P.current.view)
		-- In the film the NPC's plate (name, health) does not hang over the scene.
		local plate = film and Dialog.db.hidePlate and NpcNameplate()
		if plate then
			HidePlate(plate)
		end
		P.bubble:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, film and P.Film.ListBottom(UIParent:GetHeight()) or 150)
		P.bubble:SetAlpha(1)
		P.bubble:Show()
		P.bubble.Fade:Stop()
		return
	end
	local nameplate = NpcNameplate()
	if nameplate then
		Place(nameplate)
		if not P.bubble:IsShown() then
			-- Let the nameplate settle before the bubble fades in.
			P.bubble.Fade:Stop()
			P.bubble:SetAlpha(0)
			P.bubble:Show()
			Dialog.ShowWhenSettled()
		end
	elseif not P.floating or not Dialog.db.fallback then
		WaitForPlate()
	end
	if not plateWatch then
		plateWatch = CreateFrame("Frame")
		ns.SetUpdate(plateWatch, "Dialog: plate watch", Dialog.WatchPlate)
	end
	plateWatch:Show()
end

P.RenderFailed = function(err)
	Trace(L.DIALOG_TRACE_DRAW_ERROR, tostring(err))
	if not Dialog.reported then
		Dialog.reported = true
		ns.Print(L.DIALOG_ERROR:format(tostring(err)))
	end
	UseBlizzard()
end

-- The small grey book at the lower right of the merchant list: dull, brighter under the mouse, a red x over it
-- while unusable and known wares are hidden.
function Dialog.UpdateFilter()
	local filter = P.bubble and P.bubble.Filter
	if not filter then
		return
	end
	local on = Dialog.db.merchantHide
	filter.Icon:SetAlpha(filter.hover and 1 or 0.6)
	filter.Cross:SetShown(on and true or false)
end

-- A dim symbol cannot be used (repair without the money), except the switches for wares not yet learnable and
-- camera framing: there dim only means "off", and the click switches it on.
function Dialog.ToolClickable(key, state)
	return state and true or key == "locked" or key == "camera"
end

-- Alpha and colour of a symbol: dull grey, brighter under the mouse; a dim symbol that cannot be used fainter still.
-- Toggle switches are never faint: grey while off, in colour while on.
function Dialog.ToolAppearance(key, state, hover)
	if key == "locked" or key == "camera" then
		return (hover or state) and 1 or 0.6, not state
	end
	return hover and 1 or (state and 0.6 or 0.3), true
end

function Dialog.ToolLook(tool, key)
	local alpha, grey = Dialog.ToolAppearance(key, tool.enabledLook, tool.hover)
	tool.Icon:SetAlpha(alpha)
	tool.Icon:SetDesaturated(grey)
end

-- Repair, sell junk, restock and camera symbols beside the book: only those relevant to this list, packed to the left.
-- The next slot also marks the right edge available for action buttons with a gap before the tools.
function Dialog.UpdateTools(view)
	local frame = P.bubble
	if not frame then
		return
	end
	local isList = view and (view.kind == "MERCHANT_SHOW" or view.kind == "TRAINER_SHOW")
	-- Worked out once per view (MerchantView), not again here: the bags are not scanned twice.
	local available = view and ((view.kind == "MERCHANT_SHOW" and view.filter) or view.kind == "TRAINER_SHOW") and view.tools or {}
	-- Right at the edge where no book stands (trainer / buyback), else beside it.
	local x = (view and view.kind == "MERCHANT_SHOW" and view.filter) and 2 - 18 or 2
	for _, key in ipairs({ "locked", "camera", "repair", "sell", "restock" }) do
		local tool = frame.Tools[key]
		local state = available[key]
		if key == "camera" and isList then
			state = Dialog.IsCameraFitOn()
		end
		tool:SetShown(state ~= nil)
		if state ~= nil then
			tool.enabledLook = state
			tool:ClearAllPoints()
			tool:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", x, -2)
			Dialog.ToolLook(tool, key)
			x = x - 18
		end
	end
	return x < 2 and WIDTH + x or nil
end

-- Builds the step on show again (the option lit with Tab changes the look of its row).
function Dialog.Rerender()
	if P.current and P.bubble then
		P.Render(P.current.view)
	end
end

-- Spoken may start the line several frames after the quest opens. Recheck on queue changes,
-- including pause and stop, and leave other clips and frames alone.
local boundSpoken
function Dialog.BindSpoken()
	local spoken = _G.Spoken
	if type(spoken) ~= "table" or spoken == boundSpoken or type(spoken.RegisterCallback) ~= "function"
		or type(spoken.GetNowPlaying) ~= "function" then
		return
	end
	local ok = pcall(spoken.RegisterCallback, spoken, "AUDIO_CHANGED", ns.Measured("Dialog: Spoken", function()
		if not P.current or P.current.pending then return end
		if ScreenDialog(P.current.view) then
			RefreshSubtitle(P.current.view, PlayingClip(spoken))
		else
			local clip = PlayingClip(spoken)
			Portrait.Update(P.bubble.Portrait, P.bubble.speaker and MatchesVoice(P.current.view, clip) and clip,
				Dialog.db.portraitAnimation)
			if P.bubble.TextToggle and P.bubble.TextToggle:IsShown() then
				Dialog.UpdateTextToggle(P.bubble.Portrait and P.bubble.Portrait.dark)
			end
			if InCombatLockdown() then return end
			local portraitMode = Dialog.db.portrait and Dialog.SpokenReads(P.current.view) or false
			local hidden = portraitMode and not Dialog.db.portraitText
			if portraitMode ~= P.bubble.portraitMode or hidden ~= P.bubble.wordsHidden
				or Dialog.PortraitUnit(P.current.view) ~= P.bubble.speaker
				or Dialog.SkipServiceIntro(P.current.view) ~= P.bubble.serviceIntroHidden then
				Dialog.Rerender()
			end
		end
	end))
	if ok then
		boundSpoken = spoken
		pcall(spoken.RegisterCallback, spoken, "CLIP_STOPPED", ns.Measured("Dialog: Spoken finished", function(clip, finished)
			if P.current and MatchesVoice(P.current.view, clip) then
				P.current.expectVoice = nil
				P.current.readView = finished and P.current.view or nil
			end
		end))
		pcall(spoken.RegisterCallback, spoken, "CLIP_DROPPED", ns.Measured("Dialog: Spoken unavailable", function(clip)
			if P.current and MatchesVoice(P.current.view, clip) then P.current.expectVoice = nil end
		end))
	end
end

-- A choice that asks the server for the next step (gossip option, quest, accept, continue): until the next step
-- arrives the old one must not stay on screen. It did, in full (also the text just read), and was then replaced by
-- the new text, which came in slowly: the text seemed to appear whole, vanish and come again.
local PENDING_KINDS = SCROLL_KINDS -- the same steps: those of a conversation
local PENDING_WAIT = 1.5 -- seconds after which a step that did not change comes back
-- A step reached with "back" is not the one the game is at: its choices often get no answer (the bubble stayed
-- empty for PENDING_WAIT and the old step came again without a word). It comes back sooner.
local STALE_WAIT = 0.4
local pendingToken = 0

function Dialog.Pending()
	if not (P.bubble and P.current and PENDING_KINDS[P.current.view.kind]) then
		return
	end
	pendingToken = pendingToken + 1
	P.current.pending = true
	local token = pendingToken
	Trace(L.DIALOG_TRACE_CHOICE)
	FinishReveal()
	Portrait.Stop(P.bubble.Portrait)
	P.StopBubbleMarquees(P.bubble)
	Cinematic.ShowSubtitle(P.bubble, nil)
	for _, pool in pairs(P.bubble.pools) do
		for _, object in pairs(pool) do
			object:SetAlpha(0)
		end
	end
	local view = P.current.view
	ns.After("Dialog: Pending (timer)", view.stale and STALE_WAIT or PENDING_WAIT, function()
		if token ~= pendingToken then
			return
		end
		if P.current and not (GossipFrame and GossipFrame:IsShown() or QuestFrame and QuestFrame:IsShown()) then
			-- The conversation ended meanwhile without an event: the empty step must not stay.
			Hide()
		elseif P.current then
			P.current.pending = nil
			-- A choice on a step reached with "back" that the game did not answer: the step comes again and says why.
			if view.stale and not view.noAnswer then
				view.noAnswer = true
				view.blocks[#view.blocks + 1] = { text = L.DIALOG_NO_ANSWER, dim = true }
			end
			Dialog.Rerender()
		end
	end)
end

-- Puts Pending in front of the choices of a conversation step.
local function WrapActions(view)
	if not PENDING_KINDS[view.kind] then
		return
	end
	local function Wrap(info)
		local action = info.action
		if action and action ~= Dialog.GoBack then
			info.action = function(...)
				Dialog.Pending()
				return action(...)
			end
		end
	end
	for _, block in ipairs(view.blocks or {}) do
		for _, info in ipairs(block.rows or {}) do
			Wrap(info)
		end
	end
	for _, info in ipairs(view.buttons or {}) do
		Wrap(info)
	end
end

-- The grey x at the top right: closes the merchant or trainer window and with it the bubble.
function Dialog.CloseCurrent()
	local kind = P.current and P.current.view.kind
	if kind == "MERCHANT_SHOW" and CloseMerchant then
		CloseMerchant()
	elseif kind == "TRAINER_SHOW" and CloseTrainer then
		CloseTrainer()
	end
end

local function Show(view, fromBack)
	if not P.bubble then
		P.bubble = CreateBubble()
	end
	-- Lists that refresh themselves (trainer, merchant) keep the arrow where it was.
	local keepCursor = P.current and P.current.view.kind == view.kind and (view.kind == "TRAINER_SHOW" or view.kind == "MERCHANT_SHOW")
	if not keepCursor then
		P.bubble.selectedRow = 1
		P.bubble.cursorMoved = false
	end
	P.showToken = P.showToken + 1
	pendingToken = pendingToken + 1
	-- Gossip is over once a merchant or trainer is open: "back" would lead to options that no longer work.
	if view.kind == "MERCHANT_SHOW" or view.kind == "TRAINER_SHOW" then
		wipe(history)
	end
	if not P.current then
		wipe(history)
	elseif not fromBack and P.current.view ~= view and (P.current.view.kind == "GOSSIP_SHOW" or P.current.view.kind == "QUEST_GREETING") then
		history[#history + 1] = P.current.view
		if #history > 8 then
			table.remove(history, 1)
		end
	end
	if not fromBack then
		view.speakerGUID = ns.NpcBubbleGUID(false, InteractionUnit(view.kind))
		P.npcGuid = view.speakerGUID or P.npcGuid or ns.NpcBubbleGUID(not P.current)
	end
	Trace(L.DIALOG_TRACE_STEP, view.kind or "?", tostring(P.bubble:IsShown()), WindowState(GossipFrame), WindowState(QuestFrame))
	local sameSpeech = P.current and SameSpeech(P.current.view, view)
	local alreadyRead = sameSpeech and P.current.readView == P.current.view
	local sameReward = P.current and view.kind == "QUEST_COMPLETE" and P.current.view.kind == view.kind
		and view.questID and P.current.view.questID == view.questID
	if sameReward then
		if not sameSpeech then
			P.current.readView, P.current.voiceChecked, P.current.expectVoice, P.current.voiceStartup = nil, nil, nil, nil
		end
		P.current.view, P.current.pending = view, nil
		if P.current.selected and P.current.selected > view.choiceCount then
			P.current.selected = nil
		end
	else
		P.current = { view = view }
	end
	if alreadyRead then P.current.readView = view end
	-- A reward to choose: the best one by the rating, else the most valuable, is chosen already (Items option).
	if view.kind == "QUEST_COMPLETE" and P.current.selected == nil and (view.choiceCount or 0) > 1
		and ns.PreferredQuestChoice then
		local function Preselect()
			if P.current and P.current.view == view and P.current.selected == nil then
				P.current.selected = ns.PreferredQuestChoice()
				if P.current.selected and not P.current.pending then Dialog.Rerender() end
			end
		end
		P.current.selected = ns.PreferredQuestChoice(Preselect)
	end
	Dialog.BindSpoken()
	if not P.current.voiceChecked then
		P.current.voiceChecked = true
		P.current.expectVoice = not alreadyRead and (Dialog.db.portrait or ScreenDialog(view)) and ExpectVoice(view)
		if P.current.expectVoice then
			local startup = {}
			P.current.voiceStartup = startup
			ns.After("Dialog: voice startup", 1.5, function()
				if P.current and P.current.voiceStartup == startup then
					P.current.expectVoice, P.current.voiceStartup = nil, nil
					if not P.current.pending then Dialog.Rerender() end
				end
			end)
		end
	end
	P.Render(view)
	if not P.current then
		return -- drawing failed, Blizzard's window shows the step
	end
	local used = P.bubble.lastUsed
	Trace(L.DIALOG_TRACE_DRAWN, ns.Number(P.bubble:GetHeight(), 0), used.text, used.row, used.button)
	CollapseAll(true)
	NotifyWanderlust()
	PlaceCurrent()
	NotifyCamera()
	-- Blizzard's own scripts may restore size and position after the event.
	local token = P.showToken
	ns.After("Dialog: Show (timer)", 0, function()
		if token == P.showToken and P.current then
			CollapseAll(true)
		end
	end)
end

-- For the Dialog*.lua files loaded after this one.
P.Collapse = Collapse
P.Hide = Hide
P.HookWindows = HookWindows
P.NotifyCamera = NotifyCamera
P.PENDING_KINDS = PENDING_KINDS
P.PlaceCurrent = PlaceCurrent
P.Show = Show
P.UseBlizzard = UseBlizzard
P.WrapActions = WrapActions
P.removedPlates = removedPlates
