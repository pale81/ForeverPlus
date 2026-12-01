-- Exercise Guiding Wind style "Sturmdrache" (tempestDragon) across menus, 3D kinematics,
-- procedural lightning, shockwave rings, live facing updates and overlay resource reuse.
(function()
	local wind, way = ns:GetModule("GuidingWind"), ns:GetModule("Waypoint")
	local menu = ns.PortraitModesPrivate
	local saved = {
		enabled = wind.db.enabled,
		style = wind.db.style,
		strength = wind.db.strength,
		sound = wind.db.sound,
		biomeParticles = wind.db.biomeParticles,
	}

	-- 1. Menu and settings integration.
	local choice
	for _, control in ipairs(menu.ITEM_BY_KEY.guidingWind.controls) do
		if control.key == "style" then
			choice = control
		end
	end
	assert(choice and wind.defaults.style == "standard")
	ns.SetOption("GuidingWind", "style", "standard")
	for _ = 1, #wind.Styles() do
		if wind.db.style == "tempestDragon" then
			break
		end
		ns.SetOption("GuidingWind", "style", assert(menu.ControlStep(choice, 1)))
	end
	assert(wind.db.style == "tempestDragon" and menu.ControlText(choice) == ns.L.WIND_STYLE_DRAGON)

	local offered = 0
	for _, opt in ipairs(wind.options) do
		if opt.key == "style" then
			for _, item in ipairs(opt.values()) do
				if item[1] == "tempestDragon" and item[2] == ns.L.WIND_STYLE_DRAGON then
					offered = offered + 1
				end
			end
		end
	end
	assert(offered == 1, "settings lists Sturmdrache exactly once")

	-- 2. Pure 3D serpentine spine geometry checks across all 4 cardinal bearings.
	local _, ay0, as0 = wind.DragonPoint(0, 0.1, 0.2, 1)
	local _, ay1, as1 = wind.DragonPoint(0, 0.9, 0.2, 1)
	assert(ay1 > ay0 and as1 < as0, "ahead dragon plunges upward and foreshortens")
	local lx0 = wind.DragonPoint(math.pi / 2, 0.1, 0.2, 1)
	local lx1 = wind.DragonPoint(math.pi / 2, 0.9, 0.2, 1)
	assert(lx1 < lx0, "left dragon sweeps left")
	local rx0 = wind.DragonPoint(-math.pi / 2, 0.1, 0.2, 1)
	local rx1 = wind.DragonPoint(-math.pi / 2, 0.9, 0.2, 1)
	assert(rx1 > rx0, "right dragon sweeps right")
	local _, by0, bs0 = wind.DragonPoint(math.pi, 0.1, 0.2, 1)
	local _, by1, bs1 = wind.DragonPoint(math.pi, 0.9, 0.2, 1)
	assert(by1 < by0 and bs1 > bs0, "behind dragon coils toward foreground and grows")
	-- Serpentine undulation moves dynamically over time.
	local ux0 = wind.DragonPoint(0, 0.45, 0.0, 1)
	local ux1 = wind.DragonPoint(0, 0.45, 0.25, 1)
	assert(math.abs(ux1 - ux0) > 0.005, "spine undulates over time")

	-- 3. Overlay creation, animation phases, particles, lightning & clean shutdown.
	local textures, dragonTex, leaves = {}, {}, {}
	local oldCreate = CreateFrame
	CreateFrame = function(kind, name, parent, ...)
		local f = oldCreate(kind, name, parent, ...)
		if name == "ForeverPlusGuidingWindDragon" then
			assert(parent == (WorldFrame or UIParent))
			f.w, f.h = 1920, 1080
			f.CreateTexture = function()
				local t = NewFrame("Texture")
				textures[#textures + 1] = t
				function t:SetTexture(path)
					local list = path:match("GuidingWindDragon$") and dragonTex or leaves
					list[#list + 1] = self
				end
				function t:SetPoint(_, _, _, x, y) self.x, self.y = x, y end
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
	assert(wind.Preview(0, "snow"))
	CreateFrame = oldCreate

	local overlay = assert(rawget(_G, "ForeverPlusGuidingWindDragon"))
	local step = overlay:GetScript("OnUpdate")
	local function countShown(list)
		local count = 0
		for _, region in ipairs(list) do
			if region:IsShown() then
				count = count + 1
			end
		end
		return count
	end

	assert(#dragonTex >= 40 and #leaves == 18 and wind.GetState().biome == "snow" and not wind.GetState().timerActive)
	for _, angle in ipairs({ 0, math.pi / 2, -math.pi / 2, math.pi }) do
		assert(wind.Preview(angle, "volcanic"))
		for _ = 1, 7 do
			step(overlay, 0.1)
		end
		assert(countShown(dragonTex) >= 20 and countShown(leaves) > 0 and countShown(overlay.lines) >= 14)
	end

	-- Mid-flight options change (particles off, reduced strength) and full completion.
	ns.SetOption("GuidingWind", "biomeParticles", false)
	ns.SetOption("GuidingWind", "strength", 30)
	step(overlay, 0.05)
	assert(countShown(leaves) == 0)
	for _ = 1, 35 do
		step(overlay, 0.1)
	end
	assert(not overlay:IsShown() and not wind.GetState().active)
	assert(countShown(textures) + countShown(overlay.lines) == 0, "all dragon regions hidden after completion")

	-- 4. Auto-gust runs calmer translucent serpent (no lightning bolts) and follows live facing.
	local oldGuidance, oldFacing = way.Guidance, GetPlayerFacing
	local facing = 0
	way.Guidance = function() return 900, {}, math.pi / 2, "corpse" end
	GetPlayerFacing = function() return facing end
	ns.SetOption("GuidingWind", "enabled", true)
	assert(wind.Summon(false))
	for _ = 1, 6 do
		step(overlay, 0.1)
	end
	assert(not wind.GetState().manual and overlay:IsShown())
	-- Only the 16 whisker segments may be shown on auto-gust (zero lightning bolts).
	assert(countShown(overlay.lines) <= 16, "auto-gust omits crackling lightning bolts")
	facing = math.pi / 2
	step(overlay, 0.05)
	assert(math.abs(wind.GetState().angle) < 1e-6, "live dragon follows player facing")
	GetPlayerFacing, way.Guidance = oldFacing, oldGuidance

	-- 5. Switching away mid-flight to all other styles and back reuses overlay resources.
	local totalBefore = #textures
	for _, style in ipairs({ "standard", "silk", "craneFlight", "wispStream" }) do
		ns.SetOption("GuidingWind", "style", style)
		assert(not overlay:IsShown() and countShown(textures) == 0)
		assert(wind.Preview() and wind.GetState().active and not overlay:IsShown())
		ns.SetOption("GuidingWind", "style", "tempestDragon")
		assert(not wind.GetState().active and wind.Preview())
	end
	assert(#textures == totalBefore, "reuses dragon overlay textures on replay")

	ns.SetOption("GuidingWind", "enabled", false)
	assert(not overlay:IsShown() and not wind.GetState().active)
	for key, value in pairs(saved) do
		ns.SetOption("GuidingWind", key, value)
	end
	print("guiding wind tempest dragon OK")
end)()
