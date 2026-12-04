-- Display the shopping shortages in the quest log menu and next to the tracked objectives.
local _, ns = ...
local L = ns.L
local Workshop = ns:GetModule("Workshop")
local WIDTH, HEADER, ROW, MAX_ROWS = 246, 28, 17, 6
local tracker, panel, menuHooked
local missing = {}

local function Line(material)
	return L.WORKSHOP_TRACK_LINE:format(Workshop.FormatMissing(material), material.name)
end

local function Position()
	if not (panel and panel:IsShown()) then return end
	local shown = tracker:IsShown()
	local position
	if shown then
		local bottom = tracker.NineSlice and ns.Number(tracker.NineSlice:GetBottom())
		local left = ns.Number(tracker:GetLeft(), 0)
		position = bottom and bottom > panel:GetHeight() + 62 and "below"
			or (left > WIDTH + 10 and "left" or "right")
	elseif ns.Number(tracker:GetTop()) then
		position = "alone"
	else
		position = "default"
	end
	if panel.position == position then return end
	panel.position = position
	panel:ClearAllPoints()
	if position == "below" then
		panel:SetPoint("TOPRIGHT", tracker.NineSlice, "BOTTOMRIGHT", -5, -5)
	elseif position == "left" then
		panel:SetPoint("TOPRIGHT", tracker, "TOPLEFT", -10, -5)
	elseif position == "right" then
		panel:SetPoint("TOPLEFT", tracker, "TOPRIGHT", 10, -5)
	elseif position == "alone" then
		panel:SetPoint("TOPRIGHT", tracker, "TOPRIGHT", 0, 0)
	else
		panel:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -52, -235)
	end
end

local function BuildPanel()
	local frame = CreateFrame("Frame", "ForeverPlusWorkshopTracker", UIParent)
	frame:SetFrameStrata("LOW")
	frame:SetWidth(WIDTH)
	frame:SetClampedToScreen(true)
	-- Keep inherited tracker fades separate from effects that fade the addon frame itself.
	local content = CreateFrame("Frame", nil, frame)
	content:SetAllPoints()
	frame.content = content

	local head = CreateFrame("Button", nil, content)
	head:SetPoint("TOPLEFT")
	head:SetPoint("TOPRIGHT")
	head:SetHeight(HEADER)
	local header = head:CreateTexture(nil, "BACKGROUND")
	header:SetAllPoints()
	header:SetAtlas("ui-questtracker-primary-objective-header")
	local title = head:CreateFontString(nil, "ARTWORK", "ObjectiveTrackerHeaderFont")
	title:SetPoint("LEFT", 9, 0)
	title:SetText(L.WORKSHOP_TITLE)
	head:SetHighlightAtlas("ui-questtrackerbutton-yellow-highlight", "ADD")
	head:SetScript("OnClick", ns.Measured("Workshop: open from tracker", Workshop.Open))

	local backdrop = content:CreateTexture(nil, "BACKGROUND")
	backdrop:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
	backdrop:SetPoint("BOTTOMRIGHT")
	backdrop:SetColorTexture(0, 0, 0, 0.34)
	frame.lines = {}
	for i = 1, MAX_ROWS + 1 do
		local line = content:CreateFontString(nil, "ARTWORK", "ObjectiveTrackerLineFont")
		line:SetPoint("TOPLEFT", 9, -HEADER - (i - 1) * ROW - 3)
		line:SetPoint("TOPRIGHT", -9, -HEADER - (i - 1) * ROW - 3)
		line:SetJustifyH("LEFT")
		line:SetWordWrap(false)
		frame.lines[i] = line
	end
	return frame
end

local function UpdateVisibility()
	if not (tracker and panel) then return end
	local alpha = ns.Number(tracker:GetAlpha(), 1)
	panel.content:SetAlpha(alpha)
	panel:SetShown(#missing > 0 and alpha > 0 and not tracker:IsCollapsed())
	Position()
end

local function Render()
	if not tracker or (#missing == 0 and not panel) then return end
	if not panel then panel = BuildPanel() end
	local more = #missing - MAX_ROWS
	local used = math.min(#missing, MAX_ROWS) + (more > 0 and 1 or 0)
	for i, line in ipairs(panel.lines) do
		if i <= used then
			line:SetText(i <= MAX_ROWS and Line(missing[i]) or L.WORKSHOP_TRACK_MORE:format(more))
		end
		line:SetShown(i <= used)
	end
	panel:SetHeight(HEADER + used * ROW + 6)
	UpdateVisibility()
end

function Workshop.UpdateTracker(materials)
	wipe(missing)
	for _, material in ipairs(materials or {}) do
		if material.missing > 0 then missing[#missing + 1] = material end
	end
	Render()
end

local function AddQuestLogMenu(owner, root)
	local quests = QuestMapFrame and QuestMapFrame.QuestsFrame
	local scroll = quests and quests.ScrollFrame
	if not (Workshop.db.enabled and scroll and owner == scroll.SettingsDropdown) then return end
	root:CreateDivider()
	ns.AddSortedMenuEntries(root, function(menu)
		local list = menu:CreateButton(L.WORKSHOP_TITLE)
		list:SetScrollMode(265)
		local toggle = list:CreateCheckbox(L.WORKSHOP_TRACK, Workshop.IsTracking, Workshop.ToggleTracking)
		toggle:SetResponse(MenuResponse.CloseAll)
		list:CreateDivider()
		if Workshop.IsTracking() then
			if #missing == 0 then
				list:CreateTitle(next(Workshop.cdb.recipes) and L.WORKSHOP_TRACK_READY or L.WORKSHOP_NO_RECIPES)
			else
				for _, material in ipairs(missing) do list:CreateTitle(Line(material)) end
			end
		end
		list:CreateButton(L.WORKSHOP_OPEN, Workshop.Open)
	end)
end

function Workshop.InitTracker()
	if not menuHooked and Menu and type(Menu.ModifyMenu) == "function" then
		menuHooked = true
		Menu.ModifyMenu("MENU_QUEST_MAP_FRAME_SETTINGS", ns.Measured("Workshop: quest log menu", AddQuestLogMenu))
	end
	if tracker then return end
	ns.OnAddOnLoaded("Blizzard_ObjectiveTracker", function()
		local frame = ObjectiveTrackerFrame
		if not (frame and type(frame.Update) == "function" and type(frame.IsCollapsed) == "function") then return end
		tracker = frame
		local update = ns.Measured("Workshop: align with quest tracker", UpdateVisibility)
		hooksecurefunc(frame, "Update", update)
		hooksecurefunc(frame, "SetAlpha", update)
		frame:HookScript("OnShow", update)
		frame:HookScript("OnHide", update)
		-- Native dirty updates can call a saved Update closure. Follow the resulting content height as well.
		if frame.NineSlice then frame.NineSlice:HookScript("OnSizeChanged", update) end
		Render()
	end)
end
