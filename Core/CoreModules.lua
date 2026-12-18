-- Core: Modules
local _, ns = ...
local P = ns.CorePrivate
local CopyDefaults, DispatchEvent, ErrorHandler, MeasureCall =
	P.CopyDefaults, P.DispatchEvent, P.ErrorHandler, P.MeasureCall
local addonName = P.addonName

---------------------------------------------------------------------------
-- Player-scoped unit events (avoids city/raid bursts from nearby units)
---------------------------------------------------------------------------
local playerEventFrame
local playerListeners = {}

function ns:RegisterPlayerEvent(event, owner, fn)
	if C_EventUtils and C_EventUtils.IsEventValid and not C_EventUtils.IsEventValid(event) then
		return
	end
	if not playerEventFrame then
		playerEventFrame = CreateFrame("Frame")
		playerEventFrame:SetScript("OnEvent", function(_, fired, ...)
			DispatchEvent(playerListeners[fired], fired, ...)
		end)
	end
	local set = playerListeners[event]
	if not set then
		set = {}
		playerListeners[event] = set
		if playerEventFrame.RegisterUnitEvent then
			playerEventFrame:RegisterUnitEvent(event, "player")
		else
			playerEventFrame:RegisterEvent(event)
		end
	elseif set[owner] == nil then
		local copy = {}
		for key, value in pairs(set) do
			copy[key] = value
		end
		set = copy
		playerListeners[event] = set
	end
	set[owner] = fn
end

function ns:UnregisterPlayerEvent(event, owner)
	local set = playerListeners[event]
	if not set then
		return
	end
	set[owner] = nil
	if next(set) == nil then
		playerListeners[event] = nil
		if playerEventFrame then
			playerEventFrame:UnregisterEvent(event)
		end
	end
end

---------------------------------------------------------------------------
-- Modules
---------------------------------------------------------------------------
local ModuleMixin = {}

function ModuleMixin:RegisterEvent(event, fn)
	ns:RegisterEvent(event, self, fn or self[event])
end

function ModuleMixin:UnregisterEvent(event)
	ns:UnregisterEvent(event, self)
end

-- Registers or unregisters an event depending on a condition.
function ModuleMixin:ToggleEvent(event, enabled, fn)
	if enabled then
		self:RegisterEvent(event, fn)
	else
		self:UnregisterEvent(event)
	end
end

function ModuleMixin:RegisterPlayerEvent(event, fn)
	ns:RegisterPlayerEvent(event, self, fn or self[event])
end

function ModuleMixin:UnregisterPlayerEvent(event)
	ns:UnregisterPlayerEvent(event, self)
end

function ModuleMixin:TogglePlayerEvent(event, enabled, fn)
	if enabled then
		self:RegisterPlayerEvent(event, fn)
	else
		self:UnregisterPlayerEvent(event)
	end
end

