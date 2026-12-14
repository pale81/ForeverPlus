-- Mover: Several windows at once: selected panels leave Blizzard's panel manager, so
local _, ns = ...
local L = ns.L
local Mover = ns:GetModule("Mover")
local P = ns.MoverPrivate
local Apply, ApplyAllShown, ApplyDisplay, HookWindow = P.Apply, P.ApplyAllShown, P.ApplyDisplay, P.HookWindow
local IsLocked, PlayLockSound, StartMoving, StopMoving = P.IsLocked, P.PlayLockSound, P.StartMoving, P.StopMoving
local ToggleLock, UpdateAllWindowWheels, displayOf = P.ToggleLock, P.UpdateAllWindowWheels, P.displayOf
local displays, hooked = P.displays, P.hooked

---------------------------------------------------------------------------
-- Several windows at once: selected panels leave Blizzard's panel manager, so
-- opening one no longer closes or pushes the others (and bags can open next
-- to them). Escape still closes them. Protected frames and taint sensitive
-- windows (game menu, settings, spell book, collections, LFG, …) stay managed.
---------------------------------------------------------------------------
local FREE_WINDOWS = {
	"CharacterFrame", "FriendsFrame", "MerchantFrame", "GossipFrame", "QuestFrame",
	"TradeFrame", "MailFrame", "DressUpFrame", "ItemTextFrame", "TabardFrame",
	"PetitionFrame", "GuildRegistrarFrame", "HelpFrame", "ChatConfigFrame",
	"QuestLogPopupDetailFrame", "TaxiFrame", "AddonList",
	"EncounterJournal", "AchievementFrame", "ClassTrainerFrame", "InspectFrame",
	"MacroFrame", "ProfessionsBookFrame",
}
local freed = {}

-- Freed windows that the player has not moved line up to the right of the
-- panels Blizzard still manages, in the order they were opened, so no
-- window covers another whichever opens first.
local MANAGED_AREAS = { "left", "center", "right", "doublewide", "fullscreen" }
local WINDOW_TOP, WINDOW_GAP = -116, 8
local freeOrder = {}

local function RightEdge(frame)
	local right = frame:GetRight()
	if not right then
		return nil
	end
	return right * frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
end

local function LayoutFreeWindows()
	if not Mover.db.multiWindow or not GetUIPanel then
		return
	end
	local x = 16
	for _, area in ipairs(MANAGED_AREAS) do
		local panel = GetUIPanel(area)
		local right = panel and panel:IsShown() and RightEdge(panel)
		if right then
			x = math.max(x, right + WINDOW_GAP)
		end
	end
	for _, frame in ipairs(freeOrder) do
		if frame:IsShown() and not P.saved[frame:GetName()] and not (InCombatLockdown() and frame:IsProtected()) then
			local ratio = UIParent:GetEffectiveScale() / frame:GetEffectiveScale()
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x * ratio, WINDOW_TOP * ratio)
			x = x + frame:GetWidth() * frame:GetEffectiveScale() / UIParent:GetEffectiveScale() + WINDOW_GAP
		end
	end
end

