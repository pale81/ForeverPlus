-- Helpers: process bag items with Alt + right-click (disenchant, pick lock),
-- a button that opens lootable items, fishing by double right-click
-- and greyed out recipes that are already known.
local _, ns = ...
local P = {} -- shared with the Helpers*.lua files after this one in ForeverPlus.toc
ns.HelpersPrivate = P
local L = ns.L

local Helpers = ns:NewModule("Helpers", {
	title = L.HELPERS_TITLE,
	order = 4.8,
	defaults = {
		process = true,
		feedPet = true,
		openButton = true,
		openButtonMute = true,
		fishing = true,
		fishingJournal = true,
		fishingEquip = true,
		fishingRestore = true,
		fishingHideUI = false,
		fishingSound = false,
		fishingBear = true,
		fishingBearSound = true,
		knownRecipes = true,
	},
	charDefaults = { fishingWeapons = {} },
})

local function IsRed(color)
	return color and color.r and color.r > 0.9 and color.g < 0.2 and color.b < 0.2
end

local function TooltipLines(bag, slot)
	local data = C_TooltipInfo.GetBagItem(bag, slot)
	return data and data.lines or {}
end

-- Locked lockbox the player can open right now (no red requirement line).
local function IsOpenableLock(bag, slot)
	local locked = false
	for _, line in ipairs(TooltipLines(bag, slot)) do
		local text = line.leftText
		if text == LOCKED then
			locked = true
		elseif IsRed(line.leftColor) then
			return false
		end
	end
	return locked
end

---------------------------------------------------------------------------
-- Processing: Alt makes processable items glow, Alt + right-click processes
---------------------------------------------------------------------------
local DISENCHANT, PICK_LOCK, FEED_PET = 13262, 1804, 6991
local COLORS = {
	[DISENCHANT] = { 0.75, 0.35, 1 },
	[PICK_LOCK] = { 1, 0.85, 0.1 },
	[FEED_PET] = { 0.35, 1, 0.35 },
}
local NO_DISENCHANT = { INVTYPE_TABARD = true, INVTYPE_BODY = true }

local function Known(spellID)
	return IsPlayerSpell and IsPlayerSpell(spellID)
end

-- Spell that processes the item in this slot, if any.
local function ProcessSpell(bag, slot)
	local info = C_Container.GetContainerItemInfo(bag, slot)
	if not info or not info.hyperlink then
		return
	end
	local _, _, quality, _, _, _, _, _, equipLoc, _, _, classID = C_Item.GetItemInfo(info.hyperlink)
	if not quality then
		return
	end
	if Known(DISENCHANT) and (classID == Enum.ItemClass.Weapon or classID == Enum.ItemClass.Armor)
		and quality >= Enum.ItemQuality.Uncommon and quality <= Enum.ItemQuality.Epic and not NO_DISENCHANT[equipLoc] then
		return DISENCHANT
	end
	if Known(PICK_LOCK) and IsOpenableLock(bag, slot) then
		return PICK_LOCK
	end
	-- Food the current pet eats (hunters; the game itself knows its diet).
	if Helpers.db.feedPet and Known(FEED_PET) and C_PetInfo and C_PetInfo.CanPetEatItem and UnitExists("pet")
		and not UnitIsDead("pet") and not InCombatLockdown() and info.itemID and C_PetInfo.CanPetEatItem(info.itemID) then
		return FEED_PET
	end
end

local glows = {}

local function GetGlow(button)
	local glow = glows[button]
	if not glow then
		glow = button:CreateTexture(nil, "OVERLAY", nil, 6)
		glow:SetTexture([[Interface\Buttons\UI-ActionButton-Border]])
		glow:SetBlendMode("ADD")
		glow:SetPoint("CENTER")
		local size = ns.Number(button:GetWidth(), 37) * 1.8
		glow:SetSize(size, size)
		local pulse = glow:CreateAnimationGroup()
		pulse:SetLooping("BOUNCE")
		local fade = pulse:CreateAnimation("Alpha")
		fade:SetFromAlpha(1)
		fade:SetToAlpha(0.35)
		fade:SetDuration(0.6)
		glow.pulse = pulse
		glows[button] = glow
	end
	return glow
