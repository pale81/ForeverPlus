-- Wanderlust: Soft-hide mode: fade visible direct UIParent HUD children via SetAlpha(0)
local _, ns = ...
local Wanderlust = ns:GetModule("Wanderlust")
local P = ns.WanderlustPrivate
local AnyBagOpen, CursorOverBagsBar, CursorOverMinimap = P.AnyBagOpen, P.CursorOverBagsBar, P.CursorOverMinimap
local DesiredPeekFrames, DialogActive, DialogModule = P.DesiredPeekFrames, P.DialogActive, P.DialogModule
local EndPeek, IgnoresParentAlpha, IsForbiddenSafe = P.EndPeek, P.IgnoresParentAlpha, P.IsForbiddenSafe
local QoLModule, RestoreIgnored, SavePeekArea, SetInterfaceVisibility = P.QoLModule, P.RestoreIgnored, P.SavePeekArea, P.SetInterfaceVisibility
local UpdateHiddenChat, UpdatePeekDriver, WINDOW_NAMES = P.UpdateHiddenChat, P.UpdatePeekDriver, P.WINDOW_NAMES
local WINDOW_NAME_SET, WindowShown = P.WINDOW_NAME_SET, P.WindowShown

---------------------------------------------------------------------------
-- Soft-hide mode: fade visible direct UIParent HUD children via SetAlpha(0)
-- instead of calling SetUIVisibility(false)/(true), avoiding 30-60 ms stalls.
---------------------------------------------------------------------------
local TRANSIENT_HUD_NAMES = {
	"PlayerFrame", "TargetFrame", "FocusFrame", "PlayerCastingBarFrame", "CastingBarFrame",
	"PetFrame", "PartyFrame", "CompactPartyFrame", "CompactRaidFrameContainer",
	"BuffFrame", "DebuffFrame", "ForeverPlusBuffBar", "ForeverPlusWaypointArrow",
}

local function CanFadeFrame(frame)
	return frame and not IsForbiddenSafe(frame)
		and frame.GetAlpha and frame.SetAlpha
end

local function RecordSoftEntry(bucket, frame, qol)
	if not CanFadeFrame(frame) or bucket[frame] then return end
	local actual = ns.Number(frame:GetAlpha(), 1)
	local shown = qol and qol.ShownAlpha and qol.ShownAlpha(frame) or actual
	if shown <= 0.05 then shown = 1 end
	bucket[frame] = { restore = actual, show = shown }
end

local CollectIndependentOverlays

local function CollectIndependentRegions(bucket, qol, ...)
	for i = 1, select("#", ...) do
		local region = select(i, ...)
		if CanFadeFrame(region) and IgnoresParentAlpha(region) then
			RecordSoftEntry(bucket, region, qol)
		end
	end
end

local function CollectIndependentChildren(bucket, visited, qol, nextDepth, ...)
	for i = 1, select("#", ...) do
		local child = select(i, ...)
		if CanFadeFrame(child) and IgnoresParentAlpha(child) then
			RecordSoftEntry(bucket, child, qol)
		end
		if not nextDepth or nextDepth > 0 then
			CollectIndependentOverlays(child, bucket, visited, qol, nextDepth)
		end
	end
end

CollectIndependentOverlays = function(parent, bucket, visited, qol, depth)
	if not parent or visited[parent] or IsForbiddenSafe(parent) then
		return
	end
	visited[parent] = true
	if parent.GetRegions then
		CollectIndependentRegions(bucket, qol, parent:GetRegions())
	end
	if depth and depth <= 0 then return end
	if not parent.GetChildren then return end
	local nextDepth = depth and (depth - 1) or nil
	CollectIndependentChildren(bucket, visited, qol, nextDepth, parent:GetChildren())
end

local function RecordDirectIndependent(state, ...)
	for i = 1, select("#", ...) do
		local obj = select(i, ...)
		if state.frames[obj] == nil and not state.minimap[obj]
			and CanFadeFrame(obj) and IgnoresParentAlpha(obj) then
			local orig = ns.Number(obj:GetAlpha(), 1)
			state.frames[obj] = orig
			if orig ~= 0 then obj:SetAlpha(0) end
		end
	end
end

