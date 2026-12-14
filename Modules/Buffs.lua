-- Buff reminder: clickable action-button style icons for missing class buffs.
-- Talent dependent buffs appear automatically once the spell is known; groups
-- with several options (armors, aspects, blessings, …) let the player choose.
local _, ns = ...
local P = {} -- shared with the Buffs*.lua files after this one in ForeverPlus.toc
ns.BuffsPrivate = P
local L = ns.L

local Buffs = ns:NewModule("Buffs", {
	title = L.BUFFS_TITLE,
	order = 8,
	defaults = {
		enabled = true,
		direction = "RIGHT",
		scale = 0.8,
		threshold = 1,
		restingZones = false,
		skipFishing = true,
		expiringAlpha = 0.3,
		wheelCast = false,
		middleClickMute = true,
		targetBuffs = true, -- buffs that can be given to others: also for a friendly player in the target
		targetRange = true, -- the target's reminder only while the target is within reach of the buff
		classes = {},
	},
	charDefaults = { mutedUntil = {} },
})

local MAX_BUTTONS = 8
-- A key (Key Bindings → AddOns) presses the first button: the first missing buff, the target's first.
local BINDING = "CLICK ForeverPlusBuffButton1:LeftButton"
_G["BINDING_NAME_" .. BINDING] = L.BUFFS_BINDING
local SPACING = 4
local UPDATE_DELAY = 0.1
local DEFAULT_MUTE_DURATION = 30 * 60
local KINGS_MIN_LEVEL = 10
local WISDOM_MIN_LEVEL = 4
local RIGHTEOUS_FURY = 25780

local function IsLowLevel(level)
	return level > 0 and level < KINGS_MIN_LEVEL
end

-- auras: spell IDs whose buff satisfies the reminder.
-- cast: spells offered for casting (first known one when set to automatic).
-- weapon: Enum.WeaponSlot checked for a temporary enchant instead of an aura.
-- items: { [label] = { itemIDs high to low rank } } for rogue poisons.
-- others: can be cast on other players too (the button buffs a friendly target that lacks it first).
-- forMana: only for players with mana; forClasses: only for these classes (thorns: who takes the hits).
-- blessings: the paladin's blessings, chosen per target (see BLESSING_ORDER).
local REMINDERS = {
	MAGE = {
		{ key = "intellect", auras = { 1459, 23028 }, cast = { 1459, 23028 }, others = true, forMana = true },
		{ key = "armor", auras = { 6117, 7302, 168 }, cast = { 6117, 7302, 168 } },
	},
	PRIEST = {
		{ key = "fortitude", auras = { 1243, 21562 }, cast = { 1243, 21562 }, others = true },
		{ key = "innerFire", auras = { 588 }, cast = { 588 } },
		{ key = "spirit", auras = { 14752, 27681 }, cast = { 14752, 27681 }, others = true, forMana = true },
		{ key = "shadowform", auras = { 15473 }, cast = { 15473 } },
		{ key = "shadowProtection", auras = { 976, 27683 }, cast = { 976, 27683 }, default = false, others = true },
	},
	DRUID = {
		{ key = "wild", auras = { 1126, 21849 }, cast = { 1126, 21849 }, others = true },
		{ key = "thorns", auras = { 467 }, cast = { 467 }, others = true, forClasses = { WARRIOR = true, PALADIN = true, DRUID = true } },
		{ key = "clarity", auras = { 16864 }, cast = { 16864 } },
		{ key = "trackHumanoids", tracking = true, auras = { 5225 }, cast = { 5225 }, default = false },
	},
	PALADIN = {
		{ key = "blessing", auras = { 19740, 19742, 20217, 1038, 19977, 20911, 25782, 25894, 25898, 25895, 25890, 25899 },
			cast = { 19740, 19742, 20217, 1038, 19977, 20911 }, others = true, blessings = true },
		{ key = "aura", auras = { 465, 7294, 19746, 19876, 19888, 19891, 20218 },
			cast = { 465, 7294, 19746, 20218, 19876, 19888, 19891 }, advisorGroup = "auras" },
		{ key = "righteousFury", auras = { RIGHTEOUS_FURY }, cast = { RIGHTEOUS_FURY }, default = false },
		{ key = "senseUndead", tracking = true, auras = { 5502 }, cast = { 5502 }, default = false },
	},
	WARLOCK = {
		{ key = "armor", auras = { 706, 687 }, cast = { 706, 687 } },
		{ key = "soulLink", auras = { 19028 }, cast = { 19028 } },
		{ key = "senseDemons", tracking = true, auras = { 5500 }, cast = { 5500 }, default = false },
	},
	HUNTER = {
		{ key = "aspect", auras = { 13165, 13163, 5118, 13159, 20043, 13161 },
			cast = { 13165, 13163, 5118, 13159, 20043, 13161 }, advisorGroup = "aspects" },
		{ key = "trueshot", auras = { 19506, 1299346 }, cast = { 19506, 1299346 } },
		{ key = "trackHunter", tracking = true, default = false,
			auras = { 1494, 19883, 19884, 19885, 19880, 19878, 19882, 19879 }, cast = { 1494, 19883, 19884, 19885, 19880, 19878, 19882, 19879 } },
	},
	SHAMAN = {
		{ key = "shield", auras = { 324, 408510 }, cast = { 324, 408510 }, advisorGroup = "shields", choiceNew = true },
		{ key = "weapon", weapon = "MainHand", cast = { 8232, 8024, 8017, 8033 }, advisorGroup = "imbues" },
	},
	ROGUE = {
		{ key = "poisonMain", weapon = "MainHand", slot = INVSLOT_MAINHAND, items = "poisons" },
		{ key = "poisonOff", weapon = "OffHand", slot = INVSLOT_OFFHAND, items = "poisons" },
	},
	WARRIOR = {
		{ key = "battleShout", auras = { 6673 }, cast = { 6673 }, default = false },
	},
}

