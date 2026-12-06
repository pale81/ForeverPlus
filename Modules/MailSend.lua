-- MailSend: quick recipient bar (own characters by class/professions + recent recipients)
-- and optional category quick-attach buttons on Blizzard's Send Mail tab.
-- Never calls SendMail; attaching uses PickupContainerItem + ClickSendMailItemButton only.
local _, ns = ...
local L = ns.L

local MailSend = ns:NewModule("MailSend", {
	title = L.MAILSEND_TITLE,
	order = 4.75,
	defaults = {
		enabled = true,
		showCategories = true,
		showRecent = true,
		showProfessions = true,
		chatSummary = true,
		characters = {}, -- ["Name-Realm"] = { name, realm, faction, class, level, professions, updated }
		recent = {},     -- ["Realm:Faction"] = { "Name1", "Name2", ... }
	},
})

local P = {}
ns.MailSendPrivate = P

local MAX_RECENT = 6
local MAX_SEND_SLOTS = 12
local MAX_PREVIEW_ITEMS = 12

-- Forever splits expansion/tier child skill lines (1.60.1.71139); normalize to base profession IDs.
local PARENT_SKILL = {
	[2937] = 171, [2938] = 164, [2939] = 185, [2940] = 333,
	[2941] = 202, [2942] = 129, [2943] = 356, [2944] = 182,
	[2945] = 165, [2946] = 186, [2947] = 393, [2948] = 197,
	[2988] = 40,
}

local PRIMARY_SKILLS = {
	[164] = true, [165] = true, [171] = true, [182] = true, [186] = true,
	[197] = true, [202] = true, [333] = true, [393] = true, [755] = true, [773] = true,
}

local SKIP_BOE_SLOTS = {
	INVTYPE_BODY = true,
	INVTYPE_TABARD = true,
}

-- Verified IconFileDataIDs from Forever build 1.60.1.71139 (Item.csv).
local CATEGORIES = {
	{ key = "herbs",      labelKey = "MAILSEND_CAT_HERBS",      descKey = "MAILSEND_CAT_HERBS_DESC",      icon = 133939 },
	{ key = "ores",       labelKey = "MAILSEND_CAT_ORES",       descKey = "MAILSEND_CAT_ORES_DESC",       icon = 134566 },
	{ key = "cloth",      labelKey = "MAILSEND_CAT_CLOTH",      descKey = "MAILSEND_CAT_CLOTH_DESC",      icon = 132889 },
	{ key = "leather",    labelKey = "MAILSEND_CAT_LEATHER",    descKey = "MAILSEND_CAT_LEATHER_DESC",    icon = 134252 },
	{ key = "enchanting", labelKey = "MAILSEND_CAT_ENCHANTING", descKey = "MAILSEND_CAT_ENCHANTING_DESC", icon = 132858 },
	{ key = "greenBoe",   labelKey = "MAILSEND_CAT_GREEN_BOE",  descKey = "MAILSEND_CAT_GREEN_BOE_DESC",  icon = 132759 },
	{ key = "recipes",    labelKey = "MAILSEND_CAT_RECIPES",    descKey = "MAILSEND_CAT_RECIPES_DESC",    icon = 134942 },
}
MailSend.CATEGORIES = CATEGORIES

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function Now()
	return ns.Number(type(GetServerTime) == "function" and GetServerTime() or time(), 0)
end

local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function NormalizeName(name)
	name = PlainString(name)
	if not name then
		return nil
	end
	name = strtrim(name)
	return name ~= "" and name or nil
end

local function LowerName(name)
	name = NormalizeName(name)
	return name and ns.LowerCommand(name) or ""
end

local function ShortName(name, currentRealm)
	name = NormalizeName(name)
	if not name then
		return nil
	end
	local short, realm = name:match("^([^%-]+)%-(.+)$")
	if short and realm and currentRealm and LowerName(realm) == LowerName(currentRealm) then
		return short
	end
	return name
end

local function NormalizeSkillLine(skillLine)
	skillLine = ns.Number(skillLine)
	return skillLine and (PARENT_SKILL[skillLine] or skillLine) or nil
