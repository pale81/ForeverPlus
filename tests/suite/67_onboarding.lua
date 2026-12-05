(function()
	-- Exercise the library-free loader with independent saved-variable states.
	local loader
	local fake = {
		modules = {}, CorePrivate = ns.CorePrivate,
		BuildSettings = function() end, RecordLoad = function() end,
	}
	local isolated = setmetatable({
		SlashCmdList = {},
		CreateFrame = function(kind)
			local frame = NewFrame(kind)
			loader = loader or frame
			return frame
		end,
	}, { __index = function(_, key)
		if key ~= "ForeverPlusDB" and key ~= "ForeverPlusCharDB" then return _G[key] end
	end })
	local chunk = assert(loadfile(root .. "/Core/CoreModules.lua"))
	setfenv(chunk, isolated)("ForeverPlus", fake)
	local loaded = loader:GetScript("OnEvent")
	for _, saved in ipairs({ { {}, {} }, { {}, nil }, { nil, {} }, {} }) do
		isolated.ForeverPlusDB, isolated.ForeverPlusCharDB = saved[1], saved[2]
		loaded(loader, "ADDON_LOADED", ns.CorePrivate.addonName)
		assert((fake.db.onboardingPending == true) == (next(saved) == nil), "offer setup only for a fresh account")
	end
	local pending = { onboardingPending = true }
	isolated.ForeverPlusDB = pending
	loaded(loader, "ADDON_LOADED", ns.CorePrivate.addonName)
	assert(fake.db == pending and fake.db.onboardingPending, "reload preserves a pending first offer")

	local create, uiParent, specialFrames = CreateFrame, UIParent, UISpecialFrames
	local combatLockdown, setOption, handler = InCombatLockdown, ns.SetOption, geterrorhandler
	local onboarding = ns:GetModule("Onboarding")
	local register, unregister, after, outOfCombat = onboarding.RegisterEvent, onboarding.UnregisterEvent, ns.After, ns.RunOutOfCombat
	local frame, onEnterWorld, afterWorld, afterCombat
	local combat = false

	local function TextWidget(widget)
		function widget:SetText(value) self.text = value end
		return widget
	end

	CreateFrame = function(kind, name, parent, template)
		local widget = TextWidget(create(kind, name, parent, template))
		local function SetShown(self, shown)
			if self.shown == shown then return end
			self.shown = shown
			local script = self:GetScript(shown and "OnShow" or "OnHide")
			if script then script(self) end
		end
		widget.SetShown = SetShown
		widget.Show = function(self) SetShown(self, true) end
		widget.Hide = function(self) SetShown(self, false) end
		widget.CreateFontString = function() return TextWidget(NewFrame("FontString")) end
		widget.SetScale = function(self, scale) self.scale = scale end
		widget.SetEnabled = function(self, enabled) self.enabled = enabled end
		if name == "ForeverPlusOnboarding" then
			assert(template == "PortraitFrameTemplate", "use the native window")
			widget.GetName = function() return name end
			widget.CloseButton = NewFrame("Button")
			frame = widget
		end
		return widget
	end
	UIParent, UISpecialFrames = NewFrame("Frame"), {}
	UIParent.w, UIParent.h = 640, 480
	InCombatLockdown = function() return combat end
	onboarding.RegisterEvent = function(_, event, fn)
		assert(event == "PLAYER_ENTERING_WORLD")
		onEnterWorld = fn
	end
	onboarding.UnregisterEvent = function(_, event)
		assert(event == "PLAYER_ENTERING_WORLD")
		onEnterWorld = nil
	end
	ns.After = function(_, delay, fn)
		assert(delay == 0, "defer past the world-entry event")
		afterWorld = fn
	end
	ns.RunOutOfCombat = function(fn) afterCombat = fn end

	onboarding:OnLogin()
	assert(not onEnterWorld and not frame, "existing installs don't auto-open")
	ns.db.onboardingPending = true
	onboarding:OnLogin()
	combat = true
	onEnterWorld()
	assert(not onEnterWorld and afterWorld and not afterCombat and not frame, "defer the first offer until after entering the world")
	afterWorld()
	assert(afterCombat and not frame and ns.db.onboardingPending, "first offer waits for combat")
	combat = false
	afterCombat()
	assert(frame:IsShown() and not ns.db.onboardingPending and frame.scale < 1, "first offer fits and is consumed")
	assert(UISpecialFrames[1] == "ForeverPlusOnboarding", "Escape can close the wizard")
	ns.After, ns.RunOutOfCombat = after, outOfCombat

	local quests, worldMap = ns:GetModule("Quests"), ns:GetModule("WorldMap")
	local journal, radar = ns:GetModule("DungeonJournal"), ns:GetModule("RecipeRadar")
	local tooltip, dialog = ns:GetModule("Tooltip"), ns:GetModule("Dialog")
	local tracked = {
		{ quests, "regionOnly" }, { quests, "trackerPreview" },
		{ worldMap, "discoveries" }, { worldMap, "discoveryWaypoint" },
		{ journal, "enabled" }, { journal, "hideCompletedQuests" }, { journal, "dungeonMapKey" },
		{ radar, "enabled" }, { radar, "worldMap" }, { radar, "showLowSkill" },
		{ tooltip, "shiftInfo" }, { dialog, "enabled" },
	}
	for _, field in ipairs(tracked) do field[3] = field[1].db[field[2]] end
	quests.db.regionOnly, quests.db.trackerPreview = false, true
	worldMap.db.discoveries, worldMap.db.discoveryWaypoint = false, true
	journal.db.enabled, journal.db.hideCompletedQuests, journal.db.dungeonMapKey = true, false, true
	radar.db.enabled, radar.db.worldMap, radar.db.showLowSkill = true, true, true
	tooltip.db.shiftInfo, dialog.db.enabled = false, false

	local function Click(button)
		assert(button:IsShown(), "hidden buttons shouldn't be clicked")
		button:GetScript("OnClick")(button)
	end

	Click(frame.next)
	assert(frame.empty:IsShown() and frame.next.text == ns.L.ONBOARDING_FINISH, "no answer means no changes")
	Click(frame.back)

	local expected = {
		{ ns.L.ONBOARDING_QUEST_PACKAGE, ns.L.QUESTS_REGION_ONLY, ns.L.ONBOARDING_ON, ns.L.ONBOARDING_QUEST_ACTION },
		{ ns.L.ONBOARDING_TRAVEL_PACKAGE, ns.L.ONBOARDING_DISCOVERY_MARKERS, ns.L.ONBOARDING_ON, ns.L.ONBOARDING_TRAVEL_ACTION },
		{ ns.L.ONBOARDING_DUNGEON_PACKAGE, ns.L.ONBOARDING_HIDE_COMPLETED, ns.L.ONBOARDING_ON, ns.L.ONBOARDING_DUNGEON_ACTION },
		{ ns.L.ONBOARDING_RECIPE_PACKAGE, ns.L.RADAR_LOW_SKILL, ns.L.ONBOARDING_OFF, ns.L.ONBOARDING_PROFESSION_ACTION },
	}
	for index, result in ipairs(expected) do
		Click(frame.goals[index])
		assert(frame.guide.tip.text == result[4], "the selected goal has its own in-game instructions")
		Click(frame.next)
		assert(frame.rows[1].label.text == result[1] and not frame.rows[2]:IsShown(), "one focused recommendation")
		assert(frame.rows[1].detail.text == ns.L.ONBOARDING_DELTA:format(result[2], result[3]), "each goal improves a default setting")
		assert(frame.next.text == ns.L.ONBOARDING_APPLY and not frame.empty:IsShown())
		Click(frame.back)
	end
	assert(not quests.db.regionOnly and not worldMap.db.discoveries and radar.db.showLowSkill, "browsing recommendations changes nothing")

	Click(frame.goals[4])
	Click(frame.preferences[1])
	Click(frame.preferences[1])
	Click(frame.next)
	assert(frame.empty:IsShown(), "clicking a focus again clears it and restoring a choice creates no change")
	Click(frame.back)
	Click(frame.goals[1])
	Click(frame.preferences[1])
	Click(frame.preferences[2])
	Click(frame.next)
	assert(frame.rows[3]:IsShown(), "both display settings and the focus can be reviewed together")
	frame:GetScript("OnHide")(frame)
	frame:GetScript("OnShow")(frame)
	Click(frame.rows[3])
	Click(frame.rows[3])
	assert(frame.rows[3]:IsShown() and frame.next.text == ns.L.ONBOARDING_APPLY, "hiding UIParent preserves the review")
	Click(frame.CloseButton)
	assert(not frame:IsShown() and not quests.db.regionOnly and not tooltip.db.shiftInfo and not dialog.db.enabled, "closing preserves settings")

	SlashCmdList.FOREVERPLUS("setup")
	assert(frame.form:IsShown() and frame.guide.title.text == ns.L.ONBOARDING_GUIDE_TITLE, "slash opens a clean form")
	Click(frame.next)
	assert(frame.empty:IsShown())
	Click(frame.next)
	SlashCmdList.FOREVERPLUS("einrichtung")
	Click(frame.goals[1])
	Click(frame.preferences[1])
	Click(frame.preferences[2])
	Click(frame.next)
	Click(frame.rows[3])
	combat = true
	Click(frame.next)
	assert(frame.notice.text == ns.L.ONBOARDING_COMBAT and not quests.db.regionOnly, "no option writes in combat")
	combat = false

	quests.db.regionOnly = true
	Click(frame.next)
	assert(frame.notice.text == ns.L.ONBOARDING_REFRESHED and not tooltip.db.shiftInfo, "an externally changed preview needs confirmation")
	quests.db.regionOnly = false
	Click(frame.next)
	assert(frame.rows[3]:IsShown(), "refresh restores the full preview")
	local applied, errorCount = {}, 0
	geterrorhandler = function()
		return function(message)
			assert(message:find("test option callback"))
			errorCount = errorCount + 1
		end
	end
	ns.SetOption = function(name, key, value)
		applied[#applied + 1] = name .. ":" .. key
		setOption(name, key, value)
		if key == "shiftInfo" and value then error("test option callback") end
	end
	Click(frame.next)
	assert(frame.notice.text == ns.L.ONBOARDING_FAILED and errorCount == 1)
	assert(not quests.db.regionOnly and not tooltip.db.shiftInfo and not dialog.db.enabled, "failed option callback rolls back the chosen changes")
	assert(#applied == 4 and applied[1] == "Quests:regionOnly" and applied[4] == applied[1])

	ns.SetOption = setOption
	Click(frame.next)
	assert(not frame:IsShown() and quests.db.regionOnly and tooltip.db.shiftInfo and not dialog.db.enabled,
		"confirmation runs the normal option callbacks for checked rows only")

	SlashCmdList.FOREVERPLUS("setup")
	Click(frame.preferences[1])
	Click(frame.next)
	assert(frame.rows[1].detail.text == ns.L.ONBOARDING_OFF, "an existing checked preference can be switched off")
	Click(frame.next)
	assert(not tooltip.db.shiftInfo)

	local spoken, profile = rawget(_G, "Spoken"), dialog.db.profile
	SlashCmdList.FOREVERPLUS("setup")
	Click(frame.preferences[2])
	Click(frame.next)
	_G.Spoken = { GetPlayerStyle = function() return "large" end, IsPlaying = function() end, GetNowPlaying = function() end }
	dialog.db.profile = true
	Click(frame.next)
	assert(frame.empty:IsShown() and frame.notice.text == ns.L.ONBOARDING_REFRESHED and not dialog.db.enabled,
		"newly installed Spoken must not be affected by a stale draft")
	Click(frame.back)
	assert(frame.preferences[2].detail.text == ns.L.ONBOARDING_SPOKEN and not frame.preferences[2].enabled,
		"the managed preference points back to the regular dialog settings")
	Click(frame.CloseButton)
	_G.Spoken, dialog.db.profile = spoken, profile

	-- The dungeon bundle has a parent and two children. When all are off, the preview
	-- lists each upgrade and makes it possible to leave the whole bundle untouched.
	journal.db.enabled, journal.db.hideCompletedQuests, journal.db.dungeonMapKey = false, false, false
	SlashCmdList.FOREVERPLUS("setup")
	Click(frame.goals[3])
	Click(frame.next)
	local _, count = frame.rows[1].detail.text:gsub("\n", "")
	assert(count == 2, "bundle lists all three changing options")
	Click(frame.rows[1])
	assert(frame.next.text == ns.L.ONBOARDING_FINISH)
	Click(frame.next)
	assert(not journal.db.enabled and not journal.db.hideCompletedQuests and not journal.db.dungeonMapKey)

	for _, option in ipairs(tracked) do option[1].db[option[2]] = option[3] end
	CreateFrame, UIParent, UISpecialFrames = create, uiParent, specialFrames
	InCombatLockdown, geterrorhandler = combatLockdown, handler
	onboarding.RegisterEvent, onboarding.UnregisterEvent = register, unregister
	print("setup wizard goals, field guide, optional changes and safe apply OK")
end)()
