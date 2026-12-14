-- Chat: cleaner chat frame that keeps the original look.
local _, ns = ...
local P = {} -- shared with the Chat*.lua files after this one in ForeverPlus.toc
ns.ChatPrivate = P
local L = ns.L

local Chat = ns:NewModule("Chat", {
	title = L.CHAT_TITLE,
	order = 1,
	defaults = {
		hideButtons = true,
		chatEdges = true,
		transparent = true,
		languageClick = true,
		languageMessage = true,
		tabFade = true,
		keywordAlert = false,
		keywordSound = "RAID_WARNING",
		keywordHighlight = false,
		keywordColor = "ORANGE",
		channelShort = false,
		timestampColor = false,
		timestampColorValue = "GREY",
		mouseScroll = true,
		inputHistory = true,
		chatLog = true,
		chatLogLines = 200,
		keepIgnore = true,
		copyButton = true,
		repeatSummary = true,
		repeatDelay = 30,
		skillLine = true,
		repLine = true,
		learnLine = true,
		questLinks = true,
	},
	charDefaults = {
		transparencyApplied = false,
		sentHistory = {}, -- lines typed into the chat, newest last
		chatLog = {},     -- chat window ID -> { { text, r, g, b }, ... }
	},
})

local styled = {}
local buttonParents = {}

local wanderlustHost, wanderlustVisible = nil, false
local wanderlustFrames = {}

local function KeepChatFrameVisible(frame)
	if frame and not frame:IsForbidden() and not frame:IsProtected() and frame:GetParent() == UIParent then
		FrameUtil.SetParentMaintainRenderLayering(frame, wanderlustHost)
		wanderlustFrames[frame] = true
	end
end

local function RefreshWanderlustChat()
	if not wanderlustVisible then return end
	KeepChatFrameVisible(GeneralDockManager)
	for _, name in ipairs(CHAT_FRAMES) do
		KeepChatFrameVisible(_G[name])
		KeepChatFrameVisible(_G[name .. "Tab"])
		KeepChatFrameVisible(_G[name .. "EditBox"])
		KeepChatFrameVisible(_G[name .. "Minimized"])
	end
end

function Chat.SetWanderlustVisible(visible, alpha)
	if visible == wanderlustVisible then return end
	wanderlustVisible = visible
	if visible then
		if not wanderlustHost then
			wanderlustHost = CreateFrame("Frame", nil, WorldFrame)
			wanderlustHost:SetAllPoints(UIParent)
			-- Temporary windows, undocked tabs and minimized buttons may get a new top-level parent.
			local refresh = ns.Measured("Chat: Wanderlust chat frames", RefreshWanderlustChat)
			for _, name in ipairs({ "FCF_OpenNewWindow", "FCF_OpenTemporaryWindow", "FCF_UnDockFrame", "FCF_MinimizeFrame" }) do
				if _G[name] then hooksecurefunc(name, refresh) end
			end
		end
		wanderlustHost:SetScale(UIParent:GetEffectiveScale() / WorldFrame:GetEffectiveScale())
		wanderlustHost:SetAlpha(alpha)
		RefreshWanderlustChat()
	else
		for frame in pairs(wanderlustFrames) do
			if not frame:IsForbidden() and frame:GetParent() == wanderlustHost then
				FrameUtil.SetParentMaintainRenderLayering(frame, UIParent)
			end
		end
		wipe(wanderlustFrames)
	end
end

local TAB_TEXTURES = {
	"Left", "Middle", "Right",
	"ActiveLeft", "ActiveMiddle", "ActiveRight",
	"HighlightLeft", "HighlightMiddle", "HighlightRight",
}

local function ChatButtons()
	return ChatFrameMenuButton, ChatFrameChannelButton, QuickJoinToastButton
end

