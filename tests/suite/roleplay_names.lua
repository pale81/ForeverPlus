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
		local vr, vg, vb = 1, 1, 1
		native.GetVertexColor = function(self) return vr, vg, vb, self:GetAlpha() end
		native.GetTextColor = function(self) return 1, 0.82, 0, self:GetAlpha() end
		native.SetVertexColor = function(self, r, g, b, a)
			vr, vg, vb = r, g, b
			self:SetAlpha(a or 1)
		end
		overlay.SetVertexColor = function(self, _, _, _, a) self:SetAlpha(a or 1) end
		overlay.SetTextColor = function(self, _, _, _, a) self:SetAlpha(a or 1) end
		overlay.SetText = function(self, text) self.text = text end
		native:SetAlpha(0.65)
		return frame, overlay
	end

	local target, targetName = MakeFrame("target")
	local targetNative = target.name
	local targetMain = NewFrame("Frame")
	targetMain.Name = targetNative
	target.TargetFrameContent = NewFrame("Frame")
	target.TargetFrameContent.TargetFrameContentMain = targetMain
	target.name = NewFrame("FontString")
	local plate, plateName = MakeFrame("nameplate1")
	plate.optionTable = { displayName = true, displayNameWhenSelected = true }
	plate.widgetsOnlyMode = false
	local forbiddenPlate = { IsForbidden = function() return true end }
	local wolf, secondWolf, dwarf, gnome, newcomer = Creature(323), Creature(323, "1"), Creature(658), Creature(6328), "Player-1-000ABCD"
	local playerGuid, petGuid = "Player-1-0001234", "Pet-0-0-0-0-23-0"
	local guid = { player = playerGuid, pet = petGuid, target = wolf, nameplate1 = secondWolf, npc = dwarf, questnpc = gnome }
	local foreignPet, summon = "Pet-0-0-0-0-23-1", Creature(658, "1")
	local mountaineer, hostileGuard, enemyGrunt = Creature(853), Creature(3296), Creature(440)
	local owner = { [foreignPet] = newcomer, [summon] = newcomer, [petGuid] = playerGuid }
	local lineFilters = {}
	local lineTypes = { None = 0, UnitOwner = 16, UnitType = 48 }
	local tooltipTypes = { Item = 0, Unit = 2 }
	local tooltip = NewFrame("GameTooltip")
	local unitData = { type = tooltipTypes.Unit }
	local tooltipLines, noToken = 1, false
	tooltip.GetProcessingTooltipInfo = function() return { tooltipData = unitData } end
	tooltip.NumLines = function() return tooltipLines end
	local cvars = {
		UnitNamePlayerGuild = "1", UnitNameGuildTitle = "0", UnitNameFriendlyMinionName = "1",
		UnitNameFocused = "1", UnitNameNPC = "1", UnitNameInteractiveNPC = "1",
	}
	local overrides = {}
	local characterFriend, recent, battleNetFriend = false, false, false
	local recentRequested = false
	local party, raid, guild
	local pending, targetHook, plateHook, interacting
	local savedCharacter = roleplay.cdb
	local legacyCharacter = ns.CopyDefaults(roleplay.charDefaults, { shared = true, profile = { name = "Alrik" } })
	local labels = ns.L.RP_UNKNOWN_RACES
	local types = ns.L.RP_UNKNOWN_CREATURE_TYPES

	WithMocks({
		{ _G, "TargetFrame", target },
		{ _G, "GameTooltip", tooltip },
		{ Enum, "TooltipDataLineType", lineTypes },
		{ Enum, "TooltipDataType", tooltipTypes },
		{ TooltipDataProcessor, "AddLinePreCall", function(kind, fn) lineFilters[kind] = fn end },
		{ _G, "UnitOwnerGUID", function(unit) return owner[guid[unit]] end },
		{ _G, "UnitIsOtherPlayersPet", function(unit) return guid[unit] == foreignPet end },
		{ _G, "UnitTokenFromGUID", function(id) if not noToken and guid.target == id then return "target" end end },
		{ _G, "GetGuildInfo", function() return "Prima Maestra" end },
		{ _G, "GetCVar", function(key) return cvars[key] end },
		{ _G, "C_CVar", {
			SetTempCVar = function(key, value)
				assert(cvars[key] ~= nil, "attempt to override an unsupported CVar")
				overrides[key] = value
			end,
			RemoveTempCVar = function(key)
				assert(overrides[key] ~= nil, "attempt to remove an unowned override")
				overrides[key] = nil
			end,
		} },
		{ _G, "InCombatLockdown", function() return true end },
		{ _G, "C_NamePlate", { GetNamePlates = function() return { { UnitFrame = plate, IsForbidden = function() return false end }, forbiddenPlate } end,
			GetNamePlateForUnit = function() end } },
		{ _G, "hooksecurefunc", function(name, callback)
			if name == "UnitFrame_Update" then targetHook = callback else
				assert(name == "CompactUnitFrame_UpdateName")
				plateHook = callback
			end
		end },
		{ _G, "C_FriendList", { IsFriend = function(id) return id == newcomer and characterFriend end } },
		{ _G, "C_RecentAllies", { IsRecentAllyByGUID = function(id) return id == newcomer and recent end,
			-- Restricted API: calling it from addon code raises ADDON_ACTION_FORBIDDEN on a fresh login.
			IsSystemEnabled = function() return true end, IsRecentAllyDataReady = function() return false end,
			TryRequestRecentAlliesData = function() recentRequested = true end } },
		{ Enum, "PlayerInteractionType", { QuestGiver = 4, Merchant = 5, Banker = 8 } },
		{ _G, "C_PlayerInteractionManager", { IsInteractingWithNpcOfType = function() return interacting == true end } },
		{ _G, "C_BattleNet", { GetAccountInfoByGUID = function() return { isFriend = battleNetFriend } end } },
		{ _G, "UnitGUID", function(unit) return guid[unit] end },
		{ _G, "UnitIsUnit", function(unit, other) return guid[unit] == guid[other] end },
		{ _G, "UnitIsPlayer", function(unit) return guid[unit] == newcomer or guid[unit] == playerGuid end },
		{ _G, "UnitInParty", function(unit) if guid[unit] == newcomer then return party end end },
		{ _G, "UnitInRaid", function(unit) if guid[unit] == newcomer then return raid end end },
		{ _G, "UnitIsInMyGuild", function(unit) if guid[unit] == newcomer then return guild end end },
		{ _G, "UnitRace", function(unit) if guid[unit] == newcomer then return "Gnome", "Gnome", 7 end end },
		{ _G, "UnitSex", function() return 3 end },
		{ _G, "UnitCanAttack", function(_, unit)
			local id = guid[unit]
			return id == wolf or id == secondWolf or id == hostileGuard or id == enemyGrunt
		end },
		{ _G, "UnitIsEnemy", function() return false end },
		{ _G, "UnitCreatureType", function(unit)
			local id = guid[unit]
			if id == wolf or id == secondWolf then return "", 1 end
			if id == foreignPet then return "", 3 end
			return "", 7
		end },
		{ _G, "UnitFullName", function() return "Mila", "Funkenflug" end },
		{ _G, "UnitName", function(unit) if guid[unit] == dwarf then return "Sten Stoutarm" end end },
		{ _G, "RegionalUniqueNamesEnabled", function() return true end },
		{ _G, "GetRealmName", function() return "Forever" end },
		{ _G, "issecretvalue", function(value) return value == "secret" end },
		{ _G, "issecrettable", function() return false end },
		{ ns, "NextFrame", function(_, callback) assert(not pending); pending = callback end },
		{ ns, "RefreshGameTooltip", function() end },
		{ notes, "RefreshSocialTab", function() end },
		{ notes, "RefreshRecentAllyMarks", function() end },
		{ roleplay, "cdb", legacyCharacter },
		{ roleplay.db, "enabled", true },
		{ roleplay.db, "unknownNames", false },
		{ roleplay.db, "revealNpcNamesOnTalk", false },
		{ ns.db, "innkeepers", {} },
	}, function()
		local function Flush()
			local callback = pending
			pending = nil
			if callback then callback() end
		end
		assert(names.GetLabel("target") == nil and targetNative:GetAlpha() == 0.65)
		roleplay.db.unknownNames = true
		roleplay:OnOptionChanged("unknownNames")
		assert(not recentRequested, "recent allies data must not be requested from addon code")
		assert(overrides.UnitNamePlayerGuild == "0" and overrides.UnitNameFriendlyMinionName == "0")
		assert(cvars.UnitNamePlayerGuild == "1" and cvars.UnitNameGuildTitle == "0")
		assert(overrides.UnitNameFocused == "0" and overrides.UnitNameNPC == "0" and overrides.UnitNameInteractiveNPC == "0")
		assert(targetName.text == types[1] and targetNative:GetAlpha() == 0 and target.name:GetAlpha() == 1)
		targetNative:SetAlpha(0.65)
		targetHook(plate)
		assert(targetNative:GetAlpha() == 0.65)
		targetHook(target)
		assert(targetNative:GetAlpha() == 0 and targetName.text == types[1])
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
		assert(not targetName:IsShown() and targetNative:GetAlpha() == 0.65)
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
		guid.target, guid.nameplate1 = dwarf, dwarf
		Fire("PLAYER_TARGET_CHANGED")
		plate.name:Hide()
		plateHook(plate)
		assert(targetName.text == labels[3][1] and plateName.text == labels[3][1] and plateName:IsShown())
		Fire("QUEST_DETAIL")
		assert(names.GetLabel("questnpc") == labels[7][2] and names.GetLabel("npc") == labels[3][1])
		Fire("GOSSIP_SHOW")
		Flush()
		assert(names.GetLabel("npc") == labels[3][1])
		assert(targetName:IsShown() and targetNative:GetAlpha() == 0 and plateName:IsShown())
		assert(legacyCharacter.metNpcs[658] and legacyCharacter.metNpcs[6328])
		guid.npc, interacting = Creature(222), true
		Fire("MERCHANT_SHOW")
		assert(legacyCharacter.metNpcs[222])
		guid.npc, interacting = dwarf, false
		Flush()
		assert(legacyCharacter.shared and legacyCharacter.profile.name == "Alrik")
		roleplay.db.revealNpcNamesOnTalk = true
		roleplay:OnOptionChanged("revealNpcNamesOnTalk")
		Flush()
		assert(names.GetLabel("npc") == nil and names.GetLabel("questnpc") == nil)
		assert(targetNative:GetAlpha() == 0.65 and plateName:IsShown() and plateName.text == "Sten Stoutarm")
		roleplay.db.revealNpcNamesOnTalk = false
		roleplay:OnOptionChanged("revealNpcNamesOnTalk")
		Flush()
		assert(names.GetLabel("npc") == labels[3][1] and targetNative:GetAlpha() == 0)
		assert(plateName:IsShown() and plateName.text == labels[3][1])
		plate.name:Show()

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
		assert(targetNative:GetAlpha() == 0)
		party = true
		Fire("GROUP_ROSTER_UPDATE")
		Flush()
		assert(not names.GetLabel("target") and targetNative:GetAlpha() == 0.65)
		party, raid = nil, 12
		Fire("GROUP_ROSTER_UPDATE")
		Flush()
		assert(not names.GetLabel("target") and targetNative:GetAlpha() == 0.65)
		raid, guild = nil, true
		Fire("GROUP_ROSTER_UPDATE")
		Fire("GUILD_ROSTER_UPDATE")
		Flush()
		assert(not names.GetLabel("target") and targetNative:GetAlpha() == 0.65)
		guild = false
		Fire("PLAYER_GUILD_UPDATE", "target")
		Flush()
		assert(names.GetLabel("target") == labels[7][2] and targetNative:GetAlpha() == 0)
		party, raid, guild = "secret", "secret", "secret"
		assert(names.GetLabel("target") == labels[7][2])
		party, raid, guild = nil, nil, nil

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

		local hideOwner = lineFilters[lineTypes.UnitOwner]
		local hideGuild = lineFilters[lineTypes.None]
		guid.target, unitData.guid = newcomer, newcomer
		assert(hideGuild(tooltip, { leftText = "Prima Maestra" }))
		assert(hideGuild(tooltip, { leftText = "|cff00ff00<Prima Maestra>|r" }))
		noToken = true
		assert(hideGuild(tooltip, { leftText = "<Prima Maestra>" }))
		noToken = false
		assert(not hideGuild(tooltip, { leftText = "Level 7" }))
		assert(not hideGuild(tooltip, { leftText = "secret" }))
		tooltipLines = 2
		assert(not hideGuild(tooltip, { leftText = "<Prima Maestra>" }))
		tooltipLines = 1
		unitData.type = Enum.TooltipDataType.Item
		assert(not hideGuild(tooltip, { leftText = "<Prima Maestra>" }))
		assert(not hideOwner(tooltip))
		unitData.type = Enum.TooltipDataType.Unit
		guid.target, unitData.guid = foreignPet, foreignPet
		assert(names.GetLabel("target") == types[3] and hideOwner(tooltip))
		assert(not hideGuild(tooltip, { leftText = "Prima Maestra" }))
		guid.target, unitData.guid = summon, summon
		assert(names.GetLabel("target") == types[7] and hideOwner(tooltip))
		guid.target, unitData.guid = petGuid, petGuid
		assert(not names.GetLabel("target") and not hideOwner(tooltip))
		noToken = true
		assert(not hideOwner(tooltip))
		noToken = false

		local guardLabel = ns.L.RP_UNKNOWN_GUARD
		local guardIDs = {
			68, 727, 853, 1276, 1965, 4262, 4996, 5595, 5624, 9460,
			12047, 12996, 13076, 14363, 14365, 14367, 14375, 14378,
			253474, 267007, 274935, 276083, 278166,
		}
		for _, id in ipairs(guardIDs) do
			guid.target = Creature(id)
			assert(names.GetLabel("target") == guardLabel, ("guard %d"):format(id))
		end
		guid.target = Creature(5099)
		assert(names.GetLabel("target") == labels[3][2], "merged EG build maps Ironforge dwarf banker")
		local savedSex = UnitSex
		guid.target = Creature(861)
		UnitSex = function() return 2 end
		assert(names.GetLabel("target") == labels[2][1], "same-race both-sexes NPC uses male UnitSex")
		UnitSex = function() return 3 end
		assert(names.GetLabel("target") == labels[2][2], "same-race both-sexes NPC uses female UnitSex")
		UnitSex = function() end
		assert(names.GetLabel("target") == types[7], "same-race both-sexes NPC falls back without UnitSex")
		UnitSex = savedSex
		guid.target = hostileGuard
		assert(names.GetLabel("target") == guardLabel)
		guid.target = enemyGrunt
		assert(names.GetLabel("target") == types[7])

		local innkeeper = ns.L.RP_UNKNOWN_INNKEEPER
		for _, id in ipairs({ 295, 1247, 5688, 6740, 14731, 254089 }) do
			guid.target = Creature(id)
			assert(names.GetLabel("target") == innkeeper[2], ("innkeeper %d"):format(id))
		end
		local sex = UnitSex
		UnitSex = function() return 2 end
		assert(names.GetLabel("target") == innkeeper[1])
		UnitSex = function() end
		assert(names.GetLabel("target") == innkeeper[2], "the recorded appearance supplies the missing sex")
		guid.target = Creature(1464)
		assert(names.GetLabel("target") == innkeeper[1], "innkeepers with no sex or appearance use the fallback")
		UnitSex = sex
		guid.target = Creature(6778)
		assert(names.GetLabel("target") ~= innkeeper[2], "assistant innkeepers keep their race")
		guid.target = Creature(424242)
		assert(names.GetLabel("target") ~= innkeeper[2])
		ns.db.innkeepers[424242] = { "Gastwirtin Probe", 1453, 50, 50, "A" }
		assert(names.GetLabel("target") == innkeeper[2], "innkeepers found by the player")
		ns.db.innkeepers[424242] = nil
		Fire("PARTY_KILL", playerGuid, Creature(6740))
		Flush()
		guid.target = Creature(6740)
		assert(names.GetLabel("target") == nil, "defeated innkeepers show their names")
		roleplay.cdb.defeatedNpcs[6740] = nil

		guid.target, guid.npc, guid.nameplate1 = mountaineer, mountaineer, mountaineer
		Fire("PLAYER_TARGET_CHANGED")
		plateHook(plate)
		assert(targetName.text == guardLabel and plateName.text == guardLabel)
		Fire("GOSSIP_SHOW")
		Flush()
		assert(names.GetLabel("npc") == guardLabel)
		roleplay.db.revealNpcNamesOnTalk = true
		roleplay:OnOptionChanged("revealNpcNamesOnTalk")
		Flush()
		assert(names.GetLabel("npc") == nil)
		roleplay.db.revealNpcNamesOnTalk = false
		roleplay:OnOptionChanged("revealNpcNamesOnTalk")
		Flush()
		assert(names.GetLabel("target") == guardLabel)
		Fire("PARTY_KILL", playerGuid, mountaineer)
		Flush()
		assert(names.GetLabel("target") == nil)
		guid.npc = dwarf

		roleplay.cdb = ns.CopyDefaults(roleplay.charDefaults, {})
		guid.target = wolf
		assert(names.GetLabel("target") == types[1] and names.GetLabel("npc") == labels[3][1])
		roleplay.cdb = ns.CopyDefaults(roleplay.charDefaults, legacyCharacter)
		assert(names.GetLabel("target") == nil and names.GetLabel("npc") == labels[3][1])
		guid.target = Creature(999999)
		assert(names.GetLabel("target") == types[7])
		Fire("PLAYER_TARGET_CHANGED")
		assert(targetName:IsShown() and targetName:GetAlpha() == 0.65)
		-- Repeated repaints after native:SetAlpha(0) must never copy native alpha 0 onto the overlay.
		targetHook(target)
		Fire("UNIT_FACTION", "target")
		assert(targetName:GetAlpha() == 0.65 and targetNative:GetAlpha() == 0)
		targetNative:SetVertexColor(0.5, 0.5, 0.5, 0)
		Fire("UNIT_FACTION", "target")
		assert(targetName:GetAlpha() == 0.65 and targetNative:GetAlpha() == 0)
		roleplay.db.unknownNames = false
		roleplay:OnOptionChanged("unknownNames")
		assert(names.GetLabel("target") == nil and targetNative:GetAlpha() == 0.65)
		assert(not (listeners.PARTY_KILL and listeners.PARTY_KILL[names]))
		assert(cvars.UnitNamePlayerGuild == "1" and cvars.UnitNameFriendlyMinionName == "1")
		assert(cvars.UnitNameGuildTitle == "0" and cvars.UnitNameFocused == "1" and not next(overrides))
		assert(not hideGuild(tooltip, { leftText = "<Prima Maestra>" }) and not hideOwner(tooltip))

		roleplay.db.unknownNames = true
		names.Apply()
		assert(overrides.UnitNamePlayerGuild == "0" and overrides.UnitNameFriendlyMinionName == "0")
		Fire("PLAYER_LOGOUT")
		assert(not next(overrides))
		assert(cvars.UnitNamePlayerGuild == "1" and cvars.UnitNameFriendlyMinionName == "1")
		roleplay.db.unknownNames = false
		names.Apply()
	end)
	assert(roleplay.cdb == savedCharacter)
	print("roleplay target updates, optional NPC names, minion/guild tooltips and CVar restoration OK")
end)()
