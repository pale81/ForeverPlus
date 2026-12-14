-- Hide the interface after a quiet minute; combat and abilities bring it back.
local _, ns = ...
local P = {} -- shared with the Wanderlust*.lua files after this one in ForeverPlus.toc
ns.WanderlustPrivate = P
local L = ns.L

local Wanderlust = ns:NewModule("Wanderlust", {
	title = L.WANDERLUST_TITLE,
	defaults = { enabled = false, softHide = true, showOnTarget = false, showProfessions = false, minimapMouseover = true,
		hoverText = true, showChat = true, showBags = true, showBubbles = true, hideTeleports = true },
})

local QUIET_SECONDS = 60
local MIN_TELEPORT_CAST_MS = 2000
local TELEPORT_TRANSITION = 0.5
local PEEK_INTERVAL = 0.1
local SOFT_HARD_CHECK_INTERVAL = 0.3
local MINIMAP_LEAVE_GRACE = 0.25
local BAG_KEY_PEEK_SECONDS = 3
local peekArea, peekKeepArea, bagsBarArea, peekDriver
local minimapHiddenByWanderlust = false
local peekDriverShown
P.softHardCheckElapsed = 0

local SetInterfaceVisibility = ns.Measured("Wanderlust: SetUIVisibility", function(visible)
	P.hidingUI = not visible
	SetUIVisibility(visible)
	P.hidingUI = nil
end)

local function DialogModule()
	return ns:GetModule("Dialog")
end

local function QoLModule()
	return ns:GetModule("QoL")
end

local function DialogActive()
	local dialog = Wanderlust.db.showBubbles and DialogModule()
	return dialog and dialog.IsBubbleActive and dialog.IsBubbleActive() or false
end

local function DialogHandlesEvent(event, interactionType)
	local dialog = Wanderlust.db.showBubbles and DialogModule()
	return dialog and dialog.HandlesEvent and dialog.HandlesEvent(event, interactionType) or false
end

local function UpdateHiddenChat()
	-- In soft-hide mode UIParent stays shown, so chat frames stay in place without reparenting.
	local visible = P.hidUI and not P.softHidden and Wanderlust.db.enabled and Wanderlust.db.showChat or false
	ns:GetModule("Chat").SetWanderlustVisible(visible, visible and (P.peek and P.peek.alpha or UIParent:GetAlpha()))
end

-- Minimap, bag bar, open bags and the dialog bubble while Wanderlust hides the interface.
-- SetUIVisibility(false) stops drawing the minimap and hides nameplates/tooltips, and blocks Blizzard's
-- bag toggles. Instead the interface comes back see-through (UIParent alpha 0) while any of those are active;
-- only the active frames ignore that alpha.
local function FrameCursorRect(frame)
	if not (frame and frame.GetRect and frame.GetEffectiveScale) then return nil end
	local left, bottom, width, height = frame:GetRect()
	local scale = ns.Number(frame:GetEffectiveScale())
	left, bottom, width, height = ns.Number(left), ns.Number(bottom), ns.Number(width), ns.Number(height)
	return left and bottom and width and height and scale
		and { left * scale, bottom * scale, (left + width) * scale, (bottom + height) * scale } or nil
end

local function SavePeekArea()
	-- In cursor coordinates, read while the interface is still shown.
	peekArea = FrameCursorRect(Minimap)
	local clusterArea = FrameCursorRect(MinimapCluster)
	if peekArea and clusterArea then
		-- Keep the preview open across the cluster rim (clock, buttons, FPS/MS) to avoid repeated SetUIVisibility stalls.
		peekKeepArea = {
			math.min(peekArea[1], clusterArea[1]),
			math.min(peekArea[2], clusterArea[2]),
			math.max(peekArea[3], clusterArea[3]),
			math.max(peekArea[4], clusterArea[4]),
		}
	else
		peekKeepArea = peekArea
	end
	bagsBarArea = FrameCursorRect(BagsBar)
end

local function CursorInArea(area)
	if not area then return false end
	local x, y = GetCursorPosition()
	return x >= area[1] and x <= area[3] and y >= area[2] and y <= area[4]
end

local function CursorOverMinimap()
	if not Wanderlust.db.minimapMouseover or not MinimapCluster or MinimapCluster:IsForbidden() then
		P.lastMinimapHover = nil
		return false
	end
	local active = P.peek ~= nil or (P.softHidden and P.softHidden.minimapShown) or false
	if CursorInArea(active and peekKeepArea or peekArea) then
		P.lastMinimapHover = GetTime()
		return true
	end
	-- A short excursion outside the rim should not hide and re-show the minimap.
	return active and P.lastMinimapHover and GetTime() - P.lastMinimapHover < MINIMAP_LEAVE_GRACE or false
