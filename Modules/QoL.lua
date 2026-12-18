-- Quality of life: mouseover bars, quest counter, action button texts, bag slots.
local _, ns = ...
local P = {} -- shared with the QoL*.lua files after this one in ForeverPlus.toc
ns.QoLPrivate = P
local L = ns.L

local QoL = ns:NewModule("QoL", {
	title = L.PAGE_BARS,
	order = 5,
	defaults = {
		mouseover = true,
		mouseoverMicro = true,
		mouseoverTracker = true,
		mouseoverBags = true,
		mouseoverMainBar = false,
		mouseoverBar2 = false,
		mouseoverBar3 = false,
		mouseoverBar4 = false,
		mouseoverBar5 = false,
		mouseoverBar6 = false,
		mouseoverBar7 = false,
		mouseoverBar8 = false,
		mouseoverStance = false,
		mouseoverPet = false,
		mouseoverXP = false,
		mouseoverRep = false,
		mouseoverPlayer = false,
		mouseoverTarget = false,
		mouseoverMinimap = false,
		mouseoverCombat = false,
		nameplatesCombat = false,
		nameplatesFade = false,
		nameplatesFadeAmount = 70, -- transparency in percent out of combat
		nameplatesFadeCombat = true, -- the plates of units that are not the target stay transparent in combat too
		nameplatesTargetFull = true, -- the plate of the target is always fully visible
		nameplatesTargetText = false, -- replace the target's nameplate bar with plain text
		nameplatesTargetTextScope = "friendly", -- "friendly" (default) or "all"
		hideErrors = true,
		actionText = true,
		hideHotkeys = true,
		hideMacroNames = true,
		hideMinimapButtons = true,
		rankUp = true,
		autoPlace = true, -- a newly learned ability goes to the first free slot of the bars on show
	},
})

---------------------------------------------------------------------------
-- Mouseover fading
---------------------------------------------------------------------------
local CHECK_INTERVAL = 0.1
local FADE_SPEED = 4 -- alpha per second

local fadeTargets = {} -- frame -> true while managed
local driver = CreateFrame("Frame")
driver:Hide()

local elapsedSinceCheck = 0
local fading = true
local wanderlustSuppressed = false

local function UpdateFadeDriver()
	driver:SetShown(not wanderlustSuppressed and next(fadeTargets) ~= nil)
end

-- Pause mouseover fade writes while Wanderlust softly hides HUD frames via alpha.
function QoL.SetWanderlustSuppressed(suppressed)
	suppressed = suppressed and true or false
	if suppressed == wanderlustSuppressed then
		return
	end
	wanderlustSuppressed = suppressed
	if not suppressed then
		fading = true
	end
	UpdateFadeDriver()
end

function QoL.ShownAlpha(frame)
	local state = fadeTargets[frame]
	return state and state.shownAlpha or nil
end

local RunFadeUpdate = ns.Measured("QoL: fade update", function(check, elapsed)
	if check then
		-- Edit Mode and (optionally) combat show everything.
		local forcedShown = ns:IsEditModeActive() or (QoL.db.mouseoverCombat and InCombatLockdown())
		for frame, state in pairs(fadeTargets) do
			local hoverFrame = state.hoverFrame or frame
			local target = (forcedShown or hoverFrame:IsMouseOver()) and state.shownAlpha or 0
			if target ~= state.target then
				state.target = target
				fading = true
			elseif ns.Number(frame:GetAlpha(), target) ~= target then
				fading = true -- Blizzard set its own alpha (e.g. status bars fade in on login)
			end
		end
	end
	if not fading then
		return
	end
	-- Fade every frame only while a transition is running.
	fading = false
	local step = elapsed * FADE_SPEED
	for frame, state in pairs(fadeTargets) do
		local alpha = frame:GetAlpha()
		local target = state.target
		if alpha ~= target then
			if target > alpha then
				alpha = min(target, alpha + step)
			else
				alpha = max(target, alpha - step)
			end
			frame:SetAlpha(alpha)
			fading = fading or alpha ~= target
		end
	end
end)

