-- Trainer previews in the spell book: one future rank per spell while Blizzard hides low ranks,
-- and the continuation page covers the spell views without reaching over the category tabs.
(function()
	local talents = ns:GetModule("Talents")
	local nextRanks = ns.TalentsPrivate.NextRanksOnly({
		{ name = "Frost", rank = "Rank 3", level = 20 }, { name = "Fire", level = 22 },
		{ name = "Frost", rank = "Rank 4", level = 26 }, { name = "Frost", rank = "Rank 1", level = 10, pet = true },
	})
	assert(#nextRanks == 3 and nextRanks[1].rank == "Rank 3" and nextRanks[2].name == "Fire" and nextRanks[3].pet,
		"one preview per spell: the next rank, pet spells apart")

	local savedBook, savedFrame, savedRegistry, savedKnown, savedLevel = C_SpellBook, CreateFrame, EventRegistry, IsPlayerSpell, UnitLevel
	local savedIndex, savedQueue = Enum.SpellBookSkillLineIndex, uv(talents.Update, "queueTrainerBook")
	local savedTrainer, savedColor = talents.db.trainer.MAGE, SPELLBOOK_FONT_COLOR
	Enum.SpellBookSkillLineIndex = { General = 1 }
	IsPlayerSpell = function() return false end
	UnitLevel = function() return 10 end
	SPELLBOOK_FONT_COLOR = { GetRGB = function() return 0.15, 0.1, 0.05 end }
	C_SpellBook = {
		GetNumSpellBookSkillLines = function() return 1 end,
		GetSpellBookSkillLineInfo = function() return { name = "Frost", itemIndexOffset = 0, numSpellBookItems = 0 } end,
		IsSpellKnown = function() return false end,
		GetCurrentLevelSpells = function() return {} end,
	}
	talents.db.trainer.MAGE = {
		{ name = "Frost", rank = "Rank 3", level = 20, line = "Frost" },
		{ name = "Frost", rank = "Rank 4", level = 26, line = "Frost" },
		{ name = "Blink", level = 30, line = "Frost" },
	}

	local frames, onPageChanged = {}, nil
	CreateFrame = function(kind, name, parent, template)
		local frame = savedFrame(kind, name, parent, template)
		frame.SetPoint = function(self, ...) self.testPoints[#self.testPoints + 1] = { ... } end
		frame.testPoints, frame.testTemplate = {}, template
		frames[#frames + 1] = frame
		return frame
	end
	EventRegistry = { RegisterCallback = function(_, _, fn) onPageChanged = fn end }
	local category = { skillLineIndex = 1, GetSpellBank = function() return Enum.SpellBookSpellBank.Player end }
	-- One row of two cells per page; the views begin 45 below the paged area, as in Blizzard's XML.
	local view = { GetWidth = function() return 220 end, GetHeight = function() return 60 end, GetTop = function() return 455 end }
	local pager = {
		ViewFrames = { view }, columnsPerRow = 2, viewsPerPage = 1, xPadding = 10, yPadding = 10,
		viewDataList = { {} }, GetFrameLevel = function() return 10 end, PagingControls = NewFrame("Frame"),
	}
	pager.PagingControls.GetCurrentPage = function() return 1 end
	pager.PagingControls.GetMaxPages = function() return 1 end
	local book = {
		PagedSpellsFrame = pager, IsVisible = function() return true end,
		GetActiveCategoryMixin = function() return category end, categoryMixins = { category },
		OnActiveCategoryChanged = function() end, HookScript = function() end,
	}
	uv(talents.OnLogin, "SetupSpellsBook")(book)
	local layer, cover = frames[1], frames[2]
	layer.GetTop = function() return 500 end
	local nextPage
	for _, frame in ipairs(frames) do
		if frame.testTemplate == "PagingControlsNextPageButtonTemplate" then nextPage = frame end
	end
	local function Shown()
		local names = {}
		for _, frame in ipairs(frames) do
			if frame.testTemplate == "SpellBookItemTemplate" and frame:IsShown() then
				names[#names + 1] = frame.fpTrainerEntry.name .. (frame.fpTrainerEntry.rank or "")
			end
		end
		table.sort(names)
		return table.concat(names, ",")
	end

	talents:Update()
	assert(Shown() == "FrostRank 3,FrostRank 4" and nextPage:IsShown(), "all ranks: each rank has a preview, " .. Shown())
	nextPage:GetScript("OnClick")()
	local top
	for _, point in ipairs(cover.testPoints) do
		if point[1] == "TOPLEFT" and point[2] == layer then top = point[5] end
	end
	assert(Shown() == "Blink" and top == -45, "the continuation cover starts at the spell views, below the category tabs")

	book.IsHidingLowRank = function() return true end
	onPageChanged()
	assert(Shown() == "Blink,FrostRank 3" and not nextPage:IsShown(),
		"low ranks hidden: like learned spells, only the next rank of a spell, " .. Shown())
	book.IsHidingLowRank = function() return false end
	onPageChanged()
	assert(Shown() == "FrostRank 3,FrostRank 4", "showing all ranks again brings the later rank back")

	C_SpellBook, CreateFrame, EventRegistry, IsPlayerSpell, UnitLevel = savedBook, savedFrame, savedRegistry, savedKnown, savedLevel
	Enum.SpellBookSkillLineIndex, talents.db.trainer.MAGE, SPELLBOOK_FONT_COLOR = savedIndex, savedTrainer, savedColor
	setuv(talents.Update, "queueTrainerBook", savedQueue)
	print("spellbook trainer ranks OK")
end)()
