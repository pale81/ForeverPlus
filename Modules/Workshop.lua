-- A per-character list of desired outputs and their combined shopping list.
local _, ns = ...
local L = ns.L
local NOTE_ICON = [[Interface\Icons\INV_Misc_Note_01]]
local BankView = ns:GetModule("BankView")
local Workshop = ns:NewModule("Workshop", {
	title = L.WORKSHOP_TITLE,
	defaults = { enabled = true },
	charDefaults = { recipes = {}, trackMissing = false },
	options = {
		{ key = "enabled", type = "toggle", name = L.WORKSHOP_TITLE, desc = L.WORKSHOP_DESC },
	},
})

local function PlainTable(value)
	return type(value) == "table" and not ns.Secret(value)
end

local function PlainText(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then return value end
end

local function PositiveInteger(value)
	value = ns.Number(value)
	if value and value > 0 and value < math.huge and value == math.floor(value) then return value end
end

local function ItemID(reagent)
	return PlainTable(reagent) and PositiveInteger(reagent.itemID)
end

local function AddIngredient(ingredients, id, quantity)
	ingredients[id] = (ingredients[id] or 0) + quantity
end

local function AddSlot(ingredients, slot, index, transaction)
	local reagents = slot.reagents
	if not PlainTable(reagents) then return false end
	local choice = ItemID(reagents[1])
	local variables = PlainTable(slot.variableQuantities) and slot.variableQuantities
	local hasVariables = variables and #variables > 0
	local remaining = PositiveInteger(slot.quantityRequired)
	local allowed = {}
	if #reagents > 1 then
		for _, reagent in ipairs(reagents) do
			local id = ItemID(reagent)
			if id then allowed[id] = true end
		end
	end
	local source = next(allowed) and transaction and transaction:GetReagentSlotSchematic(index)
	if PlainTable(source) and ns.Number(source.slotIndex) == ns.Number(slot.slotIndex)
		and ns.Number(source.dataSlotIndex) == ns.Number(slot.dataSlotIndex) then
		for _, allocation in transaction:EnumerateAllocations(index) do
			local id = ItemID(allocation:GetReagent())
			local allocated = PositiveInteger(allocation:GetQuantity())
			if id and allowed[id] and allocated then
				choice = id
				if hasVariables then break end
				if not remaining then return false end
				local used = math.min(remaining, allocated)
				AddIngredient(ingredients, id, used)
				remaining = remaining - used
				if remaining == 0 then return true end
			end
		end
	end
	if not choice then return false end
	if hasVariables then
		for _, variable in ipairs(variables) do
			if PlainTable(variable) and ItemID(variable.reagent) == choice then
				remaining = PositiveInteger(variable.quantity)
				break
			end
		end
	end
	if not remaining then return false end
	AddIngredient(ingredients, choice, remaining)
	return true
end

local function ReadRecipe(form)
	local recipe = form:GetRecipeInfo()
	if not PlainTable(recipe) or ns.Secret(recipe.isGatheringRecipe) or recipe.isGatheringRecipe then return end
	local id = PositiveInteger(recipe.recipeID)
	local name = PlainText(recipe.name)
	if not (id and name) or ns.Secret(form.isRecraft) or form.isRecraft then return end
	local level = PositiveInteger(form:GetCurrentRecipeLevel())
	-- Blizzard can keep the transaction from the previous rank when only the recipe level changes.
	local schematic = form.recipeSchematic
	if level then schematic = C_TradeSkillUI.GetRecipeSchematic(id, false, level) end
	if not PlainTable(schematic) or PositiveInteger(schematic.recipeID) ~= id
		or not PlainTable(schematic.reagentSlotSchematics) or ns.Secret(schematic.isRecraft) or schematic.isRecraft then return end
	local recipeType = ns.Number(schematic.recipeType)
	if recipeType ~= Enum.TradeskillRecipeType.Item and recipeType ~= Enum.TradeskillRecipeType.Enchant then return end
	local transaction = form:GetTransaction()
	if not PlainTable(transaction) then transaction = nil end
	local key = level and ("%d:%d"):format(id, level) or tostring(id)
	local ingredients = {}
	for index, slot in ipairs(schematic.reagentSlotSchematics) do
		if not PlainTable(slot) or ns.Secret(slot.required) or ns.Secret(slot.hiddenInCraftingForm) then return end
		if slot.required and not slot.hiddenInCraftingForm and not AddSlot(ingredients, slot, index, transaction) then
			return -- A required ingredient could not be represented as an item.
		end
	end
	return {
		key = key, name = name, level = level, icon = PositiveInteger(schematic.icon),
		outputItemID = PositiveInteger(schematic.outputItemID),
		yield = PositiveInteger(schematic.quantityMin) or 1, ingredients = ingredients,
	}
end

local function BuildShoppingList(recipes, bags, bank)
	local totals, rows = {}, {}
	for _, recipe in pairs(recipes) do
		local crafts = math.ceil(recipe.quantity / recipe.yield)
		for id, quantity in pairs(recipe.ingredients) do
			totals[id] = (totals[id] or 0) + quantity * crafts
		end
	end
	for id, required in pairs(totals) do
		local carried = 0
		for _, bag in pairs(bags) do carried = carried + (bag[id] or 0) end
		local stored = bank and (bank[id] or 0)
		rows[#rows + 1] = { id = id, required = required, bags = carried, bank = stored,
			missing = math.max(0, required - carried - (stored or 0)) }
	end
	return rows
end

local WIDTH, HEIGHT, ROW = 530, 536, 24
local LIST_WIDTH = WIDTH - 55
local MAX_QUANTITY = 9999
local COLUMNS = { 56, 58, 61, 61 }
local window, page, form, shortcut, formKey, editorRecipe, editorFromForm, pending
local waitingForItems = {}
local outputBackfillChecked = {}
local Refresh, UpdateWatches

local function ResolveLegacyOutput(recipe)
	if recipe.outputItemID ~= nil or outputBackfillChecked[recipe.key] then
		return
	end
	outputBackfillChecked[recipe.key] = true
	if not (C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic) then
		return
	end
	local recipeID = type(recipe.key) == "string" and tonumber(recipe.key:match("^(%d+)"))
	if not recipeID then
		return
	end
	local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false, recipe.level)
	local outID = ok and PlainTable(schematic) and PositiveInteger(schematic.outputItemID)
	if outID then
		recipe.outputItemID = outID
	end
