-- Helpers: Only a short, still right-click on the world arms the next click.
local _, ns = ...
local L = ns.L
local Helpers = ns:GetModule("Helpers")
local P = ns.HelpersPrivate
local CreateOpenButton, CreateOverlay, HideGlows, HideOverlay = P.CreateOpenButton, P.CreateOverlay, P.HideGlows, P.HideOverlay
local IsRed, Known, QueueOpenButton, ShowAnglerBear = P.IsRed, P.Known, P.QueueOpenButton, P.ShowAnglerBear
local StopAnglerBear, StopAnglerBearSounds, TooltipLines = P.StopAnglerBear, P.StopAnglerBearSounds, P.TooltipLines
local UpdateOpenButton = P.UpdateOpenButton

---------------------------------------------------------------------------
-- Only a short, still right-click on the world arms the next click.
-- The secure button equips a pole, casts Fishing or restores the previous weapons.
---------------------------------------------------------------------------
local FISHING = { 18248, 7732, 7731, 7620 }
local MAIN_HAND = INVSLOT_MAINHAND or 16
local OFF_HAND = INVSLOT_OFFHAND or 17
local DOUBLE_CLICK = 0.30
local CLICK_TIME, CLICK_MOVE = 0.22, 6
local fishButton, bindingTimer, mouseTracker
local pressTime, pressX, pressY, pressShift
local mouseMovement
local weaponsTimer

local function FishingSpell()
	for _, spellID in ipairs(FISHING) do
		if Known(spellID) then
			return spellID
		end
	end
end

local function IsFishingChannel()
	local name, _, _, _, _, _, _, spellID = UnitChannelInfo("player")
	if ns.Secret(spellID) or ns.Secret(name) then
		return false
	end
	for _, id in ipairs(FISHING) do
		if spellID == id then
			return true
		end
	end
	-- Some clients report the fishing channel's spell, not the learned rank.
	return name ~= nil and name == C_Spell.GetSpellName(7620)
end

local FISHING_SOUND_CVARS = { "Sound_SFXVolume", "Sound_MusicVolume", "Sound_AmbienceVolume", "Sound_DialogVolume" }
local fishingVolumes, fishingHidUI

local soundWanted, soundStepQueued = false, false

-- Moves the volumes one step towards the wanted state: one SetCVar per rendered frame, since four at once took
-- 2 ms in game; `immediate` does all of them now (logout, combat, death). fishingVolumes[key] is the original and
-- the applied value, or false for a volume that needed no change.
local function SoundStep(immediate)
	soundStepQueued = false
	local changed
	repeat
		changed = false
		if soundWanted then
			fishingVolumes = fishingVolumes or {}
			for _, key in ipairs(FISHING_SOUND_CVARS) do
				if fishingVolumes[key] == nil then
					local original = GetCVar(key)
					local volume = tonumber(original)
					local wanted = volume and (key == "Sound_SFXVolume" and math.max(0.65, volume) or volume * 0.25)
					if volume and wanted ~= volume then
						SetCVar(key, tostring(wanted))
						fishingVolumes[key] = { original = original, applied = GetCVar(key) }
						changed = true
						break
					end
					fishingVolumes[key] = false
				end
			end
		elseif fishingVolumes then
			for key, state in pairs(fishingVolumes) do
				fishingVolumes[key] = nil
				if state and GetCVar(key) == state.applied then
					SetCVar(key, state.original)
					changed = true
					break
				end
			end
			if not next(fishingVolumes) then
				fishingVolumes = nil
			end
		end
	until not changed or not immediate
	if changed then
		soundStepQueued = true
		ns.NextFrame("Helpers: fishing sound", SoundStep)
	end
end

local MeasuredSoundStep = ns.Measured("Helpers: fishing sound", SoundStep)

local function SetFishingSound(active, immediate)
	soundWanted = active and true or false
	if immediate or not soundStepQueued then
		MeasuredSoundStep(immediate)
	end
end

