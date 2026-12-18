-- Widgets: Art of the players' chat bubbles (dark rounded box, light border, tail):
local _, ns = ...

---------------------------------------------------------------------------
-- Art of the players' chat bubbles (dark rounded box, light border, tail):
-- a nine-slice frame around `frame`, `inset` pixels outside it, drawn under
-- the frame's own texts. Returns art, tail (nil when the client lacks the art).
---------------------------------------------------------------------------
function ns.CreateBubbleArt(frame, inset, tailOffsetX, tint)
	local layout = NineSliceLayouts and NineSliceLayouts.ChatBubble
	if not layout then
		return nil
	end
	local art = CreateFrame("Frame", nil, frame, "NineSliceCodeTemplate")
	art:SetPoint("TOPLEFT", -inset, inset)
	art:SetPoint("BOTTOMRIGHT", inset, -inset)
	art:SetFrameLevel(math.max(frame:GetFrameLevel() - 1, 0))
	if not pcall(NineSliceUtil.ApplyLayout, art, layout) then
		art:Hide()
		return nil
	end
	local tail = art:CreateTexture(nil, "ARTWORK", nil, 7)
	if pcall(tail.SetAtlas, tail, "ChatBubble-Tail", true) then
		tail:SetPoint("TOP", frame, "BOTTOM", tailOffsetX or -10, -inset + 3)
	else
		tail = nil
	end
	-- Tinted (the border of the dialog bubble in bronze): every piece but the dark centre, and the tail.
	if tint then
		for _, region in ipairs({ art:GetRegions() }) do
			if region ~= art.Center and region.SetVertexColor then
				region:SetVertexColor(tint[1], tint[2], tint[3], 1)
			end
		end
		if tail then
			tail:SetVertexColor(tint[1], tint[2], tint[3], 1)
		end
	end
	return art, tail
end

-- Capture the speaker at the start of the interaction. Some dialogs have no
-- "npc" token, so the caller can use the interaction target at opening time.
function ns.NpcBubbleGUID(useTarget, interactionUnit)
	local unit = interactionUnit or "npc"
	if useTarget and not UnitExists(unit) then
		unit = UnitExists("softinteract") and "softinteract" or "target"
	end
	local guid = UnitGUID(unit)
	if type(guid) == "string" and not ns.Secret(guid) and guid ~= "" and not guid:find("^Player%-") then
		return guid
	end
end

local plateTokens = {}
for index = 1, 100 do
	plateTokens[index] = "nameplate" .. index
end

local function PlateForGUID(unit, guid, removed)
	if unit and not removed[unit] and UnitExists(unit) then
		local currentGUID = UnitGUID(unit)
		if not ns.Secret(currentGUID) and currentGUID == guid then
			local plate = C_NamePlate.GetNamePlateForUnit(unit)
			if plate and not plate:IsForbidden() then
				return plate, unit
			end
		end
	end
end

-- Use the actual nameplate token, since interaction and target aliases can
-- change, and the fields on a recycled frame can still belong to its old unit.
function ns.NpcBubbleNameplate(guid, previousUnit, removed)
	if not guid then
		return
	end
	local plate, unit = PlateForGUID(previousUnit, guid, removed)
	if plate then
		return plate, unit
	end
	for _, token in ipairs(plateTokens) do
		if token ~= previousUnit then
			plate, unit = PlateForGUID(token, guid, removed)
			if plate then
				return plate, unit
			end
		end
	end
end

