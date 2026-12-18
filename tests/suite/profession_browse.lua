-- Tests for ProfessionBrowse: multi-profession capture, read-only browsing during active
-- smelting/crafting, live stock updates, filters, Workshop integration, shortcut anchoring,
-- extraTab crafting guard, secret values and options.
do
	local browse = ns:GetModule("ProfessionBrowse")
	local workshop = ns:GetModule("Workshop")
	local bankView = ns:GetModule("BankView")
	local auction = ns:GetModule("Auction")
	local P = ns.ProfessionBrowsePrivate
	local L = ns.L

	local listeners = uv(ns.RegisterEvent, "listeners")
	local playerListeners = uv(ns.RegisterPlayerEvent, "playerListeners")
	local function Fire(event, ...)
		local set = listeners[event]
		if set and set[browse] then
			set[browse](browse, event, ...)
		end
		local pset = playerListeners[event]
		if pset and pset[browse] then
			pset[browse](browse, event, ...)
		end
	end

	local savedProfs = browse.cdb.professions
	local savedEnabled = browse.db.enabled
	local savedWorkshopRecipes = workshop.cdb.recipes
	local savedWorkshopEnabled = workshop.db.enabled
	local savedBankSnapshot = bankView.cdb.snapshot
	local savedBrowseFrame = rawget(_G, "ForeverPlusProfessionBrowse")
	local savedWorkshopFrame = rawget(_G, "ForeverPlusWorkshop")
	local savedWindowUV = uv(browse.Open, "window")
	local savedShortcutUV = uv(P.OnOptionChangedUI, "shortcut")
	local savedPageUV = uv(P.InitUI, "craftingPage")

	local openSkill, tradeReady, tradeLinked, tradeGuild, tradeGuildMember, dataChanging, npcCrafting, runeforging =
		164, true, false, false, false, false, false, false
	local insertedLink
	local castingName, castingTradeskill, remainingRecasts = nil, false, 0
	local inCombat = false
	local apiCalls = { openTrade = 0, openRecipe = 0, closeTrade = 0, castSpell = 0, lastRecipe = nil, lastSkill = nil }
	local bagItems = { [2840] = 2, [2835] = 4, [2770] = 20, [2589] = 6 } -- Copper Bar, Rough Stone, Copper Ore, Linen Cloth
	local bankItems = { [2840] = 4 }
	local itemNames = {
		[2840] = "Kupferbarren", [2835] = "Rauer Stein", [2770] = "Kupfererz", [2589] = "Leinenstoff",
		[2844] = "Kupferarmschienen", [2862] = "Rauer Wetzstein", [1251] = "Leinenverband",
	}
	local recipesBySkill = {
		[164] = {
			ids = { 2660, 2663, 9991, 9992, 9993, 9994 },
			info = {
				[2660] = { recipeID = 2660, name = "Rauer Wetzstein", learned = true, categoryID = 10, relativeDifficulty = 0, canSkillUp = true, numSkillUps = 1, icon = 135248 },
				[2663] = { recipeID = 2663, name = "Kupferarmschienen", learned = true, categoryID = 11, relativeDifficulty = 1, canSkillUp = true, numSkillUps = 1, icon = 132606 },
				[9991] = { recipeID = 9991, name = "Ungelerntes Schwert", learned = false, categoryID = 11, relativeDifficulty = 0, canSkillUp = true },
				[9992] = { recipeID = 9992, name = "Recraft Test", learned = true, isRecraft = true, categoryID = 11 },
				[9993] = { recipeID = 9993, name = "Niedriger Rang", learned = true, nextRecipeID = 2660, categoryID = 10 },
				[9994] = { recipeID = 9994, name = "Sammeln", learned = true, isGatheringRecipe = true, categoryID = 10 },
			},
			schematics = {
				[2660] = { recipeID = 2660, icon = 135248, outputItemID = 2862, quantityMin = 1, quantityMax = 1, recipeType = 1,
					reagentSlotSchematics = { { required = true, quantityRequired = 1, reagents = { { itemID = 2835 } } } } },
				[2663] = { recipeID = 2663, icon = 132606, outputItemID = 2844, quantityMin = 1, quantityMax = 1, recipeType = 1,
					reagentSlotSchematics = { { required = true, quantityRequired = 4, reagents = { { itemID = 2840 } } } } },
			},
			categories = { [10] = { name = "Steine", uiOrder = 1 }, [11] = { name = "Rüstung", uiOrder = 2 } },
		},
		[186] = {
			ids = { 2657 },
			info = {
				[2657] = { recipeID = 2657, name = "Kupfer verhütten", learned = true, categoryID = 20, relativeDifficulty = 2, canSkillUp = true, numSkillUps = 1, icon = 135232 },
			},
			schematics = {
				[2657] = { recipeID = 2657, icon = 135232, outputItemID = 2840, quantityMin = 1, quantityMax = 1, recipeType = 1,
					reagentSlotSchematics = { { required = true, quantityRequired = 1, reagents = { { itemID = 2770 } } } } },
			},
			categories = { [20] = { name = "Verhütten", uiOrder = 1 } },
		},
		[129] = {
			ids = { 3275 },
			info = {
				[3275] = { recipeID = 3275, name = "Leinenverband", learned = true, categoryID = 30, relativeDifficulty = 3, canSkillUp = false, numSkillUps = 0, icon = 133685 },
			},
			schematics = {
				[3275] = { recipeID = 3275, icon = 133685, outputItemID = 1251, quantityMin = 1, quantityMax = 1, recipeType = 1,
					reagentSlotSchematics = { { required = true, quantityRequired = 1, reagents = { { itemID = 2589 } } } } },
			},
			categories = { [30] = { name = "Verbände", uiOrder = 1 } },
		},
		[40] = {
			ids = { 8681 },
			info = {
				[8681] = { recipeID = 8681, name = "Sofort wirkendes Gift", learned = true, categoryID = 40, relativeDifficulty = 1, canSkillUp = true, numSkillUps = 1, icon = 132273 },
			},
			schematics = {
				[8681] = { recipeID = 8681, icon = 132273, outputItemID = 6947, quantityMin = 1, quantityMax = 1, recipeType = 1,
					reagentSlotSchematics = { { required = true, quantityRequired = 1, reagents = { { itemID = 2589 } } } } },
			},
			categories = { [40] = { name = "Gifte", uiOrder = 1 } },
		},
	}

	local profSlots = {
		[1] = { name = "Bergbau", icon = 136248, rank = 65, maxRank = 75, numSpells = 1, offset = 0, skillLine = 186, mod = 0 },
		[2] = { name = "Schmiedekunst", icon = 136241, rank = 50, maxRank = 75, numSpells = 1, offset = 10, skillLine = 164, mod = 5 },
		[3] = { name = "Erste Hilfe", icon = 135966, rank = 40, maxRank = 75, numSpells = 1, offset = 20, skillLine = 129, mod = 0 },
		[4] = { name = "Angeln", icon = 136245, rank = 30, maxRank = 75, numSpells = 1, offset = 30, skillLine = 356, mod = 0 },
	}
	local spellSlots = {
		[1] = { spellID = 2575, itemType = 1, isPassive = false }, -- Mining (not crafting UI; Smelting 2656 is known separately)
		[11] = { spellID = 2018, itemType = 1, isPassive = false }, -- Blacksmithing
		[21] = { spellID = 3273, itemType = 1, isPassive = false }, -- First Aid
		[31] = { spellID = 7620, itemType = 1, isPassive = false }, -- Fishing (no crafting UI)
	}
	local craftingUI = { [2656] = true, [2018] = true, [3273] = true }
	local knownSpells = { [2656] = true, [2842] = true } -- Smelting + Poisons

	local profFrameShown = true
	local mockProfFrame = { IsShown = function() return profFrameShown end }
	local triedOn, tryOnActive = nil, false

	local savedSearch = ""
	local origCreateFrame = CreateFrame
	local function MockCreateFrame(kind, name, parent, template)
		local frame = origCreateFrame(kind, name, parent, template)
		frame.GetParent = function() return parent end
		frame.SetPoint = function(self, ...) self._anchor = { ... } end
		frame.ClearAllPoints = function(self) self._anchor = nil end
		frame.SetToplevel = function(self, v) self._toplevel = v end
		frame.Raise = function(self) self._raised = (rawget(self, "_raised") or 0) + 1 end
		frame.SetSize = function(self, w, h) self.w, self.h = w, h end
		frame.SetFrameStrata = function(self, strata) self._strata = strata end
		frame.GetFrameStrata = function(self) return self._strata end
		frame.SetFrameLevel = function(self, level) self._level = level end
		frame.GetFrameLevel = function(self) return rawget(self, "_level") or 1 end
		frame.SetText = function(self, value) self._text = value end
		frame.SetNumber = function(self, value) self._text = tostring(value) end
		frame.GetText = function(self) return self._text end
		frame.SetEnabled = function(self, enabled) self._enabled = enabled and true or false end
		frame.IsEnabled = function(self) return self._enabled ~= false end
		frame.SetChecked = function(self, checked) self._checked = checked and true or false end
		frame.GetChecked = function(self) return self._checked == true end
		frame.CreateFontString = function() return MockCreateFrame("FontString") end
		local attrs = {}
		frame.SetAttribute = function(_, key, value)
			attrs[key] = value
		end
		frame.GetAttribute = function(_, key)
			return attrs[key]
		end
		frame.Show = function(self)
			local was = self.shown
			self.shown = true
			if not was then
				local script = self:GetScript("OnShow")
				if script then script(self) end
			end
		end
		frame.Hide = function(self)
			if self.shown then
				self.shown = false
				local script = self:GetScript("OnHide")
				if script then script(self) end
			end
		end
		if template == "PortraitFrameTemplate" then
			frame.SetTitle = function(self, title) self._title = title end
			frame.GetTitle = function(self) return self._title end
		elseif template == "LargeSideTabButtonTemplate" then
			frame.w, frame.h = 56.5, 58.5
			frame.Icon = frame:CreateTexture()
			frame.SetFillToInterior = function() end
			frame.SetCustomOnMouseUpHandler = function(self, fn) self.clickTab = fn end
		elseif template == "SearchBoxTemplate" then
			frame.GetText = function() return savedSearch end
			frame.SetText = function(_, t) savedSearch = t or "" end
		elseif kind == "Button" then
			frame.SetMotionScriptsWhileDisabled = function() end
		end
		return frame
	end

	local mocks = {
		{ _G, "CreateFrame", MockCreateFrame },
		{ _G, "ProfessionsFrame", mockProfFrame },
		{ _G, "InCombatLockdown", function() return inCombat end },
		{ _G, "UnitCastingInfo", function(unit)
			if unit == "player" and castingName then
				return castingName, castingName, 135232, 0, 3000, castingTradeskill, "cast-1", false, 2657
			end
		end },
		{ _G, "GetProfessions", function() return 1, 2, 3, 4 end },
		{ _G, "GetProfessionInfo", function(i)
			local s = profSlots[i]
			if s then return s.name, s.icon, s.rank, s.maxRank, s.numSpells, s.offset, s.skillLine, s.mod end
		end },
		{ Enum, "TradeskillRelativeDifficulty", { Optimal = 0, Medium = 1, Easy = 2, Trivial = 3 } },
		{ Enum, "TradeskillRecipeType", { Item = 1, Enchant = 2, Salvage = 3, Gathering = 4 } },
		{ Enum, "SpellBookSpellBank", { Player = 0 } },
		{ C_SpellBook, "GetSpellBookItemInfo", function(slot) return spellSlots[slot] end },
		{ C_SpellBook, "IsSpellKnown", function(id) return knownSpells[id] == true end },
		{ C_SpellBook, "CastSpellBookItem", function() apiCalls.castSpell = apiCalls.castSpell + 1 end },
		{ C_TradeSkillUI, "IsTradeSkillReady", function() return tradeReady end },
		{ C_TradeSkillUI, "IsDataSourceChanging", function() return dataChanging end },
		{ C_TradeSkillUI, "IsTradeSkillLinked", function() return tradeLinked end },
		{ C_TradeSkillUI, "IsTradeSkillGuild", function() return tradeGuild end },
		{ C_TradeSkillUI, "IsTradeSkillGuildMember", function() return tradeGuildMember end },
		{ C_TradeSkillUI, "IsNPCCrafting", function() return npcCrafting end },
		{ C_TradeSkillUI, "IsRuneforging", function() return runeforging end },
		{ C_TradeSkillUI, "CanTradeSkillShowCraftingUI", function(id) return craftingUI[id] == true end },
		{ C_TradeSkillUI, "GetTradeSkillTexture", function(id) return id == 164 and 136241 or 136248 end },
		{ C_TradeSkillUI, "GetBaseProfessionInfo", function()
			if not openSkill then return { professionID = 0 } end
			if openSkill == 40 then
				return { professionID = 40, professionName = "Gifte", skillLevel = 80, maxSkillLevel = 150, skillModifier = 0 }
			end
			local p = openSkill == 164 and profSlots[2] or openSkill == 186 and profSlots[1] or profSlots[3]
			return { professionID = openSkill, professionName = p.name, skillLevel = p.rank, maxSkillLevel = p.maxRank, skillModifier = p.mod }
		end },
		{ C_TradeSkillUI, "GetAllRecipeIDs", function()
			local set = recipesBySkill[openSkill]
			return set and set.ids or {}
		end },
		{ C_TradeSkillUI, "GetRecipeInfo", function(id)
			local set = recipesBySkill[openSkill]
			return set and set.info[id]
		end },
		{ C_TradeSkillUI, "GetRecipeSchematic", function(id)
			local set = recipesBySkill[openSkill]
			return set and set.schematics[id]
		end },
		{ C_TradeSkillUI, "GetCategoryInfo", function(id)
			local set = recipesBySkill[openSkill]
			return set and set.categories[id]
		end },
		{ C_TradeSkillUI, "GetRemainingRecasts", function() return remainingRecasts end },
		{ C_TradeSkillUI, "OpenTradeSkill", function(id)
			apiCalls.openTrade = apiCalls.openTrade + 1
			apiCalls.lastSkill = id
			return true
		end },
		{ C_TradeSkillUI, "OpenRecipe", function(id)
			apiCalls.openRecipe = apiCalls.openRecipe + 1
			apiCalls.lastRecipe = id
		end },
		{ C_TradeSkillUI, "CloseTradeSkill", function() apiCalls.closeTrade = apiCalls.closeTrade + 1 end },
		{ C_Item, "GetItemInfo", function(id)
			local nm = itemNames[id]
			local link = nm and ("|cffffffff|Hitem:" .. id .. "::::::::::::|h[" .. nm .. "]|h|r") or nil
			return nm, link, 1, 1, 1, nil, nil, nil, nil, 134400
		end },
		{ _G, "ChatFrameUtil", { InsertLink = function(text) insertedLink = text return true end } },
		{ bankView, "GetCraftingStock", function() return { [0] = bagItems }, bankItems, 1700000000 end },
		{ ns, "TryOnRecipe", function(link) if not tryOnActive then return false end triedOn = link return true end },
		{ _G, "IsModifiedClick", function() return false end },
		{ _G, "IsShiftKeyDown", function() return false end },
	}

	WithMocks(mocks, function()
		browse.cdb.professions = {}
		browse.db.enabled = true
		browse:OnOptionChanged()

		-- 1. Capture learned recipes across multiple professions, skipping unlearned/recraft/lower-rank/gathering.
		openSkill = 164
		P.RunScan()
		local bs = browse.cdb.professions[164]
		assert(bs and #bs.recipes == 2, "Blacksmithing captures only the 2 valid highest-rank learned recipes")
		assert(bs.recipes[1].id == 2660 and bs.recipes[2].id == 2663, "recipes are ordered by categoryOrder then name")

		-- External profession windows (linked/guild/guildMember/dataChanging) must not overwrite the cache.
		tradeLinked = true
		recipesBySkill[164].ids = { 2660 }
		P.RunScan(true)
		assert(#browse.cdb.professions[164].recipes == 2, "linked profession does not overwrite own cache")
		tradeLinked, tradeGuildMember = false, true
		P.RunScan(true)
		assert(#browse.cdb.professions[164].recipes == 2, "guild member profession does not overwrite own cache")
		tradeGuildMember, dataChanging = false, true
		P.RunScan(true)
		assert(#browse.cdb.professions[164].recipes == 2, "changing data source does not overwrite own cache")
		dataChanging = false
		recipesBySkill[164].ids = {}
		P.RunScan(true)
		assert(#browse.cdb.professions[164].recipes == 2, "temporary empty GetAllRecipeIDs does not wipe cached recipes")
		recipesBySkill[164].ids = { 2660, 2663, 9991, 9992, 9993, 9994 }

		-- Required reagent slot with invalid/0 quantityRequired marks unknownReagent.
		local badRecipe = P.CaptureRecipe(2660, {})
		assert(badRecipe and not badRecipe.unknownReagent, "valid required reagent has unknownReagent nil")
		recipesBySkill[164].schematics[2660].reagentSlotSchematics[1].quantityRequired = 0
		local unknownReq = P.CaptureRecipe(2660, {})
		recipesBySkill[164].schematics[2660].reagentSlotSchematics[1].quantityRequired = 1
		assert(unknownReq and unknownReq.unknownReagent and P.BuildWorkshopRecipe(unknownReq) == nil,
			"required slot with 0/missing quantity marks unknownReagent and blocks Workshop conversion")

		openSkill = 186
		P.RunScan(true)
		assert(browse.cdb.professions[186] and #browse.cdb.professions[186].recipes == 1, "Smelting (Mining 186) is captured")

		openSkill = 129
		P.RunScan(true)
		assert(browse.cdb.professions[129] and #browse.cdb.professions[129].recipes == 1, "First Aid (129) is captured")

		-- Spell-based profession outside GetProfessions() (Poisons 40): captured via RunScan, auto-assigned openSpellID, survives Prune.
		openSkill = 40
		P.RunScan(true)
		assert(browse.cdb.professions[40] and browse.cdb.professions[40].openSpellID == 2842,
			"Poisons capture automatically resolves openSpellID 2842")

		-- Prune unlearned professions while keeping known spell-based professions, and never wipe when GetProfessionInfo returns nil.
		browse.cdb.professions[171] = { skillLineID = 171, name = "Alchemie", recipes = {} }
		WithMocks({ { _G, "GetProfessionInfo", function() return nil end } }, function()
			P.PruneUnlearned()
		end)
		assert(browse.cdb.professions[171] ~= nil, "empty GetProfessionInfo does not wipe saved professions")
		Fire("SKILL_LINES_CHANGED")
		assert(browse.cdb.professions[171] == nil, "unlearned profession is pruned")
		assert(browse.cdb.professions[40] ~= nil, "known spell-based profession survives prune")
		knownSpells[2842] = false
		Fire("SKILL_LINES_CHANGED")
		assert(browse.cdb.professions[40] == nil, "unknown spell-based profession is pruned cleanly")

		-- ListProfessions includes Mining (via Smelting 2656), Blacksmithing and First Aid, excluding Fishing (no crafting UI).
		local list = P.ListProfessions()
		assert(#list == 3 and list[1].skillLineID == 186 and list[2].skillLineID == 164 and list[3].skillLineID == 129,
			"ListProfessions lists all crafting/smelting professions in slot order without Fishing")

		-- 2. Open while actively smelting copper (186): auto-selects Blacksmithing (164) and NEVER calls TradeSkill switch APIs.
		openSkill = 186
		castingName, castingTradeskill, remainingRecasts = "Kupfer verhütten", true, 14
		browse.Open()
		local win = _G.ForeverPlusProfessionBrowse
		assert(win and win:IsShown(), "ProfessionBrowse window opens")
		assert(win:GetTitle():find("Schmiedekunst", 1, true), "defaults to another profession (Blacksmithing) while Smelting is open")
		assert(not win.switchBtn:IsEnabled(), "switch button is locked while smelting is active")
		assert(win.status:GetText():find("Kupfer verhütten", 1, true) and win.status:GetText():find("15", 1, true),
			"status bar shows running craft name and total remaining count")
		assert(not P.SwitchToProfession(164, 2663), "SwitchToProfession refuses to switch while crafting")

		-- Brief inter-cast gap: UnitCastingInfo nil, remainingRecasts still > 0 -> still locked with remembered craft name.
		castingName, castingTradeskill, remainingRecasts = nil, false, 13
		Fire("UNIT_SPELLCAST_SUCCEEDED", "player")
		assert(not win.switchBtn:IsEnabled() and win.status:GetText():find("Kupfer verhütten", 1, true),
			"inter-cast recast gap keeps switch locked and remembers active craft name")

		-- Switch tabs freely across all professions (First Aid -> Smelting -> Blacksmithing) while smelting runs.
		win.tabs[3]:clickTab("LeftButton", true)
		assert(win:GetTitle():find("Erste Hilfe", 1, true), "clicking First Aid tab switches read-only view")
		win.tabs[1]:clickTab("LeftButton", true)
		assert(win:GetTitle():find("Bergbau", 1, true), "clicking Mining/Smelting tab switches read-only view")
		win.tabs[2]:clickTab("LeftButton", true)
		assert(win:GetTitle():find("Schmiedekunst", 1, true), "clicking Blacksmithing tab switches read-only view")

		-- 3. Live bag update while smelting: Copper Bars increase from 2 -> 6 (+4 Bank = 10 -> 2 craftable bracers).
		assert(win.list.rows[1].w == win.list.w, "recipe list rows match scroll width so arrows are not clipped")
		assert(win.tabs[2] and win.tabs[2]._anchor and win.tabs[2]._anchor[5] == -60 - 60.5,
			"non-integer side tab atlas size is preserved for tab spacing")
		win.list.rows[4]:GetScript("OnClick")(win.list.rows[4]) -- select Kupferarmschienen (row 4: cat1, rec1, cat2, rec2)
		assert(win.recipeTitle:GetText():find("Kupferarmschienen", 1, true), "clicking recipe selects it in detail pane")
		assert(win.recipeMeta:GetText():find("1", 1, true), "initial stock (2 bags + 4 bank = 6) allows 1 Copper Bracers")
		bagItems[2840] = 6
		Fire("BAG_UPDATE_DELAYED")
		assert(win.recipeMeta:GetText():find("2", 1, true), "live BAG_UPDATE_DELAYED raises craftable count to 2 as copper bars smelt")

		-- Search by reagent name ("Kupferbarren") and filter toggles.
		savedSearch = "kupferbarren"
		win.search:GetScript("OnTextChanged")(win.search)
		assert(win.list.rows[2]:IsShown() and win.list.rows[2].recipe.id == 2663 and not win.list.rows[3]:IsShown(),
			"search matches reagent item name")
		savedSearch = ""
		win.search:GetScript("OnTextChanged")(win.search)

		-- Collapse category 1 and verify its recipe hides, then expand again.
		win.list.rows[1]:GetScript("OnClick")(win.list.rows[1])
		assert(win.list.rows[2].kind == "category", "collapsing first category hides its recipes")
		win.list.rows[1]:GetScript("OnClick")(win.list.rows[1])

		-- Filter: SkillUp hides trivial First Aid recipe, Makeable keeps craftable ones.
		win.tabs[3]:clickTab("LeftButton", true)
		win.filterSkillUp:SetChecked(true)
		win.filterSkillUp:GetScript("OnClick")(win.filterSkillUp)
		assert(win.listEmpty:IsShown(), "skill-up filter hides trivial recipes")
		win.filterSkillUp:SetChecked(false)
		win.filterSkillUp:GetScript("OnClick")(win.filterSkillUp)
		win.tabs[2]:clickTab("LeftButton", true)

		-- Ctrl+click tries on recipe output without changing selection, then normal click selects Kupferarmschienen.
		triedOn, tryOnActive = nil, true
		win.list.rows[4]:GetScript("OnClick")(win.list.rows[4])
		tryOnActive = false
		assert(triedOn == "item:2844", "Ctrl/TryOnRecipe triggers on recipe click when enabled")
		win.list.rows[4]:GetScript("OnClick")(win.list.rows[4])
		assert(win.recipeTitle:GetText():find("Kupferarmschienen", 1, true), "normal click selects Kupferarmschienen")

		-- Shift+click inserts real item hyperlink via ChatFrameUtil.InsertLink (never raw "item:2844").
		insertedLink = nil
		WithMocks({ { _G, "IsModifiedClick", function(which) return which == "CHATLINK" end } }, function()
			win.list.rows[4]:GetScript("OnClick")(win.list.rows[4])
		end)
		assert(insertedLink and insertedLink:find("|Hitem:2844", 1, true),
			"Shift+click inserts real item hyperlink via ChatFrameUtil.InsertLink")

		-- Pin selected recipe directly into Workshop while smelting continues.
		workshop.cdb.recipes = {}
		workshop.db.enabled = true
		win.pinBtn:GetScript("OnClick")(win.pinBtn)
		local wsWin = rawget(_G, "ForeverPlusWorkshop") or uv(workshop.Open, "window")
		assert(wsWin and wsWin:IsShown() and wsWin.selected:GetText() == "Kupferarmschienen",
			"pin button opens Workshop pre-filled with the browsed recipe")
		wsWin.apply:GetScript("OnClick")(wsWin.apply)
		assert(workshop.cdb.recipes["2663"] and workshop.cdb.recipes["2663"].ingredients[2840] == 4,
			"Workshop saves the recipe pinned from ProfessionBrowse")
		wsWin:Hide()

		-- Verify zero TradeSkill mutations happened throughout the entire smelting session!
		assert(apiCalls.openTrade == 0 and apiCalls.openRecipe == 0 and apiCalls.closeTrade == 0 and apiCalls.castSpell == 0,
			"read-only browsing never touches C_TradeSkillUI or casts a spell while crafting")

		-- 4. Smelting finishes -> switch button unlocks, combat locks it again, out of combat opens recipe.
		remainingRecasts = 0
		Fire("UPDATE_TRADESKILL_CAST_STOPPED", false)
		assert(win.switchBtn:IsEnabled() and win.status:GetText() == L.PROFBROWSE_STATUS_DONE,
			"finishing the craft unlocks the switch button and updates the status line")
		inCombat = true
		Fire("PLAYER_REGEN_DISABLED")
		assert(not win.switchBtn:IsEnabled() and not P.SwitchToProfession(164, 2663),
			"combat lockdown disables switching")
		inCombat = false
		Fire("PLAYER_REGEN_ENABLED")
		assert(win.switchBtn:IsEnabled(), "leaving combat re-enables switching")
		win.switchBtn:GetScript("OnClick")(win.switchBtn)
		assert(apiCalls.openRecipe == 1 and apiCalls.lastRecipe == 2663,
			"clicking switch when idle calls C_TradeSkillUI.OpenRecipe for the selected recipe")

		-- 5. Slash command, closing and option toggle cleanly stop watches.
		win:Hide()
		assert(not (listeners.BAG_UPDATE_DELAYED and listeners.BAG_UPDATE_DELAYED[browse]),
			"hiding window unregisters BAG_UPDATE_DELAYED watch")
		assert(not (playerListeners.UNIT_SPELLCAST_START and playerListeners.UNIT_SPELLCAST_START[browse]),
			"hiding window unregisters player spellcast watch")
		SlashCmdList.FOREVERPLUS("berufe")
		assert(win:IsShown(), "/fp berufe opens ProfessionBrowse")

		-- 6. Secret values from UnitCastingInfo / TradeSkill APIs must not throw.
		WithMocks({
			{ _G, "UnitCastingInfo", function()
				return "SECRET_SENTINEL", "SECRET_SENTINEL", "SECRET_SENTINEL", 0, 3000, true
			end },
			{ ns, "Secret", function(v) return v == "SECRET_SENTINEL" end },
		}, function()
			local craft = P.GetActiveCraft()
			assert(craft.active and craft.name == nil, "secret cast name is ignored safely while isTradeskill stays readable")
		end)
		castingName, castingTradeskill = nil, false

		-- 7. extraTab guard: when crafting is active, clicking a crafting extraTab opens ProfessionBrowse instead of casting.
		local plan = ns:GetModule("ProfessionPlan")
		local createTab = uv(uv(plan.OnLogin, "RefreshProfessionTabs"), "CreateProfessionTab")
		local extraTab = createTab(mockProfFrame)
		extraTab.skillLine, extraTab.opensCrafting = 186, true
		extraTab:SetAttribute("spell", 2656)
		WithMocks({
			{ _G, "Professions", {
				InLocalCraftingMode = function() return true end,
				IsSelectedProfession = function() return false end,
			} },
		}, function()
			castingName, castingTradeskill, remainingRecasts = "Kupferarmschienen", true, 5
			win:Hide()
			extraTab:GetScript("PreClick")(extraTab)
			assert(extraTab:GetAttribute("type") == nil and win:IsShown() and win:GetTitle():find("Bergbau", 1, true),
				"extraTab prevents spellcast and opens ProfessionBrowse during active crafting")
			castingName, castingTradeskill, remainingRecasts = nil, false, 0
			extraTab:GetScript("PreClick")(extraTab)
			assert(extraTab:GetAttribute("type") == "spell",
				"extraTab casts spell normally when no craft is running")
		end)

		-- 8. Shortcut visibility even when LinkButton/RankBar are hidden (Smelting & minimized) + option disable hides window.
		local mockRankBar = CreateFrame("Frame")
		local mockLink = CreateFrame("Button")
		mockLink:Hide()
		local mockPage = CreateFrame("Frame")
		mockPage.LinkButton, mockPage.RankBar = mockLink, mockRankBar
		local origProfFrame = ProfessionsFrame
		ProfessionsFrame = { CraftingPage = mockPage, IsShown = function() return true end }
		P.InitUI()
		local shortcutBtn = uv(P.OnOptionChangedUI, "shortcut")
		assert(shortcutBtn and shortcutBtn:IsShown() and shortcutBtn._anchor and shortcutBtn._anchor[2] == mockRankBar,
			"shortcut stays visible and anchors to RankBar on Smelting when LinkButton is hidden")
		assert(shortcutBtn:GetFrameStrata() == "HIGH" and shortcutBtn:GetFrameLevel() > mockRankBar:GetFrameLevel(),
			"shortcut sits above HIGH-strata RankBar on Smelting")
		mockRankBar:Hide()
		mockPage:GetScript("OnShow")(mockPage)
		assert(shortcutBtn._anchor and shortcutBtn._anchor[2] == mockPage,
			"shortcut falls back to CraftingPage TOPRIGHT when both LinkButton and RankBar are hidden")
		ProfessionsFrame = origProfFrame

		-- 9. Switching when Blizzard_Professions is unloaded calls ProfessionsFrame_LoadUI first.
		local loadUICalls = 0
		WithMocks({
			{ _G, "ProfessionsFrame", false },
			{ _G, "ProfessionsFrame_LoadUI", function() loadUICalls = loadUICalls + 1 end },
		}, function()
			assert(P.SwitchToProfession(164, 2663) and loadUICalls == 1,
				"SwitchToProfession loads Blizzard_Professions before opening a recipe")
		end)

		-- 10. skillModifier change triggers a non-forced rescan even with unchanged rank and recipe count.
		openSkill = 164
		P.RunScan(true)
		assert(browse.cdb.professions[164].skillModifier == 5, "initial skillModifier is saved")
		profSlots[2].mod = 10
		P.RunScan(false)
		assert(browse.cdb.professions[164].skillModifier == 10, "updated skillModifier triggers rescan")
		profSlots[2].mod = 5

		ns.SetOption("ProfessionBrowse", "enabled", false)
		assert(not win:IsShown() and not shortcutBtn:IsShown(), "disabling option hides window and shortcut")
		ns.SetOption("ProfessionBrowse", "enabled", true)
		assert(shortcutBtn:IsShown(), "re-enabling option shows shortcut again")
		assert(auction ~= nil, "auction module stays intact")
	end)

	setuv(browse.Open, "window", savedWindowUV)
	setuv(P.OnOptionChangedUI, "shortcut", savedShortcutUV)
	setuv(P.InitUI, "craftingPage", savedPageUV)
	browse.cdb.professions = savedProfs
	browse.db.enabled = savedEnabled
	browse:OnOptionChanged()
	workshop.cdb.recipes = savedWorkshopRecipes
	workshop.db.enabled = savedWorkshopEnabled
	bankView.cdb.snapshot = savedBankSnapshot
	_G.ForeverPlusProfessionBrowse = savedBrowseFrame
	_G.ForeverPlusWorkshop = savedWorkshopFrame
	print("profession browse OK")
end