end

local function RecipeName(recipe)
	return recipe.level and L.WORKSHOP_RANK:format(recipe.name, recipe.level) or recipe.name
end

local function Text(parent, font, value)
	local text = parent:CreateFontString(nil, "ARTWORK", font)
	text:SetText(value or "")
	return text
end

local function Button(parent, label, width, click)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, 22)
	button:SetText(label)
	button:SetScript("OnClick", ns.Measured("Workshop: " .. label, click))
	return button
end

local function List(parent, y, height)
	local inset = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")
	inset:SetPoint("TOPLEFT", 12, y)
	inset:SetPoint("TOPRIGHT", -12, y)
	inset:SetHeight(height + 8)
	local scroll = CreateFrame("ScrollFrame", nil, inset, "ScrollFrameTemplate")
	scroll:SetSize(LIST_WIDTH, height)
	scroll:SetPoint("TOPLEFT", 5, -4)
	scroll:EnableMouseWheel(true)
	scroll:SetPanExtent(ROW)
	scroll.ScrollBar:ClearAllPoints()
	scroll.ScrollBar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 4, 0)
	scroll.ScrollBar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 4, 0)
	scroll.ScrollBar:SetHideIfUnscrollable(true)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(LIST_WIDTH, height)
	scroll:SetScrollChild(content)
	scroll.content, scroll.rows = content, {}
	return scroll
end

local function ShowRows(scroll, count)
	for index = count + 1, #scroll.rows do scroll.rows[index]:Hide() end
	local height = math.max(scroll:GetHeight(), count * ROW)
	scroll.content:SetHeight(height)
	scroll:UpdateScrollChildRect()
	scroll:SetVerticalScroll(math.min(ns.Number(scroll:GetVerticalScroll(), 0), height - scroll:GetHeight()))
end