---------------------------------------------------------------------------
-- Managed hidden nameplates:
-- 1. Friendly NPC nameplates, switched on only while a bubble needs one to
--    hang on (the NPC the player talks to has no plate otherwise) and restored
--    after.
-- 2. Enemy nameplates, switched on in the background with click-through hit
--    insets when a module (such as Quests' quest-mob arrow) wants markers on
--    enemies while the player plays with enemy nameplates turned off.
-- Temporarily enabled plates and explicitly hidden bubble anchor plates stay
-- invisible (UnitFrame alpha 0) so only the attached overlay shows.
---------------------------------------------------------------------------
-- Friendly NPC plates alone can still disappear when the NPC stops being the target.
local platesRestore, platesOwners, enemyPlatesOwners = {}, {}, {}
local enemyHitTestRestore
local settingCVars = false
local driverHooked = false
local deferredSyncPending = false
local deferredSyncQueued = false
local hiddenPlatesCallbacks = {}
local bubblePlates = {}     -- owner -> { plate = plate, hide = bool }
local hiddenByPlate = {}    -- plate -> { frame = unitFrame, alpha = number, highlight = tex, highlightAlpha = number, unit = string }
local hiddenUnitFrames = {} -- unitFrame -> plate
local hiddenByUnit = {}     -- unit -> plate

local CLICK_THROUGH_INSET = 10000

local function NotifyHiddenPlatesChanged()
	for i = 1, #hiddenPlatesCallbacks do
		hiddenPlatesCallbacks[i]()
	end
end

function ns.OnHiddenPlatesChanged(callback)
	if type(callback) == "function" then
		hiddenPlatesCallbacks[#hiddenPlatesCallbacks + 1] = callback
	end
end

local function SetManagedCVar(cvar, value)
	settingCVars = true
	SetCVar(cvar, value)
	settingCVars = false
end

local function ApplyEnemyClickThrough(enable)
	local mgr = _G.C_NamePlateManager
	local plateType = Enum and Enum.NamePlateType and Enum.NamePlateType.Enemy
	if not mgr or not plateType or not mgr.SetNamePlateHitTestInsets then
		return
	end
	if enable then
		if enemyHitTestRestore then
			return
		end
		if mgr.GetNamePlateHitTestInsets then
			local l, r, t, b = mgr.GetNamePlateHitTestInsets(plateType)
			enemyHitTestRestore = { ns.Number(l, 0), ns.Number(r, 0), ns.Number(t, 0), ns.Number(b, 0) }
		else
			enemyHitTestRestore = { 0, 0, 0, 0 }
		end
		mgr.SetNamePlateHitTestInsets(plateType, CLICK_THROUGH_INSET, CLICK_THROUGH_INSET, CLICK_THROUGH_INSET, CLICK_THROUGH_INSET)
	elseif enemyHitTestRestore then
		local l, r, t, b = enemyHitTestRestore[1], enemyHitTestRestore[2], enemyHitTestRestore[3], enemyHitTestRestore[4]
		enemyHitTestRestore = nil
		mgr.SetNamePlateHitTestInsets(plateType, l, r, t, b)
	end
end

local function CanTouchFrame(frame)
	return frame ~= nil and (not frame.IsForbidden or not frame:IsForbidden())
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

local function IsFriendlyNpcUnit(unit)
	if type(unit) ~= "string" or not UnitExists(unit) then
		return false
	end
	local friend = UnitIsFriend and UnitIsFriend("player", unit)
	if ns.Secret(friend) or not friend then
		return false
	end
	local isPlayer = UnitIsPlayer and UnitIsPlayer(unit)
	if ns.Secret(isPlayer) or isPlayer then
		return false
	end
	local canAttack = UnitCanAttack and UnitCanAttack("player", unit)
	if ns.Secret(canAttack) or canAttack then
		return false
	end
	return true
end

local function IsEnemyPlateUnit(unit)
	if type(unit) ~= "string" or not UnitExists(unit) then
		return false
	end
	local canAttack = UnitCanAttack and UnitCanAttack("player", unit)
	if ns.Secret(canAttack) or not canAttack then
		return false
	end
	return true
end

local function RestoreHiddenPlate(plate)
	local info = plate and hiddenByPlate[plate]
	if not info then
		return
	end
	hiddenByPlate[plate] = nil
	if info.unit and hiddenByUnit[info.unit] == plate then
		hiddenByUnit[info.unit] = nil
	end
	if info.frame and hiddenUnitFrames[info.frame] == plate then
		hiddenUnitFrames[info.frame] = nil
	end
	if CanTouchFrame(info.frame) then
		info.frame:SetAlpha(info.alpha or 1)
	end
	if CanTouchFrame(info.highlight) and info.highlight.SetAlpha then
		info.highlight:SetAlpha(info.highlightAlpha or 0.25)
	end
	-- Plain-text nameplates (QoL) take the plate back over.
	if ns.OnHiddenPlateRestored then
		ns.OnHiddenPlateRestored(plate)
	end
end

local function RestoreAllHiddenPlates()
	local plates = {}
	for plate in pairs(hiddenByPlate) do
		plates[#plates + 1] = plate
	end
	for _, plate in ipairs(plates) do
		RestoreHiddenPlate(plate)
	end
end

local function ApplyHiddenPlate(plate, unit)
	if not CanTouchFrame(plate) then
		return
	end
	local frame = plate.UnitFrame
	if not CanTouchFrame(frame) then
		return
	end
	local info = hiddenByPlate[plate]
	if info and info.frame ~= frame then
		RestoreHiddenPlate(plate)
		info = nil
	end
	if not info then
		local highlight = frame.selectionHighlight
		local hasHighlight = CanTouchFrame(highlight) and highlight.SetAlpha ~= nil
		local isTextFrame = ns.IsTextNameplateUnitFrame and ns.IsTextNameplateUnitFrame(frame)
		info = {
			frame = frame,
			alpha = isTextFrame and 1 or ns.Number(frame.GetAlpha and frame:GetAlpha(), 1),
			highlight = hasHighlight and highlight or nil,
			highlightAlpha = hasHighlight and highlight.GetAlpha and ns.Number(highlight:GetAlpha(), 0.25) or nil,
		}
		hiddenByPlate[plate] = info
		hiddenUnitFrames[frame] = plate
	end
	if unit and info.unit ~= unit then
		if info.unit and hiddenByUnit[info.unit] == plate then
			hiddenByUnit[info.unit] = nil
		end
		info.unit = unit
		hiddenByUnit[unit] = plate
	end
	frame:SetAlpha(0)
	if CanTouchFrame(info.highlight) then
		info.highlight:SetAlpha(0)
	end
end

local function BubblePlateAction(plate)
	local keepVisible = false
	for _, entry in pairs(bubblePlates) do
		if entry.plate == plate then
			if entry.hide then
				return true
			end
			keepVisible = true
		end
	end
	if keepVisible then
		return false
	end
	return nil
end

local function ShouldHidePlate(plate, unit)
	local explicit = BubblePlateAction(plate)
	if explicit ~= nil then
		return explicit
	end
	if not next(platesRestore) then
		return false
	end
	unit = PlateUnit(plate, unit)
	if platesRestore.nameplateShowEnemies ~= nil and IsEnemyPlateUnit(unit) then
		return true
	end
	if not IsFriendlyNpcUnit(unit) then
		return false
	end
	if platesRestore.nameplateShowFriendlyNpcs ~= nil then
		return true
	end
	if platesRestore.nameplateShowAll ~= nil then
		local isTarget = UnitIsUnit and UnitIsUnit(unit, "target")
		return ns.Secret(isTarget) or not isTarget
	end
	return false
end

local function SyncPlate(plate, unit)
	if not plate then
		return
	end
	if ShouldHidePlate(plate, unit) then
		ApplyHiddenPlate(plate, PlateUnit(plate, unit))
	else
		RestoreHiddenPlate(plate)
	end
end

local function SyncAllHiddenPlates()
	local seen = {}
	for _, plate in ipairs(C_NamePlate and C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates() or {}) do
		if CanTouchFrame(plate) then
			seen[plate] = true
			SyncPlate(plate)
		end
	end
	for _, entry in pairs(bubblePlates) do
		local plate = entry.plate
		if plate and not seen[plate] then
			seen[plate] = true
			SyncPlate(plate)
		end
	end
	local stale = {}
	for plate in pairs(hiddenByPlate) do
		if not seen[plate] then
			stale[#stale + 1] = plate
		end
	end
	for _, plate in ipairs(stale) do
		SyncPlate(plate)
	end
end

function ns.IsPlateHidden(plate)
	if not plate then
		return false
	end
	if hiddenByPlate[plate] ~= nil then
		return true
	end
	return plate.UnitFrame ~= nil and hiddenUnitFrames[plate.UnitFrame] ~= nil
end

function ns.AreEnemyPlatesHidden()
	return platesRestore.nameplateShowEnemies ~= nil
end

function ns.SetHiddenPlateRestoreAlpha(plate, alpha)
	local info = plate and hiddenByPlate[plate]
	if info and type(alpha) == "number" and not ns.Secret(alpha) then
		info.alpha = alpha
	end
end

local function EnsureDriverHook()
	if driverHooked or not NamePlateDriverFrame or type(NamePlateDriverFrame.OnNamePlateAdded) ~= "function" then
		return
	end
	driverHooked = true
	-- Blizzard acquires plate.UnitFrame inside NamePlateDriverFrame:OnNamePlateAdded,
	-- which may run after addon NAME_PLATE_UNIT_ADDED listeners on a plate's first appearance.
	hooksecurefunc(NamePlateDriverFrame, "OnNamePlateAdded", ns.Measured("NPC bubble nameplates: plate added", function(_, unit)
		if (not next(platesRestore) and not next(bubblePlates)) or ns.Secret(unit) or type(unit) ~= "string" or not unit:match("^nameplate%d+$") then
			return
		end
		local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
		if plate then
			SyncPlate(plate, unit)
		end
	end))
end

function ns.SetBubblePlate(plate, owner, hide)
	EnsureDriverHook()
	local previous = bubblePlates[owner]
	local oldPlate = previous and previous.plate
	if plate then
		bubblePlates[owner] = { plate = plate, hide = hide and true or false }
	else
		bubblePlates[owner] = nil
	end
	if oldPlate and oldPlate ~= plate then
		SyncPlate(oldPlate)
	end
	if plate then
		SyncPlate(plate)
	end
end

local function EnforceHiddenUnitFrame(frame)
	local plate = frame and hiddenUnitFrames[frame]
	if not plate then
		return
	end
	local info = hiddenByPlate[plate]
	if not info or info.frame ~= frame then
		hiddenUnitFrames[frame] = nil
		return
	end
	if CanTouchFrame(frame) then
		frame:SetAlpha(0)
	end
	if CanTouchFrame(info.highlight) then
		info.highlight:SetAlpha(0)
	end
end

ns.EnforceHiddenUnitFrame = EnforceHiddenUnitFrame

if type(_G.CompactUnitFrame_UpdateCenterStatusIcon) == "function" then
	hooksecurefunc("CompactUnitFrame_UpdateCenterStatusIcon", ns.Measured("NPC bubble nameplates: keep hidden", EnforceHiddenUnitFrame))
end

local function EnsureCVarEnabled(cvar)
	local value = GetCVar(cvar)
	if value and value ~= "1" then
		platesRestore[cvar] = platesRestore[cvar] or value
		SetManagedCVar(cvar, "1")
	end
end

local function RestoreCVar(cvar)
	local value = platesRestore[cvar]
	platesRestore[cvar] = nil
	if value and GetCVar(cvar) == "1" then
		SetManagedCVar(cvar, value)
	end
end

local function SyncManagedPlates()
	deferredSyncPending = false
	EnsureDriverHook()
	local needFriendly = next(platesOwners) ~= nil
	local needEnemy = next(enemyPlatesOwners) ~= nil
	local restoredFriendly = false
	if needFriendly then
		EnsureCVarEnabled("nameplateShowFriendlyNpcs")
	else
		restoredFriendly = platesRestore.nameplateShowFriendlyNpcs ~= nil
		RestoreCVar("nameplateShowFriendlyNpcs")
	end
	if needEnemy then
		EnsureCVarEnabled("nameplateShowEnemies")
	else
		RestoreCVar("nameplateShowEnemies")
	end
	if needFriendly or (needEnemy and platesRestore.nameplateShowEnemies ~= nil) then
		EnsureCVarEnabled("nameplateShowAll")
	else
		RestoreCVar("nameplateShowAll")
	end
	ApplyEnemyClickThrough(platesRestore.nameplateShowEnemies ~= nil)
	SyncAllHiddenPlates()
	NotifyHiddenPlatesChanged()
	if restoredFriendly and ns.OnFriendlyPlatesReleased then
		ns.OnFriendlyPlatesReleased()
	end
end

local function RunDeferredSync()
	deferredSyncQueued = false
	if deferredSyncPending and not InCombatLockdown() then
		SyncManagedPlates()
	end
end

local function ScheduleDeferredSync()
	if not deferredSyncPending or deferredSyncQueued then
		return
	end
	deferredSyncQueued = true
	ns.After("Managed hidden nameplates: sync", 0, RunDeferredSync)
end

-- Effective user-desired value of nameplateShowEnemies, ignoring temporary hidden-plate override.
function ns.GetDesiredEnemyPlates()
	return platesRestore.nameplateShowEnemies or GetCVar("nameplateShowEnemies")
end

-- Sets whether enemy nameplates should be visible ("1"/true) or hidden ("0"/false) without
-- triggering the V-key CVAR_UPDATE toggle heuristic (used by QoL's combat-only nameplates).
function ns.SetEnemyPlatesDesired(show)
	if show == nil then
		return
	end
	local want = show == true or show == "1" or show == 1
	if not want then
		if next(enemyPlatesOwners) ~= nil then
			platesRestore.nameplateShowEnemies = platesRestore.nameplateShowEnemies or "0"
			if InCombatLockdown() then
				SyncAllHiddenPlates()
				NotifyHiddenPlatesChanged()
				ns.RunOutOfCombat(SyncManagedPlates)
			else
				SyncManagedPlates()
			end
		elseif not InCombatLockdown() then
			if GetCVar("nameplateShowEnemies") ~= "0" then
				SetManagedCVar("nameplateShowEnemies", "0")
			end
		else
			ns.RunOutOfCombat(function()
				if next(enemyPlatesOwners) ~= nil then
					platesRestore.nameplateShowEnemies = platesRestore.nameplateShowEnemies or "0"
					SyncManagedPlates()
				elseif GetCVar("nameplateShowEnemies") ~= "0" then
					SetManagedCVar("nameplateShowEnemies", "0")
				end
			end)
		end
		return
	end
	if platesRestore.nameplateShowEnemies ~= nil then
		platesRestore.nameplateShowEnemies = nil
		if InCombatLockdown() then
			SyncAllHiddenPlates()
			NotifyHiddenPlatesChanged()
			deferredSyncPending = true
			ns.RunOutOfCombat(ScheduleDeferredSync)
		else
			SyncManagedPlates()
		end
	elseif not InCombatLockdown() and GetCVar("nameplateShowEnemies") ~= "1" then
		SetManagedCVar("nameplateShowEnemies", "1")
	end
end

-- Hands a temporarily enabled nameplateShowFriendlyNpcs restore value over to
-- an active bubble owner so deselecting the target does not break bubble anchors.
function ns.AdoptFriendlyNpcPlateRestore(value)
	if next(platesOwners) == nil then
		return false
	end
	platesRestore.nameplateShowFriendlyNpcs = platesRestore.nameplateShowFriendlyNpcs or value
	return true
end

-- Dialog and SpeechBubbles can overlap while Blizzard changes windows.
function ns.ShowFriendlyPlates(on, owner)
	local needed = on and true or nil
	if platesOwners[owner] ~= needed then
		platesOwners[owner] = needed
		ns.RunOutOfCombat(SyncManagedPlates)
	end
end

-- Keeps enemy nameplates active in the background (transparent and click-through)
-- when the player has enemy nameplates disabled, so quest markers can anchor to them.
function ns.ShowHiddenEnemyPlates(on, owner)
	local needed = on and true or nil
	if enemyPlatesOwners[owner] ~= needed then
		enemyPlatesOwners[owner] = needed
		ns.RunOutOfCombat(SyncManagedPlates)
	end
end

ns:RegisterEvent("NAME_PLATE_UNIT_ADDED", "NPC bubble nameplates", function(_, _, unit)
	if not next(platesRestore) and not next(bubblePlates) then
		return
	end
	local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
	if plate then
		SyncPlate(plate, unit)
	end
end)

ns:RegisterEvent("NAME_PLATE_UNIT_REMOVED", "NPC bubble nameplates", function(_, _, unit)
	if not next(hiddenByPlate) then
		return
	end
	local plate = hiddenByUnit[unit] or (C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit))
	if plate then
		RestoreHiddenPlate(plate)
	end
end)

ns:RegisterEvent("PLAYER_TARGET_CHANGED", "NPC bubble nameplates", function()
	if next(platesRestore) and platesRestore.nameplateShowFriendlyNpcs == nil and platesRestore.nameplateShowAll ~= nil then
		SyncAllHiddenPlates()
	end
end)

ns:RegisterEvent("CVAR_UPDATE", "Managed hidden nameplates", function(_, _, cvar, value)
	if settingCVars or cvar ~= "nameplateShowEnemies" or not next(enemyPlatesOwners) then
		return
	end
	if value == "0" then
		if platesRestore.nameplateShowEnemies ~= nil then
			platesRestore.nameplateShowEnemies = nil
			ns.RunOutOfCombat(function()
				if not next(platesOwners) then
					RestoreCVar("nameplateShowAll")
				end
				ApplyEnemyClickThrough(false)
				SetManagedCVar("nameplateShowEnemies", "1")
				SyncAllHiddenPlates()
				NotifyHiddenPlatesChanged()
			end)
		else
			ns.RunOutOfCombat(SyncManagedPlates)
		end
	end
end)

ns:RegisterEvent("PLAYER_LOGOUT", "NPC bubble nameplates", function()
	wipe(platesOwners)
	wipe(enemyPlatesOwners)
	wipe(bubblePlates)
	SyncManagedPlates()
	RestoreAllHiddenPlates()
end)

---------------------------------------------------------------------------
-- Crisp pixel border with slightly rounded (stepped) corners
---------------------------------------------------------------------------
local BorderMixin = {}

local function LayoutBorder(border, size)
	local top, bottom, left, right, tl, tr, bl, br = unpack(border.parts)
	local half = size / 2
	local anchor = border.anchor
	for _, part in ipairs(border.parts) do
		part:ClearAllPoints()
	end
	top:SetPoint("TOPLEFT", anchor, "TOPLEFT", size, 0)
	top:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", -size, 0)
	top:SetHeight(size)
	bottom:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", size, 0)
	bottom:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -size, 0)
	bottom:SetHeight(size)
	left:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, -size)
	left:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0, size)
	left:SetWidth(size)
	right:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", 0, -size)
	right:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 0, size)
	right:SetWidth(size)
	-- Corner pieces moved half a line inwards close the gap diagonally.
	tl:SetPoint("TOPLEFT", anchor, "TOPLEFT", half, -half)
	tr:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", -half, -half)
	bl:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", half, half)
	br:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -half, half)
	for i = 5, 8 do
		border.parts[i]:SetSize(size, size)
	end
