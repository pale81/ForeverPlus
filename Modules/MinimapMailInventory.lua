-- Minimap: mailbox item inventory per character (for BankView "Owned" counts)
-- and login warning when any character has mail expiring in less than 3 days.
-- Complements MinimapMailMoney.lua; read-only (never calls GetInboxText).
local _, ns = ...
local L = ns.L
local MinimapCoords = ns:GetModule("Minimap")
local P = ns.MinimapPrivate

local DAY_SECONDS = 24 * 60 * 60
local THREE_DAYS = 3 * DAY_SECONDS

local MailInventory = {}
P.MailInventory = MailInventory
MailInventory.THREE_DAYS = THREE_DAYS

local function Now()
	return ns.Number(type(GetServerTime) == "function" and GetServerTime() or time(), 0)
end

local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function CharacterKey()
	local name = PlainString(UnitName("player"))
	local realm = PlainString(GetRealmName())
	if not (name and realm) then
		return nil
	end
	return name .. "-" .. realm, name, realm
end

local function EnsureInventoryEntry()
	local key, name, realm = CharacterKey()
	if not key then
		return nil
	end
	if type(ns.db.inventories) ~= "table" then
		ns.db.inventories = {}
	end
	local entry = ns.db.inventories[key]
	if type(entry) ~= "table" then
		entry = {}
		ns.db.inventories[key] = entry
	end
	local _, class = UnitClass("player")
	entry.name = name
	entry.realm = realm
	entry.class = PlainString(class) or entry.class
	entry.bags = entry.bags or {}
	entry.bank = entry.bank or {}
	return entry, key
end

local function FormatDuration(seconds)
	seconds = math.max(0, math.floor(ns.Number(seconds, 0) + 0.5))
	if seconds < 60 then
		local text = type(SecondsToTime) == "function" and SecondsToTime(math.max(1, seconds), false, false, 1)
		return (text and text ~= "") and text or ("%d s"):format(math.max(1, seconds))
	end
	local text = type(SecondsToTime) == "function" and SecondsToTime(seconds, true, false, 2, true)
	if text and text ~= "" then
		return text
	end
	return ("%d min"):format(math.ceil(seconds / 60))
end

local function FormatCount(count)
	if count == 1 then
		return L.MINIMAP_MAIL_EXPIRY_COUNT_ONE
	end
	return L.MINIMAP_MAIL_EXPIRY_COUNT_MANY:format(count)
end