local function MakeRow(scroll, index)
	local row = CreateFrame("Button", nil, scroll.content)
	scroll.rows[index] = row
	row:SetSize(LIST_WIDTH, ROW)
	row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW)
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(19, 19)
	row.icon:SetPoint("LEFT", 3, 0)
	row.label = Text(row, "GameFontHighlight")
	row.label:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
	row.label:SetJustifyH("LEFT")
	row.label:SetWordWrap(false)
	return row
end

local function Column(parent, offset, width, font, value)
	local text = Text(parent, font, value)
	text:SetWidth(width)
	text:SetPoint("RIGHT", parent, "RIGHT", -offset, 0)
	text:SetJustifyH("CENTER")
	return text
end

local function SetEditor(recipe, fromForm, message)
	editorRecipe, editorFromForm = recipe, fromForm
	local saved = recipe and Workshop.cdb.recipes[recipe.key]
	if saved and not saved.outputItemID and recipe.outputItemID then
		saved.outputItemID = recipe.outputItemID
	end
	window.selected:SetText(recipe and RecipeName(recipe) or message or L.WORKSHOP_SELECT)
	window.quantity:ClearFocus()
	window.quantity:SetNumber(saved and saved.quantity or 1)
	window.quantity:SetEnabled(recipe ~= nil)
	window.apply:SetEnabled(recipe ~= nil)
	window.apply:SetText(saved and L.WORKSHOP_SAVE or L.WORKSHOP_PIN)
end

local function CurrentRecipe()
	if not (form and page:IsVisible() and Professions.InLocalCraftingMode()) then return end
	return ReadRecipe(form)
end

local function SelectCurrent(force)
	local recipe = CurrentRecipe()
	local key = recipe and recipe.key
	if force or (key ~= formKey and (key or editorFromForm)) then
		local selected = form and page:IsVisible() and PlainTable(form:GetRecipeInfo())
		SetEditor(recipe, recipe ~= nil, selected and L.WORKSHOP_UNAVAILABLE or nil)
	end
	formKey = key
end

local function Apply()
	if not editorRecipe then return end
	local quantity = PositiveInteger(tonumber(window.quantity:GetText()))
	if not quantity or quantity > MAX_QUANTITY then
		window.quantity:SetFocus()
		return
	end
	local recipe = editorFromForm and CurrentRecipe() or not editorFromForm and editorRecipe
	if not recipe or recipe.key ~= editorRecipe.key then
		SetEditor(nil, nil, L.WORKSHOP_UNAVAILABLE)
		return
	end
	recipe.quantity = quantity
	Workshop.cdb.recipes[recipe.key] = recipe
	SetEditor(recipe, editorFromForm)
	Refresh()
end

local function Remove(row)
	local key = row:GetParent().key
	Workshop.cdb.recipes[key] = nil
	if editorRecipe and editorRecipe.key == key then SelectCurrent(true) end
	Refresh()
end

local function HideTooltip(row)
	if GameTooltip:IsOwned(row) then GameTooltip:Hide() end
end

local function ProfitModule()
	local auction = ns:GetModule("Auction")
	if auction and auction.db and auction.db.craftProfit and auction.EvaluateCraft then
		return auction
	end
end

