-- Visuals: Action button colours: out of range red, no mana blue, unusable grey
local _, ns = ...
local Visuals = ns:GetModule("Visuals")
local P = ns.VisualsPrivate
local TOTEM_RECALL_BINDING, TOTEM_SUMMON_BINDING = P.TOTEM_RECALL_BINDING, P.TOTEM_SUMMON_BINDING

---------------------------------------------------------------------------
-- Action button colours: out of range red, no mana blue, unusable grey
---------------------------------------------------------------------------
local outOfRange = setmetatable({}, { __mode = "k" })

-- Self buffs that are active (seals, aspects, armors, shields): names of the
-- player's helpful auras, refreshed on UNIT_AURA for the player.
P.activeAuras = {}
local selfBuffCache = {}
local buffButtons = {}
local desaturated = setmetatable({}, { __mode = "k" })

-- Weapon imbues are self-buffs too, but the client does not classify every
-- rank of them through C_Spell.IsSelfBuff.
local WEAPON_ENCHANT_SPELLS = {
	[8017] = true, -- Rockbiter Weapon
	[8024] = true, -- Flametongue Weapon
	[8033] = true, -- Frostbrand Weapon
	[8232] = true, -- Windfury Weapon
	[51730] = true, -- Earthliving Weapon
}

-- Weapon imbues are no auras: they show up as weapon enchants. The enchant IDs and
-- cast spells of the shaman imbues come from DPSSim (ns.WeaponImbues, filled at load).
local imbueKinds = {}; P.activeImbues, P.activeEnchantLines = {}, {}

local function ImbueKind(spellID)
	if not next(imbueKinds) then
		for _, imbue in pairs(ns.WeaponImbues or {}) do
			imbueKinds[imbue.spellID] = imbue.kind
		end
	end
	return imbueKinds[spellID]
end

local function IsSelfBuff(spellID)
	local cached = selfBuffCache[spellID]
	if cached == nil then
		cached = ImbueKind(spellID) and true or WEAPON_ENCHANT_SPELLS[spellID] or (C_Spell.IsSelfBuff and C_Spell.IsSelfBuff(spellID)) and true or false
		selfBuffCache[spellID] = cached
	end
	return cached
end

local function ActiveAuraForItem(itemID)
	local spellName = C_Item.GetItemSpell(itemID)
	if spellName and P.activeAuras[spellName] then
		return spellName
	end
	-- Poison, oil and stone item names can match the applied aura even when
	-- the item's use spell is only named "Apply Poison" or similar.
	local itemName = C_Item.GetItemInfo(itemID)
	if itemName and P.activeAuras[itemName] then
		return itemName
	end
end

