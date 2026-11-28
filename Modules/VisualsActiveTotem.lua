-- Visuals: Active totem timers on the Shaman totem bar (MultiCastActionBarFrame).
local _, ns = ...
local Visuals = ns:GetModule("Visuals")
local P = ns.VisualsPrivate
local AurasAreSecret, RecolorBuffButtons, SetSealState = P.AurasAreSecret, P.RecolorBuffButtons, P.SetSealState
local UpdateImbues, buffButtons, sealExpiration = P.UpdateImbues, P.buffButtons, P.sealExpiration

---------------------------------------------------------------------------
-- Active totem timers on the Shaman totem bar (MultiCastActionBarFrame).
-- Uses GetTotemDuration and native Cooldown/StatusBar timers so the display
-- keeps working in combat even when totem values are secret.
---------------------------------------------------------------------------
do
	local TOTEM_EVENTS = { "PLAYER_TOTEM_UPDATE", "UPDATE_MULTI_CAST_ACTIONBAR", "PLAYER_ENTERING_WORLD" }
	local SLOT_COLORS = {
		[ns.Number(FIRE_TOTEM_SLOT, 1)] = { 1.0, 0.38, 0.16 },
		[ns.Number(EARTH_TOTEM_SLOT, 2)] = { 0.72, 0.56, 0.25 },
		[ns.Number(WATER_TOTEM_SLOT, 3)] = { 0.25, 0.68, 1.0 },
		[ns.Number(AIR_TOTEM_SLOT, 4)] = { 0.76, 0.90, 1.0 },
	}
	local DEFAULT_COLOR = { 1.0, 0.85, 0.2 }
	local COUNTDOWN_COLOR = { 1.0, 0.85, 0.2 }
	local BAR_TEXTURE = [[Interface\Buttons\WHITE8X8]]

	local overlays = setmetatable({}, { __mode = "k" })
	local watch, barUpdateHooked, pageChangeHooked

	local function SlotOverlay(slotButton)
		local overlay = overlays[slotButton]
		if overlay then
			return overlay
		end
		overlay = CreateFrame("Frame", nil, slotButton)
		overlay:EnableMouse(false)
		overlay:SetAllPoints(slotButton)

		local bar = CreateFrame("StatusBar", nil, overlay)
		bar:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", 1, 1)
		bar:SetPoint("BOTTOMRIGHT", overlay, "BOTTOMRIGHT", -1, 1)
		bar:SetHeight(2)
		bar:SetStatusBarTexture(BAR_TEXTURE)
		bar:Hide()
		overlay.bar = bar

		local cooldown = CreateFrame("Cooldown", nil, overlay, "CooldownFrameTemplate")
		cooldown:SetAllPoints(overlay)
		cooldown:SetDrawSwipe(false)
		cooldown:SetDrawEdge(false)
		cooldown:SetDrawBling(false)
		cooldown:SetHideCountdownNumbers(false)
		if cooldown.SetMinimumCountdownDuration then
			cooldown:SetMinimumCountdownDuration(0)
		end
		if cooldown.SetCountdownAbbrevThreshold then
			cooldown:SetCountdownAbbrevThreshold(600)
		end
		if cooldown.SetCountdownFont then
			cooldown:SetCountdownFont("GameFontHighlightSmallOutline")
		end
		local text = cooldown.GetCountdownFontString and cooldown:GetCountdownFontString()
		if text then
			text:ClearAllPoints()
			text:SetPoint("BOTTOM", overlay, "BOTTOM", 0, 4)
			text:SetTextColor(COUNTDOWN_COLOR[1], COUNTDOWN_COLOR[2], COUNTDOWN_COLOR[3])
		end
		overlay.cooldown = cooldown

		overlay:Hide()
		overlays[slotButton] = overlay
		return overlay
	end

	local function HideOverlay(overlay)
		if not overlay then
			return
		end
		overlay.cooldown:Clear()
		overlay.bar:Hide()
		overlay:Hide()
	end

	local function SyncFrameLevel(overlay, slotButton)
		local actionButton = slotButton.actionButton
		local base = ns.Number(actionButton and actionButton.GetFrameLevel and actionButton:GetFrameLevel())
		if not base then
			local slotLevel = ns.Number(slotButton.GetFrameLevel and slotButton:GetFrameLevel())
			base = slotLevel and (slotLevel + 2) or nil
		end
		if base and overlay.SetFrameLevel then
			overlay:SetFrameLevel(base + 4)
		end
	end

	local function UpdateSlot(slotButton, enabled)
		if not slotButton then
			return
		end
		local slot = enabled and slotButton.GetID and ns.Number(slotButton:GetID(), 0) or 0
		if slot <= 0 then
			HideOverlay(overlays[slotButton])
			return
		end
		local haveTotem, startTime, duration, modRate
		if type(GetTotemInfo) == "function" then
			local _
			haveTotem, _, startTime, duration, _, modRate = GetTotemInfo(slot)
		end
		local secret = ns.Secret(haveTotem) or ns.Secret(startTime) or ns.Secret(duration)
		if not secret and (not haveTotem or ns.Number(duration, 0) <= 0) then
			HideOverlay(overlays[slotButton])
			return
		end

		local overlay = SlotOverlay(slotButton)
		SyncFrameLevel(overlay, slotButton)
		local color = SLOT_COLORS[slot] or DEFAULT_COLOR
		overlay.bar:SetStatusBarColor(color[1], color[2], color[3])

		local durObj = type(GetTotemDuration) == "function" and GetTotemDuration(slot) or nil
		if durObj and overlay.cooldown.SetCooldownFromDurationObject then
			overlay.cooldown:SetCooldownFromDurationObject(durObj, true)
			if overlay.bar.SetTimerDuration then
				local interp = ns.Number(Enum and Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.Immediate, 0)
				local dir = ns.Number(Enum and Enum.StatusBarTimerDirection and Enum.StatusBarTimerDirection.RemainingTime, 1)
				overlay.bar:SetTimerDuration(durObj, interp, dir)
				overlay.bar:Show()
			else
				overlay.bar:Hide()
			end
			overlay:Show()
		elseif not secret then
			local start = ns.Number(startTime, 0)
			local total = ns.Number(duration, 0)
			if total > 0 then
				overlay.cooldown:SetCooldown(start, total, ns.Number(modRate, 1))
				overlay.bar:SetMinMaxValues(0, total)
				overlay.bar:SetValue(math.max(0, start + total - GetTime()))
				overlay.bar:Show()
				overlay:Show()
			else
				HideOverlay(overlay)
			end
		else
			HideOverlay(overlay)
		end
	end

	local function UpdateAllTotems()
		local enabled = Visuals.db.totemTimers and select(2, UnitClass("player")) == "SHAMAN"
		local count = ns.Number(NUM_MULTI_CAST_BUTTONS_PER_PAGE, 4)
		for index = 1, count do
			UpdateSlot(rawget(_G, "MultiCastSlotButton" .. index), enabled)
		end
	end

	P.UpdateTotemWatch = function()
		local enabled = Visuals.db.totemTimers and select(2, UnitClass("player")) == "SHAMAN"
		if enabled then
			if not watch then
				watch = CreateFrame("Frame")
				watch:SetScript("OnEvent", ns.Measured("Visuals: totem timer event", UpdateAllTotems))
			end
			for _, event in ipairs(TOTEM_EVENTS) do
				if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then
					watch:RegisterEvent(event)
				end
			end
			if not barUpdateHooked and type(MultiCastActionBarFrame_Update) == "function" then
				barUpdateHooked = true
				hooksecurefunc("MultiCastActionBarFrame_Update", ns.Measured("Visuals: totem bar update", UpdateAllTotems))
			end
			if not pageChangeHooked and type(ChangeMultiCastActionPage) == "function" then
				pageChangeHooked = true
				hooksecurefunc("ChangeMultiCastActionPage", ns.Measured("Visuals: totem page update", UpdateAllTotems))
			end
		elseif watch then
			watch:UnregisterAllEvents()
		end
		UpdateAllTotems()
	end
