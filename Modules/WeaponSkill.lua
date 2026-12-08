-- Weapon skill progress bar: displays a slim, movable (initially locked via
-- ns:RegisterDisplay) bar whenever an equipped main-hand, off-hand or ranged
-- weapon (excluding fishing poles) is below the current level cap (level * 5).
-- Hovering shows the training status; extra details and needed weapon masters
-- from Data/WeaponMasters.lua appear while holding Shift (live refresh via
-- MODIFIER_STATE_CHANGED).
local _, ns = ...
local L = ns.L

local WeaponSkill = ns:NewModule("WeaponSkill", {
	title = L.WEAPONSKILL_TITLE,
	order = 9.3,
	defaults = {
		enabled = true,
		includeOffhand = true,
		includeRanged = true,
		shiftDetails = true,
	},
})

local MAIN_HAND = ns.Number(INVSLOT_MAINHAND, 16)
local OFF_HAND = ns.Number(INVSLOT_OFFHAND, 17)
local RANGED_SLOT = ns.Number(INVSLOT_RANGED, 18)

local WEAPON_CLASS = ns.Number(Enum and Enum.ItemClass and Enum.ItemClass.Weapon, 2)
local SUB = Enum and Enum.ItemWeaponSubclass
local FISHING_POLE = ns.Number(SUB and SUB.Fishingpole, 20)

-- Verified against Blizzard_UIPanels_Game/Camelot/PaperDollFrameStats.lua and
-- SkillsFrame.lua (Forever 1.60.x) plus Data/WeaponMasters.lua.
-- Fist weapons (subclass 13) train and evaluate against Unarmed (skill 162)
-- while their proficiency spell is FIST (15590).
local SUBCLASS_INFO = {
	[ns.Number(SUB and SUB.Axe1H, 0)] = { skillID = 44, masterKey = "AXE1", localeKey = "WEAPON_AXE1" },
	[ns.Number(SUB and SUB.Axe2H, 1)] = { skillID = 172, masterKey = "AXE2", localeKey = "WEAPON_AXE2" },
	[ns.Number(SUB and SUB.Bows, 2)] = { skillID = 45, masterKey = "BOWS", localeKey = "WEAPON_BOWS" },
	[ns.Number(SUB and SUB.Guns, 3)] = { skillID = 46, masterKey = "GUNS", localeKey = "WEAPON_GUNS" },
	[ns.Number(SUB and SUB.Mace1H, 4)] = { skillID = 54, masterKey = "MACE1", localeKey = "WEAPON_MACE1" },
	[ns.Number(SUB and SUB.Mace2H, 5)] = { skillID = 160, masterKey = "MACE2", localeKey = "WEAPON_MACE2" },
	[ns.Number(SUB and SUB.Polearm, 6)] = { skillID = 229, masterKey = "POLEARMS", localeKey = "WEAPON_POLEARMS" },
	[ns.Number(SUB and SUB.Sword1H, 7)] = { skillID = 43, masterKey = "SWORD1", localeKey = "WEAPON_SWORD1" },
	[ns.Number(SUB and SUB.Sword2H, 8)] = { skillID = 55, masterKey = "SWORD2", localeKey = "WEAPON_SWORD2" },
	[ns.Number(SUB and SUB.Staff, 10)] = { skillID = 136, masterKey = "STAVES", localeKey = "WEAPON_STAVES" },
	[ns.Number(SUB and SUB.Unarmed, 13)] = { skillID = 162, masterKey = "FIST", localeKey = "WEAPON_FIST", preferLocale = true },
	[ns.Number(SUB and SUB.Dagger, 15)] = { skillID = 173, masterKey = "DAGGERS", localeKey = "WEAPON_DAGGERS" },
	[ns.Number(SUB and SUB.Thrown, 16)] = { skillID = 176, masterKey = "THROWN", localeKey = "WEAPON_THROWN" },
	[ns.Number(SUB and SUB.Crossbow, 18)] = { skillID = 226, masterKey = "CROSSBOWS", localeKey = "WEAPON_CROSSBOWS" },
	[ns.Number(SUB and SUB.Wand, 19)] = { skillID = 228, masterKey = nil, localeKey = "WEAPON_WANDS" },
}

