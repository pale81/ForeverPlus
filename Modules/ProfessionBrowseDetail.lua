-- ProfessionBrowseDetail: right-hand recipe detail panel (output item, live reagents,
-- profit summary, Workshop pin and guarded switch-to-profession button).
local _, ns = ...
local L = ns.L
local P = ns.ProfessionBrowsePrivate

local BuildWorkshopRecipe, EvaluateRecipe = P.BuildWorkshopRecipe, P.EvaluateRecipe
local GetActiveCraft, GetStock = P.GetActiveCraft, P.GetStock
local PlainText, PositiveInteger, SwitchToProfession = P.PlainText, P.PositiveInteger, P.SwitchToProfession

local DETAIL_W, DETAIL_H, REAGENT_ROW_H = 312, 400, 24

local function HideTooltip(frame)
	if GameTooltip:IsOwned(frame) then
		GameTooltip:Hide()
	end
end

local function CreateLabel(parent, font, value)
	local label = parent:CreateFontString(nil, "ARTWORK", font)
	label:SetText(value or "")
	return label
end

local function SetColor(region, color, r, g, b)
	if color and color.GetRGB then
		region:SetTextColor(color:GetRGB())
	elseif color and color.r then
		region:SetTextColor(color.r, color.g or 1, color.b or 1)
	else
		region:SetTextColor(r or 1, g or 1, b or 1)
	end
end

local function CreateActionButton(parent, label, width, click)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, 22)
	button:SetText(label)
	button:SetScript("OnClick", ns.Measured("ProfessionBrowse: " .. label, click))
	return button
end

local function UpdateScrollHeight(scroll, count, rowHeight)
	for index = count + 1, #scroll.rows do
		scroll.rows[index]:Hide()
	end
	local height = math.max(ns.Number(scroll:GetHeight(), rowHeight), count * rowHeight)
	scroll.content:SetHeight(height)
	scroll:UpdateScrollChildRect()
	local maxScroll = math.max(0, height - ns.Number(scroll:GetHeight(), height))
	scroll:SetVerticalScroll(math.min(ns.Number(scroll:GetVerticalScroll(), 0), maxScroll))
end

local function OutputLink(recipe)
	local id = recipe and PositiveInteger(recipe.outputItemID)
	return id and ("item:" .. id) or nil
end

-- Inserts the real cached item hyperlink into chat without falling through to HandleModifiedItemClick
-- (whose EXPANDITEM branch can invoke OpenTradeSkill and abort active crafting).
local function InsertItemChatLink(itemID)
	if not (itemID and C_Item and C_Item.GetItemInfo and ChatFrameUtil and ChatFrameUtil.InsertLink) then
		return false
	end
	local _, hyperlink = C_Item.GetItemInfo(itemID)
	hyperlink = PlainText(hyperlink)
	if hyperlink then
		return ChatFrameUtil.InsertLink(hyperlink) and true or false
	end
	return false
end

local function ProfitModule()
	local auction = ns:GetModule("Auction")
	if auction and auction.db and auction.db.craftProfit and auction.EvaluateCraft then
		return auction
	end
end

local function WorkshopModule()
	local workshop = ns:GetModule("Workshop")
	if workshop and workshop.db and workshop.db.enabled and workshop.OpenWithRecipe then
		return workshop
	end
end

local function MakeReagentRow(scroll, index)
	local row = CreateFrame("Button", nil, scroll.content)
	scroll.rows[index] = row
	row:SetSize(DETAIL_W - 34, REAGENT_ROW_H)
	row:SetPoint("TOPLEFT", 0, -(index - 1) * REAGENT_ROW_H)
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(20, 20)
	row.icon:SetPoint("LEFT", 2, 0)
	row.count = CreateLabel(row, "GameFontHighlightSmall")
	row.count:SetPoint("RIGHT", -4, 0)
	row.count:SetJustifyH("RIGHT")
	row.label = CreateLabel(row, "GameFontHighlightSmall")
	row.label:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
	row.label:SetPoint("RIGHT", row.count, "LEFT", -6, 0)
	row.label:SetJustifyH("LEFT")
	row.label:SetWordWrap(false)
	row:SetScript("OnEnter", ns.Measured("ProfessionBrowse: reagent tooltip", function(self)
		if not self.itemID then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(self.itemID)
		GameTooltip:Show()
	end))
	row:SetScript("OnLeave", ns.Measured("ProfessionBrowse: hide reagent tooltip", HideTooltip))
	row:SetScript("OnHide", ns.Measured("ProfessionBrowse: hide reagent tooltip", HideTooltip))
	row:SetScript("OnClick", ns.Measured("ProfessionBrowse: click reagent", function(self)
		if self.itemID and IsModifiedClick and IsModifiedClick("CHATLINK") then
			InsertItemChatLink(self.itemID)
		end
	end))
	return row
