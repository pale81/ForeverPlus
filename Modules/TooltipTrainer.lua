-- Tooltip: Trainer: the item a recipe makes is compared with the equipped items, in
local _, ns = ...
local L = ns.L
local Tooltip = ns:GetModule("Tooltip")
local P = ns.TooltipPrivate
local AddChatQuestLevel, ClearSpacer, HideChatItemArrow = P.AddChatQuestLevel, P.ClearSpacer, P.HideChatItemArrow
local HideChatItemTooltip, HideCompareArrows, HookBronzeBorders = P.HideChatItemTooltip, P.HideCompareArrows, P.HookBronzeBorders
local ClearCompareArrows, FormatFoodTooltip = P.ClearCompareArrows, P.FormatFoodTooltip
local IsSecretData, Layout, LayoutCompareArrow, OnChatItemLinkEnter = P.IsSecretData, P.Layout, P.LayoutCompareArrow, P.OnChatItemLinkEnter
local OnChatItemLinkLeave, OnInspectReady, OnItemTooltip = P.OnChatItemLinkLeave, P.OnInspectReady, P.OnItemTooltip
local OnObjectTooltip, OnSpellTooltip, OnTooltipAddMoney, OnUnitTooltip = P.OnObjectTooltip, P.OnSpellTooltip, P.OnTooltipAddMoney, P.OnUnitTooltip
local OnWeaponBuffAura, OnWeaponBuffItem, OnWeaponBuffSpell = P.OnWeaponBuffAura, P.OnWeaponBuffItem, P.OnWeaponBuffSpell
local RefreshWanderlustHover, ReserveHealthBarSpace = P.RefreshWanderlustHover, P.ReserveHealthBarSpace
local ResetBronzeBorders, Secret, SetupHealthBar, ShowHoverName = P.ResetBronzeBorders, P.Secret, P.SetupHealthBar, P.ShowHoverName
local UpdateCompareArrows, compareArrows = P.UpdateCompareArrows, P.compareArrows

