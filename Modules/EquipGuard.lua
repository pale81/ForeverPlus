-- Equipment & instance preparation guard: warns when a fishing pole or riding
-- trinket is still equipped in combat/targeting/instances, offers one-click
-- weapon restore out of combat, and checks durability, ammo, class reagents
-- and free bag slots on instance entry or via /fp bereit (/fp ready).
local _, ns = ...
local L = ns.L

local EquipGuard = ns:NewModule("EquipGuard", {
	title = L.EQUIPGUARD_TITLE,
	order = 4.95,
	defaults = {
		enabled = true,
		checkFishingPole = true,
		checkRidingGear = true,
		checkInstancePrep = true,
		durabilityThreshold = 40,
	},
	charDefaults = {
		lastWeapons = {},
	},
})

local MAIN_HAND = ns.Number(INVSLOT_MAINHAND, 16)
local OFF_HAND = ns.Number(INVSLOT_OFFHAND, 17)
local RANGED_SLOT = ns.Number(INVSLOT_RANGED, 18)
local AMMO_SLOT = ns.Number(INVSLOT_AMMO, 0)
local TRINKET_SLOTS = { ns.Number(INVSLOT_TRINKET1, 13), ns.Number(INVSLOT_TRINKET2, 14) }
local DURABILITY_SLOTS = { 1, 3, 5, 6, 7, 8, 9, 10, 16, 17, 18 }

local WARN_COOLDOWN = 45
local BANNER_DURATION = 12
local MIN_FREE_BAG_SLOTS = 3
local HUNTER_MIN_AMMO = 200
local OTHER_MIN_AMMO = 20

-- Verified Classic/Forever riding trinket item IDs (11122 Carrot on a Stick in Data/QuestRewardsEG.lua).
local RIDING_TRINKETS = {
	[11122] = true, -- Carrot on a Stick
	[25653] = true, -- Riding Crop
	[32863] = true, -- Skybreaker Whip
}

-- Verified Forever reagent item IDs (Data/VendorItemsEG.lua) and spell IDs (trainers.json, talent_scan.enUS.json;
-- the reagent of each spell in SpellReagents, Forever build 1.60.1.71037).
-- Each rule triggers only when the character actually knows at least one of its spells.
-- min: needed for an instance; warn: SupplyWatch warns once the count drops below it.
local CLASS_REAGENTS = {
	SHAMAN = {
		{ spells = { 20608 }, items = { 17030 }, min = 1, warn = 2, fallbackKey = "EQUIPGUARD_REAGENT_ANKH" },
	},
	WARLOCK = {
		{ spells = { 693, 20752, 20755, 20756, 20757, 698 }, items = { 6265 }, min = 3, warn = 3, fallbackKey = "EQUIPGUARD_REAGENT_SHARD" },
	},
	PALADIN = {
		{ spells = { 19752 }, items = { 17033 }, min = 1, warn = 1, fallbackKey = "EQUIPGUARD_REAGENT_DIVINITY" },
		{ spells = { 25898, 25782, 25916, 25894, 25918 }, items = { 21177 }, min = 5, warn = 10, fallbackKey = "EQUIPGUARD_REAGENT_KINGS" },
	},
	DRUID = {
		{ spells = { 20484, 20739, 20742, 20747, 20748 }, items = { 17034, 17035, 17036, 17037, 17038 }, min = 1, warn = 1, fallbackKey = "EQUIPGUARD_REAGENT_SEED" },
		{ spells = { 21849, 21850 }, items = { 17021, 17026 }, min = 2, warn = 5, fallbackKey = "EQUIPGUARD_REAGENT_WILD" },
	},
	PRIEST = {
		{ spells = { 21562, 21564 }, items = { 17028, 17029 }, min = 2, warn = 5, fallbackKey = "EQUIPGUARD_REAGENT_CANDLE" },
	},
	MAGE = {
		{ spells = { 23028 }, items = { 17020 }, min = 2, warn = 5, fallbackKey = "EQUIPGUARD_REAGENT_POWDER" },
		{ spells = { 3561, 3562, 3563, 3565, 3566, 3567, 1297659 }, items = { 17031 }, min = 1, warn = 2, fallbackKey = "EQUIPGUARD_REAGENT_TELEPORT" },
		{ spells = { 10059, 11416, 11417, 11418, 11419, 11420 }, items = { 17032 }, min = 1, warn = 2, fallbackKey = "EQUIPGUARD_REAGENT_PORTAL" },
	},
	ROGUE = {
		{ spells = { 1856, 1857 }, items = { 5140 }, min = 1, warn = 3, fallbackKey = "EQUIPGUARD_REAGENT_FLASH" },
	},
}
EquipGuard.CLASS_REAGENTS = CLASS_REAGENTS

