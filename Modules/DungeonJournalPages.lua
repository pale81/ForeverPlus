-- DungeonJournal: the pages (loot list with the bag comparison, map with boss pins, boss texts).
local _, ns = ...
local L = ns.L
local Journal = ns:GetModule("DungeonJournal")
local P = ns.DungeonJournalPrivate
local BossName, BossPage, BossPositionSource, BossSpellName = P.BossName, P.BossPage, P.BossPositionSource, P.BossSpellName
local BossTooltip, Catalog, CurrentInstance, DETAIL_TOP = P.BossTooltip, P.Catalog, P.CurrentInstance, P.DETAIL_TOP
local DETAIL_WIDTH, DETAIL_X, DrawTile, Entrance = P.DETAIL_WIDTH, P.DETAIL_X, P.DrawTile, P.Entrance
local EntranceArt, FormatLevel, HEIGHT, ICON, ItemInfo = P.EntranceArt, P.FormatLevel, P.HEIGHT, P.ICON, P.ItemInfo
local Label, List, LootRows, Name, OpenQuest, PORTRAIT = P.Label, P.List, P.LootRows, P.Name, P.OpenQuest, P.PORTRAIT
local PageButton, PanelButton, QuestRows, QuestTooltip = P.PageButton, P.PanelButton, P.QuestRows, P.QuestTooltip
local RIGHT_MARGIN, ROW, Row, STATES, STATUS, SelectBoss = P.RIGHT_MARGIN, P.ROW, P.Row, P.STATES, P.STATUS, P.SelectBoss
local SelectTab, ShowRows, Tab, Tooltip, WIDTH, bossData = P.SelectTab, P.ShowRows, P.Tab, P.Tooltip, P.WIDTH, P.bossData
local german, requested, requestedItems, tabs = P.german, P.requested, P.requestedItems, P.tabs
local dungeonMapButton, shortcutInstance, bindingUpdatePending
local emptyKeys = {}
local boundMapKeys = emptyKeys
local WISHLIST_STAR = "PetJournal-FavoritesIcon"

local function RefreshGroupWishes()
	local finder = ns:GetModule("GroupFinder")
	if finder and finder.RefreshLootWishes then finder.RefreshLootWishes() end
end

local function WishlistTooltip(button)
	local wanted = P.WantedLoot(P.selection)
	Tooltip(button, wanted and wanted[button:GetParent().item.id] and L.JOURNAL_UNWISH or L.JOURNAL_WISH)
	GameTooltip:Show()
end

local function UpdateWishlistStar(row, shown, wish)
	if shown and not row.wishlistStar then
		local button = CreateFrame("Button", nil, row)
		button:SetSize(24, 24)
		button:SetPoint("RIGHT", -6, 0)
		button:SetHighlightTexture([[Interface\Buttons\UI-Common-MouseHilight]], "ADD")
		local icon = button:CreateTexture(nil, "ARTWORK")
		icon:SetAtlas(WISHLIST_STAR)
		icon:SetSize(17, 17)
		icon:SetPoint("CENTER")
		button.icon = icon
		button:SetScript("OnEnter", ns.Measured("DungeonJournal: wishlist tooltip", WishlistTooltip))
		button:SetScript("OnLeave", GameTooltip_Hide)
		button:SetScript("OnClick", ns.Measured("DungeonJournal: toggle wish", function(self)
			P.ToggleWantedLoot(P.selection, self:GetParent().item.id)
			P.Render(false)
			RefreshGroupWishes()
			if self:IsVisible() then WishlistTooltip(self) else GameTooltip:Hide() end
		end))
		row.wishlistStar = button
	end
	local button = row.wishlistStar
	if not button then return end
	button:SetShown(shown)
	row.text:SetPoint("RIGHT", shown and -34 or -8, 0)
	row.sub:SetPoint("RIGHT", shown and -34 or -8, 0)
	if shown then
		button.icon:SetDesaturated(not wish)
		button.icon:SetAlpha(wish and 1 or 0.48)
	end
end

-- Same comparison as in the bags. The list refreshes when pending item data arrives.
local function UpgradeState(id)
	local _, link = ItemInfo(id)
	local state = link and ns.ItemLinkUpgradeState and ns.ItemLinkUpgradeState(link)
	if state == nil and not requestedItems[id] then
		requestedItems[id] = true
		C_Item.RequestLoadItemDataByID(id)
	end
	return state
end

local function UpgradesAvailable()
	local items = ns:GetModule("Items")
	return items and items.db and items.db.upgradeArrow
end

local function ItemTooltip(row)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetItemByID(row.item.id)
	GameTooltip:Show()
end

local function OpenItem(row)
	local _, link = ItemInfo(row.item.id)
	if link and HandleModifiedItemClick then HandleModifiedItemClick(link) end
end

local function RefreshLoot()
	if P.frame and P.frame:IsShown() and P.selectedTab == "loot" and not P.frame.lootRefresh then
		P.frame.lootRefresh = true
		ns.After("DungeonJournal: refresh loot", 0.15, function()
			P.frame.lootRefresh = nil
			if P.frame:IsShown() and P.selectedTab == "loot" then P.Render(false) end
		end)
	end
end

local function OpenBoss(button)
	if not button.boss or not Journal.db.bossDetails then return end
	GameTooltip:Hide()
	if not button.overlaps then
		SelectBoss(button.bossIndex)
		return
	end
	MenuUtil.CreateContextMenu(button, function(_, root)
		for _, entry in ipairs(button.overlaps) do
			local boss, index = unpack(entry)
			root:CreateButton(BossName(boss), ns.Measured("DungeonJournal: select boss", function() SelectBoss(index) end))
		end
	end)
end

local function PositionMap(image)
	local canvas, view = image.canvas, image.viewport
	local vw, vh = view:GetSize()
	local width, height = canvas:GetWidth() * image.zoom, canvas:GetHeight() * image.zoom
	local limitX, limitY = math.max(0, (width - vw) / 2), math.max(0, (height - vh) / 2)
	image.panX = math.max(-limitX, math.min(limitX, image.panX))
	image.panY = math.max(-limitY, math.min(limitY, image.panY))
	canvas:SetScale(image.zoom)
	canvas:ClearAllPoints()
	canvas:SetPoint("CENTER", view, "CENTER", image.panX / image.zoom, image.panY / image.zoom)
	for i = 1, image.pinCount do
		local pin = image.bossPins[i]
		local x = image.panX + (pin.x - 0.5) * width
		local y = image.panY + (0.5 - pin.y) * height
		pin:ClearAllPoints()
		pin:SetPoint("CENTER", view, "CENTER", x, y)
		pin:SetShown(math.abs(x) + pin:GetWidth() / 2 <= vw / 2 and math.abs(y) + pin:GetHeight() / 2 <= vh / 2)
	end
