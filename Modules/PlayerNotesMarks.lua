-- Friend and enemy marks in Blizzard's recent-allies and chat views.
local _, ns = ...
local Notes = ns:GetModule("PlayerNotes")

local CHAT_EVENTS = {
	CHAT_MSG_SAY = true, CHAT_MSG_YELL = true, CHAT_MSG_EMOTE = true, CHAT_MSG_TEXT_EMOTE = true,
	CHAT_MSG_WHISPER = true, CHAT_MSG_WHISPER_INFORM = true, CHAT_MSG_CHANNEL = true,
	CHAT_MSG_GUILD = true, CHAT_MSG_OFFICER = true,
	CHAT_MSG_PARTY = true, CHAT_MSG_PARTY_LEADER = true, CHAT_MSG_RAID = true, CHAT_MSG_RAID_LEADER = true,
	CHAT_MSG_RAID_WARNING = true, CHAT_MSG_INSTANCE_CHAT = true, CHAT_MSG_INSTANCE_CHAT_LEADER = true,
}

local function DecorateSender(event, decoratedName, _, sender, ...)
	if not CHAT_EVENTS[event] or type(decoratedName) ~= "string" or ns.Secret(decoratedName)
		or type(sender) ~= "string" or ns.Secret(sender) then
		return
	end
	if event == "CHAT_MSG_GUILD" then
		local discord = select(13, ...) -- chat event argument 15, after the sender and 12 more fields
		if ns.Secret(discord) then return end
		if type(discord) == "table" then
			local userID = discord.userID
			if ns.Secret(userID) or (userID and userID ~= 0) then return end
		end
	end
	local mark = Notes.GetMark(Notes.Get(Notes.KeyForName(sender)))
	-- The native sender-name filter changes only the hyperlink's display text.
	if mark then return decoratedName .. mark.chat end
end

local senderFilter = ns.MeasuredReturn("PlayerNotes: chat mark", DecorateSender)
local chatRegistered = false

function Notes:UpdateChatMarks()
	local on = self.db.enabled == true and self.db.chatMarks == true
	if on == chatRegistered or not ChatFrameUtil or type(ChatFrameUtil.AddSenderNameFilter) ~= "function"
		or type(ChatFrameUtil.RemoveSenderNameFilter) ~= "function" then
		return
	end
	if on then
		ChatFrameUtil.AddSenderNameFilter(senderFilter)
	else
		ChatFrameUtil.RemoveSenderNameFilter(senderFilter)
	end
	chatRegistered = on
end

local recentBoxes = {}
local rowMarks = setmetatable({}, { __mode = "k" })
local hookedTooltips = setmetatable({}, { __mode = "k" })

local function RecentMark(row)
	if not (Notes.db.enabled and Notes.db.recentMarks) then return end
	return Notes.GetMark(Notes.Get(Notes.RecentAllyKey(row.elementData)))
end

local function OnRecentAllyTooltip(row, tooltip)
	if not Notes.db.tooltip or tooltip:IsForbidden() then return end
	local mark = RecentMark(row)
	if mark then
		tooltip:AddLine(mark.tooltip, mark.color[1], mark.color[2], mark.color[3], true)
	end
end

local addRecentTooltip = ns.Measured("PlayerNotes: recent ally tooltip", OnRecentAllyTooltip)

local function UpdateRecentAllyRow(row)
	if row:IsForbidden() then return end
	local mark = RecentMark(row)
	local stripe = rowMarks[row]
	if not mark then
		if stripe then stripe:Hide() end
		return
	end
	if not stripe then
		stripe = row:CreateTexture(nil, "OVERLAY")
		stripe:SetWidth(3)
		stripe:SetPoint("TOPRIGHT", -1, -5)
		stripe:SetPoint("BOTTOMRIGHT", -1, 5)
		rowMarks[row] = stripe
	end
	stripe:SetColorTexture(mark.color[1], mark.color[2], mark.color[3], 1)
	stripe:Show()
	if not hookedTooltips[row] then
		local method = type(row.BuildTooltip) == "function" and "BuildTooltip" or "BuildRecentAllyTooltip"
		if type(row[method]) == "function" then
			hooksecurefunc(row, method, addRecentTooltip)
			hookedTooltips[row] = true
		end
	end
end

local function RegisterRecentBox(box)
	if not box or recentBoxes[box] or type(box.ForEachFrame) ~= "function" then return end
	recentBoxes[box] = true
	ScrollUtil.AddInitializedFrameCallback(box, ns.Measured("PlayerNotes: recent ally row", function(_, row)
		UpdateRecentAllyRow(row)
	end), Notes)
	box:ForEachFrame(UpdateRecentAllyRow)
end

function Notes:RefreshRecentAllyMarks()
	for box in pairs(recentBoxes) do
		box:ForEachFrame(UpdateRecentAllyRow)
	end
end

function Notes:InitializeRecentAllyMarks()
	ns.OnAddOnLoaded("Blizzard_SocialUI", function()
		local recent = SocialUIFrame and SocialUIFrame.RecentAlliesList
		RegisterRecentBox(recent and recent.ScrollBox)
	end)
	ns.OnAddOnLoaded("Blizzard_FriendsFrame", function()
		local recent = RecentAlliesFrame and RecentAlliesFrame.List
		RegisterRecentBox(recent and recent.ScrollBox)
	end)
end
