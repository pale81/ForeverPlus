-- Moments: a screenshot when a boss dies and at a level-up (without the interface), and a fanfare at a level-up.
local _, ns = ...
local L = ns.L

-- Victory sounds of the game that last (not the short toasts): boss defeated, PvP rank up, a keystone run with a new
-- record or done, the end of a scenario, the celebration of a covenant choice. Key in SOUNDKIT, name in the menu.
local SOUNDS = {
	{ "UI_RAID_BOSS_DEFEATED", "MOMENTS_SOUND_BOSS" },
	{ "UI_PVP_HONOR_PRESTIGE_RANK_UP", "MOMENTS_SOUND_PVP" },
	{ "UI_70_CHALLENGE_MODE_NEW_RECORD", "MOMENTS_SOUND_RECORD" },
	{ "UI_70_CHALLENGE_MODE_COMPLETE_NO_UPGRADE", "MOMENTS_SOUND_KEYSTONE" },
	{ "UI_SCENARIO_ENDING", "MOMENTS_SOUND_SCENARIO" },
	{ "UI_COVENANT_CHOICE_CELEBRATION_ANIMATION_BASTION", "MOMENTS_SOUND_CELEBRATION" },
}
local DEFAULT_SOUND = "UI_RAID_BOSS_DEFEATED"

local Moments = ns:NewModule("Moments", {
	title = L.MOMENTS_TITLE,
	order = 5.36,
	defaults = {
		shotBoss = false,
		shotLevel = false,
		shotHideUI = true,
		shotCaption = true,
		levelSound = true,
		levelSoundKit = "UI_RAID_BOSS_DEFEATED",
	},
})

-- The chosen sound, or the first one when the saved choice is no longer in the list (the short ones were removed).
function Moments.SoundKey(saved)
	for _, sound in ipairs(SOUNDS) do
		if sound[1] == saved then
			return saved
		end
	end
	return DEFAULT_SOUND
end

local SHOT_DELAY = 1 -- seconds: the message of the game (level reached, boss defeated) is on the screen by then
local SHOT_GAP = 5 -- a boss ends with two events (ENCOUNTER_END, BOSS_KILL): one picture
local lastShot

-- Whether a picture is due now (now: GetTime()); remembers it.
function Moments.ShotDue(now)
	if lastShot and now - lastShot < SHOT_GAP then
		return false
	end
	lastShot = now
	return true
end

-- The interface is only see-through for the picture (alpha, allowed in combat; hiding UIParent is not), the
-- messages of the game stay: the level-up toast and the boss banner.
local RESTORE_AFTER = 3 -- seconds: the interface comes back even when the game reports no picture
local hidden, restoringMinimap

local function MinimapForbidden(minimap)
	local forbidden = minimap:IsForbidden()
	return ns.Secret(forbidden) or forbidden
end

local function MinimapCombatLocked(minimap)
	if not InCombatLockdown() then return false end
	local protected = minimap:IsProtected()
	return ns.Secret(protected) or protected
end

-- The blips of the minimap (player arrow, quests, nodes) ignore alpha: the Minimap widget itself is hidden.
local function VisibleMinimap()
	if not Minimap or MinimapForbidden(Minimap) or MinimapCombatLocked(Minimap) then
		return
	end
	local shown = Minimap:IsShown()
	if not ns.Secret(shown) and shown == true then return Minimap end
end

function Moments.HideUI()
	if hidden then
		return
	end
	local minimap = VisibleMinimap()
	hidden = { alpha = UIParent:GetAlpha(), kept = {}, minimap = minimap or (restoringMinimap and restoringMinimap.minimap) }
	restoringMinimap = nil
	for _, frame in pairs({ EventToastManagerFrame, BossBanner }) do -- pairs: a frame the client lacks is nil
		hidden.kept[frame] = frame:IsIgnoringParentAlpha()
		frame:SetIgnoreParentAlpha(true)
	end
	UIParent:SetAlpha(0)
	if minimap then
		minimap:Hide()
	end
