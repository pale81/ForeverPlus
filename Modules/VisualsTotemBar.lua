-- Visuals: Shaman totem bar state colouring (OOM, unusable, target range for offensive totems,
-- and distance/buff range to placed active totems).
local _, ns = ...
local Visuals = ns:GetModule("Visuals")
local P = ns.VisualsPrivate
local ActionSpell, AurasAreSecret, ColorButton, ColorUsableIcon =
	P.ActionSpell, P.AurasAreSecret, P.ColorButton, P.ColorUsableIcon
local HookActionButton, ManaCost, SetGreyed = P.HookActionButton, P.ManaCost, P.SetGreyed
local outOfRange, totemActionButtons = P.outOfRange, P.totemActionButtons

---------------------------------------------------------------------------
-- Totem bar state colouring (MultiCastActionButton1..12 + Call of the Elements)
---------------------------------------------------------------------------
-- MultiCastActionButtonTemplate overrides OnShow without calling ActionBarActionButtonMixin:OnShow,
-- so visible totem buttons are never registered with Blizzard's usability/range watcher frames.
-- Additionally, totem spells are self-cast (IsActionInRange/IsSpellInRange return nil), so range is
-- determined from:
--   1. Distance to each placed totem's cast coordinates (open world, in and out of combat) plus a
--      helpful-aura icon fallback for buff totems inside instances (out of combat).
--   2. Distance to the current hostile target for offensive totems (20 yd via known Shaman shocks;
--      8-10 yd via shocks plus CheckInteractDistance("target", 3) outside combat).
do
	local TOTEM_BAR_EVENTS = {
		"ACTION_USABLE_CHANGED", "ACTION_RANGE_CHECK_UPDATE", "ACTIONBAR_UPDATE_USABLE",
		"SPELL_UPDATE_USABLE", "PLAYER_TARGET_CHANGED", "ACTIONBAR_SLOT_CHANGED",
		"UPDATE_MULTI_CAST_ACTIONBAR", "PLAYER_TOTEM_UPDATE", "PLAYER_ENTERING_WORLD",
		"UPDATE_SHAPESHIFT_FORM", "PLAYER_MOUNT_DISPLAY_CHANGED", "PLAYER_REGEN_ENABLED",
		"SPELLS_CHANGED", "PLAYER_LEVEL_UP", "TRAIT_CONFIG_UPDATED",
	}
	local RECALL_SPELL_ID = 36936
	local DEFAULT_TOTEM_RADIUS = 20
	local AURA_GRACE_SECONDS = 1.5
	local RANGE_POLL_INTERVAL = 0.2

	-- Offensive totems whose usefulness depends on hostile target distance (yards).
	local OFFENSIVE_TOTEM_RANGE = {
		-- Searing Totem (20 yd)
		[3599] = 20, [6363] = 20, [6364] = 20, [6365] = 20, [10437] = 20, [10438] = 20,
		-- Earthbind Totem (10 yd)
		[2484] = 10,
		-- Fire Nova Totem (10 yd)
		[1535] = 10, [8498] = 10, [8499] = 10, [11314] = 10, [11315] = 10,
		-- Stoneclaw Totem (8 yd)
		[5730] = 8, [6390] = 8, [6391] = 8, [6392] = 8, [10427] = 8, [10428] = 8,
		-- Magma Totem (8 yd)
		[8190] = 8, [10585] = 8, [10586] = 8, [10587] = 8,
	}

	-- Shaman 20 yd shock spells used to probe hostile target distance in open world, dungeons and combat.
	local SHOCK_PROBE_SPELLS = {
		8042, 8044, 8045, 8046, 10412, 10413, 10414, -- Earth Shock
		8050, 8052, 8053, 10447, 10448,              -- Flame Shock
		8056, 8058, 10472, 10473,                    -- Frost Shock
	}

	local watch, rangeTicker
	local barUpdateHooked, pageChangeHooked, summonUpdateHooked, hookedBarFrame
	local totemButtonsByAction = {}
	local totemButtonsBySlot = {}
	local totemRangeEnabled = {}
	local nativeOutOfRange = setmetatable({}, { __mode = "k" })
	local placedTotems = {}      -- totemSlot (1..4) -> { x, y, mapID, radius, start, expires, icon, placedAt, hasPlayerAura }
	local lastCastTotemSpell = {} -- totemSlot (1..4) -> spellID
	local totemRadiusCache = {}   -- spellID -> yards
	local cachedProbeSpell
	local probeChecked = false
	local lastRecallTime = 0

	local function IsShaman()
		return select(2, UnitClass("player")) == "SHAMAN"
	end

	local function TotemButtonCount()
		return ns.Number(NUM_MULTI_CAST_PAGES, 3) * ns.Number(NUM_MULTI_CAST_BUTTONS_PER_PAGE, 4)
	end

	local function IsButtonVisible(button)
		return button and (not button.IsVisible or button:IsVisible()) and true or false
	end

	local function TotemSlotForButton(button)
		local slotButton = button and button.slotButton
		local slot = slotButton and slotButton.GetID and ns.Number(slotButton:GetID(), 0) or 0
		if slot > 0 then
			return slot
		end
		local id = button and button.GetID and ns.Number(button:GetID(), 0) or 0
		if id > 0 then
			return ((id - 1) % ns.Number(NUM_MULTI_CAST_BUTTONS_PER_PAGE, 4)) + 1
		end
	end

	local function BlizzardOwnsRangeCheck(slot)
		local frame = rawget(_G, "ActionBarButtonRangeCheckFrame")
		local entries = frame and frame.actions and frame.actions[slot]
		return type(entries) == "table" and next(entries) ~= nil
	end

	local function DisableTotemRangeCheck(slot)
		if not totemRangeEnabled[slot] then
			return
		end
		totemRangeEnabled[slot] = nil
		if C_ActionBar and C_ActionBar.EnableActionRangeCheck and not BlizzardOwnsRangeCheck(slot) then
			C_ActionBar.EnableActionRangeCheck(slot, false)
		end
	end

	local function PlayerWorldPosition()
		if type(UnitPosition) == "function" then
			local y, x, _, instanceID = UnitPosition("player")
			if type(x) == "number" and type(y) == "number" and type(instanceID) == "number"
				and not ns.Secret(x) and not ns.Secret(y) and not ns.Secret(instanceID) then
				return x, y, instanceID
			end
		end
		if C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition and C_Map.GetWorldPosFromMapPos then
			local mapID = C_Map.GetBestMapForUnit("player")
			local pos = mapID and not ns.Secret(mapID) and C_Map.GetPlayerMapPosition(mapID, "player")
			if pos and not ns.Secret(pos) then
				local continent, world = C_Map.GetWorldPosFromMapPos(mapID, pos)
				if continent and world and not ns.Secret(continent) and not ns.Secret(world)
					and type(world.x) == "number" and type(world.y) == "number"
					and not ns.Secret(world.x) and not ns.Secret(world.y) then
					return world.x, world.y, continent
				end
			end
		end
	end

	local function TotemRadius(spellID)
		if not spellID then
			return DEFAULT_TOTEM_RADIUS
		end
		local cached = totemRadiusCache[spellID]
		if cached then
			return cached
		end
		local radius
		if C_Spell and C_Spell.GetSpellDescription then
			local desc = C_Spell.GetSpellDescription(spellID)
			if type(desc) == "string" and not ns.Secret(desc) then
				local num = tonumber(desc:match("(%d+)%s*[Yy]ards?") or desc:match("(%d+)%s*[Mm]eter"))
				if num and num >= 5 and num <= 45 then
					radius = num
				end
			end
		end
		radius = radius or OFFENSIVE_TOTEM_RANGE[spellID] or DEFAULT_TOTEM_RADIUS
		totemRadiusCache[spellID] = radius
		return radius
	end

	local function FindRangeProbeSpell()
		if probeChecked then
			return cachedProbeSpell
		end
		probeChecked = true
		cachedProbeSpell = nil
		if C_SpellBook and C_SpellBook.IsSpellKnown then
			for _, id in ipairs(SHOCK_PROBE_SPELLS) do
				local known = C_SpellBook.IsSpellKnown(id)
				if not ns.Secret(known) and known then
					cachedProbeSpell = id
					return id
				end
			end
		end
		return nil
	end

	local function HasAttackableTarget()
		if type(UnitExists) ~= "function" or not UnitExists("target") then
			return false
		end
		local canAttack = type(UnitCanAttack) == "function" and UnitCanAttack("player", "target")
		if ns.Secret(canAttack) or not canAttack then
			return false
		end
		local dead = type(UnitIsDead) == "function" and UnitIsDead("target")
		if ns.Secret(dead) or dead then
			return false
		end
		return true
	end

	local function ProbeTargetRanges()
		if not HasAttackableTarget() then
			return false, nil, nil
		end
		local in20, in10
		local probe = FindRangeProbeSpell()
		if probe and C_Spell and C_Spell.IsSpellInRange then
			local res = C_Spell.IsSpellInRange(probe, "target")
			if not ns.Secret(res) then
				in20 = res
			end
		end
		if in20 == false then
			in10 = false
		elseif not InCombatLockdown() and type(CheckInteractDistance) == "function" then
			local close = CheckInteractDistance("target", 3)
			if not ns.Secret(close) then
				in10 = close and true or false
			end
		end
		return true, in20, in10
	end

	local function IsTargetOutOfRangeForTotem(spellID, hasHostile, in20, in10)
		if not hasHostile or not spellID then
			return false
		end
		local targetRange = OFFENSIVE_TOTEM_RANGE[spellID]
		if not targetRange then
			return false
		end
		if targetRange <= 12 then
			return in10 == false or in20 == false
		end
		return in20 == false
	end

	local function ScanPlayerAuraIcons()
		if AurasAreSecret() or not C_UnitAuras then
			return nil
		end
		local icons = {}
		if C_UnitAuras.GetUnitAuras then
			local ok, auras = pcall(C_UnitAuras.GetUnitAuras, "player", "HELPFUL")
			if not ok or type(auras) ~= "table" or ns.Secret(auras) then
				return nil
			end
			for _, aura in ipairs(auras) do
				local icon = aura and not ns.Secret(aura) and aura.icon
				if icon and not ns.Secret(icon) then
					icons[icon] = true
				end
			end
			return icons
		elseif C_UnitAuras.GetAuraDataByIndex then
			local index = 1
			while true do
				local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", index, "HELPFUL")
				if not ok then
					return nil
				end
				if not aura then
					break
				end
				local icon = not ns.Secret(aura) and aura.icon
				if icon and not ns.Secret(icon) then
					icons[icon] = true
				end
				index = index + 1
			end
			return icons
		end
	end

	local function SyncPlacedTotem(slot, forcePlace)
		if type(slot) ~= "number" or slot <= 0 then
			return
		end
		local now = GetTime()
		local haveTotem, startTime, duration, totemIcon
		if type(GetTotemInfo) == "function" then
			local _
			haveTotem, _, startTime, duration, totemIcon = GetTotemInfo(slot)
		end
		local secret = ns.Secret(haveTotem) or ns.Secret(startTime) or ns.Secret(duration)
		local btn = totemButtonsBySlot[slot]
		local spellID = (btn and btn.action and ActionSpell(btn.action)) or lastCastTotemSpell[slot]
		if not secret then
			if not haveTotem or ns.Number(duration, 0) <= 0 then
				placedTotems[slot] = nil
				return
			end
			local icon = not ns.Secret(totemIcon) and totemIcon or nil
			local existing = placedTotems[slot]
			if existing and existing.start and math.abs(existing.start - startTime) < 0.25 then
				existing.expires = startTime + duration
				existing.icon = icon or existing.icon
				return
			end
			local px, py, pMap
			if forcePlace or math.abs(now - startTime) < 3 then
				px, py, pMap = PlayerWorldPosition()
			end
			placedTotems[slot] = {
				start = startTime,
				expires = startTime + duration,
				x = px,
				y = py,
				mapID = pMap,
				radius = TotemRadius(spellID),
				icon = icon,
				placedAt = now,
				hasPlayerAura = false,
			}
		elseif forcePlace then
			if now - lastRecallTime < 0.5 then
				placedTotems[slot] = nil
				return
			end
			local px, py, pMap = PlayerWorldPosition()
			placedTotems[slot] = {
				x = px,
				y = py,
				mapID = pMap,
				radius = TotemRadius(spellID),
				placedAt = now,
				secret = true,
			}
		end
	end

	local function SyncAllPlacedTotems()
		local count = ns.Number(NUM_MULTI_CAST_BUTTONS_PER_PAGE, 4)
		for slot = 1, count do
			SyncPlacedTotem(slot, false)
		end
	end

	local function IsPlacedTotemOutOfRange(slot, now, px, py, pMap, auraIcons)
		local placed = slot and placedTotems[slot]
		if not placed then
			return false
		end
		if placed.expires and now >= placed.expires then
			placedTotems[slot] = nil
			return false
		end
		if type(GetTotemInfo) == "function" then
			local haveTotem, _, _, duration = GetTotemInfo(slot)
			if not ns.Secret(haveTotem) and not ns.Secret(duration) and (not haveTotem or ns.Number(duration, 0) <= 0) then
				placedTotems[slot] = nil
				return false
			end
		end
		if placed.icon and auraIcons and auraIcons[placed.icon] then
			placed.hasPlayerAura = true
		end
		if placed.x and placed.y and placed.mapID and px and py and pMap then
			if pMap ~= placed.mapID then
				return true
			end
			local dx, dy = px - placed.x, py - placed.y
			local r = placed.radius or DEFAULT_TOTEM_RADIUS
			return dx * dx + dy * dy > r * r
		end
		-- Inside instances/dungeons where UnitPosition is unavailable, buff totems that applied
		-- an aura to the player still report out-of-range once that aura drops.
		if placed.hasPlayerAura and placed.icon and auraIcons and (now - (placed.placedAt or 0) > AURA_GRACE_SECONDS) then
			return not auraIcons[placed.icon]
		end
		return false
	end

	local function ColorTotemSummon()
		local button = MultiCastSummonSpellButton
		if not button or not button.icon then
			return
		end
		local spellID = ns.Number(button.spellId)
		if not Visuals.db.totemBarColors or not spellID or spellID <= 0 then
			button.icon:SetVertexColor(1, 1, 1)
			return
		end
		local db = Visuals.db
		if db.actionColors and db.colorRange then
			if C_Spell and C_Spell.IsSpellInRange then
				local inRange = C_Spell.IsSpellInRange(spellID, "target")
				if not ns.Secret(inRange) and inRange == false then
					button.icon:SetVertexColor(0.8, 0.1, 0.1)
					return
				end
			end
			local assigned, allOut = 0, true
			for _, totemBtn in pairs(totemButtonsByAction) do
				local totemSpell = totemBtn.action and ActionSpell(totemBtn.action)
				if totemSpell then
					assigned = assigned + 1
					if not outOfRange[totemBtn] then
						allOut = false
						break
					end
				end
			end
			if assigned > 0 and allOut then
				button.icon:SetVertexColor(0.8, 0.1, 0.1)
				return
			end
		end
		local isUsable, notEnoughMana = C_Spell.IsSpellUsable(spellID)
		if not ns.Secret(isUsable) and isUsable then
			local totalCost = 0
			for _, totemBtn in pairs(totemButtonsByAction) do
				local totemSpell = totemBtn.action and ActionSpell(totemBtn.action)
				local cost = totemSpell and ManaCost(totemSpell)
				if cost then
					totalCost = totalCost + cost
				end
			end
			local mana = totalCost > 0 and Enum and Enum.PowerType
				and ns.Number(UnitPower("player", Enum.PowerType.Mana))
			if mana and mana < totalCost then
				isUsable, notEnoughMana = false, true
			end
		end
		ColorUsableIcon(button.icon, isUsable, notEnoughMana)
	end

	local function EvaluateVisibleTotemRanges(forceRecolor, refreshNative)
		local now = GetTime()
		local hasPlaced = next(placedTotems) ~= nil
		local px, py, pMap
		local auraIcons
		if hasPlaced then
			px, py, pMap = PlayerWorldPosition()
			local needAuras = not px
			if not needAuras then
				for _, placed in pairs(placedTotems) do
					if not placed.x then
						needAuras = true
						break
					end
				end
			end
			if needAuras then
				auraIcons = ScanPlayerAuraIcons()
			end
		end
		local hasHostile, in20, in10 = ProbeTargetRanges()
		for _, button in pairs(totemButtonsByAction) do
			local inRange = button.action and C_ActionBar and C_ActionBar.IsActionInRange
				and C_ActionBar.IsActionInRange(button.action)
			if not ns.Secret(inRange) and (refreshNative or inRange ~= nil) then
				nativeOutOfRange[button] = inRange == false or nil
			end
			local totemSlot = TotemSlotForButton(button)
			local spellID = button.action and ActionSpell(button.action)
			local out = (nativeOutOfRange[button]
				or IsPlacedTotemOutOfRange(totemSlot, now, px, py, pMap, auraIcons)
				or IsTargetOutOfRangeForTotem(spellID, hasHostile, in20, in10)) and true or nil
			if outOfRange[button] ~= out or forceRecolor then
				outOfRange[button] = out
				ColorButton(button)
			end
		end
		ColorTotemSummon()
	end

	local function SyncRangeTicker()
		local db = Visuals.db
		local needed = db.totemBarColors and db.actionColors and db.colorRange and IsShaman()
			and next(totemButtonsByAction) ~= nil
			and (next(placedTotems) ~= nil or HasAttackableTarget())
		if needed and not rangeTicker then
			rangeTicker = ns.NewTicker("Visuals: totem bar range", RANGE_POLL_INTERVAL, function()
				EvaluateVisibleTotemRanges(false)
				if next(placedTotems) == nil and not HasAttackableTarget() and rangeTicker then
					rangeTicker:Cancel()
					rangeTicker = nil
				end
			end)
		elseif not needed and rangeTicker then
			rangeTicker:Cancel()
			rangeTicker = nil
		end
	end

	local function SyncTotemBar()
		local enabled = Visuals.db.totemBarColors and IsShaman()
		local activeSlots = {}
		wipe(totemButtonsByAction)
		wipe(totemButtonsBySlot)
		for index = 1, TotemButtonCount() do
			local button = rawget(_G, "MultiCastActionButton" .. index)
			if button then
				totemActionButtons[button] = true
				if enabled then
					HookActionButton(button)
					local slot = ns.Number(button.action)
					if slot and slot > 0 and IsButtonVisible(button) then
						totemButtonsByAction[slot] = button
						local totemSlot = TotemSlotForButton(button)
						if totemSlot then
							totemButtonsBySlot[totemSlot] = button
						end
						activeSlots[slot] = true
						if not totemRangeEnabled[slot] and C_ActionBar and C_ActionBar.EnableActionRangeCheck then
							C_ActionBar.EnableActionRangeCheck(slot, true)
							totemRangeEnabled[slot] = true
						end
					else
						nativeOutOfRange[button] = nil
						outOfRange[button] = nil
					end
				else
					nativeOutOfRange[button] = nil
					outOfRange[button] = nil
					if button.icon then
						SetGreyed(button, button.icon, false)
						button.icon:SetVertexColor(1, 1, 1)
					end
				end
			end
		end
		for slot in pairs(totemRangeEnabled) do
			if not activeSlots[slot] then
				DisableTotemRangeCheck(slot)
			end
		end
		if enabled then
			SyncAllPlacedTotems()
			EvaluateVisibleTotemRanges(true, true)
		else
			wipe(placedTotems)
			ColorTotemSummon()
		end
		SyncRangeTicker()
	end

	local function OnTotemBarEvent(_, event, arg1, arg2, arg3)
		if event == "ACTION_USABLE_CHANGED" then
			if type(arg1) ~= "table" or ns.Secret(arg1) then
				return
			end
			local touched = false
			for _, change in ipairs(arg1) do
				if type(change) == "table" and not ns.Secret(change) then
					local slot = change.slot
					local button = not ns.Secret(slot) and totemButtonsByAction[slot]
					if button then
						ColorButton(button)
						touched = true
					end
				end
			end
			if touched then
				ColorTotemSummon()
			end
		elseif event == "ACTION_RANGE_CHECK_UPDATE" then
			if ns.Secret(arg1) or ns.Secret(arg2) or ns.Secret(arg3) then
				return
			end
			local button = totemButtonsByAction[arg1]
			if button then
				nativeOutOfRange[button] = (arg3 and not arg2) or nil
				EvaluateVisibleTotemRanges(false)
			end
		elseif event == "PLAYER_TOTEM_UPDATE" then
			local slot = ns.Number(arg1)
			if slot and slot > 0 then
				SyncPlacedTotem(slot, true)
			else
				SyncAllPlacedTotems()
			end
			EvaluateVisibleTotemRanges(false)
			SyncRangeTicker()
		elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
			local spellID = ns.Number(arg3)
			if spellID == RECALL_SPELL_ID then
				lastRecallTime = GetTime()
				wipe(placedTotems)
				EvaluateVisibleTotemRanges(false)
				SyncRangeTicker()
			elseif spellID then
				for totemSlot, button in pairs(totemButtonsBySlot) do
					if button.action and ActionSpell(button.action) == spellID then
						lastCastTotemSpell[totemSlot] = spellID
						break
					end
				end
			end
		elseif event == "UNIT_POWER_UPDATE" then
			if not ns.Secret(arg2) and arg2 == "MANA" then
				ColorTotemSummon()
			end
		elseif event == "PLAYER_TARGET_CHANGED" then
			EvaluateVisibleTotemRanges(false, true)
			SyncRangeTicker()
		elseif event == "SPELL_UPDATE_USABLE" or event == "ACTIONBAR_UPDATE_USABLE" then
			for _, button in pairs(totemButtonsByAction) do
				ColorButton(button)
			end
			ColorTotemSummon()
		elseif event == "SPELLS_CHANGED" or event == "PLAYER_LEVEL_UP" or event == "TRAIT_CONFIG_UPDATED" then
			probeChecked = false
			wipe(totemRadiusCache)
			SyncTotemBar()
		elseif event == "ACTIONBAR_SLOT_CHANGED" then
			if not ns.Secret(arg1) and arg1 ~= 0 and not totemButtonsByAction[arg1] then
				return
			end
			SyncTotemBar()
		else
			SyncTotemBar()
		end
	end

	local function EnsureTotemBarHooks()
		if not barUpdateHooked and type(MultiCastActionBarFrame_Update) == "function" then
			barUpdateHooked = true
			hooksecurefunc("MultiCastActionBarFrame_Update", ns.Measured("Visuals: totem bar colors update", SyncTotemBar))
		end
		if not pageChangeHooked and type(ChangeMultiCastActionPage) == "function" then
			pageChangeHooked = true
			hooksecurefunc("ChangeMultiCastActionPage", ns.Measured("Visuals: totem bar colors page", SyncTotemBar))
		end
		if not summonUpdateHooked and type(MultiCastSummonSpellButton_Update) == "function" then
			summonUpdateHooked = true
			hooksecurefunc("MultiCastSummonSpellButton_Update", ns.Measured("Visuals: totem summon colors", ColorTotemSummon))
		end
		local barFrame = rawget(_G, "MultiCastActionBarFrame")
		if barFrame and hookedBarFrame ~= barFrame and barFrame.HookScript then
			hookedBarFrame = barFrame
			local onToggle = ns.Measured("Visuals: totem bar visibility", SyncTotemBar)
			barFrame:HookScript("OnShow", onToggle)
			barFrame:HookScript("OnHide", onToggle)
		end
	end

	local function UpdateTotemBarWatch()
		local enabled = Visuals.db.totemBarColors and IsShaman()
		if enabled then
			if not watch then
				watch = CreateFrame("Frame")
				watch:SetScript("OnEvent", ns.Measured("Visuals: totem bar colors event", OnTotemBarEvent))
			end
			for _, event in ipairs(TOTEM_BAR_EVENTS) do
				if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then
					watch:RegisterEvent(event)
				end
			end
			watch:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
			watch:RegisterUnitEvent("UNIT_POWER_UPDATE", "player")
			EnsureTotemBarHooks()
		elseif watch then
			watch:UnregisterAllEvents()
		end
		SyncTotemBar()
	end

	P.ColorTotemSummon = ColorTotemSummon
	P.SyncTotemRangeTicker = SyncRangeTicker
	P.UpdateTotemBarWatch = UpdateTotemBarWatch
end