end

-- Shows the border in the given colour, exactly `pixels` screen pixels wide.
function BorderMixin:ShowColor(r, g, b, a)
	local size = PixelUtil.GetNearestPixelSize(self.pixels, self.anchor:GetEffectiveScale(), self.pixels)
	if self.size ~= size then
		self.size = size
		LayoutBorder(self, size)
	end
	for _, part in ipairs(self.parts) do
		part:SetVertexColor(r, g, b, type(a) == "number" and a or 1)
		part:Show()
	end
end

function BorderMixin:Hide()
	for _, part in ipairs(self.parts) do
		part:Hide()
	end
end

-- owner: frame that gets the textures; anchor: region the border follows.
function ns.CreatePixelBorder(owner, anchor, pixels, layer, subLevel)
	local border = Mixin({ anchor = anchor or owner, pixels = pixels or 2, parts = {} }, BorderMixin)
	for i = 1, 8 do
		local part = owner:CreateTexture(nil, layer or "OVERLAY", nil, subLevel or 7)
		part:SetColorTexture(1, 1, 1)
		part:Hide()
		border.parts[i] = part
	end
	return border
end

---------------------------------------------------------------------------
-- Action button art (rounded icon mask + frame) for any icon
---------------------------------------------------------------------------
-- Blizzard's art is drawn for 45 px icons: frame 46x45 (bar) or 51x51
-- (standalone "AddRow" variant), both anchored at the icon's top left.
local FRAME_STYLES = {
	bar = { atlas = "UI-HUD-ActionBar-IconFrame", width = 46 / 45, height = 1 },
	-- Blizzard anchors this art at the top left too; its shadow lies bottom right.
	standalone = { atlas = "UI-HUD-ActionBar-IconFrame-AddRow", width = 51 / 45, height = 51 / 45 },
}
local MASK_ATLAS = "UI-HUD-ActionBar-IconFrame-Mask"
local maskRatio

