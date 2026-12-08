-- GroupBuffs: compact movable bar (ns:RegisterDisplay), optional group-frame
-- docking + per-member missing-buff indicators, Shift-gated tooltips with live
-- MODIFIER_STATE_CHANGED updates, direct context menu, lifecycle and options.
local _, ns = ...
local L = ns.L
local GroupBuffs = ns:GetModule("GroupBuffs")
local P = ns.GroupBuffsPrivate

local AurasAreSecret, BUFFS, BuffIcon = P.AurasAreSecret, P.BUFFS, P.BuffIcon
local EvaluateGroup, ForgetRemovedUnitAuras = P.EvaluateGroup, P.ForgetRemovedUnitAuras
local IsTrackedGroupUnit, PlainString = P.IsTrackedGroupUnit, P.PlainString
local RebuildSpellNames, SafeBool = P.RebuildSpellNames, P.SafeBool

local ICON_SIZE = 24
local ICON_SPACING = 4
local BAR_PADDING = 5
local MEMBER_ICON_PARTY = 13
local MEMBER_ICON_COMPACT = 11
local MEMBER_ICON_SPACING = 2
local UPDATE_DELAY = 0.1
-- Blizzard's raid container is HIGH, the party frame LOW but toplevel: the bar
-- needs HIGH and a level above their member frames to stay in front of both.
local BAR_STRATA = "HIGH"
local BAR_LEVEL = 50

local COLOR_OK = { 0.25, 0.85, 0.35 }
local COLOR_MISSING = { 1.0, 0.35, 0.25 }
local COLOR_PARTIAL = { 1.0, 0.72, 0.22 }
local COLOR_UNAVAIL = { 0.45, 0.45, 0.45 }
local COLOR_CACHED = { 0.65, 0.82, 1.0 }

local bar
local dockBar
local activeBar
local displayEntry
local eventFrame
local hoveredOwner
local updatePending = false
local dragging = false
local dragEndedAt = 0
local hooksInstalled = false
local groupEventsActive = false
local pendingCombatOverlays = false
local expiryTimer
local memberOverlays = setmetatable({}, { __mode = "k" })

local RefreshNow
local QueueUpdate
local ShowTooltip

---------------------------------------------------------------------------
-- Formatting & tooltip helpers
---------------------------------------------------------------------------
local function ClassColor(classFile)
	if classFile and C_ClassColor and type(C_ClassColor.GetClassColor) == "function" then
		local color = C_ClassColor.GetClassColor(classFile)
		if color and color.GetRGB then
			return color:GetRGB()
		end
	end
	return 1, 1, 1
end

local function ColoredName(member)
	local name = member.name or member.unit or "?"
	if member.class and C_ClassColor and type(C_ClassColor.GetClassColor) == "function" then
		local color = C_ClassColor.GetClassColor(member.class)
		if color and color.WrapTextInColorCode then
			return color:WrapTextInColorCode(name)
		end
	end
	return name
end

local function ClassDisplayName(classFile)
	local names = rawget(_G, "LOCALIZED_CLASS_NAMES_MALE")
	return (type(names) == "table" and classFile and names[classFile]) or classFile or "?"
end

local function FormatDuration(seconds)
	seconds = ns.Number(seconds, 0)
	if seconds <= 0 then
		return ""
	end
	if seconds >= 3600 then
		return ("%dh"):format(math.floor(seconds / 3600 + 0.5))
	elseif seconds >= 60 then
		return ("%dm"):format(math.floor(seconds / 60 + 0.5))
	end
	return ("%ds"):format(math.max(1, math.floor(seconds + 0.5)))
end

local function FormatNameList(members)
	local parts = {}
	for i = 1, #members do
		parts[i] = ColoredName(members[i])
	end
	return table.concat(parts, ", ")
end

local function DetailsShown()
	if not GroupBuffs.db.shiftDetails then
		return true
	end
	return type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true
end

local function IsTooltipOwnedBy(owner)
	if not (GameTooltip and owner) then
		return false
	end
	if GameTooltip.IsOwned then
		return GameTooltip:IsOwned(owner)
	end
	return GameTooltip.GetOwner and GameTooltip:GetOwner() == owner or false
end

local function FindBuffState(snapshot, key)
	for i = 1, #(snapshot and snapshot.buffs or {}) do
		if snapshot.buffs[i].key == key then
			return snapshot.buffs[i]
		end
	end
end

