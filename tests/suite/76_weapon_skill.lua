-- WeaponSkill: slim movable progress bar for under-cap equipped weapons,
-- Shift-gated tooltip details & faction weapon masters with live modifier refresh.
(function()
	local mod = ns:GetModule("WeaponSkill")
	assert(mod, "WeaponSkill module loaded")
	assert(mod.db.enabled == true and mod.db.includeOffhand == true
		and mod.db.includeRanged == true and mod.db.shiftDetails == true,
		"WeaponSkill defaults enabled with Shift-only tooltip details")

	local newCount = 0
	for _, opt in ipairs(mod.options or {}) do
		if opt.key and opt.new == true then
			newCount = newCount + 1
		end
	end
	assert(newCount == 4, "all WeaponSkill options marked new = true")

	local WEAPON = ns.Number(Enum and Enum.ItemClass and Enum.ItemClass.Weapon, 2)
	local ARMOR = ns.Number(Enum and Enum.ItemClass and Enum.ItemClass.Armor, 4)
	local SUB = Enum and Enum.ItemWeaponSubclass
	local SWORD1 = ns.Number(SUB and SUB.Sword1H, 7)
	local DAGGER = ns.Number(SUB and SUB.Dagger, 15)
	local BOW = ns.Number(SUB and SUB.Bows, 2)
	local FIST = ns.Number(SUB and SUB.Unarmed, 13)
	local WAND = ns.Number(SUB and SUB.Wand, 19)
	local POLE = ns.Number(SUB and SUB.Fishingpole, 20)
	local GENERIC = ns.Number(SUB and SUB.Generic, 14)

	local equipped = {}
	local itemTypes = {
		[1001] = { WEAPON, SWORD1, 135349, "Steel Broadsword" },
		[1002] = { WEAPON, SWORD1, 135350, "Offhand Saber" },
		[1003] = { WEAPON, DAGGER, 135641, "Wicked Dirk" },
		[1004] = { WEAPON, BOW, 135499, "Ashwood Bow" },
		[1005] = { WEAPON, FIST, 132959, "Iron Knuckles" },
		[1006] = { WEAPON, WAND, 135470, "Lesser Magic Wand" },
		[6256] = { WEAPON, POLE, 132932, "Fishing Pole" },
		[2901] = { WEAPON, GENERIC, 134708, "Mining Pick" },
		[2001] = { ARMOR, 6, 134955, "Buckler Shield" },
	}
	local skills = {}
	local knownSpells = {}
	local level = 40
	local classToken = "WARRIOR"
	local faction = "Alliance"
	local shiftDown = false
	local secretValue = nil
	local secretTable = nil

	local tipLines, tipOwner, tipShown = {}, nil, false
	local fakeTip = NewFrame("GameTooltip")
	fakeTip.SetOwner = function(_, owner)
		tipOwner = owner
		tipShown = true
		wipe(tipLines)
	end
	fakeTip.GetOwner = function() return tipOwner end
	fakeTip.IsOwned = function(_, owner) return tipShown and tipOwner == owner end
	fakeTip.AddLine = function(_, text) tipLines[#tipLines + 1] = tostring(text) end
	fakeTip.AddDoubleLine = function(_, left, right) tipLines[#tipLines + 1] = tostring(left) .. " | " .. tostring(right) end
	fakeTip.Show = function() tipShown = true end
	fakeTip.Hide = function() tipShown = false tipOwner = nil end

	local function TipText()
		return table.concat(tipLines, "\n")
	end

	local fakeStatusValues = {}
	local origCreateFrame = CreateFrame
	local registeredEvents = {}
	local lastModifierFrame
	local menuEntries = {}

	local function WrappedCreateFrame(kind, name, parent, template)
		local frame = origCreateFrame(kind, name, parent, template)
		if kind == "StatusBar" then
			frame.SetMinMaxValues = function(self, lo, hi)
				self.minVal, self.maxVal = lo, hi
				fakeStatusValues.min, fakeStatusValues.max = lo, hi
			end
			frame.SetValue = function(self, val)
				self.curVal = val
				fakeStatusValues.val = val
			end
			frame.CreateFontString = function()
				local fs = NewFrame("FontString")
				fs.SetText = function(self, txt) self.testText = txt end
				return fs
			end
		elseif not name and not parent and not template then
			lastModifierFrame = frame
			frame.RegisterEvent = function(_, ev) registeredEvents[ev] = true end
			frame.UnregisterEvent = function(_, ev) registeredEvents[ev] = false end
		end
		return frame
	end

	local savedOpts = {
		enabled = mod.db.enabled,
		includeOffhand = mod.db.includeOffhand,
		includeRanged = mod.db.includeRanged,
		shiftDetails = mod.db.shiftDetails,
	}

	WithMocks({
		CreateFrame = WrappedCreateFrame,
		GameTooltip = fakeTip,
		GameTooltip_Hide = function() fakeTip:Hide() end,
		GameTooltip_SetTitle = function(tt, title) tt:AddLine(title) end,
		GameTooltip_AddBlankLineToTooltip = function(tt) tt:AddLine(" ") end,
		GameTooltip_AddInstructionLine = function(tt, text) tt:AddLine(text) end,
		GetInventoryItemID = function(_, slot) return equipped[slot] end,
		GetInventoryItemLink = function() return nil end,
		UnitLevel = function() return level end,
		UnitClass = function() return classToken, classToken, 1 end,
		UnitFactionGroup = function() return faction end,
		IsShiftKeyDown = function() return shiftDown end,
		issecretvalue = function(v) return secretValue ~= nil and v == secretValue end,
		issecrettable = function(v) return secretTable ~= nil and v == secretTable end,
		GetTime = function() return 500 end,
		C_Item = {
			GetItemInfoInstant = function(id)
				local t = itemTypes[id]
				if t then return id, nil, nil, nil, t[3], t[1], t[2] end
				return id, nil, nil, nil, nil, 0, 0
			end,
			GetItemNameByID = function(id)
				local t = itemTypes[id]
				return t and t[4] or nil
			end,
		},
		C_SkillInfo = {
			GetSkillLineInfoByID = function(skillID)
				return skills[skillID]
			end,
		},
		C_SpellBook = {
			IsSpellKnown = function(spellID)
				return knownSpells[spellID] == true
			end,
		},
		C_Map = {
			GetMapInfo = function(mapID)
				local names = { [1453] = "Stormwind", [1454] = "Orgrimmar", [1455] = "Ironforge",
					[1456] = "Thunder Bluff", [1457] = "Darnassus", [1458] = "Undercity" }
				return names[mapID] and { name = names[mapID] } or nil
			end,
		},
		MenuUtil = {
			CreateContextMenu = function(_, builder)
				wipe(menuEntries)
				local function MakeNode()
					local node = {}
					node.CreateTitle = function(_, txt) menuEntries[#menuEntries + 1] = "T:" .. txt return MakeNode() end
					node.CreateCheckbox = function(_, txt) menuEntries[#menuEntries + 1] = "C:" .. txt return MakeNode() end
					node.CreateButton = function(_, txt) menuEntries[#menuEntries + 1] = "B:" .. txt return MakeNode() end
					node.CreateRadio = function(_, txt) menuEntries[#menuEntries + 1] = "R:" .. txt return MakeNode() end
					node.CreateDivider = function() menuEntries[#menuEntries + 1] = "---" return MakeNode() end
					node.SetTooltip = function() end
					return node
				end
				builder(nil, MakeNode())
			end,
		},
	}, function()
		mod.db.enabled = true
		mod.db.includeOffhand = true
		mod.db.includeRanged = true
		mod.db.shiftDetails = true

		-- 1. Fishing pole, shield, mining pick -> bar stays hidden
		equipped = { [16] = 6256, [17] = 2001 }
		skills = { [43] = { skillID = 43, name = "Swords", rank = 100, modifier = 0, maxRank = 200 } }
		mod.Refresh()
		assert(not mod.GetBar() or not mod.GetBar():IsShown(), "fishing pole + shield do not show weapon skill bar")

		equipped = { [16] = 2901 }
		mod.Refresh()
		assert(not mod.GetBar() or not mod.GetBar():IsShown(), "generic tool (mining pick) does not show bar")

		-- 2. Main-hand sword below level * 5 (145 (+5) / 200): bar appears, locked via RegisterDisplay
		equipped = { [16] = 1001, [17] = 2001 }
		skills = { [43] = { skillID = 43, name = "Swords", rank = 145, modifier = 5, maxRank = 200 } }
		knownSpells = { [196] = true, [197] = true, [198] = true, [199] = true, [201] = true, [202] = true,
			[1180] = true, [15590] = true, [227] = true, [264] = true, [266] = true, [2567] = true, [5011] = true }
		-- POLEARMS (200) deliberately unlearned!
		mod.Refresh()
		local bar = assert(mod.GetBar(), "bar frame created")
		local entry = assert(mod.GetDisplayEntry(), "registered via ns:RegisterDisplay")
		assert(bar:IsShown(), "bar shown when main-hand weapon skill < level * 5")
		assert(entry.key == "M:WeaponSkillBar" and not ns.db.unlocked[entry.key], "display starts locked")
		assert(bar.Label.testText == "Swords", "bar displays weapon type")
		assert(bar.Value.testText == ns.L.WEAPONSKILL_BAR_VALUE:format(145, 200, 55), "bar shows rank, cap and remaining points")
		assert(fakeStatusValues.min == 0 and fakeStatusValues.max == 200 and fakeStatusValues.val == 145, "StatusBar updated")

		-- 3. Tooltip without Shift hides extra details & weapon masters
		shiftDown = false
		bar:GetScript("OnEnter")(bar)
		assert(registeredEvents.MODIFIER_STATE_CHANGED == true, "MODIFIER_STATE_CHANGED registered while hovered")
		local plainTip = TipText()
		assert(plainTip:find("Swords", 1, true), "compact tooltip shows weapon type")
		assert(plainTip:find(ns.L.WEAPONSKILL_TIP_PROGRESS:format(145, 200, 55), 1, true), "compact tooltip shows rank and remaining")
		assert(plainTip:find(ns.L.WEAPONSKILL_SHIFT_HINT, 1, true), "compact tooltip shows Shift hint")
		assert(not plainTip:find("Woo Ping", 1, true), "weapon master hidden without Shift")
		assert(not plainTip:find("Steel Broadsword", 1, true), "weapon item detail hidden without Shift")

		-- 4. Non-Shift modifier does not rebuild; LSHIFT rebuilds live with details & faction weapon master
		local prevLines = #tipLines
		lastModifierFrame:GetScript("OnEvent")(lastModifierFrame, "MODIFIER_STATE_CHANGED", "LCTRL", 1)
		assert(#tipLines == prevLines and not TipText():find("Woo Ping", 1, true), "Ctrl does not toggle Shift details")

		shiftDown = true
		lastModifierFrame:GetScript("OnEvent")(lastModifierFrame, "MODIFIER_STATE_CHANGED", "LSHIFT", 1)
		local shiftTip = TipText()
		assert(shiftTip:find("Steel Broadsword", 1, true), "Shift tooltip shows weapon item name")
		assert(shiftTip:find("145 (+5) / 200", 1, true), "Shift tooltip shows skill modifier")
		assert(shiftTip:find("Woo Ping", 1, true) and shiftTip:find("Stormwind", 1, true),
			"Shift tooltip shows Alliance weapon master for unlearned Polearms")
		assert(not shiftTip:find("Archibald", 1, true), "Horde weapon master excluded for Alliance character")

		-- 5. Releasing RSHIFT collapses tooltip live back to compact mode
		shiftDown = false
		lastModifierFrame:GetScript("OnEvent")(lastModifierFrame, "MODIFIER_STATE_CHANGED", "RSHIFT", 0)
		assert(not TipText():find("Woo Ping", 1, true) and TipText():find(ns.L.WEAPONSKILL_SHIFT_HINT, 1, true),
			"releasing Shift hides extra details live")

		-- 6. All class weapon skills learned -> Shift tooltip omits weapon masters ("bei Bedarf")
		knownSpells[200] = true
		shiftDown = true
		lastModifierFrame:GetScript("OnEvent")(lastModifierFrame, "MODIFIER_STATE_CHANGED", "LSHIFT", 1)
		local learnedTip = TipText()
		assert(learnedTip:find("Steel Broadsword", 1, true), "Shift tooltip still shows detailed training info")
		assert(not learnedTip:find("Woo Ping", 1, true) and not learnedTip:find(ns.L.WEAPONSKILL_MASTERS_HEADER, 1, true),
			"no weapon master listed once all class weapon skills are learned")

		-- 7. Disabling shiftDetails shows details without Shift
		shiftDown = false
		mod.db.shiftDetails = false
		mod:OnOptionChanged("shiftDetails")
		assert(TipText():find("Steel Broadsword", 1, true), "shiftDetails=false shows details without Shift")
		mod.db.shiftDetails = true

		-- Leaving bar unregisters MODIFIER_STATE_CHANGED
		bar:GetScript("OnLeave")(bar)
		assert(registeredEvents.MODIFIER_STATE_CHANGED == false, "MODIFIER_STATE_CHANGED unregistered on leave")

		-- 8. Reaching level * 5 hides bar; level-up brings it back
		skills[43].rank = 200
		mod.Refresh()
		assert(not bar:IsShown(), "bar hides once base skill reaches level * 5")

		mod.Refresh(41)
		assert(bar:IsShown() and bar.Value.testText == ns.L.WEAPONSKILL_BAR_VALUE:format(200, 205, 5),
			"level-up increases cap to level * 5 and shows bar again")
		level = 41

		-- 9. Dual-wielding same weapon type deduplicates; distinct weapons cycle and focus on skill-up
		equipped = { [16] = 1001, [17] = 1002 }
		local dupState = mod.CollectState()
		assert(#dupState.entries == 1 and #dupState.entries[1].slots == 2, "dual-wielding two 1H swords deduplicates")

		equipped = { [16] = 1001, [17] = 1003, [18] = 1004 }
		skills[43] = { skillID = 43, name = "Swords", rank = 190, modifier = 0, maxRank = 205 }
		skills[173] = { skillID = 173, name = "Daggers", rank = 150, modifier = 0, maxRank = 205 }
		skills[45] = { skillID = 45, name = "Bows", rank = 120, modifier = 0, maxRank = 205 }
		mod.Refresh()
		assert(bar.Label.testText == "Swords (1/3)", "multiple under-cap weapons show index counter")

		-- Skill-up on Daggers focuses Daggers automatically
		skills[173].rank = 151
		mod.Refresh()
		assert(bar.Label.testText == "Daggers (2/3)", "skill-up automatically focuses trained weapon")

		-- Middle-click cycles to Bows
		bar:GetScript("OnMouseUp")(bar, "MiddleButton")
		assert(bar.Label.testText == "Bows (3/3)", "middle-click cycles to next under-cap weapon")

		-- Left-click opens direct context menu
		bar:GetScript("OnMouseUp")(bar, "LeftButton")
		assert(#menuEntries >= 4, "left-click opens direct options context menu")

		-- Slot filter toggles work
		skills[43].rank = 205
		mod.db.includeOffhand = false
		mod.db.includeRanged = false
		mod.Refresh()
		assert(not bar:IsShown(), "excluding off-hand and ranged hides bar when main-hand is capped")
		mod.db.includeOffhand = true
		mod.db.includeRanged = true

		-- 10. Fist weapon uses Unarmed skill (162) and displays L.WEAPON_FIST
		equipped = { [16] = 1005 }
		skills = { [162] = { skillID = 162, name = "Unarmed", rank = 80, modifier = 0, maxRank = 205 } }
		mod.Refresh()
		assert(bar:IsShown() and bar.Label.testText == ns.L.WEAPON_FIST, "fist weapon reads Unarmed (162) and shows fist label")
		shiftDown = true
		bar:GetScript("OnEnter")(bar)
		assert(TipText():find("Unarmed", 1, true), "fist weapon Shift tooltip notes underlying Unarmed skill")
		bar:GetScript("OnLeave")(bar)
		shiftDown = false

		-- 11. Wand uses skill 228 and works cleanly without a weapon master
		classToken = "PRIEST"
		equipped = { [18] = 1006 }
		skills = { [228] = { skillID = 228, name = "Wands", rank = 90, modifier = 0, maxRank = 205 } }
		mod.Refresh()
		assert(bar:IsShown() and bar.Label.testText == "Wands", "wand shows skill 228 on bar")

		-- 12. Secret values do not error and safely hide bar
		secretValue = 41
		mod.Refresh()
		assert(not bar:IsShown(), "secret player level safely hides bar")
		secretValue = nil

		secretTable = skills[228]
		mod.Refresh()
		assert(not bar:IsShown(), "secret skill table safely hides bar")
		secretTable = nil

		-- 13. Disabling module hides bar
		mod.Refresh()
		assert(bar:IsShown(), "bar restored once secret cleared")
		mod.db.enabled = false
		mod:OnOptionChanged("enabled")
		assert(not bar:IsShown(), "disabling module hides bar")
	end)

	mod.db.enabled = savedOpts.enabled
	mod.db.includeOffhand = savedOpts.includeOffhand
	mod.db.includeRanged = savedOpts.includeRanged
	mod.db.shiftDetails = savedOpts.shiftDetails
	mod:UpdateWatch()
	print("WeaponSkill OK")
end)()
