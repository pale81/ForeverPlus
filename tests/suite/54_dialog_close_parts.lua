-- Closing a dialog bubble: nameplates, game windows, Wanderlust and the camera are measured each on their own, so
-- a slow close in /fp messen names the part that costs.
(function()
	local dialog = ns:GetModule("Dialog")
	local hide = uv(dialog.Apply, "Hide")
	local savedTime, savedTimings = GetTime, ns.timings
	local now = 900
	GetTime = function() return now end
	ns.SetMeasuring(true)
	now = now + 1
	hide()
	local parts = { "NPC plate", "bubble", "game windows", "friendly plates", "Wanderlust", "camera" }
	for _, part in ipairs(parts) do
		local found
		for name in pairs(ns.timings) do
			if name:find("Dialog close: " .. part, 1, true) == 1 then found = true end
		end
		assert(found, "closing the bubble measures " .. part)
	end
	ns.SetMeasuring(false)
	ns.timings, GetTime = savedTimings, savedTime
	print("dialog close parts measured OK")
end)()
