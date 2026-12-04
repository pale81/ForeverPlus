(function()
	local workshop, bankView = ns:GetModule("Workshop"), ns:GetModule("BankView")
	local savedFrame, savedHook, savedStock = CreateFrame, hooksecurefunc, bankView.GetCraftingStock
	local savedProfessionsFrame, savedProfessions = ProfessionsFrame, Professions
	local savedRecipeTypes, savedItemInfo = Enum.TradeskillRecipeType, C_Item.GetItemInfo
	local savedTradeSkill = C_TradeSkillUI
	local oldDate, oldGetName = rawget(_G, "date"), rawget(_G, "ForeverPlusWorkshop")
	local bags, bank, recorded = { [0] = { [11] = 2 }, [1] = { [11] = 1 } }, nil, nil
	local listeners = upvalue(ns.RegisterEvent, "listeners")
	local saves = workshop.cdb.recipes
	bankView.GetCraftingStock = function() return bags, bank, recorded end
	date = os.date
	CreateFrame = function(kind, name, parent)
		local frame = savedFrame(kind, name, parent)
		frame.GetParent = function() return parent end
		frame.SetSize = function(self, width, height) self.w, self.h = width, height end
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
	page.SchematicForm = form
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
	hooksecurefunc = function(frame, method, callback)
		assert(frame == form and method == "Init", "workshop only post-hooks the schematic form")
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
	assert(filterEnabled(), "the profession filter offers the workshop action")
	openFromFilter()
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
	local snapshotListener = upvalue(bankView.SetWorkshopListener, "snapshotChanged")
	snapshotListener()
	linen = Ingredient(window, 11)
	assert(linen.values[3].text == 5 and linen.values[4].text == 2)
	bags[0][11] = 5
	Fire("BAG_UPDATE_DELAYED")
	assert(Ingredient(window, 11).values[4].text == 0, "bag updates recompute shortages")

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
	assert(not filterEnabled() and not window:IsShown() and not listeners.BAG_UPDATE_DELAYED[workshop] and saves["2:2"],
		"disable closes the window and retains character plans")

	wipe(saves)
	CreateFrame, bankView.GetCraftingStock, date = savedFrame, savedStock, oldDate
	ProfessionsFrame, Professions = savedProfessionsFrame, savedProfessions
	Enum.TradeskillRecipeType, C_Item.GetItemInfo, C_TradeSkillUI = savedRecipeTypes, savedItemInfo, savedTradeSkill
	_G.ForeverPlusWorkshop = oldGetName
	ns.SetOption("Workshop", "enabled", true)
	print("workshop selection, quantities and stock OK")
end)()
