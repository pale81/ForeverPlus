-- Wanderlust tests, second half: the cases (see wanderlust.lua).
(function()
	globals.BankFrame = bank
	Enable(true)
	Advance(60)
	assert(not ui.shown, "the interface is hidden before talking to the banker")
	assert(OpenBank(), "the interface is back before the bank window is shown, so its OnShow stays untainted")
	Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 8)
	assert(ui.shown and Pending() == 0, "the open bank holds the interface")
	bank.shown = false
	Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 8)
	assert(Pending() == 1, "closing the bank starts a new minute")
	Enable(false)
	SetVisibility(false)
	assert(not OpenBank(), "with Wanderlust off, the bank leaves the player's own hide alone")
	bank.shown = false
	SetVisibility(true)
	globals.BankFrame = nil
end)()
;(function()
	-- Moving from the minimap onto the wider MinimapCluster rim (clock/buttons) keeps the peek active
	-- without hiding and re-showing UIParent.
	function cluster:GetRect() return 980, 580, 140, 140 end
	function cluster:GetEffectiveScale() return 0.8 end
	Enable(true)
	Advance(60)
	local before = visibilityCalls
	Over(true)
	assert(Peeking() and visibilityCalls == before + 1, "entering the minimap opens the preview once")
	cursorX, cursorY = 790, 520 -- inside MinimapCluster (784..896), outside Minimap (800..880)
	local shownBefore = peekDriver.shownCalls
	local originalIsForbidden = gameTooltip.IsForbidden
	local peekFrameChecks = 0
	gameTooltip.IsForbidden = function(self)
		peekFrameChecks = peekFrameChecks + 1
		return originalIsForbidden(self)
	end
	Tick()
	gameTooltip.IsForbidden = originalIsForbidden
	assert(Peeking() and visibilityCalls == before + 1, "hovering the minimap rim keeps the preview without thrashing")
	assert(peekFrameChecks == 1, "an active mouseover tick evaluates the preview frames exactly once")
	assert(peekDriver.shownCalls == shownBefore, "steady mouseover ticks do not reset the frame driver")
	cursorX, cursorY = 700, 520 -- outside both
	Advance(0.3)
	Tick()
	assert(not Peeking() and not ui.shown and visibilityCalls == before + 2, "leaving the full cluster hides again")
	Enable(false)

	-- If the cursor is already over the minimap when the 60 s timer expires, enter peek directly
	-- without a SetUIVisibility(false) -> SetUIVisibility(true) round-trip.
	Enable(true)
	cursorX, cursorY = 840, 520 -- inside Minimap
	local beforeDirect = visibilityCalls
	Advance(60)
	assert(Peeking() and visibilityCalls == beforeDirect,
		"hiding while cursor is over the minimap enters see-through peek without toggling SetUIVisibility")
	cursorX, cursorY = 700, 520
	Advance(0.3)
	Tick()
	assert(not Peeking() and not ui.shown and visibilityCalls == beforeDirect + 1,
		"leaving the minimap after a direct peek hides the interface once")
	Enable(false)
	cluster.GetRect, cluster.GetEffectiveScale = nil, nil
end)()
;(function()
	-- Bags and bag bar during Wanderlust (default on): mouseover bag bar, bag key peek, open bags alone.
	Enable(true)
	Advance(60)
	assert(not ui.shown and peekDriver.shown, "hidden Wanderlust watches the bag bar area")
	cursorX, cursorY = 850, 95 -- inside BagsBar (800..920, 80..112)
	Tick()
	assert(PeekingFrame(bagsBar) and PeekingFrame(gameTooltip) and not cluster.ignore,
		"hovering the bag bar shows only the bag bar and tooltip")
	cursorX, cursorY = 500, 500
	Tick()
	assert(not ui.shown and not bagsBar.ignore and not gameTooltip.ignore,
		"leaving the bag bar hides the interface again and restores parent-alpha flags")

	-- Pressing the bag key while UIParent is hidden reveals the bag bar without calling Blizzard's toggle from addon code.
	local callsBefore = bagToggleCalls
	globals.ToggleAllBags()
	assert(bagToggleCalls == callsBefore + 1 and not bagsOpen and PeekingFrame(bagsBar),
		"first bag key press opens a see-through bag-bar preview without re-invoking Blizzard's toggle")
	Advance(4)
	Tick()
	assert(not ui.shown and not bagsBar.ignore, "an unused bag-key preview expires back to hidden")

	globals.ToggleAllBags()
	assert(PeekingFrame(bagsBar), "bag key again prepares the untainted Blizzard toggle")
	globals.ToggleAllBags()
	assert(bagsOpen and PeekingFrame(combinedBags) and PeekingFrame(bagContainer) and PeekingFrame(bagFrame2)
		and PeekingFrame(bagsBar) and PeekingFrame(gameTooltip) and PeekingFrame(shopping1)
		and PeekingFrame(shopping2) and PeekingFrame(stackSplit) and not cluster.ignore,
		"second press opens the bags alone with tooltips and stack split while the rest stays hidden")
	Advance(120)
	assert(PeekingFrame(bagContainer), "open bags remain visible without restoring the rest of the interface")

	-- Casting a hearthstone from the bag stays in Wanderlust; a regular spell restores the full interface.
	castDurationMS = 10000
	Fire("UNIT_SPELLCAST_START", "player", "bag-hearth", 8690)
	assert(PeekingFrame(bagContainer), "casting a teleport from an open Wanderlust bag keeps the rest hidden")
	Fire("UNIT_SPELLCAST_INTERRUPTED", "player", "bag-hearth", 8690)
	assert(ui.shown and ui.alpha == 0.9 and not bagContainer.ignore and Pending() == 0,
		"interrupting the teleport restores the interface and pauses the minute while bags stay open")
	bagsOpen = false
	Fire("BAG_CLOSED", 0)
	Advance(60)
	assert(not ui.shown, "hiding resumes one minute after closing the bag")

	-- Opening via mouseover + click, then closing returns silently to hidden.
	cursorX, cursorY = 850, 95
	Tick()
	globals.ToggleBackpack()
	assert(bagsOpen and PeekingFrame(bagContainer), "clicking/toggling during bag-bar hover opens the bags alone")
	cursorX, cursorY = 500, 500
	Tick()
	assert(PeekingFrame(bagContainer), "moving the cursor off the bag bar keeps open bags visible")
	globals.ToggleBackpack()
	Tick()
	assert(not bagsOpen and not ui.shown and not bagContainer.ignore and not bagsBar.ignore,
		"closing the last bag returns directly to hidden Wanderlust")

	-- Combat during open Wanderlust bags restores the full interface and defers flag cleanup until combat ends.
	globals.ToggleAllBags()
	globals.ToggleAllBags()
	assert(bagsOpen and PeekingFrame(bagContainer))
	combat = true
	Fire("PLAYER_REGEN_DISABLED")
	assert(ui.shown and ui.alpha == 0.9 and not peekDriver.shown, "combat restores the full interface from open Wanderlust bags")
	combat = false
	Fire("PLAYER_REGEN_ENABLED")
	assert(not bagContainer.ignore and not bagsBar.ignore, "bag parent-alpha flags are restored after combat")
	bagsOpen, castDurationMS = false, nil
	Enable(false)
end)()
;(function()
	-- Dialog bubble during Wanderlust (default on): keeps NPC conversations alone, falls back to full UI when needed.
	local gossipFrame = Window("GossipFrame", "panel")
	local merchantFrame = Window("MerchantFrame", "panel")
	local trainerFrame = Window("ClassTrainerFrame", "panel")
	dialogState.enabled, dialogState.merchant, dialogState.trainer = true, true, true

	Enable(true)
	Advance(60)
	assert(not ui.shown, "hidden before talking to an NPC")
	gossipFrame.shown = true
	dialogState.active, dialogState.owned[gossipFrame] = true, true
	Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 3)
	Fire("GOSSIP_SHOW")
	module.OnDialogChanged()
	assert(PeekingFrame(dialogBubble) and PeekingFrame(gameTooltip) and PeekingFrame(shopping1)
		and not cluster.ignore and not bagsBar.ignore,
		"a conversation handled by the dialog bubble appears alone without revealing the rest of the UI")

	-- Opening bags alongside a merchant bubble shows both without revealing the rest of the interface.
	gossipFrame.shown, dialogState.owned[gossipFrame] = false, nil
	merchantFrame.shown, dialogState.owned[merchantFrame] = true, true
	Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 5)
	Fire("MERCHANT_SHOW")
	module.OnDialogChanged()
	globals.ToggleAllBags()
	assert(bagsOpen and PeekingFrame(dialogBubble) and PeekingFrame(bagContainer),
		"bags open on the first press while a dialog bubble peek is active and share the preview")
	globals.ToggleAllBags()
	assert(not bagsOpen and PeekingFrame(dialogBubble) and not bagContainer.ignore,
		"closing the bags leaves the dialog bubble alone")

	-- Falling back to Blizzard's original window immediately restores the whole interface.
	dialogState.active, dialogState.owned[merchantFrame] = false, nil
	module.OnDialogChanged()
	assert(ui.shown and ui.alpha == 0.9 and not dialogBubble.ignore and Pending() == 0,
		"falling back from the bubble to Blizzard's window immediately restores the whole interface")
	merchantFrame.shown = false
	Fire("MERCHANT_CLOSED")
	Advance(60)
	assert(not ui.shown, "hiding resumes one minute after closing the original window")

	-- Closing a bubble conversation returns directly to hidden Wanderlust.
	trainerFrame.shown, dialogState.active, dialogState.owned[trainerFrame] = true, true, true
	Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 7)
	Fire("TRAINER_SHOW")
	module.OnDialogChanged()
	assert(PeekingFrame(dialogBubble), "trainer bubble stays alone during Wanderlust")
	trainerFrame.shown, dialogState.active, dialogState.owned[trainerFrame] = false, false, nil
	Fire("TRAINER_CLOSED")
	module.OnDialogChanged()
	assert(not ui.shown and not dialogBubble.ignore, "closing the bubble returns directly to hidden Wanderlust")

	-- Starting a spell while a bubble is open restores the full interface.
	gossipFrame.shown, dialogState.active, dialogState.owned[gossipFrame] = true, true, true
	Fire("GOSSIP_SHOW")
	module.OnDialogChanged()
	assert(PeekingFrame(dialogBubble))
	Fire("UNIT_SPELLCAST_START", "player", "bubble-cast", 1001)
	assert(ui.shown and ui.alpha == 0.9 and Pending() == 0,
		"a cast restores the full interface and pauses the minute while the conversation remains open")
	gossipFrame.shown, dialogState.active, dialogState.owned[gossipFrame] = false, false, nil
	Fire("GOSSIP_CLOSED")
	module.OnDialogChanged()
	Advance(59)
	assert(ui.shown, "closing the bubble on a visible interface restarts a full minute")
	Advance(1)
	assert(not ui.shown, "the interface hides again one minute after the bubble closes")

	-- Disabling merchant in Dialog or disabling showBubbles restores the full interface immediately.
	dialogState.merchant = false
	merchantFrame.shown = true
	Fire("MERCHANT_SHOW")
	assert(ui.shown and ui.alpha == 0.9, "an unhandled merchant window restores the full interface immediately")
	merchantFrame.shown = false
	Fire("MERCHANT_CLOSED")
	Advance(60)
	module.db.showBubbles = false
	module:OnOptionChanged("showBubbles", false)
	gossipFrame.shown, dialogState.active, dialogState.owned[gossipFrame] = true, true, true
	Fire("GOSSIP_SHOW")
	assert(ui.shown and ui.alpha == 0.9, "disabling showBubbles restores the full interface for conversations")
	gossipFrame.shown, dialogState.active, dialogState.owned[gossipFrame] = false, false, nil
	Fire("GOSSIP_CLOSED")
	module.db.showBubbles = true
	dialogState.enabled, dialogState.merchant, dialogState.trainer = false, false, false
	Enable(false)