end

local function StopMapDrag(image)
	image.dragX, image.dragY = false, nil
	ns.SetUpdate(image.viewport, "DungeonJournal: pan map", nil)
end

local function ResetMapView(image)
	StopMapDrag(image)
	image.zoom, image.panX, image.panY = 1, 0, 0
end

local function ZoomMap(image, delta)
	if not Journal.db.mapZoom or not image.hasArt or image.dragX or delta == 0 then return end
	local zoom = math.max(1, math.min(4, image.zoom * (delta > 0 and math.sqrt(2) or 1 / math.sqrt(2))))
	if math.abs(zoom - 1) < 0.001 then zoom = 1 end
	if math.abs(zoom - 4) < 0.001 then zoom = 4 end
	if zoom == image.zoom then return end
	local view = image.viewport
	local scale = view:GetEffectiveScale()
	local centerX, centerY = view:GetCenter()
	local x, y = GetCursorPosition()
	x, y = x / scale - centerX, y / scale - centerY
	local ratio = zoom / image.zoom
	image.panX = x + (image.panX - x) * ratio
	image.panY = y + (image.panY - y) * ratio
	image.zoom = zoom
	PositionMap(image)
end

local function PanMap(view)
	local image = view:GetParent()
	local x, y = GetCursorPosition()
	if x == image.dragX and y == image.dragY then return end
	local scale = view:GetEffectiveScale()
	image.panX = image.panX + (x - image.dragX) / scale
	image.panY = image.panY + (y - image.dragY) / scale
	image.dragX, image.dragY = x, y
	PositionMap(image)
end

local function BossPin(image, index)
	local pin = image.bossPins[index]
	if not pin then
		pin = CreateFrame("Button", nil, image.viewport)
		pin:SetSize(20, 20)
		pin:SetNormalTexture(ICON.boss)
		pin.wishlistGlow = pin:CreateTexture(nil, "BACKGROUND")
		pin.wishlistGlow:SetTexture([[Interface\Buttons\UI-Common-MouseHilight]])
		pin.wishlistGlow:SetBlendMode("ADD")
		pin.wishlistGlow:SetVertexColor(1, 0.72, 0.22)
		pin.wishlistGlow:SetPoint("CENTER")
		pin.wishlistGlow:SetSize(34, 34)
		pin.wishlistStar = pin:CreateTexture(nil, "OVERLAY")
		pin.wishlistStar:SetAtlas(WISHLIST_STAR)
		pin.wishlistStar:SetPoint("CENTER", pin, "TOPRIGHT", -1, -1)
		pin.wishlistStar:SetSize(12, 12)
		pin:SetHighlightTexture([[Interface\Buttons\UI-Common-MouseHilight]], "ADD")
		pin:SetScript("OnClick", ns.Measured("DungeonJournal: open boss", OpenBoss))
		pin:SetScript("OnEnter", ns.Measured("DungeonJournal: boss tooltip", BossTooltip))
		pin:SetScript("OnLeave", GameTooltip_Hide)
		pin:EnableMouseWheel(true)
		pin:SetScript("OnMouseWheel", image.viewport:GetScript("OnMouseWheel"))
		image.bossPins[index] = pin
	end
	return pin
end

