-- Visuals: Player portrait helpers (mode switcher lives in Modules/PortraitModes.lua)
local _, ns = ...
local L = ns.L
local Visuals = ns:GetModule("Visuals")
local P = ns.VisualsPrivate
local ApplySquid, ColorTotemRecall, FrameBuffs, HookActionButtons = P.ApplySquid, P.ColorTotemRecall, P.FrameBuffs, P.HookActionButtons
local HookParchmentWindows, HookQuestItems, HookTrackingBars = P.HookParchmentWindows, P.HookQuestItems, P.HookTrackingBars
local OutlineFonts, RecolorAll, RefreshUnitBars, SelfBuffsOnBars = P.OutlineFonts, P.RecolorAll, P.RefreshUnitBars, P.SelfBuffsOnBars
local SetupTotemBindings, SquidValues, UpdateAuraWatch = P.SetupTotemBindings, P.SquidValues, P.UpdateAuraWatch
local UpdateCastWatch, UpdateCombatBuffHighlights, UpdateCombatBuffWatch = P.UpdateCastWatch, P.UpdateCombatBuffHighlights, P.UpdateCombatBuffWatch
local UpdateGlow, UpdatePaladinWatch, UpdateTotemBarWatch, UpdateTotemRecallWatch =
	P.UpdateGlow, P.UpdatePaladinWatch, P.UpdateTotemBarWatch, P.UpdateTotemRecallWatch

---------------------------------------------------------------------------
-- Player portrait helpers (mode switcher lives in Modules/PortraitModes.lua)
---------------------------------------------------------------------------
local function ShowsOwnPortrait()
	local unit = PlayerFrame.unit
	return not ns.Secret(unit) and unit == "player"
end

---------------------------------------------------------------------------
-- Elite/rare dragon around the player portrait (target frame art, mirrored)
---------------------------------------------------------------------------
-- Tint on the desaturated gold dragon: the bronze of the game's portrait frame (ratio green/blue to red about
-- 0.74 / 0.43). The game's own gold dragon is brighter (screenshot: lights 245/223/140 against 222/177/110), so a
-- second, additive copy lifts the tinted one a little (BRIGHTEN).
local BRONZE = { 1.0, 0.74, 0.43 }
local BRIGHTEN = 0.22
local GOLD = "UI-HUD-UnitFrame-Target-PortraitOn-Boss-Gold"
local GOLD_WINGED = "UI-HUD-UnitFrame-Target-PortraitOn-Boss-Gold-Winged"
local SILVER = "UI-HUD-UnitFrame-Target-PortraitOn-Boss-Rare-Silver"
-- Size and centre relative to the top left of the player frame container.
local SHAPES = {
	plain = { width = 100, height = 100, x = 50, y = -50 },
	winged = { width = 110, height = 91, x = 42, y = -50.5 },
}
-- key -> atlas, shape, desaturate, tint
local DRAGONS = {
	gold = { GOLD, "plain" },
	goldWinged = { GOLD_WINGED, "winged" },
	silver = { SILVER, "plain" },
	silverWinged = { GOLD_WINGED, "winged", true },
	bronze = { GOLD, "plain", true, BRONZE },
	bronzeWinged = { GOLD_WINGED, "winged", true, BRONZE },
}
-- Rectangles on a 24 x 24 grid, from the alpha of the mirrored client atlases.
-- The thin tail in the lower right uses a lower alpha threshold.
-- Leave the transparent centre available for normal portrait clicks.
local DRAGON_HITS = {
	[GOLD] = {
		{10,0,11,1}, {16,0,17,1}, {4,1,19,2}, {6,2,20,3}, {22,2,23,3}, {5,3,23,4},
		{2,4,13,5}, {15,4,23,5}, {3,5,9,6}, {15,5,24,6}, {3,6,7,7}, {2,7,6,8},
		{1,8,5,9}, {2,9,5,11}, {1,11,5,14}, {2,14,5,16}, {2,16,6,17}, {2,17,7,18},
		{20,17,21,18}, {2,18,3,19}, {4,18,7,19}, {19,18,21,19}, {4,19,9,20}, {17,19,20,20},
		{5,20,11,21}, {12,20,19,21}, {5,21,6,22}, {8,21,19,22}, {9,22,16,23}, {13,23,16,24},
	},
	[SILVER] = {
		{10,0,12,1}, {14,0,15,1}, {16,0,17,1}, {3,1,19,2}, {6,2,21,3}, {22,2,23,3},
		{4,3,23,4}, {2,4,13,5}, {14,4,23,5}, {3,5,9,6}, {15,5,24,6}, {3,6,7,7},
		{2,7,6,8}, {1,8,5,9}, {2,9,5,11}, {1,11,5,14}, {2,14,5,16}, {2,16,6,17},
		{2,17,7,18}, {20,17,21,18}, {2,18,3,19}, {4,18,7,19}, {19,18,21,19}, {4,19,9,20},
		{17,19,20,20}, {4,20,11,21}, {12,20,19,21}, {5,21,6,22}, {8,21,19,22}, {9,22,16,23},
		{10,23,11,24}, {13,23,16,24},
	},
	[GOLD_WINGED] = {
		{8,1,11,2}, {13,1,19,2}, {9,2,21,3}, {9,3,23,4}, {4,4,15,5}, {16,4,23,5},
		{5,5,12,6}, {17,5,24,6}, {4,6,10,7}, {3,7,9,9}, {2,9,9,10}, {2,10,8,11},
		{1,11,8,12}, {1,12,4,13}, {5,12,8,14}, {1,13,3,19}, {6,14,9,17}, {6,17,10,18},
		{20,17,22,18}, {8,18,11,19}, {20,18,21,19}, {2,19,3,20}, {8,19,13,20}, {18,19,21,20},
		{8,20,20,21}, {11,21,20,22}, {12,22,17,23}, {12,23,14,24}, {16,23,17,24},
	},
}
local DRAGON_GRID = 24
local dragon, dragonButtons