-- spec: { title = string, order = number, defaults = table, options = table }
function ns:NewModule(name, spec)
	local module = CreateFromMixins(ModuleMixin, spec or {})
	module.name = name
	self.modules[#self.modules + 1] = module
	self.modules[name] = module
	return module
end

function ns:GetModule(name)
	return self.modules[name]
end

---------------------------------------------------------------------------
-- Our own blocked calls, from the first moment on: the game's popup names only the addon, and the Errors module
-- listens only from its OnLogin. The step of the loader is kept with the call; the last ones stay account-wide in
-- ForeverPlusDB.blockedLog, so they can be read after the game is closed.
---------------------------------------------------------------------------
local BLOCKED_KEEP = 20
local blocked = {}
local loadStep = "load"

local function KeepBlocked(entry)
	local db = ns.db
	if not db then
		return
	end
	local log = type(db.blockedLog) == "table" and db.blockedLog or {}
	db.blockedLog = log
	table.insert(log, 1, entry)
	for i = #log, BLOCKED_KEEP + 1, -1 do
		log[i] = nil
	end
end

function ns.RecordBlocked(event, addon, func)
	if addon ~= addonName then
		return
	end
	local entry = { event = event, func = tostring(func), step = loadStep, when = date("%Y-%m-%d %H:%M:%S"),
		stack = debugstack(2, 12, 0) }
	if #blocked < BLOCKED_KEEP then
		blocked[#blocked + 1] = entry
	end
	KeepBlocked(entry)
end

function ns.EarlyBlocked()
	return blocked
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
local DB_VERSION = 1

local function InitDatabase()
	local newInstallation = ForeverPlusDB == nil and ForeverPlusCharDB == nil
	ForeverPlusDB = ForeverPlusDB or {}
	ForeverPlusCharDB = ForeverPlusCharDB or {}
	local db, cdb = ForeverPlusDB, ForeverPlusCharDB
	if newInstallation then db.onboardingPending = true end

	db.version = db.version or DB_VERSION
	db.modules = db.modules or {}
	db.frames = db.frames or {}
	cdb.modules = cdb.modules or {}

	for _, module in ipairs(ns.modules) do
		db.modules[module.name] = CopyDefaults(module.defaults or {}, db.modules[module.name] or {})
		module.db = db.modules[module.name]
		if module.charDefaults then
			cdb.modules[module.name] = CopyDefaults(module.charDefaults, cdb.modules[module.name] or {})
			module.cdb = cdb.modules[module.name]
		end
	end

	ns.db, ns.cdb = db, cdb
	for _, entry in ipairs(blocked) do
		KeepBlocked(entry)
	end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:RegisterEvent("PLAYER_LOGIN")
loader:RegisterEvent("PLAYER_REGEN_ENABLED")
loader:SetScript("OnEvent", function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 ~= addonName then
			return
		end
		InitDatabase()
		for _, module in ipairs(ns.modules) do
			if module.OnInitialize then
				loadStep = module.name .. ": OnInitialize"
				local start = debugprofilestop()
				securecallfunction(module.OnInitialize, module)
				ns.RecordLoad(module.name .. ": OnInitialize", debugprofilestop() - start)
			end
		end
		loadStep = "Settings"
		local start = debugprofilestop()
		ns:BuildSettings()
		ns.RecordLoad("Settings", debugprofilestop() - start)
		loadStep = "ADDON_LOADED done"
	elseif event == "PLAYER_LOGIN" then
		-- Select the installed data provider while the loading screen is up,
		-- instead of on the first tooltip.
		if ns.QuestieDB then
			local start = debugprofilestop()
			ns.QuestieDB.Get()
			ns.RecordLoad("Database: provider", debugprofilestop() - start)
		end
		for _, module in ipairs(ns.modules) do
			if module.OnLogin then
				loadStep = module.name .. ": OnLogin"
				local start = debugprofilestop()
				securecallfunction(module.OnLogin, module)
				ns.RecordLoad(module.name .. ": OnLogin", debugprofilestop() - start)
			end
		end
		loadStep = "after PLAYER_LOGIN"
		self:UnregisterEvent("PLAYER_LOGIN")
	elseif event == "PLAYER_REGEN_ENABLED" then
		local queue = P.regenQueue
		P.regenQueue = {}
		if #queue > 0 then
			MeasureCall("Core: RunOutOfCombat", function()
				for i = 1, #queue do
					xpcall(queue[i], ErrorHandler)
				end
			end)
		end
	end
end)

local blockedFrame = CreateFrame("Frame")
blockedFrame:RegisterEvent("ADDON_ACTION_BLOCKED")
blockedFrame:RegisterEvent("ADDON_ACTION_FORBIDDEN")
blockedFrame:SetScript("OnEvent", function(_, event, addon, func)
	ns.RecordBlocked(event, addon, func)
end)

---------------------------------------------------------------------------
-- Mouse wheel check (/fp mausrad): for a minute, reports which frame takes
-- the wheel when Shift is pressed and whether the page commands run.
---------------------------------------------------------------------------
local WHEEL_CHECK_SECONDS = 60
local wheelCheckUntil, wheelCheckHooked
local wheelCheckFrame = CreateFrame("Frame")

local function WheelChecking()
	return wheelCheckUntil and GetTime() < wheelCheckUntil
end

local function FrameLabel(frame)
	local name = frame.GetDebugName and frame:GetDebugName() or frame:GetName()
	return name and name ~= "" and name or tostring(frame)
end

local function ReportWheelTarget()
	local foci = GetMouseFoci and GetMouseFoci() or {}
	for _, region in ipairs(foci) do
		local frame = region
		while frame do
			if frame.IsMouseWheelEnabled and frame:IsMouseWheelEnabled() then
				ns.PrintAlways(ns.L.WHEEL_CHECK_FRAME:format(FrameLabel(frame)))
				return
			end
			frame = frame.GetParent and frame:GetParent()
		end
	end
	-- Frames that take the wheel without taking the mouse are not in the
	-- focus list; look through all shown frames under the cursor.
	local found = {}
	local frame = EnumerateFrames()
	while frame and #found < 5 do
		if not frame:IsForbidden() and frame:IsVisible() and frame:IsMouseWheelEnabled() and frame:IsMouseOver() then
			found[#found + 1] = FrameLabel(frame)
		end
		frame = EnumerateFrames(frame)
	end
	if #found > 0 then
		ns.PrintAlways(ns.L.WHEEL_CHECK_FRAME:format(table.concat(found, ", ")))
	else
		ns.PrintAlways(ns.L.WHEEL_CHECK_WORLD)
	end
end

local function PageCommand(direction)
	return function()
		if WheelChecking() then
			ns.PrintAlways(ns.L.WHEEL_CHECK_COMMAND:format(direction, C_ActionBar.GetActionBarPage()))
		end
	end
end

wheelCheckFrame:SetScript("OnEvent", function(_, event, key, down)
	if event == "MODIFIER_STATE_CHANGED" then
		if (down == 1 or down == true) and (key == "LSHIFT" or key == "RSHIFT") then
			ReportWheelTarget()
			ns.PrintAlways(ns.L.WHEEL_CHECK_BINDINGS:format(
				tostring(GetBindingAction("SHIFT-MOUSEWHEELUP", true)),
				tostring(GetBindingAction("SHIFT-MOUSEWHEELDOWN", true)),
				InCombatLockdown() and YES or NO))
		end
	else
		ns.PrintAlways(ns.L.WHEEL_CHECK_PAGE:format(C_ActionBar.GetActionBarPage()))
	end
end)

function ns.StartWheelCheck()
	if not wheelCheckHooked then
		wheelCheckHooked = true
		hooksecurefunc("ActionBar_PageUp", PageCommand("+"))
		hooksecurefunc("ActionBar_PageDown", PageCommand("-"))
	end
	wheelCheckUntil = GetTime() + WHEEL_CHECK_SECONDS
	wheelCheckFrame:RegisterEvent("MODIFIER_STATE_CHANGED")
	wheelCheckFrame:RegisterEvent("ACTIONBAR_PAGE_CHANGED")
	ns.PrintAlways(ns.L.WHEEL_CHECK_START:format(WHEEL_CHECK_SECONDS))
	ns.After("Core: wheel check end", WHEEL_CHECK_SECONDS, function()
		if wheelCheckUntil and not WheelChecking() then
			wheelCheckUntil = nil
			wheelCheckFrame:UnregisterAllEvents()
			ns.PrintAlways(ns.L.WHEEL_CHECK_END)
		end
	end)
end

---------------------------------------------------------------------------
-- Slash command and addon compartment
---------------------------------------------------------------------------
SLASH_FOREVERPLUS1 = "/fp"
SLASH_FOREVERPLUS2 = "/foreverplus"
local function RunSlashCommand(msg)
	if msg == "errors" or msg == "fehler" then
		local errors = ns:GetModule("Errors")
		if errors then
			errors:ShowMenu()
		end
	elseif msg == "messen" or msg == "profile" then
		-- A timed measurement (30 s from the performance display) ends here too, so its result does not come twice.
		if ns.measureTimer then
			ns.measureTimer:Cancel()
			ns.measureTimer, ns.measureUntil = nil, nil
		end
		ns.SetMeasuring(not ns.measuring)
		if ns.measuring then
			ns.PrintAlways(ns.L.TIMINGS_ON)
		else
			ns.PrintTimings()
		end
	elseif msg == "zeiten" or msg == "zeit" or msg == "timings" then
		ns.PrintTimings()
	elseif msg == "spitzen" or msg == "spikes" then
		ns:GetModule("Info").ShowSpikes()
	elseif msg == "kopieren" or msg == "copy" then
		ns:GetModule("Chat"):CopyChat()
	elseif msg == "hilfe" or msg == "help" or msg == "?" then
		ns.PrintAlways(ns.L.SLASH_HELP)
	elseif msg == "setup" or msg == "einrichtung" then
		ns:GetModule("Onboarding"):Open()
	elseif msg == "bereit" or msg:find("^bereit%s") or msg == "ready" or msg:find("^ready%s") then
		ns:GetModule("EquipGuard").Command(msg)
	elseif msg:find("^radar zur") or msg == "radar reset" then
		ns:GetModule("RecipeRadar").ResetCollected()
	elseif msg == "radar" then
		ns:GetModule("RecipeRadar"):PrintStatus()
	elseif msg == "diagnose" or msg == "diagnosis" then
		ns:GetModule("DataCapture").Diagnose()
	elseif msg == "talente" or msg == "talents" then
		ns:GetModule("Talents"):PrintStatus()
	elseif msg:find("^geld") or msg:find("^money") then
		ns:GetModule("Items").MoneyCommand(msg:match("^%S+%s*(.*)"))
	elseif msg == "gold" or msg:find("^gold%s") then
		ns:GetModule("GoldLedger").Command(msg)
	elseif msg == "logo" then
		ns:GetModule("Quests").PrintLogoAtlases()
	elseif msg == "grundwerte" or msg == "basesettings" then
		ns:GetModule("QoL").ApplyBaseSettings()
	elseif msg == "welttext" or msg == "worldtext" then
		ns:GetModule("RepFlash").ResetWorldText(true)
	elseif msg == "haltbarkeit" or msg == "durability" then
		ns:GetModule("Durability"):PrintStatus()
	elseif msg == "beute" or msg == "loot" then
		ns:GetModule("Loot"):PrintStatus()
	elseif msg == "würfel" or msg == "wuerfel" or msg == "roll" or msg == "rolls" then
		ns:GetModule("LootRoll").Command()
	elseif msg == "karte" or msg == "map" then
		ns:GetModule("WorldMap"):PrintStatus()
	elseif msg == "dungeon" or msg == "journal" then
		ns:GetModule("DungeonJournal").Toggle()
	elseif msg == "dps" or msg == "sim" then
		ns:GetModule("DPSSim").Open()
	elseif msg == "besser" or msg == "upgrades" then
		ns:GetModule("Upgrades").Open()
	elseif msg == "rp" then
		ns:GetModule("Roleplay").OpenEditor()
	elseif msg == "werkstatt" or msg == "workshop" then
		ns:GetModule("Workshop").Open()
	elseif msg == "berufe" or msg == "vorschau" or msg == "browse" or msg == "professions" then
		ns:GetModule("ProfessionBrowse").Open()
	elseif msg == "fangbuch" or msg == "fishingjournal" then
		ns:GetModule("FishingJournal").Open()
	elseif msg == "chronik" or msg == "chronicle" then
		ns:GetModule("Chronicle").Open()
	elseif msg:find("^chronik%s") or msg:find("^chronicle%s") then
		ns:GetModule("Chronicle").Command(msg)
	elseif msg == "mausrad" or msg == "wheel" then
		ns.StartWheelCheck()
	elseif msg == "schrift" or msg == "font" then
		ns:GetModule("Fonts").Inspect()
	elseif msg == "taschen verlauf" or msg == "bags trace" then
		ns:GetModule("Items").PrintTrace()
	elseif msg == "vergleich" or msg == "compare" then
		ns:GetModule("Tooltip").PrintCompareTrace()
	elseif msg == "aufwertung" or msg == "upgrade" then
		ns:GetModule("Items").PreviewUpgrade()
	elseif msg == "nat" or msg == "pagle" or msg == "angler"
		or msg == "bär" or msg == "baer" or msg == "anglerbär" or msg == "anglerbaer" or msg == "bear" or msg == "anglerbear" then
		ns:GetModule("Helpers").PreviewBear()
	elseif msg == "brann" or msg == "wander" or msg == "wanderlust" then
		ns.PortraitModes.PreviewFlash("wanderlust")
	elseif msg == "chromie" or msg == "rpmodus" then
		ns.PortraitModes.PreviewFlash("rp")
	elseif msg == "berserker" then
		ns.PortraitModes.PreviewFlash("berserker")
	elseif msg == "muradin" then
		ns.PortraitModes.PreviewFlash("berserker", "muradin")
	elseif msg == "grommash" or msg == "grom" then
		ns.PortraitModes.PreviewFlash("berserker", "grommash")
	elseif msg == "junk" or msg == "schrott" then
		ns:GetModule("Items"):ShowJunkMenu()
	elseif msg == "export" then
		ns:GetModule("DataCapture").Export()
	elseif msg:find("^daten") or msg:find("^data") then
		ns:GetModule("DataCapture").Command(msg)
	elseif msg == "ziele verlauf" or msg == "objectives trace" then
		ns:GetModule("Observations").PrintTrace()
	elseif msg == "buff verlauf" or msg == "buff trace" then
		ns:GetModule("Buffs").PrintTrace()
	elseif msg == "gruppenquests" or msg == "group quests" then
		ns:GetModule("GroupFinder").PrintQuests()
	elseif msg == "buch verlauf" or msg == "book trace" then
		ns:GetModule("Readable").PrintTrace()
	elseif msg == "blase verlauf" or msg == "bubble trace" then
		ns:GetModule("Dialog").PrintTrace()
	elseif msg == "blase" or msg == "bubble" then
		ns:GetModule("Dialog").PrintStatus()
	elseif msg:find("^weg") or msg:find("^way") then
		ns:GetModule("Waypoint").Command(msg)
	elseif msg == "route" or msg:find("^route%s") or msg == "routen" or msg:find("^routen%s")
		or msg == "routeplanner" or msg:find("^routeplanner%s") or msg == "routenplaner" or msg:find("^routenplaner%s") then
		ns:GetModule("RoutePlanner").Command(msg)
	elseif msg == "wind" or msg:find("^wind%s") then
		ns:GetModule("GuidingWind").Command(msg)
	elseif msg == "stimme" or msg:find("^stimme%s") or msg == "voice" or msg:find("^voice%s") then
		ns:GetModule("EmoteVoice").Command(msg)
	elseif msg:find("^nord") then
		ns:GetModule("Teleports").Command(msg)
	elseif msg:find("^bücher") or msg:find("^books") then
		ns:GetModule("Library").Command(msg)
	elseif msg:find("^gasthäuser") or msg:find("^inns") then
		ns:GetModule("Innkeepers").Command(msg)
	elseif msg == "ränge" or msg:find("^ränge%s") or msg == "raenge" or msg:find("^raenge%s")
		or msg == "ranks" or msg:find("^ranks%s") then
		ns:GetModule("ActionBarRanks").Command(msg)
	elseif msg == "stall" or msg == "stable" then
		ns:GetModule("HunterPets").Command()
	else
		ns:OpenSettings()
	end
end

SlashCmdList.FOREVERPLUS = function(msg)
	msg = ns.LowerCommand(strtrim(msg or ""))
	local label = "Slash: /fp" .. (msg ~= "" and (" " .. msg) or "")
	MeasureCall(label, RunSlashCommand, msg)
end

-- Short reload command.
SLASH_FOREVERPLUSRL1 = "/rl"
SlashCmdList.FOREVERPLUSRL = ReloadUI

function ForeverPlus_OnAddonCompartmentClick()
	ns:OpenSettings()
end


