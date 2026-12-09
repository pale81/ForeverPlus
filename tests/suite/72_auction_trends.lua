(function()
	local auction = ns:GetModule("Auction")
	local tooltipMod = ns:GetModule("Tooltip")
	local workshop = ns:GetModule("Workshop")
	local bankView = ns:GetModule("BankView")

	local savedPrices = ns.db.auctionPrices
	local savedVendor = auction.cdb.vendorBuyPrices
	local savedCrafted = auction.cdb.crafted
	local savedMoney = GetMoneyString
	local savedTime = time
	local savedShift = IsShiftKeyDown
	local savedSecrets, savedSecretTable = issecretvalue, issecrettable
	local savedGameTip, savedRefTip, savedShopTip = GameTooltip, ItemRefTooltip, ShoppingTooltip1
	local savedTooltipTypes = Enum.TooltipDataType
	local savedRecipeTypes = Enum.TradeskillRecipeType
	local savedProfFrame, savedProfessions, savedProfUtil = ProfessionsFrame, Professions, ProfessionsUtil
	local savedTradeSkill, savedItemInfo, savedStock = C_TradeSkillUI, C_Item.GetItemInfo, bankView.GetCraftingStock
	local savedHook, savedCreateFrame, savedDate = hooksecurefunc, CreateFrame, rawget(_G, "date")
	local savedWorkshopFrame = rawget(_G, "ForeverPlusWorkshop")
	local savedPriceTrend, savedCraftProfit, savedCraftPrices = auction.db.priceTrend, auction.db.craftProfit, auction.db.craftPrices
	local savedShiftInfo, savedRecipeUsage = tooltipMod.db.shiftInfo, tooltipMod.db.recipeUsage
	local savedWorkshopRecipes = workshop.cdb.recipes

	local DAY = 86400
	local now = 100 * DAY + 3600
	time = function() return now end
	GetMoneyString = function(copper) return tostring(copper) .. "c" end

	-- 1. Compact daily snapshots & 30-day cap
	do
		local store = { [99001] = { 1000, 90 * DAY + 100 } } -- legacy entry without [3]
		assert(auction.RecordPrice(store, 99001, 1200, 91 * DAY + 100), "later day updates legacy entry")
		local pts = auction.ParsePriceHistory(store[99001])
		assert(#pts == 2 and pts[1].day == 90 and pts[1].price == 1000 and pts[2].day == 91 and pts[2].price == 1200,
			"legacy price migrates into daily history")
		assert(type(store[99001][3]) == "string", "history stored as compact string without subtables")

		-- Same visit lower vs higher, and later visit same day
		assert(auction.RecordPrice(store, 99001, 1100, 91 * DAY + 200), "lower price in same visit updates snapshot")
		pts = auction.ParsePriceHistory(store[99001])
		assert(#pts == 2 and pts[2].price == 1100, "same day snapshot updated to lower visit price")
		assert(not auction.RecordPrice(store, 99001, 1500, 91 * DAY + 300), "higher price in same visit ignored")
		assert(auction.RecordPrice(store, 99001, 1400, 91 * DAY + 2500), "new visit same day replaces price")
		pts = auction.ParsePriceHistory(store[99001])
		assert(#pts == 2 and pts[2].price == 1400, "same day has at most one snapshot")

		-- 35 consecutive days -> strictly capped at 30 days
		local capStore = {}
		for d = 1, 35 do
			assert(auction.RecordPrice(capStore, 99002, 100 + d * 10, d * DAY + 60))
		end
		local capped = auction.ParsePriceHistory(capStore[99002])
		assert(#capped == 30 and capped[1].day == 6 and capped[30].day == 35,
			"daily snapshots cap strictly at 30 days")
		assert(#capStore[99002][3] < 260, "30-day history string stays compact")

		-- Stale history pruning keeps last-seen price/time
		local staleStore = {
			[1] = { 500, 10 * DAY, "10;0:500" },
			[2] = { 600, 99 * DAY, "98;0:550,1:600" },
		}
		assert(auction.PrunePriceHistory(staleStore, 100 * DAY) == 1, "prune clears only expired history")
		assert(staleStore[1][1] == 500 and staleStore[1][2] == 10 * DAY and staleStore[1][3] == nil,
			"expired entry keeps last-seen price and time")
		assert(staleStore[2][3] == "98;0:550,1:600", "recent history kept")

		-- Corrupt saved entry replaced cleanly; NaN/Inf/fractional IDs rejected
		local badStore = { [99004] = "corrupt", [99005] = { nil, nil } }
		assert(auction.RecordPrice(badStore, 99004, 300, now) and badStore[99004][1] == 300,
			"corrupt non-table entry replaced cleanly")
		assert(auction.RecordPrice(badStore, 99005, 400, now) and badStore[99005][1] == 400,
			"corrupt nil-field entry replaced cleanly")
		assert(not auction.RecordPrice(badStore, 99006, 0 / 0, now)
			and not auction.RecordPrice(badStore, 99006, math.huge, now)
			and not auction.RecordPrice(badStore, 99006, 500, 0 / 0)
			and not auction.RecordPrice(badStore, 99.5, 500, now),
			"NaN, Inf and fractional itemIDs rejected without corrupting store")

		-- Secret values ignored safely
		issecretvalue = function(v) return v == 777 end
		assert(not auction.RecordPrice(capStore, 777, 500, now) and not auction.RecordPrice(capStore, 99003, 777, now),
			"secret itemID or price rejected")
		issecretvalue = savedSecrets
	end

	-- 2. 7-/30-day corridor (Min, Median) and trend arrows
	do
		ns.db.auctionPrices = {}
		-- Rising: 4 older days at 1000, 4 recent days at 1300/1200/1400/1300 -> older med 1000, 7d med 1300 (+30%)
		local s = ns.db.auctionPrices
		for _, pair in ipairs({
			{ 80, 1000 }, { 82, 1000 }, { 85, 900 }, { 88, 1100 },
			{ 96, 1200 }, { 98, 1300 }, { 99, 1400 }, { 100, 1300 },
		}) do
			auction.RecordPrice(s, 99100, pair[2], pair[1] * DAY + 10)
		end
		local stats = auction.PriceCorridor(s[99100], now)
		assert(stats and stats.d7 and stats.d30, "both 7d and 30d windows populated")
		assert(stats.d7.min == 1200 and stats.d7.median == 1300 and stats.d7.count == 4, "7d min and median")
		assert(stats.d30.min == 900 and stats.d30.median == 1150 and stats.d30.count == 8, "30d min and median (even count)")
		assert(stats.trend == "up" and stats.deltaPct == 30, "rising trend +30%")
		local lines = auction.TrendTooltipLines(99100, now)
		assert(lines and #lines == 2 and lines[1].left == ns.L.AUCTION_TREND_7D and lines[2].left == ns.L.AUCTION_CORRIDOR_30D,
			"7d + 30d tooltip lines emitted when older history exists")
		assert(lines[1].right:find("1200c", 1, true) and lines[1].right:find("1300c", 1, true)
			and lines[1].right:find("+30%%", 1, false), "7d line shows min, median and +30% arrow")
		assert(lines[2].right:find("900c", 1, true) and lines[2].right:find("1150c", 1, true),
			"30d line shows 30-day min and median")

		-- Falling within 7d only -> single 7d line
		auction.RecordPrice(s, 99101, 2000, 96 * DAY + 10)
		auction.RecordPrice(s, 99101, 2000, 97 * DAY + 10)
		auction.RecordPrice(s, 99101, 1500, 99 * DAY + 10)
		auction.RecordPrice(s, 99101, 1500, 100 * DAY + 10)
		local downLines, downStats = auction.TrendTooltipLines(99101, now)
		assert(downStats.trend == "down" and downStats.deltaPct == -25 and #downLines == 1,
			"7d-only falling item shows one 7d line with -25%")
		assert(downLines[1].right:find("25%%", 1, false) and downLines[1].right:find("ff4d4d", 1, true), "red falling arrow")

		-- Stable within +-5% deadband (and font-safe without missing Unicode arrows)
		auction.RecordPrice(s, 99102, 1000, 98 * DAY + 10)
		auction.RecordPrice(s, 99102, 1030, 100 * DAY + 10)
		local flatLines, flatStats = auction.TrendTooltipLines(99102, now)
		assert(flatStats.trend == "flat" and flatLines[1].right:find(ns.L.AUCTION_TREND_FLAT, 1, true), "flat trend within 5%")
		assert(not ns.L.AUCTION_TREND_UP:find("↑", 1, true)
			and not ns.L.AUCTION_TREND_DOWN:find("↓", 1, true)
			and not ns.L.AUCTION_TREND_FLAT:find("→", 1, true),
			"trend labels avoid Unicode arrows missing from WoW tooltip fonts")

		-- Single day -> no corridor/trend line yet
		auction.RecordPrice(s, 99103, 500, 100 * DAY + 10)
		assert(auction.TrendTooltipLines(99103, now) == nil, "single snapshot omits trend line")

		-- Older 8-30d only -> single 30d line
		auction.RecordPrice(s, 99104, 400, 80 * DAY + 10)
		auction.RecordPrice(s, 99104, 600, 85 * DAY + 10)
		local oldLines, oldStats = auction.TrendTooltipLines(99104, now)
		assert(not oldStats.d7 and oldStats.d30.count == 2 and oldStats.trend == "up"
			and #oldLines == 1 and oldLines[1].left == ns.L.AUCTION_TREND_30D, "30d-only history uses 30d trend label")
	end

	-- 3. Structured Prices section (order 15), summary grouping, and Shift-gated live refresh
	do
		local priceSection, summaryGroups = nil, {}
		for _, sec in ipairs(ns.itemSections) do
			if sec.order == 15 then priceSection = sec end
			if sec.group == "summary" then summaryGroups[#summaryGroups + 1] = sec.order end
		end
		assert(priceSection and priceSection.group == nil, "Auction prices registered as standalone item section 15")
		assert(#summaryGroups == 2 and summaryGroups[1] == 10 and summaryGroups[2] == 12,
			"stack size (10) and owned count (12) share the summary group")

		local function renderPrices(tip, data)
			local lines = priceSection.fn(data, tip)
			for _, line in ipairs(lines or {}) do
				if line.right then
					tip:AddDoubleLine(line.left, line.right)
				else
					tip:AddLine(line.left)
				end
			end
		end
		local onShift = uv(tooltipMod.OnLogin, "OnShiftChanged")
		Enum.TooltipDataType = { Item = 0, Unit = 2 }
		tooltipMod.db.shiftInfo = false
		tooltipMod.db.recipeUsage = false
		auction.db.craftPrices = true
		auction.db.priceTrend = true
		auction.cdb.crafted = {}

		local function makeData(id)
			return { id = id, type = Enum.TooltipDataType.Item, lines = {} }
		end
		local function makeTip(data)
			local tip = NewFrame("GameTooltip")
			tip.lines, tip.refreshed = {}, 0
			tip.AddLine = function(self, text) self.lines[#self.lines + 1] = text end
			tip.AddDoubleLine = function(self, left, right) self.lines[#self.lines + 1] = left .. " " .. right end
			tip.GetOwner = function(self) return self.owner end
			tip.GetPrimaryTooltipData = function(self) return self.infoList[1].tooltipData end
			tip.RefreshData = function(self)
				self.lines = {}
				self.refreshed = self.refreshed + 1
				renderPrices(self, self:GetPrimaryTooltipData())
			end
			tip.infoList = { { tooltipData = data } }
			tip:Show()
			return tip
		end
		local function joined(tip) return table.concat(tip.lines, "\n") end

		local shift = false
		IsShiftKeyDown = function() return shift end
		local risingData = makeData(99100) -- not in RecipeUsage!
		GameTooltip, ItemRefTooltip, ShoppingTooltip1 = makeTip(risingData), makeTip(risingData), makeTip(risingData)

		renderPrices(GameTooltip, risingData)
		assert(joined(GameTooltip):find(ns.L.AUCTION_TOOLTIP_PRICES_HEADER, 1, true), "price section shows header")
		assert(not joined(GameTooltip):find(ns.L.AUCTION_TREND_7D, 1, true), "trend hidden without Shift")

		shift = true
		onShift(nil, nil, "LCTRL")
		assert(GameTooltip.refreshed == 0 and ItemRefTooltip.refreshed == 0, "non-Shift modifiers do not rebuild")
		onShift(nil, nil, "LSHIFT")
		assert(GameTooltip.refreshed == 1 and joined(GameTooltip):find(ns.L.AUCTION_TREND_7D, 1, true)
			and joined(GameTooltip):find(ns.L.AUCTION_CORRIDOR_30D, 1, true),
			"pressing Shift live-refreshes GameTooltip with 7d/30d trend")
		assert(ItemRefTooltip.refreshed == 1 and joined(ItemRefTooltip):find(ns.L.AUCTION_TREND_7D, 1, true),
			"pressing Shift live-refreshes ItemRefTooltip as well")

		renderPrices(ShoppingTooltip1, risingData)
		assert(not joined(ShoppingTooltip1):find(ns.L.AUCTION_TREND_7D, 1, true), "comparison tooltip omits trend")

		-- Option toggle while Shift held immediately hides/restores
		ns.SetOption("Auction", "priceTrend", false)
		assert(not joined(GameTooltip):find(ns.L.AUCTION_TREND_7D, 1, true)
			and not joined(ItemRefTooltip):find(ns.L.AUCTION_TREND_7D, 1, true),
			"disabling priceTrend clears trend from open tooltips")
		ns.SetOption("Auction", "priceTrend", true)
		assert(joined(GameTooltip):find(ns.L.AUCTION_TREND_7D, 1, true)
			and joined(ItemRefTooltip):find(ns.L.AUCTION_TREND_7D, 1, true),
			"enabling priceTrend restores trend with Shift held")

		shift = false
		onShift(nil, nil, "RSHIFT")
		assert(not joined(GameTooltip):find(ns.L.AUCTION_TREND_7D, 1, true)
			and not joined(ItemRefTooltip):find(ns.L.AUCTION_TREND_7D, 1, true),
			"releasing Shift clears trend lines live")

		-- Enchant target tooltip guard
		local function child(parent)
			return { GetParent = function() return parent end, IsForbidden = function() return false end }
		end
		local formStub = child()
		local slotsStub = child(formStub)
		formStub.enchantSlot = child(slotsStub)
		GameTooltip.owner = child(formStub.enchantSlot)
		local before = GameTooltip.refreshed
		shift = true
		onShift(nil, nil, "LSHIFT")
		assert(GameTooltip.refreshed == before and not joined(GameTooltip):find(ns.L.AUCTION_TREND_7D, 1, true),
			"enchant target tooltip keeps native hint and skips Shift rebuild")
		GameTooltip.owner = nil

		-- Secret data ignored
		local secretData = makeData(99100)
		issecretvalue = function(v) return v == 99100 end
		issecrettable = function(v) return v == secretData end
		GameTooltip.infoList[1].tooltipData = secretData
		onShift(nil, nil, "LSHIFT")
		assert(GameTooltip.refreshed == before, "secret tooltip data never triggers rebuild")
		issecretvalue, issecrettable = savedSecrets, savedSecretTable
	end

	-- 4. Craft Profit Margin (Profession Window + Workshop)
	do
		ns.db.auctionPrices = {
			[5001] = { 100, now }, -- Copper Bar: 100c AH
			[5002] = { 80, now },  -- Flux: 80c AH (vendor is cheaper below!)
			[6001] = { 1000, now }, -- Output Sword: 1000c AH (net 950c)
			[6002] = { 200, now },  -- Loss item: 200c AH (net 190c)
		}
		auction.cdb.vendorBuyPrices = { [5002] = 50 } -- Vendor 50c beats 80c AH
		auction.db.craftProfit = true

		-- Complete profitable craft: 2*100 + 1*50 = 250c cost, 1000c gross, 950c net -> +700c (+280%)
		local gain = auction.EvaluateCraft({ [5001] = 2, [5002] = 1 }, 6001, 1, 1)
		assert(gain.costComplete and gain.materialCost == 250 and gain.ahGross == 1000 and gain.ahNet == 950
			and gain.profit == 700 and gain.marginPct == 280, "complete profitable craft math")
		local gainText = auction.FormatCraftSummary(gain)
		assert(gainText:find("250c", 1, true) and gainText:find("1000c", 1, true)
			and gainText:find("+700c", 1, true) and gainText:find("+280%%", 1, false)
			and gainText:find("33ff33", 1, true), "profitable summary formatting")

		-- Loss craft: 3*100 = 300c cost, 200c gross, 190c net -> -110c (-37%)
		local loss = auction.EvaluateCraft({ [5001] = 3 }, 6002, 1, 1)
		assert(loss.profit == -110 and loss.marginPct == -37, "loss craft math")
		local lossText = auction.FormatCraftSummary(loss)
		assert(lossText:find("110c", 1, true) and lossText:find("ff4d4d", 1, true), "loss summary in red")

		-- Partial reagent prices: 1 priced + 1 missing
		local partial = auction.EvaluateCraft({ [5001] = 2, [5999] = 1 }, 6001, 1, 1)
		assert(not partial.costComplete and partial.materialCost == 200 and partial.profit == nil
			and partial.missingReagents == 1, "partial reagents omit exact profit")
		local partialText = auction.FormatCraftSummary(partial)
		assert(partialText:find("~200c", 1, true) and partialText:find("1000c", 1, true)
			and not partialText:find(ns.L.AUCTION_PROFIT_GAIN:format(""), 1, true), "partial summary marks ~cost")

		-- 5% AH cut below 20c is 0c (matches WoW integer cut)
		ns.db.auctionPrices[6003] = { 15, now }
		local tiny = auction.EvaluateCraft({ [5002] = 1 }, 6003, 1, 1)
		assert(tiny.ahGross == 15 and tiny.ahNet == 15, "AH cut on 15c is 0c (net 15c)")
		assert(not ns.L.AUCTION_PROFIT_TOOLTIP_AH_NET:find("%%", 1, true), "net label has no double percent")

		-- No prices known at all -> nil summary
		local unknown = auction.EvaluateCraft({ [5999] = 2 }, 6999, 1, 1)
		assert(not unknown.hasAnyData and auction.FormatCraftSummary(unknown) == nil, "no known prices hides summary")

		-- Profession window UI integration
		Enum.TradeskillRecipeType = { Item = 1, Salvage = 2, Enchant = 3 }
		local tipLines = {}
		local tipOwner
		GameTooltip = NewFrame("GameTooltip")
		GameTooltip.SetOwner = function(_, o) tipOwner = o end
		GameTooltip.IsOwned = function(_, o) return tipOwner == o end
		GameTooltip.Hide = function() tipOwner = nil end
		GameTooltip.AddLine = function(_, t) tipLines[#tipLines + 1] = t end
		GameTooltip.AddDoubleLine = function(_, l, r) tipLines[#tipLines + 1] = l .. " = " .. r end
		C_Item.GetItemInfo = function(id)
			return ({ [5001] = "Copper Bar", [5002] = "Flux", [5999] = "Rare Gem" })[id]
		end

		local formChildren = {}
		CreateFrame = function(kind, name, parent)
			local f = savedCreateFrame(kind, name, parent)
			f.GetParent = function() return parent end
			f.SetSize = function(self, w, h) self.w, self.h = w, h end
			f.SetHeight = function(self, h) self.h = h end
			f.SetPoint = function(self, ...) self.anchor = { ... } end
			f.SetText = function(self, v) self.text = v end
			f.SetNumber = f.SetText
			f.GetText = function(self) return self.text end
			f.SetEnabled = function(self, v) self.enabled = v end
			f.SetChecked = function(self, v) self.checked = v end
			f.CreateFontString = function() return CreateFrame("FontString") end
			if parent then
				formChildren[parent] = formChildren[parent] or {}
				formChildren[parent][#formChildren[parent] + 1] = f
			end
			return f
		end
		hooksecurefunc = function(target, method, cb)
			local orig = target[method]
			target[method] = function(self, ...)
				orig(self, ...)
				cb(self, ...)
			end
		end

		local page = CreateFrame("Frame")
		local form = CreateFrame("Frame")
		page.SchematicForm = form
		form.TrackRecipeCheckbox = CreateFrame("CheckButton")
		form.TrackRecipeCheckbox:Show()
		form.isRecraft, form.isInspection = false, false
		local currentRecipe, currentSchematic
		form.GetRecipeInfo = function() return currentRecipe end
		form.GetCurrentRecipeLevel = function() return nil end
		form.GetTransaction = function() return nil end
		form.Init = function(self, info, sch)
			currentRecipe, currentSchematic = info, sch
			self.recipeSchematic = sch
		end
		ProfessionsFrame = { CraftingPage = page }
		Professions = { InLocalCraftingMode = function() return true end }
		ProfessionsUtil = { IsCraftingMinimized = function() return false end }

		auction.HookProfessionProfit()
		page:Show()
		form:Init({ recipeID = 7001, name = "Copper Sword" }, {
			recipeID = 7001,
			recipeType = Enum.TradeskillRecipeType.Item,
			outputItemID = 6001,
			quantityMin = 1,
			reagentSlotSchematics = {
				{ required = true, quantityRequired = 2, reagents = { { itemID = 5001 } } },
				{ required = true, quantityRequired = 1, reagents = { { itemID = 5002 } } },
			},
		})
		local bar = formChildren[form] and formChildren[form][1]
		assert(bar and bar:IsShown() and bar.text.text:find("+700c", 1, true) and bar.anchor[5] == 42,
			"profession window shows profit bar above TrackRecipeCheckbox")

		bar:GetScript("OnEnter")(bar)
		local tipText = table.concat(tipLines, "\n")
		assert(tipText:find("Copper Sword", 1, true) and tipText:find("Copper Bar", 1, true)
			and tipText:find("950c", 1, true) and tipText:find("+700c", 1, true),
			"hover tooltip shows reagent breakdown, net proceeds and profit")
		bar:GetScript("OnLeave")(bar)

		-- Non-item required slot prevents false complete profit
		form:Init({ recipeID = 7002, name = "Currency Craft" }, {
			recipeID = 7002,
			recipeType = Enum.TradeskillRecipeType.Item,
			outputItemID = 6001,
			quantityMin = 1,
			reagentSlotSchematics = {
				{ required = true, quantityRequired = 2, reagents = { { itemID = 5001 } } },
				{ required = true, quantityRequired = 1, reagents = { { currencyID = 99 } } },
			},
		})
		assert(bar:IsShown() and bar.eval and not bar.eval.costComplete and bar.eval.profit == nil,
			"unpriceable non-item required slot marks craft cost incomplete")

		-- Enchant recipe without outputItemID does not show workshop plural missing-output note
		form:Init({ recipeID = 7003, name = "Minor Enchant" }, {
			recipeID = 7003,
			recipeType = Enum.TradeskillRecipeType.Enchant,
			outputItemID = nil,
			quantityMin = 1,
			reagentSlotSchematics = {
				{ required = true, quantityRequired = 1, reagents = { { itemID = 5001 } } },
			},
		})
		tipLines = {}
		bar:GetScript("OnEnter")(bar)
		local encTip = table.concat(tipLines, "\n")
		assert(not encTip:find(ns.L.AUCTION_PROFIT_TOOLTIP_MISSING_OUTPUTS:format(1), 1, true),
			"single enchant tooltip omits workshop plural missing-output line")
		bar:GetScript("OnLeave")(bar)

		-- Restore Copper Sword for recraft/option tests
		form:Init({ recipeID = 7001, name = "Copper Sword" }, {
			recipeID = 7001,
			recipeType = Enum.TradeskillRecipeType.Item,
			outputItemID = 6001,
			quantityMin = 1,
			reagentSlotSchematics = {
				{ required = true, quantityRequired = 2, reagents = { { itemID = 5001 } } },
				{ required = true, quantityRequired = 1, reagents = { { itemID = 5002 } } },
			},
		})

		-- Recraft hides bar
		form.isRecraft = true
		auction.RefreshProfessionProfit()
		assert(not bar:IsShown(), "recraft hides profession profit bar")
		form.isRecraft = false
		auction.RefreshProfessionProfit()
		assert(bar:IsShown(), "normal craft restores bar")

		-- Option off hides bar
		ns.SetOption("Auction", "craftProfit", false)
		assert(not bar:IsShown(), "disabling craftProfit hides profession bar")
		ns.SetOption("Auction", "craftProfit", true)
		assert(bar:IsShown(), "re-enabling craftProfit restores profession bar")

		-- Workshop profit summary, legacy outputItemID backfill & per-recipe profit column
		date = os.date
		C_TradeSkillUI = {
			GetRecipeSchematic = function(id)
				if id == 7001 then
					return { recipeID = 7001, outputItemID = 6001 }
				end
			end,
		}
		bankView.GetCraftingStock = function() return { [0] = { [5001] = 2 } }, nil, nil end
		workshop.cdb.recipes = {
			["7001"] = {
				key = "7001", name = "Copper Sword", yield = 1, quantity = 2, -- legacy pin without outputItemID
				ingredients = { [5001] = 2, [5002] = 1 },
			},
		}
		workshop.Open()
		assert(workshop.cdb.recipes["7001"].outputItemID == 6001, "legacy workshop pin backfills outputItemID")
		local win = rawget(_G, "ForeverPlusWorkshop") or upvalue(workshop.Open, "window")
		assert(win and win.profit and win.profit:IsShown(), "workshop displays combined profit summary")
		-- 2 crafts -> 500c cost, 2000c gross, 1900c net -> +1400c (+280%); missing 2*5001 + 2*5002 = 300c to buy
		assert(win.profit.text:find("500c", 1, true) and win.profit.text:find("2000c", 1, true)
			and win.profit.text:find("+1400c", 1, true), "workshop summary matches pinned crafts")
		assert(win.recipes.rows[1].profit:IsShown() and win.recipes.rows[1].profit.text:find("+1400c", 1, true),
			"pinned recipe row displays net profit")
		tipLines = {}
		win.profitHover:GetScript("OnEnter")(win.profitHover)
		local wsTip = table.concat(tipLines, "\n")
		assert(wsTip:find("300c", 1, true) and wsTip:find(ns.L.AUCTION_PROFIT_TOOLTIP_MISSING_SHOP, 1, true),
			"workshop hover tooltip includes missing-reagent shopping cost")
		win.profitHover:GetScript("OnLeave")(win.profitHover)

		ns.SetOption("Auction", "craftProfit", false)
		assert(not win.profit:IsShown() and not win.recipes.rows[1].profit:IsShown(),
			"toggling craftProfit off hides workshop profit displays")
		ns.SetOption("Auction", "craftProfit", true)
		assert(win.profit:IsShown() and win.recipes.rows[1].profit:IsShown(),
			"toggling craftProfit on restores workshop profit displays")
		win:Hide()
	end

	-- 5. AH Sell & Buy panel corridor display
	do
		local savedAH = AuctionHouseFrame
		local savedExists, savedGetID = C_Item.DoesItemExist, C_Item.GetItemID
		local function stubHooks(target, method, fn)
			local orig = target[method]
			target[method] = function(...)
				local r1, r2 = orig(...)
				fn(...)
				return r1, r2
			end
		end
		hooksecurefunc = stubHooks

		ns.db.auctionPrices = {}
		auction.RecordPrice(ns.db.auctionPrices, 99300, 100, now - 12 * DAY)
		auction.RecordPrice(ns.db.auctionPrices, 99300, 120, now - 3 * DAY)
		auction.RecordPrice(ns.db.auctionPrices, 99300, 150, now)
		auction.db.priceTrend = true

		local shiftHeld = false
		IsShiftKeyDown = function() return shiftHeld end
		assert(auction.TrendPanelText(99300, now) == nil, "TrendPanelText hidden without Shift")
		shiftHeld = true
		local panelText = auction.TrendPanelText(99300, now)
		assert(panelText and panelText:find(ns.L.AUCTION_TREND_7D .. ":", 1, true)
			and panelText:find(ns.L.AUCTION_CORRIDOR_30D .. ":", 1, true),
			"TrendPanelText renders 7d trend and 30d corridor with Shift")
		assert(auction.TrendPanelText(99301, now) == nil, "TrendPanelText nil without history")

		local function trackStrings(frame)
			frame._fs = {}
			frame.CreateFontString = function()
				local fs = NewFrame("FontString")
				fs.SetText = function(self, t) self._text = t end
				frame._fs[#frame._fs + 1] = fs
				return fs
			end
			return frame
		end
		local function lastText(frame)
			return frame._fs and frame._fs[#frame._fs]
		end
		local function makeSellFrame()
			local f = trackStrings(NewFrame("Frame"))
			f.PostButton = NewFrame("Button", f)
			f.SetItem = function(self, loc) self._item = loc end
			f.GetItem = function(self) return self._item end
			f.GetUnitPrice = function() return 150 end
			f.GetPrice = function() return nil, 150 end
			f.UpdatePostState = function() end
			return f
		end
		local cSell, iSell = makeSellFrame(), makeSellFrame()
		local cBuy = NewFrame("Frame")
		cBuy.BuyDisplay = trackStrings(NewFrame("Frame", cBuy))
		cBuy.BuyDisplay.BuyButton = NewFrame("Button", cBuy.BuyDisplay)
		cBuy.SetItemIDAndPrice = function(self, id) self._itemID = id end
		cBuy.GetItemID = function(self) return self._itemID end
		local iBuy = trackStrings(NewFrame("Frame"))
		iBuy.BackButton = NewFrame("Button", iBuy)
		iBuy.ItemDisplay = NewFrame("Button", iBuy)
		iBuy.SetItemKey = function(self, key) self.itemKey = key end

		AuctionHouseFrame = {
			IsShown = function() return true end,
			CommoditiesSellFrame = cSell,
			ItemSellFrame = iSell,
			CommoditiesBuyFrame = cBuy,
			ItemBuyFrame = iBuy,
		}
		C_Item.DoesItemExist = function(loc) return type(loc) == "table" and loc.id ~= nil end
		C_Item.GetItemID = function(loc) return loc and loc.id end

		ns.AuctionPrivate.HookSellFrames()
		ns.AuctionPrivate.HookBuyFrames()

		-- Hidden without Shift
		shiftHeld = false
		cSell:SetItem({ id = 99300 })
		iSell:SetItem({ id = 99300 })
		cBuy:SetItemIDAndPrice(99300, 150)
		iBuy:SetItemKey({ itemID = 99300 })
		assert(lastText(cSell) == nil and lastText(iSell) == nil
			and lastText(cBuy.BuyDisplay) == nil and lastText(iBuy) == nil,
			"AH corridor panels stay hidden without Shift")

		-- Live toggle on Shift press / release
		shiftHeld = true
		auction.OnTrendShiftChanged(nil, nil, "LSHIFT")
		local csLabel, isLabel = lastText(cSell), lastText(iSell)
		local cbLabel, ibLabel = lastText(cBuy.BuyDisplay), lastText(iBuy)
		assert(csLabel and csLabel:IsShown() and csLabel._text:find(ns.L.AUCTION_TREND_7D, 1, true),
			"CommoditiesSellFrame shows price corridor with Shift")
		assert(isLabel and isLabel:IsShown() and isLabel._text:find(ns.L.AUCTION_CORRIDOR_30D, 1, true),
			"ItemSellFrame shows price corridor with Shift")
		assert(cbLabel and cbLabel:IsShown() and cbLabel._text:find(ns.L.AUCTION_TREND_7D, 1, true),
			"CommoditiesBuyFrame shows price corridor with Shift")
		assert(ibLabel and ibLabel:IsShown() and ibLabel._text:find(ns.L.AUCTION_CORRIDOR_30D, 1, true),
			"ItemBuyFrame shows price corridor with Shift")

		shiftHeld = false
		auction.OnTrendShiftChanged(nil, nil, "LALT")
		assert(csLabel:IsShown(), "non-Shift modifier does not toggle corridor")
		auction.OnTrendShiftChanged(nil, nil, "RSHIFT")
		assert(not csLabel:IsShown() and not isLabel:IsShown() and not cbLabel:IsShown() and not ibLabel:IsShown(),
			"releasing Shift hides all AH corridor panels live")
		shiftHeld = true
		auction.OnTrendShiftChanged(nil, nil, "LSHIFT")

		-- Option toggle hides and restores all 4 AH panels live while Shift is held
		ns.SetOption("Auction", "priceTrend", false)
		assert(not csLabel:IsShown() and not isLabel:IsShown() and not cbLabel:IsShown() and not ibLabel:IsShown(),
			"toggling priceTrend off hides all AH corridor panels")
		ns.SetOption("Auction", "priceTrend", true)
		assert(csLabel:IsShown() and isLabel:IsShown() and cbLabel:IsShown() and ibLabel:IsShown(),
			"toggling priceTrend on restores all AH corridor panels")

		-- Clearing or switching to item without history hides corridor
		cSell:SetItem(nil)
		cBuy:SetItemIDAndPrice(99301, 50)
		iBuy:SetItemKey({ itemID = 99301 })
		assert(not csLabel:IsShown() and not cbLabel:IsShown() and not ibLabel:IsShown(),
			"clearing item or missing history hides AH corridor panels")

		AuctionHouseFrame = savedAH
		C_Item.DoesItemExist, C_Item.GetItemID = savedExists, savedGetID
	end

	-- Restore environment
	ns.db.auctionPrices = savedPrices
	auction.cdb.vendorBuyPrices = savedVendor
	auction.cdb.crafted = savedCrafted
	GetMoneyString, time, IsShiftKeyDown = savedMoney, savedTime, savedShift
	issecretvalue, issecrettable = savedSecrets, savedSecretTable
	GameTooltip, ItemRefTooltip, ShoppingTooltip1 = savedGameTip, savedRefTip, savedShopTip
	Enum.TooltipDataType, Enum.TradeskillRecipeType = savedTooltipTypes, savedRecipeTypes
	ProfessionsFrame, Professions, ProfessionsUtil = savedProfFrame, savedProfessions, savedProfUtil
	C_TradeSkillUI, C_Item.GetItemInfo, bankView.GetCraftingStock = savedTradeSkill, savedItemInfo, savedStock
	hooksecurefunc, CreateFrame, date = savedHook, savedCreateFrame, savedDate
	_G.ForeverPlusWorkshop = savedWorkshopFrame
	auction.db.priceTrend, auction.db.craftProfit, auction.db.craftPrices = savedPriceTrend, savedCraftProfit, savedCraftPrices
	tooltipMod.db.shiftInfo, tooltipMod.db.recipeUsage = savedShiftInfo, savedRecipeUsage
	workshop.cdb.recipes = savedWorkshopRecipes
	print("auction trends and craft profit OK")
end)()
