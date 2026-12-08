-- Compact group loot roll frames: replaces Blizzard's default group roll toasts
-- with slim, stacked quality-coloured bars showing a live countdown bar, spark,
-- item tooltip/comparison, upgrade arrow, Need/Greed/Transmog/Disenchant/Pass
-- buttons with voter counts and class-coloured player lists, BoP/BoE tag,
-- Shift-click confirmation bypass and optional automatic Greed on worse gear.
-- Positioned in Edit Mode.
local _, ns = ...
local P = {} -- shared with the LootRoll*.lua files after this one in ForeverPlus.toc
ns.LootRollPrivate = P
local L = ns.L

local LootRoll = ns:NewModule("LootRoll", {
	title = L.LOOTROLL_TITLE,
	order = 2.65,
	defaults = {
		enabled = true,
		width = 328,
		height = 28,
		scale = 1,
		growUp = false,
		showUpgrade = true,
		autoGreedWorseBoP = true,
	},
})

local BAR_GAP = 4
local DEFAULT_ANCHOR = { "BOTTOM", UIParent, "BOTTOM", 0, 221 }

local BAR_BACKDROP = {
	bgFile = [[Interface\Buttons\WHITE8X8]],
	edgeFile = [[Interface\Tooltips\UI-Tooltip-Border]],
	edgeSize = 14,
	insets = { left = 3, right = 3, top = 3, bottom = 3 },
}

local ICON_BACKDROP = {
	edgeFile = [[Interface\Tooltips\UI-Tooltip-Border]],
	edgeSize = 10,
	insets = { left = 2, right = 2, top = 2, bottom = 2 },
}

local function RollKeyForState(state)
	local states = Enum and Enum.EncounterLootDropRollState
	if not states then
		return nil
	end
	if state == states.NeedMainSpec or state == states.NeedOffSpec then
		return "need"
	elseif state == states.Greed then
		return "greed"
	elseif state == states.Transmog then
		return "transmog"
	elseif state == states.Pass then
		return "pass"
	end
end

local ROLL_KEYS = { "need", "greed", "transmog", "disenchant", "pass" }

local barPool = {}       -- all created bars
local activeBars = {}    -- currently visible bars in display order
local activeByRollID = {} -- rollID -> bar
local cancelledRolls = {}
P.active = false     -- true once Blizzard's START_LOOT_ROLL has been detached
P.previewActive = false
P.editPreview = false


---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function QualityColor(quality)
	local color = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
	if color then
		return color.r, color.g, color.b
	end
	if quality and ColorManager and ColorManager.GetColorDataForItemQuality then
		local data = ColorManager.GetColorDataForItemQuality(quality)
		if data then
			return data.r, data.g, data.b
		end
	end
	return 1, 1, 1
end

local function ItemIDOfLink(link)
	if type(link) ~= "string" or ns.Secret(link) then
		return nil
	end
	if C_Item and C_Item.GetItemInfoInstant then
		local id = C_Item.GetItemInfoInstant(link)
		if id then
			return id
		end
	end
	return tonumber(link:match("item:(%d+)"))
end

local function SetButtonTexture(button, kind, atlas, file)
	local useAtlas = atlas and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas)
	if kind == "Normal" then
		if useAtlas then
			button:SetNormalAtlas(atlas)
		else
			button:SetNormalTexture(file)
		end
	elseif kind == "Pushed" then
		if useAtlas then
			button:SetPushedAtlas(atlas)
		else
			button:SetPushedTexture(file)
		end
	elseif kind == "Highlight" then
		if useAtlas then
			button:SetHighlightAtlas(atlas, "ADD")
		else
			button:SetHighlightTexture(file, "ADD")
		end
	end
end

local function FormatTimeLeft(seconds)
	if seconds <= 0 then
		return ""
	elseif seconds >= 60 then
		return ("%dm"):format(math.ceil(seconds / 60))
	end
	return ("%ds"):format(math.ceil(seconds))
end

local function ClearRollCounts(bar)
	for _, key in ipairs(ROLL_KEYS) do
		wipe(bar.voters[key])
		local btn = bar.buttons[key]
		if btn and btn.Count then
			btn.Count:SetText("")
		end
	end
	wipe(bar.chatVoters)
	bar.hasHistory = false