end

local function PlayerIdentity()
	local name = NormalizeName(UnitName("player"))
	local realm = NormalizeName(GetRealmName())
	if not (name and realm) then
		return nil
	end
	local _, classFile = UnitClass("player")
	local faction = type(UnitFactionGroup) == "function" and PlainString(UnitFactionGroup("player")) or nil
	return {
		key = name .. "-" .. realm,
		name = name,
		realm = realm,
		faction = faction,
		class = PlainString(classFile),
		level = ns.Number(UnitLevel("player"), 0),
	}
end

local function RealmFactionKey(realm, faction)
	realm = NormalizeName(realm)
	if not realm then
		return nil
	end
	return faction and (realm .. ":" .. faction) or realm
end

local function ProfessionName(skillLine)
	if C_TradeSkillUI and type(C_TradeSkillUI.GetProfessionInfoBySkillLineID) == "function" then
		local ok, info = pcall(C_TradeSkillUI.GetProfessionInfoBySkillLineID, skillLine)
		if ok and type(info) == "table" and not ns.Secret(info) then
			local name = PlainString(info.professionName)
			if name then
				return name
			end
		end
	end
	return (L.TOOLTIP_RECIPE_PROFESSIONS and L.TOOLTIP_RECIPE_PROFESSIONS[skillLine]) or tostring(skillLine)
end

local function ProfessionShort(skillLine)
	local map = L.MAILSEND_PROF_SHORT
	if type(map) == "table" and map[skillLine] then
		return map[skillLine]
	end
	return ProfessionName(skillLine)
end

local function ReadPlayerProfessions()
	if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then
		return nil
	end
	local profs = { GetProfessions() }
	local skills = {}
	for i = 1, 7 do
		local index = profs[i]
		if index then
			local _, _, rank, _, _, _, skillLine = GetProfessionInfo(index)
			skillLine = NormalizeSkillLine(skillLine)
			rank = ns.Number(rank, 0)
			if skillLine then
				skills[skillLine] = rank
			end
		end
	end
	return skills
end

local function CopyProfessions(src)
	local out = {}
	if type(src) ~= "table" then
		return out
	end
	for skill, rank in pairs(src) do
		local id = NormalizeSkillLine(skill)
		local r = ns.Number(rank, 0)
		if id and r >= 0 then
			out[id] = r
		end
	end
	return out
end

