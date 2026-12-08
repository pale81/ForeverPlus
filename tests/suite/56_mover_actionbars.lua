-- Edit Mode action bar toggle panel: shows beside EditModeManagerFrame, toggles bars 2–8
-- with a rapid-click cache, respects combat lockdown and forced visibility, and hides with Edit Mode.
(function()
	local Mover = ns:GetModule("Mover")
	local P = ns.MoverPrivate
	assert(Mover.db.actionBarToggles == true, "actionBarToggles defaults to true")
	local optFound = false
	for _, opt in ipairs(Mover.options) do
		if opt.key == "actionBarToggles" then
			optFound = true
			assert(opt.new == true, "actionBarToggles option is marked new")
		end
	end
	assert(optFound, "actionBarToggles option is registered on Mover")

	local savedManager = EditModeManagerFrame
	local savedGet = GetActionBarToggles
	local savedSet = SetActionBarToggles
	local savedUpdate = MultiActionBar_Update
	local savedCombat = InCombatLockdown
	local savedGameRules = C_GameRules
	local savedLabel = ACTIONBARS_LABEL
	local savedFmt = OPTION_SHOW_ACTION_BAR

	local serverState = { true, false, false, false, false, false, false }
	local lastSent
	local updateCalls = 0
	local inCombat = false
	local forcedVisibility = false

	GetActionBarToggles = function()
		return serverState[1], serverState[2], serverState[3], serverState[4],
			serverState[5], serverState[6], serverState[7]
	end
	SetActionBarToggles = function(b1, b2, b3, b4, b5, b6, b7)
		lastSent = { b1, b2, b3, b4, b5, b6, b7 }
	end
	MultiActionBar_Update = function()
		updateCalls = updateCalls + 1
	end
	InCombatLockdown = function()
		return inCombat
	end
	C_GameRules = {
		IsMultiActionBarVisibilityForced = function()
			return forcedVisibility
		end,
	}
	ACTIONBARS_LABEL = "Action Bars"
	OPTION_SHOW_ACTION_BAR = "Action Bar %d"

	local manager = CreateFrame("Frame", "TestEditModeManagerFrame", UIParent)
	manager:Hide()
	EditModeManagerFrame = manager
	local function ShowManager()
		manager:Show()
		if manager.scripts.OnShow then manager.scripts.OnShow(manager) end
	end
	local function HideManager()
		manager:Hide()
		if manager.scripts.OnHide then manager.scripts.OnHide(manager) end
	end

	P.SetupEditModeActionBars()
	assert(not _G.ForeverPlusEditModeActionBars or not _G.ForeverPlusEditModeActionBars:IsShown(),
		"panel stays hidden while EditModeManagerFrame is hidden")

	ShowManager()
	local panel = _G.ForeverPlusEditModeActionBars
	assert(panel and panel:IsShown(), "panel shows when EditModeManagerFrame opens")

	local checks = panel.checks
	assert(#checks == 7, "seven checkboxes for action bars 2 through 8")
	for _, check in ipairs(checks) do
		check.SetChecked = function(self, v) self._checked = v and true or false end
		check.GetChecked = function(self) return self._checked and true or false end
		check.SetEnabled = function(self, v) self._enabled = v and true or false end
		check.IsEnabled = function(self) return self._enabled ~= false end
	end
	HideManager()
	ShowManager()
	assert(checks[1]:GetChecked() == true, "bar 2 synced from GetActionBarToggles")
	assert(checks[2]:GetChecked() == false, "bar 3 synced from GetActionBarToggles")

	-- Rapid clicks before server mirrors state back must preserve both toggles.
	checks[2]:SetChecked(true)
	checks[2].scripts.OnClick(checks[2])
	assert(lastSent and lastSent[1] == true and lastSent[2] == true, "bar 3 enabled alongside bar 2")
	assert(updateCalls == 1, "MultiActionBar_Update called on first toggle")

	checks[5]:SetChecked(true)
	checks[5].scripts.OnClick(checks[5])
	assert(lastSent[1] == true and lastSent[2] == true and lastSent[5] == true,
		"rapid second toggle preserves earlier un-mirrored toggle")
	assert(updateCalls == 2, "MultiActionBar_Update called on second toggle")

	-- Combat guard blocks toggling and reverts checkbox state.
	inCombat = true
	local prevSent = lastSent
	checks[3]:SetChecked(true)
	checks[3].scripts.OnClick(checks[3])
	assert(lastSent == prevSent, "combat blocks SetActionBarToggles")
	assert(checks[3]:GetChecked() == false, "combat reverts checkbox state")
	inCombat = false

	-- Forced visibility disables checkboxes.
	forcedVisibility = true
	HideManager()
	assert(not panel:IsShown(), "panel hides when EditModeManagerFrame closes")
	ShowManager()
	assert(checks[1]:IsEnabled() == false, "forced visibility disables checkboxes")
	forcedVisibility = false
	HideManager()
	ShowManager()
	assert(checks[1]:IsEnabled() == true, "checkboxes re-enable when visibility is not forced")

	-- Option toggle hides and re-shows panel immediately while Edit Mode is open.
	ns.SetOption("Mover", "actionBarToggles", false)
	assert(not panel:IsShown(), "disabling option hides panel while Edit Mode is open")
	ns.SetOption("Mover", "actionBarToggles", true)
	assert(panel:IsShown(), "re-enabling option shows panel while Edit Mode is open")

	HideManager()
	assert(not panel:IsShown(), "panel hides on final Edit Mode close")

	EditModeManagerFrame = savedManager
	GetActionBarToggles = savedGet
	SetActionBarToggles = savedSet
	MultiActionBar_Update = savedUpdate
	InCombatLockdown = savedCombat
	C_GameRules = savedGameRules
	ACTIONBARS_LABEL = savedLabel
	OPTION_SHOW_ACTION_BAR = savedFmt
	print("mover edit mode action bar toggles OK")
end)()
