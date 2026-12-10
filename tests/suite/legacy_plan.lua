-- Legacy planner: rules, order and costs of a plan over the three Legacy trees (ns.LegacyPlan), and how the
-- trees are read from the game (TalentsLegacy). The tree follows the Adventure tree as the planners describe it:
-- tier 1 open, tier 2 after 5 points in the tree, tier 3 after 10, arrows need the source at full rank.
(function()
	local Plan = ns.LegacyPlan
	assert(Plan, "LegacyPlan loaded")

	local ADV, PROF = 1188, 1187
	local function Node(id, tree, maxRanks, gate, sources, learned, cost)
		return { id = id, tree = tree, treeIndex = tree == PROF and 1 or 2, maxRanks = maxRanks, gate = gate,
			learned = learned or 0, cost = cost or 1, posX = id, posY = gate * 10, sources = sources or {} }
	end
	-- 1 Well Rested 5, 2 Thrill 5, 3 High Alert 2, 4 Talented 5 (needs 1), 5 Field Guide 3, 6 Field Medicine 2,
	-- 7 Frequent Flier 1 (needs 5); 11 Working Overtime 5 in the Professions tree.
	local function Trees(learned)
		learned = learned or {}
		return {
			[1] = Node(1, ADV, 5, 0, nil, learned[1]),
			[2] = Node(2, ADV, 5, 0, nil, learned[2]),
			[3] = Node(3, ADV, 2, 5),
			[4] = Node(4, ADV, 5, 5, { { id = 1, required = true } }),
			[5] = Node(5, ADV, 3, 5),
			[6] = Node(6, ADV, 2, 5),
			[7] = Node(7, ADV, 1, 10, { { id = 5, required = true } }),
			[11] = Node(11, PROF, 5, 0),
		}
	end

	-- Gate: tier 2 needs 5 points in the tiers before it, in the same tree.
	local nodes, plan, steps = Trees(), {}, {}
	local ok, problem = Plan.AddRank(nodes, plan, steps, nodes[5])
	assert(not ok and problem.kind == "points" and problem.missing == 5, "tier 2 needs 5 points first")
	for _ = 1, 5 do
		assert(Plan.AddRank(nodes, plan, steps, nodes[11]), "Professions points")
	end
	ok, problem = Plan.AddRank(nodes, plan, steps, nodes[5])
	assert(not ok and problem.missing == 5, "points of another tree don't open a gate")
	for _ = 1, 4 do
		Plan.AddRank(nodes, plan, steps, nodes[2])
	end
	ok, problem = Plan.AddRank(nodes, plan, steps, nodes[4])
	assert(not ok and problem.kind == "points" and problem.missing == 1, "one point short of the gate")
	Plan.AddRank(nodes, plan, steps, nodes[2])
	ok, problem = Plan.AddRank(nodes, plan, steps, nodes[4])
	assert(not ok and problem.kind == "talent" and problem.id == 1, "Talented needs Well Rested at full rank")
	for _ = 1, 5 do
		assert(Plan.AddRank(nodes, plan, steps, nodes[1]), "Well Rested")
	end
	assert(Plan.AddRank(nodes, plan, steps, nodes[4]), "Talented after Well Rested 5/5")
	ok, problem = Plan.AddRank(nodes, plan, steps, nodes[2])
	assert(not ok and problem.kind == "full", "no rank beyond the maximum")

	-- Tier 3 needs 10 points in tiers 1 and 2 (tier 2 points don't count for tier 2 itself) and its arrow.
	ok, problem = Plan.AddRank(nodes, plan, steps, nodes[7])
	assert(not ok and problem.kind == "talent" and problem.id == 5, "Frequent Flier needs Field Guide 3/3")
	assert(Plan.SpentBefore(nodes, plan, nodes[7]) == 11, "tier 1 and 2 points count for tier 3")

	-- Cap: no rank beyond the points a character may spend.
	assert(Plan.Points(nodes, plan) == 16, "16 points planned")
	ok, problem = Plan.AddRank(nodes, plan, steps, nodes[5], 16)
	assert(not ok and problem.kind == "cap" and problem.cap == 16, "the cap stops the 17th point")
	assert(Plan.AddRank(nodes, plan, steps, nodes[5], 17), "below the cap")

	-- Taking back: a rank a planned talent needs stays.
	ok, problem = Plan.RemoveRank(nodes, plan, steps, nodes[1])
	assert(not ok and problem.kind == "blocked" and plan[1] == 5, "Well Rested stays while Talented is planned")
	assert(Plan.RemoveRank(nodes, plan, steps, nodes[4]) and plan[4] == nil, "Talented taken back")
	assert(steps[#steps] == 5, "its step left the order")
	assert(Plan.RemoveRank(nodes, plan, steps, nodes[1]) and plan[1] == 4, "now Well Rested may go down")

	-- Learned ranks can't be taken back.
	nodes = Trees({ [1] = 2 })
	plan, steps = {}, {}
	ok, problem = Plan.RemoveRank(nodes, plan, steps, nodes[1])
	assert(not ok and problem.kind == "learned", "learned rank stays")

	-- Order: clicked steps keep their order, a plan without steps is put in an order the rules allow
	-- (tier by tree), steps the rules don't allow yet move behind what opens them.
	nodes = Trees({ [1] = 2 })
	plan = { [1] = 5, [4] = 2, [2] = 5, [11] = 1 }
	steps = { 4, 4 }
	Plan.Order(nodes, plan, steps)
	assert(#steps == 11, "3 + 2 + 5 + 1 steps, got " .. #steps)
	local seen = {}
	for index, id in ipairs(steps) do
		seen[id] = (seen[id] or 0) + 1
		if id == 4 then
			assert((seen[1] or 0) == 3, "Talented only after Well Rested 5/5 at step " .. index)
		end
	end
	assert(seen[1] == 3 and seen[2] == 5 and seen[4] == 2 and seen[11] == 1, "every planned rank has its step")
	assert(steps[1] == 11 and steps[5] == 4 and steps[6] == 4, "the clicked Talented steps come right after what opens them")
	assert(Plan.CheckPlan(nodes, plan) == nil, "plan is valid")

	-- Point numbers: the next point is learned + 1; runs and gaps as in the level texts.
	nodes = Trees({ [1] = 3 })
	local texts = Plan.PointTexts(nodes, { 1, 1, 2, 1 }, Plan.Learned(nodes) + 1)
	assert(texts[1] == "4–5, 7" and texts[2] == "6", "point texts: " .. tostring(texts[1]) .. " / " .. tostring(texts[2]))
	nodes[2].cost = 2
	texts = Plan.PointTexts(nodes, { 2, 1 }, 1)
	assert(texts[2] == "1–2" and texts[1] == "3", "a rank that costs 2 points takes 2 numbers")

	-- What the free points pay for, from the front of the order.
	local paid = Plan.Affordable(nodes, { 1, 2, 1 }, 2)
	assert(#paid == 1 and paid[1] == 1, "the 2-point step waits for its points")
	assert(#Plan.Affordable(nodes, { 1, 1, 1 }, 0) == 0, "no free points, nothing to buy")

	-- Reach cost: Frequent Flier from nothing takes 10 points in tiers 1–2 (Field Guide's 3 among them) plus itself.
	nodes = Trees()
	assert(Plan.ReachCost(nodes, {}, nodes[7]) == 11, "Frequent Flier: " .. Plan.ReachCost(nodes, {}, nodes[7]))
	assert(Plan.ReachCost(nodes, {}, nodes[4]) == 6, "Talented: 5 Well Rested + 1")
	assert(Plan.ReachCost(nodes, { [2] = 5 }, nodes[4]) == 6, "gate met, Well Rested still missing")
	assert(Plan.ReachCost(nodes, {}, nodes[2]) == 1, "open talent: its own point")

	local perTree = Plan.PerTree(Trees({ [1] = 2 }), { [11] = 3 })
	assert(perTree[1] == 3 and perTree[2] == 2, "points per tree")
end)()

-- Reading the trees: gates from node conditions or from the tree, arrows, costs, invisible nodes, the points.
;(function()
	local talents = ns:GetModule("Talents")
	local P = ns.TalentsPrivate
	assert(talents.defaults.legacyPlanner == true and type(talents.defaults.legacyBuilds) == "table", "legacy defaults")
	local option
	for _, entry in ipairs(talents.options) do
		if entry.key == "legacyPlanner" then
			option = entry
		end
	end
	assert(option and option.new == true and option.name == ns.L.LEGACY_PLANNER, "legacy option registered")

	local REQUIRED, SUFFICIENT = 2, 1
	local nodeInfo = {
		[1] = { ID = 1, maxRanks = 5, ranksPurchased = 2, posX = 100, posY = 100, conditionIDs = {}, isVisible = true,
			entryIDs = { 101 }, visibleEdges = {} },
		[2] = { ID = 2, maxRanks = 5, ranksPurchased = 0, posX = 300, posY = 100, conditionIDs = {}, isVisible = true,
			entryIDs = { 102 }, visibleEdges = { { targetNode = 3, type = REQUIRED } } },
		[3] = { ID = 3, maxRanks = 3, ranksPurchased = 0, posX = 300, posY = 300, conditionIDs = { 500, 501 },
			isVisible = true, entryIDs = { 103 }, visibleEdges = {} },
		[20] = { ID = 20, maxRanks = 2, ranksPurchased = 1, posX = 100, posY = 100, conditionIDs = {}, isVisible = true,
			entryIDs = { 120 }, visibleEdges = { { targetNode = 21, type = SUFFICIENT } } },
		[21] = { ID = 21, maxRanks = 1, ranksPurchased = 0, posX = 100, posY = 500, conditionIDs = {}, isVisible = true,
			entryIDs = { 121 }, visibleEdges = {} },
		[22] = { ID = 22, maxRanks = 1, ranksPurchased = 0, posX = 300, posY = 600, conditionIDs = {}, isVisible = false,
			entryIDs = { 122 }, visibleEdges = {} },
		[23] = { ID = 23, maxRanks = 0, ranksPurchased = 0, posX = 500, posY = 600, conditionIDs = {}, isVisible = true,
			entryIDs = {}, visibleEdges = {} },
	}
	local traits = {
		GetConfigIDByTreeID = function(treeID) return treeID * 10 end,
		GetTreeNodes = function(treeID) return treeID == 1187 and { 1, 2, 3 } or { 20, 21, 22, 23 } end,
		GetNodeInfo = function(_, nodeID) return nodeInfo[nodeID] end,
		GetConditionInfo = function(_, condID)
			if condID == 500 then
				return { isGate = false, spentAmountRequired = 99 }
			elseif condID == 501 then
				return { isGate = true, spentAmountRequired = 5 }
			elseif condID == 601 then
				return { isGate = true, spentAmountRequired = 10 }
			end
		end,
		GetTreeInfo = function(_, treeID)
			return { gates = treeID == 1188 and { { topLeftNodeID = 21, conditionID = 601 } } or {} }
		end,
		GetNodeCost = function(_, nodeID)
			return nodeID == 20 and {} or { { ID = 4225, amount = nodeID == 3 and 2 or 1 } }
		end,
		GetEntryInfo = function(_, entryID) return { definitionID = entryID + 1000 } end,
		GetDefinitionInfo = function(definitionID)
			return { spellID = definitionID, overrideName = definitionID == 1103 and "Override" or nil }
		end,
		GetTreeCurrencyInfo = function() return { { quantity = 4, maxQuantity = 16, spent = 3 } } end,
	}
	WithMocks({
		{ _G, "C_Traits", traits },
		{ _G, "C_Spell", { GetSpellName = function(spellID) return "Spell" .. spellID end } },
		{ _G, "LegacyTreeData", { { treeID = 1187, name = "Berufe" }, { treeID = 1188, name = "Abenteuer" } } },
		{ Enum, "TraitEdgeType", { RequiredForAvailability = REQUIRED, SufficientForAvailability = SUFFICIENT } },
	}, function()
		local state = P.LegacyReadTrees()
		local nodes = state.nodes
		assert(nodes[1] and nodes[2] and nodes[3] and nodes[20] and nodes[21], "visible nodes read")
		assert(nodes[22] == nil and nodes[23] == nil, "invisible and empty nodes left out")
		assert(nodes[3].gate == 5 and nodes[1].gate == 0, "gate from the node's gate condition only")
		assert(nodes[21].gate == 10 and nodes[20].gate == 0, "gate from the tree's gate, from its row down")
		assert(#nodes[3].sources == 1 and nodes[3].sources[1].id == 2 and nodes[3].sources[1].required, "required arrow")
		assert(nodes[21].sources[1].id == 20 and nodes[21].sources[1].required == false, "sufficient arrow")
		assert(nodes[3].cost == 2 and nodes[20].cost == 1, "costs, 1 without a cost entry")
		assert(nodes[1].name == "Spell1101" and nodes[3].name == "Override", "names from the definition")
		assert(nodes[1].treeIndex == 1 and nodes[21].treeIndex == 2, "tree order as Blizzard's list")
		assert(state.available == 4 and state.cap == 16 and state.learned == 3, "free points, cap, learned points")
		assert(state.trees[2].name == "Abenteuer" and state.trees[2].configID == 11880, "trees")
	end)

	-- The active plan: created on first use, kept per character.
	local savedList, savedActive = talents.db.legacyBuilds, talents.cdb.legacyBuild
	talents.db.legacyBuilds, talents.cdb.legacyBuild = {}, 0
	local build = P.LegacyActiveBuild()
	assert(build and build.name == ns.L.LEGACY_PLAN and talents.cdb.legacyBuild == build.id, "first plan created")
	assert(P.LegacyActiveBuild() == build and #talents.db.legacyBuilds == 1, "and reused")
	talents.db.legacyBuilds, talents.cdb.legacyBuild = savedList, savedActive
end)()
