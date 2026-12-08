-- Tooltip: appends DPM/HPM after the mana cost line and DPS/HPS after the cast time line
-- in spell tooltips, derived from the displayed damage/healing values (including DoT/HoT and charges).
local _, ns = ...
local L = ns.L
local Tooltip = ns:GetModule("Tooltip")
local P = ns.TooltipPrivate

local GCD = 1.5
local MAX_HEADER_LINES = 6
local MIN_PER_SEC = 0.05
local MIN_PER_MANA = 0.005
local LONG_BUFF_MINUTES = 5

local NUMBER_WORDS = {
	one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8, nine = 9, ten = 10,
	eine = 1, ein = 1, zwei = 2, drei = 3, vier = 4, ["fünf"] = 5, sechs = 6, sieben = 7, acht = 8, neun = 9, zehn = 10,
}

local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function StripFormatting(text)
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	text = text:gsub("|T.-|t", ""):gsub("|A.-|a", "")
	text = text:gsub("\194\160", " ") -- non-breaking space used by localized clients
	return text
end

local function LowerUTF8(text)
	return text:lower():gsub("Ä", "ä"):gsub("Ö", "ö"):gsub("Ü", "ü")
end

-- Parses localized numbers: 1.250 / 1,250 as thousands, 2,5 / 2.5 as decimals.
local function ParseNumber(raw, integerOnly)
	if type(raw) ~= "string" or raw == "" then
		return nil
	end
	local s = raw:gsub("%s+", "")
	if integerOnly then
		s = s:gsub("[.,]", "")
		return tonumber(s)
	end
	local hasDot = s:find(".", 1, true) ~= nil
	local hasComma = s:find(",", 1, true) ~= nil
	if hasDot and hasComma then
		local lastDot = s:match(".*()%.") or 0
		local lastComma = s:match(".*(),") or 0
		if lastComma > lastDot then
			s = s:gsub("%.", ""):gsub(",", ".")
		else
			s = s:gsub(",", "")
		end
	elseif s:match("^%d+%.%d%d%d$") or s:match("^%d+%.%d%d%d%.%d%d%d$") then
		s = s:gsub("%.", "")
	elseif s:match("^%d+,%d%d%d$") or s:match("^%d+,%d%d%d,%d%d%d$") then
		s = s:gsub(",", "")
	else
		s = s:gsub(",", ".")
	end
	return tonumber(s)
end

-- Parses "89 bis 121", "89 to 121", "89-121", or a single number "89".
local function ParseRangeOrSingle(lowStr, highStr)
	local low = ParseNumber(lowStr)
	if not low or low <= 0 then
		return nil
	end
	if highStr and highStr ~= "" then
		local high = ParseNumber(highStr)
		if high and high >= low then
			return (low + high) / 2
		end
	end
	return low
end

local function ParseWordOrNumber(token)
	if not token then
		return nil
	end
	return NUMBER_WORDS[token] or ParseNumber(token, true)
end

local function LeftLine(tooltip, index)
	if tooltip.GetLeftLine then
		local line = tooltip:GetLeftLine(index)
		if line then
			return line
		end
	end
	local name = tooltip.GetName and tooltip:GetName()
	return name and _G[name .. "TextLeft" .. index] or nil
end

local function EscapeLuaPattern(text)
	return (text:gsub("[%(%)%.%%%+%-%*%?%[%]%^%$]", "%%%0"))
end

---------------------------------------------------------------------------
-- Header line detection (Mana & Cast Time)
---------------------------------------------------------------------------
local function MatchManaLine(clean)
	local lower = LowerUTF8(clean)
	-- Absolute mana: "95 Mana", "1.250 Mana", "25 Mana, plus 15 pro Sek."
	local num = lower:match("^%s*(%d[%d.,]*)%s+mana")
	if num then
		return ParseNumber(num, true), false
	end
	-- Percentage of base mana: "5% des Grundmanas", "5 % Grundmana", "5% of base mana"
	if lower:match("^%s*%d[%d.,]*%s*%%.*mana") then
		return nil, true
	end
	return nil, false
end

local castSecGlobalPat, castSecGlobalSource
local function CastSecGlobalPattern()
	local raw = PlainString(_G.SPELL_CAST_TIME_SEC)
	if not raw then
		return nil
	end
	if raw ~= castSecGlobalSource then
		castSecGlobalSource = raw
		local lower = LowerUTF8(StripFormatting(raw)):gsub("sek%.", "sek"):gsub("sec%.", "sec")
		-- Replace printf placeholders (e.g. "%.3g", "%s", "%1$s") before escaping regex characters.
		local marked = lower:gsub("%%[%d%$%.]*[fgds]", "\1")
		local pat = EscapeLuaPattern(marked):gsub("\1", "(%%d[%%d.,]*)")
		castSecGlobalPat = "^" .. pat .. "$"
	end
	return castSecGlobalPat
end

