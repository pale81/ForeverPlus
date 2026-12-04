-- Action bar spell ranks: marks action buttons that still hold an outdated spell
-- rank when a higher rank is known (fallback if automatic swapping missed a slot
-- or a macro still casts an old rank), adds a hint to the action tooltip and
-- provides a one-click / slash upgrade for direct spell slots out of combat.
local _, ns = ...
local L = ns.L

local ActionBarRanks = ns:NewModule("ActionBarRanks", {
	title = L.QOL_RANK_UP_HEADER,
	defaults = {
		warnOutdated = true,
	},
})

local MAX_ACTION_SLOT = 180
local REFRESH_DELAY = 0.15
local BADGE_SIZE = 13
local TOOLTIP_COLOR = { 1, 0.72, 0.15 }

local badges = setmetatable({}, { __mode = "k" })
local knownHighest = {} -- spellName -> { rank, spellID, subName }
local spellBookDirty = true
local refreshPending = false
local tooltipHooked = false

local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function ParseRank(subtext)
	subtext = PlainString(subtext)
	return subtext and tonumber(subtext:match("(%d+)")) or nil
end

local function SpellSubtext(spellID)
	return C_Spell and C_Spell.GetSpellSubtext and PlainString(C_Spell.GetSpellSubtext(spellID)) or nil
end

local function SpellName(spellID)
	return C_Spell and C_Spell.GetSpellName and PlainString(C_Spell.GetSpellName(spellID)) or nil
end

---------------------------------------------------------------------------
-- Spellbook scan: highest known active rank per spell name
---------------------------------------------------------------------------
local function ScanSpellBook()
	wipe(knownHighest)
	spellBookDirty = false
	if not (C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines
		and C_SpellBook.GetSpellBookSkillLineInfo and C_SpellBook.GetSpellBookItemInfo) then
		return
	end
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
	local spellItemType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
	if bank == nil or spellItemType == nil then
		return
	end
	local numLines = ns.Number(C_SpellBook.GetNumSpellBookSkillLines(), 0)
	for line = 1, numLines do
		local info = C_SpellBook.GetSpellBookSkillLineInfo(line)
		if info and not ns.Secret(info) and not info.offSpecID and not info.isGuild and not info.shouldHide then
			local offset = ns.Number(info.itemIndexOffset, 0)
			local count = ns.Number(info.numSpellBookItems, 0)
			for slot = offset + 1, offset + count do
				local item = C_SpellBook.GetSpellBookItemInfo(slot, bank)
				if item and not ns.Secret(item)
					and item.itemType == spellItemType
					and not item.isPassive and not item.isOffSpec then
					local spellID = ns.Number(item.spellID or item.actionID)
					if spellID and spellID > 0 then
						local name = PlainString(item.name) or SpellName(spellID)
						local subName = PlainString(item.subName) or SpellSubtext(spellID)
						local rank = ParseRank(subName)
						if name and rank then
							local best = knownHighest[name]
							if not best or rank > best.rank then
								knownHighest[name] = { rank = rank, spellID = spellID, subName = subName }
							end
						end
					end
				end
			end
		end
	end
end

local function EnsureSpellBook()
	if spellBookDirty then
		ScanSpellBook()
	end
end

---------------------------------------------------------------------------
-- Action slot evaluation
---------------------------------------------------------------------------
local function ActionSpell(slot)
	local actionType, id = GetActionInfo(slot)
	if ns.Secret(actionType) then
		return nil, false
	end
	local isMacro = false
	if actionType == "macro" then
		local macroID = ns.Number(id)
		id = macroID and GetMacroSpell and GetMacroSpell(macroID) or nil
		actionType = id and "spell" or nil
		isMacro = true
	end
	if actionType ~= "spell" then
		return nil, false
	end
	local spellID = ns.Number(id)
	if not spellID or spellID <= 0 then
		return nil, false
	end
	return spellID, isMacro
end

