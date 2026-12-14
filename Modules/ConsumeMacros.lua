-- Two character macros that pick the best food/drink in the bags (including zone-bound
-- items and zone-specific well-fed food such as Westfall Stew), switch to health/mana
-- potions in combat, and account for special items like healthstones, soulstones,
-- Troll's Blood / Mageblood elixirs, bandages, mana gems and runes.
local _, ns = ...
local P = {} -- shared with Modules/ConsumeMacrosEval.lua
ns.ConsumeMacrosPrivate = P
local L = ns.L

local ConsumeMacros = ns:NewModule("ConsumeMacros", {
	title = L.CONSUMEMACROS_TITLE,
	order = 5.45,
	defaults = {
		enabled = false,
		preferConjured = true,
		preferZone = true,
		preferHealthstone = true,
		suggestSpecialBuffs = true,
		useModifiers = true,
	},
	charDefaults = {
		ignored = {}, -- itemID -> true
	},
})

local QUESTION_ICON = 134400 -- INV_Misc_QuestionMark (Blizzard IconDataProvider)
local UPDATE_DELAY = 0.15
local AURA_UPDATE_DELAY = 0.25

local HP_MACRO_NAMES = { "FP Essen", "FP Food" }
local MP_MACRO_NAMES = { "FP Trinken", "FP Drink" }

local debounceTimer
local combatQueued = false
local fullWarned = false
local hasBuffRelevantItems = false
local lastSelection
local macroButton

local function PlainString(value)
	if type(value) ~= "string" or ns.Secret(value) or value == "" then
		return nil
	end
	return value
end
P.PlainString = PlainString

---------------------------------------------------------------------------
-- Bag scanning
---------------------------------------------------------------------------
-- Tooltip lines depend on zone, level and profession requirements. Their
-- interpretation also depends on subzone and maximum health/mana.
local tooltipCache, analysisCache = {}, {}
local tooltipContext, analysisContext
local activeScan, lastScan
local SCAN_BUDGET = 0.8 -- ms per frame for automatic updates

local function ReadContext()
	local manaType = Enum and Enum.PowerType and Enum.PowerType.Mana or 0
	local ctx = {
		playerLevel = ns.Number(UnitLevel and UnitLevel("player"), 60),
		maxHealth = ns.Number(UnitHealthMax and UnitHealthMax("player"), 0),
		maxMana = ns.Number(UnitPowerMax and UnitPowerMax("player", manaType), 0),
		zone = P.ReadZoneContext(),
	}
	local realZone = PlainString(GetRealZoneText and GetRealZoneText()) or ""
	ctx.tooltipKey = table.concat({ ctx.playerLevel, ctx.zone.instanceType, realZone }, "#")
	ctx.key = table.concat({ ctx.tooltipKey, ctx.maxHealth, ctx.maxMana, table.concat(ctx.zone.names, "|") }, "#")
	return ctx
end

local function ClearAnalysisCache()
	wipe(tooltipCache)
	wipe(analysisCache)
	tooltipContext, analysisContext = nil, nil
	activeScan, lastScan = nil, nil
end
ConsumeMacros.ClearAnalysisCache = ClearAnalysisCache

local function NewScan(ctx, collectDiag)
	if not collectDiag then
		if ctx.tooltipKey ~= tooltipContext then
			wipe(tooltipCache)
			tooltipContext = ctx.tooltipKey
		end
		if ctx.key ~= analysisContext then
			wipe(analysisCache)
			analysisContext = ctx.key
		end
	end
	local bag = ns.Number(BACKPACK_CONTAINER, 0)
	return {
		ctx = ctx,
		bag = bag,
		lastBag = ns.Number(NUM_TOTAL_EQUIPPED_BAG_SLOTS, 4),
		slot = 1,
		slots = ns.Number(C_Container.GetContainerNumSlots(bag), 0),
		ignored = ConsumeMacros.cdb and ConsumeMacros.cdb.ignored or {},
		seen = {}, items = {}, pending = {},
		diag = collectDiag and {} or nil,
	}
end