local function AddHintLines(isDocked)
	if GameTooltip_AddBlankLineToTooltip then
		GameTooltip_AddBlankLineToTooltip(GameTooltip)
	else
		GameTooltip:AddLine(" ")
	end
	GameTooltip:AddLine(L.GROUPBUFFS_CLICK_HINT, 0.2, 1, 0.2, true)
	if not isDocked then
		GameTooltip:AddLine(L.DISPLAY_HINT, 0.2, 1, 0.2, true)
	end
end

local function OwnerIsDocked(owner)
	if not owner then
		return false
	end
	if owner.docked == true then
		return true
	end
	local parent = owner.GetParent and owner:GetParent()
	return parent and parent.docked == true or false
end

ShowTooltip = function(owner)
	local snapshot = P.snapshot
	if not (owner and snapshot and GameTooltip) then
		return
	end
	local showDetails = DetailsShown()
	local nr, ng, nb = NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")

	if type(owner.buffKey) == "string" then
		local state = FindBuffState(snapshot, owner.buffKey)
		if not state then
			GameTooltip:Hide()
			return
		end
		GameTooltip:AddLine(state.label, nr, ng, nb)
		if state.available then
			if #state.eligible == 0 then
				GameTooltip:AddLine(L.GROUPBUFFS_NO_ELIGIBLE, 0.65, 0.65, 0.65)
			elseif #state.missing == 0 then
				GameTooltip:AddLine(L.GROUPBUFFS_STATUS_OK:format(#state.covered, #state.eligible), COLOR_OK[1], COLOR_OK[2], COLOR_OK[3])
			else
				local c = #state.covered > 0 and COLOR_PARTIAL or COLOR_MISSING
				GameTooltip:AddLine(L.GROUPBUFFS_STATUS_MISSING:format(#state.covered, #state.eligible, #state.missing), c[1], c[2], c[3])
			end
		else
			GameTooltip:AddLine(L.GROUPBUFFS_UNAVAILABLE:format(ClassDisplayName(state.buff.class)), 0.65, 0.65, 0.65, true)
		end

		if snapshot.cached then
			GameTooltip:AddLine(L.GROUPBUFFS_CACHED_NOTE, COLOR_CACHED[1], COLOR_CACHED[2], COLOR_CACHED[3], true)
		end

		local hasDetails = #state.providers > 0 or #state.eligible > 0
		if showDetails and hasDetails then
			if #state.providers > 0 then
				GameTooltip:AddLine(L.GROUPBUFFS_PROVIDERS:format(FormatNameList(state.providers)), 0.85, 0.85, 0.85, true)
			end
			if #state.missing > 0 then
				GameTooltip:AddLine(" ")
				GameTooltip:AddLine(L.GROUPBUFFS_MISSING_HEADER:format(#state.missing), COLOR_MISSING[1], COLOR_MISSING[2], COLOR_MISSING[3])
				for i = 1, #state.missing do
					local m = state.missing[i]
					local r, g, b = ClassColor(m.class)
					GameTooltip:AddLine("  " .. (m.name or m.unit), r, g, b)
				end
			end
			if #state.covered > 0 then
				GameTooltip:AddLine(" ")
				GameTooltip:AddLine(L.GROUPBUFFS_ACTIVE_HEADER:format(#state.covered), COLOR_OK[1], COLOR_OK[2], COLOR_OK[3])
				for i = 1, #state.covered do
					local item = state.covered[i]
					local r, g, b = ClassColor(item.member.class)
					local dur = FormatDuration(item.remaining)
					local right
					if state.key == "blessing" and item.spellName then
						right = dur ~= "" and (item.spellName .. " (" .. dur .. ")") or item.spellName
					else
						right = dur ~= "" and dur or nil
					end
					if right then
						GameTooltip:AddDoubleLine("  " .. (item.member.name or item.member.unit), right, r, g, b, 0.8, 0.8, 0.8)
					else
						GameTooltip:AddLine("  " .. (item.member.name or item.member.unit), r, g, b)
					end
				end
			end
		elseif hasDetails then
			GameTooltip:AddLine(L.GROUPBUFFS_SHIFT_HINT, 0.65, 0.65, 0.65)
		end

		AddHintLines(OwnerIsDocked(owner))
		GameTooltip:Show()
		return
	end

	-- Bar background tooltip: compact summary across all displayed buffs.
	GameTooltip:AddLine(L.GROUPBUFFS_TOOLTIP_TITLE:format(snapshot.groupSize), nr, ng, nb)
	local hasMissing = false
	for i = 1, #snapshot.buffs do
		local state = snapshot.buffs[i]
		if state.available or GroupBuffs.db.showUnavailable then
			local right, rr, rg, rb
			if not state.available then
				right = L.GROUPBUFFS_UNAVAILABLE_SHORT
				rr, rg, rb = 0.6, 0.6, 0.6
			elseif #state.missing == 0 then
				right = ("%d/%d"):format(#state.covered, #state.eligible)
				rr, rg, rb = COLOR_OK[1], COLOR_OK[2], COLOR_OK[3]
			else
				hasMissing = true
				right = ("%d/%d"):format(#state.covered, #state.eligible)
				local c = #state.covered > 0 and COLOR_PARTIAL or COLOR_MISSING
				rr, rg, rb = c[1], c[2], c[3]
			end
			GameTooltip:AddDoubleLine(state.label, right, 1, 1, 1, rr, rg, rb)
			if showDetails and state.available and #state.missing > 0 then
				GameTooltip:AddLine("  " .. L.GROUPBUFFS_MISSING_INLINE:format(FormatNameList(state.missing)), 0.9, 0.8, 0.75, true)
			end
		end
	end
	if snapshot.cached then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(L.GROUPBUFFS_CACHED_NOTE, COLOR_CACHED[1], COLOR_CACHED[2], COLOR_CACHED[3], true)
	end
	if not showDetails and hasMissing then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(L.GROUPBUFFS_SHIFT_HINT, 0.65, 0.65, 0.65)
	end
	AddHintLines(OwnerIsDocked(owner))
	GameTooltip:Show()
end

local function SetHovered(owner)
	hoveredOwner = owner
	if eventFrame then
		if owner then
			eventFrame:RegisterEvent("MODIFIER_STATE_CHANGED")
		else
			eventFrame:UnregisterEvent("MODIFIER_STATE_CHANGED")
		end
	end
end

local function RefreshHoveredTooltip()
	local owner = hoveredOwner
	if not owner then
		return
	end
	if not owner:IsVisible() or not IsTooltipOwnedBy(owner) then
		SetHovered(nil)
		if IsTooltipOwnedBy(owner) then
			GameTooltip_Hide()
		end
		return
	end
	ShowTooltip(owner)
end

---------------------------------------------------------------------------
-- Direct context menu (ordered via ns.AddSortedMenuEntries)
---------------------------------------------------------------------------
local function OpenContextMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(L.GROUPBUFFS_TITLE)
		ns.AddSortedMenuEntries(root, function(menu)
			ns.CreateOptionCheckbox(menu, L.GROUPBUFFS_SHIFT_DETAILS, "GroupBuffs", "shiftDetails", L.GROUPBUFFS_SHIFT_DETAILS_DESC)
			ns.CreateOptionCheckbox(menu, L.GROUPBUFFS_SHOW_UNAVAILABLE, "GroupBuffs", "showUnavailable", L.GROUPBUFFS_SHOW_UNAVAILABLE_DESC)
			ns.CreateOptionCheckbox(menu, L.GROUPBUFFS_HIDE_COMPLETE, "GroupBuffs", "hideComplete", L.GROUPBUFFS_HIDE_COMPLETE_DESC)

			local modeMenu = menu:CreateButton(L.GROUPBUFFS_DISPLAY_MODE)
			local function IsMode(value)
				return GroupBuffs.db.displayMode == value
			end
			local function SetMode(value)
				ns.SetOption("GroupBuffs", "displayMode", value)
			end
			ns.CreateMenuRadio(modeMenu, L.GROUPBUFFS_MODE_BAR, IsMode, SetMode, "bar")
			ns.CreateMenuRadio(modeMenu, L.GROUPBUFFS_MODE_FRAME, IsMode, SetMode, "frame")
			ns.CreateMenuRadio(modeMenu, L.GROUPBUFFS_MODE_BOTH, IsMode, SetMode, "both")

			menu:CreateButton(L.GROUPBUFFS_REFRESH_NOW, function()
				GroupBuffs.Refresh()
			end)
		end)
	end)
end

---------------------------------------------------------------------------
-- Compact movable bar (starts locked via ns:RegisterDisplay)
---------------------------------------------------------------------------
local function PlaceDefault(frame)
	frame:ClearAllPoints()
	frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 20, -220)
end

local function FindGroupFrameAnchor(isRaid)
	if isRaid then
		if CompactRaidFrameContainer and not CompactRaidFrameContainer:IsForbidden() and CompactRaidFrameContainer:IsShown() then
			return CompactRaidFrameContainer
		end
		return nil
	end
	if CompactPartyFrame and not CompactPartyFrame:IsForbidden() and CompactPartyFrame:IsShown() then
		return CompactPartyFrame
	end
	if PartyFrame and not PartyFrame:IsForbidden() and PartyFrame:IsShown() then
		return PartyFrame
	end
	return nil
end

local function OnClickDisplay(owner, mouseButton)
	if mouseButton == "LeftButton" then
		local now = ns.Number(type(GetTime) == "function" and GetTime() or 0, 0)
		if dragging or (now - dragEndedAt) < 0.1 then
			return
		end
		if GameTooltip and IsTooltipOwnedBy(owner) then
			GameTooltip:Hide()
		end
		OpenContextMenu(owner)
	end
end

local function HideBars()
	if bar then
		bar:Hide()
	end
	if dockBar then
		dockBar:Hide()
	end
	activeBar = nil
end

local function MarkDragStart()
	dragging = true
end

local function MarkDragStop()
	dragging = false
	dragEndedAt = ns.Number(type(GetTime) == "function" and GetTime() or 0, 0)
end

local function CreateSlot(parent, index, movable)
	local slot = CreateFrame("Frame", nil, parent)
	slot:SetSize(ICON_SIZE, ICON_SIZE)
	slot:EnableMouse(true)
	if movable then
		slot:RegisterForDrag("LeftButton")
	end

	local icon = slot:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	slot.Icon = icon

	slot.Border = ns.CreatePixelBorder(slot, slot, 1, "OVERLAY", 5)

	local count = slot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmallOutline")
	count:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -1, 1)
	count:SetJustifyH("RIGHT")
	slot.Count = count

	slot:SetScript("OnEnter", ns.Measured("GroupBuffs: slot enter", function(self)
		SetHovered(self)
		ShowTooltip(self)
	end))
	slot:SetScript("OnLeave", ns.Measured("GroupBuffs: slot leave", function(self)
		if hoveredOwner == self then
			SetHovered(nil)
		end
		GameTooltip_Hide()
	end))
	if movable then
		-- The icons cover almost the whole bar, so they must mark the drag
		-- themselves; the bar's own hooks need not be part of GetScript.
		slot:SetScript("OnDragStart", ns.Measured("GroupBuffs: slot drag start", function()
			MarkDragStart()
			local fn = parent:GetScript("OnDragStart")
			if fn then
				fn(parent)
			end
		end))
		slot:SetScript("OnDragStop", ns.Measured("GroupBuffs: slot drag stop", function()
			local fn = parent:GetScript("OnDragStop")
			if fn then
				fn(parent)
			end
			MarkDragStop()
		end))
	end
	slot:SetScript("OnMouseUp", ns.Measured("GroupBuffs: slot click", function(self, mouseButton)
		if movable and mouseButton == "RightButton" then
			local fn = parent:GetScript("OnMouseUp")
			if fn then
				fn(parent, mouseButton)
			end
			return
		end
		OnClickDisplay(self, mouseButton)
	end))

	slot:Hide()
	parent.Slots[index] = slot
	return slot
end

local function CreateBarFrame(name, movable)
	local frame = CreateFrame("Frame", name, UIParent, "TooltipBackdropTemplate")
	frame:SetFrameStrata(BAR_STRATA)
	frame:SetFrameLevel(BAR_LEVEL)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	if frame.NineSlice then
		if frame.NineSlice.SetBorderColor and ns.PANEL_BORDER then
			frame.NineSlice:SetBorderColor(ns.PANEL_BORDER[1], ns.PANEL_BORDER[2], ns.PANEL_BORDER[3], 1)
		end
		if frame.NineSlice.SetCenterColor then
			frame.NineSlice:SetCenterColor(0.15, 0.17, 0.23, 0.92)
		end
	end
	frame:SetSize(ICON_SIZE + BAR_PADDING * 2, ICON_SIZE + BAR_PADDING * 2)
	frame.buffKey = false
	frame.docked = not movable
	frame.Slots = {}
	for i = 1, #BUFFS do
		CreateSlot(frame, i, movable)
	end

	frame:SetScript("OnEnter", ns.Measured("GroupBuffs: bar enter", function(self)
		SetHovered(self)
		ShowTooltip(self)
	end))
	frame:SetScript("OnLeave", ns.Measured("GroupBuffs: bar leave", function(self)
		if hoveredOwner == self then
			SetHovered(nil)
		end
		GameTooltip_Hide()
	end))
	frame:SetScript("OnHide", ns.Measured("GroupBuffs: bar hide", function(self)
		if movable then
			dragging = false
		end
		if hoveredOwner and (hoveredOwner == self or (hoveredOwner.GetParent and hoveredOwner:GetParent() == self)) then
			SetHovered(nil)
			GameTooltip_Hide()
		end
	end))
	frame:SetScript("OnMouseUp", ns.Measured("GroupBuffs: bar click", function(self, mouseButton)
		OnClickDisplay(self, mouseButton)
	end))

	if movable then
		if ns.RegisterDisplay then
			displayEntry = ns:RegisterDisplay(frame, "GroupBuffsBar", PlaceDefault)
			frame:HookScript("OnDragStart", ns.Measured("GroupBuffs: bar drag start", MarkDragStart))
			frame:HookScript("OnDragStop", ns.Measured("GroupBuffs: bar drag stop", MarkDragStop))
		else
			PlaceDefault(frame)
		end
	end

	frame:Hide()
	return frame
end

local function EnsureMovableBar()
	if not bar then
		bar = CreateBarFrame("ForeverPlusGroupBuffsBar", true)
	end
	return bar
end

local function EnsureDockedBar()
	if not dockBar then
		dockBar = CreateBarFrame("ForeverPlusGroupBuffsDockedBar", false)
	end
	return dockBar
end

local function UpdateBar(snapshot)
	if not (GroupBuffs.db.enabled and snapshot) then
		HideBars()
		return
	end
	if GroupBuffs.db.hideComplete and snapshot.allComplete and not GroupBuffs.db.showUnavailable then
		HideBars()
		return
	end

	local visible = {}
	for i = 1, #snapshot.buffs do
		local state = snapshot.buffs[i]
		if state.available or GroupBuffs.db.showUnavailable then
			visible[#visible + 1] = state
		end
	end
	if #visible == 0 then
		HideBars()
		return
	end

	local wantDock = GroupBuffs.db.displayMode == "frame"
	local anchor = wantDock and FindGroupFrameAnchor(snapshot.isRaid) or nil
	local frame
	if anchor then
		frame = EnsureDockedBar()
		if bar then
			bar:Hide()
		end
		frame:ClearAllPoints()
		frame:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 4)
	else
		frame = EnsureMovableBar()
		if dockBar then
			dockBar:Hide()
		end
		-- Place only when the bar appears: aura updates arrive every few tenths
		-- of a second in a group and would yank a bar being dragged back to its
		-- saved point. Mover re-applies after drops, scaling and resets itself.
		local placed = dragging or (activeBar == frame and frame:IsShown())
		if not placed and displayEntry and ns.ApplyDisplay then
			ns:ApplyDisplay(displayEntry)
		elseif not placed then
			PlaceDefault(frame)
		end
	end

	for i = 1, #frame.Slots do
		local slot = frame.Slots[i]
		local state = visible[i]
		if state then
			slot.buffKey = state.key
			slot.Icon:SetTexture(state.icon)
			slot:ClearAllPoints()
			slot:SetPoint("LEFT", frame, "LEFT", BAR_PADDING + (i - 1) * (ICON_SIZE + ICON_SPACING), 0)
			if not state.available then
				slot.Icon:SetDesaturated(true)
				slot.Icon:SetAlpha(0.45)
				slot.Border:ShowColor(COLOR_UNAVAIL[1], COLOR_UNAVAIL[2], COLOR_UNAVAIL[3], 0.65)
				slot.Count:SetText("-")
				slot.Count:SetTextColor(0.65, 0.65, 0.65)
			elseif #state.missing == 0 then
				slot.Icon:SetDesaturated(false)
				slot.Icon:SetAlpha(1)
				slot.Border:ShowColor(COLOR_OK[1], COLOR_OK[2], COLOR_OK[3], 0.85)
				slot.Count:SetText(("%d/%d"):format(#state.covered, #state.eligible))
				slot.Count:SetTextColor(COLOR_OK[1], COLOR_OK[2], COLOR_OK[3])
			else
				slot.Icon:SetDesaturated(false)
				slot.Icon:SetAlpha(1)
				local c = #state.covered > 0 and COLOR_PARTIAL or COLOR_MISSING
				slot.Border:ShowColor(c[1], c[2], c[3], 0.95)
				slot.Count:SetText(("%d/%d"):format(#state.covered, #state.eligible))
				slot.Count:SetTextColor(c[1], c[2], c[3])
			end
			slot:Show()
		else
			slot.buffKey = false
			slot:Hide()
		end
	end

	local width = BAR_PADDING * 2 + #visible * ICON_SIZE + math.max(0, #visible - 1) * ICON_SPACING
	frame:SetSize(width, ICON_SIZE + BAR_PADDING * 2)
	activeBar = frame
	frame:Show()
end

---------------------------------------------------------------------------
-- Per-member missing-buff micro-icons directly on Blizzard group frames
-- (stored in weak table only; never writes fields on Blizzard unit frames)
---------------------------------------------------------------------------
local function FrameUnit(frame)
	if not frame or (frame.IsForbidden and frame:IsForbidden()) then
		return nil
	end
	local unit = PlainString(frame.displayedUnit) or PlainString(frame.unit) or PlainString(frame.unitToken)
	if unit and IsTrackedGroupUnit(unit) then
		return unit
	end
	return nil
end

local function CollectVisibleMemberFrames()
	local out, seen = {}, {}
	local function Add(frame, compact)
		if not frame or seen[frame] or (frame.IsForbidden and frame:IsForbidden()) then
			return
		end
		if frame.IsShown and not frame:IsShown() then
			return
		end
		local unit = FrameUnit(frame)
		if unit then
			seen[frame] = true
			out[#out + 1] = { frame = frame, unit = unit, compact = compact }
		end
	end

	if PartyFrame and not PartyFrame:IsForbidden() and PartyFrame:IsShown() then
		for i = 1, 4 do
			Add(PartyFrame["MemberFrame" .. i], false)
		end
		if PartyFrame.PartyMemberFramePool and type(PartyFrame.PartyMemberFramePool.EnumerateActive) == "function" then
			for memberFrame in PartyFrame.PartyMemberFramePool:EnumerateActive() do
				Add(memberFrame, false)
			end
		end
	end
	if CompactPartyFrame and not CompactPartyFrame:IsForbidden() and CompactPartyFrame:IsShown() then
		for _, memberFrame in ipairs(CompactPartyFrame.memberUnitFrames or {}) do
			Add(memberFrame, true)
		end
	end
	if CompactRaidFrameContainer and not CompactRaidFrameContainer:IsForbidden() and CompactRaidFrameContainer:IsShown() then
		for g = 1, 8 do
			for m = 1, 5 do
				Add(rawget(_G, "CompactRaidGroup" .. g .. "Member" .. m), true)
			end
		end
		for i = 1, 40 do
			Add(rawget(_G, "CompactRaidFrame" .. i), true)
		end
	end
	return out
end

local function HideAllMemberOverlays()
	for _, overlay in pairs(memberOverlays) do
		overlay:Hide()
	end
end

local function EnsureMemberOverlay(unitFrame, compact)
	local overlay = memberOverlays[unitFrame]
	if overlay then
		return overlay
	end
	if type(InCombatLockdown) == "function" and SafeBool(InCombatLockdown()) == true then
		if not pendingCombatOverlays then
			pendingCombatOverlays = true
			ns.RunOutOfCombat(function()
				pendingCombatOverlays = false
				RefreshNow()
			end)
		end
		return nil
	end
	overlay = CreateFrame("Frame", nil, unitFrame)
	overlay:EnableMouse(false)
	overlay:SetFrameLevel(ns.Number(unitFrame.GetFrameLevel and unitFrame:GetFrameLevel(), 1) + 5)
	overlay.Icons = {}
	local size = compact and MEMBER_ICON_COMPACT or MEMBER_ICON_PARTY
	for i = 1, #BUFFS do
		local tex = overlay:CreateTexture(nil, "OVERLAY")
		tex:SetSize(size, size)
		tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		tex:Hide()
		overlay.Icons[i] = tex
	end
	overlay.compact = compact
	overlay:Hide()
	memberOverlays[unitFrame] = overlay
	return overlay
end

local function UpdateMemberOverlays(snapshot)
	local mode = GroupBuffs.db.displayMode
	local showOnFrames = GroupBuffs.db.enabled and (mode == "frame" or mode == "both") and snapshot ~= nil
	if not showOnFrames then
		HideAllMemberOverlays()
		return
	end

	local activeFrames = CollectVisibleMemberFrames()
	local touched = {}
	for i = 1, #activeFrames do
		local info = activeFrames[i]
		local unitState = snapshot.byUnit[info.unit]
		local missing = unitState and unitState.missingBuffs
		if missing and #missing > 0 then
			local overlay = EnsureMemberOverlay(info.frame, info.compact)
			if overlay then
				touched[overlay] = true
				local size = info.compact and MEMBER_ICON_COMPACT or MEMBER_ICON_PARTY
				local count = math.min(#missing, #overlay.Icons)
				local totalW = count * size + math.max(0, count - 1) * MEMBER_ICON_SPACING
				overlay:SetSize(totalW, size)
				overlay:ClearAllPoints()
				if info.compact then
					overlay:SetPoint("TOPRIGHT", info.frame, "TOPRIGHT", -2, -2)
				else
					overlay:SetPoint("LEFT", info.frame, "RIGHT", 4, 4)
				end
				for j = 1, #overlay.Icons do
					local tex = overlay.Icons[j]
					local buff = missing[j]
					if buff then
						tex:SetSize(size, size)
						tex:SetTexture(BuffIcon(buff))
						tex:ClearAllPoints()
						if info.compact then
							tex:SetPoint("RIGHT", overlay, "RIGHT", -(j - 1) * (size + MEMBER_ICON_SPACING), 0)
						else
							tex:SetPoint("LEFT", overlay, "LEFT", (j - 1) * (size + MEMBER_ICON_SPACING), 0)
						end
						tex:Show()
					else
						tex:Hide()
					end
				end
				overlay:Show()
			end
		end
	end

	for _, overlay in pairs(memberOverlays) do
		if not touched[overlay] then
			overlay:Hide()
		end
	end
end

---------------------------------------------------------------------------
-- Events, hooks, lifecycle & options
---------------------------------------------------------------------------
local function SyncGroupEvents(inTrackedGroup)
	if not eventFrame then
		return
	end
	local want = GroupBuffs.db.enabled and inTrackedGroup
	if want == groupEventsActive then
		return
	end
	groupEventsActive = want
	local events = { "UNIT_AURA", "UNIT_CONNECTION", "UNIT_FLAGS", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST" }
	for i = 1, #events do
		if want then
			eventFrame:RegisterEvent(events[i])
		else
			eventFrame:UnregisterEvent(events[i])
		end
	end
end

local function CancelExpiryTimer()
	if expiryTimer then
		expiryTimer:Cancel()
		expiryTimer = nil
	end
end

local function ScheduleExpiryTimer(snapshot)
	CancelExpiryTimer()
	if not (snapshot and snapshot.cached) then
		return
	end
	local soonest
	for i = 1, #snapshot.buffs do
		local state = snapshot.buffs[i]
		if state.available then
			for j = 1, #state.covered do
				local rem = state.covered[j].remaining
				if rem and rem > 0 and (not soonest or rem < soonest) then
					soonest = rem
				end
			end
		end
	end
	if soonest then
		expiryTimer = ns.NewTimer("GroupBuffs: expiry", soonest + 0.2, function()
			expiryTimer = nil
			QueueUpdate()
		end)
	end
end

RefreshNow = function()
	updatePending = false
	CancelExpiryTimer()
	if not GroupBuffs.db.enabled then
		SyncGroupEvents(false)
		wipe(P.auraCache)
		P.snapshot = nil
		HideBars()
		HideAllMemberOverlays()
		return
	end
	local snapshot = EvaluateGroup()
	SyncGroupEvents(snapshot ~= nil)
	UpdateBar(snapshot)
	UpdateMemberOverlays(snapshot)
	ScheduleExpiryTimer(snapshot)
	RefreshHoveredTooltip()
end

QueueUpdate = function()
	if not updatePending then
		updatePending = true
		ns.After("GroupBuffs: update", UPDATE_DELAY, RefreshNow)
	end
end

local function OnUnitFrameChanged(frame)
	if not (GroupBuffs.db.enabled and P.snapshot) then
		return
	end
	local mode = GroupBuffs.db.displayMode
	if mode ~= "frame" and mode ~= "both" then
		return
	end
	if frame and not FrameUnit(frame) then
		return
	end
	QueueUpdate()
end

local function InstallFrameHooks()
	if hooksInstalled then
		return
	end
	hooksInstalled = true
	if type(PartyFrame) == "table" and type(PartyFrame.UpdatePartyFrames) == "function" then
		hooksecurefunc(PartyFrame, "UpdatePartyFrames", ns.Measured("GroupBuffs: party frames", function()
			if GroupBuffs.db.enabled and (GroupBuffs.db.displayMode == "frame" or GroupBuffs.db.displayMode == "both") then
				QueueUpdate()
			end
		end))
	end
	if type(CompactPartyFrame) == "table" and type(CompactPartyFrame.UpdateVisibility) == "function" then
		hooksecurefunc(CompactPartyFrame, "UpdateVisibility", ns.Measured("GroupBuffs: compact party", function()
			if GroupBuffs.db.enabled and (GroupBuffs.db.displayMode == "frame" or GroupBuffs.db.displayMode == "both") then
				QueueUpdate()
			end
		end))
	end
	if type(CompactRaidFrameContainer) == "table" and type(CompactRaidFrameContainer.TryUpdate) == "function" then
		hooksecurefunc(CompactRaidFrameContainer, "TryUpdate", ns.Measured("GroupBuffs: compact raid", function()
			if GroupBuffs.db.enabled and (GroupBuffs.db.displayMode == "frame" or GroupBuffs.db.displayMode == "both") then
				QueueUpdate()
			end
		end))
	end
	if type(CompactUnitFrame_SetUnit) == "function" then
		hooksecurefunc("CompactUnitFrame_SetUnit", ns.Measured("GroupBuffs: compact unit set", OnUnitFrameChanged))
	end
	if type(CompactUnitFrame_UpdateAll) == "function" then
		hooksecurefunc("CompactUnitFrame_UpdateAll", ns.Measured("GroupBuffs: compact unit update", OnUnitFrameChanged))
	end
end

local function OnEvent(_, event, arg1, arg2)
	if event == "MODIFIER_STATE_CHANGED" then
		if arg1 == "LSHIFT" or arg1 == "RSHIFT" then
			RefreshHoveredTooltip()
		end
		return
	end
	if not GroupBuffs.db.enabled then
		return
	end
	if event == "UNIT_AURA" then
		if not IsTrackedGroupUnit(arg1) then
			return
		end
		if AurasAreSecret() then
			if ForgetRemovedUnitAuras(arg1, arg2) then
				QueueUpdate()
			end
			return
		end
		if P.snapshot and P.snapshot.cached then
			ForgetRemovedUnitAuras(arg1, arg2)
		end
		QueueUpdate()
		return
	end
	if event == "UNIT_CONNECTION" or event == "UNIT_FLAGS" then
		if not IsTrackedGroupUnit(arg1) then
			return
		end
		QueueUpdate()
		return
	end
	if event == "SPELLS_CHANGED" then
		RebuildSpellNames()
	end
	QueueUpdate()
end

local function UpdateEventWatch()
	if not eventFrame then
		eventFrame = CreateFrame("Frame")
		eventFrame:SetScript("OnEvent", ns.Measured("GroupBuffs: event", OnEvent))
	end
	local on = GroupBuffs.db.enabled == true
	local baseEvents = {
		"GROUP_ROSTER_UPDATE",
		"PLAYER_ENTERING_WORLD",
		"PLAYER_REGEN_DISABLED",
		"PLAYER_REGEN_ENABLED",
		"SPELLS_CHANGED",
	}
	for i = 1, #baseEvents do
		if on then
			eventFrame:RegisterEvent(baseEvents[i])
		else
			eventFrame:UnregisterEvent(baseEvents[i])
		end
	end
	if not on then
		SyncGroupEvents(false)
		SetHovered(nil)
	end
end

function GroupBuffs.Refresh()
	RefreshNow()
end

function GroupBuffs.GetBar()
	return activeBar or bar
end

function GroupBuffs.GetMemberOverlay(frame)
	return memberOverlays[frame]
end

function GroupBuffs:OnLogin()
	InstallFrameHooks()
	UpdateEventWatch()
	RefreshNow()
end

function GroupBuffs:OnOptionChanged()
	UpdateEventWatch()
	RefreshNow()
end

GroupBuffs.options = {
	{ key = "enabled", type = "toggle", name = L.GROUPBUFFS_ENABLE, desc = L.GROUPBUFFS_ENABLE_DESC, new = true },
	{ key = "displayMode", type = "dropdown", name = L.GROUPBUFFS_DISPLAY_MODE, desc = L.GROUPBUFFS_DISPLAY_MODE_DESC,
		parent = "enabled", new = true, values = {
			{ "bar", L.GROUPBUFFS_MODE_BAR },
			{ "frame", L.GROUPBUFFS_MODE_FRAME },
			{ "both", L.GROUPBUFFS_MODE_BOTH },
		} },
	{ key = "shiftDetails", type = "toggle", name = L.GROUPBUFFS_SHIFT_DETAILS, desc = L.GROUPBUFFS_SHIFT_DETAILS_DESC,
		parent = "enabled", new = true },
	{ key = "showUnavailable", type = "toggle", name = L.GROUPBUFFS_SHOW_UNAVAILABLE, desc = L.GROUPBUFFS_SHOW_UNAVAILABLE_DESC,
		parent = "enabled", new = true },
	{ key = "hideComplete", type = "toggle", name = L.GROUPBUFFS_HIDE_COMPLETE, desc = L.GROUPBUFFS_HIDE_COMPLETE_DESC,
		parent = "enabled", new = true },
}
