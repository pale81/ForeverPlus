local _, ns = ...
local L = ns.L
local Roleplay = ns:GetModule("Roleplay")
local Names = {}
Roleplay.Names = Names

local overlays = setmetatable({}, { __mode = "k" })
local active, platesByUnit = {}, {}
local enabled = false
local hooked, refreshQueued
local appliedNativeNameCVars = {}
local nativeNameCVars = {
	"UnitNamePlayerGuild", "UnitNameGuildTitle", "UnitNameFriendlyMinionName", "UnitNameEnemyMinionName",
	"UnitNameFriendlyPetName", "UnitNameEnemyPetName", "UnitNameFriendlyGuardianName", "UnitNameEnemyGuardianName",
	"UnitNameFriendlyTotemName", "UnitNameEnemyTotemName",
	"UnitNameFocused", "UnitNameNPC", "UnitNameInteractiveNPC", "UnitNameFriendlySpecialNPCName",
	"UnitNameHostleNPC", "UnitNameNonCombatCreatureName",
}

local function Text(value)
	if type(value) == "string" and not ns.Secret(value) and value ~= "" then return value end
end

local function NpcID(guid)
	local kind, id = ns.GuidParts(guid)
	if kind == "Creature" or kind == "Vehicle" then return id end
end

local function Yes(value)
	return not ns.Secret(value) and value == true
end

local function CanRead(region)
	if ns.Secret(region) or not region then return false end
	local forbidden = region:IsForbidden()
	return not ns.Secret(forbidden) and not forbidden
end

local function IsKnownPlayer(unit, guid)
	if Yes(UnitInParty(unit)) or ns.Number(UnitInRaid(unit), 0) > 0 or Yes(UnitIsInMyGuild(unit)) then return true end
	if C_FriendList and type(C_FriendList.IsFriend) == "function" and Yes(C_FriendList.IsFriend(guid)) then return true end
	if C_RecentAllies and type(C_RecentAllies.IsRecentAllyByGUID) == "function"
		and Yes(C_RecentAllies.IsRecentAllyByGUID(guid)) then return true end
	if C_BattleNet and type(C_BattleNet.GetAccountInfoByGUID) == "function" then
		local account = C_BattleNet.GetAccountInfoByGUID(guid)
		if not ns.Secret(account) and type(account) == "table" and Yes(account.isFriend) then return true end
	end
	local notes = ns:GetModule("PlayerNotes")
	return notes.GetMark(notes.Get(notes.UnitKey(unit))) ~= nil
end

local function RaceLabel(unit, npcID)
	local _, _, race = UnitRace(unit)
	local sex = ns.Number(UnitSex(unit))
	race = ns.Number(race)
	local labels = L.RP_UNKNOWN_RACES[race]
	if labels and (sex == 2 or sex == 3) then return labels[sex - 1] end
	-- NPCs often have no UnitRace. The client model data covers unambiguous appearances.
	local appearance = ns.RoleplayNpcRaces[npcID]
	if appearance then
		labels = L.RP_UNKNOWN_RACES[math.floor(appearance / 10)]
		local index = appearance % 10
		if index == 0 and (sex == 2 or sex == 3) then index = sex - 1 end
		return labels and labels[index]
	end
end

local function InnkeeperLabel(unit, npcID)
	local sex = ns.Number(UnitSex(unit))
	local index = (sex == 2 or sex == 3) and sex - 1
	if not index then
		local appearance = ns.RoleplayNpcRaces[npcID]
		index = appearance and appearance % 10
	end
	return L.RP_UNKNOWN_INNKEEPER[index] or L.RP_UNKNOWN_INNKEEPER[1]
end

-- Shipped innkeepers plus those the player found (Modules/Innkeepers.lua).
local function IsInnkeeper(id)
	local found = ns.db.innkeepers
	return ns.RoleplayInnkeeperNPCs[id] or (type(found) == "table" and found[id] ~= nil)
end

