-- Character Atlas through the canvas post-hook, note editor and native menus.
do
	local L = ns.L
	local worldMap = ns:GetModule("WorldMap")
	local elwynn, westfall, continent = 1429, 1436, 1415

	local function Menu()
		local menu = { children = {} }
		function menu:CreateButton(label, action)
			local child = Menu()
			child.label, child.action = label, action
			self.children[#self.children + 1] = child
			return child
		end
		menu.CreateCheckbox = menu.CreateButton
		menu.CreateTitle = menu.CreateButton
		menu.CreateDivider = function() end
		menu.SetTooltip = function() end
		menu.SetScrollMode = function(_, extent) assert(extent > 0) end
		function menu:Find(label)
			for _, child in ipairs(self.children) do
				if child.label == label then return child end
			end
		end
		return menu
	end

	local function Session(character)
		local ui = { mapID = elwynn, alt = true, motion = true, scale = 1, width = 1000, height = 600, shown = true }
		local map, canvas, tracking = {}, {}, {}
		local records, queue, buttons = {}, {}, {}
		local editor, events, filter
		local module = { db = ns.CopyDefaults(worldMap.defaults, {}), cdb = ns.CopyDefaults(worldMap.charDefaults, character) }
		local waypoint = { SetOnMap = function(id, x, y, name)
			records[#records + 1] = { id, x, y, name }
			return not ui.rejectWaypoint
		end }

		local function Frame(parent)
			local f = { scripts = {}, shown = true, events = {} }
			function f:GetParent() return parent end
			function f:IsForbidden() return false end
			function f:SetScript(script, callback) self.scripts[script] = callback end
			function f:Show() self.shown = true end
			function f:Hide()
				local wasShown = self.shown
				self.shown = false
				if wasShown and self.scripts.OnHide then self.scripts.OnHide(self) end
			end
			function f:IsShown() return self.shown end
			function f:SetPoint(...) self.point = { ... } end
			function f:SetSize(w, h) self.w, self.h = w, h end
			function f:SetScale(scale) self.scale = scale end
			function f:SetText(text) self.text = text end
			function f:GetText() return self.text end
			function f:SetFrameLevel(level) self.level = level end
			function f:GetFrameLevel() return self.level end
			function f:SetFocus() self.focused = true end
			function f:ClearFocus() self.focused = false end
			function f:SetMaxLetters(count) self.limit = count end
			function f:SetMouseClickEnabled(enabled) self.clickable = enabled end
			function f:SetMouseMotionEnabled(enabled) self.motion = enabled end
			function f:RegisterEvent(event) self.events[event] = true end
			function f:EnableMouse() end
			function f:SetAllPoints() end
			function f:SetClampedToScreen() end
			function f:SetFrameStrata() end
			function f:SetAutoFocus() end
			function f:HighlightText() end
			function f:ClearAllPoints() self.point = nil end
			function f:CreateFontString() return Frame() end
			function f:CreateTexture()
				return { SetAllPoints = function() end, SetAtlas = function() end,
					SetDesaturated = function() end, SetVertexColor = function() end }
			end
			return f
		end
		local function CreateFrame(kind, _, parent, template)
			local frame = Frame(parent)
			if template == "DialogBorderTemplate" then editor = frame end
			if not parent then events = frame end
			if kind == "Frame" and parent and parent.GetParent and parent:GetParent() == canvas then buttons[#buttons + 1] = frame end
			return frame
		end

		function map:IsShown() return ui.shown end
		function map:IsForbidden() return false end
		function map:GetMapID() return ui.mapID end
		function map:GetCanvas() return canvas end
		function map:GetCanvasContainer() return self end
		function map:GetCanvasScale() return ui.scale end
		function map:IsCanvasMouseFocus() return ui.motion end
		function map:GetPinFrameLevelsManager()
			return { GetFrameLevelStart = function(_, key) assert(key == "PIN_FRAME_LEVEL_MAP_HIGHLIGHT"); return 19 end }
		end
		function map:HookScript(script, callback) self[script] = callback end
		function map:OnMapChanged() end
		function map:OnCanvasScaleChanged() end
		function map:OnCanvasSizeChanged() end
		function map:ProcessCanvasClickHandlers()
			ui.nativeClicks = (ui.nativeClicks or 0) + 1
			if tracking.isActive then
				tracking:SetActive(false) -- USER_WAYPOINT_UPDATED fires before the post-hook.
				return true
			end
			return ui.ctrl
		end
		function canvas:GetParent() return map end
		function canvas:GetWidth() return ui.width end
		function canvas:GetHeight() return ui.height end
		function canvas:IsMouseOver() return not ui.outside end
		function tracking:SetActive(on) self.isActive = on end
		map.WorldMapTrackingPinButton = tracking

		local secret = {}
		local ctx = {
			GetModule = function(_, name) return name == "WorldMap" and module or waypoint end,
			AddMapFilterEntry = function(fn) filter = fn end,
			NextFrame = function(_, fn) queue[#queue + 1] = fn end,
			Secret = function(v) return v == secret end,
			Number = function(v) return type(v) == "number" and v or nil end,
			CreateOptionCheckbox = function(menu, label, name, key, tooltip)
				assert(name == "WorldMap" and key == "personalAtlas" and tooltip == L.MAP_ATLAS_DESC)
				return menu:CreateCheckbox(label)
			end,
			PrintAlways = function(message) ui.message = message end,
		}
		setmetatable(ctx, { __index = ns })
		local tip = Frame()
		function tip:GetOwner() return self.owner end
		function tip:SetOwner(owner) self.owner = owner end
		local env = setmetatable({
			CreateFrame = CreateFrame,
			InCombatLockdown = function() return ui.combat end,
			IsAltKeyDown = function() return ui.alt end,
			IsControlKeyDown = function() return ui.ctrl end,
			IsShiftKeyDown = function() return ui.shift end,
			GetMouseFoci = function() return { ui.focus } end,
			C_Map = { CanSetUserWaypointOnMap = function(id)
				return not ui.noWaypoint and (id == elwynn or id == westfall)
			end },
			hooksecurefunc = function(owner, method, hook)
				local original = assert(owner[method])
				owner[method] = function(self, ...)
					local result = original(self, ...)
					hook(self, ...)
					return result
				end
			end,
			MenuUtil = { CreateContextMenu = function(_, generate)
				ui.pinMenu = Menu()
				generate(nil, ui.pinMenu)
			end },
			GameTooltip = tip,
			GameTooltip_SetTitle = function(self, title) self.title = title end,
			GameTooltip_AddNormalLine = function(self, line) self.lastLine = line end,
		}, { __index = _G })
		local loadAtlas = assert(loadfile(root .. "/Modules/MapAtlas.lua"))
		setfenv(loadAtlas, env)
		loadAtlas("ForeverPlus", ctx)
		ctx.MapAtlas.Setup(map)

		function ui:Flush()
			local pending = queue
			queue = {}
			for _, fn in ipairs(pending) do fn() end
		end
		function ui:Click(x, y, button)
			button = button or "LeftButton"
			map:OnMouseDown(button)
			return map:ProcessCanvasClickHandlers(button, x, y)
		end
		function ui:ClickPin(pin, button)
			assert(pin.clickable == false, "map drag and click processing must pass through a pin")
			self.focus = pin
			self:Click(pin.pin.x, pin.pin.y, button)
			self.focus = nil
			self:Flush()
		end
		function ui:ChangeMap(id)
			self.mapID = id
			map:OnMapChanged()
		end
		function ui:Toggle(on)
			module.db.personalAtlas = on
			ctx.MapAtlas.Refresh()
		end
		function ui:MarkerCount()
			local count = 0
			for _, button in ipairs(buttons) do
				if button:IsShown() then count = count + 1 end
			end
			return count
		end
		function ui:Editor() return editor end
		function ui:Notes() return module.cdb.atlasPins end
		function ui:Menu()
			local menu = Menu()
			ns.AddSortedMenuEntries(menu, filter)
			return assert(menu:Find(L.MAP_ATLAS))
		end
		function ui:Event(event)
			assert(events.events[event])
			events.scripts.OnEvent(events, event)
		end
		ui.map, ui.tracking, ui.buttons, ui.records, ui.secret, ui.tip = map, tracking, buttons, records, secret, tip
		ui.placeHint = { owningMap = map, symbol = { hover = true }, IsForbidden = function() return false end }
		ui.nativePin = { owningMap = map, IsForbidden = function() return false end }
		ui.forbidden = { IsForbidden = function() return true end }
		return ui
	end

	local oldCharacter = { collectedDiscoveries = { example = true } }
	local atlas = Session(oldCharacter)
	assert(worldMap.defaults.personalAtlas == true and atlas:Notes() and oldCharacter.collectedDiscoveries.example)
	assert(atlas:Menu():Find(L.MAP_ATLAS_ADD_HINT))
	assert(atlas:MarkerCount() == 0 and not atlas:Editor(), "an existing character starts with an empty atlas")

	-- The native click remains in charge. Neither a right click, modifiers,
	-- another motion target, nor a click outside the artwork opens the editor.
	atlas.alt = false
	atlas:Click(0.2, 0.3)
	atlas.alt, atlas.ctrl = true, true
	assert(atlas:Click(0.2, 0.3) == true)
	atlas.ctrl, atlas.shift = false, true
	atlas:Click(0.2, 0.3)
	atlas.shift = false
	atlas:Click(0.2, 0.3, "RightButton")
	atlas.motion = false
	atlas:Click(0.2, 0.3)
	atlas.motion, atlas.outside = true, true
	atlas:Click(0.2, 0.3)
	atlas.outside = false
	atlas.tracking:SetActive(true)
	assert(atlas:Click(0.2, 0.3) == true and not atlas.tracking.isActive)
	atlas:Flush()
	assert(atlas.nativeClicks == 7 and not atlas:Editor())

	atlas:Click(-0.1, 0.4)
	atlas:Click(0.4, 1.1)
	atlas:Click(atlas.secret, 0.4)
	atlas:Click(0/0, 0.4)
	atlas.focus = atlas.forbidden
	atlas:Click(0.25, 0.5)
	atlas.focus = atlas.secret
	atlas:Click(0.25, 0.5)
	atlas.focus = nil
	atlas:Flush()
	assert(not atlas:Editor())
	atlas:ChangeMap(continent)
	atlas:Click(0.2, 0.3)
	atlas:Flush()
	assert(not atlas:Editor() and not atlas:Notes()[continent])
	atlas:ChangeMap(-1)
	atlas:Click(0.2, 0.3)
	atlas:ChangeMap(atlas.secret)
	atlas:Click(0.2, 0.3)
	atlas:Flush()
	assert(not atlas:Editor(), "invalid map IDs never create a draft")
	atlas:ChangeMap(elwynn)
	atlas:Click(0.2, 0.3)
	atlas:ChangeMap(westfall)
	atlas:Flush()
	assert(not atlas:Editor(), "native navigation cancels a queued placement")
	atlas:ChangeMap(elwynn)

	atlas.motion, atlas.focus = false, atlas.nativePin
	atlas:Click(0.25, 0.5)
	atlas:Flush()
	assert(not atlas:Editor(), "a native pin takes precedence over the Atlas")
	atlas.focus = atlas.placeHint
	atlas:Click(0.25, 0.5)
	atlas:Flush()
	atlas.motion, atlas.focus = true, nil
	local editor = assert(atlas:Editor(), "a click-through place hint leaves the canvas available")
	assert(editor:IsShown() and editor.Note.focused and editor.Note.limit == 80)
	atlas.noWaypoint = true
	editor.Note.scripts.OnEnterPressed(editor.Note)
	assert(not editor:IsShown() and not atlas:Notes()[elwynn], "validate the map again when saving")
	atlas.noWaypoint = false
	atlas:Click(0.25, 0.5)
	atlas:Flush()
	editor.Note:SetText("  Kräuter |c12345678  ")
	editor.Note.scripts.OnEnterPressed(editor.Note)
	local pins = atlas:Notes()[elwynn]
	assert(pins[1].note == "Kräuter |c12345678" and pins[1].x == 0.25 and pins[1].y == 0.5)
	assert(not editor:IsShown() and not editor.Note.focused and atlas:MarkerCount() == 1)
	local first = assert(atlas.buttons[1])
	assert(first.level == 19 and first.point[4] == 250 and first.point[5] == -300)
	atlas.scale = 2
	atlas.map:OnCanvasScaleChanged()
	assert(first.scale == 0.5 and first.point[4] * first.scale == 250 and first.point[5] * first.scale == -300)
	atlas.width = 800
	atlas.map:OnCanvasSizeChanged()
	assert(first.point[4] * first.scale == 200, "the exact position follows canvas dimensions")

	-- A click-through marker can keep its hover texture while Blizzard reports the canvas as focus.
	atlas.focus = atlas.map
	atlas:Click(0.255, 0.495)
	atlas:Flush()
	assert(#atlas.records == 0 and atlas.pinMenu and not editor:IsShown(), "a hit on a pin opens its actions even with canvas focus")
	atlas.focus = nil
	atlas.alt = false
	atlas:ClickPin(first, "RightButton")
	assert(#atlas.records == 0, "right-click belongs to native map navigation")
	atlas.focus = atlas.nativePin
	atlas:Click(0.25, 0.5)
	atlas:Flush()
	assert(#atlas.records == 0, "a native marker takes precedence over an overlapping Atlas pin")
	atlas.focus = atlas.map
	atlas:Click(0.26, 0.5)
	atlas:Flush()
	assert(#atlas.records == 0, "a click outside the small zoomed marker does not set a waypoint")
	atlas:Click(0.255, 0.495)
	atlas:Flush()
	atlas.focus = nil
	local dest = assert(atlas.records[1], "a left click on the pin sets the waypoint with canvas focus")
	assert(dest[1] == elwynn and dest[2] == 25 and dest[3] == 50 and dest[4] == "Kräuter ||c12345678")
	atlas.rejectWaypoint = true
	atlas:ClickPin(first)
	assert(atlas.message == L.MAP_ATLAS_NO_WAYPOINT and pins[1].note == "Kräuter |c12345678")
	atlas.rejectWaypoint = false
	atlas.tracking:SetActive(true)
	assert(not first.motion)
	atlas.tracking:SetActive(false)
	atlas.ctrl = true
	atlas:Event("MODIFIER_STATE_CHANGED")
	assert(not first.motion)
	atlas.ctrl = false
	atlas:Event("MODIFIER_STATE_CHANGED")
	assert(first.motion)
	assert(not first.clickable and not first.scripts.OnClick)
	atlas.alt = true
	atlas:ClickPin(first)
	atlas.pinMenu:Find(L.MAP_ATLAS_EDIT).action()
	assert(editor:IsShown() and editor.Note:GetText() == pins[1].note)
	editor.Note:SetText("   ")
	editor.Note.scripts.OnEnterPressed(editor.Note)
	assert(pins[1].note == "", "a blank note leaves the actual pin in place")
	atlas.alt = false
	atlas:ClickPin(first)
	assert(atlas.records[#atlas.records][4] == L.MAP_ATLAS_PIN)

	atlas.alt = true
	atlas:Click(0.7, 0.8)
	atlas:Flush()
	editor.Note:SetText("Second")
	editor.Note.scripts.OnEnterPressed(editor.Note)
	assert(atlas:MarkerCount() == 2)
	local list = atlas:Menu():Find(L.MAP_ATLAS_THIS_MAP)
	assert(list:Find(("%s (%s)"):format(L.MAP_ATLAS_PIN, L.MAP_ATLAS_COORDS:format(25, 50))))
	local second = list:Find(("Second (%s)"):format(L.MAP_ATLAS_COORDS:format(70, 80)))
	second:Find(L.MAP_ATLAS_EDIT).action()
	editor.Note:SetText("Cancelled")
	editor.Note.scripts.OnEscapePressed(editor.Note)
	assert(pins[2].note == "Second" and not editor:IsShown())

	atlas:Click(0.1, 0.2)
	atlas:Flush()
	atlas.combat = true
	atlas:Event("PLAYER_REGEN_DISABLED")
	assert(not editor:IsShown() and not first.motion)
	second:Find(L.MAP_ATLAS_REMOVE).action()
	assert(pins[2], "a menu action from before combat is rejected")
	atlas:Click(0.1, 0.2)
	atlas.combat = false
	atlas:Event("PLAYER_REGEN_ENABLED")
	atlas:Flush()
	assert(first.motion and not editor:IsShown())
	second:Find(L.MAP_ATLAS_REMOVE).action()
	assert(pins[2], "combat invalidates the previous menu even after regeneration")

	atlas:Click(0.1, 0.2)
	atlas:Toggle(false)
	atlas:Toggle(true)
	atlas:Flush()
	assert(not editor:IsShown() and atlas:MarkerCount() == 2)
	atlas:Toggle(false)
	assert(atlas:MarkerCount() == 0 and atlas:Notes()[elwynn] == pins and not atlas:Menu():Find(L.MAP_ATLAS_THIS_MAP))
	atlas:Toggle(true)
	atlas:ChangeMap(westfall)
	assert(atlas:MarkerCount() == 0 and not atlas:Menu():Find(L.MAP_ATLAS_THIS_MAP))
	atlas:Click(0.4, 0.6)
	atlas:Flush()
	editor.Note.scripts.OnEnterPressed(editor.Note)
	assert(atlas:MarkerCount() == 1 and atlas:Notes()[westfall][1].note == "")
	atlas.shown = false
	atlas.map:OnHide()
	assert(atlas:MarkerCount() == 0)
	atlas.shown = true
	atlas.map:OnShow()
	assert(atlas:MarkerCount() == 1)
	atlas:ChangeMap(elwynn)
	assert(atlas:MarkerCount() == 2)

	local saved = ns.CopyDefaults(oldCharacter, {})
	saved.atlasPins[elwynn][7] = { x = 0.3, y = 4, note = "invalid" }
	saved.atlasPins[elwynn][8] = "malformed"
	local reloaded = Session(saved)
	assert(reloaded:MarkerCount() == 2 and reloaded:Notes()[elwynn][2].note == "Second")
	reloaded:ChangeMap(westfall)
	assert(reloaded:MarkerCount() == 1 and reloaded:Notes()[westfall][1].x == 0.4)
	local other = Session({})
	assert(other:MarkerCount() == 0 and not next(other:Notes()), "pins never leak to another character")
	second:Find(L.MAP_ATLAS_REMOVE).action()
	assert(atlas:MarkerCount() == 2, "returning to a map does not revive old menu actions")
	second = atlas:Menu():Find(L.MAP_ATLAS_THIS_MAP):Find(("Second (%s)"):format(L.MAP_ATLAS_COORDS:format(70, 80)))
	second:Find(L.MAP_ATLAS_REMOVE).action()
	assert(atlas:MarkerCount() == 1 and not pins[2] and reloaded:Notes()[elwynn][2])
	second:Find(L.MAP_ATLAS_EDIT).action()
	assert(not editor:IsShown(), "a removed pin no longer has live menu actions")

	local overlap = Session({ atlasPins = { [elwynn] = {
		{ x = 0.25, y = 0.5, note = "One" },
		{ x = 0.258, y = 0.5, note = "Two" },
	} } })
	local bottom, top = overlap.buttons[1].pin, overlap.buttons[2]
	overlap.alt, overlap.focus = false, top
	overlap:Click(bottom.x, bottom.y)
	overlap:Flush()
	assert(overlap.records[1][4] == top.pin.note, "the actual Atlas focus wins over a closer, overlapping marker")
	overlap.focus = overlap.map
	overlap:Click(bottom.x, bottom.y)
	overlap:Flush()
	assert(overlap.records[2][4] == bottom.note, "without marker focus the closest hit wins")

	print("personal map atlas OK")
end
