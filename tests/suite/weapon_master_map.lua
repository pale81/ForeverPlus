(function()
	local symbols, private = ns.MapSymbols, ns.MapSymbolsPrivate
	local worldMap = ns:GetModule("WorldMap")
	local savedDB, savedLayer, savedRefresh = worldMap.db, private.layer, symbols.Refresh
	local savedMap, savedCreateFrame, savedAfter = WorldMapFrame, CreateFrame, ns.After
	local savedClass, savedFaction, savedKnown = UnitClass, UnitFactionGroup, C_SpellBook.IsSpellKnown
	local savedMapInfo = C_Map.GetMapInfo

	local known, class, faction = {}, "WARRIOR", "Horde"
	UnitClass = function() return class, class end
	UnitFactionGroup = function() return faction end
	C_Map.GetMapInfo = function() return { mapType = Enum.UIMapType.Zone } end
	C_SpellBook.IsSpellKnown = function(id) return known[id] == true end
	worldMap.db = { weaponMasters = true }

	local function Pins(mapID)
		local pins = {}
		for _, symbol in ipairs(symbols.Collect(mapID)) do
			if symbol.kind == "weapons" then pins[#pins + 1] = symbol end
		end
		return pins
	end

	for _, master in ipairs(ns.WeaponMasters) do
		for _, skill in ipairs(master[6]) do
			assert(type(ns.WeaponSkillSpells[skill]) == "number", "missing proficiency ID for " .. skill)
		end
	end
	local pins = Pins(1454)
	assert(#pins == 1 and #pins[1].data.masters == 2, "both Orgrimmar trainers share one pin")
	assert(#Pins(1453) == 0, "the other faction's weapon master is hidden")

	-- Hanashi is done. Daggers are known at Sayoc, but the unarmed skill does not unlock fist weapons.
	known = { [264] = true, [196] = true, [197] = true, [227] = true, [2567] = true, [1180] = true, [203] = true }
	pins = Pins(1454)
	assert(#pins == 1 and #pins[1].data.masters == 1 and pins[1].data.masters[1][5] == "Sayoc",
		"the shared pin stays while one trainer still has a proficiency to teach")

	local events, timer, visibleCount
	local canvas = CreateFrame("Frame")
	WorldMapFrame = CreateFrame("Frame")
	WorldMapFrame.GetCanvas = function() return canvas end
	WorldMapFrame.GetMapID = function() return 1454 end
	private.layer = nil
	CreateFrame = function(kind, name, parent)
		local frame = savedCreateFrame(kind, name, parent)
		if not parent then
			events = frame
			frame.RegisterEvent = function(self, event) self[event] = true end
		end
		return frame
	end
	ns.After = function(_, _, callback) timer = callback end
	symbols.Refresh = function() visibleCount = #Pins(WorldMapFrame:GetMapID()) end
	symbols.Setup()

	known[15590] = true
	assert(events.SPELLS_CHANGED == true, "the map watches updates to learned spells")
	events:GetScript("OnEvent")(events, "SPELLS_CHANGED")
	assert(timer, "learning a spell queues a redraw while the weapon master filter is on")
	timer()
	assert(visibleCount == 0, "the last learned proficiency removes the pin from a map that is already open")

	class, faction = "MAGE", "Alliance"
	known = { [1180] = true, [227] = true }
	assert(#Pins(1453) == 1, "a different character still needs one-handed swords")
	known[201] = true
	assert(#Pins(1453) == 0, "weapons outside the mage's class do not keep the pin on the map")

	C_SpellBook.IsSpellKnown = nil
	assert(#Pins(1453) == 1, "unavailable spellbook data leaves the marker visible")
	worldMap.db.weaponMasters = false
	assert(#Pins(1453) == 0, "turning off the map filter hides every weapon master")

	worldMap.db, private.layer, symbols.Refresh = savedDB, savedLayer, savedRefresh
	WorldMapFrame, CreateFrame, ns.After = savedMap, savedCreateFrame, savedAfter
	UnitClass, UnitFactionGroup, C_SpellBook.IsSpellKnown = savedClass, savedFaction, savedKnown
	C_Map.GetMapInfo = savedMapInfo
	print("weapon master pins follow learned proficiencies OK")
end)()