end

local caption -- the level-up caption frame, built on first use
local toastAlpha -- while the caption is shown: the alpha of the game's level-up message (it says the same)
local restoreToken

local RestoreInterface = ns.Measured("Moments: restore interface", function(shot)
	UIParent:SetAlpha(shot.alpha)
	for frame, ignore in pairs(shot.kept) do
		frame:SetIgnoreParentAlpha(ignore)
	end
end)

local function RestoreMinimap(shot)
	if restoringMinimap ~= shot then return end
	local minimap = shot.minimap
	if MinimapForbidden(minimap) then
		restoringMinimap = nil
		return
	end
	if MinimapCombatLocked(minimap) then
		ns.RunOutOfCombat(function()
			ns.NextFrame("Moments: restore minimap", function() RestoreMinimap(shot) end)
		end)
		return
	end
	restoringMinimap = nil
	minimap:Show()
end

function Moments.ShowUI()
	restoreToken = nil
	if caption and caption:IsShown() then
		caption:Hide()
	end
	if toastAlpha then
		EventToastManagerFrame:SetAlpha(toastAlpha)
		toastAlpha = nil
	end
	if not hidden then
		return
	end
	local shot = hidden
	RestoreInterface(shot)
	hidden = nil
	if shot.minimap then
		restoringMinimap = shot
		ns.NextFrame("Moments: restore minimap", function() RestoreMinimap(shot) end)
	end
end

local REFLECTIONS = 12 -- L.MOMENTS_REFLECT_1 … _12: one short thought per level, in turn

