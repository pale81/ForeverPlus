-- Talent plan summary. Adds up only what always applies to the character ("Increases your Stamina by 10%"),
-- with the game's own talent texts, German or English, at the planned rank. A bonus for certain spells, for a
-- few seconds or under a condition is never added to it: such a talent is listed by name, with its text on
-- demand. The rule is strict on purpose: a wording that is not known below counts as "not always".
local _, ns = ...
local L = ns.L

local Summary = {}
ns.TalentSummary = Summary

-- key, German label, English label, German wordings, English wordings (lower case, without "your", "the", …).
-- flat: the number is an amount, not a percentage.
local KINDS = {
	{ "crit", "kritische Trefferchance (alles)", "critical strike chance (everything)",
		{ "kritische trefferchance aller eurer angriffe und zauber", "kritische trefferchance mit allen angriffen und zaubern",
			"kritische trefferchance mit allen zaubern und angriffen", "kritische trefferchance",
			"chance mit zaubern und nahkampfangriffen einen kritischen treffer zu erzielen" },
		{ "chance to get a critical strike with all spells and attacks", "critical strike chance with all spells and attacks",
			"critical strike chance with spells and melee attacks", "critical strike chance" } },
	{ "critattack", "kritische Trefferchance (Angriffe)", "critical strike chance (attacks)",
		{ "kritische trefferchance mit allen angriffen", "kritische trefferchance mit allen angriffen und giften" },
		{ "critical strike chance with all attacks", "critical strike chance with all attacks and poisons" } },
	{ "critmelee", "kritische Trefferchance (Nahkampf)", "critical strike chance (melee)",
		{ "kritische trefferchance mit nahkampfangriffen" },
		{ "chance to get a critical strike with melee attacks", "critical strike chance with melee attacks" } },
	{ "critheal", "kritische Trefferchance (Heilzauber)", "critical strike chance (healing spells)",
		{ "chance auf einen kritischen effekt mit heilzaubern" }, { "critical effect chance of your healing spells" } },
	{ "hit", nil, nil,
		{ "trefferchance", "trefferchance mit allen angriffen und zaubern", "trefferchance mit allen zaubern und angriffen" },
		{ "chance to hit", "hit chance", "chance to hit with all spells and attacks", "chance to hit with all attacks and spells" } },
	{ "spellhit", nil, nil,
		{ "trefferchance mit allen zaubern", "trefferchance mit zaubern", "trefferchance eurer zauber",
			"trefferchance aller eurer zauber", "trefferchance all eurer zauber", "trefferchance von zaubern", "trefferchance für zauber",
			"zaubertrefferchance", "chance, mit zaubern zu treffen,", "chance auf zaubertreffer", "chance auf treffer mit zaubern",
			"chance auf treffer mit allen zaubern" },
		{ "chance to hit with all spells", "chance to hit with spells", "spell hit chance" } },
	{ "offhandhit", "Trefferchance (Schildhand)", "chance to hit (off hand)",
		{ "chance auf treffer bei angriffen mit eurer schildhand" }, { "chance to hit with off-hand attacks" } },
	{ "movement", "Bewegungsgeschwindigkeit", "movement speed",
		{ "bewegungsgeschwindigkeit", "normale bewegungsgeschwindigkeit und bewegungsgeschwindigkeit beim reiten" },
		{ "movement speed", "movement speed and mounted movement speed" } },
	{ "attackspeed", "Angriffstempo", "attack speed",
		{ "angriffstempo", "nahkampfangriffstempo" }, { "attack speed", "melee attack speed" } },
	{ "spellhaste", "Zaubertempo", "casting speed",
		{ "zaubertempo", "zaubergeschwindigkeit" }, { "spell haste", "casting speed", "spell casting speed" } },
	{ "dodge", "Ausweichchance", "chance to dodge", { "ausweichchance" }, { "chance to dodge", "dodge chance" } },
	{ "parry", "Parierchance", "chance to parry", { "parierchance" }, { "chance to parry", "parry chance" } },
	{ "block", "Blockchance", "chance to block",
		{ "blockchance", "chance, angriffe mit eurem schild zu blocken," },
		{ "chance to block", "block chance", "chance to block attacks with your shield" } },
	{ "expertise", "Chance des Gegners, auszuweichen oder zu parieren", "enemy chance to dodge or parry",
		{ "chance, dass eure angriffe pariert werden oder ihnen ausgewichen wird," },
		{ "chance for your attacks to be dodged or parried" } },
	{ "damage", "gesamter Schaden", "all damage",
		{ "sämtlichen verursachten schaden", "verursachten schaden" }, { "all damage you deal" } },
	{ "spelldamage", "Schaden aller Zauber", "damage of all spells",
		{ "schaden eurer zauber" }, { "damage done by your spells" } },
	{ "shadow", "Schattenschaden", "Shadow damage", { "verursachten schattenschaden" }, { "shadow damage done" } },
	{ "holy", "Heiligschaden", "Holy damage", { "verursachten heiligschaden" }, { "holy damage done" } },
	{ "offhand", "Schaden der Schildhandwaffe", "off-hand weapon damage",
		{ "verursachten schaden eurer schildhandwaffe", "von eurer schildhand angerichteten schaden", "schaden eurer schildhandwaffe" },
		{ "damage done by your off-hand weapon", "off hand weapon damage" } },
	{ "healing", "Heilung aller Heilzauber", "healing of all healing spells",
		{ "wirksamkeit eurer heilzauber", "effekt all eurer heilzauber", "von euren zaubern geheilten wert" },
		{ "effectiveness of your healing spells", "effect of all healing spells", "effect of all your healing spells",
			"amount healed by your healing spells", "amount healed by your spells" } },
	{ "taken", "erlittener Schaden", "damage taken", { "jeglichen erlittenen schaden" }, { "all damage taken" } },
	{ "spelltaken", "erlittener Zauberschaden", "spell damage taken",
		{ "jeglichen erlittenen zauberschaden" }, { "all spell damage taken" } },
	{ "threat", "Bedrohung", "threat",
		{ "jegliche von euch erzeugte bedrohung" }, { "all threat you generate" } },
	{ "spellthreat", "Bedrohung durch Zauber", "threat of spells",
		{ "von euren zaubern erzeugte bedrohung" }, { "threat generated by your spells" } },
	{ "health", "maximale Gesundheit", "maximum health",
		{ "maximale gesundheit", "gesundheit" }, { "maximum health", "health" } },
	{ "mana", "maximales Mana", "maximum Mana", { "maximales mana" }, { "maximum mana" } },
	{ "energy", "maximale Energie", "maximum Energy", { "maximale energie" }, { "maximum energy" }, flat = true },
	{ "strength", "Stärke", "Strength", { "stärke" }, { "strength" } },
	{ "agility", "Beweglichkeit", "Agility", { "beweglichkeit" }, { "agility" } },
	{ "stamina", "Ausdauer", "Stamina", { "ausdauer" }, { "stamina" } },
	{ "intellect", "Intelligenz", "Intellect", { "intelligenz", "intelligenzwert" }, { "intellect" } },
	{ "spirit", "Willenskraft", "Spirit", { "willenskraft" }, { "spirit" } },
	{ "armor", "Rüstung durch Gegenstände", "armor from items",
		{ "durch gegenstände erzielten rüstungswert" }, { "armor value from items" } },
	{ "defense", "Verteidigungsfertigkeit", "Defense Skill", { "verteidigungsfertigkeit" }, { "defense skill" }, flat = true },
	{ "resist", "alle Widerstände", "all resistances", { "all eure widerstände" }, { "all your resistances" }, flat = true },
}