local function IsOwnCompanion(unit, guid, owner)
	local player = Text(UnitGUID("player"))
	return (owner and owner == player) or (guid and guid == Text(UnitGUID("pet"))) or (unit and Yes(UnitIsUnit(unit, "pet")))
end

local function CreatureLabel(unit, fallback)
	local _, typeID = UnitCreatureType(unit)
	return L.RP_UNKNOWN_CREATURE_TYPES[ns.Number(typeID)] or fallback
end

function Names.GetLabel(unit)
	if not enabled or not Text(unit) then return end
	local guid = Text(UnitGUID(unit))
	if not guid then return end
	local player = UnitIsPlayer(unit)
	if ns.Secret(player) then return end
	if player then
		local own = UnitIsUnit(unit, "player")
		if ns.Secret(own) or own or IsKnownPlayer(unit, guid) then return end
		return RaceLabel(unit) or L.RP_UNKNOWN_PERSON
	end
	local kind, id = ns.GuidParts(guid)
	if kind ~= "Creature" and kind ~= "Vehicle" and kind ~= "Pet" then return end
	local owner = Text(UnitOwnerGUID(unit))
	if kind == "Pet" or (owner and owner:match("^Player%-")) or Yes(UnitIsOtherPlayersPet(unit)) then
		if IsOwnCompanion(unit, guid, owner) then return end
		return CreatureLabel(unit, L.RP_UNKNOWN_MINION)
	end
	if not id then return end
	if Roleplay.cdb.defeatedNpcs[id] or (Roleplay.db.revealNpcNamesOnTalk and Roleplay.cdb.metNpcs[id]) then
		return nil, true
	end
	if ns.RoleplayGuardNPCs[id] then return L.RP_UNKNOWN_GUARD end
	if IsInnkeeper(id) then return InnkeeperLabel(unit, id) end
	local hostile = UnitCanAttack("player", unit)
	if ns.Secret(hostile) then return end
	if not hostile then
		local enemy = UnitIsEnemy("player", unit)
		if ns.Secret(enemy) then return end
		local label = not enemy and RaceLabel(unit, id)
		if label then return label end
	end
	return CreatureLabel(unit, L.RP_UNKNOWN_CREATURE)
end

ns.RoleplayUnitLabel = Names.GetLabel

local function IsPlainTable(value)
	return type(value) == "table" and not ns.Secret(value) and not (issecrettable and issecrettable(value))
end

local function TooltipUnitData(tooltip)
	if not enabled or tooltip ~= GameTooltip or not CanRead(tooltip) then return end
	local info = tooltip:GetProcessingTooltipInfo()
	local data = IsPlainTable(info) and info.tooltipData
	if IsPlainTable(data) and ns.Number(data.type) == Enum.TooltipDataType.Unit then return data end
end

local function HideOwnerLine(tooltip)
	local data = TooltipUnitData(tooltip)
	if not data then return end
	local guid = Text(data.guid)
	local unit = guid and Text(UnitTokenFromGUID(guid))
	local owner = unit and Text(UnitOwnerGUID(unit))
	return not IsOwnCompanion(unit, guid, owner)
end

local function HideGuildLine(tooltip, line)
	if not enabled or tooltip ~= GameTooltip or not CanRead(tooltip) or ns.Number(tooltip:NumLines()) ~= 1
		or not IsPlainTable(line) then return end
	local data = TooltipUnitData(tooltip)
	if not data then return end
	local guid = Text(data.guid)
	if not guid or not guid:match("^Player%-") then return end
	local left = Text(line.leftText)
	if not left then return end
	left = left:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	if left:match("^<[^<>]+>") then return true end
	local unit = Text(UnitTokenFromGUID(guid))
	return unit and left == Text(GetGuildInfo(unit))
end

