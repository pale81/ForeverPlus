-- Talents: Legacy planner on Blizzard's Legacy trees (Blizzard_LegacySystem): right-click plans a rank, Shift +
-- right-click takes it back, the same as the talent planner. All three trees spend the same Legacy points, so one
-- plan covers them together: its order says which point goes where, its counter what the points allow.
local _, ns = ...
local L = ns.L
local Talents = ns:GetModule("Talents")
local P = ns.TalentsPrivate
local Plan = ns.LegacyPlan
local PLAN_BUTTON_SIZE = P.PLAN_BUTTON_SIZE

local owner = {} -- listener key for the game's events
local stamp, cache = 0, nil

local function Panel()
	local frame = LegacySystemFrame
	return frame and frame.TreePage and frame.TreePage.LegacyTreeTraitPanel
end

local function Enabled()
	return Talents.db.enabled and Talents.db.legacyPlanner
end

---------------------------------------------------------------------------
-- Plans: a list by name for the account, the active one per character.
---------------------------------------------------------------------------
local function BuildList()
	if type(Talents.db.legacyBuilds) ~= "table" then
		Talents.db.legacyBuilds = {}
	end
	return Talents.db.legacyBuilds
end

local function ActiveBuild()
	local list = BuildList()
	local build = ns.TalentBuilds.Find(list, Talents.cdb.legacyBuild)
	if not build then
		build = list[1] or ns.TalentBuilds.Add(list, Talents.db, L.LEGACY_PLAN)
		Talents.cdb.legacyBuild = build.id
	end
	return build
end

---------------------------------------------------------------------------
-- The three trees as the game has them now: nodes with rules, costs and names, and the Legacy points.
---------------------------------------------------------------------------
local function NodeName(configID, info)
	local entryID = (info.activeEntry and info.activeEntry.entryID) or (info.entryIDs and info.entryIDs[1])
	local entry = entryID and C_Traits.GetEntryInfo(configID, entryID)
	local definition = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
	if not definition then
		return nil, entryID
	end
	local name = definition.overrideName
	if (not name or name == "") and definition.spellID then
		name = C_Spell.GetSpellName(definition.spellID)
	end
	return name, entryID
end

