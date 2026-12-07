-- QoL: Quest counter in the tracker header ("Quests 7/25")
local _, ns = ...
local L = ns.L
local QoL = ns:GetModule("QoL")
local P = ns.QoLPrivate
local EnsureNamePlateDriverHook = P.EnsureNamePlateDriverHook

---------------------------------------------------------------------------
-- Quest counter in the tracker header ("Quests 7/25")
---------------------------------------------------------------------------
local lastQuestText

local function UpdateQuestHeader()
	local header = QuestObjectiveTracker and QuestObjectiveTracker.Header
	if not header or not header.Text then
		return
	end
	local _, numQuests = C_QuestLog.GetNumQuestLogEntries()
	local text = ("%s %d/%d"):format(TRACKER_HEADER_QUESTS, numQuests, C_QuestLog.GetMaxNumQuestsCanAccept())
	if text ~= lastQuestText or header.Text:GetText() ~= text then
		lastQuestText = text
		header.Text:SetText(text)
	end
end

---------------------------------------------------------------------------
-- Action button texts
---------------------------------------------------------------------------
local function ForEachActionButton(fn)
	if ActionBarButtonEventsFrame and ActionBarButtonEventsFrame.frames then
		for _, button in pairs(ActionBarButtonEventsFrame.frames) do
			fn(button)
		end
	end
	for _, bar in ipairs({ PetActionBar, StanceBar }) do
		if bar and bar.actionButtons then
			for _, button in ipairs(bar.actionButtons) do
				fn(button)
			end
		end
	end
	if MultiCastRecallSpellButton then
		fn(MultiCastRecallSpellButton)
	end
	if MultiCastSummonSpellButton then
		fn(MultiCastSummonSpellButton)
	end
end

function QoL:UpdateActionText()
	local db = self.db
	local hotkeyAlpha = (db.actionText and db.hideHotkeys) and 0 or 1
	local nameAlpha = (db.actionText and db.hideMacroNames) and 0 or 1
	ForEachActionButton(function(button)
		if button.HotKey then
			button.HotKey:SetAlpha(hotkeyAlpha)
		end
		if button.Name then
			button.Name:SetAlpha(nameAlpha)
		end
	end)
end

---------------------------------------------------------------------------
-- Hide addon minimap buttons (LibDBIcon and other non-Blizzard buttons)
---------------------------------------------------------------------------
local minimapButtons = {} -- button -> was shown when first hidden

local function IsAddonMinimapButton(frame)
	if frame:IsForbidden() or not frame:IsObjectType("Button") then
		return false
	end
	local name = frame:GetName()
	if not name or name:find("^ForeverPlus") then
		return false
	end
	if name:find("^LibDBIcon10_") then
		return true
	end
	-- Frames created by Blizzard's code are secure globals, addon buttons are not.
	-- Map pins of other addons (gathering nodes, quests, notes) must stay visible.
	local lower = name:lower()
	if lower:find("pin") or not (lower:find("minimap") or lower:find("button")) then
		return false
	end
	return issecurevariable ~= nil and not issecurevariable(name)
end

local function KeepHidden(button)
	if QoL.db.hideMinimapButtons then
		button:Hide()
	end
end

function QoL:UpdateMinimapButtons()
	local hide = self.db.hideMinimapButtons
	for _, parent in ipairs({ Minimap, MinimapBackdrop }) do
		for _, child in ipairs({ parent:GetChildren() }) do
			if IsAddonMinimapButton(child) then
				if minimapButtons[child] == nil then
					minimapButtons[child] = child:IsShown()
					hooksecurefunc(child, "Show", ns.Measured("QoL: keep minimap button hidden", KeepHidden))
				end
				if hide then
					child:Hide()
				elseif minimapButtons[child] then
					child:Show()
				end
			end
		end
	end
end