local function MatchCastLine(clean)
	local lower = LowerUTF8(clean):gsub("^%s+", ""):gsub("%s+$", "")
	local norm = lower:gsub("sekunden", "sek"):gsub("sekunde", "sek"):gsub("sek%.", "sek")
		:gsub("seconds", "sec"):gsub("second", "sec"):gsub("sec%.", "sec")
		:gsub("minuten", "min"):gsub("minute", "min"):gsub("min%.", "min")
	-- Numeric cast time: "Wirken in 2,5 Sek.", "2,5 Sek. wirken", "2,5 Sek. Zauberzeit", "3 sec cast"
	local sec = norm:match("^wirken%s+in%s+(%d[%d.,]*)%s*sek$")
		or norm:match("^(%d[%d.,]*)%s*sek%s+wirken$")
		or norm:match("^(%d[%d.,]*)%s*sek%s+zauberzeit$")
		or norm:match("^(%d[%d.,]*)%s*sek%s+cast$")
		or norm:match("^(%d[%d.,]*)%s*sec%s+cast$")
	if not sec then
		local gpat = CastSecGlobalPattern()
		if gpat then
			sec = norm:match(gpat)
		end
	end
	if sec then
		return ParseNumber(sec), false, false
	end
	local mins = norm:match("^wirken%s+in%s+(%d[%d.,]*)%s*min$")
		or norm:match("^(%d[%d.,]*)%s*min%s+zauberzeit$")
		or norm:match("^(%d[%d.,]*)%s*min%s+cast$")
	if mins then
		local m = ParseNumber(mins)
		if m and m > 0 then
			return m * 60, false, false
		end
	end
	-- Instant: "Spontanzauber", "Sofortzauber", "Sofort", "Instant", "Instant cast"
	local instantGlobal = PlainString(_G.SPELL_CAST_TIME_INSTANT)
	local instantNoMana = PlainString(_G.SPELL_CAST_TIME_INSTANT_NO_MANA)
	if lower == "spontanzauber" or lower == "spontan"
		or lower == "sofortzauber" or lower == "sofort"
		or lower == "instant" or lower == "instant cast"
		or (instantGlobal and lower == LowerUTF8(StripFormatting(instantGlobal)))
		or (instantNoMana and lower == LowerUTF8(StripFormatting(instantNoMana))) then
		return 0, true, false
	end
	-- Channeled: "Kanalisiert", "Channeled"
	local chanGlobal = PlainString(_G.SPELL_CAST_CHANNELED)
	if lower:find("^kanalisiert") or lower:find("^channeled")
		or (chanGlobal and lower:find(LowerUTF8(StripFormatting(chanGlobal)), 1, true) == 1) then
		return 0, false, true
	end
	return nil, false, false
end

local function SpellManaFromAPI(spellID)
	if not spellID or not (C_Spell and C_Spell.GetSpellPowerCost) then
		return nil, false
	end
	local costs = C_Spell.GetSpellPowerCost(spellID)
	if type(costs) ~= "table" or P.IsSecretData(costs) then
		return nil, false
	end
	local manaType = Enum and Enum.PowerType and Enum.PowerType.Mana or 0
	for _, entry in ipairs(costs) do
		if type(entry) == "table" and not P.IsSecretData(entry) then
			local pType = ns.Number(entry.type)
			local pName = PlainString(entry.name)
			if pType == manaType or pName == "MANA" then
				local cost = ns.Number(entry.cost)
				if cost and cost > 0 then
					return cost, true
				end
				return nil, true
			end
		end
	end
	return nil, false
end

local function SpellCastTimeFromAPI(spellID)
	if not spellID or not (C_Spell and C_Spell.GetSpellInfo) then
		return nil
	end
	local info = C_Spell.GetSpellInfo(spellID)
	if type(info) ~= "table" or P.IsSecretData(info) then
		return nil
	end
	local ms = ns.Number(info.castTime)
	if ms and ms >= 0 then
		return ms / 1000
	end
	return nil
end

---------------------------------------------------------------------------
-- Spell description normalization & parser (deDE + enUS)
---------------------------------------------------------------------------
local NUM_PAT = "(%d[%d.,]*)"
local RANGE_DE = "%d[%d.,]*%s+bis%s+%d[%d.,]*"
local RANGE_EN = "%d[%d.,]*%s+to%s+%d[%d.,]*"
local RANGE_DASH = "%d[%d.,]*%s*%-%s*%d[%d.,]*"

local function NormalizeDescription(description)
	local norm = LowerUTF8(StripFormatting(description)):gsub("\r\n", "\n"):gsub("[ \t]+", " ")
	-- Normalize en/em dashes to ASCII hyphen.
	norm = norm:gsub("\226\128\147", "-"):gsub("\226\128\148", "-")
	-- Remove localized unit filler words so numbers sit directly before damage/health words.
	norm = norm:gsub("punkt%(en%)", ""):gsub("punkt%(e%)", "")
	norm = norm:gsub("%f[%a]punkten%f[%A]", "")
	norm = norm:gsub("%f[%a]punkte%f[%A]", "")
	norm = norm:gsub("%f[%a]punkt%f[%A]", "")
	norm = norm:gsub("point%(s%)%s+of%s+", "")
	norm = norm:gsub("points%s+of%s+", "")
	norm = norm:gsub("point%s+of%s+", "")
	norm = norm:gsub("schadenpunkt%(en%)", "schaden"):gsub("schadenpunkt%(e%)", "schaden")
	norm = norm:gsub("schadenspunkten", "schaden"):gsub("schadenspunkte", "schaden")
	norm = norm:gsub("gesundheitspunkten", "gesundheit"):gsub("gesundheitspunkte", "gesundheit")
	-- Remove totem/summon HP phrases ("mit 5 Gesundheit", "with 5 health", "has 5 health").
	norm = norm:gsub("mit%s+%d[%d.,]*%s+gesundheit", "")
	norm = norm:gsub("with%s+%d[%d.,]*%s+health", "")
	norm = norm:gsub("has%s+%d[%d.,]*%s+health", "")
	-- Normalize time units so dots do not split sentences and full words match abbreviations.
	norm = norm:gsub("sekunden", "sek"):gsub("sekunde", "sek"):gsub("sek%.", "sek")
	norm = norm:gsub("seconds", "sec"):gsub("second", "sec"):gsub("sec%.", "sec")
	norm = norm:gsub("minuten", "min"):gsub("minute", "min"):gsub("min%.", "min")
	-- Split real sentence endings while preserving dots inside numbers (1.013, 2.5).
	norm = norm:gsub("(%D)%.%s+", "%1\n"):gsub("(%d)%.%s+(%D)", "%1\n%2"):gsub("%.$", "")
	norm = norm:gsub("[ \t]+", " ")
	return norm
