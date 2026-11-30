-- The ordinary map binding uses the journal only when it can show the current dungeon's interior.
do
	local journal, click, pending
	local handlers, bindings = {}, {}
	local instanceID, instanceType = 36, "party"
	local bestMap, maps = nil, {}
	local keys = { "M", "CTRL-M" }
	local inCombat = false
	local mapTypes = { World = 1, Dungeon = 4, Micro = 5 }
	local fixture = setmetatable({
		NewModule = function(_, _, spec)
			journal = spec
			journal.db = ns.CopyDefaults(spec.defaults, {})
			journal.RegisterEvent = function(_, event, fn) handlers[event] = fn end
			return journal
		end,
		GetModule = function(_, name) if name == "DungeonJournal" then return journal end end,
		OnAddOnLoaded = function() end,
		AddMapFilterEntry = function() end,
		MapSymbols = { Refresh = function() end },
		RunOutOfCombat = function(fn)
			if inCombat then
				assert(not pending, "binding updates must coalesce during combat")
				pending = fn
			else
				fn()
			end
		end,
	}, { __index = ns })
	local env = setmetatable({
		GetInstanceInfo = function() return "", instanceType, 0, "", 0, 0, false, instanceID end,
		GetBindingKey = function(command)
			assert(command == "TOGGLEWORLDMAP")
			return unpack(keys)
		end,
		InCombatLockdown = function() return inCombat end,
		Enum = { UIMapType = mapTypes },
		C_Map = {
			GetBestMapForUnit = function(unit)
				assert(unit == "player")
				return bestMap
			end,
			GetMapInfo = function(id) return maps[id] end,
			MapHasArt = function(id) return maps[id].art end,
		},
		CreateFrame = function(kind, name)
			assert(kind == "Button" and type(name) == "string")
			return {
				GetName = function() return name end,
				SetScript = function(_, event, fn)
					assert(event == "OnClick")
					click = fn
				end,
			}
		end,
		ClearOverrideBindings = function()
			assert(not inCombat)
			bindings = {}
		end,
		SetOverrideBindingClick = function(button, priority, key, name)
			assert(not inCombat and not priority and button:GetName() == name)
			bindings[key] = click
		end,
	}, { __index = _G })
	LoadModuleFiles("Modules/DungeonJournal.lua", env, "ForeverPlus", fixture)
	local P = fixture.DungeonJournalPrivate
	local shown = false
	P.frame = {
		search = { SetText = function() end },
		IsShown = function() return shown end,
		Show = function() shown = true end,
		Hide = function() shown = false end,
	}
	P.Select = function(id) P.selection = id end
	P.Render = function() end
	P.RenderCatalog = function() end

	journal:OnLogin()
	assert(bindings.M and bindings["CTRL-M"], "reload in the Deadmines should bind both map keys")
	bindings.M()
	assert(shown and P.selection == 36 and P.selectedTab == "map", "the map key must open the current dungeon's map tab")
	bindings["CTRL-M"]()
	assert(not shown, "either assigned key should close the map")
	journal.Open(33)
	P.selectedTab = "quests"
	bindings.M()
	assert(shown and P.selection == 36 and P.selectedTab == "map", "map key should take precedence over a journal opened manually")

	instanceType, instanceID = "none", 0
	handlers.PLAYER_ENTERING_WORLD()
	assert(not shown and not next(bindings), "leaving the dungeon should close its map and restore the world map binding")
	instanceType, instanceID = "party", 2999
	bestMap = 1234
	maps[1234] = { mapType = mapTypes.Micro, parentMapID = 1235 }
	maps[1235] = { mapType = mapTypes.Dungeon, art = true }
	handlers.PLAYER_ENTERING_WORLD()
	assert(not next(bindings), "Blizzard's binding should still handle its own dungeon maps")
	maps[1235].mapType = mapTypes.World
	handlers.ZONE_CHANGED_INDOORS()
	assert(bindings.M, "a native world map is not an interior map")
	local currentBindings = bindings
	handlers.ZONE_CHANGED()
	assert(bindings == currentBindings, "zone changes should not rewrite identical bindings")
	maps[1235].mapType = mapTypes.Dungeon
	handlers.MAP_EXPLORATION_UPDATED()
	assert(not next(bindings), "a newly available native map should release the override in the same instance")
	bestMap = nil
	handlers.ZONE_CHANGED_NEW_AREA()
	assert(bindings.M, "the override should return when the native map becomes unavailable")

	keys = { "SHIFT-N" }
	handlers.UPDATE_BINDINGS()
	assert(bindings["SHIFT-N"] and not bindings.M and not bindings["CTRL-M"], "rebinding must release the previous keys")
	inCombat = true
	bindings["SHIFT-N"]()
	assert(shown and P.selection == 2999, "the assigned key should open the map during combat")
	journal.db.dungeonMapKey = false
	journal:OnOptionChanged("dungeonMapKey")
	handlers.UPDATE_BINDINGS()
	assert(pending and not shown and bindings["SHIFT-N"], "clearing the override should wait for combat to end")
	bindings["SHIFT-N"]()
	assert(not shown, "a stale override should not open the journal after disabling the feature")
	inCombat = false
	pending()
	pending = nil
	assert(not next(bindings), "the standard binding should resume when combat ends")
	journal.db.dungeonMapKey = true
	journal:OnOptionChanged("dungeonMapKey")
	assert(bindings["SHIFT-N"], "enabling the option should update the binding immediately")

	instanceType, instanceID = "raid", 249
	handlers.PLAYER_ENTERING_WORLD()
	assert(not next(bindings), "the map key should retain default behavior in raids")
	instanceType, instanceID = "party", 9999
	handlers.PLAYER_ENTERING_WORLD()
	assert(not next(bindings), "an instance with no interior map should retain the default binding")

	print("dungeon map key OK")
end
