-- Player notes: a note and a mark (enemy or friend) for other players, set from their right-click menu. The note
-- stands in their tooltip with the time they were last seen; marked enemies give a warning when they come close
-- (nameplate, target or mouseover), at most once every few minutes per player.
local _, ns = ...
local L = ns.L

local Notes = ns:NewModule("PlayerNotes", {
	title = L.NOTES_TITLE,
	order = 11.9,
	defaults = {
		enabled = true, tooltip = true, enemyWarn = true, enemySound = true, enemySoundChoice = "warning",
		socialTab = true, recentMarks = true, chatMarks = true,
	},
})

local WARN_PAUSE = 300 -- seconds between two warnings about the same player
local MENUS = { "PLAYER", "ENEMY_PLAYER", "PARTY", "RAID_PLAYER", "FRIEND", "CHAT_ROSTER", "TARGET", "FOCUS",
	"COMMUNITIES_WOW_MEMBER", "COMMUNITIES_GUILD_MEMBER", "GUILD", "RECENT_ALLY", "RECENT_ALLY_OFFLINE" }
local MARKS = {
	enemy = { label = L.NOTES_ENEMY, color = { 1, 0.35, 0.3 }, atlas = "common-icon-redx" },
	friend = { label = L.NOTES_FRIEND, color = { 0.4, 0.9, 0.4 }, atlas = "common-icon-checkmark" },
}
for _, mark in pairs(MARKS) do
	local r, g, b = unpack(mark.color)
	mark.chat = (" |cff%02x%02x%02x[%s]|r"):format(math.floor(r * 255), math.floor(g * 255), math.floor(b * 255), mark.label)
	mark.tooltip = ("|A:%s:12:12|a %s"):format(mark.atlas, mark.label)
end
local warned = {}

local function FoldCase(text)
	return C_Intl and type(C_Intl.FoldCase) == "function" and C_Intl.FoldCase(text) or text:lower()
end

local function NormalizeRealm(realm)
	return (realm:gsub("[%s'%-]", ""))
end

local function UsesRegionalNames()
	return type(RegionalUniqueNamesEnabled) == "function" and RegionalUniqueNamesEnabled() == true
end

---------------------------------------------------------------------------
-- Pure logic
---------------------------------------------------------------------------
-- "name-realm" in lower case; an empty realm is the player's own.
function Notes.Key(name, realm, ownRealm)
	if type(name) ~= "string" or ns.Secret(name) or ns.Secret(realm) or name == "" then return end
	local base, inName = name:match("^([^%-]+)%-(.+)$")
	if base then name, realm = base, inName end
	realm = type(realm) == "string" and realm ~= "" and realm or ownRealm or ""
	return FoldCase(name .. "-" .. NormalizeRealm(realm))
end

-- Whether a marked enemy is worth a warning now (and the next allowed time is remembered).
function Notes.ShouldWarn(entry, key, now, last)
	if type(entry) ~= "table" or entry.tag ~= "enemy" then return false end
	if last[key] and now - last[key] < WARN_PAUSE then return false end
	last[key] = now
	return true
end

---------------------------------------------------------------------------
-- Storage
---------------------------------------------------------------------------
local function Store()
	if type(ns.db.playerNotes) ~= "table" then ns.db.playerNotes = {} end
	return ns.db.playerNotes
end

local function OwnRealm()
	local realm = GetRealmName()
	return type(realm) == "string" and not ns.Secret(realm) and realm or ""
end

function Notes.Get(key)
	local entry = key and Store()[key]
	return type(entry) == "table" and entry or nil
end

function Notes.GetMark(entry)
	return entry and MARKS[entry.tag]
end

local indexedStore, regionalAliases

local function RegionalAlias(store, name)
	if indexedStore ~= store then
		indexedStore, regionalAliases = store, {}
		for key, entry in pairs(store) do
			local fullName = type(key) == "string" and key:match("^([^%-]+ [^%-]+)%-")
			if fullName and type(entry) == "table" then
				-- A previous realm-qualified entry can be used if it is unambiguous.
				if regionalAliases[fullName] == nil then
					regionalAliases[fullName] = key
				else
					regionalAliases[fullName] = false
				end
			end
		end
	end
	return regionalAliases[FoldCase(name)]
