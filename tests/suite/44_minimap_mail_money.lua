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
	local H = 60 * 60
	local function mail(name, money, key) return { key = key or name, name = name, money = money } end
	local s = M.Normalize({ inbox = "x", auctions = { [1] = "broken", [2] = { name = "Old", price = 1, at = 0 } } })
	assert(s.inbox == 0 and s.unknown == 0 and s.partial == false and #s.sold == 0 and next(s.seenMail) == nil, "repairs a broken store")
	assert(s.auctions[1] == nil and s.auctions[2].ends == 48 * H, "an auction noted without its end ends after the longest time")
	s.auctions[2] = nil
	assert(M.Net(10000) == 9500 and M.Net(0) == 0 and M.Net(nil) == 0, "5% cut")
	M.Record(s, 11, "Linen Cloth", 2000, 1000, 1000 + 12 * H)
	M.Record(s, 12, "Linen Cloth", 3000, 1100, 1100 + 12 * H)
	M.Record(s, 13, "Copper Ore", 10000, 1200, 1200 + 12 * H)
	M.Sold(s, 13, "Copper Ore", 2000)
	M.Sold(s, nil, "Linen Cloth", 2001) -- no auctionID: the oldest of that name
	assert(s.auctions[11] == nil and s.auctions[12] and #s.sold == 2, "sold by ID and by name")
	local total, estimated, unknown, ended = M.Total(s, 2001)
	assert(total == 9500 + 1900 and estimated and unknown == 0 and ended == 0, "estimate from own prices")
	M.Sold(s, 99, "Unknown Thing", 2002)
	total, estimated, unknown = M.Total(s, 2002)
	assert(total == 11400 and unknown == 1, "an unknown sale counts without price")
	total, estimated, unknown, ended = M.Total(s, 1100 + 12 * H)
	assert(ended == 2850 and total == 11400, "an auction past its end counts as an upper bound only")
	M.Ended(s, 12)
	assert(next(s.auctions) == nil, "expired or cancelled auctions end")

	-- The mailbox: new mail for a sale replaces its estimate; a sale not yet delivered stays.
	M.Record(s, 14, "Iron Ore", 4000, 1300, 1300 + 12 * H)
	M.Sold(s, 14, nil, 2003)
	M.Scan(s, { mail("Copper Ore", 9600), mail("Linen Cloth", 1950) }, false, 2100)
	total, estimated, unknown = M.Total(s, 2100)
	assert(s.inbox == 11550 and #s.sold == 1 and s.sold[1].name == "Iron Ore", "delivered sales leave the estimate")
	assert(total == 11550 + 3800 and estimated and unknown == 0, "mailbox exact plus pending sale")
	-- A sale mail still lying there from the last look does not settle a newer sale of the same item.
	M.Record(s, 15, "Copper Ore", 10000, 2200, 2200 + 12 * H)
	M.Sold(s, 15, nil, 2300)
	M.Scan(s, { mail("Copper Ore", 9600), mail("Linen Cloth", 1950) }, false, 2400)
	assert(#s.sold == 2, "the old Copper Ore mail does not count for the new sale")
	M.Scan(s, { mail("Copper Ore", 9600), mail("Linen Cloth", 1950), mail("Copper Ore", 9500, "Copper Ore 2") }, false, 2500)
	assert(#s.sold == 1 and s.sold[1].name == "Iron Ore", "the new Copper Ore mail settles it")
	M.Scan(s, {}, true, 2003 + 2 * H)
	total, estimated = M.Total(s, 2003 + 2 * H)
	assert(total == 0 and estimated, "old sales are dropped; a partial mailbox stays an estimate")
	M.Scan(s, {}, false, 9000)
	total, estimated = M.Total(s, 9000)
	assert(total == 0 and not estimated, "empty mailbox")

	-- Offline: auctions past their end are an upper bound until the mailbox settles them.
	M.Record(s, 16, "Bronze Axe", 4000, 9000, 9000 + 24 * H)
	M.Record(s, 17, "Wool Cloth", 2000, 9000, 9000 + 24 * H)
	M.Record(s, 18, "Silk Cloth", 6000, 9000, 9000 + 48 * H)
	total, estimated, unknown, ended = M.Total(s, 9000 + 30 * H)
	assert(total == 0 and ended == 3800 + 1900, "both 24-hour auctions are past their end, the 48-hour one is not")
	M.Scan(s, { mail("Bronze Axe", 3800, "axe") }, false, 9000 + 30 * H)
	total, estimated, unknown, ended = M.Total(s, 9000 + 30 * H)
	assert(total == 3800 and not estimated and ended == 0, "at the mailbox: the sale is exact, the expired auction is settled")
	assert(s.auctions[18] and not s.auctions[16] and not s.auctions[17], "only the running auction stays")
	M.Scan(s, { mail("Silk Cloth", 5700, "silk") }, false, 9000 + 31 * H)
	assert(next(s.auctions) == nil and s.inbox == 5700, "a sale mail ends a running auction of that item")

	-- The auction house sends the gold about an hour after the sale. Taking gold in between neither loses nor
	-- doubles a sale whose mail is still on the way.
	local E = 20 * 24 * H
	M.Scan(s, {}, false, E - 1)
	M.Record(s, 19, "Iron Bar", 2000, E - 24 * H, E)
	M.Scan(s, {}, false, E + 20 * 60)
	total, estimated, unknown, ended = M.Total(s, E + 20 * 60)
	assert(s.auctions[19] and ended == 1900, "an auction ended less than an hour ago may still bring gold")
	M.Scan(s, {}, false, E + 61 * 60)
	assert(s.auctions[19] == nil, "an hour after its end without a sale mail it is settled")
	M.Record(s, 20, "Gold Bar", 10000, E, E + 24 * H)
	M.Sold(s, 20, nil, E + H)
	M.Scan(s, { mail("Other", 500) }, false, E + H + 10 * 60)
	assert(M.Total(s, E + H + 10 * 60) == 500 + 9500, "mail not yet there: mailbox plus the sale")
	M.Scan(s, {}, false, E + H + 11 * 60) -- gold taken
	assert(M.Total(s, E + H + 11 * 60) == 9500, "after taking the gold only the sale on its way is left")
	M.Scan(s, { mail("Gold Bar", 9500) }, false, E + 2 * H + 5 * 60)
	assert(M.Total(s, E + 2 * H + 5 * 60) == 9500 and #s.sold == 0, "the sale mail arrives: counted once")
	M.Scan(s, {}, false, E + 2 * H + 6 * 60)
	assert(M.Total(s, E + 2 * H + 6 * 60) == 0, "taken: nothing left")

	-- The "Auctions" tab: sold rows end their auction, a missing one has ended, times left set the end.
	M.Record(s, 21, "Silk Cloth", 5000, 9000, 9000 + 48 * H)
	M.Record(s, 22, "Wool Cloth", 1000, 9000, 9000 + 48 * H)
	M.Record(s, 24, "Runecloth", 3000, 9000, 9000 + 48 * H)
	M.Owned(s, {
		{ auctionID = 21, sold = false, name = "Silk Cloth", price = 7777, timeLeft = 600 },
		{ auctionID = 22, sold = true, name = "Wool Cloth", price = 1000 },
		{ auctionID = 23, sold = false, name = "Mageweave Cloth", price = 2000 },
	}, 9100)
	assert(s.auctions[21].price == 5000 and s.auctions[21].ends == 9700, "posted price stays, time left sets the end")
	assert(s.auctions[23].price == 2000 and s.auctions[23].ends == 9100 + 48 * H, "a new row without time left")
	assert(s.auctions[22] == nil and #s.sold == 1 and s.sold[1].net == 950, "sold in the owned list")
	assert(s.auctions[24].ends == 9100, "missing from the list: ended, sold or expired")
	M.Owned(s, { { auctionID = 22, sold = true, name = "Wool Cloth", price = 1000 } }, 9200)
	assert(#s.sold == 1, "a sold row counts once")
	s.auctions[30] = { name = "Old", price = 1, at = 0, ends = 0 }
	M.Prune(s, 31 * 24 * H)
	assert(s.auctions[30] == nil, "auctions ended longer than mail is kept are pruned")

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
	-- Offline sale or expiry: the auction is past its end, shown as an upper bound with a hint.
	store.inbox = 0
	M.Record(store, 51, "Silk Cloth", 4000, 1000, 2000)
	lines, money = {}, nil
	addTooltipMoney()
	assert(money == 3800 and lines[1] == ns.L.MINIMAP_MAIL_MONEY_ENDED and lines[2] == ns.L.MINIMAP_MAIL_MONEY_ENDED_HINT,
		"ended auctions as upper bound")
	store.auctions = {}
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
