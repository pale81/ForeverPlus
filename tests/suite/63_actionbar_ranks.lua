-- ActionBarRanks: outdated spell rank badges, action tooltip hint, macro detection,
-- secret-value safety, combat deferral and one-click upgrade.
(function()
	local mod = ns:GetModule("ActionBarRanks")
	assert(mod, "ActionBarRanks module loaded")
	assert(mod.db.warnOutdated == true, "warnOutdated defaults to true")

	local warnOpt
	for _, opt in ipairs(mod.options or {}) do
		if opt.key == "warnOutdated" then
			warnOpt = opt
			break
		end
	end
	assert(warnOpt and warnOpt.new == true, "warnOutdated marked as new")

	local saved = {
		getNumLines = C_SpellBook.GetNumSpellBookSkillLines,
		getLineInfo = C_SpellBook.GetSpellBookSkillLineInfo,
		getBookItem = C_SpellBook.GetSpellBookItemInfo,
		getSpellName = C_Spell.GetSpellName,
		getSpellSubtext = C_Spell.GetSpellSubtext,
		pickupSpell = C_Spell.PickupSpell,
		getActionInfo = GetActionInfo,
		hasAction = HasAction,
		getMacroSpell = GetMacroSpell,
		placeAction = PlaceAction,
		clearCursor = ClearCursor,
		getCursor = GetCursorInfo,
		inCombat = InCombatLockdown,
		isSecret = issecretvalue,
		frames = ActionBarButtonEventsFrame and ActionBarButtonEventsFrame.frames,
		warnOutdated = mod.db.warnOutdated,
		printAlways = ns.PrintAlways,
	}

	local spells = {
		[101] = { name = "Fireball", sub = "Rank 1" },
		[102] = { name = "Fireball", sub = "Rank 2" },
		[104] = { name = "Fireball", sub = "Rank 4" },
		[201] = { name = "Blink", sub = "" },
		[301] = { name = "Frostbolt", sub = "Rank 1" },
		[303] = { name = "Frostbolt", sub = "Rank 3" },
		[401] = { name = "Arcane Intellect", sub = "Rank 1" },
		[402] = { name = "Arcane Intellect", sub = "Rank 2" },
		[501] = { name = "SecretBolt", sub = "Rank 1" },
		[502] = { name = "SecretBolt", sub = "Rank 2" },
	}
	local bookItems = {
		[1] = { itemType = Enum.SpellBookItemType.Spell, spellID = 101, name = "Fireball", subName = "Rank 1", isPassive = false },
		[2] = { itemType = Enum.SpellBookItemType.Spell, spellID = 104, name = "Fireball", subName = "Rank 4", isPassive = false },
		[3] = { itemType = Enum.SpellBookItemType.Spell, spellID = 201, name = "Blink", subName = "", isPassive = false },
		[4] = { itemType = Enum.SpellBookItemType.Spell, spellID = 303, name = "Frostbolt", subName = "Rank 3", isPassive = false },
		[5] = { itemType = Enum.SpellBookItemType.Spell, spellID = 402, name = "Arcane Intellect", subName = "Rank 2", isPassive = true },
	}
	local actions = {
		[1] = { "spell", 102 }, -- outdated direct spell (Rank 2 vs Rank 4)
		[2] = { "spell", 104 }, -- current highest rank
		[3] = { "macro", 7 },   -- macro casting outdated Frostbolt Rank 1
		[4] = { "spell", 201 }, -- rankless spell
		[5] = { "spell", 401 }, -- passive highest rank in book should be ignored
		[6] = { "spell", 501 }, -- secret value test
	}
	local macros = { [7] = 301 }
	local combat = false
	local secretValues = {}
	local pickedSpell = nil
	local placed = {}
	local printed = {}

	C_SpellBook.GetNumSpellBookSkillLines = function()
		return 2
	end
	C_SpellBook.GetSpellBookSkillLineInfo = function(line)
		if line == 1 then
			return { name = "General", itemIndexOffset = 0, numSpellBookItems = #bookItems, isGuild = false }
		end
		return { name = "Offspec", itemIndexOffset = 10, numSpellBookItems = 1, offSpecID = 99 }
	end
	C_SpellBook.GetSpellBookItemInfo = function(slot)
		return bookItems[slot]
	end
	C_Spell.GetSpellName = function(id)
		local entry = spells[id]
		if not entry then return nil end
		return entry.secretName or entry.name
	end
	C_Spell.GetSpellSubtext = function(id)
		local entry = spells[id]
		if not entry then return nil end
		return entry.secretSub or entry.sub
	end
	C_Spell.PickupSpell = function(id)
		pickedSpell = id
	end
	GetActionInfo = function(slot)
		local a = actions[slot]
		if a then
			return a[1], a[2]
		end
	end
	HasAction = function(slot)
		return actions[slot] ~= nil
	end
	GetMacroSpell = function(id)
		return macros[id]
	end
	PlaceAction = function(slot)
		placed[#placed + 1] = { slot = slot, spellID = pickedSpell }
		actions[slot] = { "spell", pickedSpell }
	end
	ClearCursor = function()
		pickedSpell = nil
	end
	GetCursorInfo = function()
		return nil
	end
	InCombatLockdown = function()
		return combat
	end
	issecretvalue = function(v)
		return secretValues[v] == true
	end
	ns.PrintAlways = function(fmt, ...)
		printed[#printed + 1] = select("#", ...) > 0 and fmt:format(...) or fmt
	end

	-- Create mock action buttons and track textures without mutating custom keys on the button.
	local function MakeButton(slot)
		local b = NewFrame("CheckButton")
		b.action = slot
		b._textures = {}
		local origCreateTexture = b.CreateTexture
		function b:CreateTexture(...)
			local tex = origCreateTexture(self, ...)
			self._textures[#self._textures + 1] = tex
			return tex
		end
		return b
	end

	local b1, b2, b3, b4, b5 = MakeButton(1), MakeButton(2), MakeButton(3), MakeButton(4), MakeButton(5)
	ActionBarButtonEventsFrame = ActionBarButtonEventsFrame or {}
	ActionBarButtonEventsFrame.frames = { b1, b2, b3, b4, b5 }

	-- Mark spell 501 name as secret.
	local secretTag = "SECRET_SPELL"
	secretValues[secretTag] = true
	spells[501].secretName = secretTag

	mod.db.warnOutdated = true
	mod:UpdateWatch()
	mod.Refresh(true)

	-- 1. Detection accuracy
	local info1 = mod.SlotInfo(1)
	assert(info1 and info1.rank == 2 and info1.bestRank == 4 and info1.bestSpellID == 104 and not info1.isMacro, "outdated direct spell detected")
	assert(mod.SlotInfo(2) == nil, "highest rank is not flagged")
	local info3 = mod.SlotInfo(3)
	assert(info3 and info3.rank == 1 and info3.bestRank == 3 and info3.isMacro == true, "outdated macro spell detected")
	assert(mod.SlotInfo(4) == nil, "rankless spell not flagged")
	assert(mod.SlotInfo(5) == nil, "passive spell in spellbook ignored")
	assert(mod.SlotInfo(6) == nil, "secret spell name safely ignored")

	-- 2. Badges shown only on outdated buttons, no custom fields written onto Blizzard button frames
	assert(#b1._textures == 1 and b1._textures[1]:IsShown(), "badge shown on outdated spell button")
	assert(#b2._textures == 0, "no badge created on up-to-date button")
	assert(#b3._textures == 1 and b3._textures[1]:IsShown(), "badge shown on outdated macro button")
	assert(#b4._textures == 0 and #b5._textures == 0, "no badge on rankless/passive buttons")
	for k in pairs(b1) do
		assert(k == "action" or k == "_textures" or k == "CreateTexture" or type(k) == "string" and not k:find("^fp"), "no fp fields written to Blizzard action button")
	end

	-- 3. Tooltip hook adds warning line for direct spells and macros, not for current ranks
	local OnSetAction = upvalue(mod.OnLogin, "OnSetAction")
	assert(type(OnSetAction) == "function", "OnSetAction handler exists")
	local addedLines = {}
	local origAddLine = GameTooltip.AddLine
	GameTooltip.AddLine = function(_, text)
		addedLines[#addedLines + 1] = text
	end
	OnSetAction(GameTooltip, 1)
	assert(#addedLines == 1 and addedLines[1]:find("2") and addedLines[1]:find("4"), "direct spell tooltip line added")
	addedLines = {}
	OnSetAction(GameTooltip, 2)
	assert(#addedLines == 0, "no tooltip line for current rank")
	OnSetAction(GameTooltip, 3)
	assert(#addedLines == 1 and addedLines[1]:find("1") and addedLines[1]:find("3"), "macro tooltip line added")

	-- 4. Disabling option hides badges and suppresses tooltip lines
	mod.db.warnOutdated = false
	mod:OnOptionChanged("warnOutdated")
	assert(not b1._textures[1]:IsShown() and not b3._textures[1]:IsShown(), "disabling option hides all badges")
	addedLines = {}
	OnSetAction(GameTooltip, 1)
	assert(#addedLines == 0, "disabling option suppresses tooltip line")

	-- Re-enable
	mod.db.warnOutdated = true
	mod:OnOptionChanged("warnOutdated")
	assert(b1._textures[1]:IsShown() and b3._textures[1]:IsShown(), "re-enabling option restores badges")

	-- 5. Combat deferral for UpgradeAll
	combat = true
	placed = {}
	printed = {}
	mod.UpgradeAll()
	assert(#placed == 0, "no action replacement in combat")
	assert(#printed == 1 and printed[1] == ns.L.ACTIONBAR_RANKS_COMBAT, "combat deferral message printed")

	-- Leave combat -> RunOutOfCombat queue runs
	combat = false
	local queue = ns.CorePrivate and ns.CorePrivate.regenQueue
	assert(queue and #queue > 0, "upgrade queued for out of combat")
	ns.CorePrivate.regenQueue = {}
	for i = 1, #queue do
		queue[i]()
	end
	assert(#placed == 1 and placed[1].slot == 1 and placed[1].spellID == 104, "direct slot upgraded after combat")
	assert(not b1._textures[1]:IsShown(), "badge hidden after slot upgraded")
	assert(b3._textures[1]:IsShown(), "macro slot untouched and still badged")

	-- 6. Slash command status output when only macro remains
	printed = {}
	mod.Command("ranks")
	assert(#printed == 2 and printed[2]:find("Frostbolt"), "slash status lists remaining outdated macro")

	-- Restore mocked globals
	GameTooltip.AddLine = origAddLine
	C_SpellBook.GetNumSpellBookSkillLines = saved.getNumLines
	C_SpellBook.GetSpellBookSkillLineInfo = saved.getLineInfo
	C_SpellBook.GetSpellBookItemInfo = saved.getBookItem
	C_Spell.GetSpellName = saved.getSpellName
	C_Spell.GetSpellSubtext = saved.getSpellSubtext
	C_Spell.PickupSpell = saved.pickupSpell
	GetActionInfo = saved.getActionInfo
	HasAction = saved.hasAction
	GetMacroSpell = saved.getMacroSpell
	PlaceAction = saved.placeAction
	ClearCursor = saved.clearCursor
	GetCursorInfo = saved.getCursor
	InCombatLockdown = saved.inCombat
	issecretvalue = saved.isSecret
	if ActionBarButtonEventsFrame then
		ActionBarButtonEventsFrame.frames = saved.frames
	end
	ns.PrintAlways = saved.printAlways
	mod.db.warnOutdated = saved.warnOutdated
	mod:UpdateWatch()
	print("ActionBarRanks OK")
end)()
