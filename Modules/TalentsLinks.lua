-- Talents: Links of the talent calculators on the web (Forever has no import code of its own).
local _, ns = ...
local L = ns.L
local Talents = ns:GetModule("Talents")
local P = ns.TalentsPrivate
local CheckNode, CheckPlan, CurrentOrder, CurrentPlan = P.CheckNode, P.CheckPlan, P.CurrentOrder, P.CurrentPlan
local Effective, FIRST_TALENT_LEVEL, GroupOf = P.Effective, P.FIRST_TALENT_LEVEL, P.GroupOf
local PLAN_COLOR, PLAN_MAX_LEVEL, PLAN_POINTS, ParseBuild = P.PLAN_COLOR, P.PLAN_MAX_LEVEL, P.PLAN_POINTS, P.ParseBuild
local PlanOrder, QueuePlanUpdate, RankDescription = P.PlanOrder, P.QueuePlanUpdate, P.RankDescription
local RefreshTooltip, ShowBuildMenu, StorePlan, TalentsFrame = P.RefreshTooltip, P.ShowBuildMenu, P.StorePlan, P.TalentsFrame
local TotalPoints, TreeState, playerClass, playerClassName = P.TotalPoints, P.TreeState, P.playerClass, P.playerClassName

---------------------------------------------------------------------------
-- Links of the talent calculators on the web (Forever has no import code of its own).
-- Wowhead: …/forever/talent-calc/shaman/vkndmh-05203001-053020001_t0/2BCeej1BEcch: ranks by position,
-- then the optional pick order (a tree number followed by one token per point or full talent).
-- Icy Veins: …/wow-forever/paladin-talent-calculator#tc-33Oy1~70888-…: one character per point spent; which
-- character stands for which talent is the site's own choice (LINK_IDS: per class and tree the characters of the
-- talents, row by row from the left; read from the site's calculator, data version 70888-0650090c).
---------------------------------------------------------------------------
-- The position alphabets from Wowhead's TalentCalcClassic URL format.
local WOWHEAD_ORDER_POINT = "abcdefghjkmnpqrstvwzxyilou468-~!"
local WOWHEAD_ORDER_FULL = "ABCDEFGHJKMNPQRSTVWZXYILOU579_^."

local LINK_IDS = {
	DRUID = { "0123456789abcdef", "ghijklmnopsrqtvwyxzu", "ABCDEFGHIJKLMNOP" },
	HUNTER = { "0123546789abcdef", "ghijklmnopqrstuv", "wxyzABCDEFGHIJKLMN" },
	MAGE = { "023456789abcdefghi", "klmnopqrjstuvwxyz", "ABCDEFGHIJKLMNOPQR" },
	PALADIN = { "3O2748baAc96edPfg", "1ijkptsohqnl0wuvm", "xyzBDC5EFGHIQKJLN" },
	PRIEST = { "0123456789abcdefgh", "ijklmnopqrstuvwxy", "zABCDEFGHIJKLMNOP" },
	ROGUE = { "0123754c89abRgefd", "hijklmpno6qrvwStusx", "BzALyEDFJKCGOIMNPQ" },
	SHAMAN = { "0123456789abcdef", "ghijkmnopqrsltuvwx", "yzABCDEFGHIJKLMN" },
	WARLOCK = { "0123456789abcdefg", "hijklmnopqrstuvwxyz", "ABCDEFGHIJKLMNOP" },
	WARRIOR = { "0123456789abcdefg", "hijklmnqoQrstwupvx", "yzABCDEFGHIJKLMNOP" },
}

-- Whether a text is a link of one of the calculators.
function Talents.IsLink(text)
	return type(text) == "string" and (text:find("talent%-calc/", 1) or text:find("%-talent%-calculator", 1)) and true or false
end

