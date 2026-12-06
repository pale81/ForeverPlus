-- Personal fishing loot, confirmed by changes to the client's fishing loot slots.
local _, ns = ...
local L = ns.L
local journal = ns:NewModule("FishingJournal", {
	charDefaults = { places = {}, evenings = {} },
})
local helpers = ns:GetModule("Helpers")
local pending
local window, refreshQueued, RefreshSoon

local function Text(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then
		return value
	end
end

local function Location()
	local zone = Text(GetRealZoneText()) or Text(GetZoneText())
	local subzone = Text(GetSubZoneText())
	local minimap = Text(GetMinimapZoneText())
	zone = zone or minimap or subzone or ""
	if not subzone or subzone == zone then
		subzone = minimap
	end
	-- The client supplies names around the player, including water if it is a named subzone.
	return GetLocale(), zone, subzone ~= zone and subzone or ""
end

local function Evening()
	local now = time()
	local day = date("*t", now)
	-- Twelve hours back before 06:00 reaches the previous calendar day even at a DST change.
	return date("%Y-%m-%d", day.hour < 6 and now - 12 * 3600 or now)
end

local function Bucket(parent, key)
	local bucket = parent[key]
	if not bucket then
		bucket = {}
		parent[key] = bucket
	end
	return bucket
end

local function ReadSlot(index)
	local kind = GetLootSlotType(index)
	if ns.Secret(kind) or kind ~= Enum.LootSlotType.Item then return end
	local link = Text(GetLootSlotLink(index))
	local id = link and tonumber(link:match("|Hitem:(%d+)[:|]"))
	local _, name, quantity = GetLootSlotInfo(index)
	quantity = ns.Number(quantity)
	if id and quantity and quantity > 0 then
		return { id = id, name = Text(name), count = quantity }
	end
end

local function CloseLoot()
	pending = nil
end

function journal.CaptureWindow()
	if not helpers.db.fishingJournal then return end
	local fishing = IsFishingLoot()
	if ns.Secret(fishing) or not fishing then
		CloseLoot()
		return
	end
	if not pending then
		local locale, zone, subzone = Location()
		pending = { locale = locale, zone = zone, subzone = subzone, slots = {} }
	end
	for index = 1, ns.Number(GetNumLootItems(), 0) do
		-- A cleared slot keeps a marker until close, even if the client repeats ready/opened.
		if pending.slots[index] == nil then
			pending.slots[index] = ReadSlot(index)
		end
	end
end

function journal:LOOT_OPENED(_, _, fromItem)
	if ns.Secret(fromItem) or fromItem then
		CloseLoot()
	else
		self.CaptureWindow()
	end
end

local function AddCatch(slot, count)
	local places = Bucket(journal.cdb.places, pending.locale)
	local items = Bucket(Bucket(places, pending.zone), pending.subzone)
	local item = Bucket(items, slot.id)
	item.count = (item.count or 0) + count
	item.name = slot.name or item.name
	local evening = Evening()
	local evenings = journal.cdb.evenings
	evenings[evening] = (evenings[evening] or 0) + count
	RefreshSoon()
end

function journal:LOOT_SLOT_CLEARED(_, index)
	index = ns.Number(index)
	if not pending or not index then return end
	local slot = pending.slots[index]
	pending.slots[index] = false
	if slot then AddCatch(slot, slot.count) end
end

function journal:LOOT_SLOT_CHANGED(_, index)
	index = ns.Number(index)
	if not pending or not index or pending.slots[index] == false then return end
	local current = ReadSlot(index)
	if not current then return end -- An empty slot is accounted for by LOOT_SLOT_CLEARED.
	local previous = pending.slots[index]
	pending.slots[index] = current
	if previous and previous.id == current.id and previous.count > current.count then
		AddCatch(previous, previous.count - current.count)
	end
end

function journal:UpdateTracking()
	CloseLoot()
	local enabled = helpers.db.fishingJournal
	self:ToggleEvent("LOOT_READY", enabled, self.CaptureWindow)
	self:ToggleEvent("LOOT_OPENED", enabled)
	self:ToggleEvent("LOOT_SLOT_CLEARED", enabled)
	self:ToggleEvent("LOOT_SLOT_CHANGED", enabled)
	self:ToggleEvent("LOOT_CLOSED", enabled, CloseLoot)
	self:ToggleEvent("PLAYER_LEAVING_WORLD", enabled, CloseLoot)
	RefreshSoon()
end

journal.OnLogin = journal.UpdateTracking

function journal:CurrentCatches()
	local locale, zone, subzone = Location()
	local places = self.cdb.places[locale]
	local area = places and places[zone]
	local counts, rows = {}, {}
	if area then
		for name, items in pairs(area) do
			if subzone == "" or name == subzone then
				for id, item in pairs(items) do
					local entry = Bucket(counts, id)
					entry.count = (entry.count or 0) + item.count
					entry.name = entry.name or item.name
				end
			end
		end
	end
	for id, entry in pairs(counts) do
		local label = Text(C_Item.GetItemNameByID(id)) or entry.name or L.FISHING_JOURNAL_ITEM:format(id)
		rows[#rows + 1] = { label = label, count = entry.count }
	end
	table.sort(rows, function(a, b)
		if a.count ~= b.count then return a.count > b.count end
		return a.label < b.label
	end)
	local label = zone ~= "" and zone or L.FISHING_JOURNAL_UNKNOWN
	if subzone ~= "" then label = L.FISHING_JOURNAL_PLACE:format(label, subzone) end
	return rows, label
end

function journal:BestEvenings()
	local rows = {}
	for day, count in pairs(self.cdb.evenings) do
		rows[#rows + 1] = { label = day, count = count }
	end
	table.sort(rows, function(a, b)
		if a.count ~= b.count then return a.count > b.count end
		return a.label > b.label
	end)
	for i = #rows, 11, -1 do rows[i] = nil end
	return rows
end

local function Refresh(retainScroll)
	local rows, heading, empty
	if window.selectedTab == 1 then
		rows, heading = journal:CurrentCatches()
		empty = L.FISHING_JOURNAL_NO_CATCHES
	else
		rows = journal:BestEvenings()
		heading = L.FISHING_JOURNAL_EVENING_SCOPE
		empty = L.FISHING_JOURNAL_NO_EVENINGS
	end
	window.Heading:SetText(heading)
	window.Empty:SetText(empty)
	window.Empty:SetShown(#rows == 0)
	window.Status:SetShown(not helpers.db.fishingJournal)
	window.List:SetDataProvider(CreateDataProvider(rows), retainScroll and ScrollBoxConstants.RetainScrollPosition)
end

RefreshSoon = function()
	if refreshQueued or not (window and window:IsShown()) then return end
	refreshQueued = true
	ns.NextFrame("FishingJournal: refresh", function()
		refreshQueued = nil
		if window:IsShown() then Refresh(true) end
	end)
end

local function InitRow(row, data)
	if not row.Label then
		row.Label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		row.Label:SetPoint("LEFT", 4, 0)
		row.Label:SetPoint("RIGHT", -66, 0)
		row.Label:SetJustifyH("LEFT")
		row.Label:SetWordWrap(false)
		row.Count = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		row.Count:SetPoint("RIGHT", -5, 0)
	end
	row.Label:SetText(data.label)
	row.Count:SetText(data.count)
end

local function CreateWindow()
	local panel = CreateFrame("Frame", "ForeverPlusFishingJournal", UIParent, "ButtonFrameTemplate")
	panel:Hide()
	panel:SetTitle(L.FISHING_JOURNAL)
	panel:SetSize(388, 319)
	panel:SetPoint("CENTER")
	panel:SetFrameStrata("DIALOG")
	panel:SetToplevel(true)
	panel:SetClampedToScreen(true)
	panel:EnableMouse(true)
	ButtonFrameTemplate_HidePortrait(panel)
	panel.CloseButton:SetScript("OnClick", ns.Measured("FishingJournal: close", function() panel:Hide() end))
	tinsert(UISpecialFrames, "ForeverPlusFishingJournal")

	panel.Tabs = {}
	panel.tabPadding = 16
	for i, label in ipairs({ L.FISHING_JOURNAL_HERE, L.FISHING_JOURNAL_BEST }) do
		local tab = CreateFrame("Button", nil, panel, "PanelTopTabButtonTemplate")
		tab:SetID(i)
		tab:SetText(label)
		if i == 1 then tab:SetPoint("BOTTOMLEFT", panel.Inset, "TOPLEFT", 10, -2) end
		tab:SetScript("OnClick", ns.Measured("FishingJournal: select tab", function(self)
			PanelTemplates_SetTab(panel, self:GetID())
			Refresh(false)
		end))
		panel.Tabs[i] = tab
	end
	PanelTemplates_SetNumTabs(panel, #panel.Tabs)
	PanelTemplates_SetTab(panel, 1)

	panel.Heading = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	panel.Heading:SetPoint("TOPLEFT", 18, -67)
	panel.Heading:SetPoint("TOPRIGHT", -18, -67)
	panel.Heading:SetJustifyH("LEFT")
	panel.Heading:SetWordWrap(false)

	local list = CreateFrame("Frame", nil, panel, "WowScrollBoxList")
	list:SetPoint("TOPLEFT", panel.Heading, "BOTTOMLEFT", -4, -8)
	list:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -31, 29)
	local scrollbar = CreateFrame("EventFrame", nil, panel, "MinimalScrollBar")
	scrollbar:SetPoint("TOPLEFT", list, "TOPRIGHT", 5, 0)
	scrollbar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 5, 0)
	scrollbar:SetHideIfUnscrollable(true)
	local view = CreateScrollBoxListLinearView()
	view:SetElementExtent(23)
	view:SetElementInitializer("Frame", ns.Measured("FishingJournal: display row", InitRow))
	ScrollUtil.InitScrollBoxListWithScrollBar(list, scrollbar, view)
	panel.List = list

	panel.Empty = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	panel.Empty:SetPoint("CENTER", list)
	panel.Status = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	panel.Status:SetPoint("BOTTOMLEFT", 18, 11)
	panel.Status:SetText(L.FISHING_JOURNAL_PAUSED)
	panel:SetScript("OnEvent", ns.Measured("FishingJournal: location changed", RefreshSoon))
	panel:HookScript("OnShow", ns.Measured("FishingJournal: watch location", function(self)
		self:RegisterEvent("ZONE_CHANGED")
		self:RegisterEvent("ZONE_CHANGED_NEW_AREA")
		self:RegisterEvent("ZONE_CHANGED_INDOORS")
		self:RegisterEvent("PLAYER_ENTERING_WORLD")
		Refresh(false)
	end))
	panel:HookScript("OnHide", ns.Measured("FishingJournal: stop watching location", function(self)
		self:UnregisterAllEvents()
	end))
	return panel
end

function journal.Open()
	window = window or CreateWindow()
	if window:IsShown() then
		Refresh(false)
	else
		window:Show()
	end
	window:Raise()
end