driver:SetScript("OnUpdate", function(_, elapsed)
	elapsedSinceCheck = elapsedSinceCheck + elapsed
	local check = elapsedSinceCheck >= CHECK_INTERVAL
	if check then
		elapsedSinceCheck = 0
	end
	if check or fading then
		RunFadeUpdate(check, elapsed)
	end
end)

local function SetFaded(frame, enabled, hoverFrame)
	if not frame then
		return
	end
	if enabled then
		local state = fadeTargets[frame]
		if not state then
			-- The visible opacity is the frame's own (Edit Mode); a frame that is
			-- faded out right now (alpha 0) counts as fully visible.
			local own = ns.Number(frame:GetAlpha(), 1)
			state = { target = 0, shownAlpha = own > 0.05 and own or 1 }
			fadeTargets[frame] = state
		end
		state.hoverFrame = hoverFrame
		fading = true
	elseif fadeTargets[frame] then
		local state = fadeTargets[frame]
		fadeTargets[frame] = nil
		frame:SetAlpha(state.shownAlpha or 1)
	end
	UpdateFadeDriver()
end

-- A few minimap pin overlays ignore their parent alpha, so fading Minimap
-- alone leaves those icons visible. Track only frames that opt out of alpha
-- inheritance and drive them from the minimap's own mouseover state.
local function UpdateIndependentMinimapOverlays(enabled)
	local visited = {}
	local function Scan(parent)
		if not parent or visited[parent] then
			return
		end
		if parent.IsForbidden and parent:IsForbidden() then
			return
		end
		visited[parent] = true
		for _, child in ipairs({ parent:GetChildren() }) do
			local forbidden = child.IsForbidden and child:IsForbidden()
			local ignoring = not (ns.Secret(forbidden) or forbidden == true)
				and child.IsIgnoringParentAlpha and child:IsIgnoringParentAlpha()
			if not ns.Secret(ignoring) and ignoring == true then
				SetFaded(child, enabled, Minimap)
			end
			Scan(child)
		end
	end
	Scan(MinimapCluster)
	Scan(Minimap)
end

-- Action bars 2–8 in Blizzard's numbering.
local MULTI_BARS = { "MultiBarBottomLeft", "MultiBarBottomRight", "MultiBarRight", "MultiBarLeft", "MultiBar5", "MultiBar6", "MultiBar7" }

function QoL:UpdateMouseover()
	local db = self.db
	SetFaded(MicroMenuContainer, db.mouseover and db.mouseoverMicro)
	SetFaded(BagsBar, db.mouseover and db.mouseoverBags)
	SetFaded(ObjectiveTrackerFrame, db.mouseover and db.mouseoverTracker)
	SetFaded(MainActionBar, db.mouseover and db.mouseoverMainBar)
	for index, name in ipairs(MULTI_BARS) do
		SetFaded(_G[name], db.mouseover and db["mouseoverBar" .. (index + 1)])
	end
	SetFaded(StanceBar, db.mouseover and db.mouseoverStance)
	SetFaded(PetActionBar, db.mouseover and db.mouseoverPet)
	-- Blizzard's status bars 1 and 2 (experience, at the level cap reputation).
	SetFaded(MainStatusTrackingBarContainer, db.mouseover and db.mouseoverXP)
	SetFaded(SecondaryStatusTrackingBarContainer, db.mouseover and db.mouseoverRep)
	SetFaded(PlayerFrame, db.mouseover and db.mouseoverPlayer)
	SetFaded(TargetFrame, db.mouseover and db.mouseoverTarget)
	SetFaded(FocusFrame, db.mouseover and db.mouseoverTarget)
	local fadeMinimap = db.mouseover and db.mouseoverMinimap
	SetFaded(MinimapCluster, fadeMinimap)
	-- Some minimap overlays ignore their parent's alpha and otherwise remain
	-- visible when the cluster fades (notably the map backdrop and minimap).
	SetFaded(Minimap, fadeMinimap)
	SetFaded(MinimapBackdrop, fadeMinimap)
	UpdateIndependentMinimapOverlays(fadeMinimap)