-- Ammo below this counts as low (instance check and SupplyWatch).
function EquipGuard.MinAmmo(classToken)
	return classToken == "HUNTER" and HUNTER_MIN_AMMO or OTHER_MIN_AMMO
end

local banner
local hideTimer
local lastShownSig = nil
local lastShownAt = 0
local wasInInstance = false
local wasMounted = false

local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function IsFishingPole(itemID)
	itemID = ns.Number(itemID)
	if not itemID or itemID <= 0 then
		return false
	end
	if not (C_Item and C_Item.GetItemInfoInstant) then
		return false
	end
	local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
	local poleSub = ns.Number(Enum and Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Fishingpole, 20)
	local weaponClass = ns.Number(Enum and Enum.ItemClass and Enum.ItemClass.Weapon, 2)
	return classID == weaponClass and subClassID == poleSub
end

local function HasAmmoWeapon()
	local rangedID = ns.Number(GetInventoryItemID and GetInventoryItemID("player", RANGED_SLOT))
	if not rangedID or rangedID <= 0 or not (C_Item and C_Item.GetItemInfoInstant) then
		return false
	end
	local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(rangedID)
	local weaponClass = ns.Number(Enum and Enum.ItemClass and Enum.ItemClass.Weapon, 2)
	if classID ~= weaponClass then
		return false
	end
	local sub = Enum and Enum.ItemWeaponSubclass
	local bows = ns.Number(sub and sub.Bows, 2)
	local guns = ns.Number(sub and sub.Guns, 3)
	local crossbow = ns.Number(sub and sub.Crossbow, 18)
	return subClassID == bows or subClassID == guns or subClassID == crossbow
end
EquipGuard.HasAmmoWeapon = HasAmmoWeapon

local function ItemDisplayName(itemID, fallback)
	local name = C_Item and C_Item.GetItemNameByID and PlainString(C_Item.GetItemNameByID(itemID))
	if not name and C_Item and C_Item.GetItemInfo then
		name = PlainString(C_Item.GetItemInfo(itemID))
	end
	return name or fallback or tostring(itemID)
end
EquipGuard.ItemDisplayName = ItemDisplayName

local function KnowsAnySpell(spellList)
	if not (C_SpellBook and C_SpellBook.IsSpellKnown) then
		return false
	end
	for _, spellID in ipairs(spellList) do
		local known = C_SpellBook.IsSpellKnown(spellID)
		if not ns.Secret(known) and known then
			return true
		end
	end
	return false
end
EquipGuard.KnowsAnySpell = KnowsAnySpell

local function SavedWeapons()
	local saved = EquipGuard.cdb and EquipGuard.cdb.lastWeapons
	if saved and ns.Number(saved.main) then
		return saved
	end
	local helpers = ns:GetModule("Helpers")
	local helperSaved = helpers and helpers.cdb and helpers.cdb.fishingWeapons
	if helperSaved and ns.Number(helperSaved.main) then
		return helperSaved
	end
	return nil
end

