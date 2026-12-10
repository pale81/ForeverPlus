-- Shift-wheel mode switcher on the player portrait with left-click toggle
-- and a right-click WoW-style window supporting drag-and-drop between modes.
local _, ns = ...
local P = {} -- shared with the PortraitModes*.lua files after this one in ForeverPlus.toc
ns.PortraitModesPrivate = P
local L = ns.L

local PortraitModes = {}
ns.PortraitModes = PortraitModes

local ROW_HIGHLIGHT = [[Interface\QuestFrame\UI-QuestTitleHighlight]]
local ICON_HIGHLIGHT = [[Interface\Buttons\ButtonHilight-Square]]
local ICON_SELECTED = [[Interface\Buttons\UI-ActionButton-Border]]
local PORTRAIT_SHADE = [[Interface\AddOns\ForeverPlus\Media\PortraitModeShade]]
local PLUS_UP = [[Interface\Buttons\UI-PlusButton-Up]]
local PLUS_DOWN = [[Interface\Buttons\UI-PlusButton-Down]]
local MINUS_UP = [[Interface\Buttons\UI-MinusButton-Up]]
local MINUS_DOWN = [[Interface\Buttons\UI-MinusButton-Down]]
local PLUS_HIGHLIGHT = [[Interface\Buttons\UI-PlusButton-Hilight]]

-- Slot 1 is always the standard Blizzard portrait; slots 2..6 use full-bleed
-- original Blizzard icons from the client (every ID verified in Data/MacroIcons.lua).
local MODES = {
	{ key = "normal" },
	{
		key = "wanderlust",
		name = L.WANDERLUST_TITLE,
		short = L.WANDERLUST_TITLE,
		icon = 237386,
		iconRotation = -math.rad(35),
		presets = { 237386, 456568, 134269, 134377, 134249, 134440, 237382, 413583, 132144, 135725 },
	},
	{
		key = "angler",
		name = L.HELPERS_FISHING_MODE,
		short = L.PORTRAIT_MODE_ANGLER_SHORT,
		icon = 643874,
		presets = { 643874, 136245, 132931, 132932, 236574, 236572, 133888, 774121, 612075, 133887 },
	},
	{
		key = "rp",
		name = L.PORTRAIT_MODE_RP,
		short = L.PORTRAIT_MODE_RP_SHORT,
		icon = 133740,
		presets = { 133740, 133460, 133458, 133735, 133742, 133743, 134328, 132920, 133736, 133739 },
	},
	{
		key = "berserker",
		name = L.PORTRAIT_MODE_BERSERKER,
		short = L.PORTRAIT_MODE_BERSERKER_SHORT,
		icon = 132400,
		presets = { 132400, 132397, 132403, 132393, 132355, 132277, 136009, 236364, 236304, 236303 },
	},
	{
		key = "guidingWind",
		name = L.WIND_TITLE,
		short = L.PORTRAIT_MODE_WIND_SHORT,
		icon = 236154,
		presets = { 236154, 136018, 132845, 136046, 136114, 132837, 1029585, 136022, 237001, 237007 },
	},
}
local MODE_BY_KEY = {}
for index, mode in ipairs(MODES) do
	mode.index = index
	MODE_BY_KEY[mode.key] = mode
end
local SELECTABLE_MODES = { MODES[2], MODES[3], MODES[4], MODES[5], MODES[6] }

local function ModuleOn(moduleName, key)
	local mod = ns:GetModule(moduleName)
	return mod and mod.db and mod.db[key] and true or false
end

local function SetModuleOn(moduleName, key, value)
	ns.SetOption(moduleName, key, value and true or false)
end

