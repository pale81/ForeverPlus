-- Follow stars through the loot, boss, map and Group Finder views.
do
	local modules, resultHook, menuHook = {}, nil, nil
	local first, second, third = { 101, "First" }, { 102, "Second" }, { 103, "Third" }
	local mapID, otherMap = 36, 33
	local entry = { bosses = { first, second, third }, name = { "Dungeon", "Dungeon" }, min = 15, max = 25, art = 0, floors = { { 1 } } }
	local positions = {
		[first[1]] = { position = { 1, 0.25, 0.25 } },
		[second[1]] = { position = { 1, 0.25, 0.25 } },
		[third[1]] = { position = { 1, 0.5, 0.5 } },
	}
	local fixture = setmetatable({
		DungeonJournalData = { instances = { [mapID] = entry, [otherMap] = entry } },
		DungeonJournalBosses = positions,
		NewModule = function(_, name, spec)
			modules[name] = spec
			spec.db = ns.CopyDefaults(spec.defaults, name == "GroupFinder" and { composition = false } or {})
			spec.cdb = spec.charDefaults and ns.CopyDefaults(spec.charDefaults, {})
			return spec
		end,
		GetModule = function(_, name) return modules[name] end,
		OnAddOnLoaded = function(addon, fn) if addon == "Blizzard_GroupFinder_VanillaStyle" then fn() end end,
		AddMapFilterEntry = function() end,
	}, { __index = ns })
	modules.LootSources = { DropRate = function() return "rate" end }
	local activity = { categoryID = 2, mapID = mapID, shortName = "Dungeon", minLevelSuggestion = 15, maxLevelSuggestion = 25 }
	local activities = {
		[1] = activity,
		[2] = { categoryID = 2, mapID = otherMap, shortName = "Other dungeon" },
		[3] = { categoryID = 114, mapID = mapID, shortName = "Dungeon" },
	}
	local result = { activityIDs = { 1 }, numMembers = 1, hasSelf = false }
	local secret = {}
	local linkedItem
	local fontColor = { GetRGB = function() return 1, 0.82, 0 end }
	local env = setmetatable({
		GRAY_FONT_COLOR = fontColor, NORMAL_FONT_COLOR = fontColor,
		LFGBrowseFrame = false, LFGListingFrame = false, LFGParentFrame = false, QuestLogQuests_Update = false,
		Menu = { ModifyMenu = function(tag, fn)
			assert(tag == "MENU_LFG_BROWSE_ACTIVITY")
			menuHook = fn
		end },
		LFGBrowseSearchEntry_Update = function() end,
		hooksecurefunc = function(method, fn)
			assert(method == "LFGBrowseSearchEntry_Update")
			resultHook = fn
		end,
		CreateAtlasMarkup = function() return "*" end,
		C_LFGList = {
			GetActivityInfoTable = function(id) return activities[id] end,
			GetSearchResultInfo = function(id) assert(id == 41) return result end,
		},
		LFGUtil_GetActivityInfoName = function(info) return info.shortName end,
		GetRealZoneText = function() end,
		C_Item = {
			GetItemInfo = function(id) return "Item " .. id, "item:" .. id end,
			GetItemIconByID = function() return 134400 end,
		},
		HandleModifiedItemClick = function(link) linkedItem = link end,
		CreateFrame = function(kind, _, parent)
			local frame = NewFrame(kind)
			frame.GetParent = function() return parent end
			frame.IsVisible = function(self) return self:IsShown() and (not parent or parent:IsVisible()) end
			frame.wishlistStar, frame.upgrade = false, false
			return frame
		end,
	}, { __index = _G })
	fixture.Secret = function(value) return value == secret end
	LoadModuleFiles("Modules/DungeonJournal.lua", env, "ForeverPlus", fixture)
	LoadModuleFiles("Modules/GroupFinder.lua", env, "ForeverPlus", fixture)
	local journal, finder = modules.DungeonJournal, modules.GroupFinder
	local P = fixture.DungeonJournalPrivate
	local cleared
	journal.BossLoot = function(boss)
		if boss == first then return { { id = 10 }, { id = 11 } } end
		if boss == second then return { { id = 10 } } end
		return cleared and {} or { { id = 12 } }
	end
	local panel = NewFrame("Frame")
	panel.tabs = { loot = NewFrame("Button"), bosses = NewFrame("Button") }
	panel.entries.rows, panel.entries.content = {}, NewFrame("Frame")
	P.frame, P.selection, P.selectedTab = panel, mapID, "loot"
	finder:OnLogin()
	local row = NewFrame("Button")
	local hint = NewFrame("FontString")
	row.resultID = 41
	row.ActivityName.GetText = function() return activity.shortName end
	row.ActivityName.GetRight = function() return 140 end
	row.DataDisplay.GetLeft = function() return 380 end
	row.CreateFontString = function() return hint end
	hint.SetText = function(self, text) self.text = text end
	hint.GetStringWidth = function(self) return #self.text * 7 end
	resultHook(row)

	local function ClickStar(lootRow)
		local star = lootRow.wishlistStar
		assert(star:IsShown(), "loot rows have a clickable wishlist star")
		star:GetScript("OnClick")(star)
	end
	P.Render(true)
	local loot = panel.entries.rows
	loot[1]:GetScript("OnClick")(loot[1], "LeftButton")
	assert(linkedItem == "item:10", "the loot row still supports modified item clicks")
	ClickStar(loot[1])
	assert(journal.WantedLootCount(mapID) == 1 and loot[1].wishlistStar.icon:GetAlpha() == 1
		and loot[3].wishlistStar.icon:GetAlpha() == 1, "one star marks the same item on every row for this dungeon")
	assert(hint:IsShown() and hint.text:find(fixture.L.JOURNAL_WISH_COUNT_ONE:format(1), 1, true),
		"an already visible result refreshes with the singular wishlist count")
	ClickStar(loot[2])
	assert(journal.WantedLootCount(mapID) == 2 and journal.WantedLootCount(otherMap) == 0,
		"two unique items count once each in their own dungeon")
	assert(hint.text:find(fixture.L.JOURNAL_WISH_COUNT:format(2), 1, true), "the search result shows the plural count")

	row.DataDisplay.GetLeft = function() return 285 end
	resultHook(row)
	assert(hint:IsShown() and hint.text == "(15–25)  ·  * 2", "a narrow result keeps the levels and uses a compact count")
	row.DataDisplay.GetLeft = function() return 380 end

	local initializer
	local empty = function() return ipairs({}) end
	local desc = {
		IsCheckbox = function() return true end,
		HasElements = function() return false end,
		AddInitializer = function(_, fn) initializer = fn end,
		EnumerateElementDescriptions = empty,
		GetData = function() return 1 end,
	}
	menuHook(nil, { EnumerateElementDescriptions = function() return ipairs({ desc }) end })
	local menuRow = {
		fontString = NewFrame("FontString"),
		AttachFontString = function() return hint end,
	}
	menuRow.fontString.GetText = function() return "   Dungeon" end
	initializer(menuRow, desc)
	assert(hint.text:find(fixture.L.JOURNAL_WISH_COUNT:format(2), 1, true), "the activity dropdown shows the count beside the dungeon")

	P.selectedTab = "bosses"
	P.Render(false)
	assert(loot[1].selectedArt:IsShown() and loot[2].selectedArt:IsShown() and not loot[3].selectedArt:IsShown()
		and not loot[1].wishlistStar:IsShown(), "boss rows glow only for bosses with wanted loot and hide recycled stars")
	local drawPins = uv(uv(P.Render, "DrawMap"), "DrawBossPins")
	P.mapPage = 1
	local image = { bossPins = {}, viewport = NewFrame("Frame"), hasArt = true }
	drawPins(image, entry)
	assert(image.bossPins[1].wishlistStar:IsShown() and not image.bossPins[2].wishlistStar:IsShown(),
		"a shared map pin glows if any boss on that pin has a wish")

	finder.db.dungeonLevels = false
	result.activityIDs = secret
	resultHook(row)
	assert(not hint:IsShown(), "protected result data clears recycled annotations")
	result.activityIDs = { 3 }
	resultHook(row)
	assert(not hint:IsShown(), "only dungeon activities get wishlist counts")
	result.activityIDs = { 2 }
	row.ActivityName.GetText = function() return "Other dungeon" end
	resultHook(row)
	assert(not hint:IsShown(), "an unrelated dungeon has no count")
	result.activityIDs = { 2, 1 }
	row.ActivityName.GetText = function() return activity.shortName end
	resultHook(row)
	assert(hint:IsShown(), "a named matching activity in a multi-dungeon listing gets its own count")
	activities[2].shortName = activity.shortName
	resultHook(row)
	assert(not hint:IsShown(), "a shared name cannot assign a wishlist count to a different map")
	activities[2].shortName = "Other dungeon"
	resultHook(row)

	local saved = journal.cdb
	journal.cdb = ns.CopyDefaults(journal.charDefaults, {})
	assert(journal.WantedLootCount(mapID) == 0, "a character without saved data starts with an empty wishlist")
	journal.cdb = ns.CopyDefaults(journal.charDefaults, saved)
	assert(journal.WantedLootCount(mapID) == 2, "reload keeps saved stars")
	journal.db.lootWishlist = false
	journal:OnOptionChanged("lootWishlist")
	drawPins(image, entry)
	assert(not hint:IsShown() and not loot[1].selectedArt:IsShown() and not image.bossPins[1].wishlistStar:IsShown(),
		"turning the option off clears the indicators")
	journal.db.lootWishlist = true
	journal:OnOptionChanged("lootWishlist")
	P.selectedTab = "loot"
	P.Render(false)
	ClickStar(loot[3])
	ClickStar(loot[2])
	assert(journal.WantedLootCount(mapID) == 0 and not saved.lootWishlist[mapID] and not hint:IsShown(),
		"removing the last wishes clears the count, including through a duplicate row")
	ClickStar(loot[4])
	cleared = true
	P.Render(false)
	assert(loot[4]:IsShown() and loot[4].item.id == 12 and not loot[4].item.boss,
		"a saved wish remains available when its source data is cleared")
	ClickStar(loot[4])
	assert(not loot[4]:IsShown() and not hint:IsShown(), "a wish with missing source data can still be removed")
	print("dungeon journal loot wishlist and Group Finder counts OK")