local function SetFishingUIHidden(hide)
	local wanderlust = ns:GetModule("Wanderlust")
	if wanderlust and wanderlust.SetFishingHidden then
		if hide then
			if not fishingHidUI and wanderlust.SetFishingHidden(true) then
				fishingHidUI = true
			end
		elseif fishingHidUI then
			fishingHidUI = nil
			wanderlust.SetFishingHidden(false)
		end
		return
	end
	if hide and not fishingHidUI and UIParent:IsShown() then
		fishingHidUI = true
		SetUIVisibility(false)
	elseif not hide and fishingHidUI then
		fishingHidUI = nil
		if not UIParent:IsShown() then
			SetUIVisibility(true)
		end
	end
end

local function SetFishingPresentation(active, immediate)
	SetFishingUIHidden(active and Helpers.db.fishingHideUI)
	SetFishingSound(active and Helpers.db.fishingSound, immediate)
end

-- After a cast ends the presentation stays this long: a recast keeps interface and volumes as they are instead
-- of switching both back and forth with every cast.
local FISHING_END_GRACE = 2
local fishingRefreshPending, fishingEndTimer

local function CancelFishingEnd()
	if fishingEndTimer then
		fishingEndTimer:Cancel()
		fishingEndTimer = nil
	end
end

local function RefreshFishingPresentation()
	fishingRefreshPending = nil
	local db = Helpers.db
	local active = db.fishing and (db.fishingHideUI or db.fishingSound)
		and not InCombatLockdown() and not UnitIsDeadOrGhost("player") and IsFishingChannel()
	if active or not (fishingHidUI or soundWanted) then
		CancelFishingEnd()
		SetFishingPresentation(active)
	elseif not fishingEndTimer then
		fishingEndTimer = ns.NewTimer("Helpers: end fishing presentation", FISHING_END_GRACE, function()
			fishingEndTimer = nil
			SetFishingPresentation(false)
		end)
	end
end

local function FishingChannelChanged(_, _, unit)
	if not ns.Secret(unit) and unit == "player" and not fishingRefreshPending then
		fishingRefreshPending = true
		-- Let the game update the channel before reading it, including after a recast.
		ns.After("Helpers: refresh fishing presentation", 0, RefreshFishingPresentation)
	end
end

local function EndFishingPresentation()
	CancelFishingEnd()
	SetFishingPresentation(false, true)
end

local poleItems = {}
local cachedPole -- nil = dirty, false = none in bags, { itemID, bag, slot } = cached usable pole

local function IsFishingPole(itemID)
	if not itemID then
		return false
	end
	local cached = poleItems[itemID]
	if cached ~= nil then
		return cached
	end
	local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
	local result = classID == Enum.ItemClass.Weapon and subClassID == (Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Fishingpole or 20)
	poleItems[itemID] = result
	return result
end

local function HasFishingPole()
	return IsFishingPole(GetInventoryItemID("player", MAIN_HAND))
end

ns.HasFishingPole = HasFishingPole

local function CanRestoreOffHand(weapons)
	return weapons.off and C_Item.GetItemCount(weapons.off) >= (weapons.off == weapons.main and 2 or 1)
end

-- Keep the pre-fishing set even after the pole is removed or another weapon is equipped.
local recentMain, recentOff
local function RememberFishingWeapons()
	if not (Helpers.db.fishing and Helpers.db.fishingRestore) then
		recentMain, recentOff = nil, nil
		return
	end
	local main = GetInventoryItemID("player", MAIN_HAND)
	local off = GetInventoryItemID("player", OFF_HAND)
	if ns.Secret(main) or ns.Secret(off) or not main then
		return
	end
	local weapons = Helpers.cdb.fishingWeapons
	if IsFishingPole(main) then
		if recentMain then
			weapons.main, weapons.off = recentMain, recentOff
			recentMain, recentOff = nil, nil
		end
		weapons.pending = weapons.main and true or nil
	else
		recentMain, recentOff = main, off
		if not weapons.pending or (main == weapons.main and (off == weapons.off or not CanRestoreOffHand(weapons))) then
			weapons.main, weapons.off, weapons.pending = main, off, nil
		end
	end
end

function Helpers:PLAYER_EQUIPMENT_CHANGED(_, slot)
	if slot ~= MAIN_HAND and slot ~= OFF_HAND then
		return
	end
	cachedPole = nil
	if weaponsTimer then
		weaponsTimer:Cancel()
		weaponsTimer = nil
	end
	local main = GetInventoryItemID("player", MAIN_HAND)
	local off = GetInventoryItemID("player", OFF_HAND)
	if ns.Secret(main) or ns.Secret(off) then
		return
	end
	-- An empty off hand can be the first half of equipping a two-handed pole.
	if slot == MAIN_HAND or off or IsFishingPole(main) then
		RememberFishingWeapons()
		return
	end
	weaponsTimer = ns.NewTimer("Helpers: remember fishing weapons", 0.5, function()
		weaponsTimer = nil
		RememberFishingWeapons()
	end)
