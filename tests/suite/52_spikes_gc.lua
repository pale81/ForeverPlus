-- Spikes list: a slow frame in which the garbage collector ran says so, also when calls were recorded (a short
-- call that happened to start the collection otherwise looks slow), and the sampler of the CPU display too.
(function()
	local info = ns:GetModule("Info")
	local sample = uv(uv(info.UpdatePerformance, "SetupProfilerSampler"), "SampleAddonMetrics")
	local record = uv(sample, "RecordSpikeMoment")
	local reset = uv(info.ShowSpikes, "ResetSession")
	reset()
	local calls = { ["Info: UpdatePerformance"] = 15.6 }
	record(3100, { name = ns.name, title = ns.name, own = true }, 16, calls, nil, nil, nil, nil, true)
	local text = info.SpikesText()
	assert(text:find("Info: UpdatePerformance", 1, true) and text:find(ns.L.INFO_SPIKES_GC, 1, true),
		"a slow frame with calls and garbage collection is marked")
	reset()
	record(3101, { name = ns.name, title = ns.name, own = true }, 16, calls, nil, nil, nil, nil, false)
	text = info.SpikesText()
	assert(text:find("Info: UpdatePerformance", 1, true) and not text:find(ns.L.INFO_SPIKES_GC, 1, true),
		"without garbage collection there is no mark")
	reset()

	-- The sampler's own time carries (GC) when the collector ran inside it.
	local spikeFrame = uv(ns.SetSessionProfiler, "spikeFrame")
	local onUpdate = spikeFrame.scripts.OnUpdate
	local savedGC, savedClock, savedTime, savedSampler = collectgarbage, debugprofilestop, GetTime, ns.CorePrivate.sessionSampler
	local memory, clock, now = 5000, 0, 4000
	collectgarbage = function(option)
		if option == "count" then return memory end
		return savedGC(option)
	end
	debugprofilestop = function() return clock end
	GetTime = function() return now end
	ns.CorePrivate.sessionSampler = function()
		clock, memory = clock + 9, memory - 100
	end
	onUpdate(spikeFrame, 0)
	local frameCalls = uv(onUpdate, "frameCalls")
	assert(frameCalls["Info: CPU sampler (GC)"] and not frameCalls["Info: CPU sampler"],
		"the sampler with garbage collection inside is marked")
	now = now + 1
	ns.CorePrivate.sessionSampler = function() clock = clock + 9 end
	onUpdate(spikeFrame, 0)
	frameCalls = uv(onUpdate, "frameCalls")
	assert(frameCalls["Info: CPU sampler"] and not frameCalls["Info: CPU sampler (GC)"], "and without it not")
	collectgarbage, debugprofilestop, GetTime, ns.CorePrivate.sessionSampler = savedGC, savedClock, savedTime, savedSampler
	print("spikes mark garbage collection OK")
end)()
