local ns, pins, fire, marks, setFaction = ...
local L, strings = ns.L, ns.L.WORLDMAP_DISCOVERY_TEXT
local savedRefresh = ns.MapSymbols.Refresh
ns.MapSymbols.Refresh = function() end

local function find(mapID, id)
	for _, pin in ipairs(pins(mapID)) do
		if pin.data.id == id then return pin end
	end
end

local function checkStart(pin, key)
	local lines = {}
	pin.tooltip({ AddLine = function(_, line) lines[#lines + 1] = line end }, pin)
	assert(lines[2] == L.WORLDMAP_DISCOVERY_START:format(assert(strings[key])), pin.data.id .. " starts at " .. key)
	return lines
end

assert(#pins(1415) == 0 and #pins(1447) == 1 and #pins(2521) == 7, "discoveries appear on their own zone maps")
checkStart(find(1432, "silver"), "START_SILVER")
checkStart(find(1429, "applejackTreat"), "START_APPLEJACK")
checkStart(find(1436, "sanderChest"), "START_SANDER")
checkStart(find(1447, "abyssalChest"), "START_DAWN")
local alcaz = checkStart(find(1453, "alcazStormwind"), "START_ALCAZ")
assert(alcaz[3] == L.WORLDMAP_DISCOVERY_COORDS:format(78.3, 71.1), "the Alcaz hand-in keeps its own coordinates")
checkStart(find(1424, "bagWall"), "START_BAG_WESTFALL")
assert(not find(1458, "excitableSlime"), "Undercity companion is for the Horde")
setFaction("Horde")
checkStart(find(1424, "bagWall"), "START_BAG_BARRENS")
checkStart(find(1458, "excitableSlime"), "START_EXCITABLE_SLIME")
assert(not find(1453, "babyCrocolisk"), "Stormwind companion is for the Alliance")
fire("QUEST_TURNED_IN", 97583)
assert(marks.excitableSlime == true and not find(1458, "excitableSlime"), "the companion quest hides the pin")
marks.excitableSlime = nil
setFaction("Neutral")
checkStart(find(1424, "bagWall"), "START_BAG_BOTH")
setFaction("Alliance")

local crocolisk = checkStart(find(1453, "babyCrocolisk"), "START_BABY_CROCOLISK")
assert(crocolisk[3] == L.WORLDMAP_DISCOVERY_POSSIBLE:format(71.2, 48.8), "a patrol point is a possible location")
checkStart(find(1428, "travelersSymbols"), "START_TRAVELERS_SYMBOLS")
checkStart(find(1446, "redBag"), "START_RED_BAG")
checkStart(find(2482, "hyjalPostalSatchel"), "START_HYJAL_POSTAL_SATCHEL")
checkStart(find(1439, "narassinTome"), "START_DAWN")
checkStart(find(2521, "ancientSkyborneBlade"), "START_DAWN")

local savedPlayerHasToy = rawget(_G, "PlayerHasToy")
PlayerHasToy = function(id) return id == 284164 end
checkStart(find(1423, "scarletHearthstone"), "START_SCARLET_HEARTHSTONE")
fire("NEW_TOY_ADDED", 284164)
assert(marks.scarletHearthstone == true and not find(1423, "scarletHearthstone"), "the learned toy hides the pin without the item")
marks.scarletHearthstone = nil
PlayerHasToy = savedPlayerHasToy

for _, entries in pairs(ns.MapDiscoveries) do
	for _, entry in ipairs(entries) do
		if type(entry.start) == "table" then
			for _, key in pairs(entry.start) do assert(strings[key], entry.id .. " is missing " .. key) end
		else
			assert(strings[entry.start], entry.id .. " is missing its localized start")
		end
	end
end
ns.MapSymbols.Refresh = savedRefresh
print("map discovery starts and coverage OK")