local function RecordSoftFrameAndOverlays(state, frame)
	if not CanFadeFrame(frame) or state.frames[frame] ~= nil then return end
	local orig = ns.Number(frame:GetAlpha(), 1)
	state.frames[frame] = orig
	if orig ~= 0 then frame:SetAlpha(0) end
	-- Check only direct regions and direct children without crawling button/aura subtrees or allocating tables.
	if frame.GetRegions then
		RecordDirectIndependent(state, frame:GetRegions())
	end
	if frame.GetChildren then
		RecordDirectIndependent(state, frame:GetChildren())
	end
end

-- Cache derived chat frame names (Tab/EditBox/Minimized) to avoid repeated string allocations per UIParent child.
local chatNameCache, chatNameCount = {}, 0
local function ChatFrameNames()
	local list = CHAT_FRAMES
	local count = list and #list or 0
	if count ~= chatNameCount then
		wipe(chatNameCache)
		chatNameCount = count
		for i = 1, count do
			local name = list[i]
			local base = (i - 1) * 4
			chatNameCache[base + 1] = name
			chatNameCache[base + 2] = name .. "Tab"
			chatNameCache[base + 3] = name .. "EditBox"
			chatNameCache[base + 4] = name .. "Minimized"
		end
	end
	return chatNameCache
end

local function IsChatFrameObject(frame)
	if frame == GeneralDockManager then return true end
	local names = ChatFrameNames()
	for i = 1, #names do
		if frame == _G[names[i]] then
			return true
		end
	end
	return false
end

local softExcluded = {}
local softVisited = {}

local function BuildSoftExcluded()
	wipe(softExcluded)
	if P.escGuard then softExcluded[P.escGuard] = true end
	if GameTooltip then softExcluded[GameTooltip] = true end
	if ShoppingTooltip1 then softExcluded[ShoppingTooltip1] = true end
	if ShoppingTooltip2 then softExcluded[ShoppingTooltip2] = true end
	local anglerBear = _G.ForeverPlusAnglerBear
	if anglerBear then softExcluded[anglerBear] = true end
	local modeFlash = _G.ForeverPlusModeFlash
	if modeFlash then softExcluded[modeFlash] = true end
	if not P.fishingHidden then
		if Wanderlust.db.showChat then
			if GeneralDockManager then softExcluded[GeneralDockManager] = true end
			local names = ChatFrameNames()
			for i = 1, #names do
				local frame = _G[names[i]]
				if frame then softExcluded[frame] = true end
			end
		end
		if Wanderlust.db.showBags then
			if ContainerFrameCombinedBags then softExcluded[ContainerFrameCombinedBags] = true end
			if ContainerFrameContainer then
				softExcluded[ContainerFrameContainer] = true
				local list = ContainerFrameContainer.ContainerFrames
				if list then
					for i = 1, #list do
						local bagFrame = list[i]
						if bagFrame then softExcluded[bagFrame] = true end
					end
				end
			end
			if StackSplitFrame then softExcluded[StackSplitFrame] = true end
		end
		if Wanderlust.db.showBubbles then
			local dialog = DialogModule()
			local bubble = dialog and dialog.GetBubbleFrame and dialog.GetBubbleFrame()
			if bubble then softExcluded[bubble] = true end
		end
	end
	return softExcluded
end

local function RecordExtraSoftFrame(state, frame)
	if not CanFadeFrame(frame) or not WindowShown(frame)
		or state.frames[frame] ~= nil or state.extra[frame] ~= nil
		or state.minimap[frame] or (state.bags and state.bags.frame == frame) then
		return
	end
	local orig = ns.Number(frame:GetAlpha(), 1)
	state.extra[frame] = orig
	if orig ~= 0 then frame:SetAlpha(0) end
end

local function FadeFishingExtras(state)
	if not state then return end
	RecordExtraSoftFrame(state, GeneralDockManager)
	local names = ChatFrameNames()
	for i = 1, #names do
		RecordExtraSoftFrame(state, _G[names[i]])
	end
	RecordExtraSoftFrame(state, ContainerFrameCombinedBags)
	if ContainerFrameContainer then
		RecordExtraSoftFrame(state, ContainerFrameContainer)
		local list = ContainerFrameContainer.ContainerFrames
		if list then
			for i = 1, #list do
				RecordExtraSoftFrame(state, list[i])
			end
		end
	end
	RecordExtraSoftFrame(state, StackSplitFrame)
	local dialog = DialogModule()
	RecordExtraSoftFrame(state, dialog and dialog.GetBubbleFrame and dialog.GetBubbleFrame())
end

