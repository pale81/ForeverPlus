-- Quest mob arrow without visible enemy nameplates: background hidden/click-through enemy plates,
-- arrow marker on quest enemies, V-key CVAR_UPDATE toggle, combat deferral, and clean restore.
(function()
	local quests = ns:GetModule("Quests")
	assert(quests.defaults.questMobArrow == false, "questMobArrow defaults to false")

	local foundOpt
	for _, opt in ipairs(quests.options) do
		if opt.key == "questMobArrow" then
			foundOpt = opt
			break
		end
	end
	assert(foundOpt and foundOpt.new == true, "questMobArrow option exists and carries the NEW badge")

	local saved = {
		GetCVar, SetCVar, C_NamePlate, _G.C_NamePlateManager, Enum.NamePlateType,
		UnitExists, UnitIsFriend, UnitIsPlayer, UnitCanAttack, UnitGUID,
		C_QuestLog.UnitIsRelatedToActiveQuest, C_TooltipInfo.GetUnit,
		InCombatLockdown, issecretvalue, quests.db.questMobArrow, quests.db.nameplateIcons, quests.db.questMobArrowStyle,
	}

	local cvars = {
		nameplateShowEnemies = "0",
		nameplateShowAll = "0",
		nameplateShowFriendlyNpcs = "0",
	}
	local insets = { 2, 2, 4, 4 }
	local inCombat = false
	local secretVal

	GetCVar = function(name) return cvars[name] end
	SetCVar = function(name, value) cvars[name] = tostring(value) end
	InCombatLockdown = function() return inCombat end
	issecretvalue = function(v) return secretVal ~= nil and v == secretVal end

	Enum.NamePlateType = Enum.NamePlateType or { Friendly = 0, Enemy = 1 }
	_G.C_NamePlateManager = {
		GetNamePlateHitTestInsets = function(plateType)
			assert(plateType == Enum.NamePlateType.Enemy, "reads enemy hit test insets")
			return insets[1], insets[2], insets[3], insets[4]
		end,
		SetNamePlateHitTestInsets = function(plateType, l, r, t, b)
			assert(plateType == Enum.NamePlateType.Enemy, "updates enemy hit test insets")
			insets = { l, r, t, b }
		end,
	}

	local function MakePlate(unit)
		local plate = CreateFrame("Frame")
		plate.unitToken = unit
		plate.IsForbidden = function() return false end
		local uf = CreateFrame("Frame", nil, plate)
		uf.unit = unit
		uf.IsForbidden = function() return false end
		uf:SetAlpha(1)
		uf.HealthBarsContainer = CreateFrame("Frame", nil, uf)
		plate.UnitFrame = uf
		return plate, uf
	end

	local questPlate, questUF = MakePlate("nameplate1")
	local normalPlate, normalUF = MakePlate("nameplate2")
	local friendlyPlate, friendlyUF = MakePlate("nameplate3")

	local units = {
		nameplate1 = { plate = questPlate, enemy = true, quest = true, progress = "2/6" },
		nameplate2 = { plate = normalPlate, enemy = true, quest = false },
		nameplate3 = { plate = friendlyPlate, enemy = false, friend = true, quest = true },
	}

	C_NamePlate = {
		GetNamePlates = function()
			return { questPlate, normalPlate, friendlyPlate }
		end,
		GetNamePlateForUnit = function(unit)
			return units[unit] and units[unit].plate or nil
		end,
	}
	UnitExists = function(u) return units[u] ~= nil end
	UnitIsFriend = function(_, u) return units[u] and units[u].friend or false end
	UnitIsPlayer = function() return false end
	UnitCanAttack = function(_, u) return units[u] and units[u].enemy or false end
	UnitGUID = function(u) return "Creature-0-0-0-0-100-" .. tostring(u) end
	C_QuestLog.UnitIsRelatedToActiveQuest = function(u) return units[u] and units[u].quest or false end
	C_TooltipInfo.GetUnit = function(u)
		local info = units[u]
		if info and info.progress then
			return { lines = { { type = Enum.TooltipDataLineType.QuestObjective, leftText = "Wolves: " .. info.progress } } }
		end
		return { lines = {} }
	end

	local listeners = uv(ns.RegisterEvent, "listeners")
	local onCVar = listeners.CVAR_UPDATE["Managed hidden nameplates"]
	local markers = ns.QuestsPrivate.markers

	-- 1. Turning questMobArrow on while enemy nameplates are off enables hidden click-through enemy plates.
	quests.db.nameplateIcons = true
	quests.db.questMobArrow = true
	quests:OnOptionChanged("questMobArrow", true)

	assert(cvars.nameplateShowEnemies == "1" and cvars.nameplateShowAll == "1",
		"enemy and showAll CVars are enabled in the background")
	assert(insets[1] == 10000 and insets[4] == 10000, "enemy hit test insets become click-through")
	assert(questUF:GetAlpha() == 0 and normalUF:GetAlpha() == 0, "enemy UnitFrames are hidden")
	assert(friendlyUF:GetAlpha() == 0 and ns.IsPlateHidden(friendlyPlate),
		"untargeted friendly NPC plate enabled by temporary nameplateShowAll=1 stays hidden")
	assert(not markers[friendlyPlate] or not markers[friendlyPlate]:IsShown(),
		"hidden friendly NPC plate does not receive a quest enemy arrow")

	local qMarker = markers[questPlate]
	assert(qMarker and qMarker:IsShown() and qMarker.style == "arrow", "quest enemy shows arrow marker")
	assert(not markers[normalPlate] or not markers[normalPlate]:IsShown(), "non-quest enemy has no marker")

	-- 1b. Marker styles: pin by default, every style from the sheet or the old atlas, motion only where wanted.
	assert(quests.defaults.questMobArrowStyle == "PIN", "quest pin is the default marker style")
	assert(qMarker.arrowStyle == "PIN", "arrow mode starts with the default style")
	local styleOpt
	for _, opt in ipairs(quests.options) do
		if opt.key == "questMobArrowStyle" then
			styleOpt = opt
			break
		end
	end
	assert(styleOpt and styleOpt.type == "dropdown" and styleOpt.parent == "questMobArrow", "style dropdown sits under the arrow option")
	local styleValues = styleOpt.values()
	assert(#styleValues == 7 and styleValues[1][1] == "PIN", "seven styles, quest pin first")
	assert(styleValues[7][1] == "SWORD_DIAMOND" and styleValues[7][2]:find(":257:383:129:255|t ", 1, true),
		"sword diamond is selectable with a preview of its own tile")
	for _, entry in ipairs(styleValues) do
		assert(type(entry[2]) == "string" and entry[2] ~= "", "every style has a label: " .. entry[1])
	end

	local tex, size = {}, {}
	qMarker.Icon.SetTexture = function(_, file) tex.file, tex.atlas = file, nil end
	qMarker.Icon.SetTexCoord = function(_, l, r, t, b) tex.coords = { l, r, t, b } end
	qMarker.Icon.SetAtlas = function(_, atlas) tex.atlas, tex.file = atlas, nil end
	qMarker.SetSize = function(_, w, h) size.w, size.h = w, h end
	local function SetStyle(key)
		quests.db.questMobArrowStyle = key
		quests:OnOptionChanged("questMobArrowStyle", key)
	end
	local function Near(a, b) return math.abs(a - b) < 1e-9 end

	SetStyle("CHEVRON")
	assert(qMarker.style == "arrow" and qMarker.arrowStyle == "CHEVRON", "switching the option restyles shown markers")
	assert(tex.file and tex.file:find("QuestMobMarkers", 1, true), "chevron comes from the marker sheet")
	assert(Near(tex.coords[1], 0.5 + 1 / 512) and Near(tex.coords[2], 0.75 - 1 / 512)
		and Near(tex.coords[3], 1 / 256) and Near(tex.coords[4], 0.5 - 1 / 256), "chevron uses tile (2, 0) with inset")
	assert(size.w == 28 and qMarker.Bob, "chevron is 28 px and bobs")

	local bob = { playing = true }
	qMarker.Bob.IsPlaying = function() return bob.playing end
	qMarker.Bob.Play = function() bob.playing = true end
	qMarker.Bob.Stop = function() bob.playing = false end
	SetStyle("EXCLAMATION")
	assert(not bob.playing, "leaving the chevron stops the bob")
	assert(Near(tex.coords[1], 1 / 512) and Near(tex.coords[3], 0.5 + 1 / 256), "exclamation uses tile (0, 1)")
	assert(qMarker.Halo and qMarker.Halo:IsShown(), "exclamation shows its halo")

	SetStyle("SWORD_DIAMOND")
	assert(qMarker.arrowStyle == "SWORD_DIAMOND" and size.w == 26 and size.h == 26, "sword diamond updates the visible marker")
	assert(tex.file and tex.file:find("QuestMobMarkers", 1, true) and Near(tex.coords[1], 0.5 + 1 / 512)
		and Near(tex.coords[2], 0.75 - 1 / 512) and Near(tex.coords[3], 0.5 + 1 / 256)
		and Near(tex.coords[4], 1 - 1 / 256), "sword diamond uses tile (2, 1) with inset")
	assert(not bob.playing and not qMarker.Halo:IsShown(), "sword diamond clears the previous effects")

	SetStyle("CLASSIC")
	assert(tex.atlas == "NPE_ArrowDown" and size.w == 22, "classic keeps the previous small atlas arrow")
	assert(not qMarker.Halo:IsShown(), "classic hides the halo")

	SetStyle("BOGUS")
	assert(qMarker.arrowStyle == "PIN" and Near(tex.coords[1], 0.25 + 1 / 512), "unknown saved style falls back to the pin")

	SetStyle("EXCLAMATION")
	qMarker.Icon.SetTexture, qMarker.Icon.SetTexCoord, qMarker.Icon.SetAtlas, qMarker.SetSize = nil, nil, nil, nil

	-- Newly added enemy nameplate where Quests runs NAME_PLATE_UNIT_ADDED before WidgetsBubble hides it:
	-- must still immediately use arrow mode instead of the offset nameplate icon.
	local latePlate = MakePlate("nameplate4")
	units.nameplate4 = { plate = latePlate, enemy = true, quest = true, progress = "10/12" }
	ns.QuestsPrivate.UpdateNameplate("nameplate4")
	local lateMarker = markers[latePlate]
	assert(lateMarker and lateMarker:IsShown() and lateMarker.style == "arrow",
		"newly spawned quest enemy uses arrow mode even before WidgetsBubble hides its plate")
	units.nameplate4 = nil

	local lastMarkerText
	local savedSetText = qMarker.Text.SetText
	qMarker.Text.SetText = function(self, value)
		lastMarkerText = value
		return savedSetText(self, value)
	end
	quests:RefreshNameplates()
	assert(lastMarkerText == "", "arrow mode hides progress text")

	-- 2. Pressing V (CVAR_UPDATE nameplateShowEnemies -> "0") switches to normal visible enemy nameplates.
	cvars.nameplateShowEnemies = "0"
	onCVar(nil, "CVAR_UPDATE", "nameplateShowEnemies", "0")
	quests:RefreshNameplates()
	assert(cvars.nameplateShowEnemies == "1" and cvars.nameplateShowAll == "0",
		"V toggle leaves hidden mode and keeps normal enemy nameplates visible")
	assert(insets[1] == 2 and insets[4] == 4, "enemy hit test insets restored in normal mode")
	assert(questUF:GetAlpha() == 1 and not ns.IsPlateHidden(questPlate), "enemy UnitFrame is visible again")
	assert(qMarker:IsShown() and qMarker.style == "icon" and lastMarkerText == "2/6",
		"visible nameplate uses the standard quest icon and progress text")
	-- rawget: the frame mock answers unknown keys with a placeholder
	assert(not qMarker.Halo:IsShown() and rawget(qMarker, "arrowStyle") == nil, "nameplate icon mode drops the halo")
	SetStyle("SWORD_DIAMOND")
	assert(qMarker.style == "icon", "selecting the sword diamond keeps the visible nameplate icon")

	-- 3. Pressing V again re-enters hidden quest-arrow mode.
	cvars.nameplateShowEnemies = "0"
	onCVar(nil, "CVAR_UPDATE", "nameplateShowEnemies", "0")
	quests:RefreshNameplates()
	assert(cvars.nameplateShowEnemies == "1" and cvars.nameplateShowAll == "1", "second V re-enters hidden mode")
	assert(insets[1] == 10000 and questUF:GetAlpha() == 0, "hidden mode hides UnitFrame and restores click-through")
	assert(qMarker:IsShown() and qMarker.style == "arrow" and qMarker.arrowStyle == "SWORD_DIAMOND" and lastMarkerText == "",
		"quest enemy switches back to the selected sword diamond")
	qMarker.Text.SetText = savedSetText

	-- 4. Secret values from UnitCanAttack do not error.
	secretVal = "SECRET_ATTACK"
	units.nameplate2.enemy = secretVal
	quests:RefreshNameplates()
	units.nameplate2.enemy = true
	secretVal = nil

	-- 4b. QoL combat-only nameplates + plain-text nameplates must not toggle hidden arrow mode off after combat.
	do
		local qol = ns:GetModule("QoL")
		local rp = ns:GetModule("Roleplay")
		local qolSaved = {
			qol.db.nameplatesCombat, qol.db.nameplatesOriginal, qol.db.nameplatesTargetText,
			qol.db.nameplatesTargetTextScope, qol.db.nameplatesFade,
			rp.db.enabled, rp.db.unknownNames, rp.db.hideQuestPlateIcons,
			UnitName, GameTooltip_UnitColor, UnitIsUnit,
		}
		UnitName = function(u) return u == "nameplate1" and "Lepragnom" or "Mob" end
		GameTooltip_UnitColor = function() return 1, 0.2, 0.2 end
		UnitIsUnit = function() return false end
		local onCombatStart = uv(qol.UpdateNameplates, "OnCombatStart")
		local onCombatEnd = uv(qol.UpdateNameplates, "OnCombatEnd")
		local prevSetCVar = SetCVar
		-- Fire CVAR_UPDATE just like the game client does when SetCVar changes nameplateShowEnemies.
		SetCVar = function(name, value)
			local str = tostring(value)
			local changed = cvars[name] ~= str
			cvars[name] = str
			if changed then
				onCVar(nil, "CVAR_UPDATE", name, str)
			end
		end

		qol.db.nameplatesCombat = true
		qol.db.nameplatesOriginal = nil
		qol.db.nameplatesTargetText = true
		qol.db.nameplatesTargetTextScope = "all"
		qol.db.nameplatesFade = false
		rp.db.enabled = true
		rp.db.unknownNames = true
		rp.db.hideQuestPlateIcons = true
		qol:UpdateNameplates()
		quests:RefreshNameplates()
		assert(qol.db.nameplatesOriginal == "0", "nameplatesCombat captures underlying disabled CVar")
		assert(ns.AreEnemyPlatesHidden() and cvars.nameplateShowAll == "1",
			"UpdateNameplates keeps hidden enemy-plate mode active")
		assert(qMarker:IsShown() and qMarker.style == "arrow", "arrow stays shown after UpdateNameplates")

		-- Two consecutive combat cycles (first with lockdown true on combat start, second without).
		for cycle = 1, 2 do
			inCombat = (cycle == 1)
			onCombatStart()
			quests:RefreshNameplates()
			assert(not ns.AreEnemyPlatesHidden(), "combat reveals enemy plates for QoL (cycle " .. cycle .. ")")
			assert(ns.IsTextNameplateUnitFrame(questUF), "plain-text nameplate takes over enemy plate in combat")
			assert(qMarker:IsShown() and qMarker.style == "arrow",
				"quest arrow stays shown over plain-text enemy plate in combat even with RP icon hiding")
			inCombat = false
			local q = ns.CorePrivate.regenQueue
			while #q > 0 do
				table.remove(q, 1)()
			end
			onCombatEnd()
			quests:RefreshNameplates()
			assert(ns.AreEnemyPlatesHidden() and cvars.nameplateShowEnemies == "1" and cvars.nameplateShowAll == "1",
				"combat end re-enters hidden enemy-plate mode instead of toggling it off (cycle " .. cycle .. ")")
			assert(insets[1] == 10000 and questUF:GetAlpha() == 0,
				"enemy plates are hidden and click-through again after combat (cycle " .. cycle .. ")")
			assert(qMarker:IsShown() and qMarker.style == "arrow",
				"quest arrow stays visible after combat (cycle " .. cycle .. ")")
		end

		-- Turning nameplatesCombat off while questMobArrow is on preserves hidden arrow mode when original was "0".
		qol.db.nameplatesCombat = false
		qol:UpdateNameplates()
		quests:RefreshNameplates()
		assert(qol.db.nameplatesOriginal == nil and ns.AreEnemyPlatesHidden() and cvars.nameplateShowAll == "1",
			"disabling nameplatesCombat keeps hidden enemy-plate mode active when original was 0")

		SetCVar = prevSetCVar
		qol.db.nameplatesCombat, qol.db.nameplatesOriginal, qol.db.nameplatesTargetText,
			qol.db.nameplatesTargetTextScope, qol.db.nameplatesFade,
			rp.db.enabled, rp.db.unknownNames, rp.db.hideQuestPlateIcons,
			UnitName, GameTooltip_UnitColor, UnitIsUnit = unpack(qolSaved, 1, 11)
		qol:UpdateNameplates()
	end

	-- 5. Turning questMobArrow off during combat defers CVar/inset restore until combat ends.
	inCombat = true
	quests.db.questMobArrow = false
	quests:OnOptionChanged("questMobArrow", false)
	assert(cvars.nameplateShowEnemies == "1", "CVar restore is deferred during combat")
	inCombat = false
	local queue = ns.CorePrivate.regenQueue
	while #queue > 0 do
		table.remove(queue, 1)()
	end
	assert(cvars.nameplateShowEnemies == "0" and cvars.nameplateShowAll == "0",
		"CVars restored cleanly after combat")
	assert(insets[1] == 2 and insets[2] == 2 and insets[3] == 4 and insets[4] == 4,
		"hit test insets restored cleanly after combat")
	assert(questUF:GetAlpha() == 1 and normalUF:GetAlpha() == 1, "UnitFrame alphas restored cleanly")

	GetCVar, SetCVar, C_NamePlate, _G.C_NamePlateManager, Enum.NamePlateType,
		UnitExists, UnitIsFriend, UnitIsPlayer, UnitCanAttack, UnitGUID,
		C_QuestLog.UnitIsRelatedToActiveQuest, C_TooltipInfo.GetUnit,
		InCombatLockdown, issecretvalue, quests.db.questMobArrow, quests.db.nameplateIcons,
		quests.db.questMobArrowStyle = unpack(saved, 1, 17)
end)()