local function CanRestoreWeapons()
	local weapons = SavedWeapons()
	if not weapons then
		return false
	end
	local mainID = ns.Number(weapons.main)
	if not mainID or IsFishingPole(mainID) then
		return false
	end
	local count = C_Item and C_Item.GetItemCount and ns.Number(C_Item.GetItemCount(mainID), 0) or 0
	return count > 0
end

local function RememberCurrentWeapons()
	if not (EquipGuard.cdb and GetInventoryItemID) then
		return
	end
	local mainID = ns.Number(GetInventoryItemID("player", MAIN_HAND))
	if not mainID or mainID <= 0 or IsFishingPole(mainID) then
		return
	end
	local offID = ns.Number(GetInventoryItemID("player", OFF_HAND))
	local store = EquipGuard.cdb.lastWeapons
	store.main = mainID
	store.off = (offID and offID > 0) and offID or nil
end

local function LowestDurability()
	if not GetInventoryItemDurability then
		return nil
	end
	local lowest
	for _, slot in ipairs(DURABILITY_SLOTS) do
		local cur, maxVal = GetInventoryItemDurability(slot)
		cur, maxVal = ns.Number(cur), ns.Number(maxVal)
		if cur and maxVal and maxVal > 0 then
			local pct = math.floor(cur / maxVal * 100 + 0.5)
			if not lowest or pct < lowest then
				lowest = pct
			end
		end
	end
	return lowest
end

local function FreeNormalBagSlots()
	if not (C_Container and C_Container.GetContainerNumFreeSlots) then
		return nil
	end
	local total = 0
	local hasNormalBag = false
	for bag = 0, 4 do
		local free, bagType = C_Container.GetContainerNumFreeSlots(bag)
		free, bagType = ns.Number(free), ns.Number(bagType, 0)
		if free and bagType == 0 then
			hasNormalBag = true
			total = total + free
		end
	end
	return hasNormalBag and total or nil
end

