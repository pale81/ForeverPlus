-- Talents: Planner: right-click plans a rank (blue), Shift + right-click removes it.
local _, ns = ...
local L = ns.L
local Talents = ns:GetModule("Talents")
local P = ns.TalentsPrivate
local PLAN_BUTTON_SIZE, TalentsFrame, playerClass = P.PLAN_BUTTON_SIZE, P.TalentsFrame, P.playerClass

---------------------------------------------------------------------------
-- Planner: right-click plans a rank (blue), Shift + right-click removes it.
-- Plans go up to the points of level 60 and are bought with "apply plan".
---------------------------------------------------------------------------
local PLAN_COLOR = CreateColor(0.3, 0.65, 1)
local FIRST_TALENT_LEVEL, PLAN_MAX_LEVEL = 10, 60
local PLAN_POINTS = PLAN_MAX_LEVEL - FIRST_TALENT_LEVEL + 1

local function PlanKey()
	local viewClass, _, viewSpecID = P.ViewingClass()
	return ("%s:%s"):format(viewClass, viewSpecID or 0)
end

-- The plans of this class and specialisation. What was stored before plans had names (the one plan with its
-- order, the own templates of the class) is taken over once.
function P.BuildList()
	local key, db = PlanKey(), Talents.db
	local viewClass = P.ViewingClass()
	local list = db.builds[key]
	if not list then
		list = {}
		db.builds[key] = list
	end
	-- The templates belong to the class: they wait until the game names the specialisation.
	local plan = db.plans and db.plans[key]
	local templates = viewClass == playerClass and PlayerUtil.GetCurrentSpecID() and db.templates and db.templates[playerClass]
	if plan or templates then
		ns.TalentBuilds.Migrate(list, db, plan, db.planOrder and db.planOrder[key], templates, L.TALENTS_PLAN)
		if db.plans then
			db.plans[key] = nil
		end
		if db.planOrder then
			db.planOrder[key] = nil
		end
		if templates then
			db.templates[playerClass] = nil
		end
	end
	return list
end

-- The plan this character works with; without a choice the first one, without any plan an empty one.
function P.ActiveBuild()
	local list, key = P.BuildList(), PlanKey()
	local build = ns.TalentBuilds.Find(list, Talents.cdb.activeBuild[key])
	if not build then
		build = list[1] or ns.TalentBuilds.Add(list, Talents.db, L.TALENTS_PLAN)
		Talents.cdb.activeBuild[key] = build.id
	end
	return build
end

local function CurrentPlan()
	return P.ActiveBuild().ranks
end

-- The planned points that are not learned yet, one talent per point, in the order to learn them.
local function CurrentOrder()
	return P.ActiveBuild().order
end

local function PlanOverlay(button)
	local overlay = button.fpPlan
	if not overlay then
		overlay = {}
		overlay.Tint = button:CreateTexture(nil, "OVERLAY", nil, 6)
		overlay.Tint:SetAllPoints(button.Icon or button)
		overlay.Tint:SetColorTexture(PLAN_COLOR.r, PLAN_COLOR.g, PLAN_COLOR.b, 0.4)
		overlay.Tint:SetBlendMode("ADD")
		-- Above the button, so Blizzard's own rank number stays visible.
		overlay.Text = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
		overlay.Text:SetPoint("BOTTOM", button, "TOP", 0, -6)
		overlay.Text:SetTextColor(PLAN_COLOR:GetRGB())
		-- Below the button: the levels at which the planned ranks are due.
		overlay.Level = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		overlay.Level:SetPoint("TOP", button, "BOTTOM", 0, 5)
		overlay.Level:SetTextColor(PLAN_COLOR:GetRGB())
		-- Around the button: the talent the next free point belongs to, pulsing.
		overlay.Next = button:CreateTexture(nil, "OVERLAY", nil, 7)
		overlay.Next:SetTexture([[Interface\Buttons\UI-ActionButton-Border]])
		overlay.Next:SetBlendMode("ADD")
		overlay.Next:SetVertexColor(PLAN_COLOR:GetRGB())
		overlay.Next:SetPoint("CENTER", button, "CENTER", 0, 0)
		overlay.Next:SetSize(ns.Number(button:GetWidth(), 40) * 1.8, ns.Number(button:GetHeight(), 40) * 1.8)
		overlay.Next:Hide()
		overlay.Pulse = overlay.Next:CreateAnimationGroup()
		overlay.Pulse:SetLooping("BOUNCE")
		local fade = overlay.Pulse:CreateAnimation("Alpha")
		fade:SetFromAlpha(1)
		fade:SetToAlpha(0.35)
		fade:SetDuration(0.8)
		button.fpPlan = overlay
	end
	return overlay
