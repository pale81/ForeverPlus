-- Talent plan summary: only what always applies is added up. The texts are the client's own (Spell, locale deDE,
-- build 1.60.1.71309, at the highest rank; English: talent_scan of the game's tooltips, build 1.60.1.70790).
(function()
	local Summary = ns.TalentSummary
	local function Parsed(text, german)
		local found, more = Summary.Parse(text, german)
		local parts = {}
		for _, bonus in ipairs(found) do
			parts[#parts + 1] = bonus[1] .. "=" .. bonus[2] .. (bonus.source and "*" .. bonus.source[1] or "")
		end
		return table.concat(parts, " ") .. (more and " +" or "")
	end
	local function Check(expected, german, text)
		local got = Parsed(text, german)
		assert(got == expected, ("%s\n  expected: %s\n  got: %s"):format(text, expected, got))
	end

	-- always active
	Check("stamina=10", true, "Erhöht Eure Ausdauer um 10%.")
	Check("dodge=6", true, "Erhöht Eure Ausweichchance um zusätzliche 6%.")
	Check("crit=5", true, "Erhöht die kritische Trefferchance aller Eurer Angriffe und Zauber um 5%.")
	Check("intellect=10", true, "Erhöht Eure gesamte Intelligenz um 10%.")
	Check("defense=20", true, "Erhöht Eure Verteidigungsfertigkeit um 20.")
	Check("hit=5 threat=-20", true, "Erhöht Eure Trefferchance um 5% und verringert jegliche von Euch erzeugte Bedrohung um 20%.")
	Check("spelldamage=3 crit=3", true, "Erhöht den Schaden Eurer Zauber um 3% und Eure kritische Trefferchance um 3%.")
	Check("regen=50", true, "Ermöglicht, dass 50% Eurer Manaregeneration während des Zauberwirkens weiterlaufen.")
	Check("attackpower=100*INT", true, "Erhöht Eure Angriffskraft um einen Betrag, der 100% Eurer Intelligenz entspricht.")
	Check("spellpower=30*INT", true, "Erhöht Euren Zauberschaden und Eure Heilung um einen Betrag, der bis zu 30% Eurer Intelligenz entspricht.")
	Check("healbonus=25*SPI spellbonus=8*SPI", true, "Erhöht Eure Zauberheilung um einen Betrag, der bis zu 25% Eurer gesamten Willenskraft entspricht und Euren Zauberschaden um einen Betrag, der bis zu 8% Eurer gesamten Willenskraft entspricht.")
	Check("movement=15", true, "Erhöht normale Bewegungsgeschwindigkeit und Bewegungsgeschwindigkeit beim Reiten um 15%. Ergänzt sich nicht mit anderen Effekten, die die Bewegungsgeschwindigkeit erhöhen.")
	-- only a part is always active
	Check("hit=5 +", true, "Verringert die Manakosten Eurer Heilzauber um 5% und erhöht Eure Trefferchance um 5%.")
	Check("damage=10 +", true, "Verringert die Zauberzeit Eurer Zauber 'Heilende Berührung' und 'Wildwuchs' um 0,5 Sek. und erhöht sämtlichen verursachten Schaden um 10%.")
	Check("health=4 +", true, "Verringert die Abklingzeit Eures Zaubers 'Reinkarnation' um 20 Min., erhöht Eure maximale Gesundheit um 4% und erhöht die Menge Gesundheit und Mana, mit der Ihr reinkarniert, um zusätzliche 20%.")
	Check("dodge=4 +", true, "Erhöht Eure Bewegungsgeschwindigkeit um 30%, während Ihr in Katzengestalt seid, und erhöht Eure Ausweichchance um 4%.")
	Check("dodge=5 +", true, "Erhöht Eure Ausweichchance um 5% und gewährt Euch eine Chance von 100%, jedes Mal 5 Wut zu erzeugen, wenn Ihr ausweicht.")
	Check("intellect=10 +", true, "Erhöht Eure Intelligenz um 10%. Zusätzlich ist in Bärengestalt oder Terrorbärengestakt Eure Ausdauer um 20% erhöht und in Katzengestalt Eure Stärke um 10% erhöht.")
	-- what the old sum counted wrongly: crit, health, Mana cost, Mana regeneration, damage, attack power, threat
	for _, text in ipairs({
		"Erhöht Euer Angriffstempo für die nächsten 3 Hiebe nach einem kritischen Treffer im Nahkampf um 30%.",
		"Erhöht die Gesundheit Eures Totems der Steinklaue um 50% und den Radius Eures Totems der Erdbindung um 20%.",
		"Gewährt Euch eine Chance von 10%, einen Freizauberzustand zu erhalten, nachdem Ihr einen Feuer-, Frost- oder Naturschadenszauber wirkt. Der Freizauberzustand verringert die Manakosten Eures nächsten Schadenszaubers um 100%.",
		"Beim Einsatz von 'Sturmschlag' habt Ihr eine Chance von 100%, 15 Sek. lang beim Wirken von Zaubern 50% Manaregeneration zu erhalten. Zudem besteht eine Chance von 100%, die Abklingzeit von 'Sturmschlag' zurückzusetzen, wenn Ihr ausweicht oder pariert.",
		"Erhöht den verursachten Schaden von 'Blitzschlag', 'Kettenblitzschlag' und 'Erdschock' um 5%.",
		"Erhöht den Bonus auf Nahkampfangriffskraft durch 'Waffe des Felsbeißers' um 20%, den Effekt von 'Waffe des Windzorns' um 40% und erhöht den Schaden durch Eure 'Waffe der Flammenzunge' und 'Waffe des Frostbrands' um 15%.",
		"Gewährt Euch eine Chance, gegnerische Nahkampfangriffe zu parieren. Verringert außerdem jegliche erzeugte Bedrohung Eurer Angriffe um 30%, während 'Waffe des Felsbeißers' nicht aktiv ist, und erhöht jegliche erzeugte Bedrohung um 30%, während 'Waffe des Felsbeißers' aktiv ist.",
		"Erhöht den körperlichen und Heiligschaden, den Ihr verursacht, um 6% und verringert jegliche von Euch erzeugte Bedrohung um 20%, wenn Ihr eine zweihändige Nahkampfwaffe ausgerüstet habt.",
		"Erhöht Euren gesamten verursachten Schaden um 10%, während ein Schild ausgerüstet ist.",
		"Erhöht Euer Angriffstempo 25 Sek. lang um 30%.",
	}) do
		Check(" +", true, text)
	end
	-- a condition at the end may be meant for both bonuses
	Check(" +", true, "Erhöht Eure Ausdauer um 5% und verringert jegliche von Euch erzeugte Bedrohung um 20%, wenn Ihr einen Schild tragt.")
	Check(" +", false, "Increases your Stamina by 5% and reduces all threat you generate by 20% while a shield is equipped.")
	Check("spellhit=9 +", false, "Increases your chance to hit with spells by 9% and when you deal damage with a melee attack, you have a chance to reduce the cast time and Mana cost of your next Lightning Bolt spell by 20%. Stacks up to 5 times. Lasts 30 sec.")
	Check("crit=5", false, "Improves your chance to get a critical strike with all spells and attacks by 5%.")
	Check("hit=5 +", false, "Reduces the Mana cost of your healing spells by 5% and improves your chance to hit by 5%.")
	Check("attackpower=100*INT", false, "Increases your Attack Power by 100% of your Intellect.")
	Check("dodge=4 +", false, "Increases your movement speed while in Cat Form by 30%, and increases your chance to Dodge by 4%.")
	Check("regen=50 +", false, "Increases the Focus regeneration of your pets by 20% and allows 50% of your Mana regeneration to continue while casting.")
	Check(" +", false, "Increases your attack speed by 30% for your next 3 swings after dealing a melee critical strike.")

	-- sums, hit with caps, and the other talents by name
	local L = ns.L
	local result = Summary.Collect({
		{ name = "A", text = "Improves your chance to hit by 3%.", passive = true },
		{ name = "B", text = "Increases your chance to hit with spells by 9%.", passive = true },
		{ name = "C", text = "Increases your Stamina by 10%.", passive = true },
		{ name = "D", text = "Increases your Attack Power by 100% of your Intellect.", passive = true },
		{ name = "E", text = "Reduces the mana cost of your Shock and Lightning Shield spells by 45%.", passive = true },
		{ name = "F", text = "Increases your attack speed by 30% for your next 3 swings after dealing a melee critical strike.", passive = true },
		{ name = "G", text = "Increases your Stamina by 50%.", passive = false },
	}, false)
	assert(result.sums.stamina == 10, "an active ability is never part of the sum")
	assert(#result.specific == 1 and result.specific[1].name == "E" and #result.conditional == 1 and result.conditional[1].name == "F"
		and #result.active == 1 and result.active[1].name == "G", "the other talents in their lists")
	local function Texts(options)
		local texts = {}
		for _, line in ipairs(Summary.Lines(result, false, options)) do texts[#texts + 1] = line.text end
		return table.concat(texts, "|")
	end
	local melee, spell = "+3 % " .. L.TALENTS_SUMMARY_HIT_MELEE, "+12 % " .. L.TALENTS_SUMMARY_HIT_SPELL
	local meleeCap, spellCap = L.TALENTS_SUMMARY_HIT_CAP:format(5, 8), L.TALENTS_SUMMARY_HIT_CAP:format(4, 17)
	assert(Texts({ class = "SHAMAN" }) == table.concat({ melee, meleeCap, spell, spellCap, "+10 % Stamina",
		"Attack Power: +100 % of Intellect" }, "|"), Texts({ class = "SHAMAN" }))
	-- Gear gives 2 melee and 1 spell hit, the 3 of talent A are learned: 5 and 4 on the sheet.
	local full = Texts({ class = "SHAMAN", learned = { hit = 3 }, currentHit = { melee = 5, spell = 4 }, stats = { INT = 85 } })
	assert(full:find(L.TALENTS_SUMMARY_HIT_TOTAL:format(5) .. "|" .. meleeCap, 1, true)
		and full:find(L.TALENTS_SUMMARY_HIT_TOTAL:format(13) .. "|" .. spellCap, 1, true), full)
	assert(full:find("Attack Power: +100 % of Intellect " .. L.TALENTS_SUMMARY_NOW:format(85), 1, true), full)
	assert(not Texts({ class = "MAGE" }):find(melee, 1, true) and not Texts({ class = "ROGUE" }):find(spell, 1, true), "only the hit the class uses")
	assert(Texts({ class = "ROGUE" }):find(L.TALENTS_SUMMARY_HIT_DUAL:format(24, 27), 1, true), "dual wield cap")

	-- the tooltip on the plan bar
	local P = ns.TalentsPrivate
	local definitions = {
		[1] = { name = "Toughness", text = "Increases your Stamina by %d%%.", step = 2, passive = true },
		[2] = { name = "Precision", text = "Improves your chance to hit by %d%%.", step = 1, passive = true },
		[3] = { name = "Convection", text = "Reduces the mana cost of your Shock spells by %d%%.", step = 2, passive = true },
	}
	local showSummary = P.ShowPlanSummary
	local shown, shift = {}, false
	local function Add(_, text) shown[#shown + 1] = text end
	local nodes = {
		[1] = { ID = 1, maxRanks = 5, ranksPurchased = 0, entryIDs = { 1 }, groupIDs = { 1 }, posX = 0, posY = 0 },
		[2] = { ID = 2, maxRanks = 3, ranksPurchased = 1, entryIDs = { 2 }, groupIDs = { 1 }, posX = 10, posY = 0 },
		[3] = { ID = 3, maxRanks = 5, ranksPurchased = 2, entryIDs = { 3 }, groupIDs = { 1 }, posX = 20, posY = 0 },
	}
	local savedTreeState, savedPlan, savedFrame = uv(showSummary, "TreeState"), uv(showSummary, "CurrentPlan"), uv(showSummary, "TalentsFrame")
	local function SetUpvalue(name, value)
		for index = 1, 60 do
			local found = debug.getupvalue(showSummary, index)
			if found == name then debug.setupvalue(showSummary, index, value) return end
		end
		error("no upvalue " .. name)
	end
	local tooltip = NewFrame("GameTooltip")
	tooltip.AddLine, tooltip.SetMinimumWidth, tooltip.SetOwner, tooltip.Show = Add, function() end, function() end, function() end
	local mocks = {
		{ P, "IsPreviewing", function() return false end }, { P, "ViewingClass", function() return "SHAMAN" end },
		{ P, "ActiveConfigID", function() return 1 end },
	}
	for name, value in pairs({
		GameTooltip = tooltip,
		GetLocale = function() return "enUS" end,
		IsShiftKeyDown = function() return shift end,
		GetCombatRatingBonus = function() return 2 end,
		GetHitModifier = function() return 1 end,
		GetSpellHitModifier = function() return 1 end,
		CR_HIT_MELEE = 6, CR_HIT_SPELL = 8,
		UnitStat = function() return 50, 50 end,
		GameTooltip_AddNormalLine = Add, GameTooltip_AddColoredLine = Add, GameTooltip_AddInstructionLine = Add,
		GameTooltip_AddBlankLineToTooltip = function() end,
		C_Spell = { IsSpellPassive = function(id) return definitions[id].passive end },
		C_Traits = {
			GetEntryInfo = function(_, id) return { definitionID = id } end,
			GetDefinitionInfo = function(id) return { spellID = id } end,
			GetTraitDescription = function(id, rank) return definitions[id].text:format(definitions[id].step * rank) end,
		},
	}) do
		mocks[#mocks + 1] = { _G, name, value }
	end
	SetUpvalue("TreeState", function() return nodes, {}, { "Toughness", "Precision", "Convection" } end)
	SetUpvalue("CurrentPlan", function() return { [1] = 5, [2] = 3 } end)
	SetUpvalue("TalentsFrame", function() return {} end)
	local ok, problem = pcall(WithMocks, mocks, function()
		showSummary({})
		local text = table.concat(shown, "|")
		assert(shown[1] == L.TALENTS_SUMMARY_TITLE:format(3, 10), shown[1])
		assert(text:find("+10 % Stamina", 1, true) and text:find(melee, 1, true), text)
		-- 2 from gear and 1 learned on the sheet, 3 planned: 5 in all.
		assert(text:find(L.TALENTS_SUMMARY_HIT_TOTAL:format(5), 1, true), text)
		assert(text:find(L.TALENTS_SUMMARY_SPECIFIC .. "|Convection|" .. L.TALENTS_SUMMARY_SHIFT, 1, true), text)
		wipe(shown)
		shift = true
		showSummary({})
		text = table.concat(shown, "|")
		assert(text:find("Reduces the mana cost of your Shock spells by 4%.", 1, true) and not text:find(L.TALENTS_SUMMARY_SHIFT, 1, true), text)
	end)
	SetUpvalue("TreeState", savedTreeState)
	SetUpvalue("CurrentPlan", savedPlan)
	SetUpvalue("TalentsFrame", savedFrame)
	assert(ok, problem)
	print("talent summary OK")
end)()
