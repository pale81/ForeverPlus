-- Flight times: every flight is timed and remembered per route. The taxi map
-- shows the known time, during the flight a bar counts down (or up while the
-- route is still unknown).
local _, ns = ...
local L = ns.L

local Flight = ns:NewModule("Flight", {
	title = L.FLIGHT_TITLE,
	order = 5.3,
	defaults = {
		enabled = true,
		routePopup = true,
		questTurnIns = true,
		times = {}, -- "From -> To" -> seconds
	},
})

local MIN_FLIGHT = 5
local current -- { route =, start =, duration =, estimated =, destination = }
local bar

local function CurrentNode()
	for index = 1, NumTaxiNodes() do
		if TaxiNodeGetType(index) == "CURRENT" then
			return TaxiNodeName(index), index
		end
	end
	-- The flight map of newer clients: the node marked as the current one.
	local mapID = GetTaxiMapID and GetTaxiMapID()
	for _, node in ipairs(mapID and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and C_TaxiMap.GetAllTaxiNodes(mapID) or {}) do
		if node.state == Enum.FlightPathState.Current then
			return node.name, node.slotIndex
		end
	end
end

local function RouteKey(from, to)
	if type(from) == "string" and type(to) == "string" and not ns.Secret(from) and not ns.Secret(to)
		and from ~= "" and to ~= "" then
		return from .. " -> " .. to
	end
end

local function RecordedTime(from, to)
	local key = RouteKey(from, to)
	local seconds = key and ns.Number(Flight.db.times[key])
	return seconds and seconds > 0 and seconds or nil
end

local function KnownTime(index, from, to, sourceSlot)
	local measured = RecordedTime(from, to)
	if measured then return measured end
	if not (GetNumRoutes and TaxiGetNodeSlot) then return end
	local previousSlot = ns.Number(sourceSlot, 0)
	local legs = ns.Number(GetNumRoutes(index), 0)
	if previousSlot < 1 or legs < 1 then return end

	-- Use the itinerary drawn by the client. Timings in the opposite direction are estimates.
	local total, previousName = 0, from
	for leg = 1, legs do
		local source = ns.Number(TaxiGetNodeSlot(index, leg, true))
		local destination = ns.Number(TaxiGetNodeSlot(index, leg, false), 0)
		if source ~= previousSlot or destination < 1 then return end
		local name = TaxiNodeName(destination)
		local seconds = RecordedTime(previousName, name) or RecordedTime(name, previousName)
		if not seconds then return end
		total, previousName, previousSlot = total + seconds, name, destination
	end
	if previousSlot == index then return total, true end
end

local function FormatTime(seconds, estimated)
	seconds = max(0, floor(seconds + 0.5))
	local time = ("%d:%02d"):format(floor(seconds / 60), seconds % 60)
	return estimated and "~" .. time or time
end

---------------------------------------------------------------------------
-- Tooltips on the taxi map
---------------------------------------------------------------------------
local function AddTimeLine(index)
	if not Flight.db.enabled or not index or TaxiNodeGetType(index) ~= "REACHABLE" then
		return
	end
	local from, sourceSlot = CurrentNode()
	local known, estimated = KnownTime(index, from, TaxiNodeName(index), sourceSlot)
	if known then
		local label = estimated and L.FLIGHT_TIME_ESTIMATED or L.FLIGHT_TIME
		GameTooltip:AddLine(label:format(FormatTime(known)), 0.4, 0.8, 1)
	else
		GameTooltip:AddLine(L.FLIGHT_UNKNOWN, 0.6, 0.6, 0.6)
	end
	GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Popup next to the taxi map: every destination from here with price and
-- time, in the look of the quest preview. The hovered one is highlighted.
---------------------------------------------------------------------------
local POPUP_ROWS = 20
local COLUMN_NAME, COLUMN_COST, COLUMN_TIME, COLUMN_TURNIN = 170, 90, 44, 34
local ROW_HEIGHT = 14
local popup

