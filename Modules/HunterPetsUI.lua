-- HunterPets: compact mobile stable view window (analog to BankView, /fp stall),
-- direct options menu, and CharacterFrame quick button for Hunters.
local _, ns = ...
local L = ns.L
local HunterPets = ns:GetModule("HunterPets")
local P = ns.HunterPetsPrivate

local IsHunter, SpellLabel = P.IsHunter, P.SpellLabel

local HUNTER_ICON = [[Interface\Icons\ClassIcon_Hunter]]
local WINDOW_WIDTH = 356
local HEADER_HEIGHT = 82
local ROW_HEIGHT = 60
local ROW_GAP = 6
local FOOTER_HEIGHT = 36
local MIN_WINDOW_HEIGHT = 240

local window
local charButton
local ownerButton

local function HideOwnedTooltip(frame)
	if GameTooltip and GameTooltip:GetOwner() == frame then
		GameTooltip_Hide()
	end
end

---------------------------------------------------------------------------
-- Direct options menu (ordered via ns.AddSortedMenuEntries)
---------------------------------------------------------------------------
local function OpenOptionsMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(L.HUNTERPETS_TITLE)
		ns.AddSortedMenuEntries(root, function(menu)
			ns.CreateOptionCheckbox(menu, L.HUNTERPETS_TOOLTIP_OPT, "HunterPets", "tooltipRadar", L.HUNTERPETS_TOOLTIP_OPT_DESC)
			ns.CreateOptionCheckbox(menu, L.HUNTERPETS_SHIFT_OPT, "HunterPets", "tooltipShiftOnly", L.HUNTERPETS_SHIFT_OPT_DESC)
			ns.CreateOptionCheckbox(menu, L.HUNTERPETS_RECORD_OPT, "HunterPets", "recordTames", L.HUNTERPETS_RECORD_OPT_DESC)
			ns.CreateOptionCheckbox(menu, L.HUNTERPETS_STABLE_BTN_OPT, "HunterPets", "stableButton", L.HUNTERPETS_STABLE_BTN_OPT_DESC)
			menu:CreateButton(L.HUNTERPETS_OPEN_SETTINGS, function()
				ns:OpenSettings(HunterPets)
			end)
		end)
	end)
end

---------------------------------------------------------------------------
-- Slot formatting & tooltip
---------------------------------------------------------------------------
local function SlotTitle(slotID)
	if slotID == 1 then
		return L.HUNTERPETS_SLOT_ACTIVE
	end
	return L.HUNTERPETS_SLOT_STABLED:format(slotID - 1)
end

local function FormatLevelFamily(pet)
	if pet.level and pet.familyName then
		return L.HUNTERPETS_LEVEL_FAMILY:format(pet.level, pet.familyName)
	elseif pet.level then
		return L.HUNTERPETS_LEVEL_ONLY:format(pet.level)
	elseif pet.familyName then
		return pet.familyName
	end
	return ""
end

local function FormatLoyalty(pet)
	if pet.loyaltyName and pet.loyaltyLevel then
		return L.HUNTERPETS_LOYALTY_FULL:format(pet.loyaltyName, pet.loyaltyLevel)
	elseif pet.loyaltyName then
		return pet.loyaltyName
	elseif pet.loyaltyLevel then
		return L.HUNTERPETS_LOYALTY_LEVEL:format(pet.loyaltyLevel)
	end
	return nil
end

