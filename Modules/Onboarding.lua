local _, ns = ...
local L = ns.L
local Onboarding = ns:NewModule("Onboarding")

local BOOK = [[Interface\Icons\INV_Misc_Book_09]]
local BRANN = [[Interface\AddOns\ForeverPlus\Media\ModeBrann.tga]]
local SHADOW = [[Interface\FrameGeneral\UI-Background-Rock]]
local HIGHLIGHT = [[Interface\QuestFrame\UI-QuestTitleHighlight]]
local WIDTH, HEIGHT = 822, 520
local LEFT, TOP, FORM_WIDTH, GUIDE_WIDTH, CONTENT_HEIGHT = 24, -84, 442, 318, 364
local DISABLED = { 0.67, 0.66, 0.64 }
local GOLD, PAPER_INK, PAPER_MUTED = { 1, 0.82, 0.42 }, { 0.20, 0.11, 0.06 }, { 0.34, 0.22, 0.13 }

local hasRoutePlanner = ns:GetModule("RoutePlanner") ~= nil
local hasInstanceCheck = ns:GetModule("EquipGuard") ~= nil

local goals = {
	{
		title = L.ONBOARDING_QUESTS, icon = [[Interface\Icons\INV_Misc_Note_01]],
		guide = { L.ONBOARDING_QUEST_GUIDE_TITLE, L.ONBOARDING_QUEST_GUIDE, L.ONBOARDING_QUEST_ACTION },
		recommendations = {
			{ title = L.ONBOARDING_QUEST_PACKAGE, settings = {
				{ "Quests", "regionOnly", L.QUESTS_REGION_ONLY, true },
				{ "Quests", "trackerPreview", L.QUESTS_TRACKER_PREVIEW, true },
				{ "Quests", "nameplateIcons", L.QUESTS_NAMEPLATE_ICONS, true },
			} },
		},
	},
	{
		title = L.ONBOARDING_TRAVEL, icon = 237386,
		guide = { L.ONBOARDING_TRAVEL_GUIDE_TITLE,
			hasRoutePlanner and L.ONBOARDING_TRAVEL_GUIDE or L.ONBOARDING_TRAVEL_GUIDE_MAP,
			hasRoutePlanner and L.ONBOARDING_TRAVEL_ACTION or L.ONBOARDING_TRAVEL_ACTION_MAP },
		recommendations = {
			{ title = L.ONBOARDING_TRAVEL_PACKAGE, settings = {
				{ "WorldMap", "discoveries", L.ONBOARDING_DISCOVERY_MARKERS, true },
				{ "WorldMap", "discoveryWaypoint", L.WORLDMAP_DISCOVERY_WAYPOINT, true },
			} },
			{ title = L.ROUTE_ENABLE, settings = {
				{ "RoutePlanner", "enabled", L.ONBOARDING_ROUTE_ACTIVE, true },
				{ "RoutePlanner", "mapPanel", L.ROUTE_MAP_PANEL, true },
			} },
		},
	},
	{
		title = L.ONBOARDING_DUNGEONS, icon = [[Interface\Icons\INV_Misc_Book_09]],
		guide = { L.ONBOARDING_DUNGEON_GUIDE_TITLE, L.ONBOARDING_DUNGEON_GUIDE,
			hasInstanceCheck and L.ONBOARDING_DUNGEON_ACTION or L.ONBOARDING_DUNGEON_ACTION_JOURNAL },
		recommendations = {
			{ title = L.ONBOARDING_DUNGEON_PACKAGE, settings = {
				{ "DungeonJournal", "enabled", L.JOURNAL_TITLE, true },
				{ "DungeonJournal", "dungeonMapKey", L.JOURNAL_DUNGEON_MAP_KEY, true },
				{ "GroupFinder", "journalTab", L.GROUPFINDER_JOURNAL_TAB, true },
			} },
			{ title = L.EQUIPGUARD_TITLE, settings = {
				{ "EquipGuard", "enabled", L.EQUIPGUARD_ENABLE, true },
				{ "EquipGuard", "checkInstancePrep", L.EQUIPGUARD_INSTANCE, true },
			} },
		},
	},
	{
		title = L.ONBOARDING_PROFESSIONS, icon = [[Interface\Icons\INV_Misc_Gear_01]],
		guide = { L.ONBOARDING_PROFESSION_GUIDE_TITLE, L.ONBOARDING_PROFESSION_GUIDE, L.ONBOARDING_PROFESSION_ACTION },
		recommendations = {
			{ title = L.ONBOARDING_RECIPE_PACKAGE, settings = {
				{ "RecipeRadar", "enabled", L.RADAR_ENABLE, true },
				{ "RecipeRadar", "worldMap", L.ONBOARDING_RADAR_MAP, true },
				{ "RecipeRadar", "showLowSkill", L.RADAR_LOW_SKILL, false },
			} },
			{ title = L.WORKSHOP_TITLE, settings = {
				{ "Workshop", "enabled", L.WORKSHOP_TITLE, true },
			} },
		},
	},
	{
		title = L.ONBOARDING_GEAR, icon = [[Interface\Icons\INV_Misc_Bag_08]],
		guide = { L.ONBOARDING_GEAR_GUIDE_TITLE, L.ONBOARDING_GEAR_GUIDE, L.ONBOARDING_GEAR_ACTION },
		merchantInfo = true,
		recommendations = {
			{ title = L.ONBOARDING_GEAR_PACKAGE, settings = {
				{ "LootSources", "tooltip", L.LOOTSRC_TOOLTIP, true },
				{ "Tooltip", "vendorSource", L.TOOLTIP_VENDOR_SOURCE, true },
				{ "Tooltip", "questRewardSource", L.TOOLTIP_QUEST_REWARD_SOURCE, true },
			} },
			{ title = L.UPGRADES_TITLE, settings = {
				{ "Upgrades", "enabled", L.UPGRADES_ENABLE, true },
			} },
		},
	},
	{
		title = L.ONBOARDING_COMBAT_GOAL, icon = [[Interface\Icons\INV_Sword_04]],
		guide = { L.ONBOARDING_COMBAT_GUIDE_TITLE, L.ONBOARDING_COMBAT_GUIDE, L.ONBOARDING_COMBAT_ACTION },
		recommendations = {
			{ title = L.BUFFS_TITLE, settings = {
				{ "Buffs", "enabled", L.BUFFS_ENABLE, true },
			} },
			{ title = L.TALENTS_PLANNER, settings = {
				{ "Talents", "enabled", L.TALENTS_ENABLE, true },
				{ "Talents", "planner", L.TALENTS_PLANNER, true },
			} },
		},
	},
}

