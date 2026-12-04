local _, ns = ...
local L = ns.L
local Onboarding = ns:NewModule("Onboarding")
local hasRoutePlanner = ns:GetModule("RoutePlanner") ~= nil

local BOOK = [[Interface\Icons\INV_Misc_Book_09]]
local QUEST = [[Interface\Icons\INV_Misc_Note_01]]
local GEAR = [[Interface\Icons\INV_Sword_04]]
local TRAVEL = [[Interface\Icons\INV_Misc_Map_01]]
local WIDTH, HEIGHT, MARGIN = 720, 552, 22
local BODY_WIDTH = WIDTH - 2 * MARGIN
local COLUMN = (BODY_WIDTH - 12) / 2
local GOLD = { 1, 0.82, 0.44 }
local MUTED = { 0.74, 0.77, 0.83 }

local interests = {
	{ L.ONBOARDING_QUESTS, L.ONBOARDING_QUESTS_DESC, QUEST, settings = {
		{ "Quests", "nameplateIcons", L.QUESTS_NAMEPLATE_ICONS },
		{ "Quests", "trackerPreview", L.QUESTS_TRACKER_PREVIEW },
	} },
	{ L.ONBOARDING_DUNGEONS, L.ONBOARDING_DUNGEONS_DESC, BOOK, settings = {
		{ "DungeonJournal", "enabled", L.JOURNAL_TITLE },
		{ "DungeonJournal", "bookButton", L.JOURNAL_BOOK_OPTION },
		{ "DungeonJournal", "dungeonMapKey", L.JOURNAL_DUNGEON_MAP_KEY },
	} },
	{ L.ONBOARDING_GEAR, L.ONBOARDING_GEAR_DESC, GEAR, settings = {
		{ "Tooltip", "vendorSource", L.TOOLTIP_VENDOR_SOURCE },
		{ "Tooltip", "questRewardSource", L.TOOLTIP_QUEST_REWARD_SOURCE },
		{ "RecipeRadar", "enabled", L.RADAR_ENABLE },
		{ "RecipeRadar", "worldMap", L.ONBOARDING_RADAR_MAP },
	} },
	{ L.ONBOARDING_TRAVEL, hasRoutePlanner and L.ONBOARDING_TRAVEL_DESC or L.ONBOARDING_WAYPOINT_DESC, TRAVEL, settings = {
		{ "Waypoint", "enabled", L.WAYPOINT_ENABLE },
		{ "RoutePlanner", "enabled", L.ROUTE_ENABLE },
		{ "RoutePlanner", "mapPanel", L.ROUTE_MAP_PANEL },
	} },
}

local display = {
	{
		title = L.ONBOARDING_TOOLTIPS, setting = { "Tooltip", "shiftInfo", L.TOOLTIP_SHIFT_INFO },
		{ L.ONBOARDING_KEEP },
		{ L.ONBOARDING_TIPS_SHIFT, L.ONBOARDING_TIPS_SHIFT_DESC, value = true },
		{ L.ONBOARDING_TIPS_ALWAYS, L.ONBOARDING_TIPS_ALWAYS_DESC, value = false },
	},
	{
		title = L.ONBOARDING_DIALOGS, setting = { "Dialog", "enabled", L.ONBOARDING_DIALOG_EXPANDED },
		{ L.ONBOARDING_KEEP },
		{ L.ONBOARDING_DIALOG_EXPANDED, L.ONBOARDING_DIALOG_EXPANDED_DESC, value = true },
		{ L.ONBOARDING_DIALOG_STANDARD, L.ONBOARDING_DIALOG_STANDARD_DESC, value = false },
	},
}

local chapters = {
	{ L.ONBOARDING_WELCOME, L.ONBOARDING_WELCOME_TITLE, L.ONBOARDING_WELCOME_DESC },
	{ L.ONBOARDING_PLAYSTYLE, L.ONBOARDING_PLAYSTYLE_TITLE, L.ONBOARDING_PLAYSTYLE_DESC },
	{ L.ONBOARDING_DISPLAY, L.ONBOARDING_DISPLAY_TITLE, L.ONBOARDING_DISPLAY_DESC },
	{ L.ONBOARDING_REVIEW, L.ONBOARDING_REVIEW_TITLE, L.ONBOARDING_REVIEW_DESC },
}