local function FormatSubLine(pet)
	local parts = {}
	local loyalty = FormatLoyalty(pet)
	if loyalty then
		parts[#parts + 1] = loyalty
	end
	if type(pet.foodTypes) == "table" and #pet.foodTypes > 0 then
		parts[#parts + 1] = table.concat(pet.foodTypes, ", ")
	end
	return table.concat(parts, " · ")
end

local function ShowRowTooltip(row)
	local pet = row.petData
	if not pet then
		return
	end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	if pet.name then
		GameTooltip:SetText(pet.name, 1, 0.82, 0)
		GameTooltip:AddLine(SlotTitle(pet.slotID), 0.7, 0.7, 0.7)
		local lf = FormatLevelFamily(pet)
		if lf ~= "" then
			GameTooltip:AddLine(lf, 1, 1, 1)
		end
		local loyalty = FormatLoyalty(pet)
		if loyalty then
			GameTooltip:AddLine(loyalty, 0.85, 0.85, 0.85)
		end
		if type(pet.foodTypes) == "table" and #pet.foodTypes > 0 then
			GameTooltip:AddLine(L.HUNTERPETS_DIET:format(table.concat(pet.foodTypes, ", ")), 0.85, 0.85, 0.85, true)
		end
		if pet.experienceNeeded and pet.experienceNeeded > 0 then
			local xp = pet.experience or 0
			local pct = math.floor(xp / pet.experienceNeeded * 100 + 0.5)
			GameTooltip:AddLine(L.HUNTERPETS_XP:format(xp, pet.experienceNeeded, pct), 0.75, 0.85, 1)
		end
		if type(pet.petAbilities) == "table" and #pet.petAbilities > 0 then
			GameTooltip:AddLine(" ")
			GameTooltip:AddLine(L.HUNTERPETS_TOOLTIP_HEADER, 1, 0.82, 0)
			for _, spellID in ipairs(pet.petAbilities) do
				local label = SpellLabel(spellID)
				GameTooltip:AddLine("  " .. label, 0.9, 0.9, 0.9)
			end
		end
	else
		GameTooltip:SetText(SlotTitle(pet.slotID), 1, 0.82, 0)
		GameTooltip:AddLine(pet.unlocked and L.HUNTERPETS_SLOT_EMPTY or L.HUNTERPETS_SLOT_LOCKED, 0.7, 0.7, 0.7)
	end
	GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Compact Stable View window
---------------------------------------------------------------------------
local function CreateRow(parent, index)
	local row = CreateFrame("Button", nil, parent)
	row:SetHeight(ROW_HEIGHT)
	row:SetPoint("TOPLEFT", parent, "TOPLEFT", 14, -(HEADER_HEIGHT + (index - 1) * (ROW_HEIGHT + ROW_GAP)))
	row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -14, -(HEADER_HEIGHT + (index - 1) * (ROW_HEIGHT + ROW_GAP)))

	local bg = row:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.08, 0.08, 0.1, 0.55)
	row.Bg = bg

	local border = ns.CreatePixelBorder and ns.CreatePixelBorder(row, row, 1)
	if border and border.SetColor then
		border:SetColor(0.35, 0.3, 0.22, 0.7)
	end
	row.Border = border

	local iconHolder = CreateFrame("Frame", nil, row)
	iconHolder:SetSize(40, 40)
	iconHolder:SetPoint("LEFT", 10, 0)

	local icon = iconHolder:CreateTexture(nil, "ARTWORK")
	icon:SetSize(34, 34)
	icon:SetPoint("CENTER")
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	row.Icon = icon

	local generic = iconHolder:CreateTexture(nil, "ARTWORK")
	generic:SetPoint("CENTER")
	generic:SetAtlas("ui-stables-pet-icon-unlocked", true)
	generic:SetScale(0.75)
	generic:Hide()
	row.GenericIcon = generic

	local frameTex = iconHolder:CreateTexture(nil, "OVERLAY")
	frameTex:SetPoint("CENTER")
	frameTex:SetScale(0.8)
	row.FrameTex = frameTex

	local lockIcon = iconHolder:CreateTexture(nil, "OVERLAY", nil, 2)
	lockIcon:SetPoint("CENTER")
	lockIcon:SetAtlas("AdventureMapIcon-Lock", true)
	lockIcon:SetScale(0.55)
	lockIcon:Hide()
	row.LockIcon = lockIcon

	local badge = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	badge:SetPoint("TOPLEFT", iconHolder, "TOPRIGHT", 10, -1)
	badge:SetTextColor(0.75, 0.75, 0.75)
	row.Badge = badge

	local levelText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	levelText:SetPoint("TOPRIGHT", row, "TOPRIGHT", -10, -10)
	levelText:SetJustifyH("RIGHT")
	row.LevelText = levelText

	local nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	nameText:SetPoint("TOPLEFT", badge, "BOTTOMLEFT", 0, -2)
	nameText:SetPoint("RIGHT", levelText, "LEFT", -8, 0)
	nameText:SetJustifyH("LEFT")
	nameText:SetWordWrap(false)
	row.NameText = nameText

	local subText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	subText:SetPoint("TOPLEFT", nameText, "BOTTOMLEFT", 0, -2)
	subText:SetPoint("RIGHT", row, "RIGHT", -10, 0)
	subText:SetJustifyH("LEFT")
	subText:SetWordWrap(false)
	subText:SetTextColor(0.75, 0.75, 0.75)
	row.SubText = subText

	row:SetHighlightTexture([[Interface\Buttons\UI-Listbox-Highlight2]], "ADD")
	local hl = row:GetHighlightTexture()
	if hl then
		hl:SetAlpha(0.25)
	end

	row:SetScript("OnEnter", ns.Measured("HunterPets: Row tooltip", ShowRowTooltip))
	row:SetScript("OnLeave", HideOwnedTooltip)
	row:HookScript("OnHide", HideOwnedTooltip)
	return row
end

