-- Talents: Planner UI visuals, compact non-overlapping overlays, Plan-Modus hit layer, and Undo history.
local _, ns = ...
local P = ns.TalentsPrivate

local PLAN_COLOR = CreateColor(0.42, 0.84, 1.0)
local LEVEL_COLOR = CreateColor(0.90, 0.94, 1.0)
local WARN_COLOR = CreateColor(1.0, 0.74, 0.28)
local WHITE = [[Interface\Buttons\WHITE8X8]]

local PILL_BACKDROP = {
	bgFile = WHITE,
	edgeFile = WHITE,
	edgeSize = 1,
	insets = { left = 1, right = 1, top = 1, bottom = 1 },
}

local function ApplyBackdrop(frame, backdrop, r, g, b, a, br, bg, bb, ba)
	if frame.SetBackdrop then
		frame:SetBackdrop(backdrop)
		frame:SetBackdropColor(r, g, b, a)
		frame:SetBackdropBorderColor(br, bg, bb, ba)
	end
end

local function CreateBackdropFrame(frameType, parent)
	local ok, frame = pcall(CreateFrame, frameType, nil, parent, "BackdropTemplate")
	if not ok then
		frame = CreateFrame(frameType, nil, parent)
	end
	return frame
end

-- Multi-range strings like "14–16, 29" are shortened on icons so they stay inside the column;
-- tooltips always show the full list.
local function CompactLevelText(text)
	if type(text) ~= "string" or text == "" then
		return ""
	end
	local first = text:match("^([^,]+),")
	if first then
		return first .. "…"
	end
	return text
end

local function GhostAtlas(button)
	return (button.artSet and button.artSet.ghost) or "talents-node-square-ghost"
end

local function GlowAtlas(button)
	return (button.artSet and button.artSet.glow) or "talents-node-square-greenglow"
end

local function EnsureHitOverlay(button, overlay)
	if overlay.Hit then
		return overlay.Hit
	end
	local hit = CreateFrame("Button", nil, button)
	hit:SetAllPoints(button)
	hit:SetFrameLevel(ns.Number(button:GetFrameLevel(), 0) + 8)
	hit:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	if hit.EnableMouseWheel then
		hit:EnableMouseWheel(true)
	end
	local hover = hit:CreateTexture(nil, "OVERLAY")
	hover:SetAllPoints(button.Icon or button)
	hover:SetColorTexture(PLAN_COLOR.r, PLAN_COLOR.g, PLAN_COLOR.b, 0.22)
	hover:SetBlendMode("ADD")
	hover:Hide()
	hit.Hover = hover
	hit:SetScript("OnEnter", function(self)
		self.Hover:Show()
		if button.SetTooltipInternal then
			button:SetTooltipInternal()
		end
	end)
	hit:SetScript("OnLeave", function(self)
		self.Hover:Hide()
		GameTooltip_Hide()
	end)
	hit:SetScript("OnClick", function(self, mouseButton)
		if self.onEdit then
			self.onEdit(button, mouseButton)
		end
	end)
	if hit.SetScript then
		hit:SetScript("OnMouseWheel", function(self, delta)
			if self.onEdit then
				self.onEdit(button, delta > 0 and "WheelUp" or "WheelDown")
			end
		end)
	end
	hit:Hide()
	overlay.Hit = hit
	return hit
end

local overlays = setmetatable({}, { __mode = "k" })

local function HasOverlay(button)
	return overlays[button] ~= nil
end