end

local function IsAlwaysDisqualified(text)
	-- Resurrection, life tap, mana burn, weapon-damage scaling.
	if text:find("erweckt einen toten", 1, true) or text:find("tote%a* spieler")
		or text:find("zum leben", 1, true) or text:find("brings a dead", 1, true)
		or text:find("returns the spirit", 1, true) or text:find("revives ", 1, true) then
		return true
	end
	if text:find("wandelt .- gesundheit in .- mana") or text:find("converts .- health into .- mana") then
		return true
	end
	if text:find("für jeden .- mana") or text:find("for each mana") then
		return true
	end
	if text:find("waffenschaden", 1, true) or text:find("weapon damage", 1, true) then
		return true
	end
	return false
end

local LONG_BUFF_PATTERNS = {
	"hält%s+" .. NUM_PAT .. "%s+min",
	"lasts%s+" .. NUM_PAT .. "%s+min",
	NUM_PAT .. "%s+min%s+lang",
	"for%s+" .. NUM_PAT .. "%s+min",
}

local function HasLongBuffDuration(text)
	for _, pat in ipairs(LONG_BUFF_PATTERNS) do
		for m in text:gmatch(pat) do
			local v = ParseNumber(m)
			if v and v >= LONG_BUFF_MINUTES then
				return true
			end
		end
	end
	return false
end

local function IsReactiveNoChargeSpell(text)
	return text:find("angreifer", 1, true) ~= nil or text:find("attacker", 1, true) ~= nil
		or text:find("when hit", 1, true) ~= nil or text:find("bei einem treffer", 1, true) ~= nil
end

local HEAL_WORDS = { "heilt", "geheilt", "heilen", "heals", "heal ", "healing", "regenerier", "regenerat" }
local DEAL_WORDS = { "verursacht", "verursachen", "fügt", "fügen", "erleidet", "causes", "causing", "deals ", "dealing ", "doing ", "inflicts", "struck for" }

local function ContainsAny(text, words)
	for _, word in ipairs(words) do
		if text:find(word, 1, true) then
			return true
		end
	end
	return false
end

local function ClauseHasHealVerb(clause)
	return ContainsAny(clause, HEAL_WORDS)
		or clause:find("%f[%a]heilung") ~= nil
		or clause:find("stellt%s+.-gesundheit.-wieder%s+her") ~= nil
		or clause:find("restore%a* .- health") ~= nil
end

local function ClauseHasDealVerb(clause)
	return ContainsAny(clause, DEAL_WORDS)
end

local function IsModifierClause(clause)
	if clause:find("absorbier", 1, true) or clause:find("absorb", 1, true) then
		return true
	end
	-- Keep clauses that explicitly deal damage or heal (e.g. "verursacht 100 Feuerschaden und erhöht erlittenen Feuerschaden um 3%").
	if ClauseHasDealVerb(clause) or ClauseHasHealVerb(clause) then
		return false
	end
	if clause:find("erlittenen%s+[%aäöüß]*schaden")
		or clause:find("wird%s+der%s+[%aäöüß]*schaden")
		or clause:find("verringert%s+den%s+[%aäöüß]+%s+[%aäöüß]*schaden")
		or clause:find("verringert%s+[%aäöüß]*schaden")
		or clause:find("erhöht%s+den%s+[%aäöüß]+%s+[%aäöüß]*schaden")
		or clause:find("erhöht%s+[%aäöüß]*schaden")
		or clause:find("damage%s+caused%s+is%s+reduced")
		or clause:find("damage%s+taken%s+is%s+reduced")
		or clause:find("damage%s+taken%s+is%s+increased")
		or clause:find("damage%s+is%s+reduced")
		or clause:find("damage%s+is%s+increased")
		or clause:find("less damage", 1, true) or clause:find("more damage", 1, true)
		or clause:find("reduces .- damage") or clause:find("increases .- damage") then
		return true
	end
	return false
end

local function FindValueInSnippet(snippet)
	if type(snippet) ~= "string" or snippet == "" then
		return nil
	end
	local lo, hi = snippet:match(NUM_PAT .. "%s+bis%s+" .. NUM_PAT)
	if not lo then
		lo, hi = snippet:match(NUM_PAT .. "%s+to%s+" .. NUM_PAT)
	end
	if not lo then
		lo, hi = snippet:match(NUM_PAT .. "%s*%-%s*" .. NUM_PAT)
	end
	if lo then
		return ParseRangeOrSingle(lo, hi)
	end
	for num, pos in snippet:gmatch(NUM_PAT .. "()") do
		local after = snippet:sub(pos)
		if not after:match("^%s*%%")
			and not after:match("^%s*sek") and not after:match("^%s*sec")
			and not after:match("^%s*min") and not after:match("^%s*meter")
			and not after:match("^%s*yard") and not after:match("^%s*m[%s%.,]")
			and not after:match("^%s*mana") and not after:match("^%s*ziel")
			and not after:match("^%s*target") and not after:match("^%s*gegner")
			and not after:match("^%s*wellen") and not after:match("^%s*wave")
			and not after:match("^%s*auflad") and not after:match("^%s*charge")
			and not after:match("^%s*blitzkugel") and not after:match("^%s*ball") then
			local v = ParseNumber(num)
			if v and v > 0 then
				return v
			end
		end
	end
	return nil