-- The native option can also write a Spoken profile when a cinematic style is configured.
-- Apply the wizard's draft only where the normal option callback can be rolled back safely.
local function SpokenManagesDialogue()
	local spoken = rawget(_G, "Spoken")
	if type(spoken) ~= "table" or type(spoken.GetPlayerStyle) ~= "function"
		or type(spoken.IsPlaying) ~= "function" or type(spoken.GetNowPlaying) ~= "function" then
		return false
	end
	local dialog = ns:GetModule("Dialog")
	return dialog.db.cinematic or dialog.db.profile or (dialog.cdb and dialog.cdb.spokenStyleBeforeCinematic) ~= nil
end

local preferences = {
	{
		title = L.ONBOARDING_TOOLTIPS, description = L.ONBOARDING_TOOLTIPS_DESC,
		settings = { { "Tooltip", "shiftInfo", L.TOOLTIP_SHIFT_INFO } },
	},
	{
		title = L.ONBOARDING_DIALOGS, description = L.ONBOARDING_DIALOGS_DESC,
		managed = SpokenManagesDialogue,
		settings = { { "Dialog", "enabled", L.ONBOARDING_DIALOGS } },
	},
}

local welcome = { L.ONBOARDING_GUIDE_TITLE, L.ONBOARDING_GUIDE_TEXT, L.ONBOARDING_GUIDE_ACTION }

local function ReadOption(option)
	local module = ns:GetModule(option[1])
	return module and module.db and module.db[option[2]]
end

