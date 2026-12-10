(function()
	local roleplay = ns:GetModule("Roleplay")
	local names = roleplay.Names
	local notes = ns:GetModule("PlayerNotes")
	local listeners = upvalue(ns.RegisterEvent, "listeners")
	local function Fire(event, ...)
		listeners[event][names](names, event, ...)
	end
	local function Creature(id, suffix)
		return ("Creature-0-0-0-0-%d-%s"):format(id, suffix or "0")
	end

	local function MakeFrame(unit)
		local frame = NewFrame("Frame")
		frame.unit = unit
		local native = NewFrame("FontString")
		local overlay = NewFrame("FontString")
		frame.name = native
		frame.CreateFontString = function() return overlay end
		native.GetParent = function() return frame end
		native.GetLineHeight = function() return 12 end
		native.GetNumPoints = function() return 1 end
		native.GetPoint = function() return "BOTTOM" end
		overlay.SetPoint = function(self, point) self.point = point end
		native.GetVertexColor = function() return 1, 1, 1, 1 end
		native.GetTextColor = native.GetVertexColor
		overlay.SetText = function(self, text) self.text = text end
		native:SetAlpha(0.65)
		return frame, overlay
	end

	local target, targetName = MakeFrame("target")
	local plate, plateName = MakeFrame("nameplate1")
	local forbiddenPlate = { IsForbidden = function() return true end }
	local wolf, secondWolf, dwarf, gnome, newcomer = Creature(323), Creature(323, "1"), Creature(167), Creature(6328), "Player-1-000ABCD"
	local playerGuid, petGuid = "Player-1-0001234", "Pet-0-0-0-0-23-0"
	local guid = { player = playerGuid, pet = petGuid, target = wolf, nameplate1 = secondWolf, npc = dwarf, questnpc = gnome }
	local characterFriend, recent, battleNetFriend = false, false, false
	local pending, plateHook, interacting
	local savedCharacter = roleplay.cdb
	local legacyCharacter = ns.CopyDefaults(roleplay.charDefaults, { shared = true, profile = { name = "Alrik" } })
	local labels = ns.L.RP_UNKNOWN_RACES
	local types = ns.L.RP_UNKNOWN_CREATURE_TYPES

	WithMocks({
		{ _G, "TargetFrame", target },
		{ _G, "C_NamePlate", { GetNamePlates = function() return { { UnitFrame = plate, IsForbidden = function() return false end }, forbiddenPlate } end } },
		{ _G, "hooksecurefunc", function(name, callback) assert(name == "CompactUnitFrame_UpdateName"); plateHook = callback end },
		{ _G, "C_FriendList", { IsFriend = function(id) return id == newcomer and characterFriend end } },
		{ _G, "C_RecentAllies", { IsRecentAllyByGUID = function(id) return id == newcomer and recent end } },
		{ Enum, "PlayerInteractionType", { QuestGiver = 4, Merchant = 5, Banker = 8 } },
		{ _G, "C_PlayerInteractionManager", { IsInteractingWithNpcOfType = function() return interacting == true end } },
		{ _G, "C_BattleNet", { GetAccountInfoByGUID = function() return { isFriend = battleNetFriend } end } },
		{ _G, "UnitGUID", function(unit) return guid[unit] end },
		{ _G, "UnitIsUnit", function(unit, other) return guid[unit] == guid[other] end },
		{ _G, "UnitIsPlayer", function(unit) return guid[unit] == newcomer or guid[unit] == playerGuid end },
		{ _G, "UnitRace", function(unit) if guid[unit] == newcomer then return "Gnome", "Gnome", 7 end end },
		{ _G, "UnitSex", function() return 3 end },
		{ _G, "UnitCanAttack", function(_, unit) return guid[unit] == wolf or guid[unit] == secondWolf end },
		{ _G, "UnitIsEnemy", function() return false end },
		{ _G, "UnitCreatureType", function(unit) return "", (guid[unit] == wolf or guid[unit] == secondWolf) and 1 or 7 end },
		{ _G, "UnitFullName", function() return "Mila", "Funkenflug" end },
		{ _G, "RegionalUniqueNamesEnabled", function() return true end },
		{ _G, "GetRealmName", function() return "Forever" end },
		{ _G, "issecretvalue", function(value) return value == "secret" end },
		{ ns, "NextFrame", function(_, callback) assert(not pending); pending = callback end },
		{ ns, "RefreshGameTooltip", function() end },
		{ notes, "RefreshSocialTab", function() end },
		{ notes, "RefreshRecentAllyMarks", function() end },
		{ roleplay, "cdb", legacyCharacter },
		{ roleplay.db, "enabled", true },
		{ roleplay.db, "unknownNames", false },
	}, function()
		local function Flush()
			local callback = pending
			pending = nil
			if callback then callback() end
		end
		assert(names.GetLabel("target") == nil and target.name:GetAlpha() == 0.65)
		roleplay.db.unknownNames = true
		roleplay:OnOptionChanged("unknownNames")
		assert(targetName.text == types[1] and target.name:GetAlpha() == 0)
		assert(plateName.text == types[1] and plate.name:GetAlpha() == 0 and plateName.point == "BOTTOM")
		assert(names.GetLabel("npc") == labels[3][1] and names.GetLabel("questnpc") == labels[7][2])
		assert(names.GetLabel("player") == nil and names.GetLabel("missing") == nil)
		guid.mouseover = "secret"
		assert(names.GetLabel("mouseover") == nil and names.GetLabel("secret") == nil)
		Fire("PARTY_KILL", "secret", wolf)
		Fire("PARTY_KILL", playerGuid, "secret")
		Fire("PARTY_KILL", newcomer, wolf)
		assert(names.GetLabel("target") == types[1] and not pending)

		Fire("PARTY_KILL", petGuid, wolf)
		Fire("PARTY_KILL", playerGuid, wolf)
		assert(legacyCharacter.defeatedNpcs[323] == true and names.GetLabel("nameplate1") == nil)
		Flush()
		assert(not targetName:IsShown() and target.name:GetAlpha() == 0.65)
		assert(not plateName:IsShown() and plate.name:GetAlpha() == 0.65)

		Fire("QUEST_DETAIL", 4850)
		guid.questnpc = nil
		Fire("QUEST_COMPLETE")
		Fire("BANKFRAME_OPENED")
		guid.questnpc, interacting = "secret", true
		Fire("QUEST_COMPLETE")
		interacting = false
		assert(not next(legacyCharacter.metNpcs) and not pending)
		guid.questnpc = gnome
		Fire("QUEST_DETAIL")
		assert(names.GetLabel("questnpc") == nil and names.GetLabel("npc") == labels[3][1])
		Fire("GOSSIP_SHOW")
		assert(names.GetLabel("npc") == nil)
		Flush()
		assert(legacyCharacter.metNpcs[167] and legacyCharacter.metNpcs[6328])
		guid.npc, interacting = Creature(222), true
		Fire("MERCHANT_SHOW")
		assert(legacyCharacter.metNpcs[222])
		guid.npc, interacting = dwarf, false
		Flush()
		assert(legacyCharacter.shared and legacyCharacter.profile.name == "Alrik")

		guid.target, guid.nameplate1 = newcomer, newcomer
		Fire("PLAYER_TARGET_CHANGED")
		plateHook(plate)
		assert(targetName.text == labels[7][2] and plateName.text == labels[7][2])
		Fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
		assert(not plateName:IsShown() and plate.name:GetAlpha() == 0.65)
		for _, kind in ipairs({ "character", "recent", "battle.net" }) do
			characterFriend, recent, battleNetFriend = kind == "character", kind == "recent", kind == "battle.net"
			assert(names.GetLabel("target") == nil, kind)
		end
		battleNetFriend = false
		local key = notes.KeyForName("Mila Funkenflug")
		notes.Set(key, "Mila Funkenflug", "The miller", nil)
		assert(names.GetLabel("target") == labels[7][2])
		notes.Set(key, "Mila Funkenflug", nil, "friend")
		assert(names.GetLabel("target") == nil)
		notes.Set(key, "Mila Funkenflug", nil, "enemy")
		assert(names.GetLabel("target") == nil)
		notes.Set(key, "Mila Funkenflug", "", false)
		assert(names.GetLabel("target") == labels[7][2])
		Flush()

		roleplay.cdb = ns.CopyDefaults(roleplay.charDefaults, {})
		guid.target = wolf
		assert(names.GetLabel("target") == types[1] and names.GetLabel("npc") == labels[3][1])
		roleplay.cdb = ns.CopyDefaults(roleplay.charDefaults, legacyCharacter)
		assert(names.GetLabel("target") == nil and names.GetLabel("npc") == nil)
		guid.target = Creature(999999)
		assert(names.GetLabel("target") == types[7])
		Fire("PLAYER_TARGET_CHANGED")
		assert(targetName:IsShown())
		roleplay.db.unknownNames = false
		roleplay:OnOptionChanged("unknownNames")
		assert(names.GetLabel("target") == nil and target.name:GetAlpha() == 0.65)
		assert(not (listeners.PARTY_KILL and listeners.PARTY_KILL[names]))
	end)
	assert(roleplay.cdb == savedCharacter)
	print("roleplay names, contact exceptions, history and frame cleanup OK")
end)()
