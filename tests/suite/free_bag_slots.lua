-- Free bag slots on the backpack button: only bags that take any item count, the number turns red from 2 free
-- slots down, Blizzard's own rewrites are overwritten again, and switching the option off hands the number back.
(function()
	local items = ns:GetModule("Items")
	assert(items.defaults.freeSlotsCount == true, "free slots on the backpack button: on by default")
	local option
	for _, opt in ipairs(items.options) do
		if opt.key == "freeSlotsCount" then
			option = opt
		end
	end
	assert(option and option.new == true and option.type == "toggle", "free slots option is a new toggle")

	assert(items.FreeSlotsLow(0) and items.FreeSlotsLow(2), "0 and 2 free slots are low")
	assert(not items.FreeSlotsLow(3) and not items.FreeSlotsLow(nil), "3 free slots or no count are not low")

	-- A backpack button like Blizzard's: a number with its own colour and the CVar that shows it.
	local label = { text = "(99)", r = 1, g = 1, b = 1, shown = false }
	function label:SetText(text) self.text = text end
	function label:SetTextColor(r, g, b) self.r, self.g, self.b = r, g, b end
	function label:GetTextColor() return self.r, self.g, self.b end
	function label:Show() self.shown = true end
	function label:SetShown(shown) self.shown = shown and true or false end
	local button = { FreeSlots = label, freeSlots = 7 }
	function button:UpdateFreeSlots() label:SetText("(" .. self.freeSlots .. ")") end
	function button:SetCountShown(shown) label:SetShown(shown) end
	local hooks = {}
	local free = { [0] = { 2, 0 }, [1] = { 0, 0 }, [2] = { 20, 1 }, [3] = { 0, 0 }, [4] = { 0, 0 } } -- bag 2: a quiver
	local cvar = "0"
	local state = items.freeSlotsState
	local saved = { state.free, state.hooked, state.frame, state.color, items.db.freeSlotsCount }
	state.free, state.hooked, state.frame, state.color = nil, false, nil, nil

	local events = {}
	WithMocks({
		CreateFrame = function()
			local frame = NewFrame("Frame")
			frame.RegisterEvent = function(_, event) events[event] = true end
			frame.UnregisterAllEvents = function() wipe(events) end
			return frame
		end,
		MainMenuBarBackpackButton = button,
		hooksecurefunc = function(tbl, method, fn)
			assert(tbl == button, "hooks only the backpack button")
			hooks[method] = fn
		end,
		C_Container = { GetContainerNumFreeSlots = function(bag) return free[bag][1], free[bag][2] end },
		GetCVar = function(name) return name == "displayFreeBagSlots" and cvar or nil end,
	}, function()
		items.db.freeSlotsCount = true
		items:UpdateFreeSlotsLabel()
		assert(hooks.UpdateFreeSlots and hooks.SetCountShown, "Blizzard's updates of the number are followed")
		assert(events.BAG_UPDATE_DELAYED, "counted after bag updates")
		assert(label.text == "(2)", "the quiver does not count: " .. label.text)
		assert(label.shown, "the number shows although Blizzard's setting is off")
		assert(label.r == RED_FONT_COLOR.r and label.g == RED_FONT_COLOR.g, "2 free slots are red")

		free[1][1] = 5
		state.frame:GetScript("OnEvent")(state.frame, "BAG_UPDATE_DELAYED")
		assert(label.text == "(7)" and label.r == 1 and label.g == 1 and label.b == 1, "7 free slots: own colour again")

		-- Blizzard writes its own count and hides the number after a CVar change; the hooks restore ours.
		button:UpdateFreeSlots()
		hooks.UpdateFreeSlots(button)
		button:SetCountShown(false)
		hooks.SetCountShown(button, false)
		assert(label.text == "(7)" and label.shown, "Blizzard's rewrite is overwritten without counting again")

		free[0][1] = 0
		free[1][1] = 1
		state.frame:GetScript("OnEvent")(state.frame, "BAG_UPDATE_DELAYED")
		assert(label.text == "(1)" and label.r == RED_FONT_COLOR.r, "1 free slot is red")

		-- Off: Blizzard's number, colour and visibility come back, and its later updates stay untouched.
		items.db.freeSlotsCount = false
		items:UpdateFreeSlotsLabel()
		assert(label.text == "(7)" and label.r == 1 and label.g == 1 and label.b == 1, "Blizzard's count and colour return")
		assert(not label.shown, "hidden again as Blizzard's setting says")
		assert(state.free == nil and next(events) == nil, "no count and no event while off")
		button.freeSlots = 4
		button:UpdateFreeSlots()
		hooks.UpdateFreeSlots(button)
		assert(label.text == "(4)", "with the option off the hook leaves Blizzard's number")

		-- On again: no second set of hooks.
		hooks = {}
		items.db.freeSlotsCount = true
		items:UpdateFreeSlotsLabel()
		assert(next(hooks) == nil and label.text == "(1)", "hooked once, counted again when switched on")
	end)
	state.free, state.hooked, state.frame, state.color, items.db.freeSlotsCount = unpack(saved, 1, 5)
	print("free bag slots OK")
end)()