local function SyncNativeNames(on)
	if on then
		for _, cvar in ipairs(nativeNameCVars) do
			local current = Text(GetCVar(cvar))
			if current then
				C_CVar.SetTempCVar(cvar, "0")
				appliedNativeNameCVars[cvar] = true
			end
		end
	else
		for cvar in pairs(appliedNativeNameCVars) do
			C_CVar.RemoveTempCVar(cvar)
			appliedNativeNameCVars[cvar] = nil
		end
	end
end

local function Restore(frame)
	local state = active[frame]
	if not state then return end
	local native = state.native
	if CanRead(native) and ns.Number(native:GetAlpha()) == 0 then
		native:SetAlpha(state.alpha)
	end
	state.overlay:Hide()
	if platesByUnit[state.unit] == frame then platesByUnit[state.unit] = nil end
	active[frame] = nil
end

local function ShouldDrawLabel(frame, unit, native)
	if not CanRead(native) then return false end
	local shown = native:IsShown()
	if ns.Secret(shown) or shown or unit == "target" then return Yes(shown) end
	-- The native focus-name CVar also controls the label on a selected nameplate.
	local options = frame.optionTable
	local widgetsOnly = frame.widgetsOnlyMode
	return IsPlainTable(options) and Yes(options.displayName) and Yes(options.displayNameWhenSelected)
		and not ns.Secret(widgetsOnly) and not widgetsOnly and Yes(UnitIsUnit(unit, "target"))
end

local function Repaint(frame, unit, native)
	local label
	if ShouldDrawLabel(frame, unit, native) then
		local description, knownNpc = Names.GetLabel(unit)
		label = description or (knownNpc and not Yes(native:IsShown()) and Text(UnitName(unit)))
	end
	if not label then
		Restore(frame)
		return
	end
	local state = active[frame]
	if state and (state.unit ~= unit or state.native ~= native) then
		Restore(frame)
		state = nil
	end
	if not state then
		local alpha = ns.Number(native:GetAlpha())
		if not alpha or alpha == 0 then return end
		local overlay = overlays[native]
		if not overlay then
			overlay = native:GetParent():CreateFontString(nil, "OVERLAY")
			overlay:SetWordWrap(false)
			overlays[native] = overlay
		end
		state = { overlay = overlay, native = native, alpha = alpha, unit = unit }
		active[frame] = state
		if unit ~= "target" then platesByUnit[unit] = frame end
	end
	local overlay = state.overlay
	-- A centered name above the bar is anchored by a single point and has its own natural width.
	local point = (unit ~= "target" and ns.Number(native:GetNumPoints()) == 1 and Text(native:GetPoint(1))) or false
	if state.point ~= point then
		state.point = point
		overlay:ClearAllPoints()
		if point then
			overlay:SetPoint(point, native, point)
		else
			overlay:SetAllPoints(native)
		end
	end
	local font = native:GetFontObject()
	if state.font ~= font then
		state.font = font
		state.height, state.justifyH, state.justifyV = nil, nil, nil
		state.tr, state.vr, state.overlayAlpha = nil, nil, nil
		overlay:SetFontObject(font)
	end
	local height = ns.Number(native:GetLineHeight())
	if height and height > 0 and state.height ~= height then
		state.height = height
		overlay:SetTextHeight(height)
	end
	local justifyH = native:GetJustifyH()
	if state.justifyH ~= justifyH then
		state.justifyH = justifyH
		overlay:SetJustifyH(justifyH)
	end
	local justifyV = native:GetJustifyV()
	if state.justifyV ~= justifyV then
		state.justifyV = justifyV
		overlay:SetJustifyV(justifyV)
	end
	-- Native alpha is forced to 0 below and leaks into GetTextColor/GetVertexColor alpha; copy RGB only.
	local tr, tg, tb = native:GetTextColor()
	if ns.Secret(tr) or ns.Secret(tg) or ns.Secret(tb) then
		state.tr, state.tg, state.tb, state.overlayAlpha = nil, nil, nil, nil
		overlay:SetTextColor(tr, tg, tb)
	elseif tr ~= nil and (tr ~= state.tr or tg ~= state.tg or tb ~= state.tb) then
		state.tr, state.tg, state.tb, state.overlayAlpha = tr, tg, tb, nil
		overlay:SetTextColor(tr, tg, tb)
	end
	local vr, vg, vb = native:GetVertexColor()
	if ns.Secret(vr) or ns.Secret(vg) or ns.Secret(vb) then
		state.vr, state.vg, state.vb, state.overlayAlpha = nil, nil, nil, nil
		overlay:SetVertexColor(vr, vg, vb)
	elseif vr ~= nil and (vr ~= state.vr or vg ~= state.vg or vb ~= state.vb) then
		state.vr, state.vg, state.vb, state.overlayAlpha = vr, vg, vb, nil
		overlay:SetVertexColor(vr, vg, vb)
	end
	if state.overlayAlpha ~= state.alpha then
		state.overlayAlpha = state.alpha
		overlay:SetAlpha(state.alpha)
	end
	if state.label ~= label then
		state.label = label
		overlay:SetText(label)
	end
	if not state.shown then
		state.shown = true
		overlay:Show()
	end
	if ns.Number(native:GetAlpha()) ~= 0 then
		native:SetAlpha(0)
	end