end

local function EquipLine(slot, itemID, modifier)
	return ("/equipslot [@mouseover,noexists,nocombat,nomounted,%s] %d item:%d"):format(modifier, slot, itemID)
end

local function RestoreWeaponsMacro(main, modifier)
	local weapons = Helpers.cdb.fishingWeapons
	local wantedMain, wantedOff = weapons.main, weapons.off
	if not wantedMain or (weaponsTimer and not weapons.pending) then
		return
	end
	local off = GetInventoryItemID("player", OFF_HAND)
	if ns.Secret(off) then
		return
	end
	local text
	if main ~= wantedMain then
		if C_Item.GetItemCount(wantedMain) == 0 then
			return
		end
		text = EquipLine(MAIN_HAND, wantedMain, modifier)
	end
	if off ~= wantedOff and CanRestoreOffHand(weapons) then
		local line = EquipLine(OFF_HAND, wantedOff, modifier)
		text = text and (text .. "\n" .. line) or line
	end
	return text
end

local function FindFishingPole()
	if cachedPole == false then
		return nil
	end
	if cachedPole then
		local info = C_Container.GetContainerItemInfo(cachedPole.bag, cachedPole.slot)
		if info and info.itemID == cachedPole.itemID and not info.isLocked then
			return cachedPole.itemID
		end
		cachedPole = nil
	end
	local sawLocked = false
	for bag = BACKPACK_CONTAINER, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and IsFishingPole(info.itemID) then
				if info.isLocked then
					sawLocked = true
				else
					local usable = true
					for _, line in ipairs(TooltipLines(bag, slot)) do
						if IsRed(line.leftColor) then
							usable = false
							break
						end
					end
					if usable then
						cachedPole = { itemID = info.itemID, bag = bag, slot = slot }
						return info.itemID
					end
				end
			end
		end
	end
	if not sawLocked then
		cachedPole = false
	end
end

local function ClearFishBinding()
	if not bindingTimer then
		return
	end
	if InCombatLockdown() then
		ns.RunOutOfCombat(ClearFishBinding) -- the binding must not stay after the fight
		return
	end
	ClearOverrideBindings(fishButton)
	bindingTimer:Cancel()
	bindingTimer = nil
	ns.SetUpdate(mouseTracker, "Helpers: watch right click", nil)
end

local function TrackFishMouse()
	local dx, dy = GetCursorDelta()
	mouseMovement = mouseMovement + math.abs(dx) + math.abs(dy)
	if mouseMovement > CLICK_MOVE or (pressTime and GetTime() - pressTime > CLICK_TIME) then
		pressTime = nil
		ns.SetUpdate(mouseTracker, "Helpers: watch right click", nil)
		ClearFishBinding()
	end
end

local function CreateFishButton()
	mouseTracker = CreateFrame("Frame", "ForeverPlusFishingMotion", UIParent)
	fishButton = CreateFrame("Button", "ForeverPlusFishButton", UIParent, "SecureActionButtonTemplate, SecureHandlerStateTemplate")
	fishButton:RegisterForClicks("AnyUp", "AnyDown")
	-- Remove the binding even if combat starts between the two clicks.
	fishButton:SetAttribute("_onstate-fishingblocked", [=[
		if newstate == "1" then
			self:ClearBindings()
		end
	]=])
	RegisterStateDriver(fishButton, "fishingblocked", "[combat][mounted] 1; 0")
	fishButton:HookScript("PostClick", ns.Measured("Helpers: fish click", function(_, _, down)
		-- Keep the binding until a release can run the action.
		if down then
			return
		end
		local timer = bindingTimer
		ns.After("Helpers: ClearFishBinding", 0, function()
			if timer == bindingTimer then
				ClearFishBinding()
			end
		end)
	end))
end