-- Reachable destinations from the current node.
-- sorted by price, then name; at most `limit` entries (hovered one always in).
local function Destinations(hoveredIndex, limit)
	local turnIns = ns.FlightTurnIns
	local list = {}
	local from, sourceSlot = CurrentNode()
	for index = 1, NumTaxiNodes() do
		if TaxiNodeGetType(index) == "REACHABLE" then
			local name = TaxiNodeName(index)
			local time, estimated = KnownTime(index, from, name, sourceSlot)
			list[#list + 1] = {
				name = name, cost = ns.Number(TaxiNodeCost(index), 0),
				time = time, estimated = estimated, hovered = index == hoveredIndex,
				turnIns = turnIns and turnIns.Count(index) or 0,
			}
		end
	end
	table.sort(list, function(a, b)
		if a.cost ~= b.cost then
			return a.cost < b.cost
		end
		return a.name < b.name
	end)
	local hidden = 0
	if #list > limit then
		hidden = #list - limit
		for i = #list, limit + 1, -1 do
			if list[i].hovered and limit > 0 then
				list[limit], list[i] = list[i], list[limit]
			end
			list[i] = nil
		end
	end
	return list, hidden
end

local function PopupRow(index)
	local row = popup.rows[index]
	if not row then
		row = {}
		local pad = ns.PANEL_PADDING
		row.name = popup:CreateFontString(nil, "OVERLAY", "GameTooltipText")
		row.cost = popup:CreateFontString(nil, "OVERLAY", "GameTooltipText")
		row.time = popup:CreateFontString(nil, "OVERLAY", "GameTooltipText")
		row.turnIns = popup:CreateFontString(nil, "OVERLAY", "GameTooltipText")
		local y = -(pad + 24 + (index - 1) * ROW_HEIGHT)
		row.name:SetPoint("TOPLEFT", pad, y)
		row.name:SetSize(COLUMN_NAME, ROW_HEIGHT)
		row.name:SetJustifyH("LEFT")
		if row.name.SetWordWrap then
			row.name:SetWordWrap(false)
		end
		row.cost:SetPoint("TOPLEFT", pad + COLUMN_NAME, y)
		row.cost:SetSize(COLUMN_COST, ROW_HEIGHT)
		row.cost:SetJustifyH("RIGHT")
		row.time:SetPoint("TOPLEFT", pad + COLUMN_NAME + COLUMN_COST, y)
		row.time:SetSize(COLUMN_TIME, ROW_HEIGHT)
		row.time:SetJustifyH("RIGHT")
		row.turnIns:SetPoint("TOPLEFT", pad + COLUMN_NAME + COLUMN_COST + COLUMN_TIME, y)
		row.turnIns:SetSize(COLUMN_TURNIN, ROW_HEIGHT)
		row.turnIns:SetJustifyH("RIGHT")
		popup.rows[index] = row
	end
	return row
end

local function ShowRoutes(hoveredIndex)
	if not Flight.db.routePopup then
		return
	end
	local anchor = (FlightMapFrame and FlightMapFrame:IsShown() and FlightMapFrame)
		or (TaxiFrame and TaxiFrame:IsShown() and TaxiFrame)
	if not anchor then
		return
	end
	if not popup then
		popup = ns.CreatePanel("ForeverPlusFlightPopup", { strata = "TOOLTIP", escape = false })
		popup:EnableMouse(false)
		popup.rows = {}
	end
	local list, hidden = Destinations(hoveredIndex, POPUP_ROWS)
	if #list == 0 then
		popup:Hide()
		return
	end
	local pad = ns.PANEL_PADDING
	local turnIns = ns.FlightTurnIns
	local hasTurnIns = false
	for _, entry in ipairs(list) do
		if entry.turnIns and entry.turnIns > 0 then
			hasTurnIns = true
			break
		end
	end
	popup.Title:SetText(L.FLIGHT_POPUP_TITLE:format(CurrentNode() or "?"))
	for index, entry in ipairs(list) do
		local row = PopupRow(index)
		local color = entry.hovered and HIGHLIGHT_FONT_COLOR or NORMAL_FONT_COLOR
		row.name:SetText(entry.name)
		row.name:SetTextColor(color:GetRGB())
		row.cost:SetText(entry.cost > 0 and GetMoneyString(entry.cost, true) or "")
		row.time:SetText(entry.time and FormatTime(entry.time, entry.estimated) or "–")
		row.time:SetTextColor((entry.time and HIGHLIGHT_FONT_COLOR or GRAY_FONT_COLOR):GetRGB())
		row.name:Show(); row.cost:Show(); row.time:Show()
		if entry.turnIns and entry.turnIns > 0 and turnIns then
			row.turnIns:SetText(("%s %d"):format(turnIns.IconMarkup(12), entry.turnIns))
			row.turnIns:SetTextColor(NORMAL_FONT_COLOR:GetRGB())
			row.turnIns:Show()
		else
			row.turnIns:Hide()
		end
	end
	for index = #list + 1, #popup.rows do
		local row = popup.rows[index]
		row.name:Hide(); row.cost:Hide(); row.time:Hide(); row.turnIns:Hide()
	end
	local rows = #list
	if hidden > 0 then
		local row = PopupRow(rows + 1)
		row.name:SetText(L.FLIGHT_POPUP_MORE:format(hidden))
		row.name:SetTextColor(GRAY_FONT_COLOR:GetRGB())
		row.name:Show(); row.cost:Hide(); row.time:Hide(); row.turnIns:Hide()
		rows = rows + 1
	end
	local extraWidth = hasTurnIns and COLUMN_TURNIN or 0
	popup:SetSize(COLUMN_NAME + COLUMN_COST + COLUMN_TIME + extraWidth + 2 * pad, 24 + rows * ROW_HEIGHT + 2 * pad)
	popup:ClearAllPoints()
	popup:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 4, 0)
	popup:Show()
