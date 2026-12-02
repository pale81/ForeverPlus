-- Recipe radar on the world map: when the map draws its symbols by itself (quest events, browsing), the recipe
-- tooltips are read within the same time budget as in the radar's own refresh; the rest follows later.
(function()
	local radar = ns:GetModule("RecipeRadar")
	local sources = uv(ns.MapSymbols.AddSource, "sources")
	local source
	for _, fn in ipairs(sources) do
		if uv(fn, "worldSourceChecks") ~= nil or uv(fn, "GetVendors") then
			source = fn
		end
	end
	assert(source, "radar source on the world map")
	local getVendors = uv(source, "GetVendors")
	local vendorsByMap = uv(getVendors, "vendorsByMap")
	local recipeStatus = uv(getVendors, "RecipeStatus")
	local statusCache = uv(recipeStatus, "statusCache")
	local recipes = uv(recipeStatus, "recipes")
	local skills = uv(recipeStatus, "skills")
	-- The map with the most recipes; their professions count as learned.
	local mapID, most = nil, 0
	for id, list in pairs(vendorsByMap) do
		local count = 0
		for _, vendor in ipairs(list) do count = count + #vendor.items end
		if count > most then mapID, most = id, count end
	end
	assert(mapID and most >= 10, "a map with enough recipes: " .. most)
	local savedSkills = {}
	for k, v in pairs(skills) do savedSkills[k] = v end
	for _, vendor in ipairs(vendorsByMap[mapID]) do
		for _, itemID in ipairs(vendor.items) do
			if recipes[itemID] then skills[recipes[itemID].skill] = 300 end
		end
	end
	local saved = { debugprofilestop, C_TooltipInfo, C_Item.IsItemDataCachedByID, C_Item.GetItemCount, radar.RequestRefresh,
		radar.db.enabled, radar.db.worldMap }
	local clock, scans, requests = 0, 0, 0
	debugprofilestop = function() return clock end
	C_TooltipInfo = { GetItemByID = function()
		scans = scans + 1
		clock = clock + 1
		return { lines = {} }
	end }
	C_Item.IsItemDataCachedByID = function() return true end
	C_Item.GetItemCount = function() return 0 end
	radar.RequestRefresh = function() requests = requests + 1 end
	radar.db.enabled, radar.db.worldMap = true, true
	wipe(statusCache)

	local added = 0
	source(mapID, function() added = added + 1 end)
	assert(scans <= 2, "the world map reads at most the budget of recipe tooltips at once: " .. scans)
	assert(requests == 1, "the rest is read in a later refresh")
	for _ = 1, most do
		if requests == 0 then break end
		requests = 0
		source(mapID, function() end)
	end
	assert(requests == 0, "all recipes are read over a few refreshes")
	added = 0
	source(mapID, function() added = added + 1 end)
	assert(added > 0, "and the vendors appear on the map")

	wipe(statusCache)
	wipe(skills)
	for k, v in pairs(savedSkills) do skills[k] = v end
	debugprofilestop, C_TooltipInfo, C_Item.IsItemDataCachedByID, C_Item.GetItemCount, radar.RequestRefresh = unpack(saved, 1, 5)
	radar.db.enabled, radar.db.worldMap = saved[6], saved[7]
	print("recipe radar world map budget OK")
end)()
