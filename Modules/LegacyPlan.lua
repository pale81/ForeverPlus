-- Legacy trees (WoW Forever's three trees of Legacy points): the rules of a plan, its order and what it costs.
-- Pure table work without the game's API; the trees come in as nodes:
-- [nodeID] = { id =, tree = treeID, treeIndex =, maxRanks =, learned =, cost = points per rank,
--   gate = points needed in the same tree before it, posX =, posY =,
--   sources = { { id = nodeID, required = true|false }, … } (arrows that lead to it) }
-- A plan is [nodeID] = wanted rank, its steps one node per rank in the order to buy them.
local _, ns = ...

local Plan = {}
ns.LegacyPlan = Plan

function Plan.Effective(node, plan)
	return math.min(math.max(node.learned or 0, plan[node.id] or 0), node.maxRanks)
end

-- Points the plan uses all together (what is learned counts with it).
function Plan.Points(nodes, plan)
	local total = 0
	for _, node in pairs(nodes) do
		total = total + Plan.Effective(node, plan) * node.cost
	end
	return total
end

function Plan.Learned(nodes)
	local total = 0
	for _, node in pairs(nodes) do
		total = total + (node.learned or 0) * node.cost
	end
	return total
end

-- Points in the tree of `node` that count for its gate: those in the tiers before it.
function Plan.SpentBefore(nodes, plan, node)
	local total = 0
	for _, other in pairs(nodes) do
		if other.tree == node.tree and (other.gate or 0) < (node.gate or 0) then
			total = total + Plan.Effective(other, plan) * other.cost
		end
	end
	return total
end

-- nil if the node may carry `rank` with the plan, else what stops it:
-- { kind = "points", missing = n } (gate), { kind = "talent", id = nodeID } (arrow), { kind = "cap", cap = n }.
-- cap (optional) is the most points a character may spend.
function Plan.Check(nodes, plan, node, rank, cap)
	if rank <= (node.learned or 0) then
		return nil
	end
	local gate = node.gate or 0
	if gate > 0 then
		local spent = Plan.SpentBefore(nodes, plan, node)
		if spent < gate then
			return { kind = "points", missing = gate - spent }
		end
	end
	-- Arrows: every required source at full rank, of the others one is enough.
	local anySufficient, sufficientMet, firstSufficient = false, false, nil
	for _, source in ipairs(node.sources or {}) do
		local from = nodes[source.id]
		if from then
			local full = Plan.Effective(from, plan) >= from.maxRanks
			if source.required then
				if not full then
					return { kind = "talent", id = from.id }
				end
			else
				anySufficient = true
				sufficientMet = sufficientMet or full
				firstSufficient = firstSufficient or from.id
			end
		end
	end
	if anySufficient and not sufficientMet then
		return { kind = "talent", id = firstSufficient }
	end
	if cap then
		local current = Plan.Effective(node, plan)
		local total = Plan.Points(nodes, plan) + (math.max(rank, current) - current) * node.cost
		if total > cap then
			return { kind = "cap", cap = cap }
		end
	end
	return nil
end

-- The first rank of the plan the rules don't allow (a plan from before a change of the trees).
function Plan.CheckPlan(nodes, plan)
	for nodeID, rank in pairs(plan) do
		local node = nodes[nodeID]
		if node and rank > (node.learned or 0) then
			local problem = Plan.Check(nodes, plan, node, rank)
			if problem then
				return problem, node
			end
		end
	end
	return nil
end

-- One more planned rank for a node; the step goes to the end of the order. Returns true or the problem.
function Plan.AddRank(nodes, plan, steps, node, cap)
	local target = math.max(plan[node.id] or 0, node.learned or 0) + 1
	if target > node.maxRanks then
		return nil, { kind = "full" }
	end
	local problem = Plan.Check(nodes, plan, node, target, cap)
	if problem then
		return nil, problem
	end
	plan[node.id] = target
	steps[#steps + 1] = node.id
	return true
end

-- One planned rank less. Learned ranks stay; a rank another planned node needs stays too.
function Plan.RemoveRank(nodes, plan, steps, node)
	local learned = node.learned or 0
	local planned = math.max(plan[node.id] or 0, learned)
	if planned <= learned then
		plan[node.id] = nil
		return nil, learned > 0 and { kind = "learned" } or nil
	end
	local old = plan[node.id]
	plan[node.id] = planned - 1 > learned and planned - 1 or nil
	if Plan.CheckPlan(nodes, plan) then
		plan[node.id] = old
		return nil, { kind = "blocked" }
	end
	ns.TalentOrder.RemoveLast(steps, node.id)
	return true
end

local function ByTier(nodes)
	return function(a, b)
		local nodeA, nodeB = nodes[a], nodes[b]
		if (nodeA.gate or 0) ~= (nodeB.gate or 0) then
			return (nodeA.gate or 0) < (nodeB.gate or 0)
		elseif (nodeA.treeIndex or 0) ~= (nodeB.treeIndex or 0) then
			return (nodeA.treeIndex or 0) < (nodeB.treeIndex or 0)
		elseif (nodeA.posY or 0) ~= (nodeB.posY or 0) then
			return (nodeA.posY or 0) < (nodeB.posY or 0)
		elseif (nodeA.posX or 0) ~= (nodeB.posX or 0) then
			return (nodeA.posX or 0) < (nodeB.posX or 0)
		end
		return a < b
	end
end

-- The steps of the plan in an order the rules allow. Steps the player clicked keep their order; ranks without
-- a step (a plan from before, ranks learned elsewhere) are added tier by tier, tree by tree, from the top left.
-- `steps` is brought up to date in place and returned.
function Plan.Order(nodes, plan, steps)
	local wanted, ranks = {}, {}
	for nodeID, node in pairs(nodes) do
		local learned = node.learned or 0
		if learned > 0 then
			ranks[nodeID] = learned
		end
		local rank = Plan.Effective(node, plan)
		if rank > learned then
			wanted[nodeID] = rank - learned
		end
	end
	local kept, missing = ns.TalentOrder.Reconcile(steps, wanted)
	local added = {}
	for nodeID in pairs(missing) do
		added[#added + 1] = nodeID
	end
	table.sort(added, ByTier(nodes))
	for _, nodeID in ipairs(added) do
		for _ = 1, missing[nodeID] do
			kept[#kept + 1] = nodeID
		end
	end
	local repaired = ns.TalentOrder.Repair(kept, function(nodeID, state)
		return Plan.Check(nodes, state, nodes[nodeID], (state[nodeID] or 0) + 1) == nil
	end, ranks)
	wipe(steps)
	for index, nodeID in ipairs(repaired) do
		steps[index] = nodeID
	end
	return steps
end

-- Per node the numbers of the Legacy points its steps take, "7–9" or "7–9, 12"; firstPoint is the number of
-- the next point to spend (what is learned plus one).
function Plan.PointTexts(nodes, steps, firstPoint)
	local runs, point = {}, firstPoint
	for _, nodeID in ipairs(steps) do
		local node = nodes[nodeID]
		local cost = node and node.cost or 1
		local first, last = point, point + cost - 1
		point = point + cost
		local list = runs[nodeID]
		if not list then
			list = {}
			runs[nodeID] = list
		end
		local run = list[#list]
		if run and run[2] == first - 1 then
			run[2] = last
		else
			list[#list + 1] = { first, last }
		end
	end
	local texts = {}
	for nodeID, list in pairs(runs) do
		local parts = {}
		for _, run in ipairs(list) do
			parts[#parts + 1] = run[1] == run[2] and tostring(run[1]) or (run[1] .. "–" .. run[2])
		end
		texts[nodeID] = table.concat(parts, ", ")
	end
	return texts
end

-- The steps the given points pay for, from the front of the order (a step that costs more ends the list).
function Plan.Affordable(nodes, steps, points)
	local result = {}
	for _, nodeID in ipairs(steps) do
		local cost = nodes[nodeID] and nodes[nodeID].cost or 1
		if cost > points then
			break
		end
		points = points - cost
		result[#result + 1] = nodeID
	end
	return result
end

-- Points still needed before the next rank of `node` may be planned, its own cost included: the gap to the gate
-- of its tier and the missing ranks behind its arrows (ranks in an earlier tier count for the gate as well).
-- A lower bound for chains of arrows over several tiers.
function Plan.ReachCost(nodes, plan, node)
	local current = Plan.Effective(node, plan)
	if current >= node.maxRanks then
		return 0
	end
	local gap = 0
	if (node.gate or 0) > 0 then
		gap = math.max(0, node.gate - Plan.SpentBefore(nodes, plan, node))
	end
	local earlier, sameTier, cheapestSufficient = 0, 0, nil
	for _, source in ipairs(node.sources or {}) do
		local from = nodes[source.id]
		if from then
			local missing = (from.maxRanks - Plan.Effective(from, plan)) * from.cost
			if source.required then
				if (from.gate or 0) < (node.gate or 0) then
					earlier = earlier + missing
				else
					sameTier = sameTier + missing
				end
			elseif not cheapestSufficient or missing < cheapestSufficient.missing then
				cheapestSufficient = { missing = missing, earlier = (from.gate or 0) < (node.gate or 0) }
			end
		end
	end
	if cheapestSufficient then
		if cheapestSufficient.earlier then
			earlier = earlier + cheapestSufficient.missing
		else
			sameTier = sameTier + cheapestSufficient.missing
		end
	end
	return math.max(gap, earlier) + sameTier + node.cost
end

-- Planned points per tree (index -> points), for the overview.
function Plan.PerTree(nodes, plan)
	local perTree = {}
	for _, node in pairs(nodes) do
		local index = node.treeIndex or 0
		perTree[index] = (perTree[index] or 0) + Plan.Effective(node, plan) * node.cost
	end
	return perTree
end
