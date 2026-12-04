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
	local register, unregister, outOfCombat = onboarding.RegisterEvent, onboarding.UnregisterEvent, ns.RunOutOfCombat
	local frame, onEnterWorld, afterCombat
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
		if name == "ForeverPlusOnboarding" then frame = widget end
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
	ns.RunOutOfCombat = function(fn) afterCombat = fn end

	onboarding:OnLogin()
	assert(not onEnterWorld and not frame, "existing installs don't auto-open")
	ns.db.onboardingPending = true
	onboarding:OnLogin()
	combat = true
	onEnterWorld()
	assert(not onEnterWorld and afterCombat and not frame and ns.db.onboardingPending, "first offer waits for combat")
	combat = false
	afterCombat()
	assert(frame:IsShown() and not ns.db.onboardingPending and frame.scale < 1, "first offer fits and is consumed")
	assert(UISpecialFrames[1] == "ForeverPlusOnboarding", "Escape can close the wizard")

	local tooltip, dialog = ns:GetModule("Tooltip"), ns:GetModule("Dialog")
	local radar = ns:GetModule("RecipeRadar")
	local beforeRewards, beforeRadar, beforeRadarMap = tooltip.db.questRewardSource, radar.db.enabled, radar.db.worldMap
	tooltip.db.questRewardSource, radar.db.enabled, radar.db.worldMap = true, true, true
	local beforeShift, beforeDialog, beforeVendor = tooltip.db.shiftInfo, dialog.db.enabled, tooltip.db.vendorSource
	tooltip.db.shiftInfo, dialog.db.enabled, tooltip.db.vendorSource = false, true, false

	local function Click(button)
		assert(button:IsShown(), "hidden buttons shouldn't be clicked")
		button:GetScript("OnClick")(button)
	end
	Click(frame.next)
	Click(frame.interestCards[3])
	Click(frame.next)
	assert(frame.displayCards[1][1].detail.text:find(ns.L.ONBOARDING_TIPS_ALWAYS, 1, true), "show the current tooltip setting")
	Click(frame.displayCards[1][2])
	Click(frame.displayCards[2][3])
	Click(frame.next)
	assert(frame.next.text == ns.L.ONBOARDING_APPLY)
	assert(not tooltip.db.shiftInfo and dialog.db.enabled and not tooltip.db.vendorSource, "review writes no options")
	Click(frame.Close)
	assert(not frame:IsShown() and not tooltip.db.shiftInfo and dialog.db.enabled and not tooltip.db.vendorSource, "cancel keeps options")

	local changes = {
		{ ns:GetModule("Quests").db, "nameplateIcons" },
		{ ns:GetModule("Quests").db, "trackerPreview" },
		{ ns:GetModule("DungeonJournal").db, "enabled" },
		{ ns:GetModule("DungeonJournal").db, "bookButton" },
		{ ns:GetModule("DungeonJournal").db, "dungeonMapKey" },
		{ tooltip.db, "vendorSource" },
		{ tooltip.db, "questRewardSource" },
		{ radar.db, "enabled" },
		{ radar.db, "worldMap" },
		{ ns:GetModule("Waypoint").db, "enabled" },
	}
	local planner = ns:GetModule("RoutePlanner")
	if planner then
		changes[#changes + 1] = { planner.db, "enabled" }
		changes[#changes + 1] = { planner.db, "mapPanel" }
	end
	for _, option in ipairs(changes) do
		local db, key = unpack(option)
		option[3], db[key] = db[key], false
	end
	SlashCmdList.FOREVERPLUS("setup")
	assert(frame.pages[1]:IsShown(), "slash reopens the welcome page")
	Click(frame.next)
	for _, card in ipairs(frame.interestCards) do Click(card) end
	Click(frame.next)
	Click(frame.displayCards[1][2])
	Click(frame.displayCards[2][3])
	Click(frame.next)
	assert(#frame.rows >= #changes + 2)
	for index, row in ipairs(frame.rows) do
		assert(row:IsShown() == (index <= #changes + 2), "the review fits all available recommendations")
	end
	for _, option in ipairs(changes) do
		local db, key, original = unpack(option)
		assert(db[key] == false, "building the full preview leaves options untouched")
		db[key] = original
	end
	Click(frame.Close)
	SlashCmdList.FOREVERPLUS("setup")
	assert(frame.pages[1]:IsShown(), "reopening after cancel returns to the welcome page")
	Click(frame.next)
	Click(frame.next)
	Click(frame.next)
	assert(frame.empty:IsShown() and frame.next.text == ns.L.ONBOARDING_FINISH, "reopening starts with a clean selection")
	Click(frame.next)
	SlashCmdList.FOREVERPLUS("einrichtung")
	Click(frame.next)
	Click(frame.interestCards[3])
	Click(frame.next)
	Click(frame.displayCards[1][2])
	Click(frame.displayCards[2][3])
	Click(frame.next)
	Click(frame.back)
	assert(frame.pages[3]:IsShown() and not tooltip.db.shiftInfo, "back returns to the answers without saving")
	Click(frame.next)
	assert(frame.rows[2].value.text == ns.L.ONBOARDING_ON and frame.rows[3].value.text == ns.L.ONBOARDING_OFF)

	combat = true
	Click(frame.next)
	assert(frame.notice.text == ns.L.ONBOARDING_COMBAT and not tooltip.db.shiftInfo, "no option writes in combat")
	combat = false
	tooltip.db.vendorSource = true
	Click(frame.next)
	assert(frame.notice.text == ns.L.ONBOARDING_REFRESHED and not tooltip.db.shiftInfo, "a stale preview needs confirmation")
	tooltip.db.vendorSource = false
	Click(frame.next)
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
	assert(not tooltip.db.vendorSource and not tooltip.db.shiftInfo and dialog.db.enabled, "failed callback rolls back previous writes")
	assert(#applied == 4 and applied[1] == "Tooltip:vendorSource" and applied[4] == applied[1])
	ns.SetOption = setOption
	Click(frame.next)
	assert(not frame:IsShown() and tooltip.db.vendorSource and tooltip.db.shiftInfo and not dialog.db.enabled,
		"confirmation uses the normal module option path")

	tooltip.db.questRewardSource, radar.db.enabled, radar.db.worldMap = beforeRewards, beforeRadar, beforeRadarMap
	setOption("Tooltip", "shiftInfo", beforeShift)
	setOption("Dialog", "enabled", beforeDialog)
	setOption("Tooltip", "vendorSource", beforeVendor)
	CreateFrame, UIParent, UISpecialFrames = create, uiParent, specialFrames
	InCombatLockdown, geterrorhandler, ns.RunOutOfCombat = combatLockdown, handler, outOfCombat
	onboarding.RegisterEvent, onboarding.UnregisterEvent = register, unregister
	print("setup wizard first login, preview, cancel, combat and apply OK")
end)()