-- Poisons, oils and stones: the weapon tooltip names the applied enchant ("Name (30 min)"),
-- which starts with the item's own name.
local function ActiveEnchantForItem(itemID)
	if not next(P.activeEnchantLines) then
		return
	end
	local itemName = C_Item.GetItemInfo(itemID)
	if not itemName or ns.Secret(itemName) then
		return
	end
	for line in pairs(P.activeEnchantLines) do
		if line == itemName or line:sub(1, #itemName + 2) == itemName .. " (" then
			return itemName
		end
	end
end

local function IsActiveSelfBuff(button)
	local actionType, id = GetActionInfo(button.action)
	if type(id) ~= "number" then
		buffButtons[button] = nil
		return false
	end
	local name
	local imbueKind = actionType == "spell" and ImbueKind(id)
	if imbueKind then
		buffButtons[button] = true
		if not P.activeImbues[imbueKind] then
			return false
		end
		if not next(Visuals.db.activeBuffExceptions) then
			return true
		end
		local spellName = C_Spell.GetSpellName(id)
		return not (spellName and Visuals.db.activeBuffExceptions[spellName])
	elseif actionType == "spell" and IsSelfBuff(id) then
		buffButtons[button] = true
		name = next(P.activeAuras) and C_Spell.GetSpellName(id)
	elseif actionType == "item" then
		-- Weapon oils, poisons and similar consumables are items on the bar;
		-- their active effect is exposed as a helpful player aura.
		buffButtons[button] = true
		name = next(P.activeAuras) and ActiveAuraForItem(id)
		if not name then
			local enchantName = ActiveEnchantForItem(id)
			return enchantName and not Visuals.db.activeBuffExceptions[enchantName] or false
		end
	else
		buffButtons[button] = nil
	end
	return name and P.activeAuras[name] and not Visuals.db.activeBuffExceptions[name] or false
end

-- Self buffs on the action bars, for the exception menu (by name, sorted).
local MAX_ACTION_SLOT = 180
local function SelfBuffsOnBars()
	local names, seen = {}, {}
	for slot = 1, MAX_ACTION_SLOT do
		local actionType, id = GetActionInfo(slot)
		if actionType == "spell" and type(id) == "number" and IsSelfBuff(id) then
			local name = C_Spell.GetSpellName(id)
			if name and not seen[name] then
				seen[name] = true
				names[#names + 1] = name
			end
		elseif actionType == "item" and type(id) == "number" then
			local name = ActiveAuraForItem(id) or ActiveEnchantForItem(id)
			if name and not seen[name] then
				seen[name] = true
				names[#names + 1] = name
			end
		end
	end
	table.sort(names)
	return names
end

local function SetGreyed(button, icon, greyed)
	if greyed then
		icon:SetDesaturated(true)
		desaturated[button] = true
	elseif desaturated[button] then
		icon:SetDesaturated(false)
		desaturated[button] = nil
	end
end

local function ColorUsableIcon(icon, isUsable, notEnoughMana)
	if ns.Secret(isUsable) or ns.Secret(notEnoughMana) then
		return
	end
	local db = Visuals.db
	if isUsable then
		icon:SetVertexColor(1, 1, 1)
	elseif notEnoughMana and (not db.actionColors or db.colorMana) then
		icon:SetVertexColor(0.5, 0.5, 1)
	elseif not notEnoughMana and (not db.actionColors or db.colorUnusable) then
		icon:SetVertexColor(0.4, 0.4, 0.4)
	else
		icon:SetVertexColor(1, 1, 1)
	end
end

local totemActionButtons = setmetatable({}, { __mode = "k" })

local function ColorButton(button)
	local icon = button.icon
	if not icon or not button.action then
		return
	end
	local db = Visuals.db
	if totemActionButtons[button] and not db.totemBarColors then
		return
	end
	-- With the option disabled this reproduces Blizzard's own colouring.
	local enabled = db.actionColors
	if enabled and db.colorRange and outOfRange[button] then
		SetGreyed(button, icon, false)
		icon:SetVertexColor(0.8, 0.1, 0.1)
		return
	end
	local activeBuff = enabled and db.colorActiveBuff and IsActiveSelfBuff(button)
	SetGreyed(button, icon, activeBuff)
	if activeBuff then
		icon:SetVertexColor(0.7, 0.7, 0.7)
		return
	end
	ColorUsableIcon(icon, C_ActionBar.IsUsableAction(button.action))
end

local actionButtons = {}

local function OnRangeUpdate(button, checksRange, inRange)
	if not actionButtons[button] then
		return
	end
	if ns.Secret(checksRange) or ns.Secret(inRange) then
		return
	end
	local out = checksRange and not inRange or nil
	if outOfRange[button] ~= out then
		outOfRange[button] = out
		ColorButton(button)
	end
end

local colorButton = ns.Measured("Visuals: action usable", ColorButton)
local onRangeUpdate = ns.Measured("Visuals: action range", OnRangeUpdate)

local function HookActionButton(button)
	if not button or actionButtons[button] or not button.UpdateUsable then
		return
	end
	actionButtons[button] = true
	hooksecurefunc(button, "UpdateUsable", colorButton)
	-- Gamepad action buttons override ACTION_RANGE_CHECK_UPDATE to call RefreshRange
	-- instead of the global ActionButton_UpdateRangeIndicator.
	if type(button.RefreshRange) == "function" then
		hooksecurefunc(button, "RefreshRange", onRangeUpdate)
	end
	local inRange = button.action and C_ActionBar and C_ActionBar.IsActionInRange
		and C_ActionBar.IsActionInRange(button.action)
	if not ns.Secret(inRange) and inRange == false then
		outOfRange[button] = true
	end
end

local function HookActionButtons()
	if not (ActionBarButtonEventsFrame and ActionBarButtonEventsFrame.frames) then
		return
	end
	for _, button in pairs(ActionBarButtonEventsFrame.frames) do
		HookActionButton(button)
	end
	if type(ActionBarButtonEventsFrame.RegisterFrame) == "function" then
		hooksecurefunc(ActionBarButtonEventsFrame, "RegisterFrame", ns.Measured("Visuals: register action button", function(_, button)
			HookActionButton(button)
		end))
	end
	hooksecurefunc("ActionButton_UpdateRangeIndicator", onRangeUpdate)
end

local function CreateTotemCastButton(binding)
	local button, spellIDs = binding.button, binding.spellIDs
	local spellID = spellIDs and spellIDs[button:GetID()]
	if not spellID then
		return
	end

	-- Keep the native command and its hotkey label. The secure cast honours
	-- the game's setting for firing on key press or release.
	local template = "SecureActionButtonTemplate"
	if binding.followsPage then
		template = template .. ", SecureHandlerBaseTemplate"
	end
	local cast = CreateFrame("Button", binding.castName, UIParent, template)
	cast:EnableMouse(false)
	cast:RegisterForClicks("AnyUp", "AnyDown")
	cast:SetAttribute("type", "spell")
	cast:SetAttribute("spell", spellID)
	if binding.followsPage then
		for page, id in ipairs(spellIDs) do
			cast:SetAttribute("spell-page-" .. page, id)
		end
		cast:SetFrameRef("summon", button)
		-- Read the native page at the hardware click, including during combat.
		cast:WrapScript(cast, "PreClick", [[
			local summon = self:GetFrameRef("summon")
			local page = summon and summon:GetID()
			self:SetAttribute("spell", page and self:GetAttribute("spell-page-" .. page))
		]])
	end
	return cast
end

local function SetupTotemKeybindSelector(binding)
	if not QuickKeybindButtonTemplateMixin or not QuickKeybindFrame then
		return
	end

	-- Overlay the native spell button only while the binding UI is active.
	local button = binding.button
	local selector = CreateFrame("Button", nil, button, "QuickKeybindButtonTemplate")
	selector:Hide()
	selector.commandName = binding.command
	selector:SetAllPoints(button)
	selector:SetFrameLevel(button:GetFrameLevel() + 1)
	selector.QuickKeybindHighlightTexture:SetAllPoints()
	selector:RegisterForClicks("AnyUp")

	if binding.followsPage then
		-- The summon button owns the mouse interaction with its page flyout.
		-- Keep hover on the native button and clicks on the keybind selector.
		selector:SetMouseMotionEnabled(false)
		selector:SetMouseClickEnabled(true)
		local onEnter = ns.Measured("Visuals: select totem summon binding", function()
			if selector:IsVisible() and QuickKeybindFrame.mouseOverButton ~= selector then
				selector:QuickKeybindButtonOnEnter()
			end
		end)
		local onLeave = ns.Measured("Visuals: clear totem summon binding", function()
			if QuickKeybindFrame.mouseOverButton == selector then
				selector:QuickKeybindButtonOnLeave()
				if QuickKeybindFrame.mouseOverButton == selector then
					QuickKeybindFrame:SetSelected(nil, nil)
				end
			end
		end)
		button:HookScript("OnEnter", onEnter)
		button:HookScript("OnLeave", onLeave)
		selector:HookScript("OnShow", ns.Measured("Visuals: check summon hover on show", function()
			if button:IsMouseMotionFocus() then
				onEnter()
			end
		end))
		selector:HookScript("OnHide", onLeave)
	end

	EventRegistry:RegisterCallback("QuickKeybindFrame.QuickKeybindModeEnabled", ns.Measured("Visuals: show totem keybind", function()
		selector:DoModeChange(true)
		selector:Show()
	end), binding)
	EventRegistry:RegisterCallback("QuickKeybindFrame.QuickKeybindModeDisabled", ns.Measured("Visuals: hide totem keybind", function()
		selector:Hide()
	end), binding)
end

local function SetupTotemBindings()
	local bindings = {
		{ button = MultiCastRecallSpellButton, command = TOTEM_RECALL_BINDING,
			castName = "ForeverPlusTotemRecallCastButton", spellIDs = TOTEM_MULTI_CAST_RECALL_SPELLS },
		{ button = MultiCastSummonSpellButton, command = TOTEM_SUMMON_BINDING,
			castName = "ForeverPlusTotemSummonCastButton", spellIDs = TOTEM_MULTI_CAST_SUMMON_SPELLS, followsPage = true },
	}
	for _, binding in ipairs(bindings) do
		if binding.button then
			SetupTotemKeybindSelector(binding)
		end
	end
	for _, binding in ipairs(bindings) do
		if binding.button then
			binding.cast = CreateTotemCastButton(binding)
		end
	end

	local function ApplyBindings()
		for _, binding in ipairs(bindings) do
			local cast = binding.cast
			if cast then
				ClearOverrideBindings(cast)
				for _, key in ipairs({ GetBindingKey(binding.command) }) do
					SetOverrideBindingClick(cast, false, key, binding.castName, "LeftButton")
				end
			end
		end
	end
	Visuals:RegisterEvent("UPDATE_BINDINGS", function()
		ns.RunOutOfCombat(ApplyBindings)
	end)
	ApplyBindings()
end

local function ColorTotemRecall()
	local button = MultiCastRecallSpellButton
	if not button or not button.icon then
		return
	end
	local spellID = ns.Number(button.spellId)
	if not Visuals.db.totemRecallColors or not spellID or spellID <= 0 then
		button.icon:SetVertexColor(1, 1, 1)
		return
	end
	local db = Visuals.db
	if db.actionColors and db.colorRange and C_Spell and C_Spell.IsSpellInRange then
		local inRange = C_Spell.IsSpellInRange(spellID, "target")
		if not ns.Secret(inRange) and inRange == false then
			button.icon:SetVertexColor(0.8, 0.1, 0.1)
			return
		end
	end
	local isUsable, notEnoughMana = C_Spell.IsSpellUsable(spellID)
	ColorUsableIcon(button.icon, isUsable, notEnoughMana)
end

local function UpdateTotemRecallWatch()
	local enabled = Visuals.db.totemRecallColors and select(2, UnitClass("player")) == "SHAMAN"
	Visuals:ToggleEvent("SPELL_UPDATE_USABLE", enabled, ColorTotemRecall)
	Visuals:ToggleEvent("PLAYER_TOTEM_UPDATE", enabled, ColorTotemRecall)
	ColorTotemRecall()
end

local function RecolorAll()
	for button in pairs(actionButtons) do
		ColorButton(button)
	end
	if P.ColorTotemSummon then
		P.ColorTotemSummon()
	end
	if P.SyncTotemRangeTicker then
		P.SyncTotemRangeTicker()
	end
	ColorTotemRecall()
end

local function RecolorBuffButtons()
	for button in pairs(buffButtons) do
		if not (Visuals.db.colorRange and outOfRange[button]) then
			ColorButton(button)
		end
	end
end

local WEAPON_SLOTS = { { "MainHand", INVSLOT_MAINHAND }, { "OffHand", INVSLOT_OFFHAND } }

-- Enchant lines of a weapon's tooltip: "Name (30 min)".
local function EnchantLines(inventorySlot, lines)
	local data = C_TooltipInfo and C_TooltipInfo.GetInventoryItem and C_TooltipInfo.GetInventoryItem("player", inventorySlot)
	for _, line in ipairs(data and data.lines or {}) do
		local text = line.leftText
		if type(text) == "string" and not ns.Secret(text) then
			lines[text] = true
		end
	end
end

-- Kinds of imbue and enchant lines currently on the weapons. In combat the data may be
-- unreadable: the last known set is kept then.

local function ScanImbues(force)
	local kinds, sigParts = {}, {}
	local enchantedSlots = {}
	for slotIndex, slot in ipairs(WEAPON_SLOTS) do
		local list = C_Item.GetWeaponEnchantInfo(Enum.WeaponSlot[slot[1]])
		if ns.Secret(list) then
			return nil
		end
		local enchanted = false
		for _, enchant in pairs(list or {}) do
			if ns.Secret(enchant) or ns.Secret(enchant.hasEnchant) then
				return nil
			end
			if enchant.hasEnchant then
				enchanted = true
				local enchantID = ns.Number(enchant.enchantID)
				sigParts[#sigParts + 1] = slotIndex .. ":" .. tostring(enchantID or 0)
				local imbue = (ns.WeaponImbues or {})[enchantID]
				if imbue then
					kinds[imbue.kind] = true
				end
			end
		end
		enchantedSlots[slotIndex] = enchanted
	end
	local sig = table.concat(sigParts, ",")
	-- Skip C_TooltipInfo.GetInventoryItem when weapon enchants have not changed since the last scan.
	if not force and sig == P.lastImbueSig then
		return nil, nil, true
	end
	local lines = {}
	for slotIndex, slot in ipairs(WEAPON_SLOTS) do
		if enchantedSlots[slotIndex] then
			EnchantLines(slot[2], lines)
		end
	end
	return kinds, lines, false, sig
end

local function SameSet(a, b)
	for key in pairs(a) do
		if not b[key] then
			return false
		end
	end
	for key in pairs(b) do
		if not a[key] then
			return false
		end
	end
	return true
end

local function UpdateImbues(force)
	if not (C_Item and C_Item.GetWeaponEnchantInfo and Enum.WeaponSlot) then
		return
	end
	local ok, kinds, lines, unchanged, sig = pcall(ScanImbues, force)
	if not ok or unchanged or not kinds then
		return
	end
	P.lastImbueSig = sig
	if not (SameSet(kinds, P.activeImbues) and SameSet(lines, P.activeEnchantLines)) then
		P.activeImbues, P.activeEnchantLines = kinds, lines
		RecolorBuffButtons()
	end
end

---------------------------------------------------------------------------
-- Casts left: how often a spell on an action button can still be cast with
-- the current mana (small number at the bottom left).
---------------------------------------------------------------------------
local CASTS_COLOR = { 0.6, 0.8, 1 }
local CASTS_DELAY = 0.1
local castTexts = {}
local manaCosts = {} -- spellID -> mana cost or false

local function ManaCost(spellID)
	local cost = manaCosts[spellID]
	if cost == nil then
		cost = false
		for _, info in ipairs(C_Spell.GetSpellPowerCost(spellID) or {}) do
			local needed = ns.Number(info.minCost, 0) > 0 and info.minCost or ns.Number(info.cost, 0)
			if info.type == Enum.PowerType.Mana and needed > 0 then
				cost = needed
			end
		end
		manaCosts[spellID] = cost
	end
	return cost or nil
end

local function ActionSpell(action)
	local actionType, id = GetActionInfo(action)
	if actionType == "macro" then
		id = GetMacroSpell(id)
		actionType = id and "spell"
	end
	return actionType == "spell" and ns.Number(id) or nil
end

local function UpdateCasts(button)
	local count
	if Visuals.db.castsLeft and button.action then
		local spellID = ActionSpell(button.action)
		local cost = spellID and ManaCost(spellID)
		local mana = cost and ns.Number(UnitPower("player", Enum.PowerType.Mana))
		count = mana and math.floor(mana / cost)
	end
	local text = castTexts[button]
	if count and not text then
		text = button:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
		text:SetPoint("BOTTOMLEFT", 2, 2)
		text:SetTextColor(CASTS_COLOR[1], CASTS_COLOR[2], CASTS_COLOR[3])
		castTexts[button] = text
	end
	if text then
		text:SetText(count or "")
		text:SetShown(count ~= nil)
	end
end

local castsPending = false
local function UpdateAllCasts()
	castsPending = false
	for button in pairs(actionButtons) do
		UpdateCasts(button)
	end
end

local function QueueCasts()
	if not castsPending then
		castsPending = true
		ns.After("Visuals: UpdateAllCasts", CASTS_DELAY, UpdateAllCasts)
	end
end

local castWatcher
local function UpdateCastWatch()
	local enabled = Visuals.db.castsLeft
	if enabled and not castWatcher then
		castWatcher = CreateFrame("Frame")
		castWatcher:SetScript("OnEvent", ns.Measured("Visuals: cast event", function(_, event, _, powerType)
			-- Only mana decides how many casts are left.
			if event == "UNIT_POWER_UPDATE" and (ns.Secret(powerType) or powerType ~= "MANA") then
				return
			end
			if event == "SPELLS_CHANGED" or event == "PLAYER_LEVEL_UP" then
				wipe(manaCosts)
			end
			QueueCasts()
		end))
	end
	if castWatcher then
		local events = { "ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR", "SPELLS_CHANGED",
			"PLAYER_LEVEL_UP", "UPDATE_SHAPESHIFT_FORM", "PLAYER_ENTERING_WORLD" }
		for _, event in ipairs(events) do
			if enabled then
				castWatcher:RegisterEvent(event)
			else
				castWatcher:UnregisterEvent(event)
			end
		end
		if enabled then
			castWatcher:RegisterUnitEvent("UNIT_POWER_UPDATE", "player")
		else
			castWatcher:UnregisterEvent("UNIT_POWER_UPDATE")
		end
	end
	UpdateAllCasts()
end

-- Rebuilds the aura name set; recolours only when it changed.
P.auraIDs = {} -- auraInstanceID -> name, from the last readable look at the auras
P.auraReadable = false

local function AurasAreSecret()
	return C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()
end

-- For the Visuals*.lua files loaded after this one.
P.ActionSpell = ActionSpell
P.AurasAreSecret = AurasAreSecret
P.ColorButton = ColorButton
P.ColorTotemRecall = ColorTotemRecall
P.ColorUsableIcon = ColorUsableIcon
P.HookActionButton = HookActionButton
P.HookActionButtons = HookActionButtons
P.ManaCost = ManaCost
P.RecolorAll = RecolorAll
P.RecolorBuffButtons = RecolorBuffButtons
P.SelfBuffsOnBars = SelfBuffsOnBars
P.SetGreyed = SetGreyed
P.SetupTotemBindings = SetupTotemBindings
P.UpdateCastWatch = UpdateCastWatch
P.UpdateImbues = UpdateImbues
P.UpdateTotemRecallWatch = UpdateTotemRecallWatch
P.buffButtons = buffButtons
P.outOfRange = outOfRange
P.totemActionButtons = totemActionButtons