local function RestoreFishingExtras(state)
	if not (state and state.extra) then return end
	for frame, orig in pairs(state.extra) do
		if CanFadeFrame(frame) then
			frame:SetAlpha(orig)
		end
	end
	wipe(state.extra)
end

local FADE_BUDGET_MS = 2 -- per rendered frame; the rest of the interface fades in the next frames

-- Fades the soft-hide list from `first` on within the budget, then goes on in the next frame while this soft-hide
-- lasts. Entries up to `childCount` are the direct UIParent children (only visible, not excluded ones); the rest
-- are the transient HUD frames, faded even while hidden so they stay transparent when they appear. Fading
-- everything at once took 14 ms in one frame in game.
local function FadeSlice(state, list, childCount, first)
	local bagsFrame = state.bags and state.bags.frame
	local excluded = BuildSoftExcluded()
	local start, count, index = debugprofilestop(), #list, first
	while index <= count do
		local frame = list[index]
		if state.extra[frame] == nil and not state.minimap[frame] then
			if index > childCount then
				RecordSoftFrameAndOverlays(state, frame)
			elseif not excluded[frame] and frame ~= bagsFrame and CanFadeFrame(frame) and WindowShown(frame) then
				RecordSoftFrameAndOverlays(state, frame)
			end
		end
		index = index + 1
		if debugprofilestop() - start > FADE_BUDGET_MS then
			break
		end
	end
	wipe(softExcluded)
	if index <= count then
		ns.NextFrame("Wanderlust: hide interface (frames)", function()
			if P.softHidden == state then
				FadeSlice(state, list, childCount, index)
			end
		end)
	end
end

-- Frames whose alpha comes back after a soft-hide ended: { frame, alpha, frame, alpha, ..., next = index }. Also in
-- slices (restoring all at once took 5 ms in game); `all` finishes them now, before a new soft-hide reads alphas.
local function RestoreFrames(queue, all)
	if P.restoreQueue ~= queue then return end
	local start, count, index = debugprofilestop(), #queue, queue.next
	while index < count do
		local frame, orig = queue[index], queue[index + 1]
		index = index + 2
		if CanFadeFrame(frame) then
			frame:SetAlpha(orig)
		end
		if not all and debugprofilestop() - start > FADE_BUDGET_MS then
			break
		end
	end
	queue.next = index
	if index < count then
		ns.NextFrame("Wanderlust: show interface (frames)", function()
			RestoreFrames(queue)
		end)
	else
		P.restoreQueue = nil
	end
end

-- The parts of hiding the interface, each in the measurement (`/fp messen`), to find a slow one.
local MeasuredMinimapEntries = ns.Measured("Wanderlust: hide interface (minimap)", function(state, qol)
	RecordSoftEntry(state.minimap, MinimapCluster, qol)
	RecordSoftEntry(state.minimap, Minimap, qol)
	RecordSoftEntry(state.minimap, MinimapBackdrop, qol)
	wipe(softVisited)
	CollectIndependentOverlays(MinimapCluster, state.minimap, softVisited, qol, 2)
	CollectIndependentOverlays(Minimap, state.minimap, softVisited, qol, 2)
	wipe(softVisited)
end)

local MeasuredQoLSuppress = ns.Measured("Wanderlust: hide interface (mouseover)", function(qol, suppressed)
	qol.SetWanderlustSuppressed(suppressed)
end)

local MeasuredPortraitHidden = ns.Measured("Wanderlust: hide interface (portrait)", function(hidden)
	ns.PortraitModes.SetWanderlustHidden(hidden)
end)

local function SyncSoftChat()
	if not P.softHidden or P.fishingHidden then return end
	local showChat = Wanderlust.db.showChat
	if showChat then
		for frame, orig in pairs(P.softHidden.frames) do
			if IsChatFrameObject(frame) then
				P.softHidden.frames[frame] = nil
				if CanFadeFrame(frame) then
					frame:SetAlpha(orig)
				end
			end
		end
	else
		local function FadeChatFrame(frame)
			if CanFadeFrame(frame) and WindowShown(frame) and P.softHidden.frames[frame] == nil then
				local orig = ns.Number(frame:GetAlpha(), 1)
				P.softHidden.frames[frame] = orig
				if orig ~= 0 then frame:SetAlpha(0) end
			end
		end
		FadeChatFrame(GeneralDockManager)
		local names = ChatFrameNames()
		for i = 1, #names do
			FadeChatFrame(_G[names[i]])
		end
	end