end

local function RenderReagentRow(scroll, index, slot, waitingForItems)
	local row = scroll.rows[index] or MakeReagentRow(scroll, index)
	if row.itemID ~= slot.itemID then
		HideTooltip(row)
	end
	row.itemID = slot.itemID
	local name, icon
	if slot.itemID and C_Item and C_Item.GetItemInfo then
		local itemName, _, _, _, _, _, _, _, _, itemIcon = C_Item.GetItemInfo(slot.itemID)
		name = PlainText(itemName)
		icon = PositiveInteger(itemIcon)
		if not name and waitingForItems then
			waitingForItems[slot.itemID] = true
		end
	end
	row.icon:SetTexture(icon or 134400)
	row.label:SetText(name or (slot.itemID and L.WORKSHOP_ITEM:format(slot.itemID)) or "?")
	local countText = ("%d / %d"):format(slot.total, slot.required)
	if slot.bank and slot.bank > 0 then
		countText = L.PROFBROWSE_BANK_INLINE:format(slot.bags, slot.bank, slot.required)
	end
	row.count:SetText(countText)
	if slot.enough then
		SetColor(row.count, GREEN_FONT_COLOR, 0.1, 1, 0.1)
	else
		SetColor(row.count, RED_FONT_COLOR, 1, 0.25, 0.25)
	end
	row:Show()
end

local function RenderProfit(window, recipe)
	local auction = ProfitModule()
	if not (auction and recipe and not recipe.unknownReagent) then
		window.profit:Hide()
		window.profitHover:Hide()
		window.profitHover.eval = nil
		return
	end
	local ingredients = {}
	for _, slot in ipairs(recipe.ingredients or {}) do
		local id = slot.id or (slot.ids and slot.ids[1])
		if id and slot.qty then
			ingredients[id] = (ingredients[id] or 0) + slot.qty
		end
	end
	local eval = auction.EvaluateCraft(ingredients, recipe.outputItemID, recipe.yield or 1, 1)
	local summary = eval and auction.FormatCraftSummary(eval)
	window.profitHover.eval = summary and eval or nil
	window.profitHover.title = recipe.name
	window.profit:SetText(summary or "")
	window.profit:SetShown(summary ~= nil)
	window.profitHover:SetShown(summary ~= nil)
end

