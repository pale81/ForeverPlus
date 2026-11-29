-- LootRoll: Layout and timer loop
local _, ns = ...
local L = ns.L
local LootRoll = ns:GetModule("LootRoll")
local P = ns.LootRollPrivate
local AcquireBar, ApplyChatVoters, BAR_GAP, ClearRollCounts = P.AcquireBar, P.ApplyChatVoters, P.BAR_GAP, P.ClearRollCounts
local DEFAULT_ANCHOR, FormatTimeLeft, ItemIDOfLink = P.DEFAULT_ANCHOR, P.FormatTimeLeft, P.ItemIDOfLink
local ParseChatRoll, PositionBarControls, QualityColor = P.ParseChatRoll, P.PositionBarControls, P.QualityColor
local ROLL_KEYS, RefreshBarUpgrade, RemoveBar, RollKeyForState = P.ROLL_KEYS, P.RefreshBarUpgrade, P.RemoveBar, P.RollKeyForState
local SetButtonEnabled, UpdateButtonCount, activeBars = P.SetButtonEnabled, P.UpdateButtonCount, P.activeBars
local activeByRollID, barPool, cancelledRolls = P.activeByRollID, P.barPool, P.cancelledRolls

---------------------------------------------------------------------------
-- Layout and timer loop
---------------------------------------------------------------------------
P.ApplySingleBarSize = function(bar)
	local width = LootRoll.db.width
	local height = LootRoll.db.height
	local scale = LootRoll.db.scale
	local iconSize = math.max(16, height - 4)
	local btnSize = math.max(16, math.min(34, height - 4))
	bar:SetSize(width, height)
	bar:SetScale(scale)
	if bar.IconButton then
		bar.IconButton:SetSize(iconSize, iconSize)
	end
	if bar.Spark then
		bar.Spark:SetSize(14, height + 6)
	end
	if bar.ItemName then
		bar.ItemName:SetHeight(math.max(14, height - 10))
	end
	if bar.buttons then
		for _, btn in pairs(bar.buttons) do
			btn:SetSize(btnSize, btnSize)
		end
	end
end

P.LayoutBars = function()
	if not P.anchor then
		return
	end
	local growUp = LootRoll.db.growUp
	local anchorPoint = growUp and "BOTTOMLEFT" or "TOPLEFT"
	local stepPoint = growUp and "TOPLEFT" or "BOTTOMLEFT"
	local gap = growUp and BAR_GAP or -BAR_GAP
	local prev
	for _, bar in ipairs(activeBars) do
		bar:SetFrameStrata((P.editPreview and bar.preview) and "LOW" or "DIALOG")
		bar:ClearAllPoints()
		if not prev then
			bar:SetPoint(anchorPoint, P.anchor, anchorPoint, 0, 0)
		else
			bar:SetPoint(anchorPoint, prev, stepPoint, 0, gap)
		end
		prev = bar
	end
end

P.ApplyBarSize = function()
	local width = LootRoll.db.width
	local height = LootRoll.db.height
	local scale = LootRoll.db.scale
	if P.anchor then
		P.anchor:SetSize(width * scale, height * scale)
	end
	for _, bar in ipairs(barPool) do
		P.ApplySingleBarSize(bar)
	end
	P.LayoutBars()
end

local function UpdateBarTimer(bar, left, duration)
	if not duration or duration <= 0 then
		bar.Status:SetMinMaxValues(0, 1)
		bar.Status:SetValue(0)
		bar.Spark:Hide()
		bar.TimeText:SetText("")
		return
	end
	left = math.max(0, math.min(duration, ns.Number(left, 0)))
	local perc = left / duration
	bar.Status:SetMinMaxValues(0, duration)
	bar.Status:SetValue(left)
	local statusWidth = ns.Number(bar.Status:GetWidth(), 0)
	if perc > 0.01 and statusWidth > 0 then
		bar.Spark:ClearAllPoints()
		bar.Spark:SetPoint("CENTER", bar.Status, "LEFT", perc * statusWidth, 0)
		bar.Spark:Show()
	else
		bar.Spark:Hide()
	end
	local secs = left / 1000
	bar.TimeText:SetText(FormatTimeLeft(secs))
	if secs > 0 and secs <= 10 then
		bar.TimeText:SetTextColor(1, 0.35, 0.25)
	else
		bar.TimeText:SetTextColor(0.85, 0.85, 0.85)
	end
