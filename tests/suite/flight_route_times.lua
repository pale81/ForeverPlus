(function()
	local flight = ns:GetModule("Flight")
	local addTimeLine = uv(flight.OnLogin, "AddTimeLine")
	local showRoutes = uv(flight.OnLogin, "ShowRoutes")
	local onTakeTaxi = uv(flight.OnLogin, "OnTakeTaxi")
	local globals = { "NumTaxiNodes", "TaxiNodeGetType", "TaxiNodeName", "TaxiNodeCost", "GetNumRoutes",
		"TaxiGetNodeSlot", "GameTooltip", "TaxiFrame", "FlightMapFrame", "UnitOnTaxi", "GetTime",
		"HIGHLIGHT_FONT_COLOR", "GRAY_FONT_COLOR" }
	local saved = {}
	for _, name in ipairs(globals) do saved[name] = rawget(_G, name) end
	local savedTimes, savedLast, savedEnabled, savedPopupOption = flight.db.times, flight.db.lastFlight,
		flight.db.enabled, flight.db.routePopup
	local savedPanel, savedAfter, savedTurnIns = ns.CreatePanel, ns.After, ns.FlightTurnIns
	local savedPopup = uv(showRoutes, "popup")
	local savedBar, savedCurrent = uv(flight.OnBarClick, "bar"), uv(flight.Finish, "current")
	local savedPending = uv(onTakeTaxi, "pending")

	local names = { "Dunkelhain, Dämmerwald", "Stormwind, Elwynn", "Ironforge, Dun Morogh", "Thelsamar, Loch Modan" }
	local kinds = { "CURRENT", "DISTANT", "DISTANT", "REACHABLE" }
	local legs = { { 1, 2 }, { 2, 3 }, { 3, 4 } }
	NumTaxiNodes = function() return #names end
	TaxiNodeGetType = function(i) return kinds[i] end
	TaxiNodeName = function(i) return names[i] end
	TaxiNodeCost = function() return 0 end
	GetNumRoutes = function(index) return index == 4 and #legs or 0 end
	TaxiGetNodeSlot = function(index, leg, source) return index == 4 and legs[leg][source and 1 or 2] end
	local lastLine
	GameTooltip = { AddLine = function(_, line) lastLine = line end, Show = function() end }
	TaxiFrame, FlightMapFrame = NewFrame("Frame"), false
	HIGHLIGHT_FONT_COLOR = { GetRGB = function() return 1, 1, 1 end }
	GRAY_FONT_COLOR = HIGHLIGHT_FONT_COLOR
	local function Text()
		return { SetText = function(self, value) self.text = value end }
	end
	local panel = NewFrame("Frame")
	panel.Title = Text()
	panel.CreateFontString = function()
		local font = NewFrame("FontString")
		font.SetText = Text().SetText
		return font
	end
	setuv(showRoutes, "popup", nil)
	ns.CreatePanel = function() return panel end
	ns.FlightTurnIns = nil

	local function Key(from, to) return names[from] .. " -> " .. names[to] end
	local wholeRoute, middle, reverse = Key(1, 4), Key(2, 3), Key(3, 2)
	local times = { [Key(1, 2)] = 88, [Key(3, 4)] = 102, [reverse] = 211 }
	flight.db.enabled, flight.db.routePopup, flight.db.times = true, true, times
	local function CheckMap(tooltip, popupTime)
		addTimeLine(4)
		showRoutes(4)
		assert(lastLine == tooltip, "flight tooltip: " .. tostring(lastLine))
		assert(panel.rows[1].time.text == popupTime, "flight overview: " .. tostring(panel.rows[1].time.text))
	end
	CheckMap(ns.L.FLIGHT_TIME_ESTIMATED:format("6:41"), "~6:41")
	times[middle] = 214
	CheckMap(ns.L.FLIGHT_TIME_ESTIMATED:format("6:44"), "~6:44")
	times[wholeRoute] = 392
	CheckMap(ns.L.FLIGHT_TIME:format("6:32"), "6:32")
	times[wholeRoute], times[middle], times[reverse] = nil, nil, nil
	CheckMap(ns.L.FLIGHT_UNKNOWN, "–")
	times[reverse], legs[3][1] = 211, 2
	CheckMap(ns.L.FLIGHT_UNKNOWN, "–")
	legs[3][1] = 3

	local bar = { Time = Text(), Text = Text(), StatusBar = NewFrame("StatusBar"), Show = function() end, Hide = function() end }
	setuv(flight.OnBarClick, "bar", bar)
	ns.After = function(_, _, fn) fn() end
	local onTaxi, now = true, 100.5
	UnitOnTaxi = function() return onTaxi end
	GetTime = function() return now end
	onTakeTaxi(4)
	GetNumRoutes = function() return 0 end -- the route data belongs to the open map
	flight:PLAYER_CONTROL_LOST()
	assert(bar.Time.text == "~6:41" and times[wholeRoute] == nil, "count down from the estimate without saving it")
	onTaxi, now = false, 503
	flight:PLAYER_CONTROL_GAINED()
	assert(times[wholeRoute] == 403, "landing saves the measured duration")
	CheckMap(ns.L.FLIGHT_TIME:format("6:43"), "6:43")

	for _, name in ipairs(globals) do _G[name] = saved[name] end
	flight.db.times, flight.db.lastFlight, flight.db.enabled, flight.db.routePopup = savedTimes, savedLast, savedEnabled, savedPopupOption
	ns.CreatePanel, ns.After, ns.FlightTurnIns = savedPanel, savedAfter, savedTurnIns
	setuv(showRoutes, "popup", savedPopup)
	setuv(flight.OnBarClick, "bar", savedBar)
	setuv(flight.Finish, "current", savedCurrent)
	setuv(onTakeTaxi, "pending", savedPending)
	print("flight route times OK")
end)()