end)()
;(function()
	-- Soft-hide mode (default): fades visible HUD children via SetAlpha(0) with zero SetUIVisibility calls.
	local actionBar = PeekableFrame()
	actionBar.shown, actionBar.alpha = true, 0.85
	local independentRegion = PeekableFrame()
	independentRegion.ignore, independentRegion.alpha = true, 0.75
	actionBar.GetRegions = function() return independentRegion end
	local hiddenPanel = PeekableFrame()
	hiddenPanel.shown, hiddenPanel.alpha = false, 1
	local minimapOverlay = PeekableFrame()
	minimapOverlay.shown, minimapOverlay.ignore, minimapOverlay.alpha = true, true, 0.9
	cluster.children = { minimapOverlay }
	cluster.shown, cluster.alpha = true, 1
	bagsBar.shown, bagsBar.alpha = true, 0 -- managed by QoL mouseover (idle at 0, visible at 1)
	qolShownAlphas[bagsBar] = 1
	local targetFrame = PeekableFrame()
	targetFrame.shown, targetFrame.alpha = false, 1
	local secretAuraChild = PeekableFrame()
	secretAuraChild.IsIgnoringParentAlpha = function() return secret end
	targetFrame.children = { secretAuraChild }
	local playerContainer = PeekableFrame()
	playerContainer.shown, playerContainer.alpha = true, 1
	local playerFrame = PeekableFrame()
	playerFrame.shown, playerFrame.alpha, playerFrame.PlayerFrameContainer = true, 1, playerContainer
	local portraitHidden = false
	ns.PortraitModes = { SetWanderlustHidden = function(hidden) portraitHidden = hidden end }
	globals.TargetFrame = targetFrame
	globals.PlayerFrame = playerFrame
	env.PlayerFrame = playerFrame
	ui.children = { actionBar, hiddenPanel, cluster, bagsBar, playerFrame, chatFrame, chatDock, gameTooltip }

	module.db.softHide = true
	Over(false)
	local visBefore = visibilityCalls
	Enable(true)
	Advance(60)
	assert(ui.shown and ui.alpha == 0.9 and visibilityCalls == visBefore,
		"soft hide keeps UIParent shown and never calls SetUIVisibility or UIParent:SetAlpha")
	assert(qolSuppressed and portraitHidden and module.IsSoftHidden(),
		"soft hide pauses QoL mouseover, hides portrait mode emblem and reports IsSoftHidden()")
	assert(actionBar.alpha == 0 and independentRegion.alpha == 0 and playerFrame.alpha == 0
		and playerContainer.alpha == 0 and targetFrame.alpha == 0 and hiddenPanel.alpha == 1,
		"visible HUD, independent regions, player portrait container and transient target frames fade to 0 while hidden panels stay untouched")
	assert(cluster.alpha == 0 and minimapOverlay.alpha == 0 and bagsBar.alpha == 0 and not minimap.shown,
		"minimap widget (and its blips), overlays and bags bar start hidden")
	assert(chatFrame.alpha == 1 and chatFrame.parent == ui and gameTooltip.alpha == 1,
		"chat stays in UIParent at full alpha and tooltips stay visible")

	-- Minimap mouseover reveals minimap + independent overlay without touching SetUIVisibility.
	Over(true)
	assert(cluster.alpha == 1 and minimapOverlay.alpha == 0.9 and minimap.shown
		and actionBar.alpha == 0 and visibilityCalls == visBefore,
		"minimap mouseover in soft-hide mode restores minimap widget and overlays with 0 SetUIVisibility calls")
	Over(false)
	Advance(0.3)
	Tick()
	assert(cluster.alpha == 0 and minimapOverlay.alpha == 0 and not minimap.shown,
		"leaving minimap hides the minimap widget and its blips again after rim grace")

	-- One Escape keypress restores the interface in soft-hide mode without opening GameMenuFrame.
	local function CloseSpecialWindowsSim()
		local closed = false
		for _, name in ipairs(specialFrames) do
			local frame = globals[name]
			if frame and frame:IsShown() then
				frame:Hide()
				closed = true
			end
		end
		return closed
	end
	assert(globals.ForeverPlusWanderlustEsc and globals.ForeverPlusWanderlustEsc:IsShown(),
		"soft hide arms the Escape guard when no bag or bubble is open")
	assert(CloseSpecialWindowsSim(), "Escape is handled by the Wanderlust guard instead of opening GameMenuFrame")
	assert(ui.shown and actionBar.alpha == 0.85 and minimap.shown and not module.IsSoftHidden() and Pending() == 1,
		"one Escape restores the full interface and minimap immediately and restarts the minute")
	assert(not CloseSpecialWindowsSim(), "a second Escape is free to open Blizzard's GameMenuFrame")

	-- One Alt+Z (TOGGLEUI) keypress while softly hidden also restores the interface in one step.
	Advance(60)
	assert(module.IsSoftHidden() and not minimap.shown, "re-enters soft hide after a quiet minute")
	local function PressToggleUI()
		if ui.shown then
			CloseSpecialWindowsSim()
			SetVisibility(false)
		else
			SetVisibility(true)
		end
	end
	PressToggleUI()
	assert(ui.shown and actionBar.alpha == 0.85 and minimap.shown and not qolSuppressed and not module.IsSoftHidden()
		and Pending() == 1,
		"one Alt+Z restores the softly hidden interface in a single step")
	Advance(0.1)
	PressToggleUI()
	assert(not ui.shown, "a subsequent Alt+Z on the visible interface hides it manually for the player")
	SetVisibility(true)
	visBefore = visibilityCalls
	Advance(60)
	assert(module.IsSoftHidden() and not minimap.shown and visibilityCalls == visBefore)

	-- While bags are open in soft-hide mode, Escape closes the bags rather than restoring the whole HUD.
	bagsOpen = true
	Fire("BAG_OPEN", 0)
	assert(not globals.ForeverPlusWanderlustEsc:IsShown(), "open bags disarm the Escape guard so Escape closes the bag first")
	bagsOpen = false
	Fire("BAG_CLOSED", 0)
	Tick()
	assert(globals.ForeverPlusWanderlustEsc:IsShown(), "closing the bag re-arms the Escape guard")

	-- BagsBar hover uses QoL.ShownAlpha (1) even though BagsBar was idle at alpha 0 before hiding.
	cursorX, cursorY = 850, 95
	Tick()
	assert(bagsBar.alpha == 1 and actionBar.alpha == 0 and not minimap.shown,
		"hovering BagsBar in soft-hide mode uses QoL shownAlpha without showing minimap blips")
	cursorX, cursorY = 500, 500
	Tick()
	assert(bagsBar.alpha == 0, "leaving BagsBar fades it back to 0")

	-- Toggling showChat off/on updates chat alpha live while softly hidden.
	module.db.showChat = false
	module:OnOptionChanged("showChat", false)
	assert(chatFrame.alpha == 0 and chatDock.alpha == 0, "disabling showChat fades chat frames in soft-hide mode")
	module.db.showChat = true
	module:OnOptionChanged("showChat", true)
	assert(chatFrame.alpha == 1 and chatDock.alpha == 1, "reenabling showChat restores chat alpha in soft-hide mode")

	-- Combat restores all faded frames to their exact pre-hide alpha (0 for idle QoL BagsBar, no flash!) and resumes QoL.
	combat = true
	Fire("PLAYER_REGEN_DISABLED")
	assert(actionBar.alpha == 0.85 and independentRegion.alpha == 0.75 and playerFrame.alpha == 1
		and playerContainer.alpha == 1 and cluster.alpha == 1 and minimapOverlay.alpha == 0.9 and minimap.shown
		and targetFrame.alpha == 1 and bagsBar.alpha == 0 and not qolSuppressed and not portraitHidden
		and not module.IsSoftHidden() and visibilityCalls == visBefore,
		"combat restores exact original alphas, minimap and portrait emblem without flashing idle QoL frames or calling SetUIVisibility")
	combat = false
	Fire("PLAYER_REGEN_ENABLED")

	-- Switching softHide off while already hidden cleanly transitions to classic SetUIVisibility(false).
	Advance(60)
	assert(actionBar.alpha == 0 and ui.shown and not minimap.shown, "hides softly again after combat")
	module.db.softHide = false
	module:OnOptionChanged("softHide", false)
	assert(not ui.shown and actionBar.alpha == 0.85 and minimap.shown and not qolSuppressed,
		"turning softHide off while hidden restores frame alphas and minimap and enters classic Alt+Z mode")
	-- Classic peek for bags also hides the minimap widget so blips never float over the hidden HUD.
	cursorX, cursorY = 850, 95
	Tick()
	assert(PeekingFrame(bagsBar) and not minimap.shown, "classic non-minimap peek hides the minimap widget so blips stay hidden")
	cursorX, cursorY = 500, 500
	Tick()
	assert(not ui.shown and minimap.shown, "ending classic peek restores the minimap widget before next reveal")
	module.db.softHide = true
	module:OnOptionChanged("softHide", true)
	assert(ui.shown and actionBar.alpha == 0 and not minimap.shown and qolSuppressed,
		"turning softHide back on while hidden restores UIParent and enters soft-hide mode")

	Enable(false)
	assert(minimap.shown, "disabling restores the minimap widget")
	ui.children, cluster.children, globals.TargetFrame, globals.PlayerFrame, env.PlayerFrame = {}, {}, nil, nil, nil
	ns.PortraitModes, qolShownAlphas[bagsBar] = nil, nil
end)()
;(function()
	-- Soft-hide performance guards: bounded tree traversal, no SetAlpha(0) on already-transparent frames,
	-- and throttled hard-blocker checks on steady 100 ms soft-hide mouseover ticks.
	local deepButtonRegionScans = 0
	local actionButton = PeekableFrame()
	actionButton.shown, actionButton.alpha = true, 1
	actionButton.GetRegions = function()
		deepButtonRegionScans = deepButtonRegionScans + 1
	end
	local actionBar = PeekableFrame()
	actionBar.shown, actionBar.alpha = true, 1
	actionBar.children = { actionButton }

	local zeroAlphaBar = PeekableFrame()
	zeroAlphaBar.shown, zeroAlphaBar.alpha = true, 0
	local zeroAlphaWrites = 0
	zeroAlphaBar.SetAlpha = function(self, a)
		zeroAlphaWrites = zeroAlphaWrites + 1
		self.alpha = a
	end

	local deepPinScans = 0
	local deepPinLeaf = PeekableFrame()
	deepPinLeaf.GetRegions = function() deepPinScans = deepPinScans + 1 end
	local deepPinMid = PeekableFrame()
	deepPinMid.children = { deepPinLeaf }
	local deepPinRoot = PeekableFrame()
	deepPinRoot.children = { deepPinMid }
	local minimapOverlay = PeekableFrame()
	minimapOverlay.shown, minimapOverlay.ignore, minimapOverlay.alpha = true, true, 1
	cluster.children = { minimapOverlay, deepPinRoot }
	cluster.shown, cluster.alpha = true, 1
	ui.children = { actionBar, zeroAlphaBar, cluster, bagsBar, chatFrame, chatDock }

	module.db.softHide = true
	Over(false)
	Enable(true)
	Advance(60)
	assert(module.IsSoftHidden(), "soft hide active")
	assert(deepButtonRegionScans == 0, "soft hide does not crawl regions of nested HUD child buttons")
	assert(deepPinScans == 0, "soft hide bounds MinimapCluster overlay traversal instead of crawling deep pin subtrees")
	assert(zeroAlphaWrites == 0, "soft hide skips redundant SetAlpha(0) on already-transparent frames")

	-- Steady 100 ms soft-hide ticks throttle full UIPanelWindows scans to 300 ms, yet still restore promptly.
	local panelReads = 0
	local probePanel = { shown = false }
	function probePanel:IsShown()
		panelReads = panelReads + 1
		return self.shown
	end
	globals.TestSoftProbePanel = probePanel
	panelWindows.TestSoftProbePanel = {}
	Tick() -- 0.1 s: throttled
	Tick() -- 0.2 s: throttled
	assert(panelReads == 0, "steady 100 ms soft-hide ticks skip full UIPanelWindows scan before 300 ms")
	probePanel.shown = true
	Tick() -- 0.3 s: triggers hard-blocker check and restores full UI
	assert(panelReads >= 1 and not module.IsSoftHidden(), "opening a panel restores soft-hidden UI on the 300 ms check")

	probePanel.shown = false
	panelWindows.TestSoftProbePanel, globals.TestSoftProbePanel = nil, nil
	Enable(false)
	ui.children, cluster.children = {}, {}
end)()
;(function()
	-- Fishing soft-hide lease: zero SetUIVisibility stalls, Escape stays free to cancel fishing,
	-- and exact alpha restoration across Wanderlust + Fishing overlap in either order.
	local actionBar = PeekableFrame()
	actionBar.shown, actionBar.alpha = true, 0.85
	cluster.shown, cluster.alpha = true, 1
	bagsBar.shown, bagsBar.alpha = true, 0.6
	chatFrame.shown, chatFrame.alpha = true, 0.9
	chatDock.shown, chatDock.alpha = true, 1
	ui.children = { actionBar, cluster, bagsBar, chatFrame, chatDock, gameTooltip }

	-- 1) Fishing alone while Wanderlust is disabled.
	Enable(false)
	Over(false)
	local visBefore = visibilityCalls
	assert(module.SetFishingHidden(true), "fishing lease activates soft-hide even while Wanderlust is disabled")
	assert(ui.shown and visibilityCalls == visBefore and module.IsSoftHidden() and module.IsChatSoftHidden(),
		"fishing soft-hide keeps UIParent shown with 0 SetUIVisibility calls and marks chat soft-hidden")
	assert(actionBar.alpha == 0 and cluster.alpha == 0 and bagsBar.alpha == 0 and chatFrame.alpha == 0
		and chatDock.alpha == 0 and not minimap.shown and gameTooltip.alpha == 1,
		"fishing soft-hide fades HUD, minimap, bags bar and chat while keeping tooltips readable")
	assert(not (globals.ForeverPlusWanderlustEsc and globals.ForeverPlusWanderlustEsc:IsShown()),
		"fishing soft-hide does not arm the Escape guard so Escape cancels fishing directly")
	assert(not (peekDriver and peekDriver.shown),
		"fishing soft-hide does not run the 100 ms Wanderlust peek driver")
	assert(module.SetFishingHidden(false), "ending fishing lease returns true")
	assert(not module.IsSoftHidden() and not module.IsChatSoftHidden() and visibilityCalls == visBefore
		and actionBar.alpha == 0.85 and cluster.alpha == 1 and bagsBar.alpha == 0.6
		and chatFrame.alpha == 0.9 and chatDock.alpha == 1 and minimap.shown,
		"ending fishing soft-hide restores exact original alphas and minimap with 0 SetUIVisibility calls")

	-- 1b) Manual Alt+Z while fishing soft-hide is active restores the interface in one step.
	assert(module.SetFishingHidden(true) and module.IsSoftHidden(), "re-enter fishing soft-hide")
	SetVisibility(false)
	assert(ui.shown and not module.IsSoftHidden() and actionBar.alpha == 0.85 and minimap.shown,
		"one Alt+Z restores fishing soft-hide cleanly even while Wanderlust is disabled")
	assert(not module.SetFishingHidden(false), "stale fishing end after Alt+Z is a clean no-op")

	-- 2) Wanderlust already soft-hidden (with chat shown and minimap hovered), then Fishing starts and stops.
	module.db.softHide = true
	module.db.showChat = true
	Over(true)
	Enable(true)
	Advance(60)
	assert(module.IsSoftHidden() and not module.IsChatSoftHidden() and cluster.alpha == 1
		and minimap.shown and chatFrame.alpha == 0.9 and globals.ForeverPlusWanderlustEsc:IsShown(),
		"Wanderlust soft-hide keeps chat visible, peeks minimap and arms Escape guard")
	visBefore = visibilityCalls
	assert(module.SetFishingHidden(true), "fishing layers over active Wanderlust soft-hide")
	assert(visibilityCalls == visBefore and module.IsChatSoftHidden()
		and chatFrame.alpha == 0 and chatDock.alpha == 0 and cluster.alpha == 0 and not minimap.shown
		and not globals.ForeverPlusWanderlustEsc:IsShown() and not peekDriver.shown,
		"fishing over Wanderlust hides chat and hovered minimap, disarms Escape and pauses peek driver")
	assert(module.SetFishingHidden(false), "fishing ends cleanly while Wanderlust remains active")
	assert(visibilityCalls == visBefore and module.IsSoftHidden() and not module.IsChatSoftHidden()
		and chatFrame.alpha == 0.9 and chatDock.alpha == 1 and cluster.alpha == 1 and minimap.shown
		and actionBar.alpha == 0 and globals.ForeverPlusWanderlustEsc:IsShown() and peekDriver.shown,
		"after fishing ends, Wanderlust keeps original HUD hidden and restores chat, minimap peek and Escape guard")
	Enable(false)
	assert(not module.IsSoftHidden() and actionBar.alpha == 0.85 and bagsBar.alpha == 0.6
		and chatFrame.alpha == 0.9 and minimap.shown and visibilityCalls == visBefore,
		"disabling Wanderlust after layered fishing restores exact original alphas")

	-- 3) Fishing starts first, Wanderlust 60 s timer expires during fishing, then Fishing stops.
	Over(false)
	Enable(true)
	visBefore = visibilityCalls
	assert(module.SetFishingHidden(true), "fishing enters soft-hide before Wanderlust timer expires")
	Advance(60)
	assert(module.IsSoftHidden() and module.IsChatSoftHidden() and chatFrame.alpha == 0
		and not globals.ForeverPlusWanderlustEsc:IsShown(),
		"Wanderlust timer during fishing preserves fishing hide state without clobbering alphas")
	assert(module.SetFishingHidden(false), "fishing hands soft-hide over to Wanderlust")
	assert(visibilityCalls == visBefore and module.IsSoftHidden() and not module.IsChatSoftHidden()
		and actionBar.alpha == 0 and chatFrame.alpha == 0.9 and chatDock.alpha == 1
		and globals.ForeverPlusWanderlustEsc:IsShown(),
		"Wanderlust seamlessly takes over soft-hide after fishing ends, restoring chat and Escape guard")
	Enable(false)
	assert(actionBar.alpha == 0.85 and chatFrame.alpha == 0.9 and minimap.shown,
		"exact original alphas survive fishing-first -> Wanderlust handoff")

	-- 4) Classic Wanderlust mode (softHide = false): already hidden UIParent is not claimed by fishing;
	--    when visible, fishing softly hides and transitions to classic mode if Wanderlust timer fired.
	module.db.softHide = false
	Enable(true)
	Advance(60)
	assert(not ui.shown, "classic Wanderlust hides UIParent")
	assert(not module.SetFishingHidden(true) and not module.IsSoftHidden() and not ui.shown,
		"fishing does not claim soft-hide when UIParent is already hidden")
	Enable(false)
	assert(ui.shown)
	Enable(true)
	visBefore = visibilityCalls
	assert(module.SetFishingHidden(true) and ui.shown and visibilityCalls == visBefore and actionBar.alpha == 0,
		"fishing still uses soft-hide without SetUIVisibility when UI is visible")
	Advance(60)
	assert(ui.shown and visibilityCalls == visBefore and module.IsSoftHidden(),
		"classic Wanderlust defers SetUIVisibility while fishing soft-hide is active")
	assert(module.SetFishingHidden(false) and not ui.shown and not module.IsSoftHidden()
		and actionBar.alpha == 0.85 and minimap.shown,
		"ending fishing restores alphas and transitions cleanly to classic Wanderlust")
	Enable(false)
	module.db.softHide = true
	ui.children, cluster.children = {}, {}
end)()
print("Wanderlust timing, teleports, chat, bags, dialog bubbles, mouseover, abilities, targets, windows and lifecycle OK")