local function CanArmFishing()
	if not Helpers.db.fishing or InCombatLockdown() or IsMounted() then
		return
	end
	local mouseover = UnitExists("mouseover")
	if ns.Secret(mouseover) or mouseover then
		return
	end
	local focus = GetMouseFoci()[1]
	return not focus or focus == WorldFrame
end

function Helpers:GLOBAL_MOUSE_DOWN(_, mouseButton)
	if mouseButton == "RightButton" and not bindingTimer and CanArmFishing() then
		pressTime = GetTime()
		pressX, pressY = GetCursorPosition()
		pressShift = IsShiftKeyDown()
		mouseMovement = 0
		ns.SetUpdate(mouseTracker, "Helpers: watch right click", TrackFishMouse)
	end
end

local function SetFishAttribute(key, value)
	if not fishButton.GetAttribute or fishButton:GetAttribute(key) ~= value then
		fishButton:SetAttribute(key, value)
	end
end

function Helpers:GLOBAL_MOUSE_UP(_, mouseButton)
	if mouseButton ~= "RightButton" or not pressTime or bindingTimer then
		return
	end
	local x, y = GetCursorPosition()
	local dx, dy = GetCursorDelta()
	local short = GetTime() - pressTime <= CLICK_TIME and math.abs(x - pressX) + math.abs(y - pressY) <= CLICK_MOVE
		and math.abs(dx) + math.abs(dy) <= CLICK_MOVE
	local shift = pressShift
	pressTime = nil
	ns.SetUpdate(mouseTracker, "Helpers: watch right click", nil)
	if not short or shift ~= IsShiftKeyDown() or not CanArmFishing() then
		return
	end
	-- After the release has been handled by the game.
	ns.After("Helpers: GLOBAL_MOUSE_UP (timer)", 0, function()
		if bindingTimer or IsMouseButtonDown("RightButton") or shift ~= IsShiftKeyDown() or not CanArmFishing() then
			return
		end
		if IsAltKeyDown() or IsControlKeyDown() then
			return
		end
		local main = GetInventoryItemID("player", MAIN_HAND)
		if ns.Secret(main) then
			return
		end
		local hasPole = IsFishingPole(main)
		if hasPole and not shift then
			local spellID = FishingSpell()
			if not spellID or IsFishingChannel() then
				return
			end
			SetFishAttribute("type", "spell")
			SetFishAttribute("spell", spellID)
		else
			if GetCursorInfo() then
				return
			end
			local macro
			if hasPole then
				if Helpers.db.fishingRestore then
					macro = RestoreWeaponsMacro(main, "mod:shift")
				end
			elseif shift and Helpers.db.fishingEquip and FishingSpell() then
				local pole = FindFishingPole()
				if pole then
					RememberFishingWeapons()
					macro = EquipLine(MAIN_HAND, pole, "mod:shift")
				end
			elseif not shift and Helpers.db.fishingRestore then
				macro = RestoreWeaponsMacro(main, "nomod")
			end
			if not macro then
				return
			end
			SetFishAttribute("type", "macro")
			SetFishAttribute("macrotext", macro)
		end
		SetFishAttribute("useOnKeyDown", false)
		SetOverrideBindingClick(fishButton, true, shift and "SHIFT-BUTTON2" or "BUTTON2", "ForeverPlusFishButton", "LeftButton")
		bindingTimer = ns.NewTimer("Helpers: ClearFishBinding", DOUBLE_CLICK, ClearFishBinding)
		mouseMovement = 0
		ns.SetUpdate(mouseTracker, "Helpers: watch right click", TrackFishMouse)
	end)
end

---------------------------------------------------------------------------
-- Known recipes greyed out in the bags and at merchants
---------------------------------------------------------------------------
local knownCache = {}

local function IsKnownRecipe(link)
	if not link then
		return false
	end
	local itemID, _, _, _, _, classID = C_Item.GetItemInfoInstant(link)
	if not itemID or classID ~= Enum.ItemClass.Recipe then
		return false
	end
	local cached = knownCache[itemID]
	if cached ~= nil then
		return cached
	end
	local data = C_TooltipInfo.GetHyperlink(link)
	local lines = data and data.lines
	if not lines or #lines < 2 then
		return false -- item data not loaded yet; ask again later
	end
	local known = false
	for _, line in ipairs(lines) do
		if line.leftText == ITEM_SPELL_KNOWN then
			known = true
			break
		end
	end
	knownCache[itemID] = known
	return known