end

local function ExtractGlobalDuration(text)
	local d = text:match("hält%s+" .. NUM_PAT .. "%s+sek")
		or text:match("lasts%s+" .. NUM_PAT .. "%s+sec")
		or text:match(NUM_PAT .. "%s+sek%s+lang")
		or text:match("for%s+" .. NUM_PAT .. "%s+sec")
		or text:match("im%s+verlauf%s+von%s+" .. NUM_PAT .. "%s+sek")
		or text:match("innerhalb%s+von%s+" .. NUM_PAT .. "%s+sek")
		or text:match("dauer%s+beträgt%s+" .. NUM_PAT .. "%s+sek")
	if d then
		return ParseNumber(d)
	end
	-- Short minute durations (e.g. Healing Stream Totem: "1 Min. lang" / "for 1 min")
	local m = text:match("hält%s+" .. NUM_PAT .. "%s+min")
		or text:match("lasts%s+" .. NUM_PAT .. "%s+min")
		or text:match(NUM_PAT .. "%s+min%s+lang")
		or text:match("for%s+" .. NUM_PAT .. "%s+min")
	if m then
		local mins = ParseNumber(m)
		if mins and mins > 0 and mins < LONG_BUFF_MINUTES then
			return mins * 60
		end
	end
	return nil
end

local function AddComponent(result, kind, direct, periodic, duration)
	if kind == "heal" then
		if direct and direct > 0 and result.directHeal == 0 then
			result.directHeal = direct
		end
		if periodic and periodic > 0 and duration and duration > 0 and result.periodicHeal == 0 then
			result.periodicHeal = periodic
			result.periodicHealDur = duration
		end
	else
		if direct and direct > 0 and result.directDmg == 0 then
			result.directDmg = direct
		end
		if periodic and periodic > 0 and duration and duration > 0 and result.periodicDmg == 0 then
			result.periodicDmg = periodic
			result.periodicDmgDur = duration
		end
	end
end

local DIRECT_DMG_PATTERNS = {
	"(" .. RANGE_DE .. "%s+[%aäöüß]+%s+[%aäöüß]*schaden)",
	"(" .. RANGE_DE .. "%s+[%aäöüß]*schaden)",
	"(" .. RANGE_DASH .. "%s+[%aäöüß]+%s+[%aäöüß]*schaden)",
	"(" .. RANGE_DASH .. "%s+[%aäöüß]*schaden)",
	"(%d[%d.,]*%s+[%aäöüß]+%s+[%aäöüß]*schaden)",
	"(%d[%d.,]*%s+[%aäöüß]*schaden)",
	"(" .. RANGE_EN .. "%s+%a+%s+damage)",
	"(" .. RANGE_EN .. "%s+damage)",
	"(" .. RANGE_DASH .. "%s+%a+%s+damage)",
	"(" .. RANGE_DASH .. "%s+damage)",
	"(%d[%d.,]*%s+%a+%s+damage)",
	"(%d[%d.,]*%s+damage)",
}

local function MatchDirectDamagePart(clause)
	for _, pat in ipairs(DIRECT_DMG_PATTERNS) do
		for candidate in clause:gmatch(pat) do
			if FindValueInSnippet(candidate) then
				return candidate
			end
		end
	end
	return nil
end

local DIRECT_HEAL_PATTERNS = {
	"%f[%a]um%s+(" .. RANGE_DE .. ")", "%f[%a]um%s+(" .. RANGE_DASH .. ")", "%f[%a]um%s+(%d[%d.,]*)",
	"%f[%a]for%s+(" .. RANGE_EN .. ")", "%f[%a]for%s+(" .. RANGE_DASH .. ")", "%f[%a]for%s+(%d[%d.,]*)",
	"(" .. RANGE_DE .. ")%s+gesundheit", "(%d[%d.,]*)%s+gesundheit",
	"(" .. RANGE_DE .. ")%s+heilung", "(%d[%d.,]*)%s+heilung",
	"(" .. RANGE_EN .. ")%s+health", "(%d[%d.,]*)%s+health",
	"(" .. RANGE_EN .. ")%s+healing", "(%d[%d.,]*)%s+healing",
}

local function MatchDirectHealPart(healRegion)
	for _, pat in ipairs(DIRECT_HEAL_PATTERNS) do
		local pos = 1
		while true do
			local s, e, cap = healRegion:find(pat, pos)
			if not s then break end
			local after = healRegion:sub(e + 1)
			if not after:match("^%s*%%") and FindValueInSnippet(cap) then
				return cap
			end
			pos = e + 1
		end
	end
	return nil
end

