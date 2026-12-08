-- Visuals: quality frame on item buttons, iSquidMod end caps,
-- action button state colouring, outlined fonts and unit frame bar textures.
local addonName, ns = ...
local P = {} -- shared with the Visuals*.lua files after this one in ForeverPlus.toc
ns.VisualsPrivate = P
local L = ns.L

-- Blizzard's frame for action buttons without bar art, around buffs and
-- quest item buttons.
local ICON_FRAME_STYLE = "standalone"

local Visuals = ns:NewModule("Visuals", {
	title = L.VISUALS_TITLE,
	order = 9,
	defaults = {
		squid = "default",
		actionColors = true,
		colorRange = true,
		colorMana = true,
		colorUnusable = true,
		colorActiveBuff = true,
		paladinRecommendations = true,
		paladinSealRecommendation = true,
		shamanRecommendations = true,
		rogueRecommendations = true,
		warriorRecommendations = true,
		hunterRecommendations = true,
		druidRecommendations = true,
		combatBuffRecommendation = false,
		castsLeft = false,
		totemTimers = true,
		totemBarColors = true,
		totemRecallColors = true,
		auraActionFrame = true,
		bagActionFrame = false, -- thin line on grey and white items (looked odd in the bags: off, once reset for all)
		bagFrameOff = false,
		activeBuffExceptions = {}, -- spell name -> true: never greyed out
		unitBars = true,
		playerPortraitWheel = true,
		portraitModeFlash = true,
		portraitModeFlashSound = true,
		portraitModeAssignments = {},
		portraitModeDisabled = {},
		portraitModeIcons = {},
		playerDragon = "none",
		dragonScale = 100,
	},
	charDefaults = { playerPortraitMode = 1 },
})

local TOTEM_RECALL_BINDING = "CLICK MultiCastRecallSpellButton:LeftButton"
local TOTEM_SUMMON_BINDING = "CLICK MultiCastSummonSpellButton:LeftButton"
_G["BINDING_NAME_" .. TOTEM_RECALL_BINDING] = L.VISUALS_TOTEM_RECALL_BINDING
_G["BINDING_NAME_" .. TOTEM_SUMMON_BINDING] = L.VISUALS_TOTEM_SUMMON_BINDING

---------------------------------------------------------------------------
-- Item quality frame (like the tooltip frame) from "uncommon" upwards, soft grey for grey and white items (option)
---------------------------------------------------------------------------
local borders = setmetatable({}, { __mode = "k" })

-- Blizzard's IconQuestTexture (UI-Icon-QuestBorder / UI-Icon-QuestBang, 37x38) draws a thick golden
-- inner border (and overhangs 1 px at the bottom) that clashes with our crisp quality pixel border.
-- On uncommon+ items, silence IconQuestTexture via alpha and draw a clean "!" badge for quest starters.
local SyncQuestOverlay
do
	local QUEST_BANG_ICON = [[Interface\GossipFrame\AvailableQuestIcon]]
	local questHidden = setmetatable({}, { __mode = "k" })
	local questBangs = setmetatable({}, { __mode = "k" })
	local questBangShown = setmetatable({}, { __mode = "k" })

	local function QuestTexture(button)
		if button.IconQuestTexture then
			return button.IconQuestTexture
		end
		local parent = button.GetParent and button:GetParent()
		if parent and parent.Item == button and parent.IconQuestTexture then
			return parent.IconQuestTexture
		end
	end

	local function IsQuestStarter(button, questTex)
		local info = button.questItemInfo
		if type(info) == "table" and not ns.Secret(info) then
			local questID, isActive = info.questID, info.isActive
			if not ns.Secret(questID) and not ns.Secret(isActive) then
				return questID and not isActive and true or false
			end
		end
		if C_Container and C_Container.GetContainerItemQuestInfo then
			local bag = button.GetBagID and button:GetBagID() or (button.GetBankTabID and button:GetBankTabID())
			local slot = button.GetBankTabID and button.GetContainerSlotID and button:GetContainerSlotID()
				or (button.GetID and button:GetID())
			if type(bag) == "number" and type(slot) == "number" and not ns.Secret(bag) and not ns.Secret(slot) then
				local q = C_Container.GetContainerItemQuestInfo(bag, slot)
				if type(q) == "table" and not ns.Secret(q) then
					local questID, isActive = q.questID, q.isActive
					if not ns.Secret(questID) and not ns.Secret(isActive) then
						return questID and not isActive and true or false
					end
				end
			end
		end
		local parent = button.GetParent and button:GetParent()
		if parent and parent.Item == button and parent.GetSlotIndex and GetLootSlotInfo then
			local slotIndex = parent:GetSlotIndex()
			if type(slotIndex) == "number" and not ns.Secret(slotIndex) then
				local _, _, _, _, _, _, _, questID, isActive = GetLootSlotInfo(slotIndex)
				if not ns.Secret(questID) and not ns.Secret(isActive) then
					return questID and not isActive and true or false
				end
			end
		end
		if questTex and questTex.IsShown and questTex:IsShown() and questTex.GetTexture then
			local tex = questTex:GetTexture()
			if type(tex) == "string" and not ns.Secret(tex) then
				return tex == TEXTURE_ITEM_QUEST_BANG or tex:lower():find("questbang", 1, true) ~= nil
			end
		end
		return false
	end

	function SyncQuestOverlay(button, state)
		if state > 0 then
			local questTex = QuestTexture(button)
			if not questTex then
				return
			end
			if not questHidden[button] and questTex.SetAlpha then
				questTex:SetAlpha(0)
				questHidden[button] = questTex
			end
			local bang = IsQuestStarter(button, questTex)
			if questBangShown[button] ~= bang then
				questBangShown[button] = bang or nil
				local badge = questBangs[button]
				if bang and not badge and button.CreateTexture then
					badge = button:CreateTexture(nil, "OVERLAY", nil, 7)
					badge:SetTexture(QUEST_BANG_ICON)
					badge:SetSize(16, 16)
					badge:SetPoint("TOPLEFT", button, "TOPLEFT", 1, -1)
					questBangs[button] = badge
				end
				if badge then
					badge:SetShown(bang)
				end
			end
		elseif questHidden[button] or questBangShown[button] then
			local questTex = questHidden[button]
			if questTex and questTex.SetAlpha then
				questTex:SetAlpha(1)
			end
			questHidden[button] = nil
			questBangShown[button] = nil
			if questBangs[button] then
				questBangs[button]:Hide()
			end
		end
	end
