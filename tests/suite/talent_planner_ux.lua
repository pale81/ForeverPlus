-- Talent planner UX & visual clarity: compact non-overlapping overlays, Plan-Modus clicks/wheel, Undo, tree split.
(function()
	local talents = ns:GetModule("Talents")
	local P = ns.TalentsPrivate

	-- 1. CompactLevelText truncates multi-range strings for icon badges only.
	assert(P.CompactLevelText("14–16, 29") == "14–16…", "multi-range shortened")
	assert(P.CompactLevelText("15–19") == "15–19", "single range unchanged")
	assert(P.CompactLevelText("55") == "55", "single level unchanged")
	assert(P.CompactLevelText(nil) == "" and P.CompactLevelText("") == "", "empty handled")

	-- 2. Default planLevels is off so icons stay uncluttered out of the box.
	assert(talents.defaults.planLevels == false, "planLevels defaults to false")

	-- 3. UpdateOverlay hides clutter on already-learned talents and toggles badges & hit layer cleanly.
	local btn = CreateFrame("Button")
	btn.Icon = btn:CreateTexture()
	local ov = P.PlanOverlay(btn)
	local rankText, levelText
	ov.Text.SetText = function(_, t) rankText = t end
	ov.Level.SetText = function(_, t) levelText = t end
	local edited
	P.UpdateOverlay(btn, {
		planned = 5, learned = 2, maxRanks = 5, levelText = "14–16, 29",
		isNext = true, canPlan = false, editMode = true, onEdit = function(_, input) edited = input end,
	})
	assert(ov.Border:IsShown() and ov.RankBadge:IsShown() and rankText == "5/5", "pending shows crisp border + top-right rank pill")
	assert(ov.LevelBadge:IsShown() and levelText == "14–16…", "compact truncated level pill")
	assert(ov.Next:IsShown() and ov.Hit and ov.Hit:IsShown(), "next glow and Plan-Modus hit layer active")
	ov.Hit:GetScript("OnClick")(ov.Hit, "LeftButton")
	assert(edited == "LeftButton", "hit layer forwards click to edit handler")

	-- Already learned to planned rank: zero blue clutter.
	P.UpdateOverlay(btn, { planned = 5, learned = 5, maxRanks = 5, levelText = "14–16", isNext = false, editMode = false })
	assert(not ov.Border:IsShown() and not ov.RankBadge:IsShown() and not ov.LevelBadge:IsShown(), "completed talent shows no blue overlay")
	assert(not ov.Next:IsShown() and not ov.Hit:IsShown(), "hit layer hidden outside Plan-Modus")

	-- Unlocked-by-plan affordance only appears in Plan-Modus on non-pending talents.
	P.UpdateOverlay(btn, { planned = nil, learned = 0, maxRanks = 5, canPlan = true, editMode = true })
	assert(ov.CanPlan:IsShown() and not ov.Border:IsShown(), "CanPlan hint shown in Plan-Modus")
	P.UpdateOverlay(btn, { planned = nil, learned = 0, maxRanks = 5, canPlan = true, editMode = false })
	assert(not ov.CanPlan:IsShown(), "CanPlan hint hidden outside Plan-Modus")

	-- 4. Tree-split counter formatting.
	local splitText = talents.CounterText(12, true, { 7, 5, 0 })
	assert(splitText:find("7/5/0", 1, true) and splitText:find("12/51", 1, true), "tree split counter: " .. tostring(splitText))

	-- 5. Plan-Modus click/wheel controls + Undo (including ClearPlan recovery).
	local savedEnabled, savedPlanner = talents.db.enabled, talents.db.planner
	local savedTraits, savedSpec, savedShift, savedCtrl = C_Traits, PlayerUtil, IsShiftKeyDown, IsControlKeyDown
	local savedFrame, savedTooltip, savedChat = PlayerSpellsFrame, GameTooltip, ChatEdit_GetActiveWindow
	local savedPreview = P.IsPreviewing
	talents.db.enabled, talents.db.planner = true, true
	P.IsPreviewing = function() return false end
	ChatEdit_GetActiveWindow = function() return nil end
	IsControlKeyDown = function() return false end
	PlayerUtil = { GetCurrentSpecID = function() return 1 end }
	GameTooltip = { GetOwner = function() return nil end }

	local defs = {
		[1] = { ID = 1, posX = 100, posY = 0, maxRanks = 5, ranksPurchased = 1, groupIDs = { 10 }, visibleEdges = {} },
		[2] = { ID = 2, posX = 150, posY = 100, maxRanks = 3, ranksPurchased = 0, groupIDs = { 10 }, visibleEdges = {} },
	}
	C_Traits = {
		GetNodeInfo = function(_, id)
			local d = defs[id]
			if not d then return nil end
			local c = {}
			for k, v in pairs(d) do c[k] = v end
			return c
		end,
		GetConfigInfo = function() return nil end,
	}
	local buttons, bs = {}, {}
	for id = 1, 2 do
		local b = CreateFrame("Button")
		b.GetNodeID = function() return id end
		b.GetName = function() return "T" .. id end
		b.GetTalentFrame = function() return PlayerSpellsFrame.TalentsFrame end
		bs[id] = b
		buttons[b] = true
	end
	PlayerSpellsFrame = { TalentsFrame = { GetConfigID = function() return 1 end, EnumerateAllTalentButtons = function() return pairs(buttons) end } }

	local build = P.ActiveBuild()
	wipe(build.ranks); wipe(build.order); P.PlanUndo.Clear(build)
	talents:QueuePlanUpdate()

	-- LeftButton adds 1 rank.
	IsShiftKeyDown = function() return false end
	P.HandlePlanEdit(bs[1], "LeftButton")
	assert(build.ranks[1] == 2 and P.PlanUndo.CanUndo(build), "LeftButton adds +1 and records Undo")

	-- Shift + LeftButton maxes out to 5.
	IsShiftKeyDown = function() return true end
	P.HandlePlanEdit(bs[1], "LeftButton")
	assert(build.ranks[1] == 5, "Shift+LeftButton maxes talent to 5")

	-- WheelUp / WheelDown adjust by 1.
	IsShiftKeyDown = function() return false end
	P.HandlePlanEdit(bs[2], "WheelUp")
	P.HandlePlanEdit(bs[2], "WheelUp")
	assert(build.ranks[2] == 2, "WheelUp adds ranks")
	P.HandlePlanEdit(bs[2], "WheelDown")
	assert(build.ranks[2] == 1, "WheelDown removes rank")

	-- RightButton removes 1 rank.
	P.HandlePlanEdit(bs[2], "RightButton")
	assert(build.ranks[2] == nil, "RightButton removes planned rank")

	-- Shift + RightButton clears planned ranks down to learned rank (1).
	IsShiftKeyDown = function() return true end
	P.HandlePlanEdit(bs[1], "RightButton")
	assert(build.ranks[1] == nil, "Shift+RightButton clears planned ranks down to learned")

	-- Undo restores cleared node!
	P.UndoPlan()
	assert(build.ranks[1] == 5, "Undo restores node after Shift+RightButton clear")

	-- ClearPlan is also undoable!
	P.ClearPlan()
	assert(next(build.ranks) == nil, "ClearPlan empties plan")
	P.UndoPlan()
	assert(build.ranks[1] == 5, "Undo restores entire plan after ClearPlan")

	-- 6. Plan-Modus on own class renders the clean Plan Canvas (hiding live talent info) with level badges, and hides it on exit.
	local shownCanvas, hiddenCanvas, seenLevels = 0, 0, nil
	local savedUpdatePreview, savedHidePreview = P.UpdatePreview, P.HidePreview
	local savedPlanNext, savedPlanLevels = talents.db.planNext, talents.db.planLevels
	talents.db.planNext, talents.db.planLevels = true, false
	P.UpdatePreview = function(_, _, lvls)
		shownCanvas = shownCanvas + 1
		seenLevels = lvls
	end
	P.HidePreview = function() hiddenCanvas = hiddenCanvas + 1 end
	PlayerSpellsFrame.TalentsFrame.IsVisible = function() return true end
	local updatePlan = uv(P.QueuePlanUpdate, "UpdatePlan")
	P.SetEditMode(true)
	updatePlan()
	assert(shownCanvas == 1 and hiddenCanvas == 0, "Plan-Modus shows clean Plan Canvas on own class")
	assert(seenLevels and seenLevels[1] == "11–14", "Plan-Modus shows level ranges on buttons even with planLevels off: " .. tostring(seenLevels and seenLevels[1]))
	P.SetEditMode(false)
	updatePlan()
	assert(hiddenCanvas == 1, "exiting Plan-Modus hides Plan Canvas and returns to normal view")
	assert(not P.PlanOverlay(bs[1]).LevelBadge:IsShown(), "normal view stays uncluttered while planLevels is off")
	talents.db.planNext, talents.db.planLevels = savedPlanNext, savedPlanLevels
	P.UpdatePreview, P.HidePreview = savedUpdatePreview, savedHidePreview

	-- 7. Rank-0 talent tooltip in Plan-Modus shows rank-1 info via GetTraitEntry (not empty).
	local showPreviewTip = uv(uv(P.UpdatePreview, "CreatePreviewButton"), "ShowPreviewTooltip")
	assert(showPreviewTip, "ShowPreviewTooltip reachable")
	local appended = {}
	local tipLines = 0
	GameTooltip = {
		SetOwner = function() tipLines = 0 end,
		SetText = function() tipLines = tipLines + 1 end,
		AddLine = function() tipLines = tipLines + 1 end,
		NumLines = function() return tipLines end,
		AppendInfo = function(_, kind, entryID, rank)
			appended[#appended + 1] = kind .. ":" .. tostring(entryID) .. ":" .. tostring(rank)
			tipLines = tipLines + 2
		end,
		Show = function() end,
	}
	local savedBlank, savedColor, savedNorm, savedHi = GameTooltip_AddBlankLineToTooltip, GameTooltip_AddColoredLine, GameTooltip_AddNormalLine, GameTooltip_AddHighlightLine
	GameTooltip_AddBlankLineToTooltip = function() end
	GameTooltip_AddColoredLine = function() tipLines = tipLines + 1 end
	GameTooltip_AddNormalLine = function() tipLines = tipLines + 1 end
	GameTooltip_AddHighlightLine = function() tipLines = tipLines + 1 end
	defs[2].entryIDs = { 902 }
	P.SetEditMode(true)
	talents:QueuePlanUpdate()
	showPreviewTip({ nodeID = 2 })
	assert(#appended == 1 and appended[1] == "GetTraitEntry:902:1", "rank-0 talent shows rank-1 trait entry info: " .. tostring(appended[1]))
	GameTooltip_AddBlankLineToTooltip, GameTooltip_AddColoredLine, GameTooltip_AddNormalLine, GameTooltip_AddHighlightLine = savedBlank, savedColor, savedNorm, savedHi

	-- Clean up
	wipe(build.ranks); wipe(build.order); P.PlanUndo.Clear(build)
	P.SetEditMode(false)
	talents.db.enabled, talents.db.planner = savedEnabled, savedPlanner
	C_Traits, PlayerUtil, IsShiftKeyDown, IsControlKeyDown = savedTraits, savedSpec, savedShift, savedCtrl
	PlayerSpellsFrame, GameTooltip, ChatEdit_GetActiveWindow = savedFrame, savedTooltip, savedChat
	P.IsPreviewing = savedPreview
	print("talent planner UX OK")
end)()