end

-- Rules of the classic talent trees: each row needs 5 points in rows above
-- it in the same tree, and a talent behind an arrow needs its source talent
-- at full rank. Rows come from the node positions of the whole tree.
local POINTS_PER_ROW = 5
local ROW_TOLERANCE = 50 -- node positions of one row may differ by a few units
local SUFFICIENT_EDGE, REQUIRED_EDGE = Enum.TraitEdgeType.SufficientForAvailability, Enum.TraitEdgeType.RequiredForAvailability

local function BuildTreeState(frame, configID)
	local nodes, rowsY, names = {}, {}, {}
	for button in frame:EnumerateAllTalentButtons() do
		local nodeID = button.GetNodeID and button:GetNodeID()
		local node = nodeID and C_Traits.GetNodeInfo(configID, nodeID)
		if node and node.maxRanks and node.maxRanks > 0 and node.isVisible ~= false then
			node.ID = node.ID or nodeID
			node.posY = node.posY or 0
			nodes[nodeID] = node
			rowsY[node.posY] = true
			names[nodeID] = button.GetName and button:GetName()
		end
	end
	local sorted = {}
	for y in pairs(rowsY) do
		sorted[#sorted + 1] = y
	end
	table.sort(sorted)
	-- Positions that differ by a few units belong to one row (some trees have 2120 next to 2130).
	local rowOf, row, previous = {}, -1, nil
	for _, y in ipairs(sorted) do
		if not previous or y - previous > ROW_TOLERANCE then
			row = row + 1
		end
		rowOf[y] = row
		previous = y
	end
	-- Match the same tree indices as the gear scorer. Positions are a fallback for
	-- nodes that do not report a display group.
	local groups = ns.TalentGroups(configID)
	local groupIndex = {}
	for index, group in ipairs(groups) do
		groupIndex[group.groupID] = index
	end
	local xs = {}
	for _, node in pairs(nodes) do
		xs[ns.Number(node.posX, 0)] = true
	end
	local sortedX = {}
	for x in pairs(xs) do
		sortedX[#sortedX + 1] = x
	end
	table.sort(sortedX)
	local gaps = {}
	for i = 2, #sortedX do
		gaps[#gaps + 1] = sortedX[i] - sortedX[i - 1]
	end
	local ordered = { unpack(gaps) }
	table.sort(ordered)
	local median = ordered[math.ceil(#ordered / 2)] or 0
	-- Split at the (at most two) biggest gaps that are far above the usual column distance.
	local limit = math.max(ordered[#ordered - 1] or 0, median * 2.5)
	local specOf, spec = {}, 1
	for i, x in ipairs(sortedX) do
		if i > 1 and gaps[i - 1] >= limit and gaps[i - 1] > median * 2.5 then
			spec = spec + 1
		end
		specOf[x] = spec
	end
	for _, node in pairs(nodes) do
		for _, groupID in ipairs(node.groupIDs or {}) do
			local index = groupIndex[groupID]
			if index then
				node.fpSpec = index
				break
			end
		end
		node.fpSpec = node.fpSpec or specOf[ns.Number(node.posX, 0)]
	end
	return nodes, rowOf, names
end

-- The tree is read once per change: every event that changes ranks or the plan bumps planStamp
-- (QueuePlanUpdate), tooltips and updates in between reuse the same reading.
local planStamp = 0
local treeCache

local function TreeState(frame, configID)
	local cache = treeCache
	local previewing = P.IsPreviewing()
	local viewClass = P.ViewingClass()
	if cache and cache.stamp == planStamp and cache.configID == configID and cache.frame == frame
		and cache.previewing == previewing and cache.viewClass == viewClass then
		return cache.nodes, cache.rowOf, cache.names
	end
	local nodes, rowOf, names
	if previewing and P.PreviewTreeState then
		nodes, rowOf, names = P.PreviewTreeState(configID)
	else
		nodes, rowOf, names = BuildTreeState(frame, configID)
	end
	treeCache = { stamp = planStamp, configID = configID, frame = frame, previewing = previewing,
		viewClass = viewClass, nodes = nodes, rowOf = rowOf, names = names }
	return nodes, rowOf, names
end

local function Effective(node, plan)
	return math.max(node.ranksPurchased or 0, plan[node.ID] or 0)
end

local function RankDescription(entryID, rank)
	local ok, description = pcall(C_Traits.GetTraitDescription, entryID, rank)
	if ok and type(description) == "string" and not ns.Secret(description) then
		return description
	end
end

-- Points of the whole plan: what is learned already counts with the planned ranks.
local function TotalPoints(nodes, plan)
	local total = 0
	for _, node in pairs(nodes) do
		total = total + Effective(node, plan)
	end
	return total
end

-- Something planned that is not learned yet.
local function HasPending(nodes, plan)
	for nodeID, ranks in pairs(plan) do
		local node = nodes[nodeID]
		if node and ranks > (node.ranksPurchased or 0) then
			return true
		end
	end
	return false
end

-- Points in the rows above a row, per tree, and the arrows that lead to a node: worked out once per
-- reading of the tree and state of the plan, not for every talent that is checked.
local spentContext = setmetatable({}, { __mode = "k" })
local incomingContext = setmetatable({}, { __mode = "k" })

local function GroupOf(candidate)
	return candidate.fpSpec or (candidate.groupIDs and candidate.groupIDs[1])
end

-- A cheap fingerprint of a plan: changes whenever a rank is added, removed or changed.
local function PlanSignature(plan)
	local signature = 0
	for nodeID, ranks in pairs(plan) do
		signature = signature + nodeID * (ranks + 1)
	end
	return signature
end

local function SpentAbove(nodes, rowOf, plan, group, row)
	local context = spentContext[nodes]
	local signature = PlanSignature(plan)
	if not context or context.plan ~= plan or context.signature ~= signature then
		context = { plan = plan, signature = signature, perRow = {} }
		for _, other in pairs(nodes) do
			local otherGroup = GroupOf(other)
			local rows = context.perRow[otherGroup]
			if not rows then
				rows = {}
				context.perRow[otherGroup] = rows
			end
			local otherRow = rowOf[other.posY] or 0
			rows[otherRow] = (rows[otherRow] or 0) + Effective(other, plan)
		end
		spentContext[nodes] = context
	end
	local total = 0
	for otherRow, points in pairs(context.perRow[group] or {}) do
		if otherRow < row then
			total = total + points
		end
	end
	return total
end

local function IncomingEdges(nodes, nodeID)
	local map = incomingContext[nodes]
	if not map then
		map = {}
		for _, source in pairs(nodes) do
			for _, edge in ipairs(source.visibleEdges or {}) do
				local list = map[edge.targetNode]
				if not list then
					list = {}
					map[edge.targetNode] = list
				end
				list[#list + 1] = { source = source, type = edge.type }
			end
		end
		incomingContext[nodes] = map
	end
	return map[nodeID]
end

-- nil if the node may carry `rank` with the given plan, else a message.
local function CheckNode(nodes, rowOf, names, plan, node, rank)
	if rank <= 0 then
		return nil
	end
	local group = GroupOf(nodes[node.ID] or node)
	local row = rowOf[node.posY] or 0
	local spent = SpentAbove(nodes, rowOf, plan, group, row)
	if spent < row * POINTS_PER_ROW then
		return L.TALENTS_PLAN_NEED_POINTS:format(row * POINTS_PER_ROW - spent)
	end
	-- Arrows: every "required" source needs its full rank, of the "sufficient" ones one is enough
	-- (some trees have an arrow in both directions between two talents).
	local hasSufficient, satisfied, firstSource = false, false, nil
	for _, incoming in ipairs(IncomingEdges(nodes, node.ID) or {}) do
		local source = incoming.source
		local full = Effective(source, plan) >= source.maxRanks
		if incoming.type == REQUIRED_EDGE and not full then
			return L.TALENTS_PLAN_NEED_TALENT:format(names[source.ID] or "?")
		elseif incoming.type == SUFFICIENT_EDGE then
			hasSufficient = true
			satisfied = satisfied or full
			-- The one a player means is the talent above.
			if not firstSource or (source.posY or 0) < (firstSource.posY or 0) then
				firstSource = source
			end
		end
	end
	if hasSufficient and not satisfied then
		return L.TALENTS_PLAN_NEED_TALENT:format(names[firstSource.ID] or "?")
	end
	return nil
end

local function CheckPlan(nodes, rowOf, names, plan)
	for nodeID, node in pairs(nodes) do
		local planned = plan[nodeID]
		if planned and planned > (node.ranksPurchased or 0) then
			local problem = CheckNode(nodes, rowOf, names, plan, node, planned)
			if problem then
				return problem
			end
		end
	end
	return nil
end

-- The steps of the plan in an order the rules allow, and the level of the first step. Steps the player
-- clicked keep their order; planned ranks without a step (a template, an import, a plan from before the
-- order was kept) are added tree by tree (most planned points first), row by row, from the left.
local orderSynced = setmetatable({}, { __mode = "k" })

local function PlanOrder(nodes, rowOf, names, plan)
	local order = CurrentOrder()
	local signature = PlanSignature(plan)
	local synced = orderSynced[nodes]
	if synced and synced.order == order and synced.signature == signature then
		return order, synced.firstLevel
	end
	local wanted, ranks, perTree, learnedPoints = {}, {}, {}, 0
	for nodeID, node in pairs(nodes) do
		local learned = node.ranksPurchased or 0
		if learned > 0 then
			ranks[nodeID] = learned
			learnedPoints = learnedPoints + learned
		end
		if (plan[nodeID] or 0) > learned then
			wanted[nodeID] = plan[nodeID] - learned
			local tree = GroupOf(node) or 0
			perTree[tree] = (perTree[tree] or 0) + plan[nodeID]
		end
	end
	local steps, missing = ns.TalentOrder.Reconcile(order, wanted)
	local added = {}
	for nodeID in pairs(missing) do
		added[#added + 1] = nodeID
	end
	table.sort(added, function(a, b)
		local nodeA, nodeB = nodes[a], nodes[b]
		local treeA, treeB = GroupOf(nodeA) or 0, GroupOf(nodeB) or 0
		if treeA ~= treeB then
			if perTree[treeA] ~= perTree[treeB] then
				return perTree[treeA] > perTree[treeB]
			end
			return treeA < treeB
		end
		local rowA, rowB = rowOf[nodeA.posY] or 0, rowOf[nodeB.posY] or 0
		if rowA ~= rowB then
			return rowA < rowB
		end
		local xA, xB = ns.Number(nodeA.posX, 0), ns.Number(nodeB.posX, 0)
		if xA ~= xB then
			return xA < xB
		end
		return a < b
	end)
	for _, nodeID in ipairs(added) do
		for _ = 1, missing[nodeID] do
			steps[#steps + 1] = nodeID
		end
	end
	steps = ns.TalentOrder.Repair(steps, function(nodeID, state)
		return CheckNode(nodes, rowOf, names, state, nodes[nodeID], (state[nodeID] or 0) + 1) == nil
	end, ranks)
	wipe(order)
	for index, nodeID in ipairs(steps) do
		order[index] = nodeID
	end
	local firstLevel = FIRST_TALENT_LEVEL + learnedPoints
	orderSynced[nodes] = { order = order, signature = signature, firstLevel = firstLevel }
	return order, firstLevel
end

-- A talent Blizzard still shows as locked (row or arrow) that the plan has
-- unlocked: the next rank may be planned.
local function UnlockedByPlan(node, nodes, rowOf, names, plan)
	if node.isAvailable ~= false and node.meetsEdgeRequirements ~= false then
		return false
	end
	local target = math.max(plan[node.ID] or 0, node.ranksPurchased or 0) + 1
	return target <= node.maxRanks and CheckNode(nodes, rowOf, names, plan, node, target) == nil
end

-- Why the last right-click did nothing: { nodeID =, text = }, shown in that talent's tooltip.

-- Tooltip of a talent while planning: the values of the planned rank below
-- Blizzard's own text, and what stops the next planned rank (with the plan
-- counted in), all in the colour of the plan.
local function AddPlanTooltip(button)
	if not (Talents.db.enabled and Talents.db.planner) or GameTooltip:GetOwner() ~= button then
		return
	end
	local frame = TalentsFrame()
	local configID = frame and frame:GetConfigID()
	local nodeID = button.GetNodeID and button:GetNodeID()
	local node = nodeID and configID and C_Traits.GetNodeInfo(configID, nodeID)
	if not node or not node.maxRanks or node.maxRanks == 0 then
		return
	end
	local plan = CurrentPlan()
	local planned = plan[nodeID]
	local blank = false
	local entry = node.activeEntry or node.nextEntry
	local entryID = entry and entry.entryID or (node.entryIDs and node.entryIDs[1])
	if planned and planned > (node.ranksPurchased or 0) and entryID then
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
		blank = true
		GameTooltip_AddColoredLine(GameTooltip, L.TALENTS_PLAN_RANK:format(planned, node.maxRanks), PLAN_COLOR)
		if Talents.db.planNext then
			local nodes, rowOf, names = TreeState(frame, configID)
			local levels = ns.TalentOrder.LevelTexts(PlanOrder(nodes, rowOf, names, plan))[nodeID]
			if levels then
				GameTooltip_AddColoredLine(GameTooltip, L.TALENTS_PLAN_LEVELS:format(levels), PLAN_COLOR)
			end
		end
		-- Plain lines: appended tooltip data would pile up with every change of the plan.
		local description = RankDescription(entryID, planned)
		if description then
			GameTooltip_AddHighlightLine(GameTooltip, description, true)
		end
	end
	local notes = {}
	local target = math.max(planned or 0, node.ranksPurchased or 0) + 1
	if target <= node.maxRanks then
		node.ID = node.ID or nodeID
		node.posY = node.posY or 0
		local nodes, rowOf, names = TreeState(frame, configID)
		local problem = CheckNode(nodes, rowOf, names, plan, node, target)
		if problem then
			notes[#notes + 1] = problem
		elseif UnlockedByPlan(node, nodes, rowOf, names, plan) then
			notes[#notes + 1] = L.TALENTS_PLAN_UNLOCKED
		end
	end
	if P.blocked and P.blocked.nodeID == nodeID and P.blocked.text ~= notes[1] then
		notes[#notes + 1] = P.blocked.text
	end
	if #notes > 0 then
		if not blank then
			GameTooltip_AddBlankLineToTooltip(GameTooltip)
		end
		for _, note in ipairs(notes) do
			GameTooltip_AddColoredLine(GameTooltip, L.TALENTS_PLAN_NOTE:format(note), PLAN_COLOR, true)
		end
	end
	if blank or #notes > 0 then
		GameTooltip:Show()
	end
end

local tooltipHooked = {}

local function HookPlanTooltip(button)
	if not tooltipHooked[button] and button.SetTooltipInternal then
		tooltipHooked[button] = true
		hooksecurefunc(button, "SetTooltipInternal", ns.Measured("Talents: plan tooltip", AddPlanTooltip))
	end
end

-- Builds the open tooltip of a talent again (new planned rank, reason for a refusal). Hidden first: Blizzard
-- appends the descriptions of the ranks as tooltip data, and on a tooltip that stayed open they piled up (the
-- same two descriptions once more with every click).
local function RefreshTooltip(button)
	if GameTooltip:GetOwner() == button and button.SetTooltipInternal then
		HookPlanTooltip(button)
		GameTooltip:Hide()
		button:SetTooltipInternal()
	end
end

-- The counter beside the plan buttons: only while something is planned (it counted the learned talents as a plan).
function Talents.CounterText(points, hasPlan)
	if not hasPlan or points <= 0 then
		return ""
	end
	return L.TALENTS_PLAN_COUNTER:format(points, PLAN_POINTS, FIRST_TALENT_LEVEL - 1 + points)
end

local function UpdatePlan()
	local frame = TalentsFrame()
	if not frame or not frame:IsVisible() or not frame.EnumerateAllTalentButtons then
		if P.planBar then
			P.planBar:Hide()
		end
		if P.HidePreview then
			P.HidePreview()
		end
		return
	end
	local enabled = Talents.db.enabled and Talents.db.planner
	if not (enabled and Talents.db.classSwitch) and P.IsPreviewing() and P.ResetPreviewClass then
		P.ResetPreviewClass()
		return
	end
	local previewing = P.IsPreviewing()
	local configID = P.ActiveConfigID(frame)
	local plan = CurrentPlan()
	local nodes, levels, nextID
	if enabled and configID then
		local rowOf, names
		nodes, rowOf, names = TreeState(frame, configID)
		local order, firstLevel = PlanOrder(nodes, rowOf, names, plan)
		if Talents.db.planNext then
			levels = ns.TalentOrder.LevelTexts(order, firstLevel)
			nextID = (not previewing) and order[1] and Talents.UnspentPoints() > 0 and order[1] or nil
		end
	end
	local pending = nodes and HasPending(nodes, plan) or false
	if previewing and enabled and P.UpdatePreview then
		P.UpdatePreview(frame, nodes or {}, levels, plan)
	else
		if P.HidePreview then
			P.HidePreview()
		end
		for button in frame:EnumerateAllTalentButtons() do
			HookPlanTooltip(button)
			local nodeID = button.GetNodeID and button:GetNodeID()
			local planned = enabled and nodeID and plan[nodeID]
			if planned or button.fpPlan then
				local overlay = PlanOverlay(button)
				local node = planned and configID and C_Traits.GetNodeInfo(configID, nodeID)
				if node and planned then
					overlay.Text:SetFormattedText("%d/%d", planned, node.maxRanks)
					overlay.Text:Show()
					overlay.Tint:SetShown(planned > node.ranksPurchased)
				else
					overlay.Text:Hide()
					overlay.Tint:Hide()
				end
				overlay.Level:SetText(levels and levels[nodeID] or "")
				local isNext = nextID ~= nil and nodeID == nextID
				overlay.Next:SetShown(isNext)
				if isNext then
					overlay.Pulse:Play()
				else
					overlay.Pulse:Stop()
				end
			end
		end
	end
	if P.planBar then
		local points = nodes and TotalPoints(nodes, plan) or 0
		local planner = enabled and true or false
		-- Without the planner the bar is only the menu, which then still exports.
		P.planBar:SetShown(Talents.db.enabled and true or false)
		local classWidth = P.UpdateClassButton and P.UpdateClassButton(planner) or 0
		P.planBar.Menu:SetText(planner and P.ActiveBuild().name or L.TALENTS_EXPORT)
		local menuWidth = ns.Number(P.planBar.Menu:GetTextWidth(), 60) + 24
		P.planBar.Menu:SetWidth(menuWidth)
		P.planBar.Apply:SetShown(planner)
		P.planBar.Clear:SetShown(planner)
		P.planBar.Counter:SetText(planner and Talents.CounterText(points, next(plan) ~= nil) or "")
		P.planBar:SetWidth(classWidth + menuWidth + 4 + PLAN_BUTTON_SIZE * 2 + 14 + ns.Number(P.planBar.Counter:GetStringWidth(), 0))
		P.planBar.Apply:SetEnabled(pending and not previewing)
		P.planBar.Clear:SetEnabled(next(plan) ~= nil)
	end
end

-- What is planned or learned, saved as a plan of its own under a name (the active plan stays the active one).
local function StoreTemplate(name, ranks, order)
	if name == "" then
		name = date("%d.%m. %H:%M")
	end
	local build = ns.TalentBuilds.Add(P.BuildList(), Talents.db, name, ns.TalentBuilds.ParseRanks(ranks), order)
	ns.Print(L.TALENTS_TEMPLATE_SAVED:format(build.name, ns.TalentBuilds.Points(build)))
end

function P.SavePlanTemplate()
	local frame = TalentsFrame()
	local configID = frame and frame:IsVisible() and P.ActiveConfigID(frame)
	if not configID then
		ns.Print(L.TALENTS_TEMPLATE_BAD:format(L.TALENTS_TEMPLATE_CLOSED))
		return
	end
	local nodes = TreeState(frame, configID)
	local plan, parts = CurrentPlan(), {}
	for nodeID, node in pairs(nodes) do
		local rank = Effective(node, plan)
		if rank > 0 then
			parts[#parts + 1] = { nodeID, rank }
		end
	end
	if #parts == 0 then
		ns.Print(L.TALENTS_TEMPLATE_EMPTY)
		return
	end
	table.sort(parts, function(a, b)
		return a[1] < b[1]
	end)
	for index, part in ipairs(parts) do
		parts[index] = part[1] .. ":" .. part[2]
	end
	local ranks = table.concat(parts, ",")
	local order = { unpack(CurrentOrder()) }
	ns.ShowEditWindow("TemplateName", L.TALENTS_TEMPLATE_SAVE, "", SAVE, function(name)
		StoreTemplate(name, ranks, order)
	end, L.TALENTS_NAME_HINT)
end

-- Blizzard's loadout text for the learned ranks plus the plan: the game's own writer reads only
-- what is learned, so the same bit stream is written here from the wanted ranks (format:
-- Blizzard_ClassTalentImportExport.lua). Granted nodes stay granted, choice nodes keep their
-- active entry.
local function LoadoutString(frame, plan)
	local configID, treeID = P.ActiveConfigID(frame), P.ActiveTreeID(frame)
	local _, _, viewSpecID = P.ViewingClass()
	local stream = ExportUtil.MakeExportDataStream()
	stream:AddValue(8, C_Traits.GetLoadoutSerializationVersion())
	stream:AddValue(16, viewSpecID or (frame.GetSpecID and frame:GetSpecID()) or 0)
	for _, value in ipairs(C_Traits.GetTreeHash(treeID)) do
		stream:AddValue(8, value)
	end
	for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID)) do
		local node = C_Traits.GetNodeInfo(configID, nodeID)
		local maxRanks = node and node.maxRanks or 0
		local granted = node and (node.activeRank or 0) - (node.ranksPurchased or 0) > 0
		local ranks = math.min(math.max(node and node.ranksPurchased or 0, plan[nodeID] or 0), maxRanks)
		stream:AddValue(1, (granted or ranks > 0) and 1 or 0)
		if granted or ranks > 0 then
			stream:AddValue(1, ranks > 0 and 1 or 0)
			if ranks > 0 then
				local partial = ranks ~= maxRanks
				stream:AddValue(1, partial and 1 or 0)
				if partial then
					stream:AddValue(6, ranks)
				end
				local choice = node.type == Enum.TraitNodeType.Selection or node.type == Enum.TraitNodeType.SubTreeSelection
				stream:AddValue(1, choice and 1 or 0)
				if choice then
					local index = 1
					for i, entryID in ipairs(node.entryIDs or {}) do
						if node.activeEntry and entryID == node.activeEntry.entryID then
							index = i
						end
					end
					stream:AddValue(2, math.min(index, 4) - 1)
				end
			end
		end
	end
	return stream:GetExportString()
end

-- The plan (and what is learned) as Blizzard's loadout text.
function P.ExportPlan()
	local frame = TalentsFrame()
	if not frame or not P.ActiveConfigID(frame) then
		ns.Print(L.TALENTS_ERROR_CLOSED)
		return
	end
	local ok, text = pcall(LoadoutString, frame, Talents.db.planner and CurrentPlan() or {})
	if not ok or type(text) ~= "string" then
		ns.Print(L.TALENTS_EXPORT_FAILED, tostring(text))
		return
	end
	ns.ShowEditWindow("BuildExport", L.TALENTS_EXPORT_PLAN, text, CLOSE, nil, L.TALENTS_EXPORT_HINT)
end

local updatePending = false
local function QueuePlanUpdate()
	planStamp = planStamp + 1
	if not updatePending then
		updatePending = true
		ns.After("Talents: QueuePlanUpdate (timer)", 0, function()
			updatePending = false
			UpdatePlan()
		end)
	end
end

function P.ActivatePlan(id)
	Talents.cdb.activeBuild[PlanKey()] = id
	QueuePlanUpdate()
end

local function Trimmed(text)
	return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function P.NewPlan()
	ns.ShowEditWindow("TemplateName", L.TALENTS_PLAN_NEW, "", SAVE, function(name)
		name = Trimmed(name)
		P.ActivatePlan(ns.TalentBuilds.Add(P.BuildList(), Talents.db, name ~= "" and name or date("%d.%m. %H:%M")).id)
	end, L.TALENTS_NAME_HINT)
end

function P.RenamePlan()
	local build = P.ActiveBuild()
	ns.ShowEditWindow("TemplateName", L.TALENTS_PLAN_RENAME, build.name, SAVE, function(name)
		name = Trimmed(name)
		if name ~= "" then
			build.name = ns.TalentBuilds.UniqueName(P.BuildList(), name, build)
			QueuePlanUpdate()
		end
	end)
end

-- Takes the active plan out of the list; the first of the others becomes the active one.
function P.RemovePlan()
	local build = P.ActiveBuild()
	ns.TalentBuilds.Remove(P.BuildList(), build.id)
	ns.Print(L.TALENTS_PLAN_REMOVED:format(build.name))
	QueuePlanUpdate()
end

-- A plan from outside (standard distribution, link, import code) becomes a plan of its own and the active
-- one. An active plan with nothing in it is used for it instead of being left behind.
local function StorePlan(name, ranks, order)
	local list, build = P.BuildList(), P.ActiveBuild()
	if next(build.ranks) == nil then
		build.name = ns.TalentBuilds.UniqueName(list, name, build)
		build.ranks, build.order = ranks, order or {}
	else
		P.ActivatePlan(ns.TalentBuilds.Add(list, Talents.db, name, ranks, order).id)
	end
end

-- Makes a plan of a template (standard distribution, link):
-- only when all its talents exist in this tree and the rules allow it.
function P.ApplyTemplate(preset, name)
	local frame = TalentsFrame()
	local configID = frame and frame:IsVisible() and P.ActiveConfigID(frame)
	if not configID then
		ns.Print(L.TALENTS_TEMPLATE_BAD:format(L.TALENTS_TEMPLATE_CLOSED))
		return
	end
	local nodes, rowOf, names = TreeState(frame, configID)
	local plan, points = {}, 0
	for nodeText, rankText in preset.ranks:gmatch("(%d+):(%d+)") do
		local nodeID, rank = tonumber(nodeText), tonumber(rankText)
		local node = nodes[nodeID]
		if not node then
			ns.Print(L.TALENTS_TEMPLATE_BAD:format(L.TALENTS_TEMPLATE_OTHER_TREE))
			return
		end
		plan[nodeID] = math.min(rank, node.maxRanks)
		points = points + plan[nodeID]
	end
	local problem = CheckPlan(nodes, rowOf, names, plan)
	if problem then
		ns.Print(L.TALENTS_TEMPLATE_BAD:format(problem))
		return
	end
	StorePlan(name, plan, preset.order)
	QueuePlanUpdate()
	ns.Print(L.TALENTS_TEMPLATE_DONE:format(name, points))
	return true
end

-- For the Talents*.lua files loaded after this one.
P.CheckNode = CheckNode
P.CheckPlan = CheckPlan
P.CurrentOrder = CurrentOrder
P.CurrentPlan = CurrentPlan
P.Effective = Effective
P.FIRST_TALENT_LEVEL = FIRST_TALENT_LEVEL
P.GroupOf = GroupOf
P.PLAN_COLOR = PLAN_COLOR
P.PLAN_MAX_LEVEL = PLAN_MAX_LEVEL
P.PLAN_POINTS = PLAN_POINTS
P.PlanOrder = PlanOrder
P.PlanOverlay = PlanOverlay
P.QueuePlanUpdate = QueuePlanUpdate
P.RankDescription = RankDescription
P.RefreshTooltip = RefreshTooltip
P.StorePlan = StorePlan
P.TotalPoints = TotalPoints
P.TreeState = TreeState
