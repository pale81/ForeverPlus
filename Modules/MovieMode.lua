-- Movie Mode: the interface of an action film. The game's own unit frames, minimap and quest tracker fade out;
-- in their place stand a few quiet pieces in the look of the talks as a film (fantasy font, golden line, soft
-- shadow instead of boxes): the own health only as a red edge of the screen that grows with the wounds, the group
-- as bare names that lose their colour with their health (as the name over the cursor), the target as its name
-- with a thin bar at the top, a compass with the waypoint instead of the minimap, the quest being followed as one
-- line at the top left, and loot, level and finished quests as short lines that fade. Everything only reads and
-- draws: health stays a protected value and goes straight into display widgets.
local _, ns = ...
local L = ns.L

local MovieMode = ns:NewModule("MovieMode", {
	title = L.MOVIE_TITLE,
	order = 15.5,
	defaults = {
		enabled = false,
		hideFrames = true, -- fade the game's unit frames, minimap and quest tracker
		health = true,
		group = true,
		target = true,
		compass = true,
		-- The world map's symbols on the compass, by kind (chosen with the magnifier at the compass).
		compassQuestStart = true, compassQuestTurnIn = true, compassFlight = true, compassInn = true,
		compassGather = true, compassEntrance = false, compassTransport = false, compassRadar = false,
		compassWeapons = false, compassBook = false, compassDiscovery = false,
		objective = true,
		notices = true,
		buffs = true,   -- the buffs only in combat
		tooltip = true, -- the tooltip without its box, on a soft shadow
	},
})

local MEDIA = [[Interface\AddOns\ForeverPlus\Media\Bubble\]]
local GOLD = { 1, 0.82, 0 }
local HALF_SPAN = math.pi / 2 -- the compass shows a quarter turn to each side
local COMPASS_WIDTH = 420
local COMPASS_TICK = 0.05
local SYMBOL_RANGE = 300   -- yards: farther symbols are not on the compass
local SYMBOL_MAX = 24      -- at most this many, the nearest
local SYMBOL_SIZE = 14
local SYMBOL_REFRESH = 5   -- seconds between new looks at the map's symbols
-- The kinds of the world map's symbols the compass can show: kind, option key, text key.
local SYMBOL_KINDS = {
	{ "questStart", "compassQuestStart", "MOVIE_KIND_QUEST_START" },
	{ "questTurnIn", "compassQuestTurnIn", "MOVIE_KIND_QUEST_TURN_IN" },
	{ "flight", "compassFlight", "MOVIE_KIND_FLIGHT" },
	{ "inn", "compassInn", "MOVIE_KIND_INN" },
	{ "gather", "compassGather", "MOVIE_KIND_GATHER" },
	{ "entrance", "compassEntrance", "MOVIE_KIND_ENTRANCE" },
	{ "transport", "compassTransport", "MOVIE_KIND_TRANSPORT" },
	{ "radar", "compassRadar", "MOVIE_KIND_RADAR" },
	{ "weapons", "compassWeapons", "MOVIE_KIND_WEAPONS" },
	{ "book", "compassBook", "MOVIE_KIND_BOOK" },
	{ "discovery", "compassDiscovery", "MOVIE_KIND_DISCOVERY" },
}
MovieMode.SYMBOL_KINDS = SYMBOL_KINDS
local NOTICE_TIME, NOTICE_FADE, NOTICE_LINES = 4, 1, 4
local GROUP_UNITS = { "party1", "party2", "party3", "party4" }
-- The game's frames that the movie's pieces stand in for (names: some are missing in a client or load later).
local REPLACED = { "PlayerFrame", "TargetFrame", "PartyFrame", "CompactPartyFrame", "MinimapCluster",
	"ObjectiveTrackerFrame" }
-- Directions in the game's facing (radians, 0 = north, growing to the west).
local DIRECTIONS = { { 0, "MOVIE_NORTH" }, { math.pi / 2, "MOVIE_WEST" }, { math.pi, "MOVIE_SOUTH" },
	{ math.pi * 1.5, "MOVIE_EAST" } }

---------------------------------------------------------------------------
-- Pure logic
---------------------------------------------------------------------------
-- An angle in (-pi, pi].
function MovieMode.Normalize(angle)
	angle = angle % (2 * math.pi)
	if angle > math.pi then
		angle = angle - 2 * math.pi
	end
	return angle
end

-- Where on the compass (points from its middle, right positive) something lies that is `relative` radians turned
-- from straight ahead (counter-clockwise, as the game counts); nil when it is outside the compass.
function MovieMode.CompassX(relative, halfWidth)
	relative = MovieMode.Normalize(relative)
	if math.abs(relative) > HALF_SPAN then
		return nil
	end
	return -relative / HALF_SPAN * halfWidth
end