end

function Notes.KeyForName(name, realm)
	if type(name) ~= "string" or ns.Secret(name) or ns.Secret(realm) or name == "" then return end
	local ownRealm = OwnRealm()
	if not UsesRegionalNames() then return Notes.Key(name, realm, ownRealm) end

	-- Forever's regional names include the surname. Chat can still append an internal realm.
	name = name:match("^([^%-]+)%-") or name
	local key = Notes.Key(name, nil, ownRealm)
	local store = ns.db.playerNotes
	local first, surname = name:match("^(%S+) (%S+)$")
	if first and type(store) == "table" and type(store[key]) ~= "table" then
		-- Older unit menus treated the surname returned by UnitFullName as a realm.
		local legacy = Notes.Key(first, surname)
		if type(store[legacy]) == "table" then return legacy end
		return RegionalAlias(store, name) or key
	end
	return key
end

function Notes.RecentAllyKey(data)
	if type(data) ~= "table" or ns.Secret(data) then return end
	local character = data.characterData
	if type(character) ~= "table" or ns.Secret(character) then return end
	local name = character.fullName
	if ns.Secret(name) then return end
	if type(name) ~= "string" or name == "" then name = character.name end
	local key = Notes.KeyForName(name, character.realmName)
	if key then return key, name end
end

-- Sets the note and/or the mark; an entry without both is removed.
function Notes.Set(key, display, note, tag)
	if not key then return end
	local store = Store()
	local existing = Notes.Get(key)
	local entry = existing or { name = display }
	local oldTag = entry.tag
	if note ~= nil then entry.note = note ~= "" and note or nil end
	if tag ~= nil then entry.tag = tag ~= false and tag or nil end
	entry.name = display or entry.name
	store[key] = (entry.note or entry.tag) and entry or nil
	if (existing ~= nil) ~= (store[key] ~= nil) then indexedStore = nil end
	Notes:RefreshSocialTab(true)
	if oldTag ~= entry.tag then
		Notes:RefreshRecentAllyMarks()
		ns:GetModule("Roleplay").Names.QueueRefresh()
	end
end

local function FullNameAndSplitKey(text)
	if not text then return end
	local first, surname = (text:match("^([^%-]+)") or text):match("^(%S+) (%S+)$")
	if first then return first .. " " .. surname, Notes.Key(first, surname) end
end

