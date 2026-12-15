-- Our own blocked calls are recorded from the first moment, with the loader step, and kept account-wide.
do
	local record = ns.RecordBlocked
	local blocked = ns.EarlyBlocked()
	local function SetStep(step)
		for i = 1, 200 do
			local name = debug.getupvalue(record, i)
			if not name then error("loadStep upvalue missing") end
			if name == "loadStep" then debug.setupvalue(record, i, step) return end
		end
	end
	local savedDb, savedBlocked, savedStack = ns.db, { unpack(blocked) }, debugstack
	debugstack = function() return "stack-here" end
	local db = {}
	wipe(blocked)
	ns.db = nil

	-- Before the saved variables exist: only in memory.
	SetStep("Settings")
	record("ADDON_ACTION_FORBIDDEN", ns.name, "IsUserOAuthed()")
	record("ADDON_ACTION_FORBIDDEN", "OtherAddon", "Foo()")
	assert(#blocked == 1, "only our own addon's calls are recorded")
	local first = blocked[1]
	assert(first.func == "IsUserOAuthed()" and first.step == "Settings" and first.stack == "stack-here",
		"entry keeps function, loader step and stack")

	-- Once the saved variables are loaded: written there, newest first, at most 20.
	ns.db = db
	SetStep("Quests: OnLogin")
	record("ADDON_ACTION_BLOCKED", ns.name, "UNKNOWN()")
	assert(db.blockedLog[1].func == "UNKNOWN()" and db.blockedLog[1].step == "Quests: OnLogin", "newest entry first")
	for i = 1, 30 do
		record("ADDON_ACTION_BLOCKED", ns.name, "Call" .. i .. "()")
	end
	assert(#db.blockedLog == 20 and db.blockedLog[1].func == "Call30()", "log keeps the last 20")
	assert(#blocked == 20, "memory list stays bounded")
	db.blockedLog = "broken"
	record("ADDON_ACTION_BLOCKED", ns.name, "Again()")
	assert(type(db.blockedLog) == "table" and db.blockedLog[1].func == "Again()", "a damaged log is replaced")

	-- The Errors module lists early entries with their step.
	local errors = ns:GetModule("Errors")
	local addBlocked = upvalue(errors.ImportEarlyBlocked, "AddBlocked")
	local entries = upvalue(addBlocked, "entries")
	local before = #entries
	wipe(blocked)
	blocked[1] = first
	errors:ImportEarlyBlocked()
	assert(#entries == before + 1 and entries[#entries].message:find("IsUserOAuthed() [Settings]", 1, true),
		"Errors lists the early call with its loader step")
	table.remove(entries)

	wipe(blocked)
	for i, entry in ipairs(savedBlocked) do blocked[i] = entry end
	ns.db, debugstack = savedDb, savedStack
	SetStep("after PLAYER_LOGIN")
	print("blocked early OK")
end