local function Suggest(plan, definition, choice)
	local changes = {}
	for _, option in ipairs(definition.settings) do
		local before = ReadOption(option)
		if type(before) ~= "boolean" then return end
		local value = choice
		if value == nil then value = option[4] end
		if before ~= value then
			changes[#changes + 1] = { option = option, before = before, value = value }
		end
	end
	if #changes > 0 then
		plan[#plan + 1] = { definition = definition, changes = changes }
	end
end

local function BuildPlan(focus, answers)
	local plan = {}
	if focus then
		for _, definition in ipairs(focus.recommendations) do Suggest(plan, definition) end
	end
	for _, preference in ipairs(preferences) do
		local choice = answers[preference]
		if choice ~= nil and not (preference.managed and preference.managed()) then Suggest(plan, preference, choice) end
	end
	return plan
end

local function SamePlan(first, second)
	if #first ~= #second then return false end
	for index, group in ipairs(first) do
		local other = second[index]
		if group.definition ~= other.definition or #group.changes ~= #other.changes then return false end
		for position, change in ipairs(group.changes) do
			local match = other.changes[position]
			if change.option ~= match.option or change.value ~= match.value then return false end
		end
	end
	return true
end

local function Label(parent, font, x, y, width, height, message, color, parchment)
	local label = parent:CreateFontString(nil, "ARTWORK", font)
	if parchment then
		local plain = ns.PlainFont(font)
		if plain and plain ~= _G[font] then
			label:SetFontObject(plain)
		else
			local face, size, flags = label:GetFont()
			if face and flags and flags:find("OUTLINE", 1, true) then label:SetFont(face, size, "") end
		end
		label:SetShadowColor(0, 0, 0, 0)
	end
	label:SetPoint("TOPLEFT", x, y)
	label:SetSize(width, height)
	label:SetJustifyH("LEFT")
	label:SetJustifyV("TOP")
	if color then label:SetTextColor(unpack(color)) end
	label:SetText(message or "")
	return label
end

local function Region(parent, layer, x, y, width, height)
	local texture = parent:CreateTexture(nil, layer)
	texture:SetPoint("TOPLEFT", x, y)
	texture:SetSize(width, height)
	return texture
end

local function Rule(parent, x, y, width, red, green, blue, alpha)
	Region(parent, "BORDER", x, y, width, 1):SetColorTexture(red, green, blue, alpha)
end

local function Pane(parent, x, y, width, height)
	local pane = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")
	pane:SetPoint("TOPLEFT", x, y)
	pane:SetSize(width, height)
	return pane
end

local function Icon(parent, texture, size, x, y)
	local icon = Region(parent, "ARTWORK", x, y, size, size)
	icon:SetTexture(texture)
	icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local border = Region(parent, "OVERLAY", x - 2, y + 2, size + 4, size + 4)
	border:SetAtlas("UI-Frame-IconBorder")
end

local function Button(parent, width, text, handler)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, 24)
	button:SetText(text)
	button:SetScript("OnClick", ns.Measured("Onboarding: " .. text, handler))
	return button
end

local function Choice(parent, x, y, width, height, title, description, icon, handler)
	local button = CreateFrame("Button", nil, parent)
	button:SetPoint("TOPLEFT", x, y)
	button:SetSize(width, height)
	local tint = Region(button, "BACKGROUND", 0, 0, width, height)
	tint:SetColorTexture(0.58, 0.35, 0.12, 0.32)
	local edge = Region(button, "ARTWORK", 0, 0, 2, height)
	edge:SetColorTexture(0.95, 0.72, 0.29, 0.92)
	button:SetHighlightTexture(HIGHLIGHT, "ADD")

	local check = CreateFrame("CheckButton", nil, button, "UICheckButtonTemplate")
	check:SetSize(23, 23)
	check:SetPoint("RIGHT", -7, 0)
	check:EnableMouse(false)
	if icon then Icon(button, icon, 25, 10, -(height - 25) / 2) end
	local textX = icon and 46 or 11
	local titleTop = description and -7 or -10
	button.label = Label(button, "GameFontNormal", textX, titleTop, width - textX - 37, icon and height - 16 or 20, title)
	if icon then button.label:SetJustifyV("MIDDLE") end
	if description then
		button.detail = Label(button, "GameFontHighlightSmall", textX, -25, width - textX - 38, height - 27, description)
	end
	button:SetScript("OnClick", ns.Measured("Onboarding: choose option", handler))
	function button:Paint(selected)
		check:SetChecked(selected)
		tint:SetShown(selected)
		edge:SetShown(selected)
	end
	return button
end

local frame, focus, answers, excluded, preview

local function UpdateGuide()
	local guide = focus and focus.guide or welcome
	frame.guide.title:SetText(guide[1])
	frame.guide.body:SetText(guide[2])
	frame.guide.tip:SetText(guide[3])
	local items = focus and focus.merchantInfo and ns:GetModule("Items")
	local db = items and items.db
	if db then
		local sell = db.autoSell and L.ONBOARDING_ON or L.ONBOARDING_OFF
		local repair = db.autoRepair and L.ONBOARDING_ON or L.ONBOARDING_OFF
		local status = L.ONBOARDING_MERCHANT:format(sell, repair)
		if db.autoSell and db.markUnusableBound then status = status .. "\n" .. L.ONBOARDING_MERCHANT_BOUND end
		frame.guide.merchant:SetText(status)
	end
	frame.guide.merchant:SetShown(db ~= nil)
end

local function ShowForm()
	frame.form:Show()
	frame.review:Hide()
	frame.heading:SetText(L.ONBOARDING_PLAYSTYLE_TITLE)
	frame.caption:SetText(L.ONBOARDING_PLAYSTYLE_DESC)
	frame.notice:SetText("")
	frame.back:Hide()
	frame.next:SetText(L.ONBOARDING_REVIEW)
	for index, button in ipairs(frame.goals) do button:Paint(focus == goals[index]) end
	for index, button in ipairs(frame.preferences) do
		local preference = preferences[index]
		local managed = preference.managed and preference.managed()
		local value = answers[preference]
		if managed or value == nil then value = ReadOption(preference.settings[1]) end
		button:SetEnabled(not managed)
		button.label:SetTextColor(unpack(managed and DISABLED or GOLD))
		button.detail:SetText(managed and L.ONBOARDING_SPOKEN or preference.description)
		button:Paint(value == true)
	end
	UpdateGuide()
end

local function ReviewSelection()
	local selected = 0
	for index, group in ipairs(preview) do
		local take = not excluded[group.definition]
		frame.rows[index]:Paint(take)
		if take then selected = selected + 1 end
	end
	frame.next:SetText(selected > 0 and L.ONBOARDING_APPLY or L.ONBOARDING_FINISH)
end

local function ShowReview(message, plan)
	preview = plan or BuildPlan(focus, answers)
	frame.form:Hide()
	frame.review:Show()
	frame.heading:SetText(L.ONBOARDING_REVIEW_TITLE)
	frame.caption:SetText(#preview > 0 and L.ONBOARDING_REVIEW_DESC or L.ONBOARDING_REVIEW_EMPTY_DESC)
	frame.back:Show()
	frame.notice:SetText(message or "")
	frame.empty:SetShown(#preview == 0)
	for index, row in ipairs(frame.rows) do
		local group = preview[index]
		row:SetShown(group ~= nil)
		if group then
			local summary = {}
			for _, change in ipairs(group.changes) do
				local state = change.value and L.ONBOARDING_ON or L.ONBOARDING_OFF
				summary[#summary + 1] = #group.definition.settings == 1 and state
					or L.ONBOARDING_DELTA:format(change.option[3], state)
			end
			row.label:SetText(group.definition.title)
			row.detail:SetText(table.concat(summary, "\n"))
		end
	end
	ReviewSelection()
	UpdateGuide()
end

local function Apply()
	local plan = BuildPlan(focus, answers)
	if not SamePlan(preview, plan) then
		ShowReview(L.ONBOARDING_REFRESHED, plan)
		return
	end

	local changes = {}
	for _, group in ipairs(plan) do
		if not excluded[group.definition] then
			for _, change in ipairs(group.changes) do changes[#changes + 1] = change end
		end
	end
	if #changes > 0 and InCombatLockdown() then
		frame.notice:SetText(L.ONBOARDING_COMBAT)
		return
	end

	local attempted = 0
	local ok, problem = pcall(function()
		for index, change in ipairs(changes) do
			attempted = index
			ns.SetOption(change.option[1], change.option[2], change.value)
		end
	end)
	if not ok then
		for index = attempted, 1, -1 do
			local change = changes[index]
			pcall(ns.SetOption, change.option[1], change.option[2], change.before)
		end
		ShowReview(L.ONBOARDING_FAILED)
		geterrorhandler()(problem)
		return
	end

	frame:Hide()
	if #changes > 0 then ns.PrintAlways(L.ONBOARDING_DONE) end
end

local function CreateGuide(panel)
	local guide = Pane(panel, LEFT + FORM_WIDTH + 14, TOP, GUIDE_WIDTH, CONTENT_HEIGHT)
	local paper = Region(guide, "BACKGROUND", 5, -5, GUIDE_WIDTH - 10, CONTENT_HEIGHT - 10)
	paper:SetColorTexture(0.94, 0.78, 0.55, 1)
	if C_Texture.GetAtlasInfo("QuestBG-Parchment") then paper:SetAtlas("QuestBG-Parchment") end
	local cloth = Region(guide, "BORDER", 5, -5, GUIDE_WIDTH - 10, 125)
	cloth:SetTexture(SHADOW)
	cloth:SetVertexColor(0.42, 0.34, 0.27)
	local glow = Region(guide, "ARTWORK", 5, -5, GUIDE_WIDTH - 10, 125)
	glow:SetColorTexture(1, 1, 1, 1)
	glow:SetGradient("HORIZONTAL", CreateColor(0.25, 0.16, 0.085, 0.65), CreateColor(0.77, 0.53, 0.22, 0.08))
	local portrait = Region(guide, "OVERLAY", 96, -5, 126, 125)
	portrait:SetTexture(BRANN)
	portrait:SetTexCoord(0, 1, 0, 0.98)
	Rule(guide, 5, -130, GUIDE_WIDTH - 10, 0.37, 0.23, 0.12, 0.78)
	local textWidth = GUIDE_WIDTH - 42
	guide.title = Label(guide, "QuestTitleFont", 21, -144, textWidth, 30, nil, PAPER_INK, true)
	guide.body = Label(guide, "QuestFont", 21, -182, textWidth, 64, nil, PAPER_INK, true)
	Rule(guide, 21, -248, textWidth, 0.51, 0.34, 0.20, 0.45)
	Label(guide, "GameFontNormal", 21, -258, textWidth, 17, L.ONBOARDING_FIRST_STEP, PAPER_INK, true)
	guide.tip = Label(guide, "QuestFont", 21, -276, textWidth, 41, nil, PAPER_INK, true)
	guide.merchant = Label(guide, "GameFontHighlightSmall", 21, -318, textWidth, 39, nil, PAPER_MUTED, true)
	panel.guide = guide
end

local function CreateForm(panel)
	local form = Pane(panel, LEFT, TOP, FORM_WIDTH, CONTENT_HEIGHT)
	panel.form, panel.goals, panel.preferences = form, {}, {}
	Label(form, "GameFontNormalLarge", 15, -16, FORM_WIDTH - 30, 24, L.ONBOARDING_GOAL, GOLD)
	for index, goal in ipairs(goals) do
		local width = (FORM_WIDTH - 28) / 2
		local x = 10 + (index - 1) % 2 * (width + 8)
		local y = -47 - math.floor((index - 1) / 2) * 50
		panel.goals[index] = Choice(form, x, y, width, 44, goal.title, nil, goal.icon, function()
			if focus == goal then focus = nil else focus = goal end
			ShowForm()
		end)
	end

	Rule(form, 15, -205, FORM_WIDTH - 30, 0.82, 0.58, 0.29, 0.35)
	Label(form, "GameFontNormalLarge", 15, -221, FORM_WIDTH - 30, 25, L.ONBOARDING_PREFERENCES, GOLD)
	for index, preference in ipairs(preferences) do
		panel.preferences[index] = Choice(form, 10, -252 - (index - 1) * 51, FORM_WIDTH - 20, 47,
			preference.title, preference.description, nil, function()
				local original, value = ReadOption(preference.settings[1]), answers[preference]
				if type(original) ~= "boolean" or (preference.managed and preference.managed()) then return end
				if value == nil then value = original end
				if value == original then answers[preference] = not original else answers[preference] = nil end
				excluded[preference] = nil
				ShowForm()
			end)
	end
end

local function CreateReview(panel)
	local review = Pane(panel, LEFT, TOP, FORM_WIDTH, CONTENT_HEIGHT)
	panel.review, panel.rows = review, {}
	panel.empty = Label(review, "GameFontHighlight", 17, -18, FORM_WIDTH - 34, 60, L.ONBOARDING_EMPTY)
	local maxRecommendations = 0
	for _, goal in ipairs(goals) do maxRecommendations = math.max(maxRecommendations, #goal.recommendations) end
	for index = 1, #preferences + maxRecommendations do
		panel.rows[index] = Choice(review, 10, -12 - (index - 1) * 84, FORM_WIDTH - 20, 76, "", "", nil, function()
			local definition = preview[index].definition
			excluded[definition] = not excluded[definition]
			ReviewSelection()
		end)
		panel.rows[index].detail:SetFontObject("GameFontHighlight")
	end
end

local function Fit(panel)
	local scale = math.min(1, (UIParent:GetWidth() - 26) / WIDTH, (UIParent:GetHeight() - 26) / HEIGHT)
	if scale > 0 then panel:SetScale(scale) end
end

local function CreateWindow()
	local panel = CreateFrame("Frame", "ForeverPlusOnboarding", UIParent, "PortraitFrameTemplate")
	panel:Hide()
	panel:SetSize(WIDTH, HEIGHT)
	panel:SetPoint("CENTER")
	panel:SetFrameStrata("DIALOG")
	panel:SetToplevel(true)
	panel:SetClampedToScreen(true)
	panel:EnableMouse(true)
	panel:SetPortraitToAsset(BOOK)
	panel:SetTitle(L.ONBOARDING_TITLE)
	panel.CloseButton:SetScript("OnClick", ns.Measured("Onboarding: close", function() panel:Hide() end))
	tinsert(UISpecialFrames, panel:GetName())
	ns.FadeIn(panel)

	panel.heading = Label(panel, "GameFontNormalHuge", 64, -29, WIDTH - 94, 30, nil, GOLD)
	panel.caption = Label(panel, "GameFontHighlight", 65, -60, WIDTH - 90, 20)
	CreateForm(panel)
	CreateReview(panel)
	CreateGuide(panel)

	panel.notice = Label(panel, "GameFontNormalSmall", LEFT, -455, WIDTH - 48, 20)
	Rule(panel, LEFT, -476, WIDTH - 48, 0.82, 0.58, 0.29, 0.35)
	panel.next = Button(panel, 194, L.ONBOARDING_REVIEW, function()
		if preview then Apply() else ShowReview() end
	end)
	panel.next:SetPoint("BOTTOMRIGHT", -25, 10)
	panel.back = Button(panel, 100, L.ONBOARDING_BACK, function()
		preview = nil
		ShowForm()
	end)
	panel.back:SetPoint("RIGHT", panel.next, "LEFT", -8, 0)

	panel:SetScript("OnEvent", ns.Measured("Onboarding: resize", Fit))
	panel:HookScript("OnShow", ns.Measured("Onboarding: show", function(self)
		Fit(self)
		self:RegisterEvent("DISPLAY_SIZE_CHANGED")
		self:RegisterEvent("UI_SCALE_CHANGED")
	end))
	panel:HookScript("OnHide", ns.Measured("Onboarding: hide", function(self)
		self:UnregisterAllEvents()
		-- UIParent can hide during a movie without closing this window.
		if not self:IsShown() then focus, answers, excluded, preview = nil, nil, nil, nil end
	end))
	return panel
end

function Onboarding:Open()
	if not ns.db or (frame and frame:IsShown()) then return end
	if InCombatLockdown() then
		ns.PrintAlways(L.ONBOARDING_COMBAT)
		return
	end
	frame = frame or CreateWindow()
	focus, answers, excluded, preview = nil, {}, {}, nil
	ShowForm()
	frame:Show()
	ns.db.onboardingPending = nil
end

function Onboarding:OnLogin()
	if not ns.db.onboardingPending then return end
	self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
		self:UnregisterEvent("PLAYER_ENTERING_WORLD")
		ns.After("Onboarding: first offer", 0, function()
			ns.RunOutOfCombat(function()
				if ns.db.onboardingPending then self:Open() end
			end)
		end)
	end)
end
