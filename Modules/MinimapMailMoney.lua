-- Minimap: the gold from auction sales waiting in the mail, with coins below the senders in the tooltip of the
-- minimap envelope. Exact from the last look into the mailbox (auction sale mail with gold); sales since then are
-- estimated from the price of one's own auctions (noted when posting or in the "Auctions" tab) minus the auction
-- house cut. Read-only: hooksecurefunc on MinimapMailFrameUpdate and C_AuctionHouse.PostItem/PostCommodity.
local _, ns = ...
local L = ns.L
local MinimapCoords = ns:GetModule("Minimap")
local P = ns.MinimapPrivate

local CUT = 0.05 -- auction house cut, as in Auction.lua
local SOLD_TIMEOUT = 2 * 60 * 60 -- a sale the mailbox has not shown by then is taken as delivered under another name
local AUCTION_TIMEOUT = 3 * 24 * 60 * 60 -- longer than the longest auction
-- Seconds between posting (or confirming the post) and the server's AUCTION_HOUSE_AUCTION_CREATED.
local POST_TIMEOUT = 30
local SAME_SALE_GAP = 2 -- seconds: the notification and the chat line of one sale count once

---------------------------------------------------------------------------
-- Bookkeeping without the game (tested in tests/suite/44_minimap_mail_money.lua)
-- s = { inbox, partial, unknown, auctions = { [auctionID] = { name, price, at } }, sold = { { name, net, at } } }
---------------------------------------------------------------------------
local MailMoney = {}
P.MailMoney = MailMoney

function MailMoney.Normalize(s)
	s.inbox = math.max(0, ns.Number(s.inbox, 0))
	s.unknown = math.max(0, ns.Number(s.unknown, 0))
	s.partial = s.partial == true
	if type(s.auctions) ~= "table" then
		s.auctions = {}
	end
	if type(s.sold) ~= "table" then
		s.sold = {}
	end
	return s
end

function MailMoney.Net(price)
	price = ns.Number(price, 0)
	return price > 0 and math.floor(price * (1 - CUT)) or 0
end

function MailMoney.Record(s, auctionID, name, price, now)
	if type(auctionID) == "number" then
		s.auctions[auctionID] = { name = name, price = ns.Number(price, 0), at = now }
	end
end

local function OldestByName(auctions, name)
	local bestID, bestAt
	for id, auction in pairs(auctions) do
		if auction.name == name and (not bestAt or auction.at < bestAt) then
			bestID, bestAt = id, auction.at
		end
	end
	return bestID
end

local function Lookup(s, auctionID, name)
	if auctionID ~= nil and s.auctions[auctionID] then
		return auctionID
	end
	return type(name) == "string" and OldestByName(s.auctions, name) or nil
end

