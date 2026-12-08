-- Minimap: muting or unmuting emitter sounds restarts the sound system once so
-- already-playing SE3 ambient/weather loops stop or resume against the mute list.
(function()
	local globals = { "CreateFrame", "MinimapCluster", "MuteSoundFile", "UnmuteSoundFile", "PlaySoundFile", "StopSound",
		"Sound_GameSystem_RestartSoundSystem",
		"CreateScrollBoxListLinearView", "CreateDataProvider", "ScrollUtil", "UISpecialFrames", "ForeverPlusEmitterSounds",
		"C_Map", "GetRealZoneText", "GetSubZoneText", "GetInstanceInfo", "IsSubmerged", "MenuUtil" }
	local saved = {}
	for _, key in ipairs(globals) do saved[key] = rawget(_G, key) end

	local tracking, trigger, initialize, results, visibleRow = NewFrame("DropdownButton")
	local muted, playing = {}, nil
	local restarts, muteCallsBeforeRestart = 0, 0
	local muteCalls = 0
	local pendingTimer, cancelledTimers = nil, 0

	C_Map = setmetatable({
		GetBestMapForUnit = function() return 1453 end,
		GetPlayerMapPosition = function() return { GetXY = function() return 0.3, 0.4 end } end,
		GetWorldPosFromMapPos = function() return 0, { GetXY = function() return -8990, 478 end } end,
	}, { __index = saved.C_Map })
	GetRealZoneText = function() return "Stormwind" end
	GetSubZoneText = function() return "" end
	GetInstanceInfo = function() return "", "none" end
	IsSubmerged = function() return false end
	MinimapCluster = { Tracking = { Button = tracking } }
	MuteSoundFile = function(id)
		muted[id] = true
		muteCalls = muteCalls + 1
	end
	UnmuteSoundFile = function(id)
		muted[id] = nil
	end
	PlaySoundFile = function(id)
		playing = id
		return true, id
	end
	StopSound = function(handle)
		assert(handle == playing)
		playing = nil
	end
	Sound_GameSystem_RestartSoundSystem = function()
		restarts = restarts + 1
		muteCallsBeforeRestart = muteCalls
	end
	CreateScrollBoxListLinearView = function()
		return { SetElementExtent = function() end, SetElementInitializer = function(_, _, fn) initialize = fn end }
	end
	CreateDataProvider = function(entries) return entries end
	ScrollUtil = { InitScrollBoxListWithScrollBar = function(list)
		list.SetDataProvider = function(_, entries) results = entries end
		list.ReinitializeFrames = function()
			if visibleRow then initialize(visibleRow, visibleRow.file) end
		end
	end }
	MenuUtil = { CreateContextMenu = function() end }
	UISpecialFrames = {}
	CreateFrame = function(kind, name, parent, template)
		local frame = NewFrame(kind, name, parent)
		frame.SetEnabled = function(self, enabled) self.enabled = enabled and true or false end
		frame.SetChecked = function(self, value) self.checked = value end
		frame.GetChecked = function(self) return rawget(self, "checked") end
		frame.Enable = function(self) self.enabled = true end
		frame.Disable = function(self) self.enabled = false end
		if parent == tracking then trigger = frame end
		if template == "ButtonFrameTemplate" then
			frame.Inset = NewFrame("Frame", nil, frame)
			frame.SetTitle = function() end
		elseif template == "UICheckButtonTemplate" then
			frame.Text = NewFrame("FontString", nil, frame)
			frame.Text.SetText = function(self, value) self.text = value end
		elseif template == "SearchBoxTemplate" then
			frame.text = ""
			frame.GetText = function(self) return self.text end
			frame.SetText = function(self, value)
				self.text = value
				local handler = self:GetScript("OnTextChanged")
				if handler then handler(self) end
			end
			frame.ClearFocus = function() end
		end
		return frame
	end

	local module
	local fixture = setmetatable({
		NewModule = function(_, _, spec)
			module = spec
			module.ToggleEvent = function() end
			module.RegisterEvent = function() end
			module.db = ns.CopyDefaults(spec.defaults, {})
			module.cdb = ns.CopyDefaults(spec.charDefaults or {}, {})
			return module
		end,
		GetModule = function() return module end,
		OnAddOnLoaded = function(name, fn) if name == "Blizzard_Minimap" then fn() end end,
		RegisterDisplay = function() end,
		NewTimer = function(_, delay, callback)
			local handle = { delay = delay, callback = callback, cancelled = false }
			function handle:Cancel()
				if not self.cancelled then
					self.cancelled = true
					cancelledTimers = cancelledTimers + 1
				end
			end
			pendingTimer = handle
			return handle
		end,
	}, { __index = ns })
	LoadModuleFiles("Modules/Minimap.lua", nil, "ForeverPlus", fixture)
	module.db.emitterSoundKind = "rain"
	module:OnLogin()
	trigger:GetScript("OnClick")(trigger, "RightButton")
	local window = ForeverPlusEmitterSounds
	local bulk = window.BulkMute
	local toggleBulk = bulk:GetScript("OnClick")
	assert(#results == 7 and bulk.enabled, "rain filter populates bulk mute targets")

	-- Bulk mute restarts the sound system once after muting all results.
	toggleBulk(bulk)
	assert(restarts == 1 and muteCallsBeforeRestart == 7,
		"bulk mute restarts the sound system once after all MuteSoundFile calls")

	-- Bulk unmute also restarts the sound system once.
	toggleBulk(bulk)
	assert(restarts == 2, "bulk unmute restarts the sound system once")

	-- Rapid single-row toggles debounce into a single restart.
	local row = NewFrame("Frame")
	row.CreateFontString = function()
		local label = NewFrame("FontString")
		label.SetText = function(self, value) self.text = value end
		return label
	end
	row.Mute = false
	visibleRow = row
	initialize(row, results[1])
	row.Mute:SetChecked(true)
	row.Mute:GetScript("OnClick")(row.Mute)
	assert(restarts == 2 and pendingTimer and not pendingTimer.cancelled,
		"single mute schedules a debounced restart")
	initialize(row, results[2])
	row.Mute:SetChecked(true)
	row.Mute:GetScript("OnClick")(row.Mute)
	assert(restarts == 2 and cancelledTimers == 1,
		"rapid second single mute cancels the previous restart timer")

	-- Bulk action supersedes any pending single-row restart timer so only one restart runs.
	toggleBulk(bulk)
	assert(restarts == 3 and cancelledTimers == 2 and pendingTimer.cancelled,
		"bulk toggle cancels a pending single-row timer and restarts immediately")

	-- Debounced timer runs the restart and stops any active preview handle.
	initialize(row, results[1])
	row.Mute:SetChecked(false)
	row.Mute:GetScript("OnClick")(row.Mute)
	row.Preview:GetScript("OnClick")(row.Preview)
	assert(playing == results[1][1] and pendingTimer and not pendingTimer.cancelled)
	pendingTimer.callback()
	assert(restarts == 4 and not playing, "debounced restart runs once and stops active previews")

	-- Missing restart API is tolerated cleanly.
	Sound_GameSystem_RestartSoundSystem = nil
	toggleBulk(bulk)
	assert(restarts == 4, "missing Sound_GameSystem_RestartSoundSystem does not error")

	for _, key in ipairs(globals) do _G[key] = saved[key] end
	print("emitter ambience reload OK")
end)()
