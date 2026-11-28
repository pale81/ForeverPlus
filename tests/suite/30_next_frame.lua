-- Core: ns.NextFrame runs a step in a later rendered frame (GetTime() changes once per frame), never in the frame
-- that queued it, and a step queued by a step waits for the frame after.
(function()
	local savedGetTime = GetTime
	local driver = upvalue(ns.NextFrame, "nextFrameDriver")
	local onUpdate = driver:GetScript("OnUpdate")
	local time = 500
	GetTime = function() return time end
	local ran = {}
	ns.NextFrame("Test: first", function()
		ran[#ran + 1] = "first"
		ns.NextFrame("Test: second", function() ran[#ran + 1] = "second" end)
	end)
	assert(driver:IsShown(), "a queued step starts the driver")
	onUpdate(driver)
	assert(#ran == 0, "nothing runs in the frame that queued it")
	time = 500.016
	onUpdate(driver)
	assert(#ran == 1 and ran[1] == "first" and driver:IsShown(), "the next frame runs the step; its own step waits")
	time = 500.032
	onUpdate(driver)
	assert(#ran == 2 and ran[2] == "second" and not driver:IsShown(), "the frame after runs it and the driver rests")
	GetTime = savedGetTime
	print("next frame steps OK")
end)()
