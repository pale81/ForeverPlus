-- Waypoint: Blizzard quest objectives (questPOI): clicking a quest objective sets a
local _, ns = ...
local L = ns.L
local Waypoint = ns:GetModule("Waypoint")
local P = ns.WaypointPrivate
local CHAT_EVENTS, ChatFilter, ColorValues, LINK_PREFIX = P.CHAT_EVENTS, P.ChatFilter, P.ColorValues, P.LINK_PREFIX
local SetPoint, StyleValues = P.SetPoint, P.StyleValues

---------------------------------------------------------------------------
-- Blizzard quest objectives (questPOI): clicking a quest objective sets a
-- waypoint and shows the arrow without replacing Blizzard's quest tracking.
---------------------------------------------------------------------------
local function ValidCoord(x, y)
	x, y = ns.Number(x), ns.Number(y)
	if x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
		return x, y
	end
end

local function FindQuestOnMap(mapID, questID, refX, refY)
	local quests = C_QuestLog and C_QuestLog.GetQuestsOnMap and C_QuestLog.GetQuestsOnMap(mapID)
	if type(quests) == "table" and not ns.Secret(quests) then
		local bestX, bestY, bestDist
		for _, info in ipairs(quests) do
			if type(info) == "table" and not ns.Secret(info) and ns.Number(info.questID) == questID then
				local x, y = ValidCoord(info.x, info.y)
				if x then
					if not refX then
						return x, y
					end
					local dx, dy = x - refX, y - refY
					local dist = dx * dx + dy * dy
					if not bestDist or dist < bestDist then
						bestX, bestY, bestDist = x, y, dist
					end
				end
			end
		end
		if bestX then
			return bestX, bestY
		end
	end
	if C_QuestLog and C_QuestLog.GetNextWaypointForMap then
		local wx, wy = C_QuestLog.GetNextWaypointForMap(questID, mapID)
		wx, wy = ValidCoord(wx, wy)
		if wx then
			return wx, wy
		end
	end
end

local function NextWaypointForQuest(questID)
	if not (C_QuestLog and C_QuestLog.GetNextWaypoint) then
		return nil
	end
	local mapID, x, y = C_QuestLog.GetNextWaypoint(questID)
	mapID = ns.Number(mapID)
	x, y = ValidCoord(x, y)
	if mapID and mapID > 0 and x then
		return mapID, x, y
	end
end

function Waypoint.QuestPoint(questID, pin)
	questID = ns.Number(questID)
	if not questID or questID <= 0 then
		return nil
	end
	local title = C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID)
	if type(title) ~= "string" or ns.Secret(title) or title == "" then
		title = nil
	end
	if type(pin) == "table" then
		local map = type(pin.GetMap) == "function" and pin:GetMap()
		local pinMapID = map and type(map.GetMapID) == "function" and ns.Number(map:GetMapID())
		local px, py
		if type(pin.GetPosition) == "function" then
			px, py = pin:GetPosition()
		else
			px, py = pin.normalizedX, pin.normalizedY
		end
		px, py = ValidCoord(px, py)
		if pinMapID and pinMapID > 0 then
			local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(pinMapID)
			local continentType = Enum and Enum.UIMapType and Enum.UIMapType.Continent
			if info and continentType and info.mapType == continentType then
				local wMap, wx, wy = NextWaypointForQuest(questID)
				if wMap then
					return wMap, wx, wy, title
				end
			end
			local fx, fy = FindQuestOnMap(pinMapID, questID, px, py)
			if fx then
				return pinMapID, fx, fy, title
			end
			if px then
				return pinMapID, px, py, title
			end
		end
	end
	local wMap, wx, wy = NextWaypointForQuest(questID)
	if wMap then
		return wMap, wx, wy, title
	end
	local playerMap = C_Map and C_Map.GetBestMapForUnit and ns.Number(C_Map.GetBestMapForUnit("player"))
	if playerMap and playerMap > 0 then
		local fx, fy = FindQuestOnMap(playerMap, questID)
		if fx then
			return playerMap, fx, fy, title
		end
	end
	local openMap = WorldMapFrame and WorldMapFrame:IsShown() and type(WorldMapFrame.GetMapID) == "function"
		and ns.Number(WorldMapFrame:GetMapID())
	if openMap and openMap > 0 and openMap ~= playerMap then
		local fx, fy = FindQuestOnMap(openMap, questID)
		if fx then
			return openMap, fx, fy, title
		end
	end
end