-- Charge-based reactive spells (e.g. Lightning Shield: 3 Kugelblitzen / balls of lightning x damage; Earth Shield).
local function ParseChargeSpell(norm, result)
	local chargeStr = norm:match("(%S+)%s+kugelblitz")
		or norm:match("(%S+)%s+blitzkugel")
		or norm:match("(%S+)%s+balls%s+of%s+lightning")
		or norm:match("(%S+)%s+ball%s+of%s+lightning")
		or norm:match("(%S+)%s+[%aäöüß%-]*aufladung")
		or norm:match("(%S+)%s+charge")
		or norm:match("(%S+)%s+kugel")
	local charges = ParseWordOrNumber(chargeStr)
	if not charges or charges <= 0 or charges > 50 then
		return false
	end
	local found = false
	for sentence in norm:gmatch("([^\n]+)") do
		local clause = sentence:gsub("^%s+", ""):gsub("%s+$", "")
		if clause ~= "" and not IsModifierClause(clause) then
			local dmgPart = MatchDirectDamagePart(clause)
			if dmgPart then
				local v = FindValueInSnippet(dmgPart)
				if v then
					AddComponent(result, "dmg", v * charges)
					result.noPerSec = true
					found = true
				end
			elseif ClauseHasHealVerb(clause) then
				local healPart = MatchDirectHealPart(clause)
				if healPart then
					local v = FindValueInSnippet(healPart)
					if v then
						AddComponent(result, "heal", v * charges)
						result.noPerSec = true
						found = true
					end
				end
			end
		end
	end
	return found
end

local function ParseWaveClause(clause, globalDur, result)
	-- deDE: "Feuert 3 Sek. lang 3 Wellen Arkaner Geschosse ..., die jeweils 24 Arkanschaden verursachen"
	local durStr, waveStr, valPart = clause:match(NUM_PAT .. "%s+sek%s+lang%s+(%S+)%s+wellen.-jeweils%s+([^,]+schaden)")
	if durStr then
		local dur = ParseNumber(durStr)
		local waves = ParseWordOrNumber(waveStr)
		local val = FindValueInSnippet(valPart)
		if dur and dur > 0 and waves and waves > 0 and val then
			AddComponent(result, "dmg", nil, val * waves, dur)
			return true
		end
	end
	-- enUS: "Launches three waves of Arcane Missiles ..., causing 24 Arcane damage per wave"
	local enWaves, enValPart = clause:match("launches%s+(%S+)%s+waves.-([^,]+damage)%s+per%s+wave")
	if enWaves then
		local waves = ParseWordOrNumber(enWaves)
		local val = FindValueInSnippet(enValPart)
		local dur = globalDur or (waves and waves > 0 and waves or nil)
		if waves and waves > 0 and val and dur and dur > 0 then
			AddComponent(result, "dmg", nil, val * waves, dur)
			return true
		end
	end
	return false
end

local function ParseTickClause(clause, globalDur, result)
	-- Interval: "alle 2 sek", "jede sek", "pro sek", "every 2 sec", "each sec", "per sec"
	local intervalStr = clause:match("alle%s+" .. NUM_PAT .. "%s+sek")
		or clause:match("every%s+" .. NUM_PAT .. "%s+sec")
	local interval = intervalStr and ParseNumber(intervalStr) or nil
	if not interval and (clause:find("jede sek", 1, true) or clause:find("pro sek", 1, true)
		or clause:find("each sec", 1, true) or clause:find("per sec", 1, true)
		or clause:find("every sec", 1, true)) then
		interval = 1
	end
	if not interval or interval <= 0 then
		return false
	end
	local dur = ExtractGlobalDuration(clause) or globalDur
	if not dur or dur < interval then
		return false
	end
	local ticks = dur / interval

	-- Drain Life / Siphon Life: "Transfers 10 health every 1 sec..." / "Entzieht/Überträgt ... 10 Gesundheit ..."
	local drainVal = clause:match("transfers%s+" .. NUM_PAT .. "%s+health")
	if drainVal then
		local v = ParseNumber(drainVal)
		if v and v > 0 then
			AddComponent(result, "dmg", nil, v * ticks, dur)
			AddComponent(result, "heal", nil, v * ticks, dur)
			return true
		end
	end
	if (clause:find("entzieht", 1, true) or clause:find("überträgt", 1, true) or clause:find("zieht", 1, true))
		and clause:find("gesundheit", 1, true) then
		local hp = clause:match("(" .. RANGE_DE .. "%s+gesundheit)") or clause:match("(%d[%d.,]*%s+gesundheit)")
		local v = hp and FindValueInSnippet(hp)
		if v then
			AddComponent(result, "dmg", nil, v * ticks, dur)
			AddComponent(result, "heal", nil, v * ticks, dur)
			return true
		end
	end

	-- Periodic damage per tick (tight match right before schaden/damage; first value avoids self+enemy double-count).
	local isHeal = ClauseHasHealVerb(clause)
	local dmgSnippet = MatchDirectDamagePart(clause)
	if dmgSnippet and not isHeal then
		local v = FindValueInSnippet(dmgSnippet)
		if v then
			AddComponent(result, "dmg", nil, v * ticks, dur)
			if clause:find("abgezogene gesundheit erhält", 1, true) then
				AddComponent(result, "heal", nil, v * ticks, dur)
			end
			return true
		end
	end

	-- Periodic heal per tick (Tranquility, Healing Stream Totem, "Heilt alle 2 Sek. 45 Schaden")
	if isHeal then
		local healPart = MatchDirectHealPart(clause) or dmgSnippet
		local v = healPart and FindValueInSnippet(healPart)
		if v then
			AddComponent(result, "heal", nil, v * ticks, dur)
			return true
		end
	end
	return false
