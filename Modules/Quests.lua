-- Quests: sounds on quest progress and completion, quest icon with progress
-- on the nameplates of units related to an active quest.
local addonName, ns = ...
local P = {} -- shared with the Quests*.lua files after this one in ForeverPlus.toc
ns.QuestsPrivate = P
local L = ns.L

local Quests = ns:NewModule("Quests", {
	title = L.QUESTS_TITLE,
	order = 5.2,
	defaults = {
		sounds = true,
		completeSound = "peon",
		progressSound = "peonReady",
		nameplateIcons = true,
		dungeonOfferIcons = true,
		questMobArrow = false,
		questMobArrowStyle = "PIN",
		dropObjectives = true,
		itemButton = true,
		trackerSort = "default",
		classFirst = true,
		instanceTab = true,
		instancePreQuests = true,
		regionOnly = false,
		readyOnly = false,
		readyButton = true,
		trackerPreview = true,
		dungeonLogQuests = true,
		wowheadLink = true,
		foreverMark = true,
		foreverMarkStyle = "BAR",
		foreverWatermark = true,
		shareDone = false,
		sharePartial = false,
		shareRP = false,
		lootSparkle = false,
		-- sparkleBefore: the game's value before the option set it (comes back when it is turned off)
	},
	charDefaults = {
		trackerTab = "world",
		-- watched = { [questID] = true }: quests the player wants tracked
	},
})

local SCAN_DELAY = 0.3
-- File IDs: sound/creature/peon/peonbuildingcomplete1.ogg ("Work complete")
-- and peonready1.ogg ("Ready to work").
local PEON_DONE, PEON_READY = 558132, 558137

---------------------------------------------------------------------------
-- Sounds
---------------------------------------------------------------------------
local SOUNDS = {
	peon = function()
		-- Falls back to Blizzard's sound when the client cannot find the file.
		if not PlaySoundFile(PEON_DONE, "Master") then
			PlaySound(SOUNDKIT.IG_QUEST_LIST_COMPLETE, "Master")
		end
	end,
	peonReady = function()
		if not PlaySoundFile(PEON_READY, "Master") then
			PlaySound(SOUNDKIT.MAP_PING, "Master")
		end
	end,
	complete = function()
		PlaySound(SOUNDKIT.IG_QUEST_LIST_COMPLETE, "Master")
	end,
	ping = function()
		PlaySound(SOUNDKIT.MAP_PING, "Master")
	end,
	select = function()
		PlaySound(SOUNDKIT.IG_QUEST_LIST_SELECT, "Master")
	end,
}

local function Play(key)
	local fn = SOUNDS[key]
	if fn then
		fn()
	end
end

local state = {} -- questID -> { done = fulfilled objectives, complete = bool, counts = { [objective] = fulfilled } }
local scanPending, initialized = false, false

local SHARE_RP_COUNT = 10
local SHARE_CHAT_LIMIT = 255
local shareRpLast = {} -- kind ("DONE" / "READY") -> last chosen template index

local function FormatShareMessage(kind, standard)
	if not Quests.db.shareRP or not kind then
		return standard
	end
	local prefix = "QUESTS_SHARE_RP_" .. kind
	local count = 0
	for index = 1, SHARE_RP_COUNT do
		if type(L[prefix .. index]) == "string" then
			count = index
		else
			break
		end
	end
	if count == 0 then
		return standard
	end
	local previous = shareRpLast[kind]
	local pick
	if count == 1 then
		pick = 1
	else
		pick = math.random(1, count - (previous and 1 or 0))
		if previous and pick >= previous then
			pick = pick + 1
		end
	end
	shareRpLast[kind] = pick
	local ok, line = pcall(string.format, L[prefix .. pick], standard)
	if ok and type(line) == "string" and #line <= SHARE_CHAT_LIMIT then
		return line
	end
	return standard
end