end

local function HideRoutes()
	if popup then
		popup:Hide()
	end
end

---------------------------------------------------------------------------
-- Flight bar
---------------------------------------------------------------------------
local function UpdateBar()
	if not current then
		return
	end
	local elapsed = GetTime() - current.start
	if current.duration then
		local left = current.duration - elapsed
		bar.StatusBar:SetMinMaxValues(0, current.duration)
		bar.StatusBar:SetValue(max(0, current.duration - elapsed))
		bar.Time:SetText(left >= 0 and FormatTime(left, current.estimated) or ("+" .. FormatTime(-left)))
	else
		bar.StatusBar:SetMinMaxValues(0, 1)
		bar.StatusBar:SetValue(1)
		bar.Time:SetText(FormatTime(elapsed))
	end
end

-- Middle-click: the bar is hidden for this flight, the flight is still timed. The next flight shows it again.
function Flight.OnBarClick(mouseButton)
	if mouseButton == "MiddleButton" and bar then
		bar:Hide()
	end
end

-- Built like Blizzard's timer bars (breath, fatigue): the casting bar art
-- with the name in the box below.
local function CreateBar()
	bar = CreateFrame("Frame", nil, UIParent)
	bar:SetSize(206, 32)
	bar.StatusBar = CreateFrame("StatusBar", nil, bar)
	bar.StatusBar:SetSize(195, 13)
	bar.StatusBar:SetPoint("TOP", 0, -2)
	bar.StatusBar:SetStatusBarTexture("ui-castingbar-filling-channel")
	bar.StatusBar:SetFrameLevel(bar:GetFrameLevel())
	bar.TextBorder = bar:CreateTexture(nil, "BACKGROUND", nil, 0)
	bar.TextBorder:SetAtlas("ui-castingbar-textbox")
	bar.TextBorder:SetPoint("TOPLEFT", bar.StatusBar, "TOPLEFT")
	bar.TextBorder:SetPoint("BOTTOMRIGHT", bar.StatusBar, "BOTTOMRIGHT", 0, -14)
	bar.Background = bar:CreateTexture(nil, "BACKGROUND", nil, 1)
	bar.Background:SetAtlas("ui-castingbar-background")
	bar.Background:SetPoint("TOPLEFT", bar.StatusBar, "TOPLEFT", -1, 1)
	bar.Background:SetPoint("BOTTOMRIGHT", bar.StatusBar, "BOTTOMRIGHT", 1, -1)
	bar.Border = bar:CreateTexture(nil, "OVERLAY")
	bar.Border:SetAtlas("ui-castingbar-frame")
	bar.Border:SetPoint("TOPLEFT", bar.StatusBar, "TOPLEFT", -2, 2)
	bar.Border:SetPoint("BOTTOMRIGHT", bar.StatusBar, "BOTTOMRIGHT", 2, -2)
	bar.Text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.Text:SetPoint("TOPLEFT", bar.StatusBar, "BOTTOMLEFT", 6, 0)
	bar.Text:SetPoint("BOTTOMRIGHT", bar.TextBorder, "BOTTOMRIGHT", -40, 2)
	bar.Text:SetJustifyH("LEFT")
	bar.Text:SetWordWrap(false)
	bar.Time = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.Time:SetPoint("TOPRIGHT", bar.StatusBar, "BOTTOMRIGHT", -6, 0)
	bar.Time:SetPoint("BOTTOM", bar.TextBorder, "BOTTOM", 0, 2)
	bar.Time:SetJustifyH("RIGHT")
	bar:Hide()
	local elapsed = 0
	ns.SetUpdate(bar, "Flight: bar update", function(_, delta)
		elapsed = elapsed + delta
		if elapsed >= 0.2 then
			elapsed = 0
			UpdateBar()
		end
	end)
	bar:HookScript("OnMouseUp", ns.Measured("Flight: bar click", function(_, mouseButton)
		Flight.OnBarClick(mouseButton)
	end))
	ns:RegisterDisplay(bar, "FlightBar", function(frame)
		frame:SetPoint("TOP", UIParent, "TOP", 0, -120)
	end)
