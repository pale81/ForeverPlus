-- Movie Mode: compass, quest line, loot lines, and the pieces switching with the options.
(function()
	local movie = ns:GetModule("MovieMode")
	local pi = math.pi
	assert(movie.CompassX(0, 200) == 0, "straight ahead is the middle of the compass")
	assert(movie.CompassX(pi / 4, 200) == -100, "a quarter to the left (the game counts counter-clockwise) is left")
	assert(movie.CompassX(-pi / 2, 200) == 200, "a right angle to the right is the right end")
	assert(movie.CompassX(pi, 200) == nil and movie.CompassX(3 * pi / 4, 200) == nil, "behind is not on the compass")
	assert(math.abs(movie.CompassX(2 * pi - 0.1, 200) - 0.1 / (pi / 2) * 200) < 1e-9, "angles wrap around")

	assert(movie.TextWidth(120, 200, 360) == 200 and movie.TextWidth(500, 20, 360) == 360,
		"the quest line's shadow is as wide as its wider line, at most the limit")
	assert(movie.TextWidth(nil, 80, 360) == 360, "an unreadable width counts as the limit")
	-- The map's symbols on the compass: chosen kinds, near, in front, nearest first.
	local symbols = {
		{ kind = "inn", atlas = "a", x = 0.5, y = 0.4 },       -- 100 yd ahead (north)
		{ kind = "inn", atlas = "a", x = 0.5, y = 0.45 },      -- 50 yd ahead
		{ kind = "flight", atlas = "a", x = 0.5, y = 0.3 },    -- not chosen
		{ kind = "inn", atlas = "a", x = 0.5, y = 0.6 },       -- behind
		{ kind = "inn", atlas = "a", x = 0.5, y = 0.0 },       -- 500 yd: too far
		{ kind = "inn", hover = true, x = 0.5, y = 0.45 },     -- an area, no symbol
	}
	local found = movie.CompassSymbols(symbols, { inn = true }, 0.5, 0.5, 1000, 1000, 0, 200, 300, 24)
	assert(#found == 2 and math.abs(found[1].distance - 50) < 1e-6 and math.abs(found[2].distance - 100) < 1e-6
		and math.abs(found[1].x) < 1e-6,
		"only chosen kinds near and in front, the nearest first")
	assert(#movie.CompassSymbols(symbols, { inn = true }, 0.5, 0.5, 1000, 1000, 0, 200, 300, 1) == 1, "at most max")
	assert(movie.SymbolAlpha(0, 300) == 1 and movie.SymbolAlpha(300, 300) < 0.4, "far symbols fade")
	local title, line = movie.ObjectiveLine("Die Jagd", {
		{ text = "Wölfe getötet: 5/5", finished = true }, { text = "Bärenfell: 1/3", finished = false } })
	assert(title == "Die Jagd" and line == "Bärenfell: 1/3", "the line is the first objective not done")
	title, line = movie.ObjectiveLine("Die Jagd", { { text = "Wölfe getötet: 5/5", finished = true } })
	assert(line == nil, "all done: no objective")

	local savedSelf, savedMultiple = LOOT_ITEM_SELF, LOOT_ITEM_SELF_MULTIPLE
	LOOT_ITEM_SELF, LOOT_ITEM_SELF_MULTIPLE = "Ihr erhaltet Beute: %s.", "Ihr erhaltet Beute: %sx%d."
	assert(movie.OwnLoot("Ihr erhaltet Beute: [Leinenstoff].") == "[Leinenstoff]", "own loot: the item")
	assert(movie.OwnLoot("Ihr erhaltet Beute: [Leinenstoff]x3.") == "[Leinenstoff] \195\1513", "own loot with a count")
	assert(movie.OwnLoot("Thrall erhält Beute: [Leinenstoff].") == nil, "others' loot is no notice")
	LOOT_ITEM_SELF, LOOT_ITEM_SELF_MULTIPLE = savedSelf, savedMultiple

	-- Switched on: the pieces are made and shown, the game's frames fade; off: all back.
	local saved = {}
	for key, value in pairs(movie.db) do saved[key] = value end
	local player = PlayerFrame or CreateFrame("Frame", "PlayerFrame")
	player:SetAlpha(1)
	Minimap:Show()
	BuffFrame = BuffFrame or CreateFrame("Frame", "BuffFrame")
	GameTooltip = GameTooltip or CreateFrame("Frame", "GameTooltip")
	BuffFrame:SetAlpha(1)
	GameTooltip.NineSlice:SetAlpha(1)
	movie.db.enabled = true
	movie:Apply()
	assert(player:GetAlpha() == 0 and not Minimap:IsShown(), "the game's frames and the minimap step back")
	assert(ForeverPlusMovieMode:IsShown(), "the movie's pieces stand on the world frame")
	movie.Notice("[Leinenstoff]")
	assert(BuffFrame:GetAlpha() == 0, "calm: the buffs fade")
	assert(GameTooltip.NineSlice:GetAlpha() == 0 and movie.TooltipBare(), "the tooltip loses its box, no quality frame")
	movie.db.enabled = false
	movie:Apply()
	assert(player:GetAlpha() == 1 and Minimap:IsShown() and not ForeverPlusMovieMode:IsShown(), "off: all as before")
	assert(BuffFrame:GetAlpha() == 1 and GameTooltip.NineSlice:GetAlpha() == 1 and not movie.TooltipBare(),
		"buffs, tooltip box and quality frame come back")
	for key, value in pairs(saved) do movie.db[key] = value end
	movie:Apply()
	print("movie mode OK")
end)()