local function OnQuestPOIClick(pin, button)
	if button ~= "LeftButton" or not (Waypoint.db.enabled and Waypoint.db.questWaypoint and GetCVarBool("questPOI")) then
		return
	end
	if IsShiftKeyDown and IsShiftKeyDown() then
		return
	end
	local questID = pin and type(pin.GetQuestID) == "function" and ns.Number(pin:GetQuestID())
	if not questID or questID <= 0 then
		return
	end
	local superTracked = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and ns.Number(C_SuperTrack.GetSuperTrackedQuestID())
	if superTracked == questID then
		local mapID, x, y, title = Waypoint.QuestPoint(questID, pin)
		if mapID and x and y then
			SetPoint(mapID, x * 100, y * 100, title, true, true, questID)
		end
	elseif not superTracked or superTracked == 0 then
		if P.target and P.target.questID == questID then
			Waypoint.Clear()
		end
	end
end

local function OnQuestPinEnter(_, pin, questID)
	if not (Waypoint.db.enabled and Waypoint.db.questWaypoint and GetCVarBool("questPOI")) then
		return
	end
	if not (GameTooltip and GameTooltip:IsShown() and ns.Number(questID)) then
		return
	end
	if pin and type(GameTooltip.GetOwner) == "function" and GameTooltip:GetOwner() ~= pin then
		return
	end
	GameTooltip_AddInstructionLine(GameTooltip, L.WAYPOINT_QUEST_CLICK)
	GameTooltip:Show()
end

function Waypoint.IsQuestClickEnabled()
	return Waypoint.db and Waypoint.db.enabled and Waypoint.db.questWaypoint and true or false
end

