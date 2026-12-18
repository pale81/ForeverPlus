-- Regression tests for performance hot paths:
--   1. Player-scoped UNIT_AURA (no global city/raid bursts for WorldReactions & ConsumeMacros)
--   2. RoleplayNames dirty-checked repaint, text-plate skip, and HideGuildLine fast path
--   3. WorldReactionsClimate stops OnUpdate at steady full frost and wakes on combat/thaw
--   4. Quests item button pauses its ticker when no quest has a special item
--   5. Tooltip hover skips redundant ClearAllPoints/SetPoint on stationary cursor
--   6. Idle OnUpdate guards skip ns.Measured overhead when idle
(function()
	local upv = upvalue

	-- 1. Global UNIT_AURA stays unregistered; player-scoped listeners hold WorldReactions & ConsumeMacros.
	do
		local wr = ns:GetModule("WorldReactions")
		local cm = ns:GetModule("ConsumeMacros")
		local savedWr, savedCm = wr.db.enabled, cm.db.enabled
		local savedCampfire = wr.db.campfireGlow
		wr.db.enabled, wr.db.campfireGlow = true, true
		wr:Apply()
		cm.db.enabled = true
		cm:OnOptionChanged("enabled")
		local globalListeners = upv(ns.RegisterEvent, "listeners")
		local playerListeners = upv(ns.RegisterPlayerEvent, "playerListeners")
		assert(not globalListeners.UNIT_AURA, "no module registers global UNIT_AURA on eventFrame")
		assert(playerListeners.UNIT_AURA and playerListeners.UNIT_AURA[wr], "WorldReactions uses player-scoped UNIT_AURA")
		assert(playerListeners.UNIT_AURA and playerListeners.UNIT_AURA[cm], "ConsumeMacros uses player-scoped UNIT_AURA")
		wr.db.enabled, wr.db.campfireGlow = savedWr, savedCampfire
		wr:Apply()
		cm.db.enabled = savedCm
		cm:OnOptionChanged("enabled")
	end

	-- 2. RoleplayNames: dirty-checked Repaint, QoL text-plate skip, and HideGuildLine short-circuit.
	do
		local roleplay = ns:GetModule("Roleplay")
		local names = roleplay.Names
		local savedEnabled, savedUnknown = roleplay.db.enabled, roleplay.db.unknownNames
		local savedCdb = roleplay.cdb
		roleplay.cdb = ns.CopyDefaults(roleplay.charDefaults, {})
		local onCompact = upv(names.Apply, "OnCompactName")
		local hideGuild = upv(names.Apply, "HideGuildLine")
		local repaint = onCompact and upv(onCompact, "Repaint")
		assert(repaint and onCompact and hideGuild, "RoleplayNames internal helpers reachable")

		local clearCount, fontCount, heightCount, textCount, bnetCalls = 0, 0, 0, 0, 0
		local plate = NewFrame("Frame")
		plate.unit = "nameplate1"
		local native = NewFrame("FontString")
		native.GetParent = function() return plate end
		native.GetNumPoints = function() return 1 end
		native.GetPoint = function() return "BOTTOM" end
		native.GetFontObject = function() return GameFontNormal end
		native.GetLineHeight = function() return 12 end
		native.GetJustifyH = function() return "CENTER" end
		native.GetJustifyV = function() return "MIDDLE" end
		native.GetTextColor = function(self) return 1, 1, 1, self:GetAlpha() end
		native.GetVertexColor = function(self) return 1, 1, 1, self:GetAlpha() end
		plate.name = native
		local overlayRef
		plate.CreateFontString = function()
			local fs = NewFrame("FontString")
			fs.ClearAllPoints = function() clearCount = clearCount + 1 end
			fs.SetFontObject = function() fontCount = fontCount + 1 end
			fs.SetTextHeight = function() heightCount = heightCount + 1 end
			fs.SetText = function(self, t) self.text = t; textCount = textCount + 1 end
			fs.SetVertexColor = function(self, _, _, _, a) self:SetAlpha(a or 1) end
			fs.SetTextColor = function(self, _, _, _, a) self:SetAlpha(a or 1) end
			overlayRef = fs
			return fs
		end

		local saved = {
			UnitGUID, UnitIsPlayer, UnitIsUnit, UnitInParty, UnitInRaid, UnitIsInMyGuild,
			UnitRace, UnitSex, C_FriendList, C_RecentAllies, C_BattleNet,
			ns.IsTextNameplateUnitFrame, GameTooltip,
		}
		local playerGuid = "Player-93-00001234"
		UnitGUID = function(u) return u == "player" and "Player-93-00000001" or playerGuid end
		UnitIsPlayer = function() return true end
		UnitIsUnit = function() return false end
		UnitInParty = function() return false end
		UnitInRaid = function() return nil end
		UnitIsInMyGuild = function() return false end
		UnitRace = function() return "Dwarf", "Dwarf", 3 end
		UnitSex = function() return 2 end
		C_FriendList = { IsFriend = function() return false end }
		C_RecentAllies = { IsRecentAllyByGUID = function() return false end }
		C_BattleNet = { GetAccountInfoByGUID = function() bnetCalls = bnetCalls + 1; return nil end }

		roleplay.db.enabled, roleplay.db.unknownNames = true, true
		names.Apply()
		ns.IsTextNameplateUnitFrame = nil

		-- First repaint applies font, height, anchor, and label once.
		onCompact(plate)
		assert(clearCount == 1 and fontCount == 1 and heightCount == 1 and textCount == 1,
			"first RoleplayNames repaint sets anchor, font, height and text once")
		-- Repeated CompactUnitFrame_UpdateName with identical state performs zero redundant layout/font calls.
		onCompact(plate)
		onCompact(plate)
		assert(clearCount == 1 and fontCount == 1 and heightCount == 1 and textCount == 1
			and overlayRef:GetAlpha() == 1,
			"unchanged RoleplayNames nameplate skips redundant ClearAllPoints/SetFontObject/SetTextHeight/SetText")

		-- When QoL hides the UnitFrame in plain-text mode, OnCompactName skips immediately (zero BattleNet lookups).
		local bnetBefore = bnetCalls
		ns.IsTextNameplateUnitFrame = function(f) return f == plate end
		onCompact(plate)
		assert(bnetCalls == bnetBefore, "RoleplayNames skips UnitFrames hidden by QoL plain-text mode")

		-- HideGuildLine short-circuits before GetProcessingTooltipInfo when NumLines ~= 1.
		local infoCalls = 0
		local fakeTip = NewFrame("GameTooltip")
		fakeTip.NumLines = function() return 4 end
		fakeTip.GetProcessingTooltipInfo = function() infoCalls = infoCalls + 1; return nil end
		GameTooltip = fakeTip
		assert(hideGuild(fakeTip, { leftText = "Regular item line" }) == nil)
		assert(infoCalls == 0, "HideGuildLine skips GetProcessingTooltipInfo when tooltip has >1 line")

		-- Cleanup & restore
		ns.IsTextNameplateUnitFrame = saved[12]
		GameTooltip = saved[13]
		roleplay.db.enabled, roleplay.db.unknownNames = false, false
		names.Apply()
		roleplay.db.enabled, roleplay.db.unknownNames = savedEnabled, savedUnknown
		roleplay.cdb = savedCdb
		names.Apply()
		UnitGUID, UnitIsPlayer, UnitIsUnit, UnitInParty, UnitInRaid, UnitIsInMyGuild =
			saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
		UnitRace, UnitSex, C_FriendList, C_RecentAllies, C_BattleNet =
			saved[7], saved[8], saved[9], saved[10], saved[11]
	end

	-- 3. WorldReactionsClimate stops OnUpdate at steady full frost while keeping overlay visible, and wakes on combat.
	do
		local wr = ns:GetModule("WorldReactions")
		local P = ns.WorldReactionsPrivate
		local saved = {
			C_Map.GetBestMapForUnit, IsIndoors, IsSwimming, IsSubmerged, UnitIsDeadOrGhost, UnitOnTaxi,
			wr.db.enabled, wr.db.coldFrost, wr.db.desertHeat, wr.db.campfireGlow,
			P.campfireDesired, P.hasCozyFireAura, P.inCombat,
		}
		C_Map.GetBestMapForUnit = function() return 1426 end
		IsIndoors = function() return false end
		IsSwimming = function() return false end
		IsSubmerged = function() return false end
		UnitIsDeadOrGhost = function() return false end
		UnitOnTaxi = function() return false end
		wr.db.enabled, wr.db.coldFrost, wr.db.desertHeat, wr.db.campfireGlow = true, true, false, false
		P.campfireDesired, P.hasCozyFireAura, P.inCombat = false, false, false
		P.StopClimate()
		P.RefreshClimate(2000, true)
		local ov = _G.ForeverPlusWorldReactions
		assert(ov and ov:GetScript("OnUpdate") ~= nil, "growing cold frost runs OnUpdate")
		-- Fast-forward to full frost and drive one overlay tick so AnimateOverlay sees steady state.
		P.AnimateClimate(650, 1280, 720, 1, 0.75)
		assert(P.coldAlpha == 1, "cold frost reached full steady state")
		local alphaCalls = 0
		local stem = P.coldFrostRegions[1].layers[3].texture
		local origSetAlpha = stem.SetAlpha
		stem.SetAlpha = function(self, a) alphaCalls = alphaCalls + 1; origSetAlpha(self, a) end
		assert(P.AnimateClimate(1.0, 1280, 720, 1, 0.75) == false, "steady full frost reports not animating")
		assert(alphaCalls == 0, "steady full frost performs zero redundant SetAlpha calls")
		local runUpdate = ov:GetScript("OnUpdate")
		if runUpdate then runUpdate(ov, 0.5) end
		assert(ov:GetScript("OnUpdate") == nil and ov:IsShown(),
			"steady full frost stops OnUpdate while keeping overlay visible")

		-- Entering combat restarts OnUpdate so combat dimming animates smoothly.
		local evFrame = upv(ns.RegisterEvent, "eventFrame")
		evFrame:GetScript("OnEvent")(evFrame, "PLAYER_REGEN_DISABLED")
		assert(ov:GetScript("OnUpdate") ~= nil, "entering combat restarts OnUpdate to dim steady frost")

		stem.SetAlpha = origSetAlpha
		P.StopClimate()
		C_Map.GetBestMapForUnit, IsIndoors, IsSwimming, IsSubmerged, UnitIsDeadOrGhost, UnitOnTaxi =
			saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
		wr.db.enabled, wr.db.coldFrost, wr.db.desertHeat, wr.db.campfireGlow = saved[7], saved[8], saved[9], saved[10]
		P.campfireDesired, P.hasCozyFireAura, P.inCombat = saved[11], saved[12], saved[13]
		wr:Apply()
	end

	-- 4. Quests item button skips quest-log scans & FrameActionButton on ticks when no quest has a special item.
	do
		local quests = ns:GetModule("Quests")
		local savedNum, savedSpecial, savedEdit, savedTicker, savedOpt =
			C_QuestLog.GetNumQuestLogEntries, GetQuestLogSpecialItemInfo, ns.IsEditModeActive,
			ns.NewTicker, quests.db.itemButton
		local savedFrameBtn = ns.FrameActionButton
		local frameBtnCalls, logScans, tickerFn = 0, 0, nil
		C_QuestLog.GetNumQuestLogEntries = function() logScans = logScans + 1; return 2 end
		GetQuestLogSpecialItemInfo = function() return nil end
		ns.IsEditModeActive = function() return false end
		ns.FrameActionButton = function(btn) frameBtnCalls = frameBtnCalls + 1; return savedFrameBtn(btn) end
		ns.NewTicker = function(_, _, fn)
			tickerFn = fn
			return { fn = fn, Cancel = function() end }
		end
		quests.db.itemButton = false
		quests:UpdateItemTicker()
		quests.db.itemButton = true
		quests:UpdateItemTicker()
		assert(tickerFn and logScans == 1 and frameBtnCalls == 0,
			"initial Quests item check scans once and skips FrameActionButton when hidden")
		tickerFn()
		tickerFn()
		assert(logScans == 1 and frameBtnCalls == 0,
			"subsequent itemTicker ticks skip quest-log scans while no quest has a special item")
		quests:RefreshItemWatch()
		tickerFn()
		assert(logScans == 2, "RefreshItemWatch re-enables quest-log scanning after QUEST_LOG_UPDATE")
		-- Leaving Edit Mode hides the button even when questItemsDirty is false and no quest item is active.
		local edit = true
		ns.IsEditModeActive = function() return edit end
		tickerFn()
		local btn = upv(tickerFn, "itemButton")
		assert(btn and btn:IsShown(), "quest item button shown in edit mode")
		edit = false
		tickerFn()
		assert(not btn:IsShown(), "quest item button hides after leaving edit mode with no quest items")
		local scansAfterHide = logScans
		tickerFn()
		assert(logScans == scansAfterHide, "quest item button skips quest-log scans again once hidden")
		C_QuestLog.GetNumQuestLogEntries, GetQuestLogSpecialItemInfo, ns.IsEditModeActive =
			savedNum, savedSpecial, savedEdit
		ns.NewTicker, ns.FrameActionButton, quests.db.itemButton = savedTicker, savedFrameBtn, savedOpt
		quests:UpdateItemTicker()
	end

	-- 5. Tooltip hover UpdateHover skips ClearAllPoints/SetPoint when cursor is stationary.
	do
		local tip = ns:GetModule("Tooltip")
		local P = ns.TooltipPrivate
		local updateHover = upv(P.ShowHoverName, "GetHover")
		updateHover = upv(updateHover, "UpdateHover")
		assert(updateHover, "Tooltip UpdateHover reachable")
		local savedCursor, savedUnitExists = GetCursorPosition, UnitExists
		local cx, cy = 400, 300
		GetCursorPosition = function() return cx, cy end
		UnitExists = function() return true end
		local clearCalls, pointCalls = 0, 0
		local frame = NewFrame("Frame")
		frame.ClearAllPoints = function() clearCalls = clearCalls + 1 end
		frame.SetPoint = function() pointCalls = pointCalls + 1 end
		updateHover(frame, 0.016)
		assert(clearCalls == 1 and pointCalls == 1, "first hover frame positions hover frame")
		updateHover(frame, 0.016)
		updateHover(frame, 0.016)
		assert(clearCalls == 1 and pointCalls == 1, "stationary cursor skips redundant ClearAllPoints/SetPoint")
		cx = 410
		updateHover(frame, 0.016)
		assert(clearCalls == 2 and pointCalls == 2, "moving cursor repositions hover frame")
		GetCursorPosition, UnitExists = savedCursor, savedUnitExists
	end

	-- 6. Idle OnUpdate hooks do not trigger ns.Measured / RecordTiming when idle.
	do
		local landing = ns:GetModule("Landing")
		local savedFalling, savedEnabled, savedMeasuring = IsFalling, landing.db.enabled, ns.measuring
		IsFalling = function() return false end
		landing.db.enabled = true
		landing:Apply()
		local watcher = upv(landing.Apply, "watcher")
		ns.SetMeasuring(true)
		local beforeCount = (ns.timings["Landing"] and ns.timings["Landing"].count or 0)
			+ (ns.timings["Landing: watcher"] and ns.timings["Landing: watcher"].count or 0)
		for _ = 1, 10 do
			watcher:GetScript("OnUpdate")(watcher, 0.008)
		end
		local afterCount = (ns.timings["Landing"] and ns.timings["Landing"].count or 0)
			+ (ns.timings["Landing: watcher"] and ns.timings["Landing: watcher"].count or 0)
		assert(afterCount == beforeCount, "idle Landing OnUpdate incurs zero ns.Measured calls")
		ns.SetMeasuring(savedMeasuring)
		IsFalling, landing.db.enabled = savedFalling, savedEnabled
		landing:Apply()
	end

	-- 7. ns.SetOption and RunOutOfCombat attribute spikes cleanly with nested self-time accounting.
	do
		local savedClock, savedTime, savedMeasuring = debugprofilestop, GetTime, ns.measuring
		local clock, now = 100, 9000
		debugprofilestop = function() return clock end
		GetTime = function() return now end
		ns.SetMeasuring(true)
		now = now + 1

		local mod = ns:GetModule("Info")
		local savedVal = mod.db.perfColors
		local savedChanged = mod.OnOptionChanged
		local inner = ns.Measured("Test: nested option child", function()
			clock = clock + 4
		end)
		mod.OnOptionChanged = function()
			clock = clock + 2
			inner()
			clock = clock + 1
		end
		ns.SetOption("Info", "perfColors", not savedVal)
		local optTiming = ns.timings["Option: Info.perfColors"]
		local childTiming = ns.timings["Test: nested option child"]
		assert(optTiming and optTiming.count == 1 and math.abs(optTiming.max - 3) < 0.01,
			"ns.SetOption records exclusive self-time excluding nested ns.Measured children")
		assert(childTiming and childTiming.count == 1 and math.abs(childTiming.max - 4) < 0.01,
			"nested ns.Measured call inside ns.SetOption keeps its own full timing")

		mod.OnOptionChanged = savedChanged
		mod.db.perfColors = savedVal
		ns.SetMeasuring(savedMeasuring)
		debugprofilestop, GetTime = savedClock, savedTime
	end

	-- 8. Player-only UNIT_SPELLCAST_* modules use playerListeners rather than global listeners.
	do
		local globalListeners = upv(ns.RegisterEvent, "listeners")
		local playerListeners = upv(ns.RegisterPlayerEvent, "playerListeners")
		local wanderlust = ns:GetModule("Wanderlust")
		local lootSources = ns:GetModule("LootSources")
		local scout = ns:GetModule("Scout")
		local timers = ns:GetModule("AccountTimers")
		assert(playerListeners.UNIT_SPELLCAST_SUCCEEDED and playerListeners.UNIT_SPELLCAST_SUCCEEDED[timers],
			"AccountTimers registers UNIT_SPELLCAST_SUCCEEDED on playerEventFrame")
		assert(not (globalListeners.UNIT_SPELLCAST_SUCCEEDED and globalListeners.UNIT_SPELLCAST_SUCCEEDED[timers]),
			"AccountTimers does not register global UNIT_SPELLCAST_SUCCEEDED")
		local savedWL, savedLS, savedSc = wanderlust.db.enabled, lootSources.db.record, scout.db.gatherRecord
		local savedNewTimer, savedNewTicker, savedAfter = ns.NewTimer, ns.NewTicker, ns.After
		ns.NewTimer = function() return { Cancel = function() end } end
		ns.NewTicker = function() return { Cancel = function() end } end
		ns.After = function() end
		wanderlust.db.enabled, lootSources.db.record, scout.db.gatherRecord = true, true, true
		wanderlust:Apply()
		lootSources:Apply()
		scout:OnOptionChanged()
		assert(playerListeners.UNIT_SPELLCAST_START and playerListeners.UNIT_SPELLCAST_START[wanderlust],
			"Wanderlust registers player-scoped UNIT_SPELLCAST_START")
		assert(not (globalListeners.UNIT_SPELLCAST_START and globalListeners.UNIT_SPELLCAST_START[wanderlust]),
			"Wanderlust does not register global UNIT_SPELLCAST_START")
		assert(playerListeners.UNIT_SPELLCAST_SENT and playerListeners.UNIT_SPELLCAST_SENT[lootSources]
			and playerListeners.UNIT_SPELLCAST_SENT[scout],
			"LootSources and Scout register player-scoped UNIT_SPELLCAST_SENT")
		assert(not (globalListeners.UNIT_SPELLCAST_SENT and (globalListeners.UNIT_SPELLCAST_SENT[lootSources]
			or globalListeners.UNIT_SPELLCAST_SENT[scout])),
			"LootSources and Scout do not register global UNIT_SPELLCAST_SENT")
		wanderlust.db.enabled, lootSources.db.record, scout.db.gatherRecord = savedWL, savedLS, savedSc
		wanderlust:Apply()
		lootSources:Apply()
		scout:OnOptionChanged()
		ns.NewTimer, ns.NewTicker, ns.After = savedNewTimer, savedNewTicker, savedAfter
	end

	-- 9. Durability skips UpdateAll while PaperDollFrame is hidden.
	do
		local dura = ns:GetModule("Durability")
		local updateAll = upv(dura.Apply, "UpdateAll")
		local savedPaperDoll, savedGetDur = PaperDollFrame, GetInventoryItemDurability
		local calls = 0
		GetInventoryItemDurability = function()
			calls = calls + 1
			return 50, 100
		end
		PaperDollFrame = NewFrame("Frame")
		PaperDollFrame:Hide()
		updateAll()
		assert(calls == 0, "Durability skips scanning slots while PaperDollFrame is hidden")
		PaperDollFrame:Show()
		updateAll()
		assert(calls > 0, "Durability updates slots when PaperDollFrame is shown")
		PaperDollFrame, GetInventoryItemDurability = savedPaperDoll, savedGetDur
	end

	print("performance hot paths OK")
end)()