local function PlaceFreeWindow(frame)
	for i = #freeOrder, 1, -1 do
		if freeOrder[i] == frame then
			table.remove(freeOrder, i)
		end
	end
	freeOrder[#freeOrder + 1] = frame
	LayoutFreeWindows()
end

local function FreeWindow(name)
	local frame = _G[name]
	if type(frame) ~= "table" or freed[frame] or not frame.SetAttributeNoHandler
		or frame:IsForbidden() or frame:IsProtected() or InCombatLockdown() then
		return
	end
	freed[frame] = true
	frame:SetAttributeNoHandler("UIPanelLayout-defined", true)
	frame:SetAttributeNoHandler("UIPanelLayout-area", nil)
	if not tContains(UISpecialFrames, name) then
		tinsert(UISpecialFrames, name)
	end
	frame:HookScript("OnShow", ns.Measured("Mover: PlaceFreeWindow", PlaceFreeWindow))
end

local function FreeWindows()
	if Mover.db.multiWindow then
		for _, name in ipairs(FREE_WINDOWS) do
			FreeWindow(name)
		end
	end
end

function Mover:OnLogin()
	ns.OnAddOnLoaded("Blizzard_EditMode", P.SetupEditModeDialog)
	ns.OnAddOnLoaded("Blizzard_EditMode", P.SetupEditModeActionBars)
	-- The panel manager's delegate frame is local and forbidden; its public entry
	-- points position the panels synchronously, so re-apply right after them.
	local applyAll = ns.Measured("Mover: ApplyAllShown", ApplyAllShown)
	for _, func in ipairs({ "ShowUIPanel", "HideUIPanel", "UpdateUIPanelPositions", "UpdateContainerFrameAnchors" }) do
		if type(_G[func]) == "function" then
			hooksecurefunc(func, applyAll)
		end
	end
	-- A managed panel opening or closing moves the freed windows beside it.
	local layoutFree = ns.Measured("Mover: LayoutFreeWindows", LayoutFreeWindows)
	for _, func in ipairs({ "ShowUIPanel", "HideUIPanel", "UpdateUIPanelPositions" }) do
		if type(_G[func]) == "function" then
			hooksecurefunc(func, layoutFree)
		end
	end
	for name in pairs(P.saved) do
		local frame = _G[name]
		if type(frame) == "table" and frame.HookScript then
			HookWindow(frame)
		end
	end
	ns.RunOutOfCombat(FreeWindows)
	-- Load-on-demand windows appear later.
	self:RegisterEvent("ADDON_LOADED", function()
		ns.RunOutOfCombat(FreeWindows)
		for name in pairs(P.saved) do
			local frame = _G[name]
			if type(frame) == "table" and frame.HookScript and not hooked[frame] then
				HookWindow(frame)
				if frame:IsShown() then
					Apply(frame)
				end
			end
		end
	end)
end

function Mover:OnOptionChanged(key, value)
	if key == "centerButton" then
		for _, entry in pairs(ns.editFrames) do
			if entry.selection then
				entry.selection.CenterButton:SetShown(value)
			end
		end
		if P.editModeCenter then
			P.editModeCenter:SetShown(value)
		end
	elseif key == "actionBarToggles" and P.RefreshActionBarPanel then
		P.RefreshActionBarPanel()
	end
	self:Refresh()
	if key == "multiWindow" then
		if value then
			ns.RunOutOfCombat(FreeWindows)
		else
			ns.Print(L.RELOAD_REQUIRED)
		end
	end
end

---------------------------------------------------------------------------
-- Movable displays (coordinates, FPS/MS, …): handled like windows
---------------------------------------------------------------------------

-- Own displays also work without Alt: drag moves, right-click locks, the
-- mouse wheel scales. The wheel is only taken while unlocked, so a locked
-- display inside the minimap leaves zooming to the minimap.
function P.RefreshDisplays()
	local enabled = Mover.db.enabled
	for _, entry in ipairs(displays) do
		entry.frame:EnableMouseWheel(enabled and not IsLocked(entry.key) or false)
	end
	UpdateAllWindowWheels()
end

-- placeDefault(frame) sets the default point; the saved position is kept
-- relative to relativeTo (default UIParent).
function ns:RegisterDisplay(frame, key, placeDefault, relativeTo)
	local entry = { frame = frame, key = "M:" .. key, placeDefault = placeDefault, relativeTo = relativeTo or UIParent }
	displays[#displays + 1] = entry
	displayOf[frame] = entry
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", ns.Measured("Mover: display drag start", function(display)
		if Mover.db.enabled and not P.moving and not IsLocked(entry.key) then
			StartMoving(display, entry.key)
		end
	end))
	frame:SetScript("OnDragStop", ns.Measured("Mover: display drag stop", StopMoving))
	frame:HookScript("OnMouseUp", ns.Measured("Mover: display click", function(_, mouseButton)
		-- Alt + right-click is handled by the global mouse handler.
		if mouseButton == "RightButton" and Mover.db.enabled and not IsAltKeyDown() and not P.altToggled then
			ToggleLock(entry.key)
		end
	end))
	frame:SetScript("OnMouseWheel", ns.Measured("Mover: display wheel", function(display, delta)
		if not IsLocked(entry.key) then
			P.ScaleFrame(display, entry.key, delta)
		end
	end))
	ApplyDisplay(entry)
	P.RefreshDisplays()
	return entry