-- A bonus worth a part of an attribute: "Attack Power by 100% of your Intellect".
local SCALED = {
	{ "attackpower", "Angriffskraft", "Attack Power", { "angriffskraft" }, { "attack power" } },
	{ "spellpower", "Zauberschaden und Heilung", "spell damage and healing", { "zauberschaden und eure heilung" }, { "spell damage and healing" } },
	{ "spellbonus", "Zauberschaden", "spell damage", { "zauberschaden" }, { "spell damage" } },
	{ "healbonus", "Zauberheilung", "spell healing", { "zauberheilung" }, { "spell healing" } },
	{ "armorbonus", "Rüstung", "Armor", { "rüstung" }, { "armor" } },
}
-- Attribute in the text -> key, index for UnitStat, German and English label ("100 % of …").
local SOURCES = {
	intelligenz = { "INT", 4, "der Intelligenz", "of Intellect" }, willenskraft = { "SPI", 5, "der Willenskraft", "of Spirit" },
}
SOURCES.intellect, SOURCES.spirit = SOURCES.intelligenz, SOURCES.willenskraft

-- Hit needed to never miss: same level, raid boss. The game's own figures on the character sheet
-- (CR_DEFAULT_HIT_CAP_TOOLTIP and CR_ROGUE/HUNTER/WARRIOR_HIT_CAP_TOOLTIP, build 1.60.1.71309).
local HIT_CAPS = { melee = { 5, 8 }, spell = { 4, 17 }, dual = { 24, 27 } }
local DUAL_WIELD = { WARRIOR = true, ROGUE = true, HUNTER = true }
local NO_MELEE = { MAGE = true, PRIEST = true, WARLOCK = true }
local NO_SPELLS = { WARRIOR = true, ROGUE = true }

