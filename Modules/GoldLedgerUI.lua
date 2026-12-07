-- GoldLedger: bag money tooltip, compact movable minimap display, Shift live
-- refresh, context/tracking menus, lifecycle and options.
local _, ns = ...
local L = ns.L
local GoldLedger = ns:GetModule("GoldLedger")
local P = ns.GoldLedgerPrivate

local CharactersStore, ClassColorRGB, DeltaColorRGB = P.CharactersStore, P.ClassColorRGB, P.DeltaColorRGB
local FactionLabel, FormatDuration, FormatMoney = P.FactionLabel, P.FormatDuration, P.FormatMoney
local FormatRate, FormatSignedMoney, InstallTrackingHooks = P.FormatRate, P.FormatSignedMoney, P.InstallTrackingHooks
local NowMono, OnChatMoney, OnInteraction, OnQuestTurnedIn = P.NowMono, P.OnChatMoney, P.OnInteraction, P.OnQuestTurnedIn
local PlayerInfo, SyncCurrentCharacter, WrapClassColor = P.PlayerInfo, P.SyncCurrentCharacter, P.WrapClassColor

local displayFrame
local lastDisplayText, lastDisplayW, lastDisplayH
local hoveredTarget -- { kind = "bagArea" | "bagButton" | "display", owner = frame, moneyFrame = frame? }
local hookedMoneyButtons = setmetatable({}, { __mode = "k" })
local tooltipHideHooked = false

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function DetailsShown()
	if not GoldLedger.db.shiftDetails then
		return true
	end
	return type(IsShiftKeyDown) == "function" and IsShiftKeyDown() and true or false
end
GoldLedger.DetailsShown = DetailsShown

local function IsTooltipOwnedBy(owner)
	if not (GameTooltip and owner) then
		return false
	end
	if GameTooltip.IsOwned then
		return GameTooltip:IsOwned(owner)
	end
	return GameTooltip.GetOwner and GameTooltip:GetOwner() == owner or false
end

local function AddBlankLine(tooltip)
	if GameTooltip_AddBlankLineToTooltip then
		GameTooltip_AddBlankLineToTooltip(tooltip)
	else
		tooltip:AddLine(" ")
	end
end

