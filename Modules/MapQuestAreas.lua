-- Blizzard's blue quest areas around the round quest symbols, on the world map and the
-- minimap: one switch (WorldMap option "questAreas") shows or hides them. The symbols stay.
-- World map: Blizzard's single QuestBlobPinTemplate pin draws the area in Refresh; a hook
-- clears it again. Minimap: the client draws the area itself, only its alpha can be set.
local _, ns = ...
local L = ns.L

local QuestAreas = {}
ns.MapQuestAreas = QuestAreas

local BLOB_TEMPLATE = "QuestBlobPinTemplate"
-- The client has no getters for these. Before the first switch-off they stay untouched;
-- switching back on sets full alpha (assumed default, a /reload restores the client's own).
-- Measured in game (Forever 1.60): the Quest and Task alphas alone left the minimap area
-- visible, it only went away once the Arch alphas were 0 as well.
local MINIMAP_SETTERS = {
	"SetQuestBlobInsideAlpha", "SetQuestBlobOutsideAlpha", "SetQuestBlobRingAlpha",
	"SetTaskBlobInsideAlpha", "SetTaskBlobOutsideAlpha", "SetTaskBlobRingAlpha",
	"SetArchBlobInsideAlpha", "SetArchBlobOutsideAlpha", "SetArchBlobRingAlpha",
}

local hooked = {}
local mapHidden, minimapHidden = false, false

local function Shown()
	local db = ns:GetModule("WorldMap").db
	return not (db and db.questAreas == false)
end
QuestAreas.Shown = Shown

local function ClearPin(pin)
	if not Shown() then
		pin:DrawNone()
	end
end

-- Blizzard's pin is only touched once the areas were switched off.
local function ApplyWorldMap()
	local shown = Shown()
	if not (WorldMapFrame and WorldMapFrame.EnumeratePinsByTemplate) or (shown and not mapHidden) then
		return
	end
	for pin in WorldMapFrame:EnumeratePinsByTemplate(BLOB_TEMPLATE) do
		if not hooked[pin] then
			hooked[pin] = true
			hooksecurefunc(pin, "Refresh", ns.Measured("WorldMap: quest areas", ClearPin))
		end
		pin:Refresh()
	end
	mapHidden = not shown
end

local function ApplyMinimap()
	local shown = Shown()
	if not Minimap or (shown and not minimapHidden) then
		return
	end
	local alpha = shown and 1 or 0
	for _, setter in ipairs(MINIMAP_SETTERS) do
		if Minimap[setter] then
			Minimap[setter](Minimap, alpha)
		end
	end
	minimapHidden = not shown
end

function QuestAreas.Apply()
	ApplyWorldMap()
	ApplyMinimap()
end

local function AddEntry(root)
	ns.CreateOptionCheckbox(root, L.WORLDMAP_QUEST_AREAS, "WorldMap", "questAreas", L.WORLDMAP_QUEST_AREAS_DESC)
end
ns.AddMapFilterEntry(AddEntry)
ns.AddTrackingEntry(AddEntry)