end

local function UpdateButtonCount(bar, key)
	local btn = bar.buttons[key]
	if not btn or not btn.Count then
		return
	end
	local count = #bar.voters[key]
	btn.Count:SetText(count > 0 and tostring(count) or "")
end

local function RefreshBarUpgrade(bar)
	if not bar.UpgradeArrow then
		return
	end
	if not (LootRoll.db.showUpgrade and bar.link and ns.RewardComparisonState and ns.SetItemComparisonArrow) then
		bar.UpgradeArrow:Hide()
		return
	end
	local link = bar.link
	local state = ns.RewardComparisonState(link, function()
		if bar:IsShown() and bar.link == link then
			RefreshBarUpgrade(bar)
		end
	end)
	ns.SetItemComparisonArrow(bar.UpgradeArrow, state, 0.75)
end

---------------------------------------------------------------------------
-- Chat roll parsing (fallback for dungeon trash / world drops without C_LootHistory)
---------------------------------------------------------------------------

local function BuildChatRollPatterns()
	if P.chatRollPatterns then
		return P.chatRollPatterns
	end
	P.chatRollPatterns = {}
	local FormatToPattern = ns.FormatToPattern
	if not FormatToPattern then
		return P.chatRollPatterns
	end
	local defs = {
		{ _G.LOOT_ROLL_NEED, "need", false },
		{ _G.LOOT_ROLL_NEED_SELF, "need", true },
		{ _G.LOOT_ROLL_GREED, "greed", false },
		{ _G.LOOT_ROLL_GREED_SELF, "greed", true },
		{ _G.LOOT_ROLL_TRANSMOG, "transmog", false },
		{ _G.LOOT_ROLL_TRANSMOG_SELF, "transmog", true },
		{ _G.LOOT_ROLL_DISENCHANT, "disenchant", false },
		{ _G.LOOT_ROLL_DISENCHANT_SELF, "disenchant", true },
		{ _G.LOOT_ROLL_PASSED_AUTO, "pass", false },
		{ _G.LOOT_ROLL_PASSED_AUTO_FEMALE, "pass", false },
		{ _G.LOOT_ROLL_PASSED_SELF_AUTO, "pass", true },
		{ _G.LOOT_ROLL_PASSED, "pass", false },
		{ _G.LOOT_ROLL_PASSED_SELF, "pass", true },
	}
	for _, def in ipairs(defs) do
		local fmt = def[1]
		if type(fmt) == "string" and fmt ~= "" then
			local compiled = FormatToPattern(fmt, true)
			if compiled and compiled.pattern then
				P.chatRollPatterns[#P.chatRollPatterns + 1] = {
					pattern = compiled.pattern,
					order = compiled.order,
					rollKey = def[2],
					isSelf = def[3],
				}
			end
		end
	end
	return P.chatRollPatterns
end

local function ParseChatRoll(text)
	if type(text) ~= "string" or ns.Secret(text) then
		return nil
	end
	for _, entry in ipairs(BuildChatRollPatterns()) do
		local captures = { text:match(entry.pattern) }
		if captures[1] then
			local args = {}
			for i, value in ipairs(captures) do
				args[entry.order[i]] = value
			end
			local player, link
			if entry.isSelf then
				player = UnitName("player")
				link = args[1]
			else
				player = args[1]
				link = args[2]
			end
			if link and link:find("|Hitem:", 1, true) then
				return entry.rollKey, player, link
			end
		end
	end
end

