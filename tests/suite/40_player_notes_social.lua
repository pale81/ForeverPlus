(function()
	local notes = ns:GetModule("PlayerNotes")
	local oldStore, oldRealm = ns.db.playerNotes, GetRealmName
	local oldEnabled, oldTab = notes.db.enabled, notes.db.socialTab
	local saved = {}
	local function Stub(key, value)
		saved[#saved + 1] = { key, rawget(_G, key) }
		_G[key] = value
	end

	GetRealmName = function() return "Home Realm" end
	ns.db.playerNotes = {
		["ada-otherrealm"] = { name = "Ada", tag = "friend", note = "A note", seen = 1700000000 },
		["joy-homerealm"] = { name = "Joy", tag = "enemy" },
		["zed-homerealm"] = { name = "Zed", note = "Only a note" },
		invalid = true,
	}
	local entries = notes.GetList("")
	assert(#entries == 3 and entries[1].name == "Ada-otherrealm" and entries[3].name == "Zed", "legacy notes and realms")
	assert(#notes.GetList(" OTHERrealm ", "friend") == 1 and #notes.GetList("otherrealm", "enemy") == 0
		and #notes.GetList("%") == 0, "case-insensitive literal search and mark filter")
	assert(not notes.MarkByName("  ", "enemy") and not notes.MarkByName("Ada-", "friend")
		and not notes.MarkByName("Ada-'", "friend") and not notes.MarkByName("Ada Other Realm", "friend")
		and not notes.MarkByName("|Tmacro", "friend"), "invalid names")
	Stub("RegionalUniqueNamesEnabled", function() return true end)
	assert(notes.MarkByName("Gimli Stoneforge", "enemy") and notes.Get("gimli stoneforge-homerealm"), "Forever surnames")
	notes.Set("gimli stoneforge-homerealm", nil, nil, false)

	local frames = {}
	local function Frame(template)
		local frame = { template = template, shown = true, focus = false, text = "", scripts = {}, points = {} }
		function frame:SetText(text)
			if self.text == text then return end
			self.text = text
			if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self) end
		end
		function frame:GetText() return self.text end
		function frame:SetScript(event, fn) self.scripts[event] = fn end
		function frame:HookScript(event, fn) self.scripts[event] = fn end
		function frame:Show() self.shown = true end
		function frame:Hide() self.shown = false end
		function frame:SetShown(shown) self.shown = shown end
		function frame:IsShown() return self.shown end
		function frame:SetChecked(checked) self.checked = checked end
		function frame:SetFocus() self.focus = true end
		function frame:ClearFocus() self.focus = false end
		function frame:GetHeight() return 52 end
		function frame:GetFrameLevel() return 1 end
		function frame:SetPoint(...) self.points[#self.points + 1] = { ... } end
		function frame:ClearAllPoints() wipe(self.points) end
		function frame:SetDataProvider(provider) self.provider = provider end
		function frame:CreateTexture() return Frame() end
		function frame:CreateFontString() return Frame() end
		return setmetatable(frame, { __index = function(_, key)
			if key:match("^Set") or key == "EnableMouse" or key == "RegisterForClicks" or key == "Initialize" then
				return function() end
			end
		end })
	end

	local social = Frame()
	social.BattleNetBar = Frame()
	social.availableTabData = { true, true, true, true }
	function social:RefreshTabs() end
	function social:SelectTab(value) self.selectedTab = value end
	Stub("SocialUIFrame", social)
	Stub("CreateFrame", function(_, _, parent, template)
		local frame = Frame(template)
		frame.parent = parent
		if template == "SocialUITabTemplate" then frame.Icon = Frame() end
		if template == "InputBoxInstructionsTemplate" then frame.Instructions = Frame() end
		frames[#frames + 1] = frame
		return frame
	end)
	Stub("hooksecurefunc", function(owner, key, fn)
		assert(owner == social, "the only hooks are on the Social window")
		local previous = owner[key]
		owner[key] = function(...)
			previous(...)
			fn(...)
		end
	end)
	Stub("CreateDataProvider", function(rows) return rows end)
	Stub("ScrollBoxConstants", { RetainScrollPosition = true })
	local initRow
	Stub("CreateScrollBoxListLinearView", function()
		return {
			SetElementExtent = function() end,
			SetElementInitializer = function(_, template, init)
				assert(template == "SocialUIIgnoreListEntryTemplate")
				initRow = init
			end,
		}
	end)
	Stub("ScrollUtil", { InitScrollBoxListWithScrollBar = function() end })
	local actions
	Stub("MenuUtil", { CreateContextMenu = function(owner, generate)
		actions = {}
		local root = { CreateDivider = function() end, CreateTitle = function() end }
		function root:CreateButton(label, action) actions[label] = action end
		function root:CreateCheckbox(label, _, action) actions[label] = action end
		root.CreateRadio = root.CreateCheckbox
		generate(owner, root)
	end })
	local oldAddOnLoaded, oldEdit = ns.OnAddOnLoaded, ns.ShowEditWindow
	ns.OnAddOnLoaded = function(name, load) assert(name == "Blizzard_SocialUI") load() end

	notes.db.enabled, notes.db.socialTab = true, true
	notes:InitializeSocialTab()
	local tab = frames[1]
	assert(tab.template == "SocialUITabTemplate" and tab.points[1][5] == -342, "appends to the four native tabs")
	tab.scripts.OnClick()
	local panel, menu, search, list, name, friend = frames[2], frames[3], frames[4], frames[5], frames[9], frames[8]
	assert(panel:IsShown() and tab.checked and #list.provider == 3, "click opens the list in the Social window")
	search:SetText("zed")
	assert(#list.provider == 1 and list.provider[1].name == "Zed", "typing filters the list")
	search:SetText("")
	menu.scripts.OnClick(menu)
	actions[ns.L.NOTES_SOCIAL_ENEMIES]()
	assert(#list.provider == 1 and list.provider[1].name == "Joy", "filter menu selects enemies")
	name:SetText(" Ada - Other Realm ")
	friend.scripts.OnClick()
	local ada = notes.Get("ada-otherrealm")
	assert(ada.tag == "friend" and ada.note == "A note" and ada.seen == 1700000000, "add on an existing key preserves its note and sighting")
	assert(#list.provider == 1 and list.provider[1].key == "ada-otherrealm" and name:GetText() == "", "adding reveals the affected row")

	local row = Frame()
	row.Name = Frame()
	initRow(row, list.provider[1])
	row.scripts.OnClick(row, "RightButton")
	actions[ns.L.NOTES_FRIEND]()
	assert(ada.tag == nil and ada.note == "A note" and #list.provider == 0, "clearing a mark preserves the note")
	menu.scripts.OnClick(menu)
	actions[ns.L.NOTES_SOCIAL_ALL]()
	initRow(row, list.provider[1])
	ns.ShowEditWindow = function(_, _, text, _, save)
		assert(text == "A note")
		save("Updated")
	end
	row.scripts.OnClick(row, "RightButton")
	actions[ns.L.NOTES_EDIT]()
	assert(ada.note == "Updated" and ada.name == "Ada-Other Realm", "row editor keeps the stored name")
	name:SetText("Newcomer")
	name.scripts.OnEnterPressed(name)
	actions[ns.L.NOTES_SOCIAL_ADD_ENEMY]()
	assert(notes.Get("newcomer-homerealm").tag == "enemy" and #list.provider == 4, "manual add through Enter's menu")
	name:SetText("Baddata-")
	friend.scripts.OnClick()
	assert(name.focus and not notes.Get("baddata-"), "invalid input keeps focus without writing saved data")

	social:SelectTab("Raid")
	assert(not panel:IsShown() and not tab.checked and social.selectedTab == "Raid", "native tab switch closes the addon view")
	social.availableTabData[4] = nil
	social:RefreshTabs()
	assert(tab.points[1][5] == -287, "tab follows native list rebuilds")
	tab.scripts.OnClick()
	name:SetFocus()
	social.scripts.OnHide()
	assert(not panel:IsShown() and not name.focus, "closing the Social window clears input focus")
	tab.scripts.OnClick()
	ns.SetOption("PlayerNotes", "socialTab", false)
	assert(not tab:IsShown() and not panel:IsShown() and notes.Get("newcomer-homerealm"), "disabling the tab leaves its data")
	ns.SetOption("PlayerNotes", "socialTab", true)
	assert(tab:IsShown(), "re-enabling uses the existing tab")
	ns.SetOption("PlayerNotes", "enabled", false)
	assert(not tab:IsShown(), "disabling player notes also hides the tab")

	for _, item in ipairs(saved) do _G[item[1]] = item[2] end
	ns.OnAddOnLoaded, ns.ShowEditWindow = oldAddOnLoaded, oldEdit
	ns.db.playerNotes, GetRealmName = oldStore, oldRealm
	notes.db.enabled, notes.db.socialTab = oldEnabled, oldTab
	notes:Apply()
	print("player notes Social tab OK")
end)()