function Chat:UpdateButtons()
	local hide = self.db.hideButtons
	for _, button in ipairs({ ChatButtons() }) do
		if hide then
			if button:GetParent() ~= ns.hider then
				buttonParents[button] = buttonParents[button] or button:GetParent()
				button:SetParent(ns.hider)
			end
		elseif buttonParents[button] then
			button:SetParent(buttonParents[button])
			buttonParents[button] = nil
		end
	end
end

---------------------------------------------------------------------------
-- Middle-click on a chat tab switches to the next language. Uses the same
-- call as Blizzard's language menu; the value it stores comes from addon code.
---------------------------------------------------------------------------
local function NextLanguage()
	local editBox = DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox
	local count = GetNumLanguages and GetNumLanguages() or 0
	if not editBox or count < 2 then
		return
	end
	local current = editBox.languageID
	local nextIndex = 1
	for i = 1, count do
		local _, languageID = GetLanguageByIndex(i)
		if languageID == current then
			nextIndex = i % count + 1
			break
		end
	end
	local language, languageID = GetLanguageByIndex(nextIndex)
	editBox:SetGameLanguage(language, languageID)
	if Chat.db.languageMessage then
		ns.Print(L.CHAT_LANGUAGE_NOW:format(language))
	end
end

local hookedTabs = {}

local function HookTab(tab)
	if not tab or hookedTabs[tab] then
		return
	end
	hookedTabs[tab] = true
	tab:HookScript("OnMouseUp", ns.Measured("Chat: language click", function(_, mouseButton)
		if mouseButton == "MiddleButton" and Chat.db.languageClick then
			NextLanguage()
		end
	end))
end

---------------------------------------------------------------------------
-- Tab labels fade with the chat: visible while the mouse is over the chat
-- (or a tab alerts), like the background. Only the label alpha is changed;
-- Blizzard's own tab alpha values stay untouched.
---------------------------------------------------------------------------
local function TabLabel(tab)
	return tab and (tab.Text or _G[tab:GetName() .. "Text"])
end

local function SetTabsShown(chatFrame, shown)
	if not Chat.db.tabFade then
		return
	end
	for _, name in ipairs(CHAT_FRAMES) do
		local frame = _G[name]
		if frame == chatFrame or (chatFrame.isDocked and frame.isDocked) then
			local tab = _G[name .. "Tab"]
			local label = TabLabel(tab)
			if label then
				local alerting = ChatFrameUtil.IsTabAlerting and ChatFrameUtil.IsTabAlerting(tab)
				label:SetAlpha((shown or alerting) and 1 or 0)
			end
		end
	end
end

function Chat:UpdateTabFade()
	for _, name in ipairs(CHAT_FRAMES) do
		local frame = _G[name]
		local label = TabLabel(_G[name .. "Tab"])
		if label then
			label:SetAlpha((not self.db.tabFade or frame.hasBeenFaded) and 1 or 0)
		end
	end
end

local function StyleTab(tab)
	if not tab then
		return
	end
	for _, key in ipairs(TAB_TEXTURES) do
		local texture = tab[key]
		if texture then
			texture:SetTexture(nil)
		end
	end
end

local EDITBOX_ROOM = 60 -- screen space above the chat needed for the tabs and the input line
local editBoxHooked = {}

-- Above the tabs (the tab dock is 26px high on top of the background); below
-- the chat when it sits at the top of the screen.
local function PlaceEditBox(chatFrame)
	local editBox = chatFrame.editBox
	local anchor = chatFrame.Background or chatFrame
	local top, screenTop = anchor:GetTop(), UIParent:GetTop()
	editBox:ClearAllPoints()
	if Chat.db.chatEdges and top and screenTop and screenTop - top < EDITBOX_ROOM then
		editBox:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", -5, -2)
		editBox:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 5, -2)
	else
		editBox:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", -5, 22)
		editBox:SetPoint("BOTTOMRIGHT", anchor, "TOPRIGHT", 5, 22)
	end
end