-- Reads a link for a class (file name, "PALADIN"): the ranks by place and, as a third result, the Wowhead order code.
-- Without a result the reason: "class" (another class), "format" (not readable).
function Talents.ParseLink(text, class)
	local trees = { {}, {}, {} }
	local slug, code, suffix = text:match("talent%-calc/(%a+)/([^/%s%?#]+)([^%s%?#]*)")
	if slug then
		if slug:upper() ~= class then
			return nil, "class"
		end
		local digits = code:gsub("_.*$", ""):match("^%a*([%d%-]*)$")
		if not digits or digits == "" then
			return nil, "format"
		end
		local tree = 0
		for part in (digits .. "-"):gmatch("(%d*)%-") do
			tree = tree + 1
			if tree > 3 then
				return nil, "format"
			end
			for place = 1, #part do
				trees[tree][place] = tonumber(part:sub(place, place))
			end
		end
		return trees, nil, suffix:match("^/([^/]+)")
	end
	local points
	slug, points = text:match("(%a+)%-talent%-calculator#tc%-(%w+)")
	if not slug then
		return nil, "format"
	elseif slug:upper() ~= class then
		return nil, "class"
	end
	local ids = LINK_IDS[class]
	for index = 1, #points do
		local found = false
		for tree = 1, 3 do
			local place = ids and ids[tree]:find(points:sub(index, index), 1, true)
			if place then
				trees[tree][place] = (trees[tree][place] or 0) + 1
				found = true
				break
			end
		end
		if not found then
			return nil, "format"
		end
	end
	return trees
end