-- Returns details when the action slot casts a lower rank than the highest
-- known rank of the same spell, or nil otherwise.
function ActionBarRanks.SlotInfo(slot)
	slot = ns.Number(slot)
	if not slot or slot <= 0 then
		return nil
	end
	EnsureSpellBook()
	local spellID, isMacro = ActionSpell(slot)
	if not spellID then
		return nil
	end
	local name = SpellName(spellID)
	local best = name and knownHighest[name]
	if not best or best.spellID == spellID then
		return nil
	end
	local subName = SpellSubtext(spellID)
	local rank = ParseRank(subName)
	if not rank or best.rank <= rank then
		return nil
	end
	return {
		slot = slot,
		spellID = spellID,
		name = name,
		rank = rank,
		subName = subName,
		bestSpellID = best.spellID,
		bestRank = best.rank,
		bestSubName = best.subName,
		isMacro = isMacro,
	}
end

---------------------------------------------------------------------------
-- Action button badge overlay (never writes fields onto Blizzard frames)
---------------------------------------------------------------------------
local function SetButtonBadge(button, show)
	if not button or (button.IsForbidden and button:IsForbidden()) then
		return
	end
	local badge = badges[button]
	if show and not badge then
		badge = button:CreateTexture(nil, "OVERLAY", nil, 6)
		badge:SetSize(BADGE_SIZE, BADGE_SIZE)
		badge:SetPoint("TOPLEFT", button, "TOPLEFT", 1, -1)
		if badge.SetAtlas then
			badge:SetAtlas("bags-greenarrow", false)
		end
		badges[button] = badge
	end
	if badge then
		badge:SetShown(show and true or false)
	end
end

local function HideAllBadges()
	for _, badge in pairs(badges) do
		badge:SetShown(false)
	end
end

local function RefreshButtons()
	refreshPending = false
	if not ActionBarRanks.db.warnOutdated then
		HideAllBadges()
		return
	end
	local frames = ActionBarButtonEventsFrame and ActionBarButtonEventsFrame.frames
	if not frames then
		return
	end
	EnsureSpellBook()
	for _, button in pairs(frames) do
		local slot = button and not (button.IsForbidden and button:IsForbidden()) and ns.Number(button.action)
		local outdated = slot and ActionBarRanks.SlotInfo(slot) ~= nil or false
		SetButtonBadge(button, outdated)
	end
end

local function QueueRefresh(invalidate)
	if invalidate then
		spellBookDirty = true
	end
	if not ActionBarRanks.db.warnOutdated then
		HideAllBadges()
		return
	end
	if not refreshPending then
		refreshPending = true
		ns.After("ActionBarRanks: refresh", REFRESH_DELAY, RefreshButtons)
	end
end

function ActionBarRanks.Refresh(invalidate)
	if invalidate then
		spellBookDirty = true
	end
	RefreshButtons()
end

---------------------------------------------------------------------------
-- Action tooltip warning
---------------------------------------------------------------------------
local function OnSetAction(tooltip, slot)
	if not ActionBarRanks.db.warnOutdated or tooltip ~= GameTooltip then
		return
	end
	local info = ActionBarRanks.SlotInfo(slot)
	if not info then
		return
	end
	local fmt = info.isMacro and L.ACTIONBAR_RANKS_TOOLTIP_MACRO or L.ACTIONBAR_RANKS_TOOLTIP
	tooltip:AddLine(fmt:format(info.rank, info.bestRank), TOOLTIP_COLOR[1], TOOLTIP_COLOR[2], TOOLTIP_COLOR[3], true)
	tooltip:Show()
end

