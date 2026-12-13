-- Name over the cursor (UPDATE_MOUSEOVER_UNIT): no second unit tooltip when the game's tooltip already shows that
-- unit, and no font set anew on every hover.
(function()
	local tip = ns:GetModule("Tooltip")
	local show = uv(tip.OnLogin, "ShowHoverName")
	local getHover = uv(show, "GetHover")
	local saved = { C_QuestLog, C_TooltipInfo, UnitExists, UnitIsPlayer, UnitCanAttack, UnitGUID, UnitName,
		GameTooltip.IsShown, GameTooltip.GetPrimaryTooltipData, GameTooltip.IsForbidden, Enum.TooltipDataLineType,
		Enum.TooltipDataType, tip.db.hoverName, tip.db.questIcon }
	Enum.TooltipDataLineType = { QuestObjective = 8 }
	Enum.TooltipDataType = { Item = 0, Unit = 2 }
	local guid, scans = "Creature-0-0-0-0-123-0000000001", 0
	local data = { type = 2, guid = guid, lines = { { type = 8, leftText = "Rippchen: 2/6" } } }
	C_QuestLog = { UnitIsRelatedToActiveQuest = function() return true end }
	C_TooltipInfo = { GetUnit = function() scans = scans + 1 return data end }
	UnitExists = function() return true end
	UnitIsPlayer = function() return false end
	UnitCanAttack = function() return true end
	UnitGUID = function() return guid end
	UnitName = function() return "Klippeneber" end
	local tooltipData = data
	GameTooltip.IsShown = function() return true end
	GameTooltip.IsForbidden = function() return false end
	GameTooltip.GetPrimaryTooltipData = function() return tooltipData end
	tip.db.hoverName, tip.db.questIcon = true, true

	local frame = getHover()
	local text
	local savedSetText = frame.Name.SetText
	frame.Name.SetText = function(_, value) text = value end
	local marked = ns:GetModule("Quests").unitIconPrefix .. "Klippeneber"
	show()
	assert(text == marked and scans == 0, "the game's tooltip of that unit is reused: " .. scans)
	tooltipData = { type = 2, guid = "Creature-0-0-0-0-456-0000000002", lines = {} }
	show()
	assert(text == marked and scans == 1, "a tooltip of another unit is not reused")
	tooltipData = nil
	show()
	assert(text == marked and scans == 2, "without a tooltip the unit is read itself")
	tooltipData = data

	-- Fonts: set once, again only when the face changes.
	local savedFace, savedFamily = ns.GetFontFace, ns.FontObject
	local face, family = "Fonts\\A.TTF", {}
	ns.GetFontFace = function() return face end
	ns.FontObject = function() return family end
	show()
	local fontCalls = 0
	local savedMethods = {}
	for _, region in ipairs({ frame.Name, frame.Grey, frame.Level }) do
		savedMethods[region] = { region.SetFont, region.SetFontObject }
		region.SetFont = function() fontCalls = fontCalls + 1 end
		region.SetFontObject = function() fontCalls = fontCalls + 1 end
	end
	show()
	show()
	assert(fontCalls == 0, "hovering again sets no font: " .. fontCalls)
	face, family = "Fonts\\OTHER.TTF", {}
	show()
	assert(fontCalls == 3, "a new font face is applied to the name, its copy and the level: " .. fontCalls)
	ns.GetFontFace, ns.FontObject = savedFace, savedFamily
	for region, methods in pairs(savedMethods) do
		region.SetFont, region.SetFontObject = methods[1], methods[2]
	end
	frame.Name.SetText = savedSetText

	C_QuestLog, C_TooltipInfo, UnitExists, UnitIsPlayer, UnitCanAttack, UnitGUID, UnitName = unpack(saved, 1, 7)
	GameTooltip.IsShown, GameTooltip.GetPrimaryTooltipData, GameTooltip.IsForbidden = saved[8], saved[9], saved[10]
	Enum.TooltipDataLineType, Enum.TooltipDataType, tip.db.hoverName, tip.db.questIcon = saved[11], saved[12], saved[13], saved[14]
	print("hover name reuses the tooltip OK")
end)()

