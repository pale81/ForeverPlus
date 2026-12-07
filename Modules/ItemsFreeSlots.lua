-- Items: the free bag slots on the backpack button, red when the bags are almost full.
-- Blizzard's own number (MainMenuBarBackpackButton.FreeSlots, shown with the CVar displayFreeBagSlots) is reused:
-- it gets the count of the bags that take any item, a warning colour, and stays shown while the option is on.
local _, ns = ...
local Items = ns:GetModule("Items")

local LOW = 2 -- from this many free slots down, the number turns red
local FORMAT = "(%d)" -- Blizzard's FREE_SLOTS_FORMAT is a local of its file
local state = { free = nil, hooked = false, frame = nil, color = nil }
Items.freeSlotsState = state

function Items.FreeSlotsLow(free)
	return free ~= nil and free <= LOW
end

local function Label()
	local button = MainMenuBarBackpackButton
	return button and button.FreeSlots, button
end

-- Writes the counted number and its colour; with the option off, Blizzard keeps its own number.
local function Apply()
	local label = Label()
	if not (label and Items.db.freeSlotsCount and state.free) then
		return
	end
	if not state.color then
		state.color = { label:GetTextColor() }
	end
	label:SetText(FORMAT:format(state.free))
	if Items.FreeSlotsLow(state.free) then
		label:SetTextColor(RED_FONT_COLOR:GetRGB())
	else
		label:SetTextColor(unpack(state.color))
	end
	label:Show()
end

local function Restore()
	local label, button = Label()
	if not (label and state.color) then
		return
	end
	label:SetTextColor(unpack(state.color))
	label:SetText(FORMAT:format(ns.Number(button.freeSlots, 0)))
	label:SetShown(GetCVar("displayFreeBagSlots") == "1")
end

function Items.UpdateFreeSlotsCount()
	state.free = Items.FreeSlots()
	Apply()
end

function Items:UpdateFreeSlotsLabel()
	local label, button = Label()
	if not label then
		return
	end
	if not state.frame then
		state.frame = CreateFrame("Frame")
		state.frame:SetScript("OnEvent", ns.Measured("Items: free bag slots", Items.UpdateFreeSlotsCount))
	end
	if self.db.freeSlotsCount then
		if not state.hooked then
			-- Blizzard rewrites and shows or hides its number after bag and CVar changes.
			local reapply = ns.Measured("Items: free slots label", Apply)
			hooksecurefunc(button, "UpdateFreeSlots", reapply)
			hooksecurefunc(button, "SetCountShown", reapply)
			state.hooked = true
		end
		state.frame:RegisterEvent("BAG_UPDATE_DELAYED")
		Items.UpdateFreeSlotsCount()
	else
		state.frame:UnregisterAllEvents()
		Restore()
		state.free = nil
	end
end
