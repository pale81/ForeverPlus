-- Quests: Tabs on the tracker header: world quests | instance quests
local _, ns = ...
local L = ns.L
local Quests = ns:GetModule("Quests")
local P = ns.QuestsPrivate
local EffectiveTab, OnUnitTooltip, OnWatchListChanged = P.EffectiveTab, P.OnUnitTooltip, P.OnWatchListChanged
local OnZoneChanged, Play, QueueScan, SORT_MODES = P.OnZoneChanged, P.Play, P.QueueScan, P.SORT_MODES
local SORT_TABS, TabCounts, UpdateNameplate, addonName = P.SORT_TABS, P.TabCounts, P.UpdateNameplate, P.addonName
local markers = P.markers

---------------------------------------------------------------------------
-- Tabs on the tracker header: world quests | instance quests
---------------------------------------------------------------------------
local tabs, readyButton

local function UpdateReadyButton()
	if not readyButton then
		return
	end
	readyButton:SetShown(Quests.db.readyButton)
	local on = Quests.db.readyOnly
	readyButton.Icon:SetDesaturated(not on)
	readyButton.Icon:SetVertexColor((on and NORMAL_FONT_COLOR or GRAY_FONT_COLOR):GetRGB())
end

function P.UpdateTabs(world, instance, selected)
	if not tabs then
		return
	end
	local shown = Quests.db.instanceTab
	if shown ~= tabs.shown then
		tabs.shown = shown
		tabs.world:SetShown(shown)
		tabs.instance:SetShown(shown)
	end
	if not shown then
		return
	end
	if not world then
		world, instance = TabCounts()
	end
	selected = selected or EffectiveTab(world, instance)
	for _, key in ipairs(SORT_TABS) do
		local tab = tabs[key]
		local count = key == "world" and world or instance
		if tab.count ~= count then
			tab.count = count
			tab:SetText(("%s (%d)"):format(key == "world" and L.QUESTS_TAB_WORLD or L.QUESTS_TAB_INSTANCE, count))
			tab:SetWidth(tab:GetTextWidth() + 10)
		end
		if selected ~= tabs.selected then
			local color = key == selected and NORMAL_FONT_COLOR or GRAY_FONT_COLOR
			tab:GetFontString():SetTextColor(color:GetRGB())
			tab.Underline:SetShown(key == selected)
		end
	end
	tabs.selected = selected
end

local function CreateTab(header, key)
	local tab = CreateFrame("Button", nil, header)
	tab:SetHeight(16)
	tab:SetNormalFontObject("GameFontNormalSmall")
	tab:SetText(key)
	tab:SetHighlightAtlas("ui-questtrackerbutton-yellow-highlight", "ADD")
	tab.Underline = tab:CreateTexture(nil, "ARTWORK")
	tab.Underline:SetColorTexture(NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, 0.8)
	tab.Underline:SetHeight(1)
	tab.Underline:SetPoint("BOTTOMLEFT", 3, 0)
	tab.Underline:SetPoint("BOTTOMRIGHT", -3, 0)
	tab:SetScript("OnClick", ns.Measured("Quests: tracker tab", function()
		local world, instance = TabCounts()
		if (key == "instance" and instance or world) == 0 then
			ns.Print(key == "instance" and L.QUESTS_TAB_EMPTY_INSTANCE or L.QUESTS_TAB_EMPTY_WORLD)
			return
		end
		Quests.cdb.trackerTab = key
		if InCombatLockdown() then
			P.UpdateTabs(world, instance)
		end
		P.SortTracker(true)
	end))
	return tab
end

local function ShowSortMenu(owner)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(L.QUESTS_SORT)
		for _, mode in ipairs(SORT_MODES) do
			ns.CreateMenuRadio(root, L["QUESTS_SORT_" .. mode], function()
				return Quests.db.trackerSort == mode
			end, function()
				ns.SetOption("Quests", "trackerSort", mode)
			end)
		end
	end)
end