local function MaskRatio()
	if not maskRatio then
		local info = C_Texture.GetAtlasInfo(MASK_ATLAS)
		maskRatio = info and info.width and info.width > 0 and info.width / 45 or 1.5
	end
	return maskRatio
end

local actionFrames = setmetatable({}, { __mode = "k" })

-- Resizes mask and frame to the current icon size (and style).
function ns.SizeActionFrame(owner, style)
	local art = actionFrames[owner]
	if not art then
		return
	end
	local data = FRAME_STYLES[style or art.style] or FRAME_STYLES.bar
	art.style = style or art.style
	local width, height = art.icon:GetSize()
	-- During some layout passes the client reports protected sizes; keep the
	-- previous sizing then (the mask is only attached once it has a size).
	if ns.Secret(width) or ns.Secret(height) or not width or width <= 0 then
		return
	end
	art.mask:SetSize(width * MaskRatio(), height * MaskRatio())
	if not art.masked then
		art.masked = true
		art.icon:AddMaskTexture(art.mask)
	end
	art.frame:SetAtlas(data.atlas)
	art.frame:ClearAllPoints()
	art.frame:SetSize(width * data.width, height * data.height)
	if data.centered then
		art.frame:SetPoint("CENTER", art.icon, "CENTER")
	else
		art.frame:SetPoint("TOPLEFT", art.icon, "TOPLEFT")
	end
