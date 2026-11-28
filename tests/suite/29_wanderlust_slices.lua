-- Wanderlust: the soft-hide fades the interface frames a few at a time within a time budget per rendered frame,
-- the rest in the following frames; a soft-hide that ends early stops the remaining slices.
(function()
	local P = ns.WanderlustPrivate
	local saved = { children = UIParent.GetChildren, after = ns.After, clock = debugprofilestop, minimap = Minimap }
	local now = 0
	debugprofilestop = function() return now end
	local fakeMinimap = { shown = true }
	function fakeMinimap:IsForbidden() return false end
	function fakeMinimap:IsShown() return self.shown end
	function fakeMinimap:Show() self.shown = true end
	function fakeMinimap:Hide() self.shown = false end
	function fakeMinimap:GetAlpha() return 1 end
	function fakeMinimap:SetAlpha() end
	Minimap = fakeMinimap
	-- Each alpha change costs 1 ms on the fake clock.
	local children = {}
	for i = 1, 12 do
		local frame = NewFrame("Frame")
		frame.alpha = 0.9
		frame.SetAlpha = function(self, alpha)
			now = now + 1
			self.alpha = alpha
		end
		children[i] = frame
	end
	UIParent.GetChildren = function() return unpack(children) end
	local timers = {}
	ns.After = function(name, _, fn) timers[#timers + 1] = { name = name, fn = fn } end
	local function Faded()
		local count = 0
		for _, frame in ipairs(children) do
			if frame.alpha == 0 then count = count + 1 end
		end
		return count
	end

	P.EnterSoftHide()
	local first = Faded()
	assert(first > 0 and first < #children, "the first frame fades only part of the interface")
	assert(#timers == 1 and timers[1].name == "Wanderlust: hide interface (frames)", "the rest waits for the next frame")
	local slices = 0
	while timers[1] and slices < #children do
		local before = Faded()
		table.remove(timers, 1).fn()
		assert(Faded() - before <= 4, "each slice stays within its budget")
		slices = slices + 1
	end
	assert(Faded() == #children and not timers[1], "all interface frames are faded in the end")
	P.ExitSoftHide()
	assert(Faded() == 0 and children[1].alpha == 0.9, "leaving the soft-hide restores the alpha")

	-- A frame the angler mode already faded as an extra in the meantime stays with the angler mode.
	timers = {}
	P.EnterSoftHide()
	local last = children[#children]
	P.softHidden.extra[last] = 0.9
	last.alpha = 0
	while timers[1] do
		table.remove(timers, 1).fn()
	end
	assert(P.softHidden.frames[last] == nil, "the slices skip frames faded as angler extras")
	P.ExitSoftHide()
	assert(last.alpha == 0.9, "the angler extra gets its own alpha back")

	-- A soft-hide that ends before the slices finish leaves the rest alone.
	timers = {}
	P.EnterSoftHide()
	P.ExitSoftHide()
	while timers[1] do
		table.remove(timers, 1).fn()
	end
	assert(Faded() == 0, "the remaining slices stop with the soft-hide")

	UIParent.GetChildren, ns.After, debugprofilestop, Minimap = saved.children, saved.after, saved.clock, saved.minimap
	print("wanderlust soft-hide slices OK")
end)()