local function Recommend(plan, setting, value)
	local moduleName, key, label = unpack(setting)
	local module = ns:GetModule(moduleName)
	local before = module and module.db and module.db[key]
	if type(before) == "boolean" and before ~= value then
		plan[#plan + 1] = { module = moduleName, key = key, label = label, before = before, value = value }
	end
end

local function BuildPlan(answers)
	local plan = {}
	for index, interest in ipairs(interests) do
		if answers.interests[index] then
			for _, setting in ipairs(interest.settings) do
				Recommend(plan, setting, true)
			end
		end
	end
	for index, question in ipairs(display) do
		local value = question[answers.display[index]].value
		if value ~= nil then
			Recommend(plan, question.setting, value)
		end
	end
	return plan
end

local function SamePlan(first, second)
	if #first ~= #second then return false end
	for index, change in ipairs(first) do
		local other = second[index]
		if change.module ~= other.module or change.key ~= other.key or change.value ~= other.value then
			return false
		end
	end
	return true
end

local function Label(parent, font, x, y, width, message, color)
	local label = parent:CreateFontString(nil, "ARTWORK", font)
	label:SetPoint("TOPLEFT", x, y)
	label:SetWidth(width)
	label:SetJustifyH("LEFT")
	if color then label:SetTextColor(unpack(color)) end
	label:SetText(message)
	return label
end

local function Fill(parent, layer, ...)
	local texture = parent:CreateTexture(nil, layer)
	texture:SetAllPoints()
	texture:SetColorTexture(...)
	return texture
end

local function Rule(parent, y, color, alpha)
	local texture = parent:CreateTexture(nil, "ARTWORK")
	texture:SetPoint("TOPLEFT", 0, y)
	texture:SetPoint("TOPRIGHT", 0, y)
	texture:SetHeight(1)
	texture:SetColorTexture(color[1], color[2], color[3], alpha)
	return texture
end

local function Icon(parent, texture, size, x, y)
	local icon = parent:CreateTexture(nil, "ARTWORK")
	icon:SetSize(size, size)
	icon:SetPoint("TOPLEFT", x, y)
	icon:SetTexture(texture)
	icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local border = parent:CreateTexture(nil, "OVERLAY")
	border:SetPoint("TOPLEFT", icon, -2, 2)
	border:SetPoint("BOTTOMRIGHT", icon, 2, -2)
	border:SetAtlas("UI-Frame-IconBorder")
	border:SetVertexColor(0.83, 0.65, 0.40)
end

local function Card(parent, x, y, width, height, title, description, icon, kind, onClick)
	local card = CreateFrame(onClick and "Button" or "Frame", nil, parent)
	card:SetPoint("TOPLEFT", x, y)
	card:SetSize(width, height)
	local edge = Fill(card, "BACKGROUND", 0.45, 0.36, 0.23, 0.65)
	local ground = card:CreateTexture(nil, "BORDER")
	ground:SetPoint("TOPLEFT", 1, -1)
	ground:SetPoint("BOTTOMRIGHT", -1, 1)
	ground:SetColorTexture(0.055, 0.068, 0.095, 0.94)
	local left = icon and 66 or 14
	local right = onClick and 41 or 14
	local top = icon and -14 or -10
	if icon then Icon(card, icon, 36, 15, top) end
	Label(card, "GameFontNormal", left, top, width - left - right, title, GOLD)
	card.detail = Label(card, "GameFontHighlight", left, top - 20, width - left - right, description, MUTED)
	if onClick then
		local template = kind == "radio" and "UIRadioButtonTemplate" or "UICheckButtonTemplate"
		local check = CreateFrame("CheckButton", nil, card, template)
		check:SetSize(kind == "radio" and 17 or 25, kind == "radio" and 17 or 25)
		check:SetPoint("TOPRIGHT", -12, top + 1)
		check:SetScript("OnClick", ns.Measured("Onboarding: answer", onClick))
		card:SetScript("OnClick", ns.Measured("Onboarding: answer", onClick))
		local hover = Fill(card, "HIGHLIGHT", 1, 0.82, 0.44, 0.07)
		card:SetHighlightTexture(hover)
		function card:SetSelected(selected)
			check:SetChecked(selected)
			if selected then
				edge:SetColorTexture(0.84, 0.63, 0.30, 0.95)
				ground:SetColorTexture(0.21, 0.16, 0.095, 0.97)
			else
				edge:SetColorTexture(0.45, 0.36, 0.23, 0.65)
				ground:SetColorTexture(0.055, 0.068, 0.095, 0.94)
			end
		end
	end
	return card
end

local frame, step, answers, preview

local function ShowPlan(message)
	preview = BuildPlan(answers)
	for index, row in ipairs(frame.rows) do
		local change = preview[index]
		if change then
			row.label:SetText(change.label)
			row.value:SetText(change.value and L.ONBOARDING_ON or L.ONBOARDING_OFF)
			if change.value then
				row.value:SetTextColor(0.68, 0.87, 0.59)
			else
				row.value:SetTextColor(unpack(MUTED))
			end
		end
		row:SetShown(change ~= nil)
	end
	frame.empty:SetShown(#preview == 0)
	frame.next:SetText(#preview == 0 and L.ONBOARDING_FINISH or L.ONBOARDING_APPLY)
	frame.notice:SetText(message or "")
end

local function ShowStep()
	local chapter = chapters[step]
	frame.heading:SetText(chapter[2])
	frame.description:SetText(chapter[3])
	frame.notice:SetText("")
	for index, page in ipairs(frame.pages) do
		frame.tabs[index]:SetTextColor(unpack(index == step and GOLD or MUTED))
		frame.progress[index]:SetAlpha(index <= step and 1 or 0.23)
		page:SetShown(index == step)
	end
	frame.back:SetShown(step > 1)
	frame.next:SetText(step == 1 and L.ONBOARDING_BEGIN or L.ONBOARDING_NEXT)
	if step == 3 then
		for index, question in ipairs(display) do
			local module = ns:GetModule(question.setting[1])
			local value = module and module.db and module.db[question.setting[2]]
			local current = type(value) == "boolean" and question[value and 2 or 3][1]
			frame.displayCards[index][1].detail:SetText(current and L.ONBOARDING_CURRENT:format(current) or "")
		end
	elseif step == #chapters then
		ShowPlan()
	end
end

local function Apply()
	if InCombatLockdown() then
		frame.notice:SetText(L.ONBOARDING_COMBAT)
		return
	end
	local plan = BuildPlan(answers)
	if not SamePlan(preview, plan) then
		ShowPlan(L.ONBOARDING_REFRESHED)
		return
	end

	local attempted = 0
	local ok, problem = pcall(function()
		for index, change in ipairs(plan) do
			attempted = index
			ns.SetOption(change.module, change.key, change.value)
		end
	end)
	if not ok then
		for index = attempted, 1, -1 do
			local change = plan[index]
			pcall(ns.SetOption, change.module, change.key, change.before)
		end
		ShowPlan(L.ONBOARDING_FAILED)
		geterrorhandler()(problem)
		return
	end

	frame:Hide()
	if #plan > 0 then ns.PrintAlways(L.ONBOARDING_DONE) end
end

local function Button(parent, width, text, onClick)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, 25)
	button:SetText(text)
	button:SetScript("OnClick", ns.Measured("Onboarding: " .. text, onClick))
	return button
end

local function CreatePages(panel)
	local pages = {}
	for index = 1, #chapters do
		local page = CreateFrame("Frame", nil, panel)
		page:SetPoint("TOPLEFT", MARGIN, -179)
		page:SetSize(BODY_WIDTH, 300)
		page:Hide()
		pages[index] = page
	end

	local welcome = pages[1]
	Card(welcome, 0, -3, BODY_WIDTH, 72, L.ONBOARDING_INTRO_MAP,
		hasRoutePlanner and L.ONBOARDING_INTRO_ROUTE_DESC or L.ONBOARDING_INTRO_MAP_DESC, TRAVEL)
	Card(welcome, 0, -85, BODY_WIDTH, 72, L.ONBOARDING_INTRO_DUNGEON, L.ONBOARDING_INTRO_DUNGEON_DESC, BOOK)
	Card(welcome, 0, -167, BODY_WIDTH, 72, L.ONBOARDING_INTRO_PORTRAIT, L.ONBOARDING_INTRO_PORTRAIT_DESC, QUEST)
	Label(welcome, "GameFontHighlightSmall", 0, -258, BODY_WIDTH, L.ONBOARDING_REOPEN, MUTED)

	local interestsPage = pages[2]
	local interestCards = {}
	for index, group in ipairs(interests) do
		local x = (index - 1) % 2 * (COLUMN + 12)
		local y = -3 - math.floor((index - 1) / 2) * 110
		interestCards[index] = Card(interestsPage, x, y, COLUMN, 98, group[1], group[2], group[3], "check", function()
			answers.interests[index] = not answers.interests[index]
			interestCards[index]:SetSelected(answers.interests[index])
		end)
	end
	Label(interestsPage, "GameFontHighlightSmall", 0, -227, BODY_WIDTH, L.ONBOARDING_PLAYSTYLE_HINT, MUTED)

	local displayPage = pages[3]
	local displayCards = {}
	for column, question in ipairs(display) do
		local x = (column - 1) * (COLUMN + 12)
		Label(displayPage, "GameFontNormal", x, -3, COLUMN, question.title, GOLD)
		local cards = {}
		displayCards[column] = cards
		for index, choice in ipairs(question) do
			cards[index] = Card(displayPage, x, -25 - (index - 1) * 75, COLUMN, 66, choice[1], choice[2], nil, "radio", function()
				answers.display[column] = index
				for position, card in ipairs(cards) do card:SetSelected(position == index) end
			end)
		end
	end

	local review = pages[4]
	panel.empty = Label(review, "GameFontHighlight", 10, -12, BODY_WIDTH - 20, L.ONBOARDING_EMPTY, MUTED)
	panel.rows = {}
	local maxRows = #display
	for _, group in ipairs(interests) do maxRows = maxRows + #group.settings end
	for index = 1, maxRows do
		local row = CreateFrame("Frame", nil, review)
		row:SetPoint("TOPLEFT", 0, -2 - (index - 1) * 21)
		row:SetSize(BODY_WIDTH, 21)
		Fill(row, "BACKGROUND", 0.04, 0.049, 0.066, index % 2 == 0 and 0.52 or 0.82)
		row.label = Label(row, "GameFontHighlight", 10, -3, BODY_WIDTH - 112)
		row.value = Label(row, "GameFontNormal", BODY_WIDTH - 96, -3, 84)
		row.value:SetJustifyH("RIGHT")
		panel.rows[index] = row
	end
	panel.pages = pages
	panel.interestCards = interestCards
	panel.displayCards = displayCards
end

local function Fit(panel)
	local scale = math.min(1, (UIParent:GetWidth() - 24) / WIDTH, (UIParent:GetHeight() - 24) / HEIGHT)
	if scale > 0 then panel:SetScale(scale) end
end

local function CreateWindow()
	local panel = ns.CreatePanel("ForeverPlusOnboarding", { close = true })
	panel:SetSize(WIDTH, HEIGHT)
	panel:SetPoint("CENTER")
	panel.Title:Hide()

	local banner = CreateFrame("Frame", nil, panel)
	banner:SetPoint("TOPLEFT", MARGIN, -14)
	banner:SetSize(BODY_WIDTH, 70)
	local wash = Fill(banner, "BACKGROUND", 1, 1, 1, 1)
	wash:SetGradient("HORIZONTAL", CreateColor(0.27, 0.19, 0.10, 0.94), CreateColor(0.11, 0.12, 0.17, 0))
	Rule(banner, -70, GOLD, 0.45)
	Icon(banner, BOOK, 44, 13, -13)
	Label(banner, "GameFontHighlightSmall", 73, -9, BODY_WIDTH - 98, L.ONBOARDING_TITLE, GOLD)
	panel.heading = Label(banner, "GameFontNormalHuge", 73, -28, BODY_WIDTH - 98, nil, GOLD)

	local navigation = CreateFrame("Frame", nil, panel)
	navigation:SetPoint("TOPLEFT", MARGIN, -96)
	navigation:SetSize(BODY_WIDTH, 32)
	panel.tabs, panel.progress = {}, {}
	for index, chapter in ipairs(chapters) do
		local segmentWidth = BODY_WIDTH / #chapters
		local segment = CreateFrame("Frame", nil, navigation)
		segment:SetPoint("TOPLEFT", (index - 1) * segmentWidth, 0)
		segment:SetSize(segmentWidth - 4, 26)
		panel.tabs[index] = Label(segment, "GameFontNormal", 4, -1, segmentWidth - 8, chapter[1])
		panel.tabs[index]:SetJustifyH("CENTER")
		panel.progress[index] = Rule(segment, -24, GOLD, 0.85)
	end

	panel.description = Label(panel, "GameFontHighlight", MARGIN, -138, BODY_WIDTH, nil, MUTED)
	CreatePages(panel)

	local footer = CreateFrame("Frame", nil, panel)
	footer:SetPoint("BOTTOMLEFT", MARGIN, 15)
	footer:SetSize(BODY_WIDTH, 46)
	Rule(footer, -10, GOLD, 0.30)
	panel.notice = Label(panel, "GameFontHighlightSmall", MARGIN, -479, BODY_WIDTH, nil, GOLD)
	local skip = Button(footer, 150, L.ONBOARDING_SKIP, function() panel:Hide() end)
	skip:SetPoint("BOTTOMLEFT")
	panel.next = Button(footer, 150, L.ONBOARDING_NEXT, function()
		if step == #chapters then
			Apply()
		else
			step = step + 1
			ShowStep()
		end
	end)
	panel.next:SetPoint("BOTTOMRIGHT")
	panel.back = Button(footer, 102, L.ONBOARDING_BACK, function()
		step = step - 1
		ShowStep()
	end)
	panel.back:SetPoint("RIGHT", panel.next, "LEFT", -8, 0)

	panel:SetScript("OnEvent", ns.Measured("Onboarding: resize", Fit))
	panel:HookScript("OnShow", ns.Measured("Onboarding: show", function(self)
		self:RegisterEvent("DISPLAY_SIZE_CHANGED")
		self:RegisterEvent("UI_SCALE_CHANGED")
	end))
	panel:HookScript("OnHide", ns.Measured("Onboarding: hide", function(self)
		self:UnregisterAllEvents()
		answers, preview = nil, nil
	end))
	return panel
end

function Onboarding:Open()
	if not ns.db then return end
	if frame and frame:IsShown() then return end
	if InCombatLockdown() then
		ns.PrintAlways(L.ONBOARDING_COMBAT)
		return
	end
	frame = frame or CreateWindow()
	step, answers = 1, { interests = {}, display = {} }
	for _, card in ipairs(frame.interestCards) do card:SetSelected(false) end
	for column, cards in ipairs(frame.displayCards) do
		answers.display[column] = 1
		for index, card in ipairs(cards) do card:SetSelected(index == 1) end
	end
	ShowStep()
	Fit(frame)
	frame:Show()
	ns.db.onboardingPending = nil
end

function Onboarding:OnLogin()
	if not ns.db.onboardingPending then return end
	self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
		self:UnregisterEvent("PLAYER_ENTERING_WORLD")
		ns.RunOutOfCombat(function()
			if ns.db.onboardingPending then self:Open() end
		end)
	end)
end
