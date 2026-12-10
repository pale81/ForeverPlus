-- Junk list per character: every character starts from the shared list, unmarking stays on that character.
(function()
	local items = ns:GetModule("Items")
	local JunkLists = ns.ItemsPrivate.JunkLists
	local savedCdb, savedPerChar, savedJunk, savedKeep = items.cdb, items.db.junkPerCharacter, items.db.junk, items.db.keep
	local function Login(cdb)
		items.cdb = cdb
		items:OnInitialize()
	end
	items.db.junkPerCharacter = true
	items.db.junk, items.db.keep = { [101] = true, [102] = true }, { [103] = true }

	-- A character that never switched the option itself (the switch is shared by the account).
	local first = { junk = {}, keep = {} }
	Login(first)
	local junk, keep = JunkLists()
	assert(junk == first.junk and junk[101] and junk[102] and keep[103], "a character's empty list starts from the shared one")
	junk[101] = nil
	assert(items.db.junk[101], "unmarking on one character keeps the mark of the shared list")

	local second = { junk = {}, keep = {} }
	Login(second)
	junk = JunkLists()
	assert(junk[101] and junk[102], "another character still has the item marked")

	Login(first)
	junk = JunkLists()
	assert(not junk[101], "the unmarked item stays unmarked on the first character after a reload")
	wipe(first.junk)
	wipe(first.keep)
	Login(first)
	assert(next(first.junk) == nil and next(first.keep) == nil, "a cleared character list is not filled again")

	-- Entries of the character's own win over the shared ones.
	local own = { junk = { [104] = true }, keep = { [102] = true } }
	Login(own)
	assert(own.junk[101] and own.junk[104] and not own.junk[102] and own.keep[102] and own.keep[103],
		"the shared list is added to a character's own entries without overriding them")

	items.db.junkPerCharacter, items.db.junk, items.db.keep = savedPerChar, savedJunk, savedKeep
	Login(savedCdb)
	print("junk list per character OK")
end)()
