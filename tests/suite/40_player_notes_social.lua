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
	RegionalUniqueNamesEnabled = function() return false end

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
;(function()
	local notes = ns:GetModule("PlayerNotes")
	local oldStore, oldRealm = ns.db.playerNotes, GetRealmName
	local oldChat, oldRecent, oldTooltip = notes.db.chatMarks, notes.db.recentMarks, notes.db.tooltip
	local oldAddOnLoaded = ns.OnAddOnLoaded
	local saved = {}
	local function Stub(key, value)
		saved[#saved + 1] = { key, rawget(_G, key) }
		_G[key] = value
	end

	GetRealmName = function() return "Home Realm" end
	ns.db.playerNotes = {
		["ada-otherserver"] = { name = "Ada", tag = "friend" },
		["ada-homerealm"] = { name = "Ada", tag = "enemy" },
	}
	notes.db.recentMarks, notes.db.tooltip = true, true
	local registered, removed
	Stub("ChatFrameUtil", {
		AddSenderNameFilter = function(filter) registered = filter end,
		RemoveSenderNameFilter = function(filter) removed, registered = filter, nil end,
	})
	Stub("issecretvalue", function(value) return value == "SecretText" end)
	Stub("RegionalUniqueNamesEnabled", function() return false end)
	ns.SetOption("PlayerNotes", "chatMarks", true)
	local filter = assert(registered)
	local original = "|cff00ff00Ada|r"
	assert(filter("CHAT_MSG_CHANNEL", original, "message", "Ada-OtherServer"):sub(1, #original) == original,
		"chat preserves the decorated name and retains its class color")
	assert(filter("CHAT_MSG_GUILD", original, "message", "Ada-Other Server"):find("[" .. ns.L.NOTES_FRIEND .. "]", 1, true),
		"cross-realm chat name")
	assert(filter("CHAT_MSG_WHISPER_INFORM", original, "message", "Ada"):find("[" .. ns.L.NOTES_ENEMY .. "]", 1, true),
		"local names and outgoing whispers")
	assert(not filter("CHAT_MSG_BN_WHISPER", original, "message", "Ada") and not filter("CHAT_MSG_SAY", original, "message", "Unknown")
		and not filter("CHAT_MSG_SAY", "SecretText", "message", "Ada") and not filter("CHAT_MSG_SAY", original, "message", "SecretText"),
		"only readable character names with a mark are decorated")
	assert(not filter("CHAT_MSG_GUILD", original, "message", "Ada", "", "", "", "", 0, 0, "", 0, 0, "Player-1-1", 0, false,
		{ userID = 42 }), "bridged Discord guild chat is not associated with the character")
	ns.SetOption("PlayerNotes", "chatMarks", false)
	assert(removed == filter and not registered, "disabling chat marks removes the native filter")

	local recent = { characterData = { fullName = "Ada", realmName = "Other Server" } }
	local row = { elementData = recent, IsForbidden = function() return false end, BuildTooltip = function() end }
	local header = { IsForbidden = function() return false end }
	local stripe = { SetWidth = function() end, SetPoint = function() end }
	function stripe:SetColorTexture(...) self.color = { ... } end
	function stripe:Show() self.shown = true end
	function stripe:Hide() self.shown = false end
	function row:CreateTexture() return stripe end
	local callback
	local box = { ForEachFrame = function(_, fn) fn(header) fn(row) end }
	local recentFrame = { RecentAlliesList = { ScrollBox = box } }
	Stub("SocialUIFrame", recentFrame)
	Stub("ScrollUtil", { AddInitializedFrameCallback = function(_, fn) callback = fn end })
	Stub("hooksecurefunc", function(owner, key, fn)
		assert(owner == row and key == "BuildTooltip")
		owner[key] = fn
	end)
	ns.OnAddOnLoaded = function(addon, fn) if addon == "Blizzard_SocialUI" then fn() end end
	notes:InitializeRecentAllyMarks()
	assert(stripe.shown and stripe.color[2] > stripe.color[1], "existing recent ally card gets a green stripe")
	local text
	local tip = { IsForbidden = function() return false end, AddLine = function(_, line) text = line end }
	row:BuildTooltip(tip)
	assert(text:find("|A:common-icon-checkmark:", 1, true) and text:find(ns.L.NOTES_FRIEND, 1, true), "recent ally tooltip")
	row.elementData = { characterData = { fullName = "Ada-HomeRealm", realmName = "Home Realm" } }
	callback(nil, row)
	assert(stripe.shown and stripe.color[1] > stripe.color[2], "the pooled card updates on reuse")
	row.elementData = { characterData = { fullName = "Unknown", realmName = "Home Realm" } }
	callback(nil, row)
	assert(not stripe.shown, "unmarked players never inherit an old stripe")

	local actions = {}
	local root = { CreateDivider = function() end, CreateTitle = function() end }
	function root:CreateButton(label, action) actions[label] = action end
	function root:CreateCheckbox(label, checked, toggle) actions[label] = { checked = checked, toggle = toggle } end
	local add = uv(notes.OnLogin, "AddMenuEntries")
	row.elementData = recent
	add(nil, root, { name = "Ada", isOffline = true, recentAllyData = recent })
	assert(actions[ns.L.NOTES_FRIEND].checked(), "offline context resolves the realm-specific mark")
	actions[ns.L.NOTES_ENEMY].toggle()
	assert(stripe.shown and stripe.color[1] > stripe.color[2] and notes.Get("ada-otherserver").tag == "enemy",
		"changing a menu mark refreshes the visible row")
	ns.SetOption("PlayerNotes", "recentMarks", false)
	assert(not stripe.shown, "turning off recent marks hides the stripe")
	assert(not notes.RecentAllyKey({ characterData = { fullName = "Ada", realmName = "SecretText" } }),
		"secret realm does not resolve to a local name")

	RegionalUniqueNamesEnabled = function() return true end
	Stub("UnitFullName", function() return "Gimli", "Stoneforge" end)
	Stub("UnitIsPlayer", function() return true end)
	Stub("UnitIsUnit", function() return false end)
	Stub("GameTooltip", {
		IsForbidden = function() return false end,
		GetUnit = function() return "Gimli Stoneforge", "target" end,
		AddLine = function(_, line) if line:find("|A:", 1, true) then text = line end end,
	})
	ns.db.playerNotes["gimli-stoneforge"] = { name = "Gimli", tag = "enemy" }
	local regional = { characterData = { fullName = "Gimli Stoneforge", realmName = "CAMWOW EU4 Realm 7 PvE" } }
	assert(notes.RecentAllyKey(regional) == "gimli-stoneforge", "recent ally uses the old split-surname key")
	assert(filter("CHAT_MSG_SAY", "Gimli Stoneforge", "message", "Gimli Stoneforge-CAMWOWRealm"):find(ns.L.NOTES_ENEMY, 1, true),
		"regional chat removes shadow realm and uses the old split-surname key")
	assert(not filter("CHAT_MSG_SAY", "Gimli", "message", "Gimli"), "a bare name is not matched against another player's surname")
	uv(notes.OnLogin, "OnUnitTooltip")(GameTooltip)
	assert(text:find(ns.L.NOTES_ENEMY, 1, true), "split unit name uses the same stored mark")
	add(nil, root, { recentAllyData = regional })
	actions[ns.L.NOTES_FRIEND].toggle()
	assert(notes.Get("gimli-stoneforge").tag == "friend" and not notes.Get("gimli stoneforge-homerealm"),
		"the recent ally menu updates the old note in place")
	UnitFullName = function() return "Gimli Stoneforge", "CAMWOW EU4 Realm 7 PvE" end
	text = nil
	uv(notes.OnLogin, "OnUnitTooltip")(GameTooltip)
	assert(text:find(ns.L.NOTES_FRIEND, 1, true), "unit name with an internal realm uses the updated mark")
	assert(notes.MarkByName("Wren Stonefist", "enemy") and notes.Get("wren stonefist-homerealm"), "new marks use the full regional name")
	notes.Set("lina starfall-otherrealm", "Lina Starfall-OtherRealm", nil, "friend")
	assert(notes.KeyForName("Lina Starfall") == "lina starfall-otherrealm", "a unique legacy full name with a separate realm")
	notes.Set("lina starfall-otherrealm", nil, nil, false)
	assert(notes.KeyForName("Lina Starfall") == "lina starfall-homerealm", "removal invalidates the legacy realm index")
	notes.Set("gimli-stoneforge", "Gimli", "Old note", "enemy")
	notes.Set("gimli stoneforge-homerealm", "Gimli Stoneforge", "New note", "friend")
	add(nil, root, { recentAllyData = regional })
	assert(actions[ns.L.NOTES_FRIEND].checked(), "the full regional name has priority")
	actions[ns.L.NOTES_FRIEND].toggle()
	assert(notes.Get("gimli-stoneforge").note == "Old note" and notes.Get("gimli stoneforge-homerealm").note == "New note",
		"clearing a duplicate mark preserves both notes")
	assert(not filter("CHAT_MSG_SAY", "Gimli Stoneforge", "message", "Gimli Stoneforge-CAMWOWRealm")
		and not notes.Get("gimli-stoneforge").tag, "an older mark does not reappear when a duplicate is cleared")

	for _, item in ipairs(saved) do _G[item[1]] = item[2] end
	ns.OnAddOnLoaded, ns.db.playerNotes, GetRealmName = oldAddOnLoaded, oldStore, oldRealm
	notes.db.chatMarks, notes.db.recentMarks, notes.db.tooltip = oldChat, oldRecent, oldTooltip
	print("player notes chat, recent allies and tooltip marks OK")
end)()