-- The world map's symbols on the compass: those of a chosen kind (`shown[kind]`) within `range` yards and in front,
-- the nearest first, at most `max`. Map positions from 0 to 1, width and height of the map in yards; facing as the
-- game counts it. Each: { symbol =, x = place on the compass, distance = }.
function MovieMode.CompassSymbols(symbols, shown, px, py, width, height, facing, half, range, max)
	local found = {}
	for _, symbol in ipairs(symbols) do
		if shown[symbol.kind] and not symbol.hover and (symbol.atlas or symbol.texture) then
			local east, south = (symbol.x - px) * width, (symbol.y - py) * height
			local distance = math.sqrt(east * east + south * south)
			if distance <= range then
				local x = MovieMode.CompassX(math.atan2(-east, -south) - facing, half)
				if x then
					found[#found + 1] = { symbol = symbol, x = x, distance = distance }
				end
			end
		end
	end
	table.sort(found, function(a, b) return a.distance < b.distance end)
	for index = #found, max + 1, -1 do
		found[index] = nil
	end
	return found
end

-- How strong a symbol stands on the compass: near ones clear, far ones faint.
function MovieMode.SymbolAlpha(distance, range)
	return 1 - math.min(1, math.max(0, distance / range)) * 0.65
end

-- The line of a quest: its title and the first objective not done yet (all done: nil).
function MovieMode.ObjectiveLine(title, objectives)
	for _, objective in ipairs(objectives or {}) do
		if not objective.finished and type(objective.text) == "string" and objective.text ~= "" then
			return title, objective.text
		end
	end
	return title, nil
end

-- The width of a block of two lines: the wider one, at most `limit` (unreadable widths: the limit).
function MovieMode.TextWidth(first, second, limit)
	first, second = ns.Number(first, limit), ns.Number(second, limit)
	return math.min(limit, math.max(first, second, 1))
end

-- The loot of the player in a loot message (the part the game's own pattern puts in), nil for others' loot.
function MovieMode.OwnLoot(message)
	if type(message) ~= "string" or ns.Secret(message) then
		return nil
	end
	for _, pattern in ipairs({ LOOT_ITEM_SELF_MULTIPLE, LOOT_ITEM_SELF }) do
		if type(pattern) == "string" then
			-- The game's pattern made a Lua pattern: its magic characters escaped, %s and %d caught.
			local lua = pattern:gsub("[%%%(%)%.%[%]%*%+%-%?%^%$]", "%%%0")
			lua = "^" .. lua:gsub("%%%%s", "(.+)"):gsub("%%%%d", "(%%d+)") .. "$"
			local item, count = message:match(lua)
			if item then
				return count and tonumber(count) > 1 and ("%s \195\151%s"):format(item, count) or item
			end
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- The frames
---------------------------------------------------------------------------
local root, faded, minimapHidden
local parts = {}

-- On the world frame, as large as the interface: the game's frames may fade or Wanderlust may hide the
-- interface, the movie's pieces stay (as the name over the cursor does).
local function Scale()
	if not root then
		return
	end
	local world = ns.Number(WorldFrame:GetEffectiveScale(), 1)
	root:SetScale(ns.Number(UIParent:GetEffectiveScale(), 1) / (world > 0 and world or 1))
	root:SetSize(ns.Number(UIParent:GetWidth(), 1024), ns.Number(UIParent:GetHeight(), 768))
end

local function Root()
	if not root then
		root = CreateFrame("Frame", "ForeverPlusMovieMode", WorldFrame)
		root:SetPoint("CENTER", WorldFrame, "CENTER")
		root:SetFrameStrata("LOW")
		root:EnableMouse(false)
		Scale()
	end
	return root
end

local function Text(parent, font, justify)
	local text = parent:CreateFontString(nil, "OVERLAY", font)
	text:SetJustifyH(justify or "CENTER")
	text:SetShadowOffset(2, -2)
	text:SetShadowColor(0, 0, 0, 1)
	return text
end

local function Shade(parent, region, wide, high)
	local shade = parent:CreateTexture(nil, "BACKGROUND")
	shade:SetTexture(MEDIA .. "soft-shadow")
	shade:SetPoint("TOPLEFT", region, "TOPLEFT", -wide, high)
	shade:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", wide, -high)
	shade:SetAlpha(0.65)
	return shade
end

-- A thin golden line that fades out to both sides.
local function GoldLine(parent, width, alpha)
	local line = CreateFrame("Frame", nil, parent)
	line:SetSize(width, 1)
	for index, side in ipairs({ "LEFT", "RIGHT" }) do
		local half = line:CreateTexture(nil, "ARTWORK")
		half:SetTexture([[Interface\Buttons\WHITE8x8]])
		half:SetPoint(side)
		half:SetSize(width / 2, 1)
		local clear, gold = CreateColor(GOLD[1], GOLD[2], GOLD[3], 0), CreateColor(GOLD[1], GOLD[2], GOLD[3], alpha)
		half:SetGradient("HORIZONTAL", index == 1 and clear or gold, index == 1 and gold or clear)
	end
	return line
end

---------------------------------------------------------------------------
-- Own health: a red edge of the screen, the stronger the fewer health is left; low it beats.
---------------------------------------------------------------------------
local healthCurve

local function HealthCurve()
	if not healthCurve and C_CurveUtil and C_CurveUtil.CreateCurve then
		healthCurve = C_CurveUtil.CreateCurve()
		if Enum and Enum.LuaCurveType then
			healthCurve:SetType(Enum.LuaCurveType.Linear)
		end
		-- Health share -> opacity of the edge: nothing above 80 %, then quickly stronger.
		healthCurve:AddPoint(0, 1)
		healthCurve:AddPoint(0.3, 0.75)
		healthCurve:AddPoint(0.55, 0.35)
		healthCurve:AddPoint(0.8, 0)
		healthCurve:AddPoint(1, 0)
	end
	return healthCurve
end

local function CreateHealth()
	local frame = CreateFrame("Frame", nil, Root())
	frame:SetAllPoints(root)
	frame.Edge = frame:CreateTexture(nil, "BACKGROUND")
	frame.Edge:SetTexture(MEDIA .. "vignette")
	frame.Edge:SetAllPoints()
	frame.Edge:SetVertexColor(0.75, 0, 0)
	frame.Edge:SetBlendMode("BLEND")
	local beat = frame.Edge:CreateAnimationGroup()
	beat:SetLooping("BOUNCE")
	local alpha = beat:CreateAnimation("Alpha")
	alpha:SetFromAlpha(1)
	alpha:SetToAlpha(0.55)
	alpha:SetDuration(0.7)
	alpha:SetSmoothing("IN_OUT")
	beat:Play()
	frame.Beat = beat
	return frame
end

local function UpdateHealth()
	local frame = parts.health
	if not frame then
		return
	end
	local curve = HealthCurve()
	local dead = UnitIsDeadOrGhost("player")
	if not curve or (not ns.Secret(dead) and dead) then
		frame:SetAlpha(0)
		return
	end
	frame:SetAlpha(UnitHealthPercent("player", true, curve))
end

---------------------------------------------------------------------------
-- The group: bare names that turn grey from the right as their health goes (two copies of the name, the coloured
-- one clipped to the health share by a status bar fed with the protected value).
---------------------------------------------------------------------------
local NAME_WIDTH = 160

local function CreateMember(parent, index)
	local member = CreateFrame("Frame", nil, parent)
	member:SetSize(NAME_WIDTH, 18)
	member:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(index - 1) * 22)
	member.Box = CreateFrame("Frame", nil, member)
	member.Box:SetPoint("LEFT")
	member.Box:SetSize(NAME_WIDTH, 18)
	member.Grey = Text(member.Box, "GameFontNormalLarge", "LEFT")
	member.Grey:SetPoint("LEFT", member.Box, "LEFT", 1, 0)
	member.Grey:SetTextColor(0.55, 0.55, 0.55)
	member.Bar = CreateFrame("StatusBar", nil, member.Box)
	member.Bar:SetAllPoints(member.Box)
	member.Bar:SetStatusBarTexture([[Interface\Buttons\WHITE8X8]])
	member.Bar:SetStatusBarColor(0, 0, 0, 0)
	member.Bar:SetMinMaxValues(0, 1)
	member.Clip = CreateFrame("Frame", nil, member)
	member.Clip:SetFrameLevel(member.Box:GetFrameLevel() + 2)
	member.Clip:SetClipsChildren(true)
	member.Clip:SetPoint("TOPLEFT", member.Box, "TOPLEFT")
	member.Clip:SetPoint("BOTTOMRIGHT", member.Bar:GetStatusBarTexture(), "BOTTOMRIGHT")
	member.Name = Text(member.Clip, "GameFontNormalLarge", "LEFT")
	member.Name:SetPoint("LEFT", member.Box, "LEFT", 1, 0)
	member:Hide()
	return member
end

local function CreateGroup()
	local frame = CreateFrame("Frame", nil, Root())
	frame:SetSize(NAME_WIDTH, #GROUP_UNITS * 22)
	frame:SetPoint("LEFT", root, "LEFT", 32, 40)
	frame.Members = {}
	for index in ipairs(GROUP_UNITS) do
		frame.Members[index] = CreateMember(frame, index)
	end
	return frame
end

local function UpdateMemberHealth(member, unit)
	local dead = UnitIsDeadOrGhost(unit)
	local connected = UnitIsConnected(unit)
	if (not ns.Secret(dead) and dead) or (not ns.Secret(connected) and connected == false) then
		member.Bar:SetValue(0)
	else
		member.Bar:SetValue(UnitHealthPercent(unit, true))
	end
end

local function UpdateGroup()
	local frame = parts.group
	if not frame then
		return
	end
	for index, unit in ipairs(GROUP_UNITS) do
		local member = frame.Members[index]
		if UnitExists(unit) then
			local name = UnitName(unit)
			member.Name:SetText(name)
			member.Grey:SetText(name)
			local _, classFile = UnitClass(unit)
			local color = classFile and not ns.Secret(classFile) and C_ClassColor and C_ClassColor.GetClassColor(classFile)
			if color then
				member.Name:SetTextColor(color:GetRGB())
			else
				member.Name:SetTextColor(1, 1, 1)
			end
			-- The clip follows the name's own width where it can be read.
			local width = member.Name:GetStringWidth()
			member.Box:SetWidth(not ns.Secret(width) and ns.Number(width, 0) > 0 and width + 2 or NAME_WIDTH)
			UpdateMemberHealth(member, unit)
			member:Show()
		else
			member:Hide()
		end
	end
end

local function UpdateMemberUnit(unit)
	local frame = parts.group
	if not frame or ns.Secret(unit) then
		return
	end
	for index, groupUnit in ipairs(GROUP_UNITS) do
		if groupUnit == unit then
			UpdateMemberHealth(frame.Members[index], unit)
		end
	end
end

---------------------------------------------------------------------------
-- The target: its name in the fantasy font, a thin bar below it, at the top.
---------------------------------------------------------------------------
local function CreateTarget()
	local frame = CreateFrame("Frame", nil, Root())
	frame:SetSize(320, 44)
	frame:SetPoint("TOP", root, "TOP", 0, -64)
	frame.Shade = Shade(frame, frame, 60, 16)
	frame.Name = Text(frame, _G.Fancy24Font and "Fancy24Font" or "GameFontNormalLarge")
	frame.Name:SetPoint("TOP")
	frame.Bar = CreateFrame("StatusBar", nil, frame)
	frame.Bar:SetSize(240, 3)
	frame.Bar:SetPoint("TOP", frame.Name, "BOTTOM", 0, -6)
	frame.Bar:SetStatusBarTexture([[Interface\Buttons\WHITE8X8]])
	frame.Bar:SetMinMaxValues(0, 1)
	frame.Bar.Back = frame.Bar:CreateTexture(nil, "BACKGROUND")
	frame.Bar.Back:SetAllPoints()
	frame.Bar.Back:SetColorTexture(0, 0, 0, 0.6)
	frame:Hide()
	return frame
end

local function UpdateTargetHealth()
	local frame = parts.target
	if frame and frame:IsShown() then
		frame.Bar:SetValue(UnitHealthPercent("target", true))
	end
end

local function UpdateTarget()
	local frame = parts.target
	if not frame then
		return
	end
	if not UnitExists("target") then
		frame:Hide()
		return
	end
	frame.Name:SetText(UnitName("target"))
	local enemy = UnitCanAttack("player", "target")
	local hostile = not ns.Secret(enemy) and enemy
	frame.Name:SetTextColor(hostile and 1 or GOLD[1], hostile and 0.25 or GOLD[2], hostile and 0.2 or GOLD[3])
	frame.Bar:SetStatusBarColor(hostile and 0.75 or GOLD[1], hostile and 0.1 or GOLD[2], hostile and 0.08 or GOLD[3], 0.9)
	frame:Show()
	UpdateTargetHealth()
end

---------------------------------------------------------------------------
-- The compass: the directions and the waypoint (with its distance) along a golden line at the top.
---------------------------------------------------------------------------
local function CreateCompass()
	local frame = CreateFrame("Frame", nil, Root())
	frame:SetSize(COMPASS_WIDTH, 30)
	frame:SetPoint("TOP", root, "TOP", 0, -18)
	frame.Shade = Shade(frame, frame, 40, 10)
	frame.Line = GoldLine(frame, COMPASS_WIDTH, 0.7)
	frame.Line:SetPoint("CENTER", frame, "CENTER", 0, -4)
	frame.Letters = {}
	for index, direction in ipairs(DIRECTIONS) do
		local letter = Text(frame, "GameFontNormal")
		letter:SetText(L[direction[2]])
		letter:SetTextColor(0.92, 0.92, 0.92)
		frame.Letters[index] = letter
	end
	frame.Mark = frame:CreateTexture(nil, "OVERLAY")
	frame.Mark:SetTexture([[Interface\Buttons\WHITE8x8]])
	frame.Mark:SetSize(7, 7)
	frame.Mark:SetRotation(math.pi / 4)
	frame.Mark:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
	frame.Distance = Text(frame, "GameFontHighlightSmall")
	frame.Distance:SetPoint("TOP", frame.Mark, "BOTTOM", 0, -3)
	frame.Symbols = {}
	-- The magnifier at the left end, as at the minimap: which of the map's symbols the compass shows.
	local lens = CreateFrame("Button", nil, frame)
	lens:SetSize(18, 18)
	lens:SetPoint("RIGHT", frame, "LEFT", -10, -2)
	lens:SetNormalAtlas("ui-hud-minimap-tracking-up")
	lens:SetHighlightAtlas("ui-hud-minimap-tracking-up", "ADD")
	lens:SetAlpha(0.6)
	lens:SetScript("OnEnter", function(self)
		self:SetAlpha(1)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(L.MOVIE_COMPASS_SYMBOLS)
		GameTooltip:Show()
	end)
	lens:SetScript("OnLeave", function(self)
		self:SetAlpha(0.6)
		GameTooltip_Hide()
	end)
	lens:SetScript("OnClick", ns.Measured("MovieMode: compass menu", function(self)
		MenuUtil.CreateContextMenu(self, function(_, description)
			description:CreateTitle(L.MOVIE_COMPASS_SYMBOLS)
			ns.AddSortedMenuEntries(description, function(menu)
				for _, kind in ipairs(SYMBOL_KINDS) do
					menu:CreateCheckbox(L[kind[3]], function() return MovieMode.db[kind[2]] end, function()
						ns.SetOption("MovieMode", kind[2], not MovieMode.db[kind[2]])
						frame.symbolsAt = nil
					end)
				end
			end)
		end)
	end))
	frame.Lens = lens
	return frame
end

-- The world map's symbols of the player's map, looked at again every few seconds (the sources are not cheap).
local function MapSymbols(frame)
	local now = GetTime()
	local mapID = ns.Number(C_Map.GetBestMapForUnit("player"))
	if frame.symbolsAt and now - frame.symbolsAt < SYMBOL_REFRESH and frame.symbolsMap == mapID then
		return frame.symbolList, mapID
	end
	frame.symbolsAt, frame.symbolsMap, frame.symbolList = now, mapID, {}
	if mapID and ns.MapSymbols and ns.MapSymbols.Collect then
		local ok, list = pcall(ns.MapSymbols.Collect, mapID)
		frame.symbolList = ok and list or {}
	end
	return frame.symbolList, mapID
end

local function DrawSymbols(frame, facing, half)
	local shown, any = {}, false
	for _, kind in ipairs(SYMBOL_KINDS) do
		shown[kind[1]] = MovieMode.db[kind[2]] and true or false
		any = any or shown[kind[1]]
	end
	local found = {}
	if any then
		local list, mapID = MapSymbols(frame)
		local position = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
		local width, height = 0, 0
		if mapID then
			width, height = C_Map.GetMapWorldSize(mapID)
		end
		if position and not ns.Secret(position) and ns.Number(width, 0) > 0 and ns.Number(height, 0) > 0 then
			local px, py = position:GetXY()
			if ns.Number(px) and ns.Number(py) then
				found = MovieMode.CompassSymbols(list, shown, px, py, width, height, facing, half, SYMBOL_RANGE, SYMBOL_MAX)
			end
		end
	end
	for index, entry in ipairs(found) do
		local icon = frame.Symbols[index]
		if not icon then
			icon = frame:CreateTexture(nil, "ARTWORK")
			icon:SetSize(SYMBOL_SIZE, SYMBOL_SIZE)
			frame.Symbols[index] = icon
		end
		local symbol = entry.symbol
		if symbol.atlas then
			icon:SetAtlas(symbol.atlas)
		else
			icon:SetTexture(symbol.texture)
		end
		icon:ClearAllPoints()
		icon:SetPoint("CENTER", frame, "CENTER", entry.x, -4)
		icon:SetAlpha(MovieMode.SymbolAlpha(entry.distance, SYMBOL_RANGE))
		icon:Show()
	end
	for index = #found + 1, #frame.Symbols do
		frame.Symbols[index]:Hide()
	end
end

local function UpdateCompass()
	local frame = parts.compass
	if not frame then
		return
	end
	local facing = ns.Number(GetPlayerFacing())
	frame:SetShown(facing ~= nil)
	if not facing then
		return
	end
	local half = COMPASS_WIDTH / 2
	for index, direction in ipairs(DIRECTIONS) do
		local letter = frame.Letters[index]
		local x = MovieMode.CompassX(direction[1] - facing, half)
		letter:SetShown(x ~= nil)
		if x then
			letter:ClearAllPoints()
			letter:SetPoint("CENTER", frame, "CENTER", x, 6)
			letter:SetAlpha(1 - math.abs(x) / half * 0.7)
		end
	end
	DrawSymbols(frame, facing, half)
	local waypoint = ns:GetModule("Waypoint")
	local distance, _, angle
	if waypoint and waypoint.Guidance then
		distance, _, angle = waypoint.Guidance()
	end
	local x = angle and MovieMode.CompassX(angle, half)
	frame.Mark:SetShown(x ~= nil)
	frame.Distance:SetShown(x ~= nil and distance ~= nil)
	if x then
		frame.Mark:ClearAllPoints()
		frame.Mark:SetPoint("CENTER", frame, "CENTER", x, -4)
		if distance then
			frame.Distance:SetText(L.MOVIE_DISTANCE:format(distance))
		end
	end
end

---------------------------------------------------------------------------
-- The quest being followed: its title and its next objective at the top left; a change flares up.
---------------------------------------------------------------------------
local function CreateObjective()
	local frame = CreateFrame("Frame", nil, Root())
	frame:SetSize(360, 40)
	frame:SetPoint("TOPLEFT", root, "TOPLEFT", 28, -24)
	frame.Shade = Shade(frame, frame, 40, 14)
	frame.Title = Text(frame, "GameFontNormal", "LEFT")
	frame.Title:SetPoint("TOPLEFT")
	frame.Title:SetWidth(360)
	frame.Line = Text(frame, "GameFontHighlight", "LEFT")
	frame.Line:SetPoint("TOPLEFT", frame.Title, "BOTTOMLEFT", 0, -3)
	frame.Line:SetWidth(360)
	frame.Flare = ns.FadeIn(frame, 0.6)
	frame:Hide()
	return frame
end

local function FollowedQuest()
	local questID = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID()
	if ns.Number(questID, 0) > 0 then
		return questID
	end
	if C_QuestLog.GetNumQuestWatches and C_QuestLog.GetNumQuestWatches() > 0 then
		return C_QuestLog.GetQuestIDForQuestWatchIndex(1)
	end
end

local function UpdateObjective()
	local frame = parts.objective
	if not frame then
		return
	end
	local questID = FollowedQuest()
	local title = questID and C_QuestLog.GetTitleForQuestID(questID)
	if not title or ns.Secret(title) then
		frame:Hide()
		return
	end
	local _, line = MovieMode.ObjectiveLine(title, C_QuestLog.GetQuestObjectives(questID))
	line = line or L.MOVIE_QUEST_DONE
	local key = title .. "\0" .. line
	frame.Title:SetText(title)
	frame.Line:SetText(line)
	-- The shadow as wide as the words, not the whole line (it showed as a smudge beside a short title).
	frame:SetWidth(MovieMode.TextWidth(frame.Title:GetStringWidth(), frame.Line:GetStringWidth(), 360))
	frame:Show()
	if frame.key ~= key then
		frame.key = key
		if frame.Flare then frame.Flare:Play() end
	end
end

---------------------------------------------------------------------------
-- Notices: loot, a new level, a finished quest as short lines at the right that fade.
---------------------------------------------------------------------------
local function CreateNotices()
	local frame = CreateFrame("Frame", nil, Root())
	frame:SetSize(320, NOTICE_LINES * 20)
	frame:SetPoint("RIGHT", root, "RIGHT", -40, 60)
	frame.Lines = {}
	for index = 1, NOTICE_LINES do
		local line = Text(frame, "GameFontHighlight", "RIGHT")
		line:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -(index - 1) * 20)
		line:SetWidth(320)
		line:Hide()
		frame.Lines[index] = line
	end
	frame.entries = {}
	return frame
end

local function DrawNotices()
	local frame = parts.notices
	local now = GetTime()
	local entries = frame.entries
	while entries[1] and now - entries[1].at > NOTICE_TIME + NOTICE_FADE do
		table.remove(entries, 1)
	end
	for index, line in ipairs(frame.Lines) do
		local entry = entries[index]
		line:SetShown(entry ~= nil)
		if entry then
			line:SetText(entry.text)
			local age = now - entry.at
			line:SetAlpha(age < NOTICE_TIME and 1 or math.max(0, 1 - (age - NOTICE_TIME) / NOTICE_FADE))
		end
	end
	if not entries[1] then
		ns.SetUpdate(frame, "MovieMode: notices", nil)
	end
end

function MovieMode.Notice(text)
	local frame = parts.notices
	if not frame or type(text) ~= "string" or ns.Secret(text) or text == "" then
		return
	end
	table.insert(frame.entries, { text = text, at = GetTime() })
	while #frame.entries > NOTICE_LINES do
		table.remove(frame.entries, 1)
	end
	DrawNotices()
	ns.SetUpdate(frame, "MovieMode: notices", DrawNotices)
end

---------------------------------------------------------------------------
-- The game's frames that the pieces stand in for fade (only their alpha, as Wanderlust does).
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Buffs only in combat: calm, they fade (their alpha only; the debuffs stay).
---------------------------------------------------------------------------
local buffsFaded

local function CalmBuffs(on)
	local frame = BuffFrame
	if not frame or frame:IsForbidden() then
		return
	end
	if on then
		buffsFaded = buffsFaded or frame:GetAlpha()
		frame:SetAlpha(0)
	elseif buffsFaded then
		frame:SetAlpha(buffsFaded)
		buffsFaded = nil
	end
end

---------------------------------------------------------------------------
-- The tooltip without its box: the frame art goes, a soft shadow stays behind the words.
---------------------------------------------------------------------------
local tooltipHooked, tooltipShade

-- Whether the tooltip stands without its box: then no coloured quality frame either (the item's name already
-- carries the quality colour).
function MovieMode.TooltipBare()
	return MovieMode.db and MovieMode.db.enabled and MovieMode.db.tooltip and true or false
end

local function StyleTooltip(tooltip)
	local on = MovieMode.db.enabled and MovieMode.db.tooltip
	local art = tooltip.NineSlice
	if art then
		art:SetAlpha(on and 0 or 1)
	end
	if on and not tooltipShade then
		tooltipShade = CreateFrame("Frame", nil, tooltip)
		tooltipShade:SetPoint("TOPLEFT", tooltip, "TOPLEFT", -36, 16)
		tooltipShade:SetPoint("BOTTOMRIGHT", tooltip, "BOTTOMRIGHT", 36, -16)
		local texture = tooltipShade:CreateTexture(nil, "BACKGROUND")
		texture:SetTexture(MEDIA .. "soft-shadow")
		texture:SetAllPoints()
		texture:SetAlpha(0.8)
	end
	if tooltipShade then
		-- Below the tooltip's own words.
		tooltipShade:SetFrameLevel(math.max(0, tooltip:GetFrameLevel() - 1))
		tooltipShade:SetShown(on and true or false)
	end
end

local function SetTooltipStyle(on)
	local tooltip = GameTooltip
	if not tooltip or tooltip:IsForbidden() then
		return
	end
	if on and not tooltipHooked then
		tooltipHooked = true
		tooltip:HookScript("OnShow", ns.Measured("MovieMode: tooltip", StyleTooltip))
	end
	if tooltipHooked then
		StyleTooltip(tooltip)
	end
end

local function FadeReplaced(on)
	if on and InCombatLockdown() then
		return -- after the fight (PLAYER_REGEN_ENABLED)
	end
	if on then
		faded = faded or {}
		for _, name in ipairs(REPLACED) do
			local frame = _G[name]
			if frame and not frame:IsForbidden() and faded[frame] == nil then
				faded[frame] = frame:GetAlpha()
				frame:SetAlpha(0)
			end
		end
		-- The game draws the minimap's arrow and dots past any alpha.
		if Minimap and not Minimap:IsForbidden() and Minimap:IsShown() and not InCombatLockdown() then
			minimapHidden = true
			Minimap:Hide()
		end
	else
		for frame, alpha in pairs(faded or {}) do
			if not frame:IsForbidden() then
				frame:SetAlpha(alpha)
			end
		end
		faded = nil
		if minimapHidden then
			minimapHidden = nil
			ns.RunOutOfCombat(function()
				if Minimap and not Minimap:IsForbidden() then Minimap:Show() end
			end)
		end
	end
end

---------------------------------------------------------------------------
-- The module
---------------------------------------------------------------------------
local function Piece(key, create)
	local wanted = MovieMode.db.enabled and MovieMode.db[key]
	if wanted and not parts[key] then
		parts[key] = create()
	end
	if parts[key] then
		parts[key]:SetShown(wanted and key ~= "target" and key ~= "objective" or false)
	end
	return wanted
end

function MovieMode:Apply()
	local db = self.db
	local on = db.enabled
	if on then
		Root():Show()
	elseif root then
		root:Hide()
	end
	local health = Piece("health", CreateHealth)
	local group = Piece("group", CreateGroup)
	local target = Piece("target", CreateTarget)
	local compass = Piece("compass", CreateCompass)
	local objective = Piece("objective", CreateObjective)
	local notices = Piece("notices", CreateNotices)
	FadeReplaced(on and db.hideFrames)
	CalmBuffs(on and db.buffs and not InCombatLockdown())
	SetTooltipStyle(on and db.tooltip)
	self:ToggleEvent("PLAYER_REGEN_DISABLED", on and db.buffs, function()
		CalmBuffs(false)
	end)
	self:ToggleEvent("UNIT_HEALTH", on and (health or group or target), function(_, _, unit)
		if unit == "player" then
			UpdateHealth()
		elseif unit == "target" then
			UpdateTargetHealth()
		else
			UpdateMemberUnit(unit)
		end
	end)
	self:ToggleEvent("UNIT_MAXHEALTH", on and health, UpdateHealth)
	self:ToggleEvent("PLAYER_DEAD", on and health, UpdateHealth)
	self:ToggleEvent("PLAYER_ALIVE", on and health, UpdateHealth)
	self:ToggleEvent("PLAYER_UNGHOST", on and health, UpdateHealth)
	self:ToggleEvent("GROUP_ROSTER_UPDATE", on and (group or db.hideFrames), function()
		UpdateGroup()
		if db.hideFrames then FadeReplaced(true) end
	end)
	self:ToggleEvent("UNIT_CONNECTION", on and group, UpdateGroup)
	self:ToggleEvent("UNIT_NAME_UPDATE", on and group, UpdateGroup)
	self:ToggleEvent("PLAYER_TARGET_CHANGED", on and target, UpdateTarget)
	self:ToggleEvent("PLAYER_ENTERING_WORLD", on, function()
		Scale()
		if db.hideFrames then FadeReplaced(true) end
		UpdateGroup()
		UpdateObjective()
	end)
	self:ToggleEvent("UI_SCALE_CHANGED", on, Scale)
	self:ToggleEvent("DISPLAY_SIZE_CHANGED", on, Scale)
	self:ToggleEvent("PLAYER_REGEN_ENABLED", on and (db.hideFrames or db.buffs), function()
		if db.hideFrames then FadeReplaced(true) end
		if db.buffs then CalmBuffs(true) end
	end)
	for _, event in ipairs({ "QUEST_LOG_UPDATE", "QUEST_WATCH_LIST_CHANGED", "SUPER_TRACKING_CHANGED" }) do
		self:ToggleEvent(event, on and objective, UpdateObjective)
	end
	self:ToggleEvent("CHAT_MSG_LOOT", on and notices, function(_, _, message)
		MovieMode.Notice(MovieMode.OwnLoot(message))
	end)
	self:ToggleEvent("PLAYER_LEVEL_UP", on and notices, function(_, _, level)
		MovieMode.Notice(L.MOVIE_LEVEL:format(ns.Number(level, 0)))
	end)
	self:ToggleEvent("QUEST_TURNED_IN", on and notices, function(_, _, questID)
		local title = C_QuestLog.GetTitleForQuestID(questID)
		if title and not ns.Secret(title) then
			MovieMode.Notice(L.MOVIE_QUEST_TURNED_IN:format(title))
		end
	end)
	if parts.compass then
		local elapsed = 0
		ns.SetUpdate(parts.compass, "MovieMode: compass", on and compass and function(_, delta)
			elapsed = elapsed + delta
			if elapsed >= COMPASS_TICK then
				elapsed = 0
				UpdateCompass()
			end
		end or nil)
	end
	if on then
		UpdateHealth()
		UpdateGroup()
		UpdateTarget()
		UpdateObjective()
	end
end

function MovieMode:OnLogin()
	self:Apply()
end

function MovieMode:OnOptionChanged()
	self:Apply()
end

MovieMode.options = {
	{ key = "enabled", type = "toggle", name = L.MOVIE_ENABLE, desc = L.MOVIE_ENABLE_DESC, new = true },
	{ key = "hideFrames", type = "toggle", name = L.MOVIE_HIDE_FRAMES, desc = L.MOVIE_HIDE_FRAMES_DESC, parent = "enabled",
		new = true },
	{ key = "health", type = "toggle", name = L.MOVIE_HEALTH, desc = L.MOVIE_HEALTH_DESC, parent = "enabled", new = true },
	{ key = "group", type = "toggle", name = L.MOVIE_GROUP, desc = L.MOVIE_GROUP_DESC, parent = "enabled", new = true },
	{ key = "target", type = "toggle", name = L.MOVIE_TARGET, desc = L.MOVIE_TARGET_DESC, parent = "enabled", new = true },
	{ key = "compass", type = "toggle", name = L.MOVIE_COMPASS, desc = L.MOVIE_COMPASS_DESC, parent = "enabled", new = true },
	{ key = "objective", type = "toggle", name = L.MOVIE_OBJECTIVE, desc = L.MOVIE_OBJECTIVE_DESC, parent = "enabled",
		new = true },
	{ key = "notices", type = "toggle", name = L.MOVIE_NOTICES, desc = L.MOVIE_NOTICES_DESC, parent = "enabled", new = true },
	{ key = "buffs", type = "toggle", name = L.MOVIE_BUFFS, desc = L.MOVIE_BUFFS_DESC, parent = "enabled", new = true },
	{ key = "tooltip", type = "toggle", name = L.MOVIE_TOOLTIP, desc = L.MOVIE_TOOLTIP_DESC, parent = "enabled", new = true },
}