-- A sale of an unknown auction counts without price ("unknown") until the next look into the mailbox.
function MailMoney.Sold(s, auctionID, name, now)
	local id = Lookup(s, auctionID, name)
	local auction = id and s.auctions[id]
	if not auction then
		s.unknown = s.unknown + 1
		return
	end
	s.auctions[id] = nil
	s.sold[#s.sold + 1] = { name = auction.name, net = MailMoney.Net(auction.price), at = now }
end

-- Expired or cancelled: the item comes back by mail, no gold.
function MailMoney.Ended(s, auctionID, name)
	local id = Lookup(s, auctionID, name)
	if id then
		s.auctions[id] = nil
	end
end

-- rows: the complete list of one's own auctions, { auctionID, sold, name, price }. Sold rows end their auction,
-- the others replace the list (a price noted when posting stays, it is exact).
function MailMoney.Owned(s, rows, now)
	for _, row in ipairs(rows) do
		if row.sold and s.auctions[row.auctionID] then
			MailMoney.Sold(s, row.auctionID, nil, now)
		end
	end
	local active = {}
	for _, row in ipairs(rows) do
		if not row.sold then
			active[row.auctionID] = s.auctions[row.auctionID] or { name = row.name, price = ns.Number(row.price, 0), at = now }
		end
	end
	s.auctions = active
end

-- mails: the auction sale mail with gold in the mailbox, { name, money }; partial: the mailbox shows not all mail.
-- A sale is taken as arrived when a mail for the same item is there, or when it is older than SOLD_TIMEOUT.
function MailMoney.Scan(s, mails, partial, now)
	local inbox, waiting = 0, {}
	for _, mail in ipairs(mails) do
		inbox = inbox + mail.money
		waiting[mail.name] = (waiting[mail.name] or 0) + 1
	end
	local keep = {}
	for _, sale in ipairs(s.sold) do
		local count = waiting[sale.name]
		if count and count > 0 then
			waiting[sale.name] = count - 1
		elseif now - sale.at < SOLD_TIMEOUT then
			keep[#keep + 1] = sale
		end
	end
	s.inbox, s.partial, s.unknown, s.sold = inbox, partial == true, 0, keep
end

function MailMoney.Prune(s, now)
	for id, auction in pairs(s.auctions) do
		if type(auction) ~= "table" or type(auction.at) ~= "number" or now - auction.at > AUCTION_TIMEOUT then
			s.auctions[id] = nil
		end
	end
end

-- total in copper, whether it is an estimate, and the number of sales without a known price.
function MailMoney.Total(s)
	local total = s.inbox
	for _, sale in ipairs(s.sold) do
		total = total + ns.Number(sale.net, 0)
	end
	return total, s.partial or #s.sold > 0 or s.unknown > 0, s.unknown
end

---------------------------------------------------------------------------
-- Game side
---------------------------------------------------------------------------
local owner = {}
local mailboxOpen = false
-- The last post { name, price, at }: Blizzard's confirmation repeats it, and several items of one post each become
-- an auction of their own at that price.
local lastPost
local lastSaleName, lastSaleAt
local hooksInstalled = false
local soldPattern, soldFormat, mailPattern, mailFormat

local function Store()
	return MailMoney.Normalize(MinimapCoords.cdb.mailMoney)
end

local function Now()
	return ns.Number(GetServerTime(), 0)
end

local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value or nil
end

local function Capture(text, format, cachedFormat, cachedPattern)
	if type(format) ~= "string" or format == "" or not text then
		return nil, cachedFormat, cachedPattern
	end
	if cachedFormat ~= format then
		cachedFormat, cachedPattern = format, ns.FormatToPattern(format, true).pattern
	end
	return text:match(cachedPattern), cachedFormat, cachedPattern
end

local function NameFromLink(link)
	link = PlainString(link)
	return link and link:match("|h%[(.-)%]|h") or nil
end

-- The notification and the chat line can both report one sale.
local function OnSale(auctionID, name)
	local now = GetTime()
	if name and name == lastSaleName and lastSaleAt and now - lastSaleAt < SAME_SALE_GAP then
		return
	end
	lastSaleName, lastSaleAt = name, now
	MailMoney.Sold(Store(), auctionID, name, Now())
end

local function OnNotification(_, _, notification, text, auctionID)
	local kinds = Enum and Enum.AuctionHouseNotification
	notification = ns.Number(notification)
	if not kinds or notification == nil then
		return
	end
	auctionID = ns.Number(auctionID)
	if notification == kinds.AuctionSold then
		OnSale(auctionID, PlainString(text))
	elseif notification == kinds.AuctionExpired then
		MailMoney.Ended(Store(), auctionID, PlainString(text))
	elseif notification == kinds.AuctionRemoved and auctionID then
		MailMoney.Ended(Store(), auctionID)
	end
end

local function OnSystemMessage(_, _, message)
	local name
	name, soldFormat, soldPattern = Capture(PlainString(message), ERR_AUCTION_SOLD_S, soldFormat, soldPattern)
	if name then
		OnSale(nil, name)
	end
end

local function OnAuctionCreated(_, _, auctionID)
	auctionID = ns.Number(auctionID)
	if lastPost and auctionID and GetTime() - lastPost.at <= POST_TIMEOUT then
		MailMoney.Record(Store(), auctionID, lastPost.name, lastPost.price, Now())
	end
end

local function OnOwnedAuctions()
	local list = C_AuctionHouse.GetOwnedAuctions and C_AuctionHouse.GetOwnedAuctions()
	if type(list) ~= "table" then
		return
	end
	local sold = Enum and Enum.AuctionStatus and Enum.AuctionStatus.Sold
	local rows = {}
	for _, info in ipairs(list) do
		local auctionID = type(info) == "table" and ns.Number(info.auctionID)
		if auctionID then
			-- Assumption: the owned list gives the price per unit, as Blizzard shows it in the "Auctions" tab.
			local unit = ns.Number(info.buyoutAmount) or ns.Number(info.bidAmount, 0)
			rows[#rows + 1] = {
				auctionID = auctionID,
				sold = sold ~= nil and ns.Number(info.status) == sold,
				name = NameFromLink(info.itemLink),
				price = unit * math.max(1, ns.Number(info.quantity, 1)),
			}
		end
	end
	MailMoney.Owned(Store(), rows, Now())
end

local function SaleMailName(index, subject)
	local invoiceType, itemName = GetInboxInvoiceInfo(index)
	invoiceType = PlainString(invoiceType)
	if invoiceType then
		return invoiceType == "seller" and PlainString(itemName) or nil
	end
	-- Before the mail is opened the invoice can be missing: the subject names the sold item.
	local name
	name, mailFormat, mailPattern = Capture(PlainString(subject), AUCTION_SOLD_MAIL_SUBJECT, mailFormat, mailPattern)
	return name
end

local function OnInboxUpdate()
	if not mailboxOpen then
		return
	end
	local shown, total = GetInboxNumItems()
	shown, total = ns.Number(shown, 0), ns.Number(total, 0)
	local mails = {}
	for index = 1, shown do
		local _, _, _, subject, money = GetInboxHeaderInfo(index)
		money = ns.Number(money, 0)
		local name = money > 0 and SaleMailName(index, subject)
		if name then
			mails[#mails + 1] = { name = name, money = money }
		end
	end
	MailMoney.Scan(Store(), mails, total > shown, Now())
end

local function NotePost(item, price)
	if not MinimapCoords.db.mailMoney then
		return
	end
	local name
	if item and C_Item.DoesItemExist(item) then
		name = PlainString(C_Item.GetItemName(item))
	end
	lastPost = { name = name, price = price, at = GetTime() }
end

-- Assumption: bid and buyout are the price of each auction the post makes.
local function OnPostItem(item, _, _, bid, buyout)
	NotePost(item, ns.Number(buyout) or ns.Number(bid, 0))
end

-- A commodity post is one auction of the whole quantity.
local function OnPostCommodity(item, _, quantity, unitPrice)
	NotePost(item, ns.Number(unitPrice, 0) * math.max(1, ns.Number(quantity, 1)))
end

local function AddTooltipMoney()
	if not MinimapCoords.db.mailMoney or not GameTooltip:IsShown() then
		return
	end
	local total, estimated, unknown = MailMoney.Total(Store())
	if total <= 0 and unknown == 0 then
		return
	end
	if total > 0 then
		-- Coins as text like the unit price in Tooltip.lua: SetTooltipMoney would write fields and a named money
		-- frame into GameTooltip from addon code.
		local label = estimated and L.MINIMAP_MAIL_MONEY_ESTIMATE or L.MINIMAP_MAIL_MONEY
		GameTooltip:AddDoubleLine(label, GetMoneyString(total, true), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g,
			NORMAL_FONT_COLOR.b, 1, 1, 1)
	end
	if unknown > 0 then
		GameTooltip_AddDisabledLine(GameTooltip, L.MINIMAP_MAIL_MONEY_UNKNOWN:format(unknown))
	end
	GameTooltip:Show()
end

local function InstallHooks()
	if hooksInstalled then
		return
	end
	hooksInstalled = true
	ns.OnAddOnLoaded("Blizzard_Minimap", function()
		if type(MinimapMailFrameUpdate) == "function" then
			hooksecurefunc("MinimapMailFrameUpdate", ns.Measured("Minimap: mail money tooltip", AddTooltipMoney))
		end
	end)
	if C_AuctionHouse.PostItem then
		hooksecurefunc(C_AuctionHouse, "PostItem", ns.Measured("Minimap: mail money post", OnPostItem))
	end
	if C_AuctionHouse.PostCommodity then
		hooksecurefunc(C_AuctionHouse, "PostCommodity", ns.Measured("Minimap: mail money post", OnPostCommodity))
	end
end

local function Toggle(event, enabled, fn)
	if enabled then
		ns:RegisterEvent(event, owner, fn)
	else
		ns:UnregisterEvent(event, owner)
	end
end

function P.ApplyMailMoney()
	local enabled = MinimapCoords.db.mailMoney
	if enabled then
		MailMoney.Prune(Store(), Now())
		InstallHooks()
	else
		lastPost = nil
		mailboxOpen = false
	end
	Toggle("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", enabled, OnNotification)
	Toggle("CHAT_MSG_SYSTEM", enabled, OnSystemMessage)
	Toggle("AUCTION_HOUSE_AUCTION_CREATED", enabled, OnAuctionCreated)
	Toggle("OWNED_AUCTIONS_UPDATED", enabled, OnOwnedAuctions)
	Toggle("MAIL_SHOW", enabled, function()
		mailboxOpen = true
	end)
	Toggle("MAIL_INBOX_UPDATE", enabled, OnInboxUpdate)
	Toggle("MAIL_CLOSED", enabled, function()
		mailboxOpen = false
	end)
end
