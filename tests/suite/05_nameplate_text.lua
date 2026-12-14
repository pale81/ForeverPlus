-- QoL: nameplates as plain text.
(function()
	-- Nameplates as plain text (friendly default, all option, nearby non-target plates, class/reaction colour, fade & secret safety).
	local qol = ns:GetModule("QoL")
	local saved = {
		C_NamePlate, UnitExists, UnitName, UnitIsFriend, UnitCanAttack, UnitIsPlayer, UnitClass,
		C_ClassColor, GameTooltip_UnitColor, UnitIsUnit, issecretvalue, InCombatLockdown,
		qol.db.nameplatesTargetText, qol.db.nameplatesTargetTextScope, qol.db.nameplatesFade, qol.db.nameplatesFadeAmount,
	}
	local function MakePlate(unitToken, forbidden)
		local uf = {
			a = 1,
			unit = unitToken,
			IsForbidden = function() return forbidden or false end,
			SetAlpha = function(self, a) self.a = a end,
			GetAlpha = function(self) return self.a end,
		}
		return {
			unitToken = unitToken,
			IsForbidden = function() return forbidden or false end,
			UnitFrame = uf,
		}
	end
	local friendlyPlate = MakePlate("nameplate1", false)
	local enemyPlate = MakePlate("nameplate2", false)
	local nearbyEnemyPlate = MakePlate("nameplate3", false)
	local forbiddenPlate = MakePlate("nameplate4", true)
	local currentTarget = nil
	local unitInfo = {
		nameplate1 = { name = "Nori Pridedrift", friend = true, attack = false, player = false, r = 0.2, g = 0.9, b = 0.2 },
		nameplate2 = { name = "Kobold", friend = false, attack = true, player = false, r = 1, g = 0.2, b = 0.2 },
		nameplate3 = { name = "Trogg", friend = false, attack = true, player = false, r = 1, g = 0.85, b = 0.2 },
		nameplate4 = { name = "SecretFriend", friend = true, attack = false, player = true },
	}
	local function InfoFor(u)
		if u == "target" then
			return currentTarget and unitInfo[currentTarget.unitToken] or nil
		end
		return unitInfo[u]
	end
	local activePlates = { friendlyPlate, enemyPlate, nearbyEnemyPlate }
	C_NamePlate = {
		GetNamePlates = function() return activePlates end,
		GetNamePlateForUnit = function(unit)
			assert(unit ~= "preview", "GetNamePlateForUnit rejects Blizzard's settings preview token")
			if unit == "target" then return currentTarget end
			if unit == "nameplate1" then return friendlyPlate end
			if unit == "nameplate2" then return enemyPlate end
			if unit == "nameplate3" then return nearbyEnemyPlate end
			if unit == "nameplate4" then return forbiddenPlate end
			return nil
		end,
	}
	UnitExists = function(u) return InfoFor(u) ~= nil end
	UnitName = function(u) local info = InfoFor(u); return info and info.name end
	UnitIsFriend = function(_, u) local info = InfoFor(u); return info and info.friend end
	UnitCanAttack = function(_, u) local info = InfoFor(u); return info and info.attack end
	UnitIsPlayer = function(u) local info = InfoFor(u); return info and info.player end
	UnitClass = function(u) local info = InfoFor(u); return info and info.className, info and info.classFile end
	C_ClassColor = {
		GetClassColor = function(cls)
			if cls == "PALADIN" then
				return { GetRGB = function() return 0.96, 0.55, 0.73 end }
			end
		end,
	}
	GameTooltip_UnitColor = function(u)
		local info = InfoFor(u)
		return (info and info.r) or 0, (info and info.g) or 1, (info and info.b) or 0
	end
	UnitIsUnit = function(a, b)
		return b == "target" and currentTarget ~= nil and a == currentTarget.unitToken
	end
	InCombatLockdown = function() return false end
	issecretvalue = function(v) return v == "__SECRET__" end

	local updateAllText = uv(qol.UpdateNameplates, "UpdateAllTextPlates")
	local updateTextPlate = uv(updateAllText, "UpdateTextPlate")
	local getOverlay = uv(updateTextPlate, "GetTargetTextOverlay")
	local overlays = uv(getOverlay, "targetTextOverlays")
	local onTargetChanged = uv(qol.UpdateNameplates, "OnTargetChanged")
	local onPlateAdded = uv(qol.UpdateNameplates, "OnPlateAdded")
	local onPlateRemoved = uv(qol.UpdateNameplates, "OnPlateRemoved")
	local fadeAll = uv(qol.UpdateNameplates, "FadeAllPlates")

	-- Default scope is "friendly", default toggle is false.
	assert(qol.db.nameplatesTargetText == false, "target text default off")
	assert(qol.db.nameplatesTargetTextScope == "friendly", "target text default friendly")

	local function TrackText(plate)
		local ov = getOverlay(plate)
		ov.Text.SetText = function(self, t) self._text = t end
		ov.Text.SetTextColor = function(self, r, g, b) self._color = { r, g, b } end
		ov.SetAlpha = function(self, a) self._a = a end
		return ov
	end
	local ov = TrackText(friendlyPlate)
	local enemyOv = TrackText(enemyPlate)
	local nearbyOv = TrackText(nearbyEnemyPlate)

	-- Friendly NPC: unselected plate is hidden completely (neither bar nor text).
	qol.db.nameplatesTargetText = true
	qol.db.nameplatesTargetTextScope = "friendly"
	qol.db.nameplatesFade = true
	qol.db.nameplatesFadeAmount = 70
	currentTarget = nil
	qol:UpdateNameplates()
	assert(friendlyPlate.UnitFrame.a == 0, "unselected friendly UnitFrame hidden")
	assert(not ov:IsShown(), "unselected friendly overlay hidden")
	assert(enemyPlate.UnitFrame.a > 0 and not enemyOv:IsShown(), "enemies stay normal in friendly scope")

	-- Targeting the friendly NPC shows its text overlay fully visible.
	currentTarget = friendlyPlate
	onTargetChanged()
	assert(ov:IsShown() and ov.Text._text == "Nori Pridedrift", "targeted friendly overlay shown")
	assert(ov._a == 1, "target text overlay fully visible")
	assert(ov.Text._color and math.abs(ov.Text._color[2] - 0.9) < 1e-4, "friendly NPC uses reaction colour")
	fadeAll()
	assert(friendlyPlate.UnitFrame.a == 0 and ov:IsShown() and ov._a == 1, "FadeAllPlates keeps target text UnitFrame hidden and overlay full")

	-- Deselecting hides the text overlay again while keeping UnitFrame hidden.
	currentTarget = nil
	onTargetChanged()
	assert(friendlyPlate.UnitFrame.a == 0 and not ov:IsShown(), "deselecting friendly hides overlay and keeps UnitFrame hidden")

	-- Friendly player uses class colour when targeted and stays hidden when unselected.
	unitInfo.nameplate1 = { name = "Uther", friend = true, attack = false, player = true, classFile = "PALADIN" }
	onTargetChanged()
	assert(friendlyPlate.UnitFrame.a == 0 and not ov:IsShown(), "unselected friendly player stays hidden")
	currentTarget = friendlyPlate
	onTargetChanged()
	assert(ov:IsShown() and ov.Text._text == "Uther", "friendly player name set")
	assert(ov.Text._color and math.abs(ov.Text._color[1] - 0.96) < 1e-4, "friendly player uses class colour")

	-- Scope "all" shows plain text on the targeted enemy and hides unselected enemies.
	currentTarget = enemyPlate
	qol.db.nameplatesTargetTextScope = "all"
	qol:UpdateNameplates()
	assert(enemyPlate.UnitFrame.a == 0 and enemyOv:IsShown() and enemyOv._a == 1, "target enemy shown as full text in all scope")
	assert(nearbyEnemyPlate.UnitFrame.a == 0 and not nearbyOv:IsShown(), "unselected nearby enemy hidden in all scope")

	-- Newly added unselected plate stays hidden; targeting it shows its text immediately.
	nearbyOv:Hide()
	nearbyEnemyPlate.UnitFrame.a = 1
	onPlateAdded(nil, "NAME_PLATE_UNIT_ADDED", "nameplate3")
	assert(nearbyEnemyPlate.UnitFrame.a == 0 and not nearbyOv:IsShown(), "OnPlateAdded hides unselected plate")
	currentTarget = nearbyEnemyPlate
	onPlateAdded(nil, "NAME_PLATE_UNIT_ADDED", "nameplate3")
	assert(nearbyEnemyPlate.UnitFrame.a == 0 and nearbyOv:IsShown() and nearbyOv.Text._text == "Trogg", "OnPlateAdded shows targeted plate immediately")

	-- First appearance race: NAME_PLATE_UNIT_ADDED before Blizzard acquires plate.UnitFrame,
	-- followed by NamePlateDriverFrame:OnNamePlateAdded acquiring it.
	local freshUF = {
		a = 1,
		unit = "nameplate5",
		IsForbidden = function() return false end,
		SetAlpha = function(self, a) self.a = a end,
		GetAlpha = function(self) return self.a end,
	}
	local freshPlate = {
		unitToken = "nameplate5",
		IsForbidden = function() return false end,
		UnitFrame = nil,
	}
	local oldGetForUnit = C_NamePlate.GetNamePlateForUnit
	C_NamePlate.GetNamePlateForUnit = function(u)
		if u == "nameplate5" then return freshPlate end
		return oldGetForUnit(u)
	end
	unitInfo.nameplate5 = { name = "Fresh Trogg", friend = false, attack = true, player = false, r = 1, g = 0.85, b = 0.2 }
	local oldDriver = NamePlateDriverFrame
	local oldHook = hooksecurefunc
	hooksecurefunc = function(tbl, method, fn)
		local orig = tbl[method]
		tbl[method] = function(...)
			orig(...)
			fn(...)
		end
	end
	NamePlateDriverFrame = {
		OnNamePlateAdded = function(_, u)
			if u == "nameplate5" then
				freshPlate.UnitFrame = freshUF
			end
		end,
	}
	qol:UpdateNameplates() -- installs hooksecurefunc on NamePlateDriverFrame.OnNamePlateAdded
	NamePlateDriverFrame:OnNamePlateAdded("preview")
	onPlateAdded(nil, "NAME_PLATE_UNIT_ADDED", "nameplate5")
	assert(not overlays[freshPlate], "before AcquireUnitFrame no overlay yet")
	currentTarget = freshPlate
	NamePlateDriverFrame:OnNamePlateAdded("nameplate5")
	assert(freshUF.a == 0 and overlays[freshPlate] and overlays[freshPlate]:IsShown(),
		"post-hook on NamePlateDriverFrame:OnNamePlateAdded hides fresh UnitFrame on first appearance")
	hooksecurefunc = oldHook
	NamePlateDriverFrame = oldDriver
	C_NamePlate.GetNamePlateForUnit = oldGetForUnit

	-- Secret name keeps normal plate instead of blank text.
	currentTarget = enemyPlate
	unitInfo.nameplate2.name = "__SECRET__"
	onTargetChanged()
	assert(not enemyOv:IsShown(), "secret name hides overlay")
	assert(enemyPlate.UnitFrame.a == 1, "secret name restores UnitFrame")

	-- NAME_PLATE_UNIT_REMOVED cleans up active text plate before recycling.
	unitInfo.nameplate2.name = "Kobold"
	onTargetChanged()
	assert(enemyOv:IsShown() and enemyPlate.UnitFrame.a == 0, "enemy overlay active again")
	onPlateRemoved(nil, "NAME_PLATE_UNIT_REMOVED", "nameplate2")
	assert(not enemyOv:IsShown(), "removed plate hides overlay")
	assert(enemyPlate.UnitFrame.a == 1, "removed plate restores alpha")

	-- Forbidden plate is never touched.
	currentTarget = forbiddenPlate
	onTargetChanged()
	assert(forbiddenPlate.UnitFrame.a == 1 and not overlays[forbiddenPlate], "forbidden plate untouched")

	-- UNIT_FACTION / UNIT_NAME_UPDATE ignores party/raid unit tokens and updates nameplate tokens.
	local onUnitPlateUpdate = uv(qol.UpdateNameplates, "OnUnitPlateUpdate")
	local badTokenCalled = false
	local prevGetPlate = C_NamePlate.GetNamePlateForUnit
	C_NamePlate.GetNamePlateForUnit = function(u)
		if u:find("^party") or u:find("^raid") then
			badTokenCalled = true
			error("Raid<n>/Party<n> unit tokens are not allowed")
		end
		return prevGetPlate(u)
	end
	onUnitPlateUpdate(nil, "UNIT_FACTION", "party1")
	onUnitPlateUpdate(nil, "UNIT_NAME_UPDATE", "raid2")
	assert(not badTokenCalled, "UNIT_FACTION/UNIT_NAME_UPDATE skips party/raid tokens")
	C_NamePlate.GetNamePlateForUnit = prevGetPlate

	-- CompactUnitFrame_UpdateCenterStatusIcon alpha reset on grouped friendly players is immediately re-hidden (targeted and unselected).
	local enforce = uv(uv(qol.UpdateNameplates, "EnsureNamePlateDriverHook"), "EnforceTextUnitFrame")
	currentTarget = nil
	onTargetChanged()
	assert(friendlyPlate.UnitFrame.a == 0 and not ov:IsShown(), "unselected friendly player hidden before range update")
	friendlyPlate.UnitFrame.a = 0.55 -- simulates CompactUnitFrame_UpdateInRange / UpdateCenterStatusIcon
	enforce(friendlyPlate.UnitFrame)
	assert(friendlyPlate.UnitFrame.a == 0, "EnforceTextUnitFrame re-hides unselected UnitFrame after Blizzard alpha reset")
	currentTarget = friendlyPlate
	onTargetChanged()
	assert(friendlyPlate.UnitFrame.a == 0, "friendly player hidden before range update")
	friendlyPlate.UnitFrame.a = 0.55 -- simulates CompactUnitFrame_UpdateInRange / UpdateCenterStatusIcon
	enforce(friendlyPlate.UnitFrame)
	assert(friendlyPlate.UnitFrame.a == 0, "EnforceTextUnitFrame re-hides UnitFrame after Blizzard alpha reset")

	-- Friendly player name-only CVars are enabled while active and restored on disable.
	assert(GetCVar("nameplateShowOnlyNameForFriendlyPlayerUnits") == "1", "friendly name-only CVar enabled")
	assert(GetCVar("nameplateUseClassColorForFriendlyPlayerUnitNames") == "1", "friendly class-color CVar enabled")

	-- Friendly NPC target temporarily enables nameplateShowFriendlyNpcs when it was "0",
	-- restores it on deselect, and hands restoration over to an active speech bubble.
	local savedGetCVar, savedSetCVar = GetCVar, SetCVar
	local cvars = { nameplateShowFriendlyNpcs = "0", nameplateShowAll = "0" }
	GetCVar = function(k) return cvars[k] end
	SetCVar = function(k, v) cvars[k] = tostring(v) end
	currentTarget = nil
	onTargetChanged()
	assert(cvars.nameplateShowFriendlyNpcs == "0", "stays 0 with no target")
	assert(qol.db.nameplatesFriendlyNpcOrig == nil, "no saved orig without friendly NPC target")

	unitInfo.nameplate1.player = false
	currentTarget = friendlyPlate
	onTargetChanged()
	assert(cvars.nameplateShowFriendlyNpcs == "1", "enables friendly NPC plates when targeting friendly NPC")
	assert(qol.db.nameplatesFriendlyNpcOrig == "0", "remembers original 0 CVar")

	-- Deselecting restores 0.
	currentTarget = nil
	onTargetChanged()
	assert(cvars.nameplateShowFriendlyNpcs == "0", "restores 0 on deselect")
	assert(qol.db.nameplatesFriendlyNpcOrig == nil, "clears saved orig on restore")

	-- Targeting a friendly player or enemy does not touch nameplateShowFriendlyNpcs.
	unitInfo.nameplate1.player = true
	currentTarget = friendlyPlate
	onTargetChanged()
	assert(cvars.nameplateShowFriendlyNpcs == "0", "friendly player target leaves NPC CVar at 0")
	currentTarget = enemyPlate
	onTargetChanged()
	assert(cvars.nameplateShowFriendlyNpcs == "0", "enemy target leaves NPC CVar at 0")

	-- Handover to WidgetsBubble: deselecting while a bubble is active keeps CVar at 1 until bubble closes.
	unitInfo.nameplate1.player = false
	currentTarget = friendlyPlate
	onTargetChanged()
	assert(cvars.nameplateShowFriendlyNpcs == "1", "enabled for friendly NPC target before bubble")
	ns.ShowFriendlyPlates(true, "test_bubble")
	currentTarget = nil
	onTargetChanged()
	assert(cvars.nameplateShowFriendlyNpcs == "1", "kept at 1 while bubble owns friendly plates")
	assert(qol.db.nameplatesFriendlyNpcOrig == nil, "handed restore over to bubble")
	ns.ShowFriendlyPlates(false, "test_bubble")
	assert(cvars.nameplateShowFriendlyNpcs == "0", "bubble restores 0 on release")

	-- Re-enables immediately if a friendly NPC is still targeted when a bubble releases.
	ns.ShowFriendlyPlates(true, "test_bubble2")
	currentTarget = friendlyPlate
	onTargetChanged()
	ns.ShowFriendlyPlates(false, "test_bubble2")
	assert(cvars.nameplateShowFriendlyNpcs == "1", "re-enabled for still-targeted friendly NPC after bubble release")
	currentTarget = nil
	onTargetChanged()
	assert(cvars.nameplateShowFriendlyNpcs == "0", "restored after deselecting post-bubble")

	-- User's own "1" setting is never overwritten to "0".
	cvars.nameplateShowFriendlyNpcs = "1"
	currentTarget = friendlyPlate
	onTargetChanged()
	assert(qol.db.nameplatesFriendlyNpcOrig == nil, "does not claim user's own 1 setting")
	currentTarget = nil
	onTargetChanged()
	assert(cvars.nameplateShowFriendlyNpcs == "1", "preserves user's own 1 setting")

	GetCVar, SetCVar = savedGetCVar, savedSetCVar

	-- Restore state.
	currentTarget = nil
	qol.db.nameplatesTargetText = saved[13]
	qol.db.nameplatesTargetTextScope = saved[14]
	qol.db.nameplatesFade = saved[15]
	qol.db.nameplatesFadeAmount = saved[16]
	qol:UpdateNameplates()
	C_NamePlate, UnitExists, UnitName, UnitIsFriend, UnitCanAttack, UnitIsPlayer, UnitClass,
		C_ClassColor, GameTooltip_UnitColor, UnitIsUnit, issecretvalue, InCombatLockdown = unpack(saved, 1, 12)
	print("target text nameplate OK")
end)()