end

function ns:ApplyDisplay(entry)
	ApplyDisplay(entry)
end

-- Frames created later (e.g. popups): saved positions apply on every show.
function ns.HookSavedWindow(frame)
	HookWindow(frame)
end

-- Applies a saved position now; true if there is one.
function ns.ApplySavedWindow(frame)
	local data = P.saved[frame:GetName()]
	if data and data.x then
		Apply(frame)
		return true
	end
	return false
end

function ns:HasSavedPosition(entry)
	local data = P.saved[entry.key]
	return data and data.x ~= nil
end

function ns:SetAllLocked(locked)
	PlayLockSound(locked)
	P.RefreshDisplays()
	ns.Print(locked and L.LOCK_ALL_DONE or L.UNLOCK_ALL_DONE)
end

function ns:ResetFramePositions()
	for key, data in pairs(P.saved) do
		local frame = _G[key]
		if data.scale and type(frame) == "table" and frame.SetScale and not frame:IsForbidden()
			and not (InCombatLockdown() and frame:IsProtected()) then
			frame:SetScale(1)
		end
	end
	wipe(P.saved)
	wipe(ns.db.unlocked)
	P.RefreshDisplays()
	for _, data in pairs(ns.editFrames or {}) do
		data.reset()
	end
	for _, entry in ipairs(displays) do
		ApplyDisplay(entry)
	end
	ns.Print(L.MOVER_RESET_DONE)
end

Mover.options = {
	{ key = "enabled", type = "toggle", name = L.MOVER_ENABLE, desc = L.MOVER_ENABLE_DESC },
	{ key = "multiWindow", type = "toggle", name = L.MOVER_MULTI, desc = L.MOVER_MULTI_DESC },
	{ key = "centerButton", type = "toggle", name = L.MOVER_CENTER_OPTION, desc = L.MOVER_CENTER_OPTION_DESC },
	{ key = "actionBarToggles", type = "toggle", name = L.MOVER_ACTIONBARS_OPTION, desc = L.MOVER_ACTIONBARS_OPTION_DESC, new = true },
}