end

local function MarkBagButton(button)
	if not Helpers.db.knownRecipes then
		return
	end
	local info = C_Container.GetContainerItemInfo(button:GetBagID(), button:GetID())
	if info and IsKnownRecipe(info.hyperlink) then
		SetItemButtonDesaturated(button, true)
	end
end

local function PostUpdateItems(frame)
	for _, button in frame:EnumerateValidItems() do
		MarkBagButton(button)
	end
end

local function MarkMerchant()
	if not Helpers.db.knownRecipes or not MerchantFrame or MerchantFrame.selectedTab ~= 1 then
		return
	end
	local perPage = MERCHANT_ITEMS_PER_PAGE or 10
	for i = 1, perPage do
		local index = ((MerchantFrame.page or 1) - 1) * perPage + i
		local button = _G["MerchantItem" .. i .. "ItemButton"]
		local name = _G["MerchantItem" .. i .. "Name"]
		if button and button:IsShown() and IsKnownRecipe(GetMerchantItemLink(index)) then
			SetItemButtonDesaturated(button, true)
			if name then
				name:SetTextColor(GRAY_FONT_COLOR:GetRGB())
			end
		end
	end
end

function Helpers:ClearKnownCache()
	wipe(knownCache)
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
function Helpers:Update()
	local db = self.db
	self:ToggleEvent("MODIFIER_STATE_CHANGED", db.process)
	if not db.process then
		HideGlows()
		ns.RunOutOfCombat(HideOverlay)
	end
	self:ToggleEvent("GLOBAL_MOUSE_DOWN", db.fishing)
	self:ToggleEvent("GLOBAL_MOUSE_UP", db.fishing)
	self:ToggleEvent("PLAYER_EQUIPMENT_CHANGED", db.fishing and db.fishingRestore)
	local presentFishing = db.fishing and (db.fishingHideUI or db.fishingSound)
	self:TogglePlayerEvent("UNIT_SPELLCAST_CHANNEL_START", presentFishing, FishingChannelChanged)
	self:TogglePlayerEvent("UNIT_SPELLCAST_CHANNEL_STOP", presentFishing, FishingChannelChanged)
	self:ToggleEvent("PLAYER_REGEN_DISABLED", presentFishing, EndFishingPresentation)
	self:ToggleEvent("PLAYER_DEAD", presentFishing, EndFishingPresentation)
	self:ToggleEvent("PLAYER_LEAVING_WORLD", presentFishing, EndFishingPresentation)
	self:ToggleEvent("PLAYER_LOGOUT", presentFishing, EndFishingPresentation)
	pressTime = nil
	if mouseTracker then
		ns.SetUpdate(mouseTracker, "Helpers: watch right click", nil)
	end
	ns.RunOutOfCombat(ClearFishBinding)
	UpdateOpenButton()
	RefreshFishingPresentation()
	P.lastFishing = db.fishing and true or false
end