-- A line to the group chat (party, raid or instance group); nothing outside a group.
local function ShareLine(text, rpKind)
	if ns.Secret(text) or type(text) ~= "string" or text == "" then
		return
	end
	local channel = (IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and "INSTANCE_CHAT") or (IsInRaid() and "RAID") or (IsInGroup() and "PARTY")
	if channel then
		pcall(C_ChatInfo.SendChatMessage, FormatShareMessage(rpKind, text), channel)
	end
end

local scanGeneration = 0

-- Reads objectives through GetQuestObjectiveInfo (values, no tables) and updates the state tables in place, so a scan
-- leaves little garbage behind.
local function ScanQuests()
	scanPending = false
	scanGeneration = scanGeneration + 1
	local generation = scanGeneration
	local progressed, completed = false, false
	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(index)
		if info and not info.isHeader and info.questID and info.questID > 0 then
			local questID = info.questID
			local entry = state[questID]
			local known = initialized and entry ~= nil
			if not entry then
				entry = { done = 0, complete = false, counts = {} }
				state[questID] = entry
			end
			local counts = entry.counts
			local done = 0
			local numObjectives = C_QuestLog.GetNumQuestObjectives(questID) or 0
			for objectiveIndex = 1, numObjectives do
				local text, _, _, fulfilled, required = GetQuestObjectiveInfo(questID, objectiveIndex, true)
				fulfilled = fulfilled or 0
				done = done + fulfilled
				-- Objectives that moved on, for the group: every step, or only the finished ones.
				if known and fulfilled > (counts[objectiveIndex] or 0) then
					local finished = fulfilled >= (required or math.huge)
					if (Quests.db.sharePartial or (finished and Quests.db.shareDone))
						and not ns.Secret(info.title) and not ns.Secret(text) then
						ShareLine(L.QUESTS_SHARE_LINE:format(info.title or "?", text or ""), finished and "DONE" or nil)
					end
				end
				counts[objectiveIndex] = fulfilled
			end
			for objectiveIndex = #counts, numObjectives + 1, -1 do
				counts[objectiveIndex] = nil
			end
			local complete = ns.IsQuestReady(questID, index)
			if known then
				if complete and not entry.complete then
					completed = true
					if (Quests.db.shareDone or Quests.db.sharePartial) and not ns.Secret(info.title) then
						ShareLine(L.QUESTS_SHARE_READY:format(info.title or "?"), "READY")
					end
				elseif done > entry.done then
					progressed = true
				end
			end
			entry.done, entry.complete, entry.seen = done, complete, generation
		end
	end
	for questID, entry in pairs(state) do
		if entry.seen ~= generation then
			state[questID] = nil
		end
	end
	initialized = true
	if completed then
		Play(Quests.db.completeSound)
	elseif progressed then
		Play(Quests.db.progressSound)
	end
	if (completed or progressed) and (Quests.db.trackerSort == "progress" or Quests.db.readyOnly) then
		Quests:QueueTrackerSort()
	end
	-- Decouple nameplate tooltip scans from the quest log scan so both do not stack in one frame.
	Quests:QueueNameplateRefresh()
	if Quests.RefreshItemWatch then
		Quests:RefreshItemWatch()
	end
end

local function QueueScan()
	if not scanPending then
		scanPending = true
		C_Timer.After(SCAN_DELAY, ns.Measured("Quests: quest log scan", ScanQuests))
	end
end

---------------------------------------------------------------------------
-- Nameplate quest icons
---------------------------------------------------------------------------
local QUEST_ICON = [[Interface\GossipFrame\AvailableQuestIcon]]
local QUEST_ARROW_ATLAS = "NPE_ArrowDown"
Quests.unitIconPrefix = "|T" .. QUEST_ICON .. ":0|t "
local markers = {} -- nameplate -> marker frame