local function CanUsePlayerDragon()
	return ShowsOwnPortrait() and not ns:IsEditModeActive()
		and (not PlayerFrame.GetEffectiveAlpha or ns.Number(PlayerFrame:GetEffectiveAlpha(), 1) > 0.05)
end

local function DrawDragonHover(group)
	local progress = group.progress
	local eased = progress * progress * (3 - 2 * progress)
	dragon:SetPoint("CENTER", group:GetParent(), "TOPLEFT", group.x, group.y + 2.5 * eased)
	dragon.Bright:SetAlpha(group.baseShine + 0.18 * eased)
end

local function UpdateDragonHover(group, elapsed)
	local direction = group.hovered and 1 or -1
	group.progress = math.max(0, math.min(1, group.progress + direction * elapsed / 0.14))
	DrawDragonHover(group)
	if group.progress == 0 or group.progress == 1 then
		group.animating = false
		ns.SetUpdate(group, "Visuals: portrait dragon", nil)
	end
end

local function SetDragonHovered(button, hovered)
	local group = button:GetParent()
	if not group.baseShine then return end
	if hovered then
		if not CanUsePlayerDragon() then return end
		group.hovered = button
	elseif group.hovered == button then
		group.hovered = false
	end
	if not group.animating and group.progress ~= (group.hovered and 1 or 0) then
		group.animating = true
		ns.SetUpdate(group, "Visuals: portrait dragon", UpdateDragonHover)
	end
end

local function PlaceDragonButtons(container, atlas, shape, width, height, baseShine)
	local group = dragonButtons
	if not group then
		group = CreateFrame("Frame", "ForeverPlusPlayerDragonButtons", container)
		group:SetFrameLevel(PlayerFrame:GetFrameLevel() + 10)
		group.parts = {}
		group:SetScript("OnHide", ns.Measured("Visuals: hide portrait dragon controls", function(self)
			self.hovered, self.progress, self.animating = false, 0, false
			ns.SetUpdate(self, "Visuals: portrait dragon", nil)
			if self.baseShine then DrawDragonHover(self) end
		end))
		dragonButtons = group
	end
	group.hovered, group.animating = false, false
	group.x, group.y, group.baseShine, group.progress = shape.x, shape.y, baseShine or false, 0
	group:SetPoint("CENTER", container, "TOPLEFT", shape.x, shape.y)
	group:SetSize(width, height)
	local cellWidth, cellHeight = width / DRAGON_GRID, height / DRAGON_GRID
	local rects = DRAGON_HITS[atlas]
	for index, rect in ipairs(rects) do
		local button = group.parts[index]
		if not button then
			button = CreateFrame("Button", nil, group)
			button:RegisterForClicks("LeftButtonUp")
			button:SetPassThroughButtons("RightButton", "MiddleButton", "Button4", "Button5")
			button:SetScript("OnClick", ns.Measured("Roleplay: dragon click", function()
				if CanUsePlayerDragon() and not IsModifierKeyDown() then ns:GetModule("Roleplay").OpenEditor() end
			end))
			button:SetScript("OnEnter", ns.Measured("Visuals: dragon hover", function(self) SetDragonHovered(self, true) end))
			button:SetScript("OnLeave", ns.Measured("Visuals: dragon leave", function(self) SetDragonHovered(self, false) end))
			group.parts[index] = button
		end
		button:SetPoint("TOPLEFT", group, "TOPLEFT", rect[1] * cellWidth, -rect[2] * cellHeight)
		button:SetSize((rect[3] - rect[1]) * cellWidth, (rect[4] - rect[2]) * cellHeight)
		button:Show()
	end
	for index = #rects + 1, #group.parts do group.parts[index]:Hide() end
	group:Show()
