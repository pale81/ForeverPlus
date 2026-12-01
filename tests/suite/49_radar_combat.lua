-- Recipe radar: a weapon skill rising in combat (SKILL_LINES_CHANGED) must not throw away the scanned recipe states,
-- and refreshes asked for in combat wait until it ends (once).
(function()
	local radar = ns:GetModule("RecipeRadar")
	local function setupvalue(fn, name, value)
		for i = 1, 200 do
			local n = debug.getupvalue(fn, i)
			if not n then break end
			if n == name then debug.setupvalue(fn, i, value) return end
		end
		error("no upvalue " .. name)
	end
	local onSkills = uv(radar.Apply, "OnSkillsChanged")
	local updateSkills = uv(onSkills, "UpdateSkills")
	local statusCache = uv(updateSkills, "statusCache")
	local saved = { GetProfessions, GetProfessionInfo, InCombatLockdown, radar.RequestRefresh }
	local ranks = { 150, 75 }
	GetProfessions = function() return 1, 2 end
	GetProfessionInfo = function(i) return "Prof", 1, ranks[i], 300, 0, 0, i == 1 and 171 or 185 end
	updateSkills()
	local requests = 0
	radar.RequestRefresh = function() requests = requests + 1 end

	statusCache[12345] = "ok"
	onSkills(radar, "SKILL_LINES_CHANGED")
	assert(statusCache[12345] == "ok" and requests == 0,
		"a skill change outside the professions keeps the recipe states and asks for no refresh")
	ranks[2] = 76
	onSkills(radar, "SKILL_LINES_CHANGED")
	assert(statusCache[12345] == nil and requests == 1, "a profession rank change scans the recipes again")
	statusCache[12345] = "ok"
	onSkills(radar, "NEW_RECIPE_LEARNED")
	assert(statusCache[12345] == nil and requests == 2, "a learned recipe scans the recipes again")
	GetProfessions = function() return 1 end
	statusCache[12345] = "ok"
	onSkills(radar, "SKILL_LINES_CHANGED")
	assert(statusCache[12345] == nil and requests == 3, "a profession dropped scans the recipes again")
	radar.RequestRefresh = saved[4]

	-- Refreshes in combat wait for its end, and only one runs however many were asked for.
	local calm = uv(radar.RequestRefresh, "RefreshWhenCalm")
	local refresh = uv(calm, "Refresh")
	local runs = 0
	local savedRefreshMinimap = uv(refresh, "RefreshMinimap")
	setupvalue(refresh, "RefreshMinimap", function() runs = runs + 1 end)
	local queue = ns.CorePrivate.regenQueue
	local queuedBefore = #queue
	local inCombat = true
	InCombatLockdown = function() return inCombat end
	radar:RequestRefresh()
	radar:RequestRefresh()
	radar:RequestRefresh()
	assert(runs == 0, "no refresh runs in combat")
	assert(#queue == queuedBefore + 1, "one refresh waits for the end of combat: " .. (#queue - queuedBefore))
	inCombat = false
	table.remove(queue)()
	assert(runs == 1, "the waiting refresh runs after combat")
	radar:RequestRefresh()
	assert(runs == 2, "out of combat a refresh runs again")
	setupvalue(refresh, "RefreshMinimap", savedRefreshMinimap)

	GetProfessions, GetProfessionInfo, InCombatLockdown = saved[1], saved[2], saved[3]
	updateSkills()
	print("recipe radar in combat OK")
end)()