end

local function SyncSoftPeek()
	if not P.softHidden then return end
	if P.bagKeyUntil and ns.Number(GetTime(), 0) >= P.bagKeyUntil then
		P.bagKeyUntil = nil
	end
	local overMinimap = not P.fishingHidden and CursorOverMinimap() or false
	if overMinimap ~= P.softHidden.minimapShown then
		P.softHidden.minimapShown = overMinimap
		if overMinimap then
			P.SetMinimapHidden(false)
		end
		for frame, info in pairs(P.softHidden.minimap) do
			if CanFadeFrame(frame) then
				frame:SetAlpha(overMinimap and info.show or 0)
			end
		end
		if not overMinimap then
			P.SetMinimapHidden(true)
		end
	end
	local bagsOpen
	if P.softHidden.bags then
		bagsOpen = not P.fishingHidden and Wanderlust.db.showBags and AnyBagOpen() or false
		if bagsOpen then P.bagKeyUntil = nil end
		local showBagsBar = not P.fishingHidden and Wanderlust.db.showBags
			and (bagsOpen or CursorOverBagsBar() or P.bagKeyUntil ~= nil) or false
		if showBagsBar ~= P.softHidden.bagsShown then
			P.softHidden.bagsShown = showBagsBar
			local bagBar = P.softHidden.bags.frame
			if CanFadeFrame(bagBar) then
				bagBar:SetAlpha(showBagsBar and P.softHidden.bags.show or 0)
			end
		end
	end
	P.SyncEscGuard(bagsOpen)
end

