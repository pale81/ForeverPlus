-- Blizzard's blue quest areas (Modules/MapQuestAreas.lua): one switch for world map and minimap.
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
	local alphas = {}
	Minimap = {}
	for _, name in ipairs({ "SetQuestBlobInsideAlpha", "SetQuestBlobOutsideAlpha", "SetQuestBlobRingAlpha",
		"SetTaskBlobInsideAlpha", "SetTaskBlobOutsideAlpha", "SetTaskBlobRingAlpha",
		"SetArchBlobInsideAlpha", "SetArchBlobOutsideAlpha", "SetArchBlobRingAlpha" }) do
		Minimap[name] = function(self, alpha) assert(self == Minimap) alphas[name] = alpha end
	end
	hooksecurefunc = function(target, method, fn)
		assert(target == pin and method == "Refresh", "hooks only the blob pin's Refresh")
		hooks[#hooks + 1] = fn
	end

	-- Shown: Blizzard's pin and the minimap stay untouched.
	wm.db.questAreas = true
	areas.Apply()
	assert(#hooks == 0 and refreshes == 0 and next(alphas) == nil, "default leaves Blizzard alone")

	-- Off: hook once, redraw empty, minimap alphas 0.
	wm.db.questAreas = false
	areas.Apply()
	areas.Apply()
	assert(#hooks == 1, "pin hooked once")
	assert(refreshes == 2, "pin redrawn on apply")
	hooks[1](pin)
	assert(cleared == 1, "the hook clears the drawn area")
	assert(alphas.SetQuestBlobInsideAlpha == 0 and alphas.SetQuestBlobRingAlpha == 0 and alphas.SetTaskBlobOutsideAlpha == 0,
		"minimap areas hidden")
	-- Measured in game: Forever's minimap only lost the area once the Arch blob alphas were 0 as well.
	assert(alphas.SetArchBlobInsideAlpha == 0 and alphas.SetArchBlobOutsideAlpha == 0 and alphas.SetArchBlobRingAlpha == 0,
		"Forever draws minimap quest areas with the Arch blob")

	-- On again: Blizzard draws again, the hook leaves it, minimap alphas back to 1.
	wm.db.questAreas = true
	areas.Apply()
	hooks[1](pin)
	assert(cleared == 1, "hook keeps the area when shown")
	assert(refreshes == 3, "pin redrawn once more")
	assert(alphas.SetQuestBlobOutsideAlpha == 1 and alphas.SetTaskBlobRingAlpha == 1
		and alphas.SetArchBlobInsideAlpha == 1, "minimap areas back")
	areas.Apply()
	assert(refreshes == 3, "nothing to do while shown")

	-- Missing SavedVariables field counts as shown.
	wm.db.questAreas = nil
	assert(areas.Shown(), "missing field is shown")

	wm.db.questAreas, WorldMapFrame, Minimap, hooksecurefunc = savedOption, savedMap, savedMinimap, savedHook
	print("MapQuestAreas OK")
end)()