local function AnalyzeBagSlot(scan, itemID, count)
	local diag = scan.diag
	local cached = not diag and analysisCache[itemID]
	if cached then
		return cached.parsed
	end
	local name, _, _, _, reqLevel, _, _, _, _, _, _, classID, subclassID = C_Item.GetItemInfo(itemID)
	if not name then
		scan.pending[itemID] = true
		scan.missingInfo = true
		if diag then diag[#diag + 1] = ("item:%d uncached"):format(itemID) end
		return
	end

	local consumableClass = Enum and Enum.ItemClass and Enum.ItemClass.Consumable or 0
	local miscClass = Enum and Enum.ItemClass and Enum.ItemClass.Miscellaneous or 15
	if not (P.KNOWN_ITEMS[itemID] or classID == consumableClass
		or (classID == miscClass and C_Item.GetItemSpell and C_Item.GetItemSpell(itemID))) then
		if not diag then analysisCache[itemID] = {} end
		return
	end

	local lines = not diag and tooltipCache[itemID]
	if not lines then
		local tip = C_TooltipInfo and type(C_TooltipInfo.GetBagItem) == "function"
			and C_TooltipInfo.GetBagItem(scan.bag, scan.slot)
		lines = tip and tip.lines or nil
		if not diag then tooltipCache[itemID] = lines end
	end
	local parsed, reason = P.AnalyzeItem(itemID, {
		name = PlainString(name) or ("item:" .. itemID),
		reqLevel = reqLevel,
		classID = classID,
		subclassID = subclassID,
		count = count,
	}, lines, scan.ctx)
	if not diag then
		if lines then
			analysisCache[itemID] = { parsed = parsed }
		else
			-- Try again if the client supplied item data but the tooltip was incomplete.
			scan.incomplete = true
			scan.pending[itemID] = true
		end
	elseif parsed then
		diag[#diag + 1] = ("%d %s (%s/%s) -> %s food=%d drink=%d hp=%d mp=%d band=%d"):format(
			itemID, parsed.name, tostring(classID), tostring(subclassID), tostring(parsed.kind),
			parsed.food, parsed.drink, parsed.combatHeal, parsed.combatMana, parsed.bandage)
	else
		diag[#diag + 1] = ("%d %s (%s/%s) -> skip:%s"):format(
			itemID, PlainString(name) or "?", tostring(classID), tostring(subclassID), tostring(reason))
	end
	return parsed
end

local function ReadBagSlot(scan)
	local info = C_Container.GetContainerItemInfo(scan.bag, scan.slot)
	local itemID = info and ns.Number(info.itemID)
	if not itemID then return end
	local seen = scan.seen[itemID]
	if seen ~= nil then
		if seen then seen.count = seen.count + ns.Number(info.stackCount, 1) end
	elseif scan.ignored[itemID] then
		scan.seen[itemID] = false
		if scan.diag then scan.diag[#scan.diag + 1] = ("item:%d ignored"):format(itemID) end
	else
		local count = ns.Number(info.stackCount, 1)
		local parsed = AnalyzeBagSlot(scan, itemID, count)
		scan.seen[itemID] = parsed or false
		if parsed then
			parsed.count = count
			scan.items[#scan.items + 1] = parsed
		end
	end
end

local function AdvanceScan(scan, deadline)
	while scan.bag <= scan.lastBag do
		while scan.slot <= scan.slots do
			ReadBagSlot(scan)
			scan.slot = scan.slot + 1
			if deadline and debugprofilestop() >= deadline then return false end
		end
		scan.bag, scan.slot = scan.bag + 1, 1
		if scan.bag <= scan.lastBag then
			scan.slots = ns.Number(C_Container.GetContainerNumSlots(scan.bag), 0)
		end
	end
	return true
end

local function ScanBags(collectDiag)
	local scan = NewScan(ReadContext(), collectDiag)
	AdvanceScan(scan)
	return scan.items, scan.missingInfo == true, scan.diag
end
ConsumeMacros.ScanBags = ScanBags

---------------------------------------------------------------------------
-- Macro creation & updates (strictly outside combat)
---------------------------------------------------------------------------
local function MacroLimits()
	local consts = Constants and Constants.MacroConsts
	local maxAcc = consts and ns.Number(consts.MAX_ACCOUNT_MACROS, 120) or 120
	local maxChar = consts and ns.Number(consts.MAX_CHARACTER_MACROS, 30) or 30
	return maxAcc, maxChar
end

local function FindCharacterMacro(aliases)
	if not (GetNumMacros and GetMacroInfo) then
		return nil
	end
	local _, numChar = GetNumMacros()
	numChar = ns.Number(numChar, 0)
	local maxAcc = MacroLimits()
	for offset = 1, numChar do
		local index = maxAcc + offset
		local name, texture, body = GetMacroInfo(index)
		name = PlainString(name)
		if name then
			for _, candidate in ipairs(aliases) do
				if name == candidate then
					return index, name, texture, PlainString(body) or ""
				end
			end
		end
	end
	return nil
end

local function IsEditingMacroText()
	local frame = rawget(_G, "MacroFrame")
	local box = rawget(_G, "MacroFrameText")
	return frame and frame.IsShown and frame:IsShown() == true
		and box and box.HasFocus and box:HasFocus() == true
end

local function EnsureMacro(targetName, aliases, desiredBody)
	if not (CreateMacro and EditMacro and GetNumMacros and GetMacroInfo) then
		return nil, false
	end
	local index, _, _, body = FindCharacterMacro(aliases)
	if index then
		if body ~= desiredBody then
			EditMacro(index, nil, nil, desiredBody)
			return index, true
		end
		return index, false
	end
	local _, numChar = GetNumMacros()
	local _, maxChar = MacroLimits()
	if ns.Number(numChar, 0) >= maxChar then
		if not fullWarned then
			fullWarned = true
			ns.Print(L.CONSUMEMACROS_FULL)
		end
		return nil, false
	end
	local created = CreateMacro(targetName, QUESTION_ICON, desiredBody, true)
	return created, true
end

local function HpMacroName()
	return L.CONSUMEMACROS_MACRO_HP or "FP Food"
end

local function MpMacroName()
	return L.CONSUMEMACROS_MACRO_MP or "FP Drink"
end

local function ApplySelection(items, announce)
	local buffs = P.ReadActiveBuffs()
	local selection = P.Select(items, ConsumeMacros.db, buffs)
	lastSelection = selection
	hasBuffRelevantItems = selection.buffRelevant

	local hpBody = P.BuildMacroBody(selection.hp)
	local mpBody = P.BuildMacroBody(selection.mp)
	local hpIdx, hpChanged = EnsureMacro(HpMacroName(), HP_MACRO_NAMES, hpBody)
	local mpIdx, mpChanged = EnsureMacro(MpMacroName(), MP_MACRO_NAMES, mpBody)

	if announce and (hpIdx or mpIdx) then
		ns.Print(L.CONSUMEMACROS_UPDATED, HpMacroName(), MpMacroName())
	end
	return hpChanged or mpChanged
end
local function CancelAutomatic()
	activeScan = nil
	if debounceTimer then
		debounceTimer:Cancel()
		debounceTimer = nil
	end
end

local UpdateNow, ScheduleUpdate
local combatAnnounce, combatManual = false, false

local function CanUpdate(announce, manual)
	if not ConsumeMacros.db.enabled then
		return false
	end
	if InCombatLockdown() then
		combatAnnounce = combatAnnounce or announce
		combatManual = combatManual or manual
		if not combatQueued then
			combatQueued = true
			ns.RunOutOfCombat(function()
				local announceAfterCombat, manualAfterCombat = combatAnnounce, combatManual
				combatQueued, combatAnnounce, combatManual = false, false, false
				if manualAfterCombat then
					UpdateNow(announceAfterCombat)
				else
					ScheduleUpdate()
				end
			end)
		end
		if announce then ns.Print(L.CONSUMEMACROS_COMBAT_WAIT) end
		return false
	end
	return not IsEditingMacroText()
end

UpdateNow = function(announce)
	lastScan = nil
	if not CanUpdate(announce, true) then return false end
	CancelAutomatic()
	if announce then ClearAnalysisCache() end
	local scan = NewScan(ReadContext())
	AdvanceScan(scan)
	scan.seen = nil
	lastScan = scan
	return ApplySelection(scan.items, announce)
end
ConsumeMacros.UpdateNow = UpdateNow

local function StartAutomaticUpdate()
	if not CanUpdate(false) then return end
	local ctx = ReadContext()
	if lastScan and lastScan.ctx.key == ctx.key and not lastScan.incomplete then
		ApplySelection(lastScan.items)
		return
	end
	local scan = NewScan(ctx)
	activeScan = scan
	local function Step()
		if activeScan ~= scan then return end
		if not CanUpdate(false) then
			activeScan = nil
			return
		end
		local done = AdvanceScan(scan, debugprofilestop() + SCAN_BUDGET)
		if activeScan ~= scan then return end
		if not done then
			ns.NextFrame("ConsumeMacros.Update: bag scan", Step)
			return
		end
		activeScan = nil
		if scan.ctx.key ~= ReadContext().key then
			ScheduleUpdate()
			return
		end
		scan.seen = nil
		lastScan = scan
		ApplySelection(scan.items)
	end
	ns.NextFrame("ConsumeMacros.Update: bag scan", Step)
end

ScheduleUpdate = function(delay)
	if not ConsumeMacros.db.enabled then return end
	CancelAutomatic()
	debounceTimer = ns.NewTimer("ConsumeMacros.Update", delay or UPDATE_DELAY, function()
		debounceTimer = nil
		StartAutomaticUpdate()
	end)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function RefreshBags()
	lastScan = nil
	ScheduleUpdate()
end

ConsumeMacros.BAG_UPDATE_DELAYED = RefreshBags
ConsumeMacros.ZONE_CHANGED_NEW_AREA = RefreshBags
ConsumeMacros.ZONE_CHANGED = RefreshBags
ConsumeMacros.ZONE_CHANGED_INDOORS = RefreshBags
ConsumeMacros.PLAYER_LEVEL_UP = RefreshBags

function ConsumeMacros:BAG_UPDATE(_, bag)
	bag = ns.Number(bag)
	if bag and bag >= ns.Number(BACKPACK_CONTAINER, 0) and bag <= ns.Number(NUM_TOTAL_EQUIPPED_BAG_SLOTS, 4) then
		-- A slot may change between scan frames, before BAG_UPDATE_DELAYED starts the next scan.
		activeScan, lastScan = nil, nil
	end
end

function ConsumeMacros:GET_ITEM_INFO_RECEIVED(_, itemID, success)
	itemID = ns.Number(itemID)
	if itemID and not ns.Secret(success) and success == true
		and ((activeScan and activeScan.pending[itemID]) or (lastScan and lastScan.pending[itemID])) then
		RefreshBags()
	end
end

-- Profession skill changes turn red "requires" lines (e.g. on bandages) white.
function ConsumeMacros:SKILL_LINES_CHANGED()
	ClearAnalysisCache()
	ScheduleUpdate()
end

function ConsumeMacros:UNIT_AURA(_, unit)
	if not ns.Secret(unit) and unit == "player" and hasBuffRelevantItems and not InCombatLockdown()
		and not (debounceTimer or activeScan) then
		ScheduleUpdate(AURA_UPDATE_DELAY)
	end
end

local function SyncEvents()
	local on = ConsumeMacros.db.enabled
	ConsumeMacros:ToggleEvent("BAG_UPDATE", on)
	ConsumeMacros:ToggleEvent("BAG_UPDATE_DELAYED", on)
	ConsumeMacros:ToggleEvent("ZONE_CHANGED_NEW_AREA", on)
	ConsumeMacros:ToggleEvent("ZONE_CHANGED", on)
	ConsumeMacros:ToggleEvent("ZONE_CHANGED_INDOORS", on)
	ConsumeMacros:ToggleEvent("PLAYER_LEVEL_UP", on)
	ConsumeMacros:ToggleEvent("GET_ITEM_INFO_RECEIVED", on)
	ConsumeMacros:ToggleEvent("SKILL_LINES_CHANGED", on)
	ConsumeMacros:TogglePlayerEvent("UNIT_AURA", on)
	if not on then
		CancelAutomatic()
		lastScan = nil
	end
end

---------------------------------------------------------------------------
-- Direct controls inside Blizzard's MacroFrame
---------------------------------------------------------------------------
local function ToggleOption(key)
	ns.SetOption("ConsumeMacros", key, not ConsumeMacros.db[key])
end

local function PickupManagedMacro(aliases)
	if InCombatLockdown() then
		ns.Print(L.CONSUMEMACROS_COMBAT_WAIT)
		return
	end
	if not ConsumeMacros.db.enabled then
		ns.SetOption("ConsumeMacros", "enabled", true)
	end
	local index = FindCharacterMacro(aliases)
	if not index then
		UpdateNow(false)
		index = FindCharacterMacro(aliases)
	end
	if index and PickupMacro then
		PickupMacro(index)
	else
		ns.Print(L.CONSUMEMACROS_FULL)
	end
end

local function CurrentItemSummary()
	if not lastSelection then
		return nil
	end
	local hpName = lastSelection.hp.mainOut and lastSelection.hp.mainOut.name or "-"
	local hpCombat = lastSelection.hp.combat and lastSelection.hp.combat.name or "-"
	local mpName = lastSelection.mp.mainOut and lastSelection.mp.mainOut.name or "-"
	local mpCombat = lastSelection.mp.combat and lastSelection.mp.combat.name or "-"
	return ("%s: %s / %s\n%s: %s / %s"):format(
		HpMacroName(), hpName, hpCombat,
		MpMacroName(), mpName, mpCombat
	)
end

local function CollectCurrentItems()
	local list, seen = {}, {}
	if not lastSelection then
		return list
	end
	local function Add(item)
		if item and item.itemID and not seen[item.itemID] then
			seen[item.itemID] = true
			list[#list + 1] = item
		end
	end
	for _, slot in ipairs({ lastSelection.hp, lastSelection.mp }) do
		Add(slot.mainOut)
		Add(slot.combat)
		Add(slot.shiftCombat)
		Add(slot.altCombat)
		Add(slot.shiftOut)
		Add(slot.alt)
	end
	return list
end

local function Diagnose()
	local items, _, diag = ScanBags(true)
	local buffs = P.ReadActiveBuffs()
	local selection = P.Select(items, ConsumeMacros.db, buffs)
	local zone = P.ReadZoneContext()
	ns.PrintAlways("ConsumeMacros: lvl=%s zone=%s (%s) items=%d",
		tostring(ns.Number(UnitLevel and UnitLevel("player"), 0)),
		table.concat(zone.names, "/"), zone.instanceType, #items)
	for _, line in ipairs(diag or {}) do
		ns.PrintAlways("  %s", line)
	end
	ns.PrintAlways("  %s: %s", HpMacroName(), P.BuildMacroBody(selection.hp):gsub("\n", " | "))
	ns.PrintAlways("  %s: %s", MpMacroName(), P.BuildMacroBody(selection.mp):gsub("\n", " | "))
end
ConsumeMacros.Diagnose = Diagnose

local function OpenMacroMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(L.CONSUMEMACROS_TITLE)
		ns.AddSortedMenuEntries(root, function(menu)
			menu:CreateCheckbox(L.CONSUMEMACROS_ENABLE, function()
				return ConsumeMacros.db.enabled
			end, function()
				ToggleOption("enabled")
			end)
			menu:CreateCheckbox(L.CONSUMEMACROS_CONJURED, function()
				return ConsumeMacros.db.preferConjured
			end, function()
				ToggleOption("preferConjured")
			end)
			menu:CreateCheckbox(L.CONSUMEMACROS_ZONE, function()
				return ConsumeMacros.db.preferZone
			end, function()
				ToggleOption("preferZone")
			end)
			menu:CreateCheckbox(L.CONSUMEMACROS_HEALTHSTONE, function()
				return ConsumeMacros.db.preferHealthstone
			end, function()
				ToggleOption("preferHealthstone")
			end)
			menu:CreateCheckbox(L.CONSUMEMACROS_SPECIAL, function()
				return ConsumeMacros.db.suggestSpecialBuffs
			end, function()
				ToggleOption("suggestSpecialBuffs")
			end)
			menu:CreateCheckbox(L.CONSUMEMACROS_MODIFIERS, function()
				return ConsumeMacros.db.useModifiers
			end, function()
				ToggleOption("useModifiers")
			end)

			menu:CreateButton(L.CONSUMEMACROS_PICKUP_HP:format(HpMacroName()), function()
				PickupManagedMacro(HP_MACRO_NAMES)
			end)
			menu:CreateButton(L.CONSUMEMACROS_PICKUP_MP:format(MpMacroName()), function()
				PickupManagedMacro(MP_MACRO_NAMES)
			end)
			menu:CreateButton(L.CONSUMEMACROS_UPDATE_NOW, function()
				if not ConsumeMacros.db.enabled then
					ns.SetOption("ConsumeMacros", "enabled", true)
					return
				end
				UpdateNow(true)
			end)
			menu:CreateButton(L.CONSUMEMACROS_DIAGNOSE, Diagnose)

			local currentItems = CollectCurrentItems()
			if #currentItems > 0 then
				local ignoreSub = menu:CreateButton(L.CONSUMEMACROS_IGNORE_MENU)
				for _, item in ipairs(currentItems) do
					ignoreSub:CreateButton(item.name, function()
						ConsumeMacros.cdb.ignored[item.itemID] = true
						UpdateNow(false)
					end)
				end
			end

			local ignored = ConsumeMacros.cdb and ConsumeMacros.cdb.ignored
			if ignored and next(ignored) then
				local unignoreSub = menu:CreateButton(L.CONSUMEMACROS_IGNORED_LIST)
				for itemID in pairs(ignored) do
					local name = C_Item and PlainString(C_Item.GetItemInfo(itemID)) or ("item:" .. itemID)
					unignoreSub:CreateButton(name, function()
						ignored[itemID] = nil
						UpdateNow(false)
					end)
				end
				unignoreSub:CreateDivider()
				unignoreSub:CreateButton(L.CONSUMEMACROS_IGNORE_CLEAR, function()
					wipe(ignored)
					UpdateNow(false)
				end)
			end
		end)
	end)
end

local function SetupMacroFrameButton()
	if macroButton or not MacroFrame then
		return
	end
	macroButton = CreateFrame("Button", "ForeverPlusConsumeMacrosButton", MacroFrame, "UIPanelButtonTemplate")
	macroButton:SetSize(84, 22)
	if MacroDeleteButton and MacroNewButton then
		macroButton:SetPoint("LEFT", MacroDeleteButton, "RIGHT", 4, 0)
		macroButton:SetPoint("RIGHT", MacroNewButton, "LEFT", -4, 0)
	else
		macroButton:SetPoint("BOTTOM", MacroFrame, "BOTTOM", -40, 4)
	end
	macroButton:SetText(L.CONSUMEMACROS_BUTTON)
	macroButton:SetScript("OnClick", ns.Measured("ConsumeMacros: MacroMenu", function(self)
		OpenMacroMenu(self)
	end))
	macroButton:SetScript("OnEnter", ns.Measured("ConsumeMacros: MacroTip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(L.CONSUMEMACROS_TITLE, 1, 0.82, 0)
		GameTooltip:AddLine(L.CONSUMEMACROS_BUTTON_TIP, 1, 1, 1, true)
		local summary = ConsumeMacros.db.enabled and CurrentItemSummary()
		if summary then
			GameTooltip:AddLine(" ")
			GameTooltip:AddLine(summary, 0.7, 0.9, 1, true)
		end
		GameTooltip:Show()
	end))
	macroButton:SetScript("OnLeave", GameTooltip_Hide)

	if MacroFrameText and MacroFrameText.HookScript then
		MacroFrameText:HookScript("OnEditFocusLost", ns.Measured("ConsumeMacros: EditFocusLost", function()
			if ConsumeMacros.db.enabled then
				ScheduleUpdate(UPDATE_DELAY)
			end
		end))
	end
end
ConsumeMacros.SetupMacroFrameButton = SetupMacroFrameButton

---------------------------------------------------------------------------
-- Lifecycle & Options
---------------------------------------------------------------------------
function ConsumeMacros:OnLogin()
	SyncEvents()
	if self.db.enabled then
		ScheduleUpdate(UPDATE_DELAY)
	end
	ns.OnAddOnLoaded("Blizzard_MacroUI", SetupMacroFrameButton)
end

function ConsumeMacros:OnOptionChanged(key, value)
	SyncEvents()
	if key == "enabled" then
		fullWarned = false
		if value then
			UpdateNow(true)
		end
	elseif self.db.enabled then
		UpdateNow(false)
	end
end

ConsumeMacros.options = {
	{ key = "enabled", type = "toggle", name = L.CONSUMEMACROS_ENABLE, desc = L.CONSUMEMACROS_ENABLE_DESC, new = true },
	{ key = "preferZone", type = "toggle", parent = "enabled", name = L.CONSUMEMACROS_ZONE, desc = L.CONSUMEMACROS_ZONE_DESC, new = true },
	{ key = "preferConjured", type = "toggle", parent = "enabled", name = L.CONSUMEMACROS_CONJURED, desc = L.CONSUMEMACROS_CONJURED_DESC, new = true },
	{ key = "preferHealthstone", type = "toggle", parent = "enabled", name = L.CONSUMEMACROS_HEALTHSTONE, desc = L.CONSUMEMACROS_HEALTHSTONE_DESC, new = true },
	{ key = "suggestSpecialBuffs", type = "toggle", parent = "enabled", name = L.CONSUMEMACROS_SPECIAL, desc = L.CONSUMEMACROS_SPECIAL_DESC, new = true },
	{ key = "useModifiers", type = "toggle", parent = "enabled", name = L.CONSUMEMACROS_MODIFIERS, desc = L.CONSUMEMACROS_MODIFIERS_DESC, new = true },
	{ type = "button", name = L.CONSUMEMACROS_UPDATE_NOW, text = L.CONSUMEMACROS_UPDATE_BTN, desc = L.CONSUMEMACROS_UPDATE_DESC, func = function()
		if not ConsumeMacros.db.enabled then
			ns.SetOption("ConsumeMacros", "enabled", true)
			return
		end
		UpdateNow(true)
	end },
}