local function PlanOverlay(button)
	local overlay = overlays[button]
	if overlay then
		return overlay
	end
	overlay = {}
	local baseLevel = ns.Number(button:GetFrameLevel(), 0)

	-- Crisp shape-matched cyan border (Blizzard's native ghost border atlas) instead of an opaque icon tint.
	overlay.Border = button:CreateTexture(nil, "OVERLAY", nil, 4)
	overlay.Border:SetPoint("CENTER", button, "CENTER", 0, 0)
	overlay.Border:SetSize(48, 48)
	if overlay.Border.SetAtlas then
		overlay.Border:SetAtlas(GhostAtlas(button), false)
	else
		overlay.Border:SetColorTexture(PLAN_COLOR.r, PLAN_COLOR.g, PLAN_COLOR.b, 0.65)
	end
	overlay.Border:Hide()

	-- Subtle outline in Plan-Modus for locked talents that the plan already unlocked.
	overlay.CanPlan = button:CreateTexture(nil, "OVERLAY", nil, 3)
	overlay.CanPlan:SetPoint("CENTER", button, "CENTER", 0, 0)
	overlay.CanPlan:SetSize(46, 46)
	if overlay.CanPlan.SetAtlas then
		overlay.CanPlan:SetAtlas(GhostAtlas(button), false)
	else
		overlay.CanPlan:SetColorTexture(PLAN_COLOR.r, PLAN_COLOR.g, PLAN_COLOR.b, 0.35)
	end
	overlay.CanPlan:SetAlpha(0.38)
	overlay.CanPlan:Hide()

	-- Compact dark pill in the top-right corner for pending planned ranks (zero row collision).
	local rankBadge = CreateBackdropFrame("Frame", button)
	rankBadge:SetSize(20, 14)
	rankBadge:SetPoint("TOPRIGHT", button, "TOPRIGHT", 3, 3)
	rankBadge:SetFrameLevel(baseLevel + 6)
	ApplyBackdrop(rankBadge, PILL_BACKDROP, 0.05, 0.08, 0.14, 0.90, 0.28, 0.68, 0.92, 0.85)
	rankBadge:Hide()
	overlay.RankBadge = rankBadge

	overlay.Text = rankBadge:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
	overlay.Text:SetPoint("CENTER", rankBadge, "CENTER", 0, 0)
	overlay.Text:SetTextColor(PLAN_COLOR:GetRGB())

	-- Compact muted pill in the bottom-left corner for opt-in level ranges (clear of SpendText and next row).
	local levelBadge = CreateBackdropFrame("Frame", button)
	levelBadge:SetSize(18, 13)
	levelBadge:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", -4, -3)
	levelBadge:SetFrameLevel(baseLevel + 6)
	ApplyBackdrop(levelBadge, PILL_BACKDROP, 0.06, 0.07, 0.10, 0.88, 0.48, 0.56, 0.70, 0.72)
	levelBadge:Hide()
	overlay.LevelBadge = levelBadge

	overlay.Level = levelBadge:CreateFontString(nil, "OVERLAY", "GameFontHighlightExtraSmall")
	overlay.Level:SetPoint("CENTER", levelBadge, "CENTER", 0, 0)
	overlay.Level:SetTextColor(LEVEL_COLOR:GetRGB())

	-- Shape-matched pulsing glow around the talent the next free point belongs to.
	overlay.Next = button:CreateTexture(nil, "OVERLAY", nil, 7)
	overlay.Next:SetPoint("CENTER", button, "CENTER", 0, 0)
	overlay.Next:SetSize(58, 58)
	if overlay.Next.SetAtlas then
		overlay.Next:SetAtlas(GlowAtlas(button), false)
		overlay.Next:SetDesaturated(true)
	else
		overlay.Next:SetTexture([[Interface\Buttons\UI-ActionButton-Border]])
	end
	overlay.Next:SetBlendMode("ADD")
	overlay.Next:SetVertexColor(PLAN_COLOR:GetRGB())
	overlay.Next:Hide()

	overlay.Pulse = overlay.Next:CreateAnimationGroup()
	overlay.Pulse:SetLooping("BOUNCE")
	local fade = overlay.Pulse:CreateAnimation("Alpha")
	fade:SetFromAlpha(1)
	fade:SetToAlpha(0.35)
	fade:SetDuration(0.75)

	overlays[button] = overlay
	return overlay
end

local function UpdateOverlay(button, opts)
	local overlay = PlanOverlay(button)
	local planned = opts.planned
	local learned = opts.learned or 0
	local pending = planned ~= nil and planned > learned

	overlay.Border:SetShown(pending)
	if pending then
		overlay.Text:SetText(("%d/%d"):format(planned, opts.maxRanks or planned))
		local rw = overlay.Text.GetUnboundedStringWidth and ns.Number(overlay.Text:GetUnboundedStringWidth(), 0) or 0
		if rw <= 0 then
			rw = ns.Number(overlay.Text:GetStringWidth(), 18)
		end
		overlay.RankBadge:SetWidth(math.max(18, math.ceil(rw) + 5))
		overlay.RankBadge:Show()
	else
		overlay.RankBadge:Hide()
	end

	overlay.CanPlan:SetShown(opts.editMode and not pending and opts.canPlan and true or false)

	local short = pending and CompactLevelText(opts.levelText) or ""
	if short ~= "" then
		overlay.Level:SetText(short)
		local lw = overlay.Level.GetUnboundedStringWidth and ns.Number(overlay.Level:GetUnboundedStringWidth(), 0) or 0
		if lw <= 0 then
			lw = ns.Number(overlay.Level:GetStringWidth(), 14)
		end
		overlay.LevelBadge:SetWidth(math.max(18, math.ceil(lw) + 8))
		overlay.LevelBadge:Show()
	else
		overlay.Level:SetText("")
		overlay.LevelBadge:Hide()
	end

	local isNext = opts.isNext and true or false
	overlay.Next:SetShown(isNext)
	if isNext then
		overlay.Pulse:Play()
	else
		overlay.Pulse:Stop()
	end

	if opts.editMode and opts.onEdit then
		local hit = EnsureHitOverlay(button, overlay)
		hit.onEdit = opts.onEdit
		hit:Show()
	elseif overlay.Hit then
		overlay.Hit:Hide()
	end
	return overlay
end

---------------------------------------------------------------------------
-- Plan bar native WoW UI helpers (UIPanelButtonTemplate glow + SquareIconButtonTemplate)
---------------------------------------------------------------------------
local function AddButtonTip(button, title, textOrFn)
	if button.SetMotionScriptsWhileDisabled then
		button:SetMotionScriptsWhileDisabled(true)
	end
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip_AddColoredLine(GameTooltip, title, PLAN_COLOR)
		local body = type(textOrFn) == "function" and textOrFn(self) or textOrFn
		if body and body ~= "" then
			GameTooltip_AddNormalLine(GameTooltip, body, true)
		end
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	hooksecurefunc(button, "SetEnabled", function(self, enabled)
		self:SetAlpha(enabled and 1 or 0.45)
	end)
end

-- Same golden active glow Blizzard uses on UIPanelButtonTemplate (ClassTalentsFrame.xml).
local function AttachButtonGlow(button)
	local glow = CreateFrame("Frame", nil, button)
	glow:SetPoint("LEFT", button, "LEFT", -8, 0)
	glow:SetPoint("RIGHT", button, "RIGHT", 8, 0)
	glow:SetHeight(button:GetHeight() or 22)
	local left = glow:CreateTexture(nil, "ARTWORK")
	local right = glow:CreateTexture(nil, "ARTWORK")
	local mid = glow:CreateTexture(nil, "ARTWORK")
	for _, tex in ipairs({ left, right, mid }) do
		tex:SetBlendMode("ADD")
	end
	if left.SetAtlas then
		left:SetAtlas("newplayertutorial-yellowGlow-redbutton-left", true)
		right:SetAtlas("newplayertutorial-yellowGlow-redbutton-right", true)
		mid:SetAtlas("newplayertutorial-yellowGlow-redbutton-middle", false)
	end
	left:SetPoint("LEFT", glow, "LEFT", 0, 0)
	right:SetPoint("RIGHT", glow, "RIGHT", 0, 0)
	mid:SetPoint("TOPLEFT", left, "TOPRIGHT", 0, 0)
	mid:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT", 0, 0)
	glow:Hide()
	button.ActiveGlow = glow
	return glow
end

local function CreatePlanIconButton(parent, atlas, title, tip, onClick)
	local ok, btn = pcall(CreateFrame, "Button", nil, parent, "SquareIconButtonTemplate")
	if not ok then
		btn = CreateFrame("Button", nil, parent)
		btn:SetNormalTexture([[Interface\Buttons\UI-SquareButton-Up]])
		btn:SetPushedTexture([[Interface\Buttons\UI-SquareButton-Down]])
		btn:SetDisabledTexture([[Interface\Buttons\UI-SquareButton-Disabled]])
		btn:SetHighlightTexture([[Interface\Buttons\UI-Common-MouseHilight]], "ADD")
		btn.Icon = btn:CreateTexture(nil, "OVERLAY")
		btn.Icon:SetPoint("CENTER", -1, 0)
	end
	btn:SetSize(P.PLAN_BUTTON_SIZE, P.PLAN_BUTTON_SIZE)
	if atlas and btn.Icon and btn.Icon.SetAtlas then
		btn.Icon:SetAtlas(atlas)
	end
	if btn.Icon then
		btn.Icon:SetSize(16, 16)
	end
	btn:SetScript("OnClick", onClick)
	AddButtonTip(btn, title, tip)
	hooksecurefunc(btn, "SetEnabled", function(self, enabled)
		if self.Icon and self.Icon.SetDesaturated then
			self.Icon:SetDesaturated(not enabled)
		end
	end)
	return btn
end

---------------------------------------------------------------------------
-- Pure per-plan Undo history (in-memory snapshots, max 20 steps per build)
---------------------------------------------------------------------------
local MAX_UNDO = 20
local undoStacks = {}

local function CopyMap(source)
	local copy = {}
	for k, v in pairs(source or {}) do
		copy[k] = v
	end
	return copy
end

local function CopyList(source)
	local copy = {}
	for i, v in ipairs(source or {}) do
		copy[i] = v
	end
	return copy
end

local function SameState(a, b)
	for k, v in pairs(a.ranks) do
		if b.ranks[k] ~= v then
			return false
		end
	end
	for k, v in pairs(b.ranks) do
		if a.ranks[k] ~= v then
			return false
		end
	end
	if #a.order ~= #b.order then
		return false
	end
	for i = 1, #a.order do
		if a.order[i] ~= b.order[i] then
			return false
		end
	end
	return true
end

local Undo = {}

function Undo.Push(build)
	if not (build and build.id) then
		return
	end
	local stack = undoStacks[build.id]
	if not stack then
		stack = {}
		undoStacks[build.id] = stack
	end
	local snap = { ranks = CopyMap(build.ranks), order = CopyList(build.order) }
	if #stack > 0 and SameState(stack[#stack], snap) then
		return
	end
	stack[#stack + 1] = snap
	if #stack > MAX_UNDO then
		table.remove(stack, 1)
	end
end

function Undo.Pop(build)
	if not (build and build.id) then
		return false
	end
	local stack = undoStacks[build.id]
	if not (stack and #stack > 0) then
		return false
	end
	local snap = table.remove(stack)
	wipe(build.ranks)
	for k, v in pairs(snap.ranks) do
		build.ranks[k] = v
	end
	wipe(build.order)
	for i, v in ipairs(snap.order) do
		build.order[i] = v
	end
	return true
end

function Undo.CanUndo(build)
	local stack = build and build.id and undoStacks[build.id]
	return stack ~= nil and #stack > 0
end

function Undo.Clear(build)
	if build and build.id then
		undoStacks[build.id] = nil
	end
end

-- Shared with TalentsPlanner.lua, TalentsLinks.lua, TalentsClassPreview.lua, TalentsLegacy.lua.
P.AddButtonTip = AddButtonTip
P.ApplyBackdrop = ApplyBackdrop
P.AttachButtonGlow = AttachButtonGlow
P.CompactLevelText = CompactLevelText
P.CreateBackdropFrame = CreateBackdropFrame
P.CreatePlanIconButton = CreatePlanIconButton
P.HasOverlay = HasOverlay
P.LEVEL_COLOR = LEVEL_COLOR
P.PILL_BACKDROP = PILL_BACKDROP
P.PLAN_COLOR = PLAN_COLOR
P.PlanOverlay = PlanOverlay
P.PlanUndo = Undo
P.UpdateOverlay = UpdateOverlay
P.WARN_COLOR = WARN_COLOR