---------------------------------------------------------------------------
-- Tooltip lines & rendering
---------------------------------------------------------------------------
function GoldLedger.BuildDetailLines()
	local info = PlayerInfo()
	local data = GoldLedger.CollectAccountData(
		CharactersStore(),
		info and info.key,
		info and info.realm,
		info and info.faction,
		GoldLedger.db.showAllRealms
	)
	local lines = {}
	local nr, ng, nb = NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b
	local showHeaders = #data.groups > 1 or data.multiRealm or data.multiFaction

	lines[#lines + 1] = { left = L.GOLD_ACCOUNT_HEADER, lr = nr, lg = ng, lb = nb }
	if data.charCount == 0 then
		lines[#lines + 1] = { left = "  " .. L.GOLD_NONE, lr = 0.65, lg = 0.65, lb = 0.65 }
	else
		for _, group in ipairs(data.groups) do
			if showHeaders then
				local header = group.realm ~= ""
					and ("%s · %s"):format(group.realm, FactionLabel(group.faction))
					or FactionLabel(group.faction)
				lines[#lines + 1] = {
					left = "  " .. header,
					right = FormatMoney(group.subtotal),
					lr = 0.72, lg = 0.72, lb = 0.72,
					rr = 0.85, rg = 0.85, rb = 0.85,
				}
			end
			local indent = showHeaders and "    " or "  "
			for _, char in ipairs(group.chars) do
				local cr, cg, cb = ClassColorRGB(char.class)
				local label = indent .. char.name
				if char.isCurrent then
					label = label .. " |cff999999(" .. L.GOLD_CURRENT_TAG .. ")|r"
				end
				lines[#lines + 1] = {
					left = label,
					right = FormatMoney(char.copper),
					lr = cr, lg = cg, lb = cb,
					rr = 1, rg = 1, rb = 1,
				}
			end
		end
		lines[#lines + 1] = {
			left = L.GOLD_ACCOUNT_TOTAL,
			right = FormatMoney(data.total),
			lr = nr, lg = ng, lb = nb,
			rr = 1, rg = 0.82, rb = 0,
		}
	end

	if GoldLedger.db.showSession then
		local summary = GoldLedger.SessionSummary(P.session, NowMono())
		lines[#lines + 1] = { blank = true }
		lines[#lines + 1] = {
			left = L.GOLD_SESSION_HEADER:format(FormatDuration(summary.elapsed)),
			right = FormatSignedMoney(summary.net),
			lr = nr, lg = ng, lb = nb,
		}
		local netR, netG, netB = DeltaColorRGB(summary.net)
		lines[#lines].rr, lines[#lines].rg, lines[#lines].rb = netR, netG, netB

		local rateR, rateG, rateB = DeltaColorRGB(summary.rate or 0)
		lines[#lines + 1] = {
			left = "  " .. L.GOLD_PER_HOUR,
			right = FormatRate(summary.rate),
			lr = 0.85, lg = 0.85, lb = 0.85,
			rr = rateR, rg = rateG, rb = rateB,
		}
		if summary.earned > 0 or summary.spent > 0 then
			lines[#lines + 1] = {
				left = "  " .. L.GOLD_EARNED_SPENT,
				right = ("|cff40f240+%s|r  |cffff5959−%s|r"):format(FormatMoney(summary.earned), FormatMoney(summary.spent)),
				lr = 0.72, lg = 0.72, lb = 0.72,
				rr = 1, rg = 1, rb = 1,
			}
			for _, row in ipairs(summary.rows) do
				local rr, rg, rb = DeltaColorRGB(row.net)
				lines[#lines + 1] = {
					left = "    " .. row.label,
					right = FormatSignedMoney(row.net),
					lr = 1, lg = 1, lb = 1,
					rr = rr, rg = rg, rb = rb,
				}
			end
		else
			lines[#lines + 1] = { left = "  " .. L.GOLD_SESSION_EMPTY, lr = 0.65, lg = 0.65, lb = 0.65 }
		end
	end

	return lines
end

local function RenderLines(tooltip, lines)
	for i = 1, #lines do
		local line = lines[i]
		if line.blank then
			AddBlankLine(tooltip)
		elseif line.right then
			tooltip:AddDoubleLine(line.left, line.right, line.lr, line.lg, line.lb, line.rr, line.rg, line.rb)
		else
			tooltip:AddLine(line.left, line.lr, line.lg, line.lb)
		end
	end
end

local function AppendBagDetails(tooltip)
	AddBlankLine(tooltip)
	RenderLines(tooltip, GoldLedger.BuildDetailLines())
	AddBlankLine(tooltip)
	if GameTooltip_AddInstructionLine then
		GameTooltip_AddInstructionLine(tooltip, L.GOLD_BAG_MENU_HINT)
	else
		tooltip:AddLine(L.GOLD_BAG_MENU_HINT, 0.2, 1, 0.2)
	end
end

local function ShowDisplayTooltip(owner)
	if not (GameTooltip and owner) then
		return
	end
	hoveredTarget = { kind = "display", owner = owner }
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
	GameTooltip_SetTitle(GameTooltip, L.GOLD_TITLE)
	local copper = ns.Number(type(GetMoney) == "function" and GetMoney(), 0)
	GameTooltip:AddDoubleLine(L.GOLD_CURRENT_CHAR, FormatMoney(copper), 1, 1, 1, 1, 1, 1)
	if DetailsShown() then
		AddBlankLine(GameTooltip)
		RenderLines(GameTooltip, GoldLedger.BuildDetailLines())
	else
		GameTooltip:AddLine(L.GOLD_SHIFT_HINT, 0.65, 0.65, 0.65)
	end
	AddBlankLine(GameTooltip)
	if GameTooltip_AddInstructionLine then
		GameTooltip_AddInstructionLine(GameTooltip, L.GOLD_DISPLAY_CLICK_HINT)
		GameTooltip_AddInstructionLine(GameTooltip, L.DISPLAY_HINT)
	else
		GameTooltip:AddLine(L.GOLD_DISPLAY_CLICK_HINT, 0.2, 1, 0.2)
		GameTooltip:AddLine(L.DISPLAY_HINT, 0.2, 1, 0.2)
	end
	GameTooltip:Show()
end

local function HideOwnedBagButtonTooltip(target, button)
	local tipOwner = target and target.tooltipOwner or button
	if IsTooltipOwnedBy(tipOwner) or IsTooltipOwnedBy(button) then
		GameTooltip:Hide()
	end
end

local function ShowBagButtonTooltip(button, moneyFrame, target)
	if not (GameTooltip and button) then
		return
	end
	if not GoldLedger.db.bagTooltip or not DetailsShown() then
		if target and target.modifiedTip then
			target.modifiedTip = false
			if moneyFrame and moneyFrame.showTooltip then
				local owner = moneyFrame.CopperButton or button
				target.tooltipOwner = owner
				GameTooltip:SetOwner(owner, "ANCHOR_TOPRIGHT", 20, 2)
				GameTooltip_AddHighlightLine(GameTooltip, FormatMoney(ns.Number(moneyFrame.staticMoney, GetMoney())))
				GameTooltip:Show()
			else
				HideOwnedBagButtonTooltip(target, button)
			end
		end
		return
	end
	local owner
	if moneyFrame and moneyFrame.showTooltip then
		owner = moneyFrame.CopperButton or button
		GameTooltip:SetOwner(owner, "ANCHOR_TOPRIGHT", 20, 2)
		GameTooltip_AddHighlightLine(GameTooltip, FormatMoney(ns.Number(moneyFrame.staticMoney, GetMoney())))
	else
		owner = button
		GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
		GameTooltip_SetTitle(GameTooltip, L.ITEMS_MONEY_TIP)
		local copper = ns.Number(type(GetMoney) == "function" and GetMoney(), 0)
		GameTooltip:AddDoubleLine(L.GOLD_CURRENT_CHAR, FormatMoney(copper), 1, 1, 1, 1, 1, 1)
	end
	if target then
		target.tooltipOwner = owner
		target.modifiedTip = true
	end
	AppendBagDetails(GameTooltip)
	GameTooltip:Show()
end

local function RefreshHoveredTooltip()
	if not hoveredTarget then
		return
	end
	local owner = hoveredTarget.owner
	if not (owner and (not owner.IsVisible or owner:IsVisible())) then
		hoveredTarget = nil
		return
	end
	if hoveredTarget.kind == "display" then
		if IsTooltipOwnedBy(owner) then
			ShowDisplayTooltip(owner)
		end
	elseif hoveredTarget.kind == "bagArea" then
		if IsTooltipOwnedBy(owner) and type(ns.ShowBagMoneyAreaTooltip) == "function" then
			ns.ShowBagMoneyAreaTooltip(owner)
		end
	elseif hoveredTarget.kind == "bagButton" then
		if type(owner.IsMouseOver) == "function" and not owner:IsMouseOver() then
			if hoveredTarget.modifiedTip then
				HideOwnedBagButtonTooltip(hoveredTarget, owner)
			end
			hoveredTarget = nil
			return
		end
		ShowBagButtonTooltip(owner, hoveredTarget.moneyFrame, hoveredTarget)
	end
end

local function OnShiftChanged(_, _, key)
	if key == "LSHIFT" or key == "RSHIFT" then
		RefreshHoveredTooltip()
	end
end

---------------------------------------------------------------------------
-- Bag MoneyFrame integration (works with or without Items.db.moneyPickup)
---------------------------------------------------------------------------
function ns.GoldLedgerOnBagMoneyEnter(owner, fromArea)
	if fromArea then
		hoveredTarget = { kind = "bagArea", owner = owner }
		if GoldLedger.db.bagTooltip and DetailsShown() then
			AppendBagDetails(GameTooltip)
		end
	end
end

function ns.GoldLedgerOnBagMoneyLeave(owner)
	if hoveredTarget and hoveredTarget.owner == owner then
		hoveredTarget = nil
	end
end

local function HookBagMoneyFrame(moneyFrame)
	if type(moneyFrame) ~= "table" then
		return
	end
	for _, key in ipairs({ "GoldButton", "SilverButton", "CopperButton" }) do
		local button = moneyFrame[key]
		if type(button) == "table" and type(button.HookScript) == "function" and not hookedMoneyButtons[button] then
			hookedMoneyButtons[button] = true
			button:HookScript("OnEnter", ns.Measured("GoldLedger: bag money enter", function(self)
				if not GoldLedger.db.bagTooltip then
					return
				end
				hoveredTarget = { kind = "bagButton", owner = self, moneyFrame = moneyFrame, modifiedTip = false }
				if DetailsShown() then
					ShowBagButtonTooltip(self, moneyFrame, hoveredTarget)
				end
			end))
			button:HookScript("OnLeave", ns.Measured("GoldLedger: bag money leave", function(self)
				local target = hoveredTarget
				if target and target.owner == self then
					hoveredTarget = nil
					if target.modifiedTip then
						HideOwnedBagButtonTooltip(target, self)
					end
				end
			end))
			button:HookScript("OnMouseUp", ns.Measured("GoldLedger: bag money menu", function(self, mouseButton)
				if mouseButton == "RightButton" and GoldLedger.db.bagTooltip then
					if hoveredTarget and hoveredTarget.owner == self then
						hoveredTarget = nil
					end
					GameTooltip:Hide()
					ns.GoldLedgerOpenMenu(self)
				end
			end))
		end
	end
end

local function HookAllBagMoneyFrames()
	local frames = {}
	if ContainerFrameCombinedBags then
		frames[#frames + 1] = ContainerFrameCombinedBags
	end
	local bag1 = rawget(_G, "ContainerFrame1")
	if bag1 then
		frames[#frames + 1] = bag1
	end
	if ContainerFrameContainer and type(ContainerFrameContainer.ContainerFrames) == "table" then
		for _, frame in ipairs(ContainerFrameContainer.ContainerFrames) do
			frames[#frames + 1] = frame
		end
	end
	for _, frame in ipairs(frames) do
		if type(frame) == "table" and frame.MoneyFrame then
			HookBagMoneyFrame(frame.MoneyFrame)
		end
	end
end
GoldLedger.HookAllBagMoneyFrames = HookAllBagMoneyFrames

---------------------------------------------------------------------------
-- Direct context menu & Minimap tracking menu
---------------------------------------------------------------------------
local function AddMenuItems(root)
	ns.CreateOptionCheckbox(root, L.GOLD_BAG_TOOLTIP, "GoldLedger", "bagTooltip", L.GOLD_BAG_TOOLTIP_DESC)
	ns.CreateOptionCheckbox(root, L.GOLD_MINIMAP_DISPLAY, "GoldLedger", "minimapDisplay", L.GOLD_MINIMAP_DISPLAY_DESC)
	ns.CreateOptionCheckbox(root, L.GOLD_SHIFT_DETAILS, "GoldLedger", "shiftDetails", L.GOLD_SHIFT_DETAILS_DESC)
	ns.CreateOptionCheckbox(root, L.GOLD_ALL_REALMS, "GoldLedger", "showAllRealms", L.GOLD_ALL_REALMS_DESC)
	ns.CreateOptionCheckbox(root, L.GOLD_SHOW_SESSION, "GoldLedger", "showSession", L.GOLD_SHOW_SESSION_DESC)

	local info = PlayerInfo()
	local currentKey = info and info.key
	local others = {}
	for key, entry in pairs(CharactersStore()) do
		if key ~= currentKey and type(entry) == "table" and entry.name then
			others[#others + 1] = { key = key, name = entry.name, realm = entry.realm, class = entry.class }
		end
	end
	if #others > 0 then
		table.sort(others, function(a, b) return a.key < b.key end)
		local removeSub = root:CreateButton(L.GOLD_MENU_REMOVE_CHAR)
		for _, item in ipairs(others) do
			local label = item.realm and item.realm ~= "" and (item.name .. "-" .. item.realm) or item.name
			removeSub:CreateButton(WrapClassColor(label, item.class), function()
				local ok, removedKey = GoldLedger.RemoveCharacter(CharactersStore(), item.key, currentKey)
				if ok then
					ns.PrintAlways(L.GOLD_REMOVE_DONE, removedKey)
					if P.OnStateChanged then
						P.OnStateChanged()
					end
				end
			end)
		end
	end

	root:CreateButton(L.GOLD_MENU_PRINT, function()
		GoldLedger.PrintReport()
	end)
	root:CreateButton(L.GOLD_MENU_RESET, function()
		GoldLedger.ResetSession()
		ns.PrintAlways(L.GOLD_SESSION_RESET_DONE)
	end)
end

local function OpenMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(L.GOLD_TITLE)
		ns.AddSortedMenuEntries(root, AddMenuItems)
	end)
end
ns.GoldLedgerOpenMenu = OpenMenu

if ns.AddTrackingEntry then
	ns.AddTrackingEntry(function(root)
		local sub = root:CreateButton(L.GOLD_TITLE)
		ns.AddSortedMenuEntries(sub, AddMenuItems)
	end)
end

---------------------------------------------------------------------------
-- Compact movable minimap gold display (starts locked via ns:RegisterDisplay)
---------------------------------------------------------------------------
local function UpdateDisplayText()
	if not displayFrame then
		return
	end
	local copper = ns.Number(type(GetMoney) == "function" and GetMoney(), 0)
	local text = FormatMoney(copper)
	if text ~= lastDisplayText then
		lastDisplayText = text
		displayFrame.Text:SetText(text)
		local width = math.max(54, math.floor(ns.Number(displayFrame.Text:GetStringWidth(), 60) + 10.5))
		local height = math.max(16, math.floor(ns.Number(displayFrame.Text:GetStringHeight(), 12) + 4.5))
		if not lastDisplayW or math.abs(width - lastDisplayW) > 2 or height ~= lastDisplayH then
			lastDisplayW, lastDisplayH = width, height
			displayFrame:SetSize(width, height)
		end
	end
end

local function CreateDisplay()
	local frame = CreateFrame("Frame", nil, Minimap)
	frame:SetSize(74, 16)
	frame:SetFrameLevel(ns.Number(Minimap and Minimap:GetFrameLevel(), 1) + 5)
	frame.Text = frame:CreateFontString(nil, "OVERLAY")
	frame.Text:SetPoint("CENTER")
	frame.Text:SetTextColor(1, 1, 1)
	frame:SetScript("OnEnter", ns.Measured("GoldLedger: display enter", ShowDisplayTooltip))
	frame:SetScript("OnLeave", ns.Measured("GoldLedger: display leave", function(self)
		if hoveredTarget and hoveredTarget.owner == self then
			hoveredTarget = nil
		end
		GameTooltip_Hide()
	end))
	frame:SetScript("OnMouseUp", ns.Measured("GoldLedger: display click", function(self, button)
		if button == "LeftButton" and IsShiftKeyDown and IsShiftKeyDown() then
			GoldLedger.ResetSession()
			ns.PrintAlways(L.GOLD_SESSION_RESET_DONE)
		elseif button == "LeftButton" then
			if hoveredTarget and hoveredTarget.owner == self then
				hoveredTarget = nil
			end
			GameTooltip:Hide()
			OpenMenu(self)
		end
	end))
	ns:RegisterDisplay(frame, "GoldLedger", function(self)
		self:SetPoint("TOP", Minimap, "BOTTOM", 0, -4)
	end, Minimap)
	return frame
end

function GoldLedger:UpdateFont()
	if displayFrame and displayFrame.Text then
		displayFrame.Text:SetFont(ns.GetFontFace(), 12, "OUTLINE")
		lastDisplayText, lastDisplayW, lastDisplayH = nil, nil, nil
		UpdateDisplayText()
	end
end

local function UpdateDisplayVisibility()
	if GoldLedger.db.minimapDisplay then
		if not displayFrame then
			displayFrame = CreateDisplay()
			GoldLedger:UpdateFont()
		end
		displayFrame:Show()
		UpdateDisplayText()
	elseif displayFrame then
		if hoveredTarget and hoveredTarget.owner == displayFrame then
			hoveredTarget = nil
			GameTooltip:Hide()
		end
		displayFrame:Hide()
	end
end

P.OnStateChanged = function()
	if displayFrame and displayFrame:IsShown() then
		UpdateDisplayText()
	end
	RefreshHoveredTooltip()
end

---------------------------------------------------------------------------
-- Lifecycle & options
---------------------------------------------------------------------------
function GoldLedger:OnOptionChanged(key)
	if key == "minimapDisplay" then
		UpdateDisplayVisibility()
	end
	RefreshHoveredTooltip()
end

function GoldLedger:OnLogin()
	CharactersStore()
	local copper = ns.Number(type(GetMoney) == "function" and GetMoney())
	P.session = GoldLedger.NewSession(NowMono(), copper)
	SyncCurrentCharacter(false)

	self:RegisterEvent("PLAYER_MONEY", function()
		SyncCurrentCharacter(true)
	end)
	self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
		SyncCurrentCharacter(false)
		HookAllBagMoneyFrames()
	end)
	self:RegisterEvent("PLAYER_LEVEL_UP", function()
		SyncCurrentCharacter(false)
	end)
	self:RegisterEvent("PLAYER_LOGOUT", function()
		SyncCurrentCharacter(false)
	end)
	self:RegisterEvent("MODIFIER_STATE_CHANGED", OnShiftChanged)

	self:RegisterEvent("CHAT_MSG_MONEY", OnChatMoney)
	self:RegisterEvent("LOOT_OPENED", function()
		GoldLedger.MarkContext(P.session, "loot", true, NowMono())
	end)
	self:RegisterEvent("LOOT_CLOSED", function()
		GoldLedger.MarkContext(P.session, "loot", false, NowMono(), 1.5)
	end)
	self:RegisterEvent("QUEST_TURNED_IN", OnQuestTurnedIn)
	self:RegisterEvent("QUEST_DETAIL", function()
		GoldLedger.MarkContext(P.session, "quest", true, NowMono())
	end)
	self:RegisterEvent("QUEST_PROGRESS", function()
		GoldLedger.MarkContext(P.session, "quest", true, NowMono())
	end)
	self:RegisterEvent("QUEST_COMPLETE", function()
		GoldLedger.MarkContext(P.session, "quest", true, NowMono())
	end)
	self:RegisterEvent("QUEST_FINISHED", function()
		GoldLedger.MarkContext(P.session, "quest", false, NowMono(), 1.5)
	end)
	self:RegisterEvent("MERCHANT_SHOW", function()
		GoldLedger.MarkContext(P.session, "merchantRepair", true, NowMono())
	end)
	self:RegisterEvent("MERCHANT_CLOSED", function()
		GoldLedger.MarkContext(P.session, "merchantRepair", false, NowMono(), 2)
	end)
	self:RegisterEvent("TAXIMAP_OPENED", function()
		GoldLedger.MarkContext(P.session, "flight", true, NowMono())
	end)
	self:RegisterEvent("TAXIMAP_CLOSED", function()
		GoldLedger.MarkContext(P.session, "flight", false, NowMono(), 5)
	end)
	self:RegisterEvent("TRAINER_SHOW", function()
		GoldLedger.MarkContext(P.session, "trainer", true, NowMono())
	end)
	self:RegisterEvent("TRAINER_CLOSED", function()
		GoldLedger.MarkContext(P.session, "trainer", false, NowMono(), 3)
	end)
	self:RegisterEvent("AUCTION_HOUSE_SHOW", function()
		GoldLedger.MarkContext(P.session, "auctionMail", true, NowMono())
	end)
	self:RegisterEvent("AUCTION_HOUSE_CLOSED", function()
		GoldLedger.MarkContext(P.session, "auctionMail", false, NowMono(), 3)
	end)
	self:RegisterEvent("MAIL_SHOW", function()
		GoldLedger.MarkContext(P.session, "auctionMail", true, NowMono())
	end)
	self:RegisterEvent("MAIL_CLOSED", function()
		GoldLedger.MarkContext(P.session, "auctionMail", false, NowMono(), 3)
	end)
	self:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", OnInteraction)
	self:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", OnInteraction)

	InstallTrackingHooks()
	HookAllBagMoneyFrames()
	ns.OnAddOnLoaded("Blizzard_UIPanels_Game", HookAllBagMoneyFrames)
	if EventRegistry and EventRegistry.RegisterCallback then
		local hookBags = ns.Measured("GoldLedger: hook bag money", HookAllBagMoneyFrames)
		EventRegistry:RegisterCallback("ContainerFrame.OpenBag", hookBags, self)
		EventRegistry:RegisterCallback("ContainerFrame.OpenAllBags", hookBags, self)
	end
	if not tooltipHideHooked and GameTooltip and type(GameTooltip.HookScript) == "function" then
		tooltipHideHooked = true
		GameTooltip:HookScript("OnHide", ns.Measured("GoldLedger: tooltip hide", function()
			if hoveredTarget and hoveredTarget.kind ~= "bagButton" then
				hoveredTarget = nil
			end
		end))
	end
	UpdateDisplayVisibility()
end

GoldLedger.options = {
	{ key = "bagTooltip", type = "toggle", name = L.GOLD_BAG_TOOLTIP, desc = L.GOLD_BAG_TOOLTIP_DESC, new = true },
	{ key = "minimapDisplay", type = "toggle", name = L.GOLD_MINIMAP_DISPLAY, desc = L.GOLD_MINIMAP_DISPLAY_DESC, new = true },
	{ key = "shiftDetails", type = "toggle", name = L.GOLD_SHIFT_DETAILS, desc = L.GOLD_SHIFT_DETAILS_DESC, new = true },
	{ key = "showAllRealms", type = "toggle", name = L.GOLD_ALL_REALMS, desc = L.GOLD_ALL_REALMS_DESC, new = true },
	{ key = "showSession", type = "toggle", name = L.GOLD_SHOW_SESSION, desc = L.GOLD_SHOW_SESSION_DESC, new = true },
	{ type = "button", name = L.GOLD_RESET_SESSION_OPT, text = L.RESET, desc = L.GOLD_RESET_SESSION_DESC, func = function()
		GoldLedger.ResetSession()
		ns.PrintAlways(L.GOLD_SESSION_RESET_DONE)
	end },
}
