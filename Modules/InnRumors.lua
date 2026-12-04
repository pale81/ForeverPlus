-- A local parchment beside an innkeeper conversation.
local _, ns = ...
local L = ns.L
local Innkeepers = ns:GetModule("Innkeepers")
local page, conversation
local WIDTH, GAP = 248, 12

local function Close()
	conversation = nil
	if page then page:Hide() end
end

local function NpcGUID()
	local guid = UnitGUID("npc")
	return type(guid) == "string" and not ns.Secret(guid) and guid or nil
end

local function KnownInnkeeper(guid)
	local id = Innkeepers.NpcID(guid)
	if not id then return false end
	if ns.db.innkeepers[id] then return true end
	for _, inn in ipairs(ns.InnData) do
		if inn[1] == id then return true end
	end
	return false
end

local function FindRumor()
	local mapID = ns.Number(C_Map.GetBestMapForUnit("player"))
	local faction = UnitFactionGroup("player")
	if ns.Secret(faction) then faction = nil end
	for _, discovery in ipairs(ns.MapDiscoveries[mapID] or {}) do
		if discovery.rumor and L.INNS_RUMOR_TEXT[discovery.rumor] and ns.MapSymbols.IsUnfoundDiscovery(discovery, faction) then
			return mapID, discovery
		end
	end
end

local function NearestPoint(mapID, points)
	if #points == 1 then return points[1] end
	local position = C_Map.GetPlayerMapPosition(mapID, "player")
	if ns.Secret(position) or not position then return points[1] end
	local x, y = position:GetXY()
	x, y = ns.Number(x), ns.Number(y)
	if not (x and y) or (x == 0 and y == 0) then return points[1] end
	local width, height = C_Map.GetMapWorldSize(mapID)
	width, height = ns.Number(width, 0), ns.Number(height, 0)
	if width <= 0 or height <= 0 then width, height = 1, 1 end
	local nearest, distance
	for _, point in ipairs(points) do
		local d = ((point[1] / 100 - x) * width) ^ 2 + ((point[2] / 100 - y) * height) ^ 2
		if not distance or d < distance then
			nearest, distance = point, d
		end
	end
	return nearest
end

local function ValidVisit(visit)
	return visit and conversation == visit and Innkeepers.db.rumors and not InCombatLockdown()
		and NpcGUID() == visit.guid
end

local function SetWaypoint()
	local visit = conversation
	if not ValidVisit(visit) then
		Close()
		return
	end
	local mapID, discovery = FindRumor()
	if mapID ~= visit.mapID or discovery ~= visit.discovery then
		Close()
		return
	end
	local point = NearestPoint(mapID, discovery.points)
	local name = L.WORLDMAP_DISCOVERY_TEXT[discovery.name]
	if not ns:GetModule("Waypoint").SetOnMap(mapID, point[1], point[2], name) then
		ns.PrintAlways(L.WAYPOINT_NOT_HERE)
	end
end

local function CreatePage()
	local frame = CreateFrame("Frame", nil, UIParent)
	frame:SetFrameStrata("DIALOG")
	frame:SetWidth(WIDTH)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:Hide()
	local parchment = frame:CreateTexture(nil, "BACKGROUND")
	parchment:SetAllPoints()
	parchment:SetAtlas("QuestBG-Parchment")
	local title = frame:CreateFontString(nil, "ARTWORK", "QuestTitleFont")
	title:SetPoint("TOPLEFT", 14, -12)
	title:SetWidth(WIDTH - 44)
	title:SetJustifyH("LEFT")
	title:SetText(L.INNS_RUMORS)
	local body = frame:CreateFontString(nil, "ARTWORK", "QuestFont")
	body:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
	body:SetWidth(WIDTH - 28)
	body:SetJustifyH("LEFT")
	body:SetWordWrap(true)
	frame.Title, frame.Body = title, body
	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -1, -1)
	close:SetScript("OnClick", ns.Measured("Inn rumors: close page", Close))
	local waypoint = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	waypoint:SetPoint("BOTTOM", 0, 10)
	waypoint:SetSize(146, 23)
	waypoint:SetText(L.INNS_RUMOR_WAYPOINT)
	waypoint:SetScript("OnClick", ns.Measured("Inn rumors: set waypoint", SetWaypoint))
	frame:SetScript("OnMouseUp", ns.Measured("Inn rumors: options", function(self, button)
		if button == "RightButton" then
			MenuUtil.CreateContextMenu(self, function(_, root)
				ns.CreateOptionCheckbox(root, L.INNS_RUMORS, "Innkeepers", "rumors", L.INNS_RUMORS_DESC)
			end)
		end
	end))
	return frame
end

local function PlacePage(frame)
	frame:ClearAllPoints()
	-- Copy the visible native window's position. The page only anchors to UIParent.
	if GossipFrame and GossipFrame:IsVisible() and not ns:GetModule("Dialog").OwnsWindow(GossipFrame) then
		local left, right, top = ns.Number(GossipFrame:GetLeft()), ns.Number(GossipFrame:GetRight()), ns.Number(GossipFrame:GetTop())
		if left and right and top then
			local scale = GossipFrame:GetEffectiveScale() / UIParent:GetEffectiveScale()
			local x = right * scale + GAP
			if x + WIDTH > UIParent:GetWidth() and left * scale >= WIDTH + GAP then
				x = left * scale - WIDTH - GAP
			end
			frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, top * scale)
			return
		end
	end
	frame:SetPoint("LEFT", UIParent, "LEFT", 28, 94)
end

function Innkeepers.OnRumorGossip(binder)
	Close()
	local guid = NpcGUID()
	if not guid or InCombatLockdown() or not (binder or KnownInnkeeper(guid)) then return end
	local mapID, discovery = FindRumor()
	if not discovery then return end
	local visit = { guid = guid, mapID = mapID, discovery = discovery }
	conversation = visit
	ns.NextFrame("Inn rumors: show page", function()
		if not ValidVisit(visit) then return end
		page = page or CreatePage()
		page.Body:SetText(L.INNS_RUMOR_TEXT[discovery.rumor])
		page:SetHeight(56 + page.Title:GetStringHeight() + page.Body:GetStringHeight())
		PlacePage(page)
		page:Show()
	end)
end

local END_EVENTS = {
	"GOSSIP_CLOSED", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE",
	"MERCHANT_SHOW", "TRAINER_SHOW", "PLAYER_REGEN_DISABLED", "PLAYER_ENTERING_WORLD",
}

function Innkeepers.ApplyRumors()
	local on = Innkeepers.db.rumors
	for _, event in ipairs(END_EVENTS) do
		Innkeepers:ToggleEvent(event, on, Close)
	end
	if not on then Close() end
end