-- Translate each Wowhead step through the same tree positions as the ranks. A full-talent token
-- spends consecutive points up to the talent's maximum. Incomplete but consistent orders are
-- useful: PlanOrder fills in any planned ranks that have no step yet.
local function WowheadOrder(code, trees, ordered)
	local order, spent = {}, {}
	local tree
	for token in code:gmatch(".") do
		if token == "0" or token == "1" or token == "2" then
			tree = tonumber(token) + 1
		else
			local place = WOWHEAD_ORDER_POINT:find(token, 1, true)
			local full = not place
			place = place or WOWHEAD_ORDER_FULL:find(token, 1, true)
			local entry = tree and place and ordered[tree][place]
			if not entry then
				return nil
			end
			local id, maxRanks = entry[1], entry[2]
			local points = full and maxRanks or 1
			local rank = (spent[id] or 0) + points
			if rank > (trees[tree][place] or 0) then
				return nil
			end
			spent[id] = rank
			for _ = 1, points do
				order[#order + 1] = id
			end
		end
	end
	return #order > 0 and order or nil
end

-- The ranks by place onto the talents of the game: ordered[tree] = { { nodeID, maxRanks }, … } row by row from the
-- left. Returns the template's "nodeID:rank,…" text and point totals by tree, or nil for an incompatible link.
function Talents.LinkRanks(trees, ordered)
	local parts, points = {}, { 0, 0, 0 }
	for tree = 1, 3 do
		for place, rank in pairs(trees[tree]) do
			local entry = ordered[tree] and ordered[tree][place]
			if rank > 0 then
				if not entry or rank > entry[2] then
					return nil
				end
				parts[#parts + 1] = ("%d:%d"):format(entry[1], rank)
				points[tree] = points[tree] + rank
			end
		end
	end
	table.sort(parts)
	return table.concat(parts, ","), points
end

-- The talents of the open window by tree (left to right), row and column.
local function OrderedNodes(nodes, rowOf)
	local ordered = { {}, {}, {} }
	for nodeID, node in pairs(nodes) do
		local list = ordered[node.fpSpec or 0]
		if list then
			list[#list + 1] = { nodeID, node.maxRanks, row = rowOf[node.posY] or 0, x = ns.Number(node.posX, 0) }
		end
	end
	for _, list in ipairs(ordered) do
		table.sort(list, function(a, b)
			if a.row ~= b.row then
				return a.row < b.row
			end
			return a.x < b.x
		end)
	end
	return ordered
end

local function ImportLink(frame, configID, text)
	local viewClass, viewClassName
	if P.IsPreviewing() then
		viewClass, viewClassName = P.ViewingClass()
	else
		viewClass, viewClassName = playerClass, playerClassName
	end
	local trees, reason, orderCode = Talents.ParseLink(text, viewClass)
	if not trees then
		ns.Print(reason == "class" and L.TALENTS_LINK_CLASS or L.TALENTS_LINK_FORMAT)
		return
	end
	local nodes, rowOf = TreeState(frame, configID)
	local ordered = OrderedNodes(nodes, rowOf)
	local ranks, points = Talents.LinkRanks(trees, ordered)
	if not ranks or ranks == "" then
		ns.Print(L.TALENTS_TEMPLATE_BAD:format(L.TALENTS_TEMPLATE_OTHER_TREE))
		return
	end
	local order = orderCode and WowheadOrder(orderCode, trees, ordered)
	local name = L.TALENTS_LINK_NAME:format(viewClassName or viewClass, unpack(points))
	if P.ApplyTemplate({ ranks = ranks, order = order }, name) and orderCode and not order then
		ns.Print(L.TALENTS_LINK_ORDER_BAD)
	end
end

-- Blizzard's loadout text into the plan (nothing is learned yet): the ✓ button learns what the
-- points allow, from the top row down and in a row from left to right; the rest stays in the plan.
function P.ImportPlan()
	local frame = TalentsFrame()
	local configID = frame and P.ActiveConfigID(frame)
	if not configID then
		ns.Print(L.TALENTS_ERROR_CLOSED)
		return
	end
	ns.ShowEditWindow("BuildImport", L.TALENTS_IMPORT_CODE, "", L.TALENTS_IMPORT, function(text)
		text = ((text or ""):gsub("%s+", ""))
		if text == "" then
			return
		end
		if Talents.IsLink(text) then
			ImportLink(frame, configID, text)
			return
		end
		local ok, entries, err = pcall(ParseBuild, frame, text)
		if not ok then
			ns.Print(L.TALENTS_IMPORT_FAILED, tostring(entries))
			return
		elseif not entries then
			ns.Print(err)
			return
		end
		local imported = {}
		for _, entry in ipairs(entries) do
			if entry.ranksPurchased and entry.ranksPurchased > 0 then
				imported[entry.nodeID] = (imported[entry.nodeID] or 0) + entry.ranksPurchased
			end
		end
		local current, points, count = {}, 0, 0
		for nodeID, rank in pairs(imported) do
			local node = C_Traits.GetNodeInfo(configID, nodeID)
			local maxRanks = node and node.maxRanks or 0
			if maxRanks > 0 then
				current[nodeID] = math.min(rank, maxRanks)
				points, count = points + current[nodeID], count + 1
			end
		end
		if count == 0 then
			ns.Print(L.TALENTS_IMPORT_EMPTY)
		else
			StorePlan(L.TALENTS_IMPORT_NAME, current)
			QueuePlanUpdate()
			ns.Print(L.TALENTS_IMPORT_DONE, points, count, FIRST_TALENT_LEVEL - 1 + points)
		end
	end, L.TALENTS_IMPORT_HINT)
end

local function AddPlanRank(nodes, rowOf, names, plan, node)
	local target = Effective(node, plan) + 1
	if target > node.maxRanks then
		return false
	end
	if TotalPoints(nodes, plan) >= PLAN_POINTS then
		return false, L.TALENTS_PLAN_FULL:format(PLAN_POINTS, PLAN_MAX_LEVEL)
	end
	local problem = CheckNode(nodes, rowOf, names, plan, node, target)
	if problem then
		return false, problem
	end
	-- The new point is the last step; what was planned before gets its steps first.
	local order = PlanOrder(nodes, rowOf, names, plan)
	order[#order + 1] = node.ID
	plan[node.ID] = target
	return true
end

local PRIMARY_STATS = { "STR", "AGI", "STA", "INT", "SPI" }

local function RecommendationGains(configID, nodes, weights)
	local stats, gains = {}, {}
	local german = GetLocale() == "deDE"
	for index, stat in ipairs(PRIMARY_STATS) do
		stats[stat] = ns.Number(select(2, UnitStat("player", index)), 0)
	end
	for _, node in ipairs(nodes) do
		local entryID = node.entryIDs and #node.entryIDs == 1 and node.entryIDs[1]
		local entry = entryID and C_Traits.GetEntryInfo(configID, entryID)
		local definition = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
		if definition and definition.spellID and C_Spell.IsSpellPassive(definition.spellID) then
			local previous, scores = nil, {}
			for rank = 1, node.maxRanks do
				local description = RankDescription(entryID, rank)
				if description and (rank == 1 or previous) then
					scores[rank] = ns.TalentSummary.RankGain(previous, description, weights, stats, german)
				end
				previous = description
			end
			if next(scores) then
				gains[node.ID] = scores
			end
		end
	end
	return gains
end

-- Keep the role's template ahead of filler. Within each priority, prefer the higher
-- marginal stat score, then use the ordered nodes to break ties.
local function FillRecommendation(nodes, rowOf, names, ordered, targets, gains, tree, targetsOnly)
	local plan, order = {}, {}
	for id, node in pairs(nodes) do
		local learned = node.ranksPurchased or 0
		if learned > 0 then
			plan[id] = learned
		end
	end
	local points = TotalPoints(nodes, plan)
	while points < PLAN_POINTS do
		local best, bestRank, bestPriority, bestGain = nil, nil, -1, 0
		for _, node in ipairs(ordered) do
			local id = node.ID
			local rank = (plan[id] or 0) + 1
			local inTemplate = rank <= (targets[id] or 0)
			if rank <= node.maxRanks and (inTemplate or not targetsOnly) then
				local priority = (inTemplate and 2 or 0) + (GroupOf(node) == tree and 1 or 0)
				local gain = gains[id] and gains[id][rank] or 0
				if (priority > bestPriority or (priority == bestPriority and gain > bestGain))
					and not CheckNode(nodes, rowOf, names, plan, node, rank) then
					best, bestRank, bestPriority, bestGain = id, rank, priority, gain
				end
			end
		end
		if not best then
			break
		end
		plan[best] = bestRank
		order[#order + 1] = best
		points = points + 1
	end
	if points == PLAN_POINTS then
		return plan, order
	end
end

-- Trade measured bonuses in the same row and tree. This preserves the tree split,
-- the points available to unlock later rows, and talents whose effects need the template.
local function ImproveRecommendation(nodes, rowOf, names, ordered, plan, gains)
	local scored = {}
	for _, node in ipairs(ordered) do
		if gains[node.ID] then
			scored[#scored + 1] = node
		end
	end
	local changed = false
	for _ = 1, PLAN_POINTS do
		local take, give, improvement = nil, nil, 0
		for _, to in ipairs(scored) do
			local toRank = plan[to.ID] or 0
			local nextGain = gains[to.ID][toRank + 1]
			if nextGain and nextGain > 0 then
				for _, from in ipairs(scored) do
					local fromRank = plan[from.ID] or 0
					local oldGain = gains[from.ID][fromRank]
					if from ~= to and oldGain and nextGain - oldGain > improvement and fromRank > (from.ranksPurchased or 0)
						and GroupOf(from) == GroupOf(to) and rowOf[from.posY] == rowOf[to.posY] then
						local oldTarget = plan[to.ID]
						plan[to.ID], plan[from.ID] = toRank + 1, fromRank - 1
						if not CheckPlan(nodes, rowOf, names, plan) then
							take, give, improvement = to.ID, from.ID, nextGain - oldGain
						end
						plan[to.ID], plan[from.ID] = oldTarget, fromRank
					end
				end
			end
		end
		if not take then
			break
		end
		local remaining = plan[give] - 1
		plan[take], plan[give] = (plan[take] or 0) + 1, remaining > 0 and remaining or nil
		changed = true
	end
	return changed
end

function P.RecommendPlan()
	local frame = TalentsFrame()
	local configID = frame and frame:IsVisible() and P.ActiveConfigID(frame)
	if not (Talents.db.enabled and Talents.db.planner and configID) then
		return
	end
	local viewClass = P.ViewingClass()
	local previewing = P.IsPreviewing()
	local weights, treeName, tree, presetIndex
	if previewing then
		weights, treeName, tree, presetIndex = {}, nil, 1, 1
	else
		weights, treeName, tree, presetIndex = ns.StatWeights()
	end
	local nodes, rowOf, names = TreeState(frame, configID)
	local ordered = {}
	for _, node in pairs(nodes) do
		ordered[#ordered + 1] = node
	end
	table.sort(ordered, function(a, b)
		local aRow, bRow = rowOf[a.posY] or 0, rowOf[b.posY] or 0
		if aRow ~= bRow then
			return aRow > bRow
		end
		return a.ID < b.ID
	end)

	local presets = ns.TalentPresets and ns.TalentPresets[viewClass]
	local preset = presets and presets[presetIndex or tree]
	local targets = ns.TalentBuilds.ParseRanks(preset and preset.ranks)
	-- Simulated worth of every talent point for this template; the stat comparison only knows plain stat bonuses.
	local values = ns.TalentValues and ns.TalentValues[viewClass]
	local gains = values and values[presetIndex or tree] or RecommendationGains(configID, ordered, weights)
	-- Use the audited allocation where it fits the character's learned points.
	-- A local stat comparison cannot measure the effect on the entire build.
	local compatible = preset ~= nil
	for id, node in pairs(nodes) do
		if (node.ranksPurchased or 0) > (targets[id] or 0) then
			compatible = false
			break
		end
	end
	local plan, order
	if compatible then
		plan, order = FillRecommendation(nodes, rowOf, names, ordered, targets, gains, tree, true)
	end
	if not plan then
		plan, order = FillRecommendation(nodes, rowOf, names, ordered, targets, gains, tree)
		if plan then
			local improved = CopyTable(plan)
			if ImproveRecommendation(nodes, rowOf, names, ordered, improved, gains) then
				local revised, revisedOrder = FillRecommendation(nodes, rowOf, names, ordered, improved, gains, tree, true)
				if revised then
					plan, order = revised, revisedOrder
				end
			end
		end
	end
	if not plan then
		ns.Print(L.TALENTS_RECOMMEND_INCOMPLETE:format(PLAN_POINTS))
		return
	end

	local label = preset and (GetLocale() == "deDE" and preset.de or preset.en) or treeName
	local name = L.TALENTS_RECOMMEND_NAME:format(PLAN_MAX_LEVEL)
	if label and not ns.Secret(label) then
		name = name .. " (" .. label .. ")"
	end
	StorePlan(name, plan, order)
	QueuePlanUpdate()
	ns.Print(L.TALENTS_TEMPLATE_DONE:format(P.ActiveBuild().name, PLAN_POINTS))
end

local function RemovePlanRank(nodes, rowOf, names, plan, node)
	local nodeID = node.ID
	local planned = plan[nodeID] or 0
	local learned = node.ranksPurchased or 0
	if math.max(planned, learned) <= learned then
		plan[nodeID] = nil
		if learned > 0 then
			return false, L.TALENTS_PLAN_LEARNED
		end
		return false
	end
	local target = math.max(planned, learned) - 1
	local old = plan[nodeID]
	plan[nodeID] = target > learned and target or nil
	local problem = CheckPlan(nodes, rowOf, names, plan)
	plan[nodeID] = old
	if problem then
		return false, L.TALENTS_PLAN_REMOVE_BLOCKED
	end
	ns.TalentOrder.RemoveLast(CurrentOrder(), nodeID)
	plan[nodeID] = target > learned and target or nil
	return true
end

local function ApplyNodeAction(nodes, rowOf, names, node, action)
	local build = P.ActiveBuild()
	local plan = build.ranks
	P.PlanUndo.Push(build)
	local changed, problem = false, nil
	if action == "add" then
		changed, problem = AddPlanRank(nodes, rowOf, names, plan, node)
	elseif action == "remove" then
		changed, problem = RemovePlanRank(nodes, rowOf, names, plan, node)
	elseif action == "max" then
		while Effective(node, plan) < node.maxRanks do
			local ok, err = AddPlanRank(nodes, rowOf, names, plan, node)
			if not ok then
				problem = not changed and err or nil
				break
			end
			changed = true
		end
	elseif action == "clear" then
		local learned = node.ranksPurchased or 0
		while math.max(plan[node.ID] or 0, learned) > learned do
			local ok, err = RemovePlanRank(nodes, rowOf, names, plan, node)
			if not ok then
				problem = not changed and err or nil
				break
			end
			changed = true
		end
		if not changed and not problem and learned > 0 then
			problem = L.TALENTS_PLAN_LEARNED
		end
	end
	if not changed then
		P.PlanUndo.Pop(build)
	end
	return changed, problem
end
P.ApplyNodeAction = ApplyNodeAction

function P.UndoPlan()
	if P.PlanUndo.Pop(P.ActiveBuild()) then
		P.blocked = nil
		QueuePlanUpdate()
	end
end

local function HandlePlanEdit(button, input)
	if IsControlKeyDown() or not (Talents.db.enabled and Talents.db.planner) then
		return
	end
	local frame = TalentsFrame()
	-- Buttons of other talent windows (the Legacy trees) have planners of their own.
	if button.GetTalentFrame and frame and button:GetTalentFrame() ~= frame then
		return
	end
	local action
	if input == "LeftButton" then
		if IsShiftKeyDown() then
			if ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow() and button.GetSpellID and ChatFrameUtil and ChatFrameUtil.InsertLink then
				local link = C_Spell.GetSpellLink(button:GetSpellID())
				if link then
					ChatFrameUtil.InsertLink(link)
					return
				end
			end
			action = "max"
		else
			action = "add"
		end
	elseif input == "RightButton" then
		action = IsShiftKeyDown() and "clear" or "remove"
	elseif input == "WheelUp" then
		action = "add"
	elseif input == "WheelDown" then
		action = "remove"
	else
		return
	end
	local nodeID = button.GetNodeID and button:GetNodeID()
	local configID = frame and frame:GetConfigID()
	local node = nodeID and configID and C_Traits.GetNodeInfo(configID, nodeID)
	if not node or not node.maxRanks or node.maxRanks == 0 then
		return
	end
	node.ID = node.ID or nodeID
	local nodes, rowOf, names = TreeState(frame, configID)
	P.blocked = nil
	local changed, problem = ApplyNodeAction(nodes, rowOf, names, node, action)
	if not changed then
		if problem then
			P.blocked = { nodeID = nodeID, text = problem }
			RefreshTooltip(button)
		end
		return
	end
	QueuePlanUpdate()
	RefreshTooltip(button)
end
P.HandlePlanEdit = HandlePlanEdit

local function OnTalentClick(_, button, mouseButton)
	if mouseButton ~= "RightButton" or IsControlKeyDown() or not (Talents.db.enabled and Talents.db.planner) then
		return
	end
	local frame = TalentsFrame()
	-- Buttons of other talent windows (the Legacy trees) have planners of their own.
	if button.GetTalentFrame and frame and button:GetTalentFrame() ~= frame then
		return
	end
	local nodeID = button.GetNodeID and button:GetNodeID()
	local configID = frame and frame:GetConfigID()
	local node = nodeID and configID and C_Traits.GetNodeInfo(configID, nodeID)
	if not node or not node.maxRanks or node.maxRanks == 0 then
		return
	end
	node.ID = node.ID or nodeID
	local plan, order = CurrentPlan(), CurrentOrder()
	local nodes, rowOf, names = TreeState(frame, configID)
	P.blocked = nil
	local function Refuse(text)
		-- The reason shows in the talent's tooltip, rebuilt below.
		P.blocked = { nodeID = nodeID, text = text }
		RefreshTooltip(button)
	end
	local action
	if IsShiftKeyDown() then
		action = "remove"
	elseif button.CanRefundRank and button:CanRefundRank() then
		return -- Blizzard refunds a staged rank with this click
	else
		action = "add"
	end
	local changed, problem = ApplyNodeAction(nodes, rowOf, names, node, action)
	if not changed then
		if problem then
			Refuse(problem)
		elseif action == "remove" and plan[nodeID] then
			plan[nodeID] = nil
			QueuePlanUpdate()
		end
		return
	end
	if order then
		QueuePlanUpdate()
	end
	-- Rebuild the open tooltip with the new planned rank.
	RefreshTooltip(button)
end

-- Buys the planned ranks the points allow, in the order of the plan; Blizzard's talent window shows
-- them as pending until they are confirmed with its button.
function P.ApplyPlan()
	if P.IsPreviewing() then
		ns.Print(L.TALENTS_CLASS_PREVIEW_NO_APPLY)
		return
	end
	local configID = C_ClassTalents.GetActiveConfigID()
	local frame = TalentsFrame()
	if InCombatLockdown() or not configID or not C_SpecializationInfo.HasPlayerEarnedATalentPoint()
		or (frame and frame.IsLocked and frame:IsLocked()) then
		ns.Print(L.TALENTS_ERROR_FRAME)
		return
	end
	if not (frame and frame.EnumerateAllTalentButtons) then
		ns.Print(L.TALENTS_ERROR_CLOSED)
		return
	end
	-- Point by point in the order of the plan, as far as the points go.
	local nodes, rowOf, names = TreeState(frame, configID)
	for _, nodeID in ipairs(PlanOrder(nodes, rowOf, names, CurrentPlan())) do
		if not C_Traits.PurchaseRank(configID, nodeID) then
			break
		end
	end
	ns.Print(L.TALENTS_PLAN_STAGED)
	QueuePlanUpdate()
end

function Talents:CurrentPlan()
	return CurrentPlan()
end

function Talents:QueuePlanUpdate()
	QueuePlanUpdate()
end

function Talents:ApplyPlan()
	P.ApplyPlan()
end

function P.ClearPlan()
	local build = P.ActiveBuild()
	if next(build.ranks) ~= nil then
		P.PlanUndo.Push(build)
	end
	wipe(build.ranks)
	wipe(build.order)
	QueuePlanUpdate()
end

-- The talents at their planned or learned rank, tree by tree from the top left. learnedOnly: without the plan.
local function SummaryTalents(configID, nodes, names, plan, learnedOnly)
	local ordered, talents, points = {}, {}, 0
	for _, node in pairs(nodes) do
		ordered[#ordered + 1] = node
	end
	table.sort(ordered, function(a, b)
		local groupA, groupB = GroupOf(a) or 0, GroupOf(b) or 0
		if groupA ~= groupB then
			return groupA < groupB
		end
		local yA, yB = a.posY or 0, b.posY or 0
		if yA ~= yB then
			return yA < yB
		end
		return (a.posX or 0) < (b.posX or 0)
	end)
	for _, node in ipairs(ordered) do
		local rank = learnedOnly and (node.ranksPurchased or 0) or Effective(node, plan)
		local entryID = node.activeEntry and node.activeEntry.entryID or (node.entryIDs and node.entryIDs[1]) or node.fpEntryID
		if rank > 0 and entryID then
			points = points + rank
			local entry = C_Traits.GetEntryInfo(configID, entryID)
			local definition = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
			local spellID = definition and definition.spellID
			talents[#talents + 1] = {
				name = names[node.ID] or ("Talent " .. tostring(node.ID)),
				text = RankDescription(entryID, rank) or "",
				passive = not spellID or C_Spell.IsSpellPassive(spellID),
			}
		end
	end
	return talents, points
end

-- The character's own hit chance, as on the character sheet (PaperDollFrame_SetHitChance); hidden in combat.
local function CurrentHit()
	local meleeRating, melee = ns.Number(GetCombatRatingBonus(CR_HIT_MELEE)), ns.Number(GetHitModifier())
	local spellRating, spell = ns.Number(GetCombatRatingBonus(CR_HIT_SPELL)), ns.Number(GetSpellHitModifier())
	return { melee = meleeRating and melee and meleeRating + melee, spell = spellRating and spell and spellRating + spell }
end

-- Mouse-over on the plan bar: what everything planned and learned always gives, added up per kind, and the
-- talents that only work for certain spells or at times by name (Shift: with their texts).
local function ShowPlanSummary(owner)
	local frame = TalentsFrame()
	local configID = frame and P.ActiveConfigID(frame)
	if not configID then
		return
	end
	local nodes, _, names = TreeState(frame, configID)
	local german = GetLocale() == "deDE"
	local talents, points = SummaryTalents(configID, nodes, names, CurrentPlan())
	local result = ns.TalentSummary.Collect(talents, german)
	local options = { class = P.ViewingClass() }
	if not P.IsPreviewing() then
		-- Learned talents are in the character's hit chance already.
		options.learned = ns.TalentSummary.Collect(SummaryTalents(configID, nodes, names, nil, true), german).sums
		options.currentHit = CurrentHit()
		options.stats = {
			INT = ns.Number(select(2, UnitStat("player", 4))),
			SPI = ns.Number(select(2, UnitStat("player", 5))),
		}
	end
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
	GameTooltip_AddColoredLine(GameTooltip, L.TALENTS_SUMMARY_TITLE:format(#talents, points), PLAN_COLOR)
	GameTooltip_AddBlankLineToTooltip(GameTooltip)
	if #talents == 0 then
		GameTooltip_AddNormalLine(GameTooltip, L.TALENTS_SUMMARY_NONE)
	else
		ns.TalentSummary.AddToTooltip(GameTooltip, result, ns.TalentSummary.Lines(result, german, options), IsShiftKeyDown())
	end
	GameTooltip:Show()
end
P.ShowPlanSummary = ShowPlanSummary

-- Top centre of the talent window, matching Blizzard's own buttons: class/plan pickers,
-- Plan-Modus toggle, Apply, Undo, Clear and the hoverable split/points summary counter.
local PLAN_BAR_POINT = { "TOP", nil, "TOP", 0, -62 }

local function CreatePlanBar(frame)
	local bar = CreateFrame("Frame", nil, frame)
	bar:SetSize(440, 26)
	bar:SetFrameLevel(ns.Number(frame:GetFrameLevel(), 0) + 1010)
	bar:SetFrameStrata("HIGH")

	bar.Class = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
	bar.Class:SetSize(96, 22)
	bar.Class:SetPoint("LEFT", bar, "LEFT", 0, 0)
	bar.Class:SetScript("OnClick", function(self)
		if P.ShowClassMenu then
			P.ShowClassMenu(self)
		end
	end)
	P.AddButtonTip(bar.Class, L.TALENTS_CLASS_SWITCH, L.TALENTS_CLASS_SWITCH_TIP)

	bar.Menu = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
	bar.Menu:SetSize(88, 22)
	bar.Menu:SetPoint("LEFT", bar.Class, "RIGHT", 4, 0)
	bar.Menu:SetScript("OnClick", ShowBuildMenu)
	P.AddButtonTip(bar.Menu, L.TALENTS_BUILDS, L.TALENTS_PLAN_MENU_DESC)

	bar.Edit = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
	bar.Edit:SetSize(72, 22)
	bar.Edit:SetText(L.TALENTS_PLAN_EDIT)
	bar.Edit:SetPoint("LEFT", bar.Menu, "RIGHT", 4, 0)
	bar.Edit:SetScript("OnClick", function()
		P.ToggleEditMode()
	end)
	P.AttachButtonGlow(bar.Edit)
	P.AddButtonTip(bar.Edit, L.TALENTS_PLAN_EDIT_TITLE, L.TALENTS_PLAN_EDIT_DESC)

	bar.Apply = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
	bar.Apply:SetSize(92, 22)
	bar.Apply:SetText(L.TALENTS_PLAN_BUTTON_APPLY)
	bar.Apply:SetPoint("LEFT", bar.Edit, "RIGHT", 4, 0)
	bar.Apply:SetScript("OnClick", function()
		P.ApplyPlan()
	end)
	P.AddButtonTip(bar.Apply, L.TALENTS_PLAN_BUTTON_APPLY, function()
		return P.IsPreviewing() and L.TALENTS_CLASS_PREVIEW_NO_APPLY or L.TALENTS_PLAN_BUTTON_APPLY_DESC
	end)

	bar.Undo = P.CreatePlanIconButton(bar, "common-icon-undo", L.TALENTS_PLAN_UNDO, L.TALENTS_PLAN_UNDO_DESC, function()
		P.UndoPlan()
	end)
	bar.Undo:SetPoint("LEFT", bar.Apply, "RIGHT", 4, 0)

	bar.Clear = P.CreatePlanIconButton(bar, "common-icon-redx", L.TALENTS_PLAN_BUTTON_CLEAR, L.TALENTS_PLAN_BUTTON_CLEAR_DESC, function()
		P.ClearPlan()
	end)
	bar.Clear:SetPoint("LEFT", bar.Undo, "RIGHT", 4, 0)

	bar.Counter = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	bar.Counter:SetPoint("LEFT", bar.Clear, "RIGHT", 10, 0)
	bar.Counter:SetJustifyH("LEFT")
	bar.Counter:SetTextColor(PLAN_COLOR:GetRGB())

	bar:EnableMouse(true)
	bar:SetScript("OnEnter", function(self)
		self:RegisterEvent("MODIFIER_STATE_CHANGED")
		ShowPlanSummary(self)
	end)
	bar:SetScript("OnLeave", function(self)
		self:UnregisterEvent("MODIFIER_STATE_CHANGED")
		GameTooltip_Hide()
	end)
	bar:SetScript("OnEvent", ns.Measured("Talents: plan summary Shift", function(self, _, key)
		if (key == "LSHIFT" or key == "RSHIFT") and GameTooltip:IsOwned(self) then
			ShowPlanSummary(self)
		end
	end))
	return bar
end

local function SetupPlanner(frame)
	-- On the outer window (visible whatever the talent frame is clipped by); it
	-- follows the talent tab: UpdatePlan shows it only while that is open.
	local parent = PlayerSpellsFrame or frame
	P.planBar = CreatePlanBar(parent)
	P.planBar:SetPoint(PLAN_BAR_POINT[1], parent, PLAN_BAR_POINT[3], PLAN_BAR_POINT[4], PLAN_BAR_POINT[5])
	P.planBar:Hide()
	ns:RegisterEditFrame(P.planBar, "TalentPlan", L.TALENTS_PLAN, { PLAN_BAR_POINT[1], parent, PLAN_BAR_POINT[3], PLAN_BAR_POINT[4], PLAN_BAR_POINT[5] })
	frame:HookScript("OnHide", function()
		P.planBar:Hide()
		P.SetEditMode(false)
		if P.ResetPreviewClass then
			P.ResetPreviewClass()
		end
	end)
	-- Normal view is purely display-only; all plan edits happen in Plan-Modus / Class Preview.
	P.OnTalentClick = OnTalentClick
	frame:HookScript("OnShow", QueuePlanUpdate)
	if frame.SetTab then
		hooksecurefunc(frame, "SetTab", QueuePlanUpdate)
	end
	for _, event in ipairs({ "TRAIT_CONFIG_UPDATED", "TRAIT_NODE_CHANGED", "TRAIT_TREE_CURRENCY_INFO_UPDATED" }) do
		Talents:RegisterEvent(event, QueuePlanUpdate)
	end
end

-- For the Talents*.lua files loaded after this one.
P.AddPlanRank = AddPlanRank
P.SetupPlanner = SetupPlanner