-- Blizzard narrows a header that is longer than half the input line to that half (SetWidth) and never frees it
-- again; it compares that fixed width, so the suffix may stay too: from then on the typed text starts far right of
-- "Say:". When the text of the header fits into half the line, the header gets its own width back, the suffix goes
-- and the text starts right after it (same insets as Blizzard's UpdateHeader).
local headerFixes, headerCalls = 0, 0

local function FixHeaderWidth(editBox)
	headerCalls = headerCalls + 1
	local header, suffix = editBox.header, editBox.headerSuffix
	if not header or not suffix then
		return
	end
	local textWidth = ns.Number(header:GetStringWidth(), 0)
	local boxWidth = ns.Number(editBox:GetWidth(), 0)
	if boxWidth <= 0 or textWidth > boxWidth / 2 then
		return -- really too long: Blizzard's shortening stays
	end
	if not suffix:IsShown() and math.abs(ns.Number(header:GetWidth(), 0) - textWidth) < 1 then
		return
	end
	header:SetWidth(0)
	suffix:Hide()
	local language = editBox.languageHeader
	local languageWidth = language and language:IsShown() and ns.Number(language:GetWidth(), 0) or 0
	editBox:SetTextInsets(15 + ns.Number(header:GetWidth(), 0) + languageWidth, 13, 0, 0)
	headerFixes = headerFixes + 1
end

-- For /fp diagnose: the measures of the input line, to see why the text starts where it does.
function Chat:PrintStatus()
	local editBox = DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox
	if not editBox or not editBox.header then
		ns.PrintAlways(L.CHAT_STATUS_INPUT_EMPTY)
		return
	end
	local header, suffix = editBox.header, editBox.headerSuffix
	local left = editBox.GetTextInsets and editBox:GetTextInsets()
	ns.PrintAlways(L.CHAT_STATUS_INPUT:format(
		ns.Number(editBox:GetWidth(), 0), ns.Number(header:GetWidth(), 0), ns.Number(header:GetStringWidth(), 0),
		tostring(suffix and suffix:IsShown()), suffix and ns.Number(suffix:GetWidth(), 0) or 0, ns.Number(left, 0),
		tostring(editBox.UpdateHeader ~= nil), headerCalls, headerFixes))
end

local function StyleEditBox(chatFrame)
	local editBox = chatFrame.editBox
	if not editBox then
		return
	end
	if not editBoxHooked[editBox] and editBox.UpdateHeader then
		hooksecurefunc(editBox, "UpdateHeader", ns.Measured("Chat: input header", FixHeaderWidth))
	end
	FixHeaderWidth(editBox)
	local name = editBox:GetName()
	for _, suffix in ipairs({ "Left", "Mid", "Right" }) do
		local texture = _G[name .. suffix]
		if texture then
			texture:SetAlpha(0)
		end
	end
	editBox.focusLeft:SetAlpha(0)
	editBox.focusMid:SetAlpha(0)
	editBox.focusRight:SetAlpha(0)

	PlaceEditBox(chatFrame)
	if not editBoxHooked[editBox] then
		editBoxHooked[editBox] = true
		editBox:HookScript("OnShow", ns.Measured("Chat: place editBox", function()
			PlaceEditBox(chatFrame)
		end))
	end
end

---------------------------------------------------------------------------
-- Edges: Edit Mode keeps the whole selection (buttons on the left, tabs on
-- top, margins all round) on screen, so the chat cannot reach the corners.
-- Left, right and bottom may now touch the screen edge; the top keeps room
-- for the tabs.
---------------------------------------------------------------------------
local TAB_ROOM = 30
local edgeHooked = {}

local reanchoring = false

-- Blizzard's insets come first (also after every /reload): with them a chat at the left edge is pushed right by the
-- width of the button column, and stayed there once our insets were back. So after the insets changed, the chat
-- goes to its place from Edit Mode again.
local function ApplyEdges(chatFrame)
	if not Chat.db.chatEdges or not chatFrame:GetLeft() then
		return
	end
	local left, right, top, bottom = chatFrame:GetClampRectInsets()
	-- The button column only stays in the clamp while it is shown.
	local newLeft, newTop = Chat.db.hideButtons and 0 or left, math.min(top, TAB_ROOM)
	chatFrame:SetClampRectInsets(newLeft, 0, newTop, 0)
	local changed = newLeft ~= left or right ~= 0 or newTop ~= top or bottom ~= 0
	if changed and not reanchoring and chatFrame.systemInfo and chatFrame.ApplySystemAnchor
		and not InCombatLockdown() and not ns:IsEditModeActive() then
		reanchoring = true
		pcall(chatFrame.ApplySystemAnchor, chatFrame)
		reanchoring = false
	end
end

local function HookEdges(chatFrame)
	if not edgeHooked[chatFrame] and chatFrame.UpdateClampOffsets then
		edgeHooked[chatFrame] = true
		hooksecurefunc(chatFrame, "UpdateClampOffsets", ns.Measured("Chat: edges", ApplyEdges))
	end
	ApplyEdges(chatFrame)
end

local function UpdateEdges()
	for chatFrame in pairs(edgeHooked) do
		-- Blizzard's own values first, then ours on top.
		if chatFrame.UpdateClampOffsets then
			chatFrame:UpdateClampOffsets()
		end
		if chatFrame.editBox then
			PlaceEditBox(chatFrame)
		end
	end
end

---------------------------------------------------------------------------
-- Mouse wheel: Blizzard wires it only if the CVar chatMouseScroll was on
-- when the chat frame loaded. Shift + wheel jumps to the top or bottom.
---------------------------------------------------------------------------
local wheelHooked = {}
local wheelOwn = {} -- frames whose wheel only ForeverPlus enabled

local function OnChatWheel(chatFrame, delta)
	if not Chat.db.mouseScroll then
		return
	end
	if IsShiftKeyDown() then
		if delta > 0 then
			chatFrame:ScrollToTop()
		else
			chatFrame:ScrollToBottom()
		end
	elseif not wheelOwn[chatFrame] then
		return -- Blizzard's own handler scrolls
	elseif chatFrame.ScrollByAmount then
		chatFrame:ScrollByAmount(delta * 3)
	elseif delta > 0 then
		chatFrame:ScrollUp()
	else
		chatFrame:ScrollDown()
	end
end

local function EnableWheel(chatFrame)
	if not wheelHooked[chatFrame] then
		wheelHooked[chatFrame] = true
		wheelOwn[chatFrame] = not chatFrame:IsMouseWheelEnabled() or nil
		chatFrame:HookScript("OnMouseWheel", ns.Measured("Chat: mouse wheel", OnChatWheel))
	end
	if wheelOwn[chatFrame] then
		chatFrame:EnableMouseWheel(Chat.db.mouseScroll and true or false)
	end
end

local function UpdateWheels()
	for chatFrame in pairs(wheelHooked) do
		EnableWheel(chatFrame)
	end
end

---------------------------------------------------------------------------
-- Input history: Up/Down step through the lines sent before, also those of
-- the last sessions (kept per character).
---------------------------------------------------------------------------
local MAX_SENT = 50
local historyHooked = {}
local historyPos = {}

local function RecordSent(_, text)
	if type(text) ~= "string" or ns.Secret(text) or text == "" then
		return
	end
	local list = Chat.cdb.sentHistory
	if list[#list] ~= text then
		list[#list + 1] = text
		if #list > MAX_SENT then
			table.remove(list, 1)
		end
	end
end

local function OnHistoryArrow(editBox, key)
	if not Chat.db.inputHistory or (key ~= "UP" and key ~= "DOWN") then
		return
	end
	local list = Chat.cdb.sentHistory
	if #list == 0 then
		return
	end
	local pos = historyPos[editBox] or (#list + 1)
	pos = key == "UP" and math.max(1, pos - 1) or math.min(#list + 1, pos + 1)
	historyPos[editBox] = pos
	editBox:SetText(list[pos] or "")
	editBox:SetCursorPosition(#editBox:GetText())
end

-- Our list replaces the built-in one, so both do not step at once; Up/Down
-- work without Alt. Switched off, Blizzard's settings come back.
local function ApplyHistoryMode(editBox)
	local on = Chat.db.inputHistory
	editBox:SetAltArrowKeyMode(not on and editBox.fpAltArrows ~= false)
	editBox:SetHistoryLines(on and 1 or editBox.fpHistoryLines or 32)
end

local function UpdateHistoryMode()
	for editBox in pairs(historyHooked) do
		ApplyHistoryMode(editBox)
	end
end

local function HookHistory(editBox)
	if not editBox or historyHooked[editBox] then
		return
	end
	historyHooked[editBox] = true
	editBox.fpHistoryLines, editBox.fpAltArrows = editBox:GetHistoryLines(), editBox:GetAltArrowKeyMode()
	ApplyHistoryMode(editBox)
	hooksecurefunc(editBox, "AddHistoryLine", ns.Measured("Chat: record history", RecordSent))
	editBox:HookScript("OnArrowPressed", ns.Measured("Chat: history arrow", OnHistoryArrow))
	editBox:HookScript("OnShow", ns.Measured("Chat: history reset", function(self)
		historyPos[self] = nil
	end))
end

---------------------------------------------------------------------------
-- Chat of the last session: the lines of the chat windows are kept per
-- character and shown again after logging in.
---------------------------------------------------------------------------
local logHooked = {}
local restoring = false
local LOG_SLACK = 50

local function LogLine(chatFrame, text, r, g, b)
	if restoring or not Chat.db.chatLog or ns.Secret(text) or ns.Secret(r)
		or type(text) ~= "string" or text == "" then
		return
	end
	local id = chatFrame:GetID()
	local logs = Chat.cdb.chatLog
	local log = logs[id]
	if not log then
		log = {}
		logs[id] = log
	end
	log[#log + 1] = { text, r, g, b }
	-- Trimmed in steps, not with every line.
	local limit = Chat.db.chatLogLines
	if #log >= limit + LOG_SLACK then
		local kept = {}
		for i = #log - limit + 1, #log do
			kept[#kept + 1] = log[i]
		end
		logs[id] = kept
	end
end

local function RestoreLog()
	local logs = Chat.cdb.chatLog
	restoring = true
	for id, log in pairs(logs) do
		local chatFrame = _G["ChatFrame" .. id]
		if chatFrame and #log > 0 then
			for i = math.max(1, #log - Chat.db.chatLogLines + 1), #log do
				local line = log[i]
				chatFrame:AddMessage(line[1], line[2], line[3], line[4])
			end
			chatFrame:AddMessage(L.CHAT_LOG_SEPARATOR, 0.5, 0.5, 0.5)
		end
	end
	restoring = false
end

local function HookLog(chatFrame)
	-- The combat log is far too busy to record.
	if logHooked[chatFrame] or chatFrame == COMBATLOG or chatFrame:GetID() > Constants.ChatFrameConstants.MaxChatWindows then
		return
	end
	logHooked[chatFrame] = true
	hooksecurefunc(chatFrame, "AddMessage", ns.Measured("Chat: LogLine", LogLine))
end

local function StyleFont(chatFrame)
	ns.ApplyOutline(chatFrame)
end

---------------------------------------------------------------------------
-- Copy: the last lines of a chat window as plain text in a window with the
-- text selected (Ctrl+C). Links keep their visible text; colours, icons and
-- protected parts (Battle.net names) are removed.
---------------------------------------------------------------------------
local COPY_LINES = 50
local copyButtons = {}

local function PlainText(text)
	text = text:gsub("|H.-|h(.-)|h", "%1")
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	text = text:gsub("|T.-|t", ""):gsub("|A.-|a", "")
	text = text:gsub("|K.-|k", "?")
	return (text:gsub("||", "|"))
end

function Chat:CopyChat(chatFrame)
	chatFrame = chatFrame or SELECTED_CHAT_FRAME or DEFAULT_CHAT_FRAME
	local count = chatFrame:GetNumMessages()
	local lines = {}
	for index = math.max(1, count - COPY_LINES + 1), count do
		local text = chatFrame:GetMessageInfo(index)
		if type(text) == "string" and not ns.Secret(text) then
			lines[#lines + 1] = PlainText(text)
		end
	end
	ns.ShowEditWindow("ChatCopy", L.CHAT_COPY, table.concat(lines, "\n"), CLOSE, nil, L.CHAT_COPY_HINT)
end

local function CreateCopyButton(chatFrame)
	local button = CreateFrame("Button", nil, chatFrame)
	button:SetSize(18, 18)
	button:SetPoint("TOPRIGHT", chatFrame.Background or chatFrame, "TOPRIGHT", -24, -2)
	button:SetFrameLevel(chatFrame:GetFrameLevel() + 5)
	ns.StyleCopyButton(button)
	button:SetScript("OnClick", ns.Measured("Chat: copy click", function()
		Chat:CopyChat(chatFrame)
	end))
	button:SetScript("OnEnter", ns.Measured("Chat: copy tooltip", function(self)
		ns.SetCopyHot(self, true)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip_SetTitle(GameTooltip, L.CHAT_COPY)
		GameTooltip_AddInstructionLine(GameTooltip, L.CHAT_COPY_CLICK)
		GameTooltip:Show()
	end))
	button:SetScript("OnLeave", function(self)
		ns.SetCopyHot(self, false)
		GameTooltip_Hide()
	end)
	button:SetAlpha(0)
	copyButtons[chatFrame] = button
	return button
end

-- Visible like the tab labels: while the mouse is over the chat.
local function SetCopyShown(chatFrame, shown)
	local button = copyButtons[chatFrame]
	if button then
		button:SetShown(Chat.db.copyButton)
		button:SetAlpha(shown and 1 or 0)
	end
end

local function StyleChatFrame(chatFrame)
	if not chatFrame or styled[chatFrame] then
		return
	end
	styled[chatFrame] = true
	StyleFont(chatFrame)
	StyleTab(_G[chatFrame:GetName() .. "Tab"])
	HookTab(_G[chatFrame:GetName() .. "Tab"])
	StyleEditBox(chatFrame)
	HookEdges(chatFrame)
	EnableWheel(chatFrame)
	HookHistory(chatFrame.editBox)
	HookLog(chatFrame)
	if chatFrame.GetMessageInfo then
		CreateCopyButton(chatFrame)
		SetCopyShown(chatFrame, chatFrame.hasBeenFaded)
	end
end

local function StyleAll()
	for _, name in ipairs(CHAT_FRAMES) do
		StyleChatFrame(_G[name])
	end
end

function Chat:ApplyTransparency(force)
	if not self.db.transparent then
		return
	end
	if self.cdb.transparencyApplied and not force then
		return
	end
	for _, name in ipairs(CHAT_FRAMES) do
		local frame = _G[name]
		if frame and frame:GetID() <= Constants.ChatFrameConstants.MaxChatWindows then
			FCF_SetWindowAlpha(frame, 0)
		end
	end
	self.cdb.transparencyApplied = true
	self.appliedThisSession = true
end

-- For the Chat*.lua files loaded after this one.
P.RestoreLog = RestoreLog
P.SetCopyShown = SetCopyShown
P.SetTabsShown = SetTabsShown
P.StyleAll = StyleAll
P.StyleFont = StyleFont
P.UpdateEdges = UpdateEdges
P.UpdateHistoryMode = UpdateHistoryMode
P.UpdateWheels = UpdateWheels
P.copyButtons = copyButtons
