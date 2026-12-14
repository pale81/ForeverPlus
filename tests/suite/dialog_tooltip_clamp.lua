-- Dialog bubble tooltips stay inside the screen (anchored downward and shifted when near screen edges,
-- including when the bubble hangs on a restricted nameplate).
(function()
	local dialog = ns:GetModule("Dialog")
	assert(type(dialog.ShowTooltip) == "function", "Dialog.ShowTooltip exists")

	local savedTooltip = rawget(_G, "GameTooltip")
	local savedParent = rawget(_G, "UIParent")
	local savedCursor = rawget(_G, "GetCursorPosition")

	local state = {
		owner = nil,
		anchor = nil,
		clamped = nil,
		shown = false,
		point = nil,
		tipW = 240,
		tipH = 300,
		tipScale = 1,
		screenW = 1200,
		screenH = 800,
		uiScale = 1,
		cursorX = 400,
		cursorY = 600,
	}

	local mockTip = {
		SetOwner = function(_, owner, anchor)
			state.owner = owner
			state.anchor = anchor
			state.shown = false
			state.point = nil
		end,
		SetClampedToScreen = function(_, clamped)
			state.clamped = clamped
		end,
		ClearAllPoints = function()
			state.point = nil
		end,
		SetPoint = function(_, point, relTo, relPoint, x, y)
			state.point = { point = point, relTo = relTo, relPoint = relPoint, x = x, y = y }
		end,
		Show = function()
			state.shown = true
		end,
		GetWidth = function() return state.tipW end,
		GetHeight = function() return state.tipH end,
		GetEffectiveScale = function() return state.tipScale end,
	}

	local mockParent = {
		GetWidth = function() return state.screenW end,
		GetHeight = function() return state.screenH end,
		GetEffectiveScale = function() return state.uiScale end,
	}

	local function MakeOwner(left, right, top, scale)
		return {
			GetLeft = function() return left end,
			GetRight = function() return right end,
			GetTop = function() return top end,
			GetEffectiveScale = function() return scale or 1 end,
		}
	end

	local function MakeRestrictedOwner()
		local function deny() error("Attempt to access restricted region") end
		return {
			GetLeft = deny,
			GetRight = deny,
			GetTop = deny,
			GetEffectiveScale = function() return 1 end,
		}
	end

	local ok, err = pcall(function()
		GameTooltip = mockTip
		UIParent = mockParent
		GetCursorPosition = function() return state.cursorX, state.cursorY end

		-- 1) Upper-middle row: opens to the right, grows downward without clipping the top.
		local filled = false
		local row1 = MakeOwner(100, 360, 600)
		dialog.ShowTooltip(row1, function(tip)
			assert(tip == mockTip, "fill receives GameTooltip")
			filled = true
		end)
		assert(filled and state.shown, "tooltip filled and shown")
		assert(state.owner == row1 and state.anchor == "ANCHOR_NONE", "uses ANCHOR_NONE instead of ANCHOR_RIGHT")
		assert(state.clamped == true, "clamped to screen enabled")
		assert(state.point.point == "TOPLEFT" and state.point.relPoint == "TOPRIGHT", "anchored right of row")
		assert(state.point.x == 4 and state.point.y == 0, "no vertical shift needed when fitting downward")

		-- 2) Owner above top edge: shifted down so top stays inside screen.
		local topRow = MakeOwner(100, 360, 820)
		dialog.ShowTooltip(topRow)
		assert(state.point.point == "TOPLEFT" and state.point.relPoint == "TOPRIGHT")
		assert(state.point.y == -28, "shifted down below top edge: got " .. tostring(state.point.y))

		-- 3) Owner near bottom edge: shifted up so bottom stays inside screen.
		local bottomRow = MakeOwner(100, 360, 120)
		dialog.ShowTooltip(bottomRow)
		assert(state.point.point == "TOPLEFT" and state.point.relPoint == "TOPRIGHT")
		assert(state.point.y == 188, "shifted up above bottom edge: got " .. tostring(state.point.y))

		-- 4) Owner near right edge: flips to the left side of the row.
		local rightRow = MakeOwner(900, 1150, 600)
		dialog.ShowTooltip(rightRow)
		assert(state.point.point == "TOPRIGHT" and state.point.relPoint == "TOPLEFT", "flips to left near right edge")
		assert(state.point.x == -4 and state.point.y == 0)

		-- 5) Restricted nameplate-attached owner: falls back to cursor without error and clamps both edges.
		local plateRow = MakeRestrictedOwner()
		state.cursorX, state.cursorY = 400, 820
		dialog.ShowTooltip(plateRow)
		assert(state.point.point == "TOPLEFT" and state.point.relPoint == "TOPRIGHT")
		assert(state.point.y == -28, "restricted owner shifts down from top edge: got " .. tostring(state.point.y))

		state.cursorX, state.cursorY = 400, 100
		dialog.ShowTooltip(plateRow)
		assert(state.point.y == 208, "restricted owner shifts up from bottom edge: got " .. tostring(state.point.y))

		-- 6) Oversized tooltip taller than screen: keeps top edge visible (title not cut off).
		state.tipH = 900
		local midRow = MakeOwner(100, 360, 500)
		dialog.ShowTooltip(midRow)
		assert(state.point.y == 292, "oversized tooltip pins top edge to screen top: got " .. tostring(state.point.y))
	end)

	GameTooltip = savedTooltip
	UIParent = savedParent
	GetCursorPosition = savedCursor
	if not ok then error(err) end
end)()