local SKILL_ORDER = {
	"AXE1", "AXE2", "MACE1", "MACE2", "SWORD1", "SWORD2", "DAGGERS",
	"FIST", "POLEARMS", "STAVES", "BOWS", "CROSSBOWS", "GUNS", "THROWN",
}

-- Aufbau und Atlanten wie Blizzards Zauber- und Atemleiste (MirrorTimer.xml).
local BAR_WIDTH = 195
local BAR_HEIGHT = 13
local TEXT_HEIGHT = 14
local ICON_SIZE = 16
local ICON_GAP = 5
local EDGE = 2
local UPDATE_DELAY = 0.05
local FILL_ATLAS = "ui-castingbar-filling-applyingcrafting" -- blau wie die Atemleiste

local bar
local displayEntry
local modifierFrame
local hoveredOwner
local snapshot
local focusedSkillID
local lastRanks = {}
local updateQueued = false
local dragging = false
local dragEndedAt = 0

local RefreshNow
local ShowTooltip

---------------------------------------------------------------------------
-- Safe readers
---------------------------------------------------------------------------
local function PlainString(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then
		return value
	end
end

local function IsSecretTable(value)
	return ns.Secret(value) or (type(value) == "table" and issecrettable and issecrettable(value)) or false
end

local function SafeBool(value)
	if ns.Secret(value) or type(value) ~= "boolean" then
		return nil
	end
	return value
end

local function ReadSkillLine(skillID)
	if not C_SkillInfo then
		return nil
	end
	if type(C_SkillInfo.GetSkillLineInfoByID) == "function" then
		local info = C_SkillInfo.GetSkillLineInfoByID(skillID)
		if type(info) == "table" and not IsSecretTable(info) then
			return info
		end
	end
	if type(C_SkillInfo.GetNumSkillLines) == "function" and type(C_SkillInfo.GetSkillLineInfo) == "function" then
		local count = ns.Number(C_SkillInfo.GetNumSkillLines(), 0)
		for index = 1, count do
			local info = C_SkillInfo.GetSkillLineInfo(index)
			if type(info) == "table" and not IsSecretTable(info) and ns.Number(info.skillID) == skillID then
				return info
			end
		end
	end
end

local function IsProficiencyKnown(masterKey)
	local spellID = masterKey and ns.WeaponSkillSpells and ns.WeaponSkillSpells[masterKey]
	if not spellID then
		return nil
	end
	if not (C_SpellBook and type(C_SpellBook.IsSpellKnown) == "function") then
		return nil
	end
	return SafeBool(C_SpellBook.IsSpellKnown(spellID))
end

local function ItemDisplayName(itemID, slotID)
	if C_Item and type(C_Item.GetItemNameByID) == "function" then
		local name = PlainString(C_Item.GetItemNameByID(itemID))
		if name then
			return name
		end
	end
	if type(GetInventoryItemLink) == "function" then
		local link = PlainString(GetInventoryItemLink("player", slotID))
		local bracketed = link and link:match("%[(.-)%]")
		if bracketed and bracketed ~= "" then
			return bracketed
		end
	end
end

local function CityName(mapID)
	mapID = ns.Number(mapID)
	if not mapID or mapID <= 0 then
		return "?"
	end
	if C_Map and type(C_Map.GetMapInfo) == "function" then
		local info = C_Map.GetMapInfo(mapID)
		local name = type(info) == "table" and not IsSecretTable(info) and PlainString(info.name)
		if name then
			return name
		end
	end
	for _, place in ipairs(ns.Places or {}) do
		if place[7] == mapID and place[6] == "city" and type(place[5]) == "string" then
			return place[5]
		end
	end
	return tostring(mapID)
end

local function PlayerFactionLetter()
	if type(UnitFactionGroup) ~= "function" then
		return nil
	end
	local faction = PlainString(UnitFactionGroup("player"))
	if faction == "Alliance" then
		return "A"
	elseif faction == "Horde" then
		return "H"
	end
end

local function PlayerClassFile()
	if type(UnitClass) ~= "function" then
		return nil
	end
	return PlainString(select(2, UnitClass("player")))
end

---------------------------------------------------------------------------
-- Core evaluation (deterministic & testable)
---------------------------------------------------------------------------
local function ActiveSlots()
	local db = WeaponSkill.db
	local slots = { { id = MAIN_HAND, key = "main", label = L.WEAPONSKILL_SLOT_MAIN } }
	if not db or db.includeOffhand then
		slots[#slots + 1] = { id = OFF_HAND, key = "off", label = L.WEAPONSKILL_SLOT_OFF }
	end
	if not db or db.includeRanged then
		slots[#slots + 1] = { id = RANGED_SLOT, key = "ranged", label = L.WEAPONSKILL_SLOT_RANGED }
	end
	return slots
end

local function WeaponTypeName(spec, skillInfo)
	local clientName = skillInfo and PlainString(skillInfo.name)
	if spec.preferLocale then
		return L[spec.localeKey] or clientName or tostring(spec.skillID)
	end
	return clientName or L[spec.localeKey] or tostring(spec.skillID)
end

function WeaponSkill.CollectState(levelOverride)
	local level = ns.Number(levelOverride) or ns.Number(type(UnitLevel) == "function" and UnitLevel("player"))
	if not level or level <= 0 then
		return nil
	end
	local cap = level * 5
	if not (type(GetInventoryItemID) == "function" and C_Item and type(C_Item.GetItemInfoInstant) == "function") then
		return { level = level, cap = cap, entries = {}, underCap = {} }
	end

	local entries, underCap, bySkill = {}, {}, {}
	for _, slot in ipairs(ActiveSlots()) do
		local itemID = ns.Number(GetInventoryItemID("player", slot.id))
		if itemID and itemID > 0 then
			local _, _, _, _, icon, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
			classID, subClassID = ns.Number(classID), ns.Number(subClassID)
			if classID == WEAPON_CLASS and subClassID and subClassID ~= FISHING_POLE then
				local spec = SUBCLASS_INFO[subClassID]
				if spec then
					local info = ReadSkillLine(spec.skillID)
					local known = IsProficiencyKnown(spec.masterKey)
					local rank = info and ns.Number(info.rank)
					if rank == nil and known == false then
						rank = 0
					end
					if rank ~= nil then
						local existing = bySkill[spec.skillID]
						if existing then
							existing.slots[#existing.slots + 1] = slot.label
							local itemName = ItemDisplayName(itemID, slot.id)
							if itemName and itemName ~= existing.itemName then
								existing.itemNames[#existing.itemNames + 1] = itemName
							end
						else
							local modifier = info and ns.Number(info.modifier, 0) or 0
							local apiMax = info and ns.Number(info.maxRank) or cap
							local missing = math.max(0, cap - rank)
							local itemName = ItemDisplayName(itemID, slot.id)
							local entry = {
								skillID = spec.skillID,
								subClassID = subClassID,
								masterKey = spec.masterKey,
								name = WeaponTypeName(spec, info),
								skillName = info and PlainString(info.name) or nil,
								rank = rank,
								modifier = modifier,
								cap = cap,
								apiMax = apiMax,
								missing = missing,
								underCap = rank < cap,
								known = known,
								icon = ns.Number(icon),
								itemID = itemID,
								itemName = itemName,
								itemNames = itemName and { itemName } or {},
								slots = { slot.label },
							}
							bySkill[spec.skillID] = entry
							entries[#entries + 1] = entry
							if entry.underCap then
								underCap[#underCap + 1] = entry
							end
						end
					end
				end
			end
		end
	end

	return { level = level, cap = cap, entries = entries, underCap = underCap }
end

-- Returns needed faction weapon masters from Data/WeaponMasters.lua:
-- 1) Any equipped weapon whose proficiency is explicitly unlearned (known == false),
-- 2) Any other class-usable weapon skills not yet learned by this character.
-- Falls back to the equipped weapon's master only if spellbook proficiency data
-- is unavailable and a weapon is still below cap.
function WeaponSkill.CollectNeededMasters(state)
	local faction = PlayerFactionLetter()
	if not faction then
		return {}, false
	end
	local classFile = PlayerClassFile()
	local neededSet = {}
	local prioritySet = {}
	local anySpellCheck = false
	local equippedMissingSkill = false

	for _, entry in ipairs(state and state.entries or {}) do
		if entry.masterKey and entry.known == false then
			neededSet[entry.masterKey] = true
			prioritySet[entry.masterKey] = true
			equippedMissingSkill = true
			anySpellCheck = true
		elseif entry.masterKey and entry.known == true then
			anySpellCheck = true
		end
	end

	if classFile and ns.WeaponSkillClasses and ns.WeaponSkillSpells then
		for _, skillKey in ipairs(SKILL_ORDER) do
			local classes = ns.WeaponSkillClasses[skillKey]
			if classes and classes[classFile] then
				local known = IsProficiencyKnown(skillKey)
				if known ~= nil then
					anySpellCheck = true
					if known == false then
						neededSet[skillKey] = true
					end
				end
			end
		end
	end

	-- Fallback when spellbook API is unavailable: show masters for under-cap equipped weapons.
	if not anySpellCheck and not next(neededSet) then
		for _, entry in ipairs(state and state.underCap or {}) do
			if entry.masterKey then
				neededSet[entry.masterKey] = true
			end
		end
	end

	if not next(neededSet) then
		return {}, false
	end

	local masters = {}
	for _, master in ipairs(ns.WeaponMasters or {}) do
		if master[4] == faction then
			local skills, hasPriority = {}, false
			for _, skillKey in ipairs(master[6]) do
				if neededSet[skillKey] then
					skills[#skills + 1] = L["WEAPON_" .. skillKey] or skillKey
					if prioritySet[skillKey] then
						hasPriority = true
					end
				end
			end
			if #skills > 0 then
				masters[#masters + 1] = {
					mapID = master[1],
					city = CityName(master[1]),
					x = master[2],
					y = master[3],
					name = master[5],
					skills = skills,
					priority = hasPriority,
				}
			end
		end
	end

	table.sort(masters, function(a, b)
		if a.priority ~= b.priority then
			return a.priority
		end
		if #a.skills ~= #b.skills then
			return #a.skills > #b.skills
		end
		return a.name < b.name
	end)

	return masters, equippedMissingSkill
end

local function SelectActiveEntry(state)
	local list = state and state.underCap
	if not list or #list == 0 then
		return nil, 0
	end
	-- Track skill increases and automatically focus the skill that just gained a point.
	for _, entry in ipairs(state.entries) do
		local prev = lastRanks[entry.skillID]
		if prev and entry.rank > prev and entry.underCap then
			focusedSkillID = entry.skillID
		end
		lastRanks[entry.skillID] = entry.rank
	end
	if focusedSkillID then
		for index, entry in ipairs(list) do
			if entry.skillID == focusedSkillID then
				return entry, index
			end
		end
	end
	focusedSkillID = list[1].skillID
	return list[1], 1
end

local function CycleActiveWeapon()
	if not (snapshot and snapshot.underCap and #snapshot.underCap > 1) then
		return
	end
	local currentIndex = 1
	for index, entry in ipairs(snapshot.underCap) do
		if entry.skillID == focusedSkillID then
			currentIndex = index
			break
		end
	end
	local nextIndex = (currentIndex % #snapshot.underCap) + 1
	focusedSkillID = snapshot.underCap[nextIndex].skillID
	RefreshNow()
end

---------------------------------------------------------------------------
-- Tooltip (strict Shift-first rule with live MODIFIER_STATE_CHANGED refresh)
---------------------------------------------------------------------------
local function DetailsShown()
	if not WeaponSkill.db.shiftDetails then
		return true
	end
	return type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true
end

local function IsTooltipOwnedBy(owner)
	if not (GameTooltip and owner) or (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) then
		return false
	end
	if GameTooltip.IsOwned then
		return GameTooltip:IsOwned(owner)
	end
	return GameTooltip.GetOwner and GameTooltip:GetOwner() == owner or false
end

local function FormatRank(entry, includeModifier)
	if includeModifier and entry.modifier ~= 0 then
		local sign = entry.modifier > 0 and "+" or ""
		return ("%d (%s%d) / %d"):format(entry.rank, sign, entry.modifier, entry.cap)
	end
	return ("%d / %d"):format(entry.rank, entry.cap)
end

local function AddBlankLine()
	if GameTooltip_AddBlankLineToTooltip then
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
	else
		GameTooltip:AddLine(" ")
	end
end

local function AddHintLines(state)
	AddBlankLine()
	local clickHint = (state and state.underCap and #state.underCap > 1)
		and L.WEAPONSKILL_CLICK_HINT_MULTI or L.WEAPONSKILL_CLICK_HINT
	if GameTooltip_AddInstructionLine then
		GameTooltip_AddInstructionLine(GameTooltip, clickHint)
		GameTooltip_AddInstructionLine(GameTooltip, L.DISPLAY_HINT)
	else
		GameTooltip:AddLine(clickHint, 0.2, 1, 0.2, true)
		GameTooltip:AddLine(L.DISPLAY_HINT, 0.2, 1, 0.2, true)
	end
end

ShowTooltip = function(owner)
	if not (owner and snapshot and GameTooltip) or (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) then
		return
	end
	local showDetails = DetailsShown()
	local nr, ng, nb = NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b
	local gr, gg, gb = GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b
	local orR, orG, orB = ORANGE_FONT_COLOR.r, ORANGE_FONT_COLOR.g, ORANGE_FONT_COLOR.b

	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
	if GameTooltip_SetTitle then
		GameTooltip_SetTitle(GameTooltip, L.WEAPONSKILL_TITLE)
	else
		GameTooltip:AddLine(L.WEAPONSKILL_TITLE, nr, ng, nb)
	end

	for _, entry in ipairs(snapshot.entries) do
		local left = showDetails
			and ("%s (%s)"):format(entry.name, table.concat(entry.slots, ", "))
			or entry.name
		local right
		local rr, rg, rb
		if entry.underCap then
			right = showDetails
				and FormatRank(entry, true)
				or L.WEAPONSKILL_TIP_PROGRESS:format(entry.rank, entry.cap, entry.missing)
			rr, rg, rb = orR, orG, orB
		else
			right = FormatRank(entry, showDetails)
			rr, rg, rb = gr, gg, gb
		end
		GameTooltip:AddDoubleLine(left, right, 1, 1, 1, rr, rg, rb)

		if showDetails then
			local detailParts = {}
			if #entry.itemNames > 0 then
				detailParts[#detailParts + 1] = table.concat(entry.itemNames, ", ")
			end
			if entry.known == false then
				detailParts[#detailParts + 1] = L.WEAPONSKILL_NOT_LEARNED
			elseif entry.underCap then
				detailParts[#detailParts + 1] = L.WEAPONSKILL_REMAINING_DETAIL:format(entry.missing, snapshot.level, entry.cap)
			else
				detailParts[#detailParts + 1] = L.WEAPONSKILL_AT_CAP:format(snapshot.level)
			end
			GameTooltip:AddLine("  " .. table.concat(detailParts, " · "), 0.72, 0.72, 0.72, true)
			if entry.skillName and entry.skillName ~= entry.name then
				GameTooltip:AddLine("  " .. L.WEAPONSKILL_USES_SKILL:format(entry.skillName), 0.62, 0.78, 0.95, true)
			end
		end
	end

	if showDetails then
		local masters, urgent = WeaponSkill.CollectNeededMasters(snapshot)
		if #masters > 0 then
			AddBlankLine()
			local header = urgent and L.WEAPONSKILL_MASTERS_NEEDED or L.WEAPONSKILL_MASTERS_HEADER
			GameTooltip:AddLine(header, nr, ng, nb)
			for _, master in ipairs(masters) do
				local who = L.WEAPONSKILL_MASTER_LOC:format(master.name, master.city, master.x, master.y)
				local lr, lg, lb = master.priority and orR or 1, master.priority and orG or 1, master.priority and orB or 1
				GameTooltip:AddDoubleLine("  " .. who, table.concat(master.skills, ", "), lr, lg, lb, 0.8, 0.8, 0.8)
			end
			GameTooltip:AddLine("  " .. L.WORLDMAP_WEAPON_COST, 0.62, 0.62, 0.62, true)
		end
	else
		AddBlankLine()
		GameTooltip:AddLine(L.WEAPONSKILL_SHIFT_HINT, 0.65, 0.65, 0.65, true)
	end

	AddHintLines(snapshot)
	GameTooltip:Show()
end

local function SetHovered(owner)
	hoveredOwner = owner
	if not modifierFrame then
		modifierFrame = CreateFrame("Frame")
		modifierFrame:SetScript("OnEvent", ns.Measured("WeaponSkill: shift tooltip", function(_, _, key)
			if key ~= "LSHIFT" and key ~= "RSHIFT" then
				return
			end
			if hoveredOwner and hoveredOwner:IsVisible() and IsTooltipOwnedBy(hoveredOwner) then
				ShowTooltip(hoveredOwner)
			elseif hoveredOwner then
				SetHovered(nil)
			end
		end))
	end
	if owner then
		modifierFrame:RegisterEvent("MODIFIER_STATE_CHANGED")
	else
		modifierFrame:UnregisterEvent("MODIFIER_STATE_CHANGED")
	end
end

---------------------------------------------------------------------------
-- Direct context menu (ordered via ns.AddSortedMenuEntries)
---------------------------------------------------------------------------
local function OpenContextMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(L.WEAPONSKILL_TITLE)
		ns.AddSortedMenuEntries(root, function(menu)
			ns.CreateOptionCheckbox(menu, L.WEAPONSKILL_INCLUDE_OFFHAND, "WeaponSkill", "includeOffhand", L.WEAPONSKILL_INCLUDE_OFFHAND_DESC)
			ns.CreateOptionCheckbox(menu, L.WEAPONSKILL_INCLUDE_RANGED, "WeaponSkill", "includeRanged", L.WEAPONSKILL_INCLUDE_RANGED_DESC)
			ns.CreateOptionCheckbox(menu, L.WEAPONSKILL_SHIFT_DETAILS, "WeaponSkill", "shiftDetails", L.WEAPONSKILL_SHIFT_DETAILS_DESC)
			if snapshot and snapshot.underCap and #snapshot.underCap > 1 then
				local switchMenu = menu:CreateButton(L.WEAPONSKILL_SELECT_WEAPON)
				for _, entry in ipairs(snapshot.underCap) do
					local skillID = entry.skillID
					ns.CreateMenuRadio(switchMenu, ("%s (%d/%d)"):format(entry.name, entry.rank, entry.cap),
						function() return focusedSkillID == skillID end,
						function()
							focusedSkillID = skillID
							RefreshNow()
						end, skillID)
				end
			end
			menu:CreateButton(L.WEAPONSKILL_OPEN_SETTINGS, function()
				ns:OpenSettings(WeaponSkill)
			end)
		end)
	end)
end

---------------------------------------------------------------------------
-- Slim movable progress bar (starts locked via ns:RegisterDisplay)
---------------------------------------------------------------------------
local function PlaceDefault(frame)
	frame:ClearAllPoints()
	frame:SetPoint("TOP", UIParent, "TOP", 0, -76)
end

local function ApplyFonts(frame)
	if not frame then
		return
	end
	local face = ns.GetFontFace and ns.GetFontFace()
	if face then
		frame.Label:SetFont(face, 10, "")
		frame.Value:SetFont(face, 10, "")
	end
end

local function EnsureBar()
	if bar then
		return bar
	end
	local frame = CreateFrame("Frame", "ForeverPlusWeaponSkillBar", UIParent)
	frame:SetFrameStrata("LOW")
	frame:SetSize(ICON_SIZE + ICON_GAP + BAR_WIDTH + 2 * EDGE, BAR_HEIGHT + TEXT_HEIGHT + 2 * EDGE)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)

	local status = CreateFrame("StatusBar", nil, frame)
	status:SetSize(BAR_WIDTH, BAR_HEIGHT)
	status:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -EDGE, -EDGE)
	status:SetStatusBarTexture(FILL_ATLAS)
	status:SetMinMaxValues(0, 1)
	status:SetValue(0)
	frame.StatusBar = status

	local textBox = frame:CreateTexture(nil, "BACKGROUND", nil, 0)
	textBox:SetAtlas("ui-castingbar-textbox")
	textBox:SetPoint("TOPLEFT", status, "TOPLEFT", 0, 0)
	textBox:SetPoint("BOTTOMRIGHT", status, "BOTTOMRIGHT", 0, -TEXT_HEIGHT)

	local bg = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
	bg:SetAtlas("ui-castingbar-background")
	bg:SetPoint("TOPLEFT", status, "TOPLEFT", -1, 1)
	bg:SetPoint("BOTTOMRIGHT", status, "BOTTOMRIGHT", 1, -1)

	local border = status:CreateTexture(nil, "OVERLAY")
	border:SetAtlas("ui-castingbar-frame")
	border:SetPoint("TOPLEFT", status, "TOPLEFT", -EDGE, EDGE)
	border:SetPoint("BOTTOMRIGHT", status, "BOTTOMRIGHT", EDGE, -EDGE)

	local icon = frame:CreateTexture(nil, "ARTWORK")
	icon:SetSize(ICON_SIZE, ICON_SIZE)
	icon:SetPoint("RIGHT", status, "LEFT", -ICON_GAP, 0)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	icon:Hide()
	frame.Icon = icon

	local value = status:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	value:SetPoint("TOPRIGHT", status, "BOTTOMRIGHT", -4, 0)
	value:SetHeight(TEXT_HEIGHT - 2)
	value:SetJustifyH("RIGHT")
	value:SetJustifyV("MIDDLE")
	value:SetWordWrap(false)
	frame.Value = value

	local label = status:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	label:SetPoint("TOPLEFT", status, "BOTTOMLEFT", 4, 0)
	label:SetPoint("BOTTOMRIGHT", value, "BOTTOMLEFT", -6, 0)
	label:SetJustifyH("LEFT")
	label:SetJustifyV("MIDDLE")
	label:SetWordWrap(false)
	frame.Label = label

	ApplyFonts(frame)

	frame:SetScript("OnEnter", ns.Measured("WeaponSkill: bar enter", function(self)
		SetHovered(self)
		ShowTooltip(self)
	end))
	frame:SetScript("OnLeave", ns.Measured("WeaponSkill: bar leave", function(self)
		if hoveredOwner == self then
			SetHovered(nil)
		end
		GameTooltip_Hide()
	end))
	frame:SetScript("OnHide", ns.Measured("WeaponSkill: bar hide", function(self)
		dragging = false
		if hoveredOwner == self then
			SetHovered(nil)
			GameTooltip_Hide()
		end
	end))
	frame:SetScript("OnMouseUp", ns.Measured("WeaponSkill: bar click", function(self, mouseButton)
		local now = ns.Number(type(GetTime) == "function" and GetTime() or 0, 0)
		if dragging or (now - dragEndedAt) < 0.1 then
			return
		end
		if mouseButton == "LeftButton" then
			if GameTooltip and IsTooltipOwnedBy(self) then
				GameTooltip:Hide()
			end
			OpenContextMenu(self)
		elseif mouseButton == "MiddleButton" then
			CycleActiveWeapon()
		end
	end))

	if ns.RegisterDisplay then
		displayEntry = ns:RegisterDisplay(frame, "WeaponSkillBar", PlaceDefault)
		frame:HookScript("OnDragStart", ns.Measured("WeaponSkill: bar drag start", function()
			dragging = true
		end))
		frame:HookScript("OnDragStop", ns.Measured("WeaponSkill: bar drag stop", function()
			dragging = false
			dragEndedAt = ns.Number(type(GetTime) == "function" and GetTime() or 0, 0)
		end))
	else
		PlaceDefault(frame)
	end

	frame:Hide()
	bar = frame
	return bar
end

local function HideBar()
	if hoveredOwner and hoveredOwner == bar then
		SetHovered(nil)
		if IsTooltipOwnedBy(bar) then
			GameTooltip_Hide()
		end
	end
	if bar and bar:IsShown() then
		bar:Hide()
	end
end

local function ApplyBar(state)
	if not (WeaponSkill.db.enabled and state) then
		HideBar()
		return
	end
	local active, activeIndex = SelectActiveEntry(state)
	if not active then
		HideBar()
		return
	end
	local frame = EnsureBar()
	frame.StatusBar:SetMinMaxValues(0, math.max(1, active.cap))
	frame.StatusBar:SetValue(math.min(active.rank, active.cap))

	if active.icon and active.icon > 0 then
		frame.Icon:SetTexture(active.icon)
		frame.Icon:Show()
	else
		frame.Icon:Hide()
	end

	local labelText = #state.underCap > 1
		and ("%s (%d/%d)"):format(active.name, activeIndex, #state.underCap)
		or active.name
	frame.Label:SetText(labelText)
	frame.Value:SetText(L.WEAPONSKILL_BAR_VALUE:format(active.rank, active.cap, active.missing))
	frame:Show()

	if hoveredOwner == frame and IsTooltipOwnedBy(frame) then
		ShowTooltip(frame)
	end
end

RefreshNow = function(levelOverride)
	updateQueued = false
	if not WeaponSkill.db or not WeaponSkill.db.enabled then
		snapshot = nil
		HideBar()
		return nil
	end
	snapshot = WeaponSkill.CollectState(levelOverride)
	ApplyBar(snapshot)
	return snapshot
end

local function QueueRefresh(levelOverride)
	if levelOverride then
		RefreshNow(levelOverride)
		return
	end
	if updateQueued then
		return
	end
	updateQueued = true
	ns.After("WeaponSkill: refresh", UPDATE_DELAY, function()
		RefreshNow()
	end)
end

---------------------------------------------------------------------------
-- Events, lifecycle and options
---------------------------------------------------------------------------
local function OnEquipmentChanged(_, _, slot)
	if slot == nil or slot == MAIN_HAND or slot == OFF_HAND or slot == RANGED_SLOT then
		QueueRefresh()
	end
end

local function OnSkillChanged()
	QueueRefresh()
end

local function OnLevelUp(_, _, newLevel)
	RefreshNow(ns.Number(newLevel))
end

local function OnUnitLevel(_, _, unit)
	if unit == "player" then
		QueueRefresh()
	end
end

local function OnSpellsChanged()
	if hoveredOwner and hoveredOwner:IsVisible() and IsTooltipOwnedBy(hoveredOwner) then
		ShowTooltip(hoveredOwner)
	end
end

local function OnEnteringWorld()
	RefreshNow()
end

function WeaponSkill:UpdateFont()
	ApplyFonts(bar)
end

function WeaponSkill:UpdateWatch()
	local on = self.db.enabled and true or false
	self:ToggleEvent("PLAYER_ENTERING_WORLD", on, OnEnteringWorld)
	self:ToggleEvent("PLAYER_EQUIPMENT_CHANGED", on, OnEquipmentChanged)
	self:ToggleEvent("SKILL_LINES_CHANGED", on, OnSkillChanged)
	self:ToggleEvent("CHAT_MSG_SKILL", on, OnSkillChanged)
	self:ToggleEvent("PLAYER_LEVEL_UP", on, OnLevelUp)
	self:ToggleEvent("UNIT_LEVEL", on, OnUnitLevel)
	self:ToggleEvent("SPELLS_CHANGED", on, OnSpellsChanged)
	RefreshNow()
end

function WeaponSkill:OnLogin()
	self:UpdateWatch()
end

function WeaponSkill:OnOptionChanged()
	self:UpdateWatch()
end

WeaponSkill.Refresh = RefreshNow
WeaponSkill.GetBar = function() return bar end
WeaponSkill.GetDisplayEntry = function() return displayEntry end
WeaponSkill.CycleActive = CycleActiveWeapon

WeaponSkill.options = {
	{ key = "enabled", type = "toggle", name = L.WEAPONSKILL_ENABLE, desc = L.WEAPONSKILL_ENABLE_DESC, new = true },
	{ key = "includeOffhand", type = "toggle", name = L.WEAPONSKILL_INCLUDE_OFFHAND, desc = L.WEAPONSKILL_INCLUDE_OFFHAND_DESC,
		parent = "enabled", new = true },
	{ key = "includeRanged", type = "toggle", name = L.WEAPONSKILL_INCLUDE_RANGED, desc = L.WEAPONSKILL_INCLUDE_RANGED_DESC,
		parent = "enabled", new = true },
	{ key = "shiftDetails", type = "toggle", name = L.WEAPONSKILL_SHIFT_DETAILS, desc = L.WEAPONSKILL_SHIFT_DETAILS_DESC,
		parent = "enabled", new = true },
}