local function RenderDetailPane(window, prof, recipe, eval, waitingForItems)
	local hasRecipe = recipe ~= nil
	window.detailEmpty:SetShown(not hasRecipe)
	window.outputBtn:SetShown(hasRecipe)
	window.recipeTitle:SetShown(hasRecipe)
	window.recipeMeta:SetShown(hasRecipe)
	window.reagentsHeader:SetShown(hasRecipe)
	window.reagents:SetShown(hasRecipe)
	if not hasRecipe then
		window.detailEmpty:SetText(prof and not prof.cached and L.PROFBROWSE_OPEN_ONCE:format(prof.name)
			or L.PROFBROWSE_SELECT_RECIPE)
		window.profit:Hide()
		window.profitHover:Hide()
		window.pinBtn:SetEnabled(false)
		return
	end
	if not eval then
		local bags, bank = GetStock()
		eval = EvaluateRecipe(recipe, bags, bank)
	end
	window.outputBtn.recipe = recipe
	window.outputBtn.icon:SetTexture(recipe.icon or 134400)
	local yield = (recipe.yieldMax or recipe.yield or 1) > 1
		and ((recipe.yield or 1) == (recipe.yieldMax or 1)
			and (" ×%d"):format(recipe.yield) or (" ×%d–%d"):format(recipe.yield, recipe.yieldMax))
		or ""
	window.recipeTitle:SetText(recipe.name .. yield)
	local craftLine = eval.craftable > 0
		and (eval.craftableBags < eval.craftable
			and L.PROFBROWSE_CRAFTABLE_BANK:format(eval.craftable, eval.craftableBags)
			or L.PROFBROWSE_CRAFTABLE:format(eval.craftable))
		or L.PROFBROWSE_NOT_CRAFTABLE
	window.recipeMeta:SetText(craftLine)
	if eval.craftable > 0 then
		SetColor(window.recipeMeta, GREEN_FONT_COLOR, 0.1, 1, 0.1)
	else
		SetColor(window.recipeMeta, DISABLED_FONT_COLOR, 0.5, 0.5, 0.5)
	end
	for index, slot in ipairs(eval.slots) do
		RenderReagentRow(window.reagents, index, slot, waitingForItems)
	end
	UpdateScrollHeight(window.reagents, #eval.slots, REAGENT_ROW_H)
	window.noReagents:SetShown(#eval.slots == 0)
	RenderProfit(window, recipe)
	window.pinBtn:SetEnabled(WorkshopModule() ~= nil and BuildWorkshopRecipe(recipe) ~= nil)
end

local function BuildDetailPane(window, getSelection, onSwitched)
	local detail = CreateFrame("Frame", nil, window, "InsetFrameTemplate")
	detail:SetSize(DETAIL_W, DETAIL_H)
	detail:SetPoint("TOPRIGHT", -12, -88)
	window.detail = detail

	window.detailEmpty = CreateLabel(detail, "GameFontDisable")
	window.detailEmpty:SetPoint("LEFT", 16, 0)
	window.detailEmpty:SetPoint("RIGHT", -16, 0)
	window.detailEmpty:SetJustifyH("CENTER")
	window.detailEmpty:SetWordWrap(true)

	local outputBtn = CreateFrame("Button", nil, detail)
	outputBtn:SetSize(38, 38)
	outputBtn:SetPoint("TOPLEFT", 12, -12)
	outputBtn.icon = outputBtn:CreateTexture(nil, "ARTWORK")
	outputBtn.icon:SetAllPoints()
	outputBtn:SetHighlightTexture([[Interface\Buttons\ButtonHilight-Square]], "ADD")
	outputBtn:SetScript("OnEnter", ns.Measured("ProfessionBrowse: output tooltip", function(self)
		local recipe = self.recipe
		if not recipe then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if recipe.outputItemID then
			GameTooltip:SetItemByID(recipe.outputItemID)
		else
			GameTooltip:SetSpellByID(recipe.id)
		end
		GameTooltip:Show()
	end))
	outputBtn:SetScript("OnLeave", ns.Measured("ProfessionBrowse: hide output tooltip", HideTooltip))
	outputBtn:SetScript("OnHide", ns.Measured("ProfessionBrowse: hide output tooltip", HideTooltip))
	outputBtn:SetScript("OnClick", ns.Measured("ProfessionBrowse: click output", function(self)
		local link = OutputLink(self.recipe)
		if link and ns.TryOnRecipe and ns.TryOnRecipe(link) then return end
		if self.recipe and self.recipe.outputItemID and IsModifiedClick and IsModifiedClick("CHATLINK") then
			InsertItemChatLink(self.recipe.outputItemID)
		end
	end))
	window.outputBtn = outputBtn

	window.recipeTitle = CreateLabel(detail, "GameFontNormal")
	window.recipeTitle:SetPoint("TOPLEFT", outputBtn, "TOPRIGHT", 10, -2)
	window.recipeTitle:SetPoint("RIGHT", detail, "RIGHT", -10, 0)
	window.recipeTitle:SetJustifyH("LEFT")
	window.recipeTitle:SetWordWrap(true)

	window.recipeMeta = CreateLabel(detail, "GameFontHighlightSmall")
	window.recipeMeta:SetPoint("TOPLEFT", window.recipeTitle, "BOTTOMLEFT", 0, -4)
	window.recipeMeta:SetPoint("RIGHT", detail, "RIGHT", -10, 0)
	window.recipeMeta:SetJustifyH("LEFT")

	window.reagentsHeader = CreateLabel(detail, "GameFontNormalSmall", L.PROFBROWSE_REAGENTS)
	window.reagentsHeader:SetPoint("TOPLEFT", 12, -62)

	local reagentScroll = CreateFrame("ScrollFrame", nil, detail, "ScrollFrameTemplate")
	reagentScroll:SetSize(DETAIL_W - 34, 230)
	reagentScroll:SetPoint("TOPLEFT", 10, -78)
	reagentScroll:EnableMouseWheel(true)
	reagentScroll:SetPanExtent(REAGENT_ROW_H)
	if reagentScroll.ScrollBar then
		reagentScroll.ScrollBar:ClearAllPoints()
		reagentScroll.ScrollBar:SetPoint("TOPLEFT", reagentScroll, "TOPRIGHT", 2, 0)
		reagentScroll.ScrollBar:SetPoint("BOTTOMLEFT", reagentScroll, "BOTTOMRIGHT", 2, 0)
		if reagentScroll.ScrollBar.SetHideIfUnscrollable then
			reagentScroll.ScrollBar:SetHideIfUnscrollable(true)
		end
	end
	local reagentContent = CreateFrame("Frame", nil, reagentScroll)
	reagentContent:SetSize(DETAIL_W - 34, 230)
	reagentScroll:SetScrollChild(reagentContent)
	reagentScroll.content, reagentScroll.rows = reagentContent, {}
	window.reagents = reagentScroll

	window.noReagents = CreateLabel(reagentScroll, "GameFontDisableSmall", L.PROFBROWSE_NO_REAGENTS)
	window.noReagents:SetPoint("CENTER")

	window.profit = CreateLabel(detail, "GameFontHighlightSmall")
	window.profit:SetPoint("BOTTOMLEFT", 12, 42)
	window.profit:SetPoint("BOTTOMRIGHT", -12, 42)
	window.profit:SetJustifyH("LEFT")
	window.profit:SetWordWrap(false)
	window.profit:Hide()
	window.profitHover = CreateFrame("Frame", nil, detail)
	window.profitHover:SetAllPoints(window.profit)
	window.profitHover:EnableMouse(true)
	window.profitHover:SetScript("OnEnter", ns.Measured("ProfessionBrowse: profit tooltip", function(self)
		local auction = ProfitModule()
		if auction and self.eval then
			auction.ShowCraftProfitTooltip(self, self.title or L.AUCTION_PROFIT_TOOLTIP_TITLE, self.eval, "ANCHOR_TOP")
		end
	end))
	window.profitHover:SetScript("OnLeave", ns.Measured("ProfessionBrowse: hide profit tooltip", HideTooltip))
	window.profitHover:SetScript("OnHide", ns.Measured("ProfessionBrowse: hide profit tooltip", HideTooltip))
	window.profitHover:Hide()

	window.pinBtn = CreateActionButton(detail, L.WORKSHOP_TITLE, 126, function()
		local workshop = WorkshopModule()
		local _, recipe = getSelection()
		local converted = recipe and BuildWorkshopRecipe(recipe)
		if workshop and converted then
			workshop.OpenWithRecipe(converted)
		end
	end)
	window.pinBtn:SetPoint("BOTTOMLEFT", 12, 12)

	window.switchBtn = CreateActionButton(detail, L.PROFBROWSE_SWITCH, 152, function()
		local skillLineID, recipe = getSelection()
		if SwitchToProfession(skillLineID, recipe and recipe.id) and onSwitched then
			onSwitched()
		end
	end)
	window.switchBtn:SetPoint("BOTTOMRIGHT", -12, 12)
	if window.switchBtn.SetMotionScriptsWhileDisabled then
		window.switchBtn:SetMotionScriptsWhileDisabled(true)
	end
	window.switchBtn:SetScript("OnEnter", ns.Measured("ProfessionBrowse: switch tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		if InCombatLockdown() then
			GameTooltip_AddColoredLine(GameTooltip, L.PROFBROWSE_SWITCH_COMBAT, RED_FONT_COLOR, true)
		elseif GetActiveCraft().active then
			GameTooltip_AddColoredLine(GameTooltip, L.PROFBROWSE_SWITCH_WAIT, RED_FONT_COLOR, true)
		else
			GameTooltip_AddNormalLine(GameTooltip, L.PROFBROWSE_SWITCH_TIP, true)
		end
		GameTooltip:Show()
	end))
	window.switchBtn:SetScript("OnLeave", ns.Measured("ProfessionBrowse: hide switch tooltip", HideTooltip))
	window.switchBtn:SetScript("OnHide", ns.Measured("ProfessionBrowse: hide switch tooltip", HideTooltip))
end

P.BuildDetailPane = BuildDetailPane
P.CreateActionButton = CreateActionButton
P.CreateLabel = CreateLabel
P.HideTooltip = HideTooltip
P.InsertItemChatLink = InsertItemChatLink
P.OutputLink = OutputLink
P.RenderDetailPane = RenderDetailPane
P.SetColor = SetColor
P.UpdateScrollHeight = UpdateScrollHeight
