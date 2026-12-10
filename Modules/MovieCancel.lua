local _, ns = ...
local L = ns.L

local MovieCancel = ns:NewModule("MovieCancel", {
	title = L.MOVIECANCEL_TITLE,
	order = 15.51,
	defaults = { autoConfirm = true },
})

local function CanConfirm(dialog)
	if not MovieCancel.db.autoConfirm or InCombatLockdown() or not dialog then
		return false
	end
	local visible = dialog:IsVisible()
	return not ns.Secret(visible) and visible
end

function MovieCancel:OnInitialize()
	if MovieFrame and type(MovieFrame.ShowCloseDialog) == "function" then
		-- PlayMovie shows the parent before hiding its old dialog. Only react to an explicit close request.
		hooksecurefunc(MovieFrame, "ShowCloseDialog", ns.Measured("MovieCancel: video", function(frame)
			if CanConfirm(frame.CloseDialog) then
				-- Let the native OnMovieFinished script restore the UI.
				frame:StopMovie()
			end
		end))
	end
	if CinematicFrame and CinematicFrame.closeDialog then
		hooksecurefunc(CinematicFrame.closeDialog, "Show", ns.Measured("MovieCancel: cinematic", function(dialog)
			-- This dialog also handles leaving vehicles and cancelling interactive scenes.
			local isRealCinematic = CinematicFrame.isRealCinematic
			if not ns.Secret(isRealCinematic) and isRealCinematic == true and CanConfirm(dialog) then
				StopCinematic()
			end
		end))
	end
end

MovieCancel.options = {
	{ key = "autoConfirm", type = "toggle", name = L.MOVIECANCEL_CONFIRM, desc = L.MOVIECANCEL_CONFIRM_DESC },
}