end

-- In combat the auras are secret and the last set was kept: a seal used up by a judgement or run out stayed greyed
-- until the fight ended. A removed aura ends its greying; when the removal cannot be read, all greying ends
-- (a usable spell shown grey is worse than an active one shown normal).
local function ForgetRemovedAuras(updateInfo)
	if not next(P.activeAuras) then
		return
	end
	local ok, result = pcall(function()
		if not updateInfo or ns.Secret(updateInfo.isFullUpdate) or updateInfo.isFullUpdate then
			return "all"
		end
		local changed = false
		for _, id in ipairs(updateInfo.removedAuraInstanceIDs or {}) do
			if ns.Secret(id) then
				return "all"
			end
			local name = P.auraIDs[id]
			if name then
				P.activeAuras[name], P.auraIDs[id] = nil, nil
				changed = true
			end
		end
		return changed and "some" or nil
	end)
	if not ok or result == "all" then
		wipe(P.activeAuras)
		wipe(P.auraIDs)
		RecolorBuffButtons()
	elseif result then
		RecolorBuffButtons()
	end
end

Visuals.ForgetRemovedAuras = ForgetRemovedAuras
local function ScanActiveAuras()
	local auras = C_UnitAuras.GetUnitAuras and C_UnitAuras.GetUnitAuras("player", "HELPFUL")
	local names, ids = {}, {}
	local index, complete = 1, true
	local sealEnd, sealID
	while true do
		local aura
		if auras then
			aura = auras[index]
		else
			aura = C_UnitAuras.GetAuraDataByIndex("player", index, "HELPFUL")
		end
		if not aura then
			break
		end
		local name = aura.name
		local id = aura.auraInstanceID
		local knownName = name and not ns.Secret(name)
		if knownName then
			names[name] = true
			if P.paladinSealNames and P.paladinSealNames[name] then
				local expiration = ns.Number(aura.expirationTime, 0)
				sealEnd = expiration > 0 and expiration or false
				sealID = ns.Number(id)
			end
		end
		if knownName then
			if id and not ns.Secret(id) then
				ids[id] = name
			end
		else
			complete = false
		end
		index = index + 1
	end
	return names, ids, complete, sealEnd, sealID
