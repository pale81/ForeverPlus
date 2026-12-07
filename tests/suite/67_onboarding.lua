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
	local plainFont = ns.PlainFont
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
		widget.fontStrings = {}
		widget.CreateFontString = function(self, _, _, font)
			local label = TextWidget(NewFrame("FontString"))
			label.GetFont = function() return "Fonts\\FRIZQT__.TTF", 12, "THICKOUTLINE" end
			label.SetFont = function(target, _, _, flags) target.flags = flags end
			label.SetFontObject = function(target, object) target.fontObject = object end
			label.SetShadowColor = function(target, _, _, _, alpha) target.shadowAlpha = alpha end
			label.template = font
			self.fontStrings[#self.fontStrings + 1] = label
			return label
		end
		widget.SetScale = function(self, scale) self.scale = scale end
		widget.SetEnabled = function(self, enabled) self.enabled = enabled end
		if kind == "CheckButton" then
			assert(template == "UICheckButtonTemplate", "all check marks use square native controls")
			widget.SetChecked = function(self, checked) self.checked = checked end
			parent.choiceCheck = widget
		end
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
	ns.PlainFont = function(name)
		if name ~= "GameFontHighlightSmall" then return { source = name } end
	end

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
	ns.After, ns.RunOutOfCombat, ns.PlainFont = after, outOfCombat, plainFont
	assert(#frame.guide.fontStrings == 5, "check all parchment labels")
	for _, label in ipairs(frame.guide.fontStrings) do
		assert(label.shadowAlpha == 0, "parchment text has no shadow")
		if label.template == "GameFontHighlightSmall" then
			assert(label.flags == "", "fallback strips thick outline from merchant text")
		else
			assert(label.fontObject.source == label.template, "use the unoutlined copy of the native font")
		end
	end
	assert(rawget(frame.form.fontStrings[1], "shadowAlpha") == nil, "only the parchment uses plain ink")

	local quests, worldMap = ns:GetModule("Quests"), ns:GetModule("WorldMap")
	local journal, radar = ns:GetModule("DungeonJournal"), ns:GetModule("RecipeRadar")
	local tooltip, dialog = ns:GetModule("Tooltip"), ns:GetModule("Dialog")
	local group, workshop, loot = ns:GetModule("GroupFinder"), ns:GetModule("Workshop"), ns:GetModule("LootSources")
	local items, buffs, talents = ns:GetModule("Items"), ns:GetModule("Buffs"), ns:GetModule("Talents")
	local route, equipGuard = ns:GetModule("RoutePlanner"), ns:GetModule("EquipGuard")
	local upgrades = ns:GetModule("Upgrades")
	local tracked = {}
	local function Option(module, key, value)
		if module then
			tracked[#tracked + 1] = { module, key, module.db[key] }
			module.db[key] = value
		end
	end
	Option(quests, "regionOnly", false)
	Option(quests, "trackerPreview", true)
	Option(quests, "nameplateIcons", true)
	Option(worldMap, "discoveries", false)
	Option(worldMap, "discoveryWaypoint", true)
	Option(route, "enabled", true)
	Option(route, "mapPanel", true)
	Option(journal, "enabled", true)
	Option(journal, "hideCompletedQuests", false)
	Option(journal, "dungeonMapKey", false)
	Option(group, "journalTab", true)
	Option(equipGuard, "enabled", true)
	Option(equipGuard, "checkInstancePrep", true)
	Option(radar, "enabled", true)
	Option(radar, "worldMap", true)
	Option(radar, "showLowSkill", true)
	Option(workshop, "enabled", true)
	Option(loot, "tooltip", false)
	Option(tooltip, "vendorSource", true)
	Option(tooltip, "questRewardSource", true)
	Option(tooltip, "shiftInfo", false)
	Option(dialog, "enabled", false)
	Option(upgrades, "enabled", true)
	Option(items, "autoSell", true)
	Option(items, "autoRepair", false)
	Option(items, "markUnusableBound", true)
	Option(buffs, "enabled", false)
	Option(talents, "enabled", true)
	Option(talents, "planner", true)

	local function Click(button)
		assert(button:IsShown(), "hidden buttons shouldn't be clicked")
		button:GetScript("OnClick")(button)
	end

	Click(frame.next)
	assert(frame.empty:IsShown() and frame.next.text == ns.L.ONBOARDING_FINISH, "no answer means no changes")
	Click(frame.back)

	local L = ns.L
	local expected = {
		{ L.ONBOARDING_QUEST_PACKAGE, L.ONBOARDING_DELTA:format(L.QUESTS_REGION_ONLY, L.ONBOARDING_ON), L.ONBOARDING_QUEST_ACTION },
		{ L.ONBOARDING_TRAVEL_PACKAGE, L.ONBOARDING_DELTA:format(L.ONBOARDING_DISCOVERY_MARKERS, L.ONBOARDING_ON),
			route and L.ONBOARDING_TRAVEL_ACTION or L.ONBOARDING_TRAVEL_ACTION_MAP },
		{ L.ONBOARDING_DUNGEON_PACKAGE, L.ONBOARDING_DELTA:format(L.JOURNAL_DUNGEON_MAP_KEY, L.ONBOARDING_ON),
			equipGuard and L.ONBOARDING_DUNGEON_ACTION or L.ONBOARDING_DUNGEON_ACTION_JOURNAL },
		{ L.ONBOARDING_RECIPE_PACKAGE, L.ONBOARDING_DELTA:format(L.RADAR_LOW_SKILL, L.ONBOARDING_OFF), L.ONBOARDING_PROFESSION_ACTION },
		{ L.ONBOARDING_GEAR_PACKAGE, L.ONBOARDING_DELTA:format(L.LOOTSRC_TOOLTIP, L.ONBOARDING_ON), L.ONBOARDING_GEAR_ACTION },
		{ L.BUFFS_TITLE, L.ONBOARDING_ON, L.ONBOARDING_COMBAT_ACTION },
	}
	for index, result in ipairs(expected) do
		Click(frame.goals[index])
		for position, button in ipairs(frame.goals) do
			assert(button.choiceCheck.checked == (position == index), "the square check still represents one focus")
		end
		assert(frame.guide.tip.text == result[3], "the selected goal has its own in-game instructions")
		assert(frame.guide.merchant:IsShown() == (index == 5), "merchant settings appear only with the gear guide")
		Click(frame.next)
		assert(frame.rows[1].label.text == result[1] and not frame.rows[2]:IsShown(), "one setting group differs in this scenario")
		assert(frame.rows[1].detail.text == result[2], "show the actual change, including whether it turns the option on or off")
		assert(frame.next.text == L.ONBOARDING_APPLY and not frame.empty:IsShown())
		Click(frame.back)
	end
	assert(not quests.db.regionOnly and not worldMap.db.discoveries and radar.db.showLowSkill and not loot.db.tooltip,
		"browsing recommendations changes nothing")

	Click(frame.goals[6])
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

	-- Both groups for a focus and both display settings fit on the same review.
	journal.db.enabled, journal.db.dungeonMapKey, group.db.journalTab = false, false, false
	if equipGuard then equipGuard.db.checkInstancePrep = false end
	SlashCmdList.FOREVERPLUS("setup")
	Click(frame.goals[3])
	Click(frame.preferences[1])
	Click(frame.preferences[2])
	Click(frame.next)
	local _, count = frame.rows[1].detail.text:gsub("\n", "")
	assert(count == 2, "bundle lists the journal, map key and group finder tab")
	assert(frame.rows[4]:IsShown() == (equipGuard ~= nil), "all available groups and preferences fit")
	if equipGuard then
		assert(frame.rows[2].label.text == L.EQUIPGUARD_TITLE, "instance check has its own checkbox")
	end
	Click(frame.CloseButton)
	assert(not journal.db.enabled and not journal.db.hideCompletedQuests and not journal.db.dungeonMapKey and not group.db.journalTab)

	if route then
		route.db.mapPanel = false
		SlashCmdList.FOREVERPLUS("setup")
		Click(frame.goals[2])
		Click(frame.next)
		assert(frame.rows[2].label.text == L.ROUTE_ENABLE, "route planner has its own checkbox")
		Click(frame.CloseButton)
	end

	workshop.db.enabled = false
	SlashCmdList.FOREVERPLUS("setup")
	Click(frame.goals[4])
	Click(frame.next)
	assert(frame.rows[2].label.text == L.WORKSHOP_TITLE, "workshop has its own checkbox")
	Click(frame.CloseButton)

	talents.db.planner = false
	SlashCmdList.FOREVERPLUS("setup")
	Click(frame.goals[6])
	Click(frame.next)
	assert(frame.rows[2].label.text == L.TALENTS_PLANNER, "talent planning has its own checkbox")
	Click(frame.CloseButton)

	upgrades.db.enabled = false
	SlashCmdList.FOREVERPLUS("setup")
	Click(frame.goals[5])
	assert(frame.guide.merchant.text == L.ONBOARDING_MERCHANT:format(L.ONBOARDING_ON, L.ONBOARDING_OFF)
		.. "\n" .. L.ONBOARDING_MERCHANT_BOUND)
	items.db.autoSell = false
	items.db.autoRepair = true
	Click(frame.next)
	assert(frame.guide.merchant.text == L.ONBOARDING_MERCHANT:format(L.ONBOARDING_OFF, L.ONBOARDING_ON),
		"show the live merchant settings on the review")
	assert(frame.rows[2].label.text == L.UPGRADES_TITLE, "offer the upgrades list when disabled")
	Click(frame.rows[2])
	Click(frame.next)
	assert(loot.db.tooltip and not upgrades.db.enabled and not items.db.autoSell and items.db.autoRepair,
		"apply only the selected gear help without changing merchant automation")

	for _, option in ipairs(tracked) do option[1].db[option[2]] = option[3] end
	CreateFrame, UIParent, UISpecialFrames = create, uiParent, specialFrames
	InCombatLockdown, geterrorhandler = combatLockdown, handler
	onboarding.RegisterEvent, onboarding.UnregisterEvent = register, unregister
	print("setup wizard goals, field guide, optional changes and safe apply OK")
end)()
