-- Class supplies: counts ammo and class reagents (soul shards, runes, ankhs, candles, powder, seeds ...)
-- whenever the bags change and warns once in the chat when a supply drops below its warning level, anywhere,
-- not only on instance entry like EquipGuard. Only reagents of spells the character knows count; the warning
-- comes again only after the supply was topped up above the level.
local _, ns = ...
local L = ns.L

local SupplyWatch = ns:NewModule("SupplyWatch", {
	title = L.SUPPLYWATCH_TITLE,
	order = 4.96,
	defaults = {
		enabled = true,
	},
})

local AMMO_SLOT = ns.Number(INVSLOT_AMMO, 0)
local CHECK_DELAY = 1 -- bag events come in bursts (each shot, each purchase)
local LOGIN_DELAY = 5 -- item counts are not reliable right after logging in

local warned = {} -- supply key -> true while it stays below its level
local pending = false
local ready = false

---------------------------------------------------------------------------
-- Rules (no side effects, tested without the game)
---------------------------------------------------------------------------

-- readings: { { key, name, count, warn } ... }. Returns the readings that newly dropped below their level and
-- clears the mark of those back at or above it. A reading with an unknown count changes nothing.
function SupplyWatch.NewlyLow(readings, marks)
	local low = {}
	for _, reading in ipairs(readings) do
		local count = reading.count
		if type(count) == "number" then
			if count < reading.warn then
				if not marks[reading.key] then
					marks[reading.key] = true
					low[#low + 1] = reading
				end
			else
				marks[reading.key] = nil
			end
		end
	end
	return low
end

-- The supplies of the character right now: ammo when a bow, gun or crossbow is equipped, and the reagents of
-- the class spells it knows. Counts the client hands out as protected values stay unknown (nil).
function SupplyWatch.Readings()
	local readings = {}
	local guard = ns:GetModule("EquipGuard")
	if not guard then
		return readings
	end
	local _, classToken = UnitClass("player")
	if guard.HasAmmoWeapon() and GetInventoryItemCount then
		local ammoID = ns.Number(GetInventoryItemID and GetInventoryItemID("player", AMMO_SLOT))
		readings[#readings + 1] = {
			key = "ammo",
			name = ammoID and ammoID > 0 and guard.ItemDisplayName(ammoID, L.SUPPLYWATCH_AMMO) or L.SUPPLYWATCH_AMMO,
			count = ns.Number(GetInventoryItemCount("player", AMMO_SLOT)),
			warn = guard.MinAmmo(classToken),
		}
	end
	local rules = classToken and guard.CLASS_REAGENTS[classToken]
	if rules and C_Item and C_Item.GetItemCount then
		for _, rule in ipairs(rules) do
			if guard.KnowsAnySpell(rule.spells) then
				local total = 0
				for _, itemID in ipairs(rule.items) do
					local count = ns.Number(C_Item.GetItemCount(itemID))
					total = total and count and total + count or nil
				end
				readings[#readings + 1] = {
					key = rule.fallbackKey,
					name = guard.ItemDisplayName(rule.items[#rule.items], L[rule.fallbackKey]),
					count = total,
					warn = rule.warn or rule.min,
				}
			end
		end
	end
	return readings
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local function Check()
	pending = false
	if not (ready and SupplyWatch.db.enabled) then -- turned off while the check was waiting
		return
	end
	for _, reading in ipairs(SupplyWatch.NewlyLow(SupplyWatch.Readings(), warned)) do
		ns.Print(L.SUPPLYWATCH_LOW, reading.name, reading.count, reading.warn)
	end
end

local function Schedule()
	if pending then
		return
	end
	pending = true
	ns.After("SupplyWatch: check", CHECK_DELAY, Check)
end

function SupplyWatch:Apply()
	local on = ready and self.db.enabled and true or false -- nothing before the first count after logging in
	self:ToggleEvent("BAG_UPDATE_DELAYED", on, Schedule)
	self:ToggleEvent("PLAYER_EQUIPMENT_CHANGED", on, Schedule)
	self:ToggleEvent("SPELLS_CHANGED", on, Schedule)
	if on then
		Schedule()
	else
		wipe(warned)
	end
end

function SupplyWatch:OnLogin()
	ns.After("SupplyWatch: login", LOGIN_DELAY, function()
		ready = true
		SupplyWatch:Apply()
	end)
end

function SupplyWatch:OnOptionChanged()
	self:Apply()
end

SupplyWatch.options = {
	{ key = "enabled", type = "toggle", name = L.SUPPLYWATCH_ENABLE, desc = L.SUPPLYWATCH_ENABLE_DESC, new = true },
}