local function ApplyRow(row, entry)
	row.petData = entry
	local isCurrent = entry.slotID == 1
	local unlocked = entry.unlocked ~= false
	row.Badge:SetText(SlotTitle(entry.slotID))

	if isCurrent then
		row.FrameTex:SetAtlas("ui-stables-pet-frame-current", true)
	elseif unlocked then
		row.FrameTex:SetAtlas("ui-stables-pet-frame-stabled", true)
	else
		row.FrameTex:SetAtlas("ui-stables-pet-frame-locked", true)
	end

	if entry.name then
		row.Icon:SetTexture(entry.icon or HUNTER_ICON)
		row.Icon:Show()
		row.GenericIcon:Hide()
		row.LockIcon:Hide()
		row.NameText:SetText(entry.name)
		row.NameText:SetTextColor(isCurrent and 1 or 0.95, isCurrent and 0.82 or 0.95, isCurrent and 0 or 0.95)
		row.LevelText:SetText(FormatLevelFamily(entry))
		row.SubText:SetText(FormatSubLine(entry))
	else
		row.Icon:Hide()
		row.GenericIcon:SetShown(unlocked)
		row.LockIcon:SetShown(not unlocked)
		row.NameText:SetText(unlocked and L.HUNTERPETS_SLOT_EMPTY or L.HUNTERPETS_SLOT_LOCKED)
		row.NameText:SetTextColor(0.6, 0.6, 0.6)
		row.LevelText:SetText("")
		row.SubText:SetText("")
	end
	row:Show()
end