end

local function RepaintTarget()
	local frame = TargetFrame
	if not CanRead(frame) then return end
	-- Camelot places the displayed name above the health bar in TargetFrameContentMain.
	local content = frame.TargetFrameContent
	local main = CanRead(content) and content.TargetFrameContentMain
	local native = CanRead(main) and main.Name
	Repaint(frame, "target", native or frame.name)
end

local function OnUnitFrameUpdate(frame)
	if enabled and frame == TargetFrame then RepaintTarget() end
end

local function OnCompactName(frame)
	if not enabled or not CanRead(frame) then return end
	if ns.IsTextNameplateUnitFrame and ns.IsTextNameplateUnitFrame(frame) then return end
	local unit = Text(frame.unit)
	if unit and unit:match("^nameplate%d+$") then Repaint(frame, unit, frame.name) end
end
ns.RoleplayRepaintPlate = OnCompactName

local function OnPlateRemoved(_, _, unit)
	if Text(unit) then Restore(platesByUnit[unit]) end
end

local function Refresh()
	if enabled then
		RepaintTarget()
		for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
			if CanRead(plate) then OnCompactName(plate.UnitFrame) end
		end
	else
		for frame in pairs(active) do Restore(frame) end
	end
	local qol = ns:GetModule("QoL")
	qol.RefreshRoleplayTextPlates()
	ns:GetModule("Tooltip").RefreshRoleplayHover()
	ns.RefreshGameTooltip()
end

function Names.QueueRefresh()
	if not enabled or refreshQueued then return end
	refreshQueued = true
	ns.NextFrame("Roleplay: refresh names", function()
		refreshQueued = false
		if enabled then Refresh() end
	end)
end

local function Remember(entries, id)
	if id and not entries[id] then
		entries[id] = true
		Names.QueueRefresh()
	end
end

local function OnConversation()
	Remember(Roleplay.cdb.metNpcs, NpcID(UnitGUID("npc")))
end

local function IsInteracting(kind)
	local interaction = Enum.PlayerInteractionType[kind]
	return interaction and Yes(C_PlayerInteractionManager.IsInteractingWithNpcOfType(interaction))
end

local function OnQuestConversation(_, event, itemID)
	if event == "QUEST_DETAIL" and (ns.Secret(itemID) or ns.Number(itemID, 0) > 0) then return end
	local guid = UnitGUID("questnpc")
	if ns.Secret(guid) then return end
	if guid then
		Remember(Roleplay.cdb.metNpcs, NpcID(guid))
	elseif IsInteracting("QuestGiver") then
		OnConversation()
	end
end

local serviceTypes = {
	MERCHANT_SHOW = "Merchant", TRAINER_SHOW = "Trainer", TAXIMAP_OPENED = "TaxiNode",
	BANKFRAME_OPENED = "Banker", AUCTION_HOUSE_SHOW = "Auctioneer", PET_STABLE_SHOW = "StableMaster",
}

