-- Minimap: player coordinates below the north marker. Updates only while the
-- player (or a taxi) is moving. World map: Blizzard's coordinates movable.
local _, ns = ...
local P = {} -- shared with the Minimap*.lua files after this one in ForeverPlus.toc
ns.MinimapPrivate = P
local L = ns.L

local MinimapCoords = ns:NewModule("Minimap", {
	title = L.MINIMAP_TITLE,
	order = 3,
	defaults = {
		worldMapCoords = true,
		wholeCoords = false, -- coordinates without the decimal place
		trackingIcons = true,
		trackingEntries = true,
		flightPointDiscoveryColors = true,
		emitterSoundMenu = true,
		nearbyEmitters = true,
		emitterSoundKind = "all",
		emitterSoundCategory = "all",
		emitterSoundRadius = 0,
		mutedEmitters = {},
		campfires = false,
		symbolScale = 100,
		zoomReset = true,
		zoomDelay = 10,
		restoreMailIcon = true,
		mailMoney = true, -- auction proceeds waiting in the mail, with coins in the tooltip of the minimap envelope
		mailExpiryWarning = true, -- warn on login when any character has mail expiring in less than 3 days
	},
	charDefaults = {
		-- MinimapMailMoney.lua: gold in auction sale mail at the last look into the mailbox, auctions and sales since
		mailMoney = { inbox = 0, partial = false, unknown = 0, auctions = {}, sold = {} },
	},
})

-- WoW Forever reports campfire placement through its item-effect spell casts,
-- but does not expose a list of nearby world objects to addons. Track exact
-- positions when the player or a group member places one.
local CAMPFIRE_SPELLS = {
	[1307227] = 15 * 60, -- Basic Campfire
	[1307252] = 15 * 60, -- Journeyman Campfire
	[1307237] = 15 * 60, -- Expert Campfire
}
ns.CAMPFIRE_SPELLS = CAMPFIRE_SPELLS
local campfires = {}; P.campfireHolder = nil
local campfireTicker, campfireTickerInterval, campfireMoving = nil, nil, false
local mapWorldSizeCache = {}
local CAMPFIRE_ICON = [[Interface\Icons\INV_Misc_BBQFire_01]]
local CAMPFIRE_MOVE_INTERVAL = 0.25
local CAMPFIRE_IDLE_INTERVAL = 1.0

local function MapWorldSize(mapID)
	if not (mapID and C_Map and C_Map.GetMapWorldSize) then
		return 0, 0
	end
	local cached = mapWorldSizeCache[mapID]
	if cached then
		return cached[1], cached[2]
	end
	local width, height = C_Map.GetMapWorldSize(mapID)
	width, height = ns.Number(width, 0), ns.Number(height, 0)
	if width > 0 and height > 0 then
		mapWorldSizeCache[mapID] = { width, height }
	end
	return width, height
end

function ns.HasTrackedCampfires()
	return #campfires > 0
end

-- Read-only distance check for modules such as WorldReactions: true when any tracked campfire
-- on the player's current map is within maxDistance yards.
function ns.HasCampfireNearPlayer(maxDistance)
	if #campfires == 0 then
		return false
	end
	local currentMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local position = currentMapID and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(currentMapID, "player")
	if not position then
		return false
	end
	local width, height = MapWorldSize(currentMapID)
	if width <= 0 or height <= 0 then
		return false
	end
	local px, py = position:GetXY()
	px, py = ns.Number(px), ns.Number(py)
	if not (px and py) then
		return false
	end
	local limitSq = (maxDistance or 14) * (maxDistance or 14)
	local now = ns.Number(GetTime(), 0)
	for _, fire in ipairs(campfires) do
		if fire.expires > now and fire.mapID == currentMapID then
			local dx = (fire.x - px) * width
			local dy = (py - fire.y) * height
			if dx * dx + dy * dy <= limitSq then
				return true
			end
		end
	end
	return false
end

-- Symbol size from the options (percent); 1 is the size the symbols were
-- designed at. RecipeRadar reads it the same way for its pins.
local function SymbolScale()
	return (MinimapCoords.db.symbolScale or 100) / 100
end


