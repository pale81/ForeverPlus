(function()
	local talents = ns:GetModule("Talents")
	local P = ns.TalentsPrivate
	assert(talents and P, "Talents module loaded")

	-- Option exists with sensible default and new = true badge
	assert(talents.defaults.classSwitch == true, "classSwitch default true")
	local foundOption
	for _, opt in ipairs(talents.options) do
		if opt.key == "classSwitch" then
			foundOption = opt
			break
		end
	end
	assert(foundOption and foundOption.new == true, "classSwitch option registered with new = true")

	-- Save globals we mock
	local savedEnabled, savedPlanner, savedSwitch = talents.db.enabled, talents.db.planner, talents.db.classSwitch
	local savedFrame, savedTraits, savedClassTalents = PlayerSpellsFrame, C_Traits, C_ClassTalents
	local savedSpell, savedCreature, savedConstants, savedClassColor = C_Spell, C_CreatureInfo, Constants, C_ClassColor
	local savedShift, savedCtrl, savedPrint, savedMenu = IsShiftKeyDown, IsControlKeyDown, ns.Print, MenuUtil.CreateContextMenu
	local savedTooltip = GameTooltip

	talents.db.enabled, talents.db.planner, talents.db.classSwitch = true, true, true

	local initSpec, initLevel, viewLoaded
	Constants = { TraitConsts = { VIEW_TRAIT_CONFIG_ID = -3 } }
	C_ClassColor = {
		GetClassColor = function()
			return { WrapTextInColorCode = function(_, text) return "|cffffffff" .. tostring(text) .. "|r" end }
		end,
	}
	C_CreatureInfo = {
		GetClassInfo = function(id)
			local names = { [1] = "Krieger", [2] = "Paladin", [3] = "Jäger", [4] = "Schurke", [5] = "Priester",
				[7] = "Schamane", [8] = "Magier", [9] = "Hexenmeister", [11] = "Druide" }
			return { className = names[id] or ("Class" .. id) }
		end,
	}
	C_ClassTalents = {
		GetActiveConfigID = function() return 1 end,
		GetTraitTreeForSpec = function(specID)
			if specID == 1491 then return 777 end
			return 700 + specID
		end,
		InitializeViewLoadout = function(specID, level)
			initSpec, initLevel = specID, level
		end,
		ViewLoadout = function()
			viewLoaded = true
			return true
		end,
	}

	local warriorNodes = {
		[201] = { ID = 201, posX = 1000, posY = 0, maxRanks = 5, ranksPurchased = 0, groupIDs = { 10 },
			entryIDs = { 301 }, visibleEdges = { { targetNode = 202, type = Enum.TraitEdgeType.RequiredForAvailability } } },
		[202] = { ID = 202, posX = 1000, posY = 100, maxRanks = 1, ranksPurchased = 0, groupIDs = { 10 },
			entryIDs = { 302 }, visibleEdges = {} },
		[203] = { ID = 203, posX = 3000, posY = 0, maxRanks = 3, ranksPurchased = 0, groupIDs = { 20 },
			entryIDs = { 303 }, visibleEdges = {} },
	}
	local purchased = 0
	C_Traits = {
		GetConfigInfo = function() return nil end,
		GetTreeNodes = function(treeID)
			if treeID == 777 then return { 201, 202, 203 } end
			return {}
		end,
		GetNodeInfo = function(configID, nodeID)
			if configID == -3 and warriorNodes[nodeID] then
				local copy = {}
				for k, v in pairs(warriorNodes[nodeID]) do copy[k] = v end
				return copy
			end
			return nil
		end,
		GetEntryInfo = function(_, entryID) return { definitionID = entryID + 1000 } end,
		GetDefinitionInfo = function(defID) return { spellID = defID + 5000 } end,
		GetGroupDisplayInfoByTreeID = function(treeID)
			if treeID == 777 then
				return {
					{ groupID = 10, orderIndex = 0, displayName = "Arms", icon = 111 },
					{ groupID = 20, orderIndex = 1, displayName = "Fury", icon = 222 },
					{ groupID = 30, orderIndex = 2, displayName = "Protection", icon = 333 },
				}
			end
			return {}
		end,
		GetTraitDescription = function(entryID, rank) return ("Desc %d rank %d"):format(entryID, rank) end,
		PurchaseRank = function() purchased = purchased + 1 return true end,
	}
	C_Spell = {
		GetSpellName = function(id) return "Spell" .. id end,
		GetSpellTexture = function() return 134400 end,
	}

	local tf = CreateFrame("Frame")
	tf.GetConfigID = function() return 1 end
	tf.GetTreeInfo = function() return { ID = 1 } end
	tf.GetPanOffset = function() return -11, -7 end
	tf.GetButtonSize = function() return 40 end
	tf.EnumerateAllTalentButtons = function() return pairs({}) end
	tf:Show()
	PlayerSpellsFrame = CreateFrame("Frame")
	PlayerSpellsFrame.TalentsFrame = tf

	GameTooltip = {
		GetOwner = function() return nil end,
		SetOwner = function() end,
		SetText = function() end,
		AddLine = function() end,
		Show = function() end,
		Hide = function() end,
	}
	IsShiftKeyDown = function() return false end
	IsControlKeyDown = function() return false end

	-- 1. Class menu lists all 9 Forever classes without texture icons
	local menuEntries = {}
	MenuUtil.CreateContextMenu = function(_, builder)
		local root = {
			CreateTitle = function() end,
			CreateRadio = function(_, text, isSelected, onSelect)
				menuEntries[#menuEntries + 1] = { text = text, isSelected = isSelected, onSelect = onSelect }
			end,
		}
		builder(nil, root)
	end
	P.ShowClassMenu(tf)
	assert(#menuEntries == 9, "class menu has all 9 Forever classes, got " .. #menuEntries)
	for _, entry in ipairs(menuEntries) do
		assert(not entry.text:find("|T", 1, true), "no texture icon in class menu text")
	end

	-- 1b. Class button shows class name without icon texture
	local dummyBar = { Class = CreateFrame("Button"), Menu = CreateFrame("Button") }
	local btnText
	dummyBar.Class.SetText = function(_, t) btnText = t end
	local savedBar = P.planBar
	P.planBar = dummyBar
	P.UpdateClassButton(true)
	assert(type(btnText) == "string" and not btnText:find("|T", 1, true), "no texture icon on class button")
	P.planBar = savedBar

	-- 2. Switch to WARRIOR preview (different from harness player class MAGE)
	assert(P.SetPreviewClass("WARRIOR") == true, "switch to WARRIOR succeeds")
	assert(P.IsPreviewing() == true, "preview mode active")
	local viewClass, _, viewSpec = P.ViewingClass()
	assert(viewClass == "WARRIOR" and viewSpec == 1491, "viewing WARRIOR spec 1491")
	assert(initSpec == 1491 and initLevel == 60 and viewLoaded == true, "InitializeViewLoadout & ViewLoadout called")

	-- Clean any pre-existing WARRIOR:1491 test plans
	talents.db.builds["WARRIOR:1491"] = nil
	talents.cdb.activeBuild["WARRIOR:1491"] = nil
	talents:QueuePlanUpdate()

	-- 3. Plan ranks in preview with classic rules
	local nodes, rowOf, names = P.TreeState(tf, P.ActiveConfigID(tf))
	assert(nodes[201] and nodes[202] and nodes[203], "preview tree nodes loaded")
	assert(rowOf[0] == 0 and rowOf[100] == 1, "preview rows calculated")
	assert(names[201] == "Spell6301", "preview talent name resolved")

	local plan = P.CurrentPlan()
	local added, problem = P.AddPlanRank(nodes, rowOf, names, plan, nodes[202])
	assert(not added and problem, "row 1 blocked before 5 points in row 0")
	for _ = 1, 5 do
		assert(P.AddPlanRank(nodes, rowOf, names, plan, nodes[201]), "add rank to 201")
	end
	assert(P.AddPlanRank(nodes, rowOf, names, plan, nodes[202]), "202 unlocked after 5/5 in 201")
	assert(plan[201] == 5 and plan[202] == 1, "ranks stored under WARRIOR:1491")
	assert(talents.db.builds["WARRIOR:1491"] and #talents.db.builds["WARRIOR:1491"] == 1, "saved under WARRIOR:1491 key")

	-- 4. ApplyPlan blocked during preview
	local lastMsg
	ns.Print = function(msg) lastMsg = msg end
	P.ApplyPlan()
	assert(purchased == 0 and lastMsg == ns.L.TALENTS_CLASS_PREVIEW_NO_APPLY, "ApplyPlan blocked in preview")

	-- 5. Reset back to own class
	P.SetPreviewClass(nil)
	assert(P.IsPreviewing() == false, "preview ended")
	local backClass = P.ViewingClass()
	assert(backClass == P.playerClass, "returned to player class")

	-- 6. Disabling classSwitch exits preview automatically
	P.SetPreviewClass("WARRIOR")
	assert(P.IsPreviewing() == true, "re-entered preview")
	talents.db.classSwitch = false
	talents:OnOptionChanged()
	assert(P.IsPreviewing() == false, "disabling classSwitch resets preview")

	-- Restore globals and clean up test plans
	talents.db.builds["WARRIOR:1491"] = nil
	talents.cdb.activeBuild["WARRIOR:1491"] = nil
	talents.db.enabled, talents.db.planner, talents.db.classSwitch = savedEnabled, savedPlanner, savedSwitch
	PlayerSpellsFrame, C_Traits, C_ClassTalents = savedFrame, savedTraits, savedClassTalents
	C_Spell, C_CreatureInfo, Constants, C_ClassColor = savedSpell, savedCreature, savedConstants, savedClassColor
	IsShiftKeyDown, IsControlKeyDown, ns.Print, MenuUtil.CreateContextMenu = savedShift, savedCtrl, savedPrint, savedMenu
	GameTooltip = savedTooltip
	print("talent class switch OK")
end)()