---------------------------------------------------------------------------
-- Pure bookkeeping (unit tested in tests/suite/)
---------------------------------------------------------------------------
function MailInventory.BuildSnapshot(mails, partial, now)
	local counts, records = {}, {}
	for _, mail in ipairs(mails or {}) do
		if type(mail) == "table" then
			local daysLeft = ns.Number(mail.daysLeft)
			local cod = ns.Number(mail.cod, 0)
			local mailItems
			if cod <= 0 and type(mail.items) == "table" then
				for id, qty in pairs(mail.items) do
					id, qty = ns.Number(id), ns.Number(qty, 0)
					if id and qty > 0 then
						counts[id] = (counts[id] or 0) + qty
						mailItems = mailItems or {}
						mailItems[id] = (mailItems[id] or 0) + qty
					end
				end
			end
			if daysLeft and daysLeft > 0 then
				local record = {
					expiresAt = now + math.floor(daysLeft * DAY_SECONDS + 0.5),
					canDelete = mail.canDelete == true,
				}
				local money = ns.Number(mail.money, 0)
				if money > 0 then
					record.money = money
				end
				local itemCount = ns.Number(mail.itemCount, 0)
				if itemCount > 0 then
					record.itemCount = itemCount
				end
				if mailItems then
					record.items = mailItems
				end
				records[#records + 1] = record
			end
		end
	end
	return counts, records, partial == true
end

function MailInventory.CollectExpiring(inventories, now, threshold)
	threshold = threshold or THREE_DAYS
	local rows = {}
	for key, entry in pairs(inventories or {}) do
		if type(entry) == "table" and type(entry.mailMails) == "table" then
			local count, minRem = 0, nil
			for _, mail in ipairs(entry.mailMails) do
				local exp = type(mail) == "table" and ns.Number(mail.expiresAt)
				if exp then
					local rem = exp - now
					if rem > 0 and rem < threshold then
						count = count + 1
						if not minRem or rem < minRem then
							minRem = rem
						end
					end
				end
			end
			if count > 0 and minRem then
				local realm = entry.realm or (type(key) == "string" and key:match("^[^-]+%-(.+)$")) or nil
				rows[#rows + 1] = {
					key = key,
					name = entry.name or key,
					realm = realm,
					class = entry.class,
					count = count,
					minRemaining = minRem,
				}
			end
		end
	end
	table.sort(rows, function(a, b)
		if a.minRemaining ~= b.minRemaining then
			return a.minRemaining < b.minRemaining
		end
		return tostring(a.key) < tostring(b.key)
	end)
	return rows
end

---------------------------------------------------------------------------
-- Game side
---------------------------------------------------------------------------
local mailboxOpen = false
local hooksInstalled = false
local owner = {}

local function ParseItemID(link)
	link = PlainString(link)
	return link and tonumber(link:match("item:(%d+)")) or nil
end

local function ScanAttachment(index, att)
	if type(HasInboxItem) == "function" then
		local ok, has = pcall(HasInboxItem, index, att)
		if ok and not ns.Secret(has) and not has then
			return nil, 0
		end
	end
	if type(GetInboxItem) ~= "function" then
		return nil, 0
	end
	local _, itemID, _, count, _, _, isCurrency = GetInboxItem(index, att)
	if ns.Secret(isCurrency) or isCurrency == true then
		return nil, 0
	end
	itemID = ns.Number(itemID)
	if not itemID and type(GetInboxItemLink) == "function" then
		itemID = ParseItemID(GetInboxItemLink(index, att))
	end
	count = ns.Number(count, 0)
	if itemID and count > 0 then
		return itemID, count
	end
	return nil, 0
end

local function OnInboxUpdate()
	if not mailboxOpen then
		return
	end
	if type(GetInboxNumItems) ~= "function" or type(GetInboxHeaderInfo) ~= "function" then
		return
	end
	local entry = EnsureInventoryEntry()
	if not entry then
		return
	end
	local shown, total = GetInboxNumItems()
	shown, total = ns.Number(shown, 0), ns.Number(total, 0)
	local maxAtt = ns.Number(ATTACHMENTS_MAX_RECEIVE, 16)
	local mails = {}
	for index = 1, shown do
		local _, _, _, _, money, cod, daysLeft, itemCount, _, _, _, _, _, firstQty, firstLink = GetInboxHeaderInfo(index)
		local canDelete = type(InboxItemCanDelete) == "function" and InboxItemCanDelete(index)
		canDelete = not ns.Secret(canDelete) and canDelete == true
		local items = {}
		local numAtt = ns.Number(itemCount, 0)
		if numAtt > 0 then
			for att = 1, maxAtt do
				local id, count = ScanAttachment(index, att)
				if id and count > 0 then
					items[id] = (items[id] or 0) + count
				end
			end
			if not next(items) and numAtt == 1 then
				local id = ParseItemID(firstLink)
				local qty = ns.Number(firstQty, 0)
				if id and qty > 0 then
					items[id] = qty
				end
			end
		end
		mails[#mails + 1] = {
			daysLeft = ns.Number(daysLeft),
			canDelete = canDelete,
			money = ns.Number(money, 0),
			cod = ns.Number(cod, 0),
			itemCount = numAtt,
			items = next(items) and items or nil,
		}
	end
	local now = Now()
	local counts, records, partial = MailInventory.BuildSnapshot(mails, total > shown, now)
	entry.mail = counts
	entry.mailMails = records
	entry.mailUpdated = now
	entry.mailPartial = partial
end
MailInventory.OnInboxUpdate = OnInboxUpdate

local function ColoredName(row, currentRealm)
	local label = row.name
	if row.realm and row.realm ~= "" and currentRealm and row.realm ~= currentRealm then
		label = label .. "-" .. row.realm
	end
	local color = row.class and C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(row.class)
	if color and color.WrapTextInColorCode then
		return color:WrapTextInColorCode(label)
	end
	return label
end

function MailInventory.WarnExpiring()
	if not MinimapCoords.db.mailExpiryWarning then
		return false
	end
	local rows = MailInventory.CollectExpiring(ns.db and ns.db.inventories, Now(), THREE_DAYS)
	if #rows == 0 then
		return false
	end
	local currentRealm = PlainString(GetRealmName())
	if #rows == 1 then
		local r = rows[1]
		ns.Print(L.MINIMAP_MAIL_EXPIRY_ONE, ColoredName(r, currentRealm), FormatCount(r.count), FormatDuration(r.minRemaining))
	else
		ns.Print(L.MINIMAP_MAIL_EXPIRY_HEADER)
		for _, r in ipairs(rows) do
			ns.Print(L.MINIMAP_MAIL_EXPIRY_ROW, ColoredName(r, currentRealm), FormatCount(r.count), FormatDuration(r.minRemaining))
		end
	end
	return true, rows
end

local function AddTooltipExpiry()
	if not MinimapCoords.db.mailExpiryWarning or not (GameTooltip and GameTooltip:IsShown()) then
		return
	end
	local key = CharacterKey()
	local entry = key and ns.db and ns.db.inventories and ns.db.inventories[key]
	if not entry then
		return
	end
	local rows = MailInventory.CollectExpiring({ [key] = entry }, Now(), THREE_DAYS)
	if #rows == 0 then
		return
	end
	local r = rows[1]
	GameTooltip:AddDoubleLine(
		L.MINIMAP_MAIL_EXPIRY_TOOLTIP,
		L.MINIMAP_MAIL_EXPIRY_TOOLTIP_VAL:format(FormatCount(r.count), FormatDuration(r.minRemaining)),
		1, 0.5, 0.2, 1, 0.82, 0.3
	)
	GameTooltip:Show()
end

local function InstallHooks()
	if hooksInstalled then
		return
	end
	hooksInstalled = true
	ns.OnAddOnLoaded("Blizzard_Minimap", function()
		if type(MinimapMailFrameUpdate) == "function" then
			hooksecurefunc("MinimapMailFrameUpdate", ns.Measured("Minimap: mail expiry tooltip", AddTooltipExpiry))
		end
	end)
end

function P.ApplyMailInventory()
	local bankView = ns:GetModule("BankView")
	local wantScan = MinimapCoords.db.mailExpiryWarning or (bankView and bankView.db and bankView.db.ownedMail ~= false)
	if wantScan then
		InstallHooks()
	else
		mailboxOpen = false
	end
	local function Toggle(event, fn)
		if wantScan then
			ns:RegisterEvent(event, owner, fn)
		else
			ns:UnregisterEvent(event, owner)
		end
	end
	Toggle("MAIL_SHOW", function()
		mailboxOpen = true
	end)
	Toggle("MAIL_INBOX_UPDATE", OnInboxUpdate)
	Toggle("MAIL_CLOSED", function()
		mailboxOpen = false
	end)
end

function P.ScheduleMailExpiryWarning()
	ns.After("Minimap: mail expiry warning", 2, MailInventory.WarnExpiring)
end