-- Blizzard's own coordinates below the minimap: switched off once by default,
-- afterwards the game's own setting (Options > Minimap) decides.
function QoL:DisableBlizzardCoordsOnce()
	if self.db.blizzardCoordsDefaulted or GetCVar("minimapShowPlayerCoords") == nil then
		return
	end
	SetCVar("minimapShowPlayerCoords", "0")
	self.db.blizzardCoordsDefaulted = true
end

-- /fp grundwerte: the game settings ForeverPlus starts with, set again (after the console command that puts every
-- setting back to its default, for example): Blizzard's coordinates below the minimap off, auto loot on (fast
-- loot builds on it), the old scrolling combat text off.
function QoL.ApplyBaseSettings()
	local changed = {}
	local function Set(name, value, label)
		if GetCVar(name) ~= nil then
			SetCVar(name, value)
			changed[#changed + 1] = label
		end
	end
	Set("minimapShowPlayerCoords", "0", L.QOL_BASE_COORDS)
	Set("enableFloatingCombatText", "0", L.QOL_BASE_FCT)
	local items = ns:GetModule("Items")
	if items and items.db and items.db.fastLoot then
		Set("autoLootDefault", "1", L.QOL_BASE_LOOT)
	end
	QoL.db.blizzardCoordsDefaulted = true
	ns.PrintAlways(L.QOL_BASE_DONE, table.concat(changed, ", "))
end

---------------------------------------------------------------------------
-- Rank up: a newly learned rank replaces the rank directly below it on the
-- action bars. Lower ranks placed on purpose (e.g. to save mana) stay.
---------------------------------------------------------------------------
local MAX_ACTION_SLOT = 180

local function SpellRank(spellID)
	local subtext = C_Spell.GetSpellSubtext and C_Spell.GetSpellSubtext(spellID)
	return subtext and tonumber(subtext:match("(%d+)"))
end

-- One look at the action bars for all spells learned together: slot -> { id, name } for the slots with a spell.
local function SpellSlots()
	local bars = {}
	for slot = 1, MAX_ACTION_SLOT do
		if HasAction(slot) then
			local actionType, id = GetActionInfo(slot)
			if actionType == "spell" and id then
				bars[slot] = { id = id, name = C_Spell.GetSpellName(id) }
			end
		end
	end
	return bars
end

-- Puts the spell into the slot and notes it in bars (SpellSlots), so later spells of the same batch see it.
local function Place(spellID, slot, bars)
	C_Spell.PickupSpell(spellID)
	PlaceAction(slot)
	ClearCursor()
	bars[slot] = { id = spellID, name = C_Spell.GetSpellName(spellID) }
end

local function RankUp(newID, bars)
	local name, rank = C_Spell.GetSpellName(newID), SpellRank(newID)
	if not name or not rank or rank < 2 then
		return
	end
	local slots = {}
	for slot, spell in pairs(bars) do
		if spell.id ~= newID and spell.name == name and SpellRank(spell.id) == rank - 1 then
			slots[#slots + 1] = slot
		end
	end
	for _, slot in ipairs(slots) do
		ClearCursor()
		Place(newID, slot, bars)
	end
end

---------------------------------------------------------------------------
-- New abilities: the game puts a newly learned spell on the bars only while a tutorial allows it (CVar
-- AutoPushSpellToActionBar) and only in certain places; otherwise it lands nowhere. Here it goes to the first free
-- slot of the main bar, then of bars 2 and 3 when they are on show. Passive spells, guild perks and spells that are
-- on a bar already (also a lower rank of them) are left out.
---------------------------------------------------------------------------
local PLACE_BARS = { { "ActionButton" }, { "MultiBarBottomLeftButton", "MultiBarBottomLeft" },
	{ "MultiBarBottomRightButton", "MultiBarBottomRight" } }

-- The first slot of the lists that has no action (slots in order), or nil.
function QoL.FirstFreeSlot(slotLists, hasAction)
	for _, slots in ipairs(slotLists) do
		for _, slot in ipairs(slots) do
			if not hasAction(slot) then
				return slot
			end
		end
	end
end

local function VisibleBarSlots()
	local lists = {}
	for _, bar in ipairs(PLACE_BARS) do
		local frame = bar[2] and _G[bar[2]]
		if not bar[2] or (frame and frame:IsShown()) then
			local slots = {}
			for index = 1, 12 do
				local button = _G[bar[1] .. index]
				local slot = button and ns.Number(button.action, nil)
				if slot then
					slots[#slots + 1] = slot
				end
			end
			lists[#lists + 1] = slots
		end
	end
	return lists
end

local function OnBars(spellID, bars)
	local found = C_ActionBar and C_ActionBar.FindSpellActionButtons and C_ActionBar.FindSpellActionButtons(spellID)
	if found and #found > 0 then
		return true
	end
	local name = C_Spell.GetSpellName(spellID)
	for _, spell in pairs(bars) do
		if spell.id == spellID or (name and spell.name == name) then
			return true
		end
	end
	return false
end

-- Only spells the spell book shows go on the bars (not, for example, a recipe that fires the same event).
local function InSpellBook(spellID)
	local check = C_SpellBook and C_SpellBook.IsSpellInSpellBook
	return not check or check(spellID) == true
end

local function AutoPlace(spellID, bars)
	if C_Spell.IsSpellPassive(spellID) or not InSpellBook(spellID) or OnBars(spellID, bars) or GetCursorInfo() then
		return
	end
	local slot = QoL.FirstFreeSlot(VisibleBarSlots(), HasAction)
	if slot then
		Place(spellID, slot, bars)
	end
end

local learned = {} -- spells learned since the last look at the bars: { spellID, isGuildPerk }, in order

-- All spells learned together (a trainer teaches several at once) with one look at the action bars.
local function PlaceLearned(db)
	local batch = learned
	learned = {}
	local bars = SpellSlots()
	for _, spell in ipairs(batch) do
		if db.rankUp then
			RankUp(spell[1], bars)
		end
		if db.autoPlace and not spell[2] then
			AutoPlace(spell[1], bars)
		end
	end
end

function QoL:UpdateRankUp()
	local db = self.db
	self:ToggleEvent("LEARNED_SPELL_IN_SKILL_LINE", db.rankUp or db.autoPlace, function(_, _, spellID, _, isGuildPerk)
		learned[#learned + 1] = { spellID, isGuildPerk }
		if #learned > 1 then
			return -- the batch waits already
		end
		-- A short delay lets the spell book know the new rank first (and the game push the spell itself).
		ns.After("QoL: UpdateRankUp (timer)", 0.5, function()
			ns.RunOutOfCombat(function()
				PlaceLearned(db)
			end)
		end)
	end)
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
function QoL:OnInitialize()
	-- Former combined options for bars 2–8 and stance/pet bar.
	local db = self.db
	if db.mouseoverMultiBars ~= nil then
		for bar = 2, 8 do
			db["mouseoverBar" .. bar] = db.mouseoverMultiBars
		end
		db.mouseoverMultiBars = nil
	end
	if db.mouseoverStancePet ~= nil then
		db.mouseoverStance, db.mouseoverPet = db.mouseoverStancePet, db.mouseoverStancePet
		db.mouseoverStancePet = nil
	end
end

function QoL:OnLogin()
	-- The former option "tiny floating numbers" lived here: its saved values go back once (RepFlash does it now).
	if self.db.worldTextOld then
		for name, value in pairs(self.db.worldTextOld) do
			SetCVar(name, value)
		end
		self.db.worldTextOld, self.db.hideWorldText = nil, nil
	end
	self:UpdateRankUp()
	-- Addons create their minimap buttons during their own login handling.
	local function ScanMinimapButtons()
		self:UpdateMinimapButtons()
		self:UpdateMouseover()
	end
	self:RegisterEvent("ADDON_LOADED", ScanMinimapButtons)
	self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
		ns.After("QoL: ScanMinimapButtons", 2, ScanMinimapButtons)
	end)

	self:UpdateActionText()
	self:DisableBlizzardCoordsOnce()
	ns.OnAddOnLoaded("Blizzard_NamePlates", EnsureNamePlateDriverHook)
	self:UpdateNameplates()
	self:UpdateErrorMessages()

	ns.OnAddOnLoaded("Blizzard_ObjectiveTracker", function()
		self:UpdateMouseover()
		self:RegisterEvent("QUEST_LOG_UPDATE", UpdateQuestHeader)
		if QuestObjectiveTracker then
			hooksecurefunc(QuestObjectiveTracker, "Update", ns.Measured("QoL: quest header", UpdateQuestHeader))
		end
		UpdateQuestHeader()
	end)
	self:UpdateMouseover()
end

function QoL:OnOptionChanged(key)
	if key:find("^mouseover") then
		self:UpdateMouseover()
	elseif key == "actionText" or key == "hideHotkeys" or key == "hideMacroNames" then
		self:UpdateActionText()
	elseif key == "hideErrors" then
		self:UpdateErrorMessages()
	elseif key == "nameplatesCombat" or key == "nameplatesFade" or key == "nameplatesFadeAmount"
		or key == "nameplatesFadeCombat" or key == "nameplatesTargetFull"
		or key == "nameplatesTargetText" or key == "nameplatesTargetTextScope" then
		self:UpdateNameplates()
	elseif key == "hideMinimapButtons" then
		self:UpdateMinimapButtons()
	elseif key == "rankUp" or key == "autoPlace" then
		self:UpdateRankUp()
	end
end

QoL.options = {
	{ type = "header", name = L.QOL_MOUSEOVER_HEADER },
	{ key = "mouseover", type = "toggle", name = L.QOL_MOUSEOVER, desc = L.QOL_MOUSEOVER_DESC },
	{ key = "mouseoverCombat", type = "toggle", name = L.QOL_MOUSEOVER_COMBAT, desc = L.QOL_MOUSEOVER_COMBAT_DESC, parent = "mouseover" },
	{ key = "mouseoverMicro", type = "toggle", name = L.QOL_MOUSEOVER_MICRO, parent = "mouseover" },
	{ key = "mouseoverTracker", type = "toggle", name = L.QOL_MOUSEOVER_TRACKER, parent = "mouseover" },
	{ key = "mouseoverBags", type = "toggle", name = L.QOL_MOUSEOVER_BAGS, parent = "mouseover" },
	{ key = "mouseoverMainBar", type = "toggle", name = L.QOL_MOUSEOVER_MAINBAR, parent = "mouseover" },
	{ key = "mouseoverBar2", type = "toggle", name = L.QOL_MOUSEOVER_BAR:format(2), parent = "mouseover" },
	{ key = "mouseoverBar3", type = "toggle", name = L.QOL_MOUSEOVER_BAR:format(3), parent = "mouseover" },
	{ key = "mouseoverBar4", type = "toggle", name = L.QOL_MOUSEOVER_BAR:format(4), parent = "mouseover" },
	{ key = "mouseoverBar5", type = "toggle", name = L.QOL_MOUSEOVER_BAR:format(5), parent = "mouseover" },
	{ key = "mouseoverBar6", type = "toggle", name = L.QOL_MOUSEOVER_BAR:format(6), parent = "mouseover" },
	{ key = "mouseoverBar7", type = "toggle", name = L.QOL_MOUSEOVER_BAR:format(7), parent = "mouseover" },
	{ key = "mouseoverBar8", type = "toggle", name = L.QOL_MOUSEOVER_BAR:format(8), parent = "mouseover" },
	{ key = "mouseoverStance", type = "toggle", name = L.QOL_MOUSEOVER_STANCE, parent = "mouseover" },
	{ key = "mouseoverPet", type = "toggle", name = L.QOL_MOUSEOVER_PET, parent = "mouseover" },
	{ key = "mouseoverXP", type = "toggle", name = L.QOL_MOUSEOVER_XP, desc = L.QOL_MOUSEOVER_STATUS_DESC, parent = "mouseover" },
	{ key = "mouseoverRep", type = "toggle", name = L.QOL_MOUSEOVER_REP, desc = L.QOL_MOUSEOVER_STATUS_DESC, parent = "mouseover" },
	{ key = "mouseoverPlayer", type = "toggle", name = L.QOL_MOUSEOVER_PLAYER, parent = "mouseover" },
	{ key = "mouseoverTarget", type = "toggle", name = L.QOL_MOUSEOVER_TARGET, parent = "mouseover" },
	{ key = "mouseoverMinimap", type = "toggle", name = L.QOL_MOUSEOVER_MINIMAP, desc = L.QOL_MOUSEOVER_MINIMAP_DESC, parent = "mouseover" },
	{ type = "header", name = L.QOL_ERRORS_HEADER },
	{ key = "hideErrors", type = "toggle", name = L.QOL_HIDE_ERRORS, desc = L.QOL_HIDE_ERRORS_DESC },
	{ type = "header", name = L.QOL_NAMEPLATES_HEADER },
	{ key = "nameplatesCombat", type = "toggle", name = L.QOL_NAMEPLATES_COMBAT, desc = L.QOL_NAMEPLATES_COMBAT_DESC },
	{ key = "nameplatesFade", type = "toggle", name = L.QOL_NAMEPLATES_FADE, desc = L.QOL_NAMEPLATES_FADE_DESC },
	{ key = "nameplatesTargetFull", type = "toggle", name = L.QOL_NAMEPLATES_TARGET_FULL, desc = L.QOL_NAMEPLATES_TARGET_FULL_DESC, parent = "nameplatesFade" },
	{ key = "nameplatesFadeCombat", type = "toggle", name = L.QOL_NAMEPLATES_FADE_COMBAT, desc = L.QOL_NAMEPLATES_FADE_COMBAT_DESC, parent = "nameplatesFade" },
	{ key = "nameplatesFadeAmount", type = "slider", name = L.QOL_NAMEPLATES_FADE_AMOUNT, parent = "nameplatesFade", min = 10, max = 90, step = 5,
		format = function(value)
			return ("%d %%"):format(value)
		end },
	{ key = "nameplatesTargetText", type = "toggle", name = L.QOL_NAMEPLATES_TARGET_TEXT, desc = L.QOL_NAMEPLATES_TARGET_TEXT_DESC, new = true },
	{ key = "nameplatesTargetTextScope", type = "dropdown", name = L.QOL_NAMEPLATES_TARGET_TEXT_SCOPE, desc = L.QOL_NAMEPLATES_TARGET_TEXT_SCOPE_DESC,
		parent = "nameplatesTargetText", new = true, values = {
			{ "friendly", L.QOL_NAMEPLATES_TARGET_TEXT_FRIENDLY },
			{ "all", L.QOL_NAMEPLATES_TARGET_TEXT_ALL },
		} },
	{ type = "header", name = L.QOL_ACTIONBAR_HEADER },
	{ key = "actionText", type = "toggle", name = L.QOL_ACTION_TEXT, desc = L.QOL_ACTION_TEXT_DESC },
	{ key = "hideHotkeys", type = "toggle", name = L.QOL_HIDE_HOTKEYS, parent = "actionText" },
	{ key = "hideMacroNames", type = "toggle", name = L.QOL_HIDE_MACRO_NAMES, parent = "actionText" },
	{ key = "rankUp", type = "toggle", name = L.QOL_RANK_UP, desc = L.QOL_RANK_UP_DESC },
	{ key = "autoPlace", type = "toggle", name = L.QOL_AUTO_PLACE, desc = L.QOL_AUTO_PLACE_DESC, new = true },
	{ type = "header", name = L.QOL_BAGS_HEADER },
	{ type = "header", name = L.QOL_MINIMAP_HEADER },
	{ key = "hideMinimapButtons", type = "toggle", name = L.QOL_HIDE_MINIMAP_BUTTONS, desc = L.QOL_HIDE_MINIMAP_BUTTONS_DESC },
}