local LANGUAGES = {
	[true] = {
		value = " um ",
		verbs = { ["erhöht"] = 1, verbessert = 1, verringert = -1, reduziert = -1, senkt = -1 },
		joins = { "und", "sowie" },
		conditions = { "während", "wenn", "solange", "nachdem", "falls", "sofern" },
		articles = { eure = true, euren = true, eurer = true, euer = true, eures = true, die = true, den = true, das = true,
			gesamte = true, gesamten = true, gesamtes = true },
		simplify = {
			{ " um einen betrag, der ", " um " }, { " um bis zu ", " um " }, { " um zusätzliche ", " um " }, { " um zusätzlich ", " um " },
			{ " um insgesamt ", " um " }, { " entspricht", "" }, { "%% eure[rs] gesamten ", "%% eurer " },
		},
		source = "^ eure[rs] ([%a\128-\255]+)",
		regen = { "^ermöglicht, dass (%d+)%% eurer manaregeneration während des zauberwirkens weiterl[%a\128-\255]+%.?$",
			" und gestattet, dass (%d+)%% eurer manaregeneration während des zauberwirkens weiterl[%a\128-\255]+%.?$" },
		cues = { "sek. lang", "min. lang", "chance von", "nächste", "nachdem ", "nach einem ", "nach dem ", "wenn ", "während ", "solange ",
			"ausgerüstet", "stapelbar", "lang an.", "gestalt ", "gestalt,", "das töten", " aktiv" },
	},
	[false] = {
		value = " by ",
		verbs = { increases = 1, improves = 1, reduces = -1, decreases = -1, lowers = -1 },
		joins = { "and", "as well as" },
		conditions = { "while", "when", "whenever", "after", "if", "for", "as long as" },
		articles = { your = true, the = true, total = true },
		simplify = { { " by an amount equal to ", " by " }, { " by up to ", " by " }, { " by an additional ", " by " }, { "%% of your total ", "%% of your " } },
		source = "^ of your (%a+)",
		regen = { "^allows (%d+)%% of your mana regeneration to continue while casting%.?$",
			" and allows (%d+)%% of your mana regeneration to continue while casting%.?$" },
		cues = { "%% chance", " sec after", "for %d+ sec", "for %d+ min", "your next", "after ", "when ", "while ", "each time", "stacks up", "lasts ",
			"equipped", " form", " active" },
	},
}

local function Phrases(list, index)
	local map = {}
	for _, kind in ipairs(list) do
		for _, phrase in ipairs(kind[index]) do
			map[phrase] = kind
		end
	end
	return map
end
local KIND_OF = { [true] = Phrases(KINDS, 4), [false] = Phrases(KINDS, 5) }
local SCALED_OF = { [true] = Phrases(SCALED, 4), [false] = Phrases(SCALED, 5) }

local function Number(text)
	return tonumber((text:gsub(",", ".")))
end

