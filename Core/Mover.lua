-- Window mover (Alt + drag, Ctrl + mouse wheel to scale, right-click the title
-- bar to lock), movable ForeverPlus displays, and Edit Mode integration for
-- frames created by ForeverPlus.
local _, ns = ...
local P = {} -- shared with the Mover*.lua files after this one in ForeverPlus.toc
ns.MoverPrivate = P
local L = ns.L

local Mover = ns:NewModule("Mover", {
	title = L.MOVER_TITLE,
	order = 100,
	defaults = {
		enabled = true,
		multiWindow = true,
		centerButton = true,
		actionBarToggles = true,
	},
})

local MIN_SCALE, MAX_SCALE, SCALE_STEP = 0.5, 2.0, 0.05

-- Frames positioned elsewhere, including the dialog bubble on a restricted NPC nameplate.
local blocked = {
	UIParent = true,
	WorldFrame = true,
	GameTooltip = true,
	ItemRefTooltip = true,
	ForeverPlusDialogBubble = true,
}

local hooked = {}    -- frames with an OnShow re-apply hook
local startLeft, startTop
local pending = {}   -- frames to re-apply after combat
local displays = {}  -- ForeverPlus displays (coordinates, FPS/MS, …)
local displayOf = {} -- display frame -> entry
local movingKey

-- Everything starts locked; right-click unlocks single elements and
-- one switch locks everything again.
local function IsLocked(key)
	return ns.db.lockAll or not ns.db.unlocked[key]
end