end

local function ApplyOverTimePatterns(rest, patterns, isHealContext, result, isGerman)
	local healWord = isGerman and "gesundheit" or "health"
	local dmgWord = isGerman and "schaden" or "damage"
	for _, pat in ipairs(patterns) do
		while true do
			local s, e, valPart, durStr = rest:find(pat)
			if not s then
				break
			end
			local d = ParseNumber(durStr)
			local v = FindValueInSnippet(valPart)
			if d and d > 0 and v then
				local kind = "dmg"
				if valPart:find(healWord, 1, true) or (isHealContext and not valPart:find(dmgWord, 1, true)) then
					kind = "heal"
				end
				AddComponent(result, kind, nil, v, d)
			end
			rest = rest:sub(1, s - 1) .. " " .. rest:sub(e + 1)
		end
	end
	return rest
end

local DE_VAL_BEFORE_TIME_SUFFIXES = {
	"%s+im%s+verlauf%s+von%s+" .. NUM_PAT .. "%s+sek",
	"%s+innerhalb%s+von%s+" .. NUM_PAT .. "%s+sek",
	"%s+über%s+" .. NUM_PAT .. "%s+sek",
}

local DE_VAL_FORMS = {
	"(" .. RANGE_DE .. "%s+[%aäöüß]+%s+[%aäöüß]*schaden)",
	"(" .. RANGE_DE .. "%s+[%aäöüß]*schaden)",
	"(" .. RANGE_DE .. "%s+gesundheit)",
	"(" .. RANGE_DE .. ")",
	"(%d[%d.,]*%s+[%aäöüß]+%s+[%aäöüß]*schaden)",
	"(%d[%d.,]*%s+[%aäöüß]*schaden)",
	"(%d[%d.,]*%s+gesundheit)",
	"(%d[%d.,]*)",
}