end

local function WaitForReadableAuras()
	P.auraReadable = false
	P.auraWatcher:RegisterEvent("PLAYER_REGEN_ENABLED")
	if P.paladinEnabled then
		P.UpdatePaladinHighlights()
	end
end

local function UpdateActiveAuras()
	UpdateImbues()
	if not (C_UnitAuras and (C_UnitAuras.GetUnitAuras or C_UnitAuras.GetAuraDataByIndex)) then
		return
	end
	-- Keep the last known set while auras are restricted.
	if AurasAreSecret() then
		WaitForReadableAuras()
		return
	end
	local ok, names, ids, complete, sealEnd, sealID = pcall(ScanActiveAuras)
	if not ok then
		WaitForReadableAuras()
		return
	end
	P.auraWatcher:UnregisterEvent("PLAYER_REGEN_ENABLED")
	local readabilityChanged = P.auraReadable ~= complete
	P.auraReadable = complete
	P.auraIDs = ids
	local changed = false
	for name in pairs(names) do
		if not P.activeAuras[name] then
			changed = true
			break
		end
	end
	if not changed then
		for name in pairs(P.activeAuras) do
			if not names[name] then
				changed = true
				break
			end
		end
	end
	if changed then
		P.activeAuras = names
		RecolorBuffButtons()
	end
	local sealChanged = false
	if P.paladinSealNames and (sealEnd ~= nil or complete) then
		if sealEnd == nil then
			sealEnd = 0
		end
		sealChanged = sealExpiration ~= sealEnd
		SetSealState(sealEnd, sealID)
	end
	if P.paladinEnabled and (changed or readabilityChanged or sealChanged) then
		P.UpdatePaladinHighlights()
	end
end