end

local function CursorOverBagsBar()
	return Wanderlust.db.showBags
		and BagsBar and not BagsBar:IsForbidden()
		and CursorInArea(bagsBarArea) or false
end

local function CanIgnoreParentAlpha(frame)
	return frame and (not frame.IsForbidden or not frame:IsForbidden())
		and frame.IsIgnoringParentAlpha and frame.SetIgnoreParentAlpha
end

local function AddPeekFrame(list, frame)
	if CanIgnoreParentAlpha(frame) then list[frame] = true end
end

local function AddTooltipFrames(list)
	AddPeekFrame(list, GameTooltip)
	AddPeekFrame(list, ShoppingTooltip1)
	AddPeekFrame(list, ShoppingTooltip2)
end

local function RestoreIgnored(ignored)
	ns.RunOutOfCombat(function()
		for frame, orig in pairs(ignored) do
			if not (P.peek and P.peek.ignored[frame]) and CanIgnoreParentAlpha(frame) then
				frame:SetIgnoreParentAlpha(orig)
			end
		end
	end)
end

local function EndPeek(hide)
	P.bagKeyUntil = nil
	P.lastMinimapHover = nil
	if not P.peek then return end
	local saved = P.peek
	P.peek = nil
	-- Hide first, then restore the alpha: nothing flashes.
	if hide and UIParent:IsShown() then SetInterfaceVisibility(false) end
	UIParent:SetAlpha(saved.alpha)
	RestoreIgnored(saved.ignored)
	if not P.softHidden then P.SetMinimapHidden(false) end
end

local WINDOW_NAMES = {
	"GossipFrame", "QuestFrame", "MerchantFrame", "ClassTrainerFrame", "WorldMapFrame", "SettingsPanel",
	"GameMenuFrame", "PlayerSpellsFrame", "ProfessionsFrame", "AuctionHouseFrame", "BankFrame", "GuildBankFrame",
	"MailFrame", "LootFrame", "TradeFrame", "TaxiFrame", "FlightMapFrame", "ForeverPlusReadable",
	"StaticPopup1", "StaticPopup2", "StaticPopup3", "StaticPopup4",
}
local WINDOW_NAME_SET = {}
for _, name in ipairs(WINDOW_NAMES) do
	WINDOW_NAME_SET[name] = true
end

local function IsForbiddenSafe(frame)
	if not frame or not frame.IsForbidden then return false end
	local forbidden = frame:IsForbidden()
	return ns.Secret(forbidden) or forbidden == true
end

local function IgnoresParentAlpha(object)
	if not object or not object.IsIgnoringParentAlpha then return false end
	local ignoring = object:IsIgnoringParentAlpha()
	return not ns.Secret(ignoring) and ignoring == true
end

local function WindowShown(frame)
	if not frame or IsForbiddenSafe(frame) or not frame.IsShown then return false end
	local shown = frame:IsShown()
	return not ns.Secret(shown) and shown == true
end

-- Blizzards minimap blips (nodes, quests, units) ignore alpha: hide the Minimap widget itself
-- while it should not be visible, without touching MinimapCluster's EditMode layout state.
P.SetMinimapHidden = function(hide)
	if not Minimap or IsForbiddenSafe(Minimap) or not Minimap.Hide or not Minimap.Show then
		minimapHiddenByWanderlust = false
		return
	end
	if hide then
		if not minimapHiddenByWanderlust and WindowShown(Minimap) then
			if not (Minimap.IsProtected and Minimap:IsProtected()) or not InCombatLockdown() then
				minimapHiddenByWanderlust = true
				Minimap:Hide()
			end
		end
	elseif minimapHiddenByWanderlust then
		minimapHiddenByWanderlust = false
		local function RestoreMinimap()
			if not minimapHiddenByWanderlust and Minimap and not IsForbiddenSafe(Minimap) and Minimap.Show then
				Minimap:Show()
			end
		end
		if Minimap.IsProtected and Minimap:IsProtected() and InCombatLockdown() then
			ns.RunOutOfCombat(RestoreMinimap)
		else
			RestoreMinimap()
		end
	end
end

-- Not IsAnyBagOpen(): it builds Blizzard's bag frame list on first use. Called from here (tainted, e.g. at login),
-- that list stays tainted; every later bag check, also in the bank's OnShow, then runs tainted and the bank
-- tab purchase is blocked (ADDON_ACTION_FORBIDDEN PurchaseBankTab). Reading the frames themselves writes nothing.
local function AnyBagOpen()
	if WindowShown(ContainerFrameCombinedBags) then return true end
	local frames = ContainerFrameContainer and ContainerFrameContainer.ContainerFrames
	if frames then
		for _, frame in ipairs(frames) do
			if WindowShown(frame) then return true end
		end
	end
	return false