local function RecipeRow(scroll, index, recipe)
	local row = scroll.rows[index]
	if not row then
		row = MakeRow(scroll, index)
		row.label:SetPoint("RIGHT", row, "RIGHT", -148, 0)
		row.profit = Column(row, 130, 92, "GameFontHighlightSmall")
		row.profit:SetJustifyH("RIGHT")
		row.profit:SetWordWrap(false)
		row.count = Column(row, 84, 44, "GameFontHighlight")
		row.remove = Button(row, L.WORKSHOP_REMOVE, 82, Remove)
		row.remove:SetPoint("RIGHT")
		row:SetScript("OnClick", ns.Measured("Workshop: edit quantity", function(self)
			SetEditor(Workshop.cdb.recipes[self.key], false)
			window.quantity:SetFocus()
			window.quantity:HighlightText()
		end))
		row:SetScript("OnEnter", ns.Measured("Workshop: recipe profit tooltip", function(self)
			local auction = ProfitModule()
			if auction and self.profitEval and self.profitEval.hasAnyData then
				auction.ShowCraftProfitTooltip(self, self.profitTitle, self.profitEval, "ANCHOR_RIGHT")
			end
		end))
		row:SetScript("OnLeave", ns.Measured("Workshop: hide recipe profit tooltip", HideTooltip))
		row:SetScript("OnHide", ns.Measured("Workshop: hide recipe row", HideTooltip))
	end
	if row.key ~= recipe.key then HideTooltip(row) end
	row.key = recipe.key
	local name = RecipeName(recipe)
	row.label:SetText(name)
	row.icon:SetTexture(recipe.icon or 134400)
	row.count:SetText(recipe.quantity)
	local auction = ProfitModule()
	local shortProfit
	if auction then
		local crafts = math.ceil(recipe.quantity / recipe.yield)
		row.profitEval = auction.EvaluateCraft(recipe.ingredients, recipe.outputItemID, recipe.yield, crafts)
		row.profitTitle = L.AUCTION_PROFIT_TOOLTIP_CRAFT_TITLE:format(name, crafts * recipe.yield)
		shortProfit = auction.FormatShortProfit(row.profitEval)
	else
		row.profitEval, row.profitTitle = nil, nil
	end
	row.profit:SetText(shortProfit or "")
	row.profit:SetShown(shortProfit ~= nil)
	row.label:SetPoint("RIGHT", row, "RIGHT", shortProfit and -226 or -148, 0)
	row:Show()
end

function Workshop.FormatMissing(material)
	if not material.bank and material.missing > 0 then return ("~%d"):format(material.missing) end
	return material.missing
end

local function IngredientRow(scroll, index, material)
	local row = scroll.rows[index]
	if not row then
		row = MakeRow(scroll, index)
		row.label:SetWidth(LIST_WIDTH - 270)
		row.values = {}
		local offset = 0
		for i = #COLUMNS, 1, -1 do
			row.values[i] = Column(row, offset, COLUMNS[i], "GameFontHighlightSmall")
			offset = offset + COLUMNS[i]
		end
		row:SetScript("OnEnter", ns.Measured("Workshop: ingredient tooltip", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetItemByID(self.itemID)
			GameTooltip:Show()
		end))
		row:SetScript("OnLeave", ns.Measured("Workshop: hide ingredient tooltip", HideTooltip))
		row:SetScript("OnHide", ns.Measured("Workshop: hide ingredient row", HideTooltip))
	end
	if row.itemID ~= material.id then HideTooltip(row) end
	row.itemID = material.id
	row.label:SetText(material.name)
	row.icon:SetTexture(material.icon or 134400)
	row.values[1]:SetText(material.required)
	row.values[2]:SetText(material.bags)
	row.values[3]:SetText(material.bank or "—")
	row.values[4]:SetText(Workshop.FormatMissing(material))
	row.values[4]:SetTextColor(1, material.missing > 0 and 0.38 or 1, material.missing > 0 and 0.38 or 1)
	row:Show()
end