local function DrawBossPins(image, entry)
	local count, locations = 0, {}
	local wanted = P.WantedLoot(P.selection)
	if P.mapPage ~= 0 and image.hasArt and Journal.db.bossDetails then
		for index, boss in ipairs(entry.bosses) do
			local info = bossData[boss[1]]
			local position = info and info.position
			if position and BossPage(entry, info) == P.mapPage then
				local x, y = position[2], position[3]
				local key = x .. ":" .. y
				local pin = locations[key]
				if pin then
					pin.overlaps = pin.overlaps or { { pin.boss, pin.bossIndex } }
					pin.overlaps[#pin.overlaps + 1] = { boss, index }
				else
					count = count + 1
					pin = BossPin(image, count)
					pin.boss, pin.bossIndex, pin.x, pin.y, pin.overlaps = boss, index, x, y, false
					locations[key] = pin
					pin.wishlistGlow:Hide()
					pin.wishlistStar:Hide()
					pin:UnlockHighlight()
					pin:SetFrameLevel(image.viewport:GetFrameLevel() + 2)
				end
				if P.BossHasWantedLoot(wanted, boss) then
					pin.wishlistGlow:Show()
					pin.wishlistStar:Show()
				end
				if P.selectedBoss == index then
					pin:LockHighlight()
					pin:SetFrameLevel(image.viewport:GetFrameLevel() + 3)
				end
			end
		end
	end
	for index = count + 1, #image.bossPins do image.bossPins[index]:Hide() end
	image.pinCount = count
end

local function DrawMap(id, entry)
	local image = P.frame.mapImage
	if image.instance ~= id or image.page ~= P.mapPage or not Journal.db.mapZoom then
		ResetMapView(image)
		GameTooltip:Hide()
		image.instance, image.page = id, P.mapPage
	end
	local width, height, tileW, tileH, tiles, x, y
	local pageCount, cropped = 0, false
	local label
	if P.mapPage ~= 0 and entry.floors then
		pageCount = #entry.floors
		tiles = entry.floors[P.mapPage]
		width, height, tileW, tileH = 1002, 668, 256, 256
		label = L.JOURNAL_FLOOR:format(P.mapPage, pageCount)
	elseif P.mapPage ~= 0 and entry.minimap then
		pageCount = #entry.minimap
		local region = entry.minimap[P.mapPage]
		tileW, tileH = 256, 256
		width, height, tiles = region[1], region[2], region[3]
		cropped = true
		label = pageCount == 1 and L.JOURNAL_INTERIOR or L.JOURNAL_SECTION:format(P.mapPage, pageCount)
	else
		width, height, tileW, tileH, tiles, x, y = EntranceArt(id)
		label = L.JOURNAL_ENTRANCE
	end

	P.frame.mapLabel:SetText(label)
	local caption = P.mapPage == 0 and L.JOURNAL_ENTRANCE_NOTE
		or entry.floors and L.JOURNAL_LEGACY_NOTE or L.JOURNAL_MINIMAP_NOTE
	P.frame.prev:SetShown(pageCount > 1)
	P.frame.next:SetShown(pageCount > 1)
	P.frame.entranceButton:SetShown(Entrance(id) ~= nil and (entry.floors ~= nil or entry.minimap ~= nil))
	P.frame.entranceButton:SetText(P.mapPage == 0 and L.JOURNAL_INTERIOR or L.JOURNAL_ENTRANCE)
	image.pin:Hide()
	local used = 0
	if tiles and width > 0 and height > 0 and tileW > 0 and tileH > 0 then
		local scale = math.min(image.viewport:GetWidth() / width, image.viewport:GetHeight() / height)
		image.canvas:SetSize(width * scale, height * scale)
		local columns = math.ceil(width / tileW)
		local count = cropped and #tiles or math.min(#tiles, columns * math.ceil(height / tileH))
		for index = 1, count do
			local file, left, top
			if cropped then
				file, left, top = unpack(tiles[index])
			else
				file = tiles[index]
				left, top = (index - 1) % columns * tileW, math.floor((index - 1) / columns) * tileH
			end
			if file > 0 then
				used = used + 1
				DrawTile(image, used, file, left, top, tileW, tileH, width, height, scale)
			end
		end
		if x and y then
			image.pin:ClearAllPoints()
			image.pin:SetPoint("CENTER", image.canvas, "TOPLEFT", x * width * scale, -y * height * scale)
			image.pin:Show()
		end
	end
	for i = used + 1, #image.tiles do image.tiles[i]:Hide() end
	image.hasArt = used > 0
	image.empty:SetShown(not image.hasArt)
	DrawBossPins(image, entry)
	PositionMap(image)
	local zoomEnabled = image.hasArt and Journal.db.mapZoom
	P.frame.resetZoom:SetShown(zoomEnabled)
	P.frame.mapCaption:SetText(image.hasArt and (caption .. (zoomEnabled and "\n" .. L.JOURNAL_ZOOM_HINT or "")) or "")
end

local function OpenEntry(row, button)
	if row.item then
		OpenItem(row)
	elseif row.quest then
		OpenQuest(row, button)
	elseif button == "LeftButton" then
		OpenBoss(row)
	end
end

local function EntryTooltip(row)
	if row.item then ItemTooltip(row) elseif row.quest then QuestTooltip(row) else BossTooltip(row) end
end

local function SpellTooltip(row)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	if not GameTooltip:SetSpellByID(row.spellID) then
		GameTooltip:AddLine(BossSpellName(row.spellID), 1, 1, 1)
		GameTooltip:Show()
	end
end

local function DrawBossDetails(entry)
	local boss = entry.bosses[P.selectedBoss]
	local info = bossData[boss[1]]
	local details = P.frame.bossDetails
	details.title:SetText(BossName(boss))
	details.order:SetText(L.JOURNAL_ENCOUNTER:format(P.selectedBoss))
	details.mapButton:SetShown(BossPage(entry, info) ~= nil)
	details.lootButton:SetShown(Journal.db.bossLoot)
	local note = info and info.note
	details.note:SetText(note and note[german and 2 or 1] or "")
	local noteHeight = note and details.note:GetStringHeight() + 12 or 0
	details.heading:SetPoint("TOPLEFT", 12, -124 - noteHeight)
	local spells = info and info.spells or {}
	details.empty:SetShown(#spells == 0)
	details.spells:SetShown(#spells > 0)
	details.spells:SetHeight(222 - noteHeight)
	for index, id in ipairs(spells) do
		local row = Row(details.spells, index)
		if not row:GetScript("OnEnter") then
			row:SetScript("OnEnter", ns.Measured("DungeonJournal: ability tooltip", SpellTooltip))
		end
		row.spellID = id
		row.icon:SetTexture(C_Spell.GetSpellTexture(id) or 134400)
		row.text:SetText(BossSpellName(id))
	end
	ShowRows(details.spells, #spells, true)
	details.source:SetText(BossPositionSource(info) or "")
end

P.Render = function(reset)
	local entry = P.data[P.selection]
	if P.selectedTab == "loot" and not Journal.db.bossLoot then P.selectedTab, P.lootBoss = "bosses", nil end
	local map = P.selectedTab == "map"
	local quests = P.selectedTab == "quests"
	local loot = P.selectedTab == "loot"
	local bossDetails = not (map or quests or loot) and P.selectedBoss ~= nil and Journal.db.bossDetails
	for key, button in pairs(P.frame.tabs) do SelectTab(button, key == P.selectedTab) end
	P.frame.tabs.loot:SetShown(Journal.db.bossLoot)
	P.frame.map:SetShown(map)
	P.frame.bossDetails:SetShown(bossDetails)
	P.frame.entries:SetShown(not (map or bossDetails))
	P.frame.listTitle:SetShown(not (map or bossDetails))
	P.frame.listNote:SetShown(not (map or bossDetails))
	P.frame.character:SetShown(quests)
	P.frame.questRequirements:SetShown(quests)
	P.frame.questRequirements:SetChecked(Journal.db.questRequirements)
	P.frame.upgradesOnly:SetShown(loot and UpgradesAvailable() and true or false)
	P.frame.wishlist:SetShown(loot)
	P.frame.wishlist:SetChecked(Journal.db.lootWishlist)
	P.frame.empty:Hide()
	P.frame.art:SetTexture(entry.art ~= 0 and entry.art or nil)
	P.frame.name:SetText(Name(P.selection, entry))
	P.frame.subtitle:SetText((entry.kind == "raid" and L.JOURNAL_RAID or L.JOURNAL_DUNGEON)
		.. "  ·  " .. FormatLevel(entry.min, entry.max))
	P.frame.counts:SetText(L.JOURNAL_BOSS_COUNT:format(#entry.bosses))
	if map then
		DrawMap(P.selection, entry)
		return
	end
	if bossDetails then
		DrawBossDetails(entry)
		return
	end

	local rows = loot and LootRows(entry) or quests and QuestRows(P.selection, P.characterOnly) or entry.bosses
	local upgradesOnly = loot and UpgradesAvailable() and Journal.db.lootUpgradesOnly
	if loot then
		local shown = {}
		for _, record in ipairs(rows) do
			record.upgrade = UpgradesAvailable() and UpgradeState(record.id)
			if not upgradesOnly or record.upgrade == true or record.upgrade == "later" then
				shown[#shown + 1] = record
			end
		end
		rows = shown
	end
	if loot then
		local boss = P.lootBoss and entry.bosses[P.lootBoss]
		P.frame.listTitle:SetText(boss and L.JOURNAL_LOOT_BOSS:format(BossName(boss), #rows) or L.JOURNAL_LOOT_COUNT:format(#rows))
		P.frame.listNote:SetText(L.JOURNAL_LOOT_NOTE)
	else
		P.frame.listTitle:SetText(quests and L.JOURNAL_QUEST_COUNT:format(#rows) or L.JOURNAL_BOSS_COUNT:format(#rows))
		P.frame.listNote:SetText(quests and L.JOURNAL_QUEST_NOTE
			or Journal.db.bossDetails and L.JOURNAL_BOSS_CLICK or L.JOURNAL_BOSS_NOTE)
	end
	local sources = ns:GetModule("LootSources")
	local wanted = P.WantedLoot(P.selection)
	for index, record in ipairs(rows) do
		local row = Row(P.frame.entries, index, OpenEntry)
		row.item = loot and record
		row.quest = quests and record
		row.boss, row.bossIndex, row.overlaps = not (quests or loot) and record, index, false
		UpdateWishlistStar(row, loot and Journal.LootWishlistEnabled(), loot and wanted and wanted[record.id])
		row.selectedArt:SetShown(row.boss and P.BossHasWantedLoot(wanted, row.boss))
		if not row:GetScript("OnEnter") then
			row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
			row:HookScript("OnEnter", ns.Measured("DungeonJournal: entry tooltip", EntryTooltip))
		end
		row.text:SetTextColor(1, 0.82, 0)
		local state = loot and record.upgrade
		if state and not row.upgrade then
			row.upgrade = row:CreateTexture(nil, "OVERLAY", nil, 7)
			row.upgrade:SetAtlas("bags-greenarrow")
			row.upgrade:SetSize(14, 14)
			row.upgrade:SetPoint("TOPRIGHT", row.icon, "TOPRIGHT", 4, 4)
		end
		if row.upgrade then
			ns.SetItemComparisonArrow(row.upgrade, state)
		end
		if loot then
			local name, _, quality = ItemInfo(record.id)
			local color = quality and ITEM_QUALITY_COLORS[quality]
			row.icon:SetTexture(C_Item.GetItemIconByID(record.id) or 134400)
			row.icon:SetDesaturated(false)
			row.text:SetText(name)
			if color then row.text:SetTextColor(color.r, color.g, color.b) end
			row.sub:SetText(record.boss and (BossName(record.boss) .. "  ·  " .. sources.DropRate(record.drops, record.windows))
				or L.JOURNAL_WISH_NO_SOURCE)
			row.sub:SetTextColor(GRAY_FONT_COLOR:GetRGB())
		elseif quests then
			row.icon:SetTexture(record.state == "done" and ICON.done or ICON.quest)
			row.icon:SetDesaturated(record.state == "done")
			row.text:SetText(record.name)
			local level = record.level and record.level > 0 and L.JOURNAL_MIN_LEVEL:format(record.level) or ""
			local side = record.side == "A" and L.JOURNAL_ALLIANCE or record.side == "H" and L.JOURNAL_HORDE
			row.sub:SetText(STATUS[record.state] .. (level ~= "" and "  ·  " .. level or "") .. (side and "  ·  " .. side or ""))
			local color = STATES[record.state]
			if color then
				row.sub:SetTextColor(unpack(color))
			else
				row.sub:SetTextColor(GRAY_FONT_COLOR:GetRGB())
			end
		else
			row.icon:SetTexture(ICON.boss)
			row.icon:SetDesaturated(false)
			row.text:SetText(BossName(record))
			row.sub:SetText(L.JOURNAL_ENCOUNTER:format(index))
			row.sub:SetTextColor(GRAY_FONT_COLOR:GetRGB())
		end
	end
	ShowRows(P.frame.entries, #rows, reset)
	if #rows == 0 then
		P.frame.empty:SetText(upgradesOnly and L.JOURNAL_NO_UPGRADES or loot and L.JOURNAL_NO_LOOT
			or quests and (P.characterOnly and L.JOURNAL_NO_FILTERED_QUESTS or L.JOURNAL_NO_QUESTS)
			or L.JOURNAL_NO_BOSSES)
		P.frame.empty:Show()
	end
end

P.RenderCatalog = function(reset, reveal)
	local query = ns.LowerCommand(strtrim(P.frame.search:GetText() or ""))
	local count, selectedIndex = 0, nil
	for _, entry in ipairs(Catalog()) do
		if entry.data.kind == P.kind and (query == "" or entry.key:find(query, 1, true)
			or entry.data.name[1]:lower():find(query, 1, true)) then
			count = count + 1
			if P.selection == entry.id then selectedIndex = count end
			local row = Row(P.frame.browser, count, function(button) P.Select(button.id) end)
			row.id = entry.id
			row.icon:SetAtlas(P.kind)
			row.text:SetText(entry.title)
			row.sub:SetText(FormatLevel(entry.data.min, entry.data.max))
			row.selectedArt:SetShown(P.selection == entry.id)
		end
	end
	P.frame.noSearch:SetShown(count == 0)
	ShowRows(P.frame.browser, count, reset)
	if reveal and selectedIndex then
		P.frame.browser:SetVerticalScroll(math.min(P.frame.browser.range, (selectedIndex - 1) * ROW))
	end
end

P.Select = function(id)
	if not P.data[id] then return end
	P.selection, P.kind = id, P.data[id].kind
	P.selectedBoss, P.lootBoss = nil, nil
	P.mapPage = (P.data[id].floors or P.data[id].minimap) and 1 or 0
	SelectTab(P.frame.dungeons, P.kind == "dungeon")
	SelectTab(P.frame.raids, P.kind == "raid")
	P.RenderCatalog(false)
	P.Render(true)
end

local function SelectKind(target)
	for _, entry in ipairs(Catalog()) do
		if entry.data.kind == target then
			P.frame.search:SetText("")
			P.Select(entry.id)
			P.RenderCatalog(true)
			return
		end
	end
end

local function MovePage(delta)
	local entry = P.data[P.selection]
	local count = #(entry.floors or entry.minimap)
	P.mapPage = (P.mapPage - 1 + delta) % count + 1
	DrawMap(P.selection, entry)
end

local function CreateMap(panel, parent)
	local map = CreateFrame("Frame", nil, parent)
	map:SetAllPoints()
	local image = CreateFrame("Frame", nil, map, "InsetFrameTemplate")
	image:SetPoint("TOPLEFT", 9, -39)
	image:SetSize(DETAIL_WIDTH - 18, 331)
	image.Bg:SetVertexColor(0.37, 0.34, 0.31)
	local view = CreateFrame("Frame", nil, image)
	view:SetPoint("TOPLEFT", 4, -4)
	view:SetPoint("BOTTOMRIGHT", -4, 4)
	view:SetClipsChildren(true)
	view:EnableMouse(true)
	view:EnableMouseWheel(true)
	view:RegisterForDrag("LeftButton")
	view:SetScript("OnMouseWheel", ns.Measured("DungeonJournal: zoom map", function(_, delta)
		ZoomMap(image, delta)
	end))
	view:SetScript("OnDragStart", ns.Measured("DungeonJournal: start map drag", function()
		if image.zoom <= 1 or not image.hasArt then return end
		image.dragX, image.dragY = GetCursorPosition()
		ns.SetUpdate(view, "DungeonJournal: pan map", PanMap)
	end))
	local stop = ns.Measured("DungeonJournal: stop map drag", function() StopMapDrag(image) end)
	view:SetScript("OnDragStop", stop)
	view:SetScript("OnHide", stop)
	image.viewport = view
	image.canvas = CreateFrame("Frame", nil, view)
	image.canvas:SetSize(1, 1)
	image.canvas:SetPoint("CENTER")
	image.tiles, image.bossPins, image.pinCount = {}, {}, 0
	ResetMapView(image)
	image.pin = image.canvas:CreateTexture(nil, "OVERLAY")
	image.pin:SetSize(26, 26)
	image.pin:SetAtlas("dungeon")
	image.empty = Label(image, "GameFontDisable", "CENTER", 0, 0, L.JOURNAL_NO_MAP)
	panel.mapImage = image
	panel.mapLabel = Label(map, "GameFontNormal", "TOPLEFT", 12, -15)
	panel.mapCaption = Label(map, "GameFontHighlightSmall", "TOPLEFT", 12, -379)
	panel.mapCaption:SetWidth(DETAIL_WIDTH - 24)
	panel.mapCaption:SetWordWrap(true)
	panel.prev = PageButton(map, "Prev", function() MovePage(-1) end)
	panel.prev:SetPoint("TOPRIGHT", -35, -6)
	panel.next = PageButton(map, "Next", function() MovePage(1) end)
	panel.next:SetPoint("TOPRIGHT", -9, -6)
	panel.entranceButton = PanelButton(map, 132, "", function()
		P.mapPage = P.mapPage == 0 and 1 or 0
		DrawMap(P.selection, P.data[P.selection])
	end)
	panel.entranceButton:SetPoint("TOPRIGHT", -68, -8)
	panel.resetZoom = PanelButton(map, 123, L.JOURNAL_RESET_ZOOM, function()
		ResetMapView(image)
		PositionMap(image)
	end)
	panel.resetZoom:SetPoint("RIGHT", panel.entranceButton, "LEFT", -6, 0)
	return map
end

local function CreateBossDetails(parent)
	local details = CreateFrame("Frame", nil, parent)
	details:SetAllPoints()
	local back = PanelButton(details, 123, L.JOURNAL_BOSSES_BACK, function()
		GameTooltip:Hide()
		P.selectedBoss = nil
		P.Render(true)
	end)
	back:SetPoint("TOPLEFT", 9, -8)
	details.mapButton = PanelButton(details, 132, L.JOURNAL_BOSS_SHOW_MAP, function()
		local entry = P.data[P.selection]
		P.selectedTab, P.mapPage = "map", BossPage(entry, bossData[entry.bosses[P.selectedBoss][1]])
		ResetMapView(P.frame.mapImage)
		P.Render(true)
	end)
	details.mapButton:SetPoint("TOPRIGHT", -9, -8)
	details.lootButton = PanelButton(details, 123, L.JOURNAL_LOOT, function()
		GameTooltip:Hide()
		P.selectedTab, P.lootBoss = "loot", P.selectedBoss
		P.Render(true)
	end)
	details.lootButton:SetPoint("RIGHT", details.mapButton, "LEFT", -6, 0)
	details.title = Label(details, "GameFontNormalLarge", "TOPLEFT", 12, -44)
	details.order = Label(details, "GameFontHighlightSmall", "TOPLEFT", 12, -70)
	details.note = Label(details, "GameFontHighlight", "TOPLEFT", 12, -96)
	details.note:SetWidth(DETAIL_WIDTH - 24)
	details.note:SetWordWrap(true)
	details.heading = Label(details, "GameFontNormal", "TOPLEFT", 12, -124, L.JOURNAL_ABILITIES)
	details.spells = List(details, DETAIL_WIDTH - 33, 222)
	details.spells:SetPoint("TOPLEFT", details.heading, "BOTTOMLEFT", -4, -7)
	details.empty = Label(details, "GameFontDisable", "TOPLEFT", 0, 0, L.JOURNAL_NO_ABILITIES)
	details.empty:ClearAllPoints()
	details.empty:SetPoint("TOPLEFT", details.heading, "BOTTOMLEFT", 0, -10)
	details.source = Label(details, "GameFontHighlightSmall", "TOPLEFT", 12, -379)
	details.source:SetWidth(DETAIL_WIDTH - 24)
	details.source:SetWordWrap(true)
	return details
end

local function RefreshQuests()
	if P.frame and P.frame:IsShown() and P.selectedTab == "quests" and not P.frame.questRefresh then
		P.frame.questRefresh = true
		ns.After("DungeonJournal: refresh quests", 0.15, function()
			P.frame.questRefresh = nil
			if P.frame:IsShown() and P.selectedTab == "quests" then P.RefreshQuestRows() end
		end)
	end
end

local function CreateJournal()
	local panel = CreateFrame("Frame", "ForeverPlusDungeonJournal", UIParent, "PortraitFrameTemplate")
	panel:Hide()
	panel:SetSize(WIDTH, HEIGHT)
	panel:SetPoint("CENTER")
	panel:SetFrameStrata("DIALOG")
	panel:SetToplevel(true)
	panel:SetClampedToScreen(true)
	panel:EnableMouse(true)
	panel:SetTitle(L.JOURNAL_TITLE)
	panel:SetPortraitToAsset(PORTRAIT)
	panel.tabPadding = 16
	panel.CloseButton:SetScript("OnClick", ns.Measured("DungeonJournal: close button", function() panel:Hide() end))
	tinsert(UISpecialFrames, panel:GetName())
	ns.FadeIn(panel)

	local screenWidth = ns.Number(UIParent:GetWidth(), WIDTH + 24)
	local screenHeight = ns.Number(UIParent:GetHeight(), HEIGHT + 24)
	panel:SetScale(math.min(1, screenWidth / (WIDTH + 24), screenHeight / (HEIGHT + 24)))

	local sidebar = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
	sidebar:SetPoint("TOPLEFT", 11, -86)
	sidebar:SetPoint("BOTTOMRIGHT", panel, "BOTTOMLEFT", DETAIL_X - 10, 12)
	panel.dungeons = Tab(panel, L.JOURNAL_DUNGEONS, function() SelectKind("dungeon") end)
	panel.dungeons:SetPoint("BOTTOMLEFT", sidebar, "TOPLEFT", 5, -2)
	panel.raids = Tab(panel, L.JOURNAL_RAIDS, function() SelectKind("raid") end)
	panel.raids:SetPoint("LEFT", panel.dungeons, "RIGHT", 6, 0)
	panel.search = CreateFrame("EditBox", nil, sidebar, "SearchBoxTemplate")
	panel.search:SetPoint("TOPLEFT", 12, -10)
	panel.search:SetSize(198, 22)
	panel.search:SetAutoFocus(false)
	panel.search:SetMaxLetters(80)
	panel.search.Instructions:SetText(L.JOURNAL_SEARCH)
	panel.search:HookScript("OnTextChanged", ns.Measured("DungeonJournal: search", function()
		P.RenderCatalog(true)
	end))
	panel.browser = List(sidebar, DETAIL_X - 54, 421)
	panel.browser:SetPoint("TOPLEFT", 7, -39)
	panel.noSearch = Label(sidebar, "GameFontDisable", "TOPLEFT", 14, -46, L.JOURNAL_NO_SEARCH)

	local header = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
	header:SetPoint("TOPLEFT", DETAIL_X, -32)
	header:SetSize(DETAIL_WIDTH, 94)
	panel.art = header:CreateTexture(nil, "ARTWORK")
	panel.art:SetPoint("TOPRIGHT", -4, -4)
	panel.art:SetPoint("BOTTOMRIGHT", -4, 4)
	panel.art:SetWidth(330)
	panel.art:SetTexCoord(0, 1, 0.30, 0.57)
	panel.art:SetVertexColor(0.82, 0.75, 0.62)
	local fade = header:CreateTexture(nil, "ARTWORK", nil, 1)
	fade:SetPoint("TOPLEFT", panel.art)
	fade:SetPoint("BOTTOMRIGHT", panel.art, "BOTTOMLEFT", 160, 0)
	fade:SetColorTexture(1, 1, 1, 1)
	fade:SetGradient("HORIZONTAL", CreateColor(0.08, 0.074, 0.067, 1), CreateColor(0.08, 0.074, 0.067, 0))
	panel.name = Label(header, "GameFontNormalLarge", "TOPLEFT", 13, -16)
	panel.name:SetPoint("RIGHT", -13, 0)
	panel.name:SetWordWrap(false)
	panel.subtitle = Label(header, "GameFontHighlight", "TOPLEFT", 13, -43)
	panel.counts = Label(header, "GameFontHighlightSmall", "TOPLEFT", 13, -65)

	local detail = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
	detail:SetPoint("TOPLEFT", DETAIL_X, DETAIL_TOP)
	detail:SetPoint("BOTTOMRIGHT", -RIGHT_MARGIN, 12)
	panel.tabs = {}
	local previousTab
	for _, spec in ipairs(tabs) do
		local key = spec[1]
		local tab = Tab(panel, spec[2], function()
			P.selectedTab, P.lootBoss = key, nil
			if key == "bosses" then P.selectedBoss = nil end
			P.Render(true)
		end)
		if previousTab then
			tab:SetPoint("LEFT", previousTab, "RIGHT", 6, 0)
		else
			tab:SetPoint("BOTTOMLEFT", detail, "TOPLEFT", 5, -2)
		end
		panel.tabs[key] = tab
		previousTab = tab
	end
	panel.map = CreateMap(panel, detail)
	panel.bossDetails = CreateBossDetails(detail)
	panel.questRequirements = P.CreateQuestRequirementsOption(detail)
	panel.character = CreateFrame("CheckButton", nil, detail, "UICheckButtonTemplate")
	panel.character:SetPoint("TOPLEFT", DETAIL_WIDTH - 185, -5)
	panel.character:SetSize(26, 26)
	panel.character.Text:SetText(L.JOURNAL_MY_QUESTS)
	panel.character:SetHitRectInsets(0, -panel.character.Text:GetStringWidth(), 0, 0)
	panel.character:SetChecked(P.characterOnly)
	panel.character:SetScript("OnClick", ns.Measured("DungeonJournal: character filter", function(button)
		P.characterOnly = button:GetChecked()
		P.Render(true)
	end))
	panel.upgradesOnly = CreateFrame("CheckButton", nil, detail, "UICheckButtonTemplate")
	panel.upgradesOnly:SetPoint("TOPLEFT", DETAIL_WIDTH - 185, -5)
	panel.upgradesOnly:SetSize(26, 26)
	panel.upgradesOnly.Text:SetText(L.JOURNAL_UPGRADES_ONLY)
	panel.upgradesOnly:SetHitRectInsets(0, -panel.upgradesOnly.Text:GetStringWidth(), 0, 0)
	panel.upgradesOnly:SetChecked(Journal.db.lootUpgradesOnly)
	panel.upgradesOnly:SetScript("OnClick", ns.Measured("DungeonJournal: upgrades filter", function(button)
		Journal.db.lootUpgradesOnly = button:GetChecked() and true or false
		P.Render(true)
	end))
	panel.upgradesOnly:SetScript("OnEnter", ns.Measured("DungeonJournal: upgrades filter tooltip", function(button)
		Tooltip(button, L.JOURNAL_UPGRADES_ONLY, L.JOURNAL_UPGRADES_ONLY_DESC)
		GameTooltip:Show()
	end))
	panel.upgradesOnly:SetScript("OnLeave", GameTooltip_Hide)
	panel.wishlist = CreateFrame("CheckButton", nil, detail, "UICheckButtonTemplate")
	panel.wishlist:SetSize(26, 26)
	panel.wishlist.Text:SetText(L.JOURNAL_WISHLIST)
	local wishlistTextWidth = panel.wishlist.Text:GetStringWidth()
	panel.wishlist:SetPoint("BOTTOMRIGHT", detail, "TOPRIGHT", -12 - wishlistTextWidth, 1)
	panel.wishlist:SetHitRectInsets(0, -wishlistTextWidth, 0, 0)
	panel.wishlist:SetScript("OnClick", ns.Measured("DungeonJournal: wishlist option", function(button)
		ns.SetOption("DungeonJournal", "lootWishlist", button:GetChecked() and true or false)
	end))
	panel.wishlist:SetScript("OnEnter", ns.Measured("DungeonJournal: wishlist option tooltip", function(button)
		Tooltip(button, L.JOURNAL_WISHLIST, L.JOURNAL_WISHLIST_DESC)
		GameTooltip:Show()
	end))
	panel.wishlist:SetScript("OnLeave", GameTooltip_Hide)
	panel.entries = List(detail, DETAIL_WIDTH - 33, 326)
	panel.entries:SetPoint("TOPLEFT", 8, -41)
	panel.listTitle = Label(detail, "GameFontNormal", "TOPLEFT", 12, -15)
	panel.listNote = Label(detail, "GameFontHighlightSmall", "TOPLEFT", 12, -379)
	panel.listNote:SetWidth(DETAIL_WIDTH - 24)
	panel.listNote:SetWordWrap(true)
	panel.empty = Label(detail, "GameFontDisable", "TOPLEFT", 16, -62)
	panel.empty:SetWidth(DETAIL_WIDTH - 40)
	panel.empty:SetWordWrap(true)
	panel:SetScript("OnHide", ns.Measured("DungeonJournal: close", function()
		shortcutInstance = nil
		panel.search:ClearFocus()
		panel.art:SetTexture(nil)
		for _, tile in ipairs(panel.mapImage.tiles) do tile:SetTexture(nil) end
		GameTooltip:Hide()
		P.lootIndex = nil
		Journal:UnregisterEvent("QUEST_LOG_UPDATE")
		Journal:UnregisterEvent("QUEST_DATA_LOAD_RESULT")
		Journal:UnregisterEvent("ITEM_DATA_LOAD_RESULT")
		local finder = ns:GetModule("GroupFinder")
		if finder and finder.RefreshJournalButtons then finder.RefreshJournalButtons() end
	end))
	return panel
end

function Journal.IsEnabled()
	return Journal.db and Journal.db.enabled
end

function Journal.IsOpen()
	return P.frame ~= nil and P.frame:IsShown() or false
end

function Journal.Open(id, mapID, x, y)
	if not Journal.IsEnabled() then
		ns.PrintAlways(L.JOURNAL_DISABLED)
		return
	end
	shortcutInstance = nil
	P.frame = P.frame or CreateJournal()
	local explicit = id and P.data[id]
	local current = CurrentInstance()
	local target = explicit and id or P.data[current] and current or P.selection or Catalog()[1].id
	P.frame.entrance = mapID and { id = target, mapID = mapID, x = x, y = y } or nil
	if not P.frame:IsShown() then
		Journal:RegisterEvent("QUEST_LOG_UPDATE", RefreshQuests)
		Journal:RegisterEvent("QUEST_DATA_LOAD_RESULT", function(_, _, questID, success)
			if ns.Number(questID) and requested[questID] and not ns.Secret(success) and success then RefreshQuests() end
		end)
		Journal:RegisterEvent("ITEM_DATA_LOAD_RESULT", function(_, _, itemID, success)
			if ns.Number(itemID) and requestedItems[itemID] and not ns.Secret(success) and success then RefreshLoot() end
		end)
	end
	if explicit or target ~= P.selection then
		P.selectedTab = "map"
		P.frame.search:SetText("")
		P.Select(target)
		P.RenderCatalog(true, true)
	else
		P.Render(false)
	end
	P.frame:Show()
	local finder = ns:GetModule("GroupFinder")
	if finder and finder.RefreshJournalButtons then finder.RefreshJournalButtons() end
end

function Journal.Toggle()
	if P.frame and P.frame:IsShown() then
		P.frame:Hide()
	else
		Journal.Open()
	end
end

function Journal.HasInstance(id)
	return P.data[id] ~= nil
end

function Journal.HasDungeon(id)
	return P.data[id] and P.data[id].kind == "dungeon"
end

function Journal.InstanceName(id)
	return Name(id, P.data[id])
end

function Journal.OpenDungeons()
	if Journal.HasDungeon(P.selection) then
		Journal.Open(P.selection)
		return
	end
	for _, entry in ipairs(Catalog()) do
		if entry.data.kind == "dungeon" then
			Journal.Open(entry.id)
			return
		end
	end
end

-- When the client has no displayable dungeon map, its regular map binding opens the world instead.
local function DungeonMapShortcutTarget()
	if not Journal.IsEnabled() or not Journal.db.dungeonMapKey then return end
	local id, instanceType = CurrentInstance()
	local entry = id and P.data[id]
	if instanceType ~= "party" or not entry or not (entry.floors or entry.minimap) then return end

	local mapID = ns.Number(C_Map.GetBestMapForUnit("player"))
	while mapID and mapID > 0 do
		local info = C_Map.GetMapInfo(mapID)
		if not info then break end
		local hasArt = C_Map.MapHasArt(mapID)
		if not ns.Secret(hasArt) and hasArt then
			local mapType = ns.Number(info.mapType)
			if mapType == Enum.UIMapType.Dungeon or mapType == Enum.UIMapType.Micro then return end
			break
		end
		mapID = ns.Number(info.parentMapID)
	end
	return id
end

local function ToggleDungeonMap()
	local id = DungeonMapShortcutTarget()
	if not id then return end
	if shortcutInstance == id and Journal.IsOpen() then
		P.frame:Hide()
	else
		Journal.Open(id)
		shortcutInstance = id
	end
end

local function SetDungeonMapBinding(id)
	local keys = id and { GetBindingKey("TOGGLEWORLDMAP") } or emptyKeys
	local sameKeys = #keys == #boundMapKeys
	for index, key in ipairs(keys) do
		if key ~= boundMapKeys[index] then
			sameKeys = false
			break
		end
	end
	if sameKeys then return end
	if dungeonMapButton then
		ClearOverrideBindings(dungeonMapButton)
	else
		dungeonMapButton = CreateFrame("Button", "ForeverPlusDungeonMapButton")
		dungeonMapButton:SetScript("OnClick", ns.Measured("DungeonJournal: map key", ToggleDungeonMap))
	end
	for _, key in ipairs(keys) do
		SetOverrideBindingClick(dungeonMapButton, false, key, dungeonMapButton:GetName())
	end
	boundMapKeys = keys
end

local function RefreshDungeonMapBinding()
	local id = DungeonMapShortcutTarget()
	if shortcutInstance and shortcutInstance ~= id then P.frame:Hide() end
	if not id and #boundMapKeys == 0 then return end
	if InCombatLockdown() then
		if not bindingUpdatePending then
			bindingUpdatePending = true
			ns.RunOutOfCombat(function()
				bindingUpdatePending = nil
				RefreshDungeonMapBinding()
			end)
		end
		return
	end
	SetDungeonMapBinding(id)
end

local function UpdateBookButton()
	if P.bookButton then
		P.bookButton:SetShown(Journal.IsEnabled() and Journal.db.bookButton and not WorldMapFrame:IsMaximized())
	end
end

function Journal:OnLogin()
	for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "UPDATE_BINDINGS", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS",
		"ZONE_CHANGED_NEW_AREA", "MAP_EXPLORATION_UPDATED" }) do
		self:RegisterEvent(event, RefreshDungeonMapBinding)
	end
	RefreshDungeonMapBinding()
	ns.OnAddOnLoaded("Blizzard_WorldMap", function()
		local border = WorldMapFrame and WorldMapFrame.BorderFrame
		local portrait = border and border.GetPortrait and border:GetPortrait()
		if not portrait then return end
		P.bookButton = CreateFrame("Button", "ForeverPlusMapBookJournalButton", border.PortraitContainer)
		P.bookButton:SetPoint("TOPLEFT", portrait, "TOPLEFT", 9, -9)
		P.bookButton:SetPoint("BOTTOMRIGHT", portrait, "BOTTOMRIGHT", -9, 9)
		P.bookButton:SetScript("OnClick", ns.Measured("DungeonJournal: map book", function()
			GameTooltip:Hide()
			Journal.Toggle()
		end))
		P.bookButton:SetScript("OnEnter", ns.Measured("DungeonJournal: book tooltip", function(button)
			Tooltip(button, L.JOURNAL_TITLE, L.JOURNAL_BOOK_CLICK)
			GameTooltip:Show()
		end))
		P.bookButton:SetScript("OnLeave", GameTooltip_Hide)
		local update = ns.Measured("DungeonJournal: map book visibility", UpdateBookButton)
		hooksecurefunc(border, "SetPortraitShown", update)
		WorldMapFrame:HookScript("OnShow", update)
		UpdateBookButton()
	end)
end

function Journal:OnOptionChanged(key)
	if key == "questRequirements" and P.frame then P.frame.questRequirements:SetChecked(self.db.questRequirements) end
	if key == "questRequirements" then return end
	if key == "enabled" or key == "dungeonMapKey" then RefreshDungeonMapBinding() end
	if P.frame and P.frame:IsShown() then
		if self.db.enabled then P.Render(false) else P.frame:Hide() end
	end
	if key == "enabled" or key == "bossLoot" or key == "lootWishlist" then RefreshGroupWishes() end
	if key == "lootWishlist" then return end
	UpdateBookButton()
	local finder = ns:GetModule("GroupFinder")
	if finder and finder.RefreshJournalButtons then finder.RefreshJournalButtons() end
	ns.MapSymbols.Refresh()
end

ns.AddMapFilterEntry(function(root)
	if Journal.IsEnabled() then
		ns.CreateOptionCheckbox(root, L.JOURNAL_DUNGEON_MAP_KEY, "DungeonJournal", "dungeonMapKey", L.JOURNAL_DUNGEON_MAP_KEY_DESC)
		root:CreateButton(L.JOURNAL_TITLE, Journal.Toggle)
	end
end)

Journal.options = {
	{ key = "enabled", type = "toggle", name = L.JOURNAL_TITLE, desc = L.JOURNAL_OPTION, new = true },
	{ key = "bookButton", type = "toggle", name = L.JOURNAL_BOOK_OPTION, parent = "enabled", new = true },
	{ key = "dungeonMapKey", type = "toggle", name = L.JOURNAL_DUNGEON_MAP_KEY, desc = L.JOURNAL_DUNGEON_MAP_KEY_DESC, parent = "enabled" },
	{ key = "questWaypoint", type = "toggle", name = L.JOURNAL_PICKUP_OPTION, parent = "enabled", new = true },
	{ key = "questRequirements", type = "toggle", name = L.JOURNAL_QUEST_REQUIREMENTS_OPTION, parent = "enabled" },
	{ key = "mapZoom", type = "toggle", name = L.JOURNAL_ZOOM_OPTION, parent = "enabled", new = true },
	{ key = "bossDetails", type = "toggle", name = L.JOURNAL_BOSS_OPTION, parent = "enabled", new = true },
	{ key = "bossLoot", type = "toggle", name = L.JOURNAL_LOOT_OPTION, desc = L.JOURNAL_LOOT_OPTION_DESC, parent = "enabled" },
	{ key = "lootWishlist", type = "toggle", name = L.JOURNAL_WISHLIST, desc = L.JOURNAL_WISHLIST_DESC, parent = "bossLoot" },
	{ type = "button", name = L.JOURNAL_TITLE, text = L.JOURNAL_OPEN, func = function() Journal.Open() end },
}
