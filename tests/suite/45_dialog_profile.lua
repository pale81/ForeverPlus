-- Dialog: the speaker in profile above the choices (option "profile").
(function()
	local profile = ns.DialogPrivate.Profile
	-- Talk while the line plays, again after two seconds; stand once it ended; leave a running animation alone.
	assert(profile.NextAnimation(true, nil, 0) == 60, "a line starts the talk animation")
	assert(profile.NextAnimation(true, 60, 1) == nil, "the talk animation is not restarted every picture")
	assert(profile.NextAnimation(true, 60, 2) == 60, "a long line starts the talk animation again")
	assert(profile.NextAnimation(false, 60, 0.5) == 0, "the end of the line stops the talking")
	assert(profile.NextAnimation(false, 0, 5) == nil, "a standing head stays as it is")

	local dialog = ns:GetModule("Dialog")
	local savedSpoken, savedCommand, savedCreate = _G.Spoken, SlashCmdList.SPOKEN, CreateFrame
	local savedGUID, savedExists, savedGossip, savedTime = UnitGUID, UnitExists, C_GossipInfo, GetTime
	local savedAtlasExists = C_Texture.GetAtlasExists
	local atlases = {}
	local saved = { dialog.db.enabled, dialog.db.cinematic, dialog.db.profile }
	local guid = "Creature-0-1-1-1-1-1"
	local clip, now, loaded
	local callbacks = {}
	local style = "subtitle"
	local models = {}
	_G.Spoken = {
		GetPlayerStyle = function() return style end,
		GetNowPlaying = function() return clip end,
		IsPlaying = function() return clip ~= nil end,
		RegisterCallback = function(_, event, fn) callbacks[event] = fn end,
	}
	SlashCmdList.SPOKEN = function(command)
		style = command == "style voice" and "none" or "subtitle"
	end
	CreateFrame = function(kind, name, ...)
		local frame = savedCreate(kind, name, ...)
		if kind == "PlayerModel" then
			models[#models + 1] = frame
			frame.SetUnit = function(self, unit) self.unit = unit end
			frame.GetModelFileID = function() return loaded and 12345 or nil end
			frame.SetFacing = function(self, facing) self.facing = facing end
			frame.SetPortraitZoom = function(self, zoom) self.zoom = zoom end
			frame.SetAnimation = function(self, animation) self.animation = animation end
			frame.ClearModel = function(self) self.unit = nil end
		end
		return frame
	end
	now = 100
	GetTime = function() return now end
	UnitExists = function(unit) return unit == "npc" or unit == "target" end
	UnitGUID = function(unit) return UnitExists(unit) and guid or nil end
	C_Texture.GetAtlasExists = function(name) atlases[#atlases + 1] = name return true end
	C_GossipInfo = {
		GetText = function() return "Ein Text mit Aufnahme." end,
		GetOptions = function() return { { name = "Weiter.", gossipOptionID = 17 } } end,
		GetActiveQuests = function() return {} end,
		GetAvailableQuests = function() return {} end,
		SelectOption = function() end,
	}
	-- The test frames make up any field read before it is set: no head yet.
	rawset(ForeverPlusDialogBubble, "Profile", false)
	dialog.db.enabled, dialog.db.cinematic, dialog.db.profile = true, false, true
	dialog:Apply()
	dialog:OnConversation("GOSSIP_SHOW")
	local frame = ForeverPlusDialogBubble
	local holder = frame.Profile
	assert(style == "none", "the profile switches the reader to voice only, like the free-standing choices")
	assert(frame:IsShown() and not frame.Dark:IsShown() and not frame.Portrait:IsShown(), "no bubble and no round portrait")
	assert(frame.pools.row[1]:IsShown() and frame.pools.row[1].ButtonBack:IsShown(), "only the choices stand below the head")
	assert(holder and holder:IsShown() and #models == 1 and models[1].unit == "npc", "the head of the NPC is drawn")
	local model = models[1]
	assert(holder:GetAlpha() == 0, "the portrait stays invisible until its model has loaded")
	assert(atlases[1] == "TalkingHeads-Alliance-PortraitFrame", "the head sits in Blizzard's talking head frame")

	local tick = holder:GetScript("OnUpdate")
	loaded = true
	tick(holder, 0.1)
	assert(holder:GetAlpha() == 1, "the loaded portrait shows")
	assert(model.facing and model.facing < 0 and model.facing > -1 and model.zoom == 1,
		"the head is framed and half turned to the left, still facing the player")
	tick(holder, 0.1)
	assert(model.animation == 0, "without a line the head stands still")

	clip = { source = { key = "gossip" }, unitGUID = guid, text = C_GossipInfo.GetText(),
		present = { portrait = { kind = "model", displayID = 123 } } }
	callbacks.AUDIO_CHANGED()
	assert(frame.Profile == holder and #models == 1, "the same speaker keeps the head")
	now = now + 0.5
	tick(holder, 0.1)
	assert(model.animation == 60, "while the line plays the head talks")
	clip = nil
	now = now + 0.5
	tick(holder, 0.1)
	assert(model.animation == 0, "the head stops talking with the line")

	dialog.db.profile = false
	dialog:Apply()
	assert(not holder:IsShown() and style == "subtitle", "switched off: no head, the reader's own style is back")

	-- Without the option the free-standing choices stay without a head.
	-- A client without the talking head's art shows no head (an unframed model looked cheap).
	dialog.db.profile = true
	C_Texture.GetAtlasExists = function() return false end
	dialog:Apply()
	dialog:OnConversation("GOSSIP_SHOW")
	assert(not holder:IsShown(), "no frame art, no head")
	dialog.db.profile = false
	dialog.db.cinematic = true
	dialog:Apply()
	dialog:OnConversation("GOSSIP_SHOW")
	assert(not holder:IsShown() and #models == 1, "the free-standing choices alone draw no head")

	dialog.db.enabled, dialog.db.cinematic, dialog.db.profile = unpack(saved)
	dialog:Apply()
	_G.Spoken, SlashCmdList.SPOKEN, CreateFrame = savedSpoken, savedCommand, savedCreate
	UnitGUID, UnitExists, C_GossipInfo, GetTime = savedGUID, savedExists, savedGossip, savedTime
	C_Texture.GetAtlasExists = savedAtlasExists
	print("dialog profile OK")
end)()