local function RenderLists(materials, stock, recorded)
	local recipes = {}
	for _, recipe in pairs(Workshop.cdb.recipes) do
		ResolveLegacyOutput(recipe)
		recipes[#recipes + 1] = recipe
	end
	table.sort(recipes, function(a, b)
		if a.name ~= b.name then return a.name < b.name end
		return a.key < b.key
	end)
	for index, recipe in ipairs(recipes) do RecipeRow(window.recipes, index, recipe) end
	ShowRows(window.recipes, #recipes)
	window.noRecipes:SetShown(#recipes == 0)
	window.track:SetChecked(Workshop.IsTracking())

	for index, material in ipairs(materials) do IngredientRow(window.materials, index, material) end
	ShowRows(window.materials, #materials)
	window.noMaterials:SetShown(#materials == 0 and #recipes > 0)
	window.bank:SetText(recorded and stock and L.WORKSHOP_BANK_AT:format(date(L.BANKVIEW_DATE, recorded))
		or L.WORKSHOP_BANK_UNKNOWN)
	local auction = ProfitModule()
	local eval = auction and #recipes > 0 and auction.EvaluateWorkshop(Workshop.cdb.recipes, materials)
	local summary = eval and auction.FormatCraftSummary(eval)
	window.profitHover.eval = summary and eval or nil
	window.profit:SetText(summary or "")
	window.profit:SetShown(summary ~= nil)
	window.profitHover:SetShown(summary ~= nil)
	if summary and GameTooltip:IsOwned(window.profitHover) then
		auction.ShowCraftProfitTooltip(window.profitHover, L.AUCTION_PROFIT_TOOLTIP_TITLE, eval, "ANCHOR_TOP")
	end
end

function Workshop.IsTracking()
	return Workshop.db.enabled and Workshop.cdb.trackMissing
end

local function NeedsMaterials()
	return Workshop.db.enabled and ((window and window:IsShown())
		or (Workshop.IsTracking() and next(Workshop.cdb.recipes) ~= nil))
end

Refresh = function()
	UpdateWatches()
	if not NeedsMaterials() then
		Workshop.UpdateTracker()
		return
	end
	local bags, stock, recorded = BankView.GetCraftingStock()
	local tracking = Workshop.IsTracking()
	local showList = window and window:IsShown()
	local materials = BuildShoppingList(Workshop.cdb.recipes, bags, stock)
	local shown = {}
	wipe(waitingForItems)
	for _, material in ipairs(materials) do
		if showList or material.missing > 0 then
			local name, _, _, _, _, _, _, _, _, icon = C_Item.GetItemInfo(material.id)
			name = PlainText(name)
			material.name = name or L.WORKSHOP_ITEM:format(material.id)
			material.icon = ns.Number(icon)
			if not name then waitingForItems[material.id] = true end
			shown[#shown + 1] = material
		end
	end
	table.sort(shown, function(a, b)
		if (a.missing > 0) ~= (b.missing > 0) then return a.missing > 0 end
		if a.name ~= b.name then return a.name < b.name end
		return a.id < b.id
	end)
	if showList then RenderLists(shown, stock, recorded) end
	Workshop.UpdateTracker(tracking and shown or nil)
end

local function QueueRefresh()
	if pending or not NeedsMaterials() then return end
	pending = true
	ns.After("Workshop: update inventory", 0, function()
		pending = nil
		if NeedsMaterials() then Refresh() end
	end)
end

local function OnItem(_, _, itemID, success)
	itemID = ns.Number(itemID)
	if itemID and waitingForItems[itemID] and not ns.Secret(success) and success then QueueRefresh() end
end

local watching
UpdateWatches = function()
	local watch = not not NeedsMaterials()
	if watching == watch then return end
	watching = watch
	Workshop:ToggleEvent("BAG_UPDATE_DELAYED", watch, QueueRefresh)
	Workshop:ToggleEvent("GET_ITEM_INFO_RECEIVED", watch, OnItem)
	if not watch then wipe(waitingForItems) end
end

function Workshop.ToggleTracking()
	if not Workshop.db.enabled then return end
	Workshop.cdb.trackMissing = not Workshop.cdb.trackMissing
	Refresh()
end

local function BuildWindow()
	window = CreateFrame("Frame", "ForeverPlusWorkshop", UIParent, "PortraitFrameTemplate")
	window:Hide()
	window:SetSize(WIDTH, HEIGHT)
	window:SetPoint("RIGHT", UIParent, "RIGHT", -53, 0)
	window:SetFrameStrata("DIALOG")
	if window.SetToplevel then
		window:SetToplevel(true)
	end
	window:SetClampedToScreen(true)
	window:EnableMouse(true)
	window:SetPortraitToAsset(NOTE_ICON)
	window:SetTitle(L.WORKSHOP_TITLE)
	window.CloseButton:SetScript("OnClick", ns.Measured("Workshop: close", function() window:Hide() end))
	tinsert(UISpecialFrames, window:GetName())

	local selected = Text(window, "GameFontHighlight")
	selected:SetPoint("TOPLEFT", 64, -33)
	selected:SetPoint("TOPRIGHT", window, "TOPRIGHT", -14, -33)
	selected:SetJustifyH("LEFT")
	selected:SetWordWrap(false)
	window.selected = selected
	local amountLabel = Text(window, "GameFontNormalSmall", L.WORKSHOP_QUANTITY)
	amountLabel:SetPoint("TOPLEFT", 65, -61)
	local quantity = CreateFrame("EditBox", nil, window, "InputBoxTemplate")
	quantity:SetSize(48, 21)
	quantity:SetPoint("LEFT", amountLabel, "RIGHT", 12, 0)
	quantity:SetAutoFocus(false)
	quantity:SetNumeric(true)
	quantity:SetMaxLetters(4)
	quantity:SetJustifyH("CENTER")
	quantity:SetScript("OnEnterPressed", ns.Measured("Workshop: save quantity", Apply))
	quantity:SetScript("OnEscapePressed", ns.Measured("Workshop: release quantity", quantity.ClearFocus))
	window.quantity = quantity
	window.apply = Button(window, L.WORKSHOP_PIN, 115, Apply)
	window.apply:SetPoint("LEFT", quantity, "RIGHT", 8, 0)
	window.track = CreateFrame("CheckButton", nil, window, "UICheckButtonTemplate")
	window.track:SetSize(24, 24)
	window.track:SetPoint("TOPLEFT", 322, -51)
	local trackLabel = Text(window.track, "GameFontNormalSmall", L.WORKSHOP_TRACK)
	trackLabel:SetPoint("LEFT", window.track, "RIGHT", 2, 0)
	window.track:SetHitRectInsets(0, -trackLabel:GetStringWidth() - 2, 0, 0)
	window.track:SetScript("OnClick", ns.Measured("Workshop: track missing ingredients", Workshop.ToggleTracking))

	Text(window, "GameFontNormal", L.WORKSHOP_RECIPES):SetPoint("TOPLEFT", 16, -95)
	window.recipes = List(window, -113, 106)
	window.noRecipes = Text(window.recipes, "GameFontDisable", L.WORKSHOP_NO_RECIPES)
	window.noRecipes:SetPoint("CENTER")
	Text(window, "GameFontNormal", L.WORKSHOP_SHOPPING):SetPoint("TOPLEFT", 16, -241)
	local header = CreateFrame("Frame", nil, window)
	header:SetSize(LIST_WIDTH, 17)
	header:SetPoint("TOPLEFT", 17, -261)
	local labels = { L.WORKSHOP_NEEDED, L.WORKSHOP_BAGS, L.WORKSHOP_BANK, L.WORKSHOP_MISSING }
	local offset = 0
	for i = #COLUMNS, 1, -1 do
		Column(header, offset, COLUMNS[i], "GameFontNormalSmall", labels[i])
		offset = offset + COLUMNS[i]
	end
	window.materials = List(window, -280, 190)
	window.noMaterials = Text(window.materials, "GameFontDisable", L.WORKSHOP_NO_MATERIALS)
	window.noMaterials:SetPoint("CENTER")
	window.profit = Text(window, "GameFontHighlightSmall")
	window.profit:SetPoint("BOTTOMLEFT", 16, 33)
	window.profit:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -16, 33)
	window.profit:SetJustifyH("LEFT")
	window.profit:SetWordWrap(false)
	window.profit:Hide()
	window.profitHover = CreateFrame("Frame", nil, window)
	window.profitHover:SetAllPoints(window.profit)
	window.profitHover:EnableMouse(true)
	window.profitHover:SetScript("OnEnter", ns.Measured("Workshop: profit summary tooltip", function(self)
		local auction = ProfitModule()
		if auction and self.eval then
			auction.ShowCraftProfitTooltip(self, L.AUCTION_PROFIT_TOOLTIP_TITLE, self.eval, "ANCHOR_TOP")
		end
	end))
	window.profitHover:SetScript("OnLeave", ns.Measured("Workshop: hide profit summary tooltip", HideTooltip))
	window.profitHover:SetScript("OnHide", ns.Measured("Workshop: hide profit summary", HideTooltip))
	window.profitHover:Hide()
	window.bank = Text(window, "GameFontHighlightSmall")
	window.bank:SetPoint("BOTTOMLEFT", 16, 15)

	window:SetScript("OnHide", ns.Measured("Workshop: stop watching", function()
		UpdateWatches()
		editorRecipe, editorFromForm = nil, nil
	end))
end

function Workshop.Open()
	if not Workshop.db.enabled then
		ns.PrintAlways(L.WORKSHOP_DISABLED)
		return
	end
	if not window then BuildWindow() end
	SelectCurrent(true)
	window:Show()
	if window.Raise then
		window:Raise()
	end
	Refresh()
end

function Workshop.OpenWithRecipe(recipe)
	if not Workshop.db.enabled then
		ns.PrintAlways(L.WORKSHOP_DISABLED)
		return
	end
	if not PlainTable(recipe) then
		Workshop.Open()
		return
	end
	if not window then BuildWindow() end
	local ingredients = {}
	if PlainTable(recipe.ingredients) then
		for id, qty in pairs(recipe.ingredients) do
			ingredients[id] = qty
		end
	end
	SetEditor({
		key = recipe.key, name = recipe.name, level = recipe.level, icon = recipe.icon,
		outputItemID = recipe.outputItemID, yield = recipe.yield or 1, ingredients = ingredients,
	}, false)
	window:Show()
	if window.Raise then
		window:Raise()
	end
	Refresh()
end

function Workshop.GetShortcut()
	return shortcut
end

function Workshop.RefreshIfShown()
	if window and window:IsShown() then
		Refresh()
	end
end

function Workshop.AddMenuEntries(menu)
	ns.CreateOptionCheckbox(menu, L.WORKSHOP_TITLE, "Workshop", "enabled", L.WORKSHOP_DESC)
	menu:CreateButton(L.WORKSHOP_OPEN, Workshop.Open):SetEnabled(function() return Workshop.db.enabled end)
end

local function CreateShortcut(link)
	local button = CreateFrame("Button", nil, link)
	button:SetSize(23, 23)
	button:SetPoint("LEFT", link, "RIGHT", 3, 0)
	button:SetNormalAtlas("common-button-tertiary-square-normal")
	button:SetPushedAtlas("common-button-tertiary-square-pressed")
	button:SetHighlightTexture([[Interface\Buttons\UI-Common-MouseHilight]], "ADD")
	local icon = button:CreateTexture(nil, "OVERLAY")
	icon:SetPoint("CENTER")
	icon:SetSize(17, 17)
	icon:SetTexture(NOTE_ICON)
	button:SetScript("OnClick", ns.Measured("Workshop: profession shortcut", function()
		if window and window:IsShown() then window:Hide() else Workshop.Open() end
	end))
	button:SetScript("OnEnter", ns.Measured("Workshop: shortcut tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
		GameTooltip:SetText(L.WORKSHOP_OPEN)
		GameTooltip:Show()
	end))
	button:SetScript("OnLeave", ns.Measured("Workshop: hide shortcut tooltip", HideTooltip))
	button:SetScript("OnHide", ns.Measured("Workshop: hide shortcut tooltip", HideTooltip))
	button:SetShown(Workshop.db.enabled)
	return button
end

function Workshop:OnOptionChanged()
	BankView:SetStockListener(self, self.db.enabled and QueueRefresh or nil)
	if shortcut then shortcut:SetShown(self.db.enabled) end
	if not self.db.enabled and window then window:Hide() end
	Refresh()
end

function Workshop:OnLogin()
	self.InitTracker()
	self:OnOptionChanged()
	ns.OnAddOnLoaded("Blizzard_Professions", function()
		page = ProfessionsFrame and ProfessionsFrame.CraftingPage
		form = page and page.SchematicForm
		if not form then return end
		if page.LinkButton then shortcut = CreateShortcut(page.LinkButton) end
		local selectCurrent = ns.Measured("Workshop: selected recipe", function()
			if window and window:IsShown() then SelectCurrent(false) end
		end)
		hooksecurefunc(form, "Init", selectCurrent)
		page:HookScript("OnShow", selectCurrent)
		page:HookScript("OnHide", ns.Measured("Workshop: leave profession", function()
			formKey = nil
			if window and window:IsShown() and editorFromForm then SetEditor(nil) end
		end))
	end)
end