;(function()
	local tip = ns:GetModule("Tooltip")
	local show = uv(tip.OnLogin, "ShowHoverName")
	local objectCall = uv(tip.OnInitialize, "OnObjectTooltip")
	local hideObject = uv(tip.OnInitialize, "HideObjectHover")
	local frame = uv(show, "GetHover")()
	local savedUnit, savedFoci, savedLeft1 = UnitExists, GetMouseFoci, GameTooltipTextLeft1
	local savedForbidden, savedHoverName, savedHoverObjects = GameTooltip.IsForbidden, tip.db.hoverName, tip.db.hoverObjects
	local savedWorld, savedCursor = WorldFrame, C_TooltipInfo.GetWorldCursor
	local unit = false
	GetMouseFoci = function() return {} end
	UnitExists = function() return unit end
	GameTooltipTextLeft1 = { GetText = function() return "Schäbige Truhe" end, GetTextColor = function() return 1, 0.82, 0 end }
	GameTooltip.IsForbidden = function() return false end
	tip.db.hoverName, tip.db.hoverObjects = true, true

	objectCall(GameTooltip)
	assert(frame:IsShown() and frame.object, "object hover shown for container")
	hideObject()
	assert(not frame:IsShown(), "GameTooltip:FadeOut/OnHide hook hides the object hover immediately")

	unit = true
	show()
	assert(frame:IsShown() and not frame.object, "unit hover shown")
	hideObject()
	assert(frame:IsShown(), "GameTooltip fade/hide does not hide a unit hover")

	unit = false
	WorldFrame = { GetEffectiveScale = function() return 1 end }
	GetMouseFoci = function() return { WorldFrame } end
	C_TooltipInfo.GetWorldCursor = function()
		return { type = Enum.TooltipDataType.Object, lines = { { leftText = "Schäbige Truhe" } } }
	end
	tip.SetWanderlustHover(true)
	assert(frame:IsShown() and frame.object, "Wanderlust shows the container from world cursor data")
	hideObject()
	assert(frame:IsShown(), "GameTooltip fade/hide does not hide the Wanderlust object hover")
	tip.SetWanderlustHover(false)

	UnitExists, GetMouseFoci, GameTooltipTextLeft1 = savedUnit, savedFoci, savedLeft1
	GameTooltip.IsForbidden, tip.db.hoverName, tip.db.hoverObjects = savedForbidden, savedHoverName, savedHoverObjects
	WorldFrame, C_TooltipInfo.GetWorldCursor = savedWorld, savedCursor
	print("object hover hides on tooltip fade/hide OK")
end)()

