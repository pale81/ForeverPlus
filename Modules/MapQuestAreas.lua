-- Blizzard's blue quest areas around the round quest symbols on the world map: a switch
-- (WorldMap option "questAreas") shows or hides them. The symbols stay.
-- Blizzard's single QuestBlobPinTemplate pin draws the area in Refresh; a hook clears it again.
-- The minimap is left alone. Measured in Forever 1.60: its Set*BlobAlpha methods change
-- nothing, addon textures in Set*BlobTexture show the green missing-texture fill, and
-- Blizzard's Interface\Common\Spacer leaves the normal blue area as it is.
local _, ns = ...
local L = ns.L

local QuestAreas = {}
ns.MapQuestAreas = QuestAreas

local BLOB_TEMPLATE = "QuestBlobPinTemplate"
local hooked = {}
local mapHidden = false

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
function QuestAreas.Apply()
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

ns.AddMapFilterEntry(function(root)
	ns.CreateOptionCheckbox(root, L.WORLDMAP_QUEST_AREAS, "WorldMap", "questAreas", L.WORLDMAP_QUEST_AREAS_DESC)
end)
