-- Innkeepers: the client has no list of who can set the hearthstone. When an
-- NPC offers it (a gossip option with the binder icon) or the player binds
-- there (CONFIRM_BINDER; the innkeeper is the unit "npc") the NPC and the
-- player's position are remembered; the world map shows them with the inns.
-- /fp gasthäuser export shows the list as text to pass on so it can ship
-- with a later update (Data/Inns.lua).
-- Optionally the "Make this inn your home?" dialog is confirmed at once.
local _, ns = ...
local L = ns.L

local Innkeepers = ns:NewModule("Innkeepers", {
	title = L.INNS_TITLE,
	order = 11.7,
	defaults = {
		record = true,
		autoBind = true,
		rumors = true,
	},
})

-- NPC ID of a creature GUID ("Creature-0-realm-instance-zone-npcID-spawn").
function Innkeepers.NpcID(guid)
	local kind, id = ns.GuidParts(guid)
	return kind == "Creature" and id or nil
end

local function PlayerPosition()
	local mapID = ns.Number(C_Map.GetBestMapForUnit("player"))
	local position = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	if not position then
		return
	end
	local x, y = position:GetXY()
	x, y = ns.Number(x), ns.Number(y)
	if x and y and (x ~= 0 or y ~= 0) then
		return mapID, x * 100, y * 100
	end
end

local BINDER_ICON = 132052 -- icon of "Make this inn your home"

local function Record()
	local id = Innkeepers.NpcID(UnitGUID("npc"))
	local mapID, x, y = PlayerPosition()
	if not (id and mapID) then
		return
	end
	local faction = UnitFactionGroup("player")
	local team = faction == "Alliance" and "A" or faction == "Horde" and "H" or "N"
	local known = ns.db.innkeepers[id]
	if known then
		-- Another faction meeting the same NPC makes it neutral; the first position stays.
		known[5] = known[5] ~= team and "N" or known[5]
		return
	end
	local name = UnitName("npc")
	ns.db.innkeepers[id] = { type(name) == "string" and not ns.Secret(name) and name or "?",
		mapID, tonumber(("%.1f"):format(x)), tonumber(("%.1f"):format(y)), team }
	ns.MapSymbols.Refresh()
end

local function HasBinderOption()
	for _, option in ipairs(C_GossipInfo.GetOptions() or {}) do
		if ns.Number(option.icon) == BINDER_ICON then
			return true
		end
	end
	return false
end

local function OnGossipShow()
	local binder = HasBinderOption()
	if binder and Innkeepers.db.record then
		Record()
	end
	if Innkeepers.db.rumors then
		Innkeepers.OnRumorGossip(binder)
	end
end

-- Same calls as the dialog's OnAccept (Blizzard_StaticPopup_Game, CONFIRM_BINDER);
-- the dialog may be shown after this handler, so it is hidden a frame later.
local function OnConfirmBinder()
	if Innkeepers.db.record then
		Record()
	end
	if Innkeepers.db.autoBind then
		C_PlayerInteractionManager.ConfirmationInteraction(Enum.PlayerInteractionType.Binder)
		C_PlayerInteractionManager.ClearInteraction(Enum.PlayerInteractionType.Binder)
		ns.After("Innkeepers: HidePopup (timer)", 0, function()
			StaticPopup_Hide("CONFIRM_BINDER")
		end)
	end
end

Innkeepers.Record = Record
Innkeepers.OnGossipShow = OnGossipShow
Innkeepers.OnConfirmBinder = OnConfirmBinder

function Innkeepers.ExportText(list)
	local lines = { ns.ExportTag("inns"), L.INNS_EXPORT_HEADER }
	local ids = {}
	for id in pairs(list) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local inn = list[id]
		lines[#lines + 1] = ("{ %d, %d, %.1f, %.1f, %q, %q },"):format(id, inn[2], inn[3], inn[4], inn[5], inn[1])
	end
	return table.concat(lines, "\n")
end

ns.AddDataSection(function()
	return next(ns.db.innkeepers) ~= nil and Innkeepers.ExportText(ns.db.innkeepers) or nil
end, function()
	ns.db.innkeepers = {}
end)

-- /fp gasthäuser [export|löschen]
function Innkeepers.Command(msg)
	if msg:find("export", 1, true) then
		ns:GetModule("DataCapture").Export()
	elseif msg:find("l\195\182sch", 1, true) or msg:find("clear", 1, true) then
		ns.db.innkeepers = {}
		ns.PrintAlways(L.INNS_CLEARED)
		ns.MapSymbols.Refresh()
	else
		local count = 0
		for _ in pairs(ns.db.innkeepers) do
			count = count + 1
		end
		ns.PrintAlways(L.INNS_STATUS, count)
	end
end

function Innkeepers:Apply()
	self:ToggleEvent("GOSSIP_SHOW", self.db.record or self.db.rumors, OnGossipShow)
	self.ApplyRumors()
	self:ToggleEvent("CONFIRM_BINDER", self.db.record or self.db.autoBind, OnConfirmBinder)
end

function Innkeepers:OnInitialize()
	ns.db.innkeepers = ns.db.innkeepers or {}
end

function Innkeepers:OnLogin()
	self:Apply()
end

function Innkeepers:OnOptionChanged()
	self:Apply()
end

Innkeepers.options = {
	{ key = "rumors", type = "toggle", name = L.INNS_RUMORS, desc = L.INNS_RUMORS_DESC },
	{ key = "record", type = "toggle", name = L.INNS_RECORD, desc = L.INNS_RECORD_DESC },
	{ key = "autoBind", type = "toggle", name = L.INNS_AUTO_BIND, desc = L.INNS_AUTO_BIND_DESC },
}