-- The texts of the level-up caption: congratulation, level, details (time on the level before and the place, each
-- left out when unknown; "" without both) and a short thought. seconds: played time on the level before.
function Moments.CaptionTexts(level, seconds, zone, subzone)
	local details = {}
	if type(seconds) == "number" and seconds > 0 then
		details[#details + 1] = L.MOMENTS_CAPTION_TIME:format(SecondsToTime(seconds, true, false, 3), level - 1)
	end
	if type(zone) == "string" and zone ~= "" then
		local place = type(subzone) == "string" and subzone ~= "" and subzone ~= zone and subzone .. ", " .. zone or zone
		details[#details + 1] = place
	end
	local thought = L["MOMENTS_REFLECT_" .. ((level - 1) % REFLECTIONS + 1)]
	return L.MOMENTS_CAPTION_CONGRATS, L.MOMENTS_CAPTION_LEVEL:format(level), table.concat(details, "  ·  "),
		L.MOMENTS_CAPTION_QUOTE:format(thought)
end

local GOLD = { 1, 0.82, 0.25 }

-- A strip that fades out to both sides (two halves with opposite gradients).
local function FadedStrip(frame, layer, height, r, g, b, a)
	local halves = {}
	for i, side in ipairs({ "LEFT", "RIGHT" }) do
		local half = frame:CreateTexture(nil, layer)
		half:SetColorTexture(1, 1, 1, 1)
		half:SetHeight(height)
		half:SetPoint(side)
		half:SetPoint(i == 1 and "RIGHT" or "LEFT", frame, "CENTER")
		local clear, full = CreateColor(r, g, b, 0), CreateColor(r, g, b, a)
		half:SetGradient("HORIZONTAL", i == 1 and clear or full, i == 1 and full or clear)
		halves[i] = half
	end
	return halves
end

local function CaptionText(frame, font, size, r, g, b)
	local text = frame:CreateFontString(nil, "OVERLAY")
	text:SetFont(font, size, "OUTLINE")
	text:SetTextColor(r, g, b)
	text:SetShadowColor(0, 0, 0, 0.9)
	text:SetShadowOffset(2, -2)
	return text
end

local function BuildCaption()
	local frame = CreateFrame("Frame", nil, UIParent)
	frame:SetFrameStrata("FULLSCREEN_DIALOG")
	frame:SetIgnoreParentAlpha(true) -- stays on the picture while the interface is see-through
	frame:SetSize(1000, 232)
	FadedStrip(frame, "BACKGROUND", 232, 0, 0, 0, 0.72)
	for _, edge in ipairs({ "TOP", "BOTTOM" }) do
		for _, half in ipairs(FadedStrip(frame, "BORDER", 2, GOLD[1], GOLD[2], GOLD[3], 0.95)) do
			half:SetPoint(edge, 0, edge == "TOP" and -14 or 14)
		end
	end
	frame.congrats = CaptionText(frame, "Fonts\\FRIZQT__.TTF", 17, GOLD[1], GOLD[2], GOLD[3])
	frame.congrats:SetPoint("TOP", 0, -28)
	frame.level = CaptionText(frame, "Fonts\\MORPHEUS.TTF", 54, 1, 0.9, 0.55)
	frame.level:SetPoint("TOP", frame.congrats, "BOTTOM", 0, -4)
	frame.who = CaptionText(frame, "Fonts\\FRIZQT__.TTF", 21, 1, 1, 1)
	frame.who:SetPoint("TOP", frame.level, "BOTTOM", 0, -6)
	frame.time = CaptionText(frame, "Fonts\\FRIZQT__.TTF", 15, 0.86, 0.86, 0.86)
	frame.time:SetPoint("TOP", frame.who, "BOTTOM", 0, -8)
	frame.quote = CaptionText(frame, "Fonts\\FRIZQT__.TTF", 14, GOLD[1], GOLD[2], GOLD[3])
	frame.quote:SetAlpha(0.85)
	frame.quote:SetPoint("TOP", frame.time, "BOTTOM", 0, -10)
	frame:Hide()
	return frame
end

-- Congratulation, the new level, name and class, the time on the level before, the place and a short thought:
-- in the lower third of the picture, instead of the game's level-up message (and the time line of Info below it).
function Moments.ShowCaption(shot)
	caption = caption or BuildCaption()
	local congrats, level, details, thought = Moments.CaptionTexts(shot.level, shot.seconds, GetZoneText(), GetSubZoneText())
	local className, classFile = UnitClass("player")
	local color = classFile and C_ClassColor.GetClassColor(classFile)
	local name = UnitName("player") or ""
	caption.congrats:SetText(congrats)
	caption.level:SetText(level)
	caption.who:SetText((color and color:WrapTextInColorCode(name) or name) .. "  ·  " .. (className or ""))
	caption.time:SetText(details)
	caption.quote:SetText(thought)
	if EventToastManagerFrame and not toastAlpha then
		toastAlpha = EventToastManagerFrame:GetAlpha()
		EventToastManagerFrame:SetAlpha(0)
	end
	caption:ClearAllPoints()
	caption:SetPoint("CENTER", UIParent, "CENTER", 0, -UIParent:GetHeight() * 0.27)
	caption:Show()
end

-- shot: the level-up caption ({ level, seconds }), nil for a picture without one.
local function TakeShot(shot)
	if not Moments.db.shotHideUI and not shot then
		Screenshot()
		return
	end
	if Moments.db.shotHideUI then
		Moments.HideUI()
	end
	if shot then
		Moments.ShowCaption(shot)
	end
	local token = {}
	restoreToken = token
	-- one frame later: the picture shows the frame drawn without the interface and with the caption
	ns.After("Moments: screenshot without interface", 0, Screenshot)
	ns.After("Moments: show interface", RESTORE_AFTER, function()
		if restoreToken == token then Moments.ShowUI() end
	end)
end

-- Info asks the server for the played time one second after a level-up; the picture waits for it this long at most.
local LEVEL_TIME_WAIT = 4
local pending -- the level-up picture waiting for the time on the level before: { level, seconds, waited }

local function TakePending()
	local shot = pending
	pending = nil
	if shot then
		TakeShot(shot)
	end
end

-- Called by Info when the time on the finished level is known (level: the level reached).
function Moments.LevelTimeKnown(level, seconds)
	if pending and pending.level == level then
		pending.seconds = seconds
		if pending.waited then
			TakePending()
		end
	end
end

local function Shoot(shot)
	if not Moments.ShotDue(GetTime()) then
		return
	end
	if not shot then
		ns.After("Moments: screenshot", SHOT_DELAY, TakeShot)
		return
	end
	pending = shot
	ns.After("Moments: screenshot", SHOT_DELAY, function()
		if pending == shot then
			if shot.seconds then
				TakePending()
			else
				shot.waited = true
			end
		end
	end)
	ns.After("Moments: level time timeout", LEVEL_TIME_WAIT, function()
		if pending == shot then
			TakePending()
		end
	end)
end

function Moments.PlayLevelSound()
	Moments.db.levelSoundKit = Moments.SoundKey(Moments.db.levelSoundKit)
	local kit = SOUNDKIT[Moments.db.levelSoundKit]
	if kit then
		PlaySound(kit, "Master")
	end
end

function Moments:Apply()
	local db = self.db
	local withCaption = db.shotLevel and db.shotCaption
	ns.levelTimeListener = withCaption and Moments.LevelTimeKnown or nil
	self:ToggleEvent("PLAYER_LEVEL_UP", db.shotLevel or db.levelSound, function(_, _, level)
		if db.levelSound then
			Moments.PlayLevelSound()
		end
		if db.shotLevel then
			Shoot(withCaption and type(level) == "number" and not ns.Secret(level) and { level = level } or nil)
		end
	end)
	-- success: 1 when the boss died (0 after a wipe).
	self:ToggleEvent("ENCOUNTER_END", db.shotBoss, function(_, _, _, _, _, _, success)
		if not ns.Secret(success) and success == 1 then
			Shoot()
		end
	end)
	self:ToggleEvent("BOSS_KILL", db.shotBoss, function() Shoot() end)
	local restore = db.shotHideUI and (db.shotBoss or db.shotLevel) or withCaption
	self:ToggleEvent("SCREENSHOT_SUCCEEDED", restore, Moments.ShowUI)
	self:ToggleEvent("SCREENSHOT_FAILED", restore, Moments.ShowUI)
end

function Moments:OnLogin()
	self:Apply()
end

function Moments:OnOptionChanged(key)
	self:Apply()
	if key == "levelSoundKit" then
		Moments.PlayLevelSound()
	end
end

Moments.options = {
	{ key = "shotBoss", type = "toggle", name = L.MOMENTS_SHOT_BOSS, desc = L.MOMENTS_SHOT_BOSS_DESC, new = true },
	{ key = "shotLevel", type = "toggle", name = L.MOMENTS_SHOT_LEVEL, desc = L.MOMENTS_SHOT_LEVEL_DESC, new = true },
	{ key = "shotCaption", type = "toggle", name = L.MOMENTS_SHOT_CAPTION, desc = L.MOMENTS_SHOT_CAPTION_DESC, parent = "shotLevel", new = true },
	{ key = "shotHideUI", type = "toggle", name = L.MOMENTS_SHOT_HIDE_UI, desc = L.MOMENTS_SHOT_HIDE_UI_DESC, new = true },
	{ key = "levelSound", type = "toggle", name = L.MOMENTS_SOUND, desc = L.MOMENTS_SOUND_DESC, new = true },
	{ key = "levelSoundKit", type = "dropdown", name = L.MOMENTS_SOUND_KIT, parent = "levelSound", values = function()
		local values = {}
		for _, sound in ipairs(SOUNDS) do
			values[#values + 1] = { sound[1], L[sound[2]] }
		end
		return values
	end },
	{ type = "button", name = L.MOMENTS_SOUND_TEST, text = L.QUESTS_TEST, func = function()
		Moments.PlayLevelSound()
	end },
}
