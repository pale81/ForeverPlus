do
	local module = ns:GetModule("MovieCancel")
	local inCombat, videoVisible, cinematicVisible = false, false, false
	local videoStops, cinematicStops = 0, 0
	local secretFlag = {}
	local video = {
		CloseDialog = { IsVisible = function() return videoVisible end },
		ShowCloseDialog = function() videoVisible = true end,
		StopMovie = function() videoStops = videoStops + 1 end,
	}
	local dialog = {
		Show = function() cinematicVisible = true end,
		IsVisible = function() return cinematicVisible end,
	}
	local cinematic = { closeDialog = dialog, isRealCinematic = true }
	WithMocks({
		MovieFrame = video,
		CinematicFrame = cinematic,
		StopCinematic = function() cinematicStops = cinematicStops + 1 end,
		InCombatLockdown = function() return inCombat end,
		issecretvalue = function(value) return value == secretFlag end,
		hooksecurefunc = function(object, method, callback)
			assert((object == video and method == "ShowCloseDialog") or (object == dialog and method == "Show"))
			local original = object[method]
			object[method] = function(self)
				original(self)
				callback(self)
			end
		end,
	}, function()
		assert(module.db.autoConfirm == true, "video skip confirmation defaults on")
		assert(ns.CopyDefaults(module.defaults, { autoConfirm = false }).autoConfirm == false,
			"loading defaults preserves a saved opt-out")
		module:OnInitialize()
		assert(videoStops == 0 and cinematicStops == 0, "initialization leaves playback alone")
		video:ShowCloseDialog()
		dialog:Show()
		assert(videoStops == 1 and cinematicStops == 1, "both playback dialogs confirm a requested skip")

		ns.SetOption("MovieCancel", "autoConfirm", false)
		video:ShowCloseDialog()
		dialog:Show()
		assert(videoStops == 1 and cinematicStops == 1, "switching off restores manual confirmations")
		ns.SetOption("MovieCancel", "autoConfirm", true)

		inCombat = true
		video:ShowCloseDialog()
		dialog:Show()
		assert(videoStops == 1 and cinematicStops == 1, "combat leaves the dialog open")
		inCombat = false
		video:ShowCloseDialog()
		dialog:Show()
		assert(videoStops == 2 and cinematicStops == 2, "requesting again in an open dialog works after combat")

		cinematic.isRealCinematic = false
		dialog:Show()
		cinematic.isRealCinematic = secretFlag
		dialog:Show()
		assert(cinematicStops == 2, "vehicle, scene and unreadable flags keep the manual dialog")

		cinematic.isRealCinematic = true
		dialog.IsVisible = function() return secretFlag end
		dialog:Show()
		assert(cinematicStops == 2, "unreadable visibility keeps the manual dialog")
	end)
	print("movie cancel OK")
end
