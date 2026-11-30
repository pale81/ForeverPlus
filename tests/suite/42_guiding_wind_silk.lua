-- Guiding Wind styles (Modules/GuidingWind.lua) and the "Seidensturm" style (Modules/GuidingWindSilk.lua).
(function()
	local wind = ns:GetModule("GuidingWind")
	local P = ns.PortraitModesPrivate
	local saved = { style = wind.db.style, enabled = wind.db.enabled, particles = wind.db.biomeParticles }
	local function near(a, b, eps) return math.abs(a - b) < (eps or 1e-6) end

	-- 1. Standard stays the default; the silk style is registered and offered in the settings dropdown.
	assert(wind.defaults.style == "standard", "standard wind stays the default style")
	local styles = wind.Styles()
	assert(styles[1].key == "standard" and styles[1].start == nil, "standard is the first style and drawn by GuidingWindGust")
	local silk
	for _, style in ipairs(styles) do
		if style.key == "silk" then silk = style end
	end
	assert(silk and silk.name == ns.L.WIND_STYLE_SILK and silk.start and silk.hide and silk.state, "silk style registered")
	local styleOpt
	for _, opt in ipairs(wind.options) do
		if opt.key == "style" then styleOpt = opt end
	end
	local values = styleOpt and styleOpt.type == "dropdown" and styleOpt.values() or {}
	assert(values[1] and values[1][1] == "standard" and #values == #styles, "settings dropdown lists every style")

	-- 2. Portrait menu control walks through the styles; number controls keep stepping as before.
	local styleCtrl, intervalCtrl
	for _, feature in ipairs({ P.ITEM_BY_KEY.guidingWind }) do
		for _, ctrl in ipairs(feature.controls) do
			if ctrl.key == "style" then styleCtrl = ctrl end
			if ctrl.key == "interval" then intervalCtrl = ctrl end
		end
	end
	assert(styleCtrl and intervalCtrl, "Guiding Wind menu has a style control")
	ns.SetOption("GuidingWind", "style", "standard")
	assert(P.ControlText(styleCtrl) == ns.L.WIND_STYLE_STANDARD and P.ControlStep(styleCtrl, -1) == nil
		and P.ControlStep(styleCtrl, 1) == styles[2].key, "style control starts at Standard and steps forward")
	ns.SetOption("GuidingWind", "style", "silk")
	assert(P.ControlText(styleCtrl) == ns.L.WIND_STYLE_SILK and P.ControlStep(styleCtrl, -1) ~= nil, "style control shows the silk style")
	ns.SetOption("GuidingWind", "style", "gone")
	assert(P.ControlText(styleCtrl) == ns.L.WIND_STYLE_STANDARD, "unknown saved style shows as Standard")
	local interval = wind.db.interval
	assert(P.ControlStep(intervalCtrl, 1) == interval + 1 and P.ControlText(intervalCtrl) == ns.L.WIND_INTERVAL_FMT:format(interval),
		"number controls still step and format")

	-- 3. The wind comes from behind the camera (big, below the screen) and converges on the target.
	local x, y, scale = wind.SilkPath(0, 0, 0, 0)
	assert(near(x, 0.5) and y < 0 and scale > 1.5, "ahead: starts big below the screen")
	x, y, scale = wind.SilkPath(0, 0, 1, 0)
	local tx, ty = wind.SilkTargetPoint(0)
	assert(near(x, tx) and near(y, ty) and near(tx, 0.5) and ty > 0.55 and scale < 0.6, "ahead: ends small on the horizon")
	x = wind.SilkPath(math.pi / 2, 0, 1, 0)
	assert(x < 0, "left: leaves the screen on the left")
	x = wind.SilkPath(-math.pi / 2, 0, 1, 0)
	assert(x > 1, "right: leaves the screen on the right")
	x, y, scale = wind.SilkPath(math.pi, 0, 1, 0)
	assert(y < 0 and scale > 1, "behind: sweeps down past the camera")
	local lx = wind.SilkPath(0, -1, 0.5, 0)
	local rx = wind.SilkPath(0, 1, 0.5, 0)
	local ex1 = wind.SilkPath(0, -1, 1, 0)
	local ex2 = wind.SilkPath(0, 1, 1, 0)
	assert(math.abs(rx - lx) > 4 * math.abs(ex2 - ex1), "lanes spread in the middle and converge at the target")

	-- 4. With the silk style a preview draws its own overlay and cleans up afterwards.
	ns.SetOption("GuidingWind", "style", "silk")
	assert(wind.Preview(0, "forest"), "silk preview starts")
	local root = _G.ForeverPlusGuidingWindSilk
	local standardRoot = _G.ForeverPlusGuidingWind
	assert(root and root:IsShown() and (not standardRoot or not standardRoot:IsShown()), "only the silk overlay is shown")
	local state = wind.GetState()
	assert(state.active and state.rootShown and state.manual and state.biome == "forest", "GetState reports the silk gust")
	local onUpdate = root:GetScript("OnUpdate")
	for _ = 1, 8 do onUpdate(root, 0.1) end
	local shown = 0
	for _, line in ipairs(root.lines) do
		if line:IsShown() then
			assert(line.startPoint and line.endPoint and line.thickness >= 1, "visible silk line has points and thickness")
			shown = shown + 1
		end
	end
	assert(shown >= 60, "silk gust renders ribbons and ground waves: " .. shown)
	for _ = 1, 40 do
		if not root:IsShown() then break end
		onUpdate(root, 0.1)
	end
	assert(not root:IsShown() and not wind.GetState().active, "silk overlay hides itself after the gust")
	for _, line in ipairs(root.lines) do
		assert(not line:IsShown(), "all silk lines hidden after the gust")
	end

	-- 5. Switching back to standard stops a running silk gust; unknown styles fall back to standard.
	wind.Preview(0, "forest")
	ns.SetOption("GuidingWind", "style", "standard")
	assert(not root:IsShown(), "switching style hides the silk gust")
	ns.SetOption("GuidingWind", "style", "gone")
	wind.Preview(0, "forest")
	assert(_G.ForeverPlusGuidingWind:IsShown() and not root:IsShown(), "unknown style falls back to the standard wind")

	-- 6. Disabling the wind hides a running silk gust too.
	ns.SetOption("GuidingWind", "style", "silk")
	ns.SetOption("GuidingWind", "enabled", true)
	wind.Preview(0, "forest")
	ns.SetOption("GuidingWind", "enabled", false)
	assert(not root:IsShown() and not wind.GetState().active, "disabling the wind hides the silk gust")

	ns.SetOption("GuidingWind", "style", saved.style)
	ns.SetOption("GuidingWind", "enabled", saved.enabled)
	ns.SetOption("GuidingWind", "biomeParticles", saved.particles)
	print("GuidingWind silk style OK")
end)()