local function SetPlayerMark(key, display, identity, tag)
	if UsesRegionalNames() then
		local store = Store()
		local fullName, splitKey = FullNameAndSplitKey(identity)
		if not fullName then
			-- An old list row may only have kept the given name and a split key.
			for candidate in pairs(store) do
				local name, split = FullNameAndSplitKey(type(candidate) == "string" and candidate or nil)
				if split == key then
					fullName, splitKey = name, split
					break
				end
			end
		end
		if fullName then
			key = Notes.KeyForName(fullName)
			local prefix = FoldCase(fullName) .. "-"
			for candidate, entry in pairs(store) do
				if candidate ~= key and type(candidate) == "string" and type(entry) == "table" and entry.tag
					and (candidate == splitKey or candidate:sub(1, #prefix) == prefix) then
					entry.tag = nil
					if not entry.note then store[candidate] = nil end
					indexedStore = nil
				end
			end
			display = fullName
		end
	end
	Notes.Set(key, display, nil, tag)
end

function Notes.GetList(search, tag)
	local query = FoldCase(strtrim(search))
	local ownRealm = FoldCase(NormalizeRealm(OwnRealm()))
	local regional = UsesRegionalNames()
	local rows = {}
	for key, entry in pairs(Store()) do
		if type(key) == "string" and type(entry) == "table" and (entry.note or entry.tag)
			and (not tag or entry.tag == tag) then
			local name = type(entry.name) == "string" and entry.name ~= "" and entry.name or key
			local realm = key:match("^[^%-]+%-(.+)$")
			local surname = regional and name:match("^%S+ (%S+)$")
			if realm and realm ~= ownRealm and not name:find("-", 1, true)
				and (not surname or FoldCase(NormalizeRealm(surname)) ~= realm) then
				name = name .. "-" .. realm
			end
			local order = FoldCase(name)
			if order:find(query, 1, true) or key:find(query, 1, true) then
				rows[#rows + 1] = { key = key, name = name, order = order, tag = entry.tag }
			end
		end
	end
	table.sort(rows, function(a, b)
		if a.order == b.order then return a.key < b.key end
		return a.order < b.order
	end)
	return rows
end

function Notes.MarkByName(name, tag)
	name = strtrim(name)
	if name:find("[%c|]") then return false end
	local character, realm = name:match("^([^%-]+)%-(.+)$")
	if not character and name:find("-", 1, true) then return false end
	character = strtrim(character or name)
	realm = realm and strtrim(realm)
	local regional = UsesRegionalNames()
	if not (character:match("^%S+$") or (regional and character:match("^%S+ %S+$")))
		or (realm and NormalizeRealm(realm) == "") then
		return false
	end
	local display = realm and (character .. "-" .. realm) or character
	SetPlayerMark(Notes.KeyForName(display), display, display, tag)
	return true
end

-- The key and display name of a player unit, nil for anything else or while the game keeps it secret.
local function UnitKey(unit)
	if type(unit) ~= "string" or ns.Secret(unit) then return end
	local player, own = UnitIsPlayer(unit), UnitIsUnit(unit, "player")
	if ns.Secret(player) or ns.Secret(own) or player ~= true or own == true then return end
	local name, realm = UnitFullName(unit)
	if ns.Secret(name) or ns.Secret(realm) or type(name) ~= "string" then return end
	if UsesRegionalNames() then
		name = name:match("^([^%-]+)%-") or name
		if name:match("^%S+$") and type(realm) == "string" and realm:match("^%S+$") then
			name = name .. " " .. realm
		end
	end
	return Notes.KeyForName(name, realm), name
end
Notes.UnitKey = UnitKey

---------------------------------------------------------------------------
-- Right-click menu, note window
---------------------------------------------------------------------------
local function EditNote(key, display, storedName)
	local entry = Notes.Get(key)
	ns.ShowEditWindow("PlayerNote", L.NOTES_EDIT_TITLE:format(display), entry and entry.note or "", SAVE, function(text)
		Notes.Set(key, storedName, text)
	end, L.NOTES_EDIT_HINT)
end

function Notes.AddEntryMenu(root, key, display, storedName)
	root:CreateButton(L.NOTES_EDIT, function() EditNote(key, display, storedName) end)
	for _, tag in ipairs({ "enemy", "friend" }) do
		root:CreateCheckbox(MARKS[tag].label, function()
			local entry = Notes.Get(key)
			return entry ~= nil and entry.tag == tag
		end, function()
			local entry = Notes.Get(key)
			SetPlayerMark(key, storedName, display, not (entry and entry.tag == tag) and tag or false)
		end)
	end
end

local function AddMenuEntries(_, root, context)
	if not Notes.db.enabled or type(context) ~= "table" or ns.Secret(context) then return end
	local key, display
	local recent = context.recentAllyData
	if ns.Secret(recent) or ns.Secret(context.unit) then return end
	if recent then
		key, display = Notes.RecentAllyKey(recent)
	elseif context.unit then
		key, display = UnitKey(context.unit)
	else
		key, display = Notes.KeyForName(context.name, context.server), context.name
	end
	if not key then return end
	root:CreateDivider()
	root:CreateTitle(L.NOTES_TITLE)
	if recent then
		ns.AddSortedMenuEntries(root, function(menu) Notes.AddEntryMenu(menu, key, display, display) end)
	else
		Notes.AddEntryMenu(root, key, display, display)
	end
end

---------------------------------------------------------------------------
-- Tooltip and warnings
---------------------------------------------------------------------------
local function OnUnitTooltip(tooltip)
	if tooltip ~= GameTooltip or tooltip:IsForbidden() or not (Notes.db.enabled and Notes.db.tooltip) then return end
	local _, unit = tooltip:GetUnit()
	local key = UnitKey(unit)
	local entry = Notes.Get(key)
	if not entry then return end
	local mark = Notes.GetMark(entry)
	if mark or entry.note or entry.seen then GameTooltip_AddBlankLineToTooltip(tooltip) end
	if mark then
		tooltip:AddLine(mark.tooltip, mark.color[1], mark.color[2], mark.color[3], true)
	end
	if entry.note then
		tooltip:AddLine(("|cffffd100%s:|r %s"):format(L.NOTES_TITLE, entry.note), 1, 1, 1, true)
	end
	if entry.seen then
		tooltip:AddLine(L.NOTES_SEEN:format(date(L.NOTES_DATE, entry.seen)), 0.7, 0.7, 0.7)
	end
	entry.seen = time()
end

local function Sighted(unit)
	local key, display = UnitKey(unit)
	local entry = Notes.Get(key)
	if not entry then return end
	entry.seen = time()
	if Notes.db.enemyWarn and Notes.ShouldWarn(entry, key, GetTime(), warned) then
		ns.PrintAlways(entry.note and L.NOTES_ENEMY_NEAR_NOTE or L.NOTES_ENEMY_NEAR, display, entry.note)
		if Notes.db.enemySound then ns.AlertSounds.PlayWarning(Notes.db.enemySoundChoice) end
	end
end

function Notes:Apply()
	local on = self.db.enabled
	self:ToggleEvent("NAME_PLATE_UNIT_ADDED", on, function(_, _, unit) Sighted(unit) end)
	self:ToggleEvent("PLAYER_TARGET_CHANGED", on, function() Sighted("target") end)
	self:ToggleEvent("UPDATE_MOUSEOVER_UNIT", on, function() Sighted("mouseover") end)
end

function Notes:OnLogin()
	if Menu and Menu.ModifyMenu then
		for _, which in ipairs(MENUS) do
			Menu.ModifyMenu("MENU_UNIT_" .. which, ns.Measured("PlayerNotes: menu", AddMenuEntries))
		end
	end
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, ns.Measured("PlayerNotes: tooltip", OnUnitTooltip))
	self:Apply()
	self:InitializeSocialTab()
	self:InitializeRecentAllyMarks()
	self:UpdateChatMarks()
end

function Notes:OnOptionChanged(key)
	if key == "enabled" or key == "enemyWarn" or key == "enemySound" or key == "enemySoundChoice" then self:Apply() end
	if key == "enabled" or key == "socialTab" then self:UpdateSocialTabVisibility() end
	if key == "enabled" or key == "recentMarks" then self:RefreshRecentAllyMarks() end
	if key == "enabled" or key == "chatMarks" then self:UpdateChatMarks() end
end

Notes.options = {
	{ key = "enabled", type = "toggle", name = L.NOTES_ENABLE, desc = L.NOTES_ENABLE_DESC },
	{ key = "socialTab", type = "toggle", name = L.NOTES_SOCIAL_TITLE, desc = L.NOTES_SOCIAL_DESC, parent = "enabled" },
	{ key = "tooltip", type = "toggle", name = L.NOTES_TOOLTIP, desc = L.NOTES_TOOLTIP_DESC, parent = "enabled" },
	{ key = "recentMarks", type = "toggle", name = L.NOTES_RECENT_MARKS, desc = L.NOTES_RECENT_MARKS_DESC, parent = "enabled" },
	{ key = "chatMarks", type = "toggle", name = L.NOTES_CHAT_MARKS, desc = L.NOTES_CHAT_MARKS_DESC, parent = "enabled" },
	{ key = "enemyWarn", type = "toggle", name = L.NOTES_WARN, desc = L.NOTES_WARN_DESC, parent = "enabled" },
	{ key = "enemySound", type = "toggle", name = L.NOTES_WARN_SOUND, parent = "enemyWarn" },
	{ key = "enemySoundChoice", type = "dropdown", name = L.ITEMS_FULL_SOUND_CHOICE, parent = "enemySound",
		values = function() return ns.AlertSounds.WarningChoices() end },
	{ type = "button", name = L.ITEMS_FULL_SOUND_TEST, text = L.QUESTS_TEST,
		func = function() ns.AlertSounds.PlayWarning(Notes.db.enemySoundChoice) end },
}