-- Arrow-mode styles: tile (col, row) in the 4x2 sheet from tools/build_quest_mob_markers.py;
-- bob = gentle up and down, halo = pulsing light behind the symbol.
local MARKER_SHEET = [[Interface\AddOns\ForeverPlus\Media\QuestMobMarkers.tga]]
local MARKER_STYLES = {
	{ key = "PIN", label = "QUESTS_MOB_ARROW_STYLE_PIN", col = 1, row = 0, size = 28 },
	{ key = "ARROW", label = "QUESTS_MOB_ARROW_STYLE_ARROW", col = 0, row = 0, size = 28 },
	{ key = "CHEVRON", label = "QUESTS_MOB_ARROW_STYLE_CHEVRON", col = 2, row = 0, size = 28, bob = true },
	{ key = "DIAMOND", label = "QUESTS_MOB_ARROW_STYLE_DIAMOND", col = 3, row = 0, size = 26 },
	{ key = "EXCLAMATION", label = "QUESTS_MOB_ARROW_STYLE_EXCLAMATION", col = 0, row = 1, size = 28, halo = true },
	{ key = "CLASSIC", label = "QUESTS_MOB_ARROW_STYLE_CLASSIC", size = 22 },
	{ key = "SWORD_DIAMOND", label = "QUESTS_MOB_ARROW_STYLE_SWORD_DIAMOND", col = 2, row = 1, size = 26 },
}
local MARKER_STYLES_BY_KEY = {}
for _, style in ipairs(MARKER_STYLES) do
	MARKER_STYLES_BY_KEY[style.key] = style
end
local HALO_TILE = { col = 1, row = 1 }

local function MarkerStyle(key)
	return MARKER_STYLES_BY_KEY[key] or MARKER_STYLES_BY_KEY[Quests.defaults.questMobArrowStyle]
end

-- Texture coordinates of a sheet tile, inset by one texel against bleeding.
local function SheetCoords(tile)
	return tile.col / 4 + 1 / 512, (tile.col + 1) / 4 - 1 / 512, tile.row / 2 + 1 / 256, (tile.row + 1) / 2 - 1 / 256
end