---------------------------------------------------------------------------
-- Trainer: the item a recipe makes is compared with the equipped items, in
-- tooltips of our own (Blizzard's comparison tooltips stay untouched).
---------------------------------------------------------------------------
local compareTips = {}
local MAX_NAME_LINES = 12

local function CompareTip(index)
	local tip = compareTips[index]
	if not tip then
		tip = CreateFrame("GameTooltip", "ForeverPlusCompareTooltip" .. index, UIParent, "ShoppingTooltipTemplate")
		compareTips[index] = tip
	end
	return tip
end

local function HideCompareTips()
	for _, tip in ipairs(compareTips) do
		tip:Hide()
	end
end

-- Item made by the trainer service: the item link where the client offers
-- one, else an item named in the tooltip that is known to the client.
local function TrainerItem(index)
	local getLink = _G.GetTrainerServiceItemLink
	if getLink then
		local ok, link = pcall(getLink, index)
		if ok and type(link) == "string" and link:find("|Hitem:", 1, true) then
			return link
		end
	end
	local data = GameTooltip:GetPrimaryTooltipData()
	if type(data) ~= "table" or type(data.lines) ~= "table" then
		return nil
	end
	if type(data.id) == "number" and C_TradeSkillUI and C_TradeSkillUI.GetRecipeOutputItemData then
		local ok, output = pcall(C_TradeSkillUI.GetRecipeOutputItemData, data.id)
		if ok and type(output) == "table" and (output.hyperlink or output.itemID) then
			return output.hyperlink or output.itemID
		end
	end
	for i = 2, math.min(#data.lines, MAX_NAME_LINES) do
		local text = data.lines[i].leftText
		if type(text) == "string" and text ~= "" and not Secret(text) then
			local itemID, _, _, equipLoc = C_Item.GetItemInfoInstant(text)
			if itemID and equipLoc and equipLoc ~= "" then
				return itemID
			end
		end
	end
end

local function ShowTrainerCompare(tooltip, index)
	HideCompareTips()
	if not Tooltip.db.trainerCompare or tooltip:IsForbidden() or type(index) ~= "number" then
		return
	end
	local item = TrainerItem(index)
	local equipLoc = item and select(4, C_Item.GetItemInfoInstant(item))
	local slots = equipLoc and ns.EquipSlots and ns.EquipSlots(equipLoc)
	if not slots then
		return
	end
	local shown = {}
	for _, slot in ipairs(slots) do
		if GetInventoryItemLink("player", slot) then
			local tip = CompareTip(#shown + 1)
			tip:SetOwner(tooltip, "ANCHOR_NONE")
			tip:SetScale(tooltip:GetScale())
			tip:SetInventoryItem("player", slot)
			tip.CompareHeader.Label:SetText(EQUIPPED)
			tip.CompareHeader:SetWidth(tip.CompareHeader.Label:GetWidth() + 20)
			tip.CompareHeader:Show()
			shown[#shown + 1] = tip
		end
	end
	if #shown == 0 then
		return
	end
	-- Beside the tooltip, on the side with room; a second one goes further out.
	-- A tooltip hanging off a restricted region (the dialog bubble at an NPC's nameplate) cannot be measured: the
	-- call is an error, not nil. Then the cursor stands in for its edge.
	local width = 0
	for _, tip in ipairs(shown) do
		tip:ClearAllPoints()
		local ok, value = pcall(tip.GetWidth, tip)
		width = width + (ok and ns.Number(value, 0) or 0)
	end
	local ok, edge = pcall(tooltip.GetRight, tooltip)
	if not ok then
		edge = ns.Number(GetCursorPosition(), 0) / tooltip:GetEffectiveScale() + 300
	end
	local right = ns.Number(edge, 0) * tooltip:GetEffectiveScale()
	local toRight = right + width * tooltip:GetEffectiveScale() <= ns.Number(GetScreenWidth(), 0) * ns.Number(UIParent:GetEffectiveScale(), 1)
	local previous = tooltip
	for _, tip in ipairs(shown) do
		tip:ClearAllPoints()
		if toRight then
			tip:SetPoint("TOPLEFT", previous, "TOPRIGHT")
		else
			tip:SetPoint("TOPRIGHT", previous, "TOPLEFT")
		end
		tip:Show()
		previous = tip
	end
end

local function HasSecretData(value, seen)
	if IsSecretData(value) then
		return true
	end
	if type(value) ~= "table" then
		return false
	end
	seen = seen or {}
	if seen[value] then
		return false
	end
	seen[value] = true
	for key, field in pairs(value) do
		if IsSecretData(key) or HasSecretData(field, seen) then
			return true
		end
	end
	return false
end

local function CanRefreshTooltip(tooltip, unitLootOnly, includeSpells)
	local entries = tooltip.infoList
	if IsSecretData(entries) or type(entries) ~= "table" then
		return false
	end
	local hasExtras = false
	local types = Enum.TooltipDataType
	for i, info in ipairs(entries) do
		if IsSecretData(info) then
			return false
		end
		local data = info.tooltipData
		if HasSecretData(data) then
			return false
		end
		local kind = data and data.type
		if unitLootOnly then
			if i == 1 then
				local loot = ns:GetModule("LootSources")
				local hunter = ns:GetModule("HunterPets")
				local chronicle = ns:GetModule("Chronicle")
				local refreshUnit = (loot and loot.ShouldRefreshUnitLoot and loot.ShouldRefreshUnitLoot(data))
					or (hunter and hunter.ShouldRefreshUnitTooltip and hunter.ShouldRefreshUnitTooltip(data))
					or (chronicle and chronicle.ShouldRefreshUnitTooltip and chronicle.ShouldRefreshUnitTooltip(data))
				if kind ~= types.Unit or not refreshUnit then
					return false
				end
				hasExtras = true
			end
		elseif kind == types.Item or kind == types.Unit or kind == types.Spell then
			hasExtras = true
		elseif includeSpells and (kind == types.Spell or kind == types.Macro) then
			hasExtras = true
		elseif includeSpells and i == 1 and kind == types.UnitAura
			and (P.WeaponBuffAuraArgs(info) or P.IsAuraSourceInfo(info)) then
			hasExtras = true
		end
	end
	if not hasExtras then
		return false
	end

	-- Blizzard discards cached data for each getter during RefreshData. Check the
	-- live result too: text, colours and line rules may have become restricted.
	for _, info in ipairs(entries) do
		local name, args = info.getterName, info.getterArgs
		if IsSecretData(name) or HasSecretData(args) or Secret(info.getterFunction) or info.getterFunction then
			return false
		end
		if name then
			local getter = C_TooltipInfo[name]
			if type(getter) ~= "function" then
				return false
			end
			local unit = name == "GetWorldCursor" and "mouseover" or name == "GetUnit" and args and args[1]
			if unit and C_Secrets and C_Secrets.ShouldUnitIdentityBeSecret and C_Secrets.ShouldUnitIdentityBeSecret(unit) then
				return false
			end
			local ok, data
			if args then
				ok, data = pcall(getter, unpack(args, 1, args.n or #args))
			else
				ok, data = pcall(getter)
			end
			if not ok or HasSecretData(data) or not data then
				return false
			end
		end
	end
	return true
end

local function RefreshTooltip(tooltip, unitLootOnly, includeSpells)
	if tooltip:IsShown() and not tooltip:IsForbidden() and CanRefreshTooltip(tooltip, unitLootOnly, includeSpells) then
		tooltip:RefreshData()
	end
end

function ns.RefreshGameTooltip(unitLootOnly)
	RefreshTooltip(GameTooltip, unitLootOnly)
end

function ns.RefreshTooltipFrame(tooltip, unitLootOnly)
	RefreshTooltip(tooltip, unitLootOnly)
end

local function HasShiftItemExtras(tooltip)
	if Tooltip.db.recipeUsage and P.IsRecipeUsageTooltip(tooltip) then
		return true
	end
	if Tooltip.db.buffAdvisorInfo and P.IsBuffAdvisorTooltip and P.IsBuffAdvisorTooltip(tooltip) then
		return true
	end
	local items = ns:GetModule("Items")
	if items and items.IsScoreTooltip and items.IsScoreTooltip(tooltip) then
		return true
	end
	local auction = ns:GetModule("Auction")
	if auction and auction.IsPriceTrendTooltip and auction.IsPriceTrendTooltip(tooltip) then
		return true
	end
	local chronicle = ns:GetModule("Chronicle")
	return chronicle and chronicle.IsChronicleItemTooltip and chronicle.IsChronicleItemTooltip(tooltip) or false
end

-- Pressing or releasing Shift rebuilds the open tooltip if its data can be replayed.
local function OnShiftChanged(_, _, key)
	if key == "LSHIFT" or key == "RSHIFT" then
		if P.HasAuraSource(GameTooltip) then
			RefreshTooltip(GameTooltip, false, true)
		else
			local itemShift = HasShiftItemExtras(GameTooltip)
			ns.RefreshGameTooltip(not Tooltip.db.shiftInfo and not itemShift)
		end
		if HasShiftItemExtras(ItemRefTooltip) then
			RefreshTooltip(ItemRefTooltip)
		end
	end
end

local function UpdateReagentSkillUpEvents(self)
	local enabled = self.db.reagentSkillUp
	self:ToggleEvent("TRADE_SKILL_SHOW", enabled, P.ScheduleSkillUpScan)
	self:ToggleEvent("TRADE_SKILL_LIST_UPDATE", enabled, P.ScheduleSkillUpScan)
	self:ToggleEvent("TRADE_SKILL_DATA_SOURCE_CHANGED", enabled, P.ScheduleSkillUpScan)
	self:ToggleEvent("TRADE_SKILL_CLOSE", enabled, P.CancelSkillUpScan)
	self:ToggleEvent("SKILL_LINES_CHANGED", enabled, P.PruneSkillUpProfessions)
	if enabled then
		P.PruneSkillUpProfessions()
	else
		P.CancelSkillUpScan()
	end
end

function Tooltip:OnLogin()
	self:RegisterEvent("UPDATE_MOUSEOVER_UNIT", ShowHoverName)
	self:RegisterEvent("MODIFIER_STATE_CHANGED", OnShiftChanged)
	EventRegistry:RegisterCallback("ChatFrame.OnHyperlinkEnter", ns.Measured("Tooltip: chat item enter", OnChatItemLinkEnter), self)
	EventRegistry:RegisterCallback("ChatFrame.OnHyperlinkLeave", ns.Measured("Tooltip: chat item leave", OnChatItemLinkLeave), self)
	self:ToggleEvent("INSPECT_READY", self.db.talentTree or self.db.hoverTalentIcon, OnInspectReady)
	UpdateReagentSkillUpEvents(self)
end

function Tooltip:OnOptionChanged(key)
	if key == "weaponBuffDPS" then
		RefreshTooltip(GameTooltip, false, true)
		RefreshTooltip(ItemRefTooltip, false, true)
	end
	if P.wanderlustHover and (key == "hoverName" or key == "hoverObjects") then
		RefreshWanderlustHover()
	end
	if key == "hoverLevel" and P.hover and P.hover:IsShown() and not P.hover.object then
		Layout(P.hover)
	end
	if key == "questIcon" then
		if P.hover and P.hover:IsShown() and not P.hover.object then
			Layout(P.hover)
		end
		ns.RefreshGameTooltip()
	end
	if key == "unitTarget" then
		if not self.db.unitTarget then
			P.HideUnitTarget(GameTooltip)
		end
		P.RefreshUnitTarget(GameTooltip)
	end
	if key == "foodBuffs" then
		ns.RefreshGameTooltip()
		RefreshTooltip(ItemRefTooltip)
	elseif key == "spellEfficiency" then
		ns.RefreshGameTooltip()
	end
	if key == "recipeUsage" and IsShiftKeyDown() then
		for _, tooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
			if P.IsRecipeUsageTooltip(tooltip) then
				RefreshTooltip(tooltip)
			end
		end
	end
	if key == "reagentSkillUp" then
		UpdateReagentSkillUpEvents(self)
		if self.db.reagentSkillUp then
			P.ScheduleSkillUpScan()
		end
		ns.RefreshGameTooltip()
		RefreshTooltip(ItemRefTooltip)
	elseif key == "reagentSkillUpMin" then
		ns.RefreshGameTooltip()
		RefreshTooltip(ItemRefTooltip)
	end
	if key == "buffAdvisorInfo" and IsShiftKeyDown() and P.IsBuffAdvisorTooltip then
		for _, tooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
			if P.IsBuffAdvisorTooltip(tooltip) then
				RefreshTooltip(tooltip)
			end
		end
	end
	if (key == "chatItemLinks" and not self.db.chatItemLinks) or (key == "chatQuestLinks" and not self.db.chatQuestLinks) then
		HideChatItemTooltip()
	end
	if key == "bronzeBorder" and not self.db.bronzeBorder then
		ResetBronzeBorders()
	end
	if key == "talentTree" or key == "hoverTalentIcon" then
		self:ToggleEvent("INSPECT_READY", self.db.talentTree or self.db.hoverTalentIcon, OnInspectReady)
	end
end

local function HideObjectHover()
	if P.hover and P.hover.object and not P.wanderlustHover then
		P.hover:Hide()
	end
end

function Tooltip:OnInitialize()
	SetupHealthBar()
	hooksecurefunc(GameTooltip, "Show", ns.Measured("Tooltip: Show", function(tooltip)
		FormatFoodTooltip(tooltip)
		ReserveHealthBarSpace(tooltip)
		if compareArrows[tooltip] and compareArrows[tooltip]:IsShown() then
			LayoutCompareArrow(tooltip)
		end
	end))
	if GameTooltip.FadeOut then
		hooksecurefunc(GameTooltip, "FadeOut", ns.Measured("Tooltip: FadeOut", HideObjectHover))
	end
	GameTooltip:HookScript("OnTooltipCleared", ns.Measured("Tooltip: cleared", function(tooltip)
		P.ClearUnitTarget()
		ClearSpacer(tooltip)
		HideObjectHover()
		tooltip.fpUnitSuffix, P.chatQuestLevelShown = nil, false
		HideChatItemArrow()
		ClearCompareArrows()
		HideCompareTips()
	end))
	GameTooltip:HookScript("OnHide", ns.Measured("Tooltip: hide", function()
		P.ClearUnitTarget()
		HideObjectHover()
		P.chatItemOwner, P.chatItemLink, P.chatQuestLevelShown = nil, nil, false
		HideChatItemArrow()
		ClearCompareArrows()
		HideCompareTips()
	end))
	local updateUnitTarget = ns.Measured("Tooltip: unit target", P.UpdateUnitTarget)
	GameTooltip:HookScript("OnUpdate", function(tooltip, elapsed)
		if P.HasUnitTarget() then
			updateUnitTarget(tooltip, elapsed)
		end
	end)
	if ItemRefTooltip then
		hooksecurefunc(ItemRefTooltip, "Show", ns.Measured("Tooltip: ItemRef Show", function(tooltip)
			if compareArrows[tooltip] and compareArrows[tooltip]:IsShown() then
				LayoutCompareArrow(tooltip)
			end
		end))
		ItemRefTooltip:HookScript("OnTooltipCleared", ns.Measured("Tooltip: ItemRef cleared", function(tooltip)
			ClearCompareArrows(tooltip)
		end))
		ItemRefTooltip:HookScript("OnHide", ns.Measured("Tooltip: ItemRef hide", function(tooltip)
			ClearCompareArrows(tooltip)
		end))
	end
	if TooltipComparisonManager and TooltipComparisonManager.RefreshItems then
		hooksecurefunc(TooltipComparisonManager, "RefreshItems", ns.Measured("Tooltip: compare arrow", UpdateCompareArrows))
	end
	if TooltipComparisonManager and TooltipComparisonManager.Clear then
		hooksecurefunc(TooltipComparisonManager, "Clear", ns.Measured("Tooltip: compare clear", function(manager)
			if not manager.tooltip then
				HideCompareArrows()
			end
		end))
	end
	HookBronzeBorders()
	if GameTooltip.SetTrainerService then
		hooksecurefunc(GameTooltip, "SetTrainerService", ns.Measured("Tooltip: trainer compare", ShowTrainerCompare))
	end
	-- The sell price line comes from a tooltip line rule that calls this global.
	if GameTooltip_OnTooltipAddMoney then
		hooksecurefunc("GameTooltip_OnTooltipAddMoney", ns.Measured("Tooltip: unit price money", OnTooltipAddMoney))
	end
	local foodBuffs = ns.Measured("Tooltip: food buffs", FormatFoodTooltip)
	if TooltipDataProcessor.AllTypes then
		TooltipDataProcessor.AddTooltipPostCall(TooltipDataProcessor.AllTypes, foodBuffs)
	else
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, foodBuffs)
		if Enum.TooltipDataType.Spell then
			TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, foodBuffs)
		end
		if Enum.TooltipDataType.Macro then
			TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Macro, foodBuffs)
		end
	end
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, ns.Measured("Tooltip: item", OnItemTooltip))
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, ns.Measured("Tooltip: weapon buff item", OnWeaponBuffItem))
	if Enum.TooltipDataType.UnitAura then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.UnitAura, ns.Measured("Tooltip: weapon buff aura", OnWeaponBuffAura))
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.UnitAura, ns.Measured("Tooltip: aura source", P.OnAuraSource))
	end
	local weaponBuffSpell = ns.Measured("Tooltip: weapon buff spell", OnWeaponBuffSpell)
	if Enum.TooltipDataType.Spell then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, weaponBuffSpell)
	end
	if Enum.TooltipDataType.Macro then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Macro, weaponBuffSpell)
	end
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, ns.Measured("Tooltip: unit", OnUnitTooltip))
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, ns.Measured("Tooltip: object", OnObjectTooltip))
	if Enum.TooltipDataType.Spell and OnSpellTooltip then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, ns.Measured("Tooltip: spell efficiency", OnSpellTooltip))
	end
	if Enum.TooltipDataType.Macro and OnSpellTooltip then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Macro, ns.Measured("Tooltip: macro efficiency", OnSpellTooltip))
	end
	if Enum.TooltipDataType.PetAction and OnSpellTooltip then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.PetAction, ns.Measured("Tooltip: pet spell efficiency", OnSpellTooltip))
	end
	if Enum.TooltipDataType.Quest then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Quest, ns.Measured("Tooltip: chat quest", AddChatQuestLevel))
	end
