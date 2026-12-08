-- GuidingWind golden sense pulse (Library books, MapDiscoveries, Scout rares)
-- and AutoSheath (idle weapon sheathing in resting areas outside combat).
(function()
	local wind = ns:GetModule("GuidingWind")
	local library = ns:GetModule("Library")
	local worldMap = ns:GetModule("WorldMap")
	local pm = ns.PortraitModes
	assert(wind and library and worldMap, "GuidingWind, Library and WorldMap loaded")
	assert(wind.defaults.sensePulse == true and wind.db.sensePulse == true, "sensePulse enabled by default")
	assert(pm and pm.SETTINGS_OWNED["GuidingWind:sensePulse"], "sensePulse exposed in PortraitModes")

	local foundSenseOpt = false
	for _, opt in ipairs(wind.options or {}) do
		if opt.key == "sensePulse" then
			assert(opt.new == true and opt.parent == "enabled", "sensePulse option marked new under enabled")
			foundSenseOpt = true
		end
	end
	assert(foundSenseOpt, "sensePulse option present in GuidingWind.options")

	local saved = {
		enabled = wind.db.enabled,
		sensePulse = wind.db.sensePulse,
		strength = wind.db.strength,
		mapShown = WorldMapFrame:IsShown(),
		getBestMap = C_Map.GetBestMapForUnit,
		getPlayerPos = C_Map.GetPlayerMapPosition,
		getWorldSize = C_Map.GetMapWorldSize,
		getFacing = GetPlayerFacing,
		getTime = GetTime,
		inCombat = InCombatLockdown,
		deadOrGhost = UnitIsDeadOrGhost,
		onTaxi = UnitOnTaxi,
		faction = UnitFactionGroup,
		itemCount = C_Item.GetItemCount,
		questDone = C_QuestLog.IsQuestFlaggedCompleted,
		onQuest = C_QuestLog.IsOnQuest,
		unitClassif = UnitClassification,
		unitDead = UnitIsDead,
		unitGUID = UnitGUID,
		namePlate = rawget(_G, "C_NamePlate"),
		newTimer = C_Timer.NewTimer,
		worldFrame = rawget(_G, "WorldFrame"),
		bookOwned = library.cdb.owned[203755],
		bookFind = ns.db.libraryFinds[203755],
		discCollected = worldMap.cdb.collectedDiscoveries.applejackStill,
	}

	local now = 1000
	local combat, dead, taxi = false, false, false
	local playerMap, px, py, facing = 1429, 0.654, 0.720, 0
	local faction = "Alliance"
	local completedQuests = {}
	local bagItems = {}
	local unitInfo = {}
	local plates = {}

	C_Timer.NewTimer = function()
		return { Cancel = function(self) self.dead = true end }
	end
	C_Map.GetBestMapForUnit = function() return playerMap end
	C_Map.GetPlayerMapPosition = function()
		return { GetXY = function() return px, py end }
	end
	C_Map.GetMapWorldSize = function() return 2000, 1400 end
	GetPlayerFacing = function() return facing end
	GetTime = function() return now end
	InCombatLockdown = function() return combat end
	UnitIsDeadOrGhost = function() return dead end
	UnitOnTaxi = function() return taxi end
	UnitFactionGroup = function() return faction end
	C_Item.GetItemCount = function(id) return bagItems[id] or 0 end
	C_QuestLog.IsQuestFlaggedCompleted = function(id) return completedQuests[id] == true end
	C_QuestLog.IsOnQuest = function() return false end
	UnitClassification = function(u) return unitInfo[u] and unitInfo[u].cls end
	UnitIsDead = function(u) return unitInfo[u] and unitInfo[u].dead or false end
	UnitGUID = function(u) return unitInfo[u] and unitInfo[u].guid end
	C_NamePlate = { GetNamePlateForUnit = function(u) return plates[u] end }
	WorldFrame = NewFrame("Frame")
	WorldFrame.w, WorldFrame.h = 1200, 800

	WorldMapFrame:Hide()
	library.cdb.owned[203755] = nil
	ns.db.libraryFinds[203755] = nil
	worldMap.cdb.collectedDiscoveries.applejackStill = nil
	wind.ResetSenseCooldowns()
	ns.SetOption("GuidingWind", "enabled", false)
	ns.SetOption("GuidingWind", "enabled", true)
	ns.SetOption("GuidingWind", "sensePulse", true)

	-- 1. Uncollected Library book in Elwynn Forest (203755 at 65.4, 70.1; player south at 65.4, 72.0 => ~26.6 yd north, angle ~0)
	local target = wind.FindNearbySenseTarget(1429, 0.654, 0.720, 2000, 1400, 0, now)
	assert(target and target.kind == "book" and target.key == "book:203755", "detects nearby uncollected library book")
	assert(target.distance > 20 and target.distance < 35 and math.abs(target.angle) < 0.05, "bearing points north toward book")

	-- Owned or completed hand-in quest suppresses the book
	completedQuests[79092] = true
	assert(not wind.FindNearbySenseTarget(1429, 0.654, 0.720, 2000, 1400, 0, now), "completed book quest suppresses spark")
	completedQuests[79092] = nil
	library.cdb.owned[203755] = true
	assert(not wind.FindNearbySenseTarget(1429, 0.654, 0.720, 2000, 1400, 0, now), "owned book suppresses spark")
	library.cdb.owned[203755] = nil

	-- Too far away (> 75 yd) does not trigger
	assert(not wind.FindNearbySenseTarget(1429, 0.654, 0.800, 2000, 1400, 0, now), "book beyond 75 yd ignored")

	-- 2. MapDiscovery in Elwynn Forest (applejackStill, Alliance, at 24.5, 58.1)
	local disc = wind.FindNearbySenseTarget(1429, 0.265, 0.581, 2000, 1400, 0, now)
	assert(disc and disc.kind == "discovery" and disc.key == "discovery:applejackStill", "detects nearby Alliance MapDiscovery")
	assert(disc.angle > 1.3 and disc.angle < 1.8, "discovery to the west gives left bearing (+pi/2)")

	-- Opposite faction or manually marked discovery is ignored
	faction = "Horde"
	assert(not wind.FindNearbySenseTarget(1429, 0.265, 0.581, 2000, 1400, 0, now), "Alliance-only discovery ignored for Horde")
	faction = "Alliance"
	worldMap.cdb.collectedDiscoveries.applejackStill = "manual"
	assert(not wind.FindNearbySenseTarget(1429, 0.265, 0.581, 2000, 1400, 0, now), "manually marked discovery ignored")
	worldMap.cdb.collectedDiscoveries.applejackStill = nil

	-- 3. Triggering CheckNearbySense starts the golden spark overlay and enforces global + per-target cooldowns
	assert(wind.CheckNearbySense(now) == true, "CheckNearbySense triggers on nearby book")
	local st = wind.GetSenseState()
	assert(st.active and st.kind == "book" and st.rootShown and st.watcherActive, "sense overlay active and shown")
	local overlay = assert(rawget(_G, "ForeverPlusGuidingWindSense"), "sense overlay frame created")
	local step = overlay:GetScript("OnUpdate")
	-- Live facing update while playing
	facing = math.pi * 0.5
	step(overlay, 0.2)
	assert(math.abs(wind.GetSenseState().angle + math.pi * 0.5) < 0.1, "turning left shifts north bearing to right")
	facing = 0

	-- Finish animation cleanly
	for _ = 1, 20 do
		step(overlay, 0.1)
	end
	assert(not wind.GetSenseState().active and not wind.GetSenseState().rootShown, "sense overlay hides after completion")

	-- Global cooldown (25 s) blocks another target at +10 s
	px, py = 0.265, 0.581
	assert(wind.CheckNearbySense(now + 10) == false, "global cooldown blocks rapid back-to-back pulse")
	-- After 26 s, the discovery triggers
	assert(wind.CheckNearbySense(now + 26) == true, "different target triggers after global cooldown")
	assert(wind.GetSenseState().kind == "discovery", "discovery pulse started")
	for _ = 1, 20 do step(overlay, 0.1) end

	-- Same discovery is still on 180 s per-target cooldown at +60 s, allowed at +220 s
	assert(wind.CheckNearbySense(now + 60) == false, "per-target cooldown suppresses repeat spark")
	assert(wind.CheckNearbySense(now + 220) == true, "per-target cooldown expires after 180 s")
	for _ = 1, 20 do step(overlay, 0.1) end

	-- 4. Rare creature nameplate (Scout) with screen-space bearing and fallback
	wind.ResetSenseCooldowns()
	unitInfo.nameplate1 = { cls = "rare", dead = false, guid = "Creature-0-1-1-1-9999-0001" }
	plates.nameplate1 = {
		IsForbidden = function() return false end,
		GetCenter = function() return 900, 352 end, -- to the right of screen center (600, 352)
		GetEffectiveScale = function() return 1 end,
	}
	assert(wind.SenseRareUnit("nameplate1", now + 300) == true, "living rare triggers sense pulse")
	local rareState = wind.GetSenseState()
	assert(rareState.active and rareState.kind == "rare" and rareState.angle < -1.2, "rare to the right gives negative bearing")
	for _ = 1, 20 do step(overlay, 0.1) end

	-- Dead rare and normal mob are ignored
	unitInfo.nameplate2 = { cls = "rareelite", dead = true, guid = "Creature-0-1-1-1-9998-0002" }
	assert(wind.SenseRareUnit("nameplate2", now + 400) == false, "dead rare ignored")
	unitInfo.nameplate3 = { cls = "normal", dead = false, guid = "Creature-0-1-1-1-9997-0003" }
	assert(wind.SenseRareUnit("nameplate3", now + 400) == false, "normal creature ignored")

	-- Forbidden plate falls back cleanly to straight ahead (0)
	unitInfo.nameplate4 = { cls = "rareelite", dead = false, guid = "Creature-0-1-1-1-9996-0004" }
	plates.nameplate4 = { IsForbidden = function() return true end }
	assert(wind.SenseRareUnit("nameplate4", now + 400) == true, "forbidden plate still triggers fallback pulse")
	assert(wind.GetSenseState().angle == 0, "forbidden plate falls back to ahead (0)")
	for _ = 1, 20 do step(overlay, 0.1) end

	-- 5. Blocked states (combat, open WorldMap, disabled sensePulse) suppress triggers
	wind.ResetSenseCooldowns()
	combat = true
	assert(wind.CheckNearbySense(now + 500) == false, "combat blocks sense pulse")
	combat = false
	WorldMapFrame:Show()
	assert(wind.CheckNearbySense(now + 500) == false, "open WorldMap blocks sense pulse")
	WorldMapFrame:Hide()

	-- Disabling sensePulse stops watcher and hides active non-preview pulse
	assert(wind.CheckNearbySense(now + 500) == true)
	ns.SetOption("GuidingWind", "sensePulse", false)
	local offState = wind.GetSenseState()
	assert(not offState.active and not offState.watcherActive and not offState.rootShown, "disabling sensePulse cleans up")

	-- Preview works even while GuidingWind is disabled
	ns.SetOption("GuidingWind", "enabled", false)
	assert(wind.PreviewSense(math.pi * 0.5) == true and wind.GetSenseState().active and wind.GetSenseState().kind == "preview",
		"PreviewSense works while disabled")
	for _ = 1, 20 do step(overlay, 0.1) end

	-- Restore GuidingWind test state
	C_Map.GetBestMapForUnit = saved.getBestMap
	C_Map.GetPlayerMapPosition = saved.getPlayerPos
	C_Map.GetMapWorldSize = saved.getWorldSize
	GetPlayerFacing = saved.getFacing
	GetTime = saved.getTime
	InCombatLockdown = saved.inCombat
	UnitIsDeadOrGhost = saved.deadOrGhost
	UnitOnTaxi = saved.onTaxi
	UnitFactionGroup = saved.faction
	C_Item.GetItemCount = saved.itemCount
	C_QuestLog.IsQuestFlaggedCompleted = saved.questDone
	C_QuestLog.IsOnQuest = saved.onQuest
	UnitClassification = saved.unitClassif
	UnitIsDead = saved.unitDead
	UnitGUID = saved.unitGUID
	C_NamePlate = saved.namePlate
	C_Timer.NewTimer = saved.newTimer
	WorldFrame = saved.worldFrame
	WorldMapFrame:SetShown(saved.mapShown)
	library.cdb.owned[203755] = saved.bookOwned
	ns.db.libraryFinds[203755] = saved.bookFind
	worldMap.cdb.collectedDiscoveries.applejackStill = saved.discCollected
	wind.ResetSenseCooldowns()
	ns.SetOption("GuidingWind", "strength", saved.strength)
	ns.SetOption("GuidingWind", "sensePulse", saved.sensePulse)
	ns.SetOption("GuidingWind", "enabled", saved.enabled)
	print("GuidingWind sense OK")
end)()