local function CreateSortButton()
	-- The header of the whole tracker ("All objectives") has more room than the one of the quest list.
	local header = ObjectiveTrackerFrame and ObjectiveTrackerFrame.Header
	local minimize = header and header.MinimizeButton
	if not minimize then
		header = QuestObjectiveTracker and QuestObjectiveTracker.Header
		minimize = header and header.MinimizeButton
	end
	if not minimize then
		return
	end
	local button = CreateFrame("Button", nil, header)
	button:SetSize(16, 16)
	button:SetPoint("RIGHT", minimize, "LEFT", -2, 0)
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	if not icon:SetAtlas("ui-questtrackerbutton-filter") then
		icon:SetTexture([[Interface\ChatFrame\ChatFrameExpandArrow]])
	end
	button:SetHighlightAtlas("ui-questtrackerbutton-yellow-highlight", "ADD")
	button:SetScript("OnClick", ns.Measured("Quests: sort menu", ShowSortMenu))
	button:SetScript("OnEnter", ns.Measured("Quests: sort tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip_SetTitle(GameTooltip, L.QUESTS_SORT)
		GameTooltip_AddNormalLine(GameTooltip, L["QUESTS_SORT_" .. Quests.db.trackerSort])
		GameTooltip:Show()
	end))
	button:SetScript("OnLeave", GameTooltip_Hide)

	-- Only quests that are ready to be turned in; the same setting as in the options.
	readyButton = CreateFrame("Button", nil, header)
	readyButton:SetSize(16, 16)
	readyButton:SetPoint("RIGHT", button, "LEFT", -2, 0)
	readyButton.Icon = readyButton:CreateTexture(nil, "ARTWORK")
	readyButton.Icon:SetAllPoints()
	readyButton.Icon:SetAtlas("common-icon-checkmark")
	readyButton:SetHighlightAtlas("ui-questtrackerbutton-yellow-highlight", "ADD")
	readyButton:SetScript("OnClick", ns.Measured("Quests: ready toggle", function()
		ns.SetOption("Quests", "readyOnly", not Quests.db.readyOnly)
	end))
	readyButton:SetScript("OnEnter", ns.Measured("Quests: ready tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip_SetTitle(GameTooltip, L.QUESTS_READY_ONLY)
		GameTooltip_AddNormalLine(GameTooltip, Quests.db.readyOnly and L.QUESTS_READY_ON or L.QUESTS_READY_OFF)
		GameTooltip:Show()
	end))
	readyButton:SetScript("OnLeave", GameTooltip_Hide)

	tabs = { world = CreateTab(header, "world"), instance = CreateTab(header, "instance") }
	tabs.instance:SetPoint("RIGHT", readyButton, "LEFT", -4, 0)
	tabs.world:SetPoint("RIGHT", tabs.instance, "LEFT", -2, 0)
	UpdateReadyButton()
	P.UpdateTabs()
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Forever quests: quests added by Forever carry IDs far above the classic
-- ones (classic data ends at 9665, Forever's new quests start at 76156).
-- They get a blue accent bar on the left, a star in front of the title or
-- their own title colour, in the quest log and in the tracker. Blizzard
-- rebuilds both lists itself; text changes show with their next update (no
-- forced refresh, which would run Blizzard's list code from addon code).
---------------------------------------------------------------------------
local FOREVER_FIRST_QUEST = 10000
local FOREVER_COLOR = CreateColor(0.35, 0.8, 1)
local FOREVER_ICON = "|A:auctionhouse-icon-favorite:12:12|a "
local FOREVER_CODE = "|cff59ccff"
local FOREVER_BAR_WIDTH = 3
local accentBars = setmetatable({}, { __mode = "k" })

local function IsForeverQuest(questID)
	return type(questID) == "number" and questID >= FOREVER_FIRST_QUEST
end

local function MarkMode()
	return Quests.db.foreverMark and Quests.db.foreverMarkStyle or nil
end

-- Own texture left of the quest title, keeping the difficulty colour intact.
local function UpdateAccentBar(owner, anchor, offsetX, show)
	local bar = accentBars[owner]
	if not show then
		if bar then
			bar:Hide()
		end
		return
	end
	if not (owner and owner.CreateTexture and anchor) then
		return
	end
	if not bar then
		bar = owner:CreateTexture(nil, "ARTWORK")
		bar:SetColorTexture(FOREVER_COLOR.r, FOREVER_COLOR.g, FOREVER_COLOR.b, 0.95)
		bar:SetWidth(FOREVER_BAR_WIDTH)
		accentBars[owner] = bar
	end
	bar:ClearAllPoints()
	bar:SetPoint("TOPRIGHT", anchor, "TOPLEFT", offsetX, 1)
	bar:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMLEFT", offsetX, -1)
	bar:Show()
end

local function HideAllAccentBars()
	for _, bar in pairs(accentBars) do
		bar:Hide()
	end
end

local function MarkText(fontString)
	local text = fontString:GetText()
	if type(text) == "string" and not ns.Secret(text) and not text:find(FOREVER_ICON, 1, true) then
		fontString:SetText(FOREVER_ICON .. text)
	end
end

-- The name in the Forever blue as a colour code in the text: Blizzard's own
-- colouring (difficulty, highlight) cannot override it.
local function ColorText(fontString)
	local text = fontString:GetText()
	if type(text) == "string" and not ns.Secret(text) and text ~= "" and text:sub(1, #FOREVER_CODE) ~= FOREVER_CODE then
		fontString:SetText(FOREVER_CODE .. text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. "|r")
	end
end

local function RecolorBlock(block)
	if MarkMode() == "COLOR" and IsForeverQuest(block.poiQuestID or block.id) and block.HeaderText then
		block.HeaderText:SetTextColor(FOREVER_COLOR:GetRGB())
		ColorText(block.HeaderText)
	end
end

local hookedBlocks = {}

local function MarkTracker()
	local mode = MarkMode()
	if not (QuestObjectiveTracker and QuestObjectiveTracker.EnumerateActiveBlocks) then
		return
	end
	QuestObjectiveTracker:EnumerateActiveBlocks(function(block)
		local isForever = block.HeaderText and IsForeverQuest(block.poiQuestID or block.id)
		UpdateAccentBar(block, block.HeaderText, -4, mode == "BAR" and isForever)
		if isForever then
			if mode == "ICON" then
				MarkText(block.HeaderText)
			elseif mode == "COLOR" then
				if not hookedBlocks[block] and block.UpdateHighlight then
					hookedBlocks[block] = true
					hooksecurefunc(block, "UpdateHighlight", ns.Measured("Quests: block highlight", RecolorBlock))
				end
				RecolorBlock(block)
			end
		end
	end)
end

-- A faint WoW crest in the top right corner of the description of a Forever quest (quest log on the
-- map): a frame of its own just under the scroll area, so the text stays on top of it.
local watermark
local logoAtlas, logoSearched

-- The Forever logo as an atlas of the game, if the client has one (found by name once); else the crest.
local function FindLogoAtlas()
	if logoSearched then
		return logoAtlas
	end
	logoSearched = true
	local names = C_Texture and C_Texture.GetAtlasElements and C_Texture.GetAtlasElements()
	local best
	for _, name in ipairs(names or {}) do
		local lower = type(name) == "string" and name:lower()
		if lower and lower:find("forever", 1, true) and not lower:find("preset", 1, true) then
			-- A logo rather than an icon: "logo" in the name, else the longest atlas (largest art is not known; the first is taken).
			if lower:find("logo", 1, true) and (not best or #name < #best) then
				best = name
			end
		end
	end
	logoAtlas = best
	return logoAtlas
end

-- /fp logo: which atlases with "forever" in the name this client has.
function Quests.PrintLogoAtlases()
	local names = C_Texture and C_Texture.GetAtlasElements and C_Texture.GetAtlasElements() or {}
	local found = {}
	for _, name in ipairs(names) do
		if type(name) == "string" and name:lower():find("forever", 1, true) then
			found[#found + 1] = name
		end
	end
	ns.PrintAlways(L.QUESTS_LOGO_STATUS, #names, #found, table.concat(found, ", "), tostring(FindLogoAtlas()))
end

local function UpdateWatermark(questID)
	local details = QuestMapFrame and QuestMapFrame.DetailsFrame
	local scroll = details and details.ScrollFrame
	if not scroll then
		return
	end
	local show = Quests.db.foreverWatermark and IsForeverQuest(questID or details.questID)
	if not watermark then
		if not show then
			return
		end
		watermark = CreateFrame("Frame", nil, details)
		watermark:SetSize(96, 96)
		watermark:EnableMouse(false)
		local texture = watermark:CreateTexture(nil, "OVERLAY")
		texture:SetAllPoints()
		local atlas = FindLogoAtlas()
		if atlas and C_Texture.GetAtlasInfo(atlas) then
			-- The logo of the game, in its own colours, faint like a watermark.
			texture:SetAtlas(atlas)
			texture:SetAlpha(0.2)
		else
			texture:SetTexture(([[Interface\AddOns\%s\Media\iSquidMod\wowlogo]]):format(addonName))
			texture:SetTexCoord(0, 0.92, 0, 0.92)
			texture:SetVertexColor(0.55, 0.8, 1)
			texture:SetAlpha(0.22)
		end
	end
	-- In the corner, the same distance from the top and from the right (less text there).
	watermark:ClearAllPoints()
	watermark:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", -8, -8)
	watermark:SetFrameLevel(math.max(ns.Number(scroll:GetFrameLevel(), 1) - 1, 0))
	watermark:SetShown(show and true or false)
end

local hookedTitles = {}

local function RecolorTitle(button)
	if MarkMode() == "COLOR" and IsForeverQuest(button.questID) and button.Text then
		button.Text:SetTextColor(FOREVER_COLOR:GetRGB())
		ColorText(button.Text)
	end
end

local function MarkQuestLog()
	local mode = MarkMode()
	local pool = QuestScrollFrame and QuestScrollFrame.titleFramePool
	if not pool then
		return
	end
	for button in pool:EnumerateActive() do
		local isForever = button.Text and IsForeverQuest(button.questID)
		UpdateAccentBar(button, button.Text, -5, mode == "BAR" and isForever)
		if isForever then
			if mode == "ICON" then
				MarkText(button.Text)
			elseif mode == "COLOR" then
				if not hookedTitles[button] then
					hookedTitles[button] = true
					button:HookScript("OnLeave", ns.Measured("Quests: recolor title", RecolorTitle))
				end
				RecolorTitle(button)
			end
		end
	end
end

-- Map preview of the quest's objectives on hovering a tracker title
-- (Modules/QuestPreview.lua).
local function OnHeaderEnter(_, block)
	if Quests.db.trackerPreview and block then
		ns.QuestPreview.Show(block, block.id)
	end
end

-- Wowhead link in the right-click menus of the tracker and the quest log (Shift-click is the game's own
-- "stop tracking", so it is not used). An addon cannot open a browser: the link shows in a window to copy.
function Quests.WowheadURL(questID)
	return ns.WowheadURL("quest", questID)
end

function Quests.AddWowheadEntry(rootDescription, questID)
	questID = ns.Number(questID)
	if not (Quests.db.wowheadLink and questID and questID > 0) then
		return
	end
	rootDescription:CreateDivider()
	rootDescription:CreateButton(L.QUESTS_WOWHEAD, function()
		ns.ShowEditWindow("Wowhead", L.QUESTS_WOWHEAD, Quests.WowheadURL(questID), CLOSE, function() end, L.QUESTS_WOWHEAD_HINT)
	end)
end

function Quests.HookWowheadMenus()
	if not (Menu and Menu.ModifyMenu) then
		return
	end
	-- The tracker's menu carries no quest: it is the block under the mouse (OnBlockHeaderEnter).
	Menu.ModifyMenu("MENU_QUEST_OBJECTIVE_TRACKER", ns.Measured("Quests: tracker menu", function(_, rootDescription)
		Quests.AddWowheadEntry(rootDescription, Quests.hoveredQuest)
	end))
	-- The quest log's menu belongs to the title button, which holds the quest (the waypoint menu with the same
	-- tag has none and gets no entry).
	Menu.ModifyMenu("MENU_QUEST_MAP_LOG_TITLE", ns.Measured("Quests: log menu", function(owner, rootDescription)
		Quests.AddWowheadEntry(rootDescription, type(owner) == "table" and owner.questID)
	end))
end

local function HookPreview()
	for _, tracker in ipairs({ QuestObjectiveTracker or false, CampaignQuestObjectiveTracker or false }) do
		if tracker and tracker.OnBlockHeaderEnter then
			hooksecurefunc(tracker, "OnBlockHeaderEnter", ns.Measured("Quests: hover tracker", function(_, block)
				Quests.hoveredQuest = block and block.id
			end))
		end
		if tracker and tracker.OnBlockHeaderEnter and tracker.OnBlockHeaderLeave then
			hooksecurefunc(tracker, "OnBlockHeaderEnter", ns.Measured("Quests: tracker preview", OnHeaderEnter))
			hooksecurefunc(tracker, "OnBlockHeaderLeave", ns.Measured("Quests: tracker preview hide", ns.QuestPreview.Hide))
		end
	end
end

-- Loot sparkle on quest items (the game uses the same setting for quest givers). Graphics presets switch it
-- off; the option switches it back on and gives the earlier value back when it is turned off.
local SPARKLE = "outlineModeShowLootEffectWhenDisabled"

function Quests.ApplySparkle()
	local current = GetCVar(SPARKLE)
	if type(current) ~= "string" then return end -- unknown to this client
	local db = Quests.db
	if db.lootSparkle then
		if db.sparkleBefore == nil then db.sparkleBefore = current end
		if current ~= "1" then SetCVar(SPARKLE, "1") end
	elseif db.sparkleBefore ~= nil then
		SetCVar(SPARKLE, db.sparkleBefore)
		db.sparkleBefore = nil
	end
	Quests:ToggleEvent("CVAR_UPDATE", db.lootSparkle, function(_, _, name, value)
		if name == SPARKLE and value ~= "1" then Quests.ApplySparkle() end
	end)
end

function Quests:OnInitialize()
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, ns.Measured("Quests: drop objectives", OnUnitTooltip))
end

function Quests:OnLogin()
	Quests.HookWowheadMenus()
	if P.InitDungeonLog then
		P.InitDungeonLog()
	end
	Quests.ApplySparkle()
	if QuestLogQuests_Update then
		hooksecurefunc("QuestLogQuests_Update", ns.Measured("Quests: Forever marks (log)", MarkQuestLog))
	end
	if QuestMapFrame_ShowQuestDetails then
		hooksecurefunc("QuestMapFrame_ShowQuestDetails", ns.Measured("Quests: Forever watermark", UpdateWatermark))
	end
	if QuestMapFrame and QuestMapFrame.DetailsFrame then
		QuestMapFrame.DetailsFrame:HookScript("OnHide", ns.Measured("Quests: hide watermark", function()
			if watermark then
				watermark:Hide()
			end
		end))
	end
	ns.OnAddOnLoaded("Blizzard_ObjectiveTracker", function()
		if QuestObjectiveTracker and QuestObjectiveTracker.Update then
			hooksecurefunc(QuestObjectiveTracker, "Update", ns.Measured("Quests: Forever marks (tracker)", MarkTracker))
		end
	end)
	-- QuestieDB quest chains for pre-quests of instance quests, built in the
	-- background a little after login.
	ns.After("Quests: OnLogin (timer)", 5, function()
		if self.db.instanceTab and self.db.instancePreQuests then
			ns.QuestieDB.BuildChains(P.QueueSort)
		end
	end)
	self:RegisterEvent("QUEST_LOG_UPDATE", QueueScan)
	self:RegisterEvent("NAME_PLATE_UNIT_ADDED", function(_, _, unit)
		UpdateNameplate(unit)
	end)
	self:RegisterEvent("NAME_PLATE_UNIT_REMOVED", function(_, _, unit)
		local nameplate = C_NamePlate.GetNamePlateForUnit(unit)
		if nameplate and not nameplate:IsForbidden() then
			P.UpdateDungeonOfferPlate(nameplate)
			if markers[nameplate] then markers[nameplate]:Hide() end
		end
	end)
	if ns.OnHiddenPlatesChanged then
		ns.OnHiddenPlatesChanged(function()
			Quests:QueueNameplateRefresh()
		end)
	end
	if ns.ShowHiddenEnemyPlates then
		ns.ShowHiddenEnemyPlates(self.db.questMobArrow, "Quests")
	end
	QueueScan()
	self:UpdateItemTicker()
	ns.OnAddOnLoaded("Blizzard_ObjectiveTracker", CreateSortButton)
	ns.OnAddOnLoaded("Blizzard_ObjectiveTracker", HookPreview)
	self:RegisterEvent("QUEST_ACCEPTED", function(owner, event, questID)
		P.AcceptedDungeonOffer(questID)
		P.QueueSort(owner, event, questID)
	end)
	self:RegisterEvent("QUEST_REMOVED", function(_, _, questID)
		if questID and self.cdb.watched then
			self.cdb.watched[questID] = nil
		end
		P.QueueSort()
		if self.db.dungeonOfferIcons then P.RefreshDungeonOfferMap() end
	end)
	self:RegisterEvent("QUEST_WATCH_LIST_CHANGED", OnWatchListChanged)
	-- Blizzard sorts the watches by proximity on zone changes.
	local function RefreshZone()
		OnZoneChanged()
		if self.db.dungeonOfferIcons then P.RefreshDungeonOfferMap() end
	end
	self:RegisterEvent("ZONE_CHANGED_NEW_AREA", RefreshZone)
	self:RegisterEvent("ZONE_CHANGED_INDOORS", function()
		if self.db.dungeonOfferIcons then P.RefreshDungeonOfferMap() end
	end)
	self:RegisterEvent("ZONE_CHANGED", P.QueueSort)
	self:RegisterEvent("PLAYER_ENTERING_WORLD", RefreshZone)
	self:RegisterEvent("QUEST_POI_UPDATE", function()
		if self.db.dungeonOfferIcons then P.RefreshDungeonOfferMap() end
	end)
	self:RegisterEvent("QUESTLINE_UPDATE", function(_, _, request)
		if self.db.dungeonOfferIcons then P.RefreshDungeonOfferMap(not ns.Secret(request) and request == true) end
	end)
	self:UpdateTrackerSort()
end

function Quests:OnOptionChanged(key, value)
	if key == "foreverWatermark" then
		UpdateWatermark()
	elseif key == "foreverMark" or key == "foreverMarkStyle" then
		if MarkMode() == "BAR" then
			MarkTracker()
			MarkQuestLog()
		else
			HideAllAccentBars()
		end
	elseif key == "lootSparkle" then
		Quests.ApplySparkle()
	end
	if key == "sounds" then
		-- Off silences both; on brings back the defaults if both were silent.
		if not value then
			ns.SetOption("Quests", "completeSound", "none")
			ns.SetOption("Quests", "progressSound", "none")
		elseif self.db.completeSound == "none" and self.db.progressSound == "none" then
			ns.SetOption("Quests", "completeSound", self.defaults.completeSound)
			ns.SetOption("Quests", "progressSound", self.defaults.progressSound)
		end
	elseif (key == "completeSound" or key == "progressSound") and value ~= "none" and not self.db.sounds then
		ns.SetOption("Quests", "sounds", true)
	elseif key == "trackerPreview" and not value then
		ns.QuestPreview.Hide()
	elseif key == "dungeonLogQuests" then
		if P.UpdateDungeonLogQuests then
			P.UpdateDungeonLogQuests()
		end
	elseif key == "questMobArrow" then
		if ns.ShowHiddenEnemyPlates then
			ns.ShowHiddenEnemyPlates(value, "Quests")
		end
		self:RefreshNameplates()
	elseif key == "nameplateIcons" or key == "dropObjectives" or key == "questMobArrowStyle" then
		self:RefreshNameplates()
	elseif key == "dungeonOfferIcons" then
		P.RefreshDungeonOfferMap(false, true)
	elseif key == "itemButton" then
		self:UpdateItemTicker()
	elseif key == "readyButton" then
		UpdateReadyButton()
	elseif key == "readyOnly" then
		UpdateReadyButton()
		self:UpdateTrackerSort(true)
	elseif key == "trackerSort" or key == "classFirst" or key == "instanceTab" or key == "regionOnly" or key == "instancePreQuests" then
		if self.db.instanceTab and self.db.instancePreQuests then
			ns.QuestieDB.BuildChains(P.QueueSort)
		end
		self:UpdateTrackerSort(true)
	end
end

local SOUND_CHOICES = {
	{ "peon", L.QUESTS_SOUND_PEON }, { "peonReady", L.QUESTS_SOUND_PEON_READY }, { "complete", L.QUESTS_SOUND_COMPLETE },
	{ "ping", L.QUESTS_SOUND_PING }, { "select", L.QUESTS_SOUND_SELECT }, { "none", L.QUESTS_SOUND_NONE },
}

-- The sounds are offered to other modules (bags full).
ns.AlertSounds = { play = Play, choices = SOUND_CHOICES }

-- Sounds for warnings (marked enemies, rare creatures): the raid warning first, then the quest sounds.
function ns.AlertSounds.WarningChoices()
	local choices = { { "warning", L.QUESTS_SOUND_WARNING } }
	for _, entry in ipairs(SOUND_CHOICES) do
		if entry[1] ~= "none" then choices[#choices + 1] = entry end
	end
	return choices
end

function ns.AlertSounds.PlayWarning(choice)
	if choice == "warning" or not choice then
		PlaySound(SOUNDKIT.RAID_WARNING, "Master")
	else
		ns.AlertSounds.play(choice)
	end
end

Quests.options = {
	{ type = "header", name = L.QUESTS_SOUNDS },
	{ key = "sounds", type = "toggle", name = L.QUESTS_SOUNDS_ENABLE, desc = L.QUESTS_SOUNDS_ENABLE_DESC },
	{ key = "completeSound", type = "dropdown", name = L.QUESTS_COMPLETE_SOUND, desc = L.QUESTS_COMPLETE_SOUND_DESC, values = SOUND_CHOICES, parent = "sounds" },
	{ type = "button", name = L.QUESTS_TEST_COMPLETE, text = L.QUESTS_TEST, func = function()
		Play(Quests.db.completeSound)
	end },
	{ key = "progressSound", type = "dropdown", name = L.QUESTS_PROGRESS_SOUND, desc = L.QUESTS_PROGRESS_SOUND_DESC, values = SOUND_CHOICES, parent = "sounds" },
	{ type = "button", name = L.QUESTS_TEST_PROGRESS, text = L.QUESTS_TEST, func = function()
		Play(Quests.db.progressSound)
	end },
	{ type = "header", name = L.QUESTS_TRACKER },
	{ key = "trackerSort", type = "dropdown", name = L.QUESTS_SORT, desc = L.QUESTS_SORT_DESC, values = function()
		local values = {}
		for _, mode in ipairs(SORT_MODES) do
			values[#values + 1] = { mode, L["QUESTS_SORT_" .. mode] }
		end
		return values
	end },
	{ key = "classFirst", type = "toggle", name = L.QUESTS_CLASS_FIRST, desc = L.QUESTS_CLASS_FIRST_DESC },
	{ key = "instanceTab", type = "toggle", name = L.QUESTS_INSTANCE_TAB, desc = L.QUESTS_INSTANCE_TAB_DESC },
	{ key = "instancePreQuests", type = "toggle", name = L.QUESTS_INSTANCE_PREQUESTS, desc = L.QUESTS_INSTANCE_PREQUESTS_DESC, parent = "instanceTab" },
	{ key = "regionOnly", type = "toggle", name = L.QUESTS_REGION_ONLY, desc = L.QUESTS_REGION_ONLY_DESC },
	{ key = "readyOnly", type = "toggle", name = L.QUESTS_READY_ONLY, desc = L.QUESTS_READY_ONLY_DESC },
	{ key = "readyButton", type = "toggle", name = L.QUESTS_READY_BUTTON, desc = L.QUESTS_READY_BUTTON_DESC },
	{ key = "trackerPreview", type = "toggle", name = L.QUESTS_TRACKER_PREVIEW, desc = L.QUESTS_TRACKER_PREVIEW_DESC },
	{ key = "dungeonLogQuests", type = "toggle", name = L.QUESTS_DUNGEON_LOG, desc = L.QUESTS_DUNGEON_LOG_DESC, new = true },
	{ key = "wowheadLink", type = "toggle", name = L.QUESTS_WOWHEAD_OPTION, desc = L.QUESTS_WOWHEAD_OPTION_DESC },
	{ type = "header", name = L.QUESTS_SHARE_HEADER },
	{ key = "shareDone", type = "toggle", name = L.QUESTS_SHARE_DONE, desc = L.QUESTS_SHARE_DONE_DESC, new = true },
	{ key = "sharePartial", type = "toggle", name = L.QUESTS_SHARE_PARTIAL, desc = L.QUESTS_SHARE_PARTIAL_DESC, new = true },
	{ key = "shareRP", type = "toggle", name = L.QUESTS_SHARE_RP, desc = L.QUESTS_SHARE_RP_DESC, new = true },
	{ type = "header", name = L.QUESTS_FOREVER_HEADER },
	{ key = "foreverMark", type = "toggle", name = L.QUESTS_FOREVER_MARK, desc = L.QUESTS_FOREVER_MARK_DESC },
	{ key = "foreverMarkStyle", type = "dropdown", name = L.QUESTS_FOREVER_STYLE, parent = "foreverMark", values = {
		{ "BAR", L.QUESTS_FOREVER_STYLE_BAR }, { "ICON", L.QUESTS_FOREVER_STYLE_ICON }, { "COLOR", L.QUESTS_FOREVER_STYLE_COLOR },
	} },
	{ key = "foreverWatermark", type = "toggle", name = L.QUESTS_FOREVER_WATERMARK, desc = L.QUESTS_FOREVER_WATERMARK_DESC, new = true },
	{ key = "lootSparkle", type = "toggle", name = L.QUESTS_LOOT_SPARKLE, desc = L.QUESTS_LOOT_SPARKLE_DESC },
	{ type = "header", name = L.QUESTS_ITEM_BUTTON },
	{ key = "itemButton", type = "toggle", name = L.QUESTS_ITEM_BUTTON_OPT, desc = L.QUESTS_ITEM_BUTTON_DESC },
	{ type = "header", name = L.QUESTS_NAMEPLATES },
	{ key = "nameplateIcons", type = "toggle", name = L.QUESTS_NAMEPLATE_ICONS, desc = L.QUESTS_NAMEPLATE_ICONS_DESC },
	{ key = "dungeonOfferIcons", type = "toggle", name = L.QUESTS_DUNGEON_OFFER_ICONS, desc = L.QUESTS_DUNGEON_OFFER_ICONS_DESC },
	{ key = "questMobArrow", type = "toggle", name = L.QUESTS_MOB_ARROW, desc = L.QUESTS_MOB_ARROW_DESC, new = true },
	{ key = "questMobArrowStyle", type = "dropdown", name = L.QUESTS_MOB_ARROW_STYLE, desc = L.QUESTS_MOB_ARROW_STYLE_DESC,
		parent = "questMobArrow", values = P.MarkerStyleValues, new = true },
	{ key = "dropObjectives", type = "toggle", name = L.QUESTS_DROP_OBJECTIVES, desc = L.QUESTS_DROP_OBJECTIVES_DESC, new = true },
}
