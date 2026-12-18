-- Talents: Trainer spells in the spell book
local _, ns = ...
local L = ns.L
local Talents = ns:GetModule("Talents")
local P = ns.TalentsPrivate
local CollectPetTrainerSpells, CollectTrainerSpells = P.CollectPetTrainerSpells, P.CollectTrainerSpells
local CurrentOrder, CurrentPlan, PLAN_COLOR, QueuePlanUpdate = P.CurrentOrder, P.CurrentPlan, P.PLAN_COLOR, P.QueuePlanUpdate
local ScanTrainer, SetupPlanner, SortTrainerSpells = P.ScanTrainer, P.SetupPlanner, P.SortTrainerSpells
local TalentsFrame, TreeState, playerClass = P.TalentsFrame, P.TreeState, P.playerClass

---------------------------------------------------------------------------
-- Trainer spells in the spell book
---------------------------------------------------------------------------
local function SetTrainerSpellRequirement(row, entry, playerLevel)
	local trainable = entry.level <= playerLevel
	local isNew = trainable and not Talents.cdb.seenSpells[entry.key]
	local state = row.fpTrainerState
	if state.level == entry.level and state.trainable == trainable and state.isNew == isNew then
		return
	end
	state.level, state.trainable, state.isNew = entry.level, trainable, isNew
	local requirement = trainable and SPELLBOOK_TRAINABLE or SPELLBOOK_AVAILABLE_AT:format(entry.level)
	row.RequiredLevel:SetText(isNew and (requirement .. " · " .. L.TALENTS_NEW) or requirement)
	row.Button.TrainableShadow:SetShown(isNew)
	row.Button.TrainableBackplate:SetShown(trainable)
	row:UpdateTextContainer()
end

local function ShowTrainerSpellTooltip(button)
	local row = button:GetParent()
	local entry = row.fpTrainerEntry
	local playerLevel = UnitLevel("player")
	if entry.level <= playerLevel and not Talents.cdb.seenSpells[entry.key] then
		Talents.cdb.seenSpells[entry.key] = true
		SetTrainerSpellRequirement(row, entry, playerLevel)
	end
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	if not (entry.spellID and GameTooltip:SetSpellByID(entry.spellID)) then
		local name = entry.rank and ("%s (%s)"):format(entry.name, entry.rank) or entry.name
		GameTooltip_SetTitle(GameTooltip, name)
	end
	if entry.pet then
		GameTooltip_AddNormalLine(GameTooltip, L.TALENTS_PET_HEADER)
	end
	GameTooltip_AddNormalLine(GameTooltip, L.TALENTS_LEVEL:format(entry.level))
	GameTooltip:Show()
end

local function InitTrainerSpell(row, entry, playerLevel)
	local changed = row.fpTrainerEntry ~= entry
	if changed and GameTooltip:IsOwned(row.Button) then
		GameTooltip:Hide()
	end
	row.fpTrainerEntry = entry
	local button = row.Button
	if not row.fpTrainerState then
		row.fpTrainerState = {}
		-- This pool uses Blizzard's artwork. Its entries have no native slot or
		-- action data, so the original click and drag handlers have no action.
		local art = SpellBookItemMixin.ArtSet.Square
		row:ApplyBorderArt(art.inactiveBorder, art.inactiveBorderAnchors)
		button.IconMask:SetAtlas(art.iconMask)
		button.IconMask:Show()
		button.TrainableBackplate:SetAtlas(art.trainableBackplate)
		button.Icon:SetDesaturated(true)
		button.Icon:SetAlpha(row.unlearnedIconAlpha)
		button:HookScript("OnEnter", ns.Measured("Talents: trainer spell tooltip", ShowTrainerSpellTooltip))
		local function HideTooltip(owner)
			if GameTooltip:IsOwned(owner) then
				GameTooltip:Hide()
			end
		end
		button:HookScript("OnLeave", HideTooltip)
		button:HookScript("OnHide", HideTooltip)
		for _, text in ipairs({ row.Name, row.SubName, row.RequiredLevel }) do
			local face, size = text:GetFont()
			if face then
				text:SetFont(face, size, "")
			end
			text:SetShadowOffset(0, 0)
			text:SetAlpha(row.unlearnedTextAlpha)
		end
	end
	if changed then
		button.Icon:SetTexture(entry.icon or 134400)
		row.Name:SetText(entry.name)
		row.SubName:SetText(entry.rank or "")
		row.fpTrainerState.level = nil -- a new name may need different text anchors even at the same level
	end
	SetTrainerSpellRequirement(row, entry, playerLevel)
