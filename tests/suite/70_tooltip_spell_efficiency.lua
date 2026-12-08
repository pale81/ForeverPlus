-- Tooltip: spell efficiency (DPM/HPM after mana line, DPS/HPS after cast time line)
(function()
	local T = ns:GetModule("Tooltip")
	local P = ns.TooltipPrivate
	local saved = {
		T.db.spellEfficiency,
		C_Spell and C_Spell.GetSpellPowerCost,
		C_Spell and C_Spell.GetSpellInfo,
		issecretvalue,
	}

	local function approx(a, b, eps)
		return a ~= nil and math.abs(a - b) <= (eps or 0.02)
	end

	-- 1. Option & NEU badge registration
	assert(T.defaults.spellEfficiency == true, "spellEfficiency defaults to true")
	local opt
	for _, entry in ipairs(T.options) do
		if entry.key == "spellEfficiency" then
			opt = entry
			break
		end
	end
	assert(opt and opt.new == true and type(opt.name) == "string" and opt.name ~= ""
		and type(opt.desc) == "string" and opt.desc ~= "", "spellEfficiency option registered with new = true")
	assert(type(P.OnSpellTooltip) == "function", "OnSpellTooltip hook exported")

	-- 2. Hybrid direct + DoT (Fireball deDE & enUS)
	local fbDE = T.SpellEfficiency(
		"Schleudert einen feurigen Ball, der 89 bis 121 Feuerschaden sowie zusätzlich im Verlauf von 6 Sek. 12 Schaden verursacht.",
		95, 2.5)
	assert(fbDE and approx(fbDE.dpm, 117 / 95) and approx(fbDE.dps, 105 / 2.5 + 12 / 6),
		"Fireball deDE computes direct + DoT DPM and DPS")
	assert(fbDE.manaSuffix == "|cffcccccc(1.23 DPM)|r" and fbDE.castSuffix == "|cffcccccc(44.0 DPS)|r",
		"Fireball deDE formats suffixes")

	local fbEN = T.SpellEfficiency(
		"Hurls a fiery ball that causes 89 to 121 Fire damage and an additional 12 Fire damage over 6 sec.",
		95, 2.5)
	assert(fbEN and approx(fbEN.dpm, 117 / 95) and approx(fbEN.dps, 105 / 2.5 + 12 / 6),
		"Fireball enUS computes direct + DoT DPM and DPS")

	-- 3. Direct damage with slow percentage & Chain Lightning with jump reduction
	local frostDE = T.SpellEfficiency(
		"Schleudert einen Frostblitz auf den Gegner, der 18 bis 20 Frostschaden verursacht und die Bewegungsgeschwindigkeit 5 Sek. lang um 40% verringert.",
		25, 1.5)
	assert(frostDE and approx(frostDE.dpm, 19 / 25) and approx(frostDE.dps, 19 / 1.5) and not frostDE.hpm,
		"Frostbolt deDE ignores slow percentage and duration")

	local chainDE = T.SpellEfficiency(
		"Schleudert einen Blitzschlag auf den Gegner, der 191 bis 217 Naturschaden verursacht und danach auf in der Nähe befindliche Gegner überspringt. Bei jedem Sprung wird der Schaden um 30% verringert. Wirkt sich auf insgesamt 3 Ziele aus.",
		280, 2.5)
	assert(chainDE and approx(chainDE.dpm, 204 / 280) and approx(chainDE.dps, 204 / 2.5),
		"Chain Lightning deDE ignores jump reduction percentage and target count")

	-- Instant direct spell uses 1.5s GCD
	local shockDE = T.SpellEfficiency(
		"Schockt das Ziel sofort mit erschütternder Kraft und verursacht 19 bis 21 Naturschaden.",
		30, 0)
	assert(shockDE and approx(shockDE.dpm, 20 / 30) and approx(shockDE.dps, 20 / 1.5),
		"Instant direct damage uses 1.5s GCD for DPS")

	-- Real German client wording: "Punkte" / "Punkt(e)", "Spontanzauber", "Sek. wirken", Earth Shock, Flame Shock, Frost Shock
	local earthShockDE = T.SpellEfficiency(
		"Schockt das Ziel sofort mit erschütternder Kraft und fügt ihm 17 bis 19 Punkte Naturschaden zu. Unterbricht außerdem das Wirken von Zaubern und verhindert 2 Sek. lang, dass Zauber derselben Schule gewirkt werden können.",
		30, 0)
	assert(earthShockDE and approx(earthShockDE.dpm, 18 / 30) and approx(earthShockDE.dps, 18 / 1.5),
		"Earth Shock deDE with 'Punkte Naturschaden' and interrupt clause")

	local earthShockParen = T.SpellEfficiency(
		"Schockt das Ziel sofort mit erschütternder Kraft und verursacht 17 bis 19 Punkt(e) Naturschaden.",
		30, 0)
	assert(earthShockParen and approx(earthShockParen.dpm, 18 / 30) and approx(earthShockParen.dps, 18 / 1.5),
		"Earth Shock deDE with 'Punkt(e) Naturschaden'")

	local flameShockDE = T.SpellEfficiency(
		"Versengt das Ziel sofort mit Feuer, verursacht 25 Punkte Feuerschaden und 28 Punkte Feuerschaden im Verlauf von 12 Sek.",
		55, 0)
	assert(flameShockDE and approx(flameShockDE.dpm, 53 / 55) and approx(flameShockDE.dps, 25 / 1.5 + 28 / 12),
		"Flame Shock deDE with amount before 'im Verlauf von 12 Sek.'")

	local frostShockDE = T.SpellEfficiency(
		"Schockt das Ziel sofort mit Frost, verursacht 45 bis 49 Punkte Frostschaden und verringert 8 Sek. lang das Bewegungstempo um 50%.",
		115, 0)
	assert(frostShockDE and approx(frostShockDE.dpm, 47 / 115) and approx(frostShockDE.dps, 47 / 1.5),
		"Frost Shock deDE with 'Punkte Frostschaden' and slow")

	-- Lightning Shield (deDE & enUS): 3 Kugelblitzen/balls x per-hit damage -> DPM only, no bogus DPS
	local lsDE = T.SpellEfficiency(
		"Der Zaubernde ist von 3 Kugelblitzen umgeben. Wenn der Zaubernde von einem Nahkampf-, Fernkampf- oder Zauberangriff getroffen wird, wird der Angreifende getroffen und erleidet 41 Naturschaden. Dies kostet einen Kugelblitz. Es wird immer nur ein einzelner Kugelblitz alle paar Sekunden abgefeuert. Hält 10 Min. lang an.",
		69, 0)
	assert(lsDE and approx(lsDE.dpm, 123 / 69) and lsDE.dps == nil and lsDE.castSuffix == nil,
		"Lightning Shield deDE multiplies 3 Kugelblitzen x 41 damage for DPM without bogus DPS")

	local lsEN = T.SpellEfficiency(
		"The caster is surrounded by 3 balls of lightning. When a spell, melee or ranged attack hits the caster, the attacker will be struck for 13 Nature damage. This expends one lightning ball. Lasts 10 min.",
		45, 0)
	assert(lsEN and approx(lsEN.dpm, 39 / 45) and lsEN.dps == nil and lsEN.castSuffix == nil,
		"Lightning Shield enUS multiplies 3 balls x 13 damage for DPM without bogus DPS")

	-- Shaman totems: ignore totem HP ("mit 5 Gesundheit" / "with 5 health"), support 1 min duration
	local magmaDE = T.SpellEfficiency(
		"Beschwört zu Füßen des Zaubernden 20 Sek. lang ein Magmatotem mit 5 Gesundheit, das alle 2 Sek. Gegnern im Umkreis von 8 Metern 22 Punkte Feuerschaden zufügt.",
		180, 0)
	assert(magmaDE and approx(magmaDE.dpm, 220 / 180) and approx(magmaDE.dps, 11),
		"Magma Totem deDE ignores totem health and multiplies 10 ticks x 22")

	local magmaEN = T.SpellEfficiency(
		"Summons a Magma Totem with 5 health at the feet of the caster for 20 sec that causes 22 Fire damage to creatures within 8 yards every 2 seconds.",
		180, 0)
	assert(magmaEN and approx(magmaEN.dpm, 220 / 180) and approx(magmaEN.dps, 11),
		"Magma Totem enUS ignores totem health and handles 'every 2 seconds'")

	local hstDE = T.SpellEfficiency(
		"Beschwört zu Füßen des Zaubernden 1 Min. lang ein Totem des heilenden Flusses mit 5 Gesundheit, das Gruppenmitglieder im Umkreis von 20 Metern alle 2 Sek. um 6 Punkte Gesundheit heilt.",
		40, 0)
	assert(hstDE and approx(hstDE.hpm, 180 / 40) and approx(hstDE.hps, 3.0) and not hstDE.dpm,
		"Healing Stream Totem deDE handles 1 min duration and ignores totem HP")

	local fnTotemDE = T.SpellEfficiency(
		"Beschwört zu Füßen des Zaubernden ein Totem der Feuernova mit 5 Gesundheit, das nach 5 Sek. explodiert und Gegnern im Umkreis von 10 Metern 48 bis 56 Punkte Feuerschaden zufügt.",
		115, 0)
	assert(fnTotemDE and approx(fnTotemDE.dpm, 52 / 115),
		"Fire Nova Totem deDE ignores totem HP and parses explosion damage")

	-- Other classes: Siphon Life deDE, Holy Shock enUS, Improved Scorch debuff clause, Corruption amount-first
	local siphonDE = T.SpellEfficiency(
		"Überträgt alle 3 Sek. 15 Gesundheit vom Ziel auf den Zaubernden. Hält 30 Sek. lang an.",
		150, 0)
	assert(siphonDE and approx(siphonDE.dpm, 150 / 150) and approx(siphonDE.hpm, 150 / 150)
		and approx(siphonDE.dps, 5) and approx(siphonDE.hps, 5),
		"Siphon Life deDE parses 'Überträgt ... Gesundheit'")

	local holyShockEN = T.SpellEfficiency(
		"Blasts the target with Holy energy, causing 204 to 220 Holy damage to an enemy, or 204 to 220 healing to an ally.",
		225, 0)
	assert(holyShockEN and approx(holyShockEN.dpm, 212 / 225) and approx(holyShockEN.hpm, 212 / 225),
		"Holy Shock enUS parses both damage and 'X healing'")

	local scorchDE = T.SpellEfficiency(
		"Versengt den Gegner und verursacht 100 Punkte Feuerschaden und erhöht den erlittenen Feuerschaden 30 Sek. lang um 3%.",
		50, 1.5)
	assert(scorchDE and approx(scorchDE.dpm, 2.0) and approx(scorchDE.dps, 100 / 1.5),
		"Spell dealing damage + percentage vulnerability debuff is not discarded")

	local corrDE = T.SpellEfficiency(
		"Verdirbt das Ziel und verursacht 40 Punkte Schattenschaden innerhalb von 12 Sek.",
		35, 2.0)
	assert(corrDE and approx(corrDE.dpm, 40 / 35) and approx(corrDE.dps, 40 / 12),
		"Corruption deDE with amount before 'innerhalb von 12 Sek.'")

	-- 4. Direct heal with localized thousands separators (1.013 / 1,013)
	local ghDE = T.SpellEfficiency(
		"Ein langsamer Zauber, der ein einzelnes Ziel um 899 bis 1.013 Gesundheit heilt.",
		370, 3.0)
	assert(ghDE and approx(ghDE.hpm, 956 / 370) and approx(ghDE.hps, 956 / 3.0) and not ghDE.dpm,
		"Greater Heal deDE handles dot thousands separator")

	local ghEN = T.SpellEfficiency(
		"A slow casting spell that heals a single target for 899 to 1,013.",
		370, 3.0)
	assert(ghEN and approx(ghEN.hpm, 956 / 370) and approx(ghEN.hps, 956 / 3.0) and not ghEN.dpm,
		"Greater Heal enUS handles comma thousands separator")

	local lhEN = T.SpellEfficiency("Heal your target for 46 to 56.", 30, 1.5)
	assert(lhEN and approx(lhEN.hpm, 51 / 30) and approx(lhEN.hps, 51 / 1.5),
		"Lesser Heal enUS with imperative 'Heal' works")

	-- 5. Hybrid direct + HoT (Regrowth deDE & enUS)
	local regDE = T.SpellEfficiency(
		"Heilt ein befreundetes Ziel um 84 bis 98 und im Verlauf von 21 Sek. um weitere 98 Gesundheit.",
		120, 2.0)
	assert(regDE and approx(regDE.hpm, 189 / 120) and approx(regDE.hps, 91 / 2.0 + 98 / 21.0),
		"Regrowth deDE includes direct + HoT in HPM and HPS")

	local regEN = T.SpellEfficiency(
		"Heals a friendly target for 84 to 98 and another 98 over 21 sec.",
		120, 2.0)
	assert(regEN and approx(regEN.hpm, 189 / 120) and approx(regEN.hps, 91 / 2.0 + 98 / 21.0),
		"Regrowth enUS includes direct + HoT in HPM and HPS")

	-- 6. Pure DoT & pure HoT (including Classic EN Renew 'heals of X damage')
	local swpDE = T.SpellEfficiency(
		"Ein Wort der Dunkelheit, das im Verlauf von 18 Sek. 30 Schattenschaden verursacht.",
		25, 0)
	assert(swpDE and approx(swpDE.dpm, 30 / 25) and approx(swpDE.dps, 30 / 18),
		"Shadow Word: Pain deDE divides DPS by DoT duration")

	local rejDE = T.SpellEfficiency("Heilt das Ziel im Verlauf von 12 Sek. um 32.", 25, 0)
	assert(rejDE and approx(rejDE.hpm, 32 / 25) and approx(rejDE.hps, 32 / 12) and not rejDE.dpm,
		"Rejuvenation deDE computes HoT HPM and HPS")

	local renewEN = T.SpellEfficiency("Heals the target of 45 damage over 15 sec.", 30, 0)
	assert(renewEN and approx(renewEN.hpm, 45 / 30) and approx(renewEN.hps, 45 / 15) and not renewEN.dpm,
		"Classic EN Renew ('of 45 damage') is recognized as healing, not damage")

	-- 7. Channeled, per-tick and wave spells
	local mfDE = T.SpellEfficiency(
		"Greift den Geist des Ziels mit Schattenenergie an und verursacht im Verlauf von 3 Sek. 75 Schattenschaden, während die Bewegungsgeschwindigkeit des Ziels um 50% verringert wird.",
		45, 0)
	assert(mfDE and approx(mfDE.dpm, 75 / 45) and approx(mfDE.dps, 75 / 3),
		"Mind Flay deDE computes channeled DPM and DPS")

	local tranqDE = T.SpellEfficiency(
		"Heilt alle Gruppenmitglieder im Umkreis von 30 Metern alle 2 Sek. um 94 Gesundheit. Hält 10 Sek. lang an.",
		375, 0)
	assert(tranqDE and approx(tranqDE.hpm, 470 / 375) and approx(tranqDE.hps, 470 / 10),
		"Tranquility deDE multiplies tick heal by ticks over duration")

	local hellEN = T.SpellEfficiency(
		"Ignites the area surrounding the caster, causing 83 Fire damage to himself and 83 Fire damage to all nearby enemies every 1 sec. Lasts 15 sec.",
		670, 0)
	assert(hellEN and approx(hellEN.dpm, 1245 / 670) and approx(hellEN.dps, 83),
		"Hellfire enUS counts enemy tick once, not doubled with self-damage")

	local amDE = T.SpellEfficiency(
		"Feuert 3 Sek. lang 3 Wellen Arkaner Geschosse auf den Gegner ab, die jeweils 24 Arkanschaden verursachen.",
		85, 0)
	assert(amDE and approx(amDE.dpm, 72 / 85) and approx(amDE.dps, 24),
		"Arcane Missiles deDE multiplies wave damage by wave count")

	local amEN = T.SpellEfficiency(
		"Launches three waves of Arcane Missiles at the enemy, causing 24 Arcane damage per wave.",
		85, 0)
	assert(amEN and approx(amEN.dpm, 72 / 85) and approx(amEN.dps, 24),
		"Arcane Missiles enUS parses number word 'three'")

	local drainEN = T.SpellEfficiency(
		"Transfers 10 health every 1 sec from the target to the caster. Lasts 5 sec.",
		55, 0)
	assert(drainEN and approx(drainEN.dpm, 50 / 55) and approx(drainEN.hpm, 50 / 55)
		and approx(drainEN.dps, 10) and approx(drainEN.hps, 10),
		"Drain Life enUS reports both damage and healing efficiency")

	-- 8. Combined damage + healing spell (Holy Nova deDE & enUS)
	local novaDE = T.SpellEfficiency(
		"Verursacht eine Explosion heiligen Lichts um den Zaubernden herum, die allen Gegnern innerhalb von 10 Metern 28 bis 32 Heiligschaden zufügt. Zusätzlich werden alle Gruppenmitglieder innerhalb von 10 Metern um 52 bis 60 Gesundheit geheilt.",
		185, 0)
	assert(novaDE and approx(novaDE.dpm, 30 / 185) and approx(novaDE.hpm, 56 / 185)
		and approx(novaDE.dps, 30 / 1.5) and approx(novaDE.hps, 56 / 1.5),
		"Holy Nova deDE computes both DPM/HPM and DPS/HPS")
	assert(novaDE.manaSuffix == "|cffcccccc(0.16 DPM / 0.30 HPM)|r"
		and novaDE.castSuffix == "|cffcccccc(20.0 DPS / 37.3 HPS)|r",
		"Holy Nova deDE formats dual suffixes")

	local novaEN = T.SpellEfficiency(
		"Causes an explosion of holy light around the caster, causing 28 to 32 Holy damage to all enemy targets within 10 yards and healing all party members within 10 yards for 52 to 60.",
		185, 0)
	assert(novaEN and approx(novaEN.dpm, 30 / 185) and approx(novaEN.hpm, 56 / 185)
		and approx(novaEN.dps, 30 / 1.5) and approx(novaEN.hps, 56 / 1.5),
		"Holy Nova enUS computes both DPM/HPM and DPS/HPS")

	-- 9. Disqualified spells (shields, buffs, modifiers, resurrection, life tap, mana burn, weapon damage)
	for _, sample in ipairs({
		"Zieht einen Schild um ein befreundetes Ziel, der 30 Sek. lang 44 Schaden absorbiert.",
		"Draws on the soul of the party member to shield them, absorbing 44 damage. Lasts 30 sec.",
		"Absorbiert 30 Sek. lang 165 Feuerschaden.",
		"Absorbs 120 physical damage, draining mana instead.",
		"Erhöht die Intelligenz des Ziels 30 Min. lang um 2.",
		"Verringert den verursachten Schaden des Ziels 2 Min. lang um 2.",
		"Target's damage caused is reduced by 2 for 2 min.",
		"Erhöht die Rüstung um 210, erhöht den Schattenwiderstand um 3 und stellt alle 5 Sek. 7 Gesundheit wieder her. Hält 30 Min. lang an.",
		"Dornen sprießen aus dem befreundeten Ziel und fügen Angreifern bei einem Treffer 3 Naturschaden zu. Hält 10 Min. lang an.",
		"Erweckt einen toten Spieler mit 70 Gesundheit und 135 Mana wieder zum Leben.",
		"Brings a dead player back to life with 70 health and 135 mana.",
		"Wandelt 30 Gesundheit in 30 Mana um.",
		"Converts 30 health into 30 mana.",
		"Zerstört 198 bis 210 Mana eines Ziels. Für jeden auf diese Weise zerstörten Punkt Mana erleidet das Ziel 0,5 Schaden.",
		"Destroy 198 to 210 mana from a target. For each mana destroyed in this way, the target will take 0.5 Shadow damage.",
		"Ein starker Schlag, der Waffenschaden plus 15 Schaden verursacht.",
		"A strong attack that increases melee damage by 15 weapon damage.",
	}) do
		assert(T.ParseSpellDescription(sample) == nil, "disqualified spell ignored: " .. sample)
	end

	-- 10. Full OnSpellTooltip hook: appends to mana & cast lines, idempotent, toggleable, secret-safe
	local function MakeSpellTooltip(lines, forbidden)
		local tt = {
			lines = lines,
			forbidden = forbidden or false,
			GetName = function() return "TestSpellTT" end,
			NumLines = function(self) return #self.lines end,
			IsForbidden = function(self) return self.forbidden end,
			GetLeftLine = function(self, i)
				if not self.lines[i] then return nil end
				return {
					GetText = function() return self.lines[i] end,
					SetText = function(_, t) self.lines[i] = t end,
				}
			end,
		}
		return tt
	end

	T.db.spellEfficiency = true
	local tt = MakeSpellTooltip({
		"Feuerball",
		"95 Mana",
		"2,5 Sek. Zauberzeit",
		"Schleudert einen feurigen Ball, der 89 bis 121 Feuerschaden sowie zusätzlich im Verlauf von 6 Sek. 12 Schaden verursacht.",
	})
	P.OnSpellTooltip(tt, { id = 145 })
	assert(tt.lines[2] == "95 Mana |cffcccccc(1.23 DPM)|r", "DPM appended behind mana line")
	assert(tt.lines[3] == "2,5 Sek. Zauberzeit |cffcccccc(44.0 DPS)|r", "DPS appended behind cast time line")

	-- Idempotence: second call must not append duplicates
	P.OnSpellTooltip(tt, { id = 145 })
	assert(tt.lines[2] == "95 Mana |cffcccccc(1.23 DPM)|r", "second call does not duplicate DPM")
	assert(tt.lines[3] == "2,5 Sek. Zauberzeit |cffcccccc(44.0 DPS)|r", "second call does not duplicate DPS")

	-- Percentage mana falls back to C_Spell.GetSpellPowerCost
	C_Spell = C_Spell or {}
	C_Spell.GetSpellPowerCost = function(id)
		if id == 777 then
			return { { type = 0, name = "MANA", cost = 200 } }
		end
	end
	local pctTT = MakeSpellTooltip({
		"Große Heilung",
		"5 % Grundmana",
		"3 Sek. Zauberzeit",
		"Heilt ein einzelnes Ziel um 400 Gesundheit.",
	})
	P.OnSpellTooltip(pctTT, { id = 777 })
	assert(pctTT.lines[2] == "5 % Grundmana |cffcccccc(2.00 HPM)|r", "percent mana uses C_Spell.GetSpellPowerCost")
	assert(pctTT.lines[3] == "3 Sek. Zauberzeit |cffcccccc(133.3 HPS)|r", "cast line shows HPS")

	-- Non-mana rage ability is untouched
	local rageTT = MakeSpellTooltip({
		"Spalten",
		"20 Wut",
		"Sofortzauber",
		"Verursacht 50 körperlichen Schaden.",
	})
	P.OnSpellTooltip(rageTT, { id = 888 })
	assert(rageTT.lines[2] == "20 Wut" and rageTT.lines[3] == "Sofortzauber", "non-mana rage spell left untouched")

	-- Free-cast mana spell (0 mana cost via API, no mana line): still shows DPS behind cast time
	C_Spell.GetSpellPowerCost = function(id)
		if id == 778 then
			return { { type = 0, name = "MANA", cost = 0 } }
		end
	end
	local freeTT = MakeSpellTooltip({
		"Frostblitz",
		"1,5 Sek. Zauberzeit",
		"Schleudert einen Frostblitz auf den Gegner, der 29 bis 31 Frostschaden verursacht.",
	})
	P.OnSpellTooltip(freeTT, { id = 778 })
	assert(freeTT.lines[2] == "1,5 Sek. Zauberzeit |cffcccccc(20.0 DPS)|r",
		"0-mana cast of a mana spell omits DPM but still appends DPS")

	-- SpellDescription line in tooltipData.lines takes precedence over fallback scanning
	local savedDescEnum = Enum.TooltipDataLineType and Enum.TooltipDataLineType.SpellDescription
	Enum.TooltipDataLineType = Enum.TooltipDataLineType or {}
	Enum.TooltipDataLineType.SpellDescription = 34
	local dataTT = MakeSpellTooltip({
		"Blitzschlag",
		"1.250 Mana",
		"2,5 Sek. Zauberzeit",
		"Benötigt Stufe 60",
		"Schleudert einen Blitzschlag für 400 bis 600 Naturschaden.",
	})
	P.OnSpellTooltip(dataTT, {
		id = 999,
		lines = {
			{ type = 13, leftText = "Blitzschlag" },
			{ type = 0, leftText = "1.250 Mana" },
			{ type = 0, leftText = "2,5 Sek. Zauberzeit" },
			{ type = 34, leftText = "Schleudert einen Blitzschlag, der 400 bis 600 Naturschaden verursacht." },
		},
	})
	assert(dataTT.lines[2] == "1.250 Mana |cffcccccc(0.40 DPM)|r", "thousands-dot mana parsed and DPM appended")
	assert(dataTT.lines[3] == "2,5 Sek. Zauberzeit |cffcccccc(200.0 DPS)|r", "DPS appended from SpellDescription line")
	Enum.TooltipDataLineType.SpellDescription = savedDescEnum

	-- Real German client cast labels ("Wirken in 2,5 Sek.", "Spontanzauber", "Sek. wirken") and NBSP (\194\160)
	local savedCastSec = _G.SPELL_CAST_TIME_SEC
	_G.SPELL_CAST_TIME_SEC = "Wirken in %.3g Sek."
	local lbRank4TT = MakeSpellTooltip({
		"Blitzschlag",
		"55 Mana",
		"Wirken in 2,5 Sek.",
		"Schleudert einen Blitz auf das Ziel und fügt ihm 74 bis 85 Punkt(e) Naturschaden zu.",
	})
	P.OnSpellTooltip(lbRank4TT, { id = 915 })
	assert(lbRank4TT.lines[2] == "55 Mana |cffcccccc(1.45 DPM)|r", "Lightning Bolt Rank 4 appends 1.45 DPM")
	assert(lbRank4TT.lines[3] == "Wirken in 2,5 Sek. |cffcccccc(31.8 DPS)|r",
		"Lightning Bolt Rank 4 appends 31.8 DPS behind 'Wirken in 2,5 Sek.'")
	-- Dynamic SPELL_CAST_TIME_SEC also works for custom printf templates (e.g. %.3g)
	_G.SPELL_CAST_TIME_SEC = "Zauberzeit %.3g Sek."
	local customCastTT = MakeSpellTooltip({
		"Blitzschlag",
		"55 Mana",
		"Zauberzeit 2,5 Sek.",
		"Schleudert einen Blitz auf das Ziel und fügt ihm 74 bis 85 Punkt(e) Naturschaden zu.",
	})
	P.OnSpellTooltip(customCastTT, { id = 915 })
	assert(customCastTT.lines[3] == "Zauberzeit 2,5 Sek. |cffcccccc(31.8 DPS)|r",
		"CastSecGlobalPattern handles %.3g printf format cleanly")
	_G.SPELL_CAST_TIME_SEC = savedCastSec

	-- German "Heilt ... Punkt(e) Schaden" (healing, not damage) and Earth Shield charges
	local healDmgDE = T.SpellEfficiency("Heilt 15 Sek. lang 45 Punkt(e) Schaden.", 30, 0)
	assert(healDmgDE and approx(healDmgDE.hpm, 45 / 30) and approx(healDmgDE.hps, 45 / 15) and not healDmgDE.dpm,
		"German 'Heilt 15 Sek. lang 45 Punkt(e) Schaden' is healing, not damage")

	local earthShieldDE = T.SpellEfficiency(
		"Schützt das Ziel mit einem Erdschild, der die erhöhte Zauberdauer durch erlittenen Schaden um 100% verringert und Angriffe das geschützte Ziel um 150 heilen lässt. 6 Aufladungen. Hält 10 Min. lang an.",
		300, 0)
	assert(earthShieldDE and approx(earthShieldDE.hpm, 900 / 300) and earthShieldDE.hps == nil,
		"Earth Shield deDE skips 'um 100%' and multiplies 6 charges x 150 heal for HPM without bogus HPS")

	local holyShieldDE = T.SpellEfficiency(
		"Erhöht 10 Sek. lang die Blockchance um 30% und fügt jedem geblockten Angreifer 65 Punkte Heiligschaden zu. 4 Aufladungen.",
		150, 0)
	assert(holyShieldDE and approx(holyShieldDE.dpm, 260 / 150) and holyShieldDE.dps == nil,
		"Holy Shield deDE computes DPM without bogus DPS")

	-- German "Stellt ... Gesundheit wieder her", Volley/Salve/Mend Pet per-second ticks, and leech spells
	local restoreDE = T.SpellEfficiency("Stellt sofort 250 Punkt(e) Gesundheit wieder her.", 100, 0)
	assert(restoreDE and approx(restoreDE.hpm, 2.5) and approx(restoreDE.hps, 250 / 1.5),
		"German 'Stellt sofort X Gesundheit wieder her' computes HPM and HPS")

	local salveDE = T.SpellEfficiency(
		"Lässt im Verlauf von 6 Sek. fortwährend Pfeile auf das Zielgebiet niederregnen und fügt getroffenen Gegnern jede Sek. 47 Punkte Arkanschaden zu.",
		350, 0)
	assert(salveDE and approx(salveDE.dpm, 282 / 350) and approx(salveDE.dps, 47),
		"Salve deDE multiplies per-second ticks over 'im Verlauf von 6 Sek.'")

	local volleyEN = T.SpellEfficiency(
		"Continuously fires a volley of ammo at the target area, causing 47 Arcane damage to enemy targets within 8 yards every second for 6 sec.",
		350, 0)
	assert(volleyEN and approx(volleyEN.dpm, 282 / 350) and approx(volleyEN.dps, 47),
		"Volley enUS recognizes 'every second' ticks")

	local mendPetEN = T.SpellEfficiency("Heals your pet 20 health every second while you focus. Lasts 5 sec.", 50, 0)
	assert(mendPetEN and approx(mendPetEN.hpm, 100 / 50) and approx(mendPetEN.hps, 20),
		"Mend Pet enUS multiplies 5 ticks x 20 health")

	local dpDE = T.SpellEfficiency(
		"Befällt das Ziel mit einer Krankheit, die im Verlauf von 24 Sek. 152 Punkte Schattenschaden verursacht. Der durch die Verschlingende Seuche verursachte Schaden heilt den Zaubernden.",
		215, 0)
	assert(dpDE and approx(dpDE.dpm, 152 / 215) and approx(dpDE.hpm, 152 / 215)
		and approx(dpDE.dps, 152 / 24) and approx(dpDE.hps, 152 / 24),
		"Devouring Plague deDE reports both damage and self-heal efficiency")

	local dcDE = T.SpellEfficiency(
		"Lässt das gegnerische Ziel 3 Sek. lang vor Furcht fliehen, fügt ihm 244 Punkte Schattenschaden zu und stellt beim Zaubernden 100% des verursachten Schadens als Gesundheit wieder her.",
		430, 0)
	assert(dcDE and approx(dcDE.dpm, 244 / 430) and approx(dcDE.hpm, 244 / 430)
		and approx(dcDE.dps, 244 / 1.5) and approx(dcDE.hps, 244 / 1.5),
		"Death Coil deDE reports both damage and 100% leech healing efficiency")

	local realDeTT = MakeSpellTooltip({
		"Erdschock",
		"30\194\160Mana",
		"Spontanzauber",
		"Schockt das Ziel sofort mit erschütternder Kraft und fügt ihm 17 bis 19 Punkte Naturschaden zu.",
	})
	P.OnSpellTooltip(realDeTT, { id = 8042 })
	assert(realDeTT.lines[2] == "30\194\160Mana |cffcccccc(0.60 DPM)|r", "Earth Shock deDE appends DPM with NBSP")
	assert(realDeTT.lines[3] == "Spontanzauber |cffcccccc(12.0 DPS)|r", "Earth Shock deDE appends DPS behind Spontanzauber")

	local wirkenTT = MakeSpellTooltip({
		"Welle der Heilung",
		"25 Mana",
		"1,5\194\160Sek. wirken",
		"Heilt ein befreundetes Ziel um 36 bis 47 Punkt(e).",
	})
	P.OnSpellTooltip(wirkenTT, { id = 331 })
	assert(wirkenTT.lines[2] == "25 Mana |cffcccccc(1.66 HPM)|r", "Healing Wave deDE appends HPM")
	assert(wirkenTT.lines[3] == "1,5\194\160Sek. wirken |cffcccccc(27.7 HPS)|r", "Healing Wave deDE appends HPS behind 'Sek. wirken'")

	local lsTT = MakeSpellTooltip({
		"Blitzschlagschild",
		"69 Mana",
		"Spontan",
		"Der Zaubernde ist von 3 Kugelblitzen umgeben. Wenn der Zaubernde von einem Nahkampf-, Fernkampf- oder Zauberangriff getroffen wird, wird der Angreifende getroffen und erleidet 41 Naturschaden. Dies kostet einen Kugelblitz. Es wird immer nur ein einzelner Kugelblitz alle paar Sekunden abgefeuert. Hält 10 Min. lang an.",
	})
	P.OnSpellTooltip(lsTT, { id = 905 })
	assert(lsTT.lines[2] == "69 Mana |cffcccccc(1.78 DPM)|r", "Lightning Shield Rank 3 appends 1.78 DPM behind Mana")
	assert(lsTT.lines[3] == "Spontan", "Lightning Shield Rank 3 does not append bogus DPS behind Spontan")

	-- Buff reminder tooltip uses the highest learned rank when the button casts by spell name
	local Buffs = ns:GetModule("Buffs")
	local createBtn = Buffs and ns.BuffsPrivate and ns.BuffsPrivate.CreateButton
	local buttonOnEnter = createBtn and uv(createBtn, "ButtonOnEnter")
	assert(type(buttonOnEnter) == "function", "Buffs ButtonOnEnter found")
	local savedSB = {
		C_SpellBook.GetNumSpellBookSkillLines,
		C_SpellBook.GetSpellBookSkillLineInfo,
		C_SpellBook.GetSpellBookItemInfo,
		Enum.SpellBookSpellBank,
		Enum.SpellBookItemType,
		GameTooltip.SetOwner,
		GameTooltip.SetSpellBookItem,
		GameTooltip.SetSpellByID,
		GameTooltip.Show,
	}
	Enum.SpellBookSpellBank = { Player = 0 }
	Enum.SpellBookItemType = { Spell = 1 }
	C_SpellBook.GetNumSpellBookSkillLines = function() return 1 end
	C_SpellBook.GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = 2 } end
	C_SpellBook.GetSpellBookItemInfo = function(slot)
		if slot == 1 then
			return { itemType = 1, spellID = 324, name = "Blitzschlagschild", subName = "Rang 1" }
		elseif slot == 2 then
			return { itemType = 1, spellID = 905, name = "Blitzschlagschild", subName = "Rang 3" }
		end
	end
	local bookCall, idCall
	GameTooltip.SetOwner = function() end
	GameTooltip.Show = function() end
	GameTooltip.SetSpellBookItem = function(_, slot, bank) bookCall = { slot, bank } end
	GameTooltip.SetSpellByID = function(_, id, isPet, showSubtext) idCall = { id, isPet, showSubtext } end
	buttonOnEnter({
		spellID = 324,
		GetAttribute = function(_, attr) return attr == "spell" and "Blitzschlagschild" or nil end,
	})
	assert(bookCall and bookCall[1] == 2 and bookCall[2] == 0 and idCall == nil,
		"Buff reminder tooltip opens highest learned rank slot (Rank 3) instead of Rank 1")
	bookCall, idCall = nil, nil
	buttonOnEnter({
		spellID = 19740,
		GetAttribute = function(_, attr) return attr == "spell" and 19740 or nil end,
	})
	assert(bookCall == nil and idCall and idCall[1] == 19740 and idCall[3] == true,
		"Numeric spell attribute (low-level blessing) keeps exact spellID with subtext")
	C_SpellBook.GetNumSpellBookSkillLines, C_SpellBook.GetSpellBookSkillLineInfo, C_SpellBook.GetSpellBookItemInfo,
		Enum.SpellBookSpellBank, Enum.SpellBookItemType, GameTooltip.SetOwner, GameTooltip.SetSpellBookItem,
		GameTooltip.SetSpellByID, GameTooltip.Show = unpack(savedSB, 1, 9)

	-- Option off leaves tooltip untouched
	T.db.spellEfficiency = false
	local offTT = MakeSpellTooltip({
		"Feuerball",
		"95 Mana",
		"2,5 Sek. Zauberzeit",
		"Schleudert einen feurigen Ball, der 89 bis 121 Feuerschaden verursacht.",
	})
	P.OnSpellTooltip(offTT, { id = 145 })
	assert(offTT.lines[2] == "95 Mana" and offTT.lines[3] == "2,5 Sek. Zauberzeit", "disabled option leaves tooltip untouched")

	-- Forbidden tooltip and secret values fail safely
	T.db.spellEfficiency = true
	local forbTT = MakeSpellTooltip({ "Feuerball", "95 Mana", "2,5 Sek. Zauberzeit", "Verursacht 100 Feuerschaden." }, true)
	P.OnSpellTooltip(forbTT, { id = 145 })
	assert(forbTT.lines[2] == "95 Mana", "forbidden tooltip is skipped")

	local secretStr = "SECRET_SPELL_TEXT"
	issecretvalue = function(v) return v == secretStr end
	local secTT = MakeSpellTooltip({ "Feuerball", secretStr, "2,5 Sek. Zauberzeit", secretStr })
	P.OnSpellTooltip(secTT, { id = secretStr })
	assert(secTT.lines[2] == secretStr and secTT.lines[3] == "2,5 Sek. Zauberzeit", "secret values handled safely")

	-- Restore
	T.db.spellEfficiency = saved[1]
	if C_Spell then
		C_Spell.GetSpellPowerCost = saved[2]
		C_Spell.GetSpellInfo = saved[3]
	end
	issecretvalue = saved[4]
	print("tooltip spell efficiency OK")
end)()