end

---------------------------------------------------------------------------
-- Timing
---------------------------------------------------------------------------
local pending -- route chosen on the taxi map, flight not started yet

local function OnTakeTaxi(index)
	if not Flight.db.enabled then
		return
	end
	local from, sourceSlot = CurrentNode()
	local to = TaxiNodeName(index)
	local duration, estimated = KnownTime(index, from, to, sourceSlot)
	pending = { route = RouteKey(from, to), destination = to, duration = duration, estimated = estimated }
end

function Flight:PLAYER_CONTROL_LOST()
	if not pending or not self.db.enabled then
		return
	end
	ns.After("Flight: PLAYER_CONTROL_LOST (timer)", 0.5, function()
		if not pending or not UnitOnTaxi("player") then
			return
		end
		current = pending
		pending = nil
		current.start = GetTime() - 0.5
		if self.db.enabled then
			if not bar then
				CreateBar()
			end
			bar.Text:SetText(current.destination or "")
			UpdateBar()
			bar:Show()
		end
	end)
end

-- Timed flights as text for the export (/fp export): { "From -> To", seconds }, the names of the client.
ns.AddDataSection(function()
	local routes = {}
	for route, seconds in pairs(Flight.db and Flight.db.times or {}) do
		if type(seconds) == "number" then
			routes[#routes + 1] = route
		end
	end
	if #routes == 0 then
		return nil
	end
	table.sort(routes)
	local lines = { ns.ExportTag("flights"), L.FLIGHT_EXPORT_HEADER }
	for _, route in ipairs(routes) do
		lines[#lines + 1] = ("{ \"%s\", %d },"):format(route:gsub("\\", "\\\\"):gsub('"', '\\"'), Flight.db.times[route])
	end
	return table.concat(lines, "\n")
end, function()
	Flight.db.times = {}
end)

-- A flown route is remembered with its time; the next flight on it counts down. Only whole flights count.
function Flight.Record(route, duration)
	-- The last flight as text (saved): why a time was or was not remembered.
	Flight.db.lastFlight = ("%s, %d s"):format(tostring(route), duration)
	if route and duration >= MIN_FLIGHT then
		Flight.db.times[route] = floor(duration + 0.5)
		return true
	end
	return false
end

-- The flight is over once the player is off the taxi. The game may still report "on taxi" when control comes
-- back: the time was then never remembered (every flight counted up instead of down), so it is asked again.
function Flight.Finish()
	if not current then
		return
	end
	if UnitOnTaxi("player") then
		ns.After("Flight: landing", 0.5, Flight.Finish)
		return
	end
	Flight.Record(current.route, GetTime() - current.start)
	current = nil
	if bar then
		bar:Hide()
	end
end

function Flight:PLAYER_CONTROL_GAINED()
	if current and not current.landing then
		current.landing = true
		Flight.Finish()
	end
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
local function OnTaxiClosed()
	if ns.FlightTurnIns then
		ns.FlightTurnIns.Invalidate()
		ns.FlightTurnIns.ClearFlightMapBadges()
	end
	HideRoutes()
end

local function OnQuestLogUpdate()
	if ns.FlightTurnIns and ns.FlightTurnIns.IsMapShown() then
		ns.FlightTurnIns.RefreshBadges()
	end
end

function Flight:OnLogin()
	hooksecurefunc("TakeTaxiNode", ns.Measured("Flight: take taxi", OnTakeTaxi))
	if TaxiFrame then
		TaxiFrame:HookScript("OnShow", ns.Measured("Flight: taxi show", function()
			if ns.FlightTurnIns then
				ns.FlightTurnIns.EnsureMenuButton(TaxiFrame, TaxiFrame.CloseButton)
				ns.FlightTurnIns.RefreshBadges()
			end
		end))
	end
	if TaxiNodeOnButtonEnter then
		hooksecurefunc("TaxiNodeOnButtonEnter", ns.Measured("Flight: taxi enter", function(button)
			local index = button and button:GetID()
			AddTimeLine(index)
			if ns.FlightTurnIns then
				ns.FlightTurnIns.AddTooltipLine(index)
			end
			ShowRoutes(index)
		end))
	end
	if TaxiNodeOnButtonLeave then
		hooksecurefunc("TaxiNodeOnButtonLeave", ns.Measured("Flight: taxi leave", HideRoutes))
	end
	ns.OnAddOnLoaded("Blizzard_FlightMap", function()
		if FlightMapFrame then
			FlightMapFrame:HookScript("OnShow", ns.Measured("Flight: map show", function()
				if ns.FlightTurnIns and FlightMapFrame.BorderFrame then
					ns.FlightTurnIns.EnsureMenuButton(FlightMapFrame.BorderFrame, FlightMapFrame.BorderFrame.CloseButton)
				end
			end))
		end
		if FlightMap_FlightPathDataProviderMixin then
			if FlightMap_FlightPathDataProviderMixin.RefreshAllData then
				hooksecurefunc(FlightMap_FlightPathDataProviderMixin, "RefreshAllData", ns.Measured("Flight: map refresh", function()
					if ns.FlightTurnIns then
						ns.FlightTurnIns.Invalidate()
					end
				end))
			end
			if FlightMap_FlightPathDataProviderMixin.RemoveAllData then
				hooksecurefunc(FlightMap_FlightPathDataProviderMixin, "RemoveAllData", ns.Measured("Flight: map clear", function()
					if ns.FlightTurnIns then
						ns.FlightTurnIns.ClearFlightMapBadges()
					end
				end))
			end
			if FlightMap_FlightPathDataProviderMixin.AddFlightNode then
				hooksecurefunc(FlightMap_FlightPathDataProviderMixin, "AddFlightNode", ns.Measured("Flight: map node", function(provider, taxiNodeData)
					local slotIndex = taxiNodeData and ns.Number(taxiNodeData.slotIndex)
					local pin = slotIndex and provider.slotIndexToPin and provider.slotIndexToPin[slotIndex]
					if pin and ns.FlightTurnIns then
						ns.FlightTurnIns.TrackFlightMapPin(pin, slotIndex)
					end
				end))
			end
		end
		if FlightMap_FlightPointPinMixin and FlightMap_FlightPointPinMixin.OnMouseEnter then
			hooksecurefunc(FlightMap_FlightPointPinMixin, "OnMouseEnter", ns.Measured("Flight: pin enter", function(pin)
				local index = pin.taxiNodeData and pin.taxiNodeData.slotIndex
				AddTimeLine(index)
				if ns.FlightTurnIns then
					ns.FlightTurnIns.AddTooltipLine(index)
				end
				ShowRoutes(index)
			end))
			if FlightMap_FlightPointPinMixin.OnMouseLeave then
				hooksecurefunc(FlightMap_FlightPointPinMixin, "OnMouseLeave", ns.Measured("Flight: pin leave", HideRoutes))
			end
		end
	end)
	self:RegisterEvent("PLAYER_CONTROL_LOST")
	self:RegisterEvent("PLAYER_CONTROL_GAINED")
	self:RegisterEvent("TAXIMAP_CLOSED", OnTaxiClosed)
	self:RegisterEvent("QUEST_LOG_UPDATE", OnQuestLogUpdate)
end

function Flight:OnOptionChanged()
	if bar and not self.db.enabled then
		bar:Hide()
	end
	if not self.db.routePopup then
		HideRoutes()
	end
	if ns.FlightTurnIns then
		ns.FlightTurnIns.RefreshBadges()
	end
end

Flight.options = {
	{ key = "enabled", type = "toggle", name = L.FLIGHT_ENABLE, desc = L.FLIGHT_ENABLE_DESC },
	{ key = "routePopup", type = "toggle", name = L.FLIGHT_POPUP, desc = L.FLIGHT_POPUP_DESC },
	{ key = "questTurnIns", type = "toggle", name = L.FLIGHT_QUEST_TURNINS, desc = L.FLIGHT_QUEST_TURNINS_DESC, new = true },
	{ type = "button", name = L.FLIGHT_RESET, text = L.RESET, desc = L.FLIGHT_RESET_DESC, func = function()
		wipe(Flight.db.times)
	end },
}