local function CheckSealRemoval(updateInfo)
	for _, id in ipairs(updateInfo.removedAuraInstanceIDs or {}) do
		if ns.Number(id) == P.sealAuraID then
			SetSealState(0)
			P.UpdatePaladinHighlights()
			return
		end
	end
end

-- Timer refreshes and stack changes keep the same aura instance and name.
-- Harmful additions and removals outside our helpful set can be ignored.
local function AuraNamesMayChange(updateInfo)
	if not updateInfo or ns.Secret(updateInfo.isFullUpdate) or updateInfo.isFullUpdate then
		return true
	end
	for _, aura in ipairs(updateInfo.addedAuras or {}) do
		local helpful = aura.isHelpful
		if ns.Secret(helpful) or helpful ~= false then
			return true
		end
	end
	for _, id in ipairs(updateInfo.removedAuraInstanceIDs or {}) do
		if ns.Secret(id) or P.auraIDs[id] then
			return true
		end
	end
	return false
end

-- UNIT_AURA comes in bursts: one rebuild per frame.
local auraUpdatePending = false
local function QueueAuraUpdate()
	if not auraUpdatePending then
		auraUpdatePending = true
		ns.After("Visuals: QueueAuraUpdate (timer)", 0, function()
			auraUpdatePending = false
			if P.paladinEnabled or (Visuals.db.actionColors and Visuals.db.colorActiveBuff) then
				UpdateActiveAuras()
			end
		end)
	end
end

local function UpdateAuraWatch()
	local colorBuffs = Visuals.db.actionColors and Visuals.db.colorActiveBuff
	local enabled = P.paladinEnabled or colorBuffs
	if not colorBuffs then
		wipe(buffButtons)
	end
	if enabled and not P.auraWatcher then
		P.auraWatcher = CreateFrame("Frame")
		P.auraWatcher:SetScript("OnEvent", ns.Measured("Visuals: active buffs", function(_, event, _, updateInfo)
			if event == "UNIT_INVENTORY_CHANGED" then
				UpdateImbues(true)
			end
			if AurasAreSecret() then
				if event == "UNIT_AURA" then
					if P.sealAuraID and updateInfo then
						pcall(CheckSealRemoval, updateInfo)
					end
					ForgetRemovedAuras(updateInfo)
				end
				if P.auraReadable or not P.auraWatcher:IsEventRegistered("PLAYER_REGEN_ENABLED") then
					WaitForReadableAuras()
				end
				return
			end
			if event == "UNIT_AURA" and P.auraReadable then
				local ok, changed = pcall(AuraNamesMayChange, updateInfo)
				if ok and not changed then
					return
				end
			end
			QueueAuraUpdate()
		end))
	end
	if P.auraWatcher then
		if enabled then
			P.auraWatcher:RegisterUnitEvent("UNIT_AURA", "player")
			P.auraWatcher:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
			UpdateActiveAuras()
		else
			P.auraWatcher:UnregisterEvent("UNIT_AURA")
			P.auraWatcher:UnregisterEvent("UNIT_INVENTORY_CHANGED")
			P.auraWatcher:UnregisterEvent("PLAYER_REGEN_ENABLED")
			P.auraReadable = false
			wipe(P.activeAuras)
			wipe(P.auraIDs)
			P.activeImbues, P.activeEnchantLines, P.lastImbueSig = {}, {}, nil
		end
		if P.paladinEnabled then
			P.auraWatcher:RegisterEvent("PLAYER_ENTERING_WORLD")
			P.auraWatcher:RegisterEvent("PLAYER_REGEN_DISABLED")
		else
			P.auraWatcher:UnregisterEvent("PLAYER_ENTERING_WORLD")
			P.auraWatcher:UnregisterEvent("PLAYER_REGEN_DISABLED")
		end
	end
end

---------------------------------------------------------------------------
-- Outline for all fonts (font objects; skips those already outlined)
---------------------------------------------------------------------------
local outlined = {}

-- Dark text on parchment (quests, gossip, books, letters) turns into black
-- blobs with an outline, so those fonts are kept (or made) outline free.
local function IsDarkFont(font)
	local r, g, b = font:GetTextColor()
	return r and r + g + b < 0.9
