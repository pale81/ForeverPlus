-- Selected Forever discoveries, keyed by UiMapID. Positions are map percentages.
-- Multiple positions in one entry are alternative spawns. Sources: DATA-SOURCES.md.
-- A start is a locale key or a faction-specific table of keys.
-- Keep ids stable for saved marks. Quest IDs count on turn-in, or on pickup with onAccept.
-- A faction-keyed quest table describes a stop reached at different stages by each faction.
-- Any item in an items list counts as finding that stop. Rumors use the first eligible entry in zone order.
local _, ns = ...

local alcazTurnIns = { 96376, 96377, 96379 }
local bagStart = { Alliance = "START_BAG_WESTFALL", Horde = "START_BAG_BARRENS", default = "START_BAG_BOTH" }

ns.MapDiscoveries = {
	[1413] = { -- The Barrens
		{ id = "bagBarrens", rumor = "BAG_BARRENS", name = "SLEEPING_BAG", hint = "BAG_BARRENS", start = bagStart, onAccept = true,
			quests = { Alliance = 79192, Horde = 79007 }, points = { { 46.4, 73.8 } } },
	},
	[1417] = { -- Arathi Highlands
		{ id = "scarletArathi", rumor = "SCARLET_ARATHI", name = "SCARLET_BANNER", hint = "SCARLET_ARATHI", start = "START_SCARLET",
			items = { 215427, 278030 }, points = { { 62.0, 54.0 } } },
	},
	[1420] = { -- Tirisfal Glades
		{ id = "scarletGraveyard", name = "SCARLET_BANNER", hint = "SCARLET_MONASTERY", start = "START_SCARLET",
			items = { 215426, 278030 }, points = { { 84.8, 30.3 } } },
	},
	[1423] = { -- Eastern Plaguelands
		{ id = "scarletHearthstone", name = "SCARLET_HEARTHSTONE", hint = "SCARLET_HEARTHSTONE_DROP", start = "START_SCARLET_HEARTHSTONE",
			items = { 284164 }, toy = 284164, points = { { 80.1, 74.4 } } },
	},
	[1424] = { -- Hillsbrad Foothills
		{ id = "bagWall", name = "SLEEPING_BAG", hint = "BAG_WALL", start = bagStart, onAccept = true,
			quests = { 79976 }, items = { 211527 }, points = { { 87.3, 49.6 } } },
	},
	[1428] = { -- Burning Steppes
		{ id = "travelersSymbols", name = "TRAVELERS_SYMBOLS", hint = "TRAVELERS_SYMBOLS_LEDGE", start = "START_TRAVELERS_SYMBOLS",
			quests = { 82062 }, items = { 221315 }, points = { { 29.4, 38.2 } } },
	},
	[1429] = { -- Elwynn Forest
		{ id = "applejackStill", rumor = "APPLEJACK", name = "APPLEJACK_STILL", hint = "APPLEJACK_APPLES", start = "START_APPLEJACK", faction = "Alliance",
			quests = { 91736, 91738 }, items = { 247824 }, replacesQuestStart = true, points = { { 24.5, 58.1 } } },
		{ id = "applejackTreat", name = "APPLEJACK_TREAT", hint = "APPLEJACK_SERGEANT", start = "START_APPLEJACK", faction = "Alliance",
			quests = { 91738 }, points = { { 24.1, 73.1 } } },
	},
	[1431] = { -- Duskwood
		{ id = "torch", rumor = "TORCH", name = "TORCH", hint = "TORCH_GUARD", start = "START_TORCH", quests = { 98372, 99267 }, items = { 280612 },
			replacesQuestStart = true, points = {
			{ 17.2, 54.4 }, { 21.5, 72.5 }, { 23.6, 33.2 }, { 30.1, 67.5 },
			{ 45.6, 79.0 }, { 47.6, 59.5 }, { 66.1, 34.0 }, { 68.8, 69.7 },
		} },
	},
	[1432] = { -- Loch Modan
		{ id = "silver", rumor = "SILVER", name = "SILVER", hint = "SILVER_TOOLBOX", start = "START_SILVER", faction = "Alliance", quests = { 86614 },
			onAccept = true, items = { 278051 }, replacesQuestStart = true, points = {
			{ 45.7, 43.3 }, { 48.0, 40.0 }, { 48.9, 54.2 }, { 50.6, 53.4 },
		} },
		{ id = "bagDam", rumor = "BAG_DAM", name = "SLEEPING_BAG", hint = "BAG_DAM", start = bagStart, quests = { 79975 }, onAccept = true,
			points = { { 49.4, 12.9 } } },
		{ id = "condorHatchling", rumor = "CONDOR", name = "CONDOR_EGG", hint = "CONDOR_DROP", start = "START_CONDOR", items = { 282637 }, pet = 273956,
			points = { { 62.0, 77.4 }, { 78.0, 73.4 } } },
	},
	[1434] = { -- Stranglethorn Vale
		{ id = "alcazBootyBay", name = "ALCAZ_DISGUISE", hint = "ALCAZ_BOOTY_BAY", start = "START_ALCAZ",
			quests = alcazTurnIns, replacesQuestStart = true, points = { { 28.4, 75.8 } } },
	},
	[1435] = { -- Swamp of Sorrows
		{ id = "scarletSwamp", rumor = "SCARLET_SWAMP", name = "SCARLET_BANNER", hint = "SCARLET_SWAMP", start = "START_SCARLET",
			items = { 215425, 278030 }, points = { { 16.8, 53.8 } } },
	},
	[1436] = { -- Westfall
		{ id = "bagWestfall", name = "SLEEPING_BAG", hint = "BAG_WESTFALL", start = bagStart, onAccept = true,
			quests = { Alliance = 79008, Horde = 79192 }, points = { { 37.5, 50.8 } } },
		{ id = "chickenEgg", name = "CHICKEN_EGG", hint = "CHICKEN_FARM", start = "START_CHICKEN", faction = "Alliance",
			items = { 11110 }, pet = 7392, points = { { 56.4, 30.5 } } },
		{ id = "alcazMoonbrook", name = "ALCAZ_DISGUISE", hint = "ALCAZ_MOONBROOK", start = "START_ALCAZ",
			quests = { 96337 }, points = { { 43.4, 67.8 } } },
		{ id = "sanderFootlocker", rumor = "SANDER_COAST", name = "SANDER_FOOTLOCKER", hint = "SANDER_FOOTLOCKER_HINT", start = "START_SANDER",
			quests = { 136 }, points = { { 25.96, 47.85 } } },
		{ id = "sanderBarrel", rumor = "SANDER_BARREL", name = "SANDER_BARREL", hint = "SANDER_BARREL_HINT", start = "START_SANDER",
			quests = { 138 }, points = { { 40.48, 47.86 } } },
		{ id = "sanderJug", rumor = "SANDER_JUG", name = "SANDER_JUG", hint = "SANDER_JUG_HINT", start = "START_SANDER",
			quests = { 139 }, points = { { 40.65, 17.06 } } },
		{ id = "sanderChest", rumor = "SANDER_CHEST", name = "SANDER_CHEST", hint = "SANDER_CHEST_HINT", start = "START_SANDER",
			quests = { 140 }, points = { { 25.99, 17.06 } } },
	},
	[1438] = { -- Teldrassil
		{ id = "webwoodEgg", rumor = "WEBWOOD", name = "WEBWOOD_EGG", hint = "WEBWOOD_NEST", start = "START_WEBWOOD", faction = "Alliance",
			items = { 5167 }, quests = { 917 }, points = { { 56.8, 26.4 } } },
	},
	[1439] = { -- Darkshore
		{ id = "tallstriderHatchling", rumor = "TALLSTRIDER", name = "TALLSTRIDER", hint = "TALLSTRIDER_DROP", start = "START_TALLSTRIDER", items = { 284176 }, pet = 274334,
			points = { { 37.0, 91.0 }, { 35.6, 88.4 }, { 34.6, 83.4 } } },
		{ id = "narassinTome", name = "NARASSIN_TOME", hint = "NARASSIN_LOCKBOX", start = "START_DAWN",
			items = { 282404 }, points = { { 56.4, 26.5 } } },
	},
	[1441] = { -- Thousand Needles
		{ id = "alienEgg", rumor = "ALIEN_EGG", name = "ALIEN_EGG", hint = "ALIEN_NEST", start = "START_ALIEN", faction = "Horde", items = { 12467 },
			quests = { 4821 }, points = { { 37.0, 57.0 }, { 51.0, 56.0 }, { 56.0, 50.0 } } },
	},
	[1442] = { -- Stonetalon Mountains
		{ id = "bagCamp", rumor = "BAG_CAMP", name = "SLEEPING_BAG", hint = "BAG_CAMP", start = bagStart, quests = { 79980 }, onAccept = true,
			points = { { 40.6, 52.4 } } },
		{ id = "bagMound", rumor = "BAG_MOUND", name = "SLEEPING_BAG", hint = "BAG_MOUND", start = bagStart, quests = { 79974 }, onAccept = true,
			points = { { 39.6, 49.8 } } },
	},
	[1445] = { -- Dustwallow Marsh
		{ id = "scarletTheramore", rumor = "SCARLET_THERAMORE", name = "SCARLET_BANNER", hint = "SCARLET_THERAMORE", start = "START_SCARLET",
			items = { 215428, 278030 }, points = { { 63.7, 42.5 } } },
		{ id = "alcazPrison", name = "ALCAZ_DISGUISE", hint = "ALCAZ_PRISON", start = "START_ALCAZ",
			quests = { 96335 }, points = { { 75.5, 13.7 } } },
	},
	[1446] = { -- Tanaris
		{ id = "redBag", name = "RED_BAG", hint = "RED_BAG_MECH", start = "START_RED_BAG",
			quests = { 84146 }, items = { 226697 }, points = { { 59.2, 91.5 } } },
	},
	[1447] = { -- Azshara
		{ id = "abyssalChest", rumor = "ABYSSAL_CHEST", name = "ABYSSAL_CHEST", hint = "DAWN_CHEST", start = "START_DAWN", items = { 282547 },
			points = { { 66.0, 54.1 } } },
	},
	[1453] = { -- Stormwind City
		{ id = "alcazStormwind", name = "ALCAZ_DISGUISE", hint = "ALCAZ_STORMWIND", start = "START_ALCAZ", faction = "Alliance",
			quests = alcazTurnIns, replacesQuestStart = true, points = { { 78.3, 71.1 } } },
		{ id = "babyCrocolisk", name = "BABY_CROCOLISK", hint = "BABY_CROCOLISK_DROP", start = "START_BABY_CROCOLISK", faction = "Alliance",
			items = { 282047 }, pet = 273391, approximate = true, points = { { 71.2, 48.8 } } },
	},
	[1454] = { -- Orgrimmar
		{ id = "alcazOrgrimmar", name = "ALCAZ_DISGUISE", hint = "ALCAZ_ORGRIMMAR", start = "START_ALCAZ", faction = "Horde",
			quests = alcazTurnIns, replacesQuestStart = true, points = { { 32.3, 35.8 } } },
	},
	[1458] = { -- Undercity
		{ id = "excitableSlime", name = "EXCITABLE_SLIME", hint = "EXCITABLE_SLIME_DANCE", start = "START_EXCITABLE_SLIME", faction = "Horde",
			quests = { 97583 }, items = { 275682 }, points = { { 56.2, 64.6 } } },
	},
	[2482] = { -- Mount Hyjal
		{ id = "hyjalPostalSatchel", name = "HYJAL_POSTAL_SATCHEL", hint = "HYJAL_POSTAL_CHAIN", start = "START_HYJAL_POSTAL_SATCHEL",
			quests = { 93269 }, items = { 260307, 260308 }, points = { { 70.8, 51.4 } } },
	},
	[2521] = { -- Zephras Isle
		{ id = "heirloom", rumor = "HEIRLOOM", name = "HEIRLOOM", hint = "DAWN_RING", start = "START_DAWN", items = { 264908 }, points = { { 41.7, 23.4 } } },
		{ id = "ancientHilt", rumor = "ANCIENT_HILT", name = "ANCIENT_HILT", hint = "DAWN_HILT", start = "START_DAWN", items = { 282315 }, quests = { 93161 },
			onAccept = true, replacesQuestStart = true, points = { { 58.13, 24.06 } } },
		{ id = "gustjumper", rumor = "GUSTJUMPER", name = "GUSTJUMPER", hint = "GUSTJUMPER_FROGS", start = "START_GUSTJUMPER", items = { 268109 }, pet = 259842,
			points = { { 51.5, 72.3 } } },
		{ id = "ancientSkyborneBlade", name = "ANCIENT_SKYBORNE_BLADE", hint = "ELUVIANA_BLADE", start = "START_DAWN",
			quests = { 97029 }, items = { 276188 }, points = {
				{ 48.94, 72.68 }, { 50.4, 44.3 }, { 66.25, 43.15 }, { 59.9, 82.2 },
			} },
	},
}