end

Tooltip.options = {
	{ key = "hoverName", type = "toggle", name = L.TOOLTIP_HOVER_NAME, desc = L.TOOLTIP_HOVER_NAME_DESC },
	{ key = "hoverLevel", type = "toggle", name = L.TOOLTIP_HOVER_LEVEL, parent = "hoverName" },
	{ key = "hoverObjects", type = "toggle", name = L.TOOLTIP_HOVER_OBJECTS, desc = L.TOOLTIP_HOVER_OBJECTS_DESC, parent = "hoverName" },
	{ key = "hoverFullName", type = "toggle", name = L.TOOLTIP_HOVER_FULL_NAME, desc = L.TOOLTIP_HOVER_FULL_NAME_DESC, parent = "hoverName" },
	{ key = "hoverHealth", type = "toggle", name = L.TOOLTIP_HOVER_HEALTH, desc = L.TOOLTIP_HOVER_HEALTH_DESC, parent = "hoverName" },
	{ key = "questIcon", type = "toggle", name = L.TOOLTIP_QUEST_ICON, desc = L.TOOLTIP_QUEST_ICON_DESC },
	{ key = "classColors", type = "toggle", name = L.TOOLTIP_CLASS_COLORS, desc = L.TOOLTIP_CLASS_COLORS_DESC },
	{ key = "unitTarget", type = "toggle", name = L.TOOLTIP_UNIT_TARGET, desc = L.TOOLTIP_UNIT_TARGET_DESC, new = true },
	{ key = "talentTree", type = "toggle", name = L.TOOLTIP_TALENT_TREE, desc = L.TOOLTIP_TALENT_TREE_DESC, new = true },
	{ key = "hoverTalentIcon", type = "toggle", name = L.TOOLTIP_HOVER_TALENT_ICON, desc = L.TOOLTIP_HOVER_TALENT_ICON_DESC, parent = "hoverName", new = true },
	{ key = "shiftInfo", type = "toggle", name = L.TOOLTIP_SHIFT_INFO, desc = L.TOOLTIP_SHIFT_INFO_DESC },
	{ key = "unitPrice", type = "toggle", name = L.TOOLTIP_UNIT_PRICE_OPT, desc = L.TOOLTIP_UNIT_PRICE_DESC },
	{ key = "stackSize", type = "toggle", name = L.TOOLTIP_STACK_SIZE_OPT, desc = L.TOOLTIP_STACK_SIZE_DESC },
	{ key = "vendorSource", type = "toggle", name = L.TOOLTIP_VENDOR_SOURCE, desc = L.TOOLTIP_VENDOR_SOURCE_DESC, new = true },
	{ key = "questRewardSource", type = "toggle", name = L.TOOLTIP_QUEST_REWARD_SOURCE, desc = L.TOOLTIP_QUEST_REWARD_SOURCE_DESC, new = true },
	{ key = "recipeUsage", type = "toggle", name = L.TOOLTIP_RECIPE_USAGE, desc = L.TOOLTIP_RECIPE_USAGE_DESC },
	{ key = "reagentSkillUp", type = "toggle", name = L.TOOLTIP_REAGENT_SKILLUP, desc = L.TOOLTIP_REAGENT_SKILLUP_DESC, new = true },
	{ key = "reagentSkillUpMin", type = "dropdown", name = L.TOOLTIP_REAGENT_SKILLUP_MIN, desc = L.TOOLTIP_REAGENT_SKILLUP_MIN_DESC, parent = "reagentSkillUp", new = true, values = {
		{ "easy", L.TOOLTIP_REAGENT_SKILLUP_GREEN },
		{ "medium", L.TOOLTIP_REAGENT_SKILLUP_YELLOW },
		{ "optimal", L.TOOLTIP_REAGENT_SKILLUP_ORANGE },
	} },
	{ key = "buffAdvisorInfo", type = "toggle", name = L.TOOLTIP_BUFFADV_INFO, desc = L.TOOLTIP_BUFFADV_INFO_DESC, new = true },
	{ key = "foodBuffs", type = "toggle", name = L.TOOLTIP_FOOD_BUFF_OPT, desc = L.TOOLTIP_FOOD_BUFF_DESC },
	{ key = "weaponBuffDPS", type = "toggle", name = L.TOOLTIP_WEAPON_BUFF_DPS, desc = L.TOOLTIP_WEAPON_BUFF_DPS_DESC },
	{ key = "auraSource", type = "toggle", name = L.TOOLTIP_AURA_SOURCE, desc = L.TOOLTIP_AURA_SOURCE_DESC, new = true },
	{ key = "spellEfficiency", type = "toggle", name = L.TOOLTIP_SPELL_EFFICIENCY, desc = L.TOOLTIP_SPELL_EFFICIENCY_DESC, new = true },
	{ key = "trainerCompare", type = "toggle", name = L.TOOLTIP_TRAINER_COMPARE, desc = L.TOOLTIP_TRAINER_COMPARE_DESC },
	{ key = "chatItemLinks", type = "toggle", name = L.TOOLTIP_CHAT_ITEM_LINKS, desc = L.TOOLTIP_CHAT_ITEM_LINKS_DESC },
	{ key = "chatQuestLinks", type = "toggle", name = L.TOOLTIP_CHAT_QUEST_LINKS, desc = L.TOOLTIP_CHAT_QUEST_LINKS_DESC, new = true },
	{ key = "qualityBorder", type = "toggle", name = L.TOOLTIP_QUALITY_BORDER, desc = L.TOOLTIP_QUALITY_BORDER_DESC },
	{ key = "bronzeBorder", type = "toggle", name = L.TOOLTIP_BRONZE_BORDER, desc = L.TOOLTIP_BRONZE_BORDER_DESC, new = true },
}
