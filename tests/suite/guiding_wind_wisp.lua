-- Exercise Guiding Wind style "Irrwischzug" (wispStream) across menus, geometry, live facing and overlay reuse.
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

	-- 1. Menu and settings integration (does not disturb default or existing styles).
	local choice
	for _, control in ipairs(menu.ITEM_BY_KEY.guidingWind.controls) do
		if control.key == "style" then
			choice = control
		end
	end
	assert(choice and wind.defaults.style == "standard")
	ns.SetOption("GuidingWind", "style", "standard")
	for _ = 1, #wind.Styles() do
		if wind.db.style == "wispStream" then
			break
		end
		ns.SetOption("GuidingWind", "style", assert(menu.ControlStep(choice, 1)))
	end
	assert(wind.db.style == "wispStream" and menu.ControlText(choice) == ns.L.WIND_STYLE_WISP)

	local offered = 0
	for _, opt in ipairs(wind.options) do
		if opt.key == "style" then
			for _, item in ipairs(opt.values()) do
				if item[1] == "wispStream" and item[2] == ns.L.WIND_STYLE_WISP then
					offered = offered + 1
				end
			end
		end
	end
	assert(offered == 1, "settings lists Irrwischzug exactly once")

	-- 2. Pure 3D spine & helix geometry checks.
	local ax0, ay0, as0 = wind.WispSpinePoint(0, 0.1)
	local ax1, ay1, as1 = wind.WispSpinePoint(0, 0.9)
	assert(ay1 > ay0 and as1 < as0, "ahead spine recedes upward and foreshortens")
	local lx0 = wind.WispSpinePoint(math.pi / 2, 0.1)
	local lx1 = wind.WispSpinePoint(math.pi / 2, 0.9)
	assert(lx1 < lx0, "left spine travels left")
	local rx0 = wind.WispSpinePoint(-math.pi / 2, 0.1)
	local rx1 = wind.WispSpinePoint(-math.pi / 2, 0.9)
	assert(rx1 > rx0, "right spine travels right")
	local _, by0, bs0 = wind.WispSpinePoint(math.pi, 0.1)
	local _, by1, bs1 = wind.WispSpinePoint(math.pi, 0.9)
	assert(by1 < by0 and bs1 > bs0, "behind spine pulls toward foreground and grows")
	local hxA = wind.WispHelixPoint(0, 0.5, 1.65, 0, 0.08)
	local hxB = wind.WispHelixPoint(0, 0.5, 1.65, math.pi, 0.08)
	assert(math.abs(hxA - hxB) > 0.01, "counter-phased helix strands separate laterally")

	-- 3. Overlay creation, viewport sizing, animation phases, and resource reuse.
	local textures, wispTex, leaves = {}, {}, {}
	local oldCreate = CreateFrame
	CreateFrame = function(kind, name, parent, ...)
		local f = oldCreate(kind, name, parent, ...)
		if name == "ForeverPlusGuidingWindWisp" then
			assert(parent == (WorldFrame or UIParent))
			f.w, f.h = 1920, 1080
			f.CreateTexture = function()
				local t = NewFrame("Texture")
				textures[#textures + 1] = t
				function t:SetTexture(path)
					local list = path:match("GuidingWindWisp$") and wispTex or leaves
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
	assert(wind.Preview(0, "forest"))
	CreateFrame = oldCreate

	local overlay = assert(rawget(_G, "ForeverPlusGuidingWindWisp"))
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

	assert(#wispTex > 10 and #leaves == 16 and wind.GetState().biome == "forest" and not wind.GetState().timerActive)
	-- Advance into active flight phase across all four directions.
	for _, angle in ipairs({ 0, math.pi / 2, -math.pi / 2, math.pi }) do
		assert(wind.Preview(angle, "forest"))
		for _ = 1, 8 do
			step(overlay, 0.1)
		end
		assert(countShown(wispTex) >= 6 and countShown(leaves) > 0 and countShown(overlay.lines) > 25)
	end

	-- Advance to horizon beacon phase for ahead direction.
	assert(wind.Preview(0, "volcanic"))
	for _ = 1, 15 do
		step(overlay, 0.1)
	end
	assert(wind.GetState().active and countShown(wispTex) > 0)

	-- Dynamic options mid-gust (particles off + low strength) and clean finish.
	ns.SetOption("GuidingWind", "biomeParticles", false)
	ns.SetOption("GuidingWind", "strength", 30)
	step(overlay, 0.05)
	assert(countShown(leaves) == 0)
	for _ = 1, 30 do
		step(overlay, 0.1)
	end
	assert(not overlay:IsShown() and not wind.GetState().active)
	assert(countShown(textures) + countShown(overlay.lines) == 0, "all regions hidden after gust completes")

	-- 4. Auto-gust runs calmer subset and tracks live player facing changes.
	local oldGuidance, oldFacing = way.Guidance, GetPlayerFacing
	local facing = 0
	way.Guidance = function() return 900, {}, math.pi / 2, "corpse" end
	GetPlayerFacing = function() return facing end
	ns.SetOption("GuidingWind", "enabled", true)
	assert(wind.Summon(false))
	for _ = 1, 7 do
		step(overlay, 0.1)
	end
	assert(not wind.GetState().manual and overlay:IsShown())
	facing = math.pi / 2
	step(overlay, 0.05)
	assert(math.abs(wind.GetState().angle) < 1e-6, "live wisp stream follows facing changes")
	GetPlayerFacing, way.Guidance = oldFacing, oldGuidance

	-- 5. Switching away mid-flight to all existing styles and back reuses overlay resources.
	local totalBefore = #textures
	for _, style in ipairs({ "standard", "silk", "craneFlight" }) do
		ns.SetOption("GuidingWind", "style", style)
		assert(not overlay:IsShown() and countShown(textures) == 0)
		assert(wind.Preview() and wind.GetState().active and not overlay:IsShown())
		ns.SetOption("GuidingWind", "style", "wispStream")
		assert(not wind.GetState().active and wind.Preview())
	end
	assert(#textures == totalBefore, "reuses overlay textures on replay")

	ns.SetOption("GuidingWind", "enabled", false)
	assert(not overlay:IsShown() and not wind.GetState().active)
	for key, value in pairs(saved) do
		ns.SetOption("GuidingWind", key, value)
	end
	print("guiding wind wisp stream OK")
end)()