-- For every class: each gathering tracking ability on its own (when learned,
-- shown while none of the gathering abilities is active) and the dwarves'
-- treasure search, which runs next to another tracking. The class tracking
-- abilities above are off unless chosen.
local GATHERING = { 2383, 2580 }
local COMMON_REMINDERS = {
	{ key = "findHerbs", tracking = true, auras = { 2383 }, cast = { 2383 }, exclusive = GATHERING },
	{ key = "findMinerals", tracking = true, auras = { 2580 }, cast = { 2580 }, exclusive = GATHERING },
	{ key = "treasure", tracking = true, auras = { 2481 }, cast = { 2481 } },
}

local POISONS = {
	{ "instant", { 8928, 8927, 8926, 6950, 6949, 6947 } },
	{ "deadly", { 20844, 8985, 8984, 2893, 2892 } },
	{ "wound", { 10922, 10921, 10920, 10918 } },
	{ "crippling", { 3776, 3775 } },
	{ "mindNumbing", { 9186, 6951, 5237 } },
}

P.reminders = {}

local buttons = {}
local watchedPower = {} -- cast identifier -> whether the spell lacks power

---------------------------------------------------------------------------
-- Trace (/fp buff verlauf, kept after /rl): what the target button chose, what was clicked and what the game
-- cast, to find why a button showed one blessing and cast another.
---------------------------------------------------------------------------
local function Trace(text, ...)
	if type(ns.db.buffTrace) ~= "table" then
		ns.db.buffTrace = {}
	end
	local trace = ns.db.buffTrace
	if #trace >= 60 then
		table.remove(trace, 1)
	end
	trace[#trace + 1] = ("%.2f %s"):format(ns.Number(GetTime(), 0) % 1000, text:format(...))
end

function Buffs.PrintTrace()
	local trace = type(ns.db.buffTrace) == "table" and ns.db.buffTrace or {}
	ns.ShowTrace(L.BUFFS_TRACE:format(#trace), trace)
end

local function Plain(value)
	if ns.Secret(value) then
		return "geheim"
	end
	return tostring(value)
end

---------------------------------------------------------------------------
-- Spell / item helpers
---------------------------------------------------------------------------
local function SpellName(spellID)
	return C_Spell.GetSpellName(spellID)
end

local function CastIdentifier(reminder, unit, spellID)
	-- Match the button: cast by name for the learned rank, except for low-level blessings.
	if reminder.blessings and IsLowLevel(ns.Number(UnitLevel(unit), 0)) then
		return spellID
	end
	return SpellName(spellID) or spellID
end

local function IsKnown(spellID)
	if C_SpellBook.IsSpellKnown(spellID) then
		return true
	end
	local name = SpellName(spellID)
	return name and C_SpellBook.FindSpellBookSlotForSpell(name) ~= nil
end

-- Returns the remaining time (0 = permanent) of the first matching buff, or nil. unit: "player" when left out.
local function FindAura(spellIDs, unit)
	for _, spellID in ipairs(spellIDs) do
		local name = SpellName(spellID)
		local aura = name and C_UnitAuras.GetAuraDataBySpellName(unit or "player", name, "HELPFUL")
		-- Another player's buff whose time cannot be read counts as there (no button for a buff they have).
		if aura and unit and unit ~= "player" and ns.Secret(aura.expirationTime) then
			return 0
		end
		if aura and not ns.Secret(aura.expirationTime) then
			if aura.expirationTime == 0 then
				return 0
			end
			return aura.expirationTime - GetTime()
		end
	end
end

-- True while one of the tracking spells is active in the minimap tracking list.
local function TrackingActive(spellIDs)
	for index = 1, C_Minimap.GetNumTrackingTypes() do
		local info = C_Minimap.GetTrackingInfo(index)
		if info and info.active and info.spellID then
			for _, spellID in ipairs(spellIDs) do
				if info.spellID == spellID then
					return true
				end
			end
		end
	end
	return false
end
Buffs.TrackingActive = TrackingActive

-- Seconds left on the weapon's timed enchant (imbue, poison, oil), nil when there is none. The list also holds
-- the permanent enchant (enchantType Permanent): it is no imbue and must not stand in for its time.
local function EnchantTimeLeft(enchants)
	local permanent = Enum.ItemEnchantType and Enum.ItemEnchantType.Permanent
	local best
	for _, enchant in pairs(enchants or {}) do
		if enchant.hasEnchant and enchant.enchantType ~= permanent then
			local left = (enchant.timeLeft or 0) / 1000
			best = best and math.max(best, left) or left
		end
	end
	return best
end
Buffs.EnchantTimeLeft = EnchantTimeLeft

local function WeaponEnchantTime(weapon)
	return EnchantTimeLeft(C_Item.GetWeaponEnchantInfo(Enum.WeaponSlot[weapon]))
end

local function HasWeapon(slot)
	local itemID = GetInventoryItemID("player", slot)
	if not itemID then
		return false
	end
	local classID = select(6, C_Item.GetItemInfoInstant(itemID))
	return classID == Enum.ItemClass.Weapon
end

local function ChoiceKey(reminder)
	return reminder.key .. "Choice"
end

local ADVISOR_SPELLS = {
	auras = { devotion = 465, retribution = 7294, concentration = 19746 },
	imbues = { rock = 8017, fire = 8024, frost = 8033, wind = 8232 },
	shields = { lightningShield = 324, waterShield = 408510 },
	aspects = { hawk = 13165, beast = 13161, monkey = 13163, wild = 20043 },
}

local function AdvisorSpell(reminder)
	local map = reminder.advisorGroup and ADVISOR_SPELLS[reminder.advisorGroup]
	if not (map and ns.BuffAdvisor and ns.BuffAdvisor.Best) then
		return nil
	end
	local best = ns.BuffAdvisor.Best(reminder.advisorGroup, nil, nil, true)
	if not best or (reminder.advisorGroup == "imbues" and not (best.dps and best.dps > 0)) then
		return nil
	end
	local spellID = map[best.key]
	if spellID and IsKnown(spellID) then
		return spellID
	end
end

local function PickSpell(reminder)
	local choice = P.classDB[ChoiceKey(reminder)]
	if choice and choice ~= 0 and IsKnown(choice) then
		return choice
	end
	local advised = AdvisorSpell(reminder)
	if advised then
		return advised
	end
	for _, spellID in ipairs(reminder.cast) do
		if IsKnown(spellID) then
			return spellID
		end
	end
end

local function FirstBagPoison(kind)
	for _, poison in ipairs(POISONS) do
		if poison[1] == kind then
			for _, itemID in ipairs(poison[2]) do
				if ns.Number(C_Item.GetItemCount(itemID), 0) > 0 then
					return itemID
				end
			end
			return nil
		end
	end
end

local function PickPoison(reminder)
	local choice = P.classDB[ChoiceKey(reminder)]
	if (not choice or choice == "auto") and reminder.weapon and ns.BuffAdvisor and ns.BuffAdvisor.BestRoguePoison then
		local advised = ns.BuffAdvisor.BestRoguePoison(reminder.weapon, nil, nil, true)
		local itemID = advised and FirstBagPoison(advised.kind)
		if itemID then
			return itemID
		end
	end
	for _, poison in ipairs(POISONS) do
		if not choice or choice == "auto" or choice == poison[1] then
			for _, itemID in ipairs(poison[2]) do
				if C_Item.GetItemCount(itemID) > 0 then
					return itemID
				end
			end
		end
	end
end

-- Missing auras have no duration in C_UnitAuras. Read it from the spell or item description instead.
local function DescriptionDuration(description)
	if type(description) ~= "string" or ns.Secret(description) then
		return nil
	end
	local text = description:lower():gsub("\194\160", " ")
	for _, pattern in ipairs(L.BUFFS_DURATION_PATTERNS) do
		local longest
		for amount, unit in text:gmatch(pattern) do
			local seconds = L.BUFFS_DURATION_UNITS[unit]
			if seconds then
				local duration = tonumber((amount:gsub(",", "."))) * seconds
				if duration > 0 and (not longest or duration > longest) then
					longest = duration
				end
			end
		end
		if longest then
			return longest
		end
	end
end

local function MuteDuration(button)
	if not Buffs.db.middleClickMute or not button.ownReminder or button.ownReminder.tracking then
		return nil
	end
	local spellID = button.spellID
	if spellID then
		local name = SpellName(spellID)
		local aura = name and C_UnitAuras.GetAuraDataBySpellName("player", name, "HELPFUL")
		local duration = aura and ns.Number(aura.duration)
		if duration then
			return duration > 0 and duration or DEFAULT_MUTE_DURATION
		end
	elseif button.itemID then
		spellID = select(2, C_Item.GetItemSpell(button.itemID))
	end
	local duration = spellID and DescriptionDuration(C_Spell.GetSpellDescription(spellID))
	if not duration and button.itemID then
		local data = C_TooltipInfo.GetItemByID(button.itemID)
		for _, line in ipairs(data and data.lines or {}) do
			if line.type == Enum.TooltipDataLineType.ItemSpellTriggerOnUse then
				duration = DescriptionDuration(line.leftText)
				if duration then
					break
				end
			end
		end
	end
	return duration or DEFAULT_MUTE_DURATION
end

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------
-- Highest learned spellbook slot for a spell cast by name, so the reminder tooltip matches the cast rank.
local function HighestKnownSpellSlot(name)
	if not Plain(name) or not (C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines
		and C_SpellBook.GetSpellBookSkillLineInfo and C_SpellBook.GetSpellBookItemInfo) then
		return nil
	end
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
	local spellItemType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
	if bank == nil or spellItemType == nil then
		return nil
	end
	local bestSlot, bestRank
	local numLines = ns.Number(C_SpellBook.GetNumSpellBookSkillLines(), 0)
	for line = 1, numLines do
		local info = C_SpellBook.GetSpellBookSkillLineInfo(line)
		if info and not ns.Secret(info) and not info.offSpecID and not info.isGuild and not info.shouldHide then
			local offset = ns.Number(info.itemIndexOffset, 0)
			local count = ns.Number(info.numSpellBookItems, 0)
			for slot = offset + 1, offset + count do
				local item = C_SpellBook.GetSpellBookItemInfo(slot, bank)
				if item and not ns.Secret(item) and item.itemType == spellItemType
					and not item.isPassive and not item.isOffSpec then
					local itemName = Plain(item.name) or (item.spellID and Plain(SpellName(item.spellID)))
					if itemName == name then
						local sub = Plain(item.subName)
							or (item.spellID and C_Spell.GetSpellSubtext and Plain(C_Spell.GetSpellSubtext(item.spellID)))
						local rank = sub and tonumber(sub:match("(%d+)")) or 0
						if not bestSlot or rank >= bestRank then
							bestSlot, bestRank = slot, rank
						end
					end
				end
			end
		end
	end
	if bestSlot then
		return bestSlot, bank
	end
end

local function ButtonOnEnter(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	if self.spellID then
		local cast = self.GetAttribute and self:GetAttribute("spell")
		local slot, bank
		if type(cast) == "string" then
			slot, bank = HighestKnownSpellSlot(cast)
		end
		if slot and GameTooltip.SetSpellBookItem then
			GameTooltip:SetSpellBookItem(slot, bank)
		else
			local resolved = type(cast) == "string" and C_Spell.GetSpellIDForSpellIdentifier
				and ns.Number(C_Spell.GetSpellIDForSpellIdentifier(cast))
			GameTooltip:SetSpellByID(resolved or self.spellID, false, true)
		end
	elseif self.itemID then
		GameTooltip:SetItemByID(self.itemID)
	end
	if self.targetName then
		GameTooltip:AddLine(L.BUFFS_ON_TARGET:format(self.targetName), 0.4, 1, 0.4)
	end
	local duration = MuteDuration(self)
	if duration then
		GameTooltip:AddLine(L.BUFFS_MUTE_HINT:format(SecondsToTime(duration)), 0.7, 0.7, 0.7)
	end
	GameTooltip:Show()
end

local function CreateButton(index)
	local button = CreateFrame("CheckButton", "ForeverPlusBuffButton" .. index, P.bar, "ActionButtonTemplate, SecureActionButtonTemplate")
	-- Act on press so the mouse wheel binding (which has no release) works too.
	button:RegisterForClicks("AnyUp", "AnyDown")
	button:SetAttribute("useOnKeyDown", true)
	button:HookScript("PreClick", ns.Measured("Buffs: pre click", function(self, mouseButton, down)
		local unit = self:GetAttribute("unit")
		Trace(L.BUFFS_TRACE_CLICK, tostring(mouseButton), down and L.BUFFS_TRACE_PRESS or L.BUFFS_TRACE_RELEASE,
			Plain(self.spellID and SpellName(self.spellID)), Plain(self:GetAttribute("spell")), tostring(unit),
			Plain(unit and UnitName(unit)))
	end))
	button:HookScript("PostClick", ns.Measured("Buffs: middle click", function(self, mouseButton, down)
		self:SetChecked(false)
		if mouseButton == "MiddleButton" and not down and not InCombatLockdown() then
			local duration = MuteDuration(self)
			if duration then
				Buffs.cdb.mutedUntil[self.ownReminder.key] = GetServerTime() + duration
				GameTooltip:Hide()
				P.RequestUpdate()
			end
		end
	end))
	button:SetScript("OnEnter", ns.Measured("Buffs: tooltip", ButtonOnEnter))
	button:SetScript("OnLeave", GameTooltip_Hide)
	if button.HotKey then
		button.HotKey:SetText("")
	end
	-- Same yellow/white star glow as Blizzard's spell alerts (bug report button),
	-- created per button instead of going through the shared alert manager.
	local alert = CreateFrame("Frame", nil, button, "ActionButtonSpellAlertTemplate")
	local width, height = button:GetSize()
	alert:SetSize(width * 1.4, height * 1.4)
	alert:SetPoint("CENTER")
	alert.animationPlaying = true -- restart the loop after the bar was hidden in combat
	button.Alert = alert
	-- The name of the target the button buffs (empty while it buffs the player).
	button.Who = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmallOutline")
	button.Who:SetPoint("TOP", button, "BOTTOM", 0, -2)
	button.Who:SetWidth(button:GetWidth() + 24)
	button.Who:SetWordWrap(false)
	button.Who:SetTextColor(0.4, 1, 0.4)
	button:Hide()
	buttons[index] = button
	return button
end

local OFFSETS = {
	RIGHT = { 1, 0 }, LEFT = { -1, 0 }, UP = { 0, 1 }, DOWN = { 0, -1 },
}

local function LayoutButtons()
	local offset = OFFSETS[Buffs.db.direction] or OFFSETS.RIGHT
	for index, button in ipairs(buttons) do
		local size = button:GetWidth() + SPACING
		button:ClearAllPoints()
		button:SetPoint("CENTER", P.bar, "CENTER", offset[1] * size * (index - 1), offset[2] * size * (index - 1))
	end
end

-- unit: who the spell goes to ("player" or "target").
local function SetupButton(button, reminder, unit, chosen)
	button.spellID, button.itemID, button.targetName = nil, nil, nil
	button.ownReminder = unit == "player" and reminder
	-- The empty action overrides the default spell/item action for middle click (with any modifier).
	button:SetAttribute("*type3", button.ownReminder and Buffs.db.middleClickMute and "" or nil)
	button.Who:SetText("")
	if reminder.items then
		local itemID = PickPoison(reminder)
		if not itemID then
			return false
		end
		button:SetAttribute("type", "item")
		button:SetAttribute("item", "item:" .. itemID)
		button:SetAttribute("target-slot", reminder.slot)
		button:SetAttribute("spell", nil)
		button.icon:SetTexture(C_Item.GetItemIconByID(itemID))
		button.itemID = itemID
	else
		local spellID = chosen or PickSpell(reminder)
		if not spellID then
			return false
		end
		button:SetAttribute("type", "spell")
		button:SetAttribute("spell", CastIdentifier(reminder, unit or "player", spellID))
		button:SetAttribute("item", nil)
		button:SetAttribute("target-slot", nil)
		button:SetAttribute("unit", unit or "player")
		button.icon:SetTexture(C_Spell.GetSpellTexture(spellID))
		button.spellID = spellID
		if unit == "target" then
			local name = UnitName("target")
			button.targetName = type(name) == "string" and not ns.Secret(name) and name or "?"
			button.Who:SetText(button.targetName)
		end
	end
	return true
end

-- For the Buffs*.lua files loaded after this one.
P.BINDING = BINDING
P.COMMON_REMINDERS = COMMON_REMINDERS
P.CastIdentifier = CastIdentifier
P.ChoiceKey = ChoiceKey
P.CreateButton = CreateButton
P.FindAura = FindAura
P.HasWeapon = HasWeapon
P.IsKnown = IsKnown
P.IsLowLevel = IsLowLevel
P.KINGS_MIN_LEVEL = KINGS_MIN_LEVEL
P.LayoutButtons = LayoutButtons
P.MAX_BUTTONS = MAX_BUTTONS
P.POISONS = POISONS
P.PickSpell = PickSpell
P.Plain = Plain
P.REMINDERS = REMINDERS
P.RIGHTEOUS_FURY = RIGHTEOUS_FURY
P.SetupButton = SetupButton
P.SpellName = SpellName
P.Trace = Trace
P.TrackingActive = TrackingActive
P.UPDATE_DELAY = UPDATE_DELAY
P.WISDOM_MIN_LEVEL = WISDOM_MIN_LEVEL
P.WeaponEnchantTime = WeaponEnchantTime
P.buttons = buttons
P.watchedPower = watchedPower
