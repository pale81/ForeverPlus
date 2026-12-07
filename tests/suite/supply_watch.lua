-- SupplyWatch: counts ammo and the reagents of known class spells and warns once in the chat when a supply
-- drops below its level, again only after it was topped up. Shares its rules with EquipGuard.
(function()
	local mod = ns:GetModule("SupplyWatch")
	local guard = ns:GetModule("EquipGuard")
	assert(mod and guard, "SupplyWatch and EquipGuard loaded")
	assert(mod.db.enabled == true, "supply warning on by default")
	for _, opt in ipairs(mod.options) do
		assert(opt.new == true, "SupplyWatch option marked new: " .. tostring(opt.key))
	end
	for class, rules in pairs(guard.CLASS_REAGENTS) do
		for _, rule in ipairs(rules) do
			assert(type(rule.warn) == "number" and rule.warn >= 1, "warning level for " .. class .. " " .. rule.fallbackKey)
			assert(ns.L[rule.fallbackKey], "fallback name for " .. rule.fallbackKey)
		end
	end

	-- 1. Rules: warn on the drop below the level, once, again only after topping up; unknown counts change nothing.
	local marks = {}
	local function Keys(list)
		local keys = {}
		for _, reading in ipairs(list) do
			keys[#keys + 1] = reading.key
		end
		return table.concat(keys, ",")
	end
	local function R(key, count, warn)
		return { key = key, name = key, count = count, warn = warn }
	end
	assert(Keys(mod.NewlyLow({ R("ammo", 250, 200), R("shard", 5, 3) }, marks)) == "", "plenty: no warning")
	assert(Keys(mod.NewlyLow({ R("ammo", 199, 200), R("shard", 3, 3) }, marks)) == "ammo", "below the level warns, at it does not")
	assert(Keys(mod.NewlyLow({ R("ammo", 120, 200), R("shard", 2, 3) }, marks)) == "shard", "ammo warned already, shard new")
	assert(Keys(mod.NewlyLow({ R("ammo", nil, 200), R("shard", 0, 3) }, marks)) == "", "no repeat, unknown count keeps the mark")
	assert(Keys(mod.NewlyLow({ R("ammo", 400, 200) }, marks)) == "", "topped up: no warning")
	assert(Keys(mod.NewlyLow({ R("ammo", 150, 200) }, marks)) == "ammo", "after topping up it warns again")

	-- 2. Readings of the character, with the game mocked.
	local SECRET = {}
	local state = {
		class = "MAGE", known = {}, counts = {}, ranged = nil, ammoID = nil, ammo = 0,
	}
	local WEAPON = ns.Number(Enum and Enum.ItemClass and Enum.ItemClass.Weapon, 2)
	local BOW = ns.Number(Enum and Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Bows, 2)
	local printed = {}
	local function Run(fn)
		WithMocks({
			issecretvalue = function(value) return value == SECRET end,
			UnitClass = function() return "Class", state.class end,
			GetInventoryItemID = function(_, slot)
				if slot == 18 then return state.ranged end
				if slot == 0 then return state.ammoID end
			end,
			GetInventoryItemCount = function(_, slot) return slot == 0 and state.ammo or 0 end,
			C_Timer = { After = function(_, fn2) fn2() end },
		}, function()
			WithMocks({
				{ C_SpellBook, "IsSpellKnown", function(id) return state.known[id] == true end },
				{ C_Item, "GetItemCount", function(id) return state.counts[id] or 0 end },
				{ C_Item, "GetItemNameByID", function(id) return "item" .. id end },
				{ C_Item, "GetItemInfoInstant", function(id)
					if id == 2504 then return id, nil, nil, nil, nil, WEAPON, BOW end
				end },
				{ ns, "Print", function(msg, ...) printed[#printed + 1] = msg:format(...) end },
			}, fn)
		end)
	end

	local function ByKey(readings)
		local out = {}
		for _, reading in ipairs(readings) do
			out[reading.key] = reading
		end
		return out
	end

	Run(function()
		-- Mage with Teleport: Ironforge and Arcane Brilliance, no portals yet.
		state.known = { [3562] = true, [23028] = true }
		state.counts = { [17031] = 1, [17020] = 12, [17032] = 0 }
		local got = ByKey(mod.Readings())
		assert(got.EQUIPGUARD_REAGENT_TELEPORT and got.EQUIPGUARD_REAGENT_TELEPORT.count == 1
			and got.EQUIPGUARD_REAGENT_TELEPORT.warn == 2 and got.EQUIPGUARD_REAGENT_TELEPORT.name == "item17031",
			"teleport runes counted")
		assert(got.EQUIPGUARD_REAGENT_POWDER and got.EQUIPGUARD_REAGENT_POWDER.count == 12, "arcane powder counted")
		assert(not got.EQUIPGUARD_REAGENT_PORTAL, "portal runes only with a portal spell")
		assert(not got.ammo, "no ammo without a bow, gun or crossbow")

		-- A protected count stays unknown.
		state.counts[17031] = SECRET
		assert(ByKey(mod.Readings()).EQUIPGUARD_REAGENT_TELEPORT.count == nil, "secret count is unknown")

		-- Druid: seeds are summed over all ranks.
		state.class = "DRUID"
		state.known = { [20739] = true }
		state.counts = { [17034] = 1, [17036] = 2 }
		assert(ByKey(mod.Readings()).EQUIPGUARD_REAGENT_SEED.count == 3, "seeds of all ranks summed")

		-- Hunter with a bow: ammo with the name of the equipped ammo and the hunter level.
		state.class = "HUNTER"
		state.known = {}
		state.ranged, state.ammoID, state.ammo = 2504, 2512, 180
		got = ByKey(mod.Readings())
		assert(got.ammo and got.ammo.count == 180 and got.ammo.warn == 200 and got.ammo.name == "item2512", "hunter ammo")
		state.ammoID = nil
		assert(ByKey(mod.Readings()).ammo.name == ns.L.SUPPLYWATCH_AMMO, "ammo fallback name without equipped ammo")
		state.ammoID = 2512
	end)

	-- 3. Events: one chat line on the drop, none on further bag updates, again after topping up; off stops it.
	local handlers = {}
	local savedEnabled = mod.db.enabled
	Run(function()
		WithMocks({
			{ mod, "RegisterEvent", function(_, event, handler) handlers[event] = handler end },
			{ mod, "UnregisterEvent", function(_, event) handlers[event] = nil end },
		}, function()
			state.ammo = 500
			mod:OnLogin()
			assert(handlers.BAG_UPDATE_DELAYED and handlers.PLAYER_EQUIPMENT_CHANGED and handlers.SPELLS_CHANGED,
				"bag, equipment and spell book changes watched")
			assert(#printed == 0, "no warning with enough ammo")
			state.ammo = 150
			handlers.BAG_UPDATE_DELAYED()
			assert(#printed == 1 and printed[1] == ns.L.SUPPLYWATCH_LOW:format("item2512", 150, 200), "warned once: " .. tostring(printed[1]))
			state.ammo = 90
			handlers.BAG_UPDATE_DELAYED()
			assert(#printed == 1, "no repeat while still low")
			state.ammo = 1000
			handlers.BAG_UPDATE_DELAYED()
			state.ammo = 199
			handlers.BAG_UPDATE_DELAYED()
			assert(#printed == 2, "warns again after topping up")

			mod.db.enabled = false
			mod:OnOptionChanged()
			assert(not handlers.BAG_UPDATE_DELAYED, "option off: events released")
			mod.db.enabled = true
			mod:OnOptionChanged()
			assert(#printed == 3, "turned on again: the low supply is reported anew")
		end)
	end)
	mod.db.enabled = savedEnabled
	print("SupplyWatch OK")
end)()