---------------------------------------------------------------------------
-- Inspection and one-click upgrade of outdated direct spell slots
---------------------------------------------------------------------------
function ActionBarRanks.FindOutdated()
	EnsureSpellBook()
	local list = {}
	for slot = 1, MAX_ACTION_SLOT do
		if HasAction(slot) then
			local info = ActionBarRanks.SlotInfo(slot)
			if info then
				list[#list + 1] = info
			end
		end
	end
	return list
end

local function ApplyUpgrades()
	if GetCursorInfo and GetCursorInfo() then
		return
	end
	local outdated = ActionBarRanks.FindOutdated()
	local upgraded, macros = 0, 0
	for _, info in ipairs(outdated) do
		if info.isMacro then
			macros = macros + 1
		elseif C_Spell and C_Spell.PickupSpell and PlaceAction then
			ClearCursor()
			C_Spell.PickupSpell(info.bestSpellID)
			PlaceAction(info.slot)
			ClearCursor()
			upgraded = upgraded + 1
		end
	end
	RefreshButtons()
	if upgraded == 0 and macros == 0 then
		ns.PrintAlways(L.ACTIONBAR_RANKS_NONE)
	elseif upgraded > 0 and macros > 0 then
		ns.PrintAlways(L.ACTIONBAR_RANKS_UPGRADED_WITH_MACROS, upgraded, macros)
	elseif upgraded > 0 then
		ns.PrintAlways(L.ACTIONBAR_RANKS_UPGRADED, upgraded)
	else
		ns.PrintAlways(L.ACTIONBAR_RANKS_ONLY_MACROS, macros)
	end
end

function ActionBarRanks.UpgradeAll()
	if InCombatLockdown() then
		ns.PrintAlways(L.ACTIONBAR_RANKS_COMBAT)
		ns.RunOutOfCombat(ApplyUpgrades)
		return
	end
	ApplyUpgrades()
end

function ActionBarRanks.PrintStatus()
	spellBookDirty = true
	local outdated = ActionBarRanks.FindOutdated()
	if #outdated == 0 then
		ns.PrintAlways(L.ACTIONBAR_RANKS_NONE)
		return
	end
	ns.PrintAlways(L.ACTIONBAR_RANKS_LIST_HEADER, #outdated)
	for _, info in ipairs(outdated) do
		local kind = info.isMacro and L.ACTIONBAR_RANKS_KIND_MACRO or L.ACTIONBAR_RANKS_KIND_SPELL
		ns.PrintAlways(L.ACTIONBAR_RANKS_LIST_ROW, info.slot, info.name, info.rank, info.bestRank, kind)
	end
end

function ActionBarRanks.Command(msg)
	local arg = (msg or ""):match("^%S+%s*(.*)$") or ""
	if arg == "ersetzen" or arg == "upgrade" or arg == "fix" then
		ActionBarRanks.UpgradeAll()
	else
		ActionBarRanks.PrintStatus()
	end
end

---------------------------------------------------------------------------
-- Events, lifecycle and options
---------------------------------------------------------------------------
local SPELL_EVENTS = { "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_LEVEL_UP" }
local BAR_EVENTS = { "ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR",
	"UPDATE_SHAPESHIFT_FORM", "UPDATE_MACROS", "PLAYER_ENTERING_WORLD" }

function ActionBarRanks:UpdateWatch()
	local enabled = self.db.warnOutdated
	for _, event in ipairs(SPELL_EVENTS) do
		self:ToggleEvent(event, enabled, function()
			QueueRefresh(true)
		end)
	end
	for _, event in ipairs(BAR_EVENTS) do
		self:ToggleEvent(event, enabled, function()
			QueueRefresh(false)
		end)
	end
	if enabled then
		QueueRefresh(true)
	else
		HideAllBadges()
	end
end

function ActionBarRanks:OnLogin()
	if not tooltipHooked and GameTooltip and GameTooltip.SetAction then
		tooltipHooked = true
		hooksecurefunc(GameTooltip, "SetAction", ns.Measured("ActionBarRanks: tooltip", OnSetAction))
	end
	self:UpdateWatch()
end

function ActionBarRanks:OnOptionChanged(key)
	if key == "warnOutdated" then
		self:UpdateWatch()
	end
end

ActionBarRanks.options = {
	{ key = "warnOutdated", type = "toggle", name = L.ACTIONBAR_RANKS_WARN, desc = L.ACTIONBAR_RANKS_WARN_DESC, new = true },
	{ type = "button", name = L.ACTIONBAR_RANKS_UPGRADE, text = L.ACTIONBAR_RANKS_UPGRADE_BTN,
		desc = L.ACTIONBAR_RANKS_UPGRADE_DESC, func = ActionBarRanks.UpgradeAll },
}