end

function Visuals.ApplyPlayerDragon()
	if dragonButtons then dragonButtons:Hide() end
	local container = PlayerFrame and PlayerFrame.PlayerFrameContainer
	if not container then
		return
	end
	local data = DRAGONS[Visuals.db.playerDragon]
	local roleplay = ns:GetModule("Roleplay")
	local interactive = roleplay and roleplay.db and roleplay.db.playerPortraitClick
	local shape = SHAPES[data and data[2] or "plain"]
	local scale = Visuals.db.dragonScale / 100
	local width, height = shape.width * scale, shape.height * scale
	if not data then
		if dragon then
			dragon:Hide()
			dragon.Bright:Hide()
		end
		if interactive then
			PlaceDragonButtons(container, GOLD, shape, width, height)
		end
		return
	end
	-- Above the frame art, like the dragon on the target frame.
	if not dragon then
		dragon = container:CreateTexture(nil, "OVERLAY", nil, 6)
		dragon.Bright = container:CreateTexture(nil, "OVERLAY", nil, 7)
		dragon.Bright:SetAllPoints(dragon)
		dragon.Bright:SetBlendMode("ADD")
	end
	-- The target art faces right; mirror it for the portrait on the left
	-- (absolute atlas coordinates showed only part of the dragon).
	dragon:SetAtlas(data[1])
	dragon:SetTexCoord(1, 0, 0, 1)
	dragon:SetSize(width, height)
	dragon:SetPoint("CENTER", container, "TOPLEFT", shape.x, shape.y)
	local greyDragon = data[3] == true
	local tint = data[4]
	local r, g, b = 1, 1, 1
	if tint then r, g, b = unpack(tint) end
	dragon:SetDesaturated(greyDragon)
	dragon:SetVertexColor(r, g, b)
	dragon:Show()

	-- Bronze has a small amount of additive light even at rest. The same
	-- layer adds colour-matched shine when any of the dragons is hovered.
	local baseShine = tint and BRIGHTEN or 0
	local bright = dragon.Bright
	bright:SetAtlas(data[1])
	bright:SetTexCoord(1, 0, 0, 1)
	bright:SetDesaturated(greyDragon)
	bright:SetVertexColor(r, g, b)
	bright:SetAlpha(baseShine)
	bright:SetShown(tint ~= nil or interactive == true)
	if interactive then
		PlaceDragonButtons(container, data[1], shape, width, height, baseShine)
	end
end

-- The equipped items get the frame too (grey and white ones in the soft neutral colour).
local EQUIPMENT_SLOTS = { "Head", "Neck", "Shoulder", "Shirt", "Chest", "Waist", "Legs", "Feet", "Wrist", "Hands",
	"Finger0", "Finger1", "Trinket0", "Trinket1", "Back", "MainHand", "SecondaryHand", "Ranged", "Tabard" }

local function FrameCharacterSlot(button)
	if not button or (button.IsForbidden and button:IsForbidden()) then
		return
	end
	local slotID = button:GetID()
	local quality = slotID and GetInventoryItemQuality("player", slotID)
	UpdateGlow(button, quality, true)
end

