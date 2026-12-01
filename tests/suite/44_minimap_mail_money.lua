-- Minimap: auction proceeds in the tooltip of the minimap envelope (Modules/MinimapMailMoney.lua).
(function()
	local function upvalue(fn, name)
		for i = 1, 200 do
			local n, v = debug.getupvalue(fn, i)
			if not n then return end
			if n == name then return v end
		end
	end
	local function setUpvalue(fn, name, value)
		for i = 1, 200 do
			local n = debug.getupvalue(fn, i)
			assert(n, name)
			if n == name then debug.setupvalue(fn, i, value) return end
		end
	end
	local minimap = ns:GetModule("Minimap")
	local M = ns.MinimapPrivate.MailMoney
	assert(minimap.defaults.mailMoney == true, "on by default")
	assert(type(minimap.cdb.mailMoney) == "table", "per character store")

	-- Bookkeeping: exact mailbox, estimated sales since, sales without a price.
	local s = M.Normalize({ inbox = "x", auctions = 5 })
	assert(s.inbox == 0 and s.unknown == 0 and s.partial == false and next(s.auctions) == nil and #s.sold == 0, "repairs a broken store")
	assert(M.Net(10000) == 9500 and M.Net(0) == 0 and M.Net(nil) == 0, "5% cut")
	M.Record(s, 11, "Linen Cloth", 2000, 1000)
	M.Record(s, 12, "Linen Cloth", 3000, 1100)
	M.Record(s, 13, "Copper Ore", 10000, 1200)
	M.Sold(s, 13, "Copper Ore", 2000)
	M.Sold(s, nil, "Linen Cloth", 2001) -- no auctionID: the oldest of that name
	assert(s.auctions[11] == nil and s.auctions[12] and #s.sold == 2, "sold by ID and by name")
	local total, estimated, unknown = M.Total(s)
	assert(total == 9500 + 1900 and estimated and unknown == 0, "estimate from own prices")
	M.Sold(s, 99, "Unknown Thing", 2002)
	total, estimated, unknown = M.Total(s)
	assert(total == 11400 and unknown == 1, "an unknown sale counts without price")
	M.Ended(s, 12)
	assert(next(s.auctions) == nil, "expired or cancelled auctions end")

	-- The mailbox: mail for a sale replaces its estimate; a sale not yet delivered stays.
	M.Record(s, 14, "Iron Ore", 4000, 1300)
	M.Sold(s, 14, nil, 2003)
	M.Scan(s, { { name = "Copper Ore", money = 9600 }, { name = "Linen Cloth", money = 1950 } }, false, 2100)
	total, estimated, unknown = M.Total(s)
	assert(s.inbox == 11550 and #s.sold == 1 and s.sold[1].name == "Iron Ore", "delivered sales leave the estimate")
	assert(total == 11550 + 3800 and estimated and unknown == 0, "mailbox exact plus pending sale")
	M.Scan(s, {}, true, 2003 + 2 * 60 * 60)
	total, estimated = M.Total(s)
	assert(total == 0 and estimated, "old sales are dropped; a partial mailbox stays an estimate")
	M.Scan(s, {}, false, 9000)
	total, estimated = M.Total(s)
	assert(total == 0 and not estimated, "empty mailbox")

	-- The "Auctions" tab: sold rows end their auction, the rest replaces the list; posted prices stay.
	M.Record(s, 21, "Silk Cloth", 5000, 9000)
	M.Record(s, 22, "Wool Cloth", 1000, 9000)
	M.Owned(s, {
		{ auctionID = 21, sold = false, name = "Silk Cloth", price = 7777 },
		{ auctionID = 22, sold = true, name = "Wool Cloth", price = 1000 },
		{ auctionID = 23, sold = false, name = "Mageweave Cloth", price = 2000 },
	}, 9100)
	assert(s.auctions[21].price == 5000 and s.auctions[23].price == 2000 and s.auctions[22] == nil, "owned list")
	assert(#s.sold == 1 and s.sold[1].net == 950, "sold in the owned list")
	M.Owned(s, { { auctionID = 22, sold = true, name = "Wool Cloth", price = 1000 } }, 9200)
	assert(#s.sold == 1, "a sold row counts once")
	s.auctions[30] = { name = "Old", price = 1, at = 0 }
	s.auctions[31] = "broken"
	M.Prune(s, 4 * 24 * 60 * 60)
	assert(s.auctions[30] == nil and s.auctions[31] == nil, "old and broken auctions are pruned")

	-- Game side: posting, the server's auctionID, the sale notice and the tooltip.
	local apply = ns.MinimapPrivate.ApplyMailMoney
	local installHooks = upvalue(apply, "InstallHooks")
	local onPostItem, onPostCommodity = upvalue(installHooks, "OnPostItem"), upvalue(installHooks, "OnPostCommodity")
	local addTooltipMoney = upvalue(installHooks, "AddTooltipMoney")
	local onCreated, onNotification = upvalue(apply, "OnAuctionCreated"), upvalue(apply, "OnNotification")
	local onSystem, onInbox = upvalue(apply, "OnSystemMessage"), upvalue(apply, "OnInboxUpdate")
	assert(onPostItem and onPostCommodity and addTooltipMoney and onCreated and onNotification and onSystem and onInbox, "handlers found")

	local saved = {
		store = minimap.cdb.mailMoney, exists = C_Item.DoesItemExist, name = C_Item.GetItemName, enum = Enum,
		serverTime = GetServerTime, double = GameTooltip.AddDoubleLine, disabled = GameTooltip_AddDisabledLine,
		shown = GameTooltip.IsShown, show = GameTooltip.Show, num = GetInboxNumItems, header = GetInboxHeaderInfo,
		invoice = GetInboxInvoiceInfo, coins = GetMoneyString, soldChat = ERR_AUCTION_SOLD_S, soldMail = AUCTION_SOLD_MAIL_SUBJECT,
	}
	minimap.cdb.mailMoney = { inbox = 0, auctions = {}, sold = {} }
	Enum = { AuctionHouseNotification = { AuctionRemoved = 1, AuctionSold = 4, AuctionExpired = 5 } }
	ERR_AUCTION_SOLD_S = "A buyer has been found for your auction of %s."
	AUCTION_SOLD_MAIL_SUBJECT = "Auction successful: %s"
	GetServerTime = function() return 5000 end
	C_Item.DoesItemExist = function() return true end
	C_Item.GetItemName = function() return "Linen Cloth" end
	onPostCommodity("bag slot", 1, 20, 100)
	onCreated(nil, "AUCTION_HOUSE_AUCTION_CREATED", 41)
	C_Item.GetItemName = function() return "Bronze Axe" end
	onPostItem("bag slot", 1, 1, 500, 3000)
	onCreated(nil, "AUCTION_HOUSE_AUCTION_CREATED", 42)
	local store = minimap.cdb.mailMoney
	assert(store.auctions[41].price == 2000 and store.auctions[42].price == 3000 and store.auctions[42].name == "Bronze Axe",
		"posts are noted with their auctionID")
	onNotification(nil, "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", 4, "Bronze Axe", 42)
	onSystem(nil, "CHAT_MSG_SYSTEM", "A buyer has been found for your auction of Bronze Axe.")
	assert(#store.sold == 1 and store.sold[1].net == 2850 and store.unknown == 0, "notification and chat line count once")
	onSystem(nil, "CHAT_MSG_SYSTEM", "A buyer has been found for your auction of Linen Cloth.")
	assert(#store.sold == 2 and store.auctions[41] == nil, "a chat line alone finds the auction by name")

	local lines, money = {}, nil
	GameTooltip.IsShown = function() return true end
	GameTooltip.Show = function() end
	GetMoneyString = function(amount) return "coins:" .. amount end
	GameTooltip.AddDoubleLine = function(_, left, right)
		money = tonumber(right:match("^coins:(%d+)$")) lines[#lines + 1] = left
	end
	GameTooltip_AddDisabledLine = function(_, text) lines[#lines + 1] = text end
	addTooltipMoney()
	assert(money == 2850 + 1900 and lines[1] == ns.L.MINIMAP_MAIL_MONEY_ESTIMATE and #lines == 1, "estimated total with coins")

	-- At the mailbox: an unopened sale mail is found by its subject; afterwards the total is exact.
	local mailboxShow = upvalue(apply, "mailboxOpen")
	assert(mailboxShow == false, "mailbox starts closed")
	GetInboxNumItems = function() return 2, 2 end
	GetInboxHeaderInfo = function(index)
		if index == 1 then return nil, nil, "Auction House", "Auction successful: Bronze Axe", 2900 end
		return nil, nil, "Friend", "Hello", 500
	end
	GetInboxInvoiceInfo = function() return nil end
	onInbox()
	assert(store.inbox == 0, "no scan while the mailbox is closed")
	setUpvalue(onInbox, "mailboxOpen", true)
	onInbox()
	assert(store.inbox == 2900 and #store.sold == 1 and store.sold[1].name == "Linen Cloth", "mailbox replaces the estimate")
	lines, money = {}, nil
	store.sold = {}
	addTooltipMoney()
	assert(money == 2900 and lines[1] == ns.L.MINIMAP_MAIL_MONEY, "exact total")
	minimap.db.mailMoney = false
	lines, money = {}, nil
	addTooltipMoney()
	assert(money == nil and #lines == 0, "switched off: no line")
	minimap.db.mailMoney = true

	minimap.cdb.mailMoney = saved.store
	C_Item.DoesItemExist, C_Item.GetItemName, Enum = saved.exists, saved.name, saved.enum
	GetServerTime, GameTooltip.AddDoubleLine, GameTooltip_AddDisabledLine = saved.serverTime, saved.double, saved.disabled
	GetMoneyString = saved.coins
	GameTooltip.IsShown, GameTooltip.Show = saved.shown, saved.show
	GetInboxNumItems, GetInboxHeaderInfo, GetInboxInvoiceInfo = saved.num, saved.header, saved.invoice
	ERR_AUCTION_SOLD_S, AUCTION_SOLD_MAIL_SUBJECT = saved.soldChat, saved.soldMail
	setUpvalue(onInbox, "mailboxOpen", false)
	print("MinimapMailMoney OK")
end)()