local function RefreshStableWindow()
	if not window then
		return
	end
	local snapshot = HunterPets.cdb and HunterPets.cdb.stable
	if type(snapshot) ~= "table" or type(snapshot.slots) ~= "table" then
		for _, row in ipairs(window.Rows) do
			row:Hide()
		end
		window.Summary:SetText("")
		window.Empty:SetText(L.HUNTERPETS_STABLE_EMPTY)
		window.Empty:Show()
		window.Updated:SetText("")
		window:SetHeight(MIN_WINDOW_HEIGHT)
		return
	end

	window.Empty:Hide()
	local totalSlots = ns.Number(snapshot.totalSlots, #snapshot.slots) or #snapshot.slots
	if totalSlots < 1 then
		totalSlots = #snapshot.slots
	end
	local unlocked = ns.Number(snapshot.unlockedSlots, 0) or 0
	local maxSlots = ns.Number(snapshot.maxSlots, math.max(0, totalSlots - 1)) or math.max(0, totalSlots - 1)
	local occupiedStabled = 0
	for slot = 1, totalSlots do
		local entry = snapshot.slots[slot] or { slotID = slot, unlocked = slot == 1 or (slot - 1) <= unlocked }
		if slot > 1 and entry.name then
			occupiedStabled = occupiedStabled + 1
		end
		local row = window.Rows[slot]
		if not row then
			row = CreateRow(window, slot)
			window.Rows[slot] = row
		end
		ApplyRow(row, entry)
	end
	for slot = totalSlots + 1, #window.Rows do
		window.Rows[slot]:Hide()
	end

	window.Summary:SetText(L.HUNTERPETS_STABLE_SUMMARY:format(occupiedStabled, unlocked, maxSlots))
	if snapshot.updated and snapshot.updated > 0 then
		window.Updated:SetText(L.HUNTERPETS_STABLE_UPDATED:format(date(L.BANKVIEW_DATE or "%d.%m. %H:%M", snapshot.updated)))
	else
		window.Updated:SetText("")
	end
	local neededHeight = HEADER_HEIGHT + totalSlots * (ROW_HEIGHT + ROW_GAP) + FOOTER_HEIGHT
	window:SetHeight(math.max(MIN_WINDOW_HEIGHT, neededHeight))
end
P.RefreshStableWindow = RefreshStableWindow

local function CreateStableWindow()
	window = CreateFrame("Frame", "ForeverPlusStableView", UIParent, "PortraitFrameTemplate")
	window:Hide()
	window:SetSize(WINDOW_WIDTH, MIN_WINDOW_HEIGHT)
	window:SetFrameStrata("DIALOG")
	window:SetToplevel(true)
	window:SetClampedToScreen(true)
	window:EnableMouse(true)
	window:SetTitle(L.HUNTERPETS_STABLE_TITLE)
	window:SetPortraitToAsset(HUNTER_ICON)
	window.CloseButton:SetScript("OnClick", ns.Measured("HunterPets: Close stable", function()
		window:Hide()
	end))
	window.Rows = {}
	tinsert(UISpecialFrames, window:GetName())

	local bg = window:CreateTexture(nil, "BACKGROUND")
	bg:SetAtlas("ui-stables-footer-bg")
	bg:SetPoint("TOPLEFT", 4, -22)
	bg:SetPoint("BOTTOMRIGHT", -4, 4)

	local optBtn = CreateFrame("Button", nil, window)
	optBtn:SetSize(18, 18)
	optBtn:SetPoint("RIGHT", window.CloseButton, "LEFT", -2, 0)
	if window.TitleContainer and window.TitleContainer.GetFrameLevel then
		local titleLevel = ns.Number(window.TitleContainer:GetFrameLevel())
		if titleLevel then
			optBtn:SetFrameLevel(titleLevel + 2)
		end
	end
	optBtn:SetNormalTexture([[Interface\Buttons\UI-OptionsButton]])
	optBtn:SetHighlightTexture([[Interface\Buttons\ButtonHilight-Square]], "ADD")
	optBtn:SetScript("OnClick", ns.Measured("HunterPets: Options menu", function(self)
		OpenOptionsMenu(self)
	end))
	optBtn:SetScript("OnEnter", ns.Measured("HunterPets: Options tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText(L.HUNTERPETS_TITLE)
		GameTooltip:AddLine(L.HUNTERPETS_OPTIONS_HINT, 0.8, 0.8, 0.8, true)
		GameTooltip:Show()
	end))
	optBtn:SetScript("OnLeave", GameTooltip_Hide)
	window.OptionsButton = optBtn

	local summary = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	summary:SetPoint("TOPLEFT", window, "TOPLEFT", 18, -60)
	summary:SetPoint("TOPRIGHT", window, "TOPRIGHT", -18, -60)
	summary:SetJustifyH("LEFT")
	window.Summary = summary

	local empty = window:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	empty:SetPoint("TOP", window, "TOP", 0, -96)
	empty:SetWidth(WINDOW_WIDTH - 48)
	empty:SetJustifyH("CENTER")
	window.Empty = empty

	local updated = window:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	updated:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", 16, 10)
	window.Updated = updated

	window:HookScript("OnHide", ns.Measured("HunterPets: Hide stable", function()
		ownerButton = nil
	end))
	ns.HookSavedWindow(window)
end

local function ToggleStableWindow(button)
	if window and window:IsShown() then
		window:Hide()
		return
	end
	if not window then
		CreateStableWindow()
	end
	ownerButton = button
	if button and button:GetParent() then
		window:ClearAllPoints()
		window:SetPoint("TOPLEFT", button:GetParent(), "TOPRIGHT", 6, 0)
	elseif not window:GetPoint(1) then
		window:ClearAllPoints()
		window:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	end
	RefreshStableWindow()
	window:Show()
end
P.ToggleStableWindow = ToggleStableWindow
HunterPets.ToggleStable = ToggleStableWindow

local function HideStableWindow()
	if window and window:IsShown() then
		window:Hide()
	end
end
P.HideStableWindow = HideStableWindow

---------------------------------------------------------------------------
-- Direct CharacterFrame button for Hunters (analog to BankView bag button)
---------------------------------------------------------------------------
local function UpdateStableButton()
	if not charButton then
		return
	end
	local show = HunterPets.db and HunterPets.db.enabled and HunterPets.db.stableView
		and HunterPets.db.stableButton and IsHunter()
	charButton:SetShown(show and true or false)
end
P.UpdateStableButton = UpdateStableButton

local function InstallStableButton()
	local parent = _G.CharacterFrame
	if charButton or not parent or not parent.CloseButton then
		UpdateStableButton()
		return
	end
	charButton = CreateFrame("Button", "ForeverPlusStableButton", parent)
	charButton:SetSize(18, 18)
	charButton:SetPoint("RIGHT", parent.CloseButton, "LEFT", -2, 0)
	if parent.TitleContainer and parent.TitleContainer.GetFrameLevel then
		local titleLevel = ns.Number(parent.TitleContainer:GetFrameLevel())
		if titleLevel then
			charButton:SetFrameLevel(titleLevel + 2)
		end
	end
	local icon = charButton:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	icon:SetTexture(HUNTER_ICON)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	charButton:SetNormalTexture(icon)
	charButton:SetHighlightTexture([[Interface\Buttons\ButtonHilight-Square]], "ADD")
	charButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	charButton:SetScript("OnClick", ns.Measured("HunterPets: Character button", function(self, mouseButton)
		if mouseButton == "RightButton" then
			OpenOptionsMenu(self)
		else
			ToggleStableWindow(self)
		end
	end))
	charButton:SetScript("OnEnter", ns.Measured("HunterPets: Button tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText(L.HUNTERPETS_STABLE_TITLE)
		GameTooltip:AddLine(L.HUNTERPETS_BUTTON_HINT, 0.8, 0.8, 0.8, true)
		GameTooltip:Show()
	end))
	charButton:SetScript("OnLeave", GameTooltip_Hide)
	charButton:SetScript("OnHide", ns.Measured("HunterPets: Button hide", function(self)
		HideOwnedTooltip(self)
		if self == ownerButton and window and window:IsShown() then
			window:Hide()
		end
	end))
	UpdateStableButton()
end
P.InstallStableButton = InstallStableButton