end

local function RemoveOutline(font)
	local face, size, flags = font:GetFont()
	if face and flags and flags:find("OUTLINE") then
		flags = flags:gsub("THICKOUTLINE", ""):gsub("OUTLINE", ""):gsub("^[,%s]+", ""):gsub("[,%s]+$", ""):gsub(",[,%s]*,", ",")
		font:SetFont(face, size, flags)
	end
end

-- Two passes: dark fonts may inherit from fonts outlined in the first pass.
local function OutlineFonts()
	local dark
	for _, name in ipairs(GetFonts()) do
		if not outlined[name] then
			outlined[name] = true
			-- Name plates keep the game's font: set again with one file it loses the glyphs of other alphabets.
			-- Our own font families (ns.PlainFont, ns.FontObject) keep their flags: set again they lose their
			-- alphabets too, and the book font became an outlined file of another alphabet.
			local font = not name:find("NamePlate", 1, true) and not name:find("^ForeverPlusFontFamily")
				and _G[name]
			if type(font) == "table" and font.GetFont and not font:IsForbidden() then
				if IsDarkFont(font) then
					dark = dark or {}
					dark[#dark + 1] = font
				else
					ns.ApplyOutline(font)
				end
			end
		end
	end
	for _, font in ipairs(dark or {}) do
		RemoveOutline(font)
	end
end

-- Some windows colour single texts dark instead of using a dark font (spell
-- book names on parchment). Those texts get their outline removed directly.
local MAX_DEPTH = 8

local function StripDarkText(fontString)
	local r, g, b = fontString:GetTextColor()
	if ns.Number(r) and r + g + b < 0.9 then
		local face, size, flags = fontString:GetFont()
		if face and flags and flags:find("OUTLINE") then
			fontString:SetFont(face, size, "")
		end
	end
end

local function StripDarkOutlines(frame, depth)
	depth = depth or 0
	if depth > MAX_DEPTH or not frame or frame:IsForbidden() then
		return
	end
	for _, region in ipairs({ frame:GetRegions() }) do
		if region:IsObjectType("FontString") then
			StripDarkText(region)
		end
	end
	for _, child in ipairs({ frame:GetChildren() }) do
		StripDarkOutlines(child, depth + 1)
	end
end

-- Spell book entries are created and refilled as pages change or more
-- ranks are shown; each one is checked when its texts are set.
local function StripSpellBookItem(item)
	for _, key in ipairs({ "Name", "SubName", "RequiredLevel" }) do
		local text = item[key]
		if text and text.GetFont then
			RemoveOutline(text)
		end
	end
end

local function HookParchmentWindows()
	ns.OnAddOnLoaded("Blizzard_PlayerSpells", function()
		local book = PlayerSpellsFrame and PlayerSpellsFrame.SpellBookFrame
		if not book then
			return
		end
		local function Strip()
			StripDarkOutlines(book)
		end
		book:HookScript("OnShow", ns.Measured("Visuals: spellbook outlines", Strip))
		-- Entries made from here on carry the hook (the mixin is copied into each).
		if SpellBookItemMixin and SpellBookItemMixin.UpdateVisuals then
			hooksecurefunc(SpellBookItemMixin, "UpdateVisuals", ns.Measured("Visuals: spellbook item", StripSpellBookItem))
		end
	end)
	ns.OnAddOnLoaded("Blizzard_ProfessionsBook", function()
		if ProfessionsBookFrame then
			ProfessionsBookFrame:HookScript("OnShow", ns.Measured("Visuals: professions book outlines", function(frame)
				StripDarkOutlines(frame)
			end))
		end
	end)
end

---------------------------------------------------------------------------
-- Experience, reputation and tooltip health bars with the unit frame texture
---------------------------------------------------------------------------
local BAR_ATLAS = "UI-HUD-UnitFrame-Player-PortraitOn-Bar-Health"

-- Blizzard's tracking bar atlases and the colour of the same bar (classic colours).
local TRACKING_COLORS = {
	["UI-HUD-ExperienceBar-Fill-Experience"] = { 0.58, 0, 0.55 },
	["UI-HUD-ExperienceBar-Fill-Rested"] = { 0, 0.39, 0.88 },
	["UI-HUD-ExperienceBar-Fill-Reputation-Faction-Red"] = { 0.8, 0.13, 0.13 },
	["UI-HUD-ExperienceBar-Fill-Reputation-Faction-Orange"] = { 0.85, 0.4, 0.05 },
	["UI-HUD-ExperienceBar-Fill-Reputation-Faction-Yellow"] = { 0.9, 0.7, 0 },
	["UI-HUD-ExperienceBar-Fill-Reputation-Faction-Green"] = { 0, 0.6, 0.1 },
	["UI-HUD-ExperienceBar-Fill-Reputation-Faction-Blue"] = { 0, 0.39, 0.88 },
}

local trackingBars = {}
local tooltipBarAppearance

local function RefreshTrackingBar(bar, state, textureChanged)
	local color = Visuals.db.unitBars and not ns.Secret(state.asset) and TRACKING_COLORS[state.asset]
	if color then
		local originalColor = state.color or { bar:GetStatusBarColor() }
		local originalDesaturation = state.desaturation or bar:GetStatusBarDesaturation()
		state.applying = true
		if bar:SetStatusBarTexture(BAR_ATLAS) then
			state.color, state.desaturation = originalColor, originalDesaturation
			bar:SetStatusBarDesaturation(1)
			bar:SetStatusBarColor(color[1], color[2], color[3], originalColor[4])
		end
		state.applying = false
	elseif state.color then
		if not textureChanged then
			state.applying = true
			bar:SetStatusBarTexture(state.asset)
			state.applying = false
		end
		bar:SetStatusBarDesaturation(state.desaturation)
		bar:SetStatusBarColor(unpack(state.color))
		state.color, state.desaturation = nil, nil
	end
end

local function RefreshUnitBars()
	for bar, state in pairs(trackingBars) do
		RefreshTrackingBar(bar, state)
	end
	local bar = GameTooltip.StatusBar
	local texture = bar and bar:GetStatusBarTexture()
	if not texture then
		return
	end
	if Visuals.db.unitBars and not tooltipBarAppearance then
		local asset = texture:GetAtlas() or texture:GetTexture()
		local desaturation = bar:GetStatusBarDesaturation()
		if asset and bar:SetStatusBarTexture(BAR_ATLAS) then
			tooltipBarAppearance = { asset = asset, desaturation = desaturation }
			bar:SetStatusBarDesaturation(1)
		end
	elseif not Visuals.db.unitBars and tooltipBarAppearance then
		bar:SetStatusBarTexture(tooltipBarAppearance.asset)
		bar:SetStatusBarDesaturation(tooltipBarAppearance.desaturation)
		tooltipBarAppearance = nil
	end
end

local function HookTrackingBars()
	for _, container in ipairs(StatusTrackingBarManager and StatusTrackingBarManager.barContainers or {}) do
		local indices = StatusTrackingBarInfo.BarsEnum
		for _, index in ipairs({ indices.Experience, indices.Reputation }) do
			local wrapper = container.bars and container.bars[index]
			local bar = wrapper and wrapper.StatusBar
			if bar and not trackingBars[bar] then
				local texture = bar:GetStatusBarTexture()
				local state = { asset = texture and texture:GetAtlas() }
				trackingBars[bar] = state
				hooksecurefunc(bar, "SetStatusBarTexture", ns.Measured("Visuals: tracking bar texture", function(_, asset)
					if not state.applying then
						state.asset = asset
						RefreshTrackingBar(bar, state, true)
					end
				end))
				RefreshTrackingBar(bar, state)
			end
		end
	end
end

-- For the Visuals*.lua files loaded after this one.
P.HookParchmentWindows = HookParchmentWindows
P.HookTrackingBars = HookTrackingBars
P.OutlineFonts = OutlineFonts
P.RefreshUnitBars = RefreshUnitBars
P.UpdateAuraWatch = UpdateAuraWatch