end

-- Grey and white items in the bags and on the character: no frame is laid over the game's own slot art, only a
-- thin, translucent line a little inside the picture (option); from green upwards the crisp quality frame.
local soft = setmetatable({}, { __mode = "k" })
local glowState = setmetatable({}, { __mode = "k" })
local NEUTRAL = { [0] = { 0.6, 0.6, 0.6, 0.3 }, [1] = { 1, 1, 1, 0.3 } } -- poor, common

local function SoftBorder(button)
	local line = soft[button]
	if not line then
		local icon = button.Icon or button.icon or button
		local inner = CreateFrame("Frame", nil, button)
		inner:SetPoint("TOPLEFT", icon, "TOPLEFT", 2, -2)
		inner:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", -2, 2)
		inner:SetFrameLevel(button:GetFrameLevel() + 1)
		line = ns.CreatePixelBorder(inner, inner, 1, "OVERLAY", 7)
		soft[button] = line
	end
	return line
end

local function UpdateGlow(button, quality, forced)
	if not button or (button.IsForbidden and button:IsForbidden()) then
		return
	end
	local state = 0
	if quality and not button.CircleMask then
		if quality <= Enum.ItemQuality.Common then
			if (forced or button.GetBagID) and Visuals.db.bagActionFrame then
				state = quality == 0 and -1 or -2
			end
		elseif quality >= Enum.ItemQuality.Uncommon then
			state = quality
		end
	end
	SyncQuestOverlay(button, state)
	local prev = glowState[button] or 0
	if prev == state then
		return
	end
	glowState[button] = state
	local border = borders[button]
	if state < 0 then
		local color = NEUTRAL[quality] or NEUTRAL[1]
		SoftBorder(button):ShowColor(color[1], color[2], color[3], color[4])
		if prev > 0 and border then
			border:Hide()
		end
		return
	end
	if prev < 0 and soft[button] then
		soft[button]:Hide()
	end
	-- Round buttons (profession output) already get Blizzard's round quality ring.
	if state > 0 then
		if not border then
			-- Wide buttons (quest rewards: icon plus name) get the frame on the icon only.
			local icon = button.Icon or button.icon
			local anchor = button
			local iconWidth = icon and icon.GetWidth and ns.Number(icon:GetWidth(), 0) or 0
			if iconWidth > 0 and ns.Number(button:GetWidth(), 0) > iconWidth * 1.5 then
				anchor = icon
			end
			border = ns.CreatePixelBorder(button, anchor, 2, "OVERLAY", 7)
			borders[button] = border
		end
		-- GetItemQualityColor also returns the colour as text: only the three numbers go on.
		local r, g, b = C_Item.GetItemQualityColor(quality)
		border:ShowColor(r, g, b)
	elseif prev > 0 and border then
		border:Hide()
	end
end

-- For the bag buttons (ItemsBags.lua, called on every bag update) and the character slots (below).
function ns.FrameItemButton(button, quality)
	UpdateGlow(button, quality, true)
end

---------------------------------------------------------------------------
-- Player buffs get the action button frame and rounded icon corners
---------------------------------------------------------------------------
local framedAuras = setmetatable({}, { __mode = "k" })
local framedAuraContainers = setmetatable({}, { __mode = "k" })