-- Points needed in the tree before the node: the highest gate among its conditions (as Blizzard's tooltip).
local function GateOf(configID, info)
	local gate = 0
	for _, condID in ipairs(info.conditionIDs or {}) do
		local cond = C_Traits.GetConditionInfo(configID, condID)
		local required = cond and cond.isGate and ns.Number(cond.spentAmountRequired, 0) or 0
		gate = math.max(gate, required)
	end
	return gate
end

-- Without gates on the nodes: the gates of the tree, from the row of their top left node down.
local function GatesFromTree(configID, treeID, nodes)
	local tree = C_Traits.GetTreeInfo(configID, treeID)
	for _, gateInfo in ipairs(tree and tree.gates or {}) do
		local cond = C_Traits.GetConditionInfo(configID, gateInfo.conditionID)
		local top = C_Traits.GetNodeInfo(configID, gateInfo.topLeftNodeID)
		local required = cond and ns.Number(cond.spentAmountRequired, 0) or 0
		if top and required > 0 then
			for _, node in pairs(nodes) do
				if node.tree == treeID and node.posY >= ns.Number(top.posY, 0) then
					node.gate = math.max(node.gate, required)
				end
			end
		end
	end
end

local function CostOf(configID, nodeID)
	local cost = 0
	for _, entry in ipairs(C_Traits.GetNodeCost(configID, nodeID) or {}) do
		cost = cost + ns.Number(entry.amount, 0)
	end
	return cost > 0 and cost or 1
end

local function ReadTrees()
	local nodes, trees, edges = {}, {}, {}
	for index, data in ipairs(LegacyTreeData or {}) do
		local treeID = data.treeID
		local configID = treeID and C_Traits.GetConfigIDByTreeID(treeID)
		if configID then
			trees[index] = { treeID = treeID, configID = configID, name = data.name }
			local anyGate = false
			for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
				local info = C_Traits.GetNodeInfo(configID, nodeID)
				local maxRanks = info and ns.Number(info.maxRanks, 0) or 0
				if maxRanks > 0 and info.isVisible ~= false then
					local name, entryID = NodeName(configID, info)
					local node = { id = nodeID, tree = treeID, treeIndex = index, configID = configID,
						maxRanks = maxRanks, learned = ns.Number(info.ranksPurchased, 0), cost = CostOf(configID, nodeID),
						gate = GateOf(configID, info), posX = ns.Number(info.posX, 0), posY = ns.Number(info.posY, 0),
						name = name, entryID = entryID, sources = {} }
					anyGate = anyGate or node.gate > 0
					nodes[nodeID] = node
					for _, edge in ipairs(info.visibleEdges or {}) do
						edges[#edges + 1] = { from = nodeID, to = edge.targetNode, type = edge.type }
					end
				end
			end
			if not anyGate then
				GatesFromTree(configID, treeID, nodes)
			end
		end
	end
	for _, edge in ipairs(edges) do
		local target = nodes[edge.to]
		if target and nodes[edge.from] then
			if edge.type == Enum.TraitEdgeType.RequiredForAvailability then
				target.sources[#target.sources + 1] = { id = edge.from, required = true }
			elseif edge.type == Enum.TraitEdgeType.SufficientForAvailability then
				target.sources[#target.sources + 1] = { id = edge.from, required = false }
			end
		end
	end
	-- The Legacy points: free ones and the most a character may spend (Blizzard reads them from the first tree).
	local available, cap = 0, nil
	local first = trees[1]
	local currency = first and C_Traits.GetTreeCurrencyInfo(first.configID, first.treeID, false)
	currency = currency and currency[1]
	if currency then
		available = ns.Number(currency.quantity, 0)
		local maxQuantity = ns.Number(currency.maxQuantity, 0)
		cap = maxQuantity > 0 and maxQuantity or nil
	end
	return { nodes = nodes, trees = trees, available = available, cap = cap, learned = Plan.Learned(nodes) }
end

-- Read once per change (events and plan changes bump the stamp).
local function State()
	if not cache or cache.stamp ~= stamp then
		cache = ReadTrees()
		cache.stamp = stamp
	end
	return cache
end

-- The plan's steps in an order the rules allow; worked out once per reading and change of the plan.
local function Steps(state)
	local build = ActiveBuild()
	if state.ordered ~= build then
		Plan.Order(state.nodes, build.ranks, build.order)
		state.ordered = build
	end
	return build.order
end

local function TreeName(state, node)
	local tree = node and state.trees[node.treeIndex]
	return tree and tree.name or "?"
end

local function ProblemText(state, problem)
	if not problem then
		return nil
	elseif problem.kind == "points" then
		return L.LEGACY_PLAN_NEED_POINTS:format(problem.missing)
	elseif problem.kind == "talent" then
		local source = state.nodes[problem.id]
		return L.TALENTS_PLAN_NEED_TALENT:format(source and source.name or "?")
	elseif problem.kind == "cap" then
		return L.LEGACY_PLAN_CAP:format(problem.cap)
	elseif problem.kind == "learned" then
		return L.TALENTS_PLAN_LEARNED
	elseif problem.kind == "blocked" then
		return L.TALENTS_PLAN_REMOVE_BLOCKED
	end
end

---------------------------------------------------------------------------
-- Drawing: the planned rank above each talent, the numbers of its points below, the next one pulsing.
---------------------------------------------------------------------------
local planBar, blocked, HookTooltip
local updatePending = false

local function NextStep(state, steps)
	return state.available > 0 and Plan.Affordable(state.nodes, steps, state.available)[1] or nil
end

local function Counter(state, plan)
	local points = Plan.Points(state.nodes, plan)
	if next(plan) == nil or points <= 0 then
		return ""
	end
	local owned = state.learned + state.available
	if state.cap then
		return L.LEGACY_PLAN_COUNTER:format(points, state.cap, owned)
	end
	return L.LEGACY_PLAN_COUNTER_NOCAP:format(points, owned)
end

local function UpdatePlan()
	local panel = Panel()
	if not (panel and panel:IsVisible() and panel.EnumerateAllTalentButtons) then
		if planBar then
			planBar:Hide()
		end
		return
	end
	local enabled = Enabled()
	local state = enabled and State()
	local plan = ActiveBuild().ranks
	local steps = state and Steps(state)
	local texts = state and Talents.db.planNext and Plan.PointTexts(state.nodes, steps, state.learned + 1)
	local nextID = state and Talents.db.planNext and NextStep(state, steps)
	for button in panel:EnumerateAllTalentButtons() do
		HookTooltip(button)
		local nodeID = button.GetNodeID and button:GetNodeID()
		local node = state and nodeID and state.nodes[nodeID]
		local planned = node and plan[nodeID]
		if planned or button.fpPlan then
			local overlay = P.PlanOverlay(button)
			if planned then
				overlay.Text:SetFormattedText("%d/%d", planned, node.maxRanks)
				overlay.Text:Show()
				overlay.Tint:SetShown(planned > node.learned)
			else
				overlay.Text:Hide()
				overlay.Tint:Hide()
			end
			overlay.Level:SetText(texts and texts[nodeID] or "")
			local isNext = nextID ~= nil and nodeID == nextID
			overlay.Next:SetShown(isNext)
			if isNext then
				overlay.Pulse:Play()
			else
				overlay.Pulse:Stop()
			end
		end
	end
	if planBar then
		planBar:SetShown(enabled and true or false)
		if enabled then
			planBar.Menu:SetText(ActiveBuild().name)
			local menuWidth = ns.Number(planBar.Menu:GetTextWidth(), 60) + 24
			planBar.Menu:SetWidth(menuWidth)
			planBar.Counter:SetText(Counter(state, plan))
			planBar:SetWidth(menuWidth + 4 + PLAN_BUTTON_SIZE * 2 + 14 + ns.Number(planBar.Counter:GetStringWidth(), 0))
			local pending = false
			for nodeID, rank in pairs(plan) do
				local node = state.nodes[nodeID]
				pending = pending or (node ~= nil and rank > node.learned)
			end
			planBar.Apply:SetEnabled(pending and state.available > 0)
			planBar.Clear:SetEnabled(next(plan) ~= nil)
		end
	end
end

local function QueueUpdate()
	stamp = stamp + 1
	if not updatePending then
		updatePending = true
		ns.After("Legacy planner: update (timer)", 0, function()
			updatePending = false
			UpdatePlan()
		end)
	end
end
P.QueueLegacyUpdate = QueueUpdate

---------------------------------------------------------------------------
-- Tooltip of a talent: planned rank, its points in the order, its text, and what stops the next rank.
---------------------------------------------------------------------------
local function AddTooltip(button)
	if not Enabled() or GameTooltip:GetOwner() ~= button then
		return
	end
	local state = State()
	local nodeID = button.GetNodeID and button:GetNodeID()
	local node = nodeID and state.nodes[nodeID]
	if not node then
		return
	end
	local plan = ActiveBuild().ranks
	local planned = plan[nodeID]
	local lines, notes = false, {}
	if planned and planned > node.learned then
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		lines = true
		GameTooltip_AddColoredLine(GameTooltip, L.TALENTS_PLAN_RANK:format(planned, node.maxRanks), P.PLAN_COLOR)
		if Talents.db.planNext then
			local points = Plan.PointTexts(state.nodes, Steps(state), state.learned + 1)[nodeID]
			if points then
				GameTooltip_AddColoredLine(GameTooltip, L.LEGACY_PLAN_POINTS:format(points), P.PLAN_COLOR)
			end
		end
		local description = node.entryID and P.RankDescription(node.entryID, planned)
		if description then
			GameTooltip_AddHighlightLine(GameTooltip, description, true)
		end
	end
	local target = Plan.Effective(node, plan) + 1
	if target <= node.maxRanks then
		local problem = Plan.Check(state.nodes, plan, node, target, state.cap)
		if problem then
			notes[#notes + 1] = ProblemText(state, problem)
			if problem.kind ~= "cap" then
				notes[#notes + 1] = L.LEGACY_PLAN_REACH:format(Plan.ReachCost(state.nodes, plan, node))
			end
		end
	end
	if blocked and blocked.nodeID == nodeID and blocked.text ~= notes[1] then
		notes[#notes + 1] = blocked.text
	end
	if #notes > 0 then
		if not lines then
			GameTooltip_AddBlankLineToTooltip(GameTooltip)
		end
		for _, note in ipairs(notes) do
			GameTooltip_AddColoredLine(GameTooltip, L.TALENTS_PLAN_NOTE:format(note), P.PLAN_COLOR, true)
		end
	end
	if lines or #notes > 0 then
		GameTooltip:Show()
	end
end

local hooked = {}
local MeasuredTooltip = ns.Measured("Legacy planner: tooltip", AddTooltip)

function HookTooltip(button)
	if not hooked[button] and button.SetTooltipInternal then
		hooked[button] = true
		hooksecurefunc(button, "SetTooltipInternal", MeasuredTooltip)
	end
end

-- Rebuilt from scratch: Blizzard appends rank texts as tooltip data, which would pile up on an open tooltip.
local function RefreshTooltip(button)
	if GameTooltip:GetOwner() == button and button.SetTooltipInternal then
		GameTooltip:Hide()
		button:SetTooltipInternal()
	end
end

---------------------------------------------------------------------------
-- Clicks, apply, plans
---------------------------------------------------------------------------
local function OnTalentClick(_, button, mouseButton)
	local panel = Panel()
	if mouseButton ~= "RightButton" or IsControlKeyDown() or not Enabled() or not panel
		or not (button.GetTalentFrame and button:GetTalentFrame() == panel) then
		return
	end
	HookTooltip(button)
	stamp = stamp + 1 -- read what Blizzard shows right now
	local state = State()
	local nodeID = button.GetNodeID and button:GetNodeID()
	local node = nodeID and state.nodes[nodeID]
	if not node then
		return
	end
	local build = ActiveBuild()
	Steps(state)
	blocked = nil
	local ok, problem
	if IsShiftKeyDown() then
		ok, problem = Plan.RemoveRank(state.nodes, build.ranks, build.order, node)
	elseif button.CanRefundRank and button:CanRefundRank() then
		return -- Blizzard takes back a staged rank with this click
	else
		ok, problem = Plan.AddRank(state.nodes, build.ranks, build.order, node, state.cap)
	end
	if not ok and problem and problem.kind ~= "full" then
		blocked = { nodeID = nodeID, text = ProblemText(state, problem) }
	end
	QueueUpdate()
	RefreshTooltip(button)
end

-- Stages the planned ranks of the shown tree that the free points pay for in the plan's order; steps in the
-- other trees keep their points. Blizzard's own button confirms them.
local function ApplyPlan()
	local panel = Panel()
	if InCombatLockdown() or not panel or not panel:IsVisible()
		or (panel.IsCommitInProgress and panel:IsCommitInProgress()) then
		ns.Print(L.LEGACY_PLAN_ERROR)
		return
	end
	stamp = stamp + 1
	local state = State()
	local treeID, configID = panel:GetTalentTreeID(), panel:GetConfigID()
	local affordable = Plan.Affordable(state.nodes, Steps(state), state.available)
	if #affordable == 0 then
		ns.Print(L.LEGACY_PLAN_NO_POINTS)
		return
	end
	local staged, elsewhere = 0, nil
	for _, nodeID in ipairs(affordable) do
		local node = state.nodes[nodeID]
		if node.tree == treeID then
			if not C_Traits.PurchaseRank(configID, nodeID) then
				break
			end
			staged = staged + 1
		elseif not elsewhere then
			elsewhere = node
		end
	end
	if staged > 0 then
		ns.Print(L.LEGACY_PLAN_STAGED:format(staged))
	end
	if elsewhere then
		ns.Print(L.LEGACY_PLAN_OTHER_TREE:format(elsewhere.name or "?", TreeName(state, elsewhere)))
	end
	QueueUpdate()
end

local function Trimmed(text)
	return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function Activate(id)
	Talents.cdb.legacyBuild = id
	QueueUpdate()
end

local function NewPlan()
	ns.ShowEditWindow("TemplateName", L.TALENTS_PLAN_NEW, "", SAVE, function(name)
		name = Trimmed(name)
		Activate(ns.TalentBuilds.Add(BuildList(), Talents.db, name ~= "" and name or date("%d.%m. %H:%M")).id)
	end, L.TALENTS_NAME_HINT)
end

local function RenamePlan()
	local build = ActiveBuild()
	ns.ShowEditWindow("TemplateName", L.TALENTS_PLAN_RENAME, build.name, SAVE, function(name)
		name = Trimmed(name)
		if name ~= "" then
			build.name = ns.TalentBuilds.UniqueName(BuildList(), name, build)
			QueueUpdate()
		end
	end)
end

local function RemovePlan()
	local build = ActiveBuild()
	ns.TalentBuilds.Remove(BuildList(), build.id)
	ns.Print(L.TALENTS_PLAN_REMOVED:format(build.name))
	QueueUpdate()
end

local function ClearPlan()
	local build = ActiveBuild()
	wipe(build.ranks)
	wipe(build.order)
	QueueUpdate()
end

local function ShowMenu(menuOwner)
	MenuUtil.CreateContextMenu(menuOwner, function(_, root)
		root:CreateTitle(L.TALENTS_BUILDS)
		for _, build in ipairs(BuildList()) do
			ns.CreateMenuRadio(root, ("%s (%d)"):format(build.name, ns.TalentBuilds.Points(build)), function()
				return ActiveBuild() == build
			end, function()
				Activate(build.id)
			end)
		end
		root:CreateDivider()
		root:CreateButton(L.TALENTS_PLAN_NEW, NewPlan)
		root:CreateButton(L.TALENTS_PLAN_RENAME, RenamePlan)
		root:CreateButton(L.TALENTS_PLAN_REMOVE, RemovePlan)
	end)
end

-- Mouse-over on the bar: the points per tree, what the cap leaves, what is still to earn, and the next step.
local function ShowSummary(summaryOwner)
	local state = State()
	local plan = ActiveBuild().ranks
	GameTooltip:SetOwner(summaryOwner, "ANCHOR_TOP")
	GameTooltip_AddColoredLine(GameTooltip, ActiveBuild().name, P.PLAN_COLOR)
	local perTree = Plan.PerTree(state.nodes, plan)
	for index, tree in ipairs(state.trees) do
		GameTooltip_AddNormalLine(GameTooltip, L.LEGACY_PLAN_SUMMARY_TREE:format(tree.name or "?", perTree[index] or 0))
	end
	local points = Plan.Points(state.nodes, plan)
	if state.cap then
		GameTooltip_AddNormalLine(GameTooltip, L.LEGACY_PLAN_SUMMARY_FREE:format(math.max(0, state.cap - points)))
	end
	local toEarn = points - state.learned - state.available
	if toEarn > 0 then
		GameTooltip_AddNormalLine(GameTooltip, L.LEGACY_PLAN_SUMMARY_EARN:format(toEarn))
	end
	local step = Steps(state)[1]
	local node = step and state.nodes[step]
	if node then
		GameTooltip_AddColoredLine(GameTooltip, L.LEGACY_PLAN_SUMMARY_NEXT:format(node.name or "?", TreeName(state, node)), P.PLAN_COLOR)
	end
	GameTooltip:Show()
end

local function CreatePlanButton(parent, atlas, title, text, onClick)
	local ok, button = pcall(CreateFrame, "Button", nil, parent, "SquareIconButtonTemplate")
	if not ok then
		button = CreateFrame("Button", nil, parent)
		button:SetNormalTexture([[Interface\Buttons\UI-SquareButton-Up]])
		button:SetPushedTexture([[Interface\Buttons\UI-SquareButton-Down]])
		button:SetDisabledTexture([[Interface\Buttons\UI-SquareButton-Disabled]])
		button:SetHighlightTexture([[Interface\Buttons\UI-Common-MouseHilight]], "ADD")
		button.Icon = button:CreateTexture(nil, "OVERLAY")
		button.Icon:SetPoint("CENTER", -1, 0)
	end
	button:SetSize(PLAN_BUTTON_SIZE, PLAN_BUTTON_SIZE)
	button.Icon:SetAtlas(atlas)
	button.Icon:SetSize(16, 16)
	button:SetScript("OnClick", onClick)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip_AddColoredLine(GameTooltip, title, P.PLAN_COLOR)
		GameTooltip_AddNormalLine(GameTooltip, text)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	hooksecurefunc(button, "SetEnabled", function(self, enabled)
		self:SetAlpha(enabled and 1 or 0.45)
		self.Icon:SetDesaturated(not enabled)
	end)
	return button
end

-- Bottom left of the tree, level with Blizzard's apply button: plan name (menu), apply, clear and the counter.
local BAR_POINT = { "BOTTOMLEFT", nil, "BOTTOMLEFT", 16, 10 }

local function CreateBar(panel)
	local bar = CreateFrame("Frame", nil, panel)
	bar:SetSize(300, 24)
	bar:SetFrameLevel(ns.Number(panel:GetFrameLevel(), 0) + 1010)
	bar.Menu = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
	bar.Menu:SetSize(84, 22)
	bar.Menu:SetPoint("LEFT", bar, "LEFT", 0, 0)
	bar.Menu:SetScript("OnClick", ShowMenu)
	bar.Menu:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip_AddColoredLine(GameTooltip, L.TALENTS_BUILDS, P.PLAN_COLOR)
		GameTooltip_AddNormalLine(GameTooltip, L.LEGACY_PLAN_MENU_DESC)
		GameTooltip:Show()
	end)
	bar.Menu:SetScript("OnLeave", GameTooltip_Hide)
	bar.Apply = CreatePlanButton(bar, "common-icon-checkmark", L.TALENTS_PLAN_BUTTON_APPLY, L.LEGACY_PLAN_APPLY_DESC, ApplyPlan)
	bar.Apply:SetPoint("LEFT", bar.Menu, "RIGHT", 4, 0)
	bar.Clear = CreatePlanButton(bar, "common-icon-redx", L.TALENTS_PLAN_BUTTON_CLEAR, L.TALENTS_PLAN_BUTTON_CLEAR_DESC, ClearPlan)
	bar.Clear:SetPoint("LEFT", bar.Apply, "RIGHT", 4, 0)
	bar.Counter = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	bar.Counter:SetPoint("LEFT", bar.Clear, "RIGHT", 10, 0)
	bar.Counter:SetJustifyH("LEFT")
	bar.Counter:SetTextColor(P.PLAN_COLOR:GetRGB())
	bar:EnableMouse(true)
	bar:SetScript("OnEnter", ShowSummary)
	bar:SetScript("OnLeave", GameTooltip_Hide)
	return bar
end

local function Setup()
	local panel = Panel()
	if not panel or planBar then
		return
	end
	planBar = CreateBar(panel)
	planBar:SetPoint(BAR_POINT[1], panel, BAR_POINT[3], BAR_POINT[4], BAR_POINT[5])
	planBar:Hide()
	ns:RegisterEditFrame(planBar, "LegacyPlan", L.LEGACY_PLANNER, { BAR_POINT[1], panel, BAR_POINT[3], BAR_POINT[4], BAR_POINT[5] })
	EventRegistry:RegisterCallback("TalentButton.OnClick", ns.Measured("Legacy planner: click", OnTalentClick), owner)
	EventRegistry:RegisterCallback("Legacy.SelectTree", QueueUpdate, owner)
	panel:HookScript("OnShow", QueueUpdate)
	panel:HookScript("OnHide", function()
		planBar:Hide()
	end)
	for _, event in ipairs({ "TRAIT_CONFIG_UPDATED", "TRAIT_NODE_CHANGED", "TRAIT_TREE_CURRENCY_INFO_UPDATED" }) do
		ns:RegisterEvent(event, owner, function()
			if panel:IsVisible() then
				QueueUpdate()
			else
				stamp = stamp + 1
			end
		end)
	end
end

function P.SetupLegacyPlanner()
	ns.OnAddOnLoaded("Blizzard_LegacySystem", Setup)
end

-- For the tests.
P.LegacyActiveBuild = ActiveBuild
P.LegacyReadTrees = ReadTrees