end

-- Reuse the frame set instead of allocating a new table every 100 ms.
local desiredPeekFrames = {}
local function DesiredPeekFrames()
	wipe(desiredPeekFrames)
	local frames = desiredPeekFrames
	if not (P.hidUI and Wanderlust.db.enabled) then return frames end
	if P.bagKeyUntil and ns.Number(GetTime(), 0) >= P.bagKeyUntil then
		P.bagKeyUntil = nil
	end
	local overMinimap = CursorOverMinimap()
	local bagsOpen = Wanderlust.db.showBags and AnyBagOpen() or false
	if bagsOpen then P.bagKeyUntil = nil end
	local showBagsBar = Wanderlust.db.showBags and (bagsOpen or CursorOverBagsBar() or P.bagKeyUntil ~= nil) or false
	local bubbleActive = DialogActive()
	if overMinimap then
		AddPeekFrame(frames, MinimapCluster)
		AddPeekFrame(frames, GameTooltip)
	end
	if showBagsBar then
		AddPeekFrame(frames, BagsBar)
		AddPeekFrame(frames, GameTooltip)
	end
	if bagsOpen then
		AddPeekFrame(frames, ContainerFrameCombinedBags)
		AddPeekFrame(frames, ContainerFrameContainer)
		local list = ContainerFrameContainer and ContainerFrameContainer.ContainerFrames
		if list then
			for _, frame in ipairs(list) do
				if WindowShown(frame) then AddPeekFrame(frames, frame) end
			end
		end
		AddPeekFrame(frames, StackSplitFrame)
		AddTooltipFrames(frames)
	end
	if bubbleActive then
		local dialog = DialogModule()
		AddPeekFrame(frames, dialog and dialog.GetBubbleFrame and dialog.GetBubbleFrame())
		AddTooltipFrames(frames)
	end
	return frames
end

local function UpdatePeekDriver()
	local hidden = P.hidUI and Wanderlust.db.enabled and not P.fishingHidden or false
	local watchMinimap = hidden and Wanderlust.db.minimapMouseover
		and MinimapCluster and not MinimapCluster:IsForbidden() or false
	local watchBags = hidden and Wanderlust.db.showBags
		and BagsBar and not BagsBar:IsForbidden() or false
	local active = watchMinimap or watchBags or (hidden and (P.peek ~= nil or P.softHidden ~= nil)) or false
	if active and not peekDriver then
		peekDriver = CreateFrame("Frame")
		local elapsedSinceCheck = 0
		local checkPeek = ns.Measured("Wanderlust: minimap mouseover", P.CheckPeek)
		peekDriver:SetScript("OnUpdate", function(_, elapsed)
			elapsedSinceCheck = elapsedSinceCheck + elapsed
			if elapsedSinceCheck >= PEEK_INTERVAL then
				elapsedSinceCheck = 0
				checkPeek()
			end
		end)
	end
	-- Only call the native setter when the driver changes state.
	if peekDriver and peekDriverShown ~= active then
		peekDriver:SetShown(active)
		peekDriverShown = active
	end
end

-- For the Wanderlust*.lua files loaded after this one.
P.AnyBagOpen = AnyBagOpen
P.BAG_KEY_PEEK_SECONDS = BAG_KEY_PEEK_SECONDS
P.CursorOverBagsBar = CursorOverBagsBar
P.CursorOverMinimap = CursorOverMinimap
P.DesiredPeekFrames = DesiredPeekFrames
P.DialogActive = DialogActive
P.DialogHandlesEvent = DialogHandlesEvent
P.DialogModule = DialogModule
P.EndPeek = EndPeek
P.IgnoresParentAlpha = IgnoresParentAlpha
P.IsForbiddenSafe = IsForbiddenSafe
P.MIN_TELEPORT_CAST_MS = MIN_TELEPORT_CAST_MS
P.PEEK_INTERVAL = PEEK_INTERVAL
P.QUIET_SECONDS = QUIET_SECONDS
P.QoLModule = QoLModule
P.RestoreIgnored = RestoreIgnored
P.SOFT_HARD_CHECK_INTERVAL = SOFT_HARD_CHECK_INTERVAL
P.SavePeekArea = SavePeekArea
P.SetInterfaceVisibility = SetInterfaceVisibility
P.TELEPORT_TRANSITION = TELEPORT_TRANSITION
P.UpdateHiddenChat = UpdateHiddenChat
P.UpdatePeekDriver = UpdatePeekDriver
P.WINDOW_NAMES = WINDOW_NAMES
P.WINDOW_NAME_SET = WINDOW_NAME_SET
P.WindowShown = WindowShown