-- Draggable feature blocks that can belong to any of the five modes.
local FEATURES = {
	{
		key = "wanderlust",
		defaultMode = "wanderlust",
		name = L.WANDERLUST_TITLE,
		desc = L.WANDERLUST_DESC,
		modules = { Wanderlust = true },
		settings = { "enabled" },
		isOn = function() return ModuleOn("Wanderlust", "enabled") end,
		setOn = function(on) SetModuleOn("Wanderlust", "enabled", on) end,
		subOptions = {
			{ module = "Wanderlust", key = "softHide", name = L.WANDERLUST_SOFT_HIDE, desc = L.WANDERLUST_SOFT_HIDE_DESC },
			{ module = "Wanderlust", key = "minimapMouseover", name = L.WANDERLUST_MINIMAP, desc = L.WANDERLUST_MINIMAP_DESC },
			{ module = "Wanderlust", key = "hoverText", name = L.WANDERLUST_HOVER_TEXT, desc = L.WANDERLUST_HOVER_TEXT_DESC },
			{ module = "Wanderlust", key = "showChat", name = L.WANDERLUST_CHAT, desc = L.WANDERLUST_CHAT_DESC },
			{ module = "Wanderlust", key = "showBags", name = L.WANDERLUST_BAGS, desc = L.WANDERLUST_BAGS_DESC },
			{ module = "Wanderlust", key = "showBubbles", name = L.WANDERLUST_BUBBLES, desc = L.WANDERLUST_BUBBLES_DESC },
			{ module = "Wanderlust", key = "hideTeleports", name = L.WANDERLUST_TELEPORTS, desc = L.WANDERLUST_TELEPORTS_DESC },
			{ module = "Wanderlust", key = "showOnTarget", name = L.WANDERLUST_TARGET, desc = L.WANDERLUST_TARGET_DESC },
			{ module = "Wanderlust", key = "showProfessions", name = L.WANDERLUST_PROFESSIONS, desc = L.WANDERLUST_PROFESSIONS_DESC },
		},
	},
	{
		key = "guidingWind",
		defaultMode = "guidingWind",
		name = L.WIND_TITLE,
		desc = L.WIND_ENABLE_DESC,
		modules = { GuidingWind = true },
		settings = { "enabled", "preview" },
		isOn = function() return ModuleOn("GuidingWind", "enabled") end,
		setOn = function(on) SetModuleOn("GuidingWind", "enabled", on) end,
		subOptions = {
			{ module = "GuidingWind", key = "autoGusts", name = L.WIND_AUTO, desc = L.WIND_AUTO_DESC },
			{ module = "GuidingWind", key = "sensePulse", name = L.WIND_SENSE, desc = L.WIND_SENSE_DESC },
			{ module = "GuidingWind", key = "biomeParticles", name = L.WIND_BIOME, desc = L.WIND_BIOME_DESC },
			{ module = "GuidingWind", key = "sound", name = L.WIND_SOUND, desc = L.WIND_SOUND_DESC },
		},
		controls = {
			{
				module = "GuidingWind", key = "style",
				name = L.WIND_STYLE, desc = L.WIND_STYLE_DESC, default = "standard",
				choices = function()
					local list = {}
					for _, style in ipairs(ns:GetModule("GuidingWind").Styles()) do
						list[#list + 1] = { style.key, style.name }
					end
					return list
				end,
			},
			{
				module = "GuidingWind", key = "interval",
				name = L.WIND_INTERVAL, desc = L.WIND_INTERVAL_DESC,
				min = 5, max = 60, step = 1, default = 14,
				format = function(v) return L.WIND_INTERVAL_FMT:format(v) end,
				enabled = function() return ModuleOn("GuidingWind", "autoGusts") end,
			},
			{
				module = "GuidingWind", key = "strength",
				name = L.WIND_STRENGTH, desc = L.WIND_STRENGTH_DESC,
				min = 30, max = 100, step = 5, default = 75,
				format = function(v) return ("%d %%"):format(v) end,
			},
		},
		action = {
			text = L.WIND_PREVIEW_BUTTON,
			keepOpen = true,
			onClick = function()
				local wind = ns:GetModule("GuidingWind")
				if wind and wind.Preview then
					wind.Preview(0)
				end
			end,
		},
	},
	{
		key = "angler",
		defaultMode = "angler",
		name = L.HELPERS_FISHING_MODE,
		desc = L.HELPERS_FISHING_DESC,
		modules = { Helpers = true },
		settings = { "fishing", "fishingBearPreview", "fishingJournalOpen" },
		isOn = function() return ModuleOn("Helpers", "fishing") end,
		setOn = function(on) SetModuleOn("Helpers", "fishing", on) end,
		subOptions = {
			{ module = "Helpers", key = "fishingJournal", name = L.FISHING_JOURNAL_RECORD, desc = L.FISHING_JOURNAL_RECORD_DESC },
			{ module = "Helpers", key = "fishingEquip", name = L.HELPERS_FISHING_EQUIP, desc = L.HELPERS_FISHING_EQUIP_DESC },
			{ module = "Helpers", key = "fishingRestore", name = L.HELPERS_FISHING_RESTORE, desc = L.HELPERS_FISHING_RESTORE_DESC },
			{ module = "Helpers", key = "fishingHideUI", name = L.HELPERS_FISHING_HIDE_UI, desc = L.HELPERS_FISHING_HIDE_UI_DESC },
			{ module = "Helpers", key = "fishingSound", name = L.HELPERS_FISHING_SOUND, desc = L.HELPERS_FISHING_SOUND_DESC },
			{ module = "Helpers", key = "fishingBear", name = L.HELPERS_FISHING_BEAR, desc = L.HELPERS_FISHING_BEAR_DESC },
			{ module = "Helpers", key = "fishingBearSound", name = L.HELPERS_FISHING_BEAR_SOUND, desc = L.HELPERS_FISHING_BEAR_SOUND_DESC },
		},
		action = {
			text = L.FISHING_JOURNAL_OPEN,
			onClick = function() ns:GetModule("FishingJournal").Open() end,
		},
	},
	{
		key = "rpProfiles",
		defaultMode = "rp",
		expandedByDefault = true,
		name = L.RP_ENABLE,
		desc = L.RP_ENABLE_DESC,
		modules = { Roleplay = true },
		settings = { "enabled", "editProfile" },
		isOn = function() return ModuleOn("Roleplay", "enabled") end,
		setOn = function(on) SetModuleOn("Roleplay", "enabled", on) end,
		subOptions = {
			{ module = "Roleplay", key = "hoverTargetProfile", name = L.RP_HOVER_TARGET },
			{ module = "Roleplay", key = "compatibleProfiles", name = L.RP_COMPATIBILITY, desc = L.RP_COMPATIBILITY_DESC },
			{ module = "Roleplay", key = "unknownNames", name = L.RP_UNKNOWN_NAMES, desc = L.RP_UNKNOWN_NAMES_DESC },
			{ module = "Roleplay", key = "revealNpcNamesOnTalk", name = L.RP_REVEAL_NPC_ON_TALK, desc = L.RP_REVEAL_NPC_ON_TALK_DESC, new = true },
			{ module = "Roleplay", key = "hideQuestPlateIcons", name = L.RP_HIDE_QUEST_PLATE_ICONS, desc = L.RP_HIDE_QUEST_PLATE_ICONS_DESC, new = true },
			{ module = "Roleplay", key = "profileTooltip", name = L.RP_TOOLTIP },
			{ module = "Roleplay", key = "playerPortraitClick", name = L.RP_PLAYER_PORTRAIT_CLICK },
		},
		action = {
			text = L.RP_EDIT,
			onClick = function()
				local rp = ns:GetModule("Roleplay")
				if rp and rp.OpenEditor then
					rp.OpenEditor()
				end
			end,
		},
	},
	{
		key = "dialog",
		defaultMode = "rp",
		name = L.DIALOG_TITLE,
		desc = L.DIALOG_ENABLE_DESC,
		modules = { Dialog = true },
		settings = { "enabled" },
		isOn = function() return ModuleOn("Dialog", "enabled") end,
		setOn = function(on) SetModuleOn("Dialog", "enabled", on) end,
	},
	{
		key = "speechBubbles",
		defaultMode = "rp",
		name = L.SPEECH_TITLE,
		desc = L.SPEECH_ENABLE_DESC,
		modules = { SpeechBubbles = true },
		settings = { "enabled" },
		isOn = function() return ModuleOn("SpeechBubbles", "enabled") end,
		setOn = function(on) SetModuleOn("SpeechBubbles", "enabled", on) end,
	},
	{
		key = "chatEmotes",
		defaultMode = "rp",
		name = L.CHATEMOTES_TITLE,
		desc = L.CHATEMOTES_DESC,
		modules = { ChatEmotes = true },
		settings = { "enabled" },
		isOn = function() return ModuleOn("ChatEmotes", "enabled") end,
		setOn = function(on) SetModuleOn("ChatEmotes", "enabled", on) end,
	},
	{
		key = "camera",
		defaultMode = "rp",
		name = L.CAMERA_ENABLE,
		desc = L.CAMERA_ENABLE_DESC,
		modules = { Camera = true },
		settings = { "enabled" },
		isOn = function() return ModuleOn("Camera", "enabled") end,
		setOn = function(on) SetModuleOn("Camera", "enabled", on) end,
	},
	{
		key = "bloody",
		defaultMode = "berserker",
		name = L.PORTRAIT_FEATURE_BLOODY,
		desc = L.SOLO_PARTY_BLOODY_DESC,
		modules = { SoloParty = true },
		settings = { "bloody", "bloodyPreview" },
		isOn = function()
			return ModuleOn("SoloParty", "enabled") and ModuleOn("SoloParty", "criticals") and ModuleOn("SoloParty", "bloody")
		end,
		setOn = function(on)
			if on then
				SetModuleOn("SoloParty", "enabled", true)
				SetModuleOn("SoloParty", "criticals", true)
				SetModuleOn("SoloParty", "bloody", true)
			else
				SetModuleOn("SoloParty", "bloody", false)
				SetModuleOn("SoloParty", "enabled", false)
			end
		end,
		subOptions = {
			{ module = "SoloParty", key = "sounds", name = L.SOLO_PARTY_SOUNDS, desc = L.SOLO_PARTY_SOUNDS_DESC },
			{ module = "SoloParty", key = "effects", name = L.SOLO_PARTY_EFFECTS, desc = L.SOLO_PARTY_EFFECTS_DESC },
			{ module = "SoloParty", key = "critOwnTarget", name = L.SOLO_PARTY_CRIT_OWN_TARGET, desc = L.SOLO_PARTY_CRIT_OWN_TARGET_DESC },
		},
		action = {
			text = L.SOLO_PARTY_BLOODY_PREVIEW,
			keepOpen = true,
			onClick = function()
				local solo = ns:GetModule("SoloParty")
				if solo and solo.PreviewBloody then
					solo.PreviewBloody()
				end
			end,
		},
	},
	{
		key = "landing",
		defaultMode = "berserker",
		name = L.LANDING_ENABLE,
		desc = L.LANDING_ENABLE_DESC,
		modules = { Landing = true },
		settings = { "enabled" },
		isOn = function() return ModuleOn("Landing", "enabled") end,
		setOn = function(on) SetModuleOn("Landing", "enabled", on) end,
	},
	{
		key = "combatText",
		defaultMode = "berserker",
		name = L.COMBATTEXT_TITLE,
		desc = L.COMBATTEXT_ENABLE_DESC,
		modules = { CombatText = true },
		settings = { "enabled" },
		isOn = function() return ModuleOn("CombatText", "enabled") end,
		setOn = function(on) SetModuleOn("CombatText", "enabled", on) end,
	},
}

local ITEM_BY_KEY = {}
local SUB_ITEMS = {}
local WATCHED_MODULES = {}
-- Settings rows (option key or button id per module) that this window replaces in the settings panel.
local SETTINGS_OWNED = {}
for _, feature in ipairs(FEATURES) do
	ITEM_BY_KEY[feature.key] = feature
	for modName in pairs(feature.modules) do
		WATCHED_MODULES[modName] = true
		for _, key in ipairs(feature.settings or {}) do
			SETTINGS_OWNED[modName .. ":" .. key] = true
		end
	end
	for _, ctrl in ipairs(feature.controls or {}) do
		SETTINGS_OWNED[ctrl.module .. ":" .. ctrl.key] = true
	end
	if feature.subOptions then
		for _, sub in ipairs(feature.subOptions) do
			local modName, optKey = sub.module, sub.key
			sub.id = modName .. ":" .. optKey
			sub.parentKey = feature.key
			sub.isSub = true
			sub.isOn = function() return ModuleOn(modName, optKey) end
			sub.setOn = function(on) SetModuleOn(modName, optKey, on) end
			SUB_ITEMS[#SUB_ITEMS + 1] = sub
			SETTINGS_OWNED[sub.id] = true
			ITEM_BY_KEY[sub.id] = sub
			WATCHED_MODULES[modName] = true
		end
	end
end

local visualsModule
P.suppressOptionNotify = false

local function VisualsDB()
	local visuals = visualsModule or ns:GetModule("Visuals")
	if not visuals then return nil, nil end
	visualsModule = visuals
	if visuals.db then
		if type(visuals.db.portraitModeAssignments) ~= "table" then
			visuals.db.portraitModeAssignments = {}
		end
		if type(visuals.db.portraitModeDisabled) ~= "table" then
			visuals.db.portraitModeDisabled = {}
		end
		if type(visuals.db.portraitModeIcons) ~= "table" then
			visuals.db.portraitModeIcons = {}
		end
	end
	return visuals.db, visuals.cdb
end

local function ModeIcon(modeKey)
	local mode = MODE_BY_KEY[modeKey]
	if not mode then return nil end
	local db = VisualsDB()
	local custom = db and db.portraitModeIcons[modeKey]
	if type(custom) == "number" and custom > 0 then
		return custom
	end
	return mode.icon
end

local function ModeIconRotation(modeKey, icon)
	local mode = MODE_BY_KEY[modeKey]
	return mode and icon == mode.icon and mode.iconRotation or 0
end

local function FeatureMode(itemKey)
	local item = ITEM_BY_KEY[itemKey]
	if not item then return nil end
	local db = VisualsDB()
	local custom = db and db.portraitModeAssignments[itemKey]
	if custom and MODE_BY_KEY[custom] and custom ~= "normal" then
		return custom
	end
	if item.isSub then
		return FeatureMode(item.parentKey)
	end
	return item.defaultMode
end

local function IsDetachedSub(sub)
	return FeatureMode(sub.id) ~= FeatureMode(sub.parentKey)
end

local function FeatureSubOptions(feature, modeKey)
	if not feature.subOptions then return nil end
	local list = {}
	for _, sub in ipairs(feature.subOptions) do
		if FeatureMode(sub.id) == modeKey then
			list[#list + 1] = sub
		end
	end
	return list
end

local function ModeFeatures(modeKey)
	local list = {}
	for _, feature in ipairs(FEATURES) do
		if FeatureMode(feature.key) == modeKey then
			list[#list + 1] = feature
		end
	end
	for _, sub in ipairs(SUB_ITEMS) do
		if IsDetachedSub(sub) and FeatureMode(sub.id) == modeKey then
			list[#list + 1] = sub
		end
	end
	return list
end

-- Menu controls step a number between min and max, or walk through ctrl.choices()
-- ({ value, text } pairs, e.g. the wind style).
local function ChoiceIndex(ctrl, value)
	local list = ctrl.choices()
	for index, choice in ipairs(list) do
		if choice[1] == value then
			return index, list
		end
	end
	return 1, list
end

local function ControlRaw(ctrl)
	local mod = ns:GetModule(ctrl.module)
	return mod and mod.db and mod.db[ctrl.key]
end

local function ControlText(ctrl)
	local raw = ControlRaw(ctrl)
	if ctrl.choices then
		local index, list = ChoiceIndex(ctrl, raw == nil and ctrl.default or raw)
		return list[index] and list[index][2] or ""
	end
	local value = ns.Number(raw, ctrl.default)
	return ctrl.format and ctrl.format(value) or tostring(value)
end

-- Value one step (delta = 1 or -1) away, or nil at the end of the range.
local function ControlStep(ctrl, delta)
	local raw = ControlRaw(ctrl)
	if ctrl.choices then
		local index, list = ChoiceIndex(ctrl, raw == nil and ctrl.default or raw)
		local choice = list[index + delta]
		return choice and choice[1]
	end
	local current = ns.Number(raw, ctrl.default)
	local nextVal = math.max(ctrl.min, math.min(ctrl.max, current + delta * ctrl.step))
	if nextVal ~= current then
		return nextVal
	end
	return nil
end

local function ItemKey(item)
	return item.isSub and item.id or item.key
end

local function IsFeatureSelected(itemKey)
	local item = ITEM_BY_KEY[itemKey]
	local db = VisualsDB()
	local saved = db and db.portraitModeDisabled[itemKey]
	if saved ~= nil then
		return not saved
	end
	return not (item and item.defaultSelected == false)
end

local function ModeCounts(modeKey)
	local features = ModeFeatures(modeKey)
	local activeCount, selectedCount = 0, 0
	for _, feature in ipairs(features) do
		if IsFeatureSelected(ItemKey(feature)) then
			selectedCount = selectedCount + 1
			if feature.isOn() then
				activeCount = activeCount + 1
			end
		end
	end
	return activeCount, selectedCount, #features
end

local function IsModeActive(modeKey)
	local activeCount, selectedCount = ModeCounts(modeKey)
	return selectedCount > 0 and activeCount == selectedCount
end


---------------------------------------------------------------------------
-- Mode activation portrait flashes and natural-decay client sounds
---------------------------------------------------------------------------
local Flash = {
	frame = nil,
	activeMode = nil,
	profile = nil,
	elapsed = nil,
	baseSize = 720,
	gen = 0,
	handles = {},
	fileIndex = {},
	profiles = {
		wanderlust = {
			art = [[Interface\AddOns\ForeverPlus\Media\ModeBrann.tga]],
			fadeIn = 0.24,
			hold = 0.54,
			shrink = 0.87,
			startScale = 0.92,
			peakScale = 1.00,
			minScale = 0.04,
			maxAlpha = 0.50,
			sound1 = { kit = "IG_QUEST_LOG_OPEN", fallbackKit = 844 },
			sound2 = { delay = 0.22, files = { 982361, 982363, 982365, 982367 } },
		},
		rp = {
			art = [[Interface\AddOns\ForeverPlus\Media\ModeChromie.tga]],
			fadeIn = 0.22,
			hold = 0.48,
			shrink = 0.85,
			startScale = 0.94,
			peakScale = 1.00,
			minScale = 0.04,
			maxAlpha = 0.50,
			sound1 = { kit = "IG_SPELLBOOK_OPEN", fallbackKit = 829 },
			sound2 = { delay = 0.26, kit = "IG_WRITE_QUEST", fallbackKit = 3093 },
		},
		berserker = {
			artAlliance = [[Interface\AddOns\ForeverPlus\Media\ModeMuradin.tga]],
			artHorde = [[Interface\AddOns\ForeverPlus\Media\ModeGrommash.tga]],
			fadeIn = 0.14,
			hold = 0.42,
			shrink = 0.74,
			startScale = 0.84,
			peakScale = 1.04,
			minScale = 0.04,
			maxAlpha = 0.56,
			sound1 = { files = { 567473 } },
			sound2 = { delay = 0.18, files = { 567634, 1324858, 1324859 } },
		},
	},
}

function Flash.ArtPath(modeKey, variant)
	local profile = Flash.profiles[modeKey]
	if not profile then return nil end
	if profile.art then
		return profile.art
	end
	if variant == "grommash" then
		return profile.artHorde
	elseif variant == "muradin" then
		return profile.artAlliance
	end
	local faction = type(UnitFactionGroup) == "function" and UnitFactionGroup("player") or nil
	if faction and not ns.Secret(faction) and faction == "Horde" then
		return profile.artHorde
	end
	return profile.artAlliance
end

function Flash.StopSounds()
	Flash.gen = Flash.gen + 1
	for i = 1, #Flash.handles do
		if StopSound then
			StopSound(Flash.handles[i])
		end
		Flash.handles[i] = nil
	end
end

function Flash.PlaySoundSpec(spec, key)
	if not spec then return end
	local ok, handle
	if spec.files then
		if not PlaySoundFile then return end
		local idx = ((Flash.fileIndex[key] or 0) % #spec.files) + 1
		Flash.fileIndex[key] = idx
		ok, handle = PlaySoundFile(spec.files[idx], "SFX")
	elseif spec.kit or spec.fallbackKit then
		if not PlaySound then return end
		local kitID = (SOUNDKIT and spec.kit and SOUNDKIT[spec.kit]) or spec.fallbackKit
		if kitID then
			ok, handle = PlaySound(kitID, "SFX")
		end
	end
	if ok and handle then
		Flash.handles[#Flash.handles + 1] = handle
	end
end

function Flash.PlaySounds(modeKey, profile)
	Flash.StopSounds()
	local db = VisualsDB()
	if not (db and db.portraitModeFlashSound) then
		return
	end
	local gen = Flash.gen
	Flash.PlaySoundSpec(profile.sound1, modeKey .. ":1")
	if profile.sound2 then
		ns.After("PortraitModes: mode flash sound", profile.sound2.delay or 0.20, function()
			local cur = VisualsDB()
			if gen ~= Flash.gen or not (cur and cur.portraitModeFlashSound) then
				return
			end
			Flash.PlaySoundSpec(profile.sound2, modeKey .. ":2")
		end)
	end
end

function Flash.BaseSize()
	local width = ns.Number(UIParent and UIParent:GetWidth(), 1280)
	local height = ns.Number(UIParent and UIParent:GetHeight(), 720)
	local size = math.min(width, height) * 0.96
	return size > 0 and size or 720
end

function Flash.Apply(t)
	local profile = Flash.profile
	if not (profile and Flash.frame) then return end
	local alpha, scale
	local fadeIn, hold, shrink = profile.fadeIn, profile.hold, profile.shrink
	local peak = profile.peakScale or 1
	if t < fadeIn then
		local p = t / fadeIn
		local eased = 1 - (1 - p) * (1 - p)
		alpha = profile.maxAlpha * eased
		scale = profile.startScale + (peak - profile.startScale) * eased
	elseif t < fadeIn + hold then
		alpha = profile.maxAlpha
		if peak ~= 1 then
			local p = math.min(1, (t - fadeIn) / (hold * 0.5))
			scale = peak + (1 - peak) * (1 - (1 - p) * (1 - p))
		else
			scale = 1
		end
	else
		local p = math.min(1, (t - fadeIn - hold) / shrink)
		local eased = p * p * (0.4 + 0.6 * p)
		scale = 1 - (1 - profile.minScale) * eased
		alpha = profile.maxAlpha * (1 - p * p)
	end
	local size = Flash.baseSize * scale
	Flash.frame:SetSize(size, size)
	Flash.frame:SetAlpha(alpha)
end

function Flash.Hide()
	Flash.elapsed = nil
	Flash.activeMode = nil
	Flash.profile = nil
	if Flash.frame then
		ns.SetUpdate(Flash.frame, "PortraitModes: mode flash", nil)
		Flash.frame:SetAlpha(0)
		if Flash.frame:IsShown() then
			Flash.frame:Hide()
		end
	end
end

function Flash.Stop()
	Flash.StopSounds()
	Flash.Hide()
end

function Flash.OnUpdate(_, delta)
	local profile = Flash.profile
	if not (Flash.elapsed and profile) then
		Flash.Hide()
		return
	end
	Flash.elapsed = Flash.elapsed + (delta or 0)
	local total = profile.fadeIn + profile.hold + profile.shrink
	if Flash.elapsed >= total then
		-- Let mode sounds finish decaying naturally without cutting them off.
		Flash.Hide()
		return
	end
	Flash.Apply(Flash.elapsed)
end

function Flash.EnsureFrame()
	if Flash.frame then
		return Flash.frame
	end
	local frame = CreateFrame("Frame", "ForeverPlusModeFlash", UIParent)
	frame:SetFrameStrata("FULLSCREEN_DIALOG")
	frame:SetFrameLevel(100)
	frame:EnableMouse(false)
	if frame.SetIgnoreParentAlpha then
		frame:SetIgnoreParentAlpha(true)
	end
	frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	frame.art = frame:CreateTexture(nil, "OVERLAY")
	frame.art:SetAllPoints()
	frame:SetScript("OnHide", ns.Measured("PortraitModes: mode flash hide", Flash.Hide))
	frame:Hide()
	Flash.frame = frame
	return frame
end

function Flash.Show(modeKey, variant)
	local profile = Flash.profiles[modeKey]
	if not profile then return false end
	local helpers = ns:GetModule("Helpers")
	if helpers and helpers.StopBearFlash then
		helpers.StopBearFlash()
	end
	local frame = Flash.EnsureFrame()
	local art = Flash.ArtPath(modeKey, variant)
	frame.art:SetTexture(art)
	Flash.activeMode = modeKey
	Flash.profile = profile
	Flash.baseSize = Flash.BaseSize()
	Flash.elapsed = 0
	Flash.Apply(0)
	frame:Show()
	ns.SetUpdate(frame, "PortraitModes: mode flash", Flash.OnUpdate)
	Flash.PlaySounds(modeKey, profile)
	return true
end

function PortraitModes.StopFlash()
	Flash.Stop()
end

function PortraitModes.StopFlashSounds()
	Flash.StopSounds()
end

function PortraitModes.PreviewFlash(modeKey, variant)
	if modeKey == "angler" then
		local helpers = ns:GetModule("Helpers")
		if helpers and helpers.PreviewBear then
			helpers.PreviewBear()
			return true
		end
		return false
	elseif modeKey == "guidingWind" then
		local wind = ns:GetModule("GuidingWind")
		if wind and wind.Preview then
			return wind.Preview(0) and true or false
		end
		return false
	end
	return Flash.Show(modeKey, variant)
end

local function SetModeIcon(modeKey, iconID)
	local mode = MODE_BY_KEY[modeKey]
	local db = VisualsDB()
	if not (mode and db and modeKey ~= "normal") then return false end
	if type(iconID) ~= "number" or iconID <= 0 then return false end
	db.portraitModeIcons[modeKey] = (iconID ~= mode.icon) and iconID or nil
	P.UpdatePlayerPortrait()
	P.RefreshMenu()
	P.RefreshIconPicker()
	return true
end

local function ToggleMode(modeKey)
	if not MODE_BY_KEY[modeKey] or modeKey == "normal" then return end
	local wasActive = IsModeActive(modeKey)
	local target = not wasActive
	P.suppressOptionNotify = true
	for _, feature in ipairs(ModeFeatures(modeKey)) do
		if IsFeatureSelected(ItemKey(feature)) then
			feature.setOn(target)
		end
	end
	P.suppressOptionNotify = false
	if modeKey ~= "angler" then
		local db = VisualsDB()
		if not wasActive and target and IsModeActive(modeKey) then
			if db and db.portraitModeFlash then
				Flash.Show(modeKey)
			end
		elseif not target and Flash.activeMode == modeKey then
			Flash.Stop()
		end
	end
	P.UpdatePlayerPortrait()
	P.RefreshMenu()
end

local function SetFeatureSelected(itemKey, selected)
	local item = ITEM_BY_KEY[itemKey]
	local db = VisualsDB()
	if not (item and db) then return end
	local modeKey = FeatureMode(itemKey)
	local wasActive = IsModeActive(modeKey)
	local defaultOn = item.defaultSelected ~= false
	local disabled = not selected
	if disabled == (not defaultOn) then
		db.portraitModeDisabled[itemKey] = nil
	else
		db.portraitModeDisabled[itemKey] = disabled
	end
	if wasActive then
		P.suppressOptionNotify = true
		item.setOn(selected and true or false)
		P.suppressOptionNotify = false
	end
	P.UpdatePlayerPortrait()
	P.RefreshMenu()
end

local function MoveFeature(itemKey, targetModeKey)
	local item = ITEM_BY_KEY[itemKey]
	local db = VisualsDB()
	if not (item and db and MODE_BY_KEY[targetModeKey] and targetModeKey ~= "normal") then
		return false
	end
	local sourceModeKey = FeatureMode(itemKey)
	if sourceModeKey == targetModeKey then
		return false
	end
	local sourceWasActive = IsModeActive(sourceModeKey)
	local targetWasActive = IsModeActive(targetModeKey)
	local wasDetachedSub = item.isSub and IsDetachedSub(item)
	if item.isSub then
		local parentMode = FeatureMode(item.parentKey)
		if targetModeKey == parentMode then
			db.portraitModeAssignments[itemKey] = nil
			db.portraitModeDisabled[itemKey] = nil
		else
			db.portraitModeAssignments[itemKey] = targetModeKey
		end
	else
		db.portraitModeAssignments[itemKey] = (targetModeKey ~= item.defaultMode) and targetModeKey or nil
	end
	if IsFeatureSelected(itemKey) then
		P.suppressOptionNotify = true
		if targetWasActive and not sourceWasActive and (not item.isSub or IsDetachedSub(item)) then
			item.setOn(true)
		elseif sourceWasActive and not targetWasActive and (not item.isSub or wasDetachedSub) then
			item.setOn(false)
		end
		P.suppressOptionNotify = false
	end
	P.UpdatePlayerPortrait()
	P.RefreshMenu()
	return true
end

local function ResetAssignments()
	local db = VisualsDB()
	if not db then return end
	wipe(db.portraitModeAssignments)
	wipe(db.portraitModeDisabled)
	wipe(db.portraitModeIcons)
	P.UpdatePlayerPortrait()
	P.RefreshMenu()
	P.RefreshIconPicker()
end

local function HasCustomAssignments()
	local db = VisualsDB()
	if not db then return false end
	return next(db.portraitModeAssignments) ~= nil
		or next(db.portraitModeDisabled) ~= nil
		or next(db.portraitModeIcons) ~= nil
end

-- Settings that live in this window are left out of the settings panel (Core/Settings.lua). Without the
-- portrait switcher the window cannot be opened, so the panel then keeps showing them.
local function OwnsSetting(moduleName, key)
	if not (moduleName and key and SETTINGS_OWNED[moduleName .. ":" .. key]) then
		return false
	end
	local db = VisualsDB()
	return db ~= nil and db.playerPortraitWheel ~= false
end

-- Exposed helpers for unit tests and inspection.
PortraitModes.SETTINGS_OWNED = SETTINGS_OWNED
PortraitModes.OwnsSetting = OwnsSetting
PortraitModes.MODES = MODES
PortraitModes.FEATURES = FEATURES
PortraitModes.ModeIcon = ModeIcon
PortraitModes.SetModeIcon = SetModeIcon
PortraitModes.FeatureMode = FeatureMode
PortraitModes.ModeFeatures = ModeFeatures
PortraitModes.IsFeatureSelected = IsFeatureSelected
PortraitModes.ModeCounts = ModeCounts
PortraitModes.IsModeActive = IsModeActive
PortraitModes.ToggleMode = ToggleMode
PortraitModes.SetFeatureSelected = SetFeatureSelected
PortraitModes.MoveFeature = MoveFeature
PortraitModes.ResetAssignments = ResetAssignments

-- For the PortraitModes*.lua files loaded after this one.
P.ControlStep = ControlStep
P.ControlText = ControlText
P.FeatureMode = FeatureMode
P.FeatureSubOptions = FeatureSubOptions
P.HasCustomAssignments = HasCustomAssignments
P.ICON_HIGHLIGHT = ICON_HIGHLIGHT
P.ICON_SELECTED = ICON_SELECTED
P.ITEM_BY_KEY = ITEM_BY_KEY
P.IsFeatureSelected = IsFeatureSelected
P.IsModeActive = IsModeActive
P.ItemKey = ItemKey
P.MINUS_DOWN = MINUS_DOWN
P.MINUS_UP = MINUS_UP
P.MODES = MODES
P.MODE_BY_KEY = MODE_BY_KEY
P.ModeCounts = ModeCounts
P.ModeFeatures = ModeFeatures
P.ModeIcon = ModeIcon
P.ModeIconRotation = ModeIconRotation
P.ModuleOn = ModuleOn
P.MoveFeature = MoveFeature
P.PLUS_DOWN = PLUS_DOWN
P.PLUS_HIGHLIGHT = PLUS_HIGHLIGHT
P.PLUS_UP = PLUS_UP
P.PORTRAIT_SHADE = PORTRAIT_SHADE
P.PortraitModes = PortraitModes
P.ROW_HIGHLIGHT = ROW_HIGHLIGHT
P.ResetAssignments = ResetAssignments
P.SELECTABLE_MODES = SELECTABLE_MODES
P.SetFeatureSelected = SetFeatureSelected
P.SetModeIcon = SetModeIcon
P.SetModuleOn = SetModuleOn
P.ToggleMode = ToggleMode
P.VisualsDB = VisualsDB
P.WATCHED_MODULES = WATCHED_MODULES