local function EnterSoftHide()
	if P.softHidden then return end
	if P.restoreQueue then
		RestoreFrames(P.restoreQueue, true)
	end
	P.EnsureUIHideHook()
	local qol = QoLModule()
	if qol and qol.SetWanderlustSuppressed then
		MeasuredQoLSuppress(qol, true)
	end
	local state = { frames = {}, extra = {}, minimap = {}, minimapShown = nil, bags = nil, bagsShown = nil }
	P.softHidden = state
	P.softHardCheckElapsed = 0

	-- Minimap cluster, backdrop and independent overlays (capped depth avoids crawling pin subtrees).
	MeasuredMinimapEntries(state, qol)

	-- BagsBar toggles on hover / open bags when showBags is enabled.
	if CanFadeFrame(BagsBar) then
		local actual = ns.Number(BagsBar:GetAlpha(), 1)
		local shown = qol and qol.ShownAlpha and qol.ShownAlpha(BagsBar) or actual
		if shown <= 0.05 then shown = 1 end
		state.bags = { frame = BagsBar, restore = actual, show = shown }
	end

	-- The visible UIParent children, then the transient HUD frames (player portrait container, target/focus/castbar,
	-- buff bar, waypoint), fade from the next frame on in slices.
	local list = UIParent.GetChildren and { UIParent:GetChildren() } or {}
	local childCount = #list
	for i = 1, #TRANSIENT_HUD_NAMES do
		local frame = _G[TRANSIENT_HUD_NAMES[i]]
		if CanFadeFrame(frame) then
			list[#list + 1] = frame
		end
	end
	local playerContainer = PlayerFrame and PlayerFrame.PlayerFrameContainer
	if CanFadeFrame(playerContainer) then
		list[#list + 1] = playerContainer
	end
	if list[1] then
		ns.NextFrame("Wanderlust: hide interface (frames)", function()
			if P.softHidden == state then
				FadeSlice(state, list, childCount, 1)
			end
		end)
	end
	if ns.PortraitModes and ns.PortraitModes.SetWanderlustHidden then
		MeasuredPortraitHidden(true)
	end
end

local function ExitSoftHide()
	if not P.softHidden then return end
	local saved = P.softHidden
	P.softHidden = nil
	P.bagKeyUntil = nil
	P.lastMinimapHover = nil
	P.SyncEscGuard()
	RestoreFishingExtras(saved)
	-- The faded frames come back from the next frame on, in slices.
	local queue = { next = 1 }
	for frame, orig in pairs(saved.frames) do
		queue[#queue + 1] = frame
		queue[#queue + 1] = orig
	end
	if queue[1] then
		P.restoreQueue = queue
		ns.NextFrame("Wanderlust: show interface (frames)", function()
			RestoreFrames(queue)
		end)
	end
	for frame, info in pairs(saved.minimap) do
		if CanFadeFrame(frame) then
			frame:SetAlpha(info.restore)
		end
	end
	P.SetMinimapHidden(false)
	if saved.bags and CanFadeFrame(saved.bags.frame) then
		saved.bags.frame:SetAlpha(saved.bags.restore)
	end
	if ns.PortraitModes and ns.PortraitModes.SetWanderlustHidden then
		MeasuredPortraitHidden(false)
	end
	local qol = QoLModule()
	if qol and qol.SetWanderlustSuppressed then
		MeasuredQoLSuppress(qol, false)
	end
end

function Wanderlust.IsSoftHidden()
	return P.softHidden ~= nil
end

-- Whether Wanderlust hides the interface now (in either mode); the dialog's film then leaves it to Wanderlust.
function Wanderlust.IsHidingUI()
	return P.hidUI and true or false
end

function Wanderlust.IsChatSoftHidden()
	return P.softHidden ~= nil and (P.fishingHidden == true or not Wanderlust.db.showChat)
end

local function EnterPeek(desired, reveal)
	P.peek = { alpha = UIParent:GetAlpha(), ignored = {} }
	P.SetMinimapHidden(not desired[MinimapCluster])
	for frame in pairs(desired) do
		P.peek.ignored[frame] = frame:IsIgnoringParentAlpha()
		frame:SetIgnoreParentAlpha(true)
	end
	UIParent:SetAlpha(0)
	if reveal then
		SetInterfaceVisibility(true) -- OnUIShown leaves this reveal alone while peek is set
	end
end

P.SyncPeek = function()
	if P.softHidden then
		if not ((P.hidUI and Wanderlust.db.enabled) or P.fishingHidden) then
			ExitSoftHide()
		elseif not InCombatLockdown() then
			SyncSoftPeek()
		end
		UpdatePeekDriver()
		return
	end
	if InCombatLockdown() then
		UpdatePeekDriver()
		return
	end
	if not (P.hidUI and Wanderlust.db.enabled) then
		EndPeek(true)
		UpdatePeekDriver()
		return
	end
	local desired = DesiredPeekFrames()
	if next(desired) then
		if not P.peek then
			if UIParent:IsShown() then return end
			EnterPeek(desired, true)
		else
			P.SetMinimapHidden(not desired[MinimapCluster])
			local removed
			for frame, orig in pairs(P.peek.ignored) do
				if not desired[frame] then
					removed = removed or {}
					removed[frame] = orig
					P.peek.ignored[frame] = nil
				end
			end
			if removed then RestoreIgnored(removed) end
			for frame in pairs(desired) do
				if P.peek.ignored[frame] == nil then
					P.peek.ignored[frame] = frame:IsIgnoringParentAlpha()
					frame:SetIgnoreParentAlpha(true)
				end
			end
		end
	elseif P.peek then
		EndPeek(true)
	end
	UpdatePeekDriver()
end

local function InteractionOpen()
	if (not Wanderlust.db.showBags and AnyBagOpen())
		or ns:IsEditModeActive() or WindowShown(ChatEdit_GetActiveWindow()) then
		return true
	end
	local dialog = Wanderlust.db.showBubbles and DialogModule()
	local ownsWindow = dialog and dialog.IsBubbleActive and dialog.IsBubbleActive() and dialog.OwnsWindow or nil
	if P.lastOpenWindow then
		if WindowShown(P.lastOpenWindow) and not (ownsWindow and ownsWindow(P.lastOpenWindow)) then
			return true
		end
		P.lastOpenWindow = nil
	end
	for _, name in ipairs(WINDOW_NAMES) do
		local frame = _G[name]
		if WindowShown(frame) and not (ownsWindow and ownsWindow(frame)) then
			P.lastOpenWindow = frame
			return true
		end
	end
	-- Include panels loaded later and addon windows registered for Escape.
	for name in pairs(UIPanelWindows) do
		if not WINDOW_NAME_SET[name] then
			local frame = _G[name]
			if WindowShown(frame) and not (ownsWindow and ownsWindow(frame)) then
				P.lastOpenWindow = frame
				return true
			end
		end
	end
	for _, name in ipairs(UISpecialFrames) do
		if not WINDOW_NAME_SET[name] and name ~= "ForeverPlusWanderlustEsc" then
			local frame = _G[name]
			if WindowShown(frame) and not (ownsWindow and ownsWindow(frame)) then
				P.lastOpenWindow = frame
				return true
			end
		end
	end
	return false
end

local function HardBlocked()
	if Wanderlust.db.showOnTarget then
		local target = UnitExists("target")
		if ns.Secret(target) or target then return true end
		local focus = UnitExists("focus")
		if ns.Secret(focus) or focus then return true end
	end
	return InteractionOpen()
end

P.SoftBlocked = function()
	return (Wanderlust.db.showBags and AnyBagOpen()) or DialogActive()
end

local function ActivityBlocked()
	return HardBlocked() or P.SoftBlocked()
end

local function EnsureEscGuard()
	if P.escGuard then return P.escGuard end
	P.escGuard = CreateFrame("Frame", "ForeverPlusWanderlustEsc", UIParent)
	if P.escGuard.SetSize then P.escGuard:SetSize(1, 1) end
	if P.escGuard.EnableMouse then P.escGuard:EnableMouse(false) end
	if P.escGuard.Hide then P.escGuard:Hide() end
	if P.escGuard.SetScript then
		P.escGuard:SetScript("OnHide", ns.Measured("Wanderlust: escape restore", function()
			if P.escHidingInternal or not P.softHidden then return end
			P.escRestoredAt = ns.Number(GetTime(), 0)
			P.RestoreUI()
			P.StartTimer()
		end))
	end
	if UISpecialFrames and not tContains(UISpecialFrames, "ForeverPlusWanderlustEsc") then
		tinsert(UISpecialFrames, "ForeverPlusWanderlustEsc")
	end
	return P.escGuard
end

P.SyncEscGuard = function(bagsOpen)
	local softBlocked
	if bagsOpen ~= nil then
		softBlocked = bagsOpen or DialogActive()
	else
		softBlocked = P.SoftBlocked()
	end
	local want = P.softHidden ~= nil and P.hidUI and Wanderlust.db.enabled
		and not P.fishingHidden and not softBlocked and not InCombatLockdown()
	if not want and not P.escGuard then return end
	local guard = EnsureEscGuard()
	if not guard or not guard.IsShown or not guard.SetShown then return end
	if guard:IsShown() ~= want then
		P.escHidingInternal = true
		guard:SetShown(want)
		P.escHidingInternal = nil
	end
end

local function CancelTimer()
	if P.timer then
		P.timer:Cancel()
		P.timer = nil
	end
end

local function ClearTeleport()
	if P.teleport then
		P.teleport.timer:Cancel()
		P.teleport = nil
	end
end

P.RestoreUI = function()
	ClearTeleport()
	EndPeek(false)
	if not P.fishingHidden then
		ExitSoftHide()
	end
	if P.hidUI then
		P.hidUI = nil
		if not UIParent:IsShown() then
			-- Use the same native API as the game's Toggle UI binding, including in combat.
			P.restoring = true
			SetInterfaceVisibility(true)
			P.restoring = nil
		end
		-- Keep a focused chat input visible when it returns to UIParent.
		P.UpdateHiddenUI()
	end
end

local MeasuredHiddenSync = ns.Measured("Wanderlust: hide interface (sync)", function()
	P.UpdateHiddenUI(true)
end)

local function HideUI()
	-- No open target or window is hidden, so its OnHide cannot play a close sound.
	P.hidUI = true
	SavePeekArea()
	if Wanderlust.db.softHide or P.fishingHidden then
		EnterSoftHide()
		MeasuredHiddenSync()
		return
	end
	UpdateHiddenChat()
	-- If the cursor is already over a peekable area (e.g. Minimap/BagsBar), enter the
	-- see-through preview directly instead of hiding and immediately re-showing UIParent.
	local desired = DesiredPeekFrames()
	if next(desired) then
		EnterPeek(desired, false)
	else
		SetInterfaceVisibility(false)
	end
	P.UpdateHiddenUI()
end

-- For the Wanderlust*.lua files loaded after this one.
P.ActivityBlocked = ActivityBlocked
P.CancelTimer = CancelTimer
P.ClearTeleport = ClearTeleport
P.EnterSoftHide = EnterSoftHide
P.ExitSoftHide = ExitSoftHide
P.FadeFishingExtras = FadeFishingExtras
P.HardBlocked = HardBlocked
P.HideUI = HideUI
P.RestoreFishingExtras = RestoreFishingExtras
P.SyncSoftChat = SyncSoftChat
P.SyncSoftPeek = SyncSoftPeek