---------------------------------------------------------------------------
-- Edit Mode integration for ForeverPlus frames
---------------------------------------------------------------------------
local SelectionLayout = {
	["TopRightCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = 8, y = 8 },
	["TopLeftCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = -8, y = 8 },
	["BottomLeftCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = -8, y = -8 },
	["BottomRightCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = 8, y = -8 },
	["TopEdge"] = { atlas = "_%s-NineSlice-EdgeTop" },
	["BottomEdge"] = { atlas = "_%s-NineSlice-EdgeBottom" },
	["LeftEdge"] = { atlas = "!%s-NineSlice-EdgeLeft" },
	["RightEdge"] = { atlas = "!%s-NineSlice-EdgeRight" },
	["Center"] = { atlas = "%s-NineSlice-Center", x = -8, y = 8, x1 = 8, y1 = -8 },
}

ns.editFrames = {}
local editModeActive = false

-- Addon-owned controls can live in Edit Mode without registering game layout settings.
function ns.SetEditTooltip(region, name, desc)
	if not desc then
		return
	end
	region:HookScript("OnEnter", ns.Measured("Edit Mode: option tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, name)
		GameTooltip:AddLine(desc, nil, nil, nil, true)
		GameTooltip:Show()
	end))
	region:HookScript("OnLeave", GameTooltip_Hide)
end

function ns.CreateEditSlider(parent, module, option)
	local slider = CreateFrame("Frame", nil, parent, "MinimalSliderWithSteppersTemplate")
	local labels = MinimalSliderWithSteppersMixin.Label
	slider:Init(module.db[option.key], option.min, option.max, (option.max - option.min) / option.step, {
		[labels.Right] = option.format,
	})
	local refreshing
	slider:RegisterCallback("OnValueChanged", ns.Measured(module.name .. ": Edit Mode slider", function(_, value)
		if not refreshing and value ~= module.db[option.key] then
			ns.SetOption(module.name, option.key, value)
		end
	end), slider)
	ns.SetEditTooltip(slider.Slider, option.name, option.desc)
	return slider, function()
		refreshing = true
		slider:SetValue(module.db[option.key])
		refreshing = false
	end
end

local function ApplyEditPosition(entry)
	local frame, pos = entry.frame, entry.db
	frame:ClearAllPoints()
	if pos.x then
		frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos.x, pos.y)
	else
		frame:SetPoint(unpack(entry.defaultPoint))
	end
end

-- Puts the frame on the vertical centre line of the screen (its height stays).
local function CenterEntry(entry)
	local frame = entry.frame
	if InCombatLockdown() and frame:IsProtected() then
		ns.Print(L.MOVER_CENTER_COMBAT)
		return
	end
	local width, top = frame:GetWidth(), entry.db.y or frame:GetTop()
	if not (width and top) then
		return
	end
	local screen = UIParent:GetWidth() * UIParent:GetEffectiveScale() / frame:GetEffectiveScale()
	entry.db.x, entry.db.y = (screen - width) / 2, top
	ApplyEditPosition(entry)
end

-- Strata above MEDIUM a selection must keep, or the frame would cover it.
local HIGHER_STRATA = { HIGH = true, DIALOG = true, FULLSCREEN = true, FULLSCREEN_DIALOG = true, TOOLTIP = true }

local function CreateSelection(entry)
	local frame = entry.frame
	local sel = CreateFrame("Frame", nil, frame, "NineSliceCodeTemplate")
	sel:SetAllPoints()
	local strata = frame:GetFrameStrata()
	sel:SetFrameStrata(not ns.Secret(strata) and HIGHER_STRATA[strata] and strata or "MEDIUM")
	sel:SetFrameLevel(1000)
	sel:EnableMouse(true)
	sel:RegisterForDrag("LeftButton")
	sel:SetIgnoreParentAlpha(true)
	NineSliceUtil.ApplyLayout(sel, SelectionLayout, "editmode-actionbar-highlight")
	sel.Label = sel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	sel.Label:SetPoint("CENTER")
	sel.Label:SetText(entry.label)
	local dragged
	sel:SetScript("OnDragStart", ns.Measured("Mover: start Edit Mode drag", function()
		dragged = true
		if InCombatLockdown() and frame:IsProtected() then
			return
		end
		frame:SetMovable(true)
		frame:StartMoving()
	end))
	sel:SetScript("OnDragStop", ns.Measured("Mover: finish Edit Mode drag", function()
		frame:StopMovingOrSizing()
		frame:SetUserPlaced(false)
		entry.db.x, entry.db.y = frame:GetLeft(), frame:GetTop()
		ApplyEditPosition(entry)
	end))
	sel:SetScript("OnMouseDown", ns.Measured("Mover: press Edit Mode selection", function(self, button)
		if button == "LeftButton" then
			dragged = false
		end
		NineSliceUtil.ApplyLayout(self, SelectionLayout, "editmode-actionbar-selected")
	end))
	sel:SetScript("OnMouseUp", ns.Measured("Mover: release Edit Mode selection", function(self, button)
		NineSliceUtil.ApplyLayout(self, SelectionLayout, "editmode-actionbar-highlight")
		if entry.onClick and button == "LeftButton" and dragged == false and self:IsMouseOver() then
			entry.onClick(frame)
		end
		dragged = nil
	end))
	-- Below the frame: "centre" puts it on the vertical centre line of the screen.
	local center = CreateFrame("Button", nil, sel, "UIPanelButtonTemplate")
	center:SetSize(76, 20)
	center:SetPoint("TOP", sel, "BOTTOM", 0, -4)
	center:SetText(L.MOVER_CENTER)
	center:SetScript("OnClick", function()
		CenterEntry(entry)
	end)
	center:SetScript("OnEnter", function(button)
		GameTooltip:SetOwner(button, "ANCHOR_BOTTOM")
		GameTooltip_SetTitle(GameTooltip, L.MOVER_CENTER)
		GameTooltip:AddLine(L.MOVER_CENTER_TIP, nil, nil, nil, true)
		GameTooltip:Show()
	end)
	center:SetScript("OnLeave", GameTooltip_Hide)
	center:SetShown(Mover.db.centerButton)
	sel.CenterButton = center
	sel:Hide()
	entry.selection = sel
end

local function SetEditMode(active)
	editModeActive = active
	for _, entry in pairs(ns.editFrames) do
		if active and not entry.selection then
			CreateSelection(entry)
		end
		if entry.selection then
			ns.RunOutOfCombat(function()
				entry.selection:SetShown(editModeActive)
				if entry.onEditMode then
					entry.onEditMode(editModeActive)
				end
			end)
		end
	end
end

function ns:IsEditModeActive()
	return editModeActive
end

-- Registers a ForeverPlus frame for Edit Mode dragging and Alt-drag exclusion.
-- defaultPoint: { point, relativeTo, relativePoint, x, y }
function ns:RegisterEditFrame(frame, key, label, defaultPoint, onEditMode, onClick)
	local positions = ns.db.frames
	positions["FP:" .. key] = positions["FP:" .. key] or {}
	local entry = {
		frame = frame,
		label = label,
		defaultPoint = defaultPoint,
		db = positions["FP:" .. key],
		onEditMode = onEditMode,
		onClick = onClick,
	}
	entry.reset = function()
		positions["FP:" .. key] = {}
		entry.db = positions["FP:" .. key]
		ns.RunOutOfCombat(function()
			ApplyEditPosition(entry)
		end)
	end
	frame.fpEditFrame = true
	ns.editFrames[key] = entry
	ApplyEditPosition(entry)
	if editModeActive then
		SetEditMode(true)
	end
	return entry
end

-- Blizzard's own Edit Mode systems (cast bar, action bars, unit frames, …): a
-- "Center" button below the settings dialog moves the selected one to the
-- vertical middle line, the way the arrow keys nudge it.
local function CenterEditModeSystem(system)
	if not system or InCombatLockdown() then
		ns.Print(L.MOVER_CENTER_COMBAT)
		return
	end
	local scale = ns.Number(system:GetEffectiveScale())
	local center = system:GetCenter()
	center = ns.Number(center)
	if not (scale and scale > 0 and center) then
		return
	end
	local delta = (UIParent:GetWidth() * UIParent:GetEffectiveScale() / 2 - center * scale) / scale
	local ok = pcall(function()
		if system.isManagedFrame and system:IsInDefaultPosition() then
			system:BreakFromFrameManager()
		end
		if system == PlayerCastingBarFrame and Enum.EditModeCastBarSetting then
			EditModeManagerFrame:OnSystemSettingChange(system, Enum.EditModeCastBarSetting.LockToPlayerFrame, 0)
		end
		system:ClearFrameSnap()
		system:StopMovingOrSizing()
		system:BreakFrameSnap(delta, 0)
	end)
	if not ok then
		ns.Print(L.MOVER_CENTER_FAILED)
	end
end

P.SetupEditModeDialog = function()
	local dialog = EditModeSystemSettingsDialog
	if not dialog or P.editModeCenter then
		return
	end
	local button = CreateFrame("Button", nil, dialog, "UIPanelButtonTemplate")
	button:SetSize(110, 22)
	button:SetPoint("TOP", dialog, "BOTTOM", 0, -3)
	button:SetText(L.MOVER_CENTER)
	button:SetScript("OnClick", function()
		CenterEditModeSystem(dialog.attachedToSystem)
	end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip_SetTitle(GameTooltip, L.MOVER_CENTER)
		GameTooltip:AddLine(L.MOVER_CENTER_TIP, nil, nil, nil, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	button:SetShown(Mover.db.centerButton)
	P.editModeCenter = button
end

EventRegistry:RegisterCallback("EditMode.Enter", ns.Measured("Mover: EditMode enter", function()
	SetEditMode(true)
end), Mover)
EventRegistry:RegisterCallback("EditMode.Exit", ns.Measured("Mover: EditMode exit", function()
	SetEditMode(false)
end), Mover)