-- A clear sound on the Master channel (the quiet checkbox click was easy to miss): a lock snapping
-- shut when locking, an opening sound when unlocking. Also for the switch "lock everything".
local function PlayLockSound(locked)
	if not (ns.db.lockSound and SOUNDKIT) then
		return
	end
	local kit = locked and (SOUNDKIT.UI_PROFESSION_SPEC_PIP_LOCKIN or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
		or (SOUNDKIT.IG_CHARACTER_INFO_OPEN or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	PlaySound(kit, "Master")
end

local function ToggleLock(key)
	if ns.db.lockAll then
		ns.Print(L.LOCK_ALL_ACTIVE)
		return
	end
	local locked = not IsLocked(key)
	ns.db.unlocked[key] = not locked or nil
	if ns.db.lockMessage then
		ns.Print(locked and L.DISPLAY_LOCKED or L.DISPLAY_UNLOCKED)
	end
	PlayLockSound(locked)
	P.RefreshDisplays()
	if Mover.UpdateCatcher then
		Mover.UpdateCatcher()
	end
end

local function IsChatFrame(name)
	return name:find("^ChatFrame") or name:find("^GeneralDockManager")
end

-- Walks from the region under the cursor up to the top level window.
local function FindWindow(region)
	local frame = region
	while frame do
		if frame:IsForbidden() then
			return
		end
		if not frame.GetParent then
			return
		end
		-- Edit Mode systems and managed frames (their container is the top level window).
		if frame.system or frame.isManagedFrame or frame.fpEditFrame then
			return
		end
		local parent = frame:GetParent()
		if not parent or parent == UIParent then
			break
		end
		frame = parent
	end
	if not frame or not frame.IsObjectType or not frame:IsObjectType("Frame") then
		return
	end
	local name = frame:GetName()
	if not name or blocked[name] or IsChatFrame(name) then
		return
	end
	if InCombatLockdown() and frame:IsProtected() then
		return
	end
	return frame
end

local function FindDisplay(region)
	local frame = region
	while frame do
		if displayOf[frame] then
			return displayOf[frame]
		end
		if frame:IsForbidden() or not frame.GetParent then
			return
		end
		frame = frame:GetParent()
	end
end

-- Movable element under the cursor: frame and the key of its saved position.
local function FindTarget(region)
	if not region then
		return
	end
	local entry = FindDisplay(region)
	if entry then
		return entry.frame, entry.key
	end
	local frame = FindWindow(region)
	if frame then
		return frame, frame:GetName()
	end
end

-- Saved points: the offset to the nearest corner, edge or centre of the
-- frame it belongs to, so another resolution or UI scale does not shift it.
-- Older entries without a point were saved from the bottom left corner.
local function SetSavedPoint(frame, relativeTo, data)
	local point = data.point or "TOPLEFT"
	frame:SetPoint(point, relativeTo, data.point or "BOTTOMLEFT", data.x, data.y)
end

local function PointPosition(region, point)
	local x = point:find("LEFT") and region:GetLeft() or point:find("RIGHT") and region:GetRight() or select(1, region:GetCenter())
	local y = point:find("TOP") and region:GetTop() or point:find("BOTTOM") and region:GetBottom() or select(2, region:GetCenter())
	return x, y
end

-- Point and offset (in the frame's own units) for the frame's current place.
local function NearestPoint(frame, relativeTo)
	local left, right = relativeTo:GetLeft(), relativeTo:GetRight()
	local bottom, top = relativeTo:GetBottom(), relativeTo:GetTop()
	local centerX, centerY = frame:GetCenter()
	if not (left and right and bottom and top and centerX and centerY) then
		return
	end
	local scale = frame:GetEffectiveScale() / relativeTo:GetEffectiveScale()
	centerX, centerY = centerX * scale, centerY * scale
	local width, height = right - left, top - bottom
	local horizontal = centerX < left + width / 3 and "LEFT" or centerX > right - width / 3 and "RIGHT" or ""
	local vertical = centerY > top - height / 3 and "TOP" or centerY < bottom + height / 3 and "BOTTOM" or ""
	local point = vertical .. horizontal
	if point == "" then
		point = "CENTER"
	end
	local frameX, frameY = PointPosition(frame, point)
	local relativeX, relativeY = PointPosition(relativeTo, point)
	return point, frameX - relativeX / scale, frameY - relativeY / scale
end

local function ApplyDisplay(entry)
	local frame, data = entry.frame, P.saved[entry.key]
	frame:SetScale(data and data.scale or 1)
	frame:ClearAllPoints()
	if data and data.x then
		SetSavedPoint(frame, entry.relativeTo, data)
	else
		entry.placeDefault(frame)
	end
end

local function Apply(frame)
	local data = P.saved[frame:GetName()]
	if not data then
		return
	end
	if InCombatLockdown() and frame:IsProtected() then
		if not pending[frame] then
			pending[frame] = true
			ns.RunOutOfCombat(function()
				pending[frame] = nil
				Apply(frame)
			end)
		end
		return
	end
	if data.scale then
		frame:SetScale(data.scale)
	end
	if data.x then
		frame:ClearAllPoints()
		SetSavedPoint(frame, UIParent, data)
	end
end

local function HookWindow(frame)
	if hooked[frame] then
		return
	end
	hooked[frame] = true
	frame:HookScript("OnShow", ns.Measured("Mover: Apply", Apply))
end

local function Save(frame, key)
	-- Displays keep their offset to the frame they belong to (e.g. the map).
	local entry = displayOf[frame]
	local point, x, y = NearestPoint(frame, entry and entry.relativeTo or UIParent)
	if not point then
		return
	end
	local data = P.saved[key] or {}
	data.point, data.x, data.y = point, x, y
	data.scale = data.scale or (frame:GetScale() ~= 1 and frame:GetScale() or nil)
	P.saved[key] = data
	if entry then
		ApplyDisplay(entry)
	else
		HookWindow(frame)
	end
end

local function ApplyAllShown()
	for name in pairs(P.saved) do
		local frame = _G[name]
		if type(frame) == "table" and frame.IsShown and not frame:IsForbidden() and frame:IsShown() then
			Apply(frame)
		end
	end
end

---------------------------------------------------------------------------
-- Alt + drag
---------------------------------------------------------------------------
-- Puts a window or display on the vertical centre line of the screen (its height stays).
local function CenterWindow(frame, key)
	if InCombatLockdown() and frame:IsProtected() then
		ns.Print(L.MOVER_CENTER_COMBAT)
		return
	end
	local width, bottom = frame:GetWidth(), frame:GetBottom()
	local scale = ns.Number(frame:GetEffectiveScale())
	if not (width and bottom and scale and scale > 0) then
		return
	end
	local screen = UIParent:GetWidth() * UIParent:GetEffectiveScale() / scale
	frame:ClearAllPoints()
	frame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", (screen - width) / 2, bottom)
	Save(frame, key)
end

local function StartMoving(frame, key)
	if not frame:IsMovable() then
		frame:SetMovable(true)
	end
	frame:SetClampedToScreen(true)
	startLeft, startTop = frame:GetLeft(), frame:GetTop()
	frame:StartMoving()
	P.moving, movingKey = frame, key
end

local function StopMoving()
	local frame = P.moving
	P.moving = nil
	if not frame then
		return
	end
	frame:StopMovingOrSizing()
	-- Our own database restores the position; keep the client layout cache out of it.
	if frame:GetName() and frame:IsUserPlaced() and not (InCombatLockdown() and frame:IsProtected()) then
		frame:SetUserPlaced(false)
	end
	-- A plain Alt-click must not pin the window to its current position.
	local left, top = frame:GetLeft(), frame:GetTop()
	if left and startLeft and math.abs(left - startLeft) < 1 and math.abs(top - startTop) < 1 then
		return
	end
	Save(frame, movingKey)
end

-- Windows also without Alt, but only on their own background or title area:
-- clicks on buttons, items, lists and other child frames stay untouched.
local wheelWindows = {} -- window -> true when ForeverPlus handles its wheel

-- The plain wheel scales an unlocked window. Locked windows leave the wheel
-- alone, so it keeps its key bindings (camera zoom, action bar paging).
-- Windows that already use the wheel themselves (e.g. merchant pages) keep it.
local function UpdateWindowWheel(frame, key)
	if InCombatLockdown() and frame:IsProtected() then
		return
	end
	if wheelWindows[frame] == nil then
		if frame:IsMouseWheelEnabled() then
			wheelWindows[frame] = false
			return
		end
		wheelWindows[frame] = true
		frame:HookScript("OnMouseWheel", ns.Measured("Mover: window wheel", function(self, delta)
			local name = self:GetName()
			if Mover.db.enabled and name and not IsLocked(name) and GetMouseFoci()[1] == self then
				P.ScaleFrame(self, name, delta)
			end
		end))
	end
	if wheelWindows[frame] then
		frame:EnableMouseWheel(Mover.db.enabled and not IsLocked(key))
	end
end

local function UpdateAllWindowWheels()
	for frame, handled in pairs(wheelWindows) do
		if handled then
			UpdateWindowWheel(frame, frame:GetName())
		end
	end
end


-- Use the window's title container when it has one. Custom windows without
-- one use the top strip, with inset controls such as Close excluded.
local TITLE_HEIGHT = 26

local function InTitleBar(frame, region)
	if region ~= frame and region and region.IsObjectType and (region:IsObjectType("Button") or region:IsObjectType("EditBox")) then
		return false
	end
	local title = frame.TitleContainer or frame
	local top, left, right = ns.Number(title:GetTop()), ns.Number(title:GetLeft()), ns.Number(title:GetRight())
	local height = title == frame and TITLE_HEIGHT or ns.Number(title:GetHeight())
	local scale = ns.Number(title:GetEffectiveScale(), 0)
	if not (top and left and right and height) or scale <= 0 then
		return false
	end
	local x, y = GetCursorPosition()
	x, y = ns.Number(x, 0) / scale, ns.Number(y, 0) / scale
	return x >= left and x <= right and y <= top and y >= top - height
end
Mover.InTitleBar = InTitleBar

function Mover:GLOBAL_MOUSE_DOWN(_, button)
	if button == "RightButton" then
		P.altToggled = false
	end
	if P.moving then
		return
	end
	local foci = GetMouseFoci()
	local region = foci and foci[1]
	local frame, key = FindTarget(region)
	if not frame then
		return
	end
	local isWindow = not displayOf[frame]
	if isWindow then
		UpdateWindowWheel(frame, key)
	end
	local alt = IsAltKeyDown()
	if button == "RightButton" then
		if (isWindow and InTitleBar(frame, region)) or (not isWindow and alt) then
			P.altToggled = true
			ToggleLock(key)
		end
		return
	end
	if not alt then
		-- Displays handle plain dragging themselves.
		if not isWindow or (region ~= frame and not InTitleBar(frame, region)) then
			return
		end
	end
	if button == "MiddleButton" and alt then
		-- Alt + middle click: centre on the vertical middle line (only while unlocked).
		if IsLocked(key) then
			ns.Print(L.MOVER_CENTER_LOCKED)
		else
			CenterWindow(frame, key)
		end
	elseif button == "LeftButton" and not IsLocked(key) then
		StartMoving(frame, key)
	end
end

function Mover:GLOBAL_MOUSE_UP(_, button)
	if button == "LeftButton" and P.moving then
		StopMoving()
	end
end

---------------------------------------------------------------------------
-- Ctrl + mouse wheel scaling: an invisible wheel catcher follows the window
-- under the cursor, but only while Ctrl is held.
---------------------------------------------------------------------------
local catcher = CreateFrame("Frame", nil, UIParent)
catcher:SetFrameStrata("TOOLTIP")
catcher:EnableMouse(false)
catcher:Hide()

local catcherDriver, ctrlDown, catcherOn
local lastCursorX, lastCursorY, lastCtrlDown

local function UpdateCatcherTarget(force)
	local cx, cy = GetCursorPosition()
	local target = catcher.target
	if not force and cx == lastCursorX and cy == lastCursorY and ctrlDown == lastCtrlDown
		and (not target or target:IsShown()) then
		return
	end
	lastCursorX, lastCursorY, lastCtrlDown = cx, cy, ctrlDown
	local foci = GetMouseFoci()
	local region = foci and foci[1]
	if region == catcher then
		region = foci[2]
	end
	local frame, key = FindTarget(region)
	if frame and IsLocked(key) then
		frame = nil
	end
	-- Without Ctrl only over the title bar of an unlocked window: lists and pages inside keep their wheel.
	local titleOnly = not ctrlDown
	if frame and titleOnly and (displayOf[frame] or not InTitleBar(frame, region)) then
		frame = nil
	end
	if frame ~= catcher.target or titleOnly ~= catcher.titleOnly then
		catcher.target, catcher.key, catcher.titleOnly = frame, key, titleOnly
		catcher:ClearAllPoints()
		if frame and titleOnly then
			catcher:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
			catcher:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
			catcher:SetHeight(TITLE_HEIGHT)
			catcher:EnableMouseWheel(true)
			catcher:Show()
		elseif frame then
			catcher:SetAllPoints(frame)
			catcher:EnableMouseWheel(true)
			catcher:Show()
		else
			catcher:EnableMouseWheel(false)
			catcher:Hide()
		end
	end
end

function P.ScaleFrame(frame, key, delta)
	if not frame or (InCombatLockdown() and frame:IsProtected()) then
		return
	end
	local oldScale = frame:GetScale()
	local newScale = Clamp(oldScale + delta * SCALE_STEP, MIN_SCALE, MAX_SCALE)
	if newScale == oldScale then
		return
	end
	local left, top = frame:GetLeft(), frame:GetTop()
	frame:SetScale(newScale)
	if left and top then
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left * oldScale / newScale, top * oldScale / newScale)
	end
	P.saved[key] = P.saved[key] or {}
	P.saved[key].scale = newScale
	Save(frame, key)
end

catcher:SetScript("OnMouseWheel", function(self, delta)
	P.ScaleFrame(self.target, self.key, delta)
end)

local function StopCatcher()
	if catcherDriver then
		catcherDriver:Hide()
	end
	catcherOn = false
	lastCursorX, lastCursorY, lastCtrlDown = nil, nil, nil
	catcher.target = nil
	catcher:EnableMouseWheel(false)
	catcher:Hide()
end

-- Some window is unlocked (displays scale with their own wheel).
local function AnyWindowUnlocked()
	if ns.db.lockAll then
		return false
	end
	for key in pairs(ns.db.unlocked) do
		if type(key) == "string" and not key:find("^[MD]:") then
			return true
		end
	end
	return false
end

-- The catcher follows the mouse while Ctrl is held or while a window is unlocked, reusing one throttled driver
-- instead of creating a new C_Timer + closure ten times per second.
local catcherElapsed = 0
local UpdateCatcher

local RunCatcherTick = ns.Measured("Mover: UpdateCatcherTarget", function()
	if not (catcherOn and Mover.db.enabled and (ctrlDown or AnyWindowUnlocked())) then
		StopCatcher()
		return
	end
	UpdateCatcherTarget(false)
end)

local function EnsureCatcherDriver()
	if catcherDriver then
		return catcherDriver
	end
	catcherDriver = CreateFrame("Frame")
	catcherDriver:Hide()
	ns.SetUpdate(catcherDriver, "Mover: scale catcher", function(_, elapsed)
		catcherElapsed = catcherElapsed + elapsed
		if catcherElapsed < 0.1 then
			return
		end
		catcherElapsed = 0
		RunCatcherTick()
	end)
	return catcherDriver
end

UpdateCatcher = function()
	if not (Mover.db.enabled and (ctrlDown or AnyWindowUnlocked())) then
		StopCatcher()
		return
	end
	UpdateCatcherTarget(true)
	catcherOn = true
	catcherElapsed = 0
	EnsureCatcherDriver():Show()
end
Mover.UpdateCatcher = UpdateCatcher

function Mover:MODIFIER_STATE_CHANGED(_, key, down)
	if key ~= "LCTRL" and key ~= "RCTRL" then
		return
	end
	ctrlDown = down == 1
	UpdateCatcher()
end

---------------------------------------------------------------------------
-- Module lifecycle
---------------------------------------------------------------------------
function Mover:Refresh()
	local enabled = self.db.enabled
	P.RefreshDisplays()
	self:ToggleEvent("GLOBAL_MOUSE_DOWN", enabled)
	self:ToggleEvent("GLOBAL_MOUSE_UP", enabled)
	self:ToggleEvent("MODIFIER_STATE_CHANGED", enabled)
	UpdateCatcher()
end

-- Former per-display lock options and display positions.
local LEGACY_LOCKS = {
	{ "Minimap", "lockCoords", "M:MinimapCoords" },
	{ "Minimap", "lockWorldMap", "M:MapCoords" },
	{ "Info", "lockPerformance", "M:Performance" },
}

local function Migrate()
	local db = ns.db
	-- The dialog module controls the bubble's position in every display mode.
	P.saved.ForeverPlusDialogBubble, db.unlocked.ForeverPlusDialogBubble = nil, nil
	for _, legacy in ipairs(LEGACY_LOCKS) do
		local moduleDB = db.modules[legacy[1]]
		if moduleDB then
			if moduleDB.lockMessage == false then
				db.lockMessage = false
			end
			moduleDB[legacy[2]], moduleDB.lockMessage = nil, nil
		end
	end
	P.saved["D:MinimapCoords"], P.saved["D:Performance"], P.saved.WorldMapCoords = nil, nil, nil
	-- Blizzard's world map panel was replaced by an own display.
	P.saved["M:WorldMapCoords"] = nil
	-- Minimap displays were saved relative to the screen; they belong to the
	-- minimap now and start at their default place once.
	for _, key in ipairs({ "M:Performance", "M:MinimapCoords" }) do
		local data = P.saved[key]
		if data and data.x and not data.point then
			data.x, data.y = nil, nil
		end
	end
end

function Mover:OnInitialize()
	P.saved = ns.db.frames
	-- Former list of locked elements: everything starts locked now.
	ns.db.locked = nil
	ns.db.unlocked = ns.db.unlocked or {}
	if ns.db.lockAll == nil then
		ns.db.lockAll = false
	end
	if ns.db.lockMessage == nil then
		ns.db.lockMessage = true
	end
	if ns.db.lockSound == nil then
		ns.db.lockSound = true
	end
	Migrate()
	self:Refresh()
end

-- For the Mover*.lua files loaded after this one.
P.Apply = Apply
P.ApplyAllShown = ApplyAllShown
P.ApplyDisplay = ApplyDisplay
P.HookWindow = HookWindow
P.IsLocked = IsLocked
P.PlayLockSound = PlayLockSound
P.StartMoving = StartMoving
P.StopMoving = StopMoving
P.ToggleLock = ToggleLock
P.UpdateAllWindowWheels = UpdateAllWindowWheels
P.displayOf = displayOf
P.displays = displays
P.hooked = hooked