local function PrimaryProfessionList(professions)
	local list = {}
	for skillLine, rank in pairs(professions or {}) do
		if PRIMARY_SKILLS[skillLine] then
			list[#list + 1] = { id = skillLine, rank = ns.Number(rank, 0), short = ProfessionShort(skillLine), name = ProfessionName(skillLine) }
		end
	end
	table.sort(list, function(a, b)
		return a.short < b.short
	end)
	return list
end

local function AllProfessionList(professions)
	local list = {}
	for skillLine, rank in pairs(professions or {}) do
		list[#list + 1] = {
			id = skillLine,
			rank = ns.Number(rank, 0),
			primary = PRIMARY_SKILLS[skillLine] == true,
			short = ProfessionShort(skillLine),
			name = ProfessionName(skillLine),
		}
	end
	table.sort(list, function(a, b)
		if a.primary ~= b.primary then
			return a.primary
		end
		return a.name < b.name
	end)
	return list
end

---------------------------------------------------------------------------
-- Character & recent-recipient bookkeeping
---------------------------------------------------------------------------
function MailSend.RecordPlayer(allowEmptyProfessions)
	if InCombatLockdown and InCombatLockdown() then
		return false
	end
	local me = PlayerIdentity()
	if not me then
		return false
	end
	if type(MailSend.db.characters) ~= "table" then
		MailSend.db.characters = {}
	end
	local entry = MailSend.db.characters[me.key]
	if type(entry) ~= "table" then
		entry = {}
		MailSend.db.characters[me.key] = entry
	end
	entry.name = me.name
	entry.realm = me.realm
	entry.faction = me.faction or entry.faction
	entry.class = me.class or entry.class
	entry.level = me.level > 0 and me.level or entry.level
	local skills = ReadPlayerProfessions()
	if skills and (next(skills) ~= nil or allowEmptyProfessions) then
		entry.professions = skills
	elseif type(entry.professions) ~= "table" then
		entry.professions = {}
	end
	entry.updated = Now()
	return true
end

function MailSend.CollectRecipients(db, playerInfo, extraSources)
	db = db or MailSend.db or {}
	local me = playerInfo or PlayerIdentity()
	if not me or not me.realm then
		return {}, {}
	end
	local meLower = LowerName(me.name)
	local merged = {}

	local function MergeTable(tbl, isPrimary)
		if type(tbl) ~= "table" then
			return
		end
		for key, entry in pairs(tbl) do
			if type(entry) == "table" then
				local name = NormalizeName(entry.name) or (type(key) == "string" and NormalizeName(key:match("^([^%-]+)%-")))
				local realm = NormalizeName(entry.realm) or (type(key) == "string" and NormalizeName(key:match("^[^%-]+%-(.+)$")))
				if name and realm and LowerName(realm) == LowerName(me.realm) then
					local k = name .. "-" .. realm
					local cur = merged[k]
					if not cur then
						cur = {
							key = k,
							name = name,
							realm = realm,
							faction = PlainString(entry.faction),
							class = PlainString(entry.class),
							level = ns.Number(entry.level, 0),
							professions = CopyProfessions(entry.professions),
							updated = ns.Number(entry.updated, 0),
						}
						merged[k] = cur
					else
						if isPrimary or not cur.faction then
							cur.faction = PlainString(entry.faction) or cur.faction
						end
						if isPrimary or not cur.class then
							cur.class = PlainString(entry.class) or cur.class
						end
						if (isPrimary or cur.level == 0) and ns.Number(entry.level, 0) > 0 then
							cur.level = ns.Number(entry.level, 0)
						end
						if next(cur.professions) == nil and type(entry.professions) == "table" then
							cur.professions = CopyProfessions(entry.professions)
						end
					end
				end
			end
		end
	end

	MergeTable(db.characters, true)
	for _, src in ipairs(extraSources or {}) do
		MergeTable(src, false)
	end

	local alts, altLowerSet = {}, {}
	for _, entry in pairs(merged) do
		local lower = LowerName(entry.name)
		local sameFaction = not me.faction or not entry.faction or entry.faction == me.faction
		if lower ~= meLower and sameFaction then
			entry.primaryProfessions = PrimaryProfessionList(entry.professions)
			entry.allProfessions = AllProfessionList(entry.professions)
			alts[#alts + 1] = entry
			altLowerSet[lower] = true
		end
	end
	table.sort(alts, function(a, b)
		local la, lb = LowerName(a.name), LowerName(b.name)
		if la ~= lb then
			return la < lb
		end
		return a.name < b.name
	end)

	local recent = {}
	if db.showRecent ~= false and type(db.recent) == "table" then
		local rKey = RealmFactionKey(me.realm, me.faction)
		local list = rKey and db.recent[rKey]
		if type(list) == "table" then
			local seen = {}
			for _, rawName in ipairs(list) do
				local display = ShortName(rawName, me.realm)
				local lower = display and LowerName(display)
				if display and lower ~= meLower and not altLowerSet[lower] and not seen[lower] then
					seen[lower] = true
					recent[#recent + 1] = { name = display, isRecent = true }
					if #recent >= MAX_RECENT then
						break
					end
				end
			end
		end
	end

	return alts, recent
end

function MailSend.AddRecentRecipient(db, playerInfo, recipient)
	db = db or MailSend.db
	local me = playerInfo or PlayerIdentity()
	if not (db and me and me.realm) then
		return false
	end
	local display = ShortName(recipient, me.realm)
	if not display then
		return false
	end
	local lower = LowerName(display)
	if lower == LowerName(me.name) then
		return false
	end
	local rKey = RealmFactionKey(me.realm, me.faction)
	if not rKey then
		return false
	end
	if type(db.recent) ~= "table" then
		db.recent = {}
	end
	local list = db.recent[rKey]
	if type(list) ~= "table" then
		list = {}
		db.recent[rKey] = list
	end
	for i = #list, 1, -1 do
		if LowerName(list[i]) == lower then
			table.remove(list, i)
		end
	end
	table.insert(list, 1, display)
	while #list > MAX_RECENT do
		table.remove(list)
	end
	return true
end

function MailSend.RemoveRecentRecipient(recipient, db, playerInfo)
	db = db or MailSend.db
	local me = playerInfo or PlayerIdentity()
	local lower = LowerName(recipient)
	if not (db and type(db.recent) == "table" and me and me.realm and lower ~= "") then
		return false
	end
	local rKey = RealmFactionKey(me.realm, me.faction)
	local list = rKey and db.recent[rKey]
	if type(list) ~= "table" then
		return false
	end
	local removed = false
	for i = #list, 1, -1 do
		if LowerName(list[i]) == lower then
			table.remove(list, i)
			removed = true
		end
	end
	return removed
end

---------------------------------------------------------------------------
-- Item classification & tradeability
---------------------------------------------------------------------------
local function ItemClassConstants()
	local cls = Enum and Enum.ItemClass
	local qual = Enum and Enum.ItemQuality
	local bind = Enum and Enum.ItemBind
	return {
		weapon = ns.Number(cls and cls.Weapon, 2),
		armor = ns.Number(cls and cls.Armor, 4),
		tradegoods = ns.Number(cls and cls.Tradegoods, 7),
		recipe = ns.Number(cls and cls.Recipe, 9),
		quest = ns.Number(cls and cls.Questitem, 12),
		uncommon = ns.Number(qual and qual.Uncommon, 2),
		onAcquire = ns.Number(bind and bind.OnAcquire, 1),
		onEquip = ns.Number(bind and bind.OnEquip, 2),
		bindQuest = ns.Number(bind and bind.Quest, 4),
	}
end

local function SafeGetItemInfo(item)
	if not (C_Item and type(C_Item.GetItemInfo) == "function") then
		return nil
	end
	local name, link, quality, _, _, _, _, _, equipLoc, _, _, classID, subClassID, bindType = C_Item.GetItemInfo(item)
	return PlainString(name), PlainString(link), ns.Number(quality), PlainString(equipLoc),
		ns.Number(classID), ns.Number(subClassID), ns.Number(bindType)
end

local function IsQuestOrRefundable(bag, slot)
	if bag == nil or slot == nil then
		return false
	end
	if C_Container and type(C_Container.GetContainerItemQuestInfo) == "function" then
		local quest = C_Container.GetContainerItemQuestInfo(bag, slot)
		if ns.Secret(quest) then
			return true
		end
		if type(quest) == "table" then
			if ns.Secret(quest.isQuestItem) or ns.Secret(quest.questID) then
				return true
			end
			if quest.isQuestItem or quest.questID then
				return true
			end
		end
	end
	if C_Container and type(C_Container.GetContainerItemPurchaseInfo) == "function" then
		local purchase = C_Container.GetContainerItemPurchaseInfo(bag, slot, false)
		if ns.Secret(purchase) then
			return true
		end
		if type(purchase) == "table" then
			if ns.Secret(purchase.refundSeconds) then
				return true
			end
			if ns.Number(purchase.refundSeconds, 0) > 0 then
				return true
			end
		end
	end
	return false
end

-- Returns the category key for a tradeable bag slot, or nil if it is not mailable or matches no category.
function MailSend.ClassifyBagItem(bag, slot, info)
	if type(info) ~= "table" or ns.Secret(info) then
		return nil
	end
	local itemID = ns.Number(info.itemID)
	if not itemID or itemID <= 0 then
		return nil
	end
	if ns.Secret(info.isLocked) or info.isLocked then
		return nil
	end
	if ns.Secret(info.isBound) or info.isBound then
		return nil
	end
	if IsQuestOrRefundable(bag, slot) then
		return nil
	end

	local itemRef = PlainString(info.hyperlink) or itemID
	local c = ItemClassConstants()
	local instEquipLoc, instClassID, instSubClassID
	if C_Item and type(C_Item.GetItemInfoInstant) == "function" then
		local _, _, _, equip, _, cls, sub = C_Item.GetItemInfoInstant(itemRef)
		instEquipLoc, instClassID, instSubClassID = equip, cls, sub
	end
	local name, link, infoQuality, infoEquipLoc, infoClassID, infoSubClassID, bindType = SafeGetItemInfo(itemRef)
	local classID = ns.Number(instClassID) or infoClassID
	local subClassID = ns.Number(instSubClassID) or infoSubClassID
	local equipLoc = PlainString(instEquipLoc) or infoEquipLoc
	local quality = ns.Number(info.quality) or infoQuality

	if not classID or classID == c.quest then
		return nil
	end
	if bindType == c.onAcquire or bindType == c.bindQuest then
		return nil
	end

	local category
	if classID == c.tradegoods then
		if subClassID == 9 then
			category = "herbs"
		elseif subClassID == 7 then
			category = "ores"
		elseif subClassID == 5 then
			category = "cloth"
		elseif subClassID == 6 then
			category = "leather"
		elseif subClassID == 12 then
			category = "enchanting"
		end
	elseif classID == c.recipe then
		-- Subclass 0 holds class spell tomes/books in Forever; 1+ are profession recipes.
		if subClassID and subClassID >= 1 then
			category = "recipes"
		end
	elseif (classID == c.weapon or classID == c.armor)
		and quality == c.uncommon
		and bindType == c.onEquip
		and equipLoc and not SKIP_BOE_SLOTS[equipLoc] then
		category = "greenBoe"
	end

	if not category then
		return nil
	end
	return category, {
		bag = bag,
		slot = slot,
		itemID = itemID,
		stackCount = ns.Number(info.stackCount, 1),
		link = PlainString(info.hyperlink) or link,
		name = name or PlainString(info.itemName),
	}
end

function MailSend.ScanBagCategories()
	local byCategory = {}
	for _, cat in ipairs(CATEGORIES) do
		byCategory[cat.key] = {}
	end
	if not (C_Container and type(C_Container.GetContainerNumSlots) == "function"
		and type(C_Container.GetContainerItemInfo) == "function") then
		return byCategory
	end
	local firstBag = ns.Number(BACKPACK_CONTAINER, 0)
	local lastBag = ns.Number(NUM_TOTAL_EQUIPPED_BAG_SLOTS, ns.Number(NUM_BAG_SLOTS, 4))
	for bag = firstBag, lastBag do
		local slots = ns.Number(C_Container.GetContainerNumSlots(bag), 0)
		for slot = 1, slots do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info then
				local category, entry = MailSend.ClassifyBagItem(bag, slot, info)
				if category and entry then
					local list = byCategory[category]
					list[#list + 1] = entry
				end
			end
		end
	end
	return byCategory
end

---------------------------------------------------------------------------
-- Taint-safe SendMail attachment helpers (never calls SendMail)
---------------------------------------------------------------------------
local function SendSlotLimit()
	return ns.Number(ATTACHMENTS_MAX_SEND, MAX_SEND_SLOTS)
end

function MailSend.FreeAttachmentSlots()
	local free = {}
	local occupied = 0
	local limit = SendSlotLimit()
	if type(HasSendMailItem) ~= "function" then
		return free, occupied, limit
	end
	for slot = 1, limit do
		local has = HasSendMailItem(slot)
		if ns.Secret(has) or has then
			occupied = occupied + 1
		else
			free[#free + 1] = slot
		end
	end
	return free, occupied, limit
end

local function IsFrameShown(frame)
	return type(frame) == "table" and type(frame.IsShown) == "function" and frame:IsShown() == true
end

local function CanModifyAttachments()
	if InCombatLockdown and InCombatLockdown() then
		return false, "combat"
	end
	if not (IsFrameShown(MailFrame) and IsFrameShown(SendMailFrame)) then
		return false, "closed"
	end
	if IsFrameShown(SendMailFrameLockSendMail) then
		return false, "locked"
	end
	if (type(CursorHasItem) == "function" and CursorHasItem() == true)
		or (type(GetCursorInfo) == "function" and GetCursorInfo() ~= nil) then
		return false, "cursor"
	end
	return true
end

function MailSend.AttachCategory(categoryKey)
	local ok, reason = CanModifyAttachments()
	if not ok then
		return 0, reason, 0
	end
	if not (C_Container and type(C_Container.PickupContainerItem) == "function"
		and type(ClickSendMailItemButton) == "function") then
		return 0, "unavailable", 0
	end
	local free = MailSend.FreeAttachmentSlots()
	if #free == 0 then
		return 0, "full", 0
	end
	local byCategory = MailSend.ScanBagCategories()
	local items = byCategory[categoryKey] or {}
	if #items == 0 then
		return 0, "empty", 0
	end

	local attached, freeIndex, rejected = 0, 1, 0
	for _, item in ipairs(items) do
		if freeIndex > #free then
			break
		end
		if (InCombatLockdown and InCombatLockdown())
			or IsFrameShown(SendMailFrameLockSendMail)
			or not IsFrameShown(SendMailFrame) then
			break
		end
		local targetSlot = free[freeIndex]
		C_Container.PickupContainerItem(item.bag, item.slot)
		local hasCursor = type(CursorHasItem) ~= "function" or CursorHasItem() == true
		if hasCursor then
			ClickSendMailItemButton(targetSlot)
			local stillOnCursor = type(CursorHasItem) == "function" and CursorHasItem() == true
			if stillOnCursor and type(ClearCursor) == "function" then
				ClearCursor()
			end
			local placed = not stillOnCursor
			if placed and type(HasSendMailItem) == "function" then
				local has = HasSendMailItem(targetSlot)
				placed = not ns.Secret(has) and has == true
			end
			if placed then
				attached = attached + 1
				freeIndex = freeIndex + 1
			else
				rejected = rejected + 1
			end
		end
	end

	local remaining = math.max(0, #items - attached - rejected)
	return attached, attached > 0 and "ok" or "rejected", remaining
end

function MailSend.ClearAttachments()
	local ok, reason = CanModifyAttachments()
	if not ok then
		return 0, reason
	end
	if type(HasSendMailItem) ~= "function" or type(ClickSendMailItemButton) ~= "function" then
		return 0, "unavailable"
	end
	local cleared = 0
	for slot = SendSlotLimit(), 1, -1 do
		local has = HasSendMailItem(slot)
		if not ns.Secret(has) and has then
			ClickSendMailItemButton(slot, true)
			cleared = cleared + 1
		end
	end
	return cleared, cleared > 0 and "ok" or "empty"
end

function MailSend.SetRecipient(name)
	name = NormalizeName(name)
	if not name or not (SendMailNameEditBox and type(SendMailNameEditBox.SetText) == "function" and IsFrameShown(SendMailFrame)) then
		return false
	end
	SendMailNameEditBox:SetText(name)
	if type(SendMailNameEditBox.HighlightText) == "function" then
		SendMailNameEditBox:HighlightText(0, 0)
	end
	return true
end

---------------------------------------------------------------------------
-- Lifecycle & options
---------------------------------------------------------------------------
P.pendingRecipient = nil
P.recordQueued = false

local function QueuePlayerRecord(allowEmpty)
	if P.recordQueued then
		return
	end
	P.recordQueued = true
	ns.After("MailSend: record player", 0.3, function()
		P.recordQueued = false
		ns.RunOutOfCombat(function()
			MailSend.RecordPlayer(allowEmpty)
			if P.RefreshUI then
				P.RefreshUI()
			end
		end)
	end)
end

local function OnSendMailCalled(recipient)
	P.pendingRecipient = NormalizeName(recipient)
end

local function OnMailSendSuccess()
	if P.pendingRecipient then
		MailSend.AddRecentRecipient(MailSend.db, PlayerIdentity(), P.pendingRecipient)
		P.pendingRecipient = nil
	end
	if P.RefreshUI then
		ns.After("MailSend: post send refresh", 0.1, P.RefreshUI)
	end
end

local function OnMailSendFailedOrClosed()
	P.pendingRecipient = nil
	if P.RefreshUI then
		P.RefreshUI()
	end
end

function MailSend:OnLogin()
	ns.RunOutOfCombat(function()
		MailSend.RecordPlayer(false)
	end)
	self:RegisterEvent("SKILL_LINES_CHANGED", function()
		QueuePlayerRecord(true)
	end)
	self:RegisterEvent("PLAYER_LEVEL_UP", function()
		QueuePlayerRecord(false)
	end)
	self:RegisterEvent("MAIL_SEND_SUCCESS", OnMailSendSuccess)
	self:RegisterEvent("MAIL_FAILED", OnMailSendFailedOrClosed)
	self:RegisterEvent("MAIL_CLOSED", OnMailSendFailedOrClosed)
	self:RegisterEvent("MAIL_SHOW", function()
		if P.RefreshUI then
			P.RefreshUI()
		end
	end)
	self:RegisterEvent("MAIL_SEND_INFO_UPDATE", function()
		if P.RefreshUI then
			P.RefreshUI()
		end
	end)
	self:RegisterEvent("BAG_UPDATE_DELAYED", function()
		if IsFrameShown(SendMailFrame) and P.RefreshUI then
			P.RefreshUI()
		end
	end)
	self:RegisterEvent("MAIL_LOCK_SEND_ITEMS", function()
		if P.RefreshUI then
			P.RefreshUI()
		end
	end)
	self:RegisterEvent("MAIL_UNLOCK_SEND_ITEMS", function()
		if P.RefreshUI then
			P.RefreshUI()
		end
	end)
	self:RegisterEvent("MODIFIER_STATE_CHANGED", function(_, _, key)
		if (key == "LSHIFT" or key == "RSHIFT") and P.RefreshHoveredTooltip then
			P.RefreshHoveredTooltip()
		end
	end)
	if type(SendMail) == "function" then
		hooksecurefunc("SendMail", ns.Measured("MailSend: track recipient", OnSendMailCalled))
	end
	if P.InitUI then
		ns.OnAddOnLoaded("Blizzard_MailFrame", P.InitUI)
	end
end

function MailSend:OnOptionChanged()
	if P.RefreshUI then
		P.RefreshUI()
	end
end

MailSend.options = {
	{ key = "enabled", type = "toggle", name = L.MAILSEND_ENABLE, desc = L.MAILSEND_ENABLE_DESC, new = true },
	{ key = "showCategories", type = "toggle", name = L.MAILSEND_SHOW_CATEGORIES, desc = L.MAILSEND_SHOW_CATEGORIES_DESC, parent = "enabled", new = true },
	{ key = "showRecent", type = "toggle", name = L.MAILSEND_SHOW_RECENT, desc = L.MAILSEND_SHOW_RECENT_DESC, parent = "enabled", new = true },
	{ key = "showProfessions", type = "toggle", name = L.MAILSEND_SHOW_PROFESSIONS, desc = L.MAILSEND_SHOW_PROFESSIONS_DESC, parent = "enabled", new = true },
	{ key = "chatSummary", type = "toggle", name = L.MAILSEND_CHAT_SUMMARY, desc = L.MAILSEND_CHAT_SUMMARY_DESC, parent = "enabled", new = true },
}

P.CATEGORIES = CATEGORIES
P.IsFrameShown = IsFrameShown
P.MAX_PREVIEW_ITEMS = MAX_PREVIEW_ITEMS
P.LowerName = LowerName
P.PlainString = PlainString
P.PlayerIdentity = PlayerIdentity
P.SendSlotLimit = SendSlotLimit