end

local function BagButtons()
	local list = {}
	local frames = { ContainerFrameCombinedBags }
	for _, frame in ipairs(ContainerFrameContainer and ContainerFrameContainer.ContainerFrames or {}) do
		frames[#frames + 1] = frame
	end
	for _, frame in ipairs(frames) do
		if frame and frame:IsShown() and frame.EnumerateValidItems then
			for _, button in frame:EnumerateValidItems() do
				list[#list + 1] = button
			end
		end
	end
	return list
end

local function HideGlows()
	for _, glow in pairs(glows) do
		glow.pulse:Stop()
		glow:Hide()
	end
end

local function ShowGlows()
	HideGlows()
	for _, button in ipairs(BagButtons()) do
		local spellID = ProcessSpell(button:GetBagID(), button:GetID())
		if spellID then
			local glow = GetGlow(button)
			glow:SetVertexColor(unpack(COLORS[spellID]))
			glow:Show()
			glow.pulse:Play()
		end
	end
end

-- One secure button laid over the hovered bag item while Alt is held.
local overlay, hovered

local function HideOverlay()
	if InCombatLockdown() then
		ns.RunOutOfCombat(function()
			if not (hovered and IsAltKeyDown()) then
				HideOverlay()
			end
		end)
		return
	end
	if overlay and overlay:IsShown() then
		overlay:ClearAllPoints()
		overlay:Hide()
	end
end

local function ShowOverlay(button)
	if InCombatLockdown() or not Helpers.db.process or not IsAltKeyDown() then
		return
	end
	local bag, slot = button:GetBagID(), button:GetID()
	local spellID = ProcessSpell(bag, slot)
	if not spellID then
		HideOverlay()
		return
	end
	overlay.bag, overlay.slot = bag, slot
	overlay:SetAttribute("spell", spellID)
	overlay:SetAttribute("target-bag", bag)
	overlay:SetAttribute("target-slot", slot)
	overlay:ClearAllPoints()
	overlay:SetAllPoints(button)
	overlay:SetFrameStrata("DIALOG")
	overlay:Show()
end

local function CreateOverlay()
	overlay = CreateFrame("Button", "ForeverPlusProcessButton", UIParent, "SecureActionButtonTemplate")
	overlay:RegisterForClicks("RightButtonUp")
	overlay:SetAttribute("type2", "spell")
	overlay:Hide()
	overlay:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetBagItem(self.bag, self.slot)
		GameTooltip:Show()
	end)
	overlay:SetScript("OnLeave", function()
		GameTooltip_Hide()
		hovered = nil
		HideOverlay()
	end)
	-- After processing the item may be gone; hide until the mouse enters again.
	overlay:HookScript("PostClick", ns.Measured("Helpers: hide open overlay", HideOverlay))
end

local hookedButtons = {}

local function HookBagButtons()
	for _, button in ipairs(BagButtons()) do
		if not hookedButtons[button] then
			hookedButtons[button] = true
			button:HookScript("OnEnter", ns.Measured("Helpers: bag button enter", function(self)
				hovered = self
				ShowOverlay(self)
			end))
			button:HookScript("OnLeave", function(self)
				if hovered == self and not (overlay and overlay:IsMouseOver()) then
					hovered = nil
				end
			end)
		end
	end
end

function Helpers:MODIFIER_STATE_CHANGED(_, key, down)
	if key ~= "LALT" and key ~= "RALT" then
		return
	end
	if down == 1 then
		HookBagButtons()
		ShowGlows()
		if hovered then
			ShowOverlay(hovered)
		end
	else
		HideGlows()
		HideOverlay()
	end
end

---------------------------------------------------------------------------
-- Button for lootable items and quests started by bag items.
---------------------------------------------------------------------------
local openButton
local openButtonPending, openButtonMuteTimer
local OPEN_BUTTON_MUTE_DURATION = 30 * 60

function Helpers.QuestForItem(bag, slot)
	if not C_Container.GetContainerItemQuestInfo then return end
	local quest = C_Container.GetContainerItemQuestInfo(bag, slot)
	local id = quest and ns.Number(quest.questID, 0) or 0
	return id > 0 and id or nil, quest and quest.isActive
end

local function FindLootable()
	local sawQuestItem = false
	for bag = 0, NUM_BAG_SLOTS or 4 do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local questID, active
			if info and not info.isLocked then
				questID, active = Helpers.QuestForItem(bag, slot)
				if questID then
					sawQuestItem = true
				end
			end
			local startsQuest = questID and not active and not C_QuestLog.IsOnQuest(questID)
				and not C_QuestLog.IsQuestFlaggedCompleted(questID)
			if info and not info.isLocked and (info.hasLoot or startsQuest) then
				local locked = false
				for _, line in ipairs(TooltipLines(bag, slot)) do
					if line.leftText == LOCKED then
						locked = true
						break
					end
				end
				if not locked then
					P.bagHasQuestItem = sawQuestItem
					return bag, slot, info
				end
			end
		end
	end
	P.bagHasQuestItem = sawQuestItem
end

local function UpdateOpenButton()
	openButtonPending = nil
	if InCombatLockdown() then
		return
	end
	local button = openButton
	local muteAction = Helpers.db.openButtonMute and "" or nil
	if button:GetAttribute("*type3") ~= muteAction then
		button:SetAttribute("*type3", muteAction)
	end
	local deadline = Helpers.cdb.openButtonMutedUntil
	local remaining = Helpers.db.openButtonMute and deadline and deadline - GetServerTime() or 0
	if remaining > 0 then
		if not openButtonMuteTimer then
			openButtonMuteTimer = ns.NewTimer("Helpers: open button mute", remaining, function()
				openButtonMuteTimer = nil
				UpdateOpenButton()
			end)
		end
	else
		Helpers.cdb.openButtonMutedUntil = nil
		if openButtonMuteTimer then
			openButtonMuteTimer:Cancel()
			openButtonMuteTimer = nil
		end
	end
	local bag, slot, info
	if Helpers.db.openButton and remaining <= 0 then
		bag, slot, info = FindLootable()
	else
		P.bagHasQuestItem = false
	end
	if not bag then
		local editMode = Helpers.db.openButton and ns:IsEditModeActive() or false
		if button.bag ~= nil or button.slot ~= nil then
			button.bag, button.slot, button.itemID, button.shownCount = nil, nil, nil, nil
			button:SetAttribute("macrotext", nil)
		end
		if editMode then
			ns.FrameActionButton(button)
			button.icon:SetTexture(134400)
			button.Count:SetText("")
			button:Show()
		elseif button:IsShown() then
			button:Hide()
		end
		return
	end
	local count = C_Item.GetItemCount(info.itemID)
	if button.bag == bag and button.slot == slot and button.itemID == info.itemID
		and button.shownCount == count and button:IsShown() then
		return
	end
	-- Same as the quest item button: refresh the frame and hide template art.
	ns.FrameActionButton(button)
	button.bag, button.slot, button.itemID, button.shownCount = bag, slot, info.itemID, count
	button:SetAttribute("macrotext", "/use " .. bag .. " " .. slot)
	button.icon:SetTexture(info.iconFileID)
	button.Count:SetText(count > 1 and count or "")
	button:Show()
end

local function QueueOpenButton()
	if not openButtonPending then
		openButtonPending = true
		ns.After("Helpers: open button", 0.05, UpdateOpenButton)
	end
end

local function CreateOpenButton()
	-- Keep combat visibility separate from whether the bags contain an item to open.
	local visibility = CreateFrame("Frame", nil, UIParent)
	RegisterStateDriver(visibility, "visibility", "[combat] hide; show")
	local button = CreateFrame("Button", "ForeverPlusOpenButton", visibility, "ActionButtonTemplate, SecureActionButtonTemplate")
	button:SetSize(36, 36)
	button:RegisterForClicks("AnyUp", "AnyDown")
	-- Use /use bag slot via macrotext instead of type="item": Blizzard's SECURE_ACTIONS.item
	-- passes nil from SecureCmdItemParse into C_Item.IsEquippableItem when a slot empties.
	button:SetAttribute("type", "macro")
	button:HookScript("PreClick", ns.Measured("Helpers: open button verify", function(self, mouseButton)
		if mouseButton == "MiddleButton" or InCombatLockdown() or not self.bag then
			return
		end
		local info = C_Container.GetContainerItemInfo(self.bag, self.slot)
		if not info or info.itemID ~= self.itemID or info.isLocked then
			UpdateOpenButton()
		end
	end))
	button:HookScript("PostClick", ns.Measured("Helpers: open button middle click", function(self, mouseButton, down)
		if mouseButton == "MiddleButton" and not down and self.bag and Helpers.db.openButtonMute and not InCombatLockdown() then
			Helpers.cdb.openButtonMutedUntil = GetServerTime() + OPEN_BUTTON_MUTE_DURATION
			GameTooltip:Hide()
			UpdateOpenButton()
		end
	end))
	button:SetScript("OnEnter", ns.Measured("Helpers: open button tooltip", function(self)
		if self.bag then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetBagItem(self.bag, self.slot)
			GameTooltip_AddInstructionLine(GameTooltip, L.HELPERS_OPEN_HINT)
			if Helpers.db.openButtonMute then
				GameTooltip:AddLine(L.HELPERS_OPEN_MUTE_HINT, 0.7, 0.7, 0.7)
			end
			GameTooltip:Show()
		end
	end))
	button:SetScript("OnLeave", GameTooltip_Hide)
	button:Hide()
	ns.FrameActionButton(button)
	openButton = button
	ns:RegisterEditFrame(button, "OpenButton", L.HELPERS_OPEN_BUTTON, { "CENTER", UIParent, "CENTER", 60, -180 }, UpdateOpenButton)
end

---------------------------------------------------------------------------
-- Angler mode activation Nat Pagle flash and sounds
---------------------------------------------------------------------------
local BEAR_ART = [[Interface\AddOns\ForeverPlus\Media\AnglerNatPagle.tga]]
local BEAR_MAX_ALPHA = 0.50
local BEAR_FADE_IN = 0.22
local BEAR_HOLD = 0.50
local BEAR_SHRINK = 0.88
local BEAR_TOTAL = BEAR_FADE_IN + BEAR_HOLD + BEAR_SHRINK
local BEAR_START_SCALE = 0.94
local BEAR_MIN_SCALE = 0.04
-- Verified Forever 1.60.1.71037 fishing cast and bobber splash FileDataIDs.
local BEAR_CAST_SOUNDS = { 3610663, 3610665 }
local BEAR_SPLASH_SOUNDS = { 569285, 568970, 569044 }
local BEAR_SPLASH_DELAY = 0.35
local bearFrame, bearElapsed, bearBaseSize
local bearSoundGen, bearCastIndex, bearSplashIndex = 0, 0, 0
local bearCastHandle, bearSplashHandle

local function StopAnglerBearSounds()
	bearSoundGen = bearSoundGen + 1
	if bearCastHandle then
		if StopSound then
			StopSound(bearCastHandle)
		end
		bearCastHandle = nil
	end
	if bearSplashHandle then
		if StopSound then
			StopSound(bearSplashHandle)
		end
		bearSplashHandle = nil
	end
end

local function PlayAnglerBearSounds()
	StopAnglerBearSounds()
	if not (Helpers.db and Helpers.db.fishingBearSound and PlaySoundFile) then
		return
	end
	local gen = bearSoundGen
	bearCastIndex = (bearCastIndex % #BEAR_CAST_SOUNDS) + 1
	local ok, handle = PlaySoundFile(BEAR_CAST_SOUNDS[bearCastIndex], "SFX")
	if ok and handle then
		bearCastHandle = handle
	end
	ns.After("Helpers: angler splash", BEAR_SPLASH_DELAY, function()
		if gen ~= bearSoundGen or not (Helpers.db and Helpers.db.fishingBearSound and PlaySoundFile) then
			return
		end
		bearSplashIndex = (bearSplashIndex % #BEAR_SPLASH_SOUNDS) + 1
		local splashOk, splashHandle = PlaySoundFile(BEAR_SPLASH_SOUNDS[bearSplashIndex], "SFX")
		if splashOk and splashHandle then
			bearSplashHandle = splashHandle
		end
	end)
end

local function BearSize()
	local width = ns.Number(UIParent and UIParent:GetWidth(), 1280)
	local height = ns.Number(UIParent and UIParent:GetHeight(), 720)
	local size = math.min(width, height) * 0.96
	return size > 0 and size or 720
end

local function ApplyAnglerBearFrame(t)
	local alpha, scale
	if t < BEAR_FADE_IN then
		local p = t / BEAR_FADE_IN
		local eased = 1 - (1 - p) * (1 - p)
		alpha = BEAR_MAX_ALPHA * eased
		scale = BEAR_START_SCALE + (1 - BEAR_START_SCALE) * eased
	elseif t < BEAR_FADE_IN + BEAR_HOLD then
		alpha = BEAR_MAX_ALPHA
		scale = 1
	else
		local p = (t - BEAR_FADE_IN - BEAR_HOLD) / BEAR_SHRINK
		if p > 1 then
			p = 1
		end
		local eased = p * p * (0.4 + 0.6 * p)
		scale = 1 - (1 - BEAR_MIN_SCALE) * eased
		alpha = BEAR_MAX_ALPHA * (1 - p * p)
	end
	local size = bearBaseSize * scale
	bearFrame:SetSize(size, size)
	bearFrame:SetAlpha(alpha)
end

local function HideAnglerBear()
	bearElapsed = nil
	if bearFrame then
		ns.SetUpdate(bearFrame, "Helpers: angler bear", nil)
		bearFrame:SetAlpha(0)
		if bearFrame:IsShown() then
			bearFrame:Hide()
		end
	end
end

local function StopAnglerBear()
	StopAnglerBearSounds()
	HideAnglerBear()
end

local function UpdateAnglerBear(_, delta)
	if not bearElapsed then
		HideAnglerBear()
		return
	end
	bearElapsed = bearElapsed + (delta or 0)
	if bearElapsed >= BEAR_TOTAL then
		-- Let the cast and water-splash tail decay naturally instead of chopping it off.
		HideAnglerBear()
		return
	end
	ApplyAnglerBearFrame(bearElapsed)
end

local function EnsureAnglerBearFrame()
	if bearFrame then
		return bearFrame
	end
	local frame = CreateFrame("Frame", "ForeverPlusAnglerBear", UIParent)
	frame:SetFrameStrata("FULLSCREEN_DIALOG")
	frame:SetFrameLevel(100)
	frame:EnableMouse(false)
	if frame.SetIgnoreParentAlpha then
		frame:SetIgnoreParentAlpha(true)
	end
	frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	frame.art = frame:CreateTexture(nil, "OVERLAY")
	frame.art:SetAllPoints()
	frame.art:SetTexture(BEAR_ART)
	frame:SetScript("OnHide", ns.Measured("Helpers: angler bear hide", HideAnglerBear))
	frame:Hide()
	bearFrame = frame
	return frame
end

local function ShowAnglerBear()
	if ns.PortraitModes and ns.PortraitModes.StopFlash then
		ns.PortraitModes.StopFlash()
	end
	local frame = EnsureAnglerBearFrame()
	bearBaseSize = BearSize()
	bearElapsed = 0
	ApplyAnglerBearFrame(0)
	frame:Show()
	ns.SetUpdate(frame, "Helpers: angler bear", UpdateAnglerBear)
	PlayAnglerBearSounds()
end

function Helpers.StopBearFlash()
	StopAnglerBear()
end

function Helpers.PreviewBear()
	ShowAnglerBear()
end

-- For the Helpers*.lua files loaded after this one.
P.CreateOpenButton = CreateOpenButton
P.CreateOverlay = CreateOverlay
P.HideGlows = HideGlows
P.HideOverlay = HideOverlay
P.IsRed = IsRed
P.Known = Known
P.QueueOpenButton = QueueOpenButton
P.ShowAnglerBear = ShowAnglerBear
P.StopAnglerBear = StopAnglerBear
P.StopAnglerBearSounds = StopAnglerBearSounds
P.TooltipLines = TooltipLines
P.UpdateOpenButton = UpdateOpenButton