local function FrameCharacterSlots()
	for _, name in ipairs(EQUIPMENT_SLOTS) do
		FrameCharacterSlot(_G["Character" .. name .. "Slot"])
	end
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
function Visuals:OnInitialize()
	-- Once: the thin line on grey and white items is off for everybody (it can be switched on again).
	if not self.db.bagFrameOff then
		self.db.bagFrameOff = true
		self.db.bagActionFrame = false
	end
	hooksecurefunc("SetItemButtonQuality", ns.Measured("Visuals: item quality glow", UpdateGlow))
	OutlineFonts()
	self:RegisterEvent("ADDON_LOADED", OutlineFonts)
end

function Visuals:OnLogin()
	if PaperDollItemSlotButton_Update then
		hooksecurefunc("PaperDollItemSlotButton_Update", ns.Measured("Visuals: character slot", FrameCharacterSlot))
	end
	FrameCharacterSlots()
	OutlineFonts()
	HookParchmentWindows()
	if MainActionBar and MainActionBar.UpdateEndCaps then
		hooksecurefunc(MainActionBar, "UpdateEndCaps", ns.Measured("Visuals: action bar end caps", ApplySquid))
	end
	ApplySquid()
	FrameBuffs()
	HookQuestItems()
	HookActionButtons()
	if select(2, UnitClass("player")) == "SHAMAN" then
		ns.RunOutOfCombat(SetupTotemBindings)
		if type(MultiCastRecallSpellButton_Update) == "function" then
			hooksecurefunc("MultiCastRecallSpellButton_Update", ns.Measured("Visuals: totem recall", ColorTotemRecall))
			UpdateTotemRecallWatch()
		end
	end
	UpdatePaladinWatch()
	UpdateCombatBuffWatch()
	if ns.BuffAdvisor then
		ns.BuffAdvisor.onSettingsChanged = function()
			P.refreshPaladinSpells = true
			P.UpdatePaladinHighlights(true)
			P.refreshCombatChoice = true
			UpdateCombatBuffHighlights()
		end
		ns.BuffAdvisor.UpdateShamanWatch()
		ns.BuffAdvisor.UpdateRogueWatch()
		ns.BuffAdvisor.UpdateWarriorWatch()
		ns.BuffAdvisor.UpdateHunterWatch()
		ns.BuffAdvisor.UpdateDruidWatch()
	end
	UpdateAuraWatch()
	RecolorAll()
	UpdateCastWatch()
	P.UpdateTotemWatch()
	UpdateTotemBarWatch()
	RefreshUnitBars()
	ns.OnAddOnLoaded("Blizzard_StatusTrackingBar", HookTrackingBars)
	if ns.PortraitModes then
		ns.PortraitModes.Setup()
	end
	Visuals.ApplyPlayerDragon()
end