local DE_OVER_PATTERNS = {}
for _, suffix in ipairs(DE_VAL_BEFORE_TIME_SUFFIXES) do
	for _, form in ipairs(DE_VAL_FORMS) do
		DE_OVER_PATTERNS[#DE_OVER_PATTERNS + 1] = form .. suffix
	end
end

local EN_OVER_PATTERNS = {
	"(" .. RANGE_EN .. "%s+%a+%s+damage)%s+over%s+" .. NUM_PAT .. "%s+sec",
	"(" .. RANGE_EN .. "%s+damage)%s+over%s+" .. NUM_PAT .. "%s+sec",
	"(" .. RANGE_EN .. "%s+health)%s+over%s+" .. NUM_PAT .. "%s+sec",
	"(" .. RANGE_EN .. ")%s+over%s+" .. NUM_PAT .. "%s+sec",
	"(%d[%d.,]*%s+%a+%s+damage)%s+over%s+" .. NUM_PAT .. "%s+sec",
	"(%d[%d.,]*%s+damage)%s+over%s+" .. NUM_PAT .. "%s+sec",
	"(%d[%d.,]*%s+health)%s+over%s+" .. NUM_PAT .. "%s+sec",
	"(%d[%d.,]*)%s+over%s+" .. NUM_PAT .. "%s+sec",
}

local function StripAndExtractOverTime(clause, isHealContext, result)
	local rest = clause

	-- Classic EN Renew special case: "Heals the target of 45 damage over 15 sec"
	local renewS, renewE, renewVal, renewDur = rest:find("heal%a*.-of%s+(%d[%d.,%s%a%-]-)%s+damage%s+over%s+" .. NUM_PAT .. "%s+sec")
	if renewS then
		local v = FindValueInSnippet(renewVal)
		local d = ParseNumber(renewDur)
		if v and d and d > 0 then
			AddComponent(result, "heal", nil, v, d)
			rest = rest:sub(1, renewS - 1) .. " " .. rest:sub(renewE + 1)
			return rest
		end
	end

	-- deDE: "im Verlauf von / innerhalb von 6 Sek. [um] [weitere/zusätzlich] 12 [Feuer]schaden / Gesundheit"
	for _, prefix in ipairs({ "im%s+verlauf%s+von%s+", "innerhalb%s+von%s+" }) do
		while true do
			local s, e, durStr, tail = rest:find(prefix .. NUM_PAT .. "%s+sek%s+([^,]+)")
			if not s then
				break
			end
			local d = ParseNumber(durStr)
			local v = FindValueInSnippet(tail)
			if d and d > 0 and v then
				local kind = "dmg"
				if tail:find("gesundheit", 1, true) or (isHealContext and not tail:find("schaden", 1, true)) then
					kind = "heal"
				end
				AddComponent(result, kind, nil, v, d)
				rest = rest:sub(1, s - 1) .. " " .. rest:sub(e + 1)
			else
				break
			end
		end
	end

	-- deDE: "12 Sek. lang [für] [weitere] 28 Feuerschaden / Gesundheit" (non-percentage only)
	do
		local s, e, durStr, tail = rest:find(NUM_PAT .. "%s+sek%s+lang%s+([^,]+)")
		if s and not tail:find("verringert", 1, true) and not tail:find("erhöht", 1, true) then
			local d, v = ParseNumber(durStr), FindValueInSnippet(tail)
			if d and d > 0 and v and (tail:find("schaden", 1, true) or tail:find("gesundheit", 1, true) or isHealContext) then
				local isHealOfDmg = isHealContext and not ClauseHasDealVerb(rest)
				local kind = (tail:find("gesundheit", 1, true) or isHealOfDmg) and "heal" or "dmg"
				AddComponent(result, kind, nil, v, d)
				rest = rest:sub(1, s - 1) .. " " .. rest:sub(e + 1)
			end
		end
	end

	-- deDE: "40 Schattenschaden im Verlauf von 12 Sek." / "32 Gesundheit über 12 Sek."
	rest = ApplyOverTimePatterns(rest, DE_OVER_PATTERNS, isHealContext, result, true)

	-- enUS: "12 Fire damage over 6 sec", "another 98 over 21 sec", "for 32 over 12 sec"
	rest = ApplyOverTimePatterns(rest, EN_OVER_PATTERNS, isHealContext, result, false)

	return rest
end

local function ExtractDirectValues(clause, isHealContext, result)
	-- Direct damage, guarding against "Heals ... of X damage" and German "Heilt ... X Schaden".
	local dmgPart = MatchDirectDamagePart(clause)
	if dmgPart then
		local before = clause:sub(1, (clause:find(dmgPart, 1, true) or 1) - 1)
		local isHealOfDamage = (before:find("heal", 1, true) and before:find("of%s*$"))
			or (before:find("heilt", 1, true) and not ClauseHasDealVerb(clause))
		if not isHealOfDamage then
			local v = FindValueInSnippet(dmgPart)
			if v then
				AddComponent(result, "dmg", v)
			end
		end
	end

	if isHealContext then
		local healRegion = clause
		if dmgPart then
			local dmgPos = clause:find(dmgPart, 1, true) or 0
			local afterDmg = clause:sub(dmgPos + #dmgPart)
			if ClauseHasHealVerb(afterDmg) then
				healRegion = afterDmg
			end
		end

		local healPart = MatchDirectHealPart(healRegion)
		if healPart then
			local sPos, ePos = healRegion:find(healPart, 1, true)
			local after = ePos and healRegion:sub(ePos + 1) or ""
			if sPos and not after:match("^%s*%%") then
				local v = FindValueInSnippet(healPart)
				if v then
					AddComponent(result, "heal", v)
				end
			end
		end
	end
end

-- Exposed for tests: parses a spell description into direct/periodic damage & healing.
function Tooltip.ParseSpellDescription(description)
	description = PlainString(description)
	if not description then
		return nil
	end
	local norm = NormalizeDescription(description)
	if IsAlwaysDisqualified(norm) then
		return nil
	end

	local result = {
		directDmg = 0, periodicDmg = 0, periodicDmgDur = 0,
		directHeal = 0, periodicHeal = 0, periodicHealDur = 0,
	}

	-- Charge-based reactive spells (Lightning Shield, Earth Shield) are evaluated before long-buff exclusion.
	if ParseChargeSpell(norm, result) then
		return result
	end

	if HasLongBuffDuration(norm) or IsReactiveNoChargeSpell(norm) then
		return nil
	end

	local globalDur = ExtractGlobalDuration(norm)
	for sentence in norm:gmatch("([^\n]+)") do
		local clause = sentence:gsub("^%s+", ""):gsub("%s+$", "")
		if clause ~= "" and not IsModifierClause(clause) then
			if not ParseWaveClause(clause, globalDur, result)
				and not ParseTickClause(clause, globalDur, result) then
				local isHeal = ClauseHasHealVerb(clause)
				local rest = StripAndExtractOverTime(clause, isHeal, result)
				ExtractDirectValues(rest, isHeal, result)
			end
		end
	end

	local totalDmg = result.directDmg + result.periodicDmg
	local totalHeal = result.directHeal + result.periodicHeal
	if totalDmg > 0 and totalHeal == 0 then
		-- Leech spells whose damage heals the caster (Devouring Plague, Death Coil).
		local pct = norm:match("(%d[%d.,]*)%s*%%%s+des%s+verursachten%s+schadens%s+als%s+gesundheit")
			or norm:match("(%d[%d.,]*)%s*%%%s+of%s+the%s+damage%s+caused%s+in%s+health")
		local ratio = pct and (ParseNumber(pct) or 0) / 100
			or (norm:find("verursachte%s+schaden%s+heilt") or norm:find("damage%s+caused%s+.-heals")) and 1 or nil
		if ratio and ratio > 0 then
			AddComponent(result, "heal", result.directDmg > 0 and result.directDmg * ratio or nil,
				result.periodicDmg > 0 and result.periodicDmg * ratio or nil, result.periodicDmgDur)
			totalHeal = result.directHeal + result.periodicHeal
		end
	end
	if totalDmg <= 0 and totalHeal <= 0 then
		return nil
	end
	return result
end

---------------------------------------------------------------------------
-- Metric computation & formatting
---------------------------------------------------------------------------
local function ComputeMetrics(parsed, mana, castTime)
	local totalDmg = parsed.directDmg + parsed.periodicDmg
	local totalHeal = parsed.directHeal + parsed.periodicHeal
	local metrics = {}
	if mana and mana > 0 then
		if totalDmg > 0 and totalDmg / mana >= MIN_PER_MANA then metrics.dpm = totalDmg / mana end
		if totalHeal > 0 and totalHeal / mana >= MIN_PER_MANA then metrics.hpm = totalHeal / mana end
	end
	if not parsed.noPerSec then
		local effCast = math.max(castTime or 0, GCD)
		local dps = (parsed.directDmg > 0 and parsed.directDmg / effCast or 0)
			+ (parsed.periodicDmg > 0 and parsed.periodicDmgDur > 0 and parsed.periodicDmg / parsed.periodicDmgDur or 0)
		local hps = (parsed.directHeal > 0 and parsed.directHeal / effCast or 0)
			+ (parsed.periodicHeal > 0 and parsed.periodicHealDur > 0 and parsed.periodicHeal / parsed.periodicHealDur or 0)
		if dps >= MIN_PER_SEC then metrics.dps = dps end
		if hps >= MIN_PER_SEC then metrics.hps = hps end
	end
	return (metrics.dpm or metrics.hpm or metrics.dps or metrics.hps) and metrics or nil
end

local function FormatSuffix(dmgVal, dmgFmt, healVal, healFmt)
	local parts = {}
	if dmgVal then
		parts[#parts + 1] = dmgFmt:format(dmgVal)
	end
	if healVal then
		parts[#parts + 1] = healFmt:format(healVal)
	end
	return #parts > 0 and L.TOOLTIP_SPELL_EFFICIENCY_SUFFIX:format(table.concat(parts, " / ")) or nil
end

local function AppendSuffix(line, suffix)
	if not line or not suffix then
		return false
	end
	local text = line:GetText()
	if not PlainString(text) or text:find(suffix, 1, true) then
		return false
	end
	line:SetText(text .. " " .. suffix)
	return true
end

-- Exposed for tests: computes formatted mana/cast suffixes from description, mana and castTime.
function Tooltip.SpellEfficiency(description, mana, castTime)
	local parsed = Tooltip.ParseSpellDescription(description)
	if not parsed then
		return nil
	end
	local metrics = ComputeMetrics(parsed, mana, castTime)
	if not metrics then
		return nil
	end
	metrics.manaSuffix = FormatSuffix(metrics.dpm, L.TOOLTIP_SPELL_DPM, metrics.hpm, L.TOOLTIP_SPELL_HPM)
	metrics.castSuffix = FormatSuffix(metrics.dps, L.TOOLTIP_SPELL_DPS, metrics.hps, L.TOOLTIP_SPELL_HPS)
	return metrics
end

---------------------------------------------------------------------------
-- Tooltip hook
---------------------------------------------------------------------------
local function CollectDescription(tooltip, data, headerEnd)
	local descParts = {}
	local lines = type(data) == "table" and not P.IsSecretData(data) and data.lines
	local descType = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.SpellDescription
	if type(lines) == "table" and not P.IsSecretData(lines) and descType then
		for _, lineData in ipairs(lines) do
			if type(lineData) == "table" and not P.IsSecretData(lineData)
				and ns.Number(lineData.type) == descType then
				local text = PlainString(lineData.leftText)
				if text then
					descParts[#descParts + 1] = text
				end
			end
		end
	end
	if #descParts > 0 then
		return table.concat(descParts, "\n")
	end

	-- Fallback: read tooltip lines after the header lines.
	local numLines = ns.Number(tooltip:NumLines(), 0)
	for i = headerEnd + 1, numLines do
		local line = LeftLine(tooltip, i)
		local text = line and PlainString(line:GetText())
		if text then
			descParts[#descParts + 1] = text
		end
	end
	return #descParts > 0 and table.concat(descParts, "\n") or nil
end

local function OnSpellTooltip(tooltip, data)
	if not Tooltip.db.spellEfficiency or not tooltip or tooltip:IsForbidden() or tooltip.IsEmbedded then
		return
	end
	local numLines = ns.Number(tooltip:NumLines(), 0)
	if numLines < 2 then
		return
	end

	local spellID = type(data) == "table" and not P.IsSecretData(data) and ns.Number(data.id) or nil
	local manaLine, manaCost, isPercentMana
	local castLine, castTime
	local headerEnd = 1
	local limit = math.min(numLines, MAX_HEADER_LINES)

	for i = 2, limit do
		local line = LeftLine(tooltip, i)
		local text = line and PlainString(line:GetText())
		if text then
			local clean = StripFormatting(text)
			if not manaLine then
				local cost, pct = MatchManaLine(clean)
				if cost or pct then
					manaLine, manaCost, isPercentMana = line, cost, pct
					headerEnd = math.max(headerEnd, i)
				end
			end
			if not castLine then
				local ct, instant, channeled = MatchCastLine(clean)
				if ct ~= nil or instant or channeled then
					castLine, castTime = line, ct
					headerEnd = math.max(headerEnd, i)
				end
			end
		end
	end

	local apiMana, isManaSpell = SpellManaFromAPI(spellID)
	if not manaLine and not isManaSpell then
		return
	end
	if (not manaCost or isPercentMana) and apiMana then
		manaCost = apiMana
	end
	if castTime == nil then
		castTime = SpellCastTimeFromAPI(spellID) or 0
	end

	local description = CollectDescription(tooltip, data, headerEnd)
	if not description then
		return
	end

	local metrics = Tooltip.SpellEfficiency(description, manaCost, castTime)
	if not metrics then
		return
	end
	if manaLine and metrics.manaSuffix then
		AppendSuffix(manaLine, metrics.manaSuffix)
	end
	if castLine and metrics.castSuffix then
		AppendSuffix(castLine, metrics.castSuffix)
	end
end

P.OnSpellTooltip = OnSpellTooltip
