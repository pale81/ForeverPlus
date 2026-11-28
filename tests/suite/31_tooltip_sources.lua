-- Tooltip: vendor goods (location & purchase price) and quest rewards (quest & zone)
(function()
	local T = ns:GetModule("Tooltip")
	local A = ns:GetModule("Auction")
	local saved = {
		UnitFactionGroup, C_Map.GetMapInfo, C_QuestLog.GetTitleForQuestID, GetMoneyString, issecretvalue,
		T.db.vendorSource, T.db.questRewardSource, A.cdb.vendorBuyPrices,
	}

	-- Options & NEU badges
	assert(T.defaults.vendorSource == true and T.defaults.questRewardSource == true,
		"vendorSource and questRewardSource default to true")
	local found = {}
	for _, entry in ipairs(T.options) do
		if entry.key == "vendorSource" or entry.key == "questRewardSource" then
			found[entry.key] = entry
		end
	end
	for _, key in ipairs({ "vendorSource", "questRewardSource" }) do
		local opt = found[key]
		assert(opt and opt.new == true and type(opt.name) == "string" and opt.name ~= ""
			and type(opt.desc) == "string" and opt.desc ~= "", key .. " option registered with new = true")
	end

	-- Bundled EG data sanity checks (including the three cooking quest reward recipes)
	assert(type(ns.VendorCatalogEG) == "table" and ns.VendorCatalogEG.items and ns.VendorCatalogEG.items[159],
		"VendorCatalogEG contains standard vendor water (159)")
	assert(type(ns.QuestRewardsEG) == "table" and ns.QuestRewardsEG.items, "QuestRewardsEG loaded")
	for _, id in ipairs({ 5482, 263511, 263513 }) do
		assert(ns.QuestRewardsEG.items[id] and #ns.QuestRewardsEG.items[id] >= 1,
			"QuestRewardsEG contains cooking quest reward recipe " .. id)
	end

	local faction = "Alliance"
	UnitFactionGroup = function() return faction end
	local mapNames = {
		[1438] = "Teldrassil",
		[2521] = "Isle of Zephras",
		[1429] = "Elwynn Forest",
		[1431] = "Duskwood",
		[1453] = "Stormwind City",
	}
	C_Map.GetMapInfo = function(id) return mapNames[id] and { name = mapNames[id] } or nil end
	local clientTitles = { [4161] = "Rezept der Kaldorei" }
	C_QuestLog.GetTitleForQuestID = function(id) return clientTitles[id] end
	GetMoneyString = function(v) return tostring(v) .. "c" end
	local secretVal = "SECRET_ID"
	issecretvalue = function(v) return v == secretVal end

	T.db.vendorSource = true
	T.db.questRewardSource = true
	T.ResetSourceIndex()

	-- 1. Vendor goods with stack price and many vendors (159: Refreshing Spring Water, 5 for 25c)
	local v159 = T.VendorSourceLines(159)
	assert(v159 and v159[1].left == ns.L.TOOLTIP_VENDOR_HEADER
		and v159[1].right == ns.L.TOOLTIP_VENDOR_PRICE_STACK:format("25c", 5),
		"vendor header shows stack purchase price for item 159")
	assert(#v159 == 5 and v159[5].left:find("106", 1, true),
		"caps displayed vendors at 3 and reports remaining vendor count (109 - 3 = 106)")

	-- 2. Single-unit vendor item with zone name (6270: Pattern: Blue Linen Vest, 200c)
	local v6270 = T.VendorSourceLines(6270)
	assert(v6270 and v6270[1].right == "200c", "single vendor item shows plain purchase price")
	assert(v6270[2] and v6270[2].left:find("Tharynn Bouden", 1, true) and v6270[2].right == "Elwynn Forest",
		"shows matching-faction vendor name and zone")

	-- 3. Observed vendor price fallback for an item only seen at a player's merchant visit
	A.cdb.vendorBuyPrices = { [999888] = 750 }
	local vObs = T.VendorSourceLines(999888)
	assert(vObs and #vObs == 1 and vObs[1].left == ns.L.TOOLTIP_VENDOR_HEADER and vObs[1].right == "750c",
		"player-visited vendor item shows vendor header and observed price")

	-- 4. Quest rewards: localized client title + zone, and EG fallback title for Forever quests
	local q5482 = T.QuestRewardLines(5482)
	assert(q5482 and #q5482 == 2 and q5482[1].left == ns.L.TOOLTIP_QUEST_REWARD_HEADER
		and q5482[2].left == "  Rezept der Kaldorei" and q5482[2].right == "Teldrassil",
		"Alliance player sees Kaldorei Spider Kabob quest reward with client title and Teldrassil")

	-- Horde player sees opposing-faction tag on Alliance-only quest reward
	faction = "Horde"
	local q5482H = T.QuestRewardLines(5482)
	assert(q5482H and q5482H[2].left:find(ns.L.TOOLTIP_SOURCE_ALLIANCE, 1, true),
		"Horde player sees Alliance tag on Alliance-only quest reward")

	-- Forever neutral quests on Isle of Zephras
	local q263511 = T.QuestRewardLines(263511)
	assert(q263511 and q263511[2].left == "  Restocking the Larders" and q263511[2].right == "Isle of Zephras",
		"Skywall Souffle recipe shows Restocking the Larders in Isle of Zephras")
	local q263513 = T.QuestRewardLines(263513)
	assert(q263513 and q263513[2].left == "  Crab Season" and q263513[2].right == "Isle of Zephras",
		"Pincer Bites recipe shows Crab Season in Isle of Zephras")

	-- 5. Item section (order 25), options off, secret safety, and duplicate suppression helper
	local sec25
	for _, s in ipairs(ns.itemSections) do
		if s.order == 25 then sec25 = s end
	end
	assert(sec25, "TooltipSources registered at itemSection order 25")
	assert(sec25.fn({ id = secretVal }) == nil, "secret item ID fails safe")
	local hasV, hasQ = ns.ItemSourceShown(5482)
	assert(not hasV and hasQ, "5482 is covered as quest reward, not vendor item")
	hasV, hasQ = ns.ItemSourceShown(6270)
	assert(hasV and not hasQ, "6270 is covered as vendor item")

	T.db.vendorSource = false
	T.db.questRewardSource = false
	assert(sec25.fn({ id = 6270 }) == nil and sec25.fn({ id = 5482 }) == nil,
		"disabling options suppresses vendor and quest reward lines")
	hasV, hasQ = ns.ItemSourceShown(6270)
	assert(not hasV and not hasQ, "ItemSourceShown returns false when options are off")

	-- Restore
	UnitFactionGroup, C_Map.GetMapInfo, C_QuestLog.GetTitleForQuestID = saved[1], saved[2], saved[3]
	GetMoneyString, issecretvalue = saved[4], saved[5]
	T.db.vendorSource, T.db.questRewardSource, A.cdb.vendorBuyPrices = saved[6], saved[7], saved[8]
	T.ResetSourceIndex()
	print("tooltip vendor & quest reward sources OK")
end)()