local function ApplyChatVoters(bar)
	for _, key in ipairs(ROLL_KEYS) do
		wipe(bar.voters[key])
	end
	for player, key in pairs(bar.chatVoters) do
		local list = bar.voters[key]
		if list then
			list[#list + 1] = player
		end
	end
	for _, key in ipairs(ROLL_KEYS) do
		table.sort(bar.voters[key])
		UpdateButtonCount(bar, key)
	end
end

---------------------------------------------------------------------------
-- Roll button configuration & bar layout
---------------------------------------------------------------------------
local function SetButtonEnabled(button, enabled, reason)
	button.reason = not enabled and reason or nil
	local tex = button:GetNormalTexture()
	if enabled then
		button:Enable()
		button:SetAlpha(1)
		if tex and tex.SetDesaturated then
			tex:SetDesaturated(false)
		end
	else
		button:Disable()
		button:SetAlpha(0.35)
		if tex and tex.SetDesaturated then
			tex:SetDesaturated(true)
		end
	end
end

local function PositionBarControls(bar)
	local prev = bar.IconButton
	local order = {
		bar.buttons.need,
		bar.showTransmog and bar.buttons.transmog or bar.buttons.greed,
		bar.showDisenchant and bar.buttons.disenchant or nil,
		bar.buttons.pass,
	}
	bar.buttons.greed:SetShown(not bar.showTransmog)
	bar.buttons.transmog:SetShown(bar.showTransmog)
	bar.buttons.disenchant:SetShown(bar.showDisenchant)
	for index, btn in ipairs(order) do
		btn:ClearAllPoints()
		local xOff = index == 1 and 5 or 1
		local yOff = btn.yOffset or 0
		btn:SetPoint("LEFT", prev, "RIGHT", xOff, yOff)
		prev = btn
	end
	bar.BindText:ClearAllPoints()
	bar.BindText:SetPoint("LEFT", prev, "RIGHT", 4, 0)
end

---------------------------------------------------------------------------
-- Tooltips and clicks
---------------------------------------------------------------------------
local function ShowRollButtonTooltip(button)
	local bar = button.bar
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	if GameTooltip_SetTitle then
		GameTooltip_SetTitle(GameTooltip, button.tooltipText)
	else
		GameTooltip:SetText(button.tooltipText)
	end
	if not button:IsEnabled() and button.reason and button.reason ~= "" then
		GameTooltip:AddLine(button.reason, 1, 0.2, 0.2, true)
	end
	local voters = bar.voters[button.rollKey]
	if voters and #voters > 0 then
		for _, line in ipairs(voters) do
			GameTooltip:AddLine(line, 1, 1, 1)
		end
	end
	if button:IsEnabled() and button.rollType ~= 0 and bar.bop then
		GameTooltip:AddLine(" ")
		if GameTooltip_AddInstructionLine then
			GameTooltip_AddInstructionLine(GameTooltip, L.LOOTROLL_SHIFT_HINT)
		else
			GameTooltip:AddLine(L.LOOTROLL_SHIFT_HINT, 0, 1, 0)
		end
	end
	GameTooltip:Show()
end

local function HideTooltip()
	GameTooltip:Hide()
end

local OnIconUpdate

local function ShowItemTooltip(iconBtn)
	local bar = iconBtn.bar
	if not (bar.rollID or bar.link) then
		return
	end
	GameTooltip:SetOwner(iconBtn, "ANCHOR_TOPLEFT")
	if bar.rollID and not bar.preview and GameTooltip.SetLootRollItem then
		GameTooltip:SetLootRollItem(bar.rollID)
	elseif bar.link then
		GameTooltip:SetHyperlink(bar.link)
	end
	if IsShiftKeyDown() and GameTooltip_ShowCompareItem then
		GameTooltip_ShowCompareItem()
	end
	if IsModifiedClick("DRESSUP") and ShowInspectCursor then
		ShowInspectCursor()
	elseif ResetCursor then
		ResetCursor()
	end
	GameTooltip:Show()
	ns.SetUpdate(iconBtn, "LootRoll: item tooltip", OnIconUpdate)
end

local function HideItemTooltip(iconBtn)
	ns.SetUpdate(iconBtn, "LootRoll: item tooltip", nil)
	GameTooltip:Hide()
	if ResetCursor then
		ResetCursor()
	end
end

OnIconUpdate = function(iconBtn)
	if GameTooltip:IsOwned(iconBtn) then
		if IsShiftKeyDown() and GameTooltip_ShowCompareItem then
			GameTooltip_ShowCompareItem()
		end
		if CursorOnUpdate then
			CursorOnUpdate(iconBtn)
		end
	else
		ns.SetUpdate(iconBtn, "LootRoll: item tooltip", nil)
	end
end

local function OnIconClick(iconBtn)
	local bar = iconBtn.bar
	local link = bar.link or (bar.rollID and not bar.preview and GetLootRollItemLink(bar.rollID))
	if link and HandleModifiedItemClick then
		HandleModifiedItemClick(link)
	end
end

local function RemoveBar(bar)
	if bar.rollID and activeByRollID[bar.rollID] == bar then
		activeByRollID[bar.rollID] = nil
	end
	bar.rollID = nil
	bar.duration = nil
	bar.link = nil
	bar.itemID = nil
	bar.bop = nil
	bar.preview = nil
	bar.previewLeft = nil
	if bar.IconButton then
		ns.SetUpdate(bar.IconButton, "LootRoll: item tooltip", nil)
	end
	bar:Hide()
	for i = #activeBars, 1, -1 do
		if activeBars[i] == bar then
			table.remove(activeBars, i)
			break
		end
	end
	-- Keep previewActive in sync if the user manually dismissed the last preview bar.
	if P.previewActive then
		local anyPreview = false
		for _, entry in ipairs(activeBars) do
			if entry.preview then
				anyPreview = true
				break
			end
		end
		if not anyPreview then
			P.previewActive = false
		end
	end
	P.LayoutBars()
	P.RefreshTimerLoop()
end

local function OnRollButtonClick(button)
	local bar = button.bar
	if bar.preview then
		RemoveBar(bar)
		return
	end
	if not bar.rollID then
		return
	end
	if IsShiftKeyDown() and button.rollType ~= 0 and ConfirmLootRoll then
		ConfirmLootRoll(bar.rollID, button.rollType)
	elseif RollOnLoot then
		RollOnLoot(bar.rollID, button.rollType)
	end
end

---------------------------------------------------------------------------
-- Automatic Greed on gear (BoP and BoE) that is worse than what is worn
---------------------------------------------------------------------------
local GREED = 2
local AUTO_GREED_TRIES = 3
local autoGreeded = {}

-- "greed" for an item with a Greed option and a rating below the worn item it would replace, "wait" while the
-- rating loads (nil), otherwise nil. `rating` is ns.ItemLinkRating: a number, false (never compared) or nil.
local function AutoGreedDecision(canGreed, rating)
	if not canGreed then
		return nil
	end
	if rating == nil then
		return "wait"
	end
	if type(rating) == "number" and rating < -0.01 then
		return "greed"
	end
end

local function TryAutoGreed(rollID, tries)
	if not LootRoll.db.autoGreedWorseBoP or not activeByRollID[rollID] or cancelledRolls[rollID]
		or autoGreeded[rollID] or not ns.ItemLinkRating then
		return
	end
	local _, _, _, _, bop, _, canGreed = GetLootRollItemInfo(rollID)
	local rollFunc = bop and ConfirmLootRoll or RollOnLoot
	if not rollFunc then
		return
	end
	local link = GetLootRollItemLink(rollID)
	local decision = AutoGreedDecision(canGreed, ns.ItemLinkRating(link))
	if decision == "greed" then
		autoGreeded[rollID] = true
		-- BoP: confirm directly, as Shift-click does, so no bind dialog appears; BoE: regular RollOnLoot.
		rollFunc(rollID, GREED)
		ns.Print(L.LOOTROLL_AUTO_GREED_DONE, link)
	elseif decision == "wait" and (tries or 0) < AUTO_GREED_TRIES then
		ns.After("LootRoll: auto greed", 1, function()
			TryAutoGreed(rollID, (tries or 0) + 1)
		end)
	end
end

---------------------------------------------------------------------------
-- Bar creation
---------------------------------------------------------------------------
local function CreateRollButton(parent, bar, rollKey, rollType, tooltipText, atlasPrefix, filePrefix, yOffset)
	local btn = CreateFrame("Button", nil, parent)
	btn:SetSize(24, 24)
	SetButtonTexture(btn, "Normal", atlasPrefix and (atlasPrefix .. "-up"), filePrefix .. "-Up")
	SetButtonTexture(btn, "Pushed", atlasPrefix and (atlasPrefix .. "-down"), filePrefix .. "-Down")
	SetButtonTexture(btn, "Highlight", atlasPrefix and (atlasPrefix .. "-highlight"), filePrefix .. "-Highlight")
	btn.bar = bar
	btn.rollKey = rollKey
	btn.rollType = rollType
	btn.tooltipText = tooltipText
	btn.yOffset = yOffset or 0
	btn:SetMotionScriptsWhileDisabled(true)
	btn:SetScript("OnEnter", ns.Measured("LootRoll: button tooltip", ShowRollButtonTooltip))
	btn:SetScript("OnLeave", HideTooltip)
	btn:SetScript("OnClick", ns.Measured("LootRoll: roll click", OnRollButtonClick))

	local count = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmallOutline")
	count:SetPoint("CENTER", 0, rollType == 2 and 1 or rollType == 0 and -1 or 0)
	btn.Count = count
	return btn
end

local function CreateRollBar()
	local bar = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
	bar:SetFrameStrata("DIALOG")
	bar:SetBackdrop(BAR_BACKDROP)
	bar:SetBackdropColor(0.06, 0.07, 0.10, 0.92)
	bar:Hide()

	-- Subtle vertical gloss matching the compact bar look.
	local sheen = bar:CreateTexture(nil, "BORDER")
	sheen:SetPoint("TOPLEFT", 3, -3)
	sheen:SetPoint("BOTTOMRIGHT", -3, 3)
	sheen:SetColorTexture(1, 1, 1, 1)
	sheen:SetBlendMode("ADD")
	if sheen.SetGradient and CreateColor then
		sheen:SetGradient("VERTICAL", CreateColor(0.08, 0.08, 0.08, 0), CreateColor(0.24, 0.24, 0.24, 0.32))
	end

	-- Item icon button on the left.
	local iconBtn = CreateFrame("Button", nil, bar)
	iconBtn:SetPoint("LEFT", 4, 0)
	iconBtn:SetSize(24, 24)
	iconBtn:SetFrameLevel(bar:GetFrameLevel() + 3)
	iconBtn.bar = bar
	iconBtn:SetHighlightTexture([[Interface\Buttons\ButtonHilight-Square]], "ADD")
	iconBtn:SetScript("OnEnter", ns.Measured("LootRoll: item tooltip", ShowItemTooltip))
	iconBtn:SetScript("OnLeave", HideItemTooltip)
	iconBtn:SetScript("OnClick", ns.Measured("LootRoll: item click", OnIconClick))

	local iconTex = iconBtn:CreateTexture(nil, "ARTWORK")
	iconTex:SetAllPoints()
	iconTex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	bar.Icon = iconTex

	local iconBorder = CreateFrame("Frame", nil, iconBtn, "BackdropTemplate")
	iconBorder:SetPoint("TOPLEFT", -2, 2)
	iconBorder:SetPoint("BOTTOMRIGHT", 2, -2)
	iconBorder:SetBackdrop(ICON_BACKDROP)
	bar.IconBorder = iconBorder

	local stackText = iconBtn:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
	stackText:SetPoint("BOTTOMRIGHT", -1, 1)
	stackText:SetJustifyH("RIGHT")
	bar.StackCount = stackText

	local arrow = iconBtn:CreateTexture(nil, "OVERLAY", nil, 2)
	arrow:SetAtlas("bags-greenarrow", true)
	arrow:SetPoint("TOPLEFT", -2, 2)
	arrow:Hide()
	bar.UpgradeArrow = arrow
	bar.IconButton = iconBtn

	-- Timer status bar spanning the area to the right of the icon.
	local status = CreateFrame("StatusBar", nil, bar)
	status:SetPoint("TOPLEFT", iconBtn, "TOPRIGHT", 1, -1)
	status:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -3, 3)
	status:SetFrameLevel(bar:GetFrameLevel() + 1)
	status:SetStatusBarTexture([[Interface\TargetingFrame\UI-StatusBar]])
	status:SetStatusBarColor(0.8, 0.8, 0.8, 0.65)
	bar.Status = status

	-- Dark bottom gradient overlay over the status bar (replaces DarkBottom.tga).
	local shade = status:CreateTexture(nil, "ARTWORK")
	shade:SetAllPoints()
	shade:SetColorTexture(0, 0, 0, 1)
	if shade.SetGradient and CreateColor then
		shade:SetGradient("VERTICAL", CreateColor(0, 0, 0, 0.45), CreateColor(0, 0, 0, 0))
	end

	local spark = status:CreateTexture(nil, "OVERLAY")
	spark:SetSize(14, LootRoll.db.height + 6)
	spark:SetTexture([[Interface\CastingBar\UI-CastingBar-Spark]])
	spark:SetBlendMode("ADD")
	bar.Spark = spark

	-- Overlay container above the status bar for buttons and labels.
	local content = CreateFrame("Frame", nil, bar)
	content:SetAllPoints()
	content:SetFrameLevel(bar:GetFrameLevel() + 2)
	bar.Content = content

	bar.buttons = {
		need = CreateRollButton(content, bar, "need", 1, NEED, "lootroll-toast-icon-need", [[Interface\Buttons\UI-GroupLoot-Dice]], 0),
		greed = CreateRollButton(content, bar, "greed", 2, GREED, "lootroll-toast-icon-greed", [[Interface\Buttons\UI-GroupLoot-Coin]], -1),
		transmog = CreateRollButton(content, bar, "transmog", 4, TRANSMOGRIFICATION or GREED, "lootroll-toast-icon-transmog", [[Interface\Buttons\UI-GroupLoot-Coin]], -1),
		disenchant = CreateRollButton(content, bar, "disenchant", 3, ROLL_DISENCHANT or "Disenchant", nil, [[Interface\Buttons\UI-GroupLoot-DE]], 0),
		pass = CreateRollButton(content, bar, "pass", 0, PASS, "lootroll-toast-icon-pass", [[Interface\Buttons\UI-GroupLoot-Pass]], 1),
	}

	local bind = content:CreateFontString(nil, "OVERLAY")
	bind:SetFont(ns.GetFontFace and ns.GetFontFace() or [[Fonts\FRIZQT__.TTF]], 11, "OUTLINE")
	bar.BindText = bind

	local timeText = content:CreateFontString(nil, "OVERLAY")
	timeText:SetFont(ns.GetFontFace and ns.GetFontFace() or [[Fonts\FRIZQT__.TTF]], 10, "OUTLINE")
	timeText:SetPoint("RIGHT", bar, "RIGHT", -6, 0)
	timeText:SetJustifyH("RIGHT")
	timeText:SetTextColor(0.85, 0.85, 0.85)
	bar.TimeText = timeText

	local name = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	name:SetPoint("LEFT", bind, "RIGHT", 4, 0)
	name:SetPoint("RIGHT", timeText, "LEFT", -4, 0)
	name:SetHeight(16)
	name:SetJustifyH("LEFT")
	name:SetWordWrap(false)
	bar.ItemName = name

	bar.voters = {}
	for _, key in ipairs(ROLL_KEYS) do
		bar.voters[key] = {}
	end
	bar.chatVoters = {}
	bar.showTransmog = false
	bar.showDisenchant = false

	P.ApplySingleBarSize(bar)
	barPool[#barPool + 1] = bar
	return bar
end

local function AcquireBar()
	for _, bar in ipairs(barPool) do
		if not bar:IsShown() then
			return bar
		end
	end
	return CreateRollBar()
end

-- For the LootRoll*.lua files loaded after this one.
P.AcquireBar = AcquireBar
P.AutoGreedDecision = AutoGreedDecision
P.autoGreeded = autoGreeded
P.ApplyChatVoters = ApplyChatVoters
P.BAR_GAP = BAR_GAP
P.ClearRollCounts = ClearRollCounts
P.DEFAULT_ANCHOR = DEFAULT_ANCHOR
P.FormatTimeLeft = FormatTimeLeft
P.ItemIDOfLink = ItemIDOfLink
P.ParseChatRoll = ParseChatRoll
P.PositionBarControls = PositionBarControls
P.QualityColor = QualityColor
P.ROLL_KEYS = ROLL_KEYS
P.RefreshBarUpgrade = RefreshBarUpgrade
P.RemoveBar = RemoveBar
P.RollKeyForState = RollKeyForState
P.SetButtonEnabled = SetButtonEnabled
P.TryAutoGreed = TryAutoGreed
P.UpdateButtonCount = UpdateButtonCount
P.activeBars = activeBars
P.activeByRollID = activeByRollID
P.barPool = barPool
P.cancelledRolls = cancelledRolls
