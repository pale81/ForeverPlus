-- AccountTimers: tooltip rendering, clock/calendar hooks, menus, lifecycle and options.
local _, ns = ...
local L = ns.L
local AccountTimers = ns:GetModule("AccountTimers")
local P = ns.AccountTimersPrivate
local DAY_SECONDS, Now, CharacterInfo = P.DAY_SECONDS, P.Now, P.CharacterInfo
local QueueCooldownScan, OnSpellCastSucceeded, RequestLockouts = P.QueueCooldownScan, P.OnSpellCastSucceeded, P.RequestLockouts

---------------------------------------------------------------------------
-- Account aggregation & tooltip building
---------------------------------------------------------------------------
local function ClassColorRGB(classFile)
	local color = classFile and C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(classFile)
	if color then
		return color.r, color.g, color.b
	end
	return 1, 1, 1
end

local function DisplayName(entry, key, multiRealm)
	if multiRealm and entry.realm and entry.realm ~= "" then
		return (entry.name or key) .. "-" .. entry.realm
	end
	return entry.name or key
end

function AccountTimers.CollectTooltipData(characters, currentKey, now, opts)
	opts = opts or {}
	local showReady = opts.showReadyCooldowns ~= false
	local realms = {}
	for _, entry in pairs(characters or {}) do
		if type(entry) == "table" and entry.realm and entry.realm ~= "" then
			realms[entry.realm] = true
		end
	end
	local realmCount = 0
	for _ in pairs(realms) do realmCount = realmCount + 1 end
	local multiRealm = realmCount > 1

	local cooldownChars, lockoutChars = {}, {}
	for key, entry in pairs(characters or {}) do
		if type(entry) == "table" then
			local dname = DisplayName(entry, key, multiRealm)
			if opts.professionCooldowns ~= false and type(entry.cooldowns) == "table" then
				local rows = {}
				for _, cd in pairs(entry.cooldowns) do
					if type(cd) == "table" and cd.name then
						local expiresAt = ns.Number(cd.expiresAt, 0)
						local rem = expiresAt - now
						if rem > 0 then
							rows[#rows + 1] = {
								label = cd.activeName or cd.name,
								remaining = rem,
								expiresAt = expiresAt,
								ready = false,
							}
						elseif cd.alwaysShowReady and showReady and cd.known ~= false then
							rows[#rows + 1] = {
								label = cd.name,
								remaining = 0,
								expiresAt = 0,
								ready = true,
							}
						end
					end
				end
				if #rows > 0 then
					table.sort(rows, function(a, b)
						if a.ready ~= b.ready then return a.ready end
						if a.remaining ~= b.remaining then return a.remaining < b.remaining end
						return a.label < b.label
					end)
					cooldownChars[#cooldownChars + 1] = {
						key = key, name = entry.name or key, displayName = dname,
						class = entry.class, rows = rows,
					}
				end
			end

			if opts.instanceLockouts ~= false and type(entry.lockouts) == "table" then
				local rows = {}
				for _, lock in ipairs(entry.lockouts) do
					if type(lock) == "table" and lock.name and ns.Number(lock.resetAt, 0) > now then
						rows[#rows + 1] = {
							name = lock.name,
							instanceID = lock.instanceID,
							difficultyName = lock.difficultyName,
							isRaid = lock.isRaid,
							maxPlayers = lock.maxPlayers,
							encountersCompleted = lock.encountersCompleted,
							encountersTotal = lock.encountersTotal,
							extended = lock.extended,
							worldBoss = lock.worldBoss,
							resetAt = lock.resetAt,
							remaining = lock.resetAt - now,
						}
					end
				end
				if #rows > 0 then
					table.sort(rows, function(a, b)
						if a.resetAt ~= b.resetAt then return a.resetAt < b.resetAt end
						return a.name < b.name
					end)
					lockoutChars[#lockoutChars + 1] = {
						key = key, name = entry.name or key, displayName = dname,
						class = entry.class, rows = rows,
					}
				end
			end
		end
	end

	local function SortChars(a, b)
		if (a.key == currentKey) ~= (b.key == currentKey) then
			return a.key == currentKey
		end
		return a.displayName < b.displayName
	end
	table.sort(cooldownChars, SortChars)
	table.sort(lockoutChars, SortChars)
	return cooldownChars, lockoutChars
end