local function MarkerStyleValues()
	local values = {}
	for _, style in ipairs(MARKER_STYLES) do
		local icon
		if style.col then
			icon = ("|T%s:18:18:0:0:512:256:%d:%d:%d:%d|t "):format(MARKER_SHEET,
				style.col * 128 + 1, (style.col + 1) * 128 - 1, style.row * 128 + 1, (style.row + 1) * 128 - 1)
		elseif type(CreateAtlasMarkup) == "function" then
			icon = CreateAtlasMarkup(QUEST_ARROW_ATLAS, 18, 18) .. " "
		end
		values[#values + 1] = { style.key, (icon or "") .. L[style.label] }
	end
	return values
end
P.MarkerStyleValues = MarkerStyleValues

-- Starts the style's motion (bob or halo pulse) and stops the others; style nil stops all.
local function SetMarkerMotion(marker, style)
	if style and style.bob then
		if not marker.Bob then
			marker.Bob = marker.Icon:CreateAnimationGroup()
			marker.Bob:SetLooping("BOUNCE")
			local move = marker.Bob:CreateAnimation("Translation")
			move:SetOffset(0, 4)
			move:SetDuration(0.55)
			move:SetSmoothing("IN_OUT")
		end
		if not marker.Bob:IsPlaying() then
			marker.Bob:Play()
		end
	elseif marker.Bob then
		marker.Bob:Stop()
	end
	if style and style.halo then
		if not marker.Halo then
			marker.Halo = marker:CreateTexture(nil, "ARTWORK")
			marker.Halo:SetPoint("CENTER")
			marker.Halo:SetTexture(MARKER_SHEET, nil, nil, "TRILINEAR")
			marker.Halo:SetTexCoord(SheetCoords(HALO_TILE))
			marker.Pulse = marker.Halo:CreateAnimationGroup()
			marker.Pulse:SetLooping("BOUNCE")
			local fade = marker.Pulse:CreateAnimation("Alpha")
			fade:SetFromAlpha(0.35)
			fade:SetToAlpha(1)
			fade:SetDuration(0.8)
			fade:SetSmoothing("IN_OUT")
		end
		marker.Halo:SetSize(style.size * 1.6, style.size * 1.6)
		marker.Halo:Show()
		if not marker.Pulse:IsPlaying() then
			marker.Pulse:Play()
		end
	elseif marker.Halo then
		marker.Pulse:Stop()
		marker.Halo:Hide()
	end
end

local function ApplyArrowStyle(marker, style)
	marker:SetSize(style.size, style.size)
	local icon = marker.Icon
	if style.col then
		icon:SetTexture(MARKER_SHEET, nil, nil, "TRILINEAR")
		icon:SetTexCoord(SheetCoords(style))
	elseif icon.SetAtlas then
		icon:SetAtlas(QUEST_ARROW_ATLAS)
	else
		icon:SetTexture(QUEST_ICON)
		icon:SetTexCoord(0, 1, 0, 1)
	end
	marker.arrowStyle = style.key
	marker.style = "arrow"
end

local Secret = ns.Secret

local function IsSecretData(value)
	return Secret(value) or (type(value) == "table" and issecrettable and issecrettable(value))
end

-- Whether a QuestPlayer line of the tooltip names the player. In a group the game lists every member's objectives
-- under their name; Forever names are "first surname" (UnitName returns both).
local function IsOwnName(text)
	if type(text) ~= "string" or Secret(text) then
		return true
	end
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match("^%s*(.-)%s*$")
	local name, surname = UnitName("player")
	if type(name) ~= "string" or Secret(name) then
		return true
	end
	return text == name or (type(surname) == "string" and not Secret(surname) and text == name .. " " .. surname)
end

-- A quest of the tooltip still asks something of the player: it is in the own log and not complete there.
local function IsOwnOpenQuest(questID)
	if not questID or not C_QuestLog.GetLogIndexForQuestID then
		return true
	end
	return C_QuestLog.GetLogIndexForQuestID(questID) ~= nil and not C_QuestLog.IsComplete(questID)
end

-- The quest lines in tooltip data: "open" when one objective is not done (or has no count), "done" when
-- all of them are done (8/8), nil without quest lines; and the first open count, e.g. "3/8". Only the player's own
-- objectives count: those of group members and quests complete or missing in the own log are "done".
local function ScanTooltipData(data)
	if type(data) ~= "table" or IsSecretData(data) then
		return nil, nil
	end
	local lines = data.lines
	if type(lines) ~= "table" or IsSecretData(lines) then
		return nil, nil
	end
	local status, progress
	local skipQuest, otherPlayer = false, false
	for _, line in ipairs(lines) do
		if type(line) == "table" and not IsSecretData(line) and not Secret(line.type) then
			if line.type == Enum.TooltipDataLineType.QuestTitle then
				skipQuest = not IsOwnOpenQuest(ns.Number(line.id))
				otherPlayer = false
				if skipQuest and status ~= "open" then
					status = "done"
				end
			elseif line.type == Enum.TooltipDataLineType.QuestPlayer then
				otherPlayer = not IsOwnName(line.leftText)
			elseif line.type == Enum.TooltipDataLineType.QuestObjective and (skipQuest or otherPlayer) then
				if status ~= "open" then
					status = "done"
				end
			elseif line.type == Enum.TooltipDataLineType.QuestObjective then
				local open = not (not Secret(line.completed) and line.completed == true)
				local text = line.leftText
				if open and text and not Secret(text) then
					local have, need = text:match("(%d+)%s*/%s*(%d+)")
					if have then
						open = tonumber(have) < tonumber(need)
						if open and not progress then
							progress = ("%s/%s"):format(have, need)
						end
					end
				end
				if open then
					status = "open"
				elseif status ~= "open" then
					status = "done"
				end
			end
		end
	end
	return status, progress
end
Quests.ScanTooltipData = ScanTooltipData

local function QuestScan(unit, data)
	return ScanTooltipData(data or C_TooltipInfo.GetUnit(unit))
end

-- Open objectives of active quests that the creature serves, by the recordings of the loot windows: the item the
-- quest asks for dropped from this creature (shipped data and the player's own windows), or the creature itself is
-- to be killed. The game's own flag and tooltip miss some of them. { { title, text, have, need }, ... } or nil.
local lootSourcesModule

local function DropObjectives(guid)
	if not next(state) then
		return
	end
	local targets = ns.QuestData and ns.QuestData.targets
	if not targets then
		return
	end
	local kind, npcID = ns.GuidParts(guid)
	if kind ~= "Creature" or not npcID then
		return
	end
	lootSourcesModule = lootSourcesModule or ns:GetModule("LootSources")
	local key
	local found
	for questID in pairs(state) do
		local list = targets[questID]
		if list then
			local objectives
			for index, target in ipairs(list) do
				local targetKind, id = target[1], target[2]
				local matched = targetKind == "m" and id == npcID
				if not matched and targetKind == "i" then
					key = key or ("npc:" .. npcID)
					matched = lootSourcesModule.DropsFrom(id, key)
				end
				if matched then
					objectives = objectives or C_QuestLog.GetQuestObjectives(questID)
					local objective = objectives and objectives[index]
					if objective and not objective.finished then
						found = found or {}
						found[#found + 1] = { questID = questID, title = C_QuestLog.GetTitleForQuestID(questID), text = objective.text,
							have = objective.numFulfilled, need = objective.numRequired }
					end
				end
			end
		end
	end
	return found
end

-- Units of an active quest. The game's own flag misses some, for example
-- creatures whose drop a quest asks for; their tooltip still lists the objective.
-- Also returns tooltip progress and matched drop objectives so nameplates do not scan twice.
local function IsQuestUnit(unit, data)
	local related = C_QuestLog.UnitIsRelatedToActiveQuest(unit)
	if related and not Secret(related) then
		-- The game keeps the flag after the objective is done: the tooltip then lists it as finished (8/8).
		local status, progress = QuestScan(unit, data)
		return status ~= "done", progress or (status == "open" and "" or nil)
	end
	local isPlayer = UnitIsPlayer(unit)
	local canAttack = UnitCanAttack("player", unit)
	if Secret(related) or Secret(isPlayer) or isPlayer or Secret(canAttack) or not canAttack then
		return false
	end
	local status, progress = QuestScan(unit, data)
	if status == "open" then
		return true, progress or ""
	end
	if Quests.db.dropObjectives then
		local drops = DropObjectives(UnitGUID(unit))
		if drops then
			return true, nil, drops
		end
	end
	return false
end
Quests.IsQuestUnit = IsQuestUnit

local function UnitDropProgress(unit, drops)
	if not Quests.db.dropObjectives then
		return nil
	end
	drops = drops or DropObjectives(UnitGUID(unit))
	local first = drops and drops[1]
	return first and ns.Number(first.need, 0) > 1 and ("%d/%d"):format(ns.Number(first.have, 0), first.need) or nil
end
Quests.UnitDropProgress = UnitDropProgress

local function GetMarker(nameplate)
	local marker = markers[nameplate]
	if not marker then
		marker = CreateFrame("Frame", nil, nameplate)
		marker:SetSize(16, 16)
		marker:SetPoint("LEFT", nameplate, "RIGHT", -2, 0)
		marker.Icon = marker:CreateTexture(nil, "OVERLAY")
		marker.Icon:SetAllPoints()
		marker.Icon:SetTexture(QUEST_ICON)
		marker.Text = marker:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
		marker.Text:SetPoint("LEFT", marker, "RIGHT", 1, 0)
		markers[nameplate] = marker
	end
	return marker
end

-- Vertically centred on the health bar, right of the level box if shown;
-- or the chosen quest enemy symbol above the unit when in arrow mode.
local function PlaceMarker(marker, nameplate, arrowMode, hiddenPlate)
	local unitFrame = nameplate.UnitFrame
	local health = unitFrame and unitFrame.HealthBarsContainer
	marker:ClearAllPoints()
	if arrowMode then
		local style = MarkerStyle(Quests.db.questMobArrowStyle)
		if marker.style ~= "arrow" or marker.arrowStyle ~= style.key then
			ApplyArrowStyle(marker, style)
		end
		SetMarkerMotion(marker, style)
		if hiddenPlate or not health then
			marker:SetPoint("BOTTOM", nameplate, "CENTER", 0, 2)
		else
			marker:SetPoint("BOTTOM", health, "TOP", 0, 4)
		end
		return
	end
	if marker.style ~= "icon" then
		SetMarkerMotion(marker, nil)
		marker:SetSize(16, 16)
		marker.Icon:SetTexture(QUEST_ICON)
		marker.Icon:SetTexCoord(0, 1, 0, 1)
		marker.style = "icon"
		marker.arrowStyle = nil
	end
	if not health then
		marker:SetPoint("LEFT", nameplate, "RIGHT", -2, 0)
		return
	end
	local level = unitFrame.PlayerLevelDiffFrame
	local offset = 3
	if level and level:IsShown() then
		offset = offset + ns.Number(level:GetWidth(), 0)
	end
	marker:SetPoint("LEFT", health, "RIGHT", offset, 0)
end

local function ObjectiveText(text)
	if type(text) == "string" and not Secret(text) then
		return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%s*%-%s+", ""):match("^%s*(.-)%s*$"))
	end
end

-- The tooltip of a unit lists the objectives the game left out (quest title and the objective line).
local function OnUnitTooltip(tooltip, data)
	if not Quests.db.dropObjectives or tooltip:IsForbidden() or tooltip ~= GameTooltip or Secret(data) or not data then
		return
	end
	local drops = DropObjectives(data.guid)
	if not drops then
		return
	end
	local shown, questID, lastQuestID = {}
	-- Reuse the native quest heading when nothing else has been appended below it.
	local lastLine = tooltip:NumLines()
	for _, line in ipairs(data.lines or {}) do
		if line.type == Enum.TooltipDataLineType.QuestTitle then
			questID = ns.Number(line.id)
			if questID then
				shown[questID] = shown[questID] or {}
			end
		elseif line.type == Enum.TooltipDataLineType.QuestObjective and questID then
			local text = ObjectiveText(line.leftText)
			if text then
				shown[questID][text] = true
			end
		end
		if (line.type == Enum.TooltipDataLineType.QuestTitle or line.type == Enum.TooltipDataLineType.QuestObjective)
			and ns.Number(line.lineIndex) == lastLine then
			lastQuestID = questID
		end
	end
	local added = false
	for _, entry in ipairs(drops) do
		local text = ObjectiveText(entry.text)
		local objectives = shown[entry.questID]
		if text and type(entry.title) == "string" and not Secret(entry.title) and (not objectives or not objectives[text]) then
			if lastQuestID ~= entry.questID then
				tooltip:AddLine(entry.title, 1, 0.82, 0)
				lastQuestID = entry.questID
			end
			tooltip:AddLine("- " .. entry.text, 1, 1, 1)
			added = true
		end
	end
	if added then
		tooltip:Show()
	end
end

-- RP nameplate names can keep quest marks off nameplates; the enemy arrow keeps its own option.
function Quests.RoleplayHidesPlateIcons()
	local rp = ns:GetModule("Roleplay")
	local db = rp and rp.db
	return db and db.enabled and db.unknownNames and db.hideQuestPlateIcons and true or false
end

local function UpdateNameplate(unit)
	local nameplate = C_NamePlate.GetNamePlateForUnit(unit)
	if not nameplate or nameplate:IsForbidden() then
		return
	end
	P.UpdateDungeonOfferPlate(nameplate, unit)
	local canAttack = UnitCanAttack and UnitCanAttack("player", unit)
	local isEnemy = not Secret(canAttack) and canAttack or false
	local hiddenPlate = (ns.IsPlateHidden and ns.IsPlateHidden(nameplate))
		or (isEnemy and ns.AreEnemyPlatesHidden and ns.AreEnemyPlatesHidden())
		or false
	local textPlate = nameplate.UnitFrame and ns.IsTextNameplateUnitFrame
		and ns.IsTextNameplateUnitFrame(nameplate.UnitFrame) or false
	local arrowMode = Quests.db.questMobArrow and isEnemy and (hiddenPlate or textPlate or not Quests.db.nameplateIcons)
	local wantMarker = arrowMode or (not hiddenPlate and Quests.db.nameplateIcons and not Quests.RoleplayHidesPlateIcons())
	local isQuest, progress, drops
	if wantMarker then
		isQuest, progress, drops = IsQuestUnit(unit)
	end
	if isQuest then
		local marker = GetMarker(nameplate)
		PlaceMarker(marker, nameplate, arrowMode, hiddenPlate or textPlate)
		if arrowMode then
			marker.Text:SetText("")
		else
			if not progress then
				progress = UnitDropProgress(unit, drops)
			end
			marker.Text:SetText(progress or "")
		end
		marker:Show()
	elseif markers[nameplate] then
		markers[nameplate]:Hide()
	end
end

local nameplatesPending = false

function Quests:QueueNameplateRefresh()
	if nameplatesPending or (not self.db.nameplateIcons and not self.db.questMobArrow and not self.db.dungeonOfferIcons and not next(markers)) then
		return
	end
	nameplatesPending = true
	ns.After("Quests: refresh nameplates", 0, function()
		nameplatesPending = false
		Quests:RefreshNameplates()
	end)
end

function Quests:RefreshNameplates()
	for _, nameplate in ipairs(C_NamePlate.GetNamePlates() or {}) do
		local unit = nameplate.unitToken or (nameplate.UnitFrame and nameplate.UnitFrame.unit)
		if unit then
			UpdateNameplate(unit)
		elseif not nameplate:IsForbidden() then
			P.UpdateDungeonOfferPlate(nameplate)
			if markers[nameplate] then markers[nameplate]:Hide() end
		end
	end
end

---------------------------------------------------------------------------
-- Extra button for the usable quest item of the nearest quest
---------------------------------------------------------------------------
local ITEM_INTERVAL = 0.5
local ITEM_MAX_DIST_SQ = 150 * 150 -- yards²: show when the quest area is this close
-- A target in item range only checks the distance, not whether the target
-- belongs to the quest: count it only near the quest area.
local ITEM_TARGET_DIST_SQ = 500 * 500
local itemButton, itemTicker
local activeItemIndex = nil
local questItemsDirty = true
local PLACEHOLDER_ICON = 134400

_G["BINDING_NAME_CLICK ForeverPlusQuestItemButton:LeftButton"] = L.QUESTS_ITEM_BINDING

-- Index of the quest log entry whose item should be shown, or nil, plus whether any quest has a special item.
local function PickQuestItem()
	local best, bestDist
	local hasAny = false
	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local link, _, _, showWhenComplete = GetQuestLogSpecialItemInfo(index)
		local info = link and C_QuestLog.GetInfo(index)
		if info and info.questID and (showWhenComplete or not C_QuestLog.IsComplete(info.questID)) then
			hasAny = true
			local distSq, onContinent = C_QuestLog.GetDistanceSqToQuest(info.questID)
			if onContinent == false then
				distSq = nil
			end
			if distSq and distSq <= ITEM_TARGET_DIST_SQ and IsQuestLogSpecialItemInRange(index) == 1 then
				return index, true
			end
			if distSq and distSq <= ITEM_MAX_DIST_SQ and (not bestDist or distSq < bestDist) then
				best, bestDist = index, distSq
			end
		end
	end
	return best, hasAny
end

-- The button is a secure action button: using quest items is reserved for
-- secure code. Item and visibility can only change out of combat.
local function UpdateItemButton()
	local button = itemButton
	local inCombat = InCombatLockdown()
	local index = activeItemIndex
	if not inCombat then
		if not questItemsDirty and not index and not ns:IsEditModeActive() and not button:IsShown() then
			return
		end
		local hasAny
		if Quests.db.itemButton then
			index, hasAny = PickQuestItem()
		else
			index, hasAny = nil, false
		end
		questItemsDirty = hasAny
		activeItemIndex = index
		button.questLogIndex = index
		local link = index and GetQuestLogSpecialItemInfo(index)
		local itemID = link and link:match("item:(%d+)")
		local attr = itemID and ("item:" .. itemID) or nil
		if button.fpItemAttr ~= attr then
			button.fpItemAttr = attr
			button:SetAttribute("item", attr)
		end
	end
	if not index then
		if inCombat then
			return
		end
		if Quests.db.itemButton and ns:IsEditModeActive() then
			ns.FrameActionButton(button)
			if button.fpTexture ~= PLACEHOLDER_ICON then
				button.fpTexture = PLACEHOLDER_ICON
				button.icon:SetTexture(PLACEHOLDER_ICON)
			end
			if button.fpCount ~= "" then
				button.fpCount = ""
				button.Count:SetText("")
			end
			if not button:IsShown() then
				button:Show()
			end
		elseif button:IsShown() then
			button:Hide()
		end
		return
	end
	-- The frame needs a refresh when shown: the icon gets its size late,
	-- and the client can show the template's own frame art again.
	ns.FrameActionButton(button)
	local _, texture, charges = GetQuestLogSpecialItemInfo(index)
	if button.fpTexture ~= texture then
		button.fpTexture = texture
		button.icon:SetTexture(texture)
	end
	local countText = charges and charges > 1 and charges or ""
	if button.fpCount ~= countText then
		button.fpCount = countText
		button.Count:SetText(countText)
	end
	local start, duration, enable = GetQuestLogSpecialItemCooldown(index)
	if start and (button.fpCdStart ~= start or button.fpCdDur ~= duration or button.fpCdEn ~= enable) then
		button.fpCdStart, button.fpCdDur, button.fpCdEn = start, duration, enable
		CooldownFrame_Set(button.cooldown, start, duration, enable)
	end
	-- Red while the target is out of range.
	local outOfRange = IsQuestLogSpecialItemInRange(index) == 0
	if button.fpOutOfRange ~= outOfRange then
		button.fpOutOfRange = outOfRange
		if outOfRange then
			button.icon:SetVertexColor(1, 0.3, 0.3)
		else
			button.icon:SetVertexColor(1, 1, 1)
		end
	end
	if not inCombat and not button:IsShown() then
		button:Show()
	end
end

local function CreateItemButton()
	local button = CreateFrame("Button", "ForeverPlusQuestItemButton", UIParent, "ActionButtonTemplate, SecureActionButtonTemplate")
	button:SetSize(40, 40)
	button:RegisterForClicks("AnyUp", "AnyDown")
	button:SetAttribute("type", "item")
	button:SetScript("OnEnter", function(self)
		if self.questLogIndex then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetQuestLogSpecialItem(self.questLogIndex)
		end
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	button:Hide()
	ns.FrameActionButton(button)
	itemButton = button
	ns:RegisterEditFrame(button, "QuestItem", L.QUESTS_ITEM_BUTTON, { "CENTER", UIParent, "CENTER", 0, -180 }, UpdateItemButton)
end

function Quests:RefreshItemWatch()
	questItemsDirty = true
end

function Quests:UpdateItemTicker()
	-- The button is a protected frame.
	if InCombatLockdown() then
		ns.RunOutOfCombat(function()
			Quests:UpdateItemTicker()
		end)
		return
	end
	questItemsDirty = true
	if self.db.itemButton then
		if not itemButton then
			CreateItemButton()
		end
		itemTicker = itemTicker or ns.NewTicker("Quests: UpdateItemButton", ITEM_INTERVAL, UpdateItemButton)
		UpdateItemButton()
	else
		if itemTicker then
			itemTicker:Cancel()
			itemTicker = nil
		end
		if itemButton then
			itemButton:Hide()
		end
	end
end

-- For the Quests*.lua files loaded after this one.
P.OnUnitTooltip = OnUnitTooltip
P.Play = Play
P.QueueScan = QueueScan
P.UpdateNameplate = UpdateNameplate
P.addonName = addonName
P.markers = markers
