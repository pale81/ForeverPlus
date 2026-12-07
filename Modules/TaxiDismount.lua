-- Dismounts when the flight map opens, so picking a route does not fail with
-- "You are already mounted! Dismount first." (ERR_TAXIPLAYERALREADYMOUNTED).
-- Shapeshift forms are left alone: IsMounted() is false for them and cancelling one is protected.
local _, ns = ...
local L = ns.L

local TaxiDismount = ns:NewModule("TaxiDismount", {
	title = L.TAXIDISMOUNT_TITLE,
	order = 5.31,
	defaults = {
		enabled = true,
	},
})

-- Only a readable answer counts; a secret or unknown one leaves the player on the mount.
local function Is(value, expected)
	return not ns.Secret(value) and value == expected
end

-- Never in combat, never in the air (a flying mount would drop the player).
function TaxiDismount.ShouldDismount()
	if not Is(IsMounted(), true) or InCombatLockdown() then
		return false
	end
	if not Is(UnitAffectingCombat("player"), false) then
		return false
	end
	return not IsFlying or Is(IsFlying(), false)
end

local function OnTaxiMapOpened()
	if TaxiDismount.ShouldDismount() then
		Dismount()
	end
end

function TaxiDismount:Apply()
	self:ToggleEvent("TAXIMAP_OPENED", self.db.enabled, ns.Measured("TaxiDismount: taxi map", OnTaxiMapOpened))
end

function TaxiDismount:OnLogin()
	self:Apply()
end

function TaxiDismount:OnOptionChanged()
	self:Apply()
end

TaxiDismount.options = {
	{ key = "enabled", type = "toggle", name = L.TAXIDISMOUNT_ENABLE, desc = L.TAXIDISMOUNT_ENABLE_DESC, new = true },
}
