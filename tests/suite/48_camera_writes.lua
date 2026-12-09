-- Camera: SetCVar fires CVAR_UPDATE for every addon and costs the frame it runs in. The end of a blend and the
-- restore after a dialog bubble must not bunch several writes into one frame, nor rewrite unchanged values.
(function()
	local camera = ns:GetModule("Camera")
	local dialog = ns:GetModule("Dialog")
	local saved = {
		GetCVar, SetCVar, GetCameraZoom, CameraZoomIn, CameraZoomOut, GetTime, ns.NewTicker,
		InCombatLockdown, dialog.ActiveBubbleKind, camera.db.saved, camera.db.enabled, camera.db.bubble,
		dialog.db.camera,
	}
	local cvars = {
		CameraKeepCharacterCentered = "1", CameraReduceUnexpectedMovement = "1", test_cameraDynamicPitch = "0",
		test_cameraOverShoulder = "0", test_cameraDynamicPitchBaseFovPad = "0.4",
		test_cameraDynamicPitchSmartPivotCutoffDist = "10",
		test_cameraTargetFocusInteractEnable = "0",
		test_cameraTargetFocusInteractStrengthYaw = "0.8", test_cameraTargetFocusInteractStrengthPitch = "0.45",
		cameraDistanceMaxZoomFactor = "2", cameraYawMoveSpeed = "180",
	}
	local before = {}
	for k, v in pairs(cvars) do before[k] = v end
	local now, zoom, activeKind = 300, 5.5, nil
	local writes, sameValue = 0, {}
	GetCVar = function(k) return cvars[k] end
	SetCVar = function(k, v)
		writes = writes + 1
		if math.abs(tonumber(cvars[k]) - tonumber(v)) < 0.000001 then sameValue[#sameValue + 1] = k end
		if k == "test_cameraDynamicPitchBaseFovPad" and tonumber(v) == 0.08 then
			cvars[k] = "0.079999998"
		else
			cvars[k] = tostring(v)
		end
	end
	GetCameraZoom = function() return zoom end
	CameraZoomOut = function(d) zoom = zoom + d end
	CameraZoomIn = function(d) zoom = zoom - d end
	GetTime = function() return now end
	ns.NewTicker = function() return { Cancel = function() end } end
	InCombatLockdown = function() return false end
	dialog.ActiveBubbleKind = function() return activeKind end
	camera.db.saved, camera.db.enabled, camera.db.bubble = {}, false, true
	dialog.db.camera = true
	camera:OnOptionChanged("enabled", false)

	local blender = uv(uv(camera.Apply, "BlendTo"), "blender")
	-- Runs frames until the blender stops; returns the most SetCVar calls in one frame.
	local function Pump(step)
		local most, frames = 0, 0
		while blender.scripts.OnUpdate and frames < 200 do
			frames = frames + 1
			now = now + step
			writes = 0
			blender.scripts.OnUpdate(blender, step)
			if writes > most then most = writes end
		end
		assert(frames < 200, "the blender stops")
		return most
	end

	activeKind = "MERCHANT_SHOW"
	writes = 0
	camera.OnDialogChanged()
	assert(writes <= 1, "opening the bubble writes one setting at once, the rest in the next frames: " .. writes)
	assert(Pump(0.1) <= 1, "the blend towards the bubble writes at most one setting per frame")
	assert(cvars.test_cameraOverShoulder == "1" and cvars.test_cameraDynamicPitchBaseFovPad == "0.079999998",
		"the bubble framing is reached")
	assert(#sameValue == 0, "client rounding does not repeatedly write the same camera setting")

	-- One long frame: the blend is due to end at once, shoulder and pad both still have to move.
	activeKind = nil
	writes = 0
	camera.OnDialogChanged()
	assert(writes <= 2, "closing the bubble writes only the focus switch and the cutoff at once: " .. writes)
	assert(cvars.test_cameraTargetFocusInteractEnable == "0", "the NPC focus is off at once")
	sameValue = {}
	now = now + 5
	writes = 0
	blender.scripts.OnUpdate(blender, 5)
	assert(writes <= 1, "the last step of a blend writes one setting per frame, not all at once: " .. writes)
	assert(Pump(0.016) <= 1, "putting the settings back after the bubble writes one setting per frame")
	assert(#sameValue == 0, "no setting is rewritten with the value it already has: " .. table.concat(sameValue, ", "))
	for k, v in pairs(before) do
		assert(cvars[k] == v, "closing the bubble puts back " .. k .. ": " .. tostring(cvars[k]))
	end
	assert(next(camera.db.saved) == nil and math.abs(zoom - 5.5) < 1e-4, "nothing stays saved, own zoom is back")

	-- A bubble opening while the settings are going back gets the action camera again.
	activeKind = "MERCHANT_SHOW"
	camera.OnDialogChanged()
	activeKind = nil
	camera.OnDialogChanged()
	now = now + 5
	blender.scripts.OnUpdate(blender, 5)
	blender.scripts.OnUpdate(blender, 0.016)
	blender.scripts.OnUpdate(blender, 0.016)
	activeKind = "TRAINER_SHOW"
	camera.OnDialogChanged()
	for _ = 1, 6 do
		now = now + 0.016
		blender.scripts.OnUpdate(blender, 0.016)
	end
	assert(cvars.CameraKeepCharacterCentered == "0" and cvars.test_cameraDynamicPitch == "1",
		"a bubble during the restore turns the action camera back on")
	Pump(0.1)
	assert(cvars.test_cameraOverShoulder == "1" and cvars.test_cameraDynamicPitchBaseFovPad == "0.079999998",
		"and reaches its framing")
	activeKind = nil
	camera.OnDialogChanged()
	Pump(0.1)
	for k, v in pairs(before) do
		assert(cvars[k] == v, "after the second bubble " .. k .. " is back: " .. tostring(cvars[k]))
	end
	assert(next(camera.db.saved) == nil, "nothing stays saved after the second bubble")

	-- Cinematic Camera on all the time: closing the bubble releases the focus through the situation check.
	camera.db.enabled = true
	camera:OnOptionChanged("enabled", true)
	now = now + 1
	camera.Update()
	Pump(0.1)
	activeKind = "MERCHANT_SHOW"
	now = now + 1
	writes = 0
	camera.OnDialogChanged()
	assert(writes <= 1, "opening the bubble with the camera on writes one setting at once: " .. writes)
	assert(Pump(0.1) <= 1, "and the others one per frame")
	assert(cvars.test_cameraTargetFocusInteractEnable == "1", "the bubble focuses the NPC with the camera on")
	activeKind = nil
	writes = 0
	camera.OnDialogChanged()
	assert(writes <= 1, "closing the bubble with the camera on writes only the focus switch at once: " .. writes)
	assert(cvars.test_cameraTargetFocusInteractEnable == "0", "the NPC focus is off at once")
	assert(Pump(0.016) <= 1, "the focus strengths go back one per frame")
	assert(cvars.test_cameraTargetFocusInteractStrengthYaw == "0.8"
		and cvars.test_cameraTargetFocusInteractStrengthPitch == "0.45", "the focus strengths are back")
	activeKind = "MERCHANT_SHOW"
	camera.OnDialogChanged()
	Pump(0.1)
	assert(cvars.test_cameraTargetFocusInteractEnable == "1" and cvars.test_cameraTargetFocusInteractStrengthPitch == "1",
		"the next bubble focuses the NPC again")
	activeKind = nil
	camera.OnDialogChanged()
	camera.db.enabled = false
	camera:OnOptionChanged("enabled", false)
	for k, v in pairs(before) do
		assert(cvars[k] == v, "switching the camera off puts back " .. k .. ": " .. tostring(cvars[k]))
	end

	camera.Stop()
	GetCVar, SetCVar, GetCameraZoom, CameraZoomIn, CameraZoomOut, GetTime, ns.NewTicker = unpack(saved, 1, 7)
	InCombatLockdown, dialog.ActiveBubbleKind, camera.db.saved, camera.db.enabled, camera.db.bubble = unpack(saved, 8, 12)
	dialog.db.camera = saved[13]
	print("camera writes spread over frames OK")
end)()
;(function()
	-- "Close the rest of the time" only outside instances and raids.
	local camera = ns:GetModule("Camera")
	local savedInstance = rawget(_G, "IsInInstance")
	local db = { close = true }
	IsInInstance = function() return false, "none" end
	assert(camera.Pick(camera.State(), db).key == "close", "close applies in the open world")
	IsInInstance = function() return true, "raid" end
	assert(camera.Pick(camera.State(), db).key == "outdoors", "close is off in a raid")
	IsInInstance = function() return true, "party" end
	assert(camera.Pick(camera.State(), db).key == "outdoors", "close is off in a dungeon")
	IsInInstance = savedInstance
	print("camera close only outside instances OK")
end)()