local function StartsWithWord(text, words)
	for _, word in ipairs(words) do
		if text:sub(1, #word + 1) == word .. " " then
			return word
		end
	end
end

-- Text without colour codes, one entry per sentence. "Sek." and "Min." end a German sentence only before a
-- word that starts one: nouns are upper case as well.
local STARTERS = { "Erhöht", "Verringert", "Verbessert", "Zusätzlich", "Außerdem", "Zudem", "Ermöglicht", "Hält", "Kann", "Wenn", "Während", "Bis" }
local function Sentences(description, german)
	local text = description:gsub("|[cC]%x%x%x%x%x%x%x%x", ""):gsub("|[rR]", ""):gsub("|n", "\n"):gsub("\r", "")
	local list = {}
	for part in text:gmatch("[^\n]+") do
		part = part:gsub("%s+", " "):match("^%s*(.-)%s*$")
		local start, from = 1, 1
		while true do
			local stop = part:find("%. ", from)
			if not stop then
				break
			end
			from = stop + 2
			local rest = part:sub(from)
			local unit = part:sub(math.max(1, stop - 3), stop - 1)
			local split = not rest:match("^[%l%d]")
			if german and split and (unit == "Sek" or unit == "Min") then
				split = StartsWithWord(rest, STARTERS) ~= nil
			end
			if split then
				list[#list + 1] = part:sub(start, stop)
				start = from
			end
		end
		if start <= #part then
			list[#list + 1] = part:sub(start)
		end
	end
	return list
end

-- "und erhöht Eure Ausweichchance" -> 1, "ausweichchance"; without a verb the one before counts.
local function Subject(text, lang, verb, first)
	local object = text:match("^%s*(.-)%s*$")
	if not first then
		local condition = object:gsub("^,%s*", "")
		if StartsWithWord(condition, lang.conditions) then
			-- The condition of the bonus before; a new one starts only with "and <verb>".
			local after
			for _, join in ipairs(lang.joins) do
				for word in pairs(lang.verbs) do
					local _, stop = object:find(" " .. join .. " " .. word .. " ", 1, true)
					if stop then
						after = object:sub(stop - #word)
					end
				end
			end
			if not after then
				return nil
			end
			object = after
		else
			object = condition
			local join = StartsWithWord(object, lang.joins)
			if join then
				object = object:sub(#join + 2)
			end
			if StartsWithWord(object, lang.conditions) then
				return nil
			end
		end
	end
	local word, rest = object:match("^(%S+) (.+)$")
	if word and lang.verbs[word] then
		verb, object = lang.verbs[word], rest
	elseif first then
		return nil
	end
	while true do
		local article, after = object:match("^(%S+) (.+)$")
		if not (article and lang.articles[article]) then
			break
		end
		object = after
	end
	return verb, object
end

-- Units of a number that is no percentage ("by 0.5 sec and increases …").
local function SkipUnit(text)
	return (text:gsub("^ sek%.?", ""):gsub("^ min%.?", ""):gsub("^ sec%.?", ""):gsub("^ meter", ""):gsub("^ yards", ""))
end

-- One sentence. Returns the bonuses that always apply, and whether that was all the sentence says.
local function ParseSentence(sentence, german)
	local lang = LANGUAGES[german]
	local text = sentence:lower()
	for _, rule in ipairs(lang.simplify) do
		text = text:gsub(rule[1], rule[2])
	end
	local found, complete = {}, true
	for index, pattern in ipairs(lang.regen) do
		local from, _, amount = text:find(pattern)
		if from then
			found[1] = { "regen", Number(amount) }
			if index == 1 then
				return found, true
			end
			text = text:sub(1, from - 1)
		end
	end
	local regen = found[1]
	found = {}
	local verb, first, from = nil, true, 1
	local lastConditional = false
	while true do
		local start, stop = text:find(lang.value .. "%d+", from)
		if not start then
			break
		end
		local _, decimals = text:find("^[.,]%d+", stop + 1)
		stop = decimals or stop
		local amount = Number(text:sub(start + #lang.value, stop))
		local percent = text:sub(stop + 1, stop + 1) == "%"
		if percent then
			stop = stop + 1
		end
		local object
		verb, object = Subject(text:sub(from, start - 1), lang, verb, first)
		if not verb then
			-- "When you …, increases": nothing after that is certain.
			return first and {} or found, false
		end
		first = false
		local rest = text:sub(stop + 1)
		local source = percent and rest:match(lang.source)
		if source then
			local _, length = rest:find(lang.source)
			stop = stop + length
			rest = rest:sub(length + 1)
		end
		local following = rest:gsub("^,? ", "")
		lastConditional = StartsWithWord(following, lang.conditions) ~= nil
		local open = rest == "" or rest == "." or rest:match("^, ") or StartsWithWord(following, lang.joins)
		local kind = KIND_OF[german][object]
		if lastConditional or not open then
			complete = false
		elseif source then
			local scaled = SCALED_OF[german][object]
			if scaled and SOURCES[source] then
				found[#found + 1] = { scaled[1], amount * verb, source = SOURCES[source] }
			else
				complete = false
			end
		elseif kind and percent == not kind.flat then
			found[#found + 1] = { kind[1], amount * verb }
		else
			complete = false
		end
		if not percent then
			local skipped = SkipUnit(rest)
			stop = stop + #rest - #skipped
		end
		from = stop + 1
	end
	if first then
		return regen and { regen } or found, regen ~= nil
	end
	-- A condition at the very end may be meant for every bonus of the sentence.
	if lastConditional then
		found = {}
	end
	local rest = text:sub(from)
	if rest ~= "" and rest ~= "." then
		complete = false
	end
	if regen then
		found[#found + 1] = regen
	end
	return found, complete
end

-- A description: the bonuses that always apply, and whether the talent does anything beyond them.
function Summary.Parse(description, german)
	local found, more = {}, false
	for _, sentence in ipairs(Sentences(description, german)) do
		local bonuses, complete = ParseSentence(sentence, german)
		for _, bonus in ipairs(bonuses) do
			found[#found + 1] = bonus
		end
		-- Remarks without a number ("does not stack with …") are no effect of their own.
		if not complete and (#found == 0 or sentence:find("%d")) then
			more = true
		end
	end
	return found, more
end

local function IsConditional(description, german)
	local text = description:lower()
	for _, cue in ipairs(LANGUAGES[german].cues) do
		if text:find(cue, 1, german) then
			return true
		end
	end
	return false
end

-- talents: list of { name, text, passive }. Returns the sums per kind (key -> number), the bonuses from
-- attributes (list of { key, value, source }) and the other talents in three lists.
function Summary.Collect(talents, german)
	local result = { sums = {}, scaled = {}, specific = {}, conditional = {}, active = {} }
	for _, talent in ipairs(talents) do
		if not talent.passive then
			result.active[#result.active + 1] = talent
		else
			local found, more = Summary.Parse(talent.text, german)
			for _, bonus in ipairs(found) do
				if bonus.source then
					result.scaled[#result.scaled + 1] = { key = bonus[1], value = bonus[2], source = bonus.source }
				else
					result.sums[bonus[1]] = (result.sums[bonus[1]] or 0) + bonus[2]
				end
			end
			if more then
				local list = IsConditional(talent.text, german) and result.conditional or result.specific
				list[#list + 1] = talent
			end
		end
	end
	return result
end

local function Round(value)
	return math.floor(value * 100 + 0.5) / 100
end

-- Melee and spell hit: what the talents give, the whole chance with this plan if it is known, the caps.
local function HitLines(lines, sums, options)
	local class, current = options.class, options.currentHit
	local learned = options.learned or {}
	for _, entry in ipairs({
		{ "melee", L.TALENTS_SUMMARY_HIT_MELEE, sums.hit or 0, learned.hit or 0, NO_MELEE[class] },
		{ "spell", L.TALENTS_SUMMARY_HIT_SPELL, (sums.hit or 0) + (sums.spellhit or 0), (learned.hit or 0) + (learned.spellhit or 0), NO_SPELLS[class] },
	}) do
		local key, label, value, known, hidden = unpack(entry, 1, 5)
		if value ~= 0 and not hidden then
			local caps = HIT_CAPS[key]
			lines[#lines + 1] = { key = key .. "hit", text = ("%+g %% %s"):format(Round(value), label) }
			local total = current and current[key] and current[key] + value - known
			if total then
				lines[#lines + 1] = { note = true, text = L.TALENTS_SUMMARY_HIT_TOTAL:format(Round(total)) }
			end
			lines[#lines + 1] = { note = true, text = L.TALENTS_SUMMARY_HIT_CAP:format(caps[1], caps[2]) }
			if key == "melee" and DUAL_WIELD[class] then
				lines[#lines + 1] = { note = true, text = L.TALENTS_SUMMARY_HIT_DUAL:format(HIT_CAPS.dual[1], HIT_CAPS.dual[2]) }
			end
		end
	end
end

-- Lines { key, text, note } of what always applies. options: class, currentHit { melee, spell } and learned (sums
-- of the learned talents alone) for the whole hit chance, stats { INT, SPI } for bonuses from attributes.
function Summary.Lines(result, german, options)
	options = options or {}
	local lines, sums = {}, result.sums
	for _, kind in ipairs(KINDS) do
		local key = kind[1]
		local label = german and kind[2] or kind[3]
		if key == "hit" then
			HitLines(lines, sums, options)
		elseif label and sums[key] and sums[key] ~= 0 then
			lines[#lines + 1] = { key = key, text = (kind.flat and "%+g %s" or "%+g %% %s"):format(Round(sums[key]), label) }
		end
	end
	if sums.regen then
		lines[#lines + 1] = { key = "regen", text = L.TALENTS_SUMMARY_REGEN:format(Round(math.min(sums.regen, 100))) }
	end
	for _, entry in ipairs(result.scaled) do
		for _, kind in ipairs(SCALED) do
			if kind[1] == entry.key then
				local source = entry.source
				local text = ("%s: %+g %% %s"):format(german and kind[2] or kind[3], Round(entry.value), german and source[3] or source[4])
				local stat = options.stats and options.stats[source[1]]
				if stat and stat > 0 then
					text = text .. " " .. L.TALENTS_SUMMARY_NOW:format(math.floor(stat * entry.value / 100 + 0.5))
				end
				lines[#lines + 1] = { key = entry.key, text = text }
			end
		end
	end
	return lines
end

local WIDTH, DETAIL_WIDTH = 300, 460

-- Writes the summary into a tooltip. detailed: the text of every talent that is not in the sum.
function Summary.AddToTooltip(tooltip, result, lines, detailed)
	tooltip:SetMinimumWidth(detailed and DETAIL_WIDTH or WIDTH)
	if #lines > 0 then
		GameTooltip_AddNormalLine(tooltip, L.TALENTS_SUMMARY_ALWAYS)
		for _, line in ipairs(lines) do
			if line.note then
				tooltip:AddLine("   " .. line.text, 0.62, 0.62, 0.62)
			else
				tooltip:AddLine(line.text, 0.55, 1, 0.55)
			end
		end
	end
	local listed = false
	for _, section in ipairs({
		{ result.conditional, L.TALENTS_SUMMARY_CONDITIONAL },
		{ result.specific, L.TALENTS_SUMMARY_SPECIFIC },
		{ result.active, L.TALENTS_SUMMARY_ACTIVE },
	}) do
		local talents, title = section[1], section[2]
		if #talents > 0 then
			if listed or #lines > 0 then
				GameTooltip_AddBlankLineToTooltip(tooltip)
			end
			listed = true
			GameTooltip_AddNormalLine(tooltip, title)
			if detailed then
				for _, talent in ipairs(talents) do
					local text = talent.text:gsub("[\r\n]+", " "):gsub("|n", " "):gsub("%s+", " ")
					tooltip:AddLine(("|cffffffff%s:|r %s"):format(talent.name, text), 0.8, 0.8, 0.8, true)
				end
			else
				local names = {}
				for _, talent in ipairs(talents) do
					names[#names + 1] = talent.name
				end
				tooltip:AddLine(table.concat(names, ", "), 1, 1, 1, true)
			end
		end
	end
	if listed and not detailed then
		GameTooltip_AddBlankLineToTooltip(tooltip)
		GameTooltip_AddInstructionLine(tooltip, L.TALENTS_SUMMARY_SHIFT)
	end
end

-- Match whole, single-effect descriptions. A conditional bonus or an effect on a specific
-- ability needs a model of the fight before it can be compared with a bonus from equipment.
local STAT_PHRASES = {
	[false] = {
		strength = "STR", agility = "AGI", stamina = "STA", intellect = "INT", spirit = "SPI",
		armor = "ARMOR", ["defense skill"] = "DEF", ["attack power"] = "AP", ["ranged attack power"] = "RAP",
		["spell power"] = "SP", ["healing power"] = "HEAL",
		["melee attack speed"] = "HASTE", ["spell haste"] = "SHASTE", ["spell casting speed"] = "SHASTE",
		["spell critical strike chance"] = "SCRIT",
		["chance to dodge"] = "DODGE", ["chance to parry"] = "PARRY", ["chance to block"] = "BLOCK",
		["dodge chance"] = "DODGE", ["parry chance"] = "PARRY", ["block chance"] = "BLOCK",
		["chance to hit"] = "HIT", ["chance to hit with all spells"] = "SHIT",
		["chance to hit with all spells and attacks"] = "HIT", ["chance to hit with all attacks and spells"] = "HIT",
		["critical strike chance with all spells and attacks"] = "CRIT",
		["chance to get a critical strike with all spells and attacks"] = "CRIT",
	},
	[true] = {
		["stärke"] = "STR", beweglichkeit = "AGI", ausdauer = "STA", intelligenz = "INT", willenskraft = "SPI",
		["rüstung"] = "ARMOR", verteidigung = "DEF", verteidigungsfertigkeit = "DEF", verteidigungswert = "DEF",
		angriffskraft = "AP", fernkampfangriffskraft = "RAP",
		zaubermacht = "SP", heilzaubermacht = "HEAL", nahkampfangriffstempo = "HASTE",
		zaubertempo = "SHASTE", zaubergeschwindigkeit = "SHASTE", zauberkritchance = "SCRIT",
		ausweichchance = "DODGE", parierchance = "PARRY", blockchance = "BLOCK",
		["chance, einem angriff auszuweichen,"] = "DODGE", ["chance, einen angriff zu parieren,"] = "PARRY",
		["chance, einen angriff zu blocken,"] = "BLOCK", ["trefferchance mit allen zaubern"] = "SHIT",
		trefferchance = "HIT", ["trefferchance mit allen angriffen und zaubern"] = "HIT",
		["trefferchance mit allen zaubern und angriffen"] = "HIT",
		["kritische trefferchance mit allen angriffen und zaubern"] = "CRIT",
		["kritische trefferchance mit allen zaubern und angriffen"] = "CRIT",
	},
}
local PERCENTAGE_POINTS = {
	DODGE = true, PARRY = true, BLOCK = true, HIT = true, SHIT = true, CRIT = true, SCRIT = true, HASTE = true, SHASTE = true,
}

local function DirectBonus(description, german)
	local text = description:lower():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
	local verb, stat, value
	if german then
		verb, stat, value = text:match("^(%S+) (.-) um (.+)$")
		if verb ~= "erhöht" and verb ~= "verbessert" then
			return nil
		end
		stat = stat:gsub("^eure[nms]? ", ""):gsub("^euer ", ""):gsub("^die ", ""):gsub("^den ", "")
		stat = stat:gsub("^deine?[nms]? ", ""):gsub("^gesamte[nms]? ", "")
		value = value:gsub("^zusätzlich ", "")
	else
		verb, stat, value = text:match("^(%S+) (.-) by (.+)$")
		if verb ~= "increases" and verb ~= "improves" then
			return nil
		end
		stat = stat:gsub("^your ", ""):gsub("^the ", "")
		stat = stat:gsub("^total ", "")
		value = value:gsub("^an additional ", "")
	end
	local key = STAT_PHRASES[german][stat]
	local amount, percent = value:match("^(%d+[.,]?%d*)%s*(%%?)%.?$")
	if key and amount then
		return key, Number(amount), percent == "%"
	end
end

-- Score only what changes with one point. Percent bonuses to primary stats are estimated
-- using the current character stats. Chances are already in the scorer's percentage-point units.
function Summary.RankGain(previous, description, weights, stats, german)
	local key, amount, percent = DirectBonus(description, german)
	if not amount then
		return nil
	end
	local old = 0
	if previous then
		local previousKey, previousAmount, previousPercent = DirectBonus(previous, german)
		if key ~= previousKey or percent ~= previousPercent then
			return nil
		end
		old = previousAmount
	end
	local gain = amount - old
	if gain <= 0 or (PERCENTAGE_POINTS[key] and not percent) then
		return nil
	end
	if percent and not PERCENTAGE_POINTS[key] then
		gain = gain * (stats[key] or 0) / 100
	end
	local weight = key == "HASTE" and (weights.HASTE or 0) or ns.SharedStatWeight(weights, key)
	return gain > 0 and gain * weight or nil
end