end

local SPELL_BOOK_ROW_HEIGHT = 60

-- Blizzard's pager supplies the occupied cells, including full-width header
-- and spacer rows. Read its layout so the previews only use empty space.
local function FreeSpellBookCells(pager, view, width, height, layout)
	local rows, cells = {}, {}
	local columns = pager.columnsPerRow
	local columnWidth = (width - (columns - 1) * pager.xPadding) / columns
	for _, cell in ipairs(layout or {}) do
		local index = cell.gridRow
		local row = rows[index] or {}
		rows[index] = row
		row[cell.gridColumn] = true
		if cell.isHeader or cell.isSpacer then
			row.full = true
		end
		if cell.isSpacer then
			row.height = pager.spacerSize
		end
	end

	local rowIndex, offset = 1, 0
	while offset + SPELL_BOOK_ROW_HEIGHT <= height do
		local row = rows[rowIndex]
		if not row or not row.full then
			for column = 1, columns do
				if not row or not row[column] then
					cells[#cells + 1] = {
						x = (column - 1) * (columnWidth + pager.xPadding), y = -offset,
						width = columnWidth, view = view,
					}
				end
			end
		end
		offset = offset + (row and row.height or SPELL_BOOK_ROW_HEIGHT) + pager.yPadding
		rowIndex = rowIndex + 1
	end
	return cells
end