local function SetAuraActionFrame(aura, icon, iconOwner)
	local state = framedAuras[aura]
	if not state then
		state = { icon = icon, borders = {}, applied = false }
		framedAuras[aura] = state
	end
	-- Blizzard adds a colored border for debuffs and an extra normal texture;
	-- leave the icon and countdown/count regions alone so the action-bar frame
	-- is the only frame around the image.
	for _, owner in ipairs({ aura, iconOwner }) do
		for _, key in ipairs({ "Border", "DebuffBorder", "NormalTexture", "normalTexture" }) do
			local region = owner[key]
			if region and region.SetAlpha and state.borders[region] == nil then
				local alpha = region.GetAlpha and region:GetAlpha()
				state.borders[region] = alpha == nil and 1 or alpha
			end
		end
	end
	if Visuals.db.auraActionFrame then
		for region in pairs(state.borders) do region:SetAlpha(0) end
		if not state.applied then
			ns.ApplyActionFrame(aura, icon, ICON_FRAME_STYLE, 7)
			state.applied = true
		end
		ns.SetActionFrameEnabled(aura, true)
	else
		for region, alpha in pairs(state.borders) do region:SetAlpha(alpha) end
		if state.applied then ns.SetActionFrameEnabled(aura, false) end
	end
end

local function FrameAuraButton(aura)
	if not aura or (aura.IsForbidden and aura:IsForbidden()) then
		return
	end
	local iconOwner = aura.Icon or aura.icon
	local icon = iconOwner
	if icon and type(icon.AddMaskTexture) ~= "function" then
		icon = icon.Icon or icon.Texture or icon.texture
	end
	if not icon or type(icon.AddMaskTexture) ~= "function" then return end
	SetAuraActionFrame(aura, icon, iconOwner)
end

local function FrameAuraButtons(container)
	if not container then return end
	for _, aura in ipairs(container.auraFrames or {}) do
		FrameAuraButton(aura)
	end
	-- Classic aura buttons may be named globals rather than stored in
	-- auraFrames; also catches buttons created after the initial login pass.
	for _, prefix in ipairs({ "BuffButton", "DebuffButton" }) do
		for index = 1, ns.Number(prefix == "BuffButton" and BUFF_MAX_DISPLAY or DEBUFF_MAX_DISPLAY, 40) do
			FrameAuraButton(_G[prefix .. index])
		end
	end
	for aura in pairs(framedAuras) do
		if aura.GetParent and aura:GetParent() == container then
			FrameAuraButton(aura)
			ns.SizeActionFrame(aura, ICON_FRAME_STYLE)
		end
	end
end

local function ResizeAuraFrames()
	for aura in pairs(framedAuras) do
		FrameAuraButton(aura)
		ns.SizeActionFrame(aura, ICON_FRAME_STYLE)
	end
end

local function FrameBuffs()
	for _, container in pairs({ BuffFrame, DebuffFrame }) do
		if container then
			FrameAuraButtons(container)
			if type(container.UpdateSize) == "function" and not framedAuraContainers[container] then
				framedAuraContainers[container] = true
				hooksecurefunc(container, "UpdateSize", ns.Measured("Visuals: aura container size", function()
					FrameAuraButtons(container)
					ResizeAuraFrames()
				end))
			end
		end
	end
end

---------------------------------------------------------------------------
-- Quest item buttons of the objective tracker get the same frame
---------------------------------------------------------------------------
local framedQuestItems = {}

local function FrameQuestItem(button)
	if not button.icon then
		return
	end
	-- Blizzard's own art (the round quest item ring, the action button
	-- template frame) is replaced by the action button art. The client can
	-- show it again when the button updates, so it is hidden on every call.
	if button.NormalTexture then
		button.NormalTexture:SetAlpha(0)
	end
	local pushed = button:GetPushedTexture()
	if pushed then
		pushed:SetAlpha(0)
	end
	-- A standalone action button (no bar) does not show the empty slot art.
	if button.SlotArt then
		button.SlotArt:Hide()
	end
	if not framedQuestItems[button] then
		framedQuestItems[button] = true
		ns.ApplyActionFrame(button, button.icon, ICON_FRAME_STYLE)
	end
	-- The icon of a fresh action button has no size yet (the client anchors
	-- it during the first layout pass); only the repeated sizing, like the
	-- buffs get, lets the frame appear in every case.
	ns.SizeActionFrame(button, ICON_FRAME_STYLE)
end

-- ForeverPlus' own action-style buttons (quest item, openables) get the same frame.
function ns.FrameActionButton(button)
	FrameQuestItem(button)
end