local function OnService(_, event)
	if IsInteracting(serviceTypes[event]) then OnConversation() end
end

local function OnKill(_, _, attacker, target)
	attacker = Text(attacker)
	if not attacker then return end
	if attacker == Text(UnitGUID("player")) or attacker == Text(UnitGUID("pet")) then
		Remember(Roleplay.cdb.defeatedNpcs, NpcID(target))
	end
end

local listeners = {
	PARTY_KILL = OnKill,
	PLAYER_LOGOUT = function() SyncNativeNames(false) end,
	GOSSIP_SHOW = OnConversation, QUEST_GREETING = OnQuestConversation, QUEST_DETAIL = OnQuestConversation,
	QUEST_PROGRESS = OnQuestConversation, QUEST_COMPLETE = OnQuestConversation,
	NAME_PLATE_UNIT_REMOVED = OnPlateRemoved,
	PLAYER_TARGET_CHANGED = RepaintTarget,
	UNIT_NAME_UPDATE = function(_, _, unit)
		unit = Text(unit)
		if unit and (unit == "target" or Yes(UnitIsUnit(unit, "target"))) then RepaintTarget() end
	end,
	UNIT_FACTION = function(_, _, unit)
		unit = Text(unit)
		if unit == "target" or unit == "player" then RepaintTarget() end
	end,
	PLAYER_ENTERING_WORLD = Names.QueueRefresh, PLAYER_REGEN_ENABLED = Names.QueueRefresh,
	GROUP_ROSTER_UPDATE = Names.QueueRefresh,
	PLAYER_GUILD_UPDATE = Names.QueueRefresh, GUILD_ROSTER_UPDATE = Names.QueueRefresh,
	FRIENDLIST_UPDATE = Names.QueueRefresh, BN_FRIEND_INFO_CHANGED = Names.QueueRefresh,
	BN_FRIEND_LIST_SIZE_CHANGED = Names.QueueRefresh, BN_FRIEND_ACCOUNT_ONLINE = Names.QueueRefresh,
	BN_FRIEND_ACCOUNT_OFFLINE = Names.QueueRefresh,
	RECENT_ALLIES_CACHE_UPDATE = Names.QueueRefresh, RECENT_ALLIES_DATA_READY = Names.QueueRefresh,
}

for event in pairs(serviceTypes) do listeners[event] = OnService end

function Names.Apply()
	local on = Roleplay.db.enabled and Roleplay.db.unknownNames
	if enabled == on then return end
	enabled = on
	if enabled and not hooked then
		hooked = true
		hooksecurefunc("UnitFrame_Update", ns.Measured("Roleplay: target label", OnUnitFrameUpdate))
		hooksecurefunc("CompactUnitFrame_UpdateName", ns.Measured("Roleplay: nameplate label", OnCompactName))
		local lines = Enum.TooltipDataLineType
		TooltipDataProcessor.AddLinePreCall(lines.UnitOwner, ns.MeasuredReturn("Roleplay: hide tooltip owner", HideOwnerLine))
		local guild = ns.MeasuredReturn("Roleplay: hide tooltip guild", HideGuildLine)
		TooltipDataProcessor.AddLinePreCall(lines.None, guild)
		TooltipDataProcessor.AddLinePreCall(lines.UnitType, guild)
	end
	for event, handler in pairs(listeners) do
		if enabled then ns:RegisterEvent(event, Names, handler) else ns:UnregisterEvent(event, Names) end
	end
	if enabled and C_RecentAllies and type(C_RecentAllies.TryRequestRecentAlliesData) == "function"
		and Yes(C_RecentAllies.IsSystemEnabled()) and not Yes(C_RecentAllies.IsRecentAllyDataReady()) then
		pcall(C_RecentAllies.TryRequestRecentAlliesData)
	end
	SyncNativeNames(enabled)
	Refresh()
end
