-- Blizzard's blue quest areas (Modules/MapQuestAreas.lua): a switch for the world map.
(function()
	local wm = ns:GetModule("WorldMap")
	local areas = ns.MapQuestAreas
	assert(wm.defaults.questAreas == true, "quest areas are shown by default")

	local savedOption, savedMap, savedMinimap, savedHook = wm.db.questAreas, WorldMapFrame, Minimap, hooksecurefunc
	local hooks, refreshes, cleared = {}, 0, 0
	local pin = {}
	function pin:Refresh() refreshes = refreshes + 1 end
	function pin:DrawNone() cleared = cleared + 1 end
	WorldMapFrame = { EnumeratePinsByTemplate = function(_, template)
		local done = template ~= "QuestBlobPinTemplate"
		return function()
			if not done then done = true return pin end
		end
	end }
	-- Measured in game: no minimap setter hides the area there (alpha does nothing, addon
	-- textures turn green, Blizzard's Spacer leaves it), so the minimap must stay untouched.
	local minimapCalls = 0
	Minimap = setmetatable({}, { __index = function()
		return function() minimapCalls = minimapCalls + 1 end
	end })
	hooksecurefunc = function(target, method, fn)
		assert(target == pin and method == "Refresh", "hooks only the blob pin's Refresh")
		hooks[#hooks + 1] = fn
	end

	-- Shown: Blizzard's pin stays untouched.
	wm.db.questAreas = true
	areas.Apply()
	assert(#hooks == 0 and refreshes == 0, "default leaves Blizzard alone")

	-- Off: hook once, redraw empty.
	wm.db.questAreas = false
	areas.Apply()
	areas.Apply()
	assert(#hooks == 1, "pin hooked once")
	assert(refreshes == 2, "pin redrawn on apply")
	hooks[1](pin)
	assert(cleared == 1, "the hook clears the drawn area")

	-- On again: Blizzard draws again, the hook leaves it.
	wm.db.questAreas = true
	areas.Apply()
	hooks[1](pin)
	assert(cleared == 1, "hook keeps the area when shown")
	assert(refreshes == 3, "pin redrawn once more")
	areas.Apply()
	assert(refreshes == 3, "nothing to do while shown")
	assert(minimapCalls == 0, "the minimap stays untouched")

	-- Missing SavedVariables field counts as shown.
	wm.db.questAreas = nil
	assert(areas.Shown(), "missing field is shown")

	wm.db.questAreas, WorldMapFrame, Minimap, hooksecurefunc = savedOption, savedMap, savedMinimap, savedHook
	print("MapQuestAreas OK")
end)()