;(function()
	local tip = ns:GetModule("Tooltip")
	local quests = ns:GetModule("Quests")
	local show = uv(tip.OnLogin, "ShowHoverName")
	local objectCall = uv(tip.OnInitialize, "OnObjectTooltip")
	local frame = uv(show, "GetHover")()
	local saved = { C_QuestLog, C_TooltipInfo, UnitExists, UnitIsPlayer, UnitCanAttack, UnitGUID, UnitName,
		GetMouseFoci, GameTooltipTextLeft1, GameTooltip.IsShown, GameTooltip.GetPrimaryTooltipData,
		GameTooltip.IsForbidden, Enum.TooltipDataLineType, Enum.TooltipDataType, WorldFrame,
		tip.db.hoverName, tip.db.hoverObjects, tip.db.questIcon }
	Enum.TooltipDataLineType = { QuestTitle = 17, QuestObjective = 8 }
	Enum.TooltipDataType = { Item = 0, Unit = 2, Object = 18 }
	C_QuestLog = {
		UnitIsRelatedToActiveQuest = function() return true end,
		GetLogIndexForQuestID = function() return 1 end,
		IsComplete = function() return false end,
	}
	local guid = "Creature-0-0-0-0-123-0000000001"
	local unitData = { type = 2, guid = guid, lines = { { type = 8, leftText = "Rippchen: 2/6" } } }
	local objData = {
		type = 18,
		lines = {
			{ leftText = "Umgefallener Baumstamm" },
			{ type = 17, id = 999, leftText = "Auf der Suche nach Wärme" },
			{ type = 8, leftText = "Fast trockenes Feuerholz: 11/14" },
		},
	}
	local objDoneData = {
		type = 18,
		lines = {
			{ leftText = "Umgefallener Baumstamm" },
			{ type = 17, id = 999, leftText = "Auf der Suche nach Wärme" },
			{ type = 8, leftText = "Fast trockenes Feuerholz: 14/14" },
		},
	}
	local unitExists = true
	UnitExists = function() return unitExists end
	UnitIsPlayer = function() return false end
	UnitCanAttack = function() return true end
	UnitGUID = function() return guid end
	UnitName = function() return "Klippeneber" end
	GetMouseFoci = function() return {} end
	GameTooltip.IsShown = function() return true end
	GameTooltip.IsForbidden = function() return false end
	local primaryData = unitData
	GameTooltip.GetPrimaryTooltipData = function() return primaryData end
	GameTooltipTextLeft1 = {
		GetText = function() return "Umgefallener Baumstamm" end,
		GetTextColor = function() return 1, 0.82, 0 end,
	}
	C_TooltipInfo = {
		GetUnit = function() return unitData end,
		GetWorldCursor = function() return objData end,
	}
	tip.db.hoverName, tip.db.hoverObjects, tip.db.questIcon = true, true, true

	local nameText, questText
	local savedNameSetText, savedQuestSetText = frame.Name.SetText, frame.Quest.SetText
	frame.Name.SetText = function(self, value) nameText = value; return savedNameSetText(self, value) end
	frame.Quest.SetText = function(self, value) questText = value; return savedQuestSetText(self, value) end

	-- Unit hover shows quest icon and progress count.
	show()
	assert(nameText == quests.unitIconPrefix .. "Klippeneber", "unit hover quest icon: " .. tostring(nameText))
	assert(frame.Quest:IsShown() and questText == "2/6", "unit hover quest progress: " .. tostring(questText))

	-- Object hover shows quest icon and progress count from passed data.
	unitExists = false
	objectCall(GameTooltip, objData)
	assert(nameText == quests.unitIconPrefix .. "Umgefallener Baumstamm", "object hover quest icon: " .. tostring(nameText))
	assert(frame.Quest:IsShown() and questText == "11/14", "object hover quest progress: " .. tostring(questText))

	-- Object hover falls back to GetPrimaryTooltipData when data is omitted.
	primaryData = objData
	objectCall(GameTooltip)
	assert(frame.Quest:IsShown() and questText == "11/14", "object hover fallback tooltip data")

	-- Completed objective hides quest icon and count.
	objectCall(GameTooltip, objDoneData)
	assert(nameText == "Umgefallener Baumstamm", "completed object has no quest icon")
	assert(not frame.Quest:IsShown(), "completed object hides quest progress")

	-- Wanderlust object hover also shows quest icon and count.
	WorldFrame = { GetEffectiveScale = function() return 1 end }
	GetMouseFoci = function() return { WorldFrame } end
	tip.SetWanderlustHover(true)
	assert(nameText == quests.unitIconPrefix .. "Umgefallener Baumstamm", "Wanderlust object quest icon")
	assert(frame.Quest:IsShown() and questText == "11/14", "Wanderlust object quest progress")
	tip.SetWanderlustHover(false)

	-- Disabling questIcon hides both icon and count.
	tip.db.questIcon = false
	GetMouseFoci = function() return {} end
	objectCall(GameTooltip, objData)
	assert(nameText == "Umgefallener Baumstamm" and not frame.Quest:IsShown(), "questIcon=false hides object quest info")

	frame.Name.SetText, frame.Quest.SetText = savedNameSetText, savedQuestSetText

	C_QuestLog, C_TooltipInfo, UnitExists, UnitIsPlayer, UnitCanAttack, UnitGUID, UnitName = unpack(saved, 1, 7)
	GetMouseFoci, GameTooltipTextLeft1, GameTooltip.IsShown, GameTooltip.GetPrimaryTooltipData = saved[8], saved[9], saved[10], saved[11]
	GameTooltip.IsForbidden, Enum.TooltipDataLineType, Enum.TooltipDataType, WorldFrame = saved[12], saved[13], saved[14], saved[15]
	tip.db.hoverName, tip.db.hoverObjects, tip.db.questIcon = saved[16], saved[17], saved[18]
	print("hover name quest progress OK")
end)()