function Helpers:OnLogin()
	CreateOverlay()
	CreateOpenButton()
	CreateFishButton()
	self:RegisterEvent("PLAYER_REGEN_ENABLED", UpdateOpenButton)
	self:RegisterEvent("BAG_UPDATE_DELAYED", function()
		cachedPole = nil
		if self.db.openButton then
			QueueOpenButton()
		end
	end)
	self:RegisterEvent("PLAYER_LEVEL_UP", function()
		cachedPole = nil
	end)
	for _, event in ipairs({ "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE" }) do
		self:RegisterEvent(event, function()
			if self.db.openButton and P.bagHasQuestItem ~= false then
				QueueOpenButton()
			end
		end)
	end
	for _, event in ipairs({ "NEW_RECIPE_LEARNED", "LEARNED_SPELL_IN_SKILL_LINE", "SKILL_LINES_CHANGED" }) do
		self:RegisterEvent(event, function()
			cachedPole = nil
			self:ClearKnownCache()
		end)
	end
	local frames = { ContainerFrameCombinedBags }
	for _, frame in ipairs(ContainerFrameContainer and ContainerFrameContainer.ContainerFrames or {}) do
		frames[#frames + 1] = frame
	end
	for _, frame in ipairs(frames) do
		if frame and frame.UpdateItems then
			hooksecurefunc(frame, "UpdateItems", ns.Measured("Helpers: bag update", PostUpdateItems))
		end
	end
	if MerchantFrame_UpdateMerchantInfo then
		hooksecurefunc("MerchantFrame_UpdateMerchantInfo", ns.Measured("Helpers: merchant recipes", MarkMerchant))
	end
	self:Update()
	RememberFishingWeapons()
end

function Helpers:OnOptionChanged(key)
	if key == "fishingJournal" then
		ns:GetModule("FishingJournal"):UpdateTracking()
		return
	end
	if key == "openButtonMute" and not self.db.openButtonMute then
		self.cdb.openButtonMutedUntil = nil
	end
	local playBear = key == "fishing" and self.db.fishing and P.lastFishing == false and self.db.fishingBear
	if (key == "fishing" and not self.db.fishing) or (key == "fishingBear" and not self.db.fishingBear) then
		StopAnglerBear()
	elseif key == "fishingBearSound" and not self.db.fishingBearSound then
		StopAnglerBearSounds()
	end
	self:Update()
	if key == "fishing" or key == "fishingRestore" then
		RememberFishingWeapons()
	end
	if playBear then
		ShowAnglerBear()
	end
end

Helpers.options = {
	{ key = "process", type = "toggle", name = L.HELPERS_PROCESS, desc = L.HELPERS_PROCESS_DESC },
	{ key = "feedPet", type = "toggle", name = L.HELPERS_FEED_PET, desc = L.HELPERS_FEED_PET_DESC, parent = "process" },
	{ key = "openButton", type = "toggle", name = L.HELPERS_OPEN_BUTTON, desc = L.HELPERS_OPEN_BUTTON_DESC },
	{ key = "openButtonMute", type = "toggle", name = L.BUFFS_MUTE, desc = L.HELPERS_OPEN_MUTE_DESC, parent = "openButton" },
	{ key = "knownRecipes", type = "toggle", name = L.HELPERS_KNOWN_RECIPES, desc = L.HELPERS_KNOWN_RECIPES_DESC },
	{ type = "header", name = L.HELPERS_FISHING_MODE },
	{ key = "fishing", type = "toggle", name = L.HELPERS_FISHING, desc = L.HELPERS_FISHING_DESC },
	{ key = "fishingJournal", type = "toggle", name = L.FISHING_JOURNAL_RECORD, desc = L.FISHING_JOURNAL_RECORD_DESC, new = true },
	{ type = "button", id = "fishingJournalOpen", name = L.FISHING_JOURNAL, text = L.FISHING_JOURNAL_OPEN,
		func = function() ns:GetModule("FishingJournal").Open() end },
	{ key = "fishingEquip", type = "toggle", name = L.HELPERS_FISHING_EQUIP, desc = L.HELPERS_FISHING_EQUIP_DESC, parent = "fishing" },
	{ key = "fishingRestore", type = "toggle", name = L.HELPERS_FISHING_RESTORE, desc = L.HELPERS_FISHING_RESTORE_DESC, parent = "fishing" },
	{ key = "fishingHideUI", type = "toggle", name = L.HELPERS_FISHING_HIDE_UI, desc = L.HELPERS_FISHING_HIDE_UI_DESC, parent = "fishing", new = true },
	{ key = "fishingSound", type = "toggle", name = L.HELPERS_FISHING_SOUND, desc = L.HELPERS_FISHING_SOUND_DESC, parent = "fishing", new = true },
	{ key = "fishingBear", type = "toggle", name = L.HELPERS_FISHING_BEAR, desc = L.HELPERS_FISHING_BEAR_DESC, parent = "fishing", new = true },
	{ key = "fishingBearSound", type = "toggle", name = L.HELPERS_FISHING_BEAR_SOUND, desc = L.HELPERS_FISHING_BEAR_SOUND_DESC,
		parent = "fishingBear", new = true },
	{ type = "button", id = "fishingBearPreview", name = L.HELPERS_FISHING_BEAR_PREVIEW, text = L.HELPERS_FISHING_BEAR_PREVIEW_BUTTON,
		desc = L.HELPERS_FISHING_BEAR_PREVIEW_DESC, func = Helpers.PreviewBear },
}
