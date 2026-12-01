-- Exercise the actual style menus, gust dispatcher and overlay with a normal-sized viewport.
(function()
	local wind, way = ns:GetModule("GuidingWind"), ns:GetModule("Waypoint")
	local menu = ns.PortraitModesPrivate
	local saved = { enabled = wind.db.enabled, style = wind.db.style, strength = wind.db.strength,
		sound = wind.db.sound, biomeParticles = wind.db.biomeParticles }
	local choice
	for _, control in ipairs(menu.ITEM_BY_KEY.guidingWind.controls) do
		if control.key == "style" then choice = control end
	end
	assert(choice and wind.defaults.style == "standard")
	ns.SetOption("GuidingWind", "style", "standard")
	for _ = 1, #wind.Styles() do
		if wind.db.style == "craneFlight" then break end
		ns.SetOption("GuidingWind", "style", assert(menu.ControlStep(choice, 1)))
	end
	assert(wind.db.style == "craneFlight" and menu.ControlText(choice) == ns.L.WIND_STYLE_CRANE)
	local offered = 0
	for _, opt in ipairs(wind.options) do
		if opt.key == "style" then
			for _, item in ipairs(opt.values()) do
				if item[1] == "craneFlight" and item[2] == ns.L.WIND_STYLE_CRANE then offered = offered + 1 end
			end
		end
	end
	assert(offered == 1, "settings lists the named style exactly once")

	local textures, flock, leaves = {}, {}, {}
	local oldCreate = CreateFrame
	CreateFrame = function(kind, name, parent, ...)
		local f = oldCreate(kind, name, parent, ...)
		if name == "ForeverPlusGuidingWindCrane" then
			assert(parent == (WorldFrame or UIParent))
			f.w, f.h = 1920, 1080
			f.CreateTexture = function()
				local t = NewFrame("Texture")
				textures[#textures + 1] = t
				function t:SetTexture(path)
					local list = path:match("GuidingWindCrane$") and flock or leaves
					list[#list + 1] = self
				end
				function t:SetPoint(_, _, _, x, y) self.x, self.y = x, y end
				function t:SetTexCoord(...) self.uv = {...} end
				function t:SetSize(w, h) self.w, self.h = w, h end
				return t
			end
		end
		return f
	end
	ns.SetOption("GuidingWind", "enabled", false)
	ns.SetOption("GuidingWind", "sound", false)
	ns.SetOption("GuidingWind", "biomeParticles", true)
	ns.SetOption("GuidingWind", "strength", 100)
	assert(wind.Preview(0, "forest"))
	CreateFrame = oldCreate
	local overlay = assert(rawget(_G, "ForeverPlusGuidingWindCrane"))
	local step = overlay:GetScript("OnUpdate")
	local function countShown(list)
		local count = 0
		for _, region in ipairs(list) do if region:IsShown() then count = count + 1 end end
		return count
	end
	local leader = flock[1]
	assert(#flock == 3 and #leaves > 0 and wind.GetState().biome == "forest" and not wind.GetState().timerActive)
	for _, angle in ipairs({0, math.pi/2, -math.pi/2, math.pi}) do
		assert(wind.Preview(angle, "forest"))
		step(overlay, 0.35)
		local x, y, width, uv = leader.x, leader.y, leader.w, leader.uv
		step(overlay, 1)
		assert(countShown(flock) == 3 and countShown(leaves) > 0 and countShown(overlay.lines) > 20)
		assert(leader.uv[1] ~= uv[1] or leader.uv[3] ~= uv[3], "wingbeat advances to a different atlas cell")
		if angle == 0 then assert(leader.y > y and leader.w < width, "ahead recedes toward the horizon")
		elseif angle == math.pi then assert(leader.y < y and leader.w > width, "behind banks toward the foreground")
		elseif angle > 0 then assert(leader.x < x, "left travels left")
		else assert(leader.x > x, "right travels right") end
	end
	ns.SetOption("GuidingWind", "biomeParticles", false)
	ns.SetOption("GuidingWind", "strength", 30)
	step(overlay, 0.01)
	assert(countShown(leaves) == 0 and leader:GetAlpha() <= 0.3 and countShown(overlay.lines) > 0)
	step(overlay, 4)
	assert(not overlay:IsShown() and not wind.GetState().active and countShown(textures) + countShown(overlay.lines) == 0)

	local oldGuidance, oldFacing = way.Guidance, GetPlayerFacing
	local facing = 0
	way.Guidance = function() return 900, {}, math.pi/2, "corpse" end
	GetPlayerFacing = function() return facing end
	ns.SetOption("GuidingWind", "enabled", true)
	assert(wind.Summon(false))
	step(overlay, 0.7)
	assert(countShown(flock) == 1 and not wind.GetState().manual, "automatic gust flies solo")
	facing = math.pi/2
	step(overlay, 0.1)
	assert(math.abs(wind.GetState().angle) < 1e-6, "live gust follows changes in facing")
	GetPlayerFacing, way.Guidance = oldFacing, oldGuidance
	-- Switch away mid-flight and return via both existing renderers.
	for _, style in ipairs({"silk", "standard"}) do
		ns.SetOption("GuidingWind", "style", style)
		assert(not overlay:IsShown() and countShown(textures) == 0)
		assert(wind.Preview() and wind.GetState().active and not overlay:IsShown())
		ns.SetOption("GuidingWind", "style", "craneFlight")
		assert(not wind.GetState().active and wind.Preview())
	end
	assert(#textures == #flock + #leaves and #flock == 3, "reuses overlay resources on replay")
	ns.SetOption("GuidingWind", "enabled", false)
	assert(not overlay:IsShown() and not wind.GetState().active)
	for key, value in pairs(saved) do ns.SetOption("GuidingWind", key, value) end
	print("guiding wind crane flight OK")
end)()
