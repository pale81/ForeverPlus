(function()
	local workshop, bankView = ns:GetModule("Workshop"), ns:GetModule("BankView")
	local savedFrame, savedHook, savedStock = CreateFrame, hooksecurefunc, bankView.GetCraftingStock
	local savedProfessionsFrame, savedProfessions = ProfessionsFrame, Professions
	local savedRecipeTypes, savedItemInfo = Enum.TradeskillRecipeType, C_Item.GetItemInfo
	local savedTradeSkill, savedTracker, savedMenu = C_TradeSkillUI, ObjectiveTrackerFrame, Menu
	local savedQuestMap = QuestMapFrame
	local oldDate, oldGetName = rawget(_G, "date"), rawget(_G, "ForeverPlusWorkshop")
	local bags, bank, recorded = { [0] = { [11] = 2 }, [1] = { [11] = 1 } }, nil, nil
	local oldTrackerPanel = rawget(_G, "ForeverPlusWorkshopTracker")
	local listeners = upvalue(ns.RegisterEvent, "listeners")
	local saves = workshop.cdb.recipes
	bankView.GetCraftingStock = function() return bags, bank, recorded end
	date = os.date
	local linkButton, shortcut, shortcutIcon, hoverBlend
	CreateFrame = function(kind, name, parent)
		local frame = savedFrame(kind, name, parent)
		frame.GetParent = function() return parent end
		frame.SetSize = function(self, width, height) self.w, self.h = width, height end
		frame.SetHeight = function(self, height) self.h = height end
		frame.SetPoint = function(self, ...) self.anchor = { ... } end
		frame.SetChecked = function(self, checked) self.checked = checked end
		if parent and parent == linkButton then
			shortcut = frame
			frame.CreateTexture = function(_, _, layer)
				shortcutIcon = CreateFrame("Texture")
				shortcutIcon.layer = layer
				shortcutIcon.SetTexture = function(self, asset) self.asset = asset end
				return shortcutIcon
			end
			frame.SetHighlightTexture = function(_, _, blend) hoverBlend = blend end
		end
		frame.SetText = function(self, value) self.text = value end
		frame.SetNumber = frame.SetText
		frame.GetText = function(self) return self.text end
		frame.SetEnabled = function(self, enabled) self.enabled = enabled end
		frame.Hide = function(self)
			if self.shown then
				self.shown = false
				local script = self:GetScript("OnHide")
				if script then script(self) end
			end
		end
		frame.CreateFontString = function() return CreateFrame("FontString") end
		return frame
	end
	local page, form = CreateFrame("Frame"), CreateFrame("Frame")
	linkButton = CreateFrame("Button", nil, page)
	page.LinkButton, page.SchematicForm = linkButton, form
	form.isRecraft = false
	ProfessionsFrame = { CraftingPage = page }
	Professions = { InLocalCraftingMode = function() return true end }
	Enum.TradeskillRecipeType = { Item = 1, Salvage = 2, Enchant = 3 }
	local function Slot(id, quantity, required)
		return { required = required, quantityRequired = quantity, reagents = { { itemID = id } } }
	end
	local function Schematic(yield, slots)
		return { recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false,
			quantityMin = yield, reagentSlotSchematics = slots }
	end
	local allocation = { GetQuantity = function() return 1 end, GetReagent = function() return { itemID = 15 } end }
	local recipe, schematic, transactionSchematic, level
	local transaction = {
		GetRecipeSchematic = function() return transactionSchematic end,
		GetReagentSlotSchematic = function(_, index)
			assert(index == 3)
			return transactionSchematic.reagentSlotSchematics[index]
		end,
		EnumerateAllocations = function() return ipairs({ allocation }) end,
	}
	form.GetTransaction = function() return transaction end
	form.GetRecipeInfo = function() return recipe end
	form.GetCurrentRecipeLevel = function() return level end
	form.Init = function(self, info, data, rank)
		data.recipeID = info.recipeID
		if not recipe or recipe.recipeID ~= info.recipeID then transactionSchematic = data end
		recipe, schematic, level = info, data, rank
		self.recipeSchematic = data
	end
	C_TradeSkillUI = { GetRecipeSchematic = function(id, recraft, rank)
		assert(id == recipe.recipeID and not recraft and rank == level)
		return schematic
	end }
	local tracker = CreateFrame("Frame")
	tracker.NineSlice = CreateFrame("Frame", nil, tracker)
	local bottom, left, collapsed = 400, 900, false
	tracker.GetLeft = function() return left end
	tracker.NineSlice.GetBottom = function() return bottom end
	tracker.Update = function() end
	tracker.IsCollapsed = function() return collapsed end
	ObjectiveTrackerFrame = tracker
	local questMenu, settings = nil, {}
	QuestMapFrame = { QuestsFrame = { ScrollFrame = { SettingsDropdown = settings } } }
	Menu = { ModifyMenu = function(tag, callback)
		assert(tag == "MENU_QUEST_MAP_FRAME_SETTINGS")
		questMenu = callback
	end }
	hooksecurefunc = function(frame, method, callback)
		assert((frame == form and method == "Init") or (frame == tracker and (method == "Update" or method == "SetAlpha")),
			"workshop only post-hooks native recipe selection and tracker layout")
		local underlying = frame[method]
		frame[method] = function(self, ...)
			underlying(self, ...)
			callback(self, ...)
		end
	end
	local loaded = { [11] = "Linen", [15] = "Wool" }
	C_Item.GetItemInfo = function(id) return loaded[id] end
	workshop:OnLogin()
	hooksecurefunc = savedHook

	local function Fire(event, ...)
		local callback = listeners[event] and listeners[event][workshop]
		assert(callback, "workshop listens for " .. event)
		callback(workshop, event, ...)
	end
	local function Click(button)
		button:GetScript("OnClick")(button)
	end
	local function Save(window, quantity)
		window.quantity:SetText(quantity)
		Click(window.apply)
	end
	local function Ingredient(window, id)
		for _, row in ipairs(window.materials.rows) do
			if row:IsShown() and row.itemID == id then return row end
		end
	end

	local openFromFilter, filterEnabled
	workshop.AddMenuEntries({
		CreateCheckbox = function() return {} end,
		CreateButton = function(_, label, callback)
			assert(label == ns.L.WORKSHOP_OPEN)
			openFromFilter = callback
			return { SetEnabled = function(_, enabled) filterEnabled = enabled end }
		end,
	})
	assert(filterEnabled() and openFromFilter, "the profession filter offers the workshop action")
	assert(shortcut and shortcut.anchor[2] == linkButton and shortcut.anchor[3] == "RIGHT")
	assert(shortcutIcon.asset == [[Interface\Icons\INV_Misc_Note_01]] and shortcutIcon.layer == "OVERLAY"
		and shortcutIcon.w == 17 and shortcutIcon.h == 17 and hoverBlend == "ADD",
		"the shortcut uses a foreground parchment texture and an additive hover highlight")
	Click(shortcut)
	local window = _G.ForeverPlusWorkshop
	assert(window:IsShown() and window.noRecipes:IsShown() and not window.apply.enabled)
	local cloth = Slot(11, 2, true)
	local secondSlot = Slot(14, 3, true)
	secondSlot.slotIndex = 7 -- transaction allocation tables are indexed by schematic order
	secondSlot.reagents[2] = { itemID = 15 }
	form:Init({ recipeID = 1, name = "Bolts" }, Schematic(2, { cloth, Slot(12, 1, false), secondSlot }))
	assert(window.apply.enabled and window.quantity.text == 1)
	Save(window, "0")
	assert(not next(saves), "zero quantity cannot create a pin")
	Save(window, "5")
	assert(saves["1"].quantity == 5 and saves["1"].ingredients[15] == 3,
		"save desired output and the chosen material per production")

	local boots = { recipeID = 2, name = "Boots" }
	form:Init(boots, Schematic(1, { Slot(11, 20, true) }), 1)
	form:Init(boots, Schematic(1, { Slot(11, 2, true), Slot(13, 1, true) }), 2)
	Save(window, "2")
	assert(saves["2:2"].quantity == 2 and not Ingredient(window, 12) and not Ingredient(window, 14))
	local linen = Ingredient(window, 11)
	assert(linen.values[1].text == 10 and linen.values[2].text == 3
		and linen.values[3].text == "—" and linen.values[4].text == "~7", "reserve a shared stock once")
	assert(Ingredient(window, 13).label.text == ns.L.WORKSHOP_ITEM:format(13))
	loaded[13] = "Thread"
	Fire("GET_ITEM_INFO_RECEIVED", 13, true)
	assert(Ingredient(window, 13).label.text == "Thread", "load uncached names while visible")

	bank, recorded = { [11] = 5 }, os.time()
	local stockListeners = upvalue(bankView.SetStockListener, "stockListeners")
	local snapshotListener = stockListeners[workshop]
	snapshotListener()
	linen = Ingredient(window, 11)
	assert(linen.values[3].text == 5 and linen.values[4].text == 2)
	bags[0][11] = 5
	Fire("BAG_UPDATE_DELAYED")
	assert(Ingredient(window, 11).values[4].text == 0, "bag updates recompute shortages")

	Click(window.track)
	local panel = _G.ForeverPlusWorkshopTracker
	assert(workshop.cdb.trackMissing and window.track.checked and panel:IsShown())
	assert(panel.lines[1].text == ns.L.WORKSHOP_TRACK_LINE:format(2, "Thread")
		and panel.lines[2].text == ns.L.WORKSHOP_TRACK_LINE:format(9, "Wool")
		and not panel.lines[3]:IsShown(), "tracker shows only positive shortages")
	assert(panel.anchor[2] == tracker.NineSlice, "tracker docks below native objectives")
	bottom = 65
	tracker.NineSlice:GetScript("OnSizeChanged")(tracker.NineSlice)
	assert(panel.anchor[3] == "TOPLEFT", "tracker follows native content resizing without an Update callback")
	left = 10
	tracker:Update()
	assert(panel.anchor[1] == "TOPLEFT" and panel.anchor[3] == "TOPRIGHT", "tracker avoids left screen edge")
	collapsed = true
	tracker:Update()
	assert(not panel:IsShown(), "native collapse hides the shopping tracker")
	collapsed = false
	tracker:Update()
	tracker:Hide()
	assert(panel:IsShown() and panel.anchor[3] == "TOPRIGHT", "show tracked materials with no tracked quests")
	tracker:SetAlpha(0)
	assert(not panel:IsShown(), "native tracker fades hide the workshop section")
	tracker:SetAlpha(0.5)
	assert(panel:IsShown() and panel.content:GetAlpha() == 0.5, "intermediate opacity follows the native tracker")
	tracker:SetAlpha(1)

	Click(shortcut)
	assert(not window:IsShown() and listeners.BAG_UPDATE_DELAYED[workshop])
	bags[0][13] = 2
	bank[15] = 9
	snapshotListener()
	assert(not panel:IsShown(), "hidden worksheet still updates from bags and bank and hides completed shortages")
	bank[15] = nil
	Fire("BAG_UPDATE_DELAYED")
	assert(panel:IsShown() and panel.lines[1].text == ns.L.WORKSHOP_TRACK_LINE:format(9, "Wool"),
		"the tracker reappears when an ingredient runs short")
	local questToggle, logLines = nil, {}
	local menu = {
		CreateDivider = function() end,
		CreateButton = function() end,
		CreateTitle = function(_, line) logLines[#logLines + 1] = line end,
		CreateCheckbox = function(_, label, checked, toggle)
			assert(label == ns.L.WORKSHOP_TRACK and checked())
			questToggle = toggle
			return { SetResponse = function() end }
		end,
	}
	local questRoot = { CreateDivider = function() end, CreateButton = function() return menu end }
	questMenu({}, questRoot)
	assert(not questToggle and #logLines == 0, "other menus sharing the same tag stay unchanged")
	questMenu(settings, questRoot)
	assert(logLines[1] == panel.lines[1].text and questToggle, "the quest log exposes the tracking switch and shortages")
	questToggle()
	assert(not workshop.cdb.trackMissing and not panel:IsShown() and not listeners.BAG_UPDATE_DELAYED[workshop])
	Click(shortcut)
	page:Hide()
	Click(window.recipes.rows[1])
	assert(window.quantity.text == 5 and window.apply.enabled)
	Save(window, "1")
	assert(saves["1"].quantity == 1 and Ingredient(window, 11).values[1].text == 6)
	Click(window.apply)
	assert(saves["1"].quantity == 1, "saving a second time replaces the same pin")
	window:Hide()
	assert(not listeners.BAG_UPDATE_DELAYED[workshop], "closed worksheet does not watch bags")
	SlashCmdList.FOREVERPLUS("werkstatt")
	assert(window:IsShown() and Ingredient(window, 11).values[1].text == 6, "reopen saved pins without the profession UI")
	Click(window.recipes.rows[1].remove)
	assert(not saves["1"] and Ingredient(window, 11).values[1].text == 4 and not Ingredient(window, 15),
		"removing a pin removes only its ingredients and share of demand")
	ns.SetOption("Workshop", "enabled", false)
	assert(not filterEnabled() and not shortcut:IsShown() and not window:IsShown()
		and not listeners.BAG_UPDATE_DELAYED[workshop] and saves["2:2"],
		"disable closes the window and retains character plans")

	wipe(saves)
	CreateFrame, bankView.GetCraftingStock, date = savedFrame, savedStock, oldDate
	ProfessionsFrame, Professions = savedProfessionsFrame, savedProfessions
	ObjectiveTrackerFrame, Menu, QuestMapFrame = savedTracker, savedMenu, savedQuestMap
	Enum.TradeskillRecipeType, C_Item.GetItemInfo, C_TradeSkillUI = savedRecipeTypes, savedItemInfo, savedTradeSkill
	_G.ForeverPlusWorkshop, _G.ForeverPlusWorkshopTracker = oldGetName, oldTrackerPanel
	ns.SetOption("Workshop", "enabled", true)
	print("workshop selection, quantities and stock OK")
end)()