end

-- LootSources: GameObject hover name + location capture and shipped/QuestieDB object name resolution
do
	local loot = ns:GetModule("LootSources")
	local german = GetLocale() == "deDE"
	assert(loot.SourceName("object:3662") == (german and "Nahrungsmittelkiste" or "Food Crate"),
		"shipped object:3662 resolves to localized name instead of generic Objekt 3662")

	local onObjectTooltip = uv(loot.OnInitialize, "OnObjectTooltip")
	assert(type(onObjectTooltip) == "function", "LootSources registers object hover tooltip callback")

	WithMocks({
		GameTooltip = { IsForbidden = function() return false end },
		GameTooltipTextLeft1 = { GetText = function() return "Alte Holzkiste" end },
		GetTime = function() return 500 end,
		IsFishingLoot = function() return false end,
		GetNumLootItems = function() return 1 end,
		GetLootSlotType = function() return Enum.LootSlotType.Item end,
		GetLootSlotLink = function() return "|Hitem:4541::::::::1:::::::|h[Grobkörniges Brot]|h" end,
		GetLootSourceInfo = function() return "GameObject-0-1-0-0-888366-0000000001", 1 end,
		UnitGUID = function() return nil end,
		GetInstanceInfo = function() return "", "none", 0, "", 0, 0, false, 0 end,
		C_Map = { GetBestMapForUnit = function() return 1426 end },
		tContains = function(list, value)
			for _, item in ipairs(list) do if item == value then return true end end
			return false
		end,
	}, function()
		local oldRecord = loot.db.record
		local oldCount = loot.count
		loot.db.record = true
		ns.db.lootSources["object:888366"] = nil
		onObjectTooltip(GameTooltip)
		loot.CaptureWindow()
		local entry = ns.db.lootSources["object:888366"]
		assert(entry and entry.name == "Alte Holzkiste", "object loot records hovered GameObject name")
		assert(entry.locations and entry.locations[1] == 1426, "object loot records zone location")
		ns.db.lootSources["object:888366"] = nil
		loot.db.record, loot.count = oldRecord, oldCount
	end)

	local oldGet = ns.QuestieDB.Get
	ns.QuestieDB.Get = function()
		return {
			l10n = { currentLocale = GetLocale(), GetProvenance = function(tbl, id, field)
				return tbl == "Object" and id == 888367 and field == "name"
			end },
			Object = { Get = function(id, field)
				if id == 888367 and field == "name" then return "Geheime Truhe" end
			end },
		}
	end
	assert(loot.SourceName("object:888367") == "Geheime Truhe", "QuestieDB Object fallback resolves unknown object IDs")
	ns.QuestieDB.Get = oldGet
	print("loot source object names and hover capture OK")
end