end

-- subLevel: draw level of the frame within OVERLAY (default -1, below the
-- owner's own overlays).
function ns.ApplyActionFrame(owner, icon, style, subLevel)
	if actionFrames[owner] or not icon then
		return actionFrames[owner]
	end
	local mask = owner:CreateMaskTexture()
	mask:SetAtlas(MASK_ATLAS)
	mask:SetPoint("CENTER", icon, "CENTER")
	local frame = owner:CreateTexture(nil, "OVERLAY", nil, subLevel or -1)
	actionFrames[owner] = { icon = icon, mask = mask, frame = frame, style = style or "bar" }
	ns.SizeActionFrame(owner)
	return actionFrames[owner]
end

-- Tints the frame (item quality); nil gives the neutral frame back. A coloured frame is drawn
-- desaturated first so the colour is not dulled by the metal of the art.
function ns.SetActionFrameColor(owner, r, g, b)
	local art = actionFrames[owner]
	if not art then return end
	art.frame:SetDesaturated(r ~= nil)
	art.frame:SetVertexColor(r or 1, g or 1, b or 1)
end

-- Lets an optional visual style be switched off again without discarding the
-- reusable art or leaving its rounded mask on the icon.
function ns.SetActionFrameEnabled(owner, enabled)
	local art = actionFrames[owner]
	if not art then return end
	if enabled then
		if not art.masked then
			art.masked = true
			art.icon:AddMaskTexture(art.mask)
		end
		ns.SizeActionFrame(owner)
		art.frame:Show()
	else
		if art.masked then
			art.icon:RemoveMaskTexture(art.mask)
			art.masked = false
		end
		art.frame:Hide()
	end
end
