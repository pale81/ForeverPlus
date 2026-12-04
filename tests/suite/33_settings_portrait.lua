-- Settings: what the portrait mode window switches is left out of the settings panel (as long as the portrait
-- switcher is on), headers over nothing and pages with nothing are left out, and the Bloody entry has its test.
(function()
	local pm = ns.PortraitModes
	local visuals = ns:GetModule("Visuals")
	local L = ns.L
	local function Options(module)
		return type(module.options) == "function" and module:options() or module.options or {}
	end
	local function Ids(list)
		local set = {}
		for _, opt in ipairs(list) do
			set[opt.key or opt.id or ("#" .. tostring(opt.name))] = true
		end
		return set
	end
	local function Entry(name, header)
		for _, page in ipairs(ns.SettingsPages) do
			for _, entry in ipairs(page) do
				if entry[1] == name and (header == nil or entry.header == header) then
					return entry, page
				end
			end
		end
		return { name }, { title = name }
	end
	local function Shown(name, header)
		local entry, page = Entry(name, header)
		return ns.SettingsEntryOptions(ns:GetModule(name), entry, page.title)
	end

	-- Every setting the window claims exists in its module (a renamed key would bring the row back silently).
	local count = 0
	for id in pairs(pm.SETTINGS_OWNED) do
		local modName, key = id:match("^(.-):(.+)$")
		local module = ns:GetModule(modName)
		assert(module, "portrait setting of an unknown module: " .. id)
		local found = false
		for _, opt in ipairs(Options(module)) do
			if opt.key == key or opt.id == key then found = true end
		end
		assert(found, "portrait setting without an option: " .. id)
		count = count + 1
	end
	assert(count >= 30, "the portrait window claims its settings")

	local savedWheel = visuals.db.playerPortraitWheel
	visuals.db.playerPortraitWheel = true
	assert(#Shown("Wanderlust") == 0 and #Shown("GuidingWind") == 0 and #Shown("Roleplay") == 0
		and #Shown("Landing") == 0 and #Shown("ChatEmotes") == 0, "modules switched only in the window show nothing")
	local helpers = Ids(Shown("Helpers"))
	assert(helpers.openButton and not helpers.fishing and not helpers.fishingEquip and not helpers.fishingBearPreview
		and not helpers["#" .. L.HELPERS_FISHING_MODE], "angler mode leaves the settings with its header")
	local dialog = Ids(Shown("Dialog"))
	assert(dialog.plates and dialog.style and not dialog.enabled, "the bubble keeps its details without the main switch")
	local speech = Ids(Shown("SpeechBubbles"))
	assert(speech.gossip and not speech.enabled, "speech bubbles keep their details without the main switch")
	local combat = Ids(Shown("CombatText"))
	assert(combat.outgoing and not combat.enabled, "combat text keeps its details without the main switch")
	local camera = Ids(Shown("Camera"))
	assert(camera.taxi and not camera.enabled, "cinematic camera keeps its situations without the main switch")
	local solo = Ids(Shown("SoloParty"))
	assert(solo.enabled and solo.criticals and solo.critSound and not solo.bloody and not solo.critOwnTarget
		and not solo.sounds and not solo.effects and not solo.bloodyPreview,
		"Solo Party keeps what the window does not switch")
	assert(Ids(Shown("Visuals", L.VISUALS_PORTRAIT_HEADER)).playerPortraitWheel, "the portrait switcher itself stays")

	-- No header stands over nothing (the empty quest window header is gone).
	for _, page in ipairs(ns.SettingsPages) do
		for _, entry in ipairs(page) do
			local module = ns:GetModule(entry[1])
			if module and module.options then
				local list = ns.SettingsEntryOptions(module, entry, page.title)
				for i, opt in ipairs(list) do
					if opt.type == "header" then
						local nextOpt = list[i + 1]
						assert(nextOpt and nextOpt.type ~= "header", "header over nothing: " .. tostring(opt.name))
					end
				end
			end
		end
	end
	for _, opt in ipairs(Options(ns:GetModule("Quests"))) do
		assert(not (opt.type == "header" and opt.name == "Questfenster"), "no empty quest window header")
	end

	-- Pages with nothing left are not registered; without the portrait switcher everything is back.
	local savedSub = Settings.RegisterVerticalLayoutSubcategory
	local titles
	Settings.RegisterVerticalLayoutSubcategory = function(parent, title)
		titles[title] = true
		return savedSub(parent, title)
	end
	titles = {}
	ns:BuildSettings()
	assert(not titles[L.WIND_TITLE] and titles[L.RP_TITLE] and titles[L.QUESTS_TITLE], "the empty wind page is left out")
	visuals.db.playerPortraitWheel = false
	assert(not pm.OwnsSetting("Wanderlust", "enabled"), "without the switcher the window owns nothing")
	assert(Ids(Shown("Wanderlust")).enabled and Ids(Shown("Helpers")).fishing, "the panel shows them again")
	titles = {}
	ns:BuildSettings()
	assert(titles[L.WIND_TITLE], "the wind page is back without the portrait switcher")
	Settings.RegisterVerticalLayoutSubcategory = savedSub
	visuals.db.playerPortraitWheel = savedWheel

	-- The Bloody entry in the window tests the Bloody critical, the settings button uses the same function.
	local bloody
	for _, feature in ipairs(pm.FEATURES) do
		if feature.key == "bloody" then bloody = feature end
	end
	local soloModule = ns:GetModule("SoloParty")
	local savedPreview, called = soloModule.PreviewBloody, 0
	soloModule.PreviewBloody = function() called = called + 1 end
	assert(bloody and bloody.action and bloody.action.keepOpen and bloody.action.text == L.SOLO_PARTY_BLOODY_PREVIEW)
	bloody.action.onClick()
	assert(called == 1, "the window action plays the Bloody test")
	soloModule.PreviewBloody = savedPreview
	local button
	for _, opt in ipairs(Options(soloModule)) do
		if opt.id == "bloodyPreview" then button = opt end
	end
	assert(button and button.func == savedPreview and type(savedPreview) == "function", "one Bloody test for both")
	print("settings without portrait menu entries OK")
end)()