local function FormatLockoutLeft(row)
	local parts = {}
	if row.worldBoss then
		parts[#parts + 1] = L.TIMERS_WORLD_BOSS
	elseif (row.encountersTotal or 0) > 0 then
		parts[#parts + 1] = ("%d/%d"):format(row.encountersCompleted or 0, row.encountersTotal)
	elseif (row.maxPlayers or 0) > 0 and row.isRaid ~= false then
		parts[#parts + 1] = tostring(row.maxPlayers)
	end
	if row.extended then
		parts[#parts + 1] = L.TIMERS_EXTENDED
	end
	if #parts > 0 then
		return ("    %s |cff999999(%s)|r"):format(row.name, table.concat(parts, " · "))
	end
	return "    " .. row.name
end

local cachedLines, cachedAt, cachedKey
local function BuildTooltipLines(includeHint)
	local now = Now()
	local currentKey = CharacterInfo()
	local db = AccountTimers.db
	if not P.tooltipDirty and cachedLines and cachedAt == now and cachedKey == currentKey and cachedLines.hint == includeHint then
		return cachedLines
	end
	local cooldownChars, lockoutChars = AccountTimers.CollectTooltipData(db.characters, currentKey, now, db)
	local lines = { hint = includeHint }
	local nr, ng, nb = NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b

	if db.professionCooldowns then
		lines[#lines + 1] = { blank = true }
		lines[#lines + 1] = { left = L.TIMERS_PROF_HEADER, lr = nr, lg = ng, lb = nb }
		if #cooldownChars == 0 then
			lines[#lines + 1] = { left = "  " .. L.TIMERS_NONE, lr = 0.6, lg = 0.6, lb = 0.6 }
		else
			for _, char in ipairs(cooldownChars) do
				local cr, cg, cb = ClassColorRGB(char.class)
				lines[#lines + 1] = { left = "  " .. char.displayName, lr = cr, lg = cg, lb = cb }
				for _, row in ipairs(char.rows) do
					if row.ready then
						lines[#lines + 1] = {
							left = "    " .. row.label, right = L.TIMERS_READY,
							lr = 1, lg = 1, lb = 1, rr = 0.2, rg = 1, rb = 0.2,
						}
					else
						lines[#lines + 1] = {
							left = "    " .. row.label, right = AccountTimers.FormatDuration(row.remaining),
							lr = 1, lg = 1, lb = 1, rr = 1, rg = 0.82, rb = 0.3,
						}
					end
				end
			end
		end
	end

	if db.instanceLockouts then
		lines[#lines + 1] = { blank = true }
		lines[#lines + 1] = { left = L.TIMERS_LOCKOUTS_HEADER, lr = nr, lg = ng, lb = nb }
		if #lockoutChars == 0 then
			lines[#lines + 1] = { left = "  " .. L.TIMERS_NONE, lr = 0.6, lg = 0.6, lb = 0.6 }
		else
			for _, char in ipairs(lockoutChars) do
				local cr, cg, cb = ClassColorRGB(char.class)
				lines[#lines + 1] = { left = "  " .. char.displayName, lr = cr, lg = cg, lb = cb }
				for _, row in ipairs(char.rows) do
					local rr, rg, rb = 1, 1, 1
					if row.remaining < DAY_SECONDS then
						rr, rg, rb = 1, 0.82, 0.3
					end
					lines[#lines + 1] = {
						left = FormatLockoutLeft(row),
						right = AccountTimers.FormatReset(row.resetAt, row.remaining),
						lr = 1, lg = 1, lb = 1, rr = rr, rg = rg, rb = rb,
					}
				end
			end
		end
	end

	if includeHint then
		lines[#lines + 1] = { blank = true }
		lines[#lines + 1] = { left = L.TIMERS_CLOCK_HINT, lr = 0.2, lg = 1, lb = 0.2 }
	end

	cachedLines, cachedAt, cachedKey = lines, now, currentKey
	P.tooltipDirty = false
	return lines
end

local function ShouldShowOn(place)
	local db = AccountTimers.db
	if not (db.professionCooldowns or db.instanceLockouts) then
		return false
	end
	return db.tooltipTarget == "both" or db.tooltipTarget == place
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

local function RenderLines(tooltip, lines)
	for i = 1, #lines do
		local line = lines[i]
		if line.blank then
			if GameTooltip_AddBlankLineToTooltip then
				GameTooltip_AddBlankLineToTooltip(tooltip)
			else
				tooltip:AddLine(" ")
			end
		elseif line.right then
			tooltip:AddDoubleLine(line.left, line.right, line.lr, line.lg, line.lb, line.rr, line.rg, line.rb)
		else
			tooltip:AddLine(line.left, line.lr, line.lg, line.lb)
		end
	end
	tooltip:Show()
end

---------------------------------------------------------------------------
-- Clock & Calendar hooks and direct toggle menus
---------------------------------------------------------------------------
local function AddTimerMenuItems(root)
	ns.CreateOptionCheckbox(root, L.TIMERS_PROF_OPT, "AccountTimers", "professionCooldowns", L.TIMERS_PROF_DESC)
	local readyBox = ns.CreateOptionCheckbox(root, L.TIMERS_READY_OPT, "AccountTimers", "showReadyCooldowns", L.TIMERS_READY_DESC)
	if readyBox and readyBox.SetEnabled then
		readyBox:SetEnabled(function()
			return AccountTimers.db.professionCooldowns == true
		end)
	end
	ns.CreateOptionCheckbox(root, L.TIMERS_LOCKOUTS_OPT, "AccountTimers", "instanceLockouts", L.TIMERS_LOCKOUTS_DESC)

	local targetMenu = root:CreateButton(L.TIMERS_TOOLTIP_OPT)
	local function IsTarget(value)
		return AccountTimers.db.tooltipTarget == value
	end
	local function SetTarget(value)
		ns.SetOption("AccountTimers", "tooltipTarget", value)
	end
	ns.CreateMenuRadio(targetMenu, L.TIMERS_TOOLTIP_BOTH, IsTarget, SetTarget, "both")
	ns.CreateMenuRadio(targetMenu, L.TIMERS_TOOLTIP_CLOCK, IsTarget, SetTarget, "clock")
	ns.CreateMenuRadio(targetMenu, L.TIMERS_TOOLTIP_CALENDAR, IsTarget, SetTarget, "calendar")
end

local function OpenClockMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(L.TIMERS_MENU_TITLE)
		ns.AddSortedMenuEntries(root, function(menu)
			AddTimerMenuItems(menu)
			if ns:GetModule("Info") then
				ns.CreateOptionCheckbox(menu, L.INFO_PLAYED_OPT, "Info", "played", L.INFO_PLAYED_DESC)
			end
			menu:CreateButton(L.TIMERS_REFRESH_NOW, function()
				AccountTimers.ScanPlayerCooldowns()
				RequestLockouts()
			end)
		end)
	end)
end

local clockMenuButton, clockMenuParent, clockHooked, hookedUpdateTooltip
local function AddClockTooltipLines()
	local clock = TimeManagerClockButton
	if not clock or clock.alarmFiring == true or not IsTooltipOwnedBy(clock) then
		return
	end
	if not ShouldShowOn("clock") then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(L.TIMERS_CLOCK_HINT, 0.2, 1, 0.2)
		GameTooltip:Show()
		return
	end
	RenderLines(GameTooltip, BuildTooltipLines(true))
end

local function SetupClock()
	local clock = TimeManagerClockButton
	if type(clock) ~= "table" or type(clock.HookScript) ~= "function" or clockHooked == clock then
		return
	end
	clockHooked = clock
	if type(TimeManagerClockButton_UpdateTooltip) == "function" then
		if hookedUpdateTooltip ~= TimeManagerClockButton_UpdateTooltip then
			hookedUpdateTooltip = TimeManagerClockButton_UpdateTooltip
			hooksecurefunc("TimeManagerClockButton_UpdateTooltip", ns.Measured("AccountTimers: clock tooltip", AddClockTooltipLines))
		end
		clock:HookScript("OnEnter", ns.Measured("AccountTimers: clock enter", function()
			AccountTimers.ScanPlayerCooldowns()
			P.tooltipDirty = true
			if IsTooltipOwnedBy(clock) or type(GameTooltip.NumLines) ~= "function" or GameTooltip:NumLines() == 0 then
				TimeManagerClockButton_UpdateTooltip()
			end
		end))
	end
	-- TimeManagerClockButton reacts to AnyUp in OnClick; give right-click its own overlay without touching Blizzard's frame.
	if clockMenuParent ~= clock then
		local name = not rawget(_G, "ForeverPlusClockMenuButton") and "ForeverPlusClockMenuButton" or nil
		clockMenuButton = CreateFrame("Button", name, clock)
		clockMenuParent = clock
		clockMenuButton:SetAllPoints()
		clockMenuButton:SetFrameLevel(ns.Number(clock:GetFrameLevel(), 0) + 1)
		clockMenuButton:RegisterForClicks("RightButtonUp")
		clockMenuButton:SetPassThroughButtons("LeftButton", "MiddleButton", "Button4", "Button5")
		clockMenuButton:SetMouseClickEnabled(true)
		clockMenuButton:SetMouseMotionEnabled(false)
		clockMenuButton:SetScript("OnClick", ns.Measured("AccountTimers: clock menu", function(self)
			GameTooltip:Hide()
			OpenClockMenu(self)
		end))
	end
end
AccountTimers.SetupClock = SetupClock

local calendarHooked, calendarHovered = nil, false
local function AddCalendarTooltipLines(self)
	if not (calendarHovered and ShouldShowOn("calendar") and IsTooltipOwnedBy(self)) then
		return
	end
	RenderLines(GameTooltip, BuildTooltipLines(false))
end

local function SetupCalendar()
	local cal = GameTimeFrame
	if type(cal) ~= "table" or type(cal.HookScript) ~= "function" or calendarHooked == cal then
		return
	end
	calendarHooked = cal
	cal:HookScript("OnEnter", ns.Measured("AccountTimers: calendar enter", function()
		calendarHovered = true
		AccountTimers.ScanPlayerCooldowns()
		P.tooltipDirty = true
	end))
	cal:HookScript("OnLeave", ns.Measured("AccountTimers: calendar leave", function()
		calendarHovered = false
	end))
	cal:HookScript("OnHide", ns.Measured("AccountTimers: calendar hide", function()
		calendarHovered = false
	end))
	local updateCalendar = ns.Measured("AccountTimers: calendar tooltip", AddCalendarTooltipLines)
	cal:HookScript("OnUpdate", function(self)
		if calendarHovered then
			updateCalendar(self)
		end
	end)
end
AccountTimers.SetupCalendar = SetupCalendar

ns.AddTrackingEntry(function(root)
	local sub = root:CreateButton(L.TIMERS_TITLE)
	ns.AddSortedMenuEntries(sub, AddTimerMenuItems)
end)

---------------------------------------------------------------------------
-- Lifecycle and options
---------------------------------------------------------------------------
function AccountTimers:OnOptionChanged()
	P.tooltipDirty = true
	if TimeManagerClockButton and IsTooltipOwnedBy(TimeManagerClockButton) and type(TimeManagerClockButton_UpdateTooltip) == "function" then
		TimeManagerClockButton_UpdateTooltip()
	end
end

function AccountTimers:OnLogin()
	self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
		self.ScanPlayerCooldowns()
		self.ScanLockouts(false)
		RequestLockouts()
	end)
	self:RegisterEvent("PLAYER_REGEN_ENABLED", QueueCooldownScan)
	self:RegisterEvent("SPELL_UPDATE_COOLDOWN", QueueCooldownScan)
	self:RegisterEvent("BAG_UPDATE_COOLDOWN", QueueCooldownScan)
	self:RegisterEvent("SKILL_LINES_CHANGED", QueueCooldownScan)
	self:RegisterPlayerEvent("UNIT_SPELLCAST_SUCCEEDED", OnSpellCastSucceeded)
	self:RegisterEvent("TRADE_SKILL_SHOW", self.ScanTradeSkill)
	self:RegisterEvent("TRADE_SKILL_LIST_UPDATE", self.ScanTradeSkill)
	self:RegisterEvent("TRADE_SKILL_ITEM_CRAFTED_RESULT", function()
		self.ScanTradeSkill()
		QueueCooldownScan()
	end)
	self:RegisterEvent("UPDATE_INSTANCE_INFO", function()
		self.ScanLockouts(true)
	end)
	self:RegisterEvent("INSTANCE_LOCK_START", RequestLockouts)
	self:RegisterEvent("INSTANCE_LOCK_STOP", RequestLockouts)
	self:RegisterEvent("BOSS_KILL", RequestLockouts)
	self:RegisterEvent("ENCOUNTER_END", function(_, _, _, _, _, _, success)
		if not ns.Secret(success) and success == 1 then
			RequestLockouts()
		end
	end)

	ns.OnAddOnLoaded("Blizzard_TimeManager", SetupClock)
	ns.OnAddOnLoaded("Blizzard_Minimap", SetupCalendar)

	self.ScanPlayerCooldowns()
	self.ScanLockouts(false)
	ns.After("AccountTimers: initial raid info", 2, RequestLockouts)
end

AccountTimers.options = {
	{ key = "professionCooldowns", type = "toggle", name = L.TIMERS_PROF_OPT, desc = L.TIMERS_PROF_DESC, new = true },
	{ key = "showReadyCooldowns", type = "toggle", name = L.TIMERS_READY_OPT, desc = L.TIMERS_READY_DESC, parent = "professionCooldowns", new = true },
	{ key = "instanceLockouts", type = "toggle", name = L.TIMERS_LOCKOUTS_OPT, desc = L.TIMERS_LOCKOUTS_DESC, new = true },
	{ key = "tooltipTarget", type = "dropdown", name = L.TIMERS_TOOLTIP_OPT, desc = L.TIMERS_TOOLTIP_DESC, new = true,
		values = {
			{ "both", L.TIMERS_TOOLTIP_BOTH },
			{ "clock", L.TIMERS_TOOLTIP_CLOCK },
			{ "calendar", L.TIMERS_TOOLTIP_CALENDAR },
		},
	},
}