-- Toggles a quest waypoint (used by ForeverPlus's own turn-in question marks):
-- sets a waypoint (driving arrow or Guiding Wind) on first click and clears it on a second click.
function Waypoint.ToggleQuestPoint(mapID, x, y, name, questIDs)
	if not Waypoint.IsQuestClickEnabled() then
		return false
	end
	mapID, x, y = ns.Number(mapID), ns.Number(x), ns.Number(y)
	if not (mapID and mapID > 0 and x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100) then
		return false
	end
	local nx, ny = x / 100, y / 100
	local current = Waypoint.Target()
	if current and current.mapID == mapID
		and math.abs(current.x - nx) < 0.0005 and math.abs(current.y - ny) < 0.0005 then
		Waypoint.Clear()
		return false
	end
	local questID, questSet
	if type(questIDs) == "table" then
		for _, id in ipairs(questIDs) do
			id = ns.Number(id)
			if id and id > 0 then
				questID = questID or id
				questSet = questSet or {}
				questSet[id] = true
			end
		end
		if questSet and not next(questSet, next(questSet)) then
			questSet = nil
		end
	else
		local id = ns.Number(questIDs)
		if id and id > 0 then
			questID = id
		end
	end
	return SetPoint(mapID, x, y, name, true, false, questID, questSet)
end

local function OnQuestEnded(_, _, questID)
	local id = ns.Number(questID)
	if not (P.target and id) then
		return
	end
	if P.target.questIDs then
		if P.target.questIDs[id] then
			P.target.questIDs[id] = nil
			local remaining = next(P.target.questIDs)
			if not remaining then
				Waypoint.Clear()
			elseif P.target.questID == id then
				P.target.questID = remaining
			end
		end
	elseif P.target.questID and P.target.questID == id then
		Waypoint.Clear()
	end
end

local poiHooked = false
local function HookQuestPOI()
	if poiHooked then
		return
	end
	local mixin = rawget(_G, "POIButtonMixin")
	if type(mixin) == "table" and type(mixin.OnClick) == "function" then
		poiHooked = true
		hooksecurefunc(mixin, "OnClick", ns.Measured("Waypoint: quest POI click", OnQuestPOIClick))
	end
end
Waypoint.HookQuestPOI = HookQuestPOI
Waypoint.OnQuestPOIClick = OnQuestPOIClick
Waypoint.OnQuestPinEnter = OnQuestPinEnter

local filtering = false

function Waypoint:Apply()
	local on = self.db.enabled and self.db.chatLinks
	if on ~= filtering then
		filtering = on
		for _, event in ipairs(CHAT_EVENTS) do
			(on and ns.AddChatFilter or ns.RemoveChatFilter)(event, ChatFilter)
		end
	end
end

function Waypoint:OnInitialize()
	Waypoint.MigrateArrowColor(self.db)
	ns.OnAddOnLoaded("Blizzard_POIButton", HookQuestPOI)
end

function Waypoint:OnLogin()
	EventRegistry:RegisterCallback("SetItemRef", ns.Measured("Waypoint: chat link", function(_, link)
		if type(link) ~= "string" or link:sub(1, #LINK_PREFIX) ~= LINK_PREFIX then
			return
		end
		local x, y = link:sub(#LINK_PREFIX + 1):match("^([%d%.]+):([%d%.]+)$")
		x, y = tonumber(x), tonumber(y)
		if x and y and Waypoint.db.enabled then
			Waypoint.Set(x, y)
		end
	end), self)
	EventRegistry:RegisterCallback("MapCanvas.QuestPin.OnEnter", ns.Measured("Waypoint: quest pin tooltip", OnQuestPinEnter), self)
	ns.OnAddOnLoaded("Blizzard_POIButton", HookQuestPOI)
	-- "/way 23 34" as web pages give it, unless another addon owns that command.
	if not SlashCmdList.TOMTOM_WAY and not _G.SLASH_FOREVERPLUSWAY1 then
		_G.SLASH_FOREVERPLUSWAY1 = "/way"
		SlashCmdList.FOREVERPLUSWAY = function(text)
			if Waypoint.db.enabled then
				Waypoint.Command("way " .. (text or ""))
			end
		end
	end
	self:RegisterEvent("USER_WAYPOINT_UPDATED", P.Refresh)
	self:RegisterEvent("PLAYER_ENTERING_WORLD", P.Refresh)
	self:RegisterEvent("PLAYER_ALIVE", P.Refresh)
	self:RegisterEvent("PLAYER_UNGHOST", P.Refresh)
	self:RegisterEvent("QUEST_TURNED_IN", OnQuestEnded)
	self:RegisterEvent("QUEST_REMOVED", OnQuestEnded)
	self:Apply()
end

function Waypoint:OnOptionChanged(key)
	if P.syncingColor then
		return
	end
	self:Apply()
	if (key == "enabled" or key == "questWaypoint") and ns.MapSymbols and ns.MapSymbols.Refresh then
		ns.MapSymbols.Refresh()
	end
	if not (self.db.enabled and self.db.arrow) then
		P.EndPreview(true)
		P.Refresh()
		return
	end
	if key == "arrowStyle" or key == "arrowColor" then
		Waypoint.Preview(false)
		return
	end
	P.Refresh()
end

Waypoint.options = {
	{ key = "enabled", type = "toggle", name = L.WAYPOINT_ENABLE, desc = L.WAYPOINT_ENABLE_DESC, new = true },
	{ key = "chatLinks", type = "toggle", name = L.WAYPOINT_CHAT, desc = L.WAYPOINT_CHAT_DESC, parent = "enabled", new = true },
	{ key = "questWaypoint", type = "toggle", name = L.WAYPOINT_QUEST, desc = L.WAYPOINT_QUEST_DESC, parent = "enabled", new = true },
	{ key = "message", type = "toggle", name = L.WAYPOINT_MESSAGE, desc = L.MESSAGE_DESC, parent = "enabled" },
	{ key = "arrow", type = "toggle", name = L.WAYPOINT_ARROW, desc = L.WAYPOINT_ARROW_DESC, parent = "enabled", new = true },
	{ key = "arrowStyle", type = "dropdown", name = L.WAYPOINT_STYLE, desc = L.WAYPOINT_STYLE_DESC, parent = "arrow", values = StyleValues, new = true },
	{ key = "clickArrowStyle", type = "toggle", name = L.WAYPOINT_STYLE_CLICK, desc = L.WAYPOINT_STYLE_CLICK_HINT, parent = "arrow" },
	{ key = "arrowColor", type = "dropdown", name = L.WAYPOINT_COLOR, desc = L.WAYPOINT_COLOR_DESC, parent = "arrow", values = ColorValues, new = true },
	{ type = "button", name = L.WAYPOINT_CUSTOM_COLOR, text = L.WAYPOINT_CUSTOM_COLOR_BTN, desc = L.WAYPOINT_CUSTOM_COLOR_DESC, func = Waypoint.ChooseColor },
	{ key = "corpseArrow", type = "toggle", name = L.WAYPOINT_CORPSE, desc = L.WAYPOINT_CORPSE_DESC, parent = "enabled" },
	{ key = "clearOnArrival", type = "toggle", name = L.WAYPOINT_ARRIVAL, desc = L.WAYPOINT_ARRIVAL_DESC, parent = "enabled", new = true },
}