end

---------------------------------------------------------------------------
-- Red error messages in the middle of the screen (yellow info stays)
---------------------------------------------------------------------------
function QoL:UpdateErrorMessages()
	if not UIErrorsFrame then
		return
	end
	if self.db.hideErrors then
		UIErrorsFrame:UnregisterEvent("UI_ERROR_MESSAGE")
	elseif not UIErrorsFrame:IsEventRegistered("UI_ERROR_MESSAGE") then
		UIErrorsFrame:RegisterEvent("UI_ERROR_MESSAGE")
	end
end

---------------------------------------------------------------------------
-- Enemy nameplates only in combat. The CVar can still be changed while the
-- combat start event is handled, before the lockdown begins.
---------------------------------------------------------------------------
local NAMEPLATE_CVAR = "nameplateShowEnemies"

---------------------------------------------------------------------------
-- Nameplates out of combat: transparent (the unit frame inside the plate;
-- the plate itself is the game's).
---------------------------------------------------------------------------
local inCombat = false

---------------------------------------------------------------------------
-- Nameplates as plain text (only the unit's name in clean typography)
---------------------------------------------------------------------------
local TARGET_TEXT_SIZE = 16
local FRIENDLY_ONLY_NAME_CVAR = "nameplateShowOnlyNameForFriendlyPlayerUnits"
local FRIENDLY_CLASS_COLOR_CVAR = "nameplateUseClassColorForFriendlyPlayerUnitNames"
local FRIENDLY_NPC_PLATES_CVAR = "nameplateShowFriendlyNpcs"
local targetTextOverlays = setmetatable({}, { __mode = "k" })
local activeTextPlates = setmetatable({}, { __mode = "k" })
local activeTextUnitFrames = setmetatable({}, { __mode = "k" })

local function CanTouchPlate(plate)
	if not plate or (plate.IsForbidden and plate:IsForbidden()) then
		return false
	end
	local uf = plate.UnitFrame
	return uf ~= nil and not (uf.IsForbidden and uf:IsForbidden())
end

local function PlateUnit(plate, unit)
	if type(unit) == "string" and unit ~= "" then
		return unit
	end
	if plate then
		if type(plate.unitToken) == "string" and plate.unitToken ~= "" then
			return plate.unitToken
		end
		if plate.UnitFrame and type(plate.UnitFrame.unit) == "string" and plate.UnitFrame.unit ~= "" then
			return plate.UnitFrame.unit
		end
	end
end

local function TargetTextFont(fs)
	local family = ns.FontObject and ns.FontObject(TARGET_TEXT_SIZE, "OUTLINE")
	local face = not family and (ns.GetFontFace and ns.GetFontFace() or STANDARD_TEXT_FONT) or nil
	local key = family or face
	if fs.fpTargetTextFont == key then
		return
	end
	fs.fpTargetTextFont = key
	if family and fs.SetFontObject then
		fs:SetFontObject(family)
		return
	end
	if fs.SetFont then
		fs:SetFont(face, TARGET_TEXT_SIZE, "OUTLINE")
	end
end

local function TargetTextColor(unit)
	local isPlayer = UnitIsPlayer and UnitIsPlayer(unit)
	if isPlayer and not ns.Secret(isPlayer) then
		local _, classFile = UnitClass(unit)
		local color = classFile and not ns.Secret(classFile) and C_ClassColor and C_ClassColor.GetClassColor(classFile)
		if color then
			return color:GetRGB()
		end
	end
	if GameTooltip_UnitColor then
		local ok, r, g, b = pcall(GameTooltip_UnitColor, unit)
		if ok and r and g and b and not ns.Secret(r) and not ns.Secret(g) and not ns.Secret(b) then
			return r, g, b
		end
	end
	if NORMAL_FONT_COLOR and NORMAL_FONT_COLOR.GetRGB then
		return NORMAL_FONT_COLOR:GetRGB()
	end
	return 1, 0.82, 0
end

local function MatchesTargetTextScope(unit)
	if QoL.db.nameplatesTargetTextScope == "all" then
		return true
	end
	local friend = UnitIsFriend and UnitIsFriend("player", unit)
	if ns.Secret(friend) or not friend then
		return false
	end
	local canAttack = UnitCanAttack and UnitCanAttack("player", unit)
	if ns.Secret(canAttack) or canAttack then
		return false
	end
	return true
end

local function GetTargetTextOverlay(plate)
	local overlay = targetTextOverlays[plate]
	if overlay then
		return overlay
	end
	overlay = CreateFrame("Frame", nil, plate)
	overlay:SetAllPoints(plate)
	local text = overlay:CreateFontString(nil, "OVERLAY")
	text:SetPoint("CENTER", overlay, "CENTER", 0, 2)
	text:SetJustifyH("CENTER")
	if text.SetShadowOffset then
		text:SetShadowOffset(1, -1)
	end
	if text.SetShadowColor then
		text:SetShadowColor(0, 0, 0, 0.85)
	end
	overlay.Text = text
	overlay:Hide()
	targetTextOverlays[plate] = overlay
	return overlay
end

local NO_TARGET_PLATE = {}

local function CurrentTargetPlate()
	if not UnitExists("target") then
		return false
	end
	if C_NamePlate and C_NamePlate.GetNamePlateForUnit then
		return C_NamePlate.GetNamePlateForUnit("target") or NO_TARGET_PLATE
	end
	return NO_TARGET_PLATE
end

local function IsTargetPlate(plate, unit, targetPlate)
	if targetPlate == false then
		return false
	end
	if targetPlate ~= nil and targetPlate ~= NO_TARGET_PLATE then
		return plate == targetPlate
	end
	if targetPlate == nil then
		if not UnitExists("target") then
			return false
		end
		if C_NamePlate and C_NamePlate.GetNamePlateForUnit then
			local resolved = C_NamePlate.GetNamePlateForUnit("target")
			if resolved then
				return plate == resolved
			end
		end
	end
	local same = unit and UnitIsUnit and UnitIsUnit(unit, "target")
	return not ns.Secret(same) and same == true
end

-- The plate of the target (when it is in range and has one).
local function TargetPlate(targetPlate)
	if QoL.db.nameplatesTargetFull and targetPlate ~= false and targetPlate ~= NO_TARGET_PLATE and UnitExists("target") then
		local plate = targetPlate or C_NamePlate.GetNamePlateForUnit("target")
		return plate and not plate:IsForbidden() and plate or nil
	end
end

local function PlateAlpha(plate, targetPlate)
	local db = QoL.db
	if not db.nameplatesFade or (plate and plate == TargetPlate(targetPlate)) or (inCombat and not db.nameplatesFadeCombat) then
		return 1
	end
	return 1 - db.nameplatesFadeAmount / 100
end

local function SetAlphaIfChanged(frame, alpha)
	if not frame.GetAlpha or ns.Number(frame:GetAlpha(), -1) ~= alpha then
		frame:SetAlpha(alpha)
	end
end

local function SetOverlayAlpha(overlay, alpha)
	if overlay.fpAlpha ~= alpha then
		overlay.fpAlpha = alpha
		overlay:SetAlpha(alpha)
	end
end

local function FadePlate(plate, alpha)
	if CanTouchPlate(plate) then
		if ns.IsPlateHidden and ns.IsPlateHidden(plate) then
			ns.SetHiddenPlateRestoreAlpha(plate, alpha)
			return
		end
		if activeTextPlates[plate] then
			SetAlphaIfChanged(plate.UnitFrame, 0)
			local overlay = targetTextOverlays[plate]
			if overlay and overlay:IsShown() then
				SetOverlayAlpha(overlay, alpha)
			end
			return
		end
		SetAlphaIfChanged(plate.UnitFrame, alpha)
	end
end

function ns.IsTextNameplateUnitFrame(frame)
	return frame ~= nil and activeTextUnitFrames[frame] ~= nil
end

local function NotifyQuestPlates()
	local quests = ns:GetModule("Quests")
	if quests and quests.db and quests.db.questMobArrow and quests.QueueNameplateRefresh then
		quests:QueueNameplateRefresh()
	end
end

local function ClearTextPlate(plate)
	if not plate then
		return
	end
	local overlay = targetTextOverlays[plate]
	if overlay then
		overlay.fpName = nil
		if overlay:IsShown() then
			overlay:Hide()
		end
	end
	local wasActive = activeTextPlates[plate]
	activeTextPlates[plate] = nil
	if plate.UnitFrame then
		activeTextUnitFrames[plate.UnitFrame] = nil
	end
	if wasActive then
		FadePlate(plate, PlateAlpha(plate))
		if plate.UnitFrame and ns.RoleplayRepaintPlate then
			ns.RoleplayRepaintPlate(plate.UnitFrame)
		end
		NotifyQuestPlates()
	end
end

local function ClearAllTextPlates()
	local plates = {}
	for plate in pairs(activeTextPlates) do
		plates[#plates + 1] = plate
	end
	for _, plate in ipairs(plates) do
		ClearTextPlate(plate)
	end
end

local function UpdateTextPlate(plate, unit, targetPlate)
	if not QoL.db.nameplatesTargetText or not CanTouchPlate(plate) then
		ClearTextPlate(plate)
		return false
	end
	if ns.IsPlateHidden and ns.IsPlateHidden(plate) then
		ClearTextPlate(plate)
		return false
	end
	unit = PlateUnit(plate, unit)
	if not unit or not UnitExists(unit) or not MatchesTargetTextScope(unit) then
		ClearTextPlate(plate)
		return false
	end
	local wasActive = activeTextPlates[plate]
	if not IsTargetPlate(plate, unit, targetPlate) then
		activeTextPlates[plate] = true
		activeTextUnitFrames[plate.UnitFrame] = plate
		SetAlphaIfChanged(plate.UnitFrame, 0)
		local overlay = targetTextOverlays[plate]
		if overlay and overlay:IsShown() then
			overlay:Hide()
		end
		if not wasActive then
			NotifyQuestPlates()
		end
		return true
	end
	local name = ns.RoleplayUnitLabel(unit) or UnitName(unit)
	if not name or ns.Secret(name) or name == "" then
		ClearTextPlate(plate)
		return false
	end
	activeTextPlates[plate] = true
	activeTextUnitFrames[plate.UnitFrame] = plate
	SetAlphaIfChanged(plate.UnitFrame, 0)
	local overlay = GetTargetTextOverlay(plate)
	TargetTextFont(overlay.Text)
	local r, g, b = TargetTextColor(unit)
	if overlay.fpR ~= r or overlay.fpG ~= g or overlay.fpB ~= b then
		overlay.fpR, overlay.fpG, overlay.fpB = r, g, b
		overlay.Text:SetTextColor(r, g, b)
	end
	if overlay.fpName ~= name then
		overlay.fpName = name
		overlay.Text:SetText(name)
	end
	SetOverlayAlpha(overlay, PlateAlpha(plate, targetPlate))
	if not overlay:IsShown() then
		overlay:Show()
	end
	if not wasActive then
		NotifyQuestPlates()
	end
	return true
end

-- A speech bubble restored the plate's bar: show it as text again.
function ns.OnHiddenPlateRestored(plate)
	if QoL.db.nameplatesTargetText then
		UpdateTextPlate(plate)
	end
end

local function UpdateAllTextPlates(targetPlate)
	if not QoL.db.nameplatesTargetText then
		ClearAllTextPlates()
		return
	end
	if targetPlate == nil then
		targetPlate = CurrentTargetPlate()
	end
	local seen = {}
	for _, plate in ipairs(C_NamePlate and C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates() or {}) do
		seen[plate] = true
		UpdateTextPlate(plate, nil, targetPlate)
	end
	if targetPlate and targetPlate ~= NO_TARGET_PLATE and not seen[targetPlate] then
		seen[targetPlate] = true
		UpdateTextPlate(targetPlate, "target", targetPlate)
	end
	local stale = {}
	for plate in pairs(activeTextPlates) do
		if not seen[plate] then
			stale[#stale + 1] = plate
		end
	end
	for _, plate in ipairs(stale) do
		ClearTextPlate(plate)
	end
end

QoL.RefreshRoleplayTextPlates = UpdateAllTextPlates

local function FadeAllPlates(targetPlate)
	if targetPlate == nil then
		targetPlate = CurrentTargetPlate()
	end
	for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
		FadePlate(plate, PlateAlpha(plate, targetPlate))
	end
end

local function OnPlateAdded(_, _, unit)
	-- Blizzard's settings preview also runs OnNamePlateAdded with a script token.
	if ns.Secret(unit) or type(unit) ~= "string" or not unit:match("^nameplate%d+$") then
		return
	end
	local plate = C_NamePlate.GetNamePlateForUnit(unit)
	if QoL.db.nameplatesTargetText and UpdateTextPlate(plate, unit) then
		return
	end
	if QoL.db.nameplatesFade then
		FadePlate(plate, PlateAlpha(plate))
	end
end

local function OnPlateRemoved(_, _, unit)
	local plate = C_NamePlate.GetNamePlateForUnit(unit)
	if plate and activeTextPlates[plate] then
		ClearTextPlate(plate)
	end
end

local function IsFriendlyNpcTarget()
	if not UnitExists("target") then
		return false
	end
	local isPlayer = UnitIsPlayer and UnitIsPlayer("target")
	if ns.Secret(isPlayer) or isPlayer then
		return false
	end
	local friend = UnitIsFriend and UnitIsFriend("player", "target")
	if ns.Secret(friend) or not friend then
		return false
	end
	local canAttack = UnitCanAttack and UnitCanAttack("player", "target")
	return not ns.Secret(canAttack) and not canAttack
end

local function SyncTargetFriendlyNpcPlateCVar()
	local db = QoL.db
	local want = db.nameplatesTargetText and IsFriendlyNpcTarget()
	if want then
		if db.nameplatesFriendlyNpcOrig == nil and GetCVar(FRIENDLY_NPC_PLATES_CVAR) == "0" then
			db.nameplatesFriendlyNpcOrig = "0"
			ns.RunOutOfCombat(function()
				if QoL.db.nameplatesTargetText and IsFriendlyNpcTarget() and QoL.db.nameplatesFriendlyNpcOrig ~= nil then
					SetCVar(FRIENDLY_NPC_PLATES_CVAR, "1")
				end
			end)
		end
	elseif db.nameplatesFriendlyNpcOrig ~= nil then
		local orig = db.nameplatesFriendlyNpcOrig
		db.nameplatesFriendlyNpcOrig = nil
		if ns.AdoptFriendlyNpcPlateRestore and ns.AdoptFriendlyNpcPlateRestore(orig) then
			return
		end
		ns.RunOutOfCombat(function()
			if QoL.db.nameplatesFriendlyNpcOrig == nil and GetCVar(FRIENDLY_NPC_PLATES_CVAR) == "1" then
				SetCVar(FRIENDLY_NPC_PLATES_CVAR, orig)
			end
		end)
	end
end

function ns.OnFriendlyPlatesReleased()
	if QoL.db and QoL.db.nameplatesTargetText then
		SyncTargetFriendlyNpcPlateCVar()
	end
end

local function OnTargetChanged()
	local targetPlate = (QoL.db.nameplatesTargetText or QoL.db.nameplatesFade) and CurrentTargetPlate() or nil
	if QoL.db.nameplatesTargetText then
		SyncTargetFriendlyNpcPlateCVar()
		UpdateAllTextPlates(targetPlate)
	end
	if QoL.db.nameplatesFade then
		FadeAllPlates(targetPlate)
	end
end

local function OnUnitPlateUpdate(_, _, unit)
	if not QoL.db.nameplatesTargetText or type(unit) ~= "string" then
		return
	end
	if unit ~= "target" and not unit:find("^nameplate") then
		return
	end
	if C_NamePlate and C_NamePlate.GetNamePlateForUnit then
		local plate = C_NamePlate.GetNamePlateForUnit(unit)
		if plate then
			UpdateTextPlate(plate, unit)
		end
	end
end

local function EnforceTextUnitFrame(frame)
	local plate = frame and activeTextUnitFrames[frame]
	if not plate or not activeTextPlates[plate] then
		return
	end
	if frame.IsForbidden and frame:IsForbidden() then
		return
	end
	SetAlphaIfChanged(frame, 0)
end

local function SyncFriendlyPlayerNameCVars(enable)
	local db = QoL.db
	if enable then
		if db.nameplatesFriendlyOnlyOrig == nil then
			db.nameplatesFriendlyOnlyOrig = GetCVar(FRIENDLY_ONLY_NAME_CVAR)
		end
		if db.nameplatesFriendlyClassOrig == nil then
			db.nameplatesFriendlyClassOrig = GetCVar(FRIENDLY_CLASS_COLOR_CVAR)
		end
		ns.RunOutOfCombat(function()
			if not QoL.db.nameplatesTargetText then
				return
			end
			if GetCVar(FRIENDLY_ONLY_NAME_CVAR) ~= "1" then
				SetCVar(FRIENDLY_ONLY_NAME_CVAR, "1")
			end
			if GetCVar(FRIENDLY_CLASS_COLOR_CVAR) ~= "1" then
				SetCVar(FRIENDLY_CLASS_COLOR_CVAR, "1")
			end
		end)
	elseif db.nameplatesFriendlyOnlyOrig ~= nil or db.nameplatesFriendlyClassOrig ~= nil then
		ns.RunOutOfCombat(function()
			if QoL.db.nameplatesTargetText then
				return
			end
			if db.nameplatesFriendlyOnlyOrig ~= nil then
				SetCVar(FRIENDLY_ONLY_NAME_CVAR, db.nameplatesFriendlyOnlyOrig)
				db.nameplatesFriendlyOnlyOrig = nil
			end
			if db.nameplatesFriendlyClassOrig ~= nil then
				SetCVar(FRIENDLY_CLASS_COLOR_CVAR, db.nameplatesFriendlyClassOrig)
				db.nameplatesFriendlyClassOrig = nil
			end
		end)
	end
end

---------------------------------------------------------------------------
-- Combat start/end
---------------------------------------------------------------------------
local function SetEnemyPlates(show)
	if ns.SetEnemyPlatesDesired then
		ns.SetEnemyPlatesDesired(show)
		return
	end
	local want = (show == true or show == "1" or show == 1) and "1" or "0"
	if not InCombatLockdown() and GetCVar(NAMEPLATE_CVAR) ~= want then
		SetCVar(NAMEPLATE_CVAR, want)
	end
end

local function OnCombatStart()
	inCombat = true
	-- Setting the CVar makes the engine rebuild its nameplates: only when it changes.
	if QoL.db.nameplatesCombat then
		SetEnemyPlates(true)
	end
	if QoL.db.nameplatesFade then
		FadeAllPlates()
	end
end

local function OnCombatEnd()
	inCombat = false
	if QoL.db.nameplatesCombat then
		SetEnemyPlates(false)
	end
	if QoL.db.nameplatesFade then
		FadeAllPlates()
	end
end

local driverHooked = false
local centerIconHooked = false
local hiddenPlatesSubscribed = false

local function EnsureNamePlateDriverHook()
	if not driverHooked and NamePlateDriverFrame and type(NamePlateDriverFrame.OnNamePlateAdded) == "function" then
		driverHooked = true
		-- Blizzard acquires plate.UnitFrame inside NamePlateDriverFrame:OnNamePlateAdded,
		-- which may run after addon NAME_PLATE_UNIT_ADDED listeners on a plate's first appearance.
		hooksecurefunc(NamePlateDriverFrame, "OnNamePlateAdded", ns.Measured("QoL: nameplate added", function(_, unit)
			if QoL.db.nameplatesTargetText or QoL.db.nameplatesFade then
				OnPlateAdded(nil, "NAME_PLATE_UNIT_ADDED", unit)
			end
		end))
	end
	if not centerIconHooked and type(_G.CompactUnitFrame_UpdateCenterStatusIcon) == "function" then
		centerIconHooked = true
		-- CompactUnitFrame_UpdateInRange calls CompactUnitFrame_UpdateCenterStatusIcon for grouped friendly
		-- players and resets UnitFrame alpha; keep text-mode UnitFrames hidden.
		hooksecurefunc("CompactUnitFrame_UpdateCenterStatusIcon", ns.Measured("QoL: nameplate keep hidden", EnforceTextUnitFrame))
	end
	if not hiddenPlatesSubscribed and ns.OnHiddenPlatesChanged then
		hiddenPlatesSubscribed = true
		ns.OnHiddenPlatesChanged(function()
			if QoL.db and QoL.db.nameplatesTargetText then
				UpdateAllTextPlates()
			end
		end)
	end
end

function QoL:UpdateNameplates()
	local db = self.db
	inCombat = InCombatLockdown()
	local combatEvents = db.nameplatesCombat or db.nameplatesFade
	local plateEvents = db.nameplatesFade or db.nameplatesTargetText
	if plateEvents then
		EnsureNamePlateDriverHook()
	end
	self:ToggleEvent("PLAYER_REGEN_DISABLED", combatEvents, OnCombatStart)
	self:ToggleEvent("PLAYER_REGEN_ENABLED", combatEvents, OnCombatEnd)
	self:ToggleEvent("NAME_PLATE_UNIT_ADDED", plateEvents, OnPlateAdded)
	self:ToggleEvent("NAME_PLATE_UNIT_REMOVED", db.nameplatesTargetText, OnPlateRemoved)
	self:ToggleEvent("PLAYER_TARGET_CHANGED", plateEvents, OnTargetChanged)
	self:ToggleEvent("UNIT_FACTION", db.nameplatesTargetText, OnUnitPlateUpdate)
	self:ToggleEvent("UNIT_NAME_UPDATE", db.nameplatesTargetText, OnUnitPlateUpdate)
	SyncFriendlyPlayerNameCVars(db.nameplatesTargetText)
	SyncTargetFriendlyNpcPlateCVar()
	UpdateAllTextPlates()
	FadeAllPlates()
	if db.nameplatesCombat then
		if db.nameplatesOriginal == nil then
			db.nameplatesOriginal = ns.GetDesiredEnemyPlates and ns.GetDesiredEnemyPlates() or GetCVar(NAMEPLATE_CVAR)
		end
		if not InCombatLockdown() then
			SetEnemyPlates(false)
		end
	elseif db.nameplatesOriginal ~= nil then
		ns.RunOutOfCombat(function()
			if db.nameplatesOriginal ~= nil then
				SetEnemyPlates(db.nameplatesOriginal)
				db.nameplatesOriginal = nil
			end
		end)
	end
end

-- For the QoL*.lua files loaded after this one.
ns:RegisterEvent("PLAYER_LOGOUT", "QoL: friendly NPC target plate", function()
	local db = QoL.db
	if db and db.nameplatesFriendlyNpcOrig ~= nil then
		local orig = db.nameplatesFriendlyNpcOrig
		db.nameplatesFriendlyNpcOrig = nil
		if GetCVar(FRIENDLY_NPC_PLATES_CVAR) == "1" then
			SetCVar(FRIENDLY_NPC_PLATES_CVAR, orig)
		end
	end
end)

P.EnsureNamePlateDriverHook = EnsureNamePlateDriverHook