-- All open bag buttons and character slots again (after switching the option).
local function RefreshBagFrames()
	FrameCharacterSlots()
	local frames = { ContainerFrameCombinedBags }
	for _, frame in ipairs(ContainerFrameContainer and ContainerFrameContainer.ContainerFrames or {}) do
		frames[#frames + 1] = frame
	end
	for _, frame in ipairs(frames) do
		-- A closed bag reports its size but has no buttons yet (the combined bag before the first opening).
		if frame and frame.EnumerateValidItems and frame:IsShown() then
			for _, button in frame:EnumerateValidItems() do
				if button then
					local info = C_Container.GetContainerItemInfo(button:GetBagID(), button:GetID())
					UpdateGlow(button, info and info.quality, true)
				end
			end
		end
	end
end

function Visuals:OnOptionChanged(key)
	if key == "squid" then
		ApplySquid()
	elseif key == "auraActionFrame" then
		FrameBuffs()
	elseif key == "bagActionFrame" then
		RefreshBagFrames()
	elseif key == "playerPortraitWheel" then
		if ns.PortraitModes then
			ns.PortraitModes.Refresh()
		end
	elseif key == "portraitModeFlash" and not self.db.portraitModeFlash then
		if ns.PortraitModes and ns.PortraitModes.StopFlash then
			ns.PortraitModes.StopFlash()
		end
	elseif key == "portraitModeFlashSound" and not self.db.portraitModeFlashSound then
		if ns.PortraitModes and ns.PortraitModes.StopFlashSounds then
			ns.PortraitModes.StopFlashSounds()
		end
	elseif key == "playerDragon" or key == "dragonScale" then
		Visuals.ApplyPlayerDragon()
	elseif key == "castsLeft" then
		UpdateCastWatch()
	elseif key == "totemTimers" then
		P.UpdateTotemWatch()
	elseif key == "totemBarColors" then
		UpdateTotemBarWatch()
	elseif key == "totemRecallColors" then
		UpdateTotemRecallWatch()
	elseif key == "paladinRecommendations" or key == "paladinSealRecommendation" then
		UpdatePaladinWatch()
		UpdateAuraWatch()
	elseif key == "shamanRecommendations" then
		if ns.BuffAdvisor then
			ns.BuffAdvisor.UpdateShamanWatch()
		end
	elseif key == "rogueRecommendations" then
		if ns.BuffAdvisor then
			ns.BuffAdvisor.UpdateRogueWatch()
		end
	elseif key == "warriorRecommendations" then
		if ns.BuffAdvisor then
			ns.BuffAdvisor.UpdateWarriorWatch()
		end
	elseif key == "hunterRecommendations" then
		if ns.BuffAdvisor then
			ns.BuffAdvisor.UpdateHunterWatch()
		end
	elseif key == "druidRecommendations" then
		if ns.BuffAdvisor then
			ns.BuffAdvisor.UpdateDruidWatch()
		end
	elseif key == "combatBuffRecommendation" then
		UpdateCombatBuffWatch()
	elseif key == "unitBars" then
		RefreshUnitBars()
	else
		UpdateAuraWatch()
		RecolorAll()
	end
end

-- Checked spells are greyed out while active; a click toggles one spell.
function Visuals:ShowBuffExceptions(owner)
	local exceptions = self.db.activeBuffExceptions
	ns.ShowPopupList(owner, function()
		local items = {}
		for _, name in ipairs(SelfBuffsOnBars()) do
			items[#items + 1] = {
				icon = C_Spell.GetSpellTexture(name),
				text = name,
				checked = not exceptions[name],
				onClick = function()
					exceptions[name] = not exceptions[name] or nil
					RecolorAll()
				end,
			}
		end
		return { title = L.VISUALS_ACTIVE_BUFF_EXCEPTIONS, items = items, empty = L.VISUALS_ACTIVE_BUFF_NONE }
	end)
end

Visuals.options = {
	{ type = "header", name = L.VISUALS_SQUID_HEADER, desc = L.VISUALS_SQUID_CREDIT },
	{ key = "squid", type = "dropdown", name = L.VISUALS_SQUID, desc = L.VISUALS_SQUID_CREDIT, values = SquidValues },
	{ type = "header", name = L.VISUALS_ACTION_HEADER },
	{ key = "auraActionFrame", type = "toggle", name = L.VISUALS_AURA_ACTION_FRAME, desc = L.VISUALS_AURA_ACTION_FRAME_DESC, new = true },
	{ key = "bagActionFrame", type = "toggle", name = L.VISUALS_BAG_ACTION_FRAME, desc = L.VISUALS_BAG_ACTION_FRAME_DESC, new = true },
	{ key = "actionColors", type = "toggle", name = L.VISUALS_ACTION_COLORS, desc = L.VISUALS_ACTION_COLORS_DESC },
	{ key = "colorRange", type = "toggle", name = L.VISUALS_COLOR_RANGE, parent = "actionColors" },
	{ key = "colorMana", type = "toggle", name = L.VISUALS_COLOR_MANA, parent = "actionColors" },
	{ key = "colorUnusable", type = "toggle", name = L.VISUALS_COLOR_UNUSABLE, parent = "actionColors" },
	{ key = "colorActiveBuff", type = "toggle", name = L.VISUALS_COLOR_ACTIVE_BUFF, desc = L.VISUALS_COLOR_ACTIVE_BUFF_DESC, parent = "actionColors" },
	{ key = "castsLeft", type = "toggle", name = L.VISUALS_CASTS_LEFT, desc = L.VISUALS_CASTS_LEFT_DESC },
	{ key = "totemTimers", type = "toggle", name = L.VISUALS_TOTEM_TIMERS, desc = L.VISUALS_TOTEM_TIMERS_DESC, new = true },
	{ key = "totemBarColors", type = "toggle", name = L.VISUALS_TOTEM_BAR_COLORS, desc = L.VISUALS_TOTEM_BAR_COLORS_DESC, new = true },
	{ key = "totemRecallColors", type = "toggle", name = L.VISUALS_TOTEM_RECALL_COLORS, desc = L.VISUALS_TOTEM_RECALL_COLORS_DESC },
	{ key = "paladinRecommendations", type = "toggle", name = L.VISUALS_PALADIN_RECOMMENDATIONS,
		desc = L.VISUALS_PALADIN_RECOMMENDATIONS_DESC, new = true },
	{ key = "paladinSealRecommendation", type = "toggle", name = L.VISUALS_PALADIN_SEAL_RECOMMENDATION,
		desc = L.VISUALS_PALADIN_SEAL_RECOMMENDATION_DESC, new = true },
	{ key = "shamanRecommendations", type = "toggle", name = L.VISUALS_SHAMAN_RECOMMENDATIONS,
		desc = L.VISUALS_SHAMAN_RECOMMENDATIONS_DESC, new = true },
	{ key = "rogueRecommendations", type = "toggle", name = L.VISUALS_ROGUE_RECOMMENDATIONS,
		desc = L.VISUALS_ROGUE_RECOMMENDATIONS_DESC, new = true },
	{ key = "warriorRecommendations", type = "toggle", name = L.VISUALS_WARRIOR_RECOMMENDATIONS,
		desc = L.VISUALS_WARRIOR_RECOMMENDATIONS_DESC, new = true },
	{ key = "hunterRecommendations", type = "toggle", name = L.VISUALS_HUNTER_RECOMMENDATIONS,
		desc = L.VISUALS_HUNTER_RECOMMENDATIONS_DESC, new = true },
	{ key = "druidRecommendations", type = "toggle", name = L.VISUALS_DRUID_RECOMMENDATIONS,
		desc = L.VISUALS_DRUID_RECOMMENDATIONS_DESC, new = true },
	{ key = "combatBuffRecommendation", type = "toggle", name = L.VISUALS_COMBAT_BUFF_RECOMMENDATION,
		desc = L.VISUALS_COMBAT_BUFF_RECOMMENDATION_DESC, new = true },
	{ key = "buffExceptions", type = "button", name = L.VISUALS_ACTIVE_BUFF_EXCEPTIONS, text = L.VISUALS_ACTIVE_BUFF_EXCEPTIONS_BUTTON, desc = L.VISUALS_ACTIVE_BUFF_EXCEPTIONS_DESC, func = function(button)
		Visuals:ShowBuffExceptions(button)
	end },
	{ type = "header", name = L.VISUALS_PORTRAIT_HEADER },
	{ key = "playerPortraitWheel", type = "toggle", name = L.VISUALS_PORTRAIT_WHEEL, desc = L.VISUALS_PORTRAIT_WHEEL_DESC, new = true },
	{ key = "portraitModeFlash", type = "toggle", name = L.VISUALS_PORTRAIT_FLASH, desc = L.VISUALS_PORTRAIT_FLASH_DESC,
		parent = "playerPortraitWheel", new = true },
	{ key = "portraitModeFlashSound", type = "toggle", name = L.VISUALS_PORTRAIT_FLASH_SOUND, desc = L.VISUALS_PORTRAIT_FLASH_SOUND_DESC,
		parent = "portraitModeFlash", new = true },
	{ key = "playerDragon", type = "dropdown", name = L.VISUALS_DRAGON, desc = L.VISUALS_DRAGON_DESC, values = {
		{ "none", L.VISUALS_DRAGON_NONE }, { "gold", L.VISUALS_DRAGON_GOLD }, { "goldWinged", L.VISUALS_DRAGON_GOLD_WINGED },
		{ "silver", L.VISUALS_DRAGON_SILVER }, { "silverWinged", L.VISUALS_DRAGON_SILVER_WINGED },
		{ "bronze", L.VISUALS_DRAGON_BRONZE }, { "bronzeWinged", L.VISUALS_DRAGON_BRONZE_WINGED },
	} },
	{ key = "dragonScale", type = "slider", name = L.VISUALS_DRAGON_SCALE, min = 80, max = 130, step = 1, format = function(value)
		return ("%d %%"):format(value)
	end },
	{ type = "header", name = L.VISUALS_BARS_HEADER },
	{ key = "unitBars", type = "toggle", name = L.VISUALS_UNIT_BARS, desc = L.VISUALS_UNIT_BARS_DESC },
}
