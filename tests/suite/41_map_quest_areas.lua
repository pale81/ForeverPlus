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
	-- Measured in game: only the texture setters change the minimap area, the alpha setters do nothing.
	local textures, calls, printed = {}, 0, {}
	Minimap = {}
	for _, name in ipairs({ "SetQuestBlobInsideTexture", "SetQuestBlobOutsideTexture", "SetQuestBlobRingTexture",
		"SetTaskBlobInsideTexture", "SetTaskBlobOutsideTexture", "SetTaskBlobRingTexture" }) do
		Minimap[name] = function(self, asset) assert(self == Minimap) textures[name] = asset calls = calls + 1 end
	end
	local savedPrint = ns.PrintAlways
	ns.PrintAlways = function(msg) printed[#printed + 1] = msg end
	hooksecurefunc = function(target, method, fn)
		assert(target == pin and method == "Refresh", "hooks only the blob pin's Refresh")
		hooks[#hooks + 1] = fn
	end

	-- Shown: Blizzard's pin and the minimap stay untouched.
	wm.db.questAreas = true
	areas.Apply()
	assert(#hooks == 0 and refreshes == 0 and calls == 0 and #printed == 0, "default leaves Blizzard alone")

	-- Off: hook once, redraw empty, minimap textures transparent.
	wm.db.questAreas = false
	areas.Apply()
	areas.Apply()
	assert(#hooks == 1, "pin hooked once")
	assert(refreshes == 2, "pin redrawn on apply")
	hooks[1](pin)
	assert(cleared == 1, "the hook clears the drawn area")
	-- Measured in game: the minimap takes no addon textures (TGA and BLP show green), Blizzard's Spacer works.
	local empty = "Interface\\Common\\Spacer"
	assert(textures.SetQuestBlobInsideTexture == empty and textures.SetQuestBlobOutsideTexture == empty
		and textures.SetQuestBlobRingTexture == empty and textures.SetTaskBlobInsideTexture == empty, "minimap areas hidden")
	assert(calls == 6, "minimap set once while off")

	-- On again: Blizzard draws again, the hook leaves it; the minimap defaults are unknown, a hint names /reload.
	wm.db.questAreas = true
	areas.Apply()
	hooks[1](pin)
	assert(cleared == 1, "hook keeps the area when shown")
	assert(refreshes == 3, "pin redrawn once more")
	assert(calls == 6 and #printed == 1 and printed[1] == ns.L.WORLDMAP_QUEST_AREAS_RELOAD, "reload hint once")
	areas.Apply()
	assert(refreshes == 3 and #printed == 1, "nothing to do while shown")
	-- Off again in the same session: transparent again.
	wm.db.questAreas = false
	areas.Apply()
	assert(calls == 12, "minimap hidden again")

	-- Missing SavedVariables field counts as shown.
	wm.db.questAreas = nil
	assert(areas.Shown(), "missing field is shown")

	wm.db.questAreas, WorldMapFrame, Minimap, hooksecurefunc, ns.PrintAlways = savedOption, savedMap, savedMinimap, savedHook, savedPrint
	print("MapQuestAreas OK")
end)()
