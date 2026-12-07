-- QoL: a trainer teaches several spells at once. One look at the bars for all of them; a new rank replaces the rank
-- below it, new abilities go to free slots, a spell the spell book does not show (e.g. a recipe) stays off the bars.
(function()
	local qolMod = ns:GetModule("QoL")
	local placeLearned = uv(qolMod.UpdateRankUp, "PlaceLearned")
	local saved = { HasAction, GetActionInfo, ClearCursor, PlaceAction, GetCursorInfo, C_Spell.GetSpellName,
		C_Spell.GetSpellSubtext, C_Spell.PickupSpell, C_Spell.IsSpellPassive, C_SpellBook.IsSpellInSpellBook,
		C_ActionBar.FindSpellActionButtons, qolMod.FirstFreeSlot }

	local bars = { [1] = 101, [2] = 102 }
	local names = { [101] = "Welle", [102] = "Welle", [103] = "Welle", [104] = "Blitz", [105] = "Leinenverband" }
	local ranks = { [101] = "Rang 1", [102] = "Rang 2", [103] = "Rang 3", [104] = "Rang 1" }
	local looks, cursor = 0, nil
	HasAction = function(slot)
		if slot == 180 then looks = looks + 1 end -- only the full scan reaches the last slot
		return bars[slot] ~= nil
	end
	GetActionInfo = function(slot) return "spell", bars[slot] end
	ClearCursor = function() cursor = nil end
	PlaceAction = function(slot) bars[slot] = cursor end
	GetCursorInfo = function() return cursor end
	C_Spell.GetSpellName = function(id) return names[id] end
	C_Spell.GetSpellSubtext = function(id) return ranks[id] end
	C_Spell.PickupSpell = function(id) cursor = id end
	C_Spell.IsSpellPassive = function() return false end
	C_SpellBook.IsSpellInSpellBook = function(id) return id ~= 105 end
	C_ActionBar.FindSpellActionButtons = function() return nil end
	qolMod.FirstFreeSlot = function(_, has)
		for slot = 1, 12 do
			if not has(slot) then return slot end
		end
	end

	local learned = uv(placeLearned, "learned")
	learned[1], learned[2], learned[3] = { 103 }, { 104 }, { 105 }
	placeLearned({ rankUp = true, autoPlace = true })
	assert(looks == 1, "one scan of the bars for the whole batch, got " .. looks)
	assert(bars[1] == 101 and bars[2] == 103, "rank 2 replaced by rank 3, rank 1 kept")
	assert(bars[3] == 104, "new ability goes to the first free slot")
	assert(bars[4] == nil, "a spell outside the spell book stays off the bars")
	placeLearned({ rankUp = true, autoPlace = true })
	assert(looks == 2 and bars[4] == nil, "the batch is emptied after use")

	HasAction, GetActionInfo, ClearCursor, PlaceAction, GetCursorInfo, C_Spell.GetSpellName, C_Spell.GetSpellSubtext,
		C_Spell.PickupSpell, C_Spell.IsSpellPassive, C_SpellBook.IsSpellInSpellBook, C_ActionBar.FindSpellActionButtons,
		qolMod.FirstFreeSlot = unpack(saved, 1, 12)
	print("qol learned batch OK")
end)()