end

local function OnTimerUpdate(_, elapsed)
	for i = #activeBars, 1, -1 do
		local bar = activeBars[i]
		if bar.preview then
			bar.previewLeft = (bar.previewLeft or bar.duration) - elapsed * 1000
			if bar.previewLeft <= 0 then
				bar.previewLeft = bar.duration
			end
			UpdateBarTimer(bar, bar.previewLeft, bar.duration)
		elseif bar.rollID then
			local left = ns.Number(GetLootRollTimeLeft(bar.rollID), 0)
			UpdateBarTimer(bar, left, bar.duration)
		end
	end
end

P.RefreshTimerLoop = function()
	if not P.updateFrame then
		return
	end
	if #activeBars > 0 then
		ns.SetUpdate(P.updateFrame, "LootRoll: timer", OnTimerUpdate)
	else
		ns.SetUpdate(P.updateFrame, "LootRoll: timer", nil)
	end
end

---------------------------------------------------------------------------
-- Roll history sync (C_LootHistory + CHAT_MSG_LOOT)
---------------------------------------------------------------------------
local function ApplyDropInfo(bar, dropInfo)
	if not (bar and dropInfo) then
		return
	end
	bar.hasHistory = true
	for _, key in ipairs(ROLL_KEYS) do
		wipe(bar.voters[key])
	end
	for _, roll in ipairs(dropInfo.rollInfos or {}) do
		local key = RollKeyForState(roll.state)
		if key and not ns.Secret(roll.playerName) and type(roll.playerName) == "string" then
			local color = roll.playerClass and C_ClassColor and C_ClassColor.GetClassColor(roll.playerClass)
			local label = color and color:WrapTextInColorCode(roll.playerName) or roll.playerName
			local num = ns.Number(roll.roll)
			if num and num > 0 then
				label = ("%s (%d)"):format(label, num)
			end
			local list = bar.voters[key]
			list[#list + 1] = label
		end
	end
	for _, key in ipairs(ROLL_KEYS) do
		UpdateButtonCount(bar, key)
	end
end

local function SyncBarFromHistory(bar)
	if not (bar and bar.itemID and C_LootHistory and C_LootHistory.GetAllEncounterInfos and C_LootHistory.GetSortedDropsForEncounter) then
		return
	end
	local encounters = C_LootHistory.GetAllEncounterInfos()
	if type(encounters) ~= "table" or #encounters == 0 then
		return
	end
	local latest = encounters[#encounters]
	local drops = latest and latest.encounterID and C_LootHistory.GetSortedDropsForEncounter(latest.encounterID)
	if type(drops) ~= "table" then
		return
	end
	for _, drop in ipairs(drops) do
		if ItemIDOfLink(drop.itemHyperlink) == bar.itemID then
			ApplyDropInfo(bar, drop)
			return
		end
	end
end

local function FindBarByItem(link)
	local itemID = ItemIDOfLink(link)
	if not itemID then
		return nil
	end
	for _, bar in ipairs(activeBars) do
		if not bar.preview and bar.link and bar.link == link then
			return bar
		end
	end
	for _, bar in ipairs(activeBars) do
		if not bar.preview and bar.itemID == itemID then
			return bar
		end
	end
end

---------------------------------------------------------------------------
-- Roll lifecycle (real rolls & preview)
---------------------------------------------------------------------------
local function PopulateBar(bar, info)
	ClearRollCounts(bar)
	bar.rollID = info.rollID
	bar.duration = info.duration or 60000
	bar.link = info.link
	bar.itemID = ItemIDOfLink(info.link)
	bar.bop = info.bop and true or false
	bar.preview = info.preview and true or false
	bar.previewLeft = info.previewLeft

	bar.Icon:SetTexture(info.texture or 134400)
	local count = ns.Number(info.count, 1)
	bar.StackCount:SetText(count > 1 and tostring(count) or "")
	bar.StackCount:SetShown(count > 1)

	bar.showTransmog = info.canTransmog and true or false
	bar.showDisenchant = info.canDisenchant and true or false

	SetButtonEnabled(bar.buttons.need, info.canNeed, info.reasonNeed)
	if bar.showTransmog then
		SetButtonEnabled(bar.buttons.transmog, true)
	else
		SetButtonEnabled(bar.buttons.greed, info.canGreed, info.reasonGreed)
	end
	if bar.showDisenchant then
		SetButtonEnabled(bar.buttons.disenchant, true)
	else
		SetButtonEnabled(bar.buttons.disenchant, false, info.reasonDisenchant)
	end
	SetButtonEnabled(bar.buttons.pass, true)
	PositionBarControls(bar)

	bar.BindText:SetText(bar.bop and L.LOOTROLL_BOP or L.LOOTROLL_BOE)
	if bar.bop then
		bar.BindText:SetTextColor(1, 0.35, 0.15)
	else
		bar.BindText:SetTextColor(0.35, 0.95, 0.35)
	end

	local r, g, b = QualityColor(info.quality)
	bar.ItemName:SetText(info.name or "")
	bar.ItemName:SetTextColor(r, g, b)
	bar:SetBackdropBorderColor(r, g, b, 1)
	bar.IconBorder:SetBackdropBorderColor(r, g, b, 1)
	bar.Status:SetStatusBarColor(r, g, b, 0.65)

	local initialLeft = info.previewLeft or (info.rollID and not info.preview and ns.Number(GetLootRollTimeLeft(info.rollID))) or bar.duration
	UpdateBarTimer(bar, initialLeft, bar.duration)
	RefreshBarUpgrade(bar)
	bar:Show()
end

local function OpenRoll(rollID, rollTime)
	if not rollID or cancelledRolls[rollID] then
		return
	end
	if activeByRollID[rollID] then
		return
	end
	local texture, name, count, quality, bop, canNeed, canGreed, canDisenchant, reasonNeed, reasonGreed, reasonDisenchant, deSkillRequired, canTransmog =
		GetLootRollItemInfo(rollID)
	if not name then
		return
	end
	local duration = ns.Number(rollTime) or (C_Loot and C_Loot.GetLootRollDuration and ns.Number(C_Loot.GetLootRollDuration(rollID))) or 60000
	local deReason
	if reasonDisenchant and _G["LOOT_ROLL_INELIGIBLE_REASON" .. reasonDisenchant] then
		local raw = _G["LOOT_ROLL_INELIGIBLE_REASON" .. reasonDisenchant]
		deReason = deSkillRequired and raw:format(deSkillRequired) or raw
	end
	local bar = AcquireBar()
	activeBars[#activeBars + 1] = bar
	activeByRollID[rollID] = bar
	PopulateBar(bar, {
		rollID = rollID,
		duration = duration,
		texture = texture,
		name = name,
		count = count,
		quality = quality,
		bop = bop,
		link = GetLootRollItemLink(rollID),
		canNeed = canNeed,
		canGreed = canGreed,
		canDisenchant = canDisenchant,
		canTransmog = canTransmog,
		reasonNeed = reasonNeed and _G["LOOT_ROLL_INELIGIBLE_REASON" .. reasonNeed],
		reasonGreed = reasonGreed and _G["LOOT_ROLL_INELIGIBLE_REASON" .. reasonGreed],
		reasonDisenchant = deReason,
	})
	SyncBarFromHistory(bar)
	P.LayoutBars()
	P.RefreshTimerLoop()
	P.TryAutoGreed(rollID)
end

local function HideBlizzardGroupLootFrames()
	for i = 1, 4 do
		local frame = _G["GroupLootFrame" .. i]
		if frame and frame.IsShown and frame:IsShown() then
			frame:Hide()
		end
	end
end

local function AdoptActiveRolls()
	if not GetActiveLootRollIDs then
		return
	end
	local ids = GetActiveLootRollIDs()
	if type(ids) ~= "table" then
		return
	end
	for _, rollID in ipairs(ids) do
		local duration = C_Loot and C_Loot.GetLootRollDuration and C_Loot.GetLootRollDuration(rollID)
		OpenRoll(rollID, duration)
	end
	HideBlizzardGroupLootFrames()
end

---------------------------------------------------------------------------
-- Preview / Test mode (for settings button, /fp würfel, and Edit Mode)
---------------------------------------------------------------------------
local PREVIEW_ITEMS = {
	{
		texture = 135328,
		nameKey = "LOOTROLL_SAMPLE_EPIC",
		quality = 4,
		bop = true,
		count = 1,
		canNeed = true,
		canGreed = true,
		duration = 60000,
		previewLeft = 48000,
		voters = { need = { "|cffc69b6dArthas (84)|r", "|cfff48cbaUther (41)|r" }, pass = { "|cff3fc7ebJaina|r" } },
	},
	{
		texture = 134414,
		nameKey = "LOOTROLL_SAMPLE_RARE",
		quality = 3,
		bop = false,
		count = 2,
		canNeed = false,
		reasonNeed = "LOOTROLL_SAMPLE_INELIGIBLE",
		canGreed = true,
		duration = 60000,
		previewLeft = 32000,
		voters = { greed = { "|cffabd473Sylvanas|r" } },
	},
	{
		texture = 132763,
		nameKey = "LOOTROLL_SAMPLE_UNCOMMON",
		quality = 2,
		bop = false,
		count = 1,
		canNeed = true,
		canGreed = true,
		duration = 60000,
		previewLeft = 9000,
		voters = { greed = { "|cfffff468Valeera|r", "|cffffffffAnduin|r" }, pass = { "|cff0070ddThrall|r" } },
	},
}

local function ClearPreviewBars()
	for i = #activeBars, 1, -1 do
		if activeBars[i].preview then
			RemoveBar(activeBars[i])
		end
	end
end

local function ShowPreviewBars(count)
	ClearPreviewBars()
	local total = count or #PREVIEW_ITEMS
	for i = 1, math.min(total, #PREVIEW_ITEMS) do
		local sample = PREVIEW_ITEMS[i]
		local bar = AcquireBar()
		activeBars[#activeBars + 1] = bar
		PopulateBar(bar, {
			preview = true,
			duration = sample.duration,
			previewLeft = sample.previewLeft,
			texture = sample.texture,
			name = L[sample.nameKey],
			count = sample.count,
			quality = sample.quality,
			bop = sample.bop,
			canNeed = sample.canNeed,
			canGreed = sample.canGreed,
			reasonNeed = sample.reasonNeed and L[sample.reasonNeed],
		})
		for key, list in pairs(sample.voters) do
			for _, label in ipairs(list) do
				bar.voters[key][#bar.voters[key] + 1] = label
			end
			UpdateButtonCount(bar, key)
		end
	end
	P.LayoutBars()
	P.RefreshTimerLoop()
end

function LootRoll.TogglePreview()
	if not P.anchor then
		return
	end
	if P.previewActive then
		P.previewActive = false
		if not P.editPreview then
			ClearPreviewBars()
		end
	else
		P.previewActive = true
		ShowPreviewBars(#PREVIEW_ITEMS)
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
function LootRoll:START_LOOT_ROLL(_, rollID, rollTime)
	OpenRoll(rollID, rollTime)
end

function LootRoll:CANCEL_LOOT_ROLL(_, rollID)
	cancelledRolls[rollID] = true
	local bar = activeByRollID[rollID]
	if bar then
		RemoveBar(bar)
	end
end

function LootRoll:CANCEL_ALL_LOOT_ROLLS()
	for i = #activeBars, 1, -1 do
		local bar = activeBars[i]
		if not bar.preview then
			RemoveBar(bar)
		end
	end
end

function LootRoll:LOOT_HISTORY_UPDATE_DROP(_, encounterID, lootListKey)
	if not (C_LootHistory and C_LootHistory.GetSortedInfoForDrop) then
		return
	end
	local info = C_LootHistory.GetSortedInfoForDrop(encounterID, lootListKey)
	if not (info and info.itemHyperlink) then
		return
	end
	local itemID = ItemIDOfLink(info.itemHyperlink)
	if not itemID then
		return
	end
	for _, bar in ipairs(activeBars) do
		if not bar.preview and bar.itemID == itemID then
			ApplyDropInfo(bar, info)
		end
	end
end

function LootRoll:CHAT_MSG_LOOT(_, text)
	if #activeBars == 0 then
		return
	end
	local rollKey, player, link = ParseChatRoll(text)
	if not (rollKey and player and link) then
		return
	end
	local bar = FindBarByItem(link)
	if not bar or bar.hasHistory then
		return
	end
	bar.chatVoters[player] = rollKey
	ApplyChatVoters(bar)
end

function LootRoll:PLAYER_ENTERING_WORLD()
	if P.active then
		AdoptActiveRolls()
	end
end

---------------------------------------------------------------------------
-- Activation and lifecycle
---------------------------------------------------------------------------
local function DetachBlizzardRolls()
	if GameEvent and GameEvent.UnregisterInternalEvent then
		GameEvent.UnregisterInternalEvent("START_LOOT_ROLL")
	elseif UIParent and UIParent.UnregisterEvent then
		UIParent:UnregisterEvent("START_LOOT_ROLL")
	end
	HideBlizzardGroupLootFrames()
end

local function Activate()
	if P.active then
		return
	end
	P.active = true
	DetachBlizzardRolls()
	LootRoll:RegisterEvent("START_LOOT_ROLL")
	LootRoll:RegisterEvent("CANCEL_LOOT_ROLL")
	LootRoll:RegisterEvent("CANCEL_ALL_LOOT_ROLLS")
	LootRoll:RegisterEvent("LOOT_HISTORY_UPDATE_DROP")
	LootRoll:RegisterEvent("CHAT_MSG_LOOT")
	LootRoll:RegisterEvent("PLAYER_ENTERING_WORLD")
	AdoptActiveRolls()
end

local SCALE_OPTION = {
	key = "scale", type = "slider", name = L.LOOTROLL_SCALE, desc = L.LOOTROLL_SCALE_DESC, parent = "enabled",
	min = 0.7, max = 1.5, step = 0.05, new = true,
	format = function(v)
		return ("%d%%"):format(math.floor(v * 100 + 0.5))
	end,
}
local WIDTH_OPTION = {
	key = "width", type = "slider", name = L.LOOTROLL_WIDTH, desc = L.LOOTROLL_WIDTH_DESC, parent = "enabled",
	min = 240, max = 460, step = 8, new = true,
	format = function(v)
		return ("%d px"):format(v)
	end,
}
local HEIGHT_OPTION = {
	key = "height", type = "slider", name = L.LOOTROLL_HEIGHT, desc = L.LOOTROLL_HEIGHT_DESC, parent = "enabled",
	min = 20, max = 48, step = 2, new = true,
	format = function(v)
		return ("%d px"):format(v)
	end,
}

local function CreateEditOptions()
	local panel = ns.CreatePanel("ForeverPlusLootRollEditOptions", { close = true, movable = true })
	panel.Title:SetText(L.LOOTROLL_TITLE)

	local sliders = { SCALE_OPTION, WIDTH_OPTION, HEIGHT_OPTION }
	local refreshers = {}
	local y = -40
	for index, option in ipairs(sliders) do
		local label = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		label:SetPoint("TOPLEFT", 12, y - 5)
		label:SetText(option.name)
		local slider, refreshSlider = ns.CreateEditSlider(panel, LootRoll, option)
		slider:SetPoint("TOPRIGHT", -56, y)
		slider:SetSize(154, 24)
		refreshers[index] = refreshSlider
		y = y - 30
	end

	local growCheck = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
	growCheck:SetPoint("TOPLEFT", 9, y - 2)
	growCheck:SetSize(24, 24)
	growCheck.Text:SetText(L.LOOTROLL_GROW_UP)
	growCheck:SetHitRectInsets(0, -growCheck.Text:GetStringWidth(), 0, 0)
	growCheck:SetScript("OnClick", ns.Measured("LootRoll: Edit Mode growUp", function(self)
		ns.SetOption("LootRoll", "growUp", self:GetChecked())
	end))
	ns.SetEditTooltip(growCheck, L.LOOTROLL_GROW_UP, L.LOOTROLL_GROW_UP_DESC)

	panel:SetSize(350, -y + 38)
	panel.refreshers = refreshers
	panel.growCheck = growCheck
	panel:HookScript("OnShow", ns.Measured("LootRoll: refresh Edit Mode options", function()
		for _, refresh in ipairs(refreshers) do
			refresh()
		end
		growCheck:SetChecked(LootRoll.db.growUp)
	end))
	return panel
end

P.ShowEditOptions = function(anchorFrame)
	if not ns:IsEditModeActive() then
		return
	end
	P.editPanel = P.editPanel or CreateEditOptions()
	P.editPanel:ClearAllPoints()
	local target = anchorFrame or P.anchor
	local right = target and ns.Number(target:GetRight(), 0) or 0
	if target and UIParent:GetWidth() - right >= P.editPanel:GetWidth() + 16 then
		P.editPanel:SetPoint("TOPLEFT", target, "TOPRIGHT", 12, 8)
	elseif target then
		P.editPanel:SetPoint("TOPRIGHT", target, "TOPLEFT", -12, 8)
	else
		P.editPanel:SetPoint("CENTER")
	end
	P.editPanel:Show()
	P.editPanel:Raise()
end

EventRegistry:RegisterCallback("EditMode.Exit", ns.Measured("LootRoll: close Edit Mode options", function()
	if P.editPanel then
		P.editPanel:Hide()
	end
end), LootRoll)

local function OnEditMode(inEditMode)
	P.editPreview = inEditMode and true or false
	if not inEditMode and P.editPanel then
		P.editPanel:Hide()
	end
	if not P.anchor then
		return
	end
	P.anchor:SetShown(inEditMode and LootRoll.db.enabled)
	if inEditMode and LootRoll.db.enabled then
		ShowPreviewBars(2)
	elseif not P.previewActive then
		ClearPreviewBars()
	else
		P.LayoutBars()
	end
end

function LootRoll:OnLogin()
	P.anchor = CreateFrame("Frame", "ForeverPlusLootRollAnchor", UIParent)
	P.anchor:SetSize(self.db.width * self.db.scale, self.db.height * self.db.scale)
	P.anchor:SetClampedToScreen(true)
	P.anchor:Hide()

	P.updateFrame = CreateFrame("Frame")

	ns:RegisterEditFrame(P.anchor, "LootRoll", L.LOOTROLL_TITLE, DEFAULT_ANCHOR, OnEditMode, P.ShowEditOptions)

	if self.db.enabled then
		Activate()
	end
end

function LootRoll:OnOptionChanged(key, value)
	if key == "enabled" then
		if value then
			Activate()
		elseif P.active then
			-- Keep handling active rolls until /reload so no rolls are dropped and Blizzard's event table stays untainted.
			ns.Print(L.RELOAD_REQUIRED)
		end
		if P.editPreview and P.anchor then
			P.anchor:SetShown(value and true or false)
		end
		if not value and P.editPanel then
			P.editPanel:Hide()
		end
	elseif key == "width" or key == "height" or key == "scale" then
		P.ApplyBarSize()
	elseif key == "growUp" then
		P.LayoutBars()
	elseif key == "showUpgrade" then
		for _, bar in ipairs(activeBars) do
			RefreshBarUpgrade(bar)
		end
	end
end

function LootRoll.Command()
	if not LootRoll.db.enabled then
		ns.Print(L.LOOTROLL_DISABLED)
		return
	end
	LootRoll.TogglePreview()
end

-- Exposed for unit tests.
LootRoll._activeBars = activeBars
LootRoll._barPool = barPool
LootRoll._ParseChatRoll = ParseChatRoll
LootRoll._AutoGreedDecision = P.AutoGreedDecision
LootRoll._ShowEditOptions = P.ShowEditOptions
LootRoll._GetAnchor = function()
	return P.anchor
end
LootRoll._GetEditPanel = function()
	return P.editPanel
end
LootRoll._ResetStateForTests = function()
	ClearPreviewBars()
	for i = #activeBars, 1, -1 do
		RemoveBar(activeBars[i])
	end
	if P.editPanel then
		P.editPanel:Hide()
	end
	wipe(cancelledRolls)
	wipe(P.autoGreeded)
	P.chatRollPatterns = nil
	P.previewActive = false
	P.editPreview = false
end

LootRoll.options = {
	{ key = "enabled", type = "toggle", name = L.LOOTROLL_ENABLE, desc = L.LOOTROLL_ENABLE_DESC, new = true },
	SCALE_OPTION,
	WIDTH_OPTION,
	HEIGHT_OPTION,
	{ key = "growUp", type = "toggle", name = L.LOOTROLL_GROW_UP, desc = L.LOOTROLL_GROW_UP_DESC, parent = "enabled", new = true },
	{ key = "showUpgrade", type = "toggle", name = L.LOOTROLL_UPGRADE, desc = L.LOOTROLL_UPGRADE_DESC, parent = "enabled", new = true },
	{ key = "autoGreedWorseBoP", type = "toggle", name = L.LOOTROLL_AUTO_GREED, desc = L.LOOTROLL_AUTO_GREED_DESC, parent = "enabled", new = true },
	{ key = "test", type = "button", name = L.LOOTROLL_TEST, text = L.LOOTROLL_TEST_BTN, desc = L.LOOTROLL_TEST_DESC, func = function()
		LootRoll.TogglePreview()
	end },
}
