-- Blizzard's blue quest areas around the round quest symbols, on the world map and the
-- minimap: one switch (WorldMap option "questAreas") shows or hides them. The symbols stay.
-- World map: Blizzard's single QuestBlobPinTemplate pin draws the area in Refresh; a hook
-- clears it again. Minimap: the client draws the area itself. Measured in Forever 1.60: the
-- Set*BlobAlpha methods change nothing, the Set*BlobTexture methods do, so it gets a
-- transparent texture. It must come from the client's own files: addon textures (TGA and
-- BLP) show the green missing-texture fill there. Blizzard's invisible tooltip spacer works.
local _, ns = ...
local L = ns.L

local QuestAreas = {}
ns.MapQuestAreas = QuestAreas

local BLOB_TEMPLATE = "QuestBlobPinTemplate"
-- The client has no getters for the minimap's own textures. Before the first switch-off they
-- stay untouched; switching back on cannot restore them, a /reload does (hint in the chat).
local EMPTY_TEXTURE = "Interface\\Common\\Spacer" -- TooltipDataRules.lua uses it as an invisible spacer
local MINIMAP_SETTERS = {
	"SetQuestBlobInsideTexture", "SetQuestBlobOutsideTexture", "SetQuestBlobRingTexture",
	"SetTaskBlobInsideTexture", "SetTaskBlobOutsideTexture", "SetTaskBlobRingTexture",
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
	if not Minimap or shown == not minimapHidden then
		return
	end
	minimapHidden = not shown
	if shown then
		ns.PrintAlways(L.WORLDMAP_QUEST_AREAS_RELOAD)
		return
	end
	for _, setter in ipairs(MINIMAP_SETTERS) do
		if Minimap[setter] then
			Minimap[setter](Minimap, EMPTY_TEXTURE)
		end
	end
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
