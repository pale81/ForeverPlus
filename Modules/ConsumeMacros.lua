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
-- Reading an item tooltip is by far the most expensive part of a scan (about 10 ms per run
-- with a full bag). Its red lines (level, zone restriction) depend only on level and zone, so
-- the lines are kept until one of those changes. The analysis also depends on subzone and
-- maximum health/mana, which change often while riding or with buffs; it is redone from the
-- kept lines without reading the tooltips again.
local tooltipCache = {}
local tooltipContext
local analysisCache = {}
local analysisContext

local function TooltipKey(ctx)
	local realZone = PlainString(GetRealZoneText and GetRealZoneText()) or ""
	return table.concat({ ctx.playerLevel, ctx.zone.instanceType, realZone }, "#")
end

local function ContextKey(ctx)
	return table.concat({
		ctx.playerLevel, ctx.maxHealth, ctx.maxMana, ctx.zone.instanceType,
		table.concat(ctx.zone.names, "|"),
	}, "#")
end

local function ClearAnalysisCache()
	wipe(tooltipCache)
	tooltipContext = nil
	wipe(analysisCache)
	analysisContext = nil
end
ConsumeMacros.ClearAnalysisCache = ClearAnalysisCache

local function ScanBags(collectDiag)
	local maxBag = ns.Number(NUM_TOTAL_EQUIPPED_BAG_SLOTS, 4)
	local startBag = ns.Number(BACKPACK_CONTAINER, 0)
	local playerLevel = ns.Number(UnitLevel and UnitLevel("player"), 60)
	local maxHealth = ns.Number(UnitHealthMax and UnitHealthMax("player"), 0)
	local manaType = Enum and Enum.PowerType and Enum.PowerType.Mana or 0
	local maxMana = ns.Number(UnitPowerMax and UnitPowerMax("player", manaType), 0)
	local zone = P.ReadZoneContext()
	local ignored = ConsumeMacros.cdb and ConsumeMacros.cdb.ignored or {}

	local byID, order = {}, {}
	local missingInfo = false
	local diag = collectDiag and {} or nil

	for bag = startBag, maxBag do
		local slots = ns.Number(C_Container.GetContainerNumSlots(bag), 0)
		for slot = 1, slots do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local itemID = info and ns.Number(info.itemID)
			if itemID then
				if ignored[itemID] then
					if diag and not byID[itemID] then
						byID[itemID] = true
						diag[#diag + 1] = ("item:%d ignored"):format(itemID)
					end
				else
					local rec = byID[itemID]
					if rec then
						rec.count = rec.count + ns.Number(info.stackCount, 1)
					else
						rec = {
							itemID = itemID,
							bag = bag,
							slot = slot,
							count = ns.Number(info.stackCount, 1),
						}
						byID[itemID] = rec
						order[#order + 1] = rec
					end
				end
			end
		end
	end

	local ctx = {
		playerLevel = playerLevel,
		maxHealth = maxHealth,
		maxMana = maxMana,
		zone = zone,
	}

	local consumableClass = Enum and Enum.ItemClass and Enum.ItemClass.Consumable or 0
	local miscClass = Enum and Enum.ItemClass and Enum.ItemClass.Miscellaneous or 15
	local items = {}

	local tooltipKey = TooltipKey(ctx)
	if tooltipKey ~= tooltipContext then
		wipe(tooltipCache)
		tooltipContext = tooltipKey
	end
	local contextKey = ContextKey(ctx)
	if contextKey ~= analysisContext then
		wipe(analysisCache)
		analysisContext = contextKey
	end

	for _, rec in ipairs(order) do
		local name, _, _, _, reqLevel, _, _, _, _, _, _, classID, subclassID = C_Item.GetItemInfo(rec.itemID)
		local cached = not diag and analysisCache[rec.itemID]
		if not name then
			missingInfo = true
			if diag then diag[#diag + 1] = ("item:%d uncached"):format(rec.itemID) end
		elseif cached then
			if cached.parsed then
				cached.parsed.count = rec.count
				items[#items + 1] = cached.parsed
			end
		elseif P.KNOWN_ITEMS[rec.itemID] or classID == consumableClass
			or (classID == miscClass and C_Item.GetItemSpell and C_Item.GetItemSpell(rec.itemID)) then
			local lines = not diag and tooltipCache[rec.itemID]
			if not lines then
				local tip = C_TooltipInfo and type(C_TooltipInfo.GetBagItem) == "function"
					and C_TooltipInfo.GetBagItem(rec.bag, rec.slot)
				lines = tip and tip.lines or nil
				tooltipCache[rec.itemID] = lines
			end
			local parsed, reason = P.AnalyzeItem(rec.itemID, {
				name = PlainString(name) or ("item:" .. rec.itemID),
				reqLevel = reqLevel,
				classID = classID,
				subclassID = subclassID,
				count = rec.count,
			}, lines, ctx)
			-- Without tooltip lines the analysis is incomplete: try again next scan.
			if lines then
				analysisCache[rec.itemID] = { parsed = parsed }
			end
			if parsed then
				items[#items + 1] = parsed
				if diag then
					diag[#diag + 1] = ("%d %s (%s/%s) -> %s food=%d drink=%d hp=%d mp=%d band=%d"):format(
						rec.itemID, parsed.name, tostring(classID), tostring(subclassID),
						tostring(parsed.kind), parsed.food, parsed.drink,
						parsed.combatHeal, parsed.combatMana, parsed.bandage)
				end
			elseif diag then
				diag[#diag + 1] = ("%d %s (%s/%s) -> skip:%s"):format(
					rec.itemID, PlainString(name) or "?", tostring(classID), tostring(subclassID),
					tostring(reason))
			end
		end
	end

	return items, missingInfo, diag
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

local function UpdateNow(announce)
	if not ConsumeMacros.db.enabled then
		return false
	end
	if InCombatLockdown() then
		if not combatQueued then
			combatQueued = true
			ns.RunOutOfCombat(function()
				combatQueued = false
				UpdateNow(announce)
			end)
		end
		if announce then
			ns.Print(L.CONSUMEMACROS_COMBAT_WAIT)
		end
		return false
	end
	if IsEditingMacroText() then
		return false
	end

	if announce then
		ClearAnalysisCache() -- a manual update always rereads every tooltip
	end
	local items = ScanBags()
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
ConsumeMacros.UpdateNow = UpdateNow

local function ScheduleUpdate(delay)
	if not ConsumeMacros.db.enabled then
		return
	end
	if debounceTimer then
		debounceTimer:Cancel()
	end
	debounceTimer = ns.NewTimer("ConsumeMacros.Update", delay or UPDATE_DELAY, function()
		debounceTimer = nil
		UpdateNow(false)
	end)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
function ConsumeMacros:BAG_UPDATE_DELAYED()
	ScheduleUpdate(UPDATE_DELAY)
end

function ConsumeMacros:ZONE_CHANGED_NEW_AREA()
	ScheduleUpdate(UPDATE_DELAY)
end

function ConsumeMacros:ZONE_CHANGED()
	ScheduleUpdate(UPDATE_DELAY)
end

function ConsumeMacros:ZONE_CHANGED_INDOORS()
	ScheduleUpdate(UPDATE_DELAY)
end

function ConsumeMacros:PLAYER_LEVEL_UP()
	ScheduleUpdate(UPDATE_DELAY)
end

function ConsumeMacros:GET_ITEM_INFO_RECEIVED()
	ScheduleUpdate(UPDATE_DELAY)
end

-- Profession skill changes turn red "requires" lines (e.g. on bandages) white.
function ConsumeMacros:SKILL_LINES_CHANGED()
	ClearAnalysisCache()
	ScheduleUpdate(UPDATE_DELAY)
end

function ConsumeMacros:UNIT_AURA(_, unit)
	if unit == "player" and hasBuffRelevantItems and not InCombatLockdown() then
		ScheduleUpdate(AURA_UPDATE_DELAY)
	end
end

local function SyncEvents()
	local on = ConsumeMacros.db.enabled
	ConsumeMacros:ToggleEvent("BAG_UPDATE_DELAYED", on)
	ConsumeMacros:ToggleEvent("ZONE_CHANGED_NEW_AREA", on)
	ConsumeMacros:ToggleEvent("ZONE_CHANGED", on)
	ConsumeMacros:ToggleEvent("ZONE_CHANGED_INDOORS", on)
	ConsumeMacros:ToggleEvent("PLAYER_LEVEL_UP", on)
	ConsumeMacros:ToggleEvent("GET_ITEM_INFO_RECEIVED", on)
	ConsumeMacros:ToggleEvent("SKILL_LINES_CHANGED", on)
	ConsumeMacros:ToggleEvent("UNIT_AURA", on)
	if not on and debounceTimer then
		debounceTimer:Cancel()
		debounceTimer = nil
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
