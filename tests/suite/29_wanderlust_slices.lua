-- Wanderlust: the soft-hide fades the interface frames from the next rendered frame on, a few at a time within a
-- time budget per frame, the transient HUD frames included; a soft-hide that ends early stops the remaining slices.
(function()
	local P = ns.WanderlustPrivate
	local saved = { children = UIParent.GetChildren, after = ns.NextFrame, clock = debugprofilestop, minimap = Minimap,
		target = rawget(_G, "TargetFrame") }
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
	-- A transient HUD frame that is hidden right now still fades, so it stays transparent when it appears.
	local target = NewFrame("Frame")
	target.shown, target.alpha = false, 1
	TargetFrame = target
	local timers = {}
	ns.NextFrame = function(name, fn) timers[#timers + 1] = { name = name, fn = fn } end
	local function Faded()
		local count = 0
		for _, frame in ipairs(children) do
			if frame.alpha == 0 then count = count + 1 end
		end
		return count
	end

	P.EnterSoftHide()
	assert(Faded() == 0 and target.alpha == 1, "the frame of the hide timer fades nothing yet")
	assert(#timers == 1 and timers[1].name == "Wanderlust: hide interface (frames)", "the fading starts in the next frame")
	table.remove(timers, 1).fn()
	local first = Faded()
	assert(first > 0 and first < #children and #timers == 1, "the first slice fades only part of the interface")
	local slices = 0
	while timers[1] and slices < #children do
		local before = Faded()
		table.remove(timers, 1).fn()
		assert(Faded() - before <= 4, "each slice stays within its budget")
		slices = slices + 1
	end
	assert(Faded() == #children and not timers[1], "all interface frames are faded in the end")
	assert(target.alpha == 0, "the hidden target frame is faded too")
	P.ExitSoftHide()
	assert(Faded() == #children and #timers == 1 and timers[1].name == "Wanderlust: show interface (frames)",
		"the alpha comes back from the next frame on")
	table.remove(timers, 1).fn()
	local back = #children - Faded()
	assert(back > 0 and back < #children and #timers == 1, "the first slice restores only part of the interface")
	while timers[1] do
		table.remove(timers, 1).fn()
	end
	assert(Faded() == 0 and children[1].alpha == 0.9 and target.alpha == 1, "leaving the soft-hide restores the alpha")

	-- A new soft-hide while frames still come back finishes the restore first, so it records the real alpha.
	P.EnterSoftHide()
	while timers[1] do
		table.remove(timers, 1).fn()
	end
	P.ExitSoftHide()
	table.remove(timers, 1).fn()
	timers = {}
	P.EnterSoftHide()
	assert(Faded() == 0 and children[#children].alpha == 0.9, "the pending restore is finished at once")
	while timers[1] do
		table.remove(timers, 1).fn()
	end
	P.ExitSoftHide()
	while timers[1] do
		table.remove(timers, 1).fn()
	end
	assert(Faded() == 0 and children[1].alpha == 0.9, "the alpha after the second soft-hide is the real one")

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
	while timers[1] do
		table.remove(timers, 1).fn()
	end
	assert(last.alpha == 0.9, "the angler extra gets its own alpha back")

	-- A soft-hide that ends before the slices finish leaves the rest alone.
	timers = {}
	P.EnterSoftHide()
	P.ExitSoftHide()
	while timers[1] do
		table.remove(timers, 1).fn()
	end
	assert(Faded() == 0, "the remaining slices stop with the soft-hide")

	UIParent.GetChildren, ns.NextFrame, debugprofilestop, Minimap = saved.children, saved.after, saved.clock, saved.minimap
	TargetFrame = saved.target
	print("wanderlust soft-hide slices OK")
end)()
