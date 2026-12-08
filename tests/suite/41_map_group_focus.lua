-- Group focus on the world map (Modules/MapGroupFocus.lua): which units get a marker,
-- which canvas frames are hidden, and that hiding is undone exactly.
(function()
	local wm = ns:GetModule("WorldMap")
	local focus = ns.MapGroupFocus
	assert(wm.defaults.groupFocus == true, "the button is shown by default")

	local saved = {
		IsInRaid = IsInRaid, IsInGroup = IsInGroup, GetNumGroupMembers = GetNumGroupMembers,
		GetNumSubgroupMembers = GetNumSubgroupMembers, UnitIsUnit = UnitIsUnit, option = wm.db.groupFocus,
	}
	local raid, group = false, false
	IsInRaid = function() return raid end
	IsInGroup = function() return group end
	GetNumGroupMembers = function() return 3 end
	GetNumSubgroupMembers = function() return 2 end
	UnitIsUnit = function(unit) return unit == "raid2" end

	-- Units: none alone, party tokens in a group, raid tokens without the player in a raid.
	assert(#focus.Units() == 0, "no units alone")
	group = true
	local units = focus.Units()
	assert(#units == 2 and units[1] == "party1" and units[2] == "party2", "party members")
	raid = true
	units = focus.Units()
	assert(#units == 2 and units[1] == "raid1" and units[2] == "raid3", "raid members without the player")

	-- Which canvas children are hidden: symbols and addon layers, never map art or the group.
	assert(focus.ShouldHide({ pinTemplate = "AreaPOIPinTemplate" }), "Blizzard symbols hide")
	assert(focus.ShouldHide({ pinTemplate = "HereBeDragonsPinsTemplate" }), "other addons' pins hide")
	assert(focus.ShouldHide({}), "addon layers hide")
	assert(not focus.ShouldHide({ pinTemplate = "GroupMembersPinTemplate" }), "group pin stays")
	assert(not focus.ShouldHide({ pinTemplate = "MapExplorationPinTemplate" }), "explored map art stays")
	assert(not focus.ShouldHide({ pinTemplate = "FogOfWarPinTemplate" }), "fog of war stays")
	assert(not focus.ShouldHide({ SetMapAndLayer = function() end }), "map tiles stay")

	-- Hiding and restoring: alpha and mouse of Blizzard pins come back as they were.
	local function Frame(fields)
		fields.alpha = fields.alpha or 1
		function fields:GetAlpha() return self.alpha end
		function fields:SetAlpha(a) self.alpha = a end
		return fields
	end
	local pin = Frame({ pinTemplate = "AreaPOIPinTemplate", alpha = 0.8 })
	local zoomPin = Frame({ pinTemplate = "VignettePinTemplate", alphaFactor = 1, alpha = 0.5 })
	local function Mouse(frame)
		frame.click, frame.motion = true, true
		function frame:IsProtected() return false end
		function frame:IsMouseClickEnabled() return self.click end
		function frame:IsMouseMotionEnabled() return self.motion end
		function frame:SetMouseClickEnabled(on) self.click = on end
		function frame:SetMouseMotionEnabled(on) self.motion = on end
		return frame
	end
	local symbol = Mouse({})
	local secure = Mouse({})
	function secure:IsProtected() return true end
	local layer = Frame({ GetChildren = function() return symbol, secure end })
	local tiles = Frame({ SetMapAndLayer = function() end })
	local canvas = { GetChildren = function() return pin, zoomPin, layer, tiles end }

	Mouse(pin)
	focus.HideSymbols(canvas)
	assert(pin.alpha == 0 and zoomPin.alpha == 0 and layer.alpha == 0, "symbols faded out")
	assert(tiles.alpha == 1, "map tiles untouched")
	assert(pin.click == false and pin.motion == false, "hidden pins take no mouse")
	assert(symbol.click == false and symbol.motion == false, "symbols inside addon layers take no mouse")
	assert(secure.click == true, "protected frames stay untouched")
	-- A second pass (timer) keeps the first saved values.
	focus.HideSymbols(canvas)
	-- Zooming: Blizzard puts its zoom alpha back, the hook remembers it and fades again.
	zoomPin.alpha = 0.9
	focus.HideSymbols(canvas, true)
	assert(zoomPin.alpha == 0, "zoom alpha faded again")

	focus.RestoreSymbols()
	assert(pin.alpha == 0.8 and layer.alpha == 1, "original alpha back")
	assert(zoomPin.alpha == 0.9, "latest zoom alpha back")
	assert(pin.click == true and pin.motion == true, "mouse back")
	assert(symbol.click == true and symbol.motion == true, "layer symbols take the mouse again")
	focus.RestoreSymbols()
	assert(pin.alpha == 0.8, "restoring twice changes nothing")

	-- Option off or missing field.
	wm.db.groupFocus = nil
	assert(focus.Enabled(), "missing field counts as on")
	wm.db.groupFocus = false
	assert(not focus.Enabled(), "off")
	focus.SetActive(true)
	assert(not focus.IsActive(), "cannot be switched on while the option is off")

	IsInRaid, IsInGroup, GetNumGroupMembers = saved.IsInRaid, saved.IsInGroup, saved.GetNumGroupMembers
	GetNumSubgroupMembers, UnitIsUnit, wm.db.groupFocus = saved.GetNumSubgroupMembers, saved.UnitIsUnit, saved.option
	print("MapGroupFocus OK")
end)()