function ns.MinimapSymbolScale()
	return SymbolScale()
end

local function IsGroupUnit(unit)
	if type(unit) ~= "string" or ns.Secret(unit) then
		return false
	end
	return unit == "player" or unit:match("^party%d+$") ~= nil or unit:match("^raid%d+$") ~= nil
end

local function AddCampfire(unit, duration)
	local mapID = C_Map.GetBestMapForUnit(unit)
	local playerMapID = C_Map.GetBestMapForUnit("player")
	if not mapID or mapID ~= playerMapID then
		return
	end
	local position = C_Map.GetPlayerMapPosition(mapID, unit)
	if not position then
		return
	end
	local x, y = position:GetXY()
	local name, realm = UnitName(unit)
	local fire = {
		mapID = mapID,
		x = x,
		y = y,
		owner = realm and realm ~= "" and (name .. " - " .. realm) or name,
		expires = GetTime() + duration,
	}
	local pin = CreateFrame("Button", nil, P.campfireHolder)
	pin:SetSize(26, 28)
	pin:SetScale(SymbolScale())
	pin.Icon = pin:CreateTexture(nil, "ARTWORK")
	pin.Icon:SetSize(18, 18)
	pin.Icon:SetPoint("TOP", pin, "TOP")
	pin.Icon:SetTexture(CAMPFIRE_ICON)
	pin.Timer = pin:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	pin.Timer:SetPoint("TOP", pin.Icon, "BOTTOM", 0, 1)
	pin.Timer:SetJustifyH("CENTER")
	pin.Timer:SetTextColor(1, 0.85, 0.3)
	pin.Timer:SetShadowOffset(1, -1)
	pin:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip_SetTitle(GameTooltip, L.MINIMAP_CAMPFIRE)
		GameTooltip:AddLine(L.MINIMAP_CAMPFIRE_OWNER:format(fire.owner), 1, 1, 1)
		GameTooltip:AddLine(L.MINIMAP_CAMPFIRE_REMAINING:format(pin.Timer:GetText()), 1, 0.85, 0.3)
		GameTooltip:Show()
	end)
	pin:SetScript("OnLeave", GameTooltip_Hide)
	fire.pin = pin
	campfires[#campfires + 1] = fire
	return fire
end

local function FormatRemaining(seconds)
	return ("%d:%02d"):format(floor(seconds / 60), seconds % 60)
end


local function SyncCampfireTicker(rotateMinimap)
	if not P.campfireHolder or not MinimapCoords.db.campfires or #campfires == 0 then
		if campfireTicker then
			campfireTicker:Cancel()
			campfireTicker = nil
			campfireTickerInterval = nil
		end
		return
	end
	local interval = (campfireMoving or rotateMinimap) and CAMPFIRE_MOVE_INTERVAL or CAMPFIRE_IDLE_INTERVAL
	if campfireTicker and campfireTickerInterval == interval then
		return
	end
	if campfireTicker then
		campfireTicker:Cancel()
	end
	campfireTickerInterval = interval
	campfireTicker = ns.NewTicker("Minimap: campfire update", interval, P.PositionCampfires)
end

P.PositionCampfires = function()
	if not P.campfireHolder or not MinimapCoords.db.campfires then
		SyncCampfireTicker(false)
		for _, fire in ipairs(campfires) do
			if fire.shown ~= false then
				fire.shown = false
				fire.pin:Hide()
			end
		end
		return
	end
	if #campfires == 0 then
		SyncCampfireTicker(false)
		return
	end
	local currentMapID = C_Map.GetBestMapForUnit("player")
	local position = currentMapID and C_Map.GetPlayerMapPosition(currentMapID, "player")
	local width, height = MapWorldSize(currentMapID)
	local radius = C_Minimap.GetViewRadius()
	local rotateMinimap = GetCVarBool("rotateMinimap")
	if not position or width <= 0 or height <= 0 or not radius or radius == 0 then
		for _, fire in ipairs(campfires) do
			if fire.shown ~= false then
				fire.shown = false
				fire.pin:Hide()
			end
		end
		SyncCampfireTicker(rotateMinimap)
		return
	end
	local px, py = position:GetXY()
	local halfWidth, halfHeight = Minimap:GetWidth() / 2, Minimap:GetHeight() / 2
	local facing = rotateMinimap and (GetPlayerFacing() or 0) or 0
	local sin, cos = math.sin(facing), math.cos(facing)
	local now = GetTime()
	for index = #campfires, 1, -1 do
		local fire = campfires[index]
		if fire.expires <= now then
			fire.shown = false
			fire.pin:Hide()
			table.remove(campfires, index)
		elseif fire.mapID == currentMapID then
			local sx = (fire.x - px) * width
			local sy = (py - fire.y) * height
			if facing ~= 0 then
				sx, sy = sx * cos + sy * sin, -sx * sin + sy * cos
			end
			local distance = math.sqrt(sx * sx + sy * sy)
			local onEdge = distance > radius
			if onEdge then
				sx, sy = sx * radius / distance, sy * radius / distance
			end
			local pinX = sx / radius * halfWidth
			local pinY = sy / radius * halfHeight
			if not fire.lastX or math.abs(pinX - fire.lastX) >= 0.25 or math.abs(pinY - fire.lastY) >= 0.25 then
				fire.lastX, fire.lastY = pinX, pinY
				fire.pin:SetPoint("CENTER", Minimap, "CENTER", pinX, pinY)
			end
			local alpha = onEdge and 0.6 or 1
			if fire.lastAlpha ~= alpha then
				fire.lastAlpha = alpha
				fire.pin:SetAlpha(alpha)
			end
			local remaining = math.max(0, math.ceil(fire.expires - now))
			if fire.lastRemaining ~= remaining then
				fire.lastRemaining = remaining
				fire.pin.Timer:SetText(FormatRemaining(remaining))
			end
			if not fire.shown then
				fire.shown = true
				fire.pin:Show()
			end
		elseif fire.shown ~= false then
			fire.shown = false
			fire.pin:Hide()
		end
	end
	SyncCampfireTicker(rotateMinimap)
end

function MinimapCoords:UNIT_SPELLCAST_SUCCEEDED(_, unit, _, spellID)
	if type(spellID) ~= "number" or ns.Secret(spellID) then
		return
	end
	local duration = CAMPFIRE_SPELLS[spellID]
	if not self.db.campfires or not IsGroupUnit(unit) or not duration then
		return
	end
	AddCampfire(unit, duration)
	P.PositionCampfires()
end

-- Coordinates in percent of the map, with one decimal place or (option) whole numbers.
function MinimapCoords.Format(x, y)
	if MinimapCoords.db.wholeCoords then
		return ("%d, %d"):format(floor(x + 0.5), floor(y + 0.5))
	end
	return ("%.1f, %.1f"):format(x, y)
end

local UPDATE_INTERVAL = 0.2
local ticker

local function Update()
	local mapID = C_Map.GetBestMapForUnit("player")
	local position = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	if not position then
		if P.lastX then
			P.text:SetText("")
			P.lastX, P.lastY = nil, nil
		end
		return
	end
	local x, y = position:GetXY()
	x, y = floor(x * 1000 + 0.5), floor(y * 1000 + 0.5)
	if x ~= P.lastX or y ~= P.lastY then
		P.lastX, P.lastY = x, y
		P.text:SetText(MinimapCoords.Format(x / 10, y / 10))
	end
end

local function StartTicker()
	campfireMoving = true
	if #campfires > 0 then
		P.PositionCampfires()
	end
	if not ticker then
		ticker = ns.NewTicker("Minimap: Update", UPDATE_INTERVAL, Update)
	end
end

local function StopTicker()
	campfireMoving = UnitOnTaxi("player") and true or false
	if #campfires > 0 then
		P.PositionCampfires()
	end
	if ticker and not UnitOnTaxi("player") then
		ticker:Cancel()
		ticker = nil
	end
	Update()
end

---------------------------------------------------------------------------
-- World map: own coordinate display of fixed size (Blizzard's panel changes
-- size whenever the cursor leaves the map, so it cannot be grabbed). Blizzard's
-- panel is only made invisible.
---------------------------------------------------------------------------
local MAP_INTERVAL = 0.05
local mapCoords, blizzardPanel

local function FindCoordsPanel()
	for _, frame in ipairs(WorldMapFrame.overlayFrames or {}) do
		if frame.PlayerCoords and frame.CursorCoords then
			return frame
		end
	end
end

local function FormatCoords(x, y)
	if not x or not y then
		return "–"
	end
	return MinimapCoords.Format(x * 100, y * 100)
end


local function UpdateMapCoords()
	local map = WorldMapFrame
	local cursorX, cursorY
	if map:IsCanvasMouseFocusOrPinFocus() then
		cursorX, cursorY = map:GetNormalizedCursorPosition()
	end
	local mapID = map:GetMapID()
	local position = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	local playerX, playerY
	if position then
		playerX, playerY = position:GetXY()
	end
	local cursorText = FormatCoords(cursorX, cursorY)
	if cursorText ~= P.lastCursorText then
		P.lastCursorText = cursorText
		mapCoords.Cursor:SetText(L.MAP_CURSOR:format(cursorText))
	end
	local playerText = FormatCoords(playerX, playerY)
	if playerText ~= P.lastPlayerText then
		P.lastPlayerText = playerText
		mapCoords.Player:SetText(L.MAP_PLAYER:format(playerText))
	end
end

local function CreateMapCoords()
	local container = WorldMapFrame:GetCanvasContainer()
	local frame = CreateFrame("Frame", nil, WorldMapFrame)
	frame:SetSize(170, 32)
	frame:SetFrameStrata("HIGH")
	frame.Cursor = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	frame.Cursor:SetPoint("TOPLEFT", 4, -3)
	frame.Cursor:SetJustifyH("LEFT")
	frame.Player = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	frame.Player:SetPoint("TOPLEFT", frame.Cursor, "BOTTOMLEFT", 0, -2)
	frame.Player:SetJustifyH("LEFT")
	frame:SetScript("OnEnter", ns.Measured("Minimap: coords tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip_SetTitle(GameTooltip, L.MINIMAP_WORLDMAP_COORDS)
		GameTooltip_AddInstructionLine(GameTooltip, L.DISPLAY_HINT)
		GameTooltip:Show()
	end))
	frame:SetScript("OnLeave", GameTooltip_Hide)
	local elapsed = 0
	local updateMapCoords = ns.Measured("Minimap: coordinates update", UpdateMapCoords)
	frame:SetScript("OnUpdate", function(_, delta)
		elapsed = elapsed + delta
		if elapsed >= MAP_INTERVAL then
			elapsed = 0
			updateMapCoords()
		end
	end)
	ns:RegisterDisplay(frame, "MapCoords", function(self)
		self:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", 8, 6)
	end, container)
	mapCoords = frame
end

function MinimapCoords:UpdateWorldMapCoords()
	if not WorldMapFrame then
		return
	end
	blizzardPanel = blizzardPanel or FindCoordsPanel()
	local enabled = self.db.worldMapCoords
	if enabled and not mapCoords then
		CreateMapCoords()
	end
	if mapCoords then
		mapCoords:SetShown(enabled)
	end
	if blizzardPanel then
		blizzardPanel:SetAlpha(enabled and 0 or 1)
	end
end

function MinimapCoords:UpdateFont()
	if P.text then
		P.text:SetFont(ns.GetFontFace(), 14, "OUTLINE")
	end
end

---------------------------------------------------------------------------
-- Tracking menu: spell icons fill their whole square, the other symbols
-- have empty margins. Spell icons get the visible size of the others.
---------------------------------------------------------------------------
local MENU_ICON_SIZE = 20 -- Blizzard's size in the tracking menu
local SPELL_ICON_SIZE = 15

local function ShrinkTrackingIcon(button, description)
	local info = description:GetData()
	if not MinimapCoords.db.trackingIcons or type(info) ~= "table" or info.type ~= "spell" then
		return
	end
	for _, region in ipairs({ button:GetRegions() }) do
		if region:IsObjectType("Texture") and region:GetNumPoints() == 1 then
			local point, relativeTo = region:GetPoint(1)
			if point == "RIGHT" and relativeTo == button then
				region:SetSize(SPELL_ICON_SIZE, SPELL_ICON_SIZE)
				region:SetPoint("RIGHT", button, "RIGHT", -(MENU_ICON_SIZE - SPELL_ICON_SIZE) / 2, 0)
			end
		end
	end
end

local function AddIconInitializers(description)
	for _, element in description:EnumerateElementDescriptions() do
		element:AddInitializer(ShrinkTrackingIcon)
		AddIconInitializers(element)
	end
end

-- Hunter tracking (Find Beasts, Find Humanoids, …): the game keeps only one of them active. Blizzard's menu
-- remembers its own state and does not read the game again while it is open, so a second check mark stayed
-- and the next click switched the wrong way. These entries read the live state instead and remember what
-- was clicked until the menu is built again.
local forced = {} -- tracking index -> shown as checked (true) or unchecked (false)

local function IsHunterTracking(info)
	local _, class = UnitClass("player")
	return class == "HUNTER" and type(info) == "table" and info.subType == (HUNTER_TRACKING or 1)
end

local function HunterSelected(info)
	local value = forced[info.index]
	if value ~= nil then
		return value
	end
	local live = C_Minimap.GetTrackingInfo(info.index)
	return type(live) == "table" and live.active == true
end

local function HunterClicked(info)
	local selected = not HunterSelected(info)
	forced[info.index] = selected
	if selected then
		for index = 1, C_Minimap.GetNumTrackingTypes() do
			if index ~= info.index and IsHunterTracking(C_Minimap.GetTrackingInfo(index)) then
				forced[index] = false
			end
		end
	end
	MinimapUtil.SetTrackingFilterByFilterIndex(info.index, selected)
end

-- The check mark itself is drawn by Blizzard's own initializer from its remembered state; this one runs after
-- it (and again on every refresh) and draws the mark the way it should be.
local function DrawHunterCheck(button, description)
	local info = description:GetData()
	local base = button.leftTexture1
	if type(info) ~= "table" or not base then
		return
	end
	local mark = button.leftTexture2
	if HunterSelected(info) then
		if not mark then
			mark = button:AttachTexture()
			local layer, level = base:GetDrawLayer()
			mark:SetDrawLayer(layer, level + 1)
			mark:SetAtlas("common-dropdown-icon-checkmark-yellow", true)
			mark:SetPoint("CENTER", base, "CENTER", 2, 1)
			button.leftTexture2 = mark
		end
		mark:Show()
	elseif mark then
		mark:Hide()
	end
end

local function FixHunterTracking(description)
	for _, element in description:EnumerateElementDescriptions() do
		local info = element:GetData()
		if type(info) == "table" and info.index and IsHunterTracking(info) then
			element:SetIsSelected(HunterSelected)
			element:SetResponder(HunterClicked)
			element:AddInitializer(function(button, desc)
				pcall(DrawHunterCheck, button, desc)
			end)
		end
		FixHunterTracking(element)
	end
end

-- Entries of ForeverPlus functions in the tracking menu: ns.AddTrackingEntry(fn)
-- with fn(rootDescription) adding its checkbox or submenu.
local trackingEntries = {}

function ns.AddTrackingEntry(fn)
	trackingEntries[#trackingEntries + 1] = fn
end

-- The size of the minimap symbols can also be chosen in the tracking menu.
ns.AddTrackingEntry(function(root)
	ns.CreateSizeMenu(root, L.MINIMAP_SYMBOL_SCALE, "Minimap", "symbolScale")
end)

local function AddForeverPlusEntries(rootDescription)
	if not MinimapCoords.db.trackingEntries or #trackingEntries == 0 then
		return
	end
	rootDescription:CreateDivider()
	rootDescription:CreateTitle(L.MENU_EXTRAS)
	ns.AddSortedMenuEntries(rootDescription, trackingEntries)
end

-- For the Minimap*.lua files loaded after this one.
P.AddForeverPlusEntries = AddForeverPlusEntries
P.AddIconInitializers = AddIconInitializers
P.FixHunterTracking = FixHunterTracking
P.StartTicker = StartTicker
P.StopTicker = StopTicker
P.SymbolScale = SymbolScale
P.Update = Update
P.campfires = campfires
P.forced = forced