---------------------------------------------------------------------------
-- Core evaluation (deterministic & testable)
---------------------------------------------------------------------------
-- context: "combat" | "target" | "mount" | "instance" | "manual"
function EquipGuard.CollectIssues(context)
	local db = EquipGuard.db
	if not (db and (db.enabled or context == "manual")) then
		return {}
	end
	local issues = {}
	local mounted = IsMounted and IsMounted() or false
	local channeling = UnitChannelInfo and UnitChannelInfo("player") ~= nil or false

	-- 1. Fishing pole still equipped
	if db.checkFishingPole then
		local mainID = ns.Number(GetInventoryItemID and GetInventoryItemID("player", MAIN_HAND))
		if mainID and IsFishingPole(mainID) then
			local allow = context == "manual" or context == "instance" or context == "combat"
				or (not channeling and (context == "target" or context == "mount"))
			if allow then
				issues[#issues + 1] = {
					kind = "fishingPole",
					text = L.EQUIPGUARD_ISSUE_POLE,
					canRestore = CanRestoreWeapons(),
				}
			end
		end
	end

	-- 2. Riding trinket equipped while dismounted
	if db.checkRidingGear and not mounted and context ~= "mount" then
		for _, slot in ipairs(TRINKET_SLOTS) do
			local itemID = ns.Number(GetInventoryItemID and GetInventoryItemID("player", slot))
			if itemID and RIDING_TRINKETS[itemID] then
				local name = ItemDisplayName(itemID, L.EQUIPGUARD_RIDING_FALLBACK)
				issues[#issues + 1] = {
					kind = "ridingGear",
					text = L.EQUIPGUARD_ISSUE_RIDING:format(name),
				}
				break
			end
		end
	end

	-- 3. Instance preparation (only on instance entry or manual /fp bereit)
	if db.checkInstancePrep and (context == "instance" or context == "manual") then
		local threshold = ns.Number(db.durabilityThreshold, 40)
		local lowest = LowestDurability()
		if lowest and lowest < threshold then
			issues[#issues + 1] = {
				kind = "durability",
				text = L.EQUIPGUARD_ISSUE_DURABILITY:format(lowest),
			}
		end

		if HasAmmoWeapon() and GetInventoryItemCount then
			local _, classToken = UnitClass("player")
			local minAmmo = EquipGuard.MinAmmo(classToken)
			local ammoCount = ns.Number(GetInventoryItemCount("player", AMMO_SLOT), 0)
			if ammoCount < minAmmo then
				issues[#issues + 1] = {
					kind = "ammo",
					text = L.EQUIPGUARD_ISSUE_AMMO:format(ammoCount),
				}
			end
		end

		local _, classToken = UnitClass("player")
		local rules = classToken and CLASS_REAGENTS[classToken]
		if rules and C_Item and C_Item.GetItemCount then
			for _, rule in ipairs(rules) do
				if KnowsAnySpell(rule.spells) then
					local total = 0
					for _, itemID in ipairs(rule.items) do
						total = total + ns.Number(C_Item.GetItemCount(itemID), 0)
					end
					if total < rule.min then
						local reagentName = ItemDisplayName(rule.items[#rule.items], L[rule.fallbackKey])
						issues[#issues + 1] = {
							kind = "reagent",
							text = L.EQUIPGUARD_ISSUE_REAGENT:format(reagentName, total, rule.min),
						}
					end
				end
			end
		end

		local freeSlots = FreeNormalBagSlots()
		if freeSlots and freeSlots < MIN_FREE_BAG_SLOTS then
			issues[#issues + 1] = {
				kind = "bags",
				text = L.EQUIPGUARD_ISSUE_BAGS:format(freeSlots),
			}
		end
	end

	return issues
end

---------------------------------------------------------------------------
-- Weapon restore (always out of combat)
---------------------------------------------------------------------------
local function DoRestoreWeapons()
	local weapons = SavedWeapons()
	if not weapons then
		return
	end
	local mainID = ns.Number(weapons.main)
	if not mainID or IsFishingPole(mainID) then
		return
	end
	if not (C_Item and C_Item.EquipItemByName and C_Item.GetItemCount) then
		return
	end
	if ns.Number(C_Item.GetItemCount(mainID), 0) <= 0 then
		return
	end
	C_Item.EquipItemByName(mainID, MAIN_HAND)
	local offID = ns.Number(weapons.off)
	if offID and offID > 0 then
		local needed = (offID == mainID) and 2 or 1
		if ns.Number(C_Item.GetItemCount(offID), 0) >= needed then
			C_Item.EquipItemByName(offID, OFF_HAND)
		end
	end
end

function EquipGuard.RestoreWeapons()
	if InCombatLockdown() then
		ns.PrintAlways(L.EQUIPGUARD_COMBAT_QUEUED)
		ns.RunOutOfCombat(DoRestoreWeapons)
		return
	end
	DoRestoreWeapons()
	if banner and banner:IsShown() then
		local remaining = EquipGuard.CollectIssues("target")
		if #remaining == 0 then
			banner:Hide()
		end
	end
end

---------------------------------------------------------------------------
-- Compact movable warning banner (starts locked via ns:RegisterDisplay)
---------------------------------------------------------------------------
local function CancelHideTimer()
	if hideTimer then
		hideTimer:Cancel()
		hideTimer = nil
	end
end

local function PlaceDefault(frame)
	frame:ClearAllPoints()
	frame:SetPoint("TOP", UIParent, "TOP", 0, -150)
end

local function EnsureBanner()
	if banner then
		return banner
	end
	banner = ns.CreatePanel("ForeverPlusEquipGuardFrame", { close = true })
	banner:SetSize(310, 88)
	banner.Title:SetTextColor(1, 0.82, 0)
	banner.Lines = {}
	for i = 1, 6 do
		local line = banner:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		line:SetJustifyH("LEFT")
		line:SetPoint("LEFT", banner, "LEFT", 14, 0)
		line:SetPoint("RIGHT", banner, "RIGHT", -14, 0)
		line:Hide()
		banner.Lines[i] = line
	end

	local restoreBtn = CreateFrame("Button", nil, banner, "UIPanelButtonTemplate")
	restoreBtn:SetSize(136, 22)
	restoreBtn:SetText(L.EQUIPGUARD_RESTORE_BTN)
	restoreBtn:SetScript("OnClick", ns.Measured("EquipGuard: restore click", function()
		EquipGuard.RestoreWeapons()
	end))
	restoreBtn:Hide()
	banner.RestoreButton = restoreBtn

	banner:SetScript("OnHide", CancelHideTimer)
	if ns.RegisterDisplay then
		ns:RegisterDisplay(banner, "equipGuard", PlaceDefault)
	else
		PlaceDefault(banner)
	end
	return banner
end

local function IssueSignature(issues)
	local parts = {}
	for i = 1, #issues do
		parts[i] = issues[i].kind .. ":" .. issues[i].text
	end
	return table.concat(parts, "|")
end

local function ShowBanner(title, issues)
	local frame = EnsureBanner()
	frame.Title:SetText(title)
	local y = -34
	local showRestore = false
	local maxLines = math.min(#issues, #frame.Lines)
	for i = 1, #frame.Lines do
		local line = frame.Lines[i]
		if i <= maxLines then
			line:ClearAllPoints()
			line:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, y)
			line:SetPoint("RIGHT", frame, "RIGHT", -14, 0)
			line:SetText("• " .. issues[i].text)
			line:SetTextColor(1, 0.90, 0.65)
			line:Show()
			y = y - 16
			if issues[i].canRestore then
				showRestore = true
			end
		else
			line:Hide()
		end
	end

	if showRestore then
		frame.RestoreButton:ClearAllPoints()
		frame.RestoreButton:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, y - 4)
		frame.RestoreButton:Show()
		y = y - 30
	else
		frame.RestoreButton:Hide()
	end

	frame:SetHeight(math.max(66, -y + 12))
	frame:Show()
	if frame.Fade then
		frame.Fade:Play()
	end
	CancelHideTimer()
	hideTimer = ns.NewTimer("EquipGuard: auto hide", BANNER_DURATION, function()
		hideTimer = nil
		if frame:IsShown() then
			frame:Hide()
		end
	end)
end

function EquipGuard.Evaluate(context, force)
	local issues = EquipGuard.CollectIssues(context)
	if #issues == 0 then
		if force then
			ns.PrintAlways(L.EQUIPGUARD_ALL_OK)
		end
		if banner and banner:IsShown() and context ~= "mount" then
			banner:Hide()
		end
		return issues
	end

	local now = ns.Number(GetTime(), 0)
	local sig = IssueSignature(issues)
	if not force and sig == lastShownSig and (now - lastShownAt) < WARN_COOLDOWN then
		return issues
	end
	lastShownSig = sig
	lastShownAt = now

	local title = (context == "instance" or context == "manual")
		and L.EQUIPGUARD_BANNER_INSTANCE or L.EQUIPGUARD_BANNER_EQUIP
	ShowBanner(title, issues)
	return issues
end

function EquipGuard.CheckNow(force)
	return EquipGuard.Evaluate("manual", force ~= false)
end

function EquipGuard.Command(msg)
	local arg = (msg or ""):match("^%S+%s*(.*)$") or ""
	if arg == "waffe" or arg == "restore" or arg == "weapon" then
		EquipGuard.RestoreWeapons()
	else
		EquipGuard.CheckNow(true)
	end
end

---------------------------------------------------------------------------
-- Events, lifecycle and options
---------------------------------------------------------------------------
local function OnEquipmentChanged(_, _, slot)
	if slot == MAIN_HAND or slot == OFF_HAND then
		RememberCurrentWeapons()
	end
	if banner and banner:IsShown() then
		local remaining = EquipGuard.CollectIssues("target")
		if #remaining == 0 then
			banner:Hide()
		end
	end
end

local function InGroupInstance()
	if not IsInInstance then
		return false
	end
	local inInst, instType = IsInInstance()
	return (not ns.Secret(inInst) and inInst) and (instType == "party" or instType == "raid") or false
end

local function OnEnteringWorld()
	RememberCurrentWeapons()
	local groupInst = InGroupInstance()
	if groupInst and not wasInInstance then
		lastShownSig = nil
		EquipGuard.Evaluate("instance", false)
	end
	wasInInstance = groupInst
	wasMounted = IsMounted and IsMounted() or false
end

local function OnCombatStart()
	EquipGuard.Evaluate("combat", false)
end

local function OnTargetChanged()
	if not (UnitExists and UnitExists("target")) then
		return
	end
	if UnitIsDeadOrGhost and UnitIsDeadOrGhost("target") then
		return
	end
	local hostile = UnitCanAttack and UnitCanAttack("player", "target")
	if ns.Secret(hostile) or not hostile then
		return
	end
	EquipGuard.Evaluate("target", false)
end

local function OnMountChanged()
	local mounted = IsMounted and IsMounted() or false
	if mounted and not wasMounted then
		EquipGuard.Evaluate("mount", false)
	end
	wasMounted = mounted
end

function EquipGuard:UpdateWatch()
	local db = self.db
	local on = db.enabled and true or false
	local needEquip = on and (db.checkFishingPole or db.checkRidingGear)
	local needAny = on and (db.checkFishingPole or db.checkRidingGear or db.checkInstancePrep)

	self:ToggleEvent("PLAYER_EQUIPMENT_CHANGED", needAny, OnEquipmentChanged)
	self:ToggleEvent("PLAYER_ENTERING_WORLD", needAny, OnEnteringWorld)
	self:ToggleEvent("PLAYER_REGEN_DISABLED", needEquip, OnCombatStart)
	self:ToggleEvent("PLAYER_TARGET_CHANGED", needEquip, OnTargetChanged)
	self:ToggleEvent("PLAYER_MOUNT_DISPLAY_CHANGED", on and db.checkFishingPole, OnMountChanged)

	if not needAny and banner and banner:IsShown() then
		banner:Hide()
	end
end

function EquipGuard:OnLogin()
	RememberCurrentWeapons()
	wasMounted = IsMounted and IsMounted() or false
	wasInInstance = InGroupInstance()
	self:UpdateWatch()
end

function EquipGuard:OnOptionChanged()
	self:UpdateWatch()
end

EquipGuard.options = {
	{ key = "enabled", type = "toggle", name = L.EQUIPGUARD_ENABLE, desc = L.EQUIPGUARD_ENABLE_DESC, new = true },
	{ key = "checkFishingPole", type = "toggle", name = L.EQUIPGUARD_POLE, desc = L.EQUIPGUARD_POLE_DESC,
		parent = "enabled", new = true },
	{ key = "checkRidingGear", type = "toggle", name = L.EQUIPGUARD_RIDING, desc = L.EQUIPGUARD_RIDING_DESC,
		parent = "enabled", new = true },
	{ key = "checkInstancePrep", type = "toggle", name = L.EQUIPGUARD_INSTANCE, desc = L.EQUIPGUARD_INSTANCE_DESC,
		parent = "enabled", new = true },
	{ key = "durabilityThreshold", type = "slider", name = L.EQUIPGUARD_DURABILITY, desc = L.EQUIPGUARD_DURABILITY_DESC,
		min = 20, max = 70, step = 5, format = function(v) return ("%d %%"):format(v) end,
		parent = "checkInstancePrep", new = true },
	{ type = "button", name = L.EQUIPGUARD_CHECK_NOW, text = L.EQUIPGUARD_CHECK_BTN, desc = L.EQUIPGUARD_CHECK_DESC,
		func = function()
			EquipGuard.CheckNow(true)
		end },
}