-- Item icons of quest rewards and quest log rewards. Their frame lies above
-- the button's own overlays: Blizzard's icon border (same size as the icon)
-- otherwise covers most of it. Sized on every display, the buttons are
-- laid out anew each time.
local REWARD_FRAME_LEVEL = 3

local function FrameQuestRewards()
	local rewardsFrame = QuestInfoFrame and QuestInfoFrame.rewardsFrame
	for _, button in ipairs(rewardsFrame and rewardsFrame.RewardButtons or {}) do
		if button.Icon then
			if not framedQuestItems[button] then
				framedQuestItems[button] = true
				ns.ApplyActionFrame(button, button.Icon, ICON_FRAME_STYLE, REWARD_FRAME_LEVEL)
			end
			ns.SizeActionFrame(button)
			-- Quality colour of the item on the frame.
			local quality
			if button.objectType == "item" and (button.type == "choice" or button.type == "reward") then
				local link = (QuestInfoFrame.questLog and GetQuestLogItemLink or GetQuestItemLink)(button.type, button:GetID())
				quality = link and not ns.Secret(link) and select(3, C_Item.GetItemInfo(link))
			end
			local r, g, b
			if quality and quality >= 1 then
				r, g, b = C_Item.GetItemQualityColor(quality)
			end
			ns.SetActionFrameColor(button, r, g, b)
		end
	end
end

local function HookQuestItems()
	if QuestInfo_Display then
		hooksecurefunc("QuestInfo_Display", ns.Measured("Visuals: quest rewards", FrameQuestRewards))
	end
	ns.OnAddOnLoaded("Blizzard_ObjectiveTracker", function()
		if QuestObjectiveItemButtonMixin and QuestObjectiveItemButtonMixin.SetUp then
			hooksecurefunc(QuestObjectiveItemButtonMixin, "SetUp", ns.Measured("Visuals: quest item button", FrameQuestItem))
		end
	end)
end

---------------------------------------------------------------------------
-- iSquidMod end caps (textures by Ganders & Imithat, original author SAM)
---------------------------------------------------------------------------
local SQUID_PATH = ([[Interface\AddOns\%s\Media\iSquidMod\]]):format(addonName)
local SQUID_SKINS = {
	"griffon", "lion", "diablo1", "diablo1_roth", "diablo2", "diablo2_roth", "diablo3crest",
	"murloc", "murloc2", "crest", "hordecrest", "orccrest", "allianzcrest", "nightelfcrest",
	"undeadcrest", "pandacrest", "druidcrest", "huntercrest", "magecrest", "magecrest2",
	"palacrest", "priestcrest", "roguecrest", "shamancrest", "shamancrest2", "warlockcrest",
	"warriorcrest", "dkcrest", "monkcrest", "crusadercrest", "axecrest", "worg", "bfmage",
	"panda", "pandakind", "swking", "draenei", "druidtree", "druidbear", "lichking",
	"nightelf", "onyxia", "orc", "orc2", "ysera", "drake", "wowlogo", "orbdaemon",
	"yulon", "xuen", "niuzao", "minichi", "minidroplet", "miniporcupette", "minisha",
	"minixuen", "miniyulon",
}

local squidTextures = {}

local function ApplySquid()
	local caps = MainActionBar and MainActionBar.EndCaps
	if not caps then
		return
	end
	local skin = Visuals.db.squid
	for index, cap in ipairs({ caps.LeftEndCap, caps.RightEndCap }) do
		if cap and cap.Texture then
			local custom = squidTextures[index]
			if not custom then
				custom = cap:CreateTexture(nil, "OVERLAY", nil, 6)
				custom:SetAllPoints(cap)
				squidTextures[index] = custom
			end
			if skin == "default" then
				cap.Texture:SetAlpha(1)
				custom:Hide()
			elseif skin == "hide" then
				cap.Texture:SetAlpha(0)
				custom:Hide()
			else
				cap.Texture:SetAlpha(0)
				custom:SetTexture(SQUID_PATH .. skin)
				if index == 1 then
					custom:SetTexCoord(0, 1, 0.35, 1)
				else
					custom:SetTexCoord(1, 0, 0.35, 1)
				end
				custom:Show()
			end
		end
	end
end

local function SquidValues()
	local values = { { "default", L.VISUALS_SQUID_DEFAULT }, { "hide", L.VISUALS_SQUID_HIDE } }
	for _, skin in ipairs(SQUID_SKINS) do
		values[#values + 1] = { skin, skin }
	end
	return values
end

-- For the Visuals*.lua files loaded after this one.
P.ApplySquid = ApplySquid
P.FrameBuffs = FrameBuffs
P.HookQuestItems = HookQuestItems
P.SquidValues = SquidValues
P.TOTEM_RECALL_BINDING = TOTEM_RECALL_BINDING
P.TOTEM_SUMMON_BINDING = TOTEM_SUMMON_BINDING
P.UpdateGlow = UpdateGlow
