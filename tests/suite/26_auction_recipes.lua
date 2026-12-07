-- Auction house: craftable equipment upgrades on recipe listings
(function()
	local A = ns:GetModule("Auction")
	local F = A.Filter
	local itemsMod = ns:GetModule("Items")

	-- Option & NEU badge metadata
	assert(A.defaults.recipeUpgrades == true, "recipeUpgrades defaults to true")
	local opt
	for _, entry in ipairs(A.options) do
		if entry.key == "recipeUpgrades" then
			opt = entry
			break
		end
	end
	assert(opt and opt.new == true and type(opt.name) == "string" and opt.name ~= ""
		and type(opt.desc) == "string" and opt.desc ~= "", "recipeUpgrades option registered with new = true")

	local saved = {
		C_AuctionHouse, C_Item.GetItemInfoInstant, C_Item.GetItemInfo, C_Item.GetItemNameByID,
		C_Item.IsItemDataCachedByID, C_Item.RequestLoadItemDataByID, C_Item.GetItemSpell,
		C_TradeSkillUI, C_Spell, C_TooltipInfo, Enum.TooltipDataLineType, Enum.TooltipDataType,
		ns.ItemLinkUpgradeState, ns.ItemLinkRating, ns.ItemUpgradeGain, ns.AddRecipeScoreLine,
		AuctionHouseFrame, C_Timer.After, issecretvalue, DoesAncestryInclude,
		A.db.recipeUpgrades, A.db.scoreSort, A.db.scoreValueSort, A.db.vendorBuyFilter, A.db.hideVendorItems,
		itemsMod.db.upgradeScore, GREEN_FONT_COLOR, GRAY_FONT_COLOR,
	}

	GREEN_FONT_COLOR = { r = 0.1, g = 1, b = 0.1 }
	GRAY_FONT_COLOR = { r = 0.5, g = 0.5, b = 0.5 }

	Enum.TooltipDataLineType = { NestedBlock = 19, ItemName = 22, ItemSpellTriggerLearn = 38 }
	Enum.TooltipDataType = { Item = 0, Spell = 1 }

	local cached = {}
	local requested = {}
	local itemDefs = {
		-- Recipes (class 9): subClass 4 = Blacksmithing (164), 2 = Tailoring (197), 5 = Cooking (185)
		[50001] = { class = 9, sub = 4, name = "Plans: Spell Output Blade", spell = 60001 },
		[50002] = { class = 9, sub = 4, name = "Plans: Nested Item Helm", spell = 483 },
		[50003] = { class = 9, sub = 2, name = "Pattern: Tooltip Named Robe", spell = 483 },
		[50004] = { class = 9, sub = 4, name = "Plans: Suffix Greaves", spell = 483 },
		[50005] = { class = 9, sub = 4, name = "Plans: Worse Dagger", spell = 60005 },
		[50006] = { class = 9, sub = 5, name = "Recipe: Tasty Stew", spell = 60006 },
		[50007] = { class = 9, sub = 4, name = "Plans: Level Gated Axe", spell = 60007 },
		[50008] = { class = 9, sub = 4, name = "Plans: Wrong Profession Name", spell = 483 },
		[50009] = { class = 9, sub = 4, name = "Plans: Incomplete Tooltip", spell = 483 },
		-- Crafted outputs
		[51001] = { class = 2, sub = 7, equip = "INVTYPE_WEAPON", name = "Spell Output Blade" },
		[51002] = { class = 4, sub = 4, equip = "INVTYPE_HEAD", name = "Nested Item Helm" },
		[51003] = { class = 4, sub = 1, equip = "INVTYPE_CHEST", name = "Tooltip Named Robe" },
		[51004] = { class = 4, sub = 4, equip = "INVTYPE_FEET", name = "Suffix Greaves" },
		[51005] = { class = 2, sub = 15, equip = "INVTYPE_WEAPON", name = "Worse Dagger" },
		[51006] = { class = 0, sub = 5, equip = "", name = "Tasty Stew" },
		[51007] = { class = 2, sub = 0, equip = "INVTYPE_2HWEAPON", name = "Level Gated Axe" },
		[51008] = { class = 4, sub = 1, equip = "INVTYPE_HEAD", name = "Tailored Hat" },
		-- Regular gear for mixed AH sorting
		[52001] = { class = 4, sub = 4, equip = "INVTYPE_HAND", name = "Direct Gauntlets" },
	}
	for id in pairs(itemDefs) do cached[id] = true end

	local schematics = {
		[60001] = { outputItemID = 51001, prof = 164 },
		[60004] = { outputItemID = 51004, prof = 164 },
		[60005] = { outputItemID = 51005, prof = 164 },
		[60006] = { outputItemID = 51006, prof = 185 },
		[60007] = { outputItemID = 51007, prof = 164 },
		[60008] = { outputItemID = 51008, prof = 197 }, -- Tailoring, not Blacksmithing
	}
	local spellsByName = {
		["Suffix Greaves"] = 60004,
		["Wrong Profession Name"] = 60008,
	}
	local tooltips = {
		[50002] = {
			lines = {
				{ leftText = "Plans: Nested Item Helm" },
				{ type = 19, tooltipType = 0, tooltipID = 51002 },
			},
		},
		[50003] = {
			lines = {
				{ leftText = "Pattern: Tooltip Named Robe" },
				{ type = 38, leftText = "Use: Teaches you how to sew a Tooltip Named Robe." },
				{ type = 22, leftText = "|cff0070ddTooltip Named Robe|r" },
			},
		},
		[50004] = {
			lines = {
				{ leftText = "Plans: Suffix Greaves" },
				{ leftText = "Requires Blacksmithing (200)" },
			},
		},
		[50008] = {
			lines = {
				{ leftText = "Plans: Wrong Profession Name" },
				{ leftText = "Requires Blacksmithing (150)" },
			},
		},
		[50009] = {
			lines = { { leftText = "Plans: Incomplete Tooltip" } },
		},
	}

	local function IDOf(x)
		if type(x) == "number" then return x end
		if type(x) == "string" then
			local id = tonumber(x:match("item:(%d+)"))
			if id then return id end
			for k, def in pairs(itemDefs) do
				if def.name == x then return k end
			end
		end
	end

	C_Item.GetItemInfoInstant = function(x)
		local id = IDOf(x)
		local d = id and itemDefs[id]
		if d then return id, nil, nil, d.equip or "", nil, d.class, d.sub end
	end
	C_Item.GetItemInfo = function(x)
		local id = IDOf(x)
		local d = id and itemDefs[id]
		if d and cached[id] then
			return d.name, "|Hitem:" .. id .. "|h[" .. d.name .. "]|h", 3, 40, 35, "", "", 1, d.equip or "", 134400, 100
		end
	end
	C_Item.GetItemNameByID = function(id)
		return itemDefs[id] and cached[id] and itemDefs[id].name or nil
	end
	C_Item.IsItemDataCachedByID = function(id) return cached[id] == true end
	C_Item.RequestLoadItemDataByID = function(id) requested[id] = (requested[id] or 0) + 1 end
	C_Item.GetItemSpell = function(x)
		local id = IDOf(x)
		local d = id and itemDefs[id]
		if d and d.spell then return "Spell", d.spell end
	end
	C_TradeSkillUI = {
		GetRecipeSchematic = function(spellID)
			local s = schematics[spellID]
			return s and { outputItemID = s.outputItemID } or nil
		end,
		GetProfessionInfoByRecipeID = function(spellID)
			local s = schematics[spellID]
			return s and { professionID = s.prof } or nil
		end,
	}
	C_Spell = {
		GetSpellIDForSpellIdentifier = function(name) return spellsByName[name] end,
	}
	C_TooltipInfo = {
		GetHyperlink = function(link)
			local id = IDOf(link)
			return id and tooltips[id] or nil
		end,
		GetItemByID = function(id) return tooltips[id] end,
	}
	C_AuctionHouse = {
		HasFullBrowseResults = function() return true end,
		RequestMoreBrowseResults = function() end,
		GetItemKeySampleLink = function(key)
			local id = key and key.itemID
			return id and ("|Hitem:" .. id .. "|h[" .. (itemDefs[id] and itemDefs[id].name or id) .. "]|h") or nil
		end,
	}

	local upgradeStates = {
		[51001] = true,
		[51002] = true,
		[51003] = true,
		[51004] = true,
		[51005] = "worse",
		[51006] = false,
		[51007] = "later",
		[52001] = true,
	}
	local ratings = {
		[51001] = { 8.0, "ok", 80 },
		[51002] = { 6.0, "ok" },
		[51004] = { 4.0, "ok" },
		[51005] = { -3.0 },
		[51006] = false,
		[51007] = { 10.0, "level" },
		[52001] = { 5.0, "ok" },
	}
	ns.ItemLinkUpgradeState = function(link)
		local id = IDOf(link)
		return id and upgradeStates[id] or false
	end
	ns.ItemLinkRating = function(link)
		local id = IDOf(link)
		local r = id and ratings[id]
		if r == nil then return false end
		if r == false then return false end
		return r[1], r[2], r[3]
	end
	ns.ItemUpgradeGain = function(link)
		local id = IDOf(link)
		local r = id and ratings[id]
		return type(r) == "table" and r[1] or nil
	end
	local scoreLinesAdded = 0
	ns.AddRecipeScoreLine = function(tip, outLink)
		if itemsMod.db.upgradeScore and outLink then
			scoreLinesAdded = scoreLinesAdded + 1
			tip:AddLine("Score:" .. outLink)
		end
	end

	local secretToken = "SECRET_VALUE"
	issecretvalue = function(v) return v == secretToken end

	A.ClearRecipeOutputCache()
	A.db.recipeUpgrades = true
	A.db.vendorBuyFilter, A.db.hideVendorItems, A.db.scoreSort, A.db.scoreValueSort = false, false, false, false

	-- 1. Recipe output resolution across all strategies
	local out1, outID1, miss1 = A.ResolveRecipeOutput("|Hitem:50001|h[Plans: Spell Output Blade]|h")
	assert(outID1 == 51001 and out1 and out1:find("item:51001", 1, true) and not miss1, "resolves via GetItemSpell + GetRecipeSchematic")
	local out2, outID2 = A.ResolveRecipeOutput("|Hitem:50002|h[Plans: Nested Item Helm]|h")
	assert(outID2 == 51002 and out2:find("item:51002", 1, true), "resolves via Tooltip NestedBlock Item")
	local out3, outID3 = A.ResolveRecipeOutput("|Hitem:50003|h[Pattern: Tooltip Named Robe]|h")
	assert(outID3 == 51003 and out3:find("item:51003", 1, true), "resolves via embedded ItemName tooltip line")
	local out4, outID4 = A.ResolveRecipeOutput("|Hitem:50004|h[Plans: Suffix Greaves]|h")
	assert(outID4 == 51004 and out4:find("item:51004", 1, true), "resolves via recipe title suffix + spell lookup")
	local out8, outID8 = A.ResolveRecipeOutput("|Hitem:50008|h[Plans: Wrong Profession Name]|h")
	assert(out8 == nil and outID8 == nil, "rejects name-matched spell from another profession")
	assert(A.ResolveRecipeOutput("|Hitem:52001|h[Direct Gauntlets]|h") == nil, "non-recipe items return nil")
	-- Incomplete tooltip (< 2 lines) is not cached as false, so later complete data resolves
	assert(A.ResolveRecipeOutput("|Hitem:50009|h[Plans: Incomplete Tooltip]|h") == nil, "incomplete tooltip returns nil")
	tooltips[50009] = {
		lines = {
			{ leftText = "Plans: Incomplete Tooltip" },
			{ type = 19, tooltipType = 0, tooltipID = 51001 },
		},
	}
	assert(select(2, A.ResolveRecipeOutput("|Hitem:50009|h[Plans: Incomplete Tooltip]|h")) == 51001,
		"incomplete tooltip was not negatively cached and resolves once lines arrive")
	-- Secret values fail safe
	assert(A.ResolveRecipeOutput(secretToken) == nil, "secret link fails safe")
	assert(A.RecipeUpgradeState({ itemLink = secretToken }, { itemID = secretToken }) == false, "secret row fails safe")

	-- 2. Browse list arrows via OnItemCell
	local function makeCell(itemID, prefix)
		local tex = NewFrame("Texture")
		tex.shown = false
		function tex:SetDesaturated(v) self.desat = v end
		local cell = {
			Icon = { IsShown = function() return true end },
			rowData = { itemKey = { itemID = itemID } },
			Prefix = prefix,
			CreateTexture = function() return tex end,
		}
		return cell, tex
	end

	local c1, t1 = makeCell(50001)
	F.ItemCell(c1, c1.rowData.itemKey)
	assert(t1.shown and not t1.desat and t1.rotation == 0, "better craftable recipe shows green up arrow")

	local c7, t7 = makeCell(50007)
	F.ItemCell(c7, c7.rowData.itemKey)
	assert(t7.shown and t7.desat and t7.rotation == 0, "level-gated craftable recipe shows grey arrow")

	local c5, t5 = makeCell(50005)
	F.ItemCell(c5, c5.rowData.itemKey)
	assert(not t5.shown, "worse craftable recipe gets no red arrow")
	-- Reusing a cell from a better recipe to a worse recipe hides the existing arrow
	c1.rowData = { itemKey = { itemID = 50005 } }
	F.ItemCell(c1, c1.rowData.itemKey)
	assert(not t1.shown, "reused cell hides arrow on worse craftable recipe")
	c1.rowData = { itemKey = { itemID = 50001 } }
	F.ItemCell(c1, c1.rowData.itemKey)
	assert(t1.shown and not t1.desat, "reused cell shows green arrow again on better recipe")

	local cOwn, tOwn = makeCell(50001, {})
	F.ItemCell(cOwn, cOwn.rowData.itemKey)
	assert(not tOwn.shown, "own recipe auctions get no arrow")

	A.db.recipeUpgrades = false
	F.ItemCell(c1, c1.rowData.itemKey)
	assert(not t1.shown, "option off hides recipe upgrade arrow")
	A.db.recipeUpgrades = true

	-- 3. Async load flow for uncached recipe -> uncached crafted item -> arrow appears
	A.ClearRecipeOutputCache()
	cached[50001], cached[51001] = false, false
	requested = {}
	local cAsync, tAsync = makeCell(50001)
	F.ItemCell(cAsync, cAsync.rowData.itemKey)
	assert(not tAsync.shown and requested[50001] == 1, "uncached recipe requests recipe item data")
	cached[50001] = true
	A.OnRecipeItemLoaded(nil, "GET_ITEM_INFO_RECEIVED", 50001)
	assert(not tAsync.shown and requested[51001] == 1, "loaded recipe resolves output and requests crafted item data")
	cached[51001] = true
	A.OnRecipeItemLoaded(nil, "ITEM_DATA_LOAD_RESULT", 51001, true)
	assert(tAsync.shown and not tAsync.desat, "loaded crafted item updates browse cell arrow automatically")
	F.ItemCellCleared(cAsync)
	assert(not tAsync.shown, "clearing cell hides arrow")

	-- 4. Upgrades & Value sorting include better craftable recipes and exclude worse/non-gear recipes
	local refreshes = {}
	C_Timer.After = function(_, fn) refreshes[#refreshes + 1] = fn end
	local function row(id, price) return { itemKey = { itemID = id }, minPrice = price, totalQuantity = 1 } end
	local provider
	local frame = {
		browseResults = {
			row(50005, 10000), -- worse recipe -> excluded
			row(50006, 10000), -- cooking recipe -> excluded
			row(50004, 10000), -- recipe gain 4.0, 1g -> 4.0/g
			row(52001, 50000), -- direct gear gain 5.0, 5g -> 1.0/g
			row(50001, 40000), -- recipe gain 8.0, 4g -> 2.0/g
			row(50007, 10000), -- level-gated recipe gain 10.0 -> later rank
		},
		IsShown = function() return true end,
		ItemList = {
			getNumEntries = function() return 0 end,
			searchStartedFunc = function() return true end,
			SetDataProvider = function(_, _, entry, count) provider = { entry = entry, count = count } end,
			RefreshScrollFrame = function() end,
		},
	}
	AuctionHouseFrame = NewFrame("Frame")
	AuctionHouseFrame.BrowseResultsFrame = frame
	AuctionHouseFrame:Show()

	A.db.scoreSort, A.db.scoreValueSort = true, false
	F.Apply()
	local order = {}
	for i = 1, provider.count() do order[i] = provider.entry(i).itemKey.itemID end
	assert(table.concat(order, ",") == "50001,52001,50004,50007",
		"Upgrades sort ranks better recipes with direct gear and excludes worse/non-gear: " .. table.concat(order, ","))

	A.db.scoreSort, A.db.scoreValueSort = false, true
	F.Apply()
	order = {}
	for i = 1, provider.count() do order[i] = provider.entry(i).itemKey.itemID end
	assert(table.concat(order, ",") == "50004,50001,52001,50007",
		"Value sort ranks recipes by gain per gold (4/g, 2/g, 1/g, then later): " .. table.concat(order, ","))

	local recipeKey = A.SortKey(provider.entry(2), 2)
	assert(recipeKey[4] == 8 and recipeKey[5] == 2 and recipeKey[6] == 80,
		"the recipe row retains the crafted item's gain in points, per gold and in percent")

	-- Turning recipeUpgrades off removes recipes from Upgrades/Value immediately
	A.db.recipeUpgrades = false
	A:OnOptionChanged("recipeUpgrades")
	order = {}
	for i = 1, provider.count() do order[i] = provider.entry(i).itemKey.itemID end
	assert(table.concat(order, ",") == "52001", "disabling recipeUpgrades leaves only direct gear in Upgrades/Value")
	A.db.recipeUpgrades = true

	-- Late loading recipe joins Upgrades sort once its crafted output arrives
	A.ClearRecipeOutputCache()
	cached[51002] = false
	frame.browseResults = { row(50002, 10000) }
	A.db.scoreSort, A.db.scoreValueSort = true, false
	F.Apply()
	assert(provider.count() == 0, "recipe waiting for output item data stays out of Upgrades until loaded")
	cached[51002] = true
	F.ItemInfo(A, "GET_ITEM_INFO_RECEIVED", 51002)
	while #refreshes > 0 do table.remove(refreshes, 1)() end
	assert(provider.count() == 1 and provider.entry(1).itemKey.itemID == 50002,
		"recipe enters Upgrades sort once crafted output loads")
	A.ClearOwnFilters()

	-- 5. Auction house tooltip hint (only inside AuctionHouseFrame, only when better)
	AuctionHouseFrame.GetParent = function() return nil end
	local ahChild = NewFrame("Frame")
	ahChild.GetParent = function() return AuctionHouseFrame end
	local bagFrame = NewFrame("Frame")
	bagFrame.GetParent = function() return nil end
	DoesAncestryInclude = function(ancestor, desc)
		local p = desc
		while p do
			if p == ancestor then return true end
			p = p:GetParent()
		end
		return false
	end
	local function makeTip(owner)
		local lines = {}
		return {
			lines = lines,
			IsForbidden = function() return false end,
			GetOwner = function() return owner end,
			AddLine = function(_, text, r, g, b) lines[#lines + 1] = { text = text, r = r, g = g, b = b } end,
		}
	end

	itemsMod.db.upgradeScore = true
	scoreLinesAdded = 0
	local tipGood = makeTip(ahChild)
	A.OnRecipeTooltip(tipGood, { id = 50001, hyperlink = "|Hitem:50001|h[Plans: Spell Output Blade]|h" })
	assert(#tipGood.lines == 2 and tipGood.lines[1].text == ns.L.AUCTION_RECIPE_UPGRADE_GAIN:format(8.0)
		and tipGood.lines[1].g > 0.9 and scoreLinesAdded == 1,
		"AH tooltip adds green craftable-upgrade hint with gain and score line")

	local tipLater = makeTip(ahChild)
	A.OnRecipeTooltip(tipLater, { id = 50007, hyperlink = "|Hitem:50007|h[Plans: Level Gated Axe]|h" })
	assert(#tipLater.lines >= 1 and tipLater.lines[1].text == ns.L.AUCTION_RECIPE_UPGRADE_LATER_GAIN:format(10.0)
		and tipLater.lines[1].r == GRAY_FONT_COLOR.r, "level-gated recipe tooltip hint is grey")

	local tipWorse = makeTip(ahChild)
	A.OnRecipeTooltip(tipWorse, { id = 50005, hyperlink = "|Hitem:50005|h[Plans: Worse Dagger]|h" })
	assert(#tipWorse.lines == 0, "worse recipe gets no AH tooltip upgrade hint")

	local tipBag = makeTip(bagFrame)
	A.OnRecipeTooltip(tipBag, { id = 50001, hyperlink = "|Hitem:50001|h[Plans: Spell Output Blade]|h" })
	assert(#tipBag.lines == 0, "non-AH tooltip (bags) gets no AH recipe upgrade hint")

	AuctionHouseFrame:Hide()
	local tipClosed = makeTip(ahChild)
	A.OnRecipeTooltip(tipClosed, { id = 50001, hyperlink = "|Hitem:50001|h[Plans: Spell Output Blade]|h" })
	assert(#tipClosed.lines == 0, "hidden AuctionHouseFrame adds no recipe hint")

	-- Restore state
	A.ClearRecipeOutputCache()
	C_AuctionHouse, C_Item.GetItemInfoInstant, C_Item.GetItemInfo, C_Item.GetItemNameByID = saved[1], saved[2], saved[3], saved[4]
	C_Item.IsItemDataCachedByID, C_Item.RequestLoadItemDataByID, C_Item.GetItemSpell = saved[5], saved[6], saved[7]
	C_TradeSkillUI, C_Spell, C_TooltipInfo, Enum.TooltipDataLineType, Enum.TooltipDataType = saved[8], saved[9], saved[10], saved[11], saved[12]
	ns.ItemLinkUpgradeState, ns.ItemLinkRating, ns.ItemUpgradeGain, ns.AddRecipeScoreLine = saved[13], saved[14], saved[15], saved[16]
	AuctionHouseFrame, C_Timer.After, issecretvalue, DoesAncestryInclude = saved[17], saved[18], saved[19], saved[20]
	A.db.recipeUpgrades, A.db.scoreSort, A.db.scoreValueSort, A.db.vendorBuyFilter, A.db.hideVendorItems = saved[21], saved[22], saved[23], saved[24], saved[25]
	itemsMod.db.upgradeScore = saved[26]
	GREEN_FONT_COLOR, GRAY_FONT_COLOR = saved[27], saved[28]
	print("auction recipe upgrades OK")
end)()