local function SpellBookLayout(pager, nativePages, previous)
	local views = pager.viewsPerPage
	local geometry = { nativePages, views, pager.columnsPerRow, pager.xPadding, pager.yPadding, pager.spacerSize or 0 }
	local widths, heights = {}, {}
	for index = 1, views do
		local view = pager.ViewFrames[index]
		widths[index], heights[index] = view:GetWidth(), view:GetHeight()
		geometry[#geometry + 1] = widths[index]
		geometry[#geometry + 1] = heights[index]
	end
	local signature = table.concat(geometry, ":")
	if previous and previous.source == pager.viewDataList and previous.signature == signature then
		return previous
	end
	local layout = { source = pager.viewDataList, signature = signature, emptyPage = {}, pages = {}, capacity = 0 }
	for index = 1, views do
		for _, cell in ipairs(FreeSpellBookCells(pager, pager.ViewFrames[index], widths[index], heights[index])) do
			layout.emptyPage[#layout.emptyPage + 1] = cell
		end
	end
	for page = 1, nativePages do
		local cells = {}
		layout.pages[page] = { firstItem = layout.capacity + 1, cells = cells }
		for index = 1, views do
			local occupied = pager.viewDataList[(page - 1) * views + index]
			for _, cell in ipairs(FreeSpellBookCells(pager, pager.ViewFrames[index], widths[index], heights[index], occupied)) do
				cells[#cells + 1] = cell
			end
		end
		layout.capacity = layout.capacity + #cells
	end
	return layout
end

local function TrainerSpellsForCategory(book, category, playerSpells, petSpells)
	local petBank = Enum.SpellBookSpellBank.Pet
	if category:GetSpellBank() == petBank then
		return petSpells
	end
	local items = playerSpells[category.skillLineIndex] or {}
	if category.skillLineIndex ~= Enum.SpellBookSkillLineIndex.General or #petSpells == 0 then
		return items
	end
	for _, tab in ipairs(book.categoryMixins) do
		if tab:GetSpellBank() == petBank and tab:IsAvailable() then
			return items
		end
	end
	local combined = {}
	for _, entry in ipairs(items) do combined[#combined + 1] = entry end
	for _, entry in ipairs(petSpells) do combined[#combined + 1] = entry end
	SortTrainerSpells(combined)
	return combined
end

-- Blizzard's own rule for learned spells: without "Show all spell ranks" only one rank per spell.
-- For previews that is the next rank to learn, the first one of its name (the list is sorted by level).
local function NextRanksOnly(items)
	local result, seen = {}, {}
	for _, entry in ipairs(items) do
		local key = (entry.pet and "pet|" or "") .. entry.name
		if not seen[key] then
			seen[key] = true
			result[#result + 1] = entry
		end
	end
	return result
end
P.NextRanksOnly = NextRanksOnly

-- Blizzard's category tabs reach below the top of the paged area (tabs at y -26 and 32 high,
-- the pager starts at y -50). The continuation cover starts where the spell views begin.
local function ViewsOffset(layer, view)
	local top = ns.Number(layer.GetTop and layer:GetTop(), nil)
	local viewTop = ns.Number(view and view.GetTop and view:GetTop(), nil)
	return top and viewTop and math.max(0, top - viewTop) or 0
end

local function CreateContinuationCover(parent, book)
	local cover = CreateFrame("Frame", nil, parent)
	cover:SetAllPoints()
	cover:SetClipsChildren(true)
	cover:SetFrameLevel(parent:GetFrameLevel() + 1)
	cover:EnableMouse(true)
	cover:EnableMouseWheel(true)
	cover:Hide()
	-- Crop the original parchment to the paged area. The search and tabs above
	-- it remain usable while showing a continuation page.
	local art = CreateFrame("Frame", nil, cover)
	art:SetAllPoints(book)
	local compact = art:CreateTexture(nil, "BACKGROUND")
	compact:SetAllPoints()
	compact:SetAtlas("spellbook-Page-Right-C60")
	local left = art:CreateTexture(nil, "BACKGROUND")
	left:SetPoint("TOPLEFT")
	left:SetPoint("BOTTOMRIGHT", art, "BOTTOM")
	left:SetAtlas("spellbook-Page-Left-C60")
	local right = art:CreateTexture(nil, "BACKGROUND")
	right:SetPoint("TOPLEFT", art, "TOP")
	right:SetPoint("BOTTOMRIGHT")
	right:SetAtlas("spellbook-Page-Right-C60")
	return cover, function()
		local minimized = book.isMinimized == true
		compact:SetShown(minimized)
		left:SetShown(not minimized)
		right:SetShown(not minimized)
	end
end

local queueTrainerBook
local function SetupSpellsBook(book)
	local pager = book.PagedSpellsFrame
	if not (pager and type(pager.ViewFrames) == "table" and type(pager.columnsPerRow) == "number") then
		return
	end

	local layer = CreateFrame("Frame", nil, book)
	layer:SetAllPoints(pager)
	layer:SetFrameLevel(ns.Number(pager:GetFrameLevel(), 0) + 50)
	local cover, UpdateParchment = CreateContinuationCover(layer, book)
	local rows = {}
	local nativeControls = pager.PagingControls
	local nextPage = CreateFrame("Button", nil, layer, "PagingControlsNextPageButtonTemplate")
	nextPage:SetPoint("CENTER", nativeControls.NextPageButton)
	nextPage:SetFrameLevel(layer:GetFrameLevel() + 5)
	local footer = CreateFrame("Frame", nil, layer)
	footer:SetAllPoints()
	footer:SetFrameLevel(layer:GetFrameLevel() + 4)
	local previousPage = CreateFrame("Button", nil, footer, "PagingControlsPrevPageButtonTemplate")
	previousPage:SetPoint("CENTER", nativeControls.PrevPageButton)
	local pageNumber = footer:CreateFontString(nil, "ARTWORK", "SystemFont_Med3")
	pageNumber:SetPoint("RIGHT", nativeControls.PageText, "RIGHT")
	pageNumber:SetTextColor(SPELLBOOK_FONT_COLOR:GetRGB())
	local face, size = pageNumber:GetFont()
	if face then
		pageNumber:SetFont(face, size, "")
	end
	pageNumber:SetShadowOffset(0, 0)

	local extraPage, extraPages, queued = 0, 0, false
	local playerSpells, petSpells, spellScan
	local layout, coveringPage, rowUpdate
	local function RefreshTrainerBook()
		queued = false
		local category = book:IsVisible() and book:GetActiveCategoryMixin()
		if not (Talents.db.enabled and category and pager.viewDataList) then
			layer:Hide()
			return
		end
		if not playerSpells then
			if not spellScan then
				local ticker = CollectTrainerSpells(function(spells)
					spellScan, playerSpells = nil, spells
					queueTrainerBook()
				end)
				if not playerSpells then
					spellScan = ticker
				end
			end
			return
		end
		petSpells = petSpells or CollectPetTrainerSpells()
		local items = TrainerSpellsForCategory(book, category, playerSpells, petSpells)
		if book.IsHidingLowRank and book:IsHidingLowRank() then
			items = NextRanksOnly(items)
		end
		if #items == 0 then
			layer:Hide()
			return
		end

		local nativePage, nativePages = nativeControls:GetCurrentPage(), nativeControls:GetMaxPages()
		layout = SpellBookLayout(pager, nativePages, layout)
		local fullPage = layout.emptyPage
		extraPages = #fullPage > 0 and math.max(0, math.ceil((#items - layout.capacity) / #fullPage)) or 0
		extraPage = math.min(extraPage, extraPages)

		layer:Show()
		local pageCells, firstItem
		if extraPage > 0 then
			pageCells = fullPage
			firstItem = layout.capacity + (extraPage - 1) * #fullPage + 1
		else
			local page = layout.pages[nativePage]
			pageCells, firstItem = page.cells, page.firstItem
		end
		if extraPages > 0 then
			local continuation = extraPage > 0
			if continuation ~= coveringPage then
				coveringPage = continuation
				cover:ClearAllPoints()
				if continuation then
					cover:SetPoint("TOPLEFT", layer, "TOPLEFT", 0, -ViewsOffset(layer, pager.ViewFrames[1]))
					cover:SetPoint("BOTTOMRIGHT", layer)
				else
					cover:SetPoint("TOPLEFT", nativeControls.PageText, "TOPLEFT", -1, 1)
					cover:SetPoint("BOTTOMRIGHT", nativeControls.PageText, "BOTTOMRIGHT", 1, -1)
				end
				cover:EnableMouse(continuation)
				cover:EnableMouseWheel(continuation)
			end
			local page = extraPage > 0 and nativePages + extraPage or nativePage
			pageNumber:SetFormattedText(PAGE_NUMBER_WITH_MAX, page, nativePages + extraPages)
			UpdateParchment()
		end
		cover:SetShown(extraPages > 0)
		footer:SetShown(extraPages > 0)
		previousPage:SetShown(extraPage > 0)
		nextPage:SetShown(extraPage > 0 or (nativePage == nativePages and extraPages > 0))
		nextPage:SetEnabled(extraPage < extraPages)

		local count = math.max(0, math.min(#pageCells, #items - firstItem + 1))
		local playerLevel = UnitLevel("player")
		for index, row in ipairs(rows) do
			if index > count or row.fpTrainerCell ~= pageCells[index] or row.fpTrainerEntry ~= items[firstItem + index - 1] then
				row:Hide()
			end
		end
		if count == 0 then
			return
		end
		local function UpdateRow(index)
			local row = rows[index]
			if not row then
				row = CreateFrame("Frame", nil, layer, "SpellBookItemTemplate")
				row.fpTrainerState = false
				row:SetFrameLevel(layer:GetFrameLevel() + 3)
				rows[index] = row
			end
			local cell = pageCells[index]
			if row.fpTrainerCell ~= cell then
				row.fpTrainerCell = cell
				row:ClearAllPoints()
				row:SetPoint("TOPLEFT", cell.view, "TOPLEFT", cell.x, cell.y)
				row:SetSize(cell.width, SPELL_BOOK_ROW_HEIGHT)
			end
			InitTrainerSpell(row, items[firstItem + index - 1], playerLevel)
			row:Show()
		end
		local finished = false
		local ticker = ns.RunSliced("Talents: draw spellbook rows", count, UpdateRow, function()
			rowUpdate, finished = nil, true
		end)
		if not finished then
			rowUpdate = ticker
		end
	end

	local function ChangeContinuationPage(delta)
		local page = math.min(extraPages, math.max(0, extraPage + delta))
		if page == extraPage then
			return
		end
		extraPage = page
		PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
		queueTrainerBook()
	end
	nextPage:SetScript("OnClick", ns.Measured("Talents: next spellbook page", function()
		ChangeContinuationPage(1)
	end))
	previousPage:SetScript("OnClick", ns.Measured("Talents: previous spellbook page", function()
		ChangeContinuationPage(-1)
	end))
	cover:SetScript("OnMouseWheel", ns.Measured("Talents: turn spellbook page", function(_, delta)
		if delta > 0 then
			ChangeContinuationPage(-1)
		elseif nextPage:IsEnabled() then
			ChangeContinuationPage(1)
		end
	end))

	queueTrainerBook = function(invalidate)
		if invalidate then
			if spellScan then
				spellScan:Cancel()
				spellScan = nil
			end
			playerSpells, petSpells = nil, nil
		end
		if rowUpdate then
			rowUpdate:Cancel()
			rowUpdate = nil
		end
		if not queued and book:IsVisible() then
			queued = true
			ns.After("Talents: refresh trainer spells", 0, RefreshTrainerBook)
		end
	end

	local function NativePageChanged()
		extraPage = 0
		queueTrainerBook()
	end
	EventRegistry:RegisterCallback("PlayerSpellsFrame.SpellBookFrame.DisplayedSpellsChanged",
		ns.Measured("Talents: spellbook page changed", NativePageChanged), Talents)
	hooksecurefunc(book, "OnActiveCategoryChanged", ns.Measured("Talents: spellbook category changed", NativePageChanged))
	book:HookScript("OnShow", ns.Measured("Talents: spellbook opened", function()
		extraPage = 0
		queueTrainerBook()
	end))
	book:HookScript("OnHide", ns.Measured("Talents: spellbook closed", function()
		extraPage = 0
		if rowUpdate then
			rowUpdate:Cancel()
			rowUpdate = nil
		end
		if spellScan then
			spellScan:Cancel()
			spellScan = nil
		end
		layer:Hide()
	end))
	layer:Hide()
end

function Talents:Update()
	if queueTrainerBook then
		queueTrainerBook(true)
	end
end

function Talents:OnLogin()
	ns.OnAddOnLoaded("Blizzard_PlayerSpells", function()
		if PlayerSpellsFrame then
			if PlayerSpellsFrame.SpellBookFrame then
				SetupSpellsBook(PlayerSpellsFrame.SpellBookFrame)
				self:Update()
			end
			if TalentsFrame() then
				SetupPlanner(TalentsFrame())
			end
		end
	end)
	P.SetupLegacyPlanner()
	self:RegisterEvent("PLAYER_LEVEL_UP", self.Update)
	self:RegisterEvent("TRAINER_SHOW", function()
		ns.After("Talents: trainer visit (timer)", 0.3, function()
			ScanTrainer()
			self:Update()
		end)
	end)
	self:RegisterEvent("SPELLS_CHANGED", self.Update)
	self:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED", function(_, _, unit)
		if unit == "player" then
			self:Update()
		end
	end)
	if playerClass == "HUNTER" then
		self:RegisterEvent("UNIT_PET", function(_, _, unit)
			if unit == "player" then
				self:Update()
			end
		end)
	end
	for _, event in ipairs({ "PLAYER_LEVEL_UP", "TRAIT_CONFIG_UPDATED", "TRAIT_TREE_CURRENCY_INFO_UPDATED",
		"ACTIVE_COMBAT_CONFIG_CHANGED", "PLAYER_ENTERING_WORLD" }) do
		ns:RegisterEvent(event, Talents.UpdateUnspent, Talents.QueueUnspent)
	end
	Talents.QueueUnspent()
end

---------------------------------------------------------------------------
-- Unspent talent points: a number on the talent button of the micro menu
---------------------------------------------------------------------------
-- Points the player can still spend: the currencies of the active talent tree (the game's own count).
function Talents.UnspentPoints()
	local configID = C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_ClassTalents.GetActiveConfigID()
	local info = configID and C_Traits.GetConfigInfo(configID)
	local treeID = info and info.treeIDs and info.treeIDs[1]
	if not treeID then
		return 0
	end
	local points = 0
	for _, currency in ipairs(C_Traits.GetTreeCurrencyInfo(configID, treeID, false) or {}) do
		points = points + math.max(ns.Number(currency.quantity, 0), 0)
	end
	return points
end

-- The name of the talent the plan gives the next free point to, or nil.
function Talents.NextPlanned()
	if not (Talents.db.enabled and Talents.db.planner and Talents.db.planNext) then
		return nil
	end
	local configID = C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_ClassTalents.GetActiveConfigID()
	if not configID then
		return nil
	end
	local plan = CurrentPlan()
	for _, nodeID in ipairs(CurrentOrder()) do
		local node = C_Traits.GetNodeInfo(configID, nodeID)
		if node and ns.Number(node.ranksPurchased, 0) < (plan[nodeID] or 0) then
			local entryID = node.activeEntry and node.activeEntry.entryID or (node.entryIDs and node.entryIDs[1])
			local entry = entryID and C_Traits.GetEntryInfo(configID, entryID)
			local definition = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
			local name = definition and (definition.overrideName or (definition.spellID and C_Spell.GetSpellName(definition.spellID)))
			return type(name) == "string" and name ~= "" and name or nil
		end
	end
	return nil
end

-- Tooltip of the talent button in the micro menu: with a free point, the talent the plan names next.
local function AddNextToTooltip(self)
	local name = GameTooltip:GetOwner() == self and Talents.UnspentPoints() > 0 and Talents.NextPlanned()
	if name then
		GameTooltip_AddColoredLine(GameTooltip, L.TALENTS_PLAN_NEXT:format(name), PLAN_COLOR)
		GameTooltip:Show()
	end
end

function Talents.UpdateUnspent()
	local button = PlayerSpellsMicroButton or TalentMicroButton
	if not button then
		return
	end
	if Talents.nextHooked ~= button then
		Talents.nextHooked = button
		button:HookScript("OnEnter", ns.Measured("Talents: next planned talent (tooltip)", AddNextToTooltip))
	end
	local points = Talents.db.unspentBadge and Talents.UnspentPoints() or 0
	local badge = Talents.unspentBadge
	if points <= 0 then
		if badge then
			badge:Hide()
		end
		return
	end
	if not badge then
		badge = CreateFrame("Frame", nil, button)
		badge:SetSize(18, 18)
		badge:SetPoint("TOPRIGHT", button, "TOPRIGHT", 4, 2)
		badge:SetFrameLevel(button:GetFrameLevel() + 5)
		badge.Back = badge:CreateTexture(nil, "ARTWORK")
		badge.Back:SetAllPoints()
		badge.Back:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
		badge.Back:SetVertexColor(0.75, 0.05, 0.05)
		badge.Text = badge:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		badge.Text:SetPoint("CENTER", 0, 0)
		badge.Pulse = badge:CreateAnimationGroup()
		badge.Pulse:SetLooping("BOUNCE")
		local fade = badge.Pulse:CreateAnimation("Alpha")
		fade:SetFromAlpha(1)
		fade:SetToAlpha(0.55)
		fade:SetDuration(0.8)
		badge:EnableMouse(false) -- clicks and the tooltip stay with the button
		Talents.unspentBadge = badge
	end
	badge.Text:SetText(points)
	badge:Show()
	badge.Pulse:Play()
end

function Talents.QueueUnspent()
	if not Talents.unspentPending then
		Talents.unspentPending = true
		ns.After("Talents: QueueUnspent (timer)", 0.5, function()
			Talents.unspentPending = false
			Talents.UpdateUnspent()
		end)
	end
end

-- /fp talente: where the plan bar is and whether it shows.
function Talents:PrintStatus()
	local treeFrame = TalentsFrame()
	local treeConfig = treeFrame and treeFrame:IsVisible() and treeFrame.GetConfigID and treeFrame:GetConfigID()
	if treeConfig then
		local nodes, rowOf = TreeState(treeFrame, treeConfig)
		local count, rowSet, specSet = 0, {}, {}
		for _, node in pairs(nodes) do
			count = count + 1
			rowSet[rowOf[node.posY] or 0] = true
			specSet[node.fpSpec or 0] = true
		end
		local rowsN, specsN = 0, 0
		for _ in pairs(rowSet) do rowsN = rowsN + 1 end
		for _ in pairs(specSet) do specsN = specsN + 1 end
		ns.PrintAlways(L.TALENTS_STATUS_TREE, count, rowsN, specsN)
	end
	local frame = TalentsFrame()
	local bar = P.planBar
	local point, relativeTo, relative, x, y
	if bar then
		point, relativeTo, relative, x, y = bar:GetPoint(1)
	end
	ns.PrintAlways(L.TALENTS_STATUS, frame and YES or NO, frame and frame:IsVisible() and YES or NO, bar and YES or NO,
		bar and bar:IsShown() and YES or NO, bar and bar:GetParent() and bar:GetParent():GetName() or "?",
		tostring(point), tostring(relativeTo and relativeTo:GetName() or relative), ns.Number(x, 0), ns.Number(y, 0), Talents.db.planner and YES or NO)
end

function Talents:OnOptionChanged()
	self:Update()
	Talents.UpdateUnspent()
	if not (Talents.db.enabled and Talents.db.planner and Talents.db.classSwitch) and P.ResetPreviewClass then
		P.ResetPreviewClass()
	end
	QueuePlanUpdate()
	P.QueueLegacyUpdate()
end

Talents.options = {
	{ key = "enabled", type = "toggle", name = L.TALENTS_ENABLE, desc = L.TALENTS_ENABLE_DESC },
	{ key = "planner", type = "toggle", name = L.TALENTS_PLANNER, desc = L.TALENTS_PLANNER_DESC },
	{ key = "classSwitch", type = "toggle", name = L.TALENTS_CLASS_SWITCH, desc = L.TALENTS_CLASS_SWITCH_DESC, new = true },
	{ key = "planNext", type = "toggle", name = L.TALENTS_PLAN_ORDER, desc = L.TALENTS_PLAN_ORDER_DESC },
	{ key = "planLevels", type = "toggle", name = L.TALENTS_PLAN_LEVELS_OPT, desc = L.TALENTS_PLAN_LEVELS_OPT_DESC, new = true },
	{ key = "legacyPlanner", type = "toggle", name = L.LEGACY_PLANNER, desc = L.LEGACY_PLANNER_DESC, new = true },
	{ key = "unspentBadge", type = "toggle", name = L.TALENTS_UNSPENT, desc = L.TALENTS_UNSPENT_DESC },
}
