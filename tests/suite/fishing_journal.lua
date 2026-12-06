-- Fishing Journal: slot confirmation, location scopes, character storage and view entry points.
(function()
	local journal = ns:GetModule("FishingJournal")
	local helpers = ns:GetModule("Helpers")
	local items = ns:GetModule("Items")
	local sources = ns:GetModule("LootSources")
	local listeners = uv(ns.RegisterEvent, "listeners")
	local locale = GetLocale()
	local german = locale == "deDE"
	local zoneName = "Dun Morogh"
	local lake = german and "Eisklammtal-See" or "Coldridge Lake"
	local creek = german and "Eisbach" or "Ice Creek"
	local fishName = german and "Glänzender Kleinfisch" or "Brilliant Smallfish"
	local bootsName = german and "Alte Stiefel" or "Old Boots"
	local fish, boots = 6291, 2064
	local secret = {}
	local originalDB = journal.cdb
	local originalEnabled = helpers.db.fishingJournal
	local originalMode = helpers.db.fishing
	local originalSourceCapture = sources.CaptureWindow
	local originalIdentify = ns.Secret
	local originalItemName = C_Item.GetItemNameByID
	local originalCreate = CreateFrame
	local originalNextFrame = ns.NextFrame
	local originals = {}
	local fishing, zone, subzone, minimap, genericZone, count, slots, now
	local autoloot, lootCalls = false, 0
	local seenWindow = {}

	local function Mock(name, value)
		originals[name] = { value = _G[name] }
		_G[name] = value
	end

	local function Event(name, ...)
		local handler = listeners[name] and listeners[name][journal]
		if handler then handler(journal, name, ...) end
	end

	local function Open(isFishing, ...)
		fishing, slots = isFishing, { ... }
		count = select("#", ...)
	end

	local function Clear(index)
		slots[index] = nil
		Event("LOOT_SLOT_CLEARED", index)
	end

	local function Sum(rows)
		local total = 0
		for _, row in ipairs(rows) do total = total + row.count end
		return total
	end

	local function Here() return Sum(journal:CurrentCatches()) end

	local function Catch(id, amount, name, kind)
		return { id = id, count = amount, name = name, kind = kind or 1 }
	end

	local function Date(day, hour)
		return os.time({ year = 2026, month = 11, day = day, hour = hour, min = 0, sec = 0 })
	end

	Mock("IsFishingLoot", function() return fishing end)
	Mock("GetNumLootItems", function() return count end)
	Mock("GetLootSlotType", function(index) return slots[index] and slots[index].kind or 0 end)
	Mock("GetLootSlotInfo", function(index)
		local slot = slots[index]
		if slot then return nil, slot.name, slot.count end
	end)
	Mock("GetLootSlotLink", function(index)
		local slot = slots[index]
		if slot and slot.id then return ("|Hitem:%d::::::::|h[%s]|h"):format(slot.id, slot.name or "") end
	end)
	Mock("GetRealZoneText", function() return zone end)
	Mock("GetZoneText", function() return genericZone end)
	Mock("GetSubZoneText", function() return subzone end)
	Mock("GetMinimapZoneText", function() return minimap end)
	Mock("time", function() return now end)
	Mock("date", os.date)
	Mock("GetTime", function() return 183000000 end)
	Mock("GetCVarBool", function(name) return name == "autoLootDefault" and autoloot end)
	Mock("IsModifiedClick", function() return false end)
	Mock("LootSlot", function(index)
		lootCalls = lootCalls + 1
		Clear(index)
	end)
	Mock("PanelTemplates_SetNumTabs", function(panel, size)
		assert(#panel.Tabs == size, "Blizzard tab helpers receive the native Tabs table")
	end)
	Mock("PanelTemplates_SetTab", function(panel, index) panel.selectedTab = index end)
	Mock("CreateDataProvider", function(rows) return rows end)
	Mock("CreateFrame", function(kind, name, parent, template)
		local frame = originalCreate(kind, name, parent, template)
		if name == "ForeverPlusFishingJournal" then
			seenWindow.template = template
			frame.Show = function(self)
				self.shown = true
				self.scripts.OnShow(self)
			end
			frame.Hide = function(self)
				self.shown = false
				if self.scripts.OnHide then self.scripts.OnHide(self) end
			end
			frame.RegisterEvent = function(_, event) seenWindow.events[event] = true end
			frame.UnregisterAllEvents = function() seenWindow.events = {} end
			seenWindow.events = {}
		elseif template == "WowScrollBoxList" then
			frame.SetDataProvider = function(_, rows) seenWindow.rows = rows end
		elseif template == "PanelTopTabButtonTemplate" then
			frame.SetID = function(self, value) self.GetID = function() return value end end
		end
		return frame
	end)
	local originalKinds = Enum.LootSlotType
	Enum.LootSlotType = { Item = 1, Currency = 2 }
	ns.Secret = function(value) return value == secret or originalIdentify(value) end
	ns.NextFrame = function(_, callback) callback() end
	C_Item.GetItemNameByID = function(id) return id == fish and fishName or nil end
	sources.CaptureWindow = function() end

	local ok, err = pcall(function()
		assert(helpers.defaults.fishingJournal and originalDB == ForeverPlusCharDB.modules.FishingJournal
			and ForeverPlusDB.modules.FishingJournal.places == nil, "default-on recording stores only per character")
		journal.cdb = ns.CopyDefaults(journal.charDefaults, {})
		helpers.db.fishing = false
		journal:OnLogin()
		assert(listeners.LOOT_READY[journal] and not (listeners.CHAT_MSG_LOOT and listeners.CHAT_MSG_LOOT[journal]),
			"tracking works with the Angler gesture off without counting chat messages")
		zone, subzone, minimap, now = zoneName, lake, lake, Date(9, 23)

		Open(false, Catch(fish, 5, fishName))
		Event("LOOT_READY", true)
		Event("LOOT_OPENED", true, false)
		Clear(1)
		Event("LOOT_CLOSED")
		Open(true, Catch(fish, 4, fishName))
		Event("LOOT_OPENED", true, true)
		Clear(1)
		Event("LOOT_CLOSED")
		Open(secret, Catch(fish, 5, fishName))
		Event("LOOT_READY", false)
		Clear(1)
		Event("LOOT_CLOSED")
		assert(Here() == 0, "mob loot, item containers and an unreadable fishing flag are excluded")

		Open(true, Catch(fish, 5, fishName), Catch(boots, 1, bootsName))
		Event("LOOT_READY", false)
		Event("LOOT_OPENED", false, false)
		Event("LOOT_READY", false)
		assert(Here() == 0, "opening and repeating ready does not count loot")
		slots[1].count = 3
		Event("LOOT_SLOT_CHANGED", secret)
		Event("LOOT_SLOT_CHANGED", 1)
		Event("LOOT_SLOT_CHANGED", 1)
		assert(Here() == 2, "only the observed partial stack decrease counts")
		Event("LOOT_READY", false)
		Clear(1)
		Event("LOOT_SLOT_CHANGED", 1)
		Event("LOOT_SLOT_CLEARED", 1)
		Event("LOOT_CLOSED")
		assert(Here() == 5, "a cleared stack counts its remainder once and unlooted slots are discarded")
		local rows, place = journal:CurrentCatches()
		assert(#rows == 1 and rows[1].label == fishName and place:find(lake, 1, true), "local item and place labels")
		assert(lootCalls == 0, "journal observers never take a loot slot")

		now, subzone, minimap = Date(10, 2), creek, creek
		Open(true, Catch(fish, 2, fishName), Catch(fish, 1, fishName), Catch(boots, 1, bootsName), Catch(1, 11, "Currency", 2))
		Event("LOOT_READY", true)
		Clear(1)
		Clear(2)
		Clear(3)
		Clear(4)
		Event("LOOT_CLOSED")
		rows = journal:CurrentCatches()
		assert(rows[1].count == 3 and rows[2].label == bootsName and Here() == 4, "native auto-loot counts two item slots and ignores currency")
		assert(journal:BestEvenings()[1].label == "2026-11-09" and Sum(journal:BestEvenings()) == 9,
			"after midnight joins the previous evening across locations")

		now, subzone, minimap = Date(10, 6), "", zoneName
		Open(true, Catch(fish, 9, fishName))
		autoloot = true
		items:LOOT_READY() -- Deliberately runs before this module's own LOOT_READY callback.
		Event("LOOT_READY", true)
		Event("LOOT_OPENED", true, false)
		Event("LOOT_CLOSED")
		assert(lootCalls == 1 and Here() == 18, "fast loot snapshots before taking; zone view totals all subzones")
		assert(journal.cdb.places[locale][zoneName][""][fish].count == 9, "zone-only catches have their own bucket")
		rows = journal:BestEvenings()
		assert(#rows == 2 and rows[1].label == "2026-11-10" and rows[1].count == 9,
			"06:00 starts a new evening, newest wins a tie")
		subzone, minimap = "", lake
		assert(Here() == 5, "minimap name identifies a subzone when its dedicated field is empty")

		Open(true, Catch(fish, 7, fishName))
		Event("LOOT_OPENED", false, false) -- No usable Ready signal needed.
		zone, subzone, minimap = "Westfall", "", "Westfall"
		assert(Here() == 0, "new zone sees its own catches")
		Clear(1)
		Event("LOOT_CLOSED")
		assert(Here() == 0, "location is captured when the fishing loot opens")
		zone, subzone, minimap = zoneName, lake, lake
		assert(Here() == 12, "moving before confirmation leaves catch at the original location")

		Open(true, Catch(boots, 1, bootsName))
		Event("LOOT_READY", false)
		ns.SetOption("Helpers", "fishingJournal", false)
		assert(not listeners.LOOT_READY[journal], "pausing unregisters tracking events")
		Clear(1)
		Event("LOOT_CLOSED")
		ns.SetOption("Helpers", "fishingJournal", true)
		Event("LOOT_SLOT_CLEARED", 1)
		assert(Here() == 12, "the toggle keeps data and discards old pending slots")

		Open(true, Catch(boots, 1, bootsName))
		Event("LOOT_READY", false)
		local saved = ns.CopyDefaults(journal.cdb, {})
		journal.cdb = ns.CopyDefaults(journal.charDefaults, saved)
		journal:OnLogin()
		Clear(1)
		assert(Here() == 12 and Sum(journal:BestEvenings()) == 25,
			"serialized totals survive reload without resurrecting pending loot")
		journal.cdb = ns.CopyDefaults(journal.charDefaults, {})
		assert(Here() == 0 and #journal:BestEvenings() == 0, "another character gets an empty journal")
		journal.cdb = saved

		zone, genericZone, subzone, minimap = secret, "", "", secret
		Open(true, Catch(boots, 1, bootsName), Catch(nil, 9, fishName), Catch(fish, secret, fishName))
		Event("LOOT_READY", false)
		Clear(1)
		Clear(2)
		Clear(3)
		Event("LOOT_CLOSED")
		rows, place = journal:CurrentCatches()
		assert(place == ns.L.FISHING_JOURNAL_UNKNOWN and Sum(rows) == 1, "unknown locations retain readable catches")
		zone, genericZone, subzone, minimap = secret, zoneName, secret, ""
		assert(Here() == 25, "zone fallback and protected subzone values")
		Open(true, Catch(boots, 2, bootsName))
		Event("LOOT_READY", false)
		Event("PLAYER_LEAVING_WORLD")
		Clear(1)
		assert(Here() == 25, "a world transition discards unconfirmed slots")

		for day = 11, 22 do
			journal.cdb.evenings[("2026-11-%d"):format(day)] = day
		end
		rows = journal:BestEvenings()
		assert(#rows == 10 and rows[1].label == "2026-11-22" and rows[10].count == 14, "only the ten highest totals are listed")

		SlashCmdList.FOREVERPLUS(german and "fangbuch" or "fishingjournal")
		local panel = _G.ForeverPlusFishingJournal
		assert(panel:IsShown() and seenWindow.template == "ButtonFrameTemplate" and Sum(seenWindow.rows) == 25,
			"slash opens the native window on current catches")
		assert(tContains(UISpecialFrames, "ForeverPlusFishingJournal"), "escape can close the window")
		assert(seenWindow.events.PLAYER_ENTERING_WORLD, "visible journal watches player world transitions")
		zone = "Westfall"
		panel.scripts.OnEvent(panel, "PLAYER_ENTERING_WORLD")
		assert(#seenWindow.rows == 0, "world transition updates the visible location")
		local tab = panel.Tabs[2]
		tab.scripts.OnClick(tab)
		assert(#seenWindow.rows == 10 and seenWindow.rows[1].count == 22, "native tab shows the highest evening totals")
		panel.CloseButton.scripts.OnClick(panel.CloseButton)
		assert(not panel:IsShown() and next(seenWindow.events) == nil, "close hides directly and stops watching location")
		for _, feature in ipairs(ns.PortraitModes.FEATURES) do
			if feature.key == "angler" then feature.action.onClick() end
		end
		assert(panel:IsShown(), "Angler mode action opens the journal")
		panel:Hide()
	end)

	for name, old in pairs(originals) do _G[name] = old.value end
	Enum.LootSlotType, ns.Secret, ns.NextFrame = originalKinds, originalIdentify, originalNextFrame
	C_Item.GetItemNameByID, sources.CaptureWindow = originalItemName, originalSourceCapture
	journal.cdb = originalDB
	helpers.db.fishing, helpers.db.fishingJournal = originalMode, originalEnabled
	journal:OnLogin()
	assert(ok, err)
end)()
print("Fishing Journal OK")