;(function()
	local sheath = ns:GetModule("AutoSheath")
	assert(sheath, "AutoSheath module loaded")
	assert(sheath.defaults.enabled == false and sheath.defaults.delay == 5, "AutoSheath defaults: off, 5s delay")

	-- Verify options marked new = true and registered on Rollenspiel page
	local newCount = 0
	for _, opt in ipairs(sheath.options or {}) do
		if opt.key and opt.new == true then
			newCount = newCount + 1
		end
	end
	assert(newCount == 2, "AutoSheath options marked new = true")

	local onRPPage = false
	for _, page in ipairs(ns.SettingsPages or {}) do
		if page.title == ns.L.RP_TITLE then
			for _, entry in ipairs(page) do
				if entry[1] == "AutoSheath" then
					onRPPage = true
				end
			end
		end
	end
	assert(onRPPage, "AutoSheath placed on Roleplay settings page")

	local saved = {
		enabled = sheath.db.enabled,
		delay = sheath.db.delay,
		isResting = rawget(_G, "IsResting"),
		inCombat = InCombatLockdown,
		affectingCombat = rawget(_G, "UnitAffectingCombat"),
		getSpeed = rawget(_G, "GetUnitSpeed"),
		getSheath = rawget(_G, "GetSheathState"),
		toggleSheath = rawget(_G, "ToggleSheath"),
		casting = rawget(_G, "UnitCastingInfo"),
		channeling = rawget(_G, "UnitChannelInfo"),
		dead = UnitIsDeadOrGhost,
		taxi = UnitOnTaxi,
		mounted = rawget(_G, "IsMounted"),
		flying = IsFlying,
		swimming = rawget(_G, "IsSwimming"),
		falling = rawget(_G, "IsFalling"),
		stealthed = rawget(_G, "IsStealthed"),
		getTime = GetTime,
		newTimer = C_Timer.NewTimer,
	}

	local resting, combat, speed, sheathState = false, false, 0, 2
	local casting, channeling, dead, taxi, mounted, flying, swimming, falling, stealthed =
		nil, nil, false, false, false, false, false, false, false
	local now, toggleCount = 2000, 0
	local flipOnToggle = true

	C_Timer.NewTimer = function()
		return { Cancel = function(self) self.dead = true end }
	end
	IsResting = function() return resting end
	InCombatLockdown = function() return combat end
	UnitAffectingCombat = function() return combat end
	GetUnitSpeed = function() return speed end
	GetSheathState = function() return sheathState end
	ToggleSheath = function()
		toggleCount = toggleCount + 1
		if flipOnToggle then
			sheathState = sheathState == 1 and 2 or 1
		end
	end
	UnitCastingInfo = function() return casting end
	UnitChannelInfo = function() return channeling end
	UnitIsDeadOrGhost = function() return dead end
	UnitOnTaxi = function() return taxi end
	IsMounted = function() return mounted end
	IsFlying = function() return flying end
	IsSwimming = function() return swimming end
	IsFalling = function() return falling end
	IsStealthed = function() return stealthed end
	GetTime = function() return now end

	-- 1. Disabled -> no watcher, CheckNow does nothing
	ns.SetOption("AutoSheath", "enabled", false)
	assert(not sheath.GetState().watcherActive, "disabled has no watcher")
	resting = true
	assert(sheath.CheckNow(now) == false and toggleCount == 0, "disabled does not sheathe")

	-- 2. Enabled outside resting zone -> no watcher
	resting = false
	ns.SetOption("AutoSheath", "enabled", true)
	ns.SetOption("AutoSheath", "delay", 4)
	assert(not sheath.GetState().watcherActive, "outside rest zone has no watcher")
	assert(sheath.CheckNow(now) == false and sheath.CheckNow(now + 10) == false and toggleCount == 0,
		"outside rest zone never sheathes")

	-- 3. Enter resting zone -> watcher starts; standing still with melee weapon drawn (2) sheaths after delay
	local onEvent = uv(ns.RegisterEvent, "eventFrame"):GetScript("OnEvent")
	resting = true
	onEvent(nil, "PLAYER_UPDATE_RESTING")
	assert(sheath.GetState().watcherActive, "resting starts watcher")
	assert(sheath.CheckNow(now) == false, "first tick starts idle timer")
	assert(sheath.CheckNow(now + 3.5) == false and toggleCount == 0, "does not sheathe before delay")
	assert(sheath.CheckNow(now + 4.0) == true and toggleCount == 1 and sheathState == 1, "sheathes after idle delay")
	assert(sheath.CheckNow(now + 10.0) == false and toggleCount == 1, "already sheathed does not toggle again")

	-- 4. Ranged weapon drawn (3) also sheaths; moving resets idle timer
	sheathState = 3
	assert(sheath.CheckNow(now + 20) == false)
	speed = 7
	assert(sheath.CheckNow(now + 22) == false and sheath.GetState().idleSince == nil, "moving resets idle timer")
	speed = 0
	assert(sheath.CheckNow(now + 23) == false)
	assert(sheath.CheckNow(now + 26) == false and toggleCount == 1, "idle timer counts from after stopping")
	assert(sheath.CheckNow(now + 27) == true and toggleCount == 2 and sheathState == 1, "ranged weapon sheathed")

	-- 5. Busy / combat / stealth / mounted states prevent sheathing
	sheathState = 2
	combat = true
	assert(sheath.CheckNow(now + 40) == false and sheath.CheckNow(now + 50) == false and toggleCount == 2, "combat blocks")
	combat = false
	casting = "Hearthstone"
	assert(sheath.CheckNow(now + 60) == false and sheath.CheckNow(now + 70) == false and toggleCount == 2, "casting blocks")
	casting = nil
	mounted = true
	assert(sheath.CheckNow(now + 80) == false and sheath.CheckNow(now + 90) == false and toggleCount == 2, "mounted blocks")
	mounted = false
	stealthed = true
	assert(sheath.CheckNow(now + 100) == false and sheath.CheckNow(now + 110) == false and toggleCount == 2, "stealth blocks")
	stealthed = false

	-- 6. Manual draw while standing still is respected until movement
	sheathState = 2
	sheath.OnManualToggle(true)
	assert(sheath.CheckNow(now + 120) == false and sheath.CheckNow(now + 130) == false and toggleCount == 2,
		"manual draw pauses auto-sheath while standing still")
	speed = 7
	sheath.CheckNow(now + 131)
	speed = 0
	assert(sheath.CheckNow(now + 132) == false)
	assert(sheath.CheckNow(now + 136) == true and toggleCount == 3 and sheathState == 1,
		"movement clears manual hold and resumes auto-sheath")

	-- 7. Backoff if ToggleSheath fails to flip state (never spams)
	flipOnToggle = false
	sheathState = 2
	assert(sheath.CheckNow(now + 200) == false)
	assert(sheath.CheckNow(now + 204) == true and toggleCount == 4, "first attempt fires")
	assert(sheath.CheckNow(now + 210) == false and sheath.CheckNow(now + 220) == false and toggleCount == 4,
		"retry cooldown prevents spam when state does not change")

	-- 8. Leaving resting zone or entering combat stops watcher
	onEvent(nil, "PLAYER_REGEN_DISABLED")
	assert(not sheath.GetState().watcherActive, "combat stops watcher")
	onEvent(nil, "PLAYER_REGEN_ENABLED")
	assert(sheath.GetState().watcherActive, "leaving combat while resting restarts watcher")
	resting = false
	onEvent(nil, "PLAYER_UPDATE_RESTING")
	assert(not sheath.GetState().watcherActive, "leaving rest zone stops watcher")

	-- Restore AutoSheath test state
	IsResting = saved.isResting
	InCombatLockdown = saved.inCombat
	UnitAffectingCombat = saved.affectingCombat
	GetUnitSpeed = saved.getSpeed
	GetSheathState = saved.getSheath
	ToggleSheath = saved.toggleSheath
	UnitCastingInfo = saved.casting
	UnitChannelInfo = saved.channeling
	UnitIsDeadOrGhost = saved.dead
	UnitOnTaxi = saved.taxi
	IsMounted = saved.mounted
	IsFlying = saved.flying
	IsSwimming = saved.swimming
	IsFalling = saved.falling
	IsStealthed = saved.stealthed
	GetTime = saved.getTime
	C_Timer.NewTimer = saved.newTimer
	ns.SetOption("AutoSheath", "delay", saved.delay)
	ns.SetOption("AutoSheath", "enabled", saved.enabled)
	print("AutoSheath OK")
end)()
